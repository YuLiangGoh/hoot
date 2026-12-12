// Draws the README's banners and GitHub's social preview: Hoot's name beside the owl, whose branch
// grows out of a commit graph. The owl is the app's own drawing (HootDesign's OwlDrawing.swift,
// compiled in by `make banner`).
//
//   make banner
//   gen-banner [output folder]   (default: screenshots)
//
// Writes banner-light.png and banner-dark.png (2560 × 960), and social-preview.png (1280 × 640),
// which is uploaded by hand in the GitHub repository's settings.

import AppKit
import CoreGraphics

let output = CommandLine.arguments.dropFirst().first ?? "screenshots"
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        colorSpace: space,
        components: [
            CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255, CGFloat(hex & 0xFF) / 255, alpha,
        ]
    )!
}

struct Theme {
    let sky: [CGColor]
    let moon: CGColor
    let title: CGColor
    let tagline: CGColor
    let lanes: [CGColor]
    let stars: CGColor?
    let owl: OwlDrawing.Colors

    static let light = Theme(
        sky: [rgb(0xFFFFFF), rgb(0xEAF1FC), rgb(0xCBDCF6)], moon: rgb(0xFFFFFF, 0.9),
        title: rgb(0x17233D), tagline: rgb(0x4A5875), lanes: [rgb(0x2F6BD8), rgb(0x8257D6)], stars: nil,
        owl: OwlDrawing.Colors(
            ink: rgb(0x17233D), face: rgb(0xFFFFFF), amber: rgb(0xF39A1C), commit: rgb(0xF39A1C), pupil: nil
        )
    )
    static let dark = Theme(
        sky: [rgb(0x22376A), rgb(0x14213F), rgb(0x0B1326)], moon: rgb(0xFFFFFF, 0.08),
        title: rgb(0xF7FAFF), tagline: rgb(0xB4C2DE), lanes: [rgb(0x4F8DF5), rgb(0xA07BF0)], stars: rgb(0xFFFFFF, 0.55),
        owl: OwlDrawing.Colors(
            ink: rgb(0x7FA6E8), face: rgb(0xF7FAFF), amber: rgb(0xF6A623), commit: rgb(0xF6A623), pupil: rgb(0x101B33)
        )
    )
}

/// Draws a picture `size` points big, y down.
func render(_ theme: Theme, size: CGSize, scale: CGFloat) -> CGImage {
    // No alpha channel: the picture is opaque.
    let context = CGContext(
        data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )!
    context.scaleBy(x: scale, y: scale)
    context.translateBy(x: 0, y: size.height)
    context.scaleBy(x: 1, y: -1)

    let sky = CGGradient(colorsSpace: space, colors: theme.sky as CFArray, locations: [0, 0.55, 1])!
    context.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])

    let unit: CGFloat = 0.43
    let trunk = (size.height * 0.75).rounded()
    let owl = CGPoint(x: size.width - 1150 * unit - 70, y: trunk - 718 * unit)

    if let stars = theme.stars {
        context.setFillColor(stars)
        for (x, y, radius) in [
            (0.06, 0.13, 1.6), (0.19, 0.08, 1.1), (0.33, 0.17, 1.4), (0.44, 0.07, 1.8), (0.52, 0.26, 1.2), (0.58, 0.12, 1.5),
            (0.9, 0.1, 1.7), (0.95, 0.3, 1.3), (0.86, 0.22, 1.1), (0.49, 0.5, 1.1),
        ] {
            let center = CGPoint(x: size.width * x, y: size.height * y)
            context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
    }
    context.setFillColor(theme.moon)
    let moon = CGPoint(x: owl.x + 560 * unit, y: owl.y + 380 * unit)
    context.fillEllipse(in: CGRect(x: moon.x - 180, y: moon.y - 180, width: 360, height: 360))

    drawGraph(theme, trunk: trunk, width: 60 * unit, end: owl.x + 100 * unit, in: context)

    context.saveGState()
    context.translateBy(x: owl.x, y: owl.y)
    context.scaleBy(x: unit, y: unit)
    OwlDrawing.draw(
        OwlDrawing.scene(OwlPose(look: CGPoint(x: 6, y: 6), commit: 1), height: 512), in: context, colors: theme.owl
    )
    context.restoreGState()

    drawText(theme, baseline: trunk, in: context)
    return context.makeImage()!
}

/// The owl's branch coming in from the left, and two lanes that leave it and join it again. All of
/// it fades in from the left edge.
func drawGraph(_ theme: Theme, trunk: CGFloat, width: CGFloat, end: CGFloat, in context: CGContext) {
    context.saveGState()
    context.beginTransparencyLayer(auxiliaryInfo: nil)
    context.setLineCap(.round)
    for (index, lane) in theme.lanes.enumerated() {
        let depth = trunk + 42 + CGFloat(index) * 34
        let leave = 150 - CGFloat(index) * 110, join = end - 30 - CGFloat(1 - index) * 190
        let path = CGMutablePath()
        path.move(to: CGPoint(x: leave, y: trunk))
        path.addCurve(
            to: CGPoint(x: leave + 90, y: depth), control1: CGPoint(x: leave + 45, y: trunk),
            control2: CGPoint(x: leave + 45, y: depth)
        )
        path.addLine(to: CGPoint(x: join - 90, y: depth))
        path.addCurve(
            to: CGPoint(x: join, y: trunk), control1: CGPoint(x: join - 45, y: depth), control2: CGPoint(x: join - 45, y: trunk)
        )
        context.addPath(path)
        context.setStrokeColor(lane)
        context.setLineWidth(6)
        context.strokePath()
        context.setFillColor(lane)
        for step in [0.22, 0.5, 0.74] {
            let x = leave + 90 + (join - leave - 180) * (step + CGFloat(index) * 0.1)
            context.fillEllipse(in: CGRect(x: x - 10, y: depth - 10, width: 20, height: 20))
        }
    }
    context.setStrokeColor(theme.owl.ink)
    context.setLineWidth(width)
    context.move(to: CGPoint(x: -width, y: trunk))
    context.addLine(to: CGPoint(x: end, y: trunk))
    context.strokePath()
    context.setFillColor(theme.owl.face!)
    for x in stride(from: 110.0, to: end - 80, by: 150) {
        context.fillEllipse(in: CGRect(x: x - 6, y: trunk - 6, width: 12, height: 12))
    }
    context.setBlendMode(.destinationIn)
    let fade = CGGradient(colorsSpace: space, colors: [rgb(0, 0), rgb(0, 1)] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(
        fade, start: .zero, end: CGPoint(x: end * 0.65, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    context.endTransparencyLayer()
    context.restoreGState()
}

func drawText(_ theme: Theme, baseline: CGFloat, in context: CGContext) {
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
    func font(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
        let system = NSFont.systemFont(ofSize: size, weight: weight)
        return system.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? system
    }
    let title = NSAttributedString(string: "Hoot", attributes: [
        .font: font(132, .bold), .foregroundColor: NSColor(cgColor: theme.title)!, .kern: -3,
    ])
    let tagline = NSAttributedString(string: "All your Git repositories,\nin the menu bar.", attributes: [
        .font: font(32, .medium), .foregroundColor: NSColor(cgColor: theme.tagline)!,
    ])
    let bottom = baseline - 52
    tagline.draw(at: CGPoint(x: 92, y: bottom - tagline.size().height))
    title.draw(at: CGPoint(x: 84, y: bottom - tagline.size().height - title.size().height + 12))
}

let banner = CGSize(width: 1280, height: 480)
for (name, theme, size, scale) in [
    ("banner-light", Theme.light, banner, 2.0), ("banner-dark", .dark, banner, 2),
    ("social-preview", .dark, CGSize(width: 1280, height: 640), 1),
] {
    let rep = NSBitmapImageRep(cgImage: render(theme, size: size, scale: scale))
    let url = URL(fileURLWithPath: output).appendingPathComponent("\(name).png")
    try rep.representation(using: .png, properties: [:])!.write(to: url)
    print("wrote \(url.path)")
}
