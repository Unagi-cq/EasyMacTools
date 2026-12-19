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

let toolbarSize = ScreenshotActions.size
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
check(windowSelection.target(at: CGPoint(x: 250, y: 550), on: selectionScreen, hit: 2)?.id == 2,
      "A click-through top surface does not mask the real window underneath")
check(windowSelection.target(at: CGPoint(x: 250, y: 550), on: selectionScreen, hit: 99)?.id == 1,
      "Fall back to visible stacking order for excluded system surfaces")
let smallPanels = ScreenshotWindowSelection(records: [
    windowRecord(10, bounds: CGRect(x: -105, y: 100, width: 110, height: 60), rank: 0),
    windowRecord(11, bounds: CGRect(x: 0, y: 100, width: 88, height: 48), rank: 1)
], primaryTop: 900, excludedPID: 99, eligiblePIDs: [10])
check(smallPanels.target(at: CGPoint(x: 2, y: 780), on: selectionScreen)?.id == 11,
      "A clipped sliver does not block a small selectable panel")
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

// Use synthetic photos for both preview and export; never read a desktop or the pasteboard.
func solid(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, width: Int = 240, height: Int = 160) -> CGImage {
    let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
    c.fill(CGRect(x: 0, y: 0, width: width, height: height))
    c.setFillColor(CGColor(gray: 0, alpha: 1))
    c.fill(CGRect(x: 0, y: height * 3 / 4, width: width, height: height / 4))
    return c.makeImage()!
}
let photos = [solid(1,0,0), solid(0,1,0), solid(0,0,1)]
var style = StudioStyle()
check(StudioRenderer.render([], style: style) == nil)
check(StudioRenderer.render(photos + photos, style: style) == nil)
for frame in StudioStyle.Frame.allCases {
    style.frame = frame
    for format in StudioStyle.Format.allCases {
        style.format = format
        for angle in [-30.0, 0, 30] {
            style.angle = angle
            let output = StudioRenderer.render(photos, style: style, limit: 640)!
            check(max(output.width, output.height) == 640)
            if format == .wide { check(output.height == 360) }
            if format == .square { check(output.height == 640) }
            if format == .portrait { check(output.width == 512) }
            let pixels = NSBitmapImageRep(cgImage: output)
            for (i, x) in [0.19, 0.5, 0.81].enumerated() {
                let color = pixels.colorAt(x: Int(Double(output.width) * x), y: output.height / 2)!.usingColorSpace(.sRGB)!
                check([color.redComponent, color.greenComponent, color.blueComponent][i] > 0.92, "Photo order and perspective")
            }
        }
    }
}
style = StudioStyle()
style.frame = .floating
let upright = NSBitmapImageRep(cgImage: StudioRenderer.render([photos[0]], style: style, limit: 500)!)
check(upright.colorAt(x: 250, y: upright.pixelsHigh / 5)!.usingColorSpace(.sRGB)!.redComponent < 0.1, "Top stripe remains at top")
let tall = StudioRenderer.render([solid(0,1,0,width: 48,height: 24000)], style: style)!
check(tall.height == 3840 && tall.width > 0)
print("PASS: studio perspective, three frames, four aspect ratios, photo order, orientation and long-image bounds")

func mood(cpu: Double = 0.2, memory: Double = 0.4, battery: Double? = nil, charging: Bool = false,
          download: Double = 0, idle: Bool = false) -> CatMood {
    CatMood.resolve(cpu: cpu, memory: memory, battery: battery, charging: charging,
                    pluggedIn: charging, download: download, idle: idle)
}
check(mood() == .normal && mood(cpu: 0.09) == .sleepy && mood(cpu: 0.8) == .busy)
check(mood(cpu: 1, memory: 0.9) == .memory && mood(memory: 1, battery: 0.1) == .low)
check(mood(battery: 0.1, charging: true) == .charging && mood(download: 10_000_000) == .running)
check(mood(idle: true) == .resting)
check(DesktopCat.clamp(CGRect(x: -2000, y: 1190, width: 180, height: 150),
                       inside: CGRect(x: -1600, y: 100, width: 1600, height: 1100)) == CGPoint(x: -1600, y: 1050))
print("PASS: desktop cat priority and multi-display bounds")

do {
    let long = solid(0, 1, 0, width: 100, height: 5000)
    var settings = StudioStyle()
    settings.angle = 0
    settings.shadow = false
    let native = StudioRenderer.render([long], style: settings, limit: nil)!
    check(native.height > long.height && native.width > long.width)
    check(StudioRenderer.render([long], style: settings, limit: 1080)?.height == 1080)
    settings.format = .square
    let huge = solid(0, 0, 1, width: 48, height: 24000)
    check(StudioRenderer.layout([huge], style: settings, limit: nil)?.fitsBudget == false)
    check(StudioRenderer.render([huge], style: settings, limit: nil) == nil)
    let owner = NSObject()
    let pin = StudioSession.Pin(id: ObjectIdentifier(owner), image: NSImage(cgImage: photos[1], size: .zero))
    let session = StudioSession(original: photos[0], pins: [pin])
    session.toggle(pin)
    check(session.selected == [pin.id])
    session.refresh { _ in check(false, "Superseded export should be discarded") }
    session.remove(pin.id)
    session.toggle(pin)
    check(session.pins.isEmpty && session.selected.isEmpty && !session.rendering)
    session.invalidate()
    check(PinBudget.accepts(count: 11, used: 255 << 20, adding: 1 << 20))
    check(!PinBudget.accepts(count: 12, used: 0, adding: 4))
    check(!PinBudget.accepts(count: 2, used: 255 << 20, adding: 2 << 20))
    print("PASS: native and limited studio output, canvas budget, removed pins and pin capacity")
}

do {
    var granted = false
    let access = ScreenAccess(preflight: { granted })
    var updates: [Bool] = []
    let subscription = access.changes.sink { updates.append(access.allowed) }
    granted = true
    check(access.refresh() && access.refresh())
    granted = false
    check(!access.refresh() && updates == [true, false])
    subscription.cancel()
    print("PASS: screen access changes are shared once per transition")
}

do {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("capture.png")
    var results: [Result<Data, Error>] = []
    for destination in [nil, file, dir] {
        ScreenshotPNG.write(photos[0], to: destination) { result in
            check(Thread.isMainThread)
            results.append(result)
        }
    }
    let deadline = Date().addingTimeInterval(10)
    while results.count < 3 && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    check(results.count == 3)
    let png = try results[0].get()
    let saved = try Data(contentsOf: file)
    let encoded = try results[1].get()
    check(saved == encoded)
    for data in [png, saved] {
        let decoded = NSBitmapImageRep(data: data)
        check(decoded?.pixelsWide == photos[0].width && decoded?.pixelsHigh == photos[0].height)
    }
    if case .success = results[2] { check(false, "Writing to a directory must fail") }
    print("PASS: background PNG encoding, atomic file output, write failure and main-thread callbacks")
}
