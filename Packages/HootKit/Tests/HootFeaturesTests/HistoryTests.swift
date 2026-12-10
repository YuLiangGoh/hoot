import Foundation
import HootCore
import HootDesign
@testable import HootFeatures
import HootGit
import HootTestSupport
import XCTest

/// The History tab: what's loaded from real repositories, where the upstream marker goes, and
/// the text around the list.
@MainActor
final class HistoryTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUp() async throws {
        fixture = try GitFixture()
    }

    override func tearDown() async throws {
        fixture = nil
    }

    private func makeModel(_ repo: URL) async throws -> (PopoverModel, UUID) {
        let persistence = RepositoryPersistence(fileURL: fixture.base.appendingPathComponent("repositories.json"))
        try persistence.save([Repository(path: repo)])
        let store = RepositoryStore(runner: fixture.runner, persistence: persistence, watchesFiles: false)
        store.loadSaved()
        await store.refreshAll()
        let model = PopoverModel(store: store, launcher: .inert, footerDuration: .seconds(60))
        return try (model, XCTUnwrap(model.items.first).id)
    }

    private func loaded(_ model: PopoverModel, _ id: UUID) throws -> RepoHistory {
        guard case let .loaded(history) = model.histories[id] else {
            throw XCTSkip("history not loaded: \(String(describing: model.histories[id]))")
        }
        return history
    }

    private func commit(_ hash: String, pushed: Bool, parents: [String] = []) -> Commit {
        Commit(
            hash: hash,
            shortHash: hash,
            subject: hash,
            authorName: "A",
            authorEmail: "a@example.com",
            date: Date(timeIntervalSince1970: 0),
            isPushed: pushed,
            parents: parents
        )
    }

    // MARK: - Loading

    func testLocalCommitsAreMarkedUnpushedAndTheMarkerSitsAboveThePushedOnes() async throws {
        let (_, clone) = try await fixture.makeRemoteAndClone()
        for index in 1 ... 2 {
            try fixture.write("\(index)\n", to: "local-\(index).txt", in: clone)
            try await fixture.commitAll("Local \(index)", in: clone)
        }
        let (model, id) = try await makeModel(clone)
        await model.loadHistory(id)

        let history = try loaded(model, id)
        XCTAssertEqual(history.commits.map(\.subject).prefix(2), ["Local 2", "Local 1"])
        XCTAssertEqual(history.commits.map(\.isPushed), [false, false, true])
        XCTAssertEqual(history.upstream, "origin/main")
        let rows = HistoryPresentation.rows(history, behind: 0)
        XCTAssertEqual(rows.map(\.id).count, 4)
        XCTAssertEqual(rows[2], .marker(upstream: "origin/main", incoming: 0))
    }

    func testARepositoryWithoutCommitsHasAnEmptyHistory() async throws {
        let repo = try await fixture.makeRepo(initialCommit: false)
        let (model, id) = try await makeModel(repo)
        await model.loadHistory(id)
        XCTAssertEqual(try loaded(model, id).commits, [])
    }

    func testReloadingKeepsTheOldListOnScreenAndPicksUpNewCommits() async throws {
        let repo = try await fixture.makeRepo()
        let (model, id) = try await makeModel(repo)
        await model.loadHistory(id)
        XCTAssertEqual(try loaded(model, id).commits.count, 1)

        try fixture.write("x\n", to: "x.txt", in: repo)
        try await fixture.commitAll("Add x", in: repo)
        let reload = Task { await model.loadHistory(id) }
        await Task.yield()
        if case .loading = model.histories[id] {
            XCTFail("the loaded list shouldn’t be replaced by a spinner")
        }
        await reload.value
        XCTAssertEqual(try loaded(model, id).commits.map(\.subject), ["Add x", "Initial commit"])
    }

    func testTheTabReloadsWhenTheBranchMoves() {
        func snapshot(commit: String, ahead: Int = 0, behind: Int = 0) -> RepoSnapshot {
            RepoSnapshot(status: RepoStatus(
                branch: BranchStatus(head: "main", commit: commit, upstream: "origin/main", ahead: ahead, behind: behind),
                changes: []
            ))
        }
        XCTAssertEqual(HistoryKey(snapshot(commit: "a")), HistoryKey(snapshot(commit: "a")))
        XCTAssertNotEqual(HistoryKey(snapshot(commit: "a")), HistoryKey(snapshot(commit: "b")), "commit")
        XCTAssertNotEqual(HistoryKey(snapshot(commit: "a")), HistoryKey(snapshot(commit: "a", ahead: 0, behind: 2)), "fetch")
    }

    // MARK: - Presentation

    func testTheMarkerFallsBackToTheFirstPushedCommitWhenTheUpstreamMovedOn() {
        let history = RepoHistory(
            commits: [commit("l1", pushed: false), commit("base", pushed: true)],
            upstream: "origin/main",
            upstreamCommit: "remote-only"
        )
        XCTAssertEqual(
            HistoryPresentation.rows(history, behind: 2),
            [
                .commit(commit("l1", pushed: false)),
                .marker(upstream: "origin/main", incoming: 2),
                .commit(commit("base", pushed: true)),
            ]
        )
    }

    func testNoMarkerWithoutAnUpstreamOrWhenEveryListedCommitIsUnpushed() {
        let local = [commit("l1", pushed: false), commit("l2", pushed: false)]
        XCTAssertEqual(HistoryPresentation.rows(RepoHistory(commits: local), behind: 0).count, 2)
        XCTAssertEqual(
            HistoryPresentation.rows(RepoHistory(commits: local, upstream: "origin/main", upstreamCommit: "old"), behind: 0)
                .count,
            2
        )
    }

    func testSummaryDescribesTheBranch() {
        func branch(ahead: Int = 0, behind: Int = 0, upstream: String? = "origin/main", head: String? = "main") -> BranchStatus {
            BranchStatus(head: head, commit: "c", upstream: upstream, ahead: ahead, behind: behind)
        }
        XCTAssertEqual(HistoryPresentation.summary(branch()), "In sync with origin/main")
        XCTAssertEqual(HistoryPresentation.summary(branch(ahead: 2)), "2 commits not pushed to origin/main")
        XCTAssertEqual(
            HistoryPresentation.summary(branch(behind: 1)),
            "1 incoming commit on origin/main"
        )
        XCTAssertEqual(
            HistoryPresentation.summary(branch(ahead: 1, behind: 3)),
            "1 commit to push · 3 incoming commits on origin/main"
        )
        XCTAssertEqual(HistoryPresentation.summary(branch(upstream: nil)), "main doesn’t track a remote branch.")
        XCTAssertEqual(
            HistoryPresentation.summary(branch(head: nil)),
            "Detached HEAD: these commits aren’t on a branch."
        )
    }

    func testAgesAreShortAndSpokenInFull() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(HistoryPresentation.age(now.addingTimeInterval(-30), now: now), "now")
        XCTAssertEqual(HistoryPresentation.age(now.addingTimeInterval(-5 * 60), now: now), "5m")
        XCTAssertEqual(HistoryPresentation.age(now.addingTimeInterval(-3 * 3600), now: now), "3h")
        XCTAssertEqual(HistoryPresentation.age(now.addingTimeInterval(-2 * 86400), now: now), "2d")
        XCTAssertEqual(HistoryPresentation.age(now.addingTimeInterval(10), now: now), "now", "clock skew")
        let unpushed = Commit(
            hash: "h", shortHash: "h", subject: "Fix login", authorName: "Sam", authorEmail: "",
            date: now.addingTimeInterval(-5 * 60), isPushed: false
        )
        XCTAssertEqual(
            HistoryPresentation.accessibilityLabel(unpushed, now: now),
            "Fix login, by Sam, 5 minutes ago, not pushed"
        )
    }

    // MARK: - Lane graph (Phase 16)

    func testDivergedHistoryLaysOutBothSidesMeetingAtTheSharedCommit() {
        let history = RepoHistory(
            commits: [
                commit("u1", pushed: false, parents: ["base"]),
                commit("base", pushed: true, parents: ["root"]),
                commit("root", pushed: true),
            ],
            upstream: "origin/main",
            upstreamCommit: "x"
        )
        let incoming = RepoIncoming(
            commits: [commit("i1", pushed: true, parents: ["i2"]), commit("i2", pushed: true, parents: ["base"])],
            totalCount: 2,
            upstream: "origin/main",
            upstreamCommit: "i1"
        )
        let rows = HistoryPresentation.rows(history, incoming: incoming, behind: 2)
        let layout = HistoryPresentation.laneLayout(rows, head: "u1")
        XCTAssertEqual(layout.rows.map(\.id), ["u1", "i1", "i2", "base", "root"], "in the order shown, without the marker")
        XCTAssertEqual(layout.rows.map(\.column), [0, 1, 1, 0, 0])
        XCTAssertEqual(layout.rows.map(\.isMain), [true, false, false, true, true])
        XCTAssertEqual(layout.placement("i1"), GraphLane.Placement(column: 1, columns: 2))
        XCTAssertNil(layout.placement("x"))
    }

    func testAMergeSaysSoToVoiceOver() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let merge = Commit(
            hash: "m", shortHash: "m", subject: "Merge branch 'feature/search'", authorName: "Sam", authorEmail: "",
            date: now.addingTimeInterval(-5 * 60), parents: ["a", "b"]
        )
        XCTAssertEqual(
            HistoryPresentation.accessibilityLabel(merge, now: now),
            "Merge branch 'feature/search', merge commit, by Sam, 5 minutes ago"
        )
        XCTAssertTrue(IncomingPresentation.rowModel(merge, now: now).accessibilityLabel.hasPrefix(
            "Merge branch 'feature/search', merge commit, by Sam"
        ))
    }
}
