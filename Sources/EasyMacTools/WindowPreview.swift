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
    private static let imageLimit = 24
    private var generation = 0
    private var windows: [CGWindowID: SCWindow]?
    private var queue = WindowPreviewQueue()
    private var capturedAt: [String: TimeInterval] = [:]
    private var selectedID: String?
    private var legacy: SingleWindowFrame?
    private var discoveryTimeout: DispatchWorkItem?
    private var captureTimeout: DispatchWorkItem?

    func begin(targets: [SwitchTarget], selected: Int, allowed: Bool) {
        cancel()
        guard allowed, CGPreflightScreenCaptureAccess() else { return }
        let pending = Array(targets.lazy.compactMap(captureTarget).prefix(Self.imageLimit))
        guard !pending.isEmpty else { return }
        queue.reset(targets: pending)
        if targets.indices.contains(selected) { prioritize(targets[selected]) }

        let version = generation
        notice = "正在读取窗口画面…"
        let deadline = DispatchWorkItem { [weak self] in
            self?.finishDiscovery(nil, version: version, failure: "读取可预览窗口超时。可关闭切换面板后重试。")
        }
        discoveryTimeout = deadline
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: deadline)
        SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: false) { [weak self] content, _ in
            DispatchQueue.main.async { self?.finishDiscovery(content, version: version) }
        }
    }

    private func finishDiscovery(_ content: SCShareableContent?, version: Int,
                                 failure: String = "无法读取画面。请检查屏幕录制权限，必要时重启 App。") {
        guard generation == version, let discoveryTimeout else { return }
        discoveryTimeout.cancel()
        self.discoveryTimeout = nil
        guard let content else { notice = failure; return }
        windows = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { first, _ in first })
        notice = ""
        next(version: version)
    }

    func prioritize(_ target: SwitchTarget) {
        selectedID = target.id
        var requestTarget = captureTarget(target)
        if let id = requestTarget?.windowID, let windows, windows[id] == nil {
            if !unavailable.contains(target.id) { unavailable.insert(target.id) }
            requestTarget = nil
        }
        queue.prioritize(requestTarget, at: ProcessInfo.processInfo.systemUptime)
        next(version: generation)
    }

    private func captureTarget(_ target: SwitchTarget) -> WindowPreviewQueue.Target? {
        target.windowID.map { WindowPreviewQueue.Target(id: target.id, windowID: $0) }
    }

    func cancel() {
        generation += 1
        discoveryTimeout?.cancel()
        discoveryTimeout = nil
        captureTimeout?.cancel()
        captureTimeout = nil
        legacy?.cancel()
        legacy = nil
        windows = nil
        queue.reset()
        images = [:]
        unavailable = []
        capturedAt = [:]
        selectedID = nil
        notice = ""
    }

    private func next(version: Int) {
        guard generation == version, let windows else { return }
        while let request = queue.next() {
            guard let window = windows[request.target.windowID] else {
                _ = queue.finish(request, at: ProcessInfo.processInfo.systemUptime)
                unavailable.insert(request.target.id)
                continue
            }
            capture(window, request: request, version: version)
            break
        }
    }

    private func capture(_ window: SCWindow, request: WindowPreviewQueue.Request, version: Int) {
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
            DispatchQueue.main.async { self?.finishCapture(request, image: image, version: version) }
        }
        if #available(macOS 14.0, *) {
            let deadline = DispatchWorkItem { [weak self] in self?.finishCapture(request, image: nil, version: version) }
            captureTimeout = deadline
            DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: deadline)
            SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) { image, _ in complete(image) }
        } else {
            let capture = SingleWindowFrame(filter: filter, configuration: config, completion: complete)
            legacy = capture
            capture.start()
        }
    }

    private func finishCapture(_ request: WindowPreviewQueue.Request, image: CGImage?, version: Int) {
        let time = ProcessInfo.processInfo.systemUptime
        guard generation == version, queue.finish(request, at: time) else { return }
        captureTimeout?.cancel()
        captureTimeout = nil
        legacy = nil
        let id = request.target.id
        if let image {
            if images.count >= Self.imageLimit, images[id] == nil,
               let oldest = capturedAt.filter({ $0.key != selectedID }).min(by: { $0.value < $1.value })?.key {
                images.removeValue(forKey: oldest)
                capturedAt.removeValue(forKey: oldest)
            }
            images[id] = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
            capturedAt[id] = time
            unavailable.remove(id)
        } else {
            unavailable.insert(id)
        }
        next(version: version)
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
    private var frameSubmitted = false // Used only by the serial frame queue.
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
        guard !frameSubmitted, type == .screen, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int, raw == SCFrameStatus.complete.rawValue,
              let buffer = sampleBuffer.imageBuffer else { return }
        let source = CIImage(cvPixelBuffer: buffer)
        guard let image = context.createCGImage(source, from: source.extent) else { return }
        frameSubmitted = true
        DispatchQueue.main.async { [weak self] in self?.finish(image) }
    }
}
