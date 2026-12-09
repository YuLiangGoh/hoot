import Foundation
@testable import HootGit
import HootTestSupport
import XCTest

final class GitRepositoryStashTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUpWithError() throws {
        fixture = try GitFixture()
    }

    override func tearDown() {
        fixture = nil
    }

    func testStashIncludesUntrackedFilesAndDiffShowsBoth() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("updated\n", to: "README.md", in: dir)
        try fixture.write("scratch note\n", to: "notes.txt", in: dir)

        let repo = try await fixture.open(dir)
        try await repo.stash(message: "WIP login form")

        let status = try await repo.status()
        XCTAssertTrue(status.changes.isEmpty, "working tree should be clean after stashing")

        let stashes = try await repo.stashes()
        XCTAssertEqual(stashes.count, 1)
        let first = try XCTUnwrap(stashes.first)
        XCTAssertEqual(first.index, 0)
        XCTAssertEqual(first.ref, "stash@{0}")
        XCTAssertEqual(first.message, "WIP login form")
        XCTAssertEqual(first.branch, "main")

        let diff = try await repo.stashDiff(first.ref)
        XCTAssertFalse(diff.isTooLarge)
        XCTAssertFalse(diff.untrackedOmitted)
        let paths = Set(diff.files.map(\.path))
        XCTAssertTrue(paths.contains("README.md"))
        XCTAssertTrue(paths.contains("notes.txt"), "untracked file should be included in stash diff")
    }

    func testPopStashRestoresTrackedAndUntrackedAndRemovesEntry() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("changed\n", to: "README.md", in: dir)
        try fixture.write("untracked\n", to: "new.txt", in: dir)

        let repo = try await fixture.open(dir)
        try await repo.stash(message: "Restore me")
        let beforePop = try await repo.stashes()
        XCTAssertEqual(beforePop.count, 1)

        try await repo.popStash("stash@{0}")

        let afterPop = try await repo.stashes()
        XCTAssertTrue(afterPop.isEmpty)
        let status = try await repo.status()
        let paths = Set(status.changes.map(\.path))
        XCTAssertTrue(paths.contains("README.md"))
        XCTAssertTrue(paths.contains("new.txt"))
    }

    func testApplyStashRestoresChangesAndKeepsEntry() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("applied\n", to: "README.md", in: dir)

        let repo = try await fixture.open(dir)
        try await repo.stash(message: "Keep me")
        try await repo.applyStash("stash@{0}")

        let stashes = try await repo.stashes()
        XCTAssertEqual(stashes.count, 1)
        XCTAssertEqual(stashes[0].message, "Keep me")
        let status = try await repo.status()
        XCTAssertEqual(status.changes.map(\.path), ["README.md"])
    }

    func testDropStashRemovesEntry() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("one\n", to: "README.md", in: dir)
        let repo = try await fixture.open(dir)
        try await repo.stash(message: "First")

        try fixture.write("two\n", to: "README.md", in: dir)
        try await repo.stash(message: "Second")

        let initialStashes = try await repo.stashes()
        XCTAssertEqual(initialStashes.map(\.message), ["Second", "First"])
        try await repo.dropStash("stash@{0}")
        let remaining = try await repo.stashes()
        XCTAssertEqual(remaining.map(\.message), ["First"])
        XCTAssertEqual(remaining[0].ref, "stash@{0}")
    }

    func testPopStashConflictLeavesStashInPlace() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("line 1\n", to: "README.md", in: dir)
        try await fixture.git(["add", "-A"], in: dir)
        try await fixture.git(["commit", "-q", "-m", "Base line"], in: dir)

        // Stash one edit on README.md.
        try fixture.write("stash edit\n", to: "README.md", in: dir)
        let repo = try await fixture.open(dir)
        try await repo.stash(message: "Conflicting stash")

        // Commit a conflicting edit on main.
        try fixture.write("main edit\n", to: "README.md", in: dir)
        try await fixture.git(["add", "-A"], in: dir)
        try await fixture.git(["commit", "-q", "-m", "Main edit"], in: dir)

        do {
            try await repo.popStash("stash@{0}")
            XCTFail("Expected popStash to throw mergeConflict")
        } catch let error as GitError {
            guard case .mergeConflict = error.kind else {
                return XCTFail("Expected .mergeConflict, got \(error.kind)")
            }
        }

        // Git keeps the stash when pop conflicts.
        let stashes = try await repo.stashes()
        XCTAssertEqual(stashes.count, 1)
        XCTAssertEqual(stashes[0].message, "Conflicting stash")
        let status = try await repo.status()
        XCTAssertTrue(status.hasConflicts)
    }

    func testStashesPersistAfterSwitchingBranch() async throws {
        let dir = try await fixture.makeRepo()
        try await fixture.git(["switch", "-q", "-c", "feat/login"], in: dir)
        try fixture.write("login work\n", to: "README.md", in: dir)

        let repo = try await fixture.open(dir)
        try await repo.stash(message: "Login tweaks")
        try await repo.switchBranch(Branch(name: "main"))

        let stashes = try await repo.stashes()
        XCTAssertEqual(stashes.count, 1)
        XCTAssertEqual(stashes[0].branch, "feat/login")
        XCTAssertEqual(stashes[0].message, "Login tweaks")
    }

    func testStashWhenCleanThrowsNothingToStash() async throws {
        let dir = try await fixture.makeRepo()
        let repo = try await fixture.open(dir)

        do {
            try await repo.stash(message: "Empty")
            XCTFail("Expected nothingToStash")
        } catch let error as GitError {
            XCTAssertEqual(error.kind, .nothingToStash)
        }
    }

    func testStashParserHandlesDetachedAndDefaultMessages() {
        let raw = [
            "stash@{0}\u{1F}aaa1111\u{1F}1700000000\u{1F}WIP on feat/auth: 1234567 Add tokens",
            "stash@{1}\u{1F}bbb2222\u{1F}1700000100\u{1F}On (no branch): Detached work",
            "stash@{2}\u{1F}ccc3333\u{1F}1700000200\u{1F}Custom raw entry",
        ].joined(separator: "\u{1E}") + "\u{1E}"

        let parsed = StashParser.parse(raw)
        XCTAssertEqual(parsed.count, 3)

        XCTAssertEqual(parsed[0].index, 0)
        XCTAssertEqual(parsed[0].branch, "feat/auth")
        XCTAssertEqual(parsed[0].message, "1234567 Add tokens")

        XCTAssertEqual(parsed[1].index, 1)
        XCTAssertNil(parsed[1].branch)
        XCTAssertEqual(parsed[1].message, "Detached work")

        XCTAssertEqual(parsed[2].index, 2)
        XCTAssertNil(parsed[2].branch)
        XCTAssertEqual(parsed[2].message, "Custom raw entry")
    }
}
