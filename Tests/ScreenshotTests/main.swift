import AppKit
import Carbon

func check(_ condition: @autoclosure () -> Bool, _ message: String = "", line: Int = #line) {
    if !condition() { fputs("FAIL screenshot test line \(line): \(message)\n", stderr); exit(1) }
}

func fixture(width: Int = 160, height: Int, start: Int = 0, repeated: Bool = false) -> CGImage {
    var data = [UInt8](repeating: 255, count: width * height * 4)
    for y in 0..<height {
        for x in 0..<width {
            var n = UInt64((repeated ? y % 12 : y + start) * 65537 + x * 31 + 7)
            n = (n ^ (n >> 13)) &* 0x5bd1e995
            let value = UInt8(truncatingIfNeeded: n ^ (n >> 15))
            let i = (y * width + x) * 4
            data[i] = value; data[i + 1] = value; data[i + 2] = value
        }
    }
    return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                   provider: CGDataProvider(data: Data(data) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
}

func pixels(_ image: CGImage) -> [UInt8] {
    let rep = NSBitmapImageRep(cgImage: image)
    return Array(UnsafeBufferPointer(start: rep.bitmapData!, count: rep.bytesPerRow * rep.pixelsHigh))
}

let base = fixture(height: 240, start: 200)
let down = fixture(height: 240, start: 280)
let up = fixture(height: 240, start: 120)
check(ScreenshotSignature(base)!.match(ScreenshotSignature(down)!) == .moved(80), "Downward offset")
check(ScreenshotSignature(base)!.match(ScreenshotSignature(up)!) == .moved(-80), "Upward offset")
check(ScreenshotSignature(base)!.match(ScreenshotSignature(base)!) == .duplicate)
var stitcher = ScreenshotStitcher(base)!
check(stitcher.add(down) == .appended(80))
check(stitcher.height == 320)
check(stitcher.consolidate())
check(pixels(stitcher.baseImage) == pixels(fixture(height: 320, start: 200)), "Downward seam and row orientation")
check(stitcher.add(base) == .revisited, "Reverse without duplicate rows")
check(stitcher.height == 320)
check(stitcher.add(up) == .appended(80))
check(stitcher.consolidate())
check(pixels(stitcher.baseImage) == pixels(fixture(height: 400, start: 120)), "Upward seam preserves all rows")
check(stitcher.add(base) == .revisited)
check(stitcher.add(down) == .revisited)
check(stitcher.add(down) == .duplicate)
check(stitcher.height == 400)
let position = stitcher.position
check(stitcher.add(fixture(height: 240, start: 1200)) == .unreliable, "Missing overlap must fail")
check(stitcher.position == position && stitcher.height == 400, "Failure preserves anchor and image")
check(stitcher.add(fixture(width: 180, height: 240, start: 300)) == .unreliable, "Resizing must fail")
var bounded = ScreenshotStitcher(base, pixelLimit: 160 * 270)!
check(bounded.add(down) == .limit)
check(bounded.height == 240 && bounded.position == 0)
let repeatedA = fixture(height: 240, repeated: true)
let repeatedB = repeatedA.cropping(to: CGRect(x: 0, y: 4, width: 160, height: 230))!
// Different size and ambiguous repetitive patterns cannot silently corrupt output.
check(ScreenshotSignature(repeatedA)!.match(ScreenshotSignature(repeatedB)!) == .unreliable)
var repeatedBytes = pixels(repeatedA)
let rowBytes = 160 * 4
let byteOffset = rowBytes * 4
let tail = Array(repeatedBytes[byteOffset...])
let head = Array(repeatedBytes[..<byteOffset])
repeatedBytes = tail + head
let shifted = CGImage(width: 160, height: 240, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: repeatedA.bitmapInfo,
                      provider: CGDataProvider(data: Data(repeatedBytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
check(ScreenshotSignature(repeatedA)!.match(ScreenshotSignature(shifted)!) == .unreliable, "Repeated content is ambiguous")
print("PASS: exact seam pixels, up/down offsets, reversing, duplicates, missing overlap, repeated content, resize and capacity")

for height in [24, 31] {
    check(ScreenshotStitcher(fixture(height: height)) == nil, "Undersized scrolling capture rejected")
}
for height in [32, 48, 240] {
    var short = ScreenshotStitcher(fixture(height: height))!
    check(short.add(fixture(height: height, start: 8)) == .appended(8), "Eligible pixel height")
}
print("PASS: scrolling pixel minimum including 24-point Retina selections")

var strips = ScreenshotStitcher(base)!
for start in [280, 360] { check(strips.add(fixture(height: 240, start: start)) == .appended(80)) }
check(strips.add(base) == .revisited)
for start in [120, 40] { check(strips.add(fixture(height: 240, start: start)) == .appended(80)) }
check(strips.baseImage === base && strips.height == 560, "No full image rebuild during scrolling")
check(strips.add(base) == .revisited)
check(strips.consolidate())
check(pixels(strips.baseImage) == pixels(fixture(height: 560, start: 40)), "Both strip orders and seams")
let saved = strips
check(strips.add(base) == .duplicate && strips.add(down) == .revisited)
check(strips.add(fixture(height: 240, start: 400)) == .appended(40), "Resume from an interior viewport")
check(strips.consolidate())
check(pixels(strips.baseImage) == pixels(fixture(height: 600, start: 40)))
check(saved.height == 560 && saved.position == 0, "Cancelling resume can restore the original state")
print("PASS: deferred composition, multiple strips, resume, partial overlap and rollback")

var timing = ScreenshotFrameTiming(lastWheel: 2, lastFrame: 1.9, finishDeadline: 3)
check(timing.nextCheck() == 3, "Wait for a frame after the last wheel event")
timing.lastFrame = 2.1
check(timing.nextCheck() == 2.1 + ScreenshotFrameTiming.quiet, "Wait for a quiet frame")
timing.lastFrame = 2.99
check(timing.nextCheck() == 3, "Animations cannot postpone Finish forever")

// Drive the same serial queue and callbacks as a stream, without recording a display.
func finishedCapture(continuing: ScreenshotStitcher? = nil, first: CGImage, late: CGImage?, expectWarning: Bool = false) -> ScreenshotStitcher {
    var output: ScreenshotStitcher?
    let capture = ScreenshotCapture(scrolling: true, continuing: continuing, queue: .main) { update in
        switch update {
        case let .finished(value, message):
            check(output == nil && (message != nil) == expectWarning, "Single completion with expected status")
            output = value
        case .notice: break
        case .image, .failed: check(false, "Unexpected capture update")
        }
    }
    capture.receiveFrame { first }
    capture.wheel()
    capture.finish()
    capture.finish()
    if let late {
        DispatchQueue.main.async {
            capture.receiveFrame { first }
            capture.receiveFrame { late }
        }
    }
    let deadline = Date().addingTimeInterval(ScreenshotFrameTiming.maximumWait + 1)
    while output == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    capture.stop()
    check(output != nil, "Finish must be bounded even when a frame never arrives")
    return output!
}
let finished = finishedCapture(first: base, late: down)
check(pixels(finished.baseImage) == pixels(fixture(height: 320, start: 200)), "Frame after Finish is included")
let resumed = finishedCapture(continuing: finished, first: down, late: fixture(height: 240, start: 360))
check(pixels(resumed.baseImage) == pixels(fixture(height: 400, start: 200)), "Continue does not reset the image")
let unchanged = finishedCapture(continuing: resumed, first: fixture(height: 240, start: 1200), late: nil, expectWarning: true)
check(unchanged.baseImage === resumed.baseImage, "Unmatched restart preserves the saved image")
var atLimit = ScreenshotStitcher(base, heightLimit: 320)!
check(atLimit.add(down) == .appended(80))
let limited = finishedCapture(continuing: atLimit, first: down, late: fixture(height: 240, start: 360), expectWarning: true)
check(pixels(limited.baseImage) == pixels(finished.baseImage), "Limit preserves all accepted strips")
print("PASS: delayed final frame, bounded finish, resume, unrelated first frame and automatic finish at limit")

let secondary = CGRect(x: -1920, y: -200, width: 1920, height: 1080)
let selected = CGRect(x: -1800, y: 0, width: 800, height: 600)
check(ScreenshotGeometry.sourceRect(selection: selected, screen: secondary) == CGRect(x: 120, y: 280, width: 800, height: 600))
check(ScreenshotGeometry.sourceRect(selection: CGRect(x: -20, y: 100, width: 100, height: 100), screen: secondary).width == 20)
let retina = ScreenshotGeometry.sourceRect(selection: CGRect(x: 10, y: 20, width: 100, height: 80), screen: CGRect(x: 0, y: 0, width: 1440, height: 900))
check(retina == CGRect(x: 10, y: 800, width: 100, height: 80))
check(Int(retina.width * 2) == 200)
print("PASS: negative display origins, different vertical alignment, clipping and Retina point/pixel conversion")

let toolbarSize = CGSize(width: 520, height: 136)
for region in [
    CGRect(x: -1920, y: -190, width: 440, height: 150),
    CGRect(x: -480, y: 640, width: 480, height: 240),
    CGRect(x: -1920, y: -200, width: 400, height: 1080),
    CGRect(x: -450, y: -200, width: 450, height: 1080),
    secondary
] {
    let origin = ScreenshotGeometry.toolbarOrigin(selection: region, panel: toolbarSize, visible: secondary)
    let toolbar = CGRect(origin: origin, size: toolbarSize)
    check(secondary.contains(toolbar), "Toolbar remains on the selected display")
    check(region == secondary || !toolbar.intersects(region), "Place toolbar outside the selection when possible")
}
print("PASS: bottom, top, full-height and full-screen toolbar placement")

check(ScreenshotShortcut.invalidReason(code: 122, modifiers: 0) == nil)
check(ScreenshotShortcut.invalidReason(code: 0, modifiers: 0) != nil)
check(ScreenshotShortcut.invalidReason(code: 8, modifiers: UInt32(cmdKey)) != nil)
check(ScreenshotShortcut.invalidReason(code: 48, modifiers: UInt32(cmdKey)) != nil)
check(ScreenshotShortcut.invalidReason(code: 1, modifiers: UInt32(controlKey | optionKey)) == nil)
print("PASS: F1 accepted, plain typing/editing/system chords protected")

let suite = "EasyMacTools-Screenshot-Tests-\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: suite)!
defer { defaults.removePersistentDomain(forName: suite) }
defaults.set(false, forKey: "screenshotEnabled")
let configured = ScreenshotController(defaults: defaults) { _, _ in noErr }
check(configured.keyCode == 122 && configured.modifiers == 0)
check(configured.setShortcut(code: 1, modifiers: UInt32(controlKey | optionKey)))
let restored = ScreenshotController(defaults: defaults) { code, _ in
    check(code == 2, "Protected switcher shortcut rejected before probing")
    return OSStatus(eventHotKeyExistsErr)
}
check(!restored.setShortcut(code: 2, modifiers: UInt32(controlKey | optionKey)), "Occupied chord rejected")
check(defaults.integer(forKey: "screenshotKeyCode") == 1, "Failed registration preserves preferences")
check(restored.keyCode == 1 && restored.modifiers == UInt32(controlKey | optionKey))
check(!restored.enabled && !restored.listening)
check(!restored.setShortcut(code: ShortcutFormat.defaultKeyCode, modifiers: ShortcutFormat.defaultModifiers), "Switcher chord protected")
defaults.set(0, forKey: "screenshotKeyCode"); defaults.set(0, forKey: "screenshotModifiers")
check(ScreenshotController(defaults: defaults).keyCode == 122, "Invalid saved typing shortcut falls back safely")
print("PASS: screenshot preference persistence, disabled state, conflicts and invalid defaults")

// Window hover selection must follow stacking order rather than window size or
// app grouping, and must not confuse CoreGraphics Y with AppKit's upward Y.
func windowRecord(_ id: UInt32, pid: pid_t = 10, bounds: CGRect, rank: Int, onScreen: Bool = true) -> WindowRecord {
    WindowRecord(id: id, pid: pid, title: "", bounds: bounds, onScreen: onScreen, rank: rank)
}
let selectionScreen = CGRect(x: 0, y: 0, width: 1440, height: 900)
let windowSelection = ScreenshotWindowSelection(records: [
    windowRecord(2, bounds: CGRect(x: 100, y: 100, width: 600, height: 400), rank: 8),
    windowRecord(1, bounds: CGRect(x: 200, y: 200, width: 300, height: 200), rank: 7),
    windowRecord(3, pid: 99, bounds: CGRect(x: 0, y: 0, width: 1440, height: 900), rank: 0),
    windowRecord(4, bounds: CGRect(x: 0, y: 0, width: 1440, height: 900), rank: 1, onScreen: false),
    windowRecord(5, pid: 88, bounds: CGRect(x: 0, y: 0, width: 1440, height: 900), rank: 2),
    windowRecord(6, bounds: CGRect(x: 200, y: 200, width: 30, height: 20), rank: 3)
], primaryTop: 900, excludedPID: 99, eligiblePIDs: [10, 99])
check(windowSelection.targets.map(\.id) == [1, 2], "Own, hidden, helper and ineligible windows excluded")
let hover = windowSelection.target(at: CGPoint(x: 250, y: 550), on: selectionScreen)
check(hover?.id == 1, "Top overlapping window wins, even for the same application")
check(hover?.bounds == CGRect(x: 200, y: 500, width: 300, height: 200), "Window bounds converted from top-down points")
check(windowSelection.target(at: CGPoint(x: 150, y: 450), on: selectionScreen)?.id == 2, "Visible part of lower window remains selectable")
check(windowSelection.target(at: CGPoint(x: 900, y: 200), on: selectionScreen) == nil, "Desktop has no fabricated window")
check(windowSelection.target(at: CGPoint(x: -1, y: 550), on: selectionScreen) == nil)
let spanningSelection = ScreenshotWindowSelection(records: [
    windowRecord(7, bounds: CGRect(x: -200, y: 100, width: 500, height: 400), rank: 0)
], primaryTop: 900, excludedPID: 99, eligiblePIDs: [10])
let leftScreen = CGRect(x: -1920, y: -200, width: 1920, height: 1080)
check(spanningSelection.target(at: CGPoint(x: -100, y: 600), on: leftScreen)?.bounds == CGRect(x: -200, y: 400, width: 200, height: 400))
check(spanningSelection.target(at: CGPoint(x: 100, y: 600), on: selectionScreen)?.bounds == CGRect(x: 0, y: 400, width: 300, height: 400))
let upperSelection = ScreenshotWindowSelection(records: [
    windowRecord(8, bounds: CGRect(x: 0, y: -700, width: 800, height: 600), rank: 0)
], primaryTop: 900, excludedPID: 99, eligiblePIDs: [10])
check(upperSelection.target(at: CGPoint(x: 200, y: 1200), on: CGRect(x: 0, y: 900, width: 1920, height: 1080))?.bounds == CGRect(x: 0, y: 1000, width: 800, height: 600))
print("PASS: window preselection follows z-order, excludes helpers/own/hidden windows and clips across displays")

var gesture = ScreenshotSelectionGesture()
let candidate = CGRect(x: 100, y: 200, width: 500, height: 300)
let canvas = CGRect(x: 0, y: 0, width: 1440, height: 900)
gesture.begin(at: CGPoint(x: 200, y: 300), candidate: candidate)
check(gesture.selection(clippedTo: canvas) == candidate, "A click confirms the hovered window")
gesture.move(to: CGPoint(x: 202, y: 299))
check(!gesture.isDragging && gesture.selection(clippedTo: canvas) == candidate, "Click jitter must not create a tiny region")
gesture.move(to: CGPoint(x: 500, y: 600))
check(gesture.isDragging && gesture.selection(clippedTo: canvas) == CGRect(x: 200, y: 300, width: 300, height: 300))
gesture.move(to: CGPoint(x: 201, y: 301))
check(gesture.isDragging, "Returning near the start must not select the whole window accidentally")
gesture.begin(at: CGPoint(x: 100, y: 100), candidate: nil)
check(gesture.selection(clippedTo: canvas) == nil, "Clicking the desktop is harmless")
gesture.move(to: CGPoint(x: -100, y: -100))
check(gesture.selection(clippedTo: canvas) == CGRect(x: 0, y: 0, width: 100, height: 100), "Reverse drag clips to the starting display")
print("PASS: window clicks, jitter, deliberate/reversed drags, sticky drag mode and desktop clicks")
