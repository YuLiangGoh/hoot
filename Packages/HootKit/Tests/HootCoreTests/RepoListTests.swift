import Foundation
@testable import HootCore
import HootGit
import XCTest

final class RepoListTests: XCTestCase {
    private func item(
        _ name: String,
        branch: String = "main",
        changes: Int = 0,
        ahead: Int = 0,
        behind: Int = 0,
        error: GitError.Kind? = nil,
        checking: Bool = false,
        pinned: Bool = false
    ) -> RepoItem {
        let files = (0 ..< changes).map { FileChange(path: "f\($0).txt", kind: .modified, statusCode: ".M") }
        let status = RepoStatus(
            branch: BranchStatus(head: branch, commit: "abc", upstream: "origin/\(branch)", ahead: ahead, behind: behind),
            changes: files
        )
        var snapshot = RepoSnapshot(status: checking ? nil : status)
        snapshot.refreshError = error.map { GitError(kind: $0) }
        let repository = Repository(path: URL(fileURLWithPath: "/code/\(name)"), displayName: name, isPinned: pinned)
        return RepoItem(repository: repository, snapshot: snapshot)
    }

    private lazy var mixed: [RepoItem] = [
        item("zeta-clean"),
        item("alpha-pull", behind: 2),
        item("Beta-changes", changes: 3),
        item("gamma-missing", error: .pathMissing),
        item("alpha-changes", branch: "feat/login", changes: 1, ahead: 1),
        item("delta-push", ahead: 4),
        item("checking", checking: true),
    ]

    func testSortsByTierThenName() {
        XCTAssertEqual(RepoList.sorted(mixed).map(\.repository.displayName), [
            "gamma-missing", // errors first
            "alpha-changes", "Beta-changes", // changes, case-insensitive name order
            "alpha-pull", "delta-push", // push/pull
            "checking", "zeta-clean", // clean (not loaded yet sorts with clean)
        ])
    }

    func testPinnedLeadsItsTier() {
        let items = [item("a", changes: 1), item("b", changes: 1, pinned: true), item("c")]
        XCTAssertEqual(RepoList.sorted(items).map(\.repository.displayName), ["b", "a", "c"])
    }

    func testFinderNameOrder() {
        let items = [item("repo10"), item("repo9"), item("repo1")]
        XCTAssertEqual(RepoList.sorted(items).map(\.repository.displayName), ["repo1", "repo9", "repo10"])
    }

    func testFiltersExcludeErrors() {
        let names = { (filter: RepoFilter) in
            RepoList.visible(self.mixed, filter: filter, search: "").map(\.repository.displayName)
        }
        XCTAssertEqual(names(.all).count, 7)
        XCTAssertEqual(names(.changed), ["alpha-changes", "Beta-changes"])
        XCTAssertEqual(names(.needsPush), ["alpha-changes", "delta-push"])
        XCTAssertEqual(names(.needsPull), ["alpha-pull"])
    }

    func testCounts() {
        XCTAssertEqual(RepoList.counts(mixed, search: ""), [.all: 7, .changed: 2, .needsPush: 2, .needsPull: 1])
        XCTAssertEqual(RepoList.counts(mixed, search: "alpha"), [.all: 2, .changed: 1, .needsPush: 1, .needsPull: 1])
    }

    func testSearchMatchesNameAndBranchIgnoringCaseAndAccents() {
        let names = { (search: String) in
            RepoList.visible(self.mixed, filter: .all, search: search).map(\.repository.displayName)
        }
        XCTAssertEqual(names("BETA"), ["Beta-changes"])
        XCTAssertEqual(names("login"), ["alpha-changes"])
        XCTAssertEqual(names("  "), names(""))
        XCTAssertEqual(RepoList.visible([item("café")], filter: .all, search: "cafe").count, 1)
    }

    func testSummaryPriority() {
        XCTAssertEqual(RepoList.summary(mixed), MenuBarSummary(state: .error, changedFileCount: 4))
        XCTAssertEqual(RepoList.summary([item("a", ahead: 1), item("b", changes: 2)]).state, .changes)
        XCTAssertEqual(RepoList.summary([item("a", behind: 1), item("b", ahead: 1)]).state, .push)
        XCTAssertEqual(RepoList.summary([item("a", behind: 1), item("b")]).state, .pull)
        XCTAssertEqual(RepoList.summary([item("a"), item("b", checking: true)]).state, .clean)
        XCTAssertEqual(RepoList.summary([]), MenuBarSummary(state: .clean, changedFileCount: 0))
    }

    func testFetchErrorCountsAsErrorButKeepsStatus() {
        var failing = item("a", changes: 1)
        failing.snapshot.fetchError = GitError(kind: .authenticationFailed)
        XCTAssertEqual(failing.snapshot.tier, .attention)
        XCTAssertFalse(RepoFilter.changed.matches(failing.snapshot))
        XCTAssertEqual(failing.snapshot.changedFileCount, 1)
    }
}
