import Foundation
@testable import HootCore
import HootGit
import HootTestSupport
import XCTest

final class RepositoryMonitorTests: XCTestCase {
    func testRefreshReportsStatus() async throws {
        let fixture = try GitFixture()
        let repo = try await fixture.makeRepo()
        try fixture.write("changed\n", to: "README.md", in: repo)
        let monitor = RepositoryMonitor(path: repo, runner: fixture.runner)

        let status = try await monitor.refresh()
        XCTAssertEqual(status.changes.map(\.path), ["README.md"])
        let gitDirectory = await monitor.gitDirectory
        XCTAssertEqual(gitDirectory?.lastPathComponent, ".git")
    }

    func testMissingFolder() async throws {
        let fixture = try GitFixture()
        let repo = try await fixture.makeRepo()
        let monitor = RepositoryMonitor(path: repo, runner: fixture.runner)
        _ = try await monitor.refresh()

        try FileManager.default.removeItem(at: repo)
        await assertGitError(.pathMissing) { try await monitor.refresh() }
    }

    func testNotARepository() async throws {
        let fixture = try GitFixture()
        let folder = fixture.url("plain")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let monitor = RepositoryMonitor(path: folder, runner: fixture.runner)
        await assertGitError(.notARepository) { try await monitor.refresh() }
    }

    /// A refresh requested while a commit runs waits for it, so it never sees a half-made commit
    /// (and never races it for `index.lock`).
    func testCommandsRunOneAtATime() async throws {
        let fixture = try GitFixture()
        let repo = try await fixture.makeRepo()
        for index in 0 ..< 20 {
            try fixture.write("file \(index)\n", to: "f\(index).txt", in: repo)
        }
        let monitor = RepositoryMonitor(path: repo, runner: fixture.runner)
        let paths = (0 ..< 20).map { "f\($0).txt" }

        async let committed = monitor.perform { try await $0.commit(message: "Add files", paths: paths) }
        try await Task.sleep(for: .milliseconds(5))
        async let refreshed = monitor.refresh()
        let (_, status) = try await (committed, refreshed)
        XCTAssertEqual(status.changes, [], "the refresh ran after the commit finished")
    }

    /// A burst of refresh requests while one is queued shares that queued refresh.
    func testQueuedRefreshesAreCoalesced() async throws {
        let fixture = try GitFixture()
        let repo = try await fixture.makeRepo()
        let monitor = RepositoryMonitor(path: repo, runner: fixture.runner)
        let counter = Counter()

        // Hold the queue with a slow action, then ask for many refreshes.
        async let slow: Void = monitor.perform { _ in try await Task.sleep(for: .milliseconds(300)) }
        try await Task.sleep(for: .milliseconds(20))
        await withTaskGroup(of: Void.self) { group in
            for _ in 0 ..< 10 {
                group.addTask {
                    _ = try? await monitor.refresh()
                    await counter.increment()
                }
            }
        }
        _ = try await slow
        let completed = await counter.value
        let started = await monitor.refreshesStarted
        XCTAssertEqual(completed, 10, "every request got an answer")
        XCTAssertEqual(started, 1, "but git status ran once")
    }
}

actor Counter {
    private(set) var value = 0
    func increment() {
        value += 1
    }
}
