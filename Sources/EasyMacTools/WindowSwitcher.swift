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
    @Published private(set) var cardSize = SwitcherCardSize(rawValue: UserDefaults.standard.string(forKey: "switcherCardSize") ?? "") ?? .medium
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
    @Published private(set) var panelLayout = SwitcherPanelLayout(visibleSize: CGSize(width: 900, height: 600),
                                                                 windowCount: 0, showsPreviews: false)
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
    private var minimizedWindowIDs: Set<CGWindowID> = []
    private var cacheRefreshInProgress = false
    private var generation = 0
    private var active = false
    private let globalShortcut = GlobalShortcut()
    private var previewTimer: Timer?
    private var releaseTimer: Timer?
    private var releaseGate = ModifierReleaseGate()
    private var maintenanceTimer: Timer?
    private var quitObserver: NSObjectProtocol?
    private var verificationDeadline: ContinuousClock.Instant?
    private var pendingFocus: BlockOperation?
    private var timer: Timer?
    private var workspaceObserver: NSObjectProtocol?
    private var panel: NSPanel?
    private let queue = DispatchQueue(label: "com.unagi.easymactools.windows", qos: .userInitiated)
    private let focusQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.unagi.easymactools.focus"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    init() {
        timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            self?.checkPermissions()
            self?.refreshCatalog()
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            if self.enabled && self.listening {
                _ = self.globalShortcut.reassertNativeReservation()
            }
            self.checkPermissions()
            self.refreshCatalog()
        }
        ShortcutTrace.write("EasyMacTools v\(AppInfo.version) started; AX trusted=\(trusted), screen recording=\(screenRecording)")
        globalShortcut.onKey = { [weak self] id in self?.handleShortcut(id) }
        quitObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            self?.uninstallShortcut(reason: "app terminating")
            ShortcutTrace.flush()
        }
        if enabled { retryShortcut(); refreshCatalog() }
        else { listenerDetail = "已关闭" }
    }

    deinit {
        timer?.invalidate()
        if let workspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver) }
        releaseTimer?.invalidate()
        previewTimer?.invalidate()
        maintenanceTimer?.invalidate()
        pendingFocus?.cancel()
        if let quitObserver { NotificationCenter.default.removeObserver(quitObserver) }
        globalShortcut.stop()
    }

    func setEnabled(_ value: Bool) {
        guard enabled != value else { return }
        enabled = value
        UserDefaults.standard.set(value, forKey: "switcherEnabled")
        if value { retryShortcut(); refreshCatalog() }
        else { uninstallShortcut(reason: "user disabled switcher"); listenerDetail = "已关闭" }
    }

    func setPreviewsEnabled(_ value: Bool) {
        previewsEnabled = value
        UserDefaults.standard.set(value, forKey: "switcherPreviewsEnabled")
        if active {
            updatePanelLayout()
            previews.begin(targets: targets, selected: selected, allowed: value && screenRecording)
        } else { previews.cancel() }
    }

    func setCardSize(_ size: SwitcherCardSize) {
        guard cardSize != size else { return }
        cardSize = size
        UserDefaults.standard.set(size.rawValue, forKey: "switcherCardSize")
        if active { updatePanelLayout() }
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
        checkPermissions()
    }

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
            if active {
                updatePanelLayout()
                previews.begin(targets: targets, selected: selected, allowed: previewsEnabled && screenAllowed)
            }
        }
        let inputAllowed = CGPreflightListenEventAccess()
        if inputMonitoring != inputAllowed { inputMonitoring = inputAllowed }
        if accessibilityChanged || screenRecordingChanged {
            invalidateCatalog()
            refreshCatalog()
        }
    }

    func retryShortcut() {
        // Registration changes only on launch, opt-in, or an explicit retry.
        // Privacy checks are independent of owning the Carbon hotkey.
        switch accessPolicy.registrationAction {
        case .stop, .idle: return
        case .maintain:
            _ = maintainShortcut()
            return
        case .start: break
        }
        listening = globalShortcut.start()
        listenerDetail = globalShortcut.detail
        ShortcutTrace.write("registration: \(listening) \(listenerDetail)")
        repairCount = globalShortcut.repairCount
        verificationDeadline = globalShortcut.requiresVerification ? ContinuousClock.now.advanced(by: .seconds(30)) : nil
        if listening { startMaintenance() }
    }

    // Keep hotkey ownership independent of the overlay's lifetime. A new
    // foreground application must not unregister the shortcut.
    @discardableResult private func maintainShortcut() -> Bool {
        guard accessPolicy.acceptsShortcut else { return false }
        if let deadline = verificationDeadline, ContinuousClock.now >= deadline {
            uninstallShortcut(reason: "shortcut delivery not confirmed before deadline")
            listenerDetail = "30 秒内未收到 Cmd+Tab · 已恢复原生切换器，可重试快捷键"
            return false
        }
        if let failure = globalShortcut.maintain() {
            log.error("Stopping shortcut: \(failure, privacy: .public)")
            ShortcutTrace.write("maintenance failed: \(failure)")
            uninstallShortcut(reason: failure)
            listenerDetail = failure + " · 已尝试恢复原生切换器，可重试快捷键"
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
        selection.invalidate()
        cancelPendingFocus()
        globalShortcut.stop()
        verificationDeadline = nil
        invalidateCatalog()
        listening = false
    }

    private func invalidateCatalog() {
        generation += 1
        cache = []
        excludedWindowIDs = []
        minimizedWindowIDs = []
        windowInventoryDetail = "正在读取窗口"
    }

    private func refreshCatalog() {
        guard enabled, !cacheRefreshInProgress else { return }
        cacheRefreshInProgress = true
        let version = generation
        let session = active ? selection.revision : nil
        let apps = NSWorkspace.shared.runningApplications
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let includeMinimized = showMinimizedWindows
        queue.async { [weak self] in
            let result = WindowCatalog.collect(apps: apps, frontPID: front, includeMinimized: includeMinimized)
            // Recheck CG after the slower AX scan so closed CG windows cannot
            // return from the first snapshot. Both reads stay off the UI thread.
            let live = session.map { _ in
                WindowCatalog.quickTargets(apps: apps, cached: result.targets, frontPID: front,
                    includeMinimized: includeMinimized, excludedWindowIDs: result.excludedWindowIDs,
                    minimizedWindowIDs: result.minimizedWindowIDs, includeAXOnly: true)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.cacheRefreshInProgress = false
                guard self.enabled else { return }
                guard self.generation == version else {
                    self.refreshCatalog()
                    return
                }

                self.cache = result.targets
                self.excludedWindowIDs = result.excludedWindowIDs
                self.minimizedWindowIDs = result.minimizedWindowIDs
                let detail = result.windowCount > 0
                    ? "已读取 \(result.windowCount) 个可切换窗口"
                    : "当前没有可切换窗口"
                if self.windowInventoryDetail != detail { self.windowInventoryDetail = detail }
                let trace = "window inventory: \(result.windowCount) windows, \(result.appFallbackCount) app fallbacks, AX status=\(result.statusSummary)"
                if trace != self.lastInventoryTrace {
                    self.lastInventoryTrace = trace
                    ShortcutTrace.write(trace)
                }

                guard self.active else { return }
                if let session, let live, self.selection.revision == session {
                    self.reconcileTargets(live)
                } else {
                    // An idle snapshot can finish after the overlay opens.
                    // Verify AX-only entries specifically for the current session.
                    self.refreshCatalog()
                }
            }
        }
    }

    private func initialTargets() -> [SwitchTarget] {
        WindowCatalog.quickTargets(apps: NSWorkspace.shared.runningApplications, cached: cache,
            frontPID: NSWorkspace.shared.frontmostApplication?.processIdentifier, includeMinimized: showMinimizedWindows,
            excludedWindowIDs: excludedWindowIDs, minimizedWindowIDs: minimizedWindowIDs)
    }

    private func reconcileTargets(_ fresh: [SwitchTarget]) {
        let byID = Dictionary(fresh.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard let order = selection.reconcile(previous: targets.map(\.id), fresh: fresh.map(\.id)) else {
            finish(commit: false)
            lastSwitchResult = "选中的窗口已不可用，已取消切换"
            return
        }
        let previousWindowIDs = Set(targets.compactMap(\.windowID))
        targets = order.compactMap { byID[$0] }
        selected = selection.index
        if targets.isEmpty { lastSwitchResult = "没有可切换窗口" }
        updatePanelLayout()
        if previewsEnabled, screenRecording, targets.contains(where: { target in
            target.windowID.map { !previousWindowIDs.contains($0) } ?? false
        }) {
            previews.begin(targets: targets, selected: selected, allowed: true)
        }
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
                cancelPendingFocus()
                targets = initialTargets()
                ShortcutTrace.write("initial window snapshot: \(targets.count) targets")
                selection.begin(count: targets.count, reverse: id == 2)
                guard !targets.isEmpty || trusted else { lastSwitchResult = "没有可切换窗口"; return }
                selected = selection.index
                active = true
                releaseGate = ModifierReleaseGate()
                lastSwitchResult = targets.isEmpty ? "正在查找窗口…" : "正在选择窗口"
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
                refreshCatalog()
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

    func choose(_ targetID: String) {
        guard active, let index = targets.firstIndex(where: { $0.id == targetID }) else { return }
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
        if let target { scheduleFocus(target) }
        targets = []
    }

    private func cancelPendingFocus() {
        pendingFocus?.cancel()
        pendingFocus = nil
    }

    private func scheduleFocus(_ target: SwitchTarget) {
        let session = selection.revision
        let work = BlockOperation()
        work.addExecutionBlock { [weak self, weak work] in
            guard let work, !work.isCancelled else { return }
            let result = WindowCatalog.focus(target, shouldContinue: { !work.isCancelled })
            DispatchQueue.main.async { [weak self] in
                guard let self, self.selection.revision == session, self.accessPolicy.acceptsShortcut else { return }
                self.pendingFocus = nil
                ShortcutTrace.write("focus result: \(result.trace)")
                self.lastSwitchResult = result.message
                _ = self.globalShortcut.reassertNativeReservation()
                _ = self.maintainShortcut()
            }
        }
        pendingFocus = work
        focusQueue.addOperation(work)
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
            newPanel.contentView = NSHostingView(rootView: SwitcherView(switcher: self, previews: previews))
            panel = newPanel
        }
        let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) })
            ?? NSScreen.main
        updatePanelLayout(on: screen)
        ShortcutTrace.write("switcher panel: grid, \(targets.count) windows, \(panelLayout.columnCount) columns, size=\(cardSize.rawValue), previews=\(panelLayout.showsPreviews)")
        panel?.orderFrontRegardless()
    }

    private func updatePanelLayout(on screen: NSScreen? = nil) {
        guard let panel else { return }
        let frame = (screen ?? panel.screen ?? NSScreen.main)?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 900, height: 600)
        let layout = SwitcherPanelLayout(visibleSize: frame.size, windowCount: targets.count,
                                         showsPreviews: previewsEnabled && screenRecording, size: cardSize)
        if panelLayout != layout { panelLayout = layout }
        let size = layout.panelSize
        let bounds = CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2,
                            width: size.width, height: size.height)
        if panel.frame != bounds { panel.setFrame(bounds, display: true) }
    }
}

struct SwitcherView: View {
    @ObservedObject var switcher: WindowSwitcher
    @ObservedObject var previews: WindowPreviewStore

    var body: some View {
        SwitcherGrid(layout: switcher.panelLayout, targets: switcher.targets, selected: switcher.selected,
                      images: previews.images, unavailable: previews.unavailable, notice: previews.notice,
                      emptyMessage: switcher.lastSwitchResult, choose: switcher.choose)
    }
}

struct SwitcherGrid: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    let layout: SwitcherPanelLayout
    let targets: [SwitchTarget]
    let selected: Int
    let images: [String: NSImage]
    let unavailable: Set<String>
    let notice: String
    let emptyMessage: String
    let choose: (String) -> Void

    private var selectedID: String? {
        targets.indices.contains(selected) ? targets[selected].id : nil
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        Group {
            if targets.isEmpty {
                Text(emptyMessage.isEmpty ? "没有可切换窗口" : emptyMessage)
                    .font(.system(size: 15, weight: .medium))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVGrid(columns: columns, alignment: .leading, spacing: SwitcherPanelLayout.cardSpacing) {
                            ForEach(targets) { target in
                                card(target, selected: target.id == selectedID)
                            }
                        }
                        .padding(SwitcherPanelLayout.gridPadding)
                    }
                    .onAppear { centerSelection(using: proxy) }
                    .onChange(of: selectedID) { _ in centerSelection(using: proxy) }
                    .onChange(of: layout) { _ in centerSelection(using: proxy) }
                }
            }
        }
        .frame(width: layout.panelSize.width - 2 * SwitcherPanelLayout.shadowInset,
               height: layout.panelSize.height - 2 * SwitcherPanelLayout.shadowInset)
        .foregroundStyle(.primary)
        .clipShape(shape)
        .modifier(SwitcherBackground(shape: shape, reduceTransparency: reduceTransparency))
        .padding(SwitcherPanelLayout.shadowInset)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("窗口切换，共 \(targets.count) 个窗口")
        .accessibilityHint("按 Tab 切换，松开 Command 确认，按 Esc 取消")
    }

    private var columns: [GridItem] {
        Array(repeating: GridItem(.fixed(layout.cardWidth), spacing: SwitcherPanelLayout.cardSpacing), count: layout.columnCount)
    }

    private func centerSelection(using proxy: ScrollViewProxy) {
        guard layout.scrolls, let selectedID else { return }
        proxy.scrollTo(selectedID)
    }

    private func card(_ target: SwitchTarget, selected: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14)
        let status = status(for: target)
        return Button { choose(target.id) } label: {
            VStack(alignment: .leading, spacing: layout.showsPreviews ? SwitcherPanelLayout.titleSpacing : 5) {
                HStack(spacing: 9) {
                    appIcon(target, size: min(30, max(19, layout.cardWidth / 13)))
                    Text(target.title)
                        .font(.system(size: min(22, max(13, layout.cardWidth / 19 + 4)), weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(height: SwitcherPanelLayout.titleHeight)
                if layout.showsPreviews {
                    preview(target, status: status)
                } else if let status {
                    badge(status)
                }
            }
            .padding(SwitcherPanelLayout.cardPadding)
            .frame(width: layout.cardWidth, height: layout.cardHeight, alignment: .leading)
            .background(selected ? Color(nsColor: .systemBlue).opacity(colorScheme == .dark ? 0.24 : 0.14)
                                 : Color.primary.opacity(0.055), in: shape)
            .overlay {
                shape.strokeBorder(selected ? Color(nsColor: .systemBlue) : .clear, lineWidth: 3)
                    .allowsHitTesting(false)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .id(target.id)
        .help(target.title)
        .accessibilityLabel(status.map { "\(target.appName)，\(target.title)，\($0.title)" } ?? "\(target.appName)，\(target.title)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func preview(_ target: SwitchTarget, status: Badge?) -> some View {
        ZStack {
            Color.primary.opacity(0.09)
            if let image = images[target.id] {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                VStack(spacing: 9) {
                    appIcon(target, size: 40)
                    Text(placeholder(for: target))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(10)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: layout.previewHeight)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(alignment: .bottomTrailing) {
            if let status { badge(status).padding(8) }
        }
        .accessibilityHidden(true)
    }

    private func appIcon(_ target: SwitchTarget, size: CGFloat) -> some View {
        Group {
            if let icon = target.app.icon {
                Image(nsImage: icon).resizable().scaledToFit()
            } else {
                Image(systemName: "macwindow").font(.system(size: size * 0.74))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private struct Badge {
        let title: String
        let symbol: String
    }

    private func status(for target: SwitchTarget) -> Badge? {
        if target.minimized { return Badge(title: "已最小化", symbol: "minus") }
        if target.app.isHidden { return Badge(title: "已隐藏", symbol: "eye.slash") }
        if target.otherSpace == true { return Badge(title: "其他桌面", symbol: "square.grid.2x2") }
        return nil
    }

    private func badge(_ status: Badge) -> some View {
        Label(status.title, systemImage: status.symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color(red: 0.11, green: 0.15, blue: 0.24).opacity(0.95), in: RoundedRectangle(cornerRadius: 7))
    }

    private func placeholder(for target: SwitchTarget) -> String {
        if target.windowID == nil || unavailable.contains(target.id) { return "暂无窗口画面" }
        if !notice.isEmpty && !notice.hasPrefix("正在") { return "暂时无法预览" }
        return "正在读取画面…"
    }
}

private struct SwitcherBackground: ViewModifier {
    let shape: RoundedRectangle
    let reduceTransparency: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(Color(nsColor: .windowBackgroundColor), in: shape)
                .overlay { shape.strokeBorder(.primary.opacity(0.18)).allowsHitTesting(false) }
        } else {
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                content.glassEffect(.regular, in: shape)
            } else {
                material(content)
            }
            #else
            material(content)
            #endif
        }
    }

    private func material(_ content: Content) -> some View {
        content.background(.regularMaterial, in: shape)
            .overlay { shape.strokeBorder(.primary.opacity(0.14)).allowsHitTesting(false) }
    }
}
