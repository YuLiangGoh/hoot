import Foundation
@testable import HootGit
import HootTestSupport
import XCTest

/// What a commit message suggestion is written from (Phase 23), against real repositories: only
/// the selected files, secrets never read, generated and binary files as counts, and the budget.
final class CommitMessageInputTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUpWithError() throws {
        fixture = try GitFixture()
    }

    override func tearDown() {
        fixture = nil
    }

    private func input(_ dir: URL, only paths: Set<String>? = nil, budget: Int = 100_000) async throws -> CommitMessageInput {
        let repo = try await fixture.open(dir)
        let changes = try await repo.status().changes.filter { paths?.contains($0.path) ?? true }
        return try await repo.commitMessageInput(for: changes, branch: "main", byteBudget: budget)
    }

    private func file(_ input: CommitMessageInput, _ path: String) throws -> CommitMessageFile {
        try XCTUnwrap(input.files.first { $0.path == path }, "\(input.files.map(\.path))")
    }

    private func diffText(_ file: CommitMessageFile) -> String? {
        if case let .diff(text) = file.content {
            text
        } else {
            nil
        }
    }

    func testOnlyTheSelectedFilesAreDiffed() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("# repo\nInstall with make.\n", to: "README.md", in: dir)
        try fixture.write("left out\n", to: "notes.txt", in: dir)
        try fixture.write("new file\n", to: "src/new.swift", in: dir)

        let input = try await input(dir, only: ["README.md", "src/new.swift"])
        XCTAssertEqual(input.files.map(\.path), ["README.md", "src/new.swift"])
        XCTAssertTrue(try diffText(file(input, "README.md"))?.contains("+Install with make.") == true)
        XCTAssertTrue(try diffText(file(input, "src/new.swift"))?.contains("+new file") == true, "untracked files are diffed too")
        XCTAssertFalse(input.files.compactMap(diffText).joined().contains("left out"))
        XCTAssertEqual(try file(input, "README.md").additions, 1)
    }

    /// Staged and unstaged edits both count, as `commit --only` takes them.
    func testStagedAndUnstagedEditsAreBothIn() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("# repo\nstaged\n", to: "README.md", in: dir)
        try await fixture.git(["add", "README.md"], in: dir)
        try fixture.write("# repo\nstaged\nunstaged\n", to: "README.md", in: dir)

        let diff = try await diffText(file(input(dir), "README.md")) ?? ""
        XCTAssertTrue(diff.contains("+staged") && diff.contains("+unstaged"), diff)
    }

    func testSecretsAreNeverRead() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("vault.txt hoot-private\n*.enc filter=git-crypt\n", to: ".gitattributes", in: dir)
        try await fixture.commitAll("Attributes", in: dir)
        let secret = "sk-very-secret-value"
        for path in [".env", ".env.production", "config/id_ed25519", "certs/server.pem", "vault.txt", "db.enc", "keys/app.p12"] {
            try fixture.write("TOKEN=\(secret)\n", to: path, in: dir)
        }
        try fixture.write("TOKEN=changeme\n", to: ".env.example", in: dir)

        let input = try await input(dir)
        XCTAssertEqual(
            Set(input.secretPaths),
            [".env", ".env.production", "config/id_ed25519", "certs/server.pem", "vault.txt", "db.enc", "keys/app.p12"]
        )
        XCTAssertTrue(try diffText(file(input, ".env.example"))?.contains("changeme") == true, "examples are sent")
        XCTAssertFalse(input.files.compactMap(diffText).joined().contains(secret))
    }

    func testGeneratedAndBinaryFilesGoAsCountsOnly() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("schema.graphql linguist-generated\n", to: ".gitattributes", in: dir)
        try await fixture.commitAll("Attributes", in: dir)
        try fixture.write("{\"lockfileVersion\": 3}\n", to: "package-lock.json", in: dir)
        try fixture.write("type Query { a: Int }\n", to: "schema.graphql", in: dir)
        try fixture.write("console.log(1)\n", to: "dist/app.min.js", in: dir)
        try Data([0x89, 0x50, 0x4E, 0x47, 0, 0, 1, 2]).write(to: dir.appendingPathComponent("logo.png"))

        let input = try await input(dir)
        XCTAssertEqual(try file(input, "package-lock.json").content, .leftOut(.generated))
        XCTAssertEqual(try file(input, "schema.graphql").content, .leftOut(.generated))
        XCTAssertEqual(try file(input, "dist/app.min.js").content, .leftOut(.generated))
        XCTAssertEqual(try file(input, "logo.png").content, .leftOut(.binary))
        XCTAssertEqual(try file(input, "package-lock.json").additions, 1, "line counts still go")
    }

    func testDiffsStopAtTheBudget() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write(String(repeating: "first file line\n", count: 20), to: "a.txt", in: dir)
        try fixture.write(String(repeating: "second file line\n", count: 20), to: "b.txt", in: dir)
        try fixture.write("small\n", to: "c.txt", in: dir)

        let firstOnly = try await input(dir, budget: 600)
        XCTAssertNotNil(try diffText(file(firstOnly, "a.txt")))
        XCTAssertEqual(try file(firstOnly, "b.txt").content, .leftOut(.tooLarge))
        XCTAssertNotNil(try diffText(file(firstOnly, "c.txt")), "a smaller file after it still fits")

        let none = try await input(dir, budget: 10)
        XCTAssertTrue(none.files.allSatisfy { $0.content == .leftOut(.tooLarge) })
    }

    func testRecentSubjectsAreTheLatestTenWithoutMerges() async throws {
        let dir = try await fixture.makeRepo()
        for index in 1 ... 12 {
            try fixture.write("\(index)\n", to: "n.txt", in: dir)
            try await fixture.commitAll("feat(core): step \(index)", in: dir)
        }
        try await fixture.git(["checkout", "-q", "-b", "side"], in: dir)
        try fixture.write("side\n", to: "side.txt", in: dir)
        try await fixture.commitAll("fix: side", in: dir)
        try await fixture.git(["checkout", "-q", "-"], in: dir)
        try await fixture.git(["merge", "-q", "--no-ff", "-m", "Merge branch 'side'", "side"], in: dir)

        let subjects = try await fixture.open(dir).recentSubjects()
        XCTAssertEqual(subjects.count, 10)
        // Same-second commits have no set order by date: check membership, and that the oldest fell off.
        XCTAssertTrue(subjects.contains("fix: side"))
        XCTAssertTrue(subjects.contains("feat(core): step 12"))
        XCTAssertFalse(subjects.contains("feat(core): step 1"))
        XCTAssertFalse(subjects.contains { $0.hasPrefix("Merge") })
    }

    func testBeforeTheFirstCommit() async throws {
        let dir = try await fixture.makeRepo(initialCommit: false)
        try fixture.write("hello\n", to: "a.txt", in: dir)
        try await fixture.git(["add", "a.txt"], in: dir)

        let input = try await input(dir)
        XCTAssertEqual(input.recentSubjects, [])
        XCTAssertTrue(try diffText(file(input, "a.txt"))?.contains("+hello") == true)
    }

    func testRenamesAreDiffedAgainstTheOldPath() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write(String(repeating: "same line\n", count: 10), to: "old.txt", in: dir)
        try await fixture.commitAll("Add old", in: dir)
        try await fixture.git(["mv", "old.txt", "new.txt"], in: dir)

        let renamed = try await file(input(dir), "new.txt")
        XCTAssertEqual(renamed.originalPath, "old.txt")
        XCTAssertTrue(diffText(renamed)?.contains("rename from old.txt") == true)
    }

    // MARK: - Pure rules

    func testSecretNames() {
        for path in [
            ".env",
            "app/.env.local",
            ".npmrc",
            "id_rsa",
            "id_ed25519.pub",
            "a/b/cert.key",
            "x.pfx",
            ".git-credentials",
        ] {
            XCTAssertTrue(CommitMessageFilter.looksSecret(path), path)
        }
        for path in [
            ".env.example",
            "env.swift",
            "identity.swift",
            "id_card.txt",
            "keyboard.swift",
            "README.md",
            "template.env.sample",
        ] {
            XCTAssertFalse(CommitMessageFilter.looksSecret(path), path)
        }
    }

    func testCheckAttrOutputIsParsed() {
        let parsed = CommitMessageFilter
            .parseCheckAttr("a b.txt\0hoot-private\0set\0a b.txt\0filter\0unspecified\0c\0diff\0unset\0")
        XCTAssertEqual(parsed["a b.txt"], ["hoot-private": "set", "filter": "unspecified"])
        XCTAssertEqual(parsed["c"], ["diff": "unset"])
    }
}
