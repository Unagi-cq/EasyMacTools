import AppKit
import ApplicationServices
import Carbon
import Combine
import SwiftUI
import os

final class WindowSwitcher: ObservableObject {
    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: "switcherEnabled")
    @Published private(set) var trusted = AXIsProcessTrusted()
    @Published var depthCards = UserDefaults.standard.bool(forKey: "switcherDepthCards") {
        didSet { UserDefaults.standard.set(depthCards, forKey: "switcherDepthCards") }
    }
    let previews = WindowPreviewStore()
    @Published private(set) var previewsEnabled = UserDefaults.standard.object(forKey: "switcherPreviewsEnabled") as? Bool ?? true
    private var screenRecording: Bool { ScreenAccess.shared.allowed }
    private var screenSubscription: AnyCancellable?
    @Published private(set) var showMinimizedWindows = UserDefaults.standard.bool(forKey: "switcherShowMinimizedWindows")
    @Published private(set) var cardSize = SwitcherCardSize(rawValue: UserDefaults.standard.string(forKey: "switcherCardSize") ?? "") ?? .medium
    @Published private(set) var shortcutKeyCode: UInt32
    @Published private(set) var shortcutModifiers: UInt32
    @Published private(set) var isRecordingShortcut = false
    @Published private(set) var recordingNotice = ""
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
    var needsNativeTakeover: Bool {
        ShortcutFormat.needsNativeTakeover(keyCode: shortcutKeyCode, modifiers: shortcutModifiers)
    }
    private let log = Logger(subsystem: "com.unagi.macpulse", category: "Switching")
    @Published private(set) var lastShortcut: Date?
    var applicationPath: String { Bundle.main.bundleURL.path }
    @Published private(set) var listening = false
    @Published private(set) var targets: [SwitchTarget] = [] {
        didSet {
            abbreviatedTitles = Dictionary(grouping: targets, by: { $0.app.processIdentifier })
                .mapValues { SwitcherTitles.abbreviated($0.map(\.title)) }
        }
    }
    private(set) var abbreviatedTitles: [pid_t: [String: String]] = [:]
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
    private var windowRecency = WindowRecency()
    private let focusTracker = FocusedWindowTracker()
    private var cache: [SwitchTarget] = []
    private var excludedWindowIDs: Set<CGWindowID> = []
    private var minimizedWindowIDs: Set<CGWindowID> = []
    private var cgFallbackPIDs: Set<pid_t> = []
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
    private var focusRequest = 0
    private var pendingFocus: BlockOperation?
    private var timer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var scheduledRefresh: DispatchWorkItem?
    private var lastCatalogRefresh: ContinuousClock.Instant?
    private var staleCatalogTimer: Timer?
    private var registrationInProgress = false
    private var recordMonitor: Any?
    private var recordResignObserver: NSObjectProtocol?
    private var recordTimeout: DispatchWorkItem?
    private static let recordingLimit: TimeInterval = 15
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
        let shortcut = ShortcutFormat.load()
        shortcutKeyCode = shortcut.keyCode
        shortcutModifiers = shortcut.modifiers
        focusTracker.onFocus = { [weak self] id in
            guard let self else { return }
            self.windowRecency.recordFocus(id)
            // AX may finish after the live inventory. Correct only the automatic pick.
            if self.active, !self.selection.userMoved, self.windowRecency.pendingID == nil,
               self.targets.first?.id != id, self.targets.contains(where: { $0.id == id }) {
                self.reconcileTargets(self.targets)
            }
        }
        screenSubscription = ScreenAccess.shared.changes.sink { [weak self] in
            guard let self else { return }
            if self.active {
                self.updatePanelLayout()
                self.previews.begin(targets: self.targets, selected: self.selected, allowed: self.previewsEnabled && self.screenRecording)
            }
            self.invalidateCatalog()
            if self.enabled { self.refreshCatalog() }
        }
        setPermissionPolling(enabled)
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            if self.enabled && self.listening {
                _ = self.globalShortcut.reassertNativeReservation()
            }
            if self.enabled { self.checkPermissions() }
            self.updateFocusTracking()
            // Use activation as a cheap chance to notice windows opened inside
            // an app, at most every 5 s. Focus history does not need a full scan.
            self.scheduleCatalogRefresh(minimumAge: .seconds(5))
        })
        for name in [NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didUnhideApplicationNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.updateFocusTracking()
                self?.scheduleCatalogRefresh()
            })
        }
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self, self.enabled else { return }
            // Keep known window identities for the next keydown, but reject
            // inventory and AX replies captured on the outgoing desktop.
            self.generation += 1
            self.focusTracker.invalidateSample()
            self.updateFocusTracking()
            self.refreshCatalog()
            // A trackpad swipe between windows of the same app may produce
            // no app activation, and AX can still be empty on the first read.
            let desktopGeneration = self.generation
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(500)) { [weak self] in
                guard let self, self.enabled, self.generation == desktopGeneration else { return }
                self.updateFocusTracking()
                self.refreshCatalog()
            }
        })
        let staleTimer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            guard let self, !self.active else { return }
            if let last = self.lastCatalogRefresh, ContinuousClock.now - last < .seconds(30) { return }
            self.refreshCatalog()
        }
        staleTimer.tolerance = 10
        staleCatalogTimer = staleTimer
        RunLoop.main.add(staleTimer, forMode: .common)
        ShortcutTrace.write("EasyMacTools v\(AppInfo.version) started; AX trusted=\(trusted), screen recording=\(screenRecording)")
        globalShortcut.onKey = { [weak self] id in self?.handleShortcut(id) }
        quitObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            self?.uninstallShortcut(reason: "app terminating")
            ShortcutTrace.flush()
        }
        if enabled { updateFocusTracking(); retryShortcut(); refreshCatalog() }
        else { listenerDetail = "已关闭" }
    }

    deinit {
        focusTracker.stop()
        timer?.invalidate()
        scheduledRefresh?.cancel()
        staleCatalogTimer?.invalidate()
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        releaseTimer?.invalidate()
        previewTimer?.invalidate()
        maintenanceTimer?.invalidate()
        pendingFocus?.cancel()
        if let recordMonitor { NSEvent.removeMonitor(recordMonitor) }
        if let recordResignObserver { NotificationCenter.default.removeObserver(recordResignObserver) }
        recordTimeout?.cancel()
        if let quitObserver { NotificationCenter.default.removeObserver(quitObserver) }
        globalShortcut.stop()
    }

    // Permission state only matters to a running switcher. Settings re-checks on
    // appear, page change and app activation, so polling can stop while disabled.
    private func setPermissionPolling(_ on: Bool) {
        timer?.invalidate()
        timer = nil
        guard on else { return }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            self?.checkPermissions()
        }
        timer.tolerance = 0.5
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func setEnabled(_ value: Bool) {
        guard enabled != value else { return }
        enabled = value
        UserDefaults.standard.set(value, forKey: "switcherEnabled")
        setPermissionPolling(value)
        if value { checkPermissions(); updateFocusTracking(); retryShortcut(); refreshCatalog() }
        else {
            focusTracker.stop()
            windowRecency = WindowRecency()
            uninstallShortcut(reason: "user disabled switcher")
            listenerDetail = "已关闭"
        }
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

    func setShortcut(keyCode: UInt32, modifiers: UInt32) {
        if isRecordingShortcut { endShortcutRecording(restart: false) }
        guard keyCode != shortcutKeyCode || modifiers != shortcutModifiers else {
            if enabled { retryShortcut() }
            return
        }
        shortcutKeyCode = keyCode
        shortcutModifiers = modifiers
        UserDefaults.standard.set(Int(keyCode), forKey: "switcherKeyCode")
        UserDefaults.standard.set(Int(modifiers), forKey: "switcherModifiers")
        ShortcutTrace.write("shortcut changed to \(ShortcutFormat.describe(keyCode: keyCode, modifiers: modifiers))")
        guard enabled else { return }
        uninstallShortcut(reason: "shortcut changed")
        retryShortcut()
    }

    func beginShortcutRecording() {
        guard recordMonitor == nil else { return }
        isRecordingShortcut = true
        recordingNotice = ""
        // Release the existing global hotkey so recording the same combination
        // reaches this local monitor instead of opening the switcher.
        if listening { uninstallShortcut(reason: "recording shortcut") }
        recordMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Only the settings window records. Other windows of this app, such as
            // the menu-bar panel, keep receiving their keys.
            guard let self, event.window === SettingsWindow.shared.window else { return event }
            self.handleRecordedKey(event)
            return nil
        }
        // Recording must never leave the switcher unregistered. Leaving the app or
        // waiting too long cancels it and restores the previous shortcut.
        recordResignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.endShortcutRecording() }
        let timeout = DispatchWorkItem { [weak self] in self?.endShortcutRecording() }
        recordTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.recordingLimit, execute: timeout)
    }

    func endShortcutRecording(restart: Bool = true) {
        guard isRecordingShortcut else { return }
        if let monitor = recordMonitor { NSEvent.removeMonitor(monitor) }
        recordMonitor = nil
        if let recordResignObserver { NotificationCenter.default.removeObserver(recordResignObserver) }
        recordResignObserver = nil
        recordTimeout?.cancel()
        recordTimeout = nil
        isRecordingShortcut = false
        if restart, enabled { retryShortcut() }
    }

    private func handleRecordedKey(_ event: NSEvent) {
        let code = UInt32(event.keyCode)
        guard code != 53 else { endShortcutRecording(); return }  // Esc cancels
        guard !ShortcutFormat.isModifierKey(code) else { return }
        let carbon = ShortcutFormat.carbonModifiers(from: event.modifierFlags)
        guard ShortcutFormat.hasPrimaryModifier(carbon) else { return }
        if ShortcutFormat.isLeftOptionTab(keyCode: code, modifiers: carbon), !ShortcutFormat.leftOptionHeld() { return }
        let name = ShortcutFormat.describe(keyCode: code, modifiers: carbon)
        let screenshots = ScreenshotController.shared
        if code == screenshots.keyCode, carbon == screenshots.modifiers {
            recordingNotice = "\(name) 已配置给截图，请换一个组合"
            return
        }
        if let reason = ShortcutFormat.reservedReason(keyCode: code, modifiers: carbon) {
            recordingNotice = "\(name) 不可用：\(reason)。请换一个组合"
            return
        }
        if !ShortcutFormat.needsNativeTakeover(keyCode: code, modifiers: carbon) {
            let status = GlobalShortcut.probe(keyCode: code, modifiers: carbon)
            guard status == noErr else {
                recordingNotice = status == OSStatus(eventHotKeyExistsErr)
                    ? "\(name) 已被其他程序占用。请换一个组合"
                    : "系统不接受 \(name)（\(status)）。请换一个组合"
                ShortcutTrace.write("shortcut probe rejected status=\(status)")
                return
            }
        }
        setShortcut(keyCode: code, modifiers: carbon)
    }

    func requestScreenRecording() {
        guard !ScreenAccess.shared.refresh() else { checkPermissions(); return }
        finish(commit: false)
        ScreenAccess.shared.request()
        checkPermissions()
    }

    func requestAccessibility() {
        guard !AXIsProcessTrusted() else { checkPermissions(); return }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        checkPermissions()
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
        ScreenAccess.shared.refresh()
        let accessibilityChanged = trusted != axAvailable
        if accessibilityChanged {
            trusted = axAvailable
            updateFocusTracking()
            ShortcutTrace.write("AX process trust changed: \(axAvailable); Carbon remains \(listening ? "registered" : "unregistered")")
        }
        let inputAllowed = CGPreflightListenEventAccess()
        if inputMonitoring != inputAllowed { inputMonitoring = inputAllowed }
        if accessibilityChanged {
            invalidateCatalog()
            refreshCatalog()
        }
    }

    func retryShortcut() {
        guard !isRecordingShortcut else { return }
        // Registration changes only on launch, opt-in, or an explicit retry.
        // Privacy checks are independent of owning the Carbon hotkey.
        switch accessPolicy.registrationAction {
        case .stop, .idle: return
        case .maintain:
            _ = maintainShortcut()
            return
        case .start: break
        }
        guard !registrationInProgress else { return }
        registrationInProgress = true
        listenerDetail = "正在注册快捷键…"
        let keyCode = shortcutKeyCode
        let modifiers = shortcutModifiers
        let native = needsNativeTakeover
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let prepared = native ? GlobalShortcut.prepareLease() : nil
            DispatchQueue.main.async {
                guard let self else { prepared?.stop(); return }
                self.registrationInProgress = false
                // The user may have turned the switcher off while we waited.
                guard self.enabled, !self.isRecordingShortcut else { prepared?.stop(); return }
                guard self.shortcutKeyCode == keyCode, self.shortcutModifiers == modifiers else {
                    prepared?.stop()
                    self.retryShortcut()
                    return
                }
                self.listening = self.globalShortcut.start(with: prepared, keyCode: keyCode, modifiers: modifiers)
                self.listenerDetail = self.globalShortcut.detail
                ShortcutTrace.write("registration: \(self.listening) \(self.listenerDetail)")
                self.repairCount = self.globalShortcut.repairCount
                self.verificationDeadline = self.globalShortcut.requiresVerification
                    ? ContinuousClock.now.advanced(by: .seconds(30)) : nil
                if self.listening {
                    self.startMaintenance()
                    self.refreshCatalog()
                }
            }
        }
    }

    // Keep hotkey ownership independent of the overlay's lifetime. A new
    // foreground application must not unregister the shortcut.
    @discardableResult private func maintainShortcut() -> Bool {
        guard accessPolicy.acceptsShortcut else { return false }
        if let deadline = verificationDeadline, ContinuousClock.now >= deadline {
            uninstallShortcut(reason: "shortcut delivery not confirmed before deadline")
            listenerDetail = "30 秒内未收到快捷键 · 已释放注册，可重试"
            return false
        }
        if let failure = globalShortcut.maintain() {
            log.error("Stopping shortcut: \(failure, privacy: .public)")
            ShortcutTrace.write("maintenance failed: \(failure)")
            uninstallShortcut(reason: failure)
            listenerDetail = failure + " · 可重试快捷键"
            return false
        }
        if repairCount != globalShortcut.repairCount { repairCount = globalShortcut.repairCount }
        return true
    }

    private func startMaintenance() {
        maintenanceTimer?.invalidate()
        // App activation already reasserts the reservation (see init). This timer only
        // catches changes that arrive without an activation, such as a Dock restart.
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            _ = self?.maintainShortcut()
        }
        timer.tolerance = 0.5
        maintenanceTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func uninstallShortcut(reason: String) {
        ShortcutTrace.write("stopping shortcut; reason=\(reason)")
        maintenanceTimer?.invalidate()
        maintenanceTimer = nil
        finish(commit: false)
        selection.invalidate()
        windowRecency.expectFocus(nil)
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
        cgFallbackPIDs = []
        windowInventoryDetail = "正在读取窗口"
    }

    // Coalesce bursts of workspace notifications into one inventory scan. A caller
    // can skip the scan when the cache is younger than minimumAge.
    private func scheduleCatalogRefresh(after delay: TimeInterval = 0.5, minimumAge: Duration? = nil) {
        guard enabled else { return }
        if let minimumAge, let last = lastCatalogRefresh, ContinuousClock.now - last < minimumAge { return }
        scheduledRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.scheduledRefresh = nil
            self?.refreshCatalog()
        }
        scheduledRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func refreshCatalog() {
        guard enabled, !cacheRefreshInProgress else { return }
        lastCatalogRefresh = ContinuousClock.now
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
                    minimizedWindowIDs: result.minimizedWindowIDs, includeAXOnly: true, cgFallbackPIDs: result.cgFallbackPIDs)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.cacheRefreshInProgress = false
                guard self.enabled else { return }
                guard self.generation == version else {
                    self.refreshCatalog()
                    return
                }

                self.cache = WindowCatalog.retainingSpaceWindows(result.targets, from: self.cache)
                self.excludedWindowIDs = result.excludedWindowIDs
                self.minimizedWindowIDs = result.minimizedWindowIDs
                self.cgFallbackPIDs = result.cgFallbackPIDs
                let detail = result.windowCount > 0
                    ? "已读取 \(result.windowCount) 个可切换窗口"
                    : "当前没有可切换窗口"
                if self.windowInventoryDetail != detail { self.windowInventoryDetail = detail }
                let trace = "window inventory: \(result.windowCount) windows, \(result.appFallbackCount) app fallbacks, AX status=\(result.statusSummary), remoteOrderedOut=\(result.orderedOutCount)"
                if trace != self.lastInventoryTrace {
                    self.lastInventoryTrace = trace
                    ShortcutTrace.write(trace)
                }

                guard self.active else { return }
                if let session, let live, self.selection.revision == session {
                    self.reconcileTargets(WindowCatalog.retainingSpaceWindows(live, from: self.cache))
                } else {
                    // An idle snapshot can finish after the overlay opens.
                    // Verify AX-only entries specifically for the current session.
                    self.refreshCatalog()
                }
            }
        }
    }

    private func updateFocusTracking() {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        focusTracker.follow(enabled && trusted && front != ProcessInfo.processInfo.processIdentifier ? front : nil)
    }

    private func orderedTargets(_ snapshot: [SwitchTarget], frontPID: pid_t?) -> (targets: [SwitchTarget], current: String?) {
        let focused = focusTracker.identity(for: frontPID)
        let foreground = snapshot.filter {
            $0.app.processIdentifier == frontPID && $0.otherSpace != true && !$0.minimized
        }.map(\.id)
        let current = windowRecency.currentWindow(focused: focused, foreground: foreground,
                                                  available: Set(snapshot.map(\.id)))
        let byID = Dictionary(snapshot.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let order = windowRecency.order(snapshot.map(\.id), current: current)
        return (order.compactMap { byID[$0] }, current)
    }

    private func initialTargets() -> (targets: [SwitchTarget], current: String?) {
        // Keydown stays on the main thread. Reuse Space data from the background
        // inventory; the live refresh started right after the panel appears corrects it.
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        updateFocusTracking()
        let snapshot = WindowCatalog.quickTargets(apps: NSWorkspace.shared.runningApplications, cached: cache,
            frontPID: frontPID, includeMinimized: showMinimizedWindows,
            excludedWindowIDs: excludedWindowIDs, minimizedWindowIDs: minimizedWindowIDs, checkSpaces: false,
            cgFallbackPIDs: trusted ? cgFallbackPIDs : nil)
        return orderedTargets(snapshot, frontPID: frontPID)
    }

    private func reconcileTargets(_ fresh: [SwitchTarget]) {
        let live = orderedTargets(fresh, frontPID: NSWorkspace.shared.frontmostApplication?.processIdentifier)
        let byID = Dictionary(live.targets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard let order = selection.refresh(previous: targets.map(\.id), ranked: live.targets.map(\.id),
                                            current: live.current) else {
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
        if id == 1 {
            globalShortcut.confirmDelivery()
            listenerDetail = globalShortcut.detail
            verificationDeadline = nil
            shortcutCount += 1
            lastShortcut = Date()
            ShortcutTrace.write("accepted hotkey #\(shortcutCount); AX trusted=\(trusted)")
            if !active {
                let initial = initialTargets()
                targets = initial.targets
                ShortcutTrace.write("initial window snapshot: \(targets.count) targets")
                // An empty cache means no inventory has finished yet. Nothing can be preferred.
                let known = Set(cache.map(\.id)).union(windowRecency.focusedIDs)
                selection.begin(count: targets.count,
                                verified: known.isEmpty ? nil : targets.map { known.contains($0.id) },
                                skippingCurrent: initial.current != nil)
                guard !targets.isEmpty || trusted else { lastSwitchResult = "没有可切换窗口"; return }
                selected = selection.index
                active = true
                releaseGate = ModifierReleaseGate()
                lastSwitchResult = targets.isEmpty ? "正在查找窗口…" : "正在选择窗口"
                // Poll only while a switch is active. This keeps modifier release
                // independent of event tap creation and Secure Input restrictions.
                let timer = Timer(timeInterval: 0.025, repeats: true) { [weak self] _ in
                    guard let self, self.active else { return }
                    if self.releaseGate.observe(commandDown: self.modifiersHeld) {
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
                selection.cycle(count: targets.count)
                selected = selection.index
            }
        }
    }

    // A switch commits when every modifier of the recorded chord is released.
    // Key state backs the flag reads so a key physically held reads true even if
    // the flags lag behind (Secure Input, app activation, etc.).
    private var modifiersHeld: Bool {
        if ShortcutFormat.isLeftOptionTab(keyCode: shortcutKeyCode, modifiers: shortcutModifiers) {
            return ShortcutFormat.leftOptionHeld()
        }
        let flags = CGEventSource.flagsState(.combinedSessionState)
            .union(CGEventSource.flagsState(.hidSystemState))
        if shortcutModifiers & UInt32(cmdKey) != 0,
           flags.contains(.maskCommand) || CGEventSource.keyState(.hidSystemState, key: 55)
           || CGEventSource.keyState(.hidSystemState, key: 54) { return true }
        if shortcutModifiers & UInt32(shiftKey) != 0,
           flags.contains(.maskShift) || CGEventSource.keyState(.hidSystemState, key: 56)
           || CGEventSource.keyState(.hidSystemState, key: 60) { return true }
        if shortcutModifiers & UInt32(optionKey) != 0,
           flags.contains(.maskAlternate) || CGEventSource.keyState(.hidSystemState, key: 58)
           || CGEventSource.keyState(.hidSystemState, key: 61) { return true }
        if shortcutModifiers & UInt32(controlKey) != 0,
           flags.contains(.maskControl) || CGEventSource.keyState(.hidSystemState, key: 59)
           || CGEventSource.keyState(.hidSystemState, key: 62) { return true }
        return false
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
        panel?.orderOut(nil)
        if let target { scheduleFocus(target) }
        targets = []
    }

    private func cancelPendingFocus() {
        focusRequest += 1
        pendingFocus?.cancel()
        pendingFocus = nil
    }

    private func scheduleFocus(_ target: SwitchTarget) {
        // Opening the overlay again must not abort an in-progress Space
        // transition. Only a newer committed choice supersedes this request.
        cancelPendingFocus()
        let request = focusRequest
        focusTracker.invalidateSample()
        windowRecency.expectFocus(target.isWindow ? target.id : nil, acrossSpaces: target.otherSpace == true)
        let work = BlockOperation()
        work.addExecutionBlock { [weak self, weak work] in
            guard let work, !work.isCancelled else { return }
            let result = WindowCatalog.focus(target, shouldContinue: { !work.isCancelled })
            DispatchQueue.main.async { [weak self] in
                guard let self, self.focusRequest == request, self.accessPolicy.acceptsShortcut else { return }
                self.pendingFocus = nil
                let success = result.reachedTargetSpace != false && (result.activated || result.focusedStatus == 0)
                self.windowRecency.activationFinished(success: success)
                self.focusTracker.invalidateSample()
                // Start the AX grace period after the Space transition, not
                // when the request was queued. A failed switch gets no grace.
                if self.windowRecency.pendingID != nil {
                    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(400)) { [weak self] in
                        guard let self, self.focusRequest == request, self.windowRecency.pendingID != nil else { return }
                        self.windowRecency.expectFocus(nil)
                        self.focusTracker.invalidateSample()
                        self.updateFocusTracking()
                    }
                }
                ShortcutTrace.write("focus result: \(result.trace)")
                self.lastSwitchResult = result.message
                // Refresh the actual focused window even for applications
                // that do not implement the AX focus-change notification.
                self.updateFocusTracking()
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
                      abbreviatedTitles: switcher.abbreviatedTitles,
                      images: previews.images, unavailable: previews.unavailable, notice: previews.notice,
                      emptyMessage: switcher.lastSwitchResult, depthCards: switcher.depthCards, choose: switcher.choose)
    }
}

struct SwitcherGrid: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    let layout: SwitcherPanelLayout
    let targets: [SwitchTarget]
    let selected: Int
    let abbreviatedTitles: [pid_t: [String: String]]
    let images: [String: NSImage]
    let unavailable: Set<String>
    let notice: String
    let emptyMessage: String
    var depthCards = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let choose: (String) -> Void

    private var selectedID: String? {
        targets.indices.contains(selected) ? targets[selected].id : nil
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        VStack(spacing: 0) {
            if targets.isEmpty {
                Text(emptyMessage.isEmpty ? "没有可切换窗口" : emptyMessage)
                    .font(.system(size: 15, weight: .medium))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVGrid(columns: columns, alignment: .leading, spacing: SwitcherPanelLayout.cardSpacing) {
                            ForEach(Array(targets.enumerated()), id: \.element.id) { index, target in
                                card(target, number: index + 1, selected: target.id == selectedID)
                            }
                        }
                        .padding(SwitcherPanelLayout.gridPadding)
                    }
                    .onAppear { centerSelection(using: proxy) }
                    .onChange(of: selectedID) { _ in centerSelection(using: proxy) }
                    .onChange(of: layout) { _ in centerSelection(using: proxy) }
                }
                if layout.selectionHeight > 0, targets.indices.contains(selected) {
                    Text(verbatim: targets[selected].title)
                        .font(.system(size: 14, weight: .medium))
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, SwitcherPanelLayout.gridPadding)
                        .padding(.bottom, 8)
                        .frame(height: layout.selectionHeight)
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
        .accessibilityHint("重复按下设置的快捷键循环选择，松开修饰键确认")
    }

    private var columns: [GridItem] {
        Array(repeating: GridItem(.fixed(layout.cardWidth), spacing: SwitcherPanelLayout.cardSpacing), count: layout.columnCount)
    }

    private func centerSelection(using proxy: ScrollViewProxy) {
        guard layout.scrolls, let selectedID else { return }
        proxy.scrollTo(selectedID)
    }

    private func card(_ target: SwitchTarget, number: Int, selected: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14)
        let status = status(for: target)
        return Button { choose(target.id) } label: {
            VStack(alignment: .leading, spacing: layout.showsPreviews ? SwitcherPanelLayout.titleSpacing : 5) {
                HStack(spacing: 9) {
                    appIcon(target, size: min(30, max(19, layout.cardWidth / 13)))
                    ViewThatFits(in: .horizontal) {
                        Text(verbatim: target.title).fixedSize()
                        if let short = abbreviatedTitles[target.app.processIdentifier]?[target.title] {
                            Text(verbatim: short).truncationMode(.tail)
                        } else {
                            Text(verbatim: target.title).truncationMode(.middle)
                        }
                    }
                    .font(.system(size: min(22, max(13, layout.cardWidth / 19 + 4)), weight: .semibold))
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    if depthCards, let display = displayNumber(target) {
                        Label(String(display), systemImage: "display").font(.caption2).fixedSize()
                    }
                    numberBadge(number, selected: selected)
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
        .overlay(alignment: .top) {
            if depthCards && selected {
                CatFace(mood: .normal).frame(width: 26, height: 14).offset(y: -10)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .scaleEffect(!depthCards || reduceMotion || selected ? 1 : 0.91)
        .rotation3DEffect(.degrees(!depthCards || reduceMotion || selected ? 0 : number <= self.selected ? 15 : -15),
                          axis: (x: 0, y: 1, z: 0), perspective: 0.55)
        .shadow(color: .black.opacity(depthCards && selected ? 0.24 : 0), radius: 5, y: 4)
        .animation(depthCards && !reduceMotion ? .spring(response: 0.24, dampingFraction: 0.84) : nil, value: self.selected)
        .id(target.id)
        .help(target.title)
        .accessibilityLabel(status.map { "窗口 \(number)，\(target.appName)，\(target.title)，\($0.title)" } ?? "窗口 \(number)，\(target.appName)，\(target.title)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func displayNumber(_ target: SwitchTarget) -> Int? {
        let screens = NSScreen.screens
        guard screens.count > 1, let bounds = target.bounds, let primary = screens.first else { return nil }
        let point = CGPoint(x: bounds.midX, y: primary.frame.maxY - bounds.midY)
        return screens.firstIndex { $0.frame.contains(point) }.map { $0 + 1 }
    }

    private func numberBadge(_ number: Int, selected: Bool) -> some View {
        let tint = Color(nsColor: .systemBlue)
        return Text("\(number)")
            .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
            .foregroundStyle(selected ? tint : Color.secondary)
            .padding(.horizontal, 5)
            .frame(minWidth: 20, minHeight: 20)
            .background(selected ? tint.opacity(colorScheme == .dark ? 0.22 : 0.13) : Color.primary.opacity(0.07), in: Capsule())
            .fixedSize()
            .accessibilityHidden(true)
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
