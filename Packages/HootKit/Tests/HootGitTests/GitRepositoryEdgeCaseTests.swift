import Foundation
@testable import HootGit
import HootTestSupport
import XCTest

/// Phase 8 edge cases against real repositories: detached HEAD, renamed branches, unfinished merges
/// and rebases, submodules, and the network dropping during a push.
final class GitRepositoryEdgeCaseTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUpWithError() throws {
        fixture = try GitFixture()
    }

    override func tearDown() {
        fixture = nil
    }

    func testDetachedHeadCommitsButDoesNotPush() async throws {
        let (_, clone) = try await fixture.makeRemoteAndClone()
        try await fixture.git(["switch", "-q", "--detach", "HEAD"], in: clone)
        try fixture.write("x", to: "a.txt", in: clone)
        let repo = try await fixture.open(clone)
        let branch = try await repo.status().branch
        XCTAssertTrue(branch.isDetached)
        XCTAssertNil(branch.upstream)

        try await repo.commit(message: "On a detached HEAD", paths: ["a.txt"])
        await assertGitError(.noUpstream) { try await repo.push() }
        await assertGitError(.noUpstream) { try await repo.pull() }
        let history = try await repo.history()
        XCTAssertEqual(history.commits.first?.subject, "On a detached HEAD")
        XCTAssertEqual(history.commits.first?.isPushed, false, "no remote has it")
    }

    func testRenamedBranchIsPickedUp() async throws {
        let (_, clone) = try await fixture.makeRemoteAndClone()
        let repo = try await fixture.open(clone)
        let before = try await repo.status().branch
        XCTAssertEqual(before.head, "main")
        try await fixture.git(["branch", "-m", "main", "trunk"], in: clone)
        try fixture.write("x", to: "a.txt", in: clone)
        try await repo.commit(message: "On trunk", paths: ["a.txt"])
        let after = try await repo.status().branch
        XCTAssertEqual(after.head, "trunk")
        XCTAssertEqual(after.upstream, "origin/main", "git moves the tracking setting with the branch")
        XCTAssertEqual(after.ahead, 1)
        // `push.default=simple` won't push trunk to main; Hoot explains instead of "Git reported an error".
        await assertGitError(.upstreamMismatch) { try await repo.push() }
    }

    /// Git refuses a partial commit during a merge, so committing every file finishes it.
    func testCommitFinishesAMergeOnlyWithEveryFile() async throws {
        let repo = try await makeConflictedMerge()
        let status = try await repo.status()
        XCTAssertEqual(status.operationInProgress, .merge)
        XCTAssertTrue(status.hasConflicts)

        try fixture.write("resolved\n", to: "shared.txt", in: repo.root)
        try fixture.write("new\n", to: "extra.txt", in: repo.root)
        await assertGitError(.operationInProgress(.merge)) {
            try await repo.commit(message: "Merge", paths: ["shared.txt"])
        }
        try await repo.commit(message: "Merge", paths: ["shared.txt", "extra.txt"])
        let after = try await repo.status()
        XCTAssertNil(after.operationInProgress)
        XCTAssertFalse(after.hasChanges)
        let parents = try await fixture.git(["rev-list", "--parents", "-n", "1", "HEAD"], in: repo.root)
        XCTAssertEqual(parents.split(separator: " ").count, 3, "a merge commit has two parents")
    }

    func testCommitIsRefusedDuringARebase() async throws {
        let repo = try await makeConflictedMerge(rebase: true)
        let status = try await repo.status()
        XCTAssertEqual(status.operationInProgress, .rebase)
        XCTAssertTrue(status.branch.isDetached, "a rebase runs on a detached HEAD")
        try fixture.write("resolved\n", to: "shared.txt", in: repo.root)
        await assertGitError(.operationInProgress(.rebase)) {
            try await repo.commit(message: "During rebase", paths: ["shared.txt"])
        }
    }

    func testSubmodulesAreShownWithWhatChanged() async throws {
        let library = try await fixture.makeRepo("library")
        let app = try await fixture.makeRepo("app")
        try await fixture.git(
            ["-c", "protocol.file.allow=always", "submodule", "add", "-q", library.path, "vendor/library"],
            in: app
        )
        try await fixture.commitAll("Add library", in: app)
        let submodule = app.appendingPathComponent("vendor/library")
        try await fixture.git(["config", "user.name", "Test"], in: submodule)
        try await fixture.git(["config", "user.email", "test@hoot.invalid"], in: submodule)
        let repo = try await fixture.open(app)

        try fixture.write("edited\n", to: "README.md", in: submodule)
        var changes = try await repo.status().changes
        var change = try XCTUnwrap(changes.first)
        XCTAssertEqual(change.path, "vendor/library")
        XCTAssertEqual(change.submodule, SubmoduleChange(commitChanged: false, hasLocalChanges: true))

        try await fixture.commitAll("Edit inside", in: submodule)
        changes = try await repo.status().changes
        change = try XCTUnwrap(changes.first)
        XCTAssertEqual(change.submodule, SubmoduleChange(commitChanged: true, hasLocalChanges: false))
        // Committing records the submodule's new commit, like any other change.
        try await repo.commit(message: "Update library", paths: [change.path])
        let after = try await repo.status()
        XCTAssertFalse(after.hasChanges)
    }

    /// The connection drops during a push: the commit stays local, the error says it's the network,
    /// and pushing again once the remote is back works.
    func testNetworkDropDuringPushKeepsTheCommit() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        try fixture.write("x", to: "a.txt", in: clone)
        let repo = try await fixture.open(clone)
        try await repo.commit(message: "Add a", paths: ["a.txt"])

        // A transport that starts, then dies the way a dropped connection does.
        try await fixture.git(["config", "protocol.ext.allow", "always"], in: clone)
        // (`ext::` doesn't understand shell quoting, so the transport is a script.)
        let script = fixture.base.appendingPathComponent("dropping-remote.sh")
        try "#!/bin/sh\necho 'send-pack: unexpected disconnect while reading sideband packet' >&2\nexit 128\n"
            .write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        try await fixture.git(["remote", "set-url", "origin", "ext::\(script.path)"], in: clone)
        do {
            try await repo.push()
            XCTFail("the push can't succeed")
        } catch let error as GitError {
            XCTAssertEqual(error.kind, .networkUnavailable)
            XCTAssertTrue(error.output.contains("unexpected disconnect"), error.output)
        }
        let stuck = try await repo.status().branch
        XCTAssertEqual(stuck.ahead, 1, "the commit is still waiting to be pushed")

        try await fixture.git(["remote", "set-url", "origin", remote.path], in: clone)
        try await repo.push()
        let pushed = try await repo.status().branch
        XCTAssertEqual(pushed.ahead, 0)
    }

    /// A repository with `shared.txt` changed on both sides, stopped on the conflict.
    private func makeConflictedMerge(rebase: Bool = false) async throws -> GitRepository {
        let dir = try await fixture.makeRepo("conflict")
        try fixture.write("base\n", to: "shared.txt", in: dir)
        try await fixture.commitAll("Base", in: dir)
        try await fixture.git(["switch", "-q", "-c", "theirs"], in: dir)
        try fixture.write("theirs\n", to: "shared.txt", in: dir)
        try await fixture.commitAll("Theirs", in: dir)
        try await fixture.git(["switch", "-q", "main"], in: dir)
        try fixture.write("ours\n", to: "shared.txt", in: dir)
        try await fixture.commitAll("Ours", in: dir)
        let runner = try XCTUnwrap(GitRunner(preferredPath: nil))
        let result = try await runner.run(rebase ? ["rebase", "theirs"] : ["merge", "theirs"], in: dir, readOnly: false)
        XCTAssertFalse(result.succeeded, "stopped on the conflict")
        return try await fixture.open(dir)
    }
}
