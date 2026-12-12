// Draws the background of the download's window (Hoot.dmg): the owl on its branch, between Hoot on the
// left and the Applications folder on the right. The owl is the app's own drawing (HootDesign's
// OwlDrawing.swift, compiled in by `make dmg-background`).
//
//   gen-dmg-background [output folder]   (default: scripts/dmg)
//
// Writes background.png (660 × 420) and background@2x.png. The icons' places are in settings.py.

import AppKit
import CoreGraphics

let output = CommandLine.arguments.dropFirst().first ?? "scripts/dmg"
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let size = CGSize(width: 660, height: 420)
/// The middle of each icon, as in settings.py, and where Finder writes its name.
let icons = [CGPoint(x: 150, y: 225), CGPoint(x: 510, y: 225)]
let labelY: CGFloat = 299.5

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        colorSpace: space,
        components: [
            CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255, CGFloat(hex & 0xFF) / 255, alpha,
        ]
    )!
}

let ink = rgb(0x17233D), amber = rgb(0xF39A1C), face = rgb(0xFFFFFF)

func render(scale: CGFloat) -> CGImage {
    let context = CGContext(
        data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )!
    context.scaleBy(x: scale, y: scale)
    context.translateBy(x: 0, y: size.height)
    context.scaleBy(x: 1, y: -1)

    let sky = CGGradient(
        colorsSpace: space, colors: [rgb(0xFFFFFF), rgb(0xEAF1FC), rgb(0xCBDCF6)] as CFArray, locations: [0, 0.55, 1]
    )!
    context.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])

    // The owl, looking at the Applications folder.
    let unit: CGFloat = 0.165
    let trunk: CGFloat = 244
    context.saveGState()
    context.translateBy(x: size.width / 2 - 575 * unit, y: trunk - 718 * unit)
    context.scaleBy(x: unit, y: unit)
    OwlDrawing.draw(
        OwlDrawing.scene(OwlPose(look: CGPoint(x: 14, y: 4), commit: 1), height: 512), in: context,
        colors: OwlDrawing.Colors(ink: ink, face: face, amber: amber, commit: amber, pupil: nil)
    )
    context.restoreGState()

    // Finder writes names in black or white, depending on the Mac's appearance. This blue is as far
    // from one as from the other, so both can be read.
    context.setFillColor(rgb(0x5A7AB8))
    for (icon, width) in zip(icons, [64.0, 104.0]) {
        let label = CGRect(x: icon.x - width / 2, y: labelY - 11, width: width, height: 22)
        context.addPath(CGPath(roundedRect: label, cornerWidth: 11, cornerHeight: 11, transform: nil))
        context.fillPath()
    }

    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
    let system = NSFont.systemFont(ofSize: 24, weight: .semibold)
    let rounded = system.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 24) } ?? system
    let title = NSAttributedString(
        string: "Drag Hoot to Applications", attributes: [.font: rounded, .foregroundColor: NSColor(cgColor: ink)!]
    )
    title.draw(at: CGPoint(x: (size.width - title.size().width) / 2, y: 44))
    NSGraphicsContext.current = nil
    return context.makeImage()!
}

for (name, scale) in [("background", 1.0), ("background@2x", 2.0)] {
    let rep = NSBitmapImageRep(cgImage: render(scale: scale))
    rep.size = size
    let url = URL(fileURLWithPath: output).appendingPathComponent("\(name).png")
    try rep.representation(using: .png, properties: [:])!.write(to: url)
    print("wrote \(url.path)")
}
