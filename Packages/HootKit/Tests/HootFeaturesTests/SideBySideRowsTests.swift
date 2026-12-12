import Foundation
import HootDesign
@testable import HootFeatures
import HootGit
import HootTestSupport
import XCTest

/// Side-by-side diffs (Phase 21): pairing real diffs from Git, line for line, as the side panel shows them.
final class SideBySideRowsTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUpWithError() throws {
        fixture = try GitFixture()
    }

    override func tearDown() {
        fixture = nil
    }

    /// The rows of the only change at `path` in `dir`, through status and the presentation, as the app does.
    private func rows(_ dir: URL, _ path: String) async throws -> [DiffRow] {
        let repo = try await fixture.open(dir)
        let changes = try await repo.status().changes
        let change = try XCTUnwrap(changes.first { $0.path == path }, "\(changes)")
        guard case let .text(hunks) = try await repo.diff(for: change).content else {
            XCTFail("expected text")
            return []
        }
        return DiffPresentation.rows(hunks)
    }

    /// A repository whose `file` is committed with `old`, then changed to `new` in the working tree.
    private func changed(_ old: String, to new: String) async throws -> [SideBySideRow] {
        let dir = try await fixture.makeRepo()
        try fixture.write(old, to: "file.swift", in: dir)
        try await fixture.commitAll("add file", in: dir)
        try fixture.write(new, to: "file.swift", in: dir)
        return try await SideBySideRows.make(rows(dir, "file.swift"))
    }

    private func text(_ cell: DiffRow?) -> String {
        guard let cell else { return "_" }
        return cell.kind == .noNewline ? "⏎" : cell.text
    }

    /// Each pair as "left|right" texts, `_` for a blank; hunks as "@@".
    private func shape(_ rows: [SideBySideRow]) -> [String] {
        rows.map { row in
            switch row.content {
            case .hunk: "@@"
            case let .pair(left, right):
                "\(text(left))|\(text(right))"
            }
        }
    }

    func testAChangedLineFacesItsNewVersionWithTheChangeMarked() async throws {
        let rows = try await changed("a\nlet total = 10\nc\n", to: "a\nlet total = 12\nc\n")
        XCTAssertEqual(shape(rows), ["@@", "a|a", "let total = 10|let total = 12", "c|c"])
        let pair = rows[2]
        XCTAssertEqual(pair.left?.oldNumber, 2)
        XCTAssertEqual(pair.right?.newNumber, 2)
        XCTAssertEqual(pair.leftChange, 13 ..< 14, "only the 0")
        XCTAssertEqual(pair.rightChange, 13 ..< 14, "only the 2")
        XCTAssertEqual(rows[1].left?.id, rows[1].right?.id, "a context line is the same row on both sides")
    }

    func testUnevenRunsArePaddedWithBlanks() async throws {
        let rows = try await changed("a\nb\nc\nd\ne\n", to: "a\nB\ne\n")
        XCTAssertEqual(shape(rows), ["@@", "a|a", "b|B", "c|_", "d|_", "e|e"])
        let grown = try await changed("a\nb\n", to: "a\nb1\nb2\nb3\n")
        XCTAssertEqual(shape(grown), ["@@", "a|a", "b|b1", "_|b2", "_|b3"])
    }

    func testNewAndDeletedFilesHaveOneEmptySide() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("old\nlines\n", to: "gone.swift", in: dir)
        try await fixture.commitAll("add", in: dir)
        try FileManager.default.removeItem(at: dir.appendingPathComponent("gone.swift"))
        try fixture.write("new\n", to: "new.swift", in: dir)

        let deleted = try await SideBySideRows.make(rows(dir, "gone.swift"))
        XCTAssertEqual(shape(deleted), ["@@", "old|_", "lines|_"])
        XCTAssertEqual(SideBySideRows.lines(deleted, on: .right), [], "nothing after")
        let added = try await SideBySideRows.make(rows(dir, "new.swift"))
        XCTAssertEqual(shape(added), ["@@", "_|new"])
    }

    func testNoNewlineStaysOnItsSide() async throws {
        let rows = try await changed("a\nlast", to: "a\nlast!")
        XCTAssertEqual(shape(rows), ["@@", "a|a", "last|last!", "⏎|⏎"])
        let onlyNew = try await changed("a\nb\n", to: "a\nb")
        XCTAssertEqual(shape(onlyNew), ["@@", "a|a", "b|b", "_|⏎"], "the new side lost its final newline")
        XCTAssertNil(onlyNew[2].leftChange, "identical text: nothing to mark")
    }

    func testRemovalsAfterAdditionsStartANewPair() {
        let rows = [
            DiffRow(id: 0, kind: .hunk, newNumber: 1, text: "@@ -1,2 +1,2 @@"),
            DiffRow(id: 1, kind: .added, newNumber: 1, text: "x"),
            DiffRow(id: 2, kind: .removed, oldNumber: 1, text: "a"),
            DiffRow(id: 3, kind: .added, newNumber: 2, text: "b"),
        ]
        XCTAssertEqual(shape(SideBySideRows.make(rows)), ["@@", "_|x", "a|b"])
    }

    func testChangesAreMarkedOnlyWhenTheLinesShareSomething() {
        XCTAssertTrue(SideBySideRows.changedRanges("abc", "xyz") == (nil, nil), "nothing in common")
        XCTAssertTrue(SideBySideRows.changedRanges("same", "same") == (nil, nil))
        let inserted = SideBySideRows.changedRanges("f(a)", "f(a, b)")
        XCTAssertNil(inserted.0, "nothing removed")
        XCTAssertEqual(inserted.1, 3 ..< 6)
        let tabbed = SideBySideRows.changedRanges("\tx = 1", "\tx = 2")
        XCTAssertEqual(tabbed.0, 8 ..< 9, "offsets in the displayed text, tabs as four spaces")
        let long = String(repeating: "a", count: 2000)
        XCTAssertTrue(SideBySideRows.changedRanges(long, long + "b") == (nil, nil), "too long to compare")
    }

    func testEachSideListsItsLinesInOrderForSelectionAndCopy() async throws {
        let rows = try await changed("a\nb\nc\n", to: "a\nB\nc\n")
        XCTAssertEqual(SideBySideRows.lines(rows, on: .left).map(\.text), ["a", "b", "c"])
        XCTAssertEqual(SideBySideRows.lines(rows, on: .right).map(\.text), ["a", "B", "c"])
        let right = SideBySideRows.lines(rows, on: .right)
        let all = try XCTUnwrap(DiffSelection.all(right))
        XCTAssertEqual(all.text(in: right), "a\nB\nc", "⌘A then ⌘C in the right column: the new file")
    }

    func testSpokenLabelsReadBothSides() async throws {
        let rows = try await changed("a\nold\n", to: "a\nnew\n")
        XCTAssertEqual(SideBySideLines.spokenLabel(rows[1].left, rows[1].right), "Line 1: a", "context once")
        XCTAssertEqual(
            SideBySideLines.spokenLabel(rows[2].left, rows[2].right),
            "Removed, line 2: old; Added, line 2: new"
        )
    }
}
