import AppKit
import CoreImage
import CoreMedia
import ScreenCaptureKit

/// ScreenCaptureKit can remain silent at a page boundary. Wait for a
/// post-wheel frame and a quiet interval, but never extend the finish deadline.
struct ScreenshotFrameTiming {
    static let quiet: TimeInterval = 0.22
    static let maximumWait: TimeInterval = 1
    var lastWheel: TimeInterval = -.infinity
    var lastFrame: TimeInterval?
    var finishDeadline: TimeInterval?

    func nextCheck() -> TimeInterval? {
        guard let lastFrame, lastFrame >= lastWheel else { return finishDeadline }
        return min(lastFrame + Self.quiet, finishDeadline ?? .infinity)
    }
}

/// All frame and stitching state lives on this queue. AppKit receives only
/// completed images/status updates; cancelled generations cannot update the UI.
final class ScreenshotCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    enum Update {
        case image(CGImage, String)
        case notice(String)
        case finished(ScreenshotStitcher?, String?)
        case failed(String)
    }
    private let queue: DispatchQueue
    private lazy var context = CIContext(options: [.cacheIntermediates: false])
    private var stream: SCStream? // Main thread only.
    private var cancelled = false // Frame queue only.
    private var pending: DispatchWorkItem?
    private var pendingImage: CGImage?
    private var changingSince: TimeInterval?
    private var matchWarning: String?
    private var stitcher: ScreenshotStitcher?
    private var timing = ScreenshotFrameTiming()
    private var receivedFirst = false
    private var starting = false
    private var stopped = false
    private var timeout: DispatchWorkItem?
    private let scrolling: Bool
    private let callback: (Update) -> Void

    init(scrolling: Bool, continuing: ScreenshotStitcher? = nil,
         queue: DispatchQueue = DispatchQueue(label: "com.unagi.easymactools.screenshot", qos: .userInitiated),
         callback: @escaping (Update) -> Void) {
        self.queue = queue
        self.scrolling = scrolling; self.stitcher = continuing; self.callback = callback
    }

    func start(screenID: CGDirectDisplayID, source: CGRect, scale: CGFloat) {
        let deadline = DispatchWorkItem { [weak self] in self?.fail("读取屏幕超时。请检查屏幕录制权限或重新选区。") }
        timeout = deadline
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: deadline)
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { [weak self] content, error in
            DispatchQueue.main.async {
                guard let self, !self.stopped else { return }
                guard let content, let display = content.displays.first(where: { $0.displayID == screenID }) else {
                    self.fail("无法读取显示器：\(error?.localizedDescription ?? "显示器已断开")"); return
                }
                let ownApps = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
                let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
                let config = SCStreamConfiguration()
                config.sourceRect = source
                config.width = max(2, Int((source.width * scale).rounded()))
                config.height = max(2, Int((source.height * scale).rounded()))
                config.pixelFormat = kCVPixelFormatType_32BGRA
                config.minimumFrameInterval = CMTime(value: 1, timescale: 12)
                config.queueDepth = 3
                config.showsCursor = false
                config.capturesAudio = false
                let stream = SCStream(filter: filter, configuration: config, delegate: self)
                self.stream = stream
                do {
                    try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.queue)
                    self.starting = true
                    // Hold the owner until start completes, even if the user
                    // cancels and releases the session while startup is pending.
                    stream.startCapture { [self] error in
                        DispatchQueue.main.async {
                            self.starting = false
                            if self.stopped { self.stopStream(); return }
                            if let error { self.fail("截图启动失败：\(error.localizedDescription)") }
                        }
                    }
                } catch { self.fail("截图输出失败：\(error.localizedDescription)") }
            }
        }
    }

    func wheel() {
        let now = ProcessInfo.processInfo.systemUptime
        queue.async { [weak self] in
            guard let self, !self.cancelled, self.timing.finishDeadline == nil else { return }
            self.timing.lastWheel = now
            // A wheel event can arrive after its frame. Keep the candidate
            // but defer matching until the input has also quieted down.
            if self.pendingImage != nil { self.scheduleCheck(at: now + ScreenshotFrameTiming.quiet) }
        }
    }

    func finish() {
        let deadline = ProcessInfo.processInfo.systemUptime + ScreenshotFrameTiming.maximumWait
        queue.async { [weak self] in
            guard let self, !self.cancelled, self.timing.finishDeadline == nil else { return }
            self.timing.finishDeadline = deadline
            self.scheduleCheck(at: self.timing.nextCheck() ?? deadline)
        }
    }

    private func scheduleCheck(at time: TimeInterval) {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.cancelled else { return }
            self.pending = nil
            self.processPending()
            if self.timing.finishDeadline != nil { self.complete() }
        }
        pending = work
        queue.asyncAfter(deadline: .now() + max(0, time - ProcessInfo.processInfo.systemUptime), execute: work)
    }

    // Frame queue only. Stream errors and capacity limits must also flatten
    // the accepted strips before stop() clears the session.
    private func complete(_ message: String? = nil) {
        guard !cancelled else { return }
        cancelled = true
        pending?.cancel(); pending = nil; pendingImage = nil
        if stitcher?.consolidate() == false {
            emit(.finished(nil, "无法合成长图，已保留本次滚动前的截图。"))
        } else {
            emit(.finished(stitcher, message ?? matchWarning))
        }
    }

    func stop() {
        stopped = true
        timeout?.cancel(); timeout = nil
        queue.async { [weak self] in
            self?.cancelled = true; self?.pending?.cancel(); self?.pending = nil; self?.pendingImage = nil; self?.stitcher = nil
        }
        if !starting { stopStream() }
    }

    private func stopStream() {
        guard let stream else { return }
        self.stream = nil
        // Keep the output/delegate alive until the asynchronous stop completes.
        stream.stopCapture { [self] _ in _ = self }
    }

    private func fail(_ message: String) {
        guard !stopped else { return }
        if scrolling {
            queue.async { [weak self] in self?.complete(message) }
        } else {
            callback(.failed(message)); stop()
        }
    }

    private func emit(_ update: Update) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.stopped else { return }
            self.timeout?.cancel(); self.timeout = nil
            self.callback(update)
            if case .finished = update { self.stop() }
            else if !self.scrolling { self.stop() }
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in self?.fail("屏幕捕获已中断：\(error.localizedDescription)") }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !cancelled, type == .screen, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int, raw == SCFrameStatus.complete.rawValue,
              let buffer = sampleBuffer.imageBuffer else { return }
        receiveFrame {
            let ciImage = CIImage(cvPixelBuffer: buffer)
            return context.createCGImage(ciImage, from: ciImage.extent)
        }
    }

    // Decode only frames that can contribute to the current capture.
    func receiveFrame(_ decode: () -> CGImage?) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard !cancelled else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let deadline = timing.finishDeadline, now >= deadline {
            processPending(); complete(); return
        }
        let waitingForWheelFrame = timing.finishDeadline != nil && timing.lastWheel.isFinite
        guard !receivedFirst || (scrolling && (now - timing.lastWheel < 2 || waitingForWheelFrame)),
              let image = decode() else { return }
        timing.lastFrame = now
        if !receivedFirst {
            receivedFirst = true
            guard scrolling else { emit(.image(image, "截图已就绪")); return }
            guard image.height >= ScreenshotSignature.minimumHeight else {
                complete("长截图选区至少需要 \(ScreenshotSignature.minimumHeight) 像素高，请重新选区。"); return
            }
            emit(.notice("将鼠标放在选区内，缓慢滚动；完成后点“完成”"))
            if stitcher == nil {
                guard let initial = ScreenshotStitcher(image) else {
                    complete("选区超过长截图容量限制，请缩小选区。"); return
                }
                stitcher = initial
                if let deadline = timing.finishDeadline { scheduleCheck(at: timing.nextCheck() ?? deadline) }
                return
            }
            // On resume, match the first frame against the previous viewport.
            // It may have moved while the result panel was open.
        }
        // Debounce real screen updates, not wheel deltas. Inertial scrolling and
        // smooth animation must settle before comparing overlapping content.
        pendingImage = image
        if changingSince == nil { changingSince = now }
        if let since = changingSince, now - since > 2 {
            emit(.notice("画面仍在滚动或持续变化，等待停止后匹配；请避开动画区域"))
            changingSince = now
        }
        scheduleCheck(at: timing.nextCheck() ?? now + ScreenshotFrameTiming.quiet)
    }

    private func processPending() {
        guard !cancelled, let image = pendingImage else { return }
        pendingImage = nil; changingSince = nil
        guard let result = stitcher?.add(image), let stitcher else { return }
        matchWarning = nil
        switch result {
        case .appended:
            emit(.notice("已拼接 \(stitcher.width) × \(stitcher.height) 像素 · 可向上或向下继续"))
        case .revisited: emit(.notice("已返回捕获过的区域，已去重；可继续滚动"))
        case .duplicate: emit(.notice("画面无变化或已到边界，未添加重复内容"))
        case .unreliable:
            let warning = "无法可靠匹配，已保留原图。请滚回上一位置、减慢滚动，选区避开固定栏和动画。"
            matchWarning = warning
            emit(.notice(warning))
        case .limit:
            complete("已达到长图上限（24000 像素高或 4000 万像素）。已保留完成部分，可复制或保存。")
        }
    }
}
