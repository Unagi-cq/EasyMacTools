import SwiftUI
import CoreImage
import AppKit

struct StudioStyle: Equatable {
    enum Frame: String, CaseIterable { case floating = "悬浮", window = "窗口", laptop = "笔记本" }
    enum Palette: String, CaseIterable {
        case mint = "薄荷", sunset = "日落", night = "深海", honey = "蜂蜜"
        var colors: [CGColor] {
            let pair: (Int, Int)
            switch self {
            case .mint: pair = (0xBDFBE9, 0x7DA8F8)
            case .sunset: pair = (0xFFD79F, 0xD375BE)
            case .night: pair = (0x254A68, 0x100F26)
            case .honey: pair = (0xFFF1B5, 0xFFA520)
            }
            return [pair.0, pair.1].map {
                CGColor(srgbRed: CGFloat($0 >> 16) / 255, green: CGFloat(($0 >> 8) & 255) / 255,
                        blue: CGFloat($0 & 255) / 255, alpha: 1)
            }
        }
    }
    enum Format: String, CaseIterable { case fit = "自适应", wide = "16:9", square = "1:1", portrait = "4:5" }
    var frame = Frame.window
    var palette = Palette.mint
    var format = Format.fit
    var angle: Double = -12
    var padding: Double = 0.1
    var shadow = true
}

/// No screen reads, file IO or pasteboard access. Both preview and export use the same layout.
enum StudioRenderer {
    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let perspective = CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])

    enum Resolution: String, CaseIterable {
        case light = "1080p", standard = "4K", native = "原尺寸排版"
        var limit: Int? {
            switch self {
            case .light: return 1080
            case .standard: return 3840
            case .native: return nil
            }
        }
    }

    struct Layout {
        let row, height, layoutWidth, layoutHeight, gap: CGFloat
        let cardWidths: [CGFloat]
        let w, h: Int
        var fitsBudget: Bool { max(w, h) <= 32_000 && w <= 40_000_000 / h }
    }

    static func layout(_ images: [CGImage], style: StudioStyle, limit: Int?) -> Layout? {
        guard !images.isEmpty, images.count <= 3 else { return nil }
        if let limit, !(1...3840).contains(limit) { return nil }
        let laptop = style.frame == .laptop
        // Layout in points with a common photo height, preserving the entire photo in every frame.
        let widths = images.map { laptop ? 1600 : 1000 * CGFloat($0.width) / CGFloat($0.height) }
        let cardWidths = widths.map { $0 + (laptop ? 300 : 0) }
        let gap: CGFloat = 80
        let row = cardWidths.reduce(0, +) + gap * CGFloat(images.count - 1)
        let height: CGFloat = laptop ? 1140 : (style.frame == .window ? 1070 : 1000)
        let pad = min(row, height) * max(0.04, min(0.25, style.padding)) + 0.052 * height
        let layoutWidth = row + 2 * pad, layoutHeight = height + 2 * pad
        let ratio: CGFloat
        switch style.format {
        case .fit: ratio = layoutWidth / layoutHeight
        case .wide: ratio = 16 / 9
        case .square: ratio = 1
        case .portrait: ratio = 0.8
        }
        let target: Int
        if let limit {
            target = min(limit, max(1600, images.map { max($0.width, $0.height) }.reduce(0, +) * 5 / 4))
        } else {
            // Preserve at least one layout pixel per source pixel before applying perspective.
            let scale = images.reduce(CGFloat.zero) { value, image in
                let vertical = CGFloat(image.height) / (laptop ? height * 0.864 : 1000)
                let horizontal = laptop ? CGFloat(image.width) / (1900 * 0.842 - height * 0.056) : 0
                return max(value, vertical, horizontal)
            }
            let canvasHeight = max(layoutHeight, layoutWidth / ratio) * scale
            target = Int(ceil(canvasHeight * max(1, ratio)))
        }
        let w = ratio >= 1 ? target : max(1, Int((CGFloat(target) * ratio).rounded()))
        let h = ratio >= 1 ? max(1, Int((CGFloat(target) / ratio).rounded())) : target
        return Layout(row: row, height: height, layoutWidth: layoutWidth, layoutHeight: layoutHeight,
                      gap: gap, cardWidths: cardWidths, w: w, h: h)
    }

    static func render(_ images: [CGImage], style: StudioStyle, limit: Int? = 3840) -> CGImage? {
        guard let plan = layout(images, style: style, limit: limit), plan.fitsBudget else { return nil }
        let w = plan.w, h = plan.h, row = plan.row, height = plan.height
        let cardWidths = plan.cardWidths, gap = plan.gap
        guard let canvas = context(w, h), let gradient = CGGradient(colorsSpace: space,
            colors: style.palette.colors as CFArray, locations: [0,1]) else { return nil }
        let W = CGFloat(w), H = CGFloat(h)
        canvas.drawLinearGradient(gradient, start: CGPoint(x: 0, y: H), end: CGPoint(x: W, y: 0), options: [])
        let scale = min(W / plan.layoutWidth, H / plan.layoutHeight)
        var x = (W - row * scale) / 2
        let y = (H - height * scale) / 2
        for (index, image) in images.enumerated() {
            let cw = max(1, Int((cardWidths[index] * scale).rounded()))
            let ch = max(1, Int((height * scale).rounded()))
            guard let layer = context(cw, ch) else { return nil }
            layer.interpolationQuality = .high
            let bounds = CGRect(x: 0, y: 0, width: cw, height: ch)
            drawFrame(image, in: bounds, context: layer, frame: style.frame)
            guard let flat = layer.makeImage() else { return nil }
            let angle = style.angle * (images.count > 1 && index == images.count - 1 ? -1 : 1)
            guard let card = tilt(flat, degrees: angle) else { return nil }
            canvas.saveGState()
            if style.shadow {
                let amount = min(CGFloat(cw), CGFloat(ch))
                canvas.setShadow(offset: CGSize(width: 0, height: -0.032 * amount), blur: 0.068 * amount,
                                 color: CGColor(gray: 0, alpha: 0.43))
            }
            canvas.draw(card, in: bounds.offsetBy(dx: x, dy: y))
            canvas.restoreGState()
            x += (cardWidths[index] + gap) * scale
        }
        return canvas.makeImage()
    }

    private static func context(_ width: Int, _ height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private static func drawFrame(_ image: CGImage, in rect: CGRect, context c: CGContext, frame: StudioStyle.Frame) {
        let w = rect.width, h = rect.height, unit = min(w,h)
        func rounded(_ r: CGRect, _ radius: CGFloat) -> CGPath {
            CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
        switch frame {
        case .laptop:
            let screen = rect.insetBy(dx: w * 0.079, dy: 0)
            let lid = CGRect(x: screen.minX, y: h * 0.069, width: screen.width, height: h * 0.93)
            c.setFillColor(CGColor(gray: 0.72, alpha: 1))
            c.addPath(rounded(lid, h * 0.046)); c.fillPath()
            c.setFillColor(CGColor(gray: 0.042, alpha: 1))
            c.addPath(rounded(lid.insetBy(dx: h * 0.005, dy: h * 0.005), h * 0.041)); c.fillPath()
            c.setFillColor(CGColor(gray: 0.26, alpha: 1))
            c.fillEllipse(in: CGRect(x: w * 0.5 - h * 0.006, y: h * 0.977, width: h * 0.012, height: h * 0.012))
            let content = lid.insetBy(dx: h * 0.028, dy: h * 0.033)
            let factor = min(content.width / CGFloat(image.width), content.height / CGFloat(image.height))
            let iw = CGFloat(image.width) * factor, ih = CGFloat(image.height) * factor
            c.draw(image, in: CGRect(x: content.midX - iw / 2, y: content.midY - ih / 2, width: iw, height: ih))
            c.move(to: CGPoint(x: screen.minX, y: h * 0.082))
            c.addLines(between: [CGPoint(x: screen.maxX, y: h * 0.082), CGPoint(x: w, y: h * 0.033),
                                 CGPoint(x: w * 0.97, y: 0), CGPoint(x: w * 0.03, y: 0), CGPoint(x: 0, y: h * 0.033)])
            c.closePath(); c.clip()
            let metal = [0.32, 0.74, 0.94, 0.58].map { CGColor(gray: $0, alpha: 1) }
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceGray(),
                                         colors: metal as CFArray, locations: [0,0.34,0.43,1]) {
                c.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: h * 0.082), options: [])
            }
            c.setFillColor(CGColor(gray: 0.36, alpha: 1))
            c.addPath(rounded(CGRect(x: w * 0.42, y: h * 0.026, width: w * 0.16, height: h * 0.014), h * 0.007)); c.fillPath()
        case .window, .floating:
            c.addPath(rounded(rect, 0.028 * unit)); c.clip()
            var content = rect
            if frame == .window {
                let bar = h * 70 / 1070
                content.size.height -= bar
                c.setFillColor(CGColor(gray: 0.97, alpha: 1)); c.fill(rect)
                let d = min(w * 0.1, bar * 0.38)
                for (i,color) in [CGColor(srgbRed: 1, green: 0.37, blue: 0.35, alpha: 1),
                                  CGColor(srgbRed: 1, green: 0.74, blue: 0.18, alpha: 1),
                                  CGColor(srgbRed: 0.16, green: 0.78, blue: 0.25, alpha: 1)].enumerated() {
                    c.setFillColor(color)
                    c.fillEllipse(in: CGRect(x: d * (1 + 1.55 * CGFloat(i)), y: h - (bar + d) / 2, width: d, height: d))
                }
            }
            c.draw(image, in: content)
        }
    }

    private static func tilt(_ image: CGImage, degrees: Double) -> CGImage? {
        guard abs(degrees) > 0.01 else { return image }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let angle = min(30, max(-30, degrees)) * .pi / 180
        let inset = w * (1 - cos(angle)) / 2
        let left = max(0, sin(angle) * h * 0.24), right = max(0, -sin(angle) * h * 0.24)
        let result = CIImage(cgImage: image).applyingFilter("CIPerspectiveTransform", parameters: [
            "inputTopLeft": CIVector(x: inset, y: h - left), "inputTopRight": CIVector(x: w - inset, y: h - right),
            "inputBottomLeft": CIVector(x: inset, y: left), "inputBottomRight": CIVector(x: w - inset, y: right)
        ])
        return perspective.createCGImage(result, from: CGRect(x: 0, y: 0, width: w, height: h))
    }
}

final class StudioSession: ObservableObject {
    struct Pin: Identifiable {
        let id: ObjectIdentifier
        let image: NSImage
    }
    @Published var resolution = StudioRenderer.Resolution.standard
    private var inputs: [CGImage] = []
    var outputLayout: StudioRenderer.Layout? {
        StudioRenderer.layout(inputs, style: style, limit: resolution.limit)
    }
    @Published var style = StudioStyle() { didSet { refresh() } }
    @Published private(set) var preview: NSImage?
    @Published private(set) var pins: [Pin]
    @Published private(set) var selected: [ObjectIdentifier] = []
    @Published private(set) var rendering = false
    @Published var error = ""
    private let original: CGImage
    private var generation = 0
    private static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()
    private var operation: BlockOperation?

    init(original: CGImage, pins: [Pin]) {
        self.original = original
        self.pins = pins
        refresh()
    }

    func toggle(_ pin: Pin) {
        guard pins.contains(where: { $0.id == pin.id }) else { return }
        if selected.contains(pin.id) { selected.removeAll { $0 == pin.id } }
        else if selected.count < 2 { selected.append(pin.id) }
        refresh()
    }

    func remove(_ id: ObjectIdentifier) {
        pins.removeAll { $0.id == id }
        if selected.contains(id) {
            selected.removeAll { $0 == id }
            refresh()
        }
    }

    func invalidate() {
        generation += 1
        operation?.cancel()
        operation = nil
    }

    func refresh(export: ((CGImage) -> Void)? = nil) {
        invalidate()
        let token = generation, style = style
        rendering = export != nil
        error = ""
        inputs = [original]
        for id in selected {
            guard let pin = pins.first(where: { $0.id == id }),
                  let cg = pin.image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                rendering = false; error = "无法读取贴图，请取消选择后重试。"; return
            }
            inputs.append(cg)
        }
        let images = inputs
        let limit = export == nil ? 1100 : resolution.limit
        if export != nil, outputLayout?.fitsBudget != true {
            rendering = false
            error = "超出画布上限，请选择 4K 或 1080p。"
            return
        }
        let work = BlockOperation { [weak self] in
            let output = StudioRenderer.render(images, style: style, limit: limit)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token else { return }
                self.rendering = false
                guard let output else { self.error = "美化失败，请调整样式或返回原图。"; return }
                if let export { export(output) }
                else { self.preview = NSImage(cgImage: output, size: .zero) }
            }
        }
        operation = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (export == nil ? 0.065 : 0)) { [weak self] in
            guard let self, self.generation == token else { return }
            Self.queue.addOperation(work)
        }
    }
}

struct StudioView: View {
    @ObservedObject var session: StudioSession
    @ObservedObject var controller: ScreenshotController
    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.045))
                if let image = session.preview {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit().padding(10)
                } else if session.error.isEmpty { ProgressView() }
            }.frame(minHeight: 100)
            VStack(spacing: 10) {
                HStack {
                    Picker("样式", selection: $session.style.frame) {
                        ForEach(StudioStyle.Frame.allCases, id: \.self) { Text($0.rawValue) }
                    }.pickerStyle(.segmented)
                    Picker("画幅", selection: $session.style.format) {
                        ForEach(StudioStyle.Format.allCases, id: \.self) { Text($0.rawValue) }
                    }.frame(width: 158)
                }
                HStack {
                    Picker("背景", selection: $session.style.palette) {
                        ForEach(StudioStyle.Palette.allCases, id: \.self) { Text($0.rawValue) }
                    }.pickerStyle(.segmented)
                    Toggle("阴影", isOn: $session.style.shadow)
                    Button("重置样式") { session.style = StudioStyle() }
                }
                HStack {
                    Slider(value: $session.style.angle, in: -30...30, step: 1) { Text("倾斜") }
                    Text("\(Int(session.style.angle))°").monospacedDigit().frame(width: 38)
                    Slider(value: $session.style.padding, in: 0.04...0.25) { Text("留白") }
                }
                if session.pins.isEmpty {
                    Text("先将其他截图贴到屏幕，便可在这里选择拼图。").font(.caption).foregroundStyle(.secondary)
                } else {
                    HStack {
                        Text("拼图 \(session.selected.count)/2").font(.caption)
                        ScrollView(.horizontal) {
                            HStack {
                                ForEach(Array(session.pins.enumerated()), id: \.element.id) { index, pin in
                                    Button { session.toggle(pin) } label: {
                                        Image(nsImage: pin.image).resizable().scaledToFit().frame(width: 58, height: 38)
                                            .overlay(RoundedRectangle(cornerRadius: 4)
                                                .strokeBorder(session.selected.contains(pin.id) ? Color.accentColor : .clear, lineWidth: 3))
                                    }.buttonStyle(.plain)
                                        .disabled(session.selected.count >= 2 && !session.selected.contains(pin.id))
                                        .accessibilityLabel("选择贴图 \(index + 1)")
                                }
                            }
                        }.frame(height: 44)
                    }
                }
                HStack {
                    Picker("导出", selection: $session.resolution) {
                        ForEach(StudioRenderer.Resolution.allCases, id: \.self) { Text($0.rawValue) }
                    }.pickerStyle(.segmented)
                    if let plan = session.outputLayout {
                        Text("\(plan.w) × \(plan.h) px").monospacedDigit().font(.caption)
                    }
                }
            }.disabled(session.rendering || controller.exporting)
            Divider()
            HStack {
                Button("返回原图") { controller.closeStudio() }.keyboardShortcut(.cancelAction)
                Spacer()
                if session.rendering || controller.exporting { ProgressView().controlSize(.small) }
                Group {
                    Button("贴图") { controller.exportStudio(.pin) }
                    Button("保存…") { controller.exportStudio(.save) }.keyboardShortcut("s")
                    Button("复制") { controller.exportStudio(.copy) }.keyboardShortcut(.defaultAction)
                }.disabled(session.rendering || controller.exporting || session.outputLayout?.fitsBudget != true)
            }
            Text(controller.exporting ? "正在导出 PNG…" : !session.error.isEmpty ? session.error :
                 session.outputLayout?.fitsBudget == false ? "超出 4000 万像素或长边 32000 像素上限，请降低分辨率。" :
                 "PNG · 原尺寸按源图像素排版，透视会改变比例 · 返回保留原图")
                .font(.caption).foregroundStyle(session.error.isEmpty ? Color.secondary : .orange)
        }.padding(16).disabled(controller.exporting)
    }
}
