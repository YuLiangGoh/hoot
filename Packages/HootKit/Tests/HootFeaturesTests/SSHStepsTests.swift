import Foundation
import HootCore
@testable import HootFeatures
import XCTest

/// The Git over SSH checklist: only the next unfinished step asks for something, later ones wait.
final class SSHStepsTests: XCTestCase {
    private let host = "git.example.com"

    private func steps(_ status: SSHStatus?, https: Int = 0, total: Int = 0) -> [SSHStep.State] {
        [
            SSHSteps.hostKey(status, isChecking: false, hostname: host).state,
            SSHSteps.key(status, hasHootKey: false, needsConfig: false, siteName: host, hostname: host).state,
            SSHSteps.repositories(sshWorks: status?.isAuthenticated == true, https: https, total: total).state,
        ]
    }

    func testOnlyTheNextStepAsks() {
        XCTAssertEqual(steps(.hostKeyUnknown, https: 2, total: 3), [.attention, .waiting, .waiting])
        XCTAssertEqual(steps(.unreachable, https: 2, total: 3), [.attention, .waiting, .waiting])
        XCTAssertEqual(steps(.noKeyAccepted, https: 2, total: 3), [.done, .attention, .waiting])
        XCTAssertEqual(steps(.authenticated("mona"), https: 2, total: 3), [.done, .done, .attention])
        XCTAssertEqual(steps(.authenticated("mona"), https: 0, total: 3), [.done, .done, .done])
        XCTAssertEqual(steps(.authenticated("mona")), [.done, .done, .none])
        XCTAssertEqual(SSHSteps.hostKey(nil, isChecking: true, hostname: host).state, .checking)
    }

    func testStepsSayWhatTheyMean() {
        XCTAssertEqual(SSHSteps.hostKey(.noKeyAccepted, isChecking: false, hostname: host).title, "Host key trusted")
        XCTAssertEqual(
            SSHSteps.key(.authenticated("zachary.goh"), hasHootKey: false, needsConfig: false, siteName: host, hostname: host)
                .title,
            "Key accepted, signed in as zachary.goh"
        )
        XCTAssertEqual(SSHSteps.repositories(sshWorks: true, https: 4, total: 12).title, "4 of 12 repositories still use HTTPS")
        XCTAssertEqual(SSHSteps.repositories(sshWorks: true, https: 0, total: 12).title, "All 12 repositories here use SSH")
        XCTAssertEqual(SSHSteps.repositories(sshWorks: true, https: 0, total: 1).title, "The repository here uses SSH")
        XCTAssertEqual(SSHSteps.repositories(sshWorks: false, https: 0, total: 0).title, "No repositories in Hoot use this host")
    }

    func testTheKeyStepSaysWhatsLeftForHootsKey() {
        let none = SSHSteps.key(.noKeyAccepted, hasHootKey: false, needsConfig: false, siteName: "GitLab", hostname: host)
        let config = SSHSteps.key(.noKeyAccepted, hasHootKey: true, needsConfig: true, siteName: "GitLab", hostname: host)
        let site = SSHSteps.key(.noKeyAccepted, hasHootKey: true, needsConfig: false, siteName: "GitLab", hostname: host)
        XCTAssertTrue(none.help?.contains("Generate a key") == true)
        XCTAssertTrue(config.help?.contains("SSH config and to GitLab") == true)
        XCTAssertEqual(site.help, "git.example.com doesn’t accept Hoot’s key yet. Add it to GitLab, then check again.")
    }

    func testTheClosedRowSummary() {
        XCTAssertNil(SSHSteps.summary(nil))
        XCTAssertEqual(SSHSteps.summary(.authenticated(nil)), "SSH works")
        XCTAssertEqual(SSHSteps.summary(.hostKeyUnknown), "SSH needs attention")
    }
}
