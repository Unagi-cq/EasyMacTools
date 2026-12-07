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
        print("PASS: \(cases) menu configurations keep identical image dimensions across short, long and unavailable readings")

    }
}
