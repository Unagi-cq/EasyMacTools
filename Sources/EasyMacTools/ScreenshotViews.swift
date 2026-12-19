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
    private let windows: ScreenshotWindowSelection
    private weak var controller: ScreenshotController?
    private var gesture = ScreenshotSelectionGesture()
    private var hovered: CGRect?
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
    private func updateHover(at global: CGPoint) {
        guard gesture.start == nil else { return }
        let next = windows.target(at: global, on: captureScreen.frame)?.bounds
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
            NSColor.controlAccentColor.setStroke()
            let path = NSBezierPath(rect: rect.insetBy(dx: 1, dy: 1)); path.lineWidth = 2; path.stroke()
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
            VStack(alignment: .leading, spacing: 10) {
                Text(controller.exporting ? "正在导出 PNG…" : controller.notice).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                HStack {
                    Button("取消") { controller.cancel() }.keyboardShortcut(.cancelAction)
                    Button("继续长截图") { controller.beginScrolling() }
                    Spacer()
                    Button("美化") { controller.openStudio() }
                    Button("固定") { controller.pinImage() }
                    Button("保存…") { controller.saveImage() }
                    Button("复制") { controller.copyImage() }.keyboardShortcut(.defaultAction)
                }.disabled(controller.exporting)
            }.padding(14)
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
    @ObservedObject var controller: ScreenshotController
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(controller.exporting ? "正在导出 PNG…" : controller.notice).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            HStack(spacing: 12) {
                Button("取消") { controller.cancel() }
                Button("滚动长截图") { controller.beginScrolling() }
                Spacer()
                Button("美化") { controller.openStudio() }
                Button { controller.pinImage() } label: { Label("贴图", systemImage: "pin") }.help("固定到屏幕（F3）")
                Button { controller.saveImage() } label: { Image(systemName: "square.and.arrow.down") }.help("保存 PNG（Cmd+S）").accessibilityLabel("保存 PNG")
                Button { controller.copyImage() } label: { Label("复制", systemImage: "doc.on.doc") }.help("复制 PNG（Enter 或 Cmd+C）")
            }.disabled(controller.exporting)
        }.padding(14).frame(width: 520, height: 104)
    }
}

enum ScreenshotPinnedView {
    static func makeView(image: NSImage) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true; scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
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
        toolTip = "拖动图片移动 · 滚轮缩放 · Ctrl+滚轮调透明度 · 双击或 Esc 关闭 · 右键更多操作"
    }
    required init?(coder: NSCoder) { nil }
    override func draw(_ dirtyRect: NSRect) {
        image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { window?.performClose(nil); return }
        window?.makeFirstResponder(self)
        window?.performDrag(with: event)
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { window?.performClose(nil) }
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
        let next = min(4, max(0.1, value))
        guard next != zoom, let scroll = enclosingScrollView else { return }
        let clip = scroll.contentView
        let anchor = point ?? CGPoint(x: visibleRect.midX, y: visibleRect.midY)
        // The flipped document and clip share an axis. Keep the distance
        // from the anchor to the viewport origin fixed through the resize.
        let factor = next / zoom
        var viewport = clip.bounds
        viewport.origin.x += anchor.x * (factor - 1)
        viewport.origin.y += anchor.y * (factor - 1)
        zoom = next
        setFrameSize(NSSize(width: image.size.width * zoom, height: image.size.height * zoom))
        viewport.size = clip.bounds.size
        clip.scroll(to: clip.constrainBoundsRect(viewport).origin)
        scroll.reflectScrolledClipView(clip)
        needsDisplay = true
    }
    @objc private func originalSize() { setZoom(1); window?.alphaValue = 1 }
    @objc private func fitWidth() {
        if let scroll = enclosingScrollView { setZoom(scroll.contentSize.width / max(1, image.size.width)) }
    }
    @objc private func closePin() { window?.performClose(nil) }
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        for (title, action) in [("恢复原始大小和透明度", #selector(originalSize)), ("适合窗口宽度", #selector(fitWidth)), ("关闭贴图", #selector(closePin))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self; menu.addItem(item)
        }
        return menu
    }
}
