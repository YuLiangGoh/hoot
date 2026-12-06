import Foundation
@testable import HootCore
import HootGit
import HootTestSupport
import XCTest

struct FixedConditions: FetchConditions {
    var allowsBackgroundFetch: Bool
}

@MainActor
final class RepositoryStoreTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUp() async throws {
        fixture = try GitFixture()
    }

    private func makeStore(
        allowsFetch: Bool = true,
        autoFetchTick: Duration = .seconds(30)
    ) -> RepositoryStore {
        RepositoryStore(
            runner: fixture.runner,
            persistence: RepositoryPersistence(fileURL: fixture.url("support").appendingPathComponent("repositories.json")),
            conditions: FixedConditions(allowsBackgroundFetch: allowsFetch),
            autoFetchTick: autoFetchTick
        )
    }

    /// Polls until `condition` holds, returning how long it took, or `nil` on timeout.
    private func waitUntil(
        _ timeout: Duration = .seconds(1),
        _ condition: () -> Bool
    ) async -> Duration? {
        let start = ContinuousClock.now
        while ContinuousClock.now - start < timeout {
            if condition() {
                return ContinuousClock.now - start
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition() ? ContinuousClock.now - start : nil
    }

    private func names(_ items: [RepoItem]) -> [String] {
        items.map(\.repository.displayName)
    }

    /// Phase 2 "done when": three repositories, file changes made outside Hoot, and the store's
    /// sorted and filtered output and menu bar state follow within 1 s.
    func testStoreFollowsFileChangesWithinOneSecond() async throws {
        let (_, api) = try await fixture.makeRemoteAndClone("api")
        let web = try await fixture.makeRepo("web")
        let docs = try await fixture.makeRepo("docs")
        // The same last activity, so the clean tier falls back to name order.
        let yesterday = Date(timeIntervalSinceNow: -86400)
        for repo in [web, docs, api] {
            try setLastGitAction(yesterday, in: repo)
        }
        let store = makeStore()
        await store.start()
        defer { store.stop() }
        for repo in [web, docs, api] {
            try await store.add(repo)
        }
        XCTAssertEqual(names(store.visibleItems), ["api", "docs", "web"])
        XCTAssertEqual(store.summary, MenuBarSummary(state: .clean, changedFileCount: 0))

        // Edit a file in web: it moves up into the changes tier.
        try fixture.write("changed\n", to: "README.md", in: web)
        try fixture.write("new\n", to: "src/new.ts", in: web)
        var elapsed = await waitUntil { store.summary == MenuBarSummary(state: .changes, changedFileCount: 2) }
        XCTAssertNotNil(elapsed, "web's changes didn't show within 1 s")
        XCTAssertEqual(names(store.visibleItems), ["web", "api", "docs"])
        store.filter = .changed
        XCTAssertEqual(names(store.visibleItems), ["web"])

        // Commit in api from the command line: api now needs a push.
        try fixture.write("feature\n", to: "feature.txt", in: api)
        try await fixture.commitAll("Add feature", in: api)
        elapsed = await waitUntil { store.counts[.needsPush] == 1 }
        XCTAssertNotNil(elapsed, "api's new commit didn't show within 1 s")
        store.filter = .needsPush
        XCTAssertEqual(names(store.visibleItems), ["api"])

        // Delete docs: it becomes an error row, first in the list, and only under All.
        try FileManager.default.removeItem(at: docs)
        elapsed = await waitUntil { store.summary.state == .error }
        XCTAssertNotNil(elapsed, "docs going missing didn't show within 1 s")
        store.filter = .all
        XCTAssertEqual(names(store.visibleItems), ["docs", "web", "api"])
        XCTAssertEqual(store.items.first { $0.repository.displayName == "docs" }?.snapshot.error?.kind, .pathMissing)
        XCTAssertEqual(store.counts, [.all: 3, .changed: 1, .needsPush: 1, .needsPull: 0])

        // Search narrows by name or branch.
        store.searchText = "WE"
        XCTAssertEqual(names(store.visibleItems), ["web"])
    }

    func testGitMetadataNoiseDoesNotRefresh() async throws {
        let repo = try await fixture.makeRepo()
        let store = makeStore()
        await store.start()
        defer { store.stop() }
        try await store.add(repo)
        let lastRefreshed = try XCTUnwrap(store.items.first?.snapshot.lastRefreshed)

        // Objects and logs change during fetch and gc; they don't change what Hoot shows.
        try fixture.write("x", to: ".git/objects/zz/noise", in: repo)
        try fixture.write("x", to: ".git/FETCH_HEAD", in: repo)
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertEqual(store.items.first?.snapshot.lastRefreshed, lastRefreshed)
    }

    func testListIsSavedAndRestored() async throws {
        let one = try await fixture.makeRepo("one")
        let two = try await fixture.makeRepo("two")
        try fixture.write("changed\n", to: "README.md", in: two)
        let first = makeStore()
        await first.start()
        try await first.add(one)
        try await first.add(two)
        first.stop()

        let second = makeStore()
        await second.start()
        defer { second.stop() }
        XCTAssertEqual(second.items.map(\.repository), first.items.map(\.repository))
        XCTAssertEqual(second.summary, MenuBarSummary(state: .changes, changedFileCount: 1), "refreshed on start")

        try second.remove(XCTUnwrap(second.items.first).id)
        let third = makeStore()
        await third.start()
        defer { third.stop() }
        XCTAssertEqual(names(third.items), ["two"])
    }

    func testSavedRepositoriesShowAsCheckingUntilRefreshed() async throws {
        let repo = try await fixture.makeRepo("one")
        let first = makeStore()
        await first.start()
        try await first.add(repo)
        first.stop()

        let second = makeStore()
        second.loadSaved()
        XCTAssertEqual(names(second.items), ["one"])
        XCTAssertTrue(second.isLoading, "listed before any status arrives (R10)")
        await second.start()
        defer { second.stop() }
        XCTAssertFalse(second.isLoading)
        XCTAssertEqual(second.items.count, 1, "start doesn't list them twice")
    }

    func testLocateMovesAMissingRepositoryToItsNewFolder() async throws {
        let repo = try await fixture.makeRepo("old-name")
        try fixture.write("x\n", to: "new.txt", in: repo)
        let store = makeStore()
        await store.start()
        defer { store.stop() }
        let added = try await store.add(repo)
        let moved = fixture.url("new-name")
        try FileManager.default.moveItem(at: repo, to: moved)
        await store.refresh(added.id)
        XCTAssertEqual(store.items.first?.snapshot.refreshError?.kind, .pathMissing)

        let plain = fixture.url("plain")
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        await assertGitError(.notARepository) { try await store.relocate(added.id, to: plain) }

        try await store.relocate(added.id, to: moved)
        let item = try XCTUnwrap(store.items.first)
        XCTAssertEqual(item.id, added.id)
        XCTAssertEqual(item.repository.displayName, "new-name", "a name taken from the folder follows it")
        XCTAssertNil(item.snapshot.error)
        XCTAssertEqual(item.snapshot.changedFileCount, 1)

        let reloaded = makeStore()
        reloaded.loadSaved()
        XCTAssertEqual(try realPath(XCTUnwrap(reloaded.items.first).repository.path.path), realPath(moved.path))
    }

    func testAddingTwiceOrFromSubfolderKeepsOneEntry() async throws {
        let repo = try await fixture.makeRepo()
        try fixture.write("x\n", to: "src/deep/file.txt", in: repo)
        let store = makeStore()
        await store.start()
        defer { store.stop() }
        let added = try await store.add(repo)
        let again = try await store.add(repo.appendingPathComponent("src/deep"))
        XCTAssertEqual(added.id, again.id)
        XCTAssertEqual(store.items.count, 1)
    }

    func testAddingAPlainFolderFails() async throws {
        let folder = fixture.url("plain")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = makeStore()
        await assertGitError(.notARepository) { try await store.add(folder) }
        await assertGitError(.pathMissing) { try await store.add(self.fixture.url("nowhere")) }
        XCTAssertTrue(store.items.isEmpty)
    }

    func testScanAddsEveryRepositoryOnce() async throws {
        _ = try await fixture.makeRepo("code/a")
        _ = try await fixture.makeRepo("code/group/b")
        let store = makeStore()
        await store.start()
        defer { store.stop() }
        var outcome = await store.addRepositories(in: fixture.url("code"))
        XCTAssertEqual(outcome.added.map(\.displayName), ["a", "b"])
        outcome = await store.addRepositories(in: fixture.url("code"))
        XCTAssertEqual(outcome.added, [])
        XCTAssertEqual(outcome.alreadyAdded, 2)
    }

    func testActionsRefreshTheRow() async throws {
        let (_, clone) = try await fixture.makeRemoteAndClone()
        try fixture.write("one\n", to: "one.txt", in: clone)
        let store = makeStore()
        await store.start()
        defer { store.stop() }
        let id = try await store.add(clone).id

        try await store.commit(id, message: "Add one", paths: ["one.txt"])
        var snapshot = try XCTUnwrap(store.items.first?.snapshot)
        XCTAssertEqual(snapshot.changedFileCount, 0)
        XCTAssertEqual(snapshot.ahead, 1)
        XCTAssertNil(snapshot.busyAction)

        try await store.push(id)
        snapshot = try XCTUnwrap(store.items.first?.snapshot)
        XCTAssertEqual(snapshot.ahead, 0)
        XCTAssertEqual(store.summary.state, .clean)
    }

    func testFetchFailureShowsOnRowUntilAFetchSucceeds() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        try await fixture.git(["remote", "set-url", "origin", fixture.url("gone.git").path], in: clone)
        let store = makeStore()
        await store.start()
        defer { store.stop() }
        let id = try await store.add(clone).id

        await assertGitError(.remoteRepositoryNotFound) { try await store.fetch(id) }
        XCTAssertEqual(store.items.first?.snapshot.error?.kind, .remoteRepositoryNotFound)
        XCTAssertNotNil(store.items.first?.snapshot.lastFetched)
        XCTAssertEqual(store.summary.state, .error)

        try await fixture.git(["remote", "set-url", "origin", remote.path], in: clone)
        try await store.fetch(id)
        XCTAssertNil(store.items.first?.snapshot.error)
    }

    func testAutoFetchFindsTeammateCommits() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        let teammate = try await fixture.makeTeammate(of: remote)
        try fixture.write("theirs\n", to: "theirs.txt", in: teammate)
        try await fixture.commitAll("Their change", in: teammate)
        try await fixture.git(["push", "-q"], in: teammate)

        let store = makeStore(autoFetchTick: .milliseconds(50))
        await store.start()
        defer { store.stop() }
        try await store.add(clone)
        XCTAssertEqual(store.counts[.needsPull], 0)

        store.autoFetchInterval = .fiveMinutes
        let elapsed = await waitUntil(.seconds(3)) { store.counts[.needsPull] == 1 }
        XCTAssertNotNil(elapsed, "auto-fetch should have found the teammate's commit")
    }

    func testAutoFetchWaitsWhileOfflineOrInLowPowerMode() async throws {
        let (_, clone) = try await fixture.makeRemoteAndClone()
        let store = makeStore(allowsFetch: false, autoFetchTick: .milliseconds(50))
        await store.start()
        defer { store.stop() }
        try await store.add(clone)
        store.autoFetchInterval = .fiveMinutes
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertNil(store.items.first?.snapshot.lastFetched)
    }
}

// MARK: - Recent-activity order (R1)

extension RepositoryStoreTests {
    /// Sets a repository's last Git action (its HEAD reflog) to `date`.
    func setLastGitAction(_ date: Date, in repo: URL) throws {
        try FileManager.default.setAttributes(
            [.modificationDate: date],
            ofItemAtPath: repo.appendingPathComponent(".git/logs/HEAD").path
        )
    }

    /// R1: the most recently active repository leads its tier, but not while the popover holds the order.
    func testRecentActivityOrderIsHeldWhilePopoverIsOpen() async throws {
        let older = try await fixture.makeRepo("older")
        let newer = try await fixture.makeRepo("newer")
        try setLastGitAction(Date(timeIntervalSinceNow: -7200), in: older)
        try setLastGitAction(Date(timeIntervalSinceNow: -3600), in: newer)
        let store = makeStore()
        await store.start()
        defer { store.stop() }
        try await store.add(older)
        try await store.add(newer)
        XCTAssertEqual(names(store.visibleItems), ["newer", "older"])

        store.holdSortOrder()
        // A commit from the command line: "older" is now the most recent, and stays clean (no upstream).
        try fixture.write("more\n", to: "more.txt", in: older)
        try await fixture.commitAll("More", in: older)
        let refreshed = await waitUntil(.seconds(3)) {
            store.items.first { $0.repository.displayName == "older" }?.snapshot.status?.branch.commit != nil
                && (store.items.first { $0.repository.displayName == "older" }?.snapshot.status?.lastActivity ?? .distantPast)
                > Date(timeIntervalSinceNow: -60)
        }
        XCTAssertNotNil(refreshed, "the commit didn't show")
        XCTAssertEqual(names(store.visibleItems), ["newer", "older"], "held while the popover is open")

        store.releaseSortOrder()
        XCTAssertEqual(names(store.visibleItems), ["older", "newer"])
    }

    // MARK: - Pinning

    func testPinningMovesTheRowAndIsSaved() async throws {
        let older = try await fixture.makeRepo("older")
        let newer = try await fixture.makeRepo("newer")
        try setLastGitAction(Date(timeIntervalSinceNow: -7200), in: older)
        try setLastGitAction(Date(timeIntervalSinceNow: -3600), in: newer)
        let store = makeStore()
        await store.start()
        defer { store.stop() }
        let olderID = try await store.add(older).id
        try await store.add(newer)
        XCTAssertEqual(names(store.visibleItems), ["newer", "older"])

        // Pinning moves the row straight away, even while the popover holds the order.
        store.holdSortOrder()
        store.setPinned(olderID, true)
        XCTAssertEqual(names(store.visibleItems), ["older", "newer"])

        // Saved: a new store reading the same file sees the pin.
        let reloaded = makeStore()
        reloaded.loadSaved()
        XCTAssertEqual(reloaded.items.first { $0.id == olderID }?.repository.isPinned, true)

        store.setPinned(olderID, false)
        XCTAssertEqual(names(store.visibleItems), ["newer", "older"])
        let unpinned = makeStore()
        unpinned.loadSaved()
        XCTAssertEqual(unpinned.items.first { $0.id == olderID }?.repository.isPinned, false)
    }
}
