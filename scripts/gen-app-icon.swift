#!/usr/bin/env swift
// Draws Hoot's app icon: the Commit owl (same geometry as HootDesign's OwlIcon, on its 18-unit grid)
// in white on a black squircle lit by a soft blue-to-violet glow.
//
//   swift scripts/gen-app-icon.swift [output folder]   (default: Hoot/Assets.xcassets/AppIcon.appiconset)
//
// Writes icon_16.png … icon_1024.png; Contents.json maps them to the macOS icon sizes.

import AppKit
import CoreGraphics

let output = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "Hoot/Assets.xcassets/AppIcon.appiconset"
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

/// The owl on its 18 × 18 grid, y pointing down (as in OwlIcon).
func owlStrokes() -> CGPath {
    let path = CGMutablePath()
    // Tufts: branches up to the ear commits.
    path.move(to: CGPoint(x: 4.1, y: 7.2))
    path.addCurve(to: CGPoint(x: 2.5, y: 3.4), control1: CGPoint(x: 3.3, y: 5.9), control2: CGPoint(x: 2.8, y: 4.7))
    path.move(to: CGPoint(x: 13.9, y: 7.2))
    path.addCurve(to: CGPoint(x: 15.5, y: 3.4), control1: CGPoint(x: 14.7, y: 5.9), control2: CGPoint(x: 15.2, y: 4.7))
    // Bridge between the eyes, beak, smile.
    path.move(to: CGPoint(x: 8, y: 9.6))
    path.addLine(to: CGPoint(x: 10, y: 9.6))
    path.move(to: CGPoint(x: 7.6, y: 12.6))
    path.addLine(to: CGPoint(x: 9, y: 14.6))
    path.addLine(to: CGPoint(x: 10.4, y: 12.6))
    path.move(to: CGPoint(x: 4.4, y: 15.9))
    path.addQuadCurve(to: CGPoint(x: 13.6, y: 15.9), control: CGPoint(x: 9, y: 17.9))
    // Eyes: commits.
    for center in [CGPoint(x: 5.4, y: 9.6), CGPoint(x: 12.6, y: 9.6)] {
        path.addEllipse(in: CGRect(x: center.x - 2.6, y: center.y - 2.6, width: 5.2, height: 5.2))
    }
    return path.copy(strokingWithWidth: 1.3, lineCap: .round, lineJoin: .round, miterLimit: 10)
}

func owlFills() -> CGPath {
    let path = CGMutablePath()
    for (center, radius) in [
        (CGPoint(x: 2.4, y: 2.6), 1.05), (CGPoint(x: 15.6, y: 2.6), 1.05), // ear commits
        (CGPoint(x: 5.4, y: 9.6), 1.1), (CGPoint(x: 12.6, y: 9.6), 1.1), // pupils
    ] as [(CGPoint, CGFloat)] {
        path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }
    return path
}

/// One icon on Apple's macOS grid: a 824-point squircle centred on a 1024 canvas, scaled to `pixels`.
func render(pixels: Int) -> CGImage {
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.interpolationQuality = .high
    let scale = CGFloat(pixels) / 1024
    context.scaleBy(x: scale, y: scale)
    // Flip so y points down, like the owl's grid.
    context.translateBy(x: 0, y: 1024)
    context.scaleBy(x: 1, y: -1)

    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

    // Drop shadow, as on the system's icons.
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 28 * scale, color: rgb(0x000000, 0.35))
    context.addPath(shape)
    context.setFillColor(rgb(0x000000))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(shape)
    context.clip()
    // Black, a touch lighter at the top.
    context.drawLinearGradient(
        gradient([(rgb(0x1E1E26), 0), (rgb(0x060608), 0.55), (rgb(0x000000), 1)]),
        start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924), options: []
    )
    // Glow: Hoot's accent blue rising from the bottom, violet from the top-left corner.
    context.drawRadialGradient(
        gradient([(rgb(0x3570D4, 0.5), 0), (rgb(0x3570D4, 0.14), 0.5), (rgb(0x3570D4, 0), 1)]),
        startCenter: CGPoint(x: 600, y: 960), startRadius: 0,
        endCenter: CGPoint(x: 600, y: 960), endRadius: 620, options: []
    )
    context.drawRadialGradient(
        gradient([(rgb(0x8A5CF0, 0.32), 0), (rgb(0x8A5CF0, 0.07), 0.5), (rgb(0x8A5CF0, 0), 1)]),
        startCenter: CGPoint(x: 150, y: 120), startRadius: 0,
        endCenter: CGPoint(x: 150, y: 120), endRadius: 560, options: []
    )

    // The owl: 15.3 units wide, centred, white fading to a pale blue at the chin.
    let unit: CGFloat = 29
    let place = CGAffineTransform(translationX: 512 - 9 * unit, y: 512 - 9.3 * unit).scaledBy(x: unit, y: unit)
    // A union, not one combined path: where an ear dot overlaps its tuft, the windings would cancel.
    var transform = place
    let owl = owlStrokes().union(owlFills()).copy(using: &transform)!
    context.saveGState()
    context.setShadow(offset: .zero, blur: 22 * scale, color: rgb(0x7AA9F5, 0.3))
    context.addPath(owl)
    context.setFillColor(rgb(0xFFFFFF))
    context.fillPath()
    context.restoreGState()
    context.addPath(owl)
    context.clip()
    context.drawLinearGradient(
        gradient([(rgb(0xFFFFFF), 0), (rgb(0xFFFFFF), 0.45), (rgb(0xC9DBFF), 1)]),
        start: CGPoint(x: 512, y: 512 - 8 * unit), end: CGPoint(x: 512, y: 512 + 8 * unit), options: []
    )
    context.restoreGState()

    // A hairline rim, brighter along the top edge.
    context.saveGState()
    context.addPath(shape.copy(strokingWithWidth: 3, lineCap: .butt, lineJoin: .round, miterLimit: 10))
    context.clip()
    context.drawLinearGradient(
        gradient([(rgb(0xFFFFFF, 0.28), 0), (rgb(0xFFFFFF, 0.06), 0.4), (rgb(0xFFFFFF, 0.1), 1)]),
        start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924), options: []
    )
    context.restoreGState()

    return context.makeImage()!
}

let master = render(pixels: 1024)
for size in sizes {
    // Small sizes are drawn directly rather than shrunk from 1024, so their edges stay crisp.
    let image = size == 1024 ? master : render(pixels: size)
    let rep = NSBitmapImageRep(cgImage: image)
    let url = URL(fileURLWithPath: output).appendingPathComponent("icon_\(size).png")
    try rep.representation(using: .png, properties: [:])!.write(to: url)
    print("wrote \(url.path)")
}
