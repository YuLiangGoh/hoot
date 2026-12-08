import Foundation
import HootCore
import HootDesign
@testable import HootFeatures
import HootGit
import HootTestSupport
import XCTest

/// Incoming commits in Changes and History (Phase 13): loading, folding, diverged pull notes,
/// opening detail in the side panel, keyboard focus order, and clearing after pull.
@MainActor
final class IncomingTests: XCTestCase {
    private var fixture: GitFixture!
    private var host = DiffPanelTests.PanelHost()

    override func setUp() async throws {
        fixture = try GitFixture()
    }

    override func tearDown() async throws {
        fixture = nil
    }

    private struct Setup {
        let model: PopoverModel
        let id: UUID
        let clone: URL
    }

    private func makeBehindRepo(ahead: Int = 0, behind: Int = 3, pullRebase: String? = nil) async throws -> Setup {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        let teammate = try await fixture.makeTeammate(of: remote)
        for index in 1 ... behind {
            try fixture.write("remote \(index)\n", to: "r\(index).txt", in: teammate)
            try await fixture.commitAll("Remote \(index)", in: teammate)
        }
        try await fixture.git(["push", "-q"], in: teammate)
        for index in 0 ..< ahead {
            try fixture.write("local \(index)\n", to: "l\(index).txt", in: clone)
            try await fixture.commitAll("Local \(index + 1)", in: clone)
        }
        if let pullRebase {
            try await fixture.git(["config", "pull.rebase", pullRebase], in: clone)
        }
        try await fixture.git(["fetch", "-q"], in: clone)

        let persistence = RepositoryPersistence(fileURL: fixture.base.appendingPathComponent("repositories.json"))
        try persistence.save([Repository(path: clone)])
        let store = RepositoryStore(runner: fixture.runner, persistence: persistence, watchesFiles: false)
        store.loadSaved()
        await store.refreshAll()
        let model = PopoverModel(store: store, launcher: .inert)
        model.host = host
        let id = try XCTUnwrap(model.items.first).id
        model.toggleExpanded(id)
        await model.loadHistory(id)
        await model.loadIncoming(id)
        return Setup(model: model, id: id, clone: clone)
    }

    private func waitForCommitDetail(_ model: PopoverModel) async throws -> CommitDetail {
        for _ in 0 ..< 200 {
            if let detail = model.openCommit?.detail {
                return detail
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("commit detail didn't load")
        throw CancellationError()
    }

    func testIncomingLoadsAndClearsAfterPull() async throws {
        let setup = try await makeBehindRepo(behind: 3)
        let (model, id) = (setup.model, setup.id)
        XCTAssertFalse(model.isIncomingExpanded(id), "folded by default")
        XCTAssertEqual(model.incomingCommits(id).map(\.subject), ["Remote 3", "Remote 2", "Remote 1"])
        XCTAssertNil(model.pullBehaviors[id])

        // Open an incoming commit from Changes.
        model.toggleIncomingExpanded(id)
        XCTAssertTrue(model.isIncomingExpanded(id))
        let target = try XCTUnwrap(model.incomingCommits(id).dropFirst().first)
        model.toggleCommit(id, target.hash)
        let detail = try await waitForCommitDetail(model)
        XCTAssertEqual(detail.subject, "Remote 2")
        XCTAssertEqual(
            model.revertAvailability(detail),
            .unavailable(reason: "Pull this commit before reverting it.")
        )

        // Folding the section closes the open incoming commit.
        model.toggleIncomingExpanded(id)
        XCTAssertNil(model.openCommit)

        // Pulling clears incoming commits and closes any open incoming detail.
        model.toggleIncomingExpanded(id)
        model.toggleCommit(id, target.hash)
        _ = try await waitForCommitDetail(model)
        try await model.store?.pull(id)
        await model.loadHistory(id)
        await model.loadIncoming(id)
        XCTAssertEqual(model.incomingCommits(id), [])
        XCTAssertFalse(model.isIncomingExpanded(id))
        XCTAssertNil(model.openCommit)
    }

    func testDivergedRepoReadsPullBehaviorAndBuildsHistoryRowsAboveMarker() async throws {
        let setup = try await makeBehindRepo(ahead: 1, behind: 2, pullRebase: "true")
        let (model, id) = (setup.model, setup.id)
        XCTAssertEqual(model.pullBehaviors[id], .rebase)
        let item = try XCTUnwrap(model.items.first)
        let note = IncomingPresentation.pullNote(
            behavior: model.pullBehaviors[id],
            ahead: item.snapshot.ahead,
            behind: item.snapshot.behind,
            upstream: item.snapshot.status?.branch.upstream
        )
        XCTAssertEqual(note?.label, "Pull will rebase")
        XCTAssertEqual(note?.isWarning, false)

        guard case let .loaded(history)? = model.histories[id],
              case let .loaded(incoming)? = model.incomings[id]
        else {
            return XCTFail("expected loaded history and incoming")
        }
        let rows = HistoryPresentation.rows(history, incoming: incoming, behind: item.snapshot.behind)
        XCTAssertEqual(rows.count, 4)
        if case let .commit(first) = rows[0] {
            XCTAssertEqual(first.subject, "Local 1")
            XCTAssertFalse(first.isPushed)
        } else {
            XCTFail("expected local unpushed commit first")
        }
        if case let .incoming(block, upstream) = rows[1] {
            XCTAssertEqual(upstream, "origin/main")
            XCTAssertEqual(block.commits.map(\.subject), ["Remote 2", "Remote 1"])
        } else {
            XCTFail("expected incoming block above marker")
        }
        XCTAssertEqual(rows[2], .marker(upstream: "origin/main", incoming: 2))
    }

    func testKeyboardFocusIncludesIncomingInChangesAndHistory() async throws {
        let setup = try await makeBehindRepo(ahead: 1, behind: 2, pullRebase: "false")
        let (model, id) = (setup.model, setup.id)
        let commits = model.incomingCommits(id)
        XCTAssertEqual(model.focusOrder, [.row(id), .incomingHeader(id)])

        model.toggleIncomingExpanded(id)
        XCTAssertEqual(
            model.focusOrder,
            [.row(id), .incomingHeader(id), .incomingCommit(id, commits[0].hash), .incomingCommit(id, commits[1].hash)]
        )

        // Switching to History keeps focus on History's commits (unpushed, incoming, shared).
        model.setTab(.history, for: id)
        guard case let .loaded(history)? = model.histories[id] else {
            return XCTFail("expected history")
        }
        XCTAssertEqual(
            model.focusOrder,
            [
                .row(id),
                .commit(id, history.commits[0].hash),
                .commit(id, commits[0].hash),
                .commit(id, commits[1].hash),
                .commit(id, history.commits[1].hash),
            ]
        )
    }

    func testPullNoteFormatting() {
        XCTAssertNil(IncomingPresentation.pullNote(behavior: .merge, ahead: 0, behind: 2, upstream: "origin/main"))
        XCTAssertEqual(
            IncomingPresentation.pullNote(behavior: .merge, ahead: 1, behind: 2, upstream: "origin/main")?.label,
            "Pull will merge"
        )
        XCTAssertEqual(
            IncomingPresentation.pullNote(behavior: .rebase, ahead: 1, behind: 2, upstream: "origin/main")?.label,
            "Pull will rebase"
        )
        let unset = IncomingPresentation.pullNote(behavior: .unset, ahead: 1, behind: 2, upstream: "origin/main")
        XCTAssertEqual(unset?.label, "Set pull.rebase")
        XCTAssertEqual(unset?.isWarning, true)
    }
}
