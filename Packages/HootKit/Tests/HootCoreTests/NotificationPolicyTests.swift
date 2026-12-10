import Foundation
@testable import HootCore
import HootTestSupport
import XCTest

final class NotificationPolicyTests: XCTestCase {
    private let web = UUID()
    private let mobile = UUID()

    private func result(
        _ id: UUID? = nil,
        _ name: String = "web-frontend",
        upstream: String? = "origin/main",
        before: Int,
        after: Int,
        group: Bool? = nil
    ) -> FetchedBehind {
        FetchedBehind(id: id ?? web, name: name, upstream: upstream, before: before, after: after, groupSetting: group)
    }

    private func notification(
        _ results: [FetchedBehind],
        enabled: Bool = true,
        byUser: Bool = false,
        popoverOpen: Bool = false
    ) -> NewCommitsNotification? {
        NotificationPolicy.notification(for: results, isEnabled: enabled, fetchedByUser: byUser, popoverIsOpen: popoverOpen)
    }

    func testWentUpNotifiesWithTheNewCommitsOnly() {
        let sent = notification([result(before: 2, after: 5)])
        XCTAssertEqual(sent, .repository(id: web, name: "web-frontend", upstream: "origin/main", count: 3))
        XCTAssertEqual(sent?.title, "web-frontend")
        XCTAssertEqual(sent?.body, "3 new commits on origin/main")
        XCTAssertEqual(notification([result(before: 0, after: 1)])?.body, "1 new commit on origin/main")
    }

    func testUnchangedOrWentDownStaysQuiet() {
        XCTAssertNil(notification([result(before: 3, after: 3)]))
        XCTAssertNil(notification([result(before: 3, after: 0)]), "you pulled")
        XCTAssertNil(notification([]))
    }

    func testNoUpstreamStaysQuiet() {
        XCTAssertNil(notification([result(upstream: nil, before: 0, after: 2)]))
    }

    func testFetchedByYouStaysQuiet() {
        XCTAssertNil(notification([result(before: 0, after: 2)], byUser: true))
    }

    func testPopoverOpenStaysQuiet() {
        XCTAssertNil(notification([result(before: 0, after: 2)], popoverOpen: true))
    }

    func testSettingOffStaysQuiet() {
        XCTAssertNil(notification([result(before: 0, after: 2)], enabled: false))
    }

    func testGroupOverridesTheAppWideSetting() {
        XCTAssertNotNil(notification([result(before: 0, after: 2, group: true)], enabled: false), "group on, app off")
        XCTAssertNil(notification([result(before: 0, after: 2, group: false)], enabled: true), "group off, app on")
        // Only the repositories whose setting is on count toward a summary.
        let mixed = notification([
            result(before: 0, after: 2, group: false),
            result(mobile, "mobile-app", before: 1, after: 2),
        ])
        XCTAssertEqual(mixed, .repository(id: mobile, name: "mobile-app", upstream: "origin/main", count: 1))
    }

    func testSeveralRepositoriesBecomeOneSummary() {
        let sent = notification([
            result(before: 0, after: 3),
            result(mobile, "mobile-app", upstream: "origin/release/2.4", before: 2, after: 4),
            result(UUID(), "docs-site", before: 1, after: 1),
        ])
        XCTAssertEqual(sent, .summary([
            .init(id: web, name: "web-frontend", count: 3),
            .init(id: mobile, name: "mobile-app", count: 2),
        ]))
        XCTAssertEqual(sent?.title, "New commits in 2 repositories")
        XCTAssertEqual(sent?.body, "web-frontend and mobile-app")
    }

    func testSummaryListsAtMostThreeNamesThenCountsTheRest() {
        XCTAssertEqual(NewCommitsNotification.list(["a", "b", "c"]), "a, b and c")
        XCTAssertEqual(NewCommitsNotification.list(["a", "b", "c", "d"]), "a, b, c and d")
        XCTAssertEqual(NewCommitsNotification.list(["a", "b", "c", "d", "e"]), "a, b, c and 2 others")
    }
}

/// The store's side: background fetches report each repository's incoming count; yours don't.
@MainActor
final class BackgroundFetchReportTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUp() async throws {
        fixture = try GitFixture()
    }

    private func makeStore() -> RepositoryStore {
        RepositoryStore(
            runner: fixture.runner,
            persistence: RepositoryPersistence(fileURL: fixture.url("support").appendingPathComponent("repositories.json")),
            conditions: FixedConditions(allowsBackgroundFetch: true),
            watchesFiles: false,
            autoFetchTick: .milliseconds(50)
        )
    }

    private func teammatePushes(_ count: Int, to remote: URL) async throws {
        let teammate = try await fixture.makeTeammate(of: remote, name: "teammate-\(UUID().uuidString.prefix(6))")
        for index in 1 ... count {
            try fixture.write("\(index)\n", to: "theirs-\(index).txt", in: teammate)
            try await fixture.commitAll("Their change \(index)", in: teammate)
        }
        try await fixture.git(["push", "-q"], in: teammate)
    }

    func testBackgroundFetchReportsTheIncomingCountBeforeAndAfter() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        let store = makeStore()
        await store.start()
        defer { store.stop() }
        let id = try await store.add(clone).id
        try await teammatePushes(2, to: remote)

        var reports: [[FetchedBehind]] = []
        store.onBackgroundFetch = { reports.append($0) }
        await store.fetchInBackground([id])
        XCTAssertEqual(reports, [[FetchedBehind(id: id, name: "clone", upstream: "origin/main", before: 0, after: 2)]])
    }

    func testAFetchYouStartIsNotReported() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        let store = makeStore()
        await store.start()
        defer { store.stop() }
        let id = try await store.add(clone).id
        try await teammatePushes(1, to: remote)

        var reports: [[FetchedBehind]] = []
        store.onBackgroundFetch = { reports.append($0) }
        try await store.fetch(id)
        await store.refreshAndFetchAll()
        XCTAssertEqual(store.items.first?.snapshot.behind, 1)
        XCTAssertEqual(reports, [], "Fetch and Refresh are yours")
    }

    func testAutoFetchReportsAndCarriesTheGroupSetting() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        let store = makeStore()
        await store.start()
        defer { store.stop() }
        let id = try await store.add(clone).id
        let group = store.addGroup(named: "Work")
        store.move(id, toGroup: group.id)
        store.setSettings(GroupSettings(notifiesAboutNewCommits: false), forGroup: group.id)
        try await teammatePushes(1, to: remote)

        var reports: [[FetchedBehind]] = []
        store.onBackgroundFetch = { reports.append($0) }
        store.autoFetchInterval = .fiveMinutes
        let start = ContinuousClock.now
        while reports.isEmpty, ContinuousClock.now - start < .seconds(3) {
            try await Task.sleep(for: .milliseconds(20))
        }
        let report = try XCTUnwrap(reports.first?.first)
        XCTAssertEqual(report.after, 1)
        XCTAssertEqual(report.groupSetting, false)
    }
}
