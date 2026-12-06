import Foundation
@testable import HootGit
import HootTestSupport
import XCTest

final class GitRepositoryStatusTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUpWithError() throws {
        fixture = try GitFixture()
    }

    override func tearDown() {
        fixture = nil
    }

    func testOpenFromSubfolderFindsRoot() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("x", to: "src/deep/file.txt", in: dir)
        let repo = try await fixture.open(dir.appendingPathComponent("src/deep"))
        XCTAssertEqual(repo.root.resolvingSymlinksInPath().path, dir.resolvingSymlinksInPath().path)
        XCTAssertTrue(repo.gitDirectory.path.hasSuffix(".git"))
    }

    func testOpenRejectsMissingAndNonRepoFolders() async throws {
        await assertGitError(.pathMissing) { try await self.fixture.open(self.fixture.url("nope")) }
        let plain = fixture.url("plain")
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        await assertGitError(.notARepository) { try await self.fixture.open(plain) }
    }

    func testCleanRepository() async throws {
        let repo = try await fixture.open(fixture.makeRepo())
        let status = try await repo.status()
        XCTAssertEqual(status.branch.head, "main")
        XCTAssertNotNil(status.branch.commit)
        XCTAssertFalse(status.branch.hasUpstream)
        XCTAssertFalse(status.hasChanges)
        XCTAssertNil(status.operationInProgress)
    }

    // MARK: - Last activity (R1)

    private func setModified(_ date: Date, _ path: String, in dir: URL) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: dir.appendingPathComponent(path).path)
    }

    func testLastActivityFollowsGitActionsAndEdits() async throws {
        let dir = try await fixture.makeRepo()
        let repo = try await fixture.open(dir)
        let longAgo = Date(timeIntervalSinceNow: -86400)
        try setModified(longAgo, ".git/logs/HEAD", in: dir)
        let initial = try await repo.status().lastActivity
        XCTAssertEqual(try XCTUnwrap(initial).timeIntervalSince1970, longAgo.timeIntervalSince1970, accuracy: 1)

        // Editing a file makes it recent.
        try fixture.write("edited\n", to: "README.md", in: dir)
        let editedStatus = try await repo.status()
        let edited = try XCTUnwrap(editedStatus.lastActivity)
        XCTAssertGreaterThan(edited, longAgo.addingTimeInterval(3600))

        // A commit (from the command line) does too, through the HEAD reflog.
        try setModified(longAgo, "README.md", in: dir)
        try setModified(longAgo, ".git/logs/HEAD", in: dir)
        try await fixture.commitAll("Edit", in: dir)
        let committedStatus = try await repo.status()
        let committed = try XCTUnwrap(committedStatus.lastActivity)
        XCTAssertGreaterThan(committed, longAgo.addingTimeInterval(3600))
    }

    func testLastActivityIgnoresFetch() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        let teammate = try await fixture.makeTeammate(of: remote)
        try fixture.write("theirs\n", to: "theirs.txt", in: teammate)
        try await fixture.commitAll("Theirs", in: teammate)
        _ = try await fixture.git(["push", "-q"], in: teammate)

        let repo = try await fixture.open(clone)
        let longAgo = Date(timeIntervalSinceNow: -86400)
        try setModified(longAgo, ".git/logs/HEAD", in: clone)
        try await repo.fetch()
        let status = try await repo.status()
        XCTAssertEqual(status.branch.behind, 1)
        XCTAssertEqual(try XCTUnwrap(status.lastActivity).timeIntervalSince1970, longAgo.timeIntervalSince1970, accuracy: 1)
    }

    func testLastActivityWithoutReflogUsesLastCommit() async throws {
        let dir = try await fixture.makeRepo()
        try FileManager.default.removeItem(at: dir.appendingPathComponent(".git/logs/HEAD"))
        let status = try await fixture.open(dir).status()
        let activity = try XCTUnwrap(status.lastActivity)
        XCTAssertLessThan(abs(activity.timeIntervalSinceNow), 120)
    }

    func testLastActivityInEmptyRepository() async throws {
        let dir = try await fixture.makeRepo(initialCommit: false)
        let empty = try await fixture.open(dir).status()
        XCTAssertNil(empty.lastActivity, "no commits and no files: nothing to go by")

        try fixture.write("draft\n", to: "notes.md", in: dir)
        let drafted = try await fixture.open(dir).status()
        XCTAssertNotNil(drafted.lastActivity)
    }

    func testLastActivitySkipsDeletedFiles() async throws {
        let dir = try await fixture.makeRepo()
        let longAgo = Date(timeIntervalSinceNow: -86400)
        try setModified(longAgo, ".git/logs/HEAD", in: dir)
        try FileManager.default.removeItem(at: dir.appendingPathComponent("README.md"))
        let status = try await fixture.open(dir).status()
        XCTAssertEqual(status.changes.map(\.kind), [.deleted])
        XCTAssertEqual(try XCTUnwrap(status.lastActivity).timeIntervalSince1970, longAgo.timeIntervalSince1970, accuracy: 1)
    }

    func testEveryChangeKindWithLineCounts() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("one\ntwo\nthree\n", to: "keep.txt", in: dir)
        try fixture.write("a\nb\n", to: "old/legacy.js", in: dir)
        try fixture.write("rename me\n", to: "before.md", in: dir)
        try await fixture.commitAll("Add files", in: dir)

        try fixture.write("one\n2\nthree\nfour\n", to: "keep.txt", in: dir) // modified +2 -1
        try FileManager.default.removeItem(at: dir.appendingPathComponent("old/legacy.js")) // deleted -2
        try fixture.write("new\nfile\n", to: "src/date.ts", in: dir)
        try await fixture.git(["add", "src/date.ts"], in: dir) // added +2
        try await fixture.git(["mv", "before.md", "after.md"], in: dir) // renamed
        try fixture.write("l1\nl2\nl3", to: "notes/untracked file.txt", in: dir) // untracked, 3 lines, no final newline
        try Data([0x89, 0x50, 0x00, 0x01]).write(to: dir.appendingPathComponent("image.bin")) // untracked binary

        let changes = try await fixture.open(dir).status().changes
        let byPath = Dictionary(uniqueKeysWithValues: changes.map { ($0.path, $0) })

        XCTAssertEqual(byPath["keep.txt"]?.kind, .modified)
        XCTAssertEqual(byPath["keep.txt"]?.additions, 2)
        XCTAssertEqual(byPath["keep.txt"]?.deletions, 1)
        XCTAssertEqual(byPath["old/legacy.js"]?.kind, .deleted)
        XCTAssertEqual(byPath["old/legacy.js"]?.deletions, 2)
        XCTAssertEqual(byPath["src/date.ts"]?.kind, .added)
        XCTAssertEqual(byPath["src/date.ts"]?.additions, 2)
        XCTAssertEqual(byPath["after.md"]?.kind, .renamed)
        XCTAssertEqual(byPath["after.md"]?.originalPath, "before.md")
        XCTAssertEqual(byPath["notes/untracked file.txt"]?.kind, .untracked)
        XCTAssertEqual(byPath["notes/untracked file.txt"]?.additions, 3)
        XCTAssertEqual(byPath["image.bin"]?.isBinary, true)
        XCTAssertNil(byPath["image.bin"]?.additions)
        XCTAssertEqual(changes.count, 6)
    }

    func testRepositoryWithoutCommits() async throws {
        let dir = try await fixture.makeRepo(initialCommit: false)
        try fixture.write("hello\nworld\n", to: "a.txt", in: dir)
        try fixture.write("staged\n", to: "b.txt", in: dir)
        try await fixture.git(["add", "b.txt"], in: dir)

        let repo = try await fixture.open(dir)
        let status = try await repo.status()
        XCTAssertTrue(status.branch.isInitial)
        XCTAssertEqual(status.changes.first { $0.path == "a.txt" }?.additions, 2)
        XCTAssertEqual(status.changes.first { $0.path == "b.txt" }?.kind, .added)
        XCTAssertEqual(status.changes.first { $0.path == "b.txt" }?.additions, 1)

        let history = try await repo.history()
        XCTAssertTrue(history.commits.isEmpty)
    }

    func testDetachedHead() async throws {
        let dir = try await fixture.makeRepo()
        try await fixture.git(["checkout", "-q", "--detach"], in: dir)
        let branch = try await fixture.open(dir).status().branch
        XCTAssertTrue(branch.isDetached)
    }

    func testAheadAndBehindAfterFetch() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        let teammate = try await fixture.makeTeammate(of: remote)
        for index in 1 ... 3 {
            try fixture.write("\(index)", to: "team\(index).txt", in: teammate)
            try await fixture.commitAll("Team \(index)", in: teammate)
        }
        try await fixture.git(["push", "-q"], in: teammate)
        try fixture.write("mine", to: "mine.txt", in: clone)
        try await fixture.commitAll("Mine", in: clone)

        let repo = try await fixture.open(clone)
        var branch = try await repo.status().branch
        XCTAssertEqual(branch.upstream, "origin/main")
        XCTAssertEqual(branch.ahead, 1)
        XCTAssertEqual(branch.behind, 0, "not fetched yet")

        try await repo.fetch()
        branch = try await repo.status().branch
        XCTAssertEqual(branch.ahead, 1)
        XCTAssertEqual(branch.behind, 3)
    }

    func testOperationInProgress() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        try await fixture.git(["config", "pull.rebase", "false"], in: clone)
        try await makeConflict(remote: remote, clone: clone)
        let repo = try await fixture.open(clone)
        await assertGitError(.mergeConflict(paths: ["README.md"])) { try await repo.pull() }

        let status = try await repo.status()
        XCTAssertEqual(status.operationInProgress, .merge)
        XCTAssertTrue(status.hasConflicts)
    }

    /// The clone and a teammate both change README.md; the teammate pushes first.
    func makeConflict(remote: URL, clone: URL) async throws {
        let teammate = try await fixture.makeTeammate(of: remote)
        try fixture.write("theirs\n", to: "README.md", in: teammate)
        try await fixture.commitAll("Theirs", in: teammate)
        try await fixture.git(["push", "-q"], in: teammate)
        try fixture.write("mine\n", to: "README.md", in: clone)
        try await fixture.commitAll("Mine", in: clone)
    }
}
