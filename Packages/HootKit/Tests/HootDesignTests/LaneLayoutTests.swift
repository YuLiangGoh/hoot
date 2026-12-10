@testable import HootDesign
import XCTest

final class LaneLayoutTests: XCTestCase {
    private typealias Line = LaneLayout.Line

    /// "a<b c" is commit `a` with parents `b` and `c`.
    private func commits(_ spec: String...) -> [LaneLayout.Commit] {
        spec.map { item in
            let parts = item.split(separator: "<", maxSplits: 1)
            let parents = parts.count > 1 ? parts[1].split(separator: " ").map(String.init) : []
            return LaneLayout.Commit(id: String(parts[0]), parents: parents)
        }
    }

    private func columns(_ layout: LaneLayout) -> [Int] {
        layout.rows.map(\.column)
    }

    func testEmpty() {
        let layout = LaneLayout([])
        XCTAssertEqual(layout.rows, [])
        XCTAssertEqual(layout.columns, 0)
        XCTAssertFalse(layout.isFolded)
    }

    func testLinearHistoryIsOneMainLane() {
        let layout = LaneLayout(commits("c<b", "b<a", "a"))
        XCTAssertEqual(columns(layout), [0, 0, 0])
        XCTAssertEqual(layout.columns, 1)
        XCTAssertEqual(layout.rows.map(\.isMain), [true, true, true])
        XCTAssertEqual(layout.rows[0].lines, [Line(from: 0, into: 0, startsAtNode: true, endsAtNode: true, isMain: true)])
        XCTAssertEqual(layout.rows[1].lines, [Line(from: 0, into: 0, startsAtNode: true, endsAtNode: true, isMain: true)])
        XCTAssertEqual(layout.rows[2].lines, [], "the root commit ends the line")
    }

    func testOneMerge() {
        // m merges feature f into main; both come from a.
        let layout = LaneLayout(commits("m<b f", "f<a", "b<a", "a"))
        XCTAssertEqual(columns(layout), [0, 1, 0, 0])
        XCTAssertEqual(layout.columns, 2)
        XCTAssertTrue(layout.rows[0].isMerge)
        XCTAssertEqual(layout.rows[0].lines, [
            Line(from: 0, into: 0, startsAtNode: true, endsAtNode: false, isMain: true),
            Line(from: 0, into: 1, startsAtNode: true, endsAtNode: true),
        ])
        XCTAssertEqual(layout.rows[1].lines, [
            Line(from: 0, into: 0, startsAtNode: false, endsAtNode: true, isMain: true),
            Line(from: 1, into: 1, startsAtNode: true, endsAtNode: false),
        ])
        // f's line joins main at b's row and the two meet at a.
        XCTAssertEqual(layout.rows[2].lines, [
            Line(from: 1, into: 0, startsAtNode: false, endsAtNode: true),
            Line(from: 0, into: 0, startsAtNode: true, endsAtNode: true, isMain: true),
        ])
        XCTAssertEqual(layout.rows.map(\.isMain), [true, false, true, true])
    }

    func testNestedMerges() {
        // m1 merges x (which itself merged y) into main.
        let layout = LaneLayout(commits("m1<a x", "x<x1 y", "y<b", "x1<b", "a<b", "b"))
        XCTAssertEqual(columns(layout), [0, 1, 2, 1, 0, 0])
        XCTAssertEqual(layout.columns, 3)
        XCTAssertEqual(layout.rows.map(\.isMerge), [true, true, false, false, false, false])
        // y and x1 both lead to b, which main reaches too; everything meets at b.
        XCTAssertEqual(Set(layout.rows[4].lines), [
            Line(from: 1, into: 0, startsAtNode: false, endsAtNode: true),
            Line(from: 2, into: 0, startsAtNode: false, endsAtNode: true),
            Line(from: 0, into: 0, startsAtNode: true, endsAtNode: true, isMain: true),
        ])
    }

    func testCrissCross() {
        // Two merges of the same pair of commits, in opposite parent order.
        let layout = LaneLayout(commits("m<p q", "p<c d", "q<d c", "c<r", "d<r", "r"))
        XCTAssertEqual(columns(layout), [0, 0, 1, 0, 1, 0])
        XCTAssertEqual(layout.rows.map(\.isMerge), [true, true, true, false, false, false])
        // q's first parent continues below it; its second joins the line p already drew to c.
        XCTAssertEqual(layout.rows[2].lines.filter(\.startsAtNode), [
            Line(from: 1, into: 1, startsAtNode: true, endsAtNode: false),
            Line(from: 1, into: 0, startsAtNode: true, endsAtNode: true),
        ])
        // p's line to d meets q's at d.
        XCTAssertEqual(layout.rows[3].lines.filter(\.endsAtNode), [
            Line(from: 1, into: 1, startsAtNode: false, endsAtNode: true),
            Line(from: 2, into: 1, startsAtNode: false, endsAtNode: true),
        ])
        XCTAssertEqual(layout.rows.last?.lines, [])
    }

    func testOctopusMerge() {
        let layout = LaneLayout(commits("o<a b c", "c<r", "b<r", "a<r", "r"))
        XCTAssertEqual(columns(layout), [0, 2, 1, 0, 0])
        XCTAssertEqual(layout.columns, 3)
        XCTAssertEqual(layout.rows[0].lines, [
            Line(from: 0, into: 0, startsAtNode: true, endsAtNode: false, isMain: true),
            Line(from: 0, into: 1, startsAtNode: true, endsAtNode: false),
            Line(from: 0, into: 2, startsAtNode: true, endsAtNode: true),
        ])
    }

    func testTruncatedLinesRunOffTheBottom() {
        // The list stops before the parents of b and of the merge's second parent.
        let layout = LaneLayout(commits("m<b f", "f<f0", "b<a"))
        XCTAssertEqual(layout.rows.last?.lines, [
            Line(from: 1, into: 1, startsAtNode: false, endsAtNode: false),
            Line(from: 0, into: 0, startsAtNode: true, endsAtNode: false, isMain: true),
        ])
    }

    func testDivergedBranchShowsBothSides() {
        // History's order: unpushed u1, u2, then incoming i1, i2, then the shared base.
        let layout = LaneLayout(commits("u1<u2", "u2<base", "i1<i2", "i2<base", "base<a", "a"), mainTip: "u1")
        XCTAssertEqual(columns(layout), [0, 0, 1, 1, 0, 0])
        XCTAssertEqual(layout.rows.map(\.isMain), [true, true, false, false, true, true])
        XCTAssertEqual(layout.rows[3].lines, [
            Line(from: 0, into: 0, startsAtNode: false, endsAtNode: true, isMain: true),
            Line(from: 1, into: 0, startsAtNode: true, endsAtNode: true),
        ])
    }

    func testBehindOnlyIncomingLeadsIntoHead() {
        let layout = LaneLayout(commits("i1<i2", "i2<head", "head<a", "a"), mainTip: "head")
        XCTAssertEqual(columns(layout), [0, 0, 0, 0])
        XCTAssertEqual(layout.rows.map(\.isMain), [false, false, true, true])
        XCTAssertEqual(layout.rows[1].lines, [Line(from: 0, into: 0, startsAtNode: true, endsAtNode: true)])
    }

    func testMoreThanFourLanesFoldIntoTheLast() {
        // An octopus of six branches needs six lanes.
        let layout = LaneLayout(commits("o<a b c d e f", "f<r", "e<r", "d<r", "c<r", "b<r", "a<r", "r"))
        XCTAssertTrue(layout.isFolded)
        XCTAssertEqual(layout.columns, 4)
        XCTAssertEqual(columns(layout), [0, 3, 3, 3, 2, 1, 0, 0])
        XCTAssertEqual(layout.rows.map(\.isFolded), [false, true, true, true, false, false, false, false])
        XCTAssertTrue(layout.rows.allSatisfy { $0.lines.allSatisfy { $0.from < 4 && $0.into < 4 } })
        // The three lines into lanes 3–5 become dashed lines into lane 3: one to f, the next row,
        // and one (instead of two) passing it on to d and e.
        let intoFolded = layout.rows[0].lines.filter { $0.into == 3 }
        XCTAssertEqual(intoFolded, [
            Line(from: 0, into: 3, startsAtNode: true, endsAtNode: false, isFolded: true),
            Line(from: 0, into: 3, startsAtNode: true, endsAtNode: true, isFolded: true),
        ])
    }

    func testFourLanesAreNotFolded() {
        let layout = LaneLayout(commits("o<a b c d", "d<r", "c<r", "b<r", "a<r", "r"))
        XCTAssertFalse(layout.isFolded)
        XCTAssertEqual(layout.columns, 4)
        XCTAssertFalse(layout.rows.contains { $0.lines.contains(where: \.isFolded) })
    }

    func testNewTipTakesTheFirstFreeLane() {
        // Two unrelated tips; the second starts beside the first's line.
        let layout = LaneLayout(commits("a2<a1", "b2<b1", "a1", "b1"))
        XCTAssertEqual(columns(layout), [0, 1, 0, 1])
        XCTAssertEqual(layout.rows.map(\.isMain), [true, false, true, false])
    }

    func testDeterministicAndLookup() {
        let input = commits("m<b f", "f<a", "b<a", "a")
        XCTAssertEqual(LaneLayout(input), LaneLayout(input))
        XCTAssertEqual(LaneLayout(input).row("f")?.column, 1)
        XCTAssertNil(LaneLayout(input).row("zz"))
    }

    /// The full graph window lays out pages as they load; the result must be the same as all at once.
    func testBuildingInPagesMatchesLayingOutAtOnce() {
        let cases: [(commits: [LaneLayout.Commit], tip: String?)] = [
            (commits("m<b f", "f<a", "b<a", "a"), nil),
            (commits("o<a b c d e f", "f<r", "e<r", "d<r", "c<r", "b<r", "a<r", "r"), nil),
            (commits("u1<u2", "u2<base", "i1<i2", "i2<base", "base<a", "a"), "u1"),
            (commits("i1<i2", "i2<head", "head<a", "a"), "head"),
            (commits("m<b f", "f<f0", "b<a"), nil),
            (commits("a2<a1", "b2<b1", "a1", "b1"), nil),
        ]
        for (input, tip) in cases {
            let whole = LaneLayout(input, mainTip: tip, maxColumns: .max)
            for pageSize in 1 ... 3 {
                var builder = LaneLayout.Builder(mainTip: tip)
                var partial: [[LaneLayout.Row]] = []
                for start in stride(from: 0, to: input.count, by: pageSize) {
                    builder.append(contentsOf: input[start ..< min(start + pageSize, input.count)])
                    partial.append(builder.rows)
                }
                XCTAssertEqual(builder.rows, whole.rows, "\(input.map(\.id)) in pages of \(pageSize)")
                XCTAssertEqual(builder.columns, whole.columns)
                // Rows already complete never change when a later page arrives (only the last one does).
                for (earlier, later) in zip(partial, partial.dropFirst()) {
                    XCTAssertEqual(Array(earlier.dropLast()), Array(later.prefix(earlier.count - 1)))
                }
            }
        }
        XCTAssertEqual(LaneLayout.Builder().rows, [])
    }

    func testTwentyCommitsLayOutInUnderAMillisecond() {
        // A busy history: merges every third commit.
        var input: [LaneLayout.Commit] = []
        for index in 0 ..< 20 {
            let parents = index % 3 == 0 ? ["c\(index + 1)", "side\(index)"] : ["c\(index + 1)"]
            input.append(LaneLayout.Commit(id: "c\(index)", parents: parents))
        }
        _ = LaneLayout(input) // warm up
        let clock = ContinuousClock()
        let runs = 100
        let elapsed = clock.measure {
            for _ in 0 ..< runs {
                _ = LaneLayout(input)
            }
        }
        XCTAssertLessThan(elapsed / runs, .milliseconds(1))
    }
}
