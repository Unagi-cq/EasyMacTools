import SwiftUI
import AppKit
import Security

enum AppInfo {
    static let name = "EasyMacTools"
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev" }
    static let isAdHocSigned: Bool = {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var information: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, [], &information) == errSecSuccess,
              let flags = (information as? [String: Any])?[kSecCodeInfoFlags as String] as? NSNumber else { return false }
        return SecCodeSignatureFlags(rawValue: flags.uint32Value).contains(.adhoc)
    }()
}

struct EasyMacToolsApp: App {
    @StateObject private var monitor: SystemMonitor
    @StateObject private var preferences: Preferences
    @StateObject private var switcher = WindowSwitcher()

    init() {
        let preferences = Preferences()
        _preferences = StateObject(wrappedValue: preferences)
        let monitor = SystemMonitor(preferences: preferences)
        _monitor = StateObject(wrappedValue: monitor)
        DispatchQueue.main.async {
            ScreenshotController.shared.start()
            DesktopCat.shared.start(preferences: preferences, monitor: monitor)
        }
    }

    var body: some Scene {
        MenuBarExtra {
            Dashboard(monitor: monitor, switcher: switcher, preferences: preferences)
        } label: {
            MenuLabel(monitor: monitor, preferences: preferences)
        }
        .menuBarExtraStyle(.window)
    }
}

func percent(_ value: Double?, decimals: Int = 0) -> String {
    value.map { String(format: "%.*f%%", decimals, $0 * 100) } ?? "—"
}
func gib(_ bytes: UInt64) -> String {
    String(format: "%.2f GB", Double(bytes) / 1_073_741_824)
}
func speed(_ bytes: Double?) -> String {
    guard let bytes else { return "—" }
    if bytes >= 1_000_000 { return String(format: "%.1f MB/s", bytes / 1_000_000) }
    return String(format: "%.1f KB/s", bytes / 1_000)
}

// Holds the last rendered menu-bar image. A reference type so body can update it
// without triggering another SwiftUI update.
final class MenuImageCache {
    struct Key: Equatable {
        let values: MenuLabel.Values
        let modules: [MonitorModule]
        let compact: Bool
        let showIcons: Bool
        let monospaced: Bool
    }
    var key: Key?
    var image: NSImage?
}

struct MenuLabel: View {
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var preferences: Preferences
    @State private var cache = MenuImageCache()

    var modules: [MonitorModule] { preferences.showMenuMetrics ? preferences.menuModules : [] }
    private var design: Font.Design { preferences.monospaced ? .monospaced : .default }
    // Keep the snapshot separate from layout so we can verify that changes
    // in values (including unavailable readings) never change the status-item size.
    struct Values: Equatable {
        let cpu: String
        let usedMemory: String
        let totalMemory: String
        let battery: String
        let upload: String
        let download: String
        let batterySymbol: String
    }

    private var values: Values {
        Values(cpu: percent(monitor.cpu, decimals: 1),
               usedMemory: monitor.memory.map { gib($0.used) } ?? "—",
               totalMemory: monitor.memory.map { gib($0.total) } ?? "—",
               battery: percent(monitor.battery?.fraction),
               upload: speed(monitor.network?.upload),
               download: speed(monitor.network?.download),
               batterySymbol: batterySymbol)
    }

    // MenuBarExtra bridges its label to an NSStatusItem. A composite HStack
    // can be reduced to its first supported label by that bridge. Render all
    // enabled modules into one intrinsic-sized template image instead.
    @MainActor var body: some View {
        let snapshot = values
        let key = MenuImageCache.Key(values: snapshot, modules: modules, compact: preferences.compact,
                                     showIcons: preferences.showIcons, monospaced: preferences.monospaced)
        // Samples publish history and detail fields the label never shows. Render
        // only when a visible string or layout setting actually changed.
        if cache.key != key {
            cache.image = renderedImage(values: snapshot)
            cache.key = key
        }
        return Image(nsImage: cache.image ?? NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: AppInfo.name) ?? NSImage(size: NSSize(width: 18, height: 18)))
            .renderingMode(.template)
            .accessibilityLabel(Text(verbatim: ([AppInfo.name] + modules.map(accessibleMetric)).joined(separator: "，")))
    }

    @MainActor func renderedImage(values snapshot: Values? = nil) -> NSImage? {
        let renderer = ImageRenderer(content: metrics(snapshot ?? values)
            .foregroundStyle(Color.black)
            .environment(\.colorScheme, .light))
        renderer.scale = 2
        let image = renderer.nsImage
        image?.isTemplate = true
        return image
    }

    private func metrics(_ values: Values) -> some View {
        HStack(spacing: preferences.compact ? 10 : 14) {
            if modules.isEmpty {
                Image(systemName: "waveform.path.ecg")
            } else {
                ForEach(modules) { module in metric(module, values: values) }
            }
        }
        .font(.system(size: preferences.compact ? 11.5 : 12.5, weight: .medium, design: design))
        .fixedSize(horizontal: true, vertical: true)
    }

    private func metric(_ module: MonitorModule, values: Values) -> some View {
        HStack(spacing: preferences.compact ? 5 : 7) {
            if preferences.showIcons {
                Image(systemName: module == .battery ? values.batterySymbol : module.symbol)
                    .font(.system(size: preferences.compact ? 11 : 12, weight: .semibold))
                    // Battery symbols have different intrinsic widths when
                    // charging or changing levels; reserve one icon slot.
                    .frame(width: module == .battery ? (preferences.compact ? 23 : 25) : (preferences.compact ? 15 : 17),
                           height: preferences.compact ? 14 : 16, alignment: .leading)
            }
            let showName = !preferences.showIcons || !preferences.compact
            switch module {
            case .cpu:
                fixedReading(showName ? "CPU \(values.cpu)" : values.cpu,
                             reference: showName ? "CPU 888.8%" : "888.8%")
            case .memory:
                if showName { Text("MEM") }
                stacked(values.usedMemory, values.totalMemory, reference: "888.88 GB")
            case .battery:
                fixedReading(showName ? "BAT \(values.battery)" : values.battery,
                             reference: showName ? "BAT 888%" : "888%")
            case .network:
                stacked(preferences.showIcons ? values.upload : "↑ \(values.upload)",
                        preferences.showIcons ? values.download : "↓ \(values.download)",
                        reference: preferences.showIcons ? "888.8 MB/s" : "↓ 888.8 MB/s")
            }
        }
    }

    // The hidden reference owns the layout, independent of the current reading.
    // An overlay cannot expand its parent; unusually long readings shrink to
    // fit the reserved slot instead of pushing neighboring modules sideways.
    private func fixedReading(_ text: String, reference: String) -> some View {
        Text(reference)
            .fixedSize(horizontal: true, vertical: true)
            .hidden()
            .overlay(alignment: .leading) {
                Text(text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
    }

    private func stacked(_ top: String, _ bottom: String, reference: String) -> some View {
        VStack(alignment: .leading, spacing: -1) {
            fixedReading(top, reference: reference)
            fixedReading(bottom, reference: reference)
        }
        .font(.system(size: 9, weight: .medium, design: design))
    }

    private var batterySymbol: String {
        guard let battery = monitor.battery, let fraction = battery.fraction else { return MonitorModule.battery.symbol }
        if battery.charging { return "battery.100percent.bolt" }
        switch fraction {
        case ..<0.125: return "battery.0percent"
        case ..<0.375: return "battery.25percent"
        case ..<0.625: return "battery.50percent"
        case ..<0.875: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    private func accessibleMetric(_ module: MonitorModule) -> String {
        let reading = values
        switch module {
        case .cpu: return "CPU 使用率 \(reading.cpu)"
        case .memory: return "内存已用 \(reading.usedMemory)，总计 \(reading.totalMemory)"
        case .battery: return "电池 \(reading.battery)"
        case .network: return "上传 \(reading.upload)，下载 \(reading.download)"
        }
    }
}

struct Dashboard: View {
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var switcher: WindowSwitcher
    @ObservedObject var preferences: Preferences

    @ObservedObject private var screenshots = ScreenshotController.shared

    // Explicitly measure the intrinsic content height. MenuBarExtra can propose
    // an unspecified vertical size, and a bare ScrollView has no useful ideal height.
    var heightLimit: CGFloat? = nil

    var body: some View {
        let visibleHeight = NSScreen.main?.visibleFrame.height ?? 900
        let maximumHeight = heightLimit ?? min(760, max(120, visibleHeight - 56))
        DashboardHeightLayout(maximumHeight: maximumHeight) {
            dashboardContent
                .fixedSize(horizontal: false, vertical: true)
                .hidden()
                .accessibilityHidden(true)
                .allowsHitTesting(false)
            ScrollView(.vertical) {
                dashboardContent.fixedSize(horizontal: false, vertical: true)
            }
        }
        .fixedSize(horizontal: true, vertical: true)
        .onAppear { switcher.checkPermissions() }
    }

    private var dashboardContent: some View {
        VStack(alignment: .leading, spacing: preferences.compact ? 8 : 12) {
            HStack(spacing: 8) {
                if preferences.catTheme {
                    CatFace(mood: CatMood.current(monitor)).frame(width: 58, height: 33)
                } else {
                    Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Color(red: 0.10, green: 0.40, blue: 0.48), in: RoundedRectangle(cornerRadius: 9))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(AppInfo.name).font(.headline)
                    Text("v\(AppInfo.version) · 系统监控").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Button { openSettings() } label: {
                    Image(systemName: "gearshape").font(.system(size: 15))
                }.buttonStyle(.borderless).help("偏好设置").accessibilityLabel("偏好设置")
                Button { NSApplication.shared.terminate(nil) } label: {
                    Image(systemName: "power").font(.system(size: 14))
                }.buttonStyle(.borderless).help("退出 EasyMacTools").accessibilityLabel("退出 EasyMacTools")
            }
            if preferences.catTheme {
                HStack {
                    Label(CatMood.current(monitor).title, systemImage: CatMood.current(monitor).symbol)
                    Spacer()
                    Toggle("桌面黑猫", isOn: $preferences.desktopCat).toggleStyle(.switch).controlSize(.small)
                }.font(.caption).padding(.horizontal, 5)
            }
            if preferences.dashboardModules.isEmpty {
                Text("尚未启用监控组件").foregroundStyle(.secondary).padding(12)
                Button("选择监控组件") { openSettings() }
            }
            ForEach(preferences.dashboardModules) { module in
                switch module {
                case .cpu: cpuCard
                case .memory: memoryCard
                case .battery: batteryCard
                case .network: networkCard
                }
            }
            HStack(spacing: 7) {
                Image(systemName: "macwindow.on.rectangle")
                Text("窗口切换").font(.subheadline.weight(.medium))
                Spacer()
                if switcher.enabled {
                    Text(switcher.listening ? "已启用" : "需检查").font(.caption)
                        .foregroundStyle(switcher.listening ? Color.green : Color.orange)
                }
                Toggle("", isOn: Binding(get: { switcher.enabled }, set: { switcher.setEnabled($0) }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                Button { openSettings(page: .switcher) } label: { Image(systemName: "chevron.right") }
                    .buttonStyle(.borderless).help("窗口切换器设置")
            }
            .padding(preferences.compact ? 8 : 10)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
            HStack(spacing: 7) {
                Image(systemName: "viewfinder")
                Text("区域截图").font(.subheadline.weight(.medium))
                Spacer()
                Button(screenshots.shortcutName) { screenshots.begin() }
                    .disabled(screenshots.busy)
                Button { openSettings(page: .screenshot) } label: { Image(systemName: "chevron.right") }
                    .buttonStyle(.borderless).help("截图设置")
            }
            .padding(preferences.compact ? 8 : 10)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
            HStack {
                Button("活动监视器") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
                }.buttonStyle(.plain).foregroundStyle(.secondary)
                Spacer()
                Circle().fill(.green).frame(width: 6, height: 6)
                Text("每 \(Int(monitor.interval)) 秒刷新").foregroundStyle(.secondary)
            }.font(.caption2)
        }
        .padding(preferences.compact ? 10 : 14).frame(width: 360)
        .background {
            if preferences.catTheme {
                LinearGradient(colors: [.yellow.opacity(0.22), .orange.opacity(0.035), .mint.opacity(0.13)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
    }

    private func openSettings(page: SettingsView.Page? = nil) {
        SettingsWindow.shared.show(preferences: preferences, switcher: switcher, page: page)
    }
    private var cpuCard: some View {
        card(.cpu, color: .teal) {
            Text(percent(monitor.cpu, decimals: 1)).font(.system(size: preferences.compact ? 20 : 23, weight: .semibold, design: .rounded)).monospacedDigit()
        } content: {
            if !preferences.catTheme { meter(monitor.cpu, color: .teal) }
            if preferences.showHistory && !preferences.catTheme { trend(monitor.cpuHistory, color: .teal) }
            details([
                ("系统", percent(monitor.cpuDetail?.system, decimals: 1)),
                ("用户", percent(monitor.cpuDetail?.user, decimals: 1)),
                ("Nice", percent(monitor.cpuDetail?.nice, decimals: 1))
            ])
        }
    }
    private var memoryCard: some View {
        card(.memory, color: .indigo) {
            Text(percent(monitor.memory?.utilization)).font(.system(size: preferences.compact ? 20 : 23, weight: .semibold, design: .rounded)).monospacedDigit()
        } content: {
            if !preferences.catTheme { meter(monitor.memory?.utilization, color: .indigo) }
            HStack {
                Text(monitor.memory.map { gib($0.used) } ?? "—").fontWeight(.medium)
                Text("已用").foregroundStyle(.secondary)
                Spacer()
                Text(monitor.memory.map { gib($0.available) } ?? "—").fontWeight(.medium)
                Text("可用").foregroundStyle(.secondary)
            }.font(.caption).monospacedDigit()
            if preferences.showHistory && !preferences.catTheme { trend(monitor.memoryHistory, color: .indigo) }
            details([
                ("缓存估算", monitor.memory.map { gib($0.cachedEstimate) } ?? "—"),
                ("App", monitor.memory.map { gib($0.application) } ?? "—"),
                ("联动", monitor.memory.map { gib($0.wired) } ?? "—"),
                ("压缩", monitor.memory.map { gib($0.compressed) } ?? "—")
            ])
        }
    }
    private var batteryCard: some View {
        card(.battery, color: .green) {
            Text(percent(monitor.battery?.fraction)).font(.system(size: preferences.compact ? 20 : 23, weight: .semibold, design: .rounded)).monospacedDigit()
        } content: {
            if let battery = monitor.battery {
                if !preferences.catTheme { meter(battery.fraction, color: .green) }
                details([
                    ("电源", battery.pluggedIn ? "适配器" : "电池"),
                    ("充电", battery.charging ? "充电中" : "未充电"),
                    (battery.charging ? "充满预计" : "剩余预计", battery.minutes.map { "\($0) 分钟" } ?? "—")
                ])
                if battery.cycleCount != nil || battery.capacityHealth != nil {
                    details([
                        ("循环次数", battery.cycleCount.map(String.init) ?? "—"),
                        ("容量健康估算", percent(battery.capacityHealth)),
                        ("最大容量", battery.fullCapacity.map { "\($0) mAh" } ?? "—")
                    ])
                }
            } else {
                Text("未检测到内置电池").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private var networkCard: some View {
        card(.network, color: .blue) {
            Text("实时速率").font(.caption).foregroundStyle(.secondary)
        } content: {
            details([("↑ 上传", speed(monitor.network?.upload)), ("↓ 下载", speed(monitor.network?.download))])
        }
    }

    private func card<T: View, C: View>(_ module: MonitorModule, color: Color,
                                       @ViewBuilder trailing: () -> T, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: preferences.compact ? 5 : 12) {
            HStack(spacing: 7) {
                if preferences.showIcons {
                    Image(systemName: module.symbol).foregroundStyle(color)
                        .frame(width: 22, height: 22)
                        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                }
                Text(module.title).font(.system(size: 13, weight: .semibold))
                Spacer()
                trailing()
            }
            if preferences.catTheme {
                CatInstrument(module: module, monitor: monitor, history: preferences.showHistory)
            }
            content()
        }
        .padding(preferences.compact ? 8 : 14)
        .background(preferences.catTheme ? Color(nsColor: .controlBackgroundColor).opacity(0.8) : Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.7))
    }

    private func details(_ items: [(String, String)]) -> some View {
        VStack(spacing: preferences.compact ? 4 : 8) {
            Divider()
            HStack(alignment: .top, spacing: 5) {
                ForEach(items.indices, id: \.self) { i in
                    VStack(alignment: .leading, spacing: preferences.compact ? 2 : 4) {
                        Text(items[i].0).font(.caption2).foregroundStyle(.secondary)
                        Text(items[i].1).font(.system(size: 12, weight: .medium, design: preferences.monospaced ? .monospaced : .default))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
    private func meter(_ value: Double?, color: Color) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.12))
                Capsule().fill(color).frame(width: geo.size.width * max(0, min(1, value ?? 0)))
            }
        }.frame(height: 5)
    }
    private func trend(_ values: [Double], color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HistoryGraph(values: values, color: color).frame(height: 30)
            Text("最近 \(Int(monitor.interval) * 60) 秒采样趋势").font(.caption2).foregroundStyle(.secondary)
        }
    }
}

// The first subview is an invisible, unbounded measurement of the exact
// dashboard; the second is the only visible and interactive scroll viewport.
struct DashboardHeightLayout: Layout {
    let maximumHeight: CGFloat
    private let width: CGFloat = 360

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let measurement = subviews.first else { return .zero }
        let natural = measurement.sizeThatFits(ProposedViewSize(width: width, height: nil))
        return CGSize(width: width, height: min(ceil(natural.height), maximumHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let origin = CGPoint(x: bounds.minX, y: bounds.minY)
        subviews[0].place(at: origin, anchor: .topLeading,
                          proposal: ProposedViewSize(width: width, height: nil))
        subviews[1].place(at: origin, anchor: .topLeading,
                          proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

struct HistoryGraph: View {
    let values: [Double]
    let color: Color
    var body: some View {
        Canvas { context, size in
            guard values.count > 1 else { return }
            let step = size.width / 59
            let points = values.enumerated().map { index, value in
                CGPoint(x: size.width - Double(values.count - 1 - index) * step,
                        y: size.height * (1 - max(0, min(1, value))))
            }
            var line = Path()
            line.addLines(points)
            var area = line
            area.addLine(to: CGPoint(x: points.last!.x, y: size.height))
            area.addLine(to: CGPoint(x: points.first!.x, y: size.height))
            area.closeSubpath()
            context.fill(area, with: .color(color.opacity(0.12)))
            context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }
        .accessibilityLabel("资源使用趋势")
    }
}
