import AppKit

// Opt-in WindowServer test. Events stay within this process. Captured pixels
// are discarded on cancellation, never saved or copied to the clipboard.
@MainActor
func exerciseSelection() {
    let controller = ScreenshotController()
    func waitFor(_ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(3)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        precondition(condition(), "Timed out waiting for screenshot UI")
    }
    func mouse(_ type: NSEvent.EventType, _ point: CGPoint, in window: NSWindow) {
        let event = NSEvent.mouseEvent(with: type, location: window.convertPoint(fromScreen: point),
                                       modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                       clickCount: 1, pressure: 1)!
        NSApp.sendEvent(event)
    }
    func panels() -> [ScreenshotPanel] {
        NSApp.windows.compactMap { $0 as? ScreenshotPanel }.filter { $0.isVisible }
    }
    for screen in NSScreen.screens {
        let area = CGRect(x: screen.frame.midX - 160, y: screen.visibleFrame.minY + 12, width: 320, height: 180)
        let center = CGPoint(x: area.midX, y: area.midY)
        for drag in [false, true] {
            controller.begin()
            waitFor { NSApp.keyWindow?.contentView is ScreenshotSelectionView }
            guard let overlay = panels().first(where: { $0.screen === screen }) else {
                fatalError("No overlay on display")
            }
            // Give hover a known target even on an empty desktop.
            let primaryTop = NSScreen.screens[0].frame.maxY
            let record = WindowRecord(id: 1, pid: 1, title: "", bounds: CGRect(
                x: area.minX, y: primaryTop - area.maxY, width: area.width, height: area.height
            ), onScreen: true, rank: 0)
            let windows = ScreenshotWindowSelection(records: [record], primaryTop: primaryTop, excludedPID: 0, eligiblePIDs: [1])
            overlay.contentView = ScreenshotSelectionView(screen: screen, controller: controller, windows: windows)
            mouse(.mouseMoved, center, in: overlay)
            overlay.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            precondition(NSWindow.windowNumber(at: center, belowWindowWithWindowNumber: 0) == overlay.windowNumber,
                         "Highlighted pixels must not pass clicks to the underlying app")
            let end = drag ? CGPoint(x: center.x + 120, y: center.y + 60) : center
            mouse(.leftMouseDown, center, in: overlay)
            if drag { mouse(.leftMouseDragged, end, in: overlay) }
            mouse(.leftMouseUp, end, in: overlay)
            waitFor { controller.image != nil && NSApp.keyWindow?.title.hasPrefix("截图 ·") == true }
            let toolbar = NSApp.keyWindow!
            let expected = drag ? CGRect(origin: center, size: CGSize(width: 120, height: 60)) : area
            precondition(controller.image?.size == expected.size)
            precondition(!toolbar.frame.intersects(expected) && screen.visibleFrame.contains(toolbar.frame))
            precondition(panels().allSatisfy { !$0.hidesOnDeactivate })
            let saved = controller.image
            controller.openStudio()
            waitFor { NSApp.keyWindow?.title == "截图美化" }
            controller.begin()
            precondition(NSApp.keyWindow?.title == "截图美化")
            NSApp.keyWindow?.performClose(nil)
            waitFor { NSApp.keyWindow === toolbar }
            precondition(controller.image === saved)
            controller.begin()
            precondition(controller.image === saved && NSApp.keyWindow === toolbar)
            NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: toolbar.windowNumber,
                                            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                            isARepeat: false, keyCode: 53)!)
            waitFor { !controller.busy && panels().isEmpty }
        }
        print("PASS: hover hit testing, click, drag, toolbar placement, repeated activation and Esc on \(screen.frame)")
    }
    controller.begin()
    waitFor { NSApp.keyWindow?.contentView is ScreenshotSelectionView }
    mouse(.rightMouseDown, NSEvent.mouseLocation, in: NSApp.keyWindow!)
    waitFor { !controller.busy && panels().isEmpty }
    print("PASS: right-click cancellation")
}

_ = NSApplication.shared
NSApp.setActivationPolicy(.accessory)
guard CGPreflightScreenCaptureAccess() else {
    fputs("Screen Recording access is required for the desktop interaction test.\n", stderr)
    exit(1)
}
Timer.scheduledTimer(withTimeInterval: 0.1, repeats: false) { _ in
    MainActor.assumeIsolated { exerciseSelection() }
    exit(0)
}
NSApp.run()
