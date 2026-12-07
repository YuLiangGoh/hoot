import Foundation
@testable import HootGit
import XCTest

final class DiffParserTests: XCTestCase {
    private func parse(_ text: String, lineLimit: Int = .max) -> [FileDiff] {
        DiffParser.parse(Data(text.utf8), lineLimit: lineLimit)
    }

    private func hunks(_ diff: FileDiff?) -> [DiffHunk] {
        guard case let .text(hunks) = diff?.content else { return [] }
        return hunks
    }

    func testModifiedFileWithLineNumbersAndContext() throws {
        let diff = try XCTUnwrap(parse("""
        diff --git a/src/user.ts b/src/user.ts
        index 1111111..2222222 100644
        --- a/src/user.ts
        +++ b/src/user.ts
        @@ -10,4 +10,5 @@ export function load() {
         const a = 1
        -const b = 2
        +const b = 3
        +const c = 4
         const d = 5

        """).first)
        XCTAssertEqual(diff.path, "src/user.ts")
        XCTAssertNil(diff.oldPath)
        XCTAssertEqual(diff.oldMode, "100644")
        XCTAssertFalse(diff.isNew || diff.isDeleted || diff.modeChanged)
        let hunk = try XCTUnwrap(hunks(diff).first)
        XCTAssertEqual(hunk.range, "@@ -10,4 +10,5 @@")
        XCTAssertEqual(hunk.context, "export function load() {")
        XCTAssertEqual(hunk.lines, [
            DiffLine(kind: .context, text: "const a = 1", oldNumber: 10, newNumber: 10),
            DiffLine(kind: .removed, text: "const b = 2", oldNumber: 11),
            DiffLine(kind: .added, text: "const b = 3", newNumber: 11),
            DiffLine(kind: .added, text: "const c = 4", newNumber: 12),
            DiffLine(kind: .context, text: "const d = 5", oldNumber: 12, newNumber: 13),
        ])
    }

    func testSeveralHunksAndCountsLeftOut() {
        let result = hunks(parse("""
        diff --git a/a.txt b/a.txt
        --- a/a.txt
        +++ b/a.txt
        @@ -1 +1 @@
        -one
        +ONE
        @@ -20,0 +21 @@
        +added at the end

        """).first)
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result[0].oldCount, 1, "a count left out means 1")
        XCTAssertEqual(result[1].lines, [DiffLine(kind: .added, text: "added at the end", newNumber: 21)])
    }

    func testContentLinesThatLookLikeHeaders() {
        // Inside a hunk, "--- x" and "diff --git" are content, read by the hunk's line counts.
        let lines = hunks(parse("""
        diff --git a/notes.md b/notes.md
        --- a/notes.md
        +++ b/notes.md
        @@ -1,2 +1,2 @@
        --- a/old
        +diff --git a/x b/x
         @@ not a hunk

        """).first).flatMap(\.lines)
        XCTAssertEqual(lines.map(\.text), ["-- a/old", "diff --git a/x b/x", "@@ not a hunk"])
        XCTAssertEqual(lines.map(\.kind), [.removed, .added, .context])
    }

    func testNewDeletedAndModeChange() {
        let files = parse("""
        diff --git a/new.txt b/new.txt
        new file mode 100644
        index 0000000..e69de29
        diff --git a/gone.txt b/gone.txt
        deleted file mode 100644
        index 3333333..0000000
        --- a/gone.txt
        +++ /dev/null
        @@ -1 +0,0 @@
        -bye
        diff --git a/run.sh b/run.sh
        old mode 100644
        new mode 100755

        """)
        XCTAssertEqual(files.map(\.path), ["new.txt", "gone.txt", "run.sh"])
        XCTAssertTrue(files[0].isNew)
        XCTAssertEqual(files[0].content, .text([]), "an empty new file has no lines")
        XCTAssertTrue(files[1].isDeleted)
        XCTAssertEqual(hunks(files[1]).first?.lines, [DiffLine(kind: .removed, text: "bye", oldNumber: 1)])
        XCTAssertTrue(files[2].modeChanged)
        XCTAssertEqual(files[2].content, .text([]))
    }

    func testRename() {
        let diff = parse("""
        diff --git a/docs/old name.md b/docs/new name.md
        similarity index 90%
        rename from docs/old name.md
        rename to docs/new name.md
        index 1111111..2222222 100644
        --- a/docs/old name.md
        +++ b/docs/new name.md
        @@ -1 +1 @@
        -a
        +b

        """).first
        XCTAssertEqual(diff?.path, "docs/new name.md")
        XCTAssertEqual(diff?.oldPath, "docs/old name.md")
    }

    func testQuotedPaths() {
        let diff = parse(#"""
        diff --git "a/caf\303\251 \"menu\".txt" "b/caf\303\251 \"menu\".txt"
        new file mode 100644
        index 0000000..e69de29

        """#).first
        XCTAssertEqual(diff?.path, #"café "menu".txt"#)
    }

    func testBinary() {
        let diff = parse("""
        diff --git a/logo.png b/logo.png
        index 1111111..2222222 100644
        Binary files a/logo.png and b/logo.png differ

        """).first
        XCTAssertEqual(diff?.content, .binary(oldSize: nil, newSize: nil))
    }

    func testNoNewlineAtEndAndCRLF() {
        let lines = hunks(parse("""
        diff --git a/a.txt b/a.txt
        --- a/a.txt
        +++ b/a.txt
        @@ -1,2 +1,2 @@
         first\r
        -last
        \\ No newline at end of file
        +last

        """).first).flatMap(\.lines)
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0].text, "first")
        XCTAssertTrue(lines[0].endsWithCR)
        XCTAssertTrue(lines[1].noNewlineAtEnd)
        XCTAssertFalse(lines[2].noNewlineAtEnd)
    }

    func testInvalidUTF8IsShownLossily() {
        var data = Data("diff --git a/a.txt b/a.txt\n--- a/a.txt\n+++ b/a.txt\n@@ -0,0 +1 @@\n+caf".utf8)
        data.append(contentsOf: [0xE9, 0x0A])
        let line = hunks(DiffParser.parse(data).first).first?.lines.first
        XCTAssertEqual(line?.text, "caf\u{FFFD}")
    }

    func testSubmodule() {
        let diff = parse("""
        diff --git a/vendor/lib b/vendor/lib
        index 1111111..2222222 160000
        --- a/vendor/lib
        +++ b/vendor/lib
        @@ -1 +1 @@
        -Subproject commit 1111111111111111111111111111111111111111
        +Subproject commit 2222222222222222222222222222222222222222-dirty

        """).first
        XCTAssertEqual(diff?.content, .submodule(
            oldCommit: "1111111111111111111111111111111111111111",
            newCommit: "2222222222222222222222222222222222222222",
            isDirty: true
        ))
    }

    func testLineLimit() {
        let body = (1 ... 10).map { "+line \($0)" }.joined(separator: "\n")
        let text = "diff --git a/a.txt b/a.txt\n--- a/a.txt\n+++ b/a.txt\n@@ -0,0 +1,10 @@\n\(body)\n"
        XCTAssertEqual(parse(text, lineLimit: 10).first.map { hunks($0).first?.lines.count }, 10)
        XCTAssertEqual(parse(text, lineLimit: 9).first?.content, .tooLarge)
    }

    func testEmptyOutput() {
        XCTAssertTrue(parse("").isEmpty)
    }

    func testPartlyStaged() {
        XCTAssertTrue(FileChange(path: "a", kind: .modified, statusCode: "MM").isPartlyStaged)
        XCTAssertTrue(FileChange(path: "a", kind: .added, statusCode: "AM").isPartlyStaged)
        XCTAssertFalse(FileChange(path: "a", kind: .modified, statusCode: ".M").isPartlyStaged)
        XCTAssertFalse(FileChange(path: "a", kind: .modified, statusCode: "M.").isPartlyStaged)
        XCTAssertFalse(FileChange(path: "a", kind: .untracked, statusCode: "??").isPartlyStaged)
        XCTAssertFalse(FileChange(path: "a", kind: .conflicted, statusCode: "UU").isPartlyStaged)
    }
}
