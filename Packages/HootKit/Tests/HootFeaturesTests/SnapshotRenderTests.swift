import AppKit
@testable import HootFeatures
import SwiftUI
import XCTest

/// Renders views to PNG for visual review, in Light and Dark.
/// Only runs when HOOT_SNAPSHOT_DIR is set: `HOOT_SNAPSHOT_DIR=/some/dir make test`.
@MainActor
final class SnapshotRenderTests: XCTestCase {
    func testRenderPopover() throws {
        let dir = try XCTUnwrap(
            ProcessInfo.processInfo.environment["HOOT_SNAPSHOT_DIR"].map { URL(fileURLWithPath: $0) },
            "set HOOT_SNAPSHOT_DIR to render snapshots"
        )
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            let view = PopoverRootView(model: PopoverModel(onOpenSettings: {}))
                // The real panel uses a translucent material; render on the opaque fallback colour.
                .background(scheme == .dark ? Color(white: 0.125) : Color(white: 0.96))
                .environment(\.colorScheme, scheme)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.nsImage)
            let tiff = try XCTUnwrap(image.tiffRepresentation)
            let png = try XCTUnwrap(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
            try png.write(to: dir.appendingPathComponent("popover-\(name).png"))
        }
    }

    override func invokeTest() {
        guard ProcessInfo.processInfo.environment["HOOT_SNAPSHOT_DIR"] != nil else { return }
        super.invokeTest()
    }
}
