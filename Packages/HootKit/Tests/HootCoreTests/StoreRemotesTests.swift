import Foundation
@testable import HootCore
import HootGit
import HootTestSupport
import XCTest

/// Settings → Accounts' list of repositories still on HTTPS, and Use SSH… through the store.
@MainActor
final class StoreRemotesTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUp() async throws {
        fixture = try GitFixture()
    }

    func testHTTPSRepositoriesAreListedPerHostAndAFailedSwitchKeepsHTTPS() async throws {
        let https = try await fixture.makeRepo("https")
        let other = try await fixture.makeRepo("other")
        let ssh = try await fixture.makeRepo("ssh")
        try await fixture.git(["remote", "add", "origin", "https://git.invalid/acme/https.git"], in: https)
        try await fixture.git(["remote", "add", "origin", "https://github.com/acme/other.git"], in: other)
        try await fixture.git(["remote", "add", "origin", "git@git.invalid:acme/ssh.git"], in: ssh)
        let store = RepositoryStore(
            runner: fixture.runner,
            persistence: RepositoryPersistence(fileURL: fixture.url("support").appendingPathComponent("repositories.json")),
            conditions: FixedConditions(allowsBackgroundFetch: false)
        )
        await store.start()
        defer { store.stop() }
        for repo in [https, other, ssh] {
            try await store.add(repo)
        }
        await store.loadTrackedRemotes()

        let listed = store.httpsRepositories(on: "git.invalid")
        XCTAssertEqual(listed.map(\.repository.displayName), ["https"], "Only HTTPS remotes on that host")
        let id = try XCTUnwrap(listed.first?.id)
        do {
            try await store.switchRemoteToSSH(id)
            XCTFail("An SSH host that doesn't exist was kept")
        } catch {}
        XCTAssertEqual(store.trackedRemotes[id]?.url, "https://git.invalid/acme/https.git", "HTTPS put back")
        XCTAssertNil(store.items.first { $0.id == id }?.snapshot.busyAction)
    }

    /// The popover asks on every open; only repositories it hasn't read yet cost a Git call.
    func testOpeningThePopoverReadsOnlyNewRepositoriesRemotes() async throws {
        let first = try await fixture.makeRepo("first")
        try await fixture.git(["remote", "add", "origin", "https://git.invalid/acme/first.git"], in: first)
        let store = RepositoryStore(
            runner: fixture.runner,
            persistence: RepositoryPersistence(fileURL: fixture.url("support").appendingPathComponent("repositories.json")),
            conditions: FixedConditions(allowsBackgroundFetch: false)
        )
        await store.start()
        defer { store.stop() }
        try await store.add(first)
        await store.loadNewTrackedRemotes()
        let firstID = try XCTUnwrap(store.items.first?.id)
        XCTAssertEqual(store.trackedRemotes[firstID]?.url, "https://git.invalid/acme/first.git")

        // Changed outside Hoot: the popover doesn't notice, Settings' full read does.
        try await fixture.git(["remote", "set-url", "origin", "git@git.invalid:acme/first.git"], in: first)
        let second = try await fixture.makeRepo("second")
        try await store.add(second)
        await store.loadNewTrackedRemotes()
        XCTAssertEqual(store.trackedRemotes[firstID]?.url, "https://git.invalid/acme/first.git", "read once")
        XCTAssertEqual(store.remotesRead.count, 2, "the new repository was read, though it has no remote")
        await store.loadTrackedRemotes()
        XCTAssertEqual(store.trackedRemotes[firstID]?.url, "git@git.invalid:acme/first.git")
    }
}
