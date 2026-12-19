import AppKit
import SwiftUI

final class ScreenshotPanel: NSPanel {
    override init(contentRect: NSRect, styleMask style: NSWindow.StyleMask,
                  backing: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: style, backing: backing, defer: flag)
        // The underlying app stays active while selecting and scrolling.
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class ScreenshotSelectionView: NSView {
    private let captureScreen: NSScreen
    private var windows: ScreenshotWindowSelection
    private weak var controller: ScreenshotController?
    private var gesture = ScreenshotSelectionGesture()
    private(set) var hovered: CGRect?
    private var hoverTracking: NSTrackingArea?

    init(screen: NSScreen, controller: ScreenshotController, windows: ScreenshotWindowSelection) {
        captureScreen = screen; self.controller = controller; self.windows = windows
        super.init(frame: CGRect(origin: .zero, size: screen.frame.size))
    }
    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func rightMouseDown(with event: NSEvent) { controller?.cancel() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateHover(at: NSEvent.mouseLocation)
    }
    override func updateTrackingAreas() {
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let tracking = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(tracking); hoverTracking = tracking
        super.updateTrackingAreas()
    }
    func refresh(_ snapshot: ScreenshotWindowSelection, at point: CGPoint) {
        guard gesture.start == nil else { return }
        windows = snapshot
        updateHover(at: point)
    }

    private func updateHover(at global: CGPoint) {
        guard gesture.start == nil else { return }
        guard captureScreen.frame.contains(global) else {
            if hovered != nil { hovered = nil; needsDisplay = true }
            return
        }
        // WindowServer can look through transparent or click-through helper surfaces.
        let hit = window.flatMap { panel -> CGWindowID? in
            guard panel.isVisible else { return nil }
            let number = NSWindow.windowNumber(at: global, belowWindowWithWindowNumber: panel.windowNumber)
            return number > 0 ? CGWindowID(exactly: number) : nil
        }
        let next = windows.target(at: global, on: captureScreen.frame, hit: hit)?.bounds
            .offsetBy(dx: -captureScreen.frame.minX, dy: -captureScreen.frame.minY)
        if next != hovered { hovered = next; needsDisplay = true }
    }
    private func globalPoint(for event: NSEvent) -> CGPoint {
        let local = convert(event.locationInWindow, from: nil)
        return CGPoint(x: local.x + captureScreen.frame.minX, y: local.y + captureScreen.frame.minY)
    }
    override func mouseMoved(with event: NSEvent) { updateHover(at: globalPoint(for: event)) }
    override func mouseEntered(with event: NSEvent) { updateHover(at: globalPoint(for: event)) }
    override func mouseExited(with event: NSEvent) {
        if gesture.start == nil { hovered = nil; needsDisplay = true }
    }
    override func mouseDown(with event: NSEvent) {
        updateHover(at: globalPoint(for: event))
        gesture.begin(at: convert(event.locationInWindow, from: nil), candidate: hovered)
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        gesture.move(to: convert(event.locationInWindow, from: nil)); needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        gesture.move(to: convert(event.locationInWindow, from: nil))
        let selection = gesture.selection(clippedTo: bounds)
        gesture = ScreenshotSelectionGesture()
        if let selection {
            controller?.selected(selection.offsetBy(dx: captureScreen.frame.minX, dy: captureScreen.frame.minY), screen: captureScreen)
        }
        updateHover(at: globalPoint(for: event)); needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.30).setFill(); bounds.fill(using: .copy)
        let rect = gesture.start == nil ? hovered : gesture.selection(clippedTo: bounds)
        if let rect {
            // WindowServer passes clicks through pixels with zero alpha.
            // Keep a near-invisible fill over the entire selectable area.
            NSColor.black.withAlphaComponent(0.01).setFill()
            rect.fill(using: .copy)
            // Keep maximized windows visible against both bright and dark desktops.
            NSColor.black.withAlphaComponent(0.55).setStroke()
            let outline = NSBezierPath(rect: rect.insetBy(dx: 2, dy: 2))
            outline.lineWidth = 4
            outline.stroke()
            NSColor.controlAccentColor.setStroke()
            outline.lineWidth = 2
            outline.stroke()
            let scale = captureScreen.backingScaleFactor
            let mode = gesture.isDragging ? "自由框选" : "窗口预选"
            let dimensions = "\(mode) · \(Int((rect.width * scale).rounded())) × \(Int((rect.height * scale).rounded())) px"
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white]
            let size = (dimensions as NSString).size(withAttributes: attributes)
            let badge = CGRect(x: max(2, min(rect.minX + 8, bounds.maxX - size.width - 18)),
                               y: max(2, rect.minY + 8), width: size.width + 12, height: 24)
            NSColor.black.withAlphaComponent(0.75).setFill()
            NSBezierPath(roundedRect: badge, xRadius: 5, yRadius: 5).fill()
            (dimensions as NSString).draw(in: badge.insetBy(dx: 6, dy: 5), withAttributes: attributes)
        }
        let text = controller?.notice ?? "移动鼠标预选窗口 · 单击确认 / 拖动框选 · 右键或 Esc 取消"
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .medium), .foregroundColor: NSColor.white]
        let size = (text as NSString).size(withAttributes: attributes)
        let box = CGRect(x: max(12, (bounds.width - size.width) / 2 - 14), y: bounds.height - 100,
                         width: min(bounds.width - 24, size.width + 28), height: 42)
        NSColor.black.withAlphaComponent(0.70).setFill()
        NSBezierPath(roundedRect: box, xRadius: 10, yRadius: 10).fill()
        (text as NSString).draw(in: box.insetBy(dx: 14, dy: 11), withAttributes: attributes)
    }
}

struct ScreenshotResultView: View {
    @ObservedObject var controller: ScreenshotController
    var body: some View {
        VStack(spacing: 0) {
            ScrollView([.horizontal, .vertical]) {
                if let image = controller.image {
                    Image(nsImage: image).resizable().interpolation(.high)
                        .frame(width: image.size.width, height: image.size.height)
                        .padding(12)
                }
            }.background(Color.primary.opacity(0.035))
            Divider()
            ScreenshotActions(controller: controller, resume: true)
        }
    }
}

struct ScreenshotScrollToolbar: View {
    @ObservedObject var controller: ScreenshotController
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(controller.notice).font(.caption).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                Button("取消") { controller.cancelCurrentStep() }
                Text("拖动标题栏可移开工具栏").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Button(controller.finishing ? "正在完成…" : "完成") { controller.finishScrolling() }
                    .disabled(controller.finishing || controller.image == nil)
            }
        }.padding(12).frame(width: 440, height: 104)
    }
}

/// Compact actions stay next to the selected region, keeping the image in place.
struct ScreenshotActions: View {
    static let size = CGSize(width: 232, height: 44)
    @ObservedObject var controller: ScreenshotController
    var resume = false

    var body: some View {
        HStack(spacing: 4) {
            ScreenshotAction("取消", "xmark") { controller.cancel() }
            Divider().frame(height: 18)
            ScreenshotAction(resume ? "继续长截图" : "滚动长截图", "arrow.up.and.down.circle") {
                controller.beginScrolling()
            }
            ScreenshotAction("美化", "sparkles") { controller.openStudio() }
            ScreenshotAction("贴图", "pin.fill") { controller.pinImage() }
            ScreenshotAction("保存", "tray.and.arrow.down") { controller.saveImage() }
            ScreenshotAction("复制", "square.on.square", primary: true) { controller.copyImage() }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .disabled(controller.exporting)
        .opacity(controller.exporting ? 0 : 1)
        .overlay {
            if controller.exporting {
                ProgressView().controlSize(.small).accessibilityLabel("正在导出 PNG")
            }
        }
        .modifier(ScreenshotToolbarSurface())
    }
}

private struct ScreenshotToolbarSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(Color(nsColor: .windowBackgroundColor), in: Capsule())
                .overlay(Capsule().strokeBorder(.primary.opacity(0.18)))
        } else {
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                content.glassEffect(.regular, in: Capsule())
            } else {
                fallback(content)
            }
            #else
            fallback(content)
            #endif
        }
    }

    private func fallback(_ content: Content) -> some View {
        content.background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.primary.opacity(0.12)))
    }
}

private struct ScreenshotAction: View {
    let name: String
    let symbol: String
    let primary: Bool
    let action: () -> Void
    @State private var hovering = false

    init(_ name: String, _ symbol: String, primary: Bool = false, action: @escaping () -> Void) {
        self.name = name
        self.symbol = symbol
        self.primary = primary
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(hovering || primary ? Color.accentColor : Color.primary.opacity(0.8))
                .frame(width: 32, height: 32)
                .background(Color.accentColor.opacity(hovering ? 0.22 : primary ? 0.12 : 0), in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(name)
        .accessibilityLabel(Text(name))
    }
}

enum ScreenshotPinnedView {
    static func makePanel(image: NSImage, centeredAt center: CGPoint, visible: CGRect) -> ScreenshotPanel {
        let rect = frame(for: image.size, center: center, visible: visible)
        let panel = ScreenshotPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.contentView = makeView(image: image)
        panel.makeFirstResponder((panel.contentView as? NSScrollView)?.documentView)
        return panel
    }

    static func frame(for size: CGSize, center: CGPoint, visible: CGRect) -> CGRect {
        let w = min(visible.width, size.width), h = min(visible.height, size.height)
        return CGRect(x: max(visible.minX, min(center.x - w / 2, visible.maxX - w)),
                      y: max(visible.minY, min(center.y - h / 2, visible.maxY - h)),
                      width: w, height: h)
    }

    static func makeView(image: NSImage) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true; scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        // Keep the outline on the viewport, independent of image zoom and scroll position.
        scroll.wantsLayer = true
        scroll.layer?.borderWidth = 1
        scroll.layer?.borderColor = CGColor(gray: 0.5, alpha: 0.8)
        let canvas = ScreenshotPinnedCanvas(image: image)
        scroll.documentView = canvas
        return scroll
    }
}

/// Dragging the image moves the pin. Wheel zoom never reaches the underlying
/// application; long images remain navigable using the scroll bars.
final class ScreenshotPinnedCanvas: NSView {
    let image: NSImage
    private var zoom: CGFloat = 1
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    init(image: NSImage) {
        self.image = image
        super.init(frame: CGRect(origin: .zero, size: image.size))
        setAccessibilityLabel("贴图，双击关闭，右键更多操作")
    }
    required init?(coder: NSCoder) { nil }
    override func draw(_ dirtyRect: NSRect) {
        image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { window?.close(); return }
        window?.makeFirstResponder(self)
    }
    override func mouseDragged(with event: NSEvent) {
        window?.performDrag(with: event)
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { window?.close() }
        else { super.keyDown(with: event) }
    }
    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            window?.alphaValue = min(1, max(0.2, (window?.alphaValue ?? 1) + event.scrollingDeltaY * 0.015))
        } else {
            let delta = min(20, max(-20, event.scrollingDeltaY))
            setZoom(zoom * exp(delta * 0.025), around: convert(event.locationInWindow, from: nil))
        }
    }
    func setZoom(_ value: CGFloat, around point: CGPoint? = nil) {
        let visible = window?.screen?.visibleFrame.size ?? image.size
        let minimum = min(0.1, visible.width / image.size.width, visible.height / image.size.height)
        let next = min(4, max(minimum, value))
        guard next != zoom, let scroll = enclosingScrollView else { return }
        let clip = scroll.contentView
        let anchor = point ?? CGPoint(x: visibleRect.midX, y: visibleRect.midY)
        let size = CGSize(width: max(1, (image.size.width * next).rounded()),
                          height: max(1, (image.size.height * next).rounded()))
        let target = CGPoint(x: anchor.x * size.width / bounds.width, y: anchor.y * size.height / bounds.height)
        var offset = CGPoint(x: anchor.x - clip.bounds.minX, y: anchor.y - clip.bounds.minY)
        if let window, let visible = window.screen?.visibleFrame {
            // Anchor the same image pixel on screen, including when a long image needs scrolling.
            let screenPoint = window.convertPoint(toScreen: convert(anchor, to: nil))
            let center = CGPoint(x: screenPoint.x + min(size.width, visible.width) / 2 - target.x,
                                 y: screenPoint.y - min(size.height, visible.height) / 2 + target.y)
            window.setFrame(ScreenshotPinnedView.frame(for: size, center: center, visible: visible), display: false)
            scroll.layoutSubtreeIfNeeded()
            offset = CGPoint(x: screenPoint.x - window.frame.minX, y: window.frame.maxY - screenPoint.y)
        }
        zoom = next
        setFrameSize(size)
        var viewport = clip.bounds
        viewport.origin = CGPoint(x: target.x - offset.x, y: target.y - offset.y)
        clip.scroll(to: clip.constrainBoundsRect(viewport).origin)
        scroll.reflectScrolledClipView(clip)
        needsDisplay = true
    }
    @objc private func originalSize() { setZoom(1); window?.alphaValue = 1 }
    @objc private func fitScreen() {
        if let screen = window?.screen {
            setZoom(min(screen.visibleFrame.width / image.size.width, screen.visibleFrame.height / image.size.height))
        }
    }
    @objc private func closePin() { window?.close() }
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        for (title, action) in [("恢复原始大小和透明度", #selector(originalSize)), ("适合屏幕", #selector(fitScreen)), ("关闭贴图", #selector(closePin))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self; menu.addItem(item)
        }
        return menu
    }
}
