import Foundation
import HootCore
@testable import HootFeatures
import HootGit
import HootTestSupport
import XCTest

/// Phase 8: committing through an unfinished merge or rebase, conflict markers, and submodules,
/// against real repositories.
@MainActor
final class EdgeCaseTests: XCTestCase {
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

    private func item(_ model: PopoverModel, _ id: UUID) throws -> RepoItem {
        try XCTUnwrap(model.item(id))
    }

    /// `shared.txt` changed on both sides, stopped on the conflict, plus an unrelated new file.
    private func makeConflict(rebase: Bool = false) async throws -> URL {
        let dir = try await fixture.makeRepo("conflict")
        try fixture.write("base\n", to: "shared.txt", in: dir)
        try await fixture.commitAll("Base", in: dir)
        try await fixture.git(["switch", "-q", "-c", "theirs"], in: dir)
        try fixture.write("theirs\n", to: "shared.txt", in: dir)
        try await fixture.commitAll("Theirs", in: dir)
        try await fixture.git(["switch", "-q", "main"], in: dir)
        try fixture.write("ours\n", to: "shared.txt", in: dir)
        try await fixture.commitAll("Ours", in: dir)
        _ = try await fixture.runner.run(rebase ? ["rebase", "theirs"] : ["merge", "theirs"], in: dir, readOnly: false)
        try fixture.write("new\n", to: "notes.txt", in: dir)
        return dir
    }

    func testAMergeIsCommittedWholeOnceTheConflictsAreResolved() async throws {
        let dir = try await makeConflict()
        let (model, id) = try await makeModel(dir)
        model.setMessage("Merge theirs", for: id)
        XCTAssertEqual(try item(model, id).snapshot.status?.operationInProgress, .merge)
        let markers = try fixture.read("shared.txt", in: dir)
        XCTAssertTrue(markers.contains("<<<<<<< "))
        XCTAssertEqual(try model.commitBlocker(item(model, id)), .unresolvedConflicts(path: "shared.txt"))

        try fixture.write("both\n", to: "shared.txt", in: dir)
        XCTAssertNil(try model.commitBlocker(item(model, id)), "resolved in the editor, though Git still says U")
        let notes = try XCTUnwrap(item(model, id).snapshot.status?.changes.first { $0.path == "notes.txt" })
        model.setIncluded(false, notes, in: id)
        XCTAssertEqual(try model.commitBlocker(item(model, id)), .mustIncludeAll(.merge))
        XCTAssertEqual(CommitBlocker.mustIncludeAll(.merge).hint, "A merge commit includes every file. Select all files.")

        model.setIncluded(true, notes, in: id)
        model.commit(id, andPush: false)
        for _ in 0 ..< 400 where model.pending[id] != nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        let after = try item(model, id).snapshot.status
        XCTAssertNil(after?.operationInProgress, "the merge is finished")
        XCTAssertEqual(after?.hasChanges, false)
        XCTAssertNil(model.failures[id])
    }

    func testARebaseIsLeftToGit() async throws {
        let dir = try await makeConflict(rebase: true)
        let (model, id) = try await makeModel(dir)
        model.setMessage("Anything", for: id)
        XCTAssertEqual(try item(model, id).snapshot.status?.operationInProgress, .rebase)
        XCTAssertEqual(try model.commitBlocker(item(model, id)), .rebaseInProgress)
        XCTAssertFalse(try CommitActions.canPush(item(model, id)), "a rebase runs on a detached HEAD")
        XCTAssertEqual(OperationNotice.copy(.rebase).title, "Rebase in progress")
        XCTAssertTrue(OperationNotice.copy(.rebase).message.contains("`git rebase --abort`"))
    }

    func testConflictMarkersNeedAllThreeParts() throws {
        let file = fixture.base.appendingPathComponent("markers.txt")
        try "<<<<<<< HEAD\nours\n=======\ntheirs\n>>>>>>> theirs\n".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertTrue(ConflictMarkers.present(in: file))
        try "Title\n=======\n\n<<<<<<< is just text here\n".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertFalse(ConflictMarkers.present(in: file), "a Markdown underline isn't a conflict")
        XCTAssertFalse(ConflictMarkers.present(in: fixture.base.appendingPathComponent("missing.txt")))
    }

    func testRenamedBranchExplainsWhyPushFails() {
        let copy = ErrorCopy(GitError(kind: .upstreamMismatch), action: .push, remote: "origin")
        XCTAssertEqual(copy.title, "Couldn’t push to origin")
        XCTAssertTrue(copy.message.hasPrefix("This branch was renamed"))
    }
}
