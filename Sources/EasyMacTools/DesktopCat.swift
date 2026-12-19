import SwiftUI
import AppKit
import Combine

enum CatMood: String {
    case normal, sleepy, busy, memory, charging, low, running, camera, resting
    static func resolve(cpu: Double?, memory: Double?, battery: Double?, charging: Bool,
                        pluggedIn: Bool, download: Double?, idle: Bool = false) -> Self {
        if !pluggedIn, let battery, battery < 0.2 { return .low }
        if (memory ?? 0) >= 0.85 { return .memory }
        if (cpu ?? 0) >= 0.8 { return .busy }
        if (download ?? 0) >= 10_000_000 { return .running }
        if charging { return .charging }
        if idle { return .resting }
        if let cpu, cpu < 0.1 { return .sleepy }
        return .normal
    }

    static func current(_ monitor: SystemMonitor, idle: Bool = false) -> Self {
        resolve(cpu: monitor.cpu, memory: monitor.memory?.utilization, battery: monitor.battery?.fraction,
                charging: monitor.battery?.charging == true, pluggedIn: monitor.battery?.pluggedIn == true,
                download: monitor.network?.download, idle: idle)
    }

    var title: String {
        switch self {
        case .normal: return "正在值班"
        case .sleepy: return "CPU 空闲，打个盹"
        case .resting: return "休息中"
        case .busy: return "CPU 繁忙"
        case .memory: return "内存占用较高"
        case .low: return "电量偏低"
        case .charging: return "正在充电"
        case .running: return "高速下载中"
        case .camera: return "截图完成"
        }
    }
    var symbol: String {
        switch self {
        case .normal: return "pawprint.fill"
        case .sleepy, .resting: return "zzz"
        case .busy: return "drop.fill"
        case .memory: return "doc.on.doc.fill"
        case .low: return "battery.25percent"
        case .charging: return "fish.fill"
        case .running: return "hare.fill"
        case .camera: return "camera.fill"
        }
    }
}

// The head is a pre-rendered Sculta mesh. Only the eyes and indicators change at runtime.
struct CatFace: View {
    let mood: CatMood
    var gaze = CGPoint.zero
    static let head: NSImage? = {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        guard let url = bundle.url(forResource: "CatHead", withExtension: "png") else { return nil }
        return NSImage(contentsOf: url)
    }()

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let sleeping = mood == .sleepy || mood == .resting
            ZStack {
                if let head = Self.head {
                    Image(nsImage: head).resizable()
                } else {
                    Image(nsImage: NSApp.applicationIconImage).resizable().scaledToFit()
                }
                ForEach([-1, 1], id: \.self) { side in
                    ZStack {
                        Ellipse().fill(Color(red: 1, green: 0.96, blue: 0.87))
                        if !sleeping {
                            Circle().fill(.black).frame(width: w * 0.109)
                                .overlay(alignment: .topTrailing) {
                                    Circle().fill(.white).frame(width: w * 0.03).padding(w * 0.01)
                                }
                                .offset(x: w * (gaze == .zero ? 0.034 : gaze.x * 0.052),
                                        y: w * (gaze == .zero ? -0.028 : gaze.y * 0.045))
                        }
                    }
                    .frame(width: w * (mood == .busy ? 0.29 : 0.25),
                           height: w * (sleeping ? 0.026 : mood == .low || mood == .memory ? 0.14 : 0.255))
                    .rotationEffect(.degrees(sleeping ? Double(side) * 8 : 0))
                    .offset(x: CGFloat(side) * w * 0.163, y: w * 0.076)
                }
            }.frame(width: w, height: geo.size.height)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(mood.title)
    }
}

struct CatInstrument: View {
    let module: MonitorModule
    @ObservedObject var monitor: SystemMonitor
    let history: Bool

    var body: some View {
        let cpu = module == .cpu
        let values = cpu ? monitor.cpuHistory : monitor.memoryHistory
        let useHistory = history && (cpu || module == .memory)
        VStack(spacing: 4) {
            Canvas { context, size in
                // Orthographic bars. The front, top and side use the same measured height.
                func bars(_ samples: [Double], y: CGFloat, height: CGFloat, color: Color) {
                    let step = (size.width - 4) / CGFloat(max(1, samples.count))
                    let dx = min(step * 0.32, 4)
                    for (i, sample) in samples.enumerated() {
                        let x = CGFloat(i) * step, w = step * 0.71
                        let h = max(1, min(1, sample) * (height - dx))
                        let rect = CGRect(x: x, y: y - h, width: w, height: h)
                        context.fill(Path(rect), with: .color(color))
                        func face(_ points: [CGPoint], tint: Color) {
                            var path = Path()
                            path.addLines(points); path.closeSubpath()
                            context.fill(path, with: .color(tint))
                        }
                        let a = CGPoint(x: x, y: y - h), b = CGPoint(x: x + w, y: y - h)
                        let c = CGPoint(x: b.x + dx, y: a.y - dx)
                        face([a,b,c,CGPoint(x: x + dx, y: c.y)], tint: color.opacity(0.53))
                        face([b,c,CGPoint(x: c.x, y: y - dx),CGPoint(x: b.x, y: y)], tint: color.opacity(0.75))
                    }
                }
                if useHistory {
                    bars(Array(repeating: 0, count: max(0, 60 - values.count)) + values,
                         y: size.height, height: size.height, color: cpu ? .teal : .indigo)
                } else if module == .network {
                    // Logarithmic scale keeps KB/s and MB/s legible together.
                    for (i, rate) in [monitor.network?.upload, monitor.network?.download].enumerated() {
                        let fraction = log10(1 + max(0, rate ?? 0) / 1000) / 6
                        bars((0..<32).map { min(1, max(0, fraction * 32 - Double($0))) },
                             y: CGFloat(i + 1) * 13, height: 11, color: i == 0 ? .orange : .blue)
                    }
                } else {
                    let value = cpu ? monitor.cpu : module == .memory ? monitor.memory?.utilization : monitor.battery?.fraction
                    bars((0..<24).map { min(1, max(0, (value ?? 0) * 24 - Double($0))) },
                         y: size.height, height: size.height, color: cpu ? .teal : module == .memory ? .indigo : .green)
                }
            }.frame(height: useHistory ? 42 : module == .network ? 26 : 16).accessibilityHidden(true)
            if useHistory {
                Text("最近 \(values.count) 个采样点 · 每 \(Int(monitor.interval)) 秒").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

struct CatWidget: View {
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var preferences: Preferences
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var gaze = CGPoint.zero
    @State private var showingReadings = false
    @State private var dragOrigin: CGPoint?
    @State private var camera = false
    @State private var flashID = 0
    @State private var idle = false

    var body: some View {
        let mood = camera ? CatMood.camera : CatMood.current(monitor, idle: idle)
        let width = preferences.catSize
        let faceWidth = width * 0.76
        VStack(spacing: -width * 0.03) {
            ZStack(alignment: .topTrailing) {
                CatFace(mood: mood, gaze: gaze)
                    .frame(width: faceWidth, height: faceWidth * 0.56)
                    .offset(y: mood == .resting || mood == .memory ? width * 0.07 : 0)
                if mood != .normal {
                    Image(systemName: mood.symbol).font(.system(size: width * 0.105, weight: .bold))
                        .foregroundStyle(mood == .busy ? Color.blue : .black)
                        .padding(width * 0.035).background(.yellow, in: Circle())
                        .offset(x: width * 0.065)
                }
            }
            VStack(spacing: 3) {
                if showingReadings {
                    HStack { Text("BAT"); Spacer(); Text(percent(monitor.battery?.fraction)) }
                    HStack { Text("↓"); Spacer(); Text(speed(monitor.network?.download)) }
                    HStack { Text("↑"); Spacer(); Text(speed(monitor.network?.upload)) }
                } else {
                    reading("CPU", monitor.cpu, .mint)
                    reading("MEM", monitor.memory?.utilization, .yellow)
                }
            }
            .font(.system(size: width * 0.081, weight: .semibold, design: .monospaced))
            .lineLimit(1).minimumScaleFactor(0.65).foregroundStyle(.white)
            .padding(.horizontal, width * 0.078).frame(width: width, height: width * 0.43)
            .background(Color(red: 0.09, green: 0.09, blue: 0.13), in: RoundedRectangle(cornerRadius: width * 0.11))
            .overlay(RoundedRectangle(cornerRadius: width * 0.11)
                .strokeBorder(LinearGradient(colors: [.yellow, .orange], startPoint: .top, endPoint: .bottom), lineWidth: width * 0.048))
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: mood)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            if case .active(let point) = phase, !reduceMotion {
                gaze = CGPoint(x: max(-1, min(1, point.x / width * 2 - 1)),
                               y: max(-1, min(1, point.y / width * 3 - 0.8)))
            } else { gaze = .zero }
        }
        .onReceive(monitor.$cpu) { _ in
            idle = [CGEventType.mouseMoved, .keyDown, .leftMouseDown, .scrollWheel].allSatisfy {
                CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) > 300
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: DesktopCat.captured)) { _ in
            flashID += 1
            let id = flashID
            camera = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { if flashID == id { camera = false } }
        }
        .onTapGesture { showingReadings.toggle() }
        .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { gesture in
                let cat = DesktopCat.shared
                let mouse = NSEvent.mouseLocation
                if dragOrigin == nil, let origin = cat.panel?.frame.origin {
                    dragOrigin = CGPoint(x: mouse.x - origin.x - gesture.translation.width,
                                         y: mouse.y - origin.y + gesture.translation.height)
                }
                guard let start = dragOrigin else { return }
                cat.panel?.setFrameOrigin(CGPoint(x: mouse.x - start.x,
                                                  y: mouse.y - start.y))
            }.onEnded { _ in
                dragOrigin = nil
                DesktopCat.shared.finishDrag(snap: preferences.catSnap)
            })
        .help("\(mood.title) · 单击切换读数，拖动移动，右键设置")
        .contextMenu {
            Toggle("黑猫监控面板主题", isOn: $preferences.catTheme)
            Toggle("吸附窗口上沿", isOn: $preferences.catSnap)
            Button("切换读数") { showingReadings.toggle() }
            Button("隐藏桌面黑猫") { preferences.desktopCat = false }
        }
    }

    private func reading(_ label: String, _ value: Double?, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Text(label)
            GeometryReader { geo in
                Capsule().fill(.white.opacity(0.16))
                    .overlay(alignment: .leading) {
                        Capsule().fill(color).frame(width: geo.size.width * min(1, max(0, value ?? 0)))
                    }
            }.frame(height: preferences.catSize * 0.045)
            Text(percent(value)).frame(width: preferences.catSize * 0.21, alignment: .trailing)
        }
    }
}

final class DesktopCat {
    static let shared = DesktopCat()
    static let captured = Notification.Name("EasyMacTools.didCapture")
    private(set) var panel: NSPanel?
    private var subscriptions = Set<AnyCancellable>()
    private let positionKey = "desktopCatOrigin"

    func start(preferences: Preferences, monitor: SystemMonitor) {
        guard subscriptions.isEmpty else { return }
        Publishers.CombineLatest3(preferences.$desktopCat, preferences.$catOpacity, preferences.$catSize)
            .sink { [weak self] enabled, opacity, width in
                guard let self else { return }
                guard enabled else {
                    self.panel?.orderOut(nil); self.panel?.contentView = nil; self.panel = nil
                    return
                }
                let size = CGSize(width: width, height: ceil(width * 0.83))
                if self.panel == nil {
                    let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size),
                                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                    panel.isOpaque = false; panel.backgroundColor = .clear; panel.level = .floating
                    panel.hidesOnDeactivate = false; panel.acceptsMouseMovedEvents = true
                    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
                    panel.contentView = NSHostingView(rootView: CatWidget(monitor: monitor, preferences: preferences))
                    self.panel = panel
                    if let saved = UserDefaults.standard.string(forKey: self.positionKey) {
                        panel.setFrameOrigin(NSPointFromString(saved))
                    } else { self.recenter() }
                }
                self.panel?.setContentSize(size)
                self.panel?.alphaValue = opacity
                self.constrain()
                self.panel?.orderFrontRegardless()
            }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.constrain() }.store(in: &subscriptions)
    }

    static func clamp(_ rect: CGRect, inside screen: CGRect) -> CGPoint {
        CGPoint(x: max(screen.minX, min(rect.minX, screen.maxX - rect.width)),
                y: max(screen.minY, min(rect.minY, screen.maxY - rect.height)))
    }

    func recenter() {
        guard let panel, let screen = NSScreen.main?.visibleFrame else { return }
        panel.setFrameOrigin(CGPoint(x: screen.maxX - panel.frame.width - 28, y: screen.minY + 32))
        finishDrag(snap: false)
    }

    private func constrain() {
        guard let panel else { return }
        let center = CGPoint(x: panel.frame.midX, y: panel.frame.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? panel.screen ?? NSScreen.main
        if let screen { panel.setFrameOrigin(Self.clamp(panel.frame, inside: screen.visibleFrame)) }
    }

    func finishDrag(snap: Bool) {
        guard let panel else { return }
        let frame = panel.frame
        if snap, let match = ScreenshotWindowSelection.current().targets.first(where: {
            abs($0.bounds.maxY - frame.minY) <= 28 && $0.bounds.minX <= frame.midX && frame.midX <= $0.bounds.maxX
        }) {
            panel.setFrameOrigin(CGPoint(x: frame.minX, y: match.bounds.maxY))
        }
        constrain()
        UserDefaults.standard.set(NSStringFromPoint(panel.frame.origin), forKey: positionKey)
    }
}
