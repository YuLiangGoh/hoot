import Foundation
@testable import HootCore
import XCTest

final class WatchFilterTests: XCTestCase {
    func testWorkingTreeAndGitMetadata() {
        let filter = WatchFilter(gitDirectory: "/code/app/.git")
        XCTAssertTrue(filter.isRelevant("/code/app/src/main.swift"))
        XCTAssertTrue(filter.isRelevant("/code/app/.gitignore"))
        XCTAssertTrue(filter.isRelevant("/code/app/.git/HEAD"))
        XCTAssertTrue(filter.isRelevant("/code/app/.git/index"))
        XCTAssertTrue(filter.isRelevant("/code/app/.git/refs/heads/main"))
        XCTAssertTrue(filter.isRelevant("/code/app/.git/refs/remotes/origin/main.lock"))
        XCTAssertTrue(filter.isRelevant("/code/app/.git/MERGE_HEAD"))
        XCTAssertTrue(filter.isRelevant("/code/app/.git/rebase-merge/done"))

        XCTAssertFalse(filter.isRelevant("/code/app/.git"))
        XCTAssertFalse(filter.isRelevant("/code/app/.git/objects/ab/cdef"))
        XCTAssertFalse(filter.isRelevant("/code/app/.git/FETCH_HEAD"))
        XCTAssertFalse(filter.isRelevant("/code/app/.git/logs/HEAD"))
        XCTAssertFalse(filter.isRelevant("/code/app/.git/index.lock"))
    }

    func testUnknownGitDirectoryIgnoresAnythingUnderDotGit() {
        let filter = WatchFilter(gitDirectory: nil)
        XCTAssertTrue(filter.isRelevant("/code/app/README.md"))
        XCTAssertFalse(filter.isRelevant("/code/app/.git/index"))
    }
}

final class AutoFetchPlannerTests: XCTestCase {
    private let ids = (0 ..< 4).map { _ in UUID() }
    private let start = Date(timeIntervalSince1970: 1_000_000)

    func testFirstRoundIsStaggered() {
        let due = { (seconds: TimeInterval) in
            AutoFetchPlanner.due(
                self.ids, lastFetched: [:], startedAt: self.start, now: self.start + seconds, interval: 300
            )
        }
        // 4 repositories over the 120 s window: due at 0, 30, 60 and 90 s.
        XCTAssertEqual(due(0), [ids[0]])
        XCTAssertEqual(due(45), Array(ids[0 ... 1]))
        XCTAssertEqual(due(90), ids)
    }

    func testDueAgainAfterInterval() {
        let lastFetched = [ids[0]: start, ids[1]: start + 200]
        let due = AutoFetchPlanner.due(
            Array(ids[0 ... 1]), lastFetched: lastFetched, startedAt: start, now: start + 300, interval: 300
        )
        XCTAssertEqual(due, [ids[0]])
    }

    func testIntervals() {
        XCTAssertNil(AutoFetchInterval.off.seconds)
        XCTAssertEqual(AutoFetchInterval.fifteenMinutes.seconds, 900)
    }
}
