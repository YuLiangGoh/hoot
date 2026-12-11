import Foundation
import HootCore
@testable import HootFeatures
import HootGit
import XCTest

/// A fetch or push the server refused over SSH offers Set Up SSH…; other failures keep Retry first.
final class SSHPopoverTests: XCTestCase {
    func testOnlySSHFailuresOfferSetUpSSH() {
        let refused = RepoProblem.failed(action: .fetch, error: GitError(kind: .sshKeyRejected))
        let untrusted = RepoProblem.failed(action: .push, error: GitError(kind: .hostKeyVerificationFailed))
        let offline = RepoProblem.failed(action: .fetch, error: GitError(kind: .networkUnavailable))
        let password = RepoProblem.failed(action: .push, error: GitError(kind: .authenticationFailed))
        XCTAssertTrue(FailureFeedback.needsSSHSetup(refused))
        XCTAssertTrue(FailureFeedback.needsSSHSetup(untrusted))
        XCTAssertFalse(FailureFeedback.needsSSHSetup(offline))
        XCTAssertFalse(FailureFeedback.needsSSHSetup(password))
        XCTAssertFalse(FailureFeedback.needsSSHSetup(.unavailable))
    }
}
