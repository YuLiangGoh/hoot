import Foundation
@testable import HootGit
import HootTestSupport
import XCTest

/// `diff(for:)` against real repositories: one test per case the side panel shows.
final class GitRepositoryDiffTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUpWithError() throws {
        fixture = try GitFixture()
    }

    override func tearDown() {
        fixture = nil
    }

    /// The diff of the only change (or the one at `path`) in `dir`, through status as the app does.
    private func diff(_ dir: URL, path: String? = nil) async throws -> (FileChange, FileDiff) {
        let repo = try await fixture.open(dir)
        let changes = try await repo.status().changes
        let change = try XCTUnwrap(path.map { path in changes.first { $0.path == path } } ?? changes.first, "\(changes)")
        return try await (change, repo.diff(for: change))
    }

    private func hunks(_ diff: FileDiff) -> [DiffHunk] {
        guard case let .text(hunks) = diff.content else {
            XCTFail("expected text, got \(diff.content)")
            return []
        }
        return hunks
    }

    private func lines(_ diff: FileDiff) -> [DiffLine] {
        hunks(diff).flatMap(\.lines)
    }

    private func numbered(_ range: ClosedRange<Int>) -> String {
        range.map { "line \($0)\n" }.joined()
    }

    func testModifiedFile() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write(numbered(1 ... 20), to: "a.txt", in: dir)
        try await fixture.commitAll("Lines", in: dir)
        try fixture.write(numbered(1 ... 20).replacingOccurrences(of: "line 10\n", with: "line ten\n"), to: "a.txt", in: dir)

        let (_, diff) = try await diff(dir)
        XCTAssertEqual(diff.path, "a.txt")
        let hunk = try XCTUnwrap(hunks(diff).first)
        XCTAssertEqual(hunk.range, "@@ -7,7 +7,7 @@", "3 lines of context")
        XCTAssertEqual(hunk.lines.filter { $0.kind != .context }, [
            DiffLine(kind: .removed, text: "line 10", oldNumber: 10),
            DiffLine(kind: .added, text: "line ten", newNumber: 10),
        ])
    }

    /// Staged and unstaged edits both show: the commit takes the whole file.
    func testPartlyStagedShowsEverything() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write(numbered(1 ... 20), to: "a.txt", in: dir)
        try await fixture.commitAll("Lines", in: dir)
        try fixture.write(numbered(1 ... 20).replacingOccurrences(of: "line 2\n", with: "staged\n"), to: "a.txt", in: dir)
        try await fixture.git(["add", "a.txt"], in: dir)
        try fixture.write(
            numbered(1 ... 20).replacingOccurrences(of: "line 2\n", with: "staged\n")
                .replacingOccurrences(of: "line 19\n", with: "unstaged\n"),
            to: "a.txt", in: dir
        )

        let (change, diff) = try await diff(dir)
        XCTAssertTrue(change.isPartlyStaged)
        XCTAssertEqual(lines(diff).filter { $0.kind == .added }.map(\.text), ["staged", "unstaged"])
    }

    func testUntrackedFile() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("one\ntwo\n", to: "src/new.ts", in: dir)
        let (change, diff) = try await diff(dir)
        XCTAssertEqual(change.kind, .untracked)
        XCTAssertTrue(diff.isNew)
        XCTAssertEqual(diff.path, "src/new.ts")
        XCTAssertEqual(lines(diff), [
            DiffLine(kind: .added, text: "one", newNumber: 1),
            DiffLine(kind: .added, text: "two", newNumber: 2),
        ])
    }

    func testEmptyUntrackedFile() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("", to: "empty.txt", in: dir)
        let (_, diff) = try await diff(dir)
        XCTAssertTrue(diff.isNew)
        XCTAssertEqual(diff.content, .text([]))
    }

    func testStagedNewFile() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("hello\n", to: "added.txt", in: dir)
        try await fixture.git(["add", "added.txt"], in: dir)
        let (change, diff) = try await diff(dir)
        XCTAssertEqual(change.kind, .added)
        XCTAssertTrue(diff.isNew)
        XCTAssertEqual(lines(diff).map(\.text), ["hello"])
    }

    func testDeletedFile() async throws {
        let dir = try await fixture.makeRepo()
        try FileManager.default.removeItem(at: dir.appendingPathComponent("README.md"))
        let (change, diff) = try await diff(dir)
        XCTAssertEqual(change.kind, .deleted)
        XCTAssertTrue(diff.isDeleted)
        XCTAssertEqual(lines(diff), [DiffLine(kind: .removed, text: "# repo", oldNumber: 1)])
    }

    func testRenameWithAnEdit() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write(numbered(1 ... 20), to: "old name.txt", in: dir)
        try await fixture.commitAll("Lines", in: dir)
        try await fixture.git(["mv", "old name.txt", "new name.txt"], in: dir)
        try fixture.write(numbered(1 ... 20) + "line 21\n", to: "new name.txt", in: dir)

        let (change, diff) = try await diff(dir)
        XCTAssertEqual(change.kind, .renamed)
        XCTAssertEqual(diff.path, "new name.txt")
        XCTAssertEqual(diff.oldPath, "old name.txt")
        XCTAssertEqual(lines(diff).filter { $0.kind != .context }, [DiffLine(kind: .added, text: "line 21", newNumber: 21)])
    }

    func testModeChangeOnly() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("echo hi\n", to: "run.sh", in: dir)
        try await fixture.commitAll("Script", in: dir)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.appendingPathComponent("run.sh").path)
        let (_, diff) = try await diff(dir)
        XCTAssertTrue(diff.modeChanged)
        XCTAssertEqual(diff.oldMode, "100644")
        XCTAssertEqual(diff.newMode, "100755")
        XCTAssertEqual(diff.content, .text([]))
    }

    func testBinaryFileGivesSizes() async throws {
        let dir = try await fixture.makeRepo()
        let file = dir.appendingPathComponent("logo.png")
        try Data([0x89, 0x50, 0x4E, 0x47, 0, 1, 2, 3]).write(to: file)
        try await fixture.commitAll("Logo", in: dir)
        try Data([0x89, 0x50, 0x4E, 0x47, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9]).write(to: file)
        let (_, modified) = try await diff(dir)
        XCTAssertEqual(modified.content, .binary(oldSize: 8, newSize: 14))

        try Data([0, 1, 2]).write(to: dir.appendingPathComponent("new.bin"))
        let (_, added) = try await diff(dir, path: "new.bin")
        XCTAssertEqual(added.content, .binary(oldSize: nil, newSize: 3))
    }

    func testNoNewlineAtEndOfFile() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("a\nb", to: "a.txt", in: dir)
        try await fixture.commitAll("No newline", in: dir)
        try fixture.write("a\nb\n", to: "a.txt", in: dir)
        let (_, diff) = try await diff(dir)
        let changed = lines(diff).filter { $0.kind != .context }
        XCTAssertEqual(changed.map(\.text), ["b", "b"])
        XCTAssertEqual(changed.map(\.noNewlineAtEnd), [true, false], "only the old side lacked the newline")
    }

    func testCRLFLineEndings() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("a\nb\n", to: "a.txt", in: dir)
        try await fixture.commitAll("LF", in: dir)
        try fixture.write("a\r\nb\n", to: "a.txt", in: dir)
        let (_, diff) = try await diff(dir)
        let changed = lines(diff).filter { $0.kind != .context }
        XCTAssertEqual(changed.map(\.text), ["a", "a"], "the text is the same")
        XCTAssertEqual(changed.map(\.endsWithCR), [false, true], "only the line ending changed")
    }

    func testInvalidUTF8() async throws {
        let dir = try await fixture.makeRepo()
        try Data("caf".utf8 + [0xE9] + Data("\n".utf8)).write(to: dir.appendingPathComponent("latin1.txt"))
        let (_, diff) = try await diff(dir)
        XCTAssertEqual(lines(diff).first?.text, "caf\u{FFFD}")
    }

    func testUnusualPath() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("x\n", to: "dir with space/café \"menu\".txt", in: dir)
        try await fixture.commitAll("Odd name", in: dir)
        try fixture.write("y\n", to: "dir with space/café \"menu\".txt", in: dir)
        let (_, diff) = try await diff(dir)
        XCTAssertEqual(diff.path, "dir with space/café \"menu\".txt")
        XCTAssertEqual(lines(diff).map(\.text), ["x", "y"])
    }

    func testPathThatLooksLikeAPattern() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("a\n", to: "*.txt", in: dir)
        try fixture.write("b\n", to: "other.txt", in: dir)
        try await fixture.commitAll("Star", in: dir)
        try fixture.write("A\n", to: "*.txt", in: dir)
        try fixture.write("B\n", to: "other.txt", in: dir)
        let (_, diff) = try await diff(dir, path: "*.txt")
        XCTAssertEqual(lines(diff).map(\.text), ["a", "A"], "only the file named *.txt")
    }

    func testSubmoduleCommitChange() async throws {
        let library = try await fixture.makeRepo("library")
        let app = try await fixture.makeRepo("app")
        try await fixture.git(
            ["-c", "protocol.file.allow=always", "submodule", "add", "-q", library.path, "vendor/library"],
            in: app
        )
        try await fixture.commitAll("Add library", in: app)
        let submodule = app.appendingPathComponent("vendor/library")
        let old = try await fixture.git(["rev-parse", "HEAD"], in: submodule)
        try fixture.write("edited\n", to: "README.md", in: submodule)
        try await fixture.commitAll("Edit inside", in: submodule)
        let new = try await fixture.git(["rev-parse", "HEAD"], in: submodule)

        let (_, diff) = try await diff(app)
        XCTAssertEqual(diff.content, .submodule(oldCommit: old, newCommit: new, isDirty: false))
    }

    /// Phase 22: a file both sides changed compares ours with theirs (before Phase 22 it wasn't diffed).
    func testConflictedFileComparesOursWithTheirs() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("base\n", to: "shared.txt", in: dir)
        try await fixture.commitAll("Base", in: dir)
        try await fixture.git(["switch", "-q", "-c", "theirs"], in: dir)
        try fixture.write("theirs\n", to: "shared.txt", in: dir)
        try await fixture.commitAll("Theirs", in: dir)
        try await fixture.git(["switch", "-q", "main"], in: dir)
        try fixture.write("ours\n", to: "shared.txt", in: dir)
        try await fixture.commitAll("Ours", in: dir)
        _ = try await fixture.runner.run(["merge", "theirs"], in: dir, readOnly: false)

        let (change, diff) = try await diff(dir)
        XCTAssertEqual(change.kind, .conflicted)
        XCTAssertEqual(diff.conflictSides, ConflictSides(ours: "main", theirs: "theirs"))
        XCTAssertEqual(diff.content, .text([DiffHunk(oldStart: 1, oldCount: 1, newStart: 1, newCount: 1, lines: [
            DiffLine(kind: .removed, text: "ours", oldNumber: 1),
            DiffLine(kind: .added, text: "theirs", newNumber: 1),
        ])]))
    }

    func testBeforeTheFirstCommit() async throws {
        let dir = try await fixture.makeRepo(initialCommit: false)
        try fixture.write("first\n", to: "a.txt", in: dir)
        try await fixture.git(["add", "a.txt"], in: dir)
        let (_, diff) = try await diff(dir)
        XCTAssertTrue(diff.isNew)
        XCTAssertEqual(lines(diff).map(\.text), ["first"])
    }

    /// The user's diff settings don't change what Hoot reads.
    func testUserDiffSettingsAreIgnored() async throws {
        let dir = try await fixture.makeRepo()
        for setting in [
            ["color.diff", "always"], ["color.ui", "always"], ["diff.noprefix", "true"], ["diff.mnemonicPrefix", "true"],
            ["diff.external", "false"], ["diff.renames", "false"], ["diff.context", "0"], ["diff.submodule", "log"],
        ] {
            try await fixture.git(["config"] + setting, in: dir)
        }
        try fixture.write("# repo\nmore\n", to: "README.md", in: dir)
        let (_, diff) = try await diff(dir)
        XCTAssertEqual(lines(diff), [
            DiffLine(kind: .context, text: "# repo", oldNumber: 1, newNumber: 1),
            DiffLine(kind: .added, text: "more", newNumber: 2),
        ])
    }
}

/// The limits and the time budget.
extension GitRepositoryDiffTests {
    /// A 10,000-line change isn't diffed at all: status already counted it.
    func testLargeDiffIsNotShown() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write(numbered(1 ... 10000), to: "big.txt", in: dir)
        let start = ContinuousClock.now
        let (_, untracked) = try await diff(dir)
        XCTAssertEqual(untracked.content, .tooLarge)

        try await fixture.commitAll("Big", in: dir)
        try fixture.write(numbered(1 ... 10000).replacingOccurrences(of: "line", with: "LINE"), to: "big.txt", in: dir)
        let (_, modified) = try await diff(dir)
        XCTAssertEqual(modified.content, .tooLarge)
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(2))
    }

    /// Long lines: few lines, but over the byte limit.
    func testDiffOverTheByteLimitIsNotShown() async throws {
        let dir = try await fixture.makeRepo()
        let long = String(repeating: "x", count: 600 * 1024)
        try fixture.write("\(long)\n\(long)\n", to: "minified.js", in: dir)
        let (_, diff) = try await diff(dir)
        XCTAssertEqual(diff.content, .tooLarge)
    }

    func testTypicalDiffIsFast() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write(numbered(1 ... 2000), to: "a.txt", in: dir)
        try await fixture.commitAll("Lines", in: dir)
        try fixture.write(numbered(1 ... 2000).replacingOccurrences(of: "line 1", with: "LINE 1"), to: "a.txt", in: dir)
        let repo = try await fixture.open(dir)
        let changes = try await repo.status().changes
        let change = try XCTUnwrap(changes.first)
        // Best of a few runs, so one slow process launch doesn't fail the test. Shared CI runners
        // are slower and noisier than a Mac, so they get a looser budget; locally it stays at 150 ms.
        let budget: Duration = ProcessInfo.processInfo.environment["CI"] == nil ? .milliseconds(150) : .milliseconds(500)
        var fastest = Duration.seconds(60)
        var diff: FileDiff?
        for _ in 0 ..< 5 {
            let start = ContinuousClock.now
            diff = try await repo.diff(for: change)
            fastest = min(fastest, ContinuousClock.now - start)
        }
        XCTAssertLessThan(fastest, budget, "the Phase 11 budget")
        XCTAssertGreaterThan(try lines(XCTUnwrap(diff)).count, 100)
    }
}
