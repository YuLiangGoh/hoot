import Foundation
@testable import HootGit
import HootTestSupport
import XCTest

final class GitRepositoryBranchTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUpWithError() throws {
        fixture = try GitFixture()
    }

    override func tearDown() {
        fixture = nil
    }

    private func commit(
        _ message: String,
        date: String,
        in dir: URL
    ) async throws {
        try await fixture.git(["add", "-A"], in: dir)
        let result = try await fixture.runner.run(
            ["-c", "user.name=Hoot Test", "-c", "user.email=test@hoot.invalid", "commit", "-q", "-m", message],
            in: dir,
            readOnly: false,
            timeout: .seconds(15)
        )
        XCTAssertTrue(result.succeeded, result.stderr)
        // Rewrite committer date so `--sort=-committerdate` has deterministic timestamps.
        let amend = try await runWithCommitterDate(date, args: ["commit", "--amend", "--no-edit", "--date=\(date)"], in: dir)
        XCTAssertTrue(amend.succeeded, amend.stderr)
    }

    private func runWithCommitterDate(_ isoDate: String, args: [String], in dir: URL) async throws -> GitResult {
        var env = fixture.runner.baseEnvironment
        env["GIT_COMMITTER_DATE"] = isoDate
        let runner = GitRunner(executableURL: fixture.runner.executableURL, baseEnvironment: env)
        return try await runner.run(args, in: dir, readOnly: false, timeout: .seconds(15))
    }

    func testBranchesOrdersLocalMostRecentFirstThenRemoteOnly() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        let teammate = try await fixture.makeTeammate(of: remote)

        // Two remote-only branches with distinct committer dates.
        try await fixture.git(["switch", "-q", "-c", "remote-older"], in: teammate)
        try fixture.write("old\n", to: "old.txt", in: teammate)
        try await commit("Remote older", date: "2026-01-01T10:00:00Z", in: teammate)
        try await fixture.git(["push", "-q", "origin", "remote-older"], in: teammate)

        try await fixture.git(["switch", "-q", "main"], in: teammate)
        try await fixture.git(["switch", "-q", "-c", "remote-newer"], in: teammate)
        try fixture.write("new\n", to: "new.txt", in: teammate)
        try await commit("Remote newer", date: "2026-06-01T10:00:00Z", in: teammate)
        try await fixture.git(["push", "-q", "origin", "remote-newer"], in: teammate)

        // Two local branches with distinct committer dates.
        try await fixture.git(["switch", "-q", "-c", "local-older"], in: clone)
        try fixture.write("lo\n", to: "lo.txt", in: clone)
        try await commit("Local older", date: "2026-02-01T10:00:00Z", in: clone)

        try await fixture.git(["switch", "-q", "main"], in: clone)
        try await fixture.git(["switch", "-q", "-c", "local-newer"], in: clone)
        try fixture.write("ln\n", to: "ln.txt", in: clone)
        try await commit("Local newer", date: "2026-10-01T10:00:00Z", in: clone)

        try await fixture.git(["switch", "-q", "main"], in: clone)
        let repo = try await fixture.open(clone)
        try await repo.fetch()

        let branches = try await repo.branches()
        let locals = branches.filter { !$0.isRemote }
        let remotes = branches.filter(\.isRemote)

        // All local branches appear before all remote-only branches.
        XCTAssertEqual(branches.prefix(locals.count).map(\.name), locals.map(\.name))
        XCTAssertEqual(branches.suffix(remotes.count).map(\.name), remotes.map(\.name))

        // Local order: `main` was committed at `Date.now` (2026-12) or after `local-newer`, then `local-newer`, then
        // `local-older`.
        let newerIndex = try XCTUnwrap(locals.firstIndex { $0.name == "local-newer" })
        let olderIndex = try XCTUnwrap(locals.firstIndex { $0.name == "local-older" })
        XCTAssertLessThan(newerIndex, olderIndex, "newer local branch sorts before older local branch")
        XCTAssertTrue(locals.first { $0.name == "main" }?.isCurrent == true)

        // Remote-only excludes `origin/main` (tracked locally) and `origin/HEAD`, and sorts newest first.
        XCTAssertEqual(remotes.map(\.name), ["origin/remote-newer", "origin/remote-older"])
    }

    func testSwitchLocalBranch() async throws {
        let dir = try await fixture.makeRepo()
        try await fixture.git(["switch", "-q", "-c", "feat/login"], in: dir)
        try await fixture.git(["switch", "-q", "main"], in: dir)

        let repo = try await fixture.open(dir)
        let branches = try await repo.branches()
        let feature = try XCTUnwrap(branches.first { $0.name == "feat/login" })
        try await repo.switchBranch(feature)

        let status = try await repo.status()
        XCTAssertEqual(status.branch.head, "feat/login")
    }

    func testSwitchTracksRemoteOnlyBranch() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        let teammate = try await fixture.makeTeammate(of: remote)
        try await fixture.git(["switch", "-q", "-c", "feat/remote-work"], in: teammate)
        try fixture.write("remote\n", to: "remote.txt", in: teammate)
        try await fixture.commitAll("Remote work", in: teammate)
        try await fixture.git(["push", "-q", "origin", "feat/remote-work"], in: teammate)

        let repo = try await fixture.open(clone)
        try await repo.fetch()
        let branches = try await repo.branches()
        let remoteBranch = try XCTUnwrap(branches.first { $0.name == "origin/feat/remote-work" })
        XCTAssertTrue(remoteBranch.isRemote)

        try await repo.switchBranch(remoteBranch)
        let status = try await repo.status()
        XCTAssertEqual(status.branch.head, "feat/remote-work")
        XCTAssertEqual(status.branch.upstream, "origin/feat/remote-work")

        // Once tracked locally, it no longer appears as a remote-only branch.
        let after = try await repo.branches()
        XCTAssertFalse(after.contains { $0.isRemote && $0.name == "origin/feat/remote-work" })
        XCTAssertTrue(after.contains { !$0.isRemote && $0.name == "feat/remote-work" && $0.isCurrent })
    }

    func testCreateBranchAndRejectsInvalidOrExistingNames() async throws {
        let dir = try await fixture.makeRepo()
        let repo = try await fixture.open(dir)

        try await repo.createBranch("feat/new-branch")
        let status = try await repo.status()
        XCTAssertEqual(status.branch.head, "feat/new-branch")

        for invalid in ["", "bad name", "-leading-dash", "HEAD", "a..b", "foo~1"] {
            await assertGitError(.invalidBranchName) {
                try await repo.createBranch(invalid)
            }
        }

        await assertGitError(.branchAlreadyExists) {
            try await repo.createBranch("main")
        }
    }

    func testSwitchBlockedByLocalChanges() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("v1\n", to: "app.ts", in: dir)
        try await fixture.commitAll("Add app.ts", in: dir)
        try await fixture.git(["switch", "-q", "-c", "feat/other"], in: dir)
        try fixture.write("v2\n", to: "app.ts", in: dir)
        try await fixture.commitAll("Update app.ts", in: dir)
        try await fixture.git(["switch", "-q", "main"], in: dir)
        try fixture.write("dirty\n", to: "app.ts", in: dir)

        let repo = try await fixture.open(dir)
        let branches = try await repo.branches()
        let other = try XCTUnwrap(branches.first { $0.name == "feat/other" })
        await assertGitError(.localChangesWouldBeOverwritten(paths: ["app.ts"])) {
            try await repo.switchBranch(other)
        }
    }

    func testSwitchBackFromDetachedHead() async throws {
        let dir = try await fixture.makeRepo()
        try await fixture.git(["switch", "-q", "--detach", "HEAD"], in: dir)

        let repo = try await fixture.open(dir)
        let detachedStatus = try await repo.status()
        XCTAssertTrue(detachedStatus.branch.isDetached)

        let branches = try await repo.branches()
        XCTAssertFalse(branches.contains(where: \.isCurrent))
        let main = try XCTUnwrap(branches.first { $0.name == "main" })
        try await repo.switchBranch(main)

        let afterStatus = try await repo.status()
        XCTAssertFalse(afterStatus.branch.isDetached)
        XCTAssertEqual(afterStatus.branch.head, "main")
    }

    func testSwitchAndCreateBlockedDuringMerge() async throws {
        let dir = try await fixture.makeRepo()
        try await fixture.git(["switch", "-q", "-c", "feature"], in: dir)
        try fixture.write("feature\n", to: "README.md", in: dir)
        try await fixture.commitAll("Feature", in: dir)
        try await fixture.git(["switch", "-q", "main"], in: dir)
        try fixture.write("main\n", to: "README.md", in: dir)
        try await fixture.commitAll("Main", in: dir)
        _ = try? await fixture.git(["merge", "feature"], in: dir)

        let repo = try await fixture.open(dir)
        let branches = try await repo.branches()
        let feature = try XCTUnwrap(branches.first { $0.name == "feature" })
        await assertGitError(.operationInProgress(.merge)) {
            try await repo.switchBranch(feature)
        }
        await assertGitError(.operationInProgress(.merge)) {
            try await repo.createBranch("another")
        }
    }
}
