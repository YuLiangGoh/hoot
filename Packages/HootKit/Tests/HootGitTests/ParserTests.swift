import Foundation
@testable import HootGit
import XCTest

final class StatusParserTests: XCTestCase {
    private func data(_ fields: [String]) -> Data {
        Data(fields.joined(separator: "\0").appending("\0").utf8)
    }

    func testBranchHeaders() {
        let (branch, changes) = StatusParser.parse(data([
            "# branch.oid 1234567890abcdef",
            "# branch.head feat/login",
            "# branch.upstream origin/feat/login",
            "# branch.ab +2 -3",
        ]))
        XCTAssertEqual(branch, BranchStatus(
            head: "feat/login", commit: "1234567890abcdef", upstream: "origin/feat/login", ahead: 2, behind: 3
        ))
        XCTAssertTrue(changes.isEmpty)
    }

    func testInitialAndDetached() {
        let initial = StatusParser.parse(data(["# branch.oid (initial)", "# branch.head main"])).branch
        XCTAssertTrue(initial.isInitial)
        XCTAssertFalse(initial.isDetached)

        let detached = StatusParser.parse(data(["# branch.oid abc", "# branch.head (detached)"])).branch
        XCTAssertTrue(detached.isDetached)
        XCTAssertNil(detached.head)
    }

    func testEntryKinds() {
        let hash = "0000000000000000000000000000000000000000"
        let (_, changes) = StatusParser.parse(data([
            "1 .M N... 100644 100644 100644 \(hash) \(hash) src/routes/user.ts",
            "1 A. N... 000000 100644 100644 \(hash) \(hash) src/utils/date.ts",
            "1 D. N... 100644 000000 000000 \(hash) \(hash) old/legacy.js",
            "1 .D N... 100644 100644 000000 \(hash) \(hash) gone in worktree.txt",
            "2 R. N... 100644 100644 100644 \(hash) \(hash) R100 docs/new name.md",
            "docs/old name.md",
            "u UU N... 100644 100644 100644 100644 \(hash) \(hash) \(hash) conflict.txt",
            "? notes/todo with spaces.txt",
            "! ignored.log",
        ]))
        XCTAssertEqual(changes.map(\.kind), [.modified, .added, .deleted, .deleted, .renamed, .conflicted, .untracked])
        XCTAssertEqual(changes[3].path, "gone in worktree.txt")
        XCTAssertEqual(changes[4].path, "docs/new name.md")
        XCTAssertEqual(changes[4].originalPath, "docs/old name.md")
        XCTAssertEqual(changes[4].allPaths, ["docs/old name.md", "docs/new name.md"])
        XCTAssertEqual(changes[6].path, "notes/todo with spaces.txt")
    }
}

final class NumstatParserTests: XCTestCase {
    func testCountsBinaryAndRenames() {
        let raw = "12\t3\tsrc/a.ts\0-\t-\timage.png\0" + "0\t0\t\0old.md\0new.md\0" + "40\t0\tpath with spaces.txt\0"
        let entries = NumstatParser.parse(Data(raw.utf8))
        XCTAssertEqual(entries.map(\.path), ["src/a.ts", "image.png", "new.md", "path with spaces.txt"])
        XCTAssertEqual(entries[0].additions, 12)
        XCTAssertEqual(entries[0].deletions, 3)
        XCTAssertTrue(entries[1].isBinary)
        XCTAssertFalse(entries[2].isBinary)
    }
}

final class LogParserTests: XCTestCase {
    func testParsesRecords() {
        let raw = [
            ["abc123", "abc", "Add user date utils", "Amy", "amy@example.com", "2026-12-04T09:30:00+08:00", "p1 p2"],
            ["def456", "def", "Subject with \u{1F} oddities stays split", "Bot", "bot@example.com", "2026-12-03T01:00:00Z", ""],
        ].map { $0.joined(separator: "\u{1F}") }.joined(separator: "\u{1E}\n") + "\u{1E}\n"
        let commits = LogParser.parse(raw)
        XCTAssertEqual(commits.count, 1, "a record with the wrong field count is skipped, not mis-parsed")
        XCTAssertEqual(commits[0].subject, "Add user date utils")
        XCTAssertEqual(commits[0].date, ISO8601DateFormatter().date(from: "2026-12-04T01:30:00Z"))
        XCTAssertEqual(commits[0].parents, ["p1", "p2"])
    }

    func testParsesRootCommitWithoutParents() {
        let raw = ["abc123", "abc", "Initial commit", "Amy", "amy@example.com", "2026-12-04T09:30:00Z", ""]
            .joined(separator: "\u{1F}") + "\u{1E}\n"
        XCTAssertEqual(LogParser.parse(raw).first?.parents, [])
    }
}

final class GitErrorClassifierTests: XCTestCase {
    private func kind(_ output: String) -> GitError.Kind {
        GitErrorClassifier.classify(output: output)
    }

    func testAuthentication() {
        XCTAssertEqual(
            kind("fatal: could not read Username for 'https://github.com': terminal prompts disabled"),
            .authenticationFailed
        )
        XCTAssertEqual(
            kind("remote: HTTP Basic: Access denied\nfatal: Authentication failed for 'https://gitlab.com/x.git/'"),
            .authenticationFailed
        )
        XCTAssertEqual(
            kind("fatal: unable to access 'https://github.com/x/y.git/': The requested URL returned error: 403"),
            .authenticationFailed
        )
    }

    func testSSH() {
        XCTAssertEqual(
            kind("git@github.com: Permission denied (publickey).\nfatal: Could not read from remote repository."),
            .sshKeyRejected
        )
        XCTAssertEqual(
            kind("Host key verification failed.\nfatal: Could not read from remote repository."),
            .hostKeyVerificationFailed
        )
    }

    func testUntrustedCertificate() {
        // Missing intermediate certificate (or a private CA).
        XCTAssertEqual(
            kind(
                "fatal: unable to access 'https://git.example.com:333/a/b.git/': "
                    + "SSL certificate problem: unable to get local issuer certificate"
            ),
            .certificateUntrusted
        )
        XCTAssertEqual(
            kind("fatal: unable to access 'https://git.example.com/a.git/': SSL certificate problem: certificate has expired"),
            .certificateUntrusted
        )
        XCTAssertEqual(
            kind("fatal: unable to access 'https://git.example.com/a.git/': SSL certificate problem: self signed certificate"),
            .certificateUntrusted
        )
        // GnuTLS-built git (Linux) wording.
        XCTAssertEqual(
            kind(
                "fatal: unable to access 'https://git.example.com/a.git/': server certificate verification failed. "
                    + "CAfile: none CRLfile: none"
            ),
            .certificateUntrusted
        )
        XCTAssertEqual(
            kind(
                "fatal: unable to access 'https://1.2.3.4/a.git/': SSL: no alternative certificate subject name "
                    + "matches target host name '1.2.3.4'"
            ),
            .certificateUntrusted
        )
    }

    func testNetworkAndRemote() {
        XCTAssertEqual(
            kind("fatal: unable to access 'https://x.invalid/': Could not resolve host: x.invalid"),
            .networkUnavailable
        )
        XCTAssertEqual(kind("ssh: connect to host github.com port 22: Operation timed out"), .networkUnavailable)
        // The connection dropping part-way through a push.
        XCTAssertEqual(
            kind("send-pack: unexpected disconnect while reading sideband packet\nfatal: the remote end hung up unexpectedly"),
            .networkUnavailable
        )
        XCTAssertEqual(
            kind("error: RPC failed; curl 56 Recv failure: Connection reset by peer\nfatal: early EOF"),
            .networkUnavailable
        )
        XCTAssertEqual(
            kind("remote: Repository not found.\nfatal: repository 'https://github.com/a/b.git/' not found"),
            .remoteRepositoryNotFound
        )
    }

    func testPushAndPull() {
        XCTAssertEqual(kind(" ! [rejected]        main -> main (fetch first)\nerror: failed to push some refs"), .pushRejected)
        XCTAssertEqual(
            kind(
                "hint: You have divergent branches and need to specify how to reconcile them.\n"
                    + "fatal: Need to specify how to reconcile divergent branches."
            ),
            .divergentBranches
        )
        XCTAssertEqual(
            kind(
                "error: Your local changes to the following files would be overwritten by merge:\n"
                    + "\tsrc/a.ts\n\tb.txt\n"
                    + "Please commit your changes or stash them before you merge.\nAborting"
            ),
            .localChangesWouldBeOverwritten(paths: ["src/a.ts", "b.txt"])
        )
        XCTAssertEqual(
            kind(
                "CONFLICT (content): Merge conflict in a.txt\nAutomatic merge failed; fix conflicts and then commit the result."
            ),
            .mergeConflict(paths: [])
        )
        XCTAssertEqual(kind("fatal: The current branch topic has no upstream branch."), .noUpstream)
    }

    func testLocalProblems() {
        XCTAssertEqual(kind("fatal: Unable to create '/r/.git/index.lock': File exists."), .indexLocked)
        XCTAssertEqual(kind("fatal: not a git repository (or any of the parent directories): .git"), .notARepository)
        XCTAssertEqual(kind("error: open(\"a.txt\"): Permission denied"), .permissionDenied)
        XCTAssertEqual(kind("something nobody has seen before"), .unknown)
    }

    func testTechnicalDetails() {
        let error = GitError(kind: .pushRejected, command: ["push"], exitCode: 1, output: "rejected\n")
        XCTAssertEqual(error.technicalDetails, "$ git push\nexit code 1\nrejected")
    }
}
