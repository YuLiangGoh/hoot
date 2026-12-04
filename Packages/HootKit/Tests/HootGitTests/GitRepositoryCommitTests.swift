import Foundation
@testable import HootGit
import HootTestSupport
import XCTest

final class GitRepositoryCommitTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUpWithError() throws {
        fixture = try GitFixture()
    }

    override func tearDown() {
        fixture = nil
    }

    func testCommitsOnlySelectedFilesEvenIfOthersAreStaged() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("selected", to: "selected.txt", in: dir)
        try fixture.write("not selected", to: "unselected.txt", in: dir)
        try fixture.write("staged by the user in a terminal", to: "prestaged.txt", in: dir)
        try await fixture.git(["add", "prestaged.txt"], in: dir)

        let repo = try await fixture.open(dir)
        let hash = try await repo.commit(message: "Add selected", paths: ["selected.txt"])

        let committed = try await fixture.git(["show", "--name-only", "--format=", hash], in: dir)
        XCTAssertEqual(committed, "selected.txt")
        let remaining = try await repo.status().changes.map(\.path).sorted()
        XCTAssertEqual(remaining, ["prestaged.txt", "unselected.txt"])
    }

    func testCommitsDeletionsRenamesAndOddPaths() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("x", to: "doomed.txt", in: dir)
        try fixture.write("y", to: "before.md", in: dir)
        try await fixture.commitAll("Setup", in: dir)

        try FileManager.default.removeItem(at: dir.appendingPathComponent("doomed.txt"))
        try await fixture.git(["mv", "before.md", "after.md"], in: dir)
        // A leading colon would be "magic pathspec" syntax without --literal-pathspecs.
        try fixture.write("z", to: ":odd name [1].txt", in: dir)

        let repo = try await fixture.open(dir)
        let changes = try await repo.status().changes
        try await repo.commit(message: "Mixed", paths: changes.flatMap(\.allPaths))

        let status = try await repo.status()
        XCTAssertFalse(status.hasChanges, "everything selected was committed: \(status.changes)")
    }

    func testFirstCommitInEmptyRepository() async throws {
        let dir = try await fixture.makeRepo(initialCommit: false)
        try fixture.write("hello", to: "a.txt", in: dir)
        try fixture.write("later", to: "b.txt", in: dir)
        let repo = try await fixture.open(dir)
        try await repo.commit(message: "First", paths: ["a.txt"])
        let status = try await repo.status()
        XCTAssertFalse(status.branch.isInitial)
        XCTAssertEqual(status.changes.map(\.path), ["b.txt"])
    }

    func testRejectsEmptyMessageAndNoFiles() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("x", to: "a.txt", in: dir)
        let repo = try await fixture.open(dir)
        await assertGitError(.emptyMessage) { try await repo.commit(message: "  \n", paths: ["a.txt"]) }
        await assertGitError(.nothingToCommit) { try await repo.commit(message: "Message", paths: []) }
    }

    func testFailingPreCommitHook() async throws {
        let dir = try await fixture.makeRepo()
        let hook = dir.appendingPathComponent(".git/hooks/pre-commit")
        try "#!/bin/sh\necho 'lint failed: missing semicolon' >&2\nexit 1\n".write(to: hook, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
        try fixture.write("x", to: "a.txt", in: dir)

        let repo = try await fixture.open(dir)
        do {
            try await repo.commit(message: "Blocked", paths: ["a.txt"])
            XCTFail("Expected the hook to block the commit")
        } catch let error as GitError {
            XCTAssertEqual(error.kind, .hookFailed)
            XCTAssertTrue(error.output.contains("missing semicolon"), "hook output is kept for Technical details")
        }
    }

    func testIndexLockedByAnotherGitProcess() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("x", to: "a.txt", in: dir)
        FileManager.default.createFile(atPath: dir.appendingPathComponent(".git/index.lock").path, contents: nil)
        let repo = try await fixture.open(dir)
        await assertGitError(.indexLocked) { try await repo.commit(message: "Locked", paths: ["a.txt"]) }
    }

    func testRepositoryFolderDeletedAfterOpening() async throws {
        let dir = try await fixture.makeRepo()
        let repo = try await fixture.open(dir)
        try FileManager.default.removeItem(at: dir)
        await assertGitError(.pathMissing) { try await repo.status() }
    }
}
