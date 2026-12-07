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
