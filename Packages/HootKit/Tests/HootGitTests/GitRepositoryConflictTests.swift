import Foundation
@testable import HootGit
import HootTestSupport
import XCTest

/// Conflicts of Merge Into Current Branch… (Phase 22): listed first, ours/theirs diff, abort, keep a side, mark resolved.
final class GitRepositoryConflictTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUpWithError() throws {
        fixture = try GitFixture()
    }

    override func tearDown() {
        fixture = nil
    }

    private func local(_ name: String) -> MergeSource {
        MergeSource(Branch(name: name))
    }

    /// `main` and `feature` both change line 1 of shared.txt.
    private func conflictingRepo() async throws -> URL {
        let dir = try await fixture.makeRepo()
        try fixture.write("base\n", to: "shared.txt", in: dir)
        try await fixture.commitAll("Add shared", in: dir)
        try await fixture.git(["switch", "-q", "-c", "feature"], in: dir)
        try fixture.write("theirs\n", to: "shared.txt", in: dir)
        try await fixture.commitAll("Feature edit", in: dir)
        try await fixture.git(["switch", "-q", "main"], in: dir)
        try fixture.write("ours\n", to: "shared.txt", in: dir)
        try await fixture.commitAll("Main edit", in: dir)
        return dir
    }

    func testConflictLeavesTheMergeInProgressWithConflictedFilesFirst() async throws {
        let dir = try await conflictingRepo()
        try fixture.write("unrelated\n", to: "aaa.txt", in: dir)
        let repo = try await fixture.open(dir)
        await assertGitError(.mergeConflict(paths: ["shared.txt"])) {
            try await repo.merge(local("feature"), mode: .fastForwardWhenPossible, message: "Merge branch 'feature'")
        }
        let status = try await repo.status()
        XCTAssertEqual(status.operationInProgress, .merge)
        XCTAssertEqual(status.changes.first?.path, "shared.txt", "conflicted files come first")
        XCTAssertEqual(status.changes.first?.conflict, .bothChanged)
        let message = try String(contentsOf: repo.gitDirectory.appendingPathComponent("MERGE_MSG"), encoding: .utf8)
        XCTAssertTrue(message.hasPrefix("Merge branch 'feature'"))
    }

    func testConflictDiffComparesOursWithTheirs() async throws {
        let dir = try await conflictingRepo()
        let repo = try await fixture.open(dir)
        _ = try? await repo.merge(local("feature"), mode: .fastForwardWhenPossible, message: "")
        let conflicted = try await repo.status().changes
        let change = try XCTUnwrap(conflicted.first)
        let diff = try await repo.diff(for: change)
        XCTAssertEqual(diff.conflictSides, ConflictSides(ours: "main", theirs: "feature"))
        guard case let .text(hunks) = diff.content else { return XCTFail("expected lines, got \(diff.content)") }
        let lines = hunks.flatMap(\.lines)
        XCTAssertTrue(lines.contains { $0.kind == .removed && $0.text == "ours" })
        XCTAssertTrue(lines.contains { $0.kind == .added && $0.text == "theirs" })
    }

    func testAbortMergeRestoresTheBranch() async throws {
        let dir = try await conflictingRepo()
        let repo = try await fixture.open(dir)
        let before = try await fixture.git(["rev-parse", "HEAD"], in: dir)
        _ = try? await repo.merge(local("feature"), mode: .fastForwardWhenPossible, message: "")
        try await repo.abortMerge()
        let status = try await repo.status()
        XCTAssertNil(status.operationInProgress)
        XCTAssertTrue(status.changes.isEmpty)
        XCTAssertEqual(try fixture.read("shared.txt", in: dir), "ours\n")
        let value5 = try await fixture.git(["rev-parse", "HEAD"], in: dir)
        XCTAssertEqual(value5, before)
        await assertGitError(.noMergeInProgress) { try await repo.abortMerge() }
    }

    func testKeepOursThenCommitFinishesTheMerge() async throws {
        let dir = try await conflictingRepo()
        let repo = try await fixture.open(dir)
        _ = try? await repo.merge(local("feature"), mode: .fastForwardWhenPossible, message: "")
        let conflicted = try await repo.status().changes
        let change = try XCTUnwrap(conflicted.first)
        try await repo.resolveConflict(change, keeping: .ours)
        XCTAssertEqual(try fixture.read("shared.txt", in: dir), "ours\n")
        let resolved = try await repo.status()
        XCTAssertFalse(resolved.hasConflicts)
        try await repo.commit(message: "Merge branch 'feature'", paths: resolved.changes.flatMap(\.allPaths))
        let parents = try await fixture.git(["log", "-1", "--format=%P"], in: dir)
        XCTAssertEqual(parents.split(separator: " ").count, 2)
        let value6 = try await repo.status().operationInProgress
        XCTAssertNil(value6)
    }

    func testKeepTheirs() async throws {
        let dir = try await conflictingRepo()
        let repo = try await fixture.open(dir)
        _ = try? await repo.merge(local("feature"), mode: .fastForwardWhenPossible, message: "")
        let conflicted = try await repo.status().changes
        let change = try XCTUnwrap(conflicted.first)
        try await repo.resolveConflict(change, keeping: .theirs)
        XCTAssertEqual(try fixture.read("shared.txt", in: dir), "theirs\n")
        let value7 = try await repo.status().changes.map(\.kind)
        XCTAssertEqual(value7, [.modified])
        await assertGitError(.notConflicted) {
            let changes = try await repo.status().changes
            try await repo.resolveConflict(changes[0], keeping: .ours)
        }
    }

    func testDeletedOnOneSide() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("base\n", to: "gone.txt", in: dir)
        try await fixture.commitAll("Add gone", in: dir)
        try await fixture.git(["switch", "-q", "-c", "feature"], in: dir)
        try await fixture.git(["rm", "-q", "gone.txt"], in: dir)
        try await fixture.commitAll("Delete gone", in: dir)
        try await fixture.git(["switch", "-q", "main"], in: dir)
        try fixture.write("changed\n", to: "gone.txt", in: dir)
        try await fixture.commitAll("Change gone", in: dir)

        let repo = try await fixture.open(dir)
        _ = try? await repo.merge(local("feature"), mode: .fastForwardWhenPossible, message: "")
        let conflicted = try await repo.status().changes
        let change = try XCTUnwrap(conflicted.first)
        XCTAssertEqual(change.conflict, .deletedByThem)
        let diff = try await repo.diff(for: change)
        XCTAssertEqual(diff.content, .conflicted, "one side has no file to compare")
        try await repo.resolveConflict(change, keeping: .theirs)
        XCTAssertFalse(fixture.exists("gone.txt", in: dir))
        let value8 = try await repo.status().changes.map(\.kind)
        XCTAssertEqual(value8, [.deleted])
    }

    func testMarkResolvedAddsTheEditedFile() async throws {
        let dir = try await conflictingRepo()
        let repo = try await fixture.open(dir)
        _ = try? await repo.merge(local("feature"), mode: .fastForwardWhenPossible, message: "")
        try fixture.write("both\n", to: "shared.txt", in: dir)
        let conflicted = try await repo.status().changes
        let change = try XCTUnwrap(conflicted.first)
        try await repo.markResolved(change)
        let status = try await repo.status()
        XCTAssertFalse(status.hasConflicts)
        XCTAssertEqual(status.operationInProgress, .merge)
    }

    func testMergeIsRefusedDuringAnotherMerge() async throws {
        let dir = try await conflictingRepo()
        let repo = try await fixture.open(dir)
        _ = try? await repo.merge(local("feature"), mode: .fastForwardWhenPossible, message: "")
        await assertGitError(.operationInProgress(.merge)) {
            try await repo.merge(local("feature"), mode: .mergeCommit, message: "")
        }
    }
}
