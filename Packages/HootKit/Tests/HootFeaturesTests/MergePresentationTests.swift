import Foundation
@testable import HootFeatures
import HootGit
import XCTest

/// The merge sheet's wording (Phase 22).
final class MergePresentationTests: XCTestCase {
    func testSummaryAndModeCopy() {
        let source = MergeSource(name: "feature/login", ref: "refs/heads/feature/login", isRemote: false)
        let diverged = MergePreview(
            source: source, currentBranch: "main", incoming: [], incomingCount: 3, currentOnlyCount: 1,
            configuredMode: .fastForwardWhenPossible, defaultMessage: "Merge branch 'feature/login'"
        )
        XCTAssertEqual(MergePresentation.summary(diverged), "3 commits from feature/login · main has 1 it doesn’t")
        XCTAssertEqual(
            MergePresentation.modeDetail(.fastForwardOnly, diverged),
            "Not possible: main has 1 commit feature/login doesn’t."
        )
        XCTAssertEqual(
            MergePresentation.modeDetail(.fastForwardWhenPossible, diverged),
            "Both have new commits, so this creates a merge commit."
        )
        let ahead = MergePreview(
            source: source, currentBranch: "main", incoming: [], incomingCount: 1, currentOnlyCount: 0,
            configuredMode: .fastForwardWhenPossible, defaultMessage: ""
        )
        XCTAssertEqual(MergePresentation.summary(ahead), "1 commit from feature/login · main can fast-forward")
        let none = MergePreview(
            source: source, currentBranch: "main", incoming: [], incomingCount: 0, currentOnlyCount: 2,
            configuredMode: .fastForwardWhenPossible, defaultMessage: ""
        )
        XCTAssertEqual(MergePresentation.summary(none), "main already has every commit from feature/login.")
        XCTAssertEqual(MergePresentation.menuTitle("feature/login", into: "main"), "Merge “feature/login” into main…")
        XCTAssertEqual(
            MergePresentation.successMessage(MergeResult(kind: .merged, head: "abc", shortHead: "a1b2c3d"), diverged),
            "Merged feature/login into main, a1b2c3d."
        )
        XCTAssertEqual(
            MergePresentation.successMessage(MergeResult(kind: .fastForwarded, head: "abc", shortHead: "a1b2c3d"), ahead),
            "Fast-forwarded main to feature/login."
        )
    }
}
