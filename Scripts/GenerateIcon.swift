import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// Original EasyMacTools icon, rendered at 1024px and rasterized into the macOS iconset.
let size = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                    bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}
func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: radius, cornerHeight: radius, transform: nil)
}
func stroke(_ path: CGPath, _ paint: CGColor, _ width: CGFloat) {
    ctx.addPath(path); ctx.setStrokeColor(paint); ctx.setLineWidth(width)
    ctx.setLineCap(.round); ctx.setLineJoin(.round); ctx.strokePath()
}
let tile = rounded(94, 94, 836, 836, 190)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 35, color: color(0.03, 0.10, 0.17, 0.35))
ctx.addPath(tile); ctx.setFillColor(color(0.07, 0.15, 0.22)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(tile); ctx.clip()
let gradient = CGGradient(colorsSpace: space, colors: [color(0.09, 0.34, 0.40), color(0.035, 0.10, 0.20)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 180, y: 910), end: CGPoint(x: 850, y: 120), options: [])
ctx.restoreGState()
stroke(rounded(98, 98, 828, 828, 186), color(0.55, 0.85, 0.86, 0.28), 5)

// Monitor body: distinct inset screen with an illuminated edge.
ctx.addPath(rounded(217, 282, 590, 460, 90))
ctx.setFillColor(color(0.025, 0.10, 0.16)); ctx.fillPath()
stroke(rounded(217, 282, 590, 460, 90), color(0.55, 0.88, 0.87, 0.73), 11)
let separator = CGMutablePath()
separator.move(to: CGPoint(x: 260, y: 640)); separator.addLine(to: CGPoint(x: 765, y: 640))
stroke(separator, color(0.55, 0.88, 0.87, 0.24), 6)
for (index, x) in [CGFloat(285), 320, 355].enumerated() {
    ctx.setFillColor(index == 0 ? color(0.34, 0.95, 0.72) : color(0.50, 0.72, 0.77, 0.65))
    ctx.fillEllipse(in: CGRect(x: x, y: 676, width: 15, height: 15))
}
let pulse = CGMutablePath()
pulse.move(to: CGPoint(x: 281, y: 494))
for point in [CGPoint(x: 375, y: 494), CGPoint(x: 424, y: 570), CGPoint(x: 498, y: 405),
              CGPoint(x: 567, y: 591), CGPoint(x: 624, y: 494), CGPoint(x: 743, y: 494)] {
    pulse.addLine(to: point)
}
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 24, color: color(0.30, 0.95, 0.78, 0.65))
stroke(pulse, color(0.38, 0.96, 0.78), 28)
ctx.restoreGState()
let foot = CGMutablePath()
foot.move(to: CGPoint(x: 512, y: 280)); foot.addLine(to: CGPoint(x: 512, y: 230))
foot.move(to: CGPoint(x: 408, y: 229)); foot.addLine(to: CGPoint(x: 616, y: 229))
stroke(foot, color(0.55, 0.88, 0.87, 0.85), 20)

let output = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Assets/AppIcon.png")
let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, ctx.makeImage()!, nil)
guard CGImageDestinationFinalize(destination) else { fatalError("Unable to render icon") }
