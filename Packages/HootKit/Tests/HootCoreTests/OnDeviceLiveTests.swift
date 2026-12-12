import Foundation
@testable import HootCore
import HootGit
import HootTestSupport
import XCTest

/// Apple's on-device model on a real repository's changes, through the same path as Suggest Message.
/// Only runs with `HOOT_LIVE_MODEL=1` on a Mac with Apple Intelligence: CI has neither.
final class OnDeviceLiveTests: XCTestCase {
    func testSuggestionFromARealDiff() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["HOOT_LIVE_MODEL"] == "1", "set HOOT_LIVE_MODEL=1")
        try XCTSkipIf(OnDeviceCommitMessageProvider.unavailability() != nil, "Apple's model isn't available here")

        let fixture = try GitFixture()
        let dir = try await fixture.makeRepo()
        for subject in [
            "feat(auth): add the login form",
            "fix(auth): keep the email after an error",
            "docs(readme): explain setup",
        ] {
            try await fixture.git(["commit", "-q", "--allow-empty", "-m", subject], in: dir)
        }
        try fixture.write("""
        export function validateEmail(email: string): boolean {
          return /^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$/.test(email)
        }

        export function validatePassword(password: string): string | null {
          if (password.length < 12) return "Use at least 12 characters."
          return null
        }
        """, to: "src/auth/validate.ts", in: dir)
        try fixture.write("API_KEY=never-send-this\n", to: ".env", in: dir)

        let repo = try await fixture.open(dir)
        let provider = OnDeviceCommitMessageProvider()
        let input = try await repo.commitMessageInput(
            for: repo.status().changes,
            branch: "feature/password-rules",
            byteBudget: provider.byteBudget
        )
        let prompt = try CommitMessagePrompt.build(input)
        let start = Date()
        let suggestion = try await provider.suggest(prompt)
        let seconds = Date().timeIntervalSince(start)
        print("On-device suggestion in \(String(format: "%.1f", seconds)) s:\n\(suggestion.message)")

        XCTAssertFalse(suggestion.subject.isEmpty)
        XCTAssertLessThanOrEqual(suggestion.subject.count, CommitMessageSuggestion.subjectLimit)
        XCTAssertFalse(suggestion.message.contains("never-send-this"))
        XCTAssertFalse(prompt.prompt.contains("never-send-this"))
    }
}
