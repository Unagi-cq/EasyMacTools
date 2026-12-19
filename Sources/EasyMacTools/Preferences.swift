import Foundation
import Combine

enum MonitorModule: String, CaseIterable, Identifiable {
    case cpu, memory, battery, network
    var id: String { rawValue }
    var title: String {
        switch self { case .cpu: return "CPU"; case .memory: return "内存"; case .battery: return "电池"; case .network: return "网络" }
    }
    var symbol: String {
        switch self { case .cpu: return "cpu"; case .memory: return "memorychip"; case .battery: return "battery.75percent"; case .network: return "arrow.up.arrow.down" }
    }
}

final class Preferences: ObservableObject {
    private let defaults: UserDefaults
    static let defaultMenu: [MonitorModule] = [.cpu, .memory]
    static let intervals: [Double] = [1, 2, 3, 5, 10]
    @Published var catTheme: Bool { didSet { defaults.set(catTheme, forKey: "catTheme") } }
    @Published var desktopCat: Bool { didSet { defaults.set(desktopCat, forKey: "desktopCat") } }
    @Published var catOpacity: Double { didSet { defaults.set(catOpacity, forKey: "catOpacity") } }
    @Published var catSize: Double { didSet { defaults.set(catSize, forKey: "catSize") } }
    @Published var catSnap: Bool { didSet { defaults.set(catSnap, forKey: "catSnap") } }
    @Published var showMenuMetrics: Bool { didSet { defaults.set(showMenuMetrics, forKey: "showMenuMetrics") } }
    @Published var showIcons: Bool { didSet { defaults.set(showIcons, forKey: "showIcons") } }
    @Published var compact: Bool { didSet { defaults.set(compact, forKey: "compact") } }
    @Published var monospaced: Bool { didSet { defaults.set(monospaced, forKey: "monospaced") } }
    @Published var showHistory: Bool { didSet { defaults.set(showHistory, forKey: "showHistory") } }
    @Published var interval: Double { didSet { defaults.set(interval, forKey: "refreshInterval") } }
    @Published var menuModules: [MonitorModule] { didSet { defaults.set(menuModules.map(\.rawValue), forKey: "menuModules") } }
    @Published var dashboardModules: [MonitorModule] { didSet { defaults.set(dashboardModules.map(\.rawValue), forKey: "dashboardModules") } }
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: ["showMenuMetrics": true, "showIcons": true, "compact": true,
                                     "monospaced": true, "showHistory": false, "refreshInterval": 1.0])
        catTheme = defaults.bool(forKey: "catTheme")
        desktopCat = defaults.bool(forKey: "desktopCat")
        catOpacity = min(1, max(0.3, defaults.object(forKey: "catOpacity") as? Double ?? 1))
        catSize = min(200, max(96, defaults.object(forKey: "catSize") as? Double ?? 136))
        catSnap = defaults.bool(forKey: "catSnap")
        showMenuMetrics = defaults.bool(forKey: "showMenuMetrics")
        showIcons = defaults.bool(forKey: "showIcons")
        compact = defaults.bool(forKey: "compact")
        monospaced = defaults.bool(forKey: "monospaced")
        showHistory = defaults.bool(forKey: "showHistory")
        let interval = defaults.double(forKey: "refreshInterval")
        self.interval = Self.intervals.contains(interval) ? interval : 1
        menuModules = Self.modules(defaults.stringArray(forKey: "menuModules"), fallback: Self.defaultMenu)
        dashboardModules = Self.modules(defaults.stringArray(forKey: "dashboardModules"), fallback: MonitorModule.allCases)
    }
    static func modules(_ values: [String]?, fallback: [MonitorModule]) -> [MonitorModule] {
        guard let values else { return fallback }
        var seen = Set<MonitorModule>()
        return values.compactMap(MonitorModule.init(rawValue:)).filter { seen.insert($0).inserted }
    }
    func reset() {
        showMenuMetrics = true; showIcons = true; compact = true; monospaced = true
        showHistory = false; interval = 1; catTheme = false
        menuModules = Self.defaultMenu; dashboardModules = MonitorModule.allCases
    }
}
