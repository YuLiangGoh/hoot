import Foundation
@testable import HootCore
import HootGit
import HootTestSupport
import XCTest

/// Settings → Git & Refresh, as the store applies it: file watching on and off, and another `git`.
@MainActor
final class StoreSettingsTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUp() async throws {
        fixture = try GitFixture()
    }

    private func makeStore() -> RepositoryStore {
        RepositoryStore(
            runner: fixture.runner,
            persistence: RepositoryPersistence(fileURL: fixture.url("support").appendingPathComponent("repositories.json")),
            conditions: FixedConditions(allowsBackgroundFetch: false)
        )
    }

    private func waitUntil(_ timeout: Duration = .seconds(2), _ condition: () -> Bool) async -> Bool {
        let start = ContinuousClock.now
        while ContinuousClock.now - start < timeout {
            if condition() {
                return true
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    func testFileWatchingCanBeSwitchedOffAndOn() async throws {
        let repo = try await fixture.makeRepo()
        let store = makeStore()
        await store.start()
        defer { store.stop() }
        try await store.add(repo)
        XCTAssertEqual(store.watchers.count, 1)

        store.refreshesOnFileChange = false
        XCTAssertTrue(store.watchers.isEmpty)
        try fixture.write("changed\n", to: "README.md", in: repo)
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(store.summary.changedFileCount, 0, "no refresh while watching is off")
        await store.refreshAll()
        XCTAssertEqual(store.summary.changedFileCount, 1, "Refresh still works")

        store.refreshesOnFileChange = true
        let watching = await waitUntil { store.watchers.count == 1 }
        XCTAssertTrue(watching)
        try fixture.write("new\n", to: "new.txt", in: repo)
        let followed = await waitUntil { store.summary.changedFileCount == 2 }
        XCTAssertTrue(followed, "watching again")
    }

    func testFailedFirstReadStillWatchesAndRecovers() async throws {
        let repo = try await fixture.makeRepo()
        let index = repo.appendingPathComponent(".git/index")
        try Data("not an index".utf8).write(to: index)
        let store = makeStore()
        await store.start()
        defer { store.stop() }
        try await store.add(repo)
        let id = try XCTUnwrap(store.items.first?.id)
        XCTAssertNotNil(store.items.first?.snapshot.refreshError, "status can't read a broken index")
        XCTAssertNotNil(store.watchers[id], "watched though the first read failed")

        try FileManager.default.removeItem(at: index)
        let recovered = await waitUntil(.seconds(5)) { store.items.first?.snapshot.refreshError == nil }
        XCTAssertTrue(recovered, "the next change re-reads the status, clearing the error")
    }

    func testSwitchingGitReReadsEveryRepository() async throws {
        let repo = try await fixture.makeRepo()
        let store = makeStore()
        store.refreshesOnFileChange = false
        try await store.add(repo)
        try fixture.write("changed\n", to: "README.md", in: repo)

        let other = GitRunner(executableURL: fixture.runner.executableURL, baseEnvironment: fixture.runner.baseEnvironment)
        await store.useGit(other)
        XCTAssertEqual(store.gitExecutable, fixture.runner.executableURL)
        XCTAssertEqual(store.summary.changedFileCount, 1, "refreshed with the new git")
    }
}
