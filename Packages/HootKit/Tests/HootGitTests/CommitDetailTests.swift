import Foundation
@testable import HootGit
import HootTestSupport
import XCTest

/// `commitDetail(_:)`, a file's diff in a commit, and `revert(_:)`, against real repositories (Phase 12).
final class CommitDetailTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUpWithError() throws {
        fixture = try GitFixture()
    }

    override func tearDown() {
        fixture = nil
    }

    private func head(_ dir: URL) async throws -> String {
        try await fixture.git(["rev-parse", "HEAD"], in: dir)
    }

    private func text(_ diff: FileDiff) -> [String] {
        guard case let .text(hunks) = diff.content else {
            XCTFail("expected text, got \(diff.content)")
            return []
        }
        return hunks.flatMap(\.lines).map { ($0.kind == .added ? "+" : $0.kind == .removed ? "-" : " ") + $0.text }
    }

    func testMessageAuthorAndFiles() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("one\ntwo\n", to: "a.txt", in: dir)
        try fixture.write("gone\n", to: "README.md", in: dir)
        try await fixture.commitAll("Base", in: dir)
        try fixture.write("one\n2\nthree\n", to: "a.txt", in: dir)
        try fixture.write("new\n", to: "src/b.txt", in: dir)
        try FileManager.default.removeItem(at: dir.appendingPathComponent("README.md"))
        try await fixture.git(["add", "-A"], in: dir)
        try await fixture.git(
            [
                "commit",
                "-q",
                "-m",
                "Load users\nfrom the cache",
                "-m",
                "Body line one.\nBody line two.",
                "-m",
                "Second paragraph.",
            ],
            in: dir
        )

        let repo = try await fixture.open(dir)
        let detail = try await repo.commitDetail(head(dir))
        XCTAssertEqual(detail.subject, "Load users from the cache", "the first paragraph, on one line as %s gives it")
        XCTAssertEqual(detail.body, "Body line one.\nBody line two.\n\nSecond paragraph.")
        XCTAssertEqual(detail.author.name, "Hoot Test")
        XCTAssertEqual(detail.author.email, "test@hoot.invalid")
        XCTAssertFalse(detail.committedBySomeoneElse)
        XCTAssertEqual(detail.parents.count, 1)
        XCTAssertEqual(detail.shortHash.count, 7)
        XCTAssertEqual(Set(detail.files.map(\.path)), ["README.md", "a.txt", "src/b.txt"])
        let byPath = Dictionary(uniqueKeysWithValues: detail.files.map { ($0.path, $0) })
        XCTAssertEqual(byPath["a.txt"]?.kind, .modified)
        XCTAssertEqual(byPath["a.txt"]?.additions, 2)
        XCTAssertEqual(byPath["a.txt"]?.deletions, 1)
        XCTAssertEqual(byPath["src/b.txt"]?.kind, .added)
        XCTAssertEqual(byPath["README.md"]?.kind, .deleted)

        let diff = try await repo.diff(of: XCTUnwrap(byPath["a.txt"]), in: detail)
        XCTAssertEqual(text(diff), [" one", "-two", "+2", "+three"])
    }

    func testCommitterDifferentFromAuthor() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("x\n", to: "x.txt", in: dir)
        try await fixture.git(["add", "-A"], in: dir)
        try await fixture.git(["commit", "-q", "-m", "Patch", "--author", "Ada Lovelace <ada@example.com>"], in: dir)
        let detail = try await fixture.open(dir).commitDetail(head(dir))
        XCTAssertEqual(detail.author.name, "Ada Lovelace")
        XCTAssertEqual(detail.committer.name, "Hoot Test")
        XCTAssertTrue(detail.committedBySomeoneElse)
    }

    func testRootCommitDiffsAgainstTheEmptyTree() async throws {
        let dir = try await fixture.makeRepo()
        let repo = try await fixture.open(dir)
        let detail = try await repo.commitDetail(head(dir))
        XCTAssertTrue(detail.isRoot)
        XCTAssertEqual(detail.files, [CommitFile(path: "README.md", kind: .added, additions: 1, deletions: 0)])
        let diff = try await repo.diff(of: detail.files[0], in: detail)
        XCTAssertEqual(text(diff), ["+# repo"])
    }

    func testMergeShowsFilesAgainstItsFirstParent() async throws {
        let dir = try await fixture.makeRepo()
        try await fixture.git(["switch", "-q", "-c", "feature/x"], in: dir)
        try fixture.write("feature\n", to: "feature.txt", in: dir)
        try await fixture.commitAll("Feature", in: dir)
        try await fixture.git(["switch", "-q", "main"], in: dir)
        try fixture.write("main\n", to: "main.txt", in: dir)
        try await fixture.commitAll("Main", in: dir)
        try await fixture.git(["merge", "-q", "--no-ff", "--no-edit", "feature/x"], in: dir)

        let detail = try await fixture.open(dir).commitDetail(head(dir))
        XCTAssertTrue(detail.isMerge)
        XCTAssertEqual(detail.subject, "Merge branch 'feature/x'")
        XCTAssertEqual(detail.mergeDescription, "Merge of feature/x")
        XCTAssertEqual(detail.files.map(\.path), ["feature.txt"], "what the merge brought into main")
    }

    func testRenameAndBinary() async throws {
        let dir = try await fixture.makeRepo()
        let body = (1 ... 30).map { "line \($0)\n" }.joined()
        try fixture.write(body, to: "old name.txt", in: dir)
        try Data([0, 1, 2, 3]).write(to: dir.appendingPathComponent("image.bin"))
        try await fixture.commitAll("Base", in: dir)
        try await fixture.git(["mv", "old name.txt", "new name.txt"], in: dir)
        try fixture.write(body + "line 31\n", to: "new name.txt", in: dir)
        try Data([0, 1, 2, 3, 4, 5]).write(to: dir.appendingPathComponent("image.bin"))
        try await fixture.commitAll("Rename", in: dir)

        let repo = try await fixture.open(dir)
        let detail = try await repo.commitDetail(head(dir))
        let renamed = try XCTUnwrap(detail.files.first { $0.kind == .renamed })
        XCTAssertEqual(renamed.path, "new name.txt")
        XCTAssertEqual(renamed.oldPath, "old name.txt")
        XCTAssertEqual(renamed.additions, 1)
        let renameDiff = try await repo.diff(of: renamed, in: detail)
        XCTAssertEqual(renameDiff.oldPath, "old name.txt")
        XCTAssertEqual(text(renameDiff).filter { $0.hasPrefix("+") }, ["+line 31"])

        let binary = try XCTUnwrap(detail.files.first { $0.path == "image.bin" })
        XCTAssertTrue(binary.isBinary)
        let binaryDiff = try await repo.diff(of: binary, in: detail)
        XCTAssertEqual(binaryDiff.content, .binary(oldSize: 4, newSize: 6))
    }

    func testLongMessageAndOddPaths() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("x\n", to: "café “quoted”.txt", in: dir)
        try await fixture.git(["add", "-A"], in: dir)
        let body = (1 ... 200).map { "Line \($0) of a long explanation." }.joined(separator: "\n")
        try await fixture.git(["commit", "-q", "-m", "Long", "-m", body], in: dir)
        let detail = try await fixture.open(dir).commitDetail(head(dir))
        XCTAssertEqual(detail.body, body)
        XCTAssertEqual(detail.files.map(\.path), ["café “quoted”.txt"], "unquoted, whatever core.quotePath says")
    }

    // MARK: - Revert

    func testRevertMakesANewCommit() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("bad\n", to: "bad.txt", in: dir)
        try await fixture.commitAll("Add a bad file", in: dir)
        let bad = try await head(dir)
        let repo = try await fixture.open(dir)
        let new = try await repo.revert(bad)
        XCTAssertNotEqual(new, bad)
        XCTAssertFalse(fixture.exists("bad.txt", in: dir))
        let subject = try await fixture.git(["log", "-1", "--format=%s"], in: dir)
        XCTAssertEqual(subject, "Revert \"Add a bad file\"")
        let status = try await repo.status()
        XCTAssertTrue(status.changes.isEmpty)
        XCTAssertNil(status.operationInProgress)
    }

    func testRevertThatConflictsLeavesARevertInProgress() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("one\n", to: "a.txt", in: dir)
        try await fixture.commitAll("One", in: dir)
        try fixture.write("two\n", to: "a.txt", in: dir)
        try await fixture.commitAll("Two", in: dir)
        let two = try await head(dir)
        try fixture.write("three\n", to: "a.txt", in: dir)
        try await fixture.commitAll("Three", in: dir)

        let repo = try await fixture.open(dir)
        await assertGitError(.mergeConflict(paths: ["a.txt"])) { try await repo.revert(two) }
        let status = try await repo.status()
        XCTAssertEqual(status.operationInProgress, .revert)
        XCTAssertEqual(status.changes.map(\.kind), [.conflicted])
        // A second revert is refused until this one is finished.
        await assertGitError(.operationInProgress(.revert)) { try await repo.revert(two) }
    }

    func testRevertRefusedForAMergeCommit() async throws {
        let dir = try await fixture.makeRepo()
        try await fixture.git(["switch", "-q", "-c", "side"], in: dir)
        try fixture.write("side\n", to: "side.txt", in: dir)
        try await fixture.commitAll("Side", in: dir)
        try await fixture.git(["switch", "-q", "main"], in: dir)
        try await fixture.git(["merge", "-q", "--no-ff", "--no-edit", "side"], in: dir)
        let merge = try await head(dir)
        await assertGitError(.cannotRevertMerge) { try await self.fixture.open(dir).revert(merge) }
        let after = try await head(dir)
        XCTAssertEqual(after, merge, "nothing was committed")
    }

    func testRevertRefusedOverLocalChangesToTheSameFile() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("one\n", to: "a.txt", in: dir)
        try await fixture.commitAll("One", in: dir)
        let one = try await head(dir)
        try fixture.write("edited\n", to: "a.txt", in: dir)
        let repo = try await fixture.open(dir)
        do {
            try await repo.revert(one)
            XCTFail("expected the revert to be refused")
        } catch let error as GitError {
            guard case .localChangesWouldBeOverwritten = error.kind else {
                return XCTFail("expected localChangesWouldBeOverwritten, got \(error.kind): \(error.output)")
            }
        }
        XCTAssertEqual(try fixture.read("a.txt", in: dir), "edited\n", "the local change is untouched")
    }

    // MARK: - Web remote

    func testWebRemoteFromTheUpstream() async throws {
        let dir = try await fixture.makeRepo()
        let repo = try await fixture.open(dir)
        let none = await repo.webRemote()
        XCTAssertNil(none, "no remote")
        try await fixture.git(["remote", "add", "origin", "git@github.com:owner/repo.git"], in: dir)
        let origin = await repo.webRemote()
        XCTAssertEqual(origin?.repository.absoluteString, "https://github.com/owner/repo")

        // The branch's upstream remote wins over origin.
        try await fixture.git(["remote", "add", "work", "https://gitlab.example.com/group/sub/repo.git"], in: dir)
        try await fixture.git(["config", "branch.main.remote", "work"], in: dir)
        let upstream = await repo.webRemote()
        XCTAssertEqual(upstream?.host, .gitlab)
        XCTAssertEqual(
            upstream?.commit("abc").absoluteString,
            "https://gitlab.example.com/group/sub/repo/-/commit/abc"
        )
    }

    func testWebRemoteSeesThroughAnInsteadOfRewrite() async throws {
        let dir = try await fixture.makeRepo()
        try await fixture.git(["remote", "add", "origin", "https://github.com/owner/repo.git"], in: dir)
        try await fixture.git(["config", "url./tmp/local.git.insteadOf", "https://github.com/owner/repo.git"], in: dir)
        let remote = try await fixture.open(dir).webRemote()
        XCTAssertEqual(remote?.repository.absoluteString, "https://github.com/owner/repo")
    }
}
