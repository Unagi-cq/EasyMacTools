import CoreGraphics
import Foundation

/// AppKit global coordinates are in points with an upward Y axis. Stream source
/// rectangles use display-local points with a downward Y axis, even on Retina.
enum ScreenshotGeometry {
    static func toolbarOrigin(selection: CGRect, panel: CGSize, visible: CGRect) -> CGPoint {
        let gap: CGFloat = 8
        let maxX = max(visible.minX, visible.maxX - panel.width)
        let maxY = max(visible.minY, visible.maxY - panel.height)
        let x = min(maxX, max(visible.minX, selection.midX - panel.width / 2))
        let y = min(maxY, max(visible.minY, selection.midY - panel.height / 2))
        let below = selection.minY - gap - panel.height
        let above = selection.maxY + gap
        if below >= visible.minY { return CGPoint(x: x, y: min(maxY, below)) }
        if above <= maxY { return CGPoint(x: x, y: max(visible.minY, above)) }
        if selection.maxX + gap <= maxX { return CGPoint(x: selection.maxX + gap, y: y) }
        if selection.minX - gap - panel.width >= visible.minX {
            return CGPoint(x: selection.minX - gap - panel.width, y: y)
        }
        // For a full-screen selection keep the draggable toolbar accessible.
        return CGPoint(x: x, y: min(maxY, visible.minY + gap))
    }

    static func sourceRect(selection: CGRect, screen: CGRect) -> CGRect {
        let rect = selection.intersection(screen)
        return CGRect(x: rect.minX - screen.minX, y: screen.maxY - rect.maxY,
                      width: rect.width, height: rect.height)
    }
}

/// Small, full-height luminance signatures preserve pixel-accurate vertical
/// offsets without comparing every Retina pixel. The scrollbar is excluded.
struct ScreenshotSignature {
    static let minimumHeight = 32
    let width = 40
    let height: Int
    let values: [UInt8]

    init?(_ image: CGImage) {
        height = image.height
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &rgba, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let interior = image.cropping(to: CGRect(x: image.width / 10, y: 0,
                                                       width: max(1, image.width * 8 / 10), height: height)) else { return nil }
        // Bitmap row order already agrees with CGImage's top-first crop rows.
        // Applying an AppKit-style flip here would reverse scroll direction.
        context.interpolationQuality = .low
        context.draw(interior, in: CGRect(x: 0, y: 0, width: width, height: height))
        values = stride(from: 0, to: rgba.count, by: 4).map {
            let red = Int(rgba[$0]) * 77
            let green = Int(rgba[$0 + 1]) * 150
            let blue = Int(rgba[$0 + 2]) * 29
            return UInt8((red + green + blue) >> 8)
        }
    }

    func error(to other: Self, offset: Int) -> Double {
        let start = max(0, -offset), end = min(height, height - offset)
        // Ignore narrow fixed headers/footers for matching. A selection should
        // still exclude sticky UI: it cannot be represented as a scrolling page.
        let margin = min(height / 10, (end - start) / 8)
        let lower = start + margin, upper = end - margin
        guard lower < upper else { return .infinity }
        let step = max(1, (upper - lower) / 60)
        var error = 0, samples = 0
        for y in stride(from: lower, to: upper, by: step) {
            for x in 0..<width {
                error += abs(Int(values[(y + offset) * width + x]) - Int(other.values[y * width + x]))
                samples += 1
            }
        }
        return Double(error) / Double(max(1, samples))
    }

    enum Match: Equatable { case duplicate, moved(Int), unreliable }
    func match(_ other: Self) -> Match {
        guard height == other.height, height >= Self.minimumHeight else { return .unreliable }
        if error(to: other, offset: 0) < 0.8 { return .duplicate }
        let maxShift = height * 3 / 4 // Require at least 25% overlap.
        var scores: [(Int, Double)] = []
        for offset in -maxShift...maxShift where offset != 0 {
            scores.append((offset, error(to: other, offset: offset)))
        }
        guard let best = scores.min(by: { $0.1 < $1.1 }), best.1 < 7 else { return .unreliable }
        // Blank/repeated patterns must not produce arbitrary offsets. Neighbour
        // offsets may be similar due to antialiasing, so compare distinct peaks.
        let rival = scores.filter { abs($0.0 - best.0) > 3 }.map(\.1).min() ?? .infinity
        guard rival > max(best.1 * 1.35, best.1 + 1.0) else { return .unreliable }
        return .moved(best.0)
    }
}

/// Tracks the current document position independently of the accumulated bounds.
/// Reversing through captured content moves the anchor without duplicating rows.
struct ScreenshotStitcher {
    enum Result: Equatable { case appended(Int), revisited, duplicate, unreliable, limit }
    // After consolidation the base spans the accumulated bounds, while the
    // anchor still describes the last viewport (possibly inside those bounds).
    private(set) var baseImage: CGImage
    private var topStrips: [CGImage] = []
    private var bottomStrips: [CGImage] = []
    var width: Int { baseImage.width }
    var height: Int { maximum - minimum }
    private var anchor: ScreenshotSignature
    private(set) var position = 0
    private(set) var minimum = 0
    private(set) var maximum: Int
    private(set) var acceptedFrames = 1
    let pixelLimit: Int
    let heightLimit: Int

    init?(_ image: CGImage, pixelLimit: Int = 40_000_000, heightLimit: Int = 24_000) {
        guard image.height >= ScreenshotSignature.minimumHeight,
              image.width * image.height <= pixelLimit, image.height <= heightLimit,
              let signature = ScreenshotSignature(image) else { return nil }
        baseImage = image; anchor = signature; maximum = image.height
        self.pixelLimit = pixelLimit; self.heightLimit = heightLimit
    }

    mutating func add(_ frame: CGImage) -> Result {
        guard frame.width == width, frame.height == anchor.height,
              let signature = ScreenshotSignature(frame) else { return .unreliable }
        switch anchor.match(signature) {
        case .duplicate: return .duplicate
        case .unreliable: return .unreliable
        case let .moved(delta):
            let next = position + delta
            let low = min(minimum, next), high = max(maximum, next + frame.height)
            let height = high - low
            guard height <= heightLimit, frame.width * height <= pixelLimit else { return .limit }
            let top = minimum - low, bottom = high - maximum
            if top + bottom > 0 {
                // CGImage.cropping alone retains the entire input frame. Draw
                // only the new rows into an independently owned bitmap.
                let rows = top + bottom
                let rect = CGRect(x: 0, y: top > 0 ? 0 : frame.height - rows, width: width, height: rows)
                guard let crop = frame.cropping(to: rect),
                      let context = bitmap(rows: rows) else { return .limit }
                context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: rows))
                guard let strip = context.makeImage() else { return .limit }
                if top > 0 { topStrips.append(strip) }
                else { bottomStrips.append(strip) }
            }
            position = next; minimum = low; maximum = high; anchor = signature
            acceptedFrames += 1
            return top + bottom > 0 ? .appended(top + bottom) : .revisited
        }
    }

    private func bitmap(rows: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: rows, bitsPerComponent: 8,
                  bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// Called only at Finish. Preserve the viewport signature and coordinates
    /// so the next session can resume from either end or from a revisited area.
    mutating func consolidate() -> Bool {
        guard !topStrips.isEmpty || !bottomStrips.isEmpty else { return true }
        guard let context = bitmap(rows: height) else { return false }
        var y = height
        func draw(_ part: CGImage) {
            y -= part.height
            context.draw(part, in: CGRect(x: 0, y: y, width: part.width, height: part.height))
        }
        // Release each strip as the destination grows. On allocation failure
        // the capture discards this working copy and keeps the previous result.
        while let strip = topStrips.popLast() { draw(strip) }
        draw(baseImage)
        bottomStrips.reverse()
        while let strip = bottomStrips.popLast() { draw(strip) }
        guard let combined = context.makeImage() else { return false }
        baseImage = combined
        return true
    }
}
