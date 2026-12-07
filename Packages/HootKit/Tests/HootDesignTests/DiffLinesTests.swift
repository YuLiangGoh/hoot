@testable import HootDesign
import XCTest

/// The diff's width: what the horizontal scroll reaches, and how far the fills go.
@MainActor
final class DiffLinesTests: XCTestCase {
    func testLongHunkHeaderWidensTheLines() {
        let short = DiffRow(id: 1, kind: .context, oldNumber: 1, newNumber: 1, text: "}")
        let hunk = DiffRow(
            id: 0, kind: .hunk, newNumber: 1, text: "@@ -1,1 +1,1 @@",
            detail: "public enum GallerySection: String, CaseIterable, Sendable, Identifiable {", newCount: 1
        )
        let withHunk = DiffLines([hunk, short])
        let header = CGFloat(hunk.text.count + 1 + hunk.detail.count) * DiffLines.characterWidth
        XCTAssertGreaterThanOrEqual(withHunk.codeWidth, header + HootSpace.s8)
        XCTAssertGreaterThan(withHunk.codeWidth, DiffLines([short]).codeWidth)
    }

    func testLinesAreAtLeastAsWideAsTheirScrollView() {
        let row = DiffRow(id: 0, kind: .added, newNumber: 1, text: "x")
        let lines = DiffLines([row], minWidth: 900)
        XCTAssertEqual(max(lines.minWidth, lines.gutterWidth + lines.codeWidth), 900)
    }
}
