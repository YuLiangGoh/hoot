// Draws Hoot's app icon: the owl on its Git branch, in colour, on a rounded square. The owl is the
// app's own drawing (HootDesign's OwlDrawing.swift, compiled in by `make icon`), so the two can't differ.
//
//   make icon
//   gen-app-icon [output folder] [day|night]   (default: Hoot/Assets.xcassets/AppIcon.appiconset day)
//
// Writes icon_16.png … icon_1024.png; Contents.json maps them to the macOS icon sizes.

import AppKit
import CoreGraphics

let arguments = CommandLine.arguments.dropFirst()
let output = arguments.first ?? "Hoot/Assets.xcassets/AppIcon.appiconset"
let isNight = arguments.dropFirst().first == "night"
let sizes = [16, 32, 64, 128, 256, 512, 1024]

let space = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        colorSpace: space,
        components: [
            CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255, CGFloat(hex & 0xFF) / 255, alpha,
        ]
    )!
}

func gradient(_ stops: [(CGColor, CGFloat)]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: stops.map(\.0) as CFArray, locations: stops.map(\.1))!
}

/// One icon on Apple's macOS grid: a 824-point rounded square centred on a 1024 canvas, scaled to `pixels`.
func render(pixels: Int) -> CGImage {
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.interpolationQuality = .high
    let scale = CGFloat(pixels) / 1024
    context.scaleBy(x: scale, y: scale)
    // Flip so y points down, like the owl's drawing.
    context.translateBy(x: 0, y: 1024)
    context.scaleBy(x: 1, y: -1)

    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

    // Drop shadow, as on the system's icons.
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 28 * scale, color: rgb(0x000000, 0.35))
    context.addPath(shape)
    context.setFillColor(rgb(isNight ? 0x101B33 : 0xF4F7FC))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(shape)
    context.clip()
    let sky: [(CGColor, CGFloat)] = isNight
        ? [(rgb(0x2B4478), 0), (rgb(0x16244A), 0.6), (rgb(0x0D1730), 1)]
        : [(rgb(0xFFFFFF), 0), (rgb(0xE9F0FB), 0.55), (rgb(0xC9DAF5), 1)]
    context.drawLinearGradient(
        gradient(sky), start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924), options: []
    )
    // A moon behind the owl's head.
    if pixels > 32 {
        context.setFillColor(isNight ? rgb(0xFFFFFF, 0.09) : rgb(0xFFFFFF, 0.85))
        context.fillEllipse(in: CGRect(x: 196, y: 188, width: 550, height: 550))
    }

    // The smallest sizes show little but the bird; the branch runs off the left edge.
    let isSmall = pixels <= 32
    let unit: CGFloat = isSmall ? 0.92 : 0.67
    context.translateBy(x: isSmall ? 24 : 106, y: isSmall ? 109 : 214)
    context.scaleBy(x: unit, y: unit)
    let colors = isNight
        ? OwlDrawing.Colors(
            ink: rgb(0x7FA6E8),
            face: rgb(0xF7FAFF),
            amber: rgb(0xF6A623),
            commit: rgb(0xF6A623),
            pupil: rgb(0x101B33)
        )
        : OwlDrawing.Colors(ink: rgb(0x17233D), face: rgb(0xFFFFFF), amber: rgb(0xF39A1C), commit: rgb(0xF39A1C), pupil: nil)
    OwlDrawing.draw(
        // The last commit glows: something for the owl to watch.
        OwlDrawing.scene(OwlPose(look: CGPoint(x: 6, y: 6), commit: 1), height: isSmall ? 18 : 512, branchRunsOff: true),
        in: context, colors: colors
    )
    context.restoreGState()

    // A hairline rim.
    context.saveGState()
    context.addPath(shape.copy(strokingWithWidth: 3, lineCap: .butt, lineJoin: .round, miterLimit: 10))
    context.clip()
    let rim: UInt32 = isNight ? 0xFFFFFF : 0x17233D
    context.drawLinearGradient(
        gradient([(rgb(rim, isNight ? 0.28 : 0.05), 0), (rgb(rim, 0.08), 0.4), (rgb(rim, 0.14), 1)]),
        start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924), options: []
    )
    context.restoreGState()

    return context.makeImage()!
}

for size in sizes {
    // Each size is drawn directly rather than shrunk from 1024, so its edges stay crisp.
    let rep = NSBitmapImageRep(cgImage: render(pixels: size))
    let url = URL(fileURLWithPath: output).appendingPathComponent("icon_\(size).png")
    try rep.representation(using: .png, properties: [:])!.write(to: url)
    print("wrote \(url.path)")
}
