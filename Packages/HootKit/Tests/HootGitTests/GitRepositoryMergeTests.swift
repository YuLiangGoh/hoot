import Foundation
@testable import HootGit
import HootTestSupport
import XCTest

/// Merge Into Current Branch… (Phase 22) against real repositories.
final class GitRepositoryMergeTests: XCTestCase {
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

    /// `main` with README.md, and `feature` with `commits` more commits on top.
    private func repoWithFeature(commits: Int = 2, mainCommits: Int = 0) async throws -> URL {
        let dir = try await fixture.makeRepo()
        try await fixture.git(["switch", "-q", "-c", "feature"], in: dir)
        for index in 1 ... max(commits, 1) where commits > 0 {
            try fixture.write("feature \(index)\n", to: "feature-\(index).txt", in: dir)
            try await fixture.commitAll("Add feature \(index)", in: dir)
        }
        try await fixture.git(["switch", "-q", "main"], in: dir)
        for index in 0 ..< mainCommits {
            try fixture.write("main \(index)\n", to: "main-\(index).txt", in: dir)
            try await fixture.commitAll("Main work \(index)", in: dir)
        }
        return dir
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

    // MARK: - Preview

    func testPreviewCountsBothSidesAndListsIncomingNewestFirst() async throws {
        let dir = try await repoWithFeature(commits: 3, mainCommits: 1)
        let repo = try await fixture.open(dir)
        let preview = try await repo.mergePreview(local("feature"))
        XCTAssertEqual(preview.incomingCount, 3)
        XCTAssertEqual(preview.currentOnlyCount, 1)
        XCTAssertEqual(preview.incoming.map(\.subject), ["Add feature 3", "Add feature 2", "Add feature 1"])
        XCTAssertEqual(preview.currentBranch, "main")
        XCTAssertFalse(preview.canFastForward)
        XCTAssertFalse(preview.isUpToDate)
        XCTAssertEqual(preview.defaultMode, .fastForwardWhenPossible)
        XCTAssertTrue(preview.makesCommit(.fastForwardWhenPossible))
        // `merge.suppressDest` defaults to master, so Git says " into main".
        XCTAssertEqual(preview.defaultMessage, "Merge branch 'feature' into main")
    }

    func testPreviewLimitsIncomingAndFollowsMergeFF() async throws {
        let dir = try await repoWithFeature(commits: 4)
        try await fixture.git(["config", "merge.ff", "false"], in: dir)
        try await fixture.git(["config", "merge.suppressDest", "main"], in: dir)
        let repo = try await fixture.open(dir)
        let preview = try await repo.mergePreview(local("feature"), limit: 2)
        XCTAssertEqual(preview.incoming.count, 2)
        XCTAssertEqual(preview.incomingCount, 4)
        XCTAssertTrue(preview.canFastForward)
        XCTAssertEqual(preview.defaultMode, .mergeCommit)
        XCTAssertEqual(preview.defaultMessage, "Merge branch 'feature'")

        try await fixture.git(["config", "merge.ff", "only"], in: dir)
        let onlyFF = try await repo.mergePreview(local("feature"))
        XCTAssertEqual(onlyFF.defaultMode, .fastForwardOnly)
        XCTAssertFalse(onlyFF.makesCommit(.fastForwardWhenPossible))
    }

    func testFastForwardOnlyDefaultFallsBackWhenItCantWork() async throws {
        let dir = try await repoWithFeature(commits: 1, mainCommits: 1)
        try await fixture.git(["config", "merge.ff", "only"], in: dir)
        let repo = try await fixture.open(dir)
        let preview = try await repo.mergePreview(local("feature"))
        XCTAssertEqual(preview.configuredMode, .fastForwardOnly)
        XCTAssertEqual(preview.defaultMode, .fastForwardWhenPossible)
    }

    func testPreviewOfMergedBranchIsUpToDate() async throws {
        let dir = try await repoWithFeature(commits: 0, mainCommits: 2)
        let repo = try await fixture.open(dir)
        let preview = try await repo.mergePreview(local("feature"))
        XCTAssertTrue(preview.isUpToDate)
        XCTAssertEqual(preview.currentOnlyCount, 2)
        XCTAssertTrue(preview.incoming.isEmpty)
    }

    // MARK: - Merging

    func testFastForward() async throws {
        let dir = try await repoWithFeature(commits: 2)
        let repo = try await fixture.open(dir)
        let featureTip = try await fixture.git(["rev-parse", "feature"], in: dir)
        let result = try await repo.merge(local("feature"), mode: .fastForwardWhenPossible, message: "ignored")
        XCTAssertEqual(result.kind, .fastForwarded)
        XCTAssertEqual(result.head, featureTip)
        XCTAssertEqual(result.stash, .none)
        XCTAssertTrue(fixture.exists("feature-2.txt", in: dir))
    }

    func testMergeCommitUsesTheMessageAndNeverPushes() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        try await fixture.git(["switch", "-q", "-c", "feature"], in: clone)
        try fixture.write("x\n", to: "x.txt", in: clone)
        try await fixture.commitAll("Add x", in: clone)
        try await fixture.git(["switch", "-q", "main"], in: clone)
        let remoteBefore = try await fixture.git(["rev-parse", "main"], in: remote)

        let repo = try await fixture.open(clone)
        let result = try await repo.merge(local("feature"), mode: .mergeCommit, message: "Merge feature for release")
        XCTAssertEqual(result.kind, .merged)
        let subject = try await fixture.git(["log", "-1", "--format=%s"], in: clone)
        XCTAssertEqual(subject, "Merge feature for release")
        let parents = try await fixture.git(["log", "-1", "--format=%P"], in: clone)
        XCTAssertEqual(parents.split(separator: " ").count, 2)
        let remoteAfter = try await fixture.git(["rev-parse", "main"], in: remote)
        XCTAssertEqual(remoteAfter, remoteBefore, "merging never pushes")
        let status = try await repo.status()
        XCTAssertEqual(status.branch.ahead, 2, "the merge and the merged commit are there to push")
    }

    func testFastForwardWhenPossibleMakesACommitWhenBothMoved() async throws {
        let dir = try await repoWithFeature(commits: 1, mainCommits: 1)
        let repo = try await fixture.open(dir)
        let result = try await repo.merge(local("feature"), mode: .fastForwardWhenPossible, message: "Merge branch 'feature'")
        XCTAssertEqual(result.kind, .merged)
        let value1 = try await repo.status().operationInProgress
        XCTAssertNil(value1)
    }

    func testFastForwardOnlyIsRefusedWhenBothMoved() async throws {
        let dir = try await repoWithFeature(commits: 1, mainCommits: 1)
        let repo = try await fixture.open(dir)
        let before = try await fixture.git(["rev-parse", "HEAD"], in: dir)
        await assertGitError(.notFastForward) {
            try await repo.merge(local("feature"), mode: .fastForwardOnly, message: "")
        }
        let after = try await fixture.git(["rev-parse", "HEAD"], in: dir)
        XCTAssertEqual(after, before)
    }

    func testNothingToMerge() async throws {
        let dir = try await repoWithFeature(commits: 0, mainCommits: 1)
        let repo = try await fixture.open(dir)
        let result = try await repo.merge(local("feature"), mode: .mergeCommit, message: "Merge")
        XCTAssertEqual(result.kind, .upToDate)
    }

    func testRemoteBranch() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        let teammate = try await fixture.makeTeammate(of: remote)
        try await fixture.git(["switch", "-q", "-c", "feature/login"], in: teammate)
        try fixture.write("login\n", to: "login.txt", in: teammate)
        try await fixture.commitAll("Add login", in: teammate)
        try await fixture.git(["push", "-q", "origin", "feature/login"], in: teammate)

        let repo = try await fixture.open(clone)
        try await repo.fetch()
        let branches = try await repo.branches()
        let source = try MergeSource(XCTUnwrap(branches.first { $0.name == "origin/feature/login" }))
        XCTAssertEqual(source.ref, "refs/remotes/origin/feature/login")
        let preview = try await repo.mergePreview(source)
        XCTAssertEqual(preview.defaultMessage, "Merge remote-tracking branch 'origin/feature/login' into main")
        let result = try await repo.merge(source, mode: .fastForwardWhenPossible, message: preview.defaultMessage)
        XCTAssertEqual(result.kind, .fastForwarded)
        XCTAssertTrue(fixture.exists("login.txt", in: clone))
    }

    func testBranchNamedLikeAFileMergesTheBranch() async throws {
        let dir = try await repoWithFeature(commits: 1)
        // A file called "feature" must not be taken for the branch, nor the branch for a path.
        try fixture.write("not a branch\n", to: "feature", in: dir)
        try await fixture.commitAll("Add a file named feature", in: dir)
        let repo = try await fixture.open(dir)
        let result = try await repo.merge(local("feature"), mode: .fastForwardWhenPossible, message: "Merge branch 'feature'")
        XCTAssertEqual(result.kind, .merged)
    }

    // MARK: - Uncommitted changes

    func testDirtyTreeInTheWayIsRefusedAndKeepsTheChanges() async throws {
        let dir = try await conflictingRepo()
        try await fixture.git(["reset", "-q", "--hard", "HEAD~1"], in: dir)
        try fixture.write("my edit\n", to: "shared.txt", in: dir)
        let repo = try await fixture.open(dir)
        await assertGitError(.localChangesWouldBeOverwritten(paths: ["shared.txt"])) {
            try await repo.merge(local("feature"), mode: .fastForwardWhenPossible, message: "")
        }
        XCTAssertEqual(try fixture.read("shared.txt", in: dir), "my edit\n")
        let value2 = try await repo.status().operationInProgress
        XCTAssertNil(value2)
    }

    func testStashAndMergePutsTheChangesBack() async throws {
        let dir = try await repoWithFeature(commits: 1)
        // feature-1.txt is untracked here and the merge would create it: Git refuses.
        try fixture.write("README edit\n", to: "README.md", in: dir)
        try fixture.write("draft\n", to: "feature-1.txt", in: dir)
        let repo = try await fixture.open(dir)
        await assertGitError(.localChangesWouldBeOverwritten(paths: ["feature-1.txt"])) {
            try await repo.merge(local("feature"), mode: .fastForwardWhenPossible, message: "")
        }

        try fixture.write("README edit\n", to: "README.md", in: dir)
        try FileManager.default.removeItem(at: dir.appendingPathComponent("feature-1.txt"))
        let result = try await repo.merge(local("feature"), mode: .mergeCommit, message: "Merge", stashingChanges: true)
        XCTAssertEqual(result.kind, .merged)
        XCTAssertEqual(result.stash, .restored)
        XCTAssertEqual(try fixture.read("README.md", in: dir), "README edit\n")
        let value3 = try await repo.stashes().isEmpty
        XCTAssertTrue(value3)
    }

    func testStashAndMergeKeepsTheStashWhenPuttingBackConflicts() async throws {
        let dir = try await conflictingRepo()
        try await fixture.git(["reset", "-q", "--hard", "HEAD~1"], in: dir)
        try fixture.write("my edit\n", to: "shared.txt", in: dir)
        let repo = try await fixture.open(dir)
        let result = try await repo.merge(local("feature"), mode: .fastForwardWhenPossible, message: "", stashingChanges: true)
        XCTAssertEqual(result.kind, .fastForwarded)
        XCTAssertEqual(result.stash, .conflicted)
        let value4 = try await repo.stashes().count
        XCTAssertEqual(value4, 1)
    }

    func testStashAndMergeWithACleanTreeJustMerges() async throws {
        let dir = try await repoWithFeature(commits: 1)
        let repo = try await fixture.open(dir)
        let result = try await repo.merge(local("feature"), mode: .fastForwardWhenPossible, message: "", stashingChanges: true)
        XCTAssertEqual(result.stash, .none)
    }

    func testNameRevNames() {
        XCTAssertEqual(GitRepository.branchName(fromNameRev: "feature~0"), "feature")
        XCTAssertEqual(GitRepository.branchName(fromNameRev: "remotes/origin/x"), "origin/x")
        XCTAssertEqual(GitRepository.branchName(fromNameRev: "main~2"), "main~2")
    }
}
