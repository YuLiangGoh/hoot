import AppKit
@testable import HootDesign
import SwiftUI
import XCTest

/// Renders each gallery section to PNG, named like the design previews, for side-by-side review
/// with `scripts/render-design-previews.sh`. Only runs when HOOT_SNAPSHOT_DIR is set:
/// `HOOT_SNAPSHOT_DIR=build/gallery swift test --package-path Packages/HootKit --filter GallerySnapshotTests`
@MainActor
final class GallerySnapshotTests: XCTestCase {
    override func invokeTest() {
        guard ProcessInfo.processInfo.environment["HOOT_SNAPSHOT_DIR"] != nil else { return }
        super.invokeTest()
    }

    func testRenderGallerySections() throws {
        let dir = try XCTUnwrap(ProcessInfo.processInfo.environment["HOOT_SNAPSHOT_DIR"].map { URL(fileURLWithPath: $0) })
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for section in GallerySection.allCases {
            let url = dir.appendingPathComponent("\(section.rawValue).png")
            let view = GallerySectionView(section).background(Color.white)
            // `ImageRenderer` can't draw AppKit-backed controls such as the Open menu.
            if section == .diffView || section == .commitDetail {
                try renderInWindow(view, to: url)
            } else {
                try render(view, to: url)
            }
        }
        // The menu bar image as the status item draws it, in every state.
        let images = HStack(spacing: 12) {
            ForEach(OwlState.allCases, id: \.self) { state in
                Image(nsImage: OwlIcon.menuBarImage(state)).renderingMode(state == .error ? .original : .template)
            }
        }
        .padding(8)
        .background(Color.white)
        try render(images, to: dir.appendingPathComponent("MenuBarImages.png"))
    }

    private func renderInWindow(_ view: some View, to url: URL) throws {
        let hosting = NSHostingView(rootView: view)
        let size = hosting.fittingSize
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = hosting
        hosting.frame = NSRect(origin: .zero, size: size)
        for _ in 0 ..< 5 {
            hosting.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        }
        let rep = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
    }

    private func render(_ view: some View, to url: URL) throws {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.nsImage)
        let tiff = try XCTUnwrap(image.tiffRepresentation)
        let png = try XCTUnwrap(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
        try png.write(to: url)
    }
}
