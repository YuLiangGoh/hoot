import Foundation
@testable import HootCore
import HootGit
import HootTestSupport
import XCTest

/// The prompt a suggestion is written from (Phase 23): style detection, what's included, caps, and
/// tidying what comes back.
final class CommitMessagePromptTests: XCTestCase {
    private func file(_ path: String, _ content: CommitMessageFile.Content, kind: ChangeKind = .modified) -> CommitMessageFile {
        CommitMessageFile(path: path, kind: kind, additions: 3, deletions: 1, content: content)
    }

    // MARK: - Style

    func testConventionalCommitsWithTheirTypesAndScopes() {
        let style = CommitMessageStyle.detect(subjects: [
            "feat(diff): show diffs side by side",
            "fix(merge): keep the message",
            "feat(diff): wrap long lines",
            "Release 0.11.0",
        ], branch: "develop")
        XCTAssertTrue(style.conventional)
        XCTAssertEqual(style.types, ["feat", "fix"])
        XCTAssertEqual(style.scopes, ["diff", "merge"])
        XCTAssertNil(style.ticket)
        XCTAssertTrue(style.guidance.joined().contains("Conventional Commits"))
    }

    func testPlainSubjectsAreMatchedAsWritten() {
        let style = CommitMessageStyle.detect(subjects: ["Add login page", "Fix typo in README", "feat: one"], branch: "main")
        XCTAssertFalse(style.conventional)
        XCTAssertEqual(style.guidance, ["Match the recent subjects' capitalisation, tense and length."])
    }

    func testTicketPrefixComesFromTheBranch() {
        let bracketed = CommitMessageStyle.detect(
            subjects: ["[WEB-12] Add login", "[WEB-9] Fix header", "Bump version"],
            branch: "feature/web-31-sign-up"
        )
        XCTAssertEqual(bracketed.ticket, "WEB-31")
        XCTAssertTrue(bracketed.ticketIsBracketed)
        XCTAssertTrue(bracketed.guidance.contains("Start the subject with \"[WEB-31] \", as the recent subjects do."))

        let plain = CommitMessageStyle.detect(subjects: ["WEB-12: Add login", "WEB-9 Fix header"], branch: "WEB-40-search")
        XCTAssertEqual(plain.ticket, "WEB-40")
        XCTAssertFalse(plain.ticketIsBracketed)

        let noTicketInBranch = CommitMessageStyle.detect(subjects: ["WEB-12: Add login"], branch: "main")
        XCTAssertNil(noTicketInBranch.ticket, "never a ticket guessed from old subjects")
    }

    func testNoHistoryHasNoStyle() {
        XCTAssertEqual(CommitMessageStyle.detect(subjects: [], branch: "main"), .none)
    }

    // MARK: - Prompt

    func testPromptListsFilesAndCarriesDiffsButNoSecrets() throws {
        let input = CommitMessageInput(branch: "feature/login", recentSubjects: ["feat(auth): add tokens"], files: [
            file("Sources/Login.swift", .diff("diff --git a/Sources/Login.swift b/Sources/Login.swift\n+login()\n")),
            file(".env", .leftOut(.secret), kind: .untracked),
            file("package-lock.json", .leftOut(.generated)),
            file("logo.png", .leftOut(.binary), kind: .added),
        ])
        let prompt = try CommitMessagePrompt.build(input)
        XCTAssertEqual(prompt.secretCount, 1)
        XCTAssertEqual(prompt.summarizedCount, 2)
        XCTAssertTrue(prompt.prompt.contains("Branch: feature/login"))
        XCTAssertTrue(prompt.prompt.contains("- feat(auth): add tokens"))
        XCTAssertTrue(prompt.prompt.contains("- modified Sources/Login.swift +3 -1"))
        XCTAssertTrue(prompt.prompt.contains("- modified package-lock.json +3 -1 (generated, diff not included)"))
        XCTAssertTrue(prompt.prompt.contains("- added logo.png +3 -1 (binary)"))
        XCTAssertTrue(prompt.prompt.contains("+login()"))
        XCTAssertFalse(prompt.prompt.contains(".env"), "not even a secret's name is sent")
        XCTAssertTrue(prompt.instructions.contains("72 characters"))
        XCTAssertTrue(prompt.instructions.contains("Conventional Commits"))
    }

    func testOnlySecretsSendsNothing() {
        let input = CommitMessageInput(branch: nil, recentSubjects: [], files: [file(".env", .leftOut(.secret))])
        XCTAssertThrowsError(try CommitMessagePrompt.build(input)) { XCTAssertEqual($0 as? CommitMessageError, .nothingToSend) }
    }

    func testNoDiffThatFitsIsTooLarge() {
        let input = CommitMessageInput(branch: nil, recentSubjects: [], files: [
            file("big.swift", .leftOut(.tooLarge)),
            file("Cargo.lock", .leftOut(.generated)),
        ])
        XCTAssertThrowsError(try CommitMessagePrompt.build(input)) { XCTAssertEqual($0 as? CommitMessageError, .tooLarge) }

        // Only files without a diff to read: names and counts are all there is, so it goes.
        let lockOnly = CommitMessageInput(branch: nil, recentSubjects: [], files: [file("Cargo.lock", .leftOut(.generated))])
        XCTAssertNoThrow(try CommitMessagePrompt.build(lockOnly))
    }

    func testLongFileListsAreCapped() throws {
        let files = (0 ..< 250).map { file("f\($0).txt", $0 == 0 ? .diff("+x\n") : .leftOut(.tooLarge)) }
        let prompt = try CommitMessagePrompt.build(CommitMessageInput(branch: nil, recentSubjects: [], files: files))
        XCTAssertTrue(prompt.prompt.contains("and 50 more files"))
        XCTAssertFalse(prompt.prompt.contains("f249.txt"))
    }

    /// From a real repository to the text that would be sent.
    func testPromptFromARealRepository() async throws {
        let fixture = try GitFixture()
        let dir = try await fixture.makeRepo()
        try fixture.write("API_KEY=do-not-send\n", to: ".env", in: dir)
        try fixture.write("# repo\nRun make test.\n", to: "README.md", in: dir)
        try fixture.write("unselected\n", to: "other.txt", in: dir)
        try await fixture.git(["commit", "-q", "--allow-empty", "-m", "docs(readme): explain setup"], in: dir)
        let repo = try await fixture.open(dir)
        let selected = try await repo.status().changes.filter { $0.path != "other.txt" }

        let input = try await repo.commitMessageInput(for: selected, branch: "main", byteBudget: 12000)
        let prompt = try CommitMessagePrompt.build(input)
        XCTAssertTrue(prompt.prompt.contains("+Run make test."))
        XCTAssertTrue(prompt.prompt.contains("- docs(readme): explain setup"))
        XCTAssertFalse(prompt.prompt.contains("do-not-send"))
        XCTAssertFalse(prompt.prompt.contains("other.txt"))
        XCTAssertEqual(prompt.secretCount, 1)
    }

    // MARK: - Suggestion

    func testSuggestionsAreTidied() {
        XCTAssertEqual(CommitMessageSuggestion(subject: "\"Add login page.\"", body: "  ").message, "Add login page")
        XCTAssertEqual(CommitMessageSuggestion(subject: "Subject: Fix crash", body: "").subject, "Fix crash")
        XCTAssertEqual(
            CommitMessageSuggestion(subject: "Add login\nIt was missing.", body: "More.").message,
            "Add login\n\nIt was missing.\n\nMore."
        )
        let long = CommitMessageSuggestion(
            subject: "feat(diff): show every diff side by side with the old file on the left and the new on the right",
            body: ""
        )
        XCTAssertLessThanOrEqual(long.subject.count, CommitMessageSuggestion.subjectLimit)
        XCTAssertEqual(long.subject, "feat(diff): show every diff side by side with the old file on the left")
    }
}
