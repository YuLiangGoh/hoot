import Foundation
import HootCore
@testable import HootFeatures
import HootGit
import HootTestSupport
import XCTest

/// The Changes tab's model against real repositories: what gets committed, pushed and discarded,
/// and what happens to the draft.
@MainActor
final class ChangesTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUp() async throws {
        fixture = try GitFixture()
    }

    override func tearDown() async throws {
        fixture = nil
    }

    private final class FakeHost: PopoverHost {
        var discardAnswer = true
        var discardRequests: [(path: String, movesToTrash: Bool)] = []

        func openSettings() {}
        func chooseFolder(title _: String, prompt _: String, message _: String) async -> URL? {
            nil
        }

        func confirmRemove(name _: String) async -> Bool {
            false
        }

        func confirmDiscard(path: String, movesToTrash: Bool) async -> Bool {
            discardRequests.append((path, movesToTrash))
            return discardAnswer
        }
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

    /// Waits for the model's action to finish.
    private func settle(_ model: PopoverModel, _ id: UUID) async throws {
        for _ in 0 ..< 400 where model.pending[id] != nil || model.item(id)?.snapshot.busyAction != nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNil(model.pending[id], "action still running")
    }

    private func item(_ model: PopoverModel, _ id: UUID) throws -> RepoItem {
        try XCTUnwrap(model.item(id))
    }

    func testCommitTakesOnlyTheSelectedFilesAndClearsTheDraft() async throws {
        let (_, clone) = try await fixture.makeRemoteAndClone()
        try fixture.write("a\n", to: "a.txt", in: clone)
        try fixture.write("b\n", to: "b.txt", in: clone)
        let (model, id) = try await makeModel(clone)
        let changes = try item(model, id).snapshot.status?.changes ?? []
        XCTAssertEqual(changes.map(\.path).sorted(), ["a.txt", "b.txt"])

        model.setMessage("Add a", for: id)
        try model.setIncluded(false, XCTUnwrap(changes.first { $0.path == "b.txt" }), in: id)
        XCTAssertEqual(try model.selectedChanges(item(model, id)).map(\.path), ["a.txt"])
        model.commit(id, andPush: false)
        try await settle(model, id)

        let committed = try await fixture.git(["show", "--name-only", "--format=%s", "HEAD"], in: clone)
        XCTAssertEqual(committed.split(separator: "\n"), ["Add a", "a.txt"])
        XCTAssertEqual(try item(model, id).snapshot.status?.changes.map(\.path), ["b.txt"], "b.txt stays uncommitted")
        XCTAssertEqual(model.draft(id).message, "")
        XCTAssertEqual(model.draft(id).excluded, [])
        XCTAssertEqual(model.footerMessage?.text, "Committed to main.")
        XCTAssertEqual(try item(model, id).snapshot.ahead, 1)
    }

    func testCommitAndPushSendsTheNewCommitToTheRemote() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        try fixture.write("change\n", to: "README.md", in: clone)
        let (model, id) = try await makeModel(clone)
        model.setMessage("Update readme", for: id)
        model.commit(id, andPush: true)
        try await settle(model, id)

        let local = try await fixture.git(["rev-parse", "HEAD"], in: clone)
        let pushed = try await fixture.git(["rev-parse", "main"], in: remote)
        XCTAssertEqual(pushed, local)
        XCTAssertEqual(try item(model, id).snapshot.ahead, 0)
        XCTAssertEqual(model.footerMessage?.text, "Committed and pushed to origin/main.")
        XCTAssertNil(model.failures[id])
    }

    func testAFailedPushAfterCommitKeepsTheCommitAndRetriesOnlyThePush() async throws {
        let (_, clone) = try await fixture.makeRemoteAndClone()
        try fixture.write("change\n", to: "README.md", in: clone)
        try await fixture.git(["remote", "set-url", "origin", fixture.url("missing.git").path], in: clone)
        let (model, id) = try await makeModel(clone)
        model.setMessage("Update readme", for: id)
        model.commit(id, andPush: true)
        try await settle(model, id)

        XCTAssertEqual(model.failures[id]?.action, .push)
        XCTAssertEqual(try item(model, id).snapshot.ahead, 1, "the commit was made")
        XCTAssertEqual(model.draft(id).message, "", "so its message is cleared")
        XCTAssertEqual(
            try model.problem(for: item(model, id)),
            try .failed(action: .push, error: XCTUnwrap(model.failures[id]).error)
        )
    }

    func testAFailedCommitRemembersToPushOnRetry() async throws {
        let (_, clone) = try await fixture.makeRemoteAndClone()
        try fixture.write("change\n", to: "README.md", in: clone)
        let hook = clone.appendingPathComponent(".git/hooks/pre-commit")
        try "#!/bin/sh\necho 'lint failed' >&2\nexit 1\n".write(to: hook, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
        let (model, id) = try await makeModel(clone)
        model.setMessage("Update readme", for: id)
        model.commit(id, andPush: true)
        try await settle(model, id)

        let failure = try XCTUnwrap(model.failures[id])
        XCTAssertEqual(failure.action, .commit)
        XCTAssertEqual(failure.error.kind, .hookFailed)
        XCTAssertTrue(failure.thenPush)
        XCTAssertEqual(model.draft(id).message, "Update readme", "nothing typed is lost")

        try FileManager.default.removeItem(at: hook)
        model.retry(id)
        try await settle(model, id)
        XCTAssertNil(model.failures[id])
        XCTAssertEqual(try item(model, id).snapshot.ahead, 0, "Retry committed and pushed")
    }

    func testCommitNeedsAMessageAndAFile() async throws {
        let repo = try await fixture.makeRepo()
        try fixture.write("x\n", to: "x.txt", in: repo)
        let (model, id) = try await makeModel(repo)
        XCTAssertEqual(try model.commitBlocker(item(model, id)), .emptyMessage)
        model.setMessage("   \n", for: id)
        XCTAssertEqual(try model.commitBlocker(item(model, id)), .emptyMessage, "whitespace isn’t a message")
        model.setMessage("Add x", for: id)
        XCTAssertNil(try model.commitBlocker(item(model, id)))
        model.setAllIncluded(false, in: id)
        XCTAssertEqual(try model.commitBlocker(item(model, id)), .noFilesSelected)
        model.setAllIncluded(true, in: id)
        XCTAssertNil(try model.commitBlocker(item(model, id)))
    }

    func testTheDraftSurvivesCollapsingAndSwitchingTabs() async throws {
        let repo = try await fixture.makeRepo()
        try fixture.write("x\n", to: "x.txt", in: repo)
        let (model, id) = try await makeModel(repo)
        model.toggleExpanded(id)
        model.setMessage("Work in progress", for: id)
        model.setTab(.history, for: id)
        model.setTab(.changes, for: id)
        model.toggleExpanded(id)
        XCTAssertNil(model.expandedID)
        model.toggleExpanded(id)
        XCTAssertEqual(model.draft(id).message, "Work in progress")
    }

    func testEscapeLeavesTheMessageFieldBeforeCollapsing() async throws {
        let repo = try await fixture.makeRepo()
        let (model, id) = try await makeModel(repo)
        model.expandedID = id
        model.focus = .commitMessage(id)
        model.moveFocus(by: 1)
        XCTAssertEqual(model.focus, .commitMessage(id), "arrows belong to the text")
        XCTAssertTrue(model.handleEscape())
        XCTAssertEqual(model.focus, .row(id))
        XCTAssertEqual(model.expandedID, id)
        XCTAssertTrue(model.handleEscape())
        XCTAssertNil(model.expandedID)
    }

    func testDiscardAsksFirstAndRestoresTheFile() async throws {
        let repo = try await fixture.makeRepo()
        try fixture.write("mine\n", to: "README.md", in: repo)
        let (model, id) = try await makeModel(repo)
        let host = FakeHost()
        model.host = host
        let change = try XCTUnwrap(item(model, id).snapshot.status?.changes.first)

        host.discardAnswer = false
        model.discard(id, change)
        try await settle(model, id)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(host.discardRequests.first?.path, "README.md")
        XCTAssertEqual(host.discardRequests.first?.movesToTrash, false)
        XCTAssertEqual(try fixture.read("README.md", in: repo), "mine\n", "cancelled: nothing changes")

        host.discardAnswer = true
        model.discard(id, change)
        for _ in 0 ..< 200 where try fixture.read("README.md", in: repo) == "mine\n" {
            try await Task.sleep(for: .milliseconds(25))
        }
        try await settle(model, id)
        XCTAssertEqual(try fixture.read("README.md", in: repo), "# repo\n")
        XCTAssertEqual(model.footerMessage?.text, "Discarded changes to README.md.")
    }

    func testOnlyFilesWithoutACommittedCopyGoToTheTrash() {
        func change(_ kind: ChangeKind) -> FileChange {
            FileChange(path: "f", kind: kind, statusCode: "")
        }
        XCTAssertTrue(PopoverModel.discardMovesToTrash(change(.untracked)))
        XCTAssertTrue(PopoverModel.discardMovesToTrash(change(.added)))
        XCTAssertFalse(PopoverModel.discardMovesToTrash(change(.modified)))
        XCTAssertFalse(PopoverModel.discardMovesToTrash(change(.deleted)))
    }

    func testPullConflictsOfferTheEditor() {
        let editor = ExternalApp(bundleIdentifier: "com.microsoft.VSCode", name: "VS Code", systemImage: "")
        let conflict = RepoProblem.failed(action: .pull, error: GitError(kind: .mergeConflict(paths: ["a.txt"])))
        XCTAssertEqual(FailureFeedback.recoveryApp(conflict, editor: editor), editor)
        XCTAssertEqual(FailureFeedback.recoveryApp(conflict, editor: nil), .terminal)
        let auth = RepoProblem.failed(action: .push, error: GitError(kind: .authenticationFailed))
        XCTAssertEqual(FailureFeedback.recoveryApp(auth, editor: editor), .terminal)
    }

    func testCommitFailuresStopShowingOnceNothingIsLeftToCommit() {
        let failure = ActionFailure(action: .commit, error: GitError(kind: .hookFailed))
        let clean = RepoSnapshot(status: RepoStatus(branch: BranchStatus(head: "main"), changes: []))
        XCTAssertFalse(OverviewPresentation.isStillRelevant(failure, clean))
        let dirty = RepoSnapshot(status: RepoStatus(
            branch: BranchStatus(head: "main"),
            changes: [FileChange(path: "a", kind: .modified, statusCode: ".M")]
        ))
        XCTAssertTrue(OverviewPresentation.isStillRelevant(failure, dirty))
    }
}

extension AppLauncher {
    /// Opens nothing, so tests don't launch apps.
    static let inert = AppLauncher(isInstalled: { _ in false }, open: { _, _ in }, reveal: { _ in }, copy: { _ in })
}
