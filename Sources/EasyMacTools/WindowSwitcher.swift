import AppKit
import ApplicationServices
import Combine
import SwiftUI
import os

final class WindowSwitcher: ObservableObject {
    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: "switcherEnabled")
    @Published private(set) var trusted = AXIsProcessTrusted()
    @Published private(set) var inputMonitoring = CGPreflightListenEventAccess()
    @Published private(set) var listenerDetail = "尚未启动"
    @Published private(set) var shortcutCount = 0
    @Published private(set) var repairCount = 0
    @Published private(set) var lastSwitchResult = ""
    @Published private(set) var windowInventoryDetail = "正在读取窗口"
    private var lastInventoryTrace = ""
    private var accessPolicy: SwitcherAccessPolicy {
        SwitcherAccessPolicy(enabled: enabled, registered: listening, accessibilityTrusted: trusted)
    }
    private let log = Logger(subsystem: "com.unagi.macpulse", category: "Switching")
    @Published private(set) var lastShortcut: Date?
    var applicationPath: String { Bundle.main.bundleURL.path }
    @Published private(set) var listening = false
    @Published private(set) var targets: [SwitchTarget] = []
    @Published private(set) var selected = 0

    private var selection = SwitcherSelection()
    private var cache: [SwitchTarget] = []
    private var cacheRefreshInProgress = false
    private var generation = 0
    private var active = false
    private let globalShortcut = GlobalShortcut()
    private var releaseTimer: Timer?
    private var releaseGate = ModifierReleaseGate()
    private var maintenanceTimer: Timer?
    private var quitObserver: NSObjectProtocol?
    private var lastRegistrationAttempt = Date.distantPast
    private var verificationDeadline: Date?
    private var timer: Timer?
    private var workspaceObserver: NSObjectProtocol?
    private var panel: NSPanel?
    private let queue = DispatchQueue(label: "com.unagi.easymactools.windows", qos: .userInitiated)
    private let focusQueue = DispatchQueue(label: "com.unagi.easymactools.focus", qos: .userInitiated)

    init() {
        timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            self?.updatePermission()
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            if self.enabled && self.listening {
                _ = self.globalShortcut.reassertNativeReservation()
            }
            self.updatePermission()
        }
        ShortcutTrace.write("EasyMacTools v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev") started")
        globalShortcut.onKey = { [weak self] id in self?.handleShortcut(id) }
        quitObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            self?.uninstallShortcut(reason: "app terminating")
        }
        updatePermission()
    }

    deinit {
        timer?.invalidate()
        if let workspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver) }
        releaseTimer?.invalidate()
        maintenanceTimer?.invalidate()
        if let quitObserver { NotificationCenter.default.removeObserver(quitObserver) }
        globalShortcut.stop()
    }

    func setEnabled(_ value: Bool) {
        enabled = value
        UserDefaults.standard.set(value, forKey: "switcherEnabled")
        if value { lastRegistrationAttempt = .distantPast; updatePermission() }
        else { uninstallShortcut(reason: "user disabled switcher"); listenerDetail = "已关闭" }
    }

    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        openAccessibilitySettings()
        refreshPermissions()
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func openInputMonitoringSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    func requestInputMonitoring() {
        _ = CGRequestListenEventAccess()
        openInputMonitoringSettings()
        refreshPermissions()
    }

    func refreshPermissions() { lastRegistrationAttempt = .distantPast; updatePermission() }

    private func updatePermission() {
        // Use only the official process trust check for the permission badge.
        // A successful read of our OWN frontmost app is not proof of AX trust.
        let axAvailable = AXIsProcessTrusted()
        if trusted != axAvailable {
            trusted = axAvailable
            ShortcutTrace.write("AX process trust changed: \(axAvailable); Carbon remains \(listening ? "registered" : "unregistered")")
        }
        let inputAllowed = CGPreflightListenEventAccess()
        if inputMonitoring != inputAllowed { inputMonitoring = inputAllowed }

        // Crucially, AX state is NOT a condition for owning or dispatching a
        // Carbon hotkey. This fixes the observed true -> false on app activation.
        // Window APIs independently enforce authorization, and app activation is
        // available without AX. Only explicit disable or a real shortcut failure
        // can release native Cmd+Tab.
        switch accessPolicy.registrationAction {
        case .stop:
            uninstallShortcut(reason: "user disabled switcher")
            listenerDetail = "已关闭"
            return
        case .idle:
            listenerDetail = "已关闭"
            return
        case .start, .maintain: break
        }
        if listening, globalShortcut.requiresVerification, let deadline = verificationDeadline, Date() >= deadline {
            uninstallShortcut(reason: "shortcut delivery not confirmed before deadline")
            lastRegistrationAttempt = .distantFuture
            listenerDetail = "30 秒内未收到 Cmd+Tab · 已恢复原生切换器，请解除冲突后重新检测"
            return
        }
        if accessPolicy.registrationAction == .maintain && !maintainShortcut() { return }
        if accessPolicy.registrationAction == .start, Date().timeIntervalSince(lastRegistrationAttempt) >= 5 {
            lastRegistrationAttempt = Date()
            listening = globalShortcut.start()
            listenerDetail = globalShortcut.detail
            ShortcutTrace.write("registration: \(listening) \(listenerDetail)")
            repairCount = globalShortcut.repairCount
            if listening { startMaintenance() }
            verificationDeadline = globalShortcut.requiresVerification ? Date().addingTimeInterval(30) : nil
            // Do not repeatedly disturb a shortcut owned by another process.
            if globalShortcut.conflict { lastRegistrationAttempt = .distantFuture }
        }
        refreshCatalog()
    }

    // Keep hotkey ownership independent of the overlay's lifetime. A new
    // foreground application must not unregister the shortcut.
    @discardableResult private func maintainShortcut() -> Bool {
        guard accessPolicy.acceptsShortcut else { return false }
        if let failure = globalShortcut.maintain() {
            log.error("Stopping shortcut: \(failure, privacy: .public)")
            ShortcutTrace.write("maintenance failed: \(failure)")
            uninstallShortcut(reason: failure)
            lastRegistrationAttempt = .distantFuture
            listenerDetail = failure + " · 已尝试恢复原生切换器，请重新检测"
            return false
        }
        if repairCount != globalShortcut.repairCount { repairCount = globalShortcut.repairCount }
        return true
    }

    private func startMaintenance() {
        maintenanceTimer?.invalidate()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            _ = self?.maintainShortcut()
        }
        maintenanceTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func uninstallShortcut(reason: String) {
        ShortcutTrace.write("stopping shortcut; reason=\(reason)")
        maintenanceTimer?.invalidate()
        maintenanceTimer = nil
        finish(commit: false)
        globalShortcut.stop()
        verificationDeadline = nil
        generation += 1
        cache = []
        windowInventoryDetail = "正在读取窗口"
        listening = false
    }

    private func refreshCatalog() {
        guard enabled, !active, !cacheRefreshInProgress else { return }
        cacheRefreshInProgress = true
        let version = generation
        let apps = NSWorkspace.shared.runningApplications
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        queue.async { [weak self] in
            let result = WindowCatalog.collect(apps: apps, frontPID: front)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.cacheRefreshInProgress = false
                if self.enabled, self.generation == version {
                    self.cache = result.targets
                    let detail = result.windowCount > 0
                        ? "已读取 \(result.windowCount) 个窗口 · \(result.appFallbackCount) 个应用级备选"
                        : "应用级切换 · 系统未提供可读取窗口"
                    if self.windowInventoryDetail != detail { self.windowInventoryDetail = detail }
                    let trace = "window inventory: \(result.windowCount) windows, \(result.appFallbackCount) app fallbacks, AX status=\(result.statusSummary)"
                    if trace != self.lastInventoryTrace {
                        self.lastInventoryTrace = trace
                        ShortcutTrace.write(trace)
                    }
                }
            }
        }
    }

    private func initialTargets() -> [SwitchTarget] {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let own = ProcessInfo.processInfo.processIdentifier
        let current = cache.filter { !$0.app.isTerminated }
        if !current.isEmpty {
            // The frontmost app may have changed since the last background scan.
            if current.first?.app.processIdentifier != front,
               let index = current.firstIndex(where: { $0.app.processIdentifier == front }) {
                var ordered = current
                ordered.insert(ordered.remove(at: index), at: 0)
                return ordered
            }
            return current
        }
        // Cold start: provide a usable app switcher while the window inventory loads.
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != own
        }
        return apps.sorted { ($0.processIdentifier == front ? 0 : 1) < ($1.processIdentifier == front ? 0 : 1) }
            .map { SwitchTarget(id: "\($0.processIdentifier):app", app: $0,
                               title: $0.localizedName ?? "未知应用", window: nil, minimized: false, bounds: nil) }
    }

    private func handleShortcut(_ id: UInt32) {
        guard accessPolicy.acceptsShortcut else { return }
        if id == 1 || id == 2 {
            globalShortcut.confirmDelivery()
            listenerDetail = globalShortcut.detail
            verificationDeadline = nil
            shortcutCount += 1
            lastShortcut = Date()
            ShortcutTrace.write("accepted hotkey #\(shortcutCount); AX trusted=\(trusted)")
            if !active {
                targets = initialTargets()
                guard !targets.isEmpty else { return }
                selection.begin(count: targets.count, reverse: id == 2)
                selected = selection.index
                active = true
                releaseGate = ModifierReleaseGate()
                lastSwitchResult = "正在选择窗口"
                globalShortcut.enableNavigation()
                // Poll only while a switch is active. This keeps modifier release
                // independent of event tap creation and Secure Input restrictions.
                let timer = Timer(timeInterval: 0.025, repeats: true) { [weak self] _ in
                    guard let self, self.active else { return }
                    let commandDown = CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand)
                        || CGEventSource.flagsState(.hidSystemState).contains(.maskCommand)
                        || CGEventSource.keyState(.hidSystemState, key: 55)
                        || CGEventSource.keyState(.hidSystemState, key: 54)
                    if self.releaseGate.observe(commandDown: commandDown) {
                        self.finish(commit: true)
                    }
                }
                releaseTimer = timer
                RunLoop.main.add(timer, forMode: .common)
                showPanel()
            } else {
                selection.cycle(count: targets.count, reverse: id == 2)
                selected = selection.index
            }
        } else if active {
            switch id {
            case 3: finish(commit: false)
            case 4: finish(commit: true)
            case 5, 6:
                selection.cycle(count: targets.count, reverse: id == 5)
                selected = selection.index
            default: break
            }
        }
    }

    func choose(_ index: Int) {
        guard active else { return }
        selection.select(index, count: targets.count)
        selected = selection.index
        finish(commit: true)
    }

    private func finish(commit: Bool) {
        guard active else { return }
        let target = commit && targets.indices.contains(selected) ? targets[selected] : nil
        active = false
        lastSwitchResult = commit ? (target == nil ? "没有可切换窗口" : "已提交窗口切换") : "已取消选择"
        log.debug("Overlay finished; commit=\(commit)")
        ShortcutTrace.write("overlay finished commit=\(commit)")
        releaseTimer?.invalidate()
        releaseTimer = nil
        globalShortcut.disableNavigation()
        panel?.orderOut(nil)
        if let target {
            // Keep recently selected window first even before the next AX inventory.
            if let index = cache.firstIndex(where: { $0.id == target.id }) {
                cache.insert(cache.remove(at: index), at: 0)
            }
            generation += 1
            focusQueue.async { [weak self] in
                let result = WindowCatalog.focus(target)
                DispatchQueue.main.async { [weak self] in
                    ShortcutTrace.write("focus result: \(result.trace)")
                    self?.lastSwitchResult = result.message
                    if let self, self.listening {
                        _ = self.globalShortcut.reassertNativeReservation()
                        _ = self.maintainShortcut()
                    }
                }
            }
        }
        targets = []
    }

    private func showPanel() {
        if panel == nil {
            let newPanel = NSPanel(contentRect: .zero,
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            newPanel.isOpaque = false
            newPanel.backgroundColor = .clear
            newPanel.hasShadow = true
            newPanel.level = .floating
            newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            newPanel.hidesOnDeactivate = false
            newPanel.isReleasedWhenClosed = false
            newPanel.contentView = NSHostingView(rootView: SwitcherView(switcher: self))
            panel = newPanel
        }
        guard let panel else { return }
        let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) })
            ?? NSScreen.main
        let frame = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 900, height: 600)
        let width = min(780, frame.width - 32)
        let height = min(440, frame.height - 32)
        panel.setFrame(NSRect(x: frame.midX - width / 2, y: frame.midY - height / 2,
                              width: width, height: height), display: true)
        panel.orderFrontRegardless()
    }
}

struct SwitcherView: View {
    @ObservedObject var switcher: WindowSwitcher
    private let columns = [GridItem(.adaptive(minimum: 170, maximum: 230), spacing: 10)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("窗口切换").font(.title2.weight(.semibold))
                    Text("\(switcher.targets.count) 个窗口或应用").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text("⌘ Tab").font(.system(.callout, design: .monospaced)).padding(8)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(Array(switcher.targets.enumerated()), id: \.element.id) { index, target in
                            Button { switcher.choose(index) } label: {
                                VStack(alignment: .leading, spacing: 9) {
                                    HStack {
                                        Image(nsImage: target.app.icon ?? NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)!)
                                            .resizable().aspectRatio(contentMode: .fit).frame(width: 34, height: 34)
                                        Spacer()
                                        if target.minimized { Image(systemName: "minus.rectangle").foregroundStyle(.secondary) }
                                        if index == switcher.selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
                                    }
                                    Text(target.title).font(.callout.weight(.medium)).lineLimit(2)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Text(target.appName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                .frame(height: 100, alignment: .topLeading).padding(10)
                                .background(index == switcher.selected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.055),
                                            in: RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12)
                                    .strokeBorder(index == switcher.selected ? Color.accentColor : .clear, lineWidth: 2))
                            }.buttonStyle(.plain).id(index)
                        }
                    }.padding(2)
                }
                .onAppear { proxy.scrollTo(switcher.selected, anchor: .center) }
                .onChange(of: switcher.selected) { index in
                    proxy.scrollTo(index, anchor: .center)
                }
            }
            Divider()
            Text("Tab 下一窗口  ·  Shift 反向  ·  松开 Command / Enter 确认  ·  Esc 取消")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.primary.opacity(0.13)))
        .padding(6)
    }
}
