import HootDesign
import XCTest

/// Selecting whole lines of a diff: moving, extending, all, and what's copied.
final class DiffSelectionTests: XCTestCase {
    /// A hunk header, three lines (one removed, one added) and a note at the end.
    private let rows = [
        DiffRow(id: 0, kind: .hunk, newNumber: 1, text: "@@ -1,2 +1,2 @@", newCount: 2),
        DiffRow(id: 1, kind: .context, oldNumber: 1, newNumber: 1, text: "\tlet a = 1"),
        DiffRow(id: 2, kind: .removed, oldNumber: 2, text: "let b = 2"),
        DiffRow(id: 3, kind: .hunk, newNumber: 9, text: "@@ -9,1 +9,1 @@", newCount: 1),
        DiffRow(id: 4, kind: .added, newNumber: 9, text: "let b = 3"),
        DiffRow(id: 5, kind: .noNewline),
    ]

    func testMovingSkipsHunksAndStopsAtTheEnds() {
        XCTAssertEqual(DiffSelection.moved(nil, by: 1, extending: false, in: rows), DiffSelection(1))
        XCTAssertEqual(DiffSelection.moved(nil, by: -1, extending: false, in: rows), DiffSelection(4))
        XCTAssertEqual(DiffSelection.moved(DiffSelection(2), by: 1, extending: false, in: rows), DiffSelection(4))
        XCTAssertEqual(DiffSelection.moved(DiffSelection(4), by: 1, extending: false, in: rows), DiffSelection(4))
        XCTAssertEqual(DiffSelection.moved(DiffSelection(1), by: -1, extending: false, in: rows), DiffSelection(1))
    }

    func testExtendingKeepsTheAnchor() throws {
        let down = try XCTUnwrap(DiffSelection.moved(DiffSelection(1), by: 1, extending: true, in: rows))
        XCTAssertEqual(down, DiffSelection(anchor: 1, head: 2))
        let further = try XCTUnwrap(DiffSelection.moved(down, by: 1, extending: true, in: rows))
        XCTAssertEqual(further.range, 1 ... 4)
        let back = DiffSelection.moved(further, by: -1, extending: true, in: rows)
        XCTAssertEqual(back, DiffSelection(anchor: 1, head: 2))
        // Upwards from the anchor.
        XCTAssertEqual(DiffSelection.moved(DiffSelection(4), by: -1, extending: true, in: rows)?.range, 2 ... 4)
    }

    func testCopiesTheCodeOnly() throws {
        let all = try XCTUnwrap(DiffSelection.all(rows))
        XCTAssertEqual(all.range, 1 ... 4)
        XCTAssertEqual(all.text(in: rows), "\tlet a = 1\nlet b = 2\nlet b = 3", "no numbers, markers or hunk headers")
        XCTAssertEqual(DiffSelection(2).text(in: rows), "let b = 2")
        XCTAssertNil(DiffSelection.all([rows[0], rows[5]]), "nothing to select")
    }
}
