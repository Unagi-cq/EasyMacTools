import AppKit
import Combine
import CoreImage
import CoreMedia
import ScreenCaptureKit

/// Main-thread owned. Frames exist only during one switcher session: no disk,
/// network, audio, background recording, or long-lived screenshot cache.
final class WindowPreviewStore: ObservableObject {
    @Published private(set) var images: [String: NSImage] = [:]
    @Published private(set) var unavailable: Set<String> = []
    @Published private(set) var notice = ""
    private var generation = 0
    private var request = 0
    private var windows: [CGWindowID: SCWindow] = [:]
    private var pending: [SwitchTarget] = []
    private var capturedAt: [String: Date] = [:]
    private var selectedID: String?
    private var busy = false
    private var ready = false
    private var legacy: SingleWindowFrame?
    private var timeout: DispatchWorkItem?

    func begin(targets: [SwitchTarget], selected: Int, allowed: Bool) {
        cancel()
        guard allowed, CGPreflightScreenCaptureAccess() else { return }
        let version = generation
        let selectedTarget = targets.indices.contains(selected) ? targets[selected] : nil
        selectedID = selectedTarget?.id
        pending = Array(targets.filter { $0.windowID != nil }.prefix(24))
        if let selectedTarget, selectedTarget.windowID != nil {
            pending.removeAll { $0.id == selectedTarget.id }
            pending.insert(selectedTarget, at: 0)
        }
        notice = "正在读取窗口画面…"
        SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: false) { [weak self] content, _ in
            DispatchQueue.main.async {
                guard let self, self.generation == version else { return }
                guard let content else {
                    self.notice = "无法读取画面；请检查屏幕录制授权，必要时重新启动 App"
                    return
                }
                self.windows = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { first, _ in first })
                self.ready = true
                self.notice = ""
                self.next(version: version)
            }
        }
    }

    func prioritize(_ target: SwitchTarget) {
        selectedID = target.id
        guard ready, target.windowID != nil, Date().timeIntervalSince(capturedAt[target.id] ?? .distantPast) >= 0.8 else { return }
        pending.removeAll { $0.id == target.id }
        pending.insert(target, at: 0)
        next(version: generation)
    }

    func cancel() {
        generation += 1
        request += 1
        timeout?.cancel()
        timeout = nil
        legacy?.cancel()
        legacy = nil
        windows = [:]
        pending = []
        images = [:]
        unavailable = []
        capturedAt = [:]
        selectedID = nil
        busy = false
        ready = false
        notice = ""
    }

    private func next(version: Int) {
        guard generation == version, ready, !busy, !pending.isEmpty else { return }
        let target = pending.removeFirst()
        guard let id = target.windowID, let window = windows[id] else {
            unavailable.insert(target.id)
            next(version: version)
            return
        }
        busy = true
        request += 1
        let serial = request
        let config = SCStreamConfiguration()
        let size = window.frame.size
        let scale = min(800 / max(1, size.width), 480 / max(1, size.height), 1)
        config.width = max(2, Int(size.width * scale))
        config.height = max(2, Int(size.height * scale))
        config.showsCursor = false
        config.capturesAudio = false
        config.queueDepth = 1
        config.pixelFormat = kCVPixelFormatType_32BGRA
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let complete: (CGImage?) -> Void = { [weak self] image in
            DispatchQueue.main.async {
                guard let self, self.generation == version, self.request == serial else { return }
                self.timeout?.cancel()
                self.timeout = nil
                self.legacy = nil
                self.busy = false
                self.capturedAt[target.id] = Date()
                if let image {
                    if self.images.count >= 24, self.images[target.id] == nil,
                       let oldest = self.capturedAt.filter({ $0.key != self.selectedID && self.images[$0.key] != nil }).min(by: { $0.value < $1.value })?.key {
                        self.images.removeValue(forKey: oldest)
                    }
                    self.images[target.id] = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
                    self.unavailable.remove(target.id)
                } else { self.unavailable.insert(target.id) }
                self.next(version: version)
            }
        }
        if #available(macOS 14.0, *) {
            let deadline = DispatchWorkItem { complete(nil) }
            timeout = deadline
            DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: deadline)
            SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) { image, _ in complete(image) }
        } else {
            let capture = SingleWindowFrame(filter: filter, configuration: config, completion: complete)
            legacy = capture
            capture.start()
        }
    }
}

/// macOS 13 compatibility: take one complete ScreenCaptureKit video frame and
/// immediately stop the stream. Newer systems use SCScreenshotManager above.
private final class SingleWindowFrame: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?
    private var completed = false
    private var started = false
    private var timeout: DispatchWorkItem?
    private let completion: (CGImage?) -> Void
    private let frameQueue = DispatchQueue(label: "com.unagi.easymactools.preview-frame", qos: .userInitiated)
    private let context = CIContext(options: [.cacheIntermediates: false])

    init(filter: SCContentFilter, configuration: SCStreamConfiguration, completion: @escaping (CGImage?) -> Void) {
        self.completion = completion
        super.init()
        stream = SCStream(filter: filter, configuration: configuration, delegate: self)
    }
    func start() {
        guard let stream else { finish(nil); return }
        do { try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: frameQueue) }
        catch { finish(nil); return }
        let deadline = DispatchWorkItem { [weak self] in self?.finish(nil) }
        timeout = deadline
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: deadline)
        stream.startCapture { [weak self] error in
            DispatchQueue.main.async {
                guard let self, !self.completed else { stream.stopCapture(completionHandler: nil); return }
                self.started = error == nil
                if error != nil { self.finish(nil) }
            }
        }
    }
    func cancel() { finish(nil) }
    private func finish(_ image: CGImage?) {
        guard !completed else { return }
        completed = true
        timeout?.cancel()
        timeout = nil
        if started { stream?.stopCapture(completionHandler: nil) }
        stream = nil
        completion(image)
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in self?.finish(nil) }
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int, raw == SCFrameStatus.complete.rawValue,
              let buffer = sampleBuffer.imageBuffer else { return }
        let source = CIImage(cvPixelBuffer: buffer)
        let image = context.createCGImage(source, from: source.extent)
        DispatchQueue.main.async { [weak self] in self?.finish(image) }
    }
}
