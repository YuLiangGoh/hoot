import Foundation
@testable import HootGit
import HootTestSupport
import XCTest

final class GitRepositoryHistoryAndDiscardTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUpWithError() throws {
        fixture = try GitFixture()
    }

    override func tearDown() {
        fixture = nil
    }

    func testHistoryMarksUnpushedCommitsAndUpstream() async throws {
        let (_, clone) = try await fixture.makeRemoteAndClone()
        let pushedHead = try await fixture.git(["rev-parse", "HEAD"], in: clone)
        for name in ["Fix schema migration", "Add user date utils"] {
            try fixture.write(name, to: "\(name).txt", in: clone)
            try await fixture.commitAll(name, in: clone)
        }

        let history = try await fixture.open(clone).history()
        XCTAssertEqual(history.commits.map(\.subject), ["Add user date utils", "Fix schema migration", "Initial commit"])
        XCTAssertEqual(history.commits.map(\.isPushed), [false, false, true])
        XCTAssertEqual(history.upstream, "origin/main")
        XCTAssertEqual(history.upstreamCommit, pushedHead)
        XCTAssertEqual(history.commits[0].authorName, "Hoot Test")
    }

    func testHistoryWithoutRemoteTreatsEverythingAsUnpushed() async throws {
        let history = try await fixture.open(fixture.makeRepo()).history()
        XCTAssertEqual(history.commits.map(\.isPushed), [false])
        XCTAssertNil(history.upstream)
    }

    func testHistoryLimit() async throws {
        let dir = try await fixture.makeRepo()
        for index in 1 ... 25 {
            try fixture.write("\(index)", to: "f.txt", in: dir)
            try await fixture.commitAll("Commit \(index)", in: dir)
        }
        let history = try await fixture.open(dir).history(limit: 20)
        XCTAssertEqual(history.commits.count, 20)
        XCTAssertEqual(history.commits.first?.subject, "Commit 25")
    }

    func testHistoryReadsParentsInTopologicalOrder() async throws {
        let dir = try await fixture.makeRepo()
        let root = try await fixture.git(["rev-parse", "HEAD"], in: dir)
        try await fixture.git(["switch", "-c", "feature"], in: dir)
        try fixture.write("feature\n", to: "feature.txt", in: dir)
        try await fixture.commitAll("Feature work", in: dir)
        let feature = try await fixture.git(["rev-parse", "HEAD"], in: dir)
        try await fixture.git(["switch", "-"], in: dir)
        try fixture.write("main\n", to: "main.txt", in: dir)
        try await fixture.commitAll("Main work", in: dir)
        let main = try await fixture.git(["rev-parse", "HEAD"], in: dir)
        try await fixture.git(["merge", "--no-ff", "--no-edit", "feature"], in: dir)

        let commits = try await fixture.open(dir).history().commits
        XCTAssertEqual(commits.count, 4)
        XCTAssertEqual(commits[0].parents, [main, feature], "first parent first")
        XCTAssertTrue(commits[0].isMerge)
        XCTAssertEqual(commits.last?.hash, root)
        XCTAssertEqual(commits.last?.parents, [], "a root commit has no parents")
        XCTAssertFalse(commits[1].isMerge)
        // Topological: every commit comes before its parents.
        let index = Dictionary(uniqueKeysWithValues: commits.enumerated().map { ($1.hash, $0) })
        for (position, commit) in commits.enumerated() {
            for parent in commit.parents {
                XCTAssertGreaterThan(index[parent] ?? .max, position, "\(commit.subject) before its parent")
            }
        }
    }

    func testIncomingCommitsCarryParentsReachingTheSharedHistory() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        let base = try await fixture.git(["rev-parse", "HEAD"], in: clone)
        let teammate = try await fixture.makeTeammate(of: remote)
        try fixture.write("theirs\n", to: "theirs.txt", in: teammate)
        try await fixture.commitAll("Their change", in: teammate)
        try await fixture.git(["push"], in: teammate)
        try fixture.write("ours\n", to: "ours.txt", in: clone)
        try await fixture.commitAll("Our change", in: clone)
        try await fixture.git(["fetch"], in: clone)

        let repo = try await fixture.open(clone)
        let history = try await repo.history()
        let incoming = try await repo.incoming()
        // Both sides of the diverged branch point back at the commit they share.
        XCTAssertEqual(history.commits.first?.parents, [base])
        XCTAssertEqual(incoming.commits.map(\.subject), ["Their change"])
        XCTAssertEqual(incoming.commits.first?.parents, [base])
    }

    func testDiscardRestoresTrackedAndTrashesLocalOnlyFiles() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("keep\n", to: "modified.txt", in: dir)
        try fixture.write("keep\n", to: "deleted.txt", in: dir)
        try fixture.write("keep\n", to: "before.md", in: dir)
        try await fixture.commitAll("Setup", in: dir)

        try fixture.write("changed\n", to: "modified.txt", in: dir)
        try FileManager.default.removeItem(at: dir.appendingPathComponent("deleted.txt"))
        try await fixture.git(["mv", "before.md", "after.md"], in: dir)
        try fixture.write("new\n", to: "added.txt", in: dir)
        try await fixture.git(["add", "added.txt"], in: dir)
        try fixture.write("scratch\n", to: "untracked.txt", in: dir)

        let repo = try await fixture.open(dir)
        let trashed = TrashRecorder()
        try await repo.discard(repo.status().changes, moveToTrash: trashed.record)

        let statusAfterDiscard = try await repo.status()
        XCTAssertFalse(statusAfterDiscard.hasChanges, "\(statusAfterDiscard.changes)")
        XCTAssertEqual(try fixture.read("modified.txt", in: dir), "keep\n")
        XCTAssertEqual(try fixture.read("deleted.txt", in: dir), "keep\n")
        XCTAssertEqual(try fixture.read("before.md", in: dir), "keep\n")
        XCTAssertEqual(trashed.names.sorted(), ["added.txt", "after.md", "untracked.txt"])
    }
}

/// Stands in for the Finder Trash: deletes the file and records its name.
private final class TrashRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []

    var names: [String] {
        lock.withLock { recorded }
    }

    var record: @Sendable (URL) throws -> Void {
        { [self] url in
            try FileManager.default.removeItem(at: url)
            lock.withLock { recorded.append(url.lastPathComponent) }
        }
    }
}
