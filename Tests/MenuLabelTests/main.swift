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
    }
}
