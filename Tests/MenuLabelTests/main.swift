import AppKit
import SwiftUI
@main struct MenuRenderTest {
    @MainActor static func main() {
        let name = "com.unagi.easymactools.menu-test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = Preferences(defaults: defaults)
        let monitor = SystemMonitor(preferences: prefs)
        let label = MenuLabel(monitor: monitor, preferences: prefs)
        prefs.menuModules = [.cpu]
        precondition(label.modules == [.cpu])
        prefs.menuModules = MonitorModule.allCases
        precondition(label.modules == MonitorModule.allCases)
        prefs.menuModules = [.network, .cpu, .battery, .memory]
        precondition(label.modules == [.network, .cpu, .battery, .memory])
        prefs.showMenuMetrics = false
        precondition(label.modules.isEmpty)
        prefs.showMenuMetrics = true
        prefs.menuModules = []
        precondition(label.modules.isEmpty)
        print("PASS: menu label respects all enabled modules, order, and visibility")
        // SwiftUI ImageRenderer uses Metal. Hosted macOS virtual machines can
        // abort inside the graphics driver (rather than return an error).
        // Keep the view compiled and configuration checks active in headless CI.
        if CommandLine.arguments.contains("--configuration-only") {
            print("SKIP: GPU-backed menu image rendering on hosted CI; run on a physical Mac")
            return
        }
        prefs.menuModules = [.cpu]
        guard let one = label.renderedImage() else { fatalError("One-module image rendering failed") }
        prefs.menuModules = MonitorModule.allCases
        guard let all = label.renderedImage() else { fatalError("All-module image rendering failed") }
        print("One module:", one.size, "All modules:", all.size)
        precondition(all.size.width > one.size.width * 2)
        precondition(all.isTemplate)
        prefs.menuModules = []
        precondition(label.renderedImage() != nil)
        print("PASS: one composite template image includes all enabled modules and expands its width")

        let readings: [MenuLabel.Values] = [
            .init(cpu: "9.9%", usedMemory: "9.99 GB", totalMemory: "16.00 GB", battery: "9%",
                  upload: "9.9 KB/s", download: "0.0 KB/s", batterySymbol: "battery.0percent"),
            .init(cpu: "100.0%", usedMemory: "123.45 GB", totalMemory: "128.00 GB", battery: "100%",
                  upload: "999.9 KB/s", download: "9999.9 MB/s", batterySymbol: "battery.100percent.bolt"),
            .init(cpu: "—", usedMemory: "—", totalMemory: "—", battery: "—",
                  upload: "—", download: "—", batterySymbol: "battery.75percent")
        ]
        var cases = 0
        for compact in [true, false] {
            prefs.compact = compact
            for icons in [true, false] {
                prefs.showIcons = icons
                for monospaced in [true, false] {
                    prefs.monospaced = monospaced
                    for modules in MonitorModule.allCases.map({ [$0] }) + [MonitorModule.allCases] {
                        prefs.menuModules = modules
                        let images = readings.map { reading -> NSImage in
                            guard let image = label.renderedImage(values: reading) else {
                                fatalError("Fixture image rendering failed")
                            }
                            return image
                        }
                        precondition(images.allSatisfy { $0.size == images[0].size },
                                     "Menu size changed for \(modules), compact=\(compact), icons=\(icons), monospaced=\(monospaced): \(images.map(\.size))")
                        // A hidden sizing reference must not hide the real text.
                        // Without icons, all visible pixels come from text.
                        if !icons {
                            for image in images {
                                guard let data = image.tiffRepresentation,
                                      let bitmap = NSBitmapImageRep(data: data) else {
                                    fatalError("Fixture bitmap unavailable")
                                }
                                let hasInk = (0..<bitmap.pixelsHigh).contains { y in
                                    (0..<bitmap.pixelsWide).contains { x in
                                        (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1
                                    }
                                }
                                precondition(hasInk, "Fixed-width label rendered no text")
                            }
                        }
                        cases += 1
                    }
                }
            }
        }
        // Native macOS buttons need an AppKit hosting view: ImageRenderer can
        // return a correctly sized but entirely transparent bitmap for them.
        _ = NSApplication.shared
        let pin = ScreenshotPinnedView.makeView(image: NSImage(size: NSSize(width: 800, height: 8000)))
        pin.setFrameSize(NSSize(width: 320, height: 240))
        pin.layoutSubtreeIfNeeded()
        let clip = pin.contentView
        let canvas = pin.documentView as! ScreenshotPinnedCanvas
        clip.scroll(to: CGPoint(x: 120, y: 7200))
        let anchor = CGPoint(x: 200, y: 7350)
        canvas.setZoom(2, around: anchor)
        precondition(clip.bounds.origin == CGPoint(x: 320, y: 14550), "Zoom keeps the pixel under the cursor")
        canvas.setZoom(1, around: CGPoint(x: 400, y: 14700))
        precondition(clip.bounds.origin == CGPoint(x: 120, y: 7200), "Zooming back preserves scroll position")
        let center = clip.bounds.midY
        canvas.setZoom(1.5)
        precondition(abs(clip.bounds.midY - center * 1.5) <= 1, "Menu zoom preserves viewport center")
        canvas.setZoom(0.1)
        precondition(clip.bounds.minX == 0 && clip.bounds.maxY <= canvas.bounds.height, "Zoom out clamps to document")
        print("PASS: pinned image mouse and center zoom anchors near bottom and document bounds")

        let visible = NSScreen.main!.visibleFrame
        let tiny = NSImage(size: NSSize(width: 88, height: 36))
        let panel = ScreenshotPinnedView.makePanel(image: tiny, centeredAt: CGPoint(x: visible.midX, y: visible.midY), visible: visible)
        precondition(panel.frame.size == tiny.size && !panel.styleMask.contains(.titled))
        precondition(panel.hasShadow && panel.contentView?.layer?.borderWidth == 1)
        let document = (panel.contentView as! NSScrollView).documentView as! ScreenshotPinnedCanvas
        document.setZoom(0.5)
        precondition(panel.frame.size == CGSize(width: 44, height: 18) && document.frame.size == panel.frame.size)
        document.setZoom(2)
        precondition(panel.frame.size == CGSize(width: 176, height: 72) && document.frame.size == panel.frame.size)
        let doubleClick = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                             windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 2, pressure: 1)!
        precondition(document.menu(for: doubleClick)?.items.last?.title == "关闭贴图")
        panel.orderFrontRegardless()
        document.mouseDown(with: doubleClick)
        precondition(!panel.isVisible)
        print("PASS: borderless pin hugs small images, resizes on zoom and closes on double click")
        let screenshots = ScreenshotController(defaults: defaults)
        func toolbarBitmap<V: View>(_ content: V, size: CGSize) -> NSBitmapImageRep {
            let host = NSHostingView(rootView: content.environment(\.colorScheme, .light).background(Color.white))
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            host.setFrameSize(size)
            host.layoutSubtreeIfNeeded()
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { fatalError("Toolbar bitmap unavailable") }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let hasText = (0..<bitmap.pixelsHigh).contains { y in
                (0..<bitmap.pixelsWide).contains { x in
                    guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
                    return pixel.alphaComponent > 0.5 && pixel.redComponent < 0.5 && pixel.greenComponent < 0.5 && pixel.blueComponent < 0.5
                }
            }
            precondition(hasText, "Toolbar rendered no visible controls")
            window.contentView = nil
            return bitmap
        }
        let actionsBitmap = toolbarBitmap(ScreenshotActions(controller: screenshots), size: ScreenshotActions.size)
        try! actionsBitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/screenshot-actions-preview.png"))
        _ = toolbarBitmap(ScreenshotScrollToolbar(controller: screenshots), size: CGSize(width: 440, height: 104))
        print("PASS: screenshot action bars render at their expected sizes")

        print("PASS: \(cases) menu configurations keep identical image dimensions across short, long and unavailable readings")

    }
}
