import AppKit
import SwiftUI

// Opt-in WindowServer test. Events stay within this process. Captured pixels
// are discarded on cancellation, never saved or copied to the clipboard.
@MainActor
func exerciseSelection() {
    let controller = ScreenshotController()
    func waitFor(line: Int = #line, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(6)
        while !condition(), Date() < deadline {
            // This test runs inside an application timer. Dispatch pending AppKit
            // activation and focus events while waiting for panel transitions.
            if let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.02),
                                           inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
        }
        precondition(condition(), "Timed out waiting for screenshot UI at \(line), key=\(String(describing: NSApp.keyWindow?.contentView)), status=\(controller.notice), active=\(NSApp.isActive), panels=\(panels().map { $0.title })")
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
    // Use actual accessory windows in a separate process so our own panels
    // remain excluded and WindowServer determines the real stacking order.
    let fixture = Process()
    fixture.executableURL = Bundle.main.executableURL
    fixture.arguments = ["--window-fixture"]
    let commands = Pipe()
    fixture.standardInput = commands
    try! fixture.run()
    defer { commands.fileHandleForWriting.closeFile() }
    func fixtureFrame(_ screen: NSScreen) -> CGRect {
        CGRect(x: screen.frame.midX - 160, y: screen.visibleFrame.minY + 12, width: 320, height: 180)
    }
    for screen in NSScreen.screens {
        let area = fixtureFrame(screen)
        waitFor { ScreenshotWindowSelection.current().targets.contains { $0.bounds == area } }
        let center = CGPoint(x: area.midX, y: area.midY)
        for drag in [false, true] {
            controller.begin()
            waitFor { NSApp.keyWindow?.contentView is ScreenshotSelectionView }
            guard let overlay = panels().first(where: { $0.screen === screen }) else {
                fatalError("No overlay on display")
            }
            if !drag {
                commands.fileHandleForWriting.write(Data([1]))
                let small = CGRect(x: center.x - 44, y: center.y - 24, width: 88, height: 48)
                waitFor {
                    mouse(.mouseMoved, center, in: overlay)
                    return (overlay.contentView as? ScreenshotSelectionView)?.hovered ==
                        small.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
                }
                commands.fileHandleForWriting.write(Data([0]))
                waitFor {
                    mouse(.mouseMoved, center, in: overlay)
                    return (overlay.contentView as? ScreenshotSelectionView)?.hovered ==
                        area.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
                }
                print("PASS: live accessory panel and newly opened 88 × 48 floating window")
            }
            mouse(.mouseMoved, center, in: overlay)
            overlay.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            precondition(NSWindow.windowNumber(at: center, belowWindowWithWindowNumber: 0) == overlay.windowNumber,
                         "Highlighted pixels must not pass clicks to the underlying app")
            let end = drag ? CGPoint(x: center.x + 120, y: center.y + 60) : center
            mouse(.leftMouseDown, center, in: overlay)
            if drag { mouse(.leftMouseDragged, end, in: overlay) }
            mouse(.leftMouseUp, end, in: overlay)
            waitFor { controller.image != nil && NSApp.keyWindow?.contentView is NSHostingView<ScreenshotActions> }
            let toolbar = NSApp.keyWindow!
            precondition(!toolbar.styleMask.contains(.titled) && toolbar.frame.size == ScreenshotActions.size)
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
            if drag {
                NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function],
                                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: toolbar.windowNumber,
                                                context: nil, characters: "\u{f706}", charactersIgnoringModifiers: "\u{f706}",
                                                isARepeat: false, keyCode: 99)!)
                waitFor { !controller.busy && panels().count == 1 && controller.pinBytes.count == 1 }
                let pin = panels()[0]
                precondition(pin.frame == expected && !pin.styleMask.contains(.titled))
                let point = CGPoint(x: expected.midX, y: expected.midY)
                NSApp.sendEvent(NSEvent.mouseEvent(with: .leftMouseDown, location: pin.convertPoint(fromScreen: point),
                                                  modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: pin.windowNumber, context: nil, eventNumber: 0,
                                                  clickCount: 2, pressure: 1)!)
                waitFor { panels().isEmpty && controller.pinBytes.isEmpty }
                print("PASS: F3 pins exactly at selection and double click releases the pin")
                continue
            }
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
if CommandLine.arguments.contains("--window-fixture") {
    var fixtures: [NSPanel] = []
    var smallPanels: [NSPanel] = []
    for screen in NSScreen.screens {
        let center = CGPoint(x: screen.frame.midX, y: screen.visibleFrame.minY + 102)
        for size in [CGSize(width: 320, height: 180), CGSize(width: 88, height: 48)] {
            let rect = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                              width: size.width, height: size.height)
            let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.hidesOnDeactivate = false
            panel.level = .floating
            if size.width == 320 { fixtures.append(panel); panel.orderFrontRegardless() }
            else { smallPanels.append(panel) }
        }
    }
    FileHandle.standardInput.readabilityHandler = { input in
        let data = input.availableData
        DispatchQueue.main.async {
            guard let command = data.last else { exit(0) }
            for panel in smallPanels {
                if command == 1 { panel.orderFrontRegardless() } else { panel.orderOut(nil) }
            }
        }
    }
    NSApp.run()
    exit(0)
}
guard CGPreflightScreenCaptureAccess() else {
    fputs("Screen Recording access is required for the desktop interaction test.\n", stderr)
    exit(1)
}
Timer.scheduledTimer(withTimeInterval: 0.1, repeats: false) { _ in
    MainActor.assumeIsolated { exerciseSelection() }
    exit(0)
}
NSApp.run()
