import AppKit
import ApplicationServices
import Combine
import SwiftUI
import os

final class WindowSwitcher: ObservableObject {
    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: "switcherEnabled")
    @Published private(set) var trusted = AXIsProcessTrusted()
    let previews = WindowPreviewStore()
    @Published private(set) var previewsEnabled = UserDefaults.standard.object(forKey: "switcherPreviewsEnabled") as? Bool ?? true
    @Published private(set) var screenRecording = CGPreflightScreenCaptureAccess()
    @Published private(set) var showMinimizedWindows = UserDefaults.standard.bool(forKey: "switcherShowMinimizedWindows")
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
    @Published private(set) var selected = 0 {
        didSet {
            if active, previewsEnabled, screenRecording, targets.indices.contains(selected) {
                previews.prioritize(targets[selected])
            }
        }
    }

    private var selection = SwitcherSelection()
    private var cache: [SwitchTarget] = []
    private var excludedWindowIDs: Set<CGWindowID> = []
    private var cacheRefreshInProgress = false
    private var generation = 0
    private var active = false
    private let globalShortcut = GlobalShortcut()
    private var previewTimer: Timer?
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
        ShortcutTrace.write("EasyMacTools v\(AppInfo.version) started; AX trusted=\(trusted), screen recording=\(screenRecording)")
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
        previewTimer?.invalidate()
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

    func setPreviewsEnabled(_ value: Bool) {
        previewsEnabled = value
        UserDefaults.standard.set(value, forKey: "switcherPreviewsEnabled")
        if active { previews.begin(targets: targets, selected: selected, allowed: value) }
        else { previews.cancel() }
    }

    func setShowMinimizedWindows(_ value: Bool) {
        finish(commit: false)
        showMinimizedWindows = value
        UserDefaults.standard.set(value, forKey: "switcherShowMinimizedWindows")
        invalidateCatalog()
        refreshCatalog()
    }

    func requestScreenRecording() {
        guard !CGPreflightScreenCaptureAccess() else { checkPermissions(); return }
        finish(commit: false)
        _ = CGRequestScreenCaptureAccess()
        checkPermissions()
    }

    func requestAccessibility() {
        guard !AXIsProcessTrusted() else { checkPermissions(); return }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        checkPermissions()
    }

    func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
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

    func checkPermissions() {
        // Use only the official process trust check for the permission badge.
        // A successful read of our OWN frontmost app is not proof of AX trust.
        let axAvailable = AXIsProcessTrusted()
        let screenAllowed = CGPreflightScreenCaptureAccess()
        let accessibilityChanged = trusted != axAvailable
        let screenRecordingChanged = screenRecording != screenAllowed
        if accessibilityChanged {
            trusted = axAvailable
            ShortcutTrace.write("AX process trust changed: \(axAvailable); Carbon remains \(listening ? "registered" : "unregistered")")
        }
        if screenRecordingChanged {
            screenRecording = screenAllowed
            ShortcutTrace.write("Screen Recording process access changed: \(screenAllowed)")
            if active { previews.begin(targets: targets, selected: selected, allowed: previewsEnabled && screenAllowed) }
        }
        let inputAllowed = CGPreflightListenEventAccess()
        if inputMonitoring != inputAllowed { inputMonitoring = inputAllowed }
        if accessibilityChanged || screenRecordingChanged {
            invalidateCatalog()
            refreshCatalog()
        }
    }

    private func updatePermission() {
        checkPermissions()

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
        invalidateCatalog()
        listening = false
    }

    private func invalidateCatalog() {
        generation += 1
        cache = []
        excludedWindowIDs = []
        windowInventoryDetail = "正在读取窗口"
    }

    private func refreshCatalog() {
        guard enabled, !active, !cacheRefreshInProgress else { return }
        cacheRefreshInProgress = true
        let version = generation
        let apps = NSWorkspace.shared.runningApplications
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let includeMinimized = showMinimizedWindows
        queue.async { [weak self] in
            let result = WindowCatalog.collect(apps: apps, frontPID: front, includeMinimized: includeMinimized)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.cacheRefreshInProgress = false
                if self.enabled, self.generation == version {
                    self.cache = result.targets
                    self.excludedWindowIDs = result.excludedWindowIDs
                    if self.active {
                        // Enrich titles/AX handles without moving the user's selection.
                        let fresh = Dictionary(result.targets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                        self.targets = self.targets.map { fresh[$0.id] ?? $0 }
                    }
                    let detail = result.windowCount > 0
                        ? "已读取 \(result.windowCount) 个可切换窗口"
                        : "当前桌面没有可切换窗口"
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
        WindowCatalog.quickTargets(apps: NSWorkspace.shared.runningApplications, cached: cache,
            frontPID: NSWorkspace.shared.frontmostApplication?.processIdentifier, includeMinimized: showMinimizedWindows,
            excludedWindowIDs: excludedWindowIDs)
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
                ShortcutTrace.write("initial window snapshot: \(targets.count) targets")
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
                previews.begin(targets: targets, selected: selected, allowed: previewsEnabled && screenRecording)
                let previewTimer = Timer(timeInterval: 0.9, repeats: true) { [weak self] _ in
                    guard let self, self.active, self.previewsEnabled, self.screenRecording,
                          self.targets.indices.contains(self.selected) else { return }
                    self.previews.prioritize(self.targets[self.selected])
                }
                self.previewTimer = previewTimer
                RunLoop.main.add(previewTimer, forMode: .common)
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
        previewTimer?.invalidate()
        previewTimer = nil
        previews.cancel()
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
            newPanel.title = "EasyMacTools · 窗口切换"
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
        let width = min(1000, frame.width - 32)
        let height = min(previewsEnabled && screenRecording ? 680 : 440, frame.height - 32)
        panel.setFrame(NSRect(x: frame.midX - width / 2, y: frame.midY - height / 2,
                              width: width, height: height), display: true)
        panel.orderFrontRegardless()
    }
}

struct SwitcherView: View {
    @ObservedObject var switcher: WindowSwitcher
    private let columns = [GridItem(.adaptive(minimum: 180, maximum: 260), spacing: 10)]

    var body: some View {
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("窗口切换").font(.title2.weight(.semibold))
                        Text("\(switcher.targets.count) 个窗口")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("⌘ Tab").font(.system(.callout, design: .monospaced)).padding(8)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                }
                if switcher.targets.indices.contains(switcher.selected) {
                    let target = switcher.targets[switcher.selected]
                    HStack(spacing: 20) {
                        if switcher.previewsEnabled && switcher.screenRecording {
                            WindowPreviewView(switcher: switcher, store: switcher.previews, target: target, large: true)
                                .frame(width: max(180, (geometry.size.width - 56) * 0.53), height: min(220, geometry.size.height * 0.34))
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 9) {
                                Image(nsImage: target.app.icon ?? NSImage()).resizable().aspectRatio(contentMode: .fit).frame(width: 28, height: 28)
                                Text(target.appName).font(.headline)
                            }
                            Text(target.title).font(.title3.weight(.medium)).lineLimit(3)
                            if target.minimized { Label("已最小化 · 切换时恢复", systemImage: "minus.rectangle").font(.caption).foregroundStyle(.secondary) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 10) {
                            ForEach(Array(switcher.targets.enumerated()), id: \.element.id) { index, target in
                                Button { switcher.choose(index) } label: {
                                    VStack(alignment: .leading, spacing: 8) {
                                        if switcher.previewsEnabled && switcher.screenRecording {
                                            WindowPreviewView(switcher: switcher, store: switcher.previews, target: target, large: false)
                                                .frame(height: 100)
                                        }
                                        HStack(spacing: 6) {
                                            Image(nsImage: target.app.icon ?? NSImage()).resizable().aspectRatio(contentMode: .fit).frame(width: 20, height: 20)
                                            Text(target.title).font(.callout.weight(.medium)).lineLimit(1)
                                            Spacer(minLength: 0)
                                            if index == switcher.selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
                                        }
                                        Text(target.appName + (target.minimized ? " · 已最小化" : (target.isWindow ? "" : " · 应用级备选")))
                                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(index == switcher.selected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(index == switcher.selected ? Color.accentColor : .clear, lineWidth: 2))
                                }.buttonStyle(.plain).id(index)
                                 .accessibilityLabel("\(target.appName)，\(target.title)，第 \(index + 1) 项")
                            }
                        }.padding(2)
                    }
                    .onAppear { proxy.scrollTo(switcher.selected, anchor: .center) }
                    .onChange(of: switcher.selected) { index in proxy.scrollTo(index, anchor: .center) }
                }
                Divider()
                Text("Tab 下一窗口  ·  Shift 反向  ·  松开 Command / Enter 确认  ·  Esc 取消")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.primary.opacity(0.13)))
        }.padding(6)
    }
}

private struct WindowPreviewView: View {
    @ObservedObject var switcher: WindowSwitcher
    @ObservedObject var store: WindowPreviewStore
    let target: SwitchTarget
    let large: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9).fill(Color.black.opacity(0.12))
            if let image = store.images[target.id] {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                    .accessibilityLabel("\(target.title)的窗口画面预览")
            } else {
                VStack(spacing: 7) {
                    Image(nsImage: target.app.icon ?? NSImage()).resizable().aspectRatio(contentMode: .fit)
                        .frame(width: large ? 42 : 28, height: large ? 42 : 28)
                    Text(placeholder).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .lineLimit(large ? 3 : 2)
                }.padding(10)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).clipShape(RoundedRectangle(cornerRadius: 9))
    }
    private var placeholder: String {
        if !target.isWindow { return "应用级备选" }
        if !switcher.previewsEnabled { return "窗口画面预览已关闭" }
        if !switcher.screenRecording { return "暂无预览" }
        if target.windowID == nil { return "此窗口暂无可用画面" }
        if !store.notice.isEmpty { return store.notice.hasPrefix("正在") ? "正在读取画面…" : "暂时无法预览" }
        if store.unavailable.contains(target.id) { return target.minimized ? "最小化窗口暂无画面" : "此窗口暂时无法预览" }
        return "正在读取画面…"
    }
}
