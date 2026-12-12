import Foundation
@testable import HootGit
import HootTestSupport
import XCTest

final class GraphLogTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUpWithError() throws {
        fixture = try GitFixture()
    }

    override func tearDown() {
        fixture = nil
    }

    private func headHash(in dir: URL) async throws -> String {
        try await fixture.git(["rev-parse", "HEAD"], in: dir).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func commitAs(
        author: (name: String, email: String),
        message: String,
        file: String,
        content: String,
        in dir: URL
    ) async throws -> String {
        try fixture.write(content, to: file, in: dir)
        try await fixture.git(["add", "-A"], in: dir)
        let res = try await fixture.runner.run(
            ["-c", "user.name=\(author.name)", "-c", "user.email=\(author.email)", "commit", "-q", "-m", message],
            in: dir,
            readOnly: false,
            timeout: .seconds(15)
        )
        XCTAssertTrue(res.succeeded, res.stderr)
        return try await headHash(in: dir)
    }

    // MARK: - refs()

    func testRefsIncludesLocalRemoteAndPeeledAnnotatedTags() async throws {
        let (_, clone) = try await fixture.makeRemoteAndClone()
        let mainHash = try await headHash(in: clone)

        // Lightweight tag on main
        try await fixture.git(["tag", "v0.1.0"], in: clone)
        // Annotated tag on main (its objectname is the tag object, *objectname is the commit)
        let tagRes = try await fixture.runner.run(
            ["-c", "user.name=Hoot", "-c", "user.email=t@h.invalid", "tag", "-a", "v0.2.0", "-m", "Release 0.2"],
            in: clone,
            readOnly: false
        )
        XCTAssertTrue(tagRes.succeeded, tagRes.stderr)

        // Feature branch
        try await fixture.git(["switch", "-q", "-c", "feat/graph"], in: clone)
        let featHash = try await commitAs(
            author: ("Alice", "a@example.com"), message: "Feature work",
            file: "feat.txt", content: "hi\n", in: clone
        )

        let repo = try await fixture.open(clone)
        let graphRefs = try await repo.refs()

        XCTAssertEqual(graphRefs.headCommit, featHash)
        XCTAssertEqual(graphRefs.headBranch, "refs/heads/feat/graph")

        let byName = Dictionary(uniqueKeysWithValues: graphRefs.refs.map { ($0.fullName, $0) })
        XCTAssertEqual(byName["refs/heads/feat/graph"]?.isHead, true)
        XCTAssertEqual(byName["refs/heads/feat/graph"]?.commitHash, featHash)
        XCTAssertEqual(byName["refs/heads/main"]?.isHead, false)
        XCTAssertEqual(byName["refs/heads/main"]?.commitHash, mainHash)
        XCTAssertEqual(byName["refs/remotes/origin/main"]?.kind, .remoteBranch(remote: "origin", shortName: "main"))
        XCTAssertEqual(byName["refs/remotes/origin/main"]?.commitHash, mainHash)
        XCTAssertNil(byName["refs/remotes/origin/HEAD"], "Symbolic remote HEAD must be omitted")

        // Both lightweight and annotated tags must point to the commit hash, not the tag object.
        XCTAssertEqual(byName["refs/tags/v0.1.0"]?.kind, .tag)
        XCTAssertEqual(byName["refs/tags/v0.1.0"]?.commitHash, mainHash)
        XCTAssertEqual(byName["refs/tags/v0.2.0"]?.kind, .tag)
        XCTAssertEqual(byName["refs/tags/v0.2.0"]?.commitHash, mainHash)
    }

    func testRefsDetachedHeadAndEmptyRepo() async throws {
        // Empty (unborn) repo
        let emptyDir = try await fixture.makeRepo("empty", initialCommit: false)
        let emptyRepo = try await fixture.open(emptyDir)
        let emptyRefs = try await emptyRepo.refs()
        XCTAssertTrue(emptyRefs.refs.isEmpty)
        XCTAssertNil(emptyRefs.headCommit)
        XCTAssertNil(emptyRefs.headBranch)

        // Detached HEAD
        let repoDir = try await fixture.makeRepo("detached")
        _ = try await commitAs(author: ("Alice", "a@e.com"), message: "Second", file: "f.txt", content: "2", in: repoDir)
        let head = try await headHash(in: repoDir)
        try await fixture.git(["checkout", "--detach", "-q", head], in: repoDir)
        let repo = try await fixture.open(repoDir)
        let detachedRefs = try await repo.refs()
        XCTAssertEqual(detachedRefs.headCommit, head)
        XCTAssertNil(detachedRefs.headBranch)
        XCTAssertTrue(detachedRefs.refs.allSatisfy { !$0.isHead })
    }

    // MARK: - graphLog()

    func testGraphLogStreamsAllRefsInTopoOrderAndPagesIdentically() async throws {
        let dir = try await fixture.makeRepo("graph-all")
        try await fixture.git(["switch", "-q", "-c", "side"], in: dir)
        _ = try await commitAs(author: ("Bob", "b@e.com"), message: "Side 1", file: "s1.txt", content: "1", in: dir)
        _ = try await commitAs(author: ("Bob", "b@e.com"), message: "Side 2", file: "s2.txt", content: "2", in: dir)

        try await fixture.git(["switch", "-q", "main"], in: dir)
        _ = try await commitAs(author: ("Alice", "a@e.com"), message: "Main 1", file: "m1.txt", content: "1", in: dir)
        let mergeRes = try await fixture.runner.run(
            ["-c", "user.name=Alice", "-c", "user.email=a@e.com", "merge", "--no-ff", "-q", "-m", "Merge side", "side"],
            in: dir,
            readOnly: false
        )
        XCTAssertTrue(mergeRes.succeeded, mergeRes.stderr)

        // Add an unmerged branch too
        try await fixture.git(["switch", "-q", "-c", "unmerged"], in: dir)
        _ = try await commitAs(author: ("Carol", "c@e.com"), message: "Unmerged tip", file: "u.txt", content: "u", in: dir)

        let repo = try await fixture.open(dir)

        // Read all in one page
        let fullStream = try repo.graphLog(refs: nil)
        let allAtOnce = try await fullStream.nextPage(limit: 100)
        let eof = try await fullStream.nextPage(limit: 100)
        XCTAssertTrue(eof.isEmpty)
        XCTAssertEqual(allAtOnce.count, 6)
        XCTAssertTrue(allAtOnce.contains { $0.subject == "Merge side" && $0.parents.count == 2 })
        XCTAssertTrue(allAtOnce.contains { $0.subject == "Unmerged tip" })

        // Read 2 commits at a time and verify exact equality
        let pagedStream = try repo.graphLog(refs: nil)
        var paged: [Commit] = []
        while true {
            let batch = try await pagedStream.nextPage(limit: 2)
            if batch.isEmpty {
                break
            }
            XCTAssertLessThanOrEqual(batch.count, 2)
            paged.append(contentsOf: batch)
        }
        XCTAssertEqual(paged, allAtOnce)

        // Filter to main only (excludes Unmerged tip)
        let mainStream = try repo.graphLog(refs: ["refs/heads/main"])
        let mainCommits = try await mainStream.nextPage(limit: 100)
        XCTAssertEqual(mainCommits.count, 5)
        XCTAssertFalse(mainCommits.contains { $0.subject == "Unmerged tip" })

        // Empty refs filter returns empty stream immediately
        let emptyStream = try repo.graphLog(refs: [])
        let emptyCommits = try await emptyStream.nextPage(limit: 10)
        XCTAssertTrue(emptyCommits.isEmpty)
    }

    func testGraphLogCancelStopsStream() async throws {
        let dir = try await fixture.makeRepo("cancel")
        for index in 1 ... 15 {
            _ = try await commitAs(
                author: ("Alice", "a@e.com"), message: "Commit \(index)",
                file: "c\(index).txt", content: "\(index)", in: dir
            )
        }
        let repo = try await fixture.open(dir)

        let stream = try repo.graphLog(refs: nil)
        let first = try await stream.nextPage(limit: 3)
        XCTAssertEqual(first.count, 3)

        stream.cancel()
        do {
            _ = try await stream.nextPage(limit: 3)
            XCTFail("Expected CancellationError after cancel()")
        } catch is CancellationError {
            // Expected
        }
    }

    /// `Process.waitUntilExit()` can miss an exit and wait forever, so the end of a stream mustn't use it.
    func testManyStreamsReachTheirEnd() async throws {
        let dir = try await fixture.makeRepo("many")
        let repo = try await fixture.open(dir)
        let start = ContinuousClock.now
        try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0 ..< 8 {
                group.addTask {
                    var total = 0
                    for _ in 0 ..< 50 {
                        total += try await repo.graphLog().nextPage(limit: 10).count
                    }
                    return total
                }
            }
            for try await total in group {
                XCTAssertEqual(total, 50)
            }
        }
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(60))
    }

    func testGraphLogOnEmptyRepoReturnsEmpty() async throws {
        let dir = try await fixture.makeRepo("empty-log", initialCommit: false)
        let repo = try await fixture.open(dir)
        let stream = try repo.graphLog(refs: nil)
        let commits = try await stream.nextPage(limit: 50)
        XCTAssertTrue(commits.isEmpty)
    }

    // MARK: - searchCommits()

    func testSearchCommitsByMessageAuthorHashAndLimit() async throws {
        let dir = try await fixture.makeRepo("search")
        let specialHash = try await commitAs(
            author: ("Alice Lin", "alice@example.com"),
            message: "fix(parser): handle [v1]+ edge case",
            file: "p.txt", content: "1", in: dir
        )
        let bobHash = try await commitAs(
            author: ("Bob Vance", "bob@example.com"),
            message: "docs: update readme",
            file: "r.txt", content: "2", in: dir
        )

        // Branch-only commit to test ref filtering
        try await fixture.git(["switch", "-q", "-c", "other"], in: dir)
        let otherHash = try await commitAs(
            author: ("Alice Lin", "alice@example.com"),
            message: "feat: other branch exclusive",
            file: "o.txt", content: "3", in: dir
        )

        let repo = try await fixture.open(dir)

        // Message search (case-insensitive + fixed-strings with regex metacharacters)
        let byMsg = try await repo.searchCommits("[V1]+")
        XCTAssertEqual(byMsg.map(\.hash), [specialHash])

        // Author search
        let byAuthor = try await repo.searchCommits("vance")
        XCTAssertEqual(byAuthor.map(\.hash), [bobHash])

        // Hash prefix search
        let prefix = String(specialHash.prefix(7))
        let byHash = try await repo.searchCommits(prefix)
        XCTAssertEqual(byHash.map(\.hash), [specialHash])

        // Respects ref filter
        let onMain = try await repo.searchCommits("Alice", refs: ["refs/heads/main"])
        XCTAssertEqual(onMain.map(\.hash), [specialHash])
        XCTAssertFalse(onMain.map(\.hash).contains(otherHash))

        // Hash prefix also respects ref filter
        let otherPrefixOnMain = try await repo.searchCommits(String(otherHash.prefix(7)), refs: ["refs/heads/main"])
        XCTAssertTrue(otherPrefixOnMain.isEmpty)

        // Respects limit cap
        let capped = try await repo.searchCommits("Alice", limit: 1)
        XCTAssertEqual(capped.count, 1)

        // Empty/whitespace query returns []
        let empty = try await repo.searchCommits("   ")
        XCTAssertTrue(empty.isEmpty)
    }
}
