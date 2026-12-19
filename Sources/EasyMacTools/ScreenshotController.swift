import AppKit
import Carbon
import Combine
import SwiftUI
import UniformTypeIdentifiers

struct ScreenshotShortcut {
    static let defaultKeyCode: UInt32 = 122 // F1, never changes the system Fn mode.
    static let functionKeys: Set<UInt32> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]
    static func invalidReason(code: UInt32, modifiers: UInt32) -> String? {
        if code == 53 || ShortcutFormat.isModifierKey(code) { return "请选择功能键或带修饰键的组合" }
        if !functionKeys.contains(code), !ShortcutFormat.hasPrimaryModifier(modifiers) { return "普通按键需要搭配 Cmd、Ctrl 或 Option" }
        if ShortcutFormat.needsNativeTakeover(keyCode: code, modifiers: modifiers) { return "Cmd + Tab 用于系统窗口切换" }
        return ShortcutFormat.reservedReason(keyCode: code, modifiers: modifiers)
    }
}

/// Main-thread owner of hotkeys, overlay windows and one bounded capture session.
final class ScreenshotController: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = ScreenshotController()
    @Published private(set) var enabled: Bool
    @Published private(set) var keyCode: UInt32
    @Published private(set) var modifiers: UInt32
    @Published private(set) var listening = false
    @Published private(set) var shortcutDetail = "尚未注册"
    @Published private(set) var isRecordingShortcut = false
    @Published private(set) var recordingNotice = ""
    @Published private(set) var exporting = false
    @Published private(set) var pinBytes = [ObjectIdentifier: Int]()
    var pinnedBytes: Int { pinBytes.values.reduce(0, +) }
    func showPins() { pinned.forEach { $0.orderFrontRegardless() } }
    func closePins() { pinned.forEach { $0.close() } }
    @Published private(set) var notice = ""
    @Published private(set) var image: NSImage?
    @Published private(set) var scrolling = false
    @Published private(set) var busy = false
    private var result: CGImage?
    private let defaults: UserDefaults
    private let probeShortcut: (UInt32, UInt32) -> OSStatus
    private let shortcut = GlobalShortcut(signature: 0x454D5353, allowShared: false) // EMSS
    private var overlays: [NSPanel] = []
    private var windowRefresh: Timer?
    private var resultPanel: NSPanel?
    private var toolbar: NSPanel?
    private var editor: NSPanel?
    private var studio: StudioSession?
    private var pinned: [NSPanel] = []
    private var selection: CGRect?
    private var selectedScreen: NSScreen?
    private var previousApp: NSRunningApplication?
    private var lastExternalApp: NSRunningApplication?
    private var activationObserver: NSObjectProtocol?
    private var capture: ScreenshotCapture?
    private var generation = 0
    private var monitors: [Any] = []
    private var recorder: Any?
    private var recordingTimeout: DispatchWorkItem?
    private var recordingObserver: NSObjectProtocol?
    private var observers: [NSObjectProtocol] = []
    private var started = false
    @Published private(set) var finishing = false
    private var scrollingResult: ScreenshotStitcher?

    init(defaults: UserDefaults = .standard,
         probeShortcut: @escaping (UInt32, UInt32) -> OSStatus = GlobalShortcut.probe) {
        self.probeShortcut = probeShortcut
        self.defaults = defaults
        enabled = defaults.object(forKey: "screenshotEnabled") as? Bool ?? true
        let code = (defaults.object(forKey: "screenshotKeyCode") as? NSNumber)?.uint32Value ?? ScreenshotShortcut.defaultKeyCode
        let mods = (defaults.object(forKey: "screenshotModifiers") as? NSNumber)?.uint32Value ?? 0
        if ScreenshotShortcut.invalidReason(code: code, modifiers: mods) == nil { keyCode = code; modifiers = mods }
        else { keyCode = ScreenshotShortcut.defaultKeyCode; modifiers = 0 }
        super.init()
        shortcut.onKey = { [weak self] _ in
            self?.shortcut.confirmDelivery()
            self?.begin()
        }
    }

    func start() {
        guard !started else { return }; started = true
        rememberExternalApp(NSWorkspace.shared.frontmostApplication)
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
            self?.rememberExternalApp(notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
        }
        retryShortcut()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            self?.cancel(); self?.shortcut.stop()
        })
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            ScreenAccess.shared.refresh()
        })
        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.busy else { return }
            self.cancel(); self.alert("显示器布局或缩放已改变，请重新选区。")
        })
    }

    func setEnabled(_ value: Bool) {
        endShortcutRecording(restart: false)
        enabled = value; defaults.set(value, forKey: "screenshotEnabled")
        if value { retryShortcut() }
        else { shortcut.stop(); listening = false; shortcutDetail = "已关闭"; cancel() }
    }

    func retryShortcut() {
        guard enabled, !isRecordingShortcut else { return }
        shortcut.stop()
        listening = shortcut.start(with: nil, keyCode: keyCode, modifiers: modifiers)
        shortcutDetail = listening ? "全局 \(shortcutName) 已注册" : "快捷键未能注册，可能已被占用。请更换组合或重试。"
        ShortcutTrace.write("screenshot hotkey: \(shortcutDetail)")
    }

    var shortcutName: String { ShortcutFormat.describe(keyCode: keyCode, modifiers: modifiers) }

    @discardableResult func setShortcut(code: UInt32, modifiers: UInt32) -> Bool {
        if let reason = ScreenshotShortcut.invalidReason(code: code, modifiers: modifiers) { recordingNotice = reason; return false }
        let switcher = ShortcutFormat.load(defaults: defaults)
        if code == switcher.keyCode, modifiers == switcher.modifiers {
            recordingNotice = "该组合已配置给窗口切换器，请换一个组合"; return false
        }
        // Release only this feature's chord. Never displace another registration.
        shortcut.stop(); listening = false
        let status = probeShortcut(code, modifiers)
        guard status == noErr else {
            recordingNotice = "该快捷键已被占用或系统不接受（\(status)），请换一个组合"
            if enabled, !isRecordingShortcut { retryShortcut() }
            return false
        }
        keyCode = code; self.modifiers = modifiers
        defaults.set(Int(code), forKey: "screenshotKeyCode")
        defaults.set(Int(modifiers), forKey: "screenshotModifiers")
        recordingNotice = ""
        endShortcutRecording(restart: false)
        if enabled { retryShortcut() }
        return true
    }

    func beginShortcutRecording() {
        guard !isRecordingShortcut else { return }
        shortcut.stop(); listening = false; recordingNotice = ""
        isRecordingShortcut = true
        recorder = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === SettingsWindow.shared.window else { return event }
            if event.keyCode == 53 { self.endShortcutRecording(); return nil }
            _ = self.setShortcut(code: UInt32(event.keyCode), modifiers: ShortcutFormat.carbonModifiers(from: event.modifierFlags))
            return nil
        }
        recordingObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: SettingsWindow.shared.window, queue: .main) { [weak self] _ in self?.endShortcutRecording() }
        let work = DispatchWorkItem { [weak self] in self?.endShortcutRecording() }
        recordingTimeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: work)
    }

    func endShortcutRecording(restart: Bool = true) {
        guard isRecordingShortcut else { return }
        if let recorder { NSEvent.removeMonitor(recorder) }; recorder = nil
        if let recordingObserver { NotificationCenter.default.removeObserver(recordingObserver) }; recordingObserver = nil
        recordingTimeout?.cancel(); recordingTimeout = nil
        isRecordingShortcut = false
        if restart, enabled { retryShortcut() }
    }

    func begin() {
        guard !isRecordingShortcut else { return }
        if busy {
            // Recover focus without losing an unsaved result or starting a second stream.
            if let panel = editor ?? toolbar ?? resultPanel {
                (panel.attachedSheet ?? panel).makeKeyAndOrderFront(nil)
            } else if selection == nil {
                focusSelection()
            }
            return
        }
        guard ScreenAccess.shared.refresh() else {
            alert("截图需要屏幕录制权限。请在偏好设置 → 截图中授权，必要时重启当前 App。")
            return
        }
        let frontmost = NSWorkspace.shared.frontmostApplication
        previousApp = frontmost?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? lastExternalApp : frontmost
        let windows = ScreenshotWindowSelection.current()
        busy = true; notice = "移动鼠标预选窗口 · 单击确认 / 拖动框选 · 右键或 Esc 取消"
        for screen in NSScreen.screens {
            let panel = ScreenshotPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = .screenSaver; panel.backgroundColor = .clear; panel.isOpaque = false
            panel.hasShadow = false
            panel.acceptsMouseMovedEvents = true
            panel.contentView = ScreenshotSelectionView(screen: screen, controller: self, windows: windows)
            overlays.append(panel)
        }
        // Share one snapshot across displays. Stop polling as soon as a region is chosen.
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] timer in
            guard let self, self.selection == nil, self.busy else { timer.invalidate(); return }
            let snapshot = ScreenshotWindowSelection.current()
            let point = NSEvent.mouseLocation
            for panel in self.overlays {
                (panel.contentView as? ScreenshotSelectionView)?.refresh(snapshot, at: point)
            }
        }
        windowRefresh = timer
        RunLoop.main.add(timer, forMode: .common)
        installSessionKeys()
        focusSelection()
    }

    private func focusSelection() {
        let mouse = NSEvent.mouseLocation
        let active = overlays.first { $0.frame.contains(mouse) } ?? overlays.first
        for panel in overlays where panel !== active { panel.orderFrontRegardless() }
        active?.makeKeyAndOrderFront(nil)
    }

    private func installSessionKeys() {
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.busy else { return event }
            if self.exporting { return event }
            if let editor = self.editor {
                guard event.window === editor, editor.attachedSheet == nil else { return event }
                let modifiers = ShortcutFormat.carbonModifiers(from: event.modifierFlags)
                switch (event.keyCode, modifiers) {
                case (53, 0): self.closeStudio()
                case (8, UInt32(cmdKey)), (36, 0): self.exportStudio(.copy)
                case (1, UInt32(cmdKey)): self.exportStudio(.save)
                case (99, 0): self.exportStudio(.pin)
                default: return event
                }
                return nil
            }
            // Save panels own their own Escape/Return actions.
            if self.resultPanel?.attachedSheet != nil || self.toolbar?.attachedSheet != nil { return event }
            if self.resultPanel != nil || self.toolbar != nil {
                guard event.window === self.resultPanel || event.window === self.toolbar else { return event }
            }
            if event.keyCode == 53 { self.cancelCurrentStep(); return nil }
            guard self.result != nil, !self.scrolling else { return event }
            let mods = ShortcutFormat.carbonModifiers(from: event.modifierFlags)
            if event.keyCode == 99, mods == 0 { self.pinImage(); return nil } // F3 in result only.
            if event.keyCode == 36, mods == 0 { self.copyImage(); return nil }
            if event.keyCode == 8, mods == UInt32(cmdKey) { self.copyImage(); return nil }
            if event.keyCode == 1, mods == UInt32(cmdKey) { self.saveImage(); return nil }
            return event
        }
        if let monitor { monitors.append(monitor) }
    }

    func selected(_ rect: CGRect, screen: NSScreen) {
        guard rect.width >= 24, rect.height >= 24 else { notice = "选区太小，请重新拖动（至少 24 × 24 点）"; return }
        windowRefresh?.invalidate(); windowRefresh = nil
        selection = rect.integral.intersection(screen.frame); selectedScreen = screen
        overlays.forEach { $0.close() }; overlays.removeAll()
        guard let selection else { return }
        let border = ScreenshotPanel(contentRect: selection.insetBy(dx: -2, dy: -2), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        border.level = .screenSaver; border.backgroundColor = .clear; border.isOpaque = false
        border.hasShadow = false; border.ignoresMouseEvents = true
        border.contentView = NSHostingView(rootView: Rectangle().stroke(Color.accentColor, lineWidth: 2).padding(1))
        overlays = [border]; border.orderFrontRegardless()
        startCapture(scrolling: false)
    }

    private func startCapture(scrolling: Bool) {
        guard let screen = selectedScreen, let selection,
              let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return }
        capture?.stop(); generation += 1
        let version = generation
        notice = scrolling ? "正在准备长截图…" : "正在读取选区…"
        let capture = ScreenshotCapture(scrolling: scrolling, continuing: scrollingResult) { [weak self] update in
            guard let self, self.generation == version, self.busy else { return }
            switch update {
            case let .image(image, text):
                self.setResult(image, scale: screen.backingScaleFactor)
                self.notice = text
                self.showResult()
            case let .notice(text): self.notice = text
            case let .finished(stitcher, message):
                if let stitcher {
                    self.scrollingResult = stitcher
                    self.setResult(stitcher.baseImage, scale: screen.backingScaleFactor)
                    self.notice = message ?? "长截图已完成 · \(stitcher.width) × \(stitcher.height) 像素"
                } else {
                    self.notice = message ?? "未收到滚动画面，已保留截图。"
                }
                self.returnToResult()
                if message != nil || stitcher == nil { self.outputError(self.notice) }
            case let .failed(text):
                self.cancel(); self.alert(text)
            }
        }
        self.capture = capture
        capture.start(screenID: id.uint32Value,
                      source: ScreenshotGeometry.sourceRect(selection: selection, screen: screen.frame), scale: screen.backingScaleFactor)
    }

    private func setResult(_ bitmap: CGImage, scale: CGFloat) {
        NotificationCenter.default.post(name: DesktopCat.captured, object: nil)
        result = bitmap
        image = NSImage(cgImage: bitmap, size: NSSize(width: CGFloat(bitmap.width) / scale,
                                                     height: CGFloat(bitmap.height) / scale))
    }

    func beginScrolling() {
        guard !exporting, let result, !scrolling else { return }
        guard result.height >= ScreenshotSignature.minimumHeight else {
            outputError("长截图选区至少需要 \(ScreenshotSignature.minimumHeight) 像素高，请重新选区。")
            return
        }
        scrolling = true
        let oldPanel = resultPanel; resultPanel = nil
        oldPanel?.delegate = nil; oldPanel?.close()
        toolbar?.close(); toolbar = nil
        // Restore the original app for wheel delivery; overlays and toolbar use
        // nonactivating panels and the selection border is mouse-transparent.
        previousApp?.activate(options: [])
        showToolbar()
        let handler: (NSEvent) -> Void = { [weak self] event in
            guard let self, let selection = self.selection,
                  selection.contains(NSEvent.mouseLocation), abs(event.scrollingDeltaY) > 0 else { return }
            self.capture?.wheel()
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel, handler: handler) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { event in handler(event); return event }) { monitors.append(local) }
        startCapture(scrolling: true)
    }

    func finishScrolling() {
        guard scrolling, !finishing, let capture else { return }
        finishing = true
        capture.finish()
    }

    func cancelCurrentStep() {
        guard scrolling, scrollingResult != nil else { cancel(); return }
        capture?.stop()
        notice = "已取消本次继续截图，已保留之前的长图。"
        returnToResult()
    }

    private func returnToResult() {
        capture = nil; generation += 1
        scrolling = false; finishing = false
        removeMonitors()
        installSessionKeys()
        toolbar?.close(); toolbar = nil
        showResult()
    }

    private func showToolbar(scrolling: Bool = true) {
        guard let screen = selectedScreen, let selection else { return }
        let size = scrolling ? CGSize(width: 440, height: 104) : ScreenshotActions.size
        let panel = ScreenshotPanel(contentRect: CGRect(origin: .zero, size: size),
                                    styleMask: scrolling ? [.titled, .nonactivatingPanel] : [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
        panel.level = .screenSaver
        panel.isFloatingPanel = true
        if scrolling {
            panel.title = "滚动长截图"
            panel.contentView = NSHostingView(rootView: ScreenshotScrollToolbar(controller: self))
        } else {
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.contentView = NSHostingView(rootView: ScreenshotActions(controller: self))
        }
        panel.setFrameOrigin(ScreenshotGeometry.toolbarOrigin(selection: selection, panel: panel.frame.size,
                                                             visible: screen.visibleFrame))
        toolbar = panel
        if scrolling { panel.orderFrontRegardless() }
        else { panel.makeKeyAndOrderFront(nil) }
    }

    private func showResult() {
        if let resultPanel { resultPanel.orderFrontRegardless(); return }
        guard let image else { return }
        if scrollingResult == nil, let selection {
            let panel = ScreenshotPanel(contentRect: selection, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = .floating
            panel.contentView = NSHostingView(rootView: Image(nsImage: image).resizable().interpolation(.high))
            panel.delegate = self; resultPanel = panel
            panel.orderFrontRegardless(); showToolbar(scrolling: false)
            return
        }
        let panel = ScreenshotPanel(contentRect: CGRect(x: 0, y: 0, width: 640, height: 500),
                                    styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        panel.title = "截图"; panel.level = .floating
        panel.minSize = NSSize(width: 280, height: 200)
        panel.contentView = NSHostingView(rootView: ScreenshotResultView(controller: self))
        panel.delegate = self
        center(panel, on: selectedScreen); resultPanel = panel
        NSApp.activate(ignoringOtherApps: true); panel.makeKeyAndOrderFront(nil)
    }

    func openStudio() {
        guard !exporting, editor == nil, let result, !scrolling else { return }
        let pins = pinned.compactMap { panel -> StudioSession.Pin? in
            guard let scroll = panel.contentView as? NSScrollView,
                  let canvas = scroll.documentView as? ScreenshotPinnedCanvas else { return nil }
            return StudioSession.Pin(id: ObjectIdentifier(panel), image: canvas.image)
        }
        let session = StudioSession(original: result, pins: pins)
        let panel = ScreenshotPanel(contentRect: CGRect(x: 0, y: 0, width: 750, height: 630),
                                    styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        panel.title = "截图美化"; panel.level = .floating
        panel.minSize = NSSize(width: 540, height: 500)
        panel.contentView = NSHostingView(rootView: StudioView(session: session, controller: self))
        panel.delegate = self
        studio = session; editor = panel
        toolbar?.orderOut(nil); resultPanel?.orderOut(nil)
        overlays.forEach { $0.orderOut(nil) }
        center(panel, on: selectedScreen)
        NSApp.activate(ignoringOtherApps: true); panel.makeKeyAndOrderFront(nil)
    }

    func closeStudio(restore: Bool = true) {
        guard let editor else { return }
        if exporting { generation += 1; exporting = false }
        self.editor = nil
        studio?.invalidate(); studio = nil
        editor.delegate = nil
        editor.contentView = nil
        editor.close()
        if restore {
            overlays.forEach { $0.orderFrontRegardless() }
            resultPanel?.orderFrontRegardless()
            (toolbar ?? resultPanel)?.makeKeyAndOrderFront(nil)
        }
    }

    enum StudioAction { case save, copy, pin }

    func exportStudio(_ action: StudioAction) {
        guard !exporting, let studio, !studio.rendering, editor?.attachedSheet == nil else { return }
        studio.refresh { [weak self] output in
            guard let self else { return }
            switch action {
            case .copy: self.copyImage(output)
            case .save: self.saveImage(output)
            case .pin:
                let scale = self.selectedScreen?.backingScaleFactor ?? 1
                let size = NSSize(width: CGFloat(output.width) / scale, height: CGFloat(output.height) / scale)
                self.pinImage(output, size: size)
            }
        }
    }

    private func outputError(_ message: String) {
        if let studio { studio.error = message; return }
        guard !message.isEmpty, let owner = toolbar ?? resultPanel else { return }
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "好")
        alert.beginSheetModal(for: owner)
    }

    func copyImage(_ edited: CGImage? = nil) {
        guard let result = edited ?? result else { return }
        exportPNG(result, to: nil)
    }

    private func exportPNG(_ bitmap: CGImage, to url: URL?) {
        guard !exporting else { return }
        exporting = true
        outputError("")
        let token = generation
        ScreenshotPNG.write(bitmap, to: url) { [weak self] outcome in
            guard let self, self.generation == token else { return }
            self.exporting = false
            switch outcome {
            case .failure(let error):
                self.outputError("导出失败：\(error.localizedDescription)")
            case .success(let data):
                if url == nil {
                    NSPasteboard.general.clearContents()
                    guard NSPasteboard.general.setData(data, forType: .png) else {
                        self.outputError("复制失败，请重试或保存到文件")
                        return
                    }
                }
                self.cancel()
            }
        }
    }

    func saveImage(_ edited: CGImage? = nil) {
        guard !exporting, let result = edited ?? result, let resultPanel,
              (editor ?? toolbar ?? resultPanel).attachedSheet == nil else { return }
        let token = generation
        let panel = NSSavePanel(); panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "截图-\(DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .medium).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-"))).png"
        panel.beginSheetModal(for: editor ?? toolbar ?? resultPanel) { [weak self] response in
            guard response == .OK, let url = panel.url, let self, self.generation == token else { return }
            self.exportPNG(result, to: url)
        }
    }

    func pinImage() {
        guard let result, let image else { return }
        pinImage(result, size: image.size)
    }

    private func pinImage(_ bitmap: CGImage, size: CGSize) {
        guard !exporting, let screen = selectedScreen else { return }
        let bytes = bitmap.bytesPerRow * bitmap.height
        guard PinBudget.accepts(count: pinned.count, used: pinnedBytes, adding: bytes) else {
            outputError("贴图已达上限（12 张或 256 MiB），请先关闭部分贴图。")
            return
        }
        let image = NSImage(cgImage: bitmap, size: size)
        let area = selection ?? screen.visibleFrame
        let panel = ScreenshotPinnedView.makePanel(image: image, centeredAt: CGPoint(x: area.midX, y: area.midY),
                                                    visible: screen.visibleFrame)
        panel.delegate = self
        pinned.append(panel)
        pinBytes[ObjectIdentifier(panel)] = bytes
        panel.orderFrontRegardless()
        cancel()
    }

    func windowWillClose(_ notification: Notification) {
        guard let panel = notification.object as? NSPanel else { return }
        if panel === editor { closeStudio() }
        else if panel === resultPanel { cancel() }
        else {
            studio?.remove(ObjectIdentifier(panel))
            pinBytes.removeValue(forKey: ObjectIdentifier(panel))
            pinned.removeAll { $0 === panel }
        }
    }

    private func center(_ panel: NSPanel, on screen: NSScreen?) {
        guard let screen else { panel.center(); return }
        let visible = screen.visibleFrame
        var size = panel.frame.size
        size.width = min(size.width, visible.width); size.height = min(size.height, visible.height)
        panel.setFrame(CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                              width: size.width, height: size.height), display: false)
    }

    private func removeMonitors() { monitors.forEach { NSEvent.removeMonitor($0) }; monitors.removeAll() }
    private func rememberExternalApp(_ app: NSRunningApplication?) {
        if let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier { lastExternalApp = app }
    }
    func cancel() {
        windowRefresh?.invalidate(); windowRefresh = nil
        closeStudio(restore: false)
        generation += 1; capture?.stop(); capture = nil
        removeMonitors()
        let panel = resultPanel; resultPanel = nil; panel?.delegate = nil; panel?.close()
        toolbar?.close(); toolbar = nil
        overlays.forEach { $0.close() }; overlays.removeAll()
        selection = nil; selectedScreen = nil; result = nil; image = nil; scrollingResult = nil
        scrolling = false; finishing = false; exporting = false; busy = false
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            previousApp?.activate(options: [])
        }
        previousApp = nil
    }

    private func alert(_ message: String) {
        let alert = NSAlert(); alert.messageText = "截图"; alert.informativeText = message
        alert.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true); alert.runModal()
    }

    deinit {
        shortcut.stop()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
    }
}
