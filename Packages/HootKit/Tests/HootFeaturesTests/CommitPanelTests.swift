import Foundation
import HootCore
import HootDesign
@testable import HootFeatures
import HootGit
import HootTestSupport
import XCTest

/// Commit detail (Phase 12) in the model, against real repositories: opening a commit from History,
/// following ↑/↓, a file's diff and the way back, closing, and Revert.
private struct PanelError: Error {
    let message: String
    init(_ message: String) {
        self.message = message
    }
}

@MainActor
final class CommitPanelTests: XCTestCase {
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
        let repo: URL
        /// Newest first, as History lists them.
        let commits: [Commit]
    }

    /// A repository with three commits, expanded on History.
    private func makeModel() async throws -> Setup {
        let repo = try await fixture.makeRepo()
        try fixture.write("one\n", to: "a.txt", in: repo)
        try await fixture.commitAll("Add a", in: repo)
        try fixture.write("one\ntwo\n", to: "a.txt", in: repo)
        try fixture.write("b\n", to: "b.txt", in: repo)
        try await fixture.commitAll("Grow a, add b", in: repo)
        let persistence = RepositoryPersistence(fileURL: fixture.base.appendingPathComponent("repositories.json"))
        try persistence.save([Repository(path: repo)])
        let store = RepositoryStore(runner: fixture.runner, persistence: persistence, watchesFiles: false)
        store.loadSaved()
        await store.refreshAll()
        let model = PopoverModel(store: store, launcher: .inert)
        model.host = host
        let id = try XCTUnwrap(model.items.first).id
        model.toggleExpanded(id)
        model.setTab(.history, for: id)
        await model.loadHistory(id)
        guard case let .loaded(history)? = model.histories[id] else {
            throw PanelError("history didn't load")
        }
        return Setup(model: model, id: id, repo: repo, commits: history.commits)
    }

    private func loadedDetail(_ model: PopoverModel) async throws -> CommitDetail {
        for _ in 0 ..< 200 {
            if let detail = model.openCommit?.detail {
                return detail
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw PanelError("the commit didn't load: \(String(describing: model.openCommit?.state))")
    }

    private func loadedFileLines(_ model: PopoverModel) async throws -> [String] {
        for _ in 0 ..< 200 {
            if case .loaded = model.openCommit?.file?.state {
                return model.openCommit?.file?.rows.filter { $0.kind != .hunk }.map(\.text) ?? []
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw PanelError("the file didn't load")
    }

    func testOpenFollowAndClose() async throws {
        let setup = try await makeModel()
        let (model, id) = (setup.model, setup.id)
        XCTAssertEqual(
            model.focusOrder.filter {
                if case .commit = $0 {
                    true
                } else {
                    false
                }
            }.count, 3,
            "History's commits are in the keyboard order"
        )

        model.toggleCommit(id, setup.commits[0].hash)
        XCTAssertEqual(host.contents, [.commit])
        let detail = try await loadedDetail(model)
        XCTAssertEqual(detail.subject, "Grow a, add b")
        XCTAssertEqual(detail.files.map(\.path), ["a.txt", "b.txt"])

        // ↓ from the open commit: the detail follows the focus.
        model.focus = .commit(id, setup.commits[0].hash)
        model.moveFocus(by: 1)
        XCTAssertTrue(model.isCommitOpen(id, setup.commits[1].hash))
        let next = try await loadedDetail(model)
        XCTAssertEqual(next.subject, "Add a")
        XCTAssertEqual(host.contents, [.commit], "swapping doesn't close and reopen the panel")

        // Esc goes from the commit back to its repository's row (the host closed the panel first).
        XCTAssertTrue(model.handleEscape())
        XCTAssertEqual(model.focus, .row(id))

        model.toggleCommit(id, setup.commits[1].hash)
        XCTAssertNil(model.openCommit, "the same commit again closes it")
        XCTAssertEqual(host.contents, [.commit, nil])
    }

    func testClosesWhenHistoryIsLeft() async throws {
        let setup = try await makeModel()
        let (model, id) = (setup.model, setup.id)
        model.showCommit(id, setup.commits[0].hash)
        model.setTab(.changes, for: id)
        model.closeCommitIfHidden()
        XCTAssertNil(model.openCommit)

        model.setTab(.history, for: id)
        model.showCommit(id, setup.commits[0].hash)
        model.toggleExpanded(id)
        model.closeCommitIfHidden()
        XCTAssertNil(model.openCommit, "collapsing the repository closes it")
    }

    func testDiffAndCommitShareThePanel() async throws {
        let setup = try await makeModel()
        let (model, id) = (setup.model, setup.id)
        try fixture.write("changed\n", to: "b.txt", in: setup.repo)
        await model.store?.refresh(id)
        model.showCommit(id, setup.commits[0].hash)
        model.setTab(.changes, for: id)
        let change = try XCTUnwrap(model.item(id)?.snapshot.status?.changes.first)
        model.showDiff(id, change)
        XCTAssertNil(model.openCommit, "a diff replaces the commit")
        XCTAssertNotNil(model.openDiff)
        model.setTab(.history, for: id)
        model.showCommit(id, setup.commits[0].hash)
        XCTAssertNil(model.openDiff, "and a commit replaces the diff")
        XCTAssertEqual(host.contents, [.commit, .diff, .commit])

        model.sidePanelDidClose()
        XCTAssertNil(model.openCommit)
    }

    func testFileDiffAndBack() async throws {
        let setup = try await makeModel()
        let (model, id) = (setup.model, setup.id)
        model.showCommit(id, setup.commits[0].hash)
        _ = try await loadedDetail(model)

        model.showCommitFile("a.txt")
        let lines = try await loadedFileLines(model)
        XCTAssertEqual(lines, ["one", "two"])
        XCTAssertEqual(model.openCommit?.lastFile, "a.txt")

        let requests = model.commitFocusRequests
        XCTAssertTrue(model.handleSidePanelEscape(), "Esc goes back to the commit")
        XCTAssertNil(model.openCommit?.file)
        XCTAssertNotNil(model.openCommit, "the commit stays open")
        XCTAssertEqual(model.commitFocusRequests, requests + 1, "focus goes back to the file's row")
        XCTAssertFalse(model.handleSidePanelEscape(), "then Esc closes the panel")
    }

    func testTabIntoTheOpenCommit() async throws {
        let setup = try await makeModel()
        let (model, id) = (setup.model, setup.id)
        model.focus = .commit(id, setup.commits[1].hash)
        XCTAssertFalse(model.focusCommit(), "no commit open: Tab works as usual")
        model.showCommit(id, setup.commits[1].hash)
        _ = try await loadedDetail(model)
        XCTAssertTrue(model.focusCommit())
        XCTAssertEqual(host.sidePanelFocus, [true])
        XCTAssertEqual(model.commitFocusRequests, 1)
    }

    func testRevert() async throws {
        let setup = try await makeModel()
        let (model, id) = (setup.model, setup.id)
        model.showCommit(id, setup.commits[0].hash)
        let detail = try await loadedDetail(model)
        XCTAssertEqual(model.revertAvailability(detail), .available)

        host.confirmsRevert = false
        model.revertOpenCommit()
        try await waitUntil { self.host.revertPrompts.count == 1 }
        XCTAssertEqual(host.revertPrompts, ["Grow a, add b"])
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(model.pending[id])
        XCTAssertTrue(fixture.exists("b.txt", in: setup.repo), "cancelled: nothing reverted")

        host.confirmsRevert = true
        model.revertOpenCommit()
        try await waitUntil { model.footerMessage?.text.hasPrefix("Reverted") == true }
        XCTAssertEqual(model.footerMessage?.text, "Reverted “Grow a, add b”. Nothing was pushed.")
        XCTAssertFalse(fixture.exists("b.txt", in: setup.repo))
        let subject = try await fixture.git(["log", "-1", "--format=%s"], in: setup.repo)
        XCTAssertEqual(subject, "Revert \"Grow a, add b\"")
    }

    func testRevertThatConflictsSwitchesToChanges() async throws {
        let setup = try await makeModel()
        let (model, id) = (setup.model, setup.id)
        // Edit a.txt again on top, so undoing "Grow a" conflicts.
        try fixture.write("one\ntwo\nthree\n", to: "a.txt", in: setup.repo)
        try await fixture.commitAll("Grow a again", in: setup.repo)
        await model.store?.refresh(id)
        model.showCommit(id, setup.commits[0].hash)
        _ = try await loadedDetail(model)
        model.revertOpenCommit()
        try await waitUntil { model.footerMessage != nil }
        XCTAssertEqual(model.footerMessage?.text, "The revert stopped with conflicts. Resolve them, then commit.")
        XCTAssertNil(model.openCommit)
        XCTAssertEqual(model.draft(id).tab, .changes, "where the revert in progress is explained")
        XCTAssertEqual(model.item(id)?.snapshot.status?.operationInProgress, .revert)

        // While it's unfinished, Revert can't run.
        model.setTab(.history, for: id)
        model.showCommit(id, setup.commits[1].hash)
        let detail = try await loadedDetail(model)
        XCTAssertEqual(
            model.revertAvailability(detail),
            .unavailable(reason: "A revert is in progress. Finish or abort it first.")
        )
    }

    func testRevertThatFailsShowsInThePanel() async throws {
        let setup = try await makeModel()
        let (model, id) = (setup.model, setup.id)
        try fixture.write("local edit\n", to: "b.txt", in: setup.repo)
        await model.store?.refresh(id)
        model.showCommit(id, setup.commits[0].hash)
        _ = try await loadedDetail(model)
        model.revertOpenCommit()
        try await waitUntil { model.openCommit?.revertError != nil }
        let error = try XCTUnwrap(model.openCommit?.revertError)
        XCTAssertEqual(
            ErrorCopy(error, action: .revert).message,
            "Reverting would overwrite your uncommitted changes in `b.txt`. Commit or discard them first."
        )
        XCTAssertEqual(try fixture.read("b.txt", in: setup.repo), "local edit\n")
    }

    func testMergeCommitIsNotOffered() {
        let detail = CommitDetail(
            hash: "m", shortHash: "m", parents: ["a", "b"], subject: "Merge branch 'x'", body: "",
            author: Signature(name: "A", email: "a@x", date: .now),
            committer: Signature(name: "A", email: "a@x", date: .now),
            files: []
        )
        let model = PopoverModel(store: nil, launcher: .inert)
        XCTAssertEqual(model.revertAvailability(detail), .hidden)
    }

    func testPresentation() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let detail = CommitDetail(
            hash: "1111111aaaa", shortHash: "1111111", parents: ["2222222bbbb", "3333333cccc"],
            subject: "Merge branch 'feature/x' into main", body: "",
            author: Signature(name: "Ada", email: "ada@x", date: date),
            committer: Signature(name: "Grace", email: "grace@x", date: date),
            files: [CommitFile(path: "docs/new.md", oldPath: "docs/old.md", kind: .renamed, additions: 2, deletions: 1)],
            fileCount: 1001
        )
        let model = CommitPresentation.model(detail, isPushed: false)
        XCTAssertEqual(model.mergeNote, "Merge of feature/x into main. Files are shown against 2222222.")
        XCTAssertTrue(model.committer?.hasPrefix("Committed by Grace on ") == true)
        XCTAssertEqual(model.files.first?.note, "from docs/old.md")
        XCTAssertEqual(model.files.first?.status, .renamed)
        XCTAssertEqual(model.moreFiles, 1000)
        XCTAssertFalse(model.isPushed)
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0 ..< 300 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(condition(), "timed out")
    }
}
