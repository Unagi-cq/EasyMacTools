import AppKit
import ApplicationServices

/// Opt-in diagnostic entry point. Records only permissions, display geometry and
/// frame dimensions, never screenshot pixels or window titles. Does not prompt.
enum ScreenshotDiagnostics {
    static func run(output: URL) {
        _ = NSApplication.shared
        var report: [String: Any] = [
            "screenRecording": CGPreflightScreenCaptureAccess(),
            "accessibility": AXIsProcessTrusted(),
            "displays": NSScreen.screens.map { screen -> [String: Any] in
                ["x": screen.frame.minX, "y": screen.frame.minY, "width": screen.frame.width,
                 "height": screen.frame.height, "scale": screen.backingScaleFactor]
            },
            "f1RegistrationProbe": GlobalShortcut.probe(keyCode: ScreenshotShortcut.defaultKeyCode, modifiers: 0)
        ]
        let windows = ScreenshotWindowSelection.current()
        report["windowPreselectionCount"] = windows.targets.count
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) {
            report["windowUnderPointer"] = windows.target(at: NSEvent.mouseLocation, on: screen.frame) != nil
        }
        if CGPreflightScreenCaptureAccess(), let screen = NSScreen.screens.first,
           let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            var finished = false
            let capture = ScreenshotCapture(scrolling: false) { update in
                switch update {
                case let .image(image, _):
                    report["capture"] = "passed"; report["pixelWidth"] = image.width; report["pixelHeight"] = image.height
                    finished = true
                case let .failed(message): report["capture"] = message; finished = true
                case .notice, .finished: break
                }
            }
            capture.start(screenID: id.uint32Value, source: CGRect(x: 40, y: 40, width: 64, height: 64), scale: screen.backingScaleFactor)
            let deadline = Date().addingTimeInterval(8)
            while !finished, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            capture.stop()
            if !finished { report["capture"] = "timeout" }
        } else { report["capture"] = "skipped: screen recording permission unavailable" }
        do {
            let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: output, options: .atomic)
        } catch { fputs("Screenshot diagnostics: \(error.localizedDescription)\n", stderr) }
    }
}
