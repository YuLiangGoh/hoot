import Foundation
@testable import HootGit
import HootTestSupport
import XCTest

final class GitRepositoryRemoteTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUpWithError() throws {
        fixture = try GitFixture()
    }

    override func tearDown() {
        fixture = nil
    }

    func testPushWithUpstream() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        try fixture.write("x", to: "a.txt", in: clone)
        let repo = try await fixture.open(clone)
        try await repo.commit(message: "Add a", paths: ["a.txt"])
        try await repo.push()

        let remoteHead = try await fixture.git(["rev-parse", "main"], in: remote)
        let localHead = try await fixture.git(["rev-parse", "HEAD"], in: clone)
        XCTAssertEqual(remoteHead, localHead)
        let branch = try await repo.status().branch
        XCTAssertEqual(branch.ahead, 0)
    }

    func testPushNewBranchSetsUpstream() async throws {
        let (_, clone) = try await fixture.makeRemoteAndClone()
        try await fixture.git(["switch", "-q", "-c", "feat/login"], in: clone)
        try fixture.write("x", to: "login.ts", in: clone)
        let repo = try await fixture.open(clone)
        try await repo.commit(message: "Login", paths: ["login.ts"])
        try await repo.push()
        let branch = try await repo.status().branch
        XCTAssertEqual(branch.upstream, "origin/feat/login")
    }

    func testPushWithoutAnyRemote() async throws {
        let repo = try await fixture.open(fixture.makeRepo())
        await assertGitError(.noRemote) { try await repo.push() }
    }

    func testPushRejectedWhenRemoteIsAhead() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        let teammate = try await fixture.makeTeammate(of: remote)
        try fixture.write("t", to: "t.txt", in: teammate)
        try await fixture.commitAll("Teammate", in: teammate)
        try await fixture.git(["push", "-q"], in: teammate)

        try fixture.write("m", to: "m.txt", in: clone)
        let repo = try await fixture.open(clone)
        try await repo.commit(message: "Mine", paths: ["m.txt"])
        await assertGitError(.pushRejected) { try await repo.push() }
    }

    func testPullFastForward() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        let teammate = try await fixture.makeTeammate(of: remote)
        try fixture.write("from teammate", to: "news.txt", in: teammate)
        try await fixture.commitAll("News", in: teammate)
        try await fixture.git(["push", "-q"], in: teammate)

        let repo = try await fixture.open(clone)
        try await repo.pull()
        XCTAssertEqual(try fixture.read("news.txt", in: clone), "from teammate")
        let branch = try await repo.status().branch
        XCTAssertEqual(branch.behind, 0)
    }

    func testPullWithoutUpstream() async throws {
        let repo = try await fixture.open(fixture.makeRepo())
        await assertGitError(.noUpstream) { try await repo.pull() }
    }

    func testPullDivergedWithoutConfiguredStrategy() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        let teammate = try await fixture.makeTeammate(of: remote)
        try fixture.write("t", to: "t.txt", in: teammate)
        try await fixture.commitAll("Teammate", in: teammate)
        try await fixture.git(["push", "-q"], in: teammate)
        try fixture.write("m", to: "m.txt", in: clone)
        try await fixture.commitAll("Mine", in: clone)

        let repo = try await fixture.open(clone)
        await assertGitError(.divergentBranches) { try await repo.pull() }
    }

    func testPullMergesDivergedBranchWithoutOpeningAnEditor() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        try await fixture.git(["config", "pull.rebase", "false"], in: clone)
        let teammate = try await fixture.makeTeammate(of: remote)
        try fixture.write("t", to: "t.txt", in: teammate)
        try await fixture.commitAll("Teammate", in: teammate)
        try await fixture.git(["push", "-q"], in: teammate)
        try fixture.write("m", to: "m.txt", in: clone)
        try await fixture.commitAll("Mine", in: clone)

        let repo = try await fixture.open(clone)
        try await repo.pull() // would hang on an editor without GIT_EDITOR=:
        let branch = try await repo.status().branch
        XCTAssertEqual(branch.ahead, 2, "my commit plus the merge commit")
        XCTAssertEqual(branch.behind, 0)
    }

    func testPullRefusesToOverwriteLocalChanges() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        let teammate = try await fixture.makeTeammate(of: remote)
        try fixture.write("theirs\n", to: "README.md", in: teammate)
        try await fixture.commitAll("Theirs", in: teammate)
        try await fixture.git(["push", "-q"], in: teammate)
        try fixture.write("uncommitted\n", to: "README.md", in: clone)

        let repo = try await fixture.open(clone)
        await assertGitError(.localChangesWouldBeOverwritten(paths: ["README.md"])) { try await repo.pull() }
        XCTAssertEqual(try fixture.read("README.md", in: clone), "uncommitted\n", "local work is untouched")
    }

    func testFetchFromMissingRemoteRepository() async throws {
        let dir = try await fixture.makeRepo()
        try await fixture.git(["remote", "add", "origin", fixture.url("does-not-exist.git").path], in: dir)
        let repo = try await fixture.open(dir)
        await assertGitError(.remoteRepositoryNotFound) { try await repo.fetch() }
    }

    func testUsersOwnSSHCommandIsRespected() async throws {
        let dir = try await fixture.makeRepo()
        // A stand-in ssh that just reports it was used. No network involved.
        try await fixture.git(["config", "core.sshCommand", "sh -c 'echo CUSTOM_SSH_USED >&2; exit 1' --"], in: dir)
        try await fixture.git(["remote", "add", "origin", "ssh://git@example.invalid/repo.git"], in: dir)
        let repo = try await fixture.open(dir)
        do {
            try await repo.fetch()
            XCTFail("Expected the stand-in ssh to fail")
        } catch let error as GitError {
            XCTAssertTrue(error.output.contains("CUSTOM_SSH_USED"), "Hoot must not override core.sshCommand: \(error.output)")
        }
    }

    func testFetchWithUnreachableHost() async throws {
        let dir = try await fixture.makeRepo()
        try await fixture.git(["remote", "add", "origin", "https://hoot-test.invalid/repo.git"], in: dir)
        let repo = try await fixture.open(dir)
        await assertGitError(.networkUnavailable) { try await repo.fetch() }
    }
}
