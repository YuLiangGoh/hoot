import Foundation
import HootCore
@testable import HootFeatures
import HootGit
import HootTestSupport
import XCTest

/// Phase 17 in the app's model: the setting and macOS's permission, and what a click shows.
@MainActor
final class NotificationsTests: XCTestCase {
    private var fixture: GitFixture!
    private var defaults: UserDefaults!
    private let suite = "HootNotificationsTests"

    override func setUp() async throws {
        fixture = try GitFixture()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        fixture = nil
    }

    // MARK: - The setting

    func testOffByDefaultAndSaved() async {
        let settings = AppSettings(defaults: defaults)
        XCTAssertFalse(settings.notifiesAboutNewCommits)
        let blocked = await settings.setNotifiesAboutNewCommits(true, permissions: FixedNotificationPermissions())
        XCTAssertFalse(blocked)
        XCTAssertTrue(AppSettings(defaults: defaults).notifiesAboutNewCommits)
    }

    func testTurningOnAsksMacOSOnce() async {
        let settings = AppSettings(defaults: defaults)
        let permissions = FixedNotificationPermissions(current: .notAsked, answer: .allowed)
        _ = await settings.setNotifiesAboutNewCommits(true, permissions: permissions)
        _ = await settings.setNotifiesAboutNewCommits(false, permissions: permissions)
        XCTAssertEqual(permissions.requests, 1, "turning it off doesn't ask")
        XCTAssertFalse(settings.notifiesAboutNewCommits)
    }

    func testRefusedGoesBackOffAndSaysSo() async {
        let settings = AppSettings(defaults: defaults)
        let blocked = await settings.setNotifiesAboutNewCommits(
            true,
            permissions: FixedNotificationPermissions(current: .notAsked, answer: .denied)
        )
        XCTAssertTrue(blocked)
        XCTAssertFalse(settings.notifiesAboutNewCommits)
        XCTAssertFalse(AppSettings(defaults: defaults).notifiesAboutNewCommits)
    }

    func testTurnedOffInSystemSettingsLaterIsReported() async {
        let settings = AppSettings(defaults: defaults)
        let permissions = FixedNotificationPermissions(current: .allowed)
        _ = await settings.setNotifiesAboutNewCommits(true, permissions: permissions)
        let allowedNow = await settings.notificationsBlocked(permissions: permissions)
        XCTAssertFalse(allowedNow)
        permissions.current = .denied
        let blockedNow = await settings.notificationsBlocked(permissions: permissions)
        XCTAssertTrue(blockedNow)
        settings.notifiesAboutNewCommits = false
        let whenOff = await settings.notificationsBlocked(permissions: permissions)
        XCTAssertFalse(whenOff, "nothing to report while it's off")
    }

    // MARK: - Clicking

    private func makeModel(behind: Int) async throws -> (PopoverModel, UUID) {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        if behind > 0 {
            let teammate = try await fixture.makeTeammate(of: remote)
            for index in 1 ... behind {
                try fixture.write("\(index)\n", to: "r\(index).txt", in: teammate)
                try await fixture.commitAll("Remote \(index)", in: teammate)
            }
            try await fixture.git(["push", "-q"], in: teammate)
            try await fixture.git(["fetch", "-q"], in: clone)
        }
        let other = try await fixture.makeRepo("other")
        let persistence = RepositoryPersistence(fileURL: fixture.base.appendingPathComponent("repositories.json"))
        try persistence.save([Repository(path: other), Repository(path: clone)])
        let store = RepositoryStore(runner: fixture.runner, persistence: persistence, watchesFiles: false)
        store.loadSaved()
        await store.refreshAll()
        let model = PopoverModel(store: store, launcher: .inert)
        let id = try XCTUnwrap(model.items.first { $0.repository.displayName == "clone" }).id
        return (model, id)
    }

    func testClickShowsTheRepositoryAtItsIncomingCommits() async throws {
        let (model, id) = try await makeModel(behind: 2)
        model.setTab(.history, for: id)
        model.searchText = "other" // hides it
        model.show(.repository(id: id, name: "clone", upstream: "origin/main", count: 2))

        XCTAssertEqual(model.expandedID, id)
        XCTAssertEqual(model.draft(id).tab, .changes)
        XCTAssertTrue(model.isIncomingExpanded(id))
        XCTAssertEqual(model.searchText, "", "a search that hid it is cleared")
        XCTAssertTrue(model.store?.visibleItems.contains { $0.id == id } ?? false)
        XCTAssertEqual(model.takeFocusOnOpen(), .incomingHeader(id))
        XCTAssertNil(model.takeFocusOnOpen(), "only the next opening")
    }

    func testClickAfterPullingFocusesTheRow() async throws {
        let (model, id) = try await makeModel(behind: 0)
        model.showIncoming(id)
        XCTAssertEqual(model.expandedID, id)
        XCTAssertFalse(model.isIncomingExpanded(id))
        XCTAssertEqual(model.takeFocusOnOpen(), .row(id))
    }

    func testSummaryClickShowsEveryRepositoryToPull() async throws {
        let (model, id) = try await makeModel(behind: 1)
        model.toggleExpanded(id)
        model.searchText = "zzz"
        model.show(.summary([.init(id: id, name: "clone", count: 1)]))
        XCTAssertEqual(model.filter, .needsPull)
        XCTAssertNil(model.expandedID)
        XCTAssertEqual(model.store?.visibleItems.map(\.id), [id])
        XCTAssertNil(model.takeFocusOnOpen(), "search, as usual")
    }

    func testClickForARepositoryNoLongerListedDoesNothing() async throws {
        let (model, _) = try await makeModel(behind: 1)
        model.showIncoming(UUID())
        XCTAssertNil(model.expandedID)
        XCTAssertNil(model.takeFocusOnOpen())
    }
}
