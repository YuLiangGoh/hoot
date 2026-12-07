import Foundation
@testable import HootCore
import HootGit
import HootTestSupport
import XCTest

/// Groups (Phase 10): saving, sections, Group by Folder… and per-group settings.
final class RepoGroupPersistenceTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUpWithError() throws {
        fixture = try GitFixture()
    }

    private var persistence: RepositoryPersistence {
        RepositoryPersistence(fileURL: fixture.url("support").appendingPathComponent("repositories.json"))
    }

    private func writeFile(_ json: String) throws {
        let file = persistence.fileURL
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try json.write(to: file, atomically: true, encoding: .utf8)
    }

    func testGroupsRoundTrip() throws {
        let work = RepoGroup(
            name: "Work",
            isCollapsed: true,
            settings: GroupSettings(autoFetchInterval: .fiveMinutes, refreshesOnFileChange: false, editorID: "com.example.ed")
        )
        let repositories = [
            Repository(path: URL(fileURLWithPath: "/code/app"), groupID: work.id),
            Repository(path: URL(fileURLWithPath: "/code/lib")),
        ]
        try persistence.save(repositories, groups: [work, RepoGroup(name: "Personal")])
        let saved = persistence.loadAll()
        XCTAssertEqual(saved.repositories, repositories)
        XCTAssertEqual(saved.groups.map(\.name), ["Work", "Personal"])
        XCTAssertEqual(saved.groups.first, work)
    }

    /// A file from before groups still loads, and a list without groups is written as before.
    func testFileWithoutGroupsStaysVersionOne() throws {
        try writeFile("""
        {"version": 1, "repositories": [{"id": "\(UUID().uuidString)", "path": "file:///code/app",
          "displayName": "app", "isPinned": false}]}
        """)
        let saved = persistence.loadAll()
        XCTAssertEqual(saved.repositories.map(\.displayName), ["app"])
        XCTAssertNil(saved.repositories.first?.groupID)
        XCTAssertEqual(saved.groups, [])

        try persistence.save(saved.repositories)
        let text = try String(contentsOf: persistence.fileURL, encoding: .utf8)
        XCTAssertFalse(text.contains("groups"))
        XCTAssertFalse(text.contains("groupID"))
        XCTAssertTrue(text.contains("\"version\" : 1"))
    }

    func testGroupWithMissingFieldsGetsDefaults() throws {
        let id = UUID()
        try writeFile("""
        {"version": 1, "repositories": [], "groups": [{"id": "\(id.uuidString)", "name": "Work"}]}
        """)
        XCTAssertEqual(persistence.loadAll().groups, [RepoGroup(id: id, name: "Work")])
    }
}

final class RepoSectionTests: XCTestCase {
    private func item(_ name: String, group: RepoGroup? = nil) -> RepoItem {
        RepoItem(repository: Repository(path: URL(fileURLWithPath: "/code/\(name)"), groupID: group?.id))
    }

    func testNoGroupsMeansOneSectionWithoutHeader() {
        let items = [item("a"), item("b")]
        let sections = RepoList.sections(items, groups: [])
        XCTAssertEqual(sections.count, 1)
        XCTAssertNil(sections[0].group)
        XCTAssertEqual(sections[0].items, items)
    }

    func testSectionsFollowGroupOrderWithUngroupedLast() {
        let work = RepoGroup(name: "Work")
        let home = RepoGroup(name: "Home")
        let empty = RepoGroup(name: "Empty")
        let gone = RepoGroup(name: "Deleted")
        let items = [item("a", group: work), item("b"), item("c", group: home), item("d", group: work), item("e", group: gone)]
        let sections = RepoList.sections(items, groups: [home, empty, work])
        XCTAssertEqual(sections.map(\.group?.name), ["Home", "Work", nil], "empty groups are left out")
        XCTAssertEqual(sections[1].items.map(\.repository.displayName), ["a", "d"], "keeps the sorted order")
        XCTAssertEqual(sections[2].items.map(\.repository.displayName), ["b", "e"], "unknown group counts as ungrouped")
    }

    func testFolderSuggestionsNeedTwoUngroupedRepositories() {
        let group = RepoGroup(name: "Work")
        let repositories = [
            Repository(path: URL(fileURLWithPath: "/code/work/a")),
            Repository(path: URL(fileURLWithPath: "/code/work/b")),
            Repository(path: URL(fileURLWithPath: "/code/work/c")),
            Repository(path: URL(fileURLWithPath: "/code/home/a")),
            Repository(path: URL(fileURLWithPath: "/code/home/b")),
            Repository(path: URL(fileURLWithPath: "/code/solo/a")),
            Repository(path: URL(fileURLWithPath: "/code/old/a"), groupID: group.id),
            Repository(path: URL(fileURLWithPath: "/code/old/b")),
        ]
        let suggestions = RepoList.folderSuggestions(repositories)
        XCTAssertEqual(suggestions.map(\.name), ["work", "home"])
        XCTAssertEqual(suggestions[0].repositoryIDs, Array(repositories[0 ... 2].map(\.id)))
    }
}

@MainActor
final class RepositoryStoreGroupTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUp() async throws {
        fixture = try GitFixture()
    }

    private var persistence: RepositoryPersistence {
        RepositoryPersistence(fileURL: fixture.url("support").appendingPathComponent("repositories.json"))
    }

    private func makeStore(autoFetchTick: Duration = .seconds(30), allowsFetch: Bool = false) -> RepositoryStore {
        RepositoryStore(
            runner: fixture.runner,
            persistence: persistence,
            conditions: FixedConditions(allowsBackgroundFetch: allowsFetch),
            autoFetchTick: autoFetchTick
        )
    }

    private func waitUntil(_ timeout: Duration = .seconds(3), _ condition: () -> Bool) async -> Bool {
        let start = ContinuousClock.now
        while ContinuousClock.now - start < timeout {
            if condition() {
                return true
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    func testGroupChangesAreSavedAndDeletingUngroups() async throws {
        let store = makeStore()
        store.refreshesOnFileChange = false
        let app = try await store.add(fixture.makeRepo("app"))
        let lib = try await store.add(fixture.makeRepo("lib"))
        let work = store.addGroup(named: "  Work ")
        let home = store.addGroup(named: "")
        XCTAssertEqual(store.groups.map(\.name), ["Work", "New Group"])

        store.renameGroup(home.id, to: "Home")
        store.move(app.id, toGroup: work.id)
        store.move(lib.id, toGroup: home.id)
        store.setCollapsed(work.id, true)
        store.moveGroups(fromOffsets: [1], toOffset: 0)
        XCTAssertEqual(store.visibleSections.map(\.group?.name), ["Home", "Work"])

        let saved = persistence.loadAll()
        XCTAssertEqual(saved.groups.map(\.name), ["Home", "Work"])
        XCTAssertEqual(saved.groups.last?.isCollapsed, true)
        XCTAssertEqual(saved.repositories.first { $0.id == app.id }?.groupID, work.id)

        store.deleteGroup(home.id)
        XCTAssertNil(store.items.first { $0.id == lib.id }?.repository.groupID, "its repositories stay, ungrouped")
        XCTAssertEqual(store.visibleSections.map(\.group?.name), ["Work", nil])
        XCTAssertEqual(persistence.loadAll().groups.map(\.name), ["Work"])

        let reloaded = makeStore()
        reloaded.loadSaved()
        XCTAssertEqual(reloaded.groups.map(\.name), ["Work"])
        XCTAssertEqual(reloaded.group(of: app.id)?.name, "Work")
    }

    /// Refresh and auto-fetch go down the list as it's shown: groups first, whatever is searched.
    func testDisplayOrderFollowsTheListIgnoringSearch() async throws {
        let store = makeStore()
        store.refreshesOnFileChange = false
        let app = try await store.add(fixture.makeRepo("app"))
        let lib = try await store.add(fixture.makeRepo("lib"))
        let tool = try await store.add(fixture.makeRepo("tool"))
        store.move(lib.id, toGroup: store.addGroup(named: "Work").id)
        store.searchText = "app"
        store.filter = .needsPush
        let order = store.displayOrder
        XCTAssertEqual(Set(order), [app.id, lib.id, tool.id], "every repository, searched or not")
        XCTAssertEqual(order.first, lib.id, "the group comes first")

        store.searchText = ""
        store.filter = .all
        XCTAssertEqual(order, store.visibleSections.flatMap { $0.items.map(\.id) }, "as the list shows them")
    }

    func testGroupByFolderMakesGroupsOnce() async throws {
        let store = makeStore()
        store.refreshesOnFileChange = false
        try await store.add(fixture.makeRepo("work/api"))
        try await store.add(fixture.makeRepo("work/web"))
        try await store.add(fixture.makeRepo("solo/tool"))
        let suggestions = store.folderSuggestions
        XCTAssertEqual(suggestions.map(\.name), ["work"])

        store.applyFolderSuggestions(suggestions)
        XCTAssertEqual(store.groups.map(\.name), ["work"])
        XCTAssertEqual(store.visibleSections.map(\.items.count), [2, 1])
        XCTAssertEqual(store.folderSuggestions, [], "nothing left to suggest")

        // Not kept in sync: a repository added later to the folder stays ungrouped.
        try await store.add(fixture.makeRepo("work/docs"))
        XCTAssertEqual(store.visibleSections.last?.items.map(\.repository.displayName), ["docs", "tool"])
    }

    func testGroupSettingsOverrideTheAppWideOnes() async throws {
        let store = makeStore()
        store.refreshesOnFileChange = false
        store.autoFetchInterval = .fifteenMinutes
        let app = try await store.add(fixture.makeRepo("app"))
        let group = store.addGroup(named: "Quiet")
        store.move(app.id, toGroup: group.id)
        XCTAssertEqual(store.autoFetchInterval(for: app.id), .fifteenMinutes, "nil uses the app-wide setting")

        store.setSettings(GroupSettings(autoFetchInterval: .off, refreshesOnFileChange: true, editorID: "x"), forGroup: group.id)
        XCTAssertEqual(store.autoFetchInterval(for: app.id), .off)
        XCTAssertTrue(store.refreshesOnFileChange(for: app.id))
        XCTAssertEqual(store.editorID(for: app.id), "x")

        store.move(app.id, toGroup: nil)
        XCTAssertEqual(store.autoFetchInterval(for: app.id), .fifteenMinutes)
        XCTAssertFalse(store.refreshesOnFileChange(for: app.id))
    }

    /// Auto-fetch off app-wide still fetches a group that has it on, and only that group.
    func testAutoFetchFollowsEachGroupsInterval() async throws {
        let (_, grouped) = try await fixture.makeRemoteAndClone("grouped")
        let (_, other) = try await fixture.makeRemoteAndClone("other")
        let store = makeStore(autoFetchTick: .milliseconds(50), allowsFetch: true)
        store.autoFetchInterval = .off
        await store.start()
        defer { store.stop() }
        let groupedRepo = try await store.add(grouped)
        let otherRepo = try await store.add(other)
        let group = store.addGroup(named: "Busy")
        store.move(groupedRepo.id, toGroup: group.id)
        store.setSettings(GroupSettings(autoFetchInterval: .fiveMinutes), forGroup: group.id)

        let fetched = await waitUntil { store.items.first { $0.id == groupedRepo.id }?.snapshot.lastFetched != nil }
        XCTAssertTrue(fetched, "the group's interval applies")
        XCTAssertNil(store.items.first { $0.id == otherRepo.id }?.snapshot.lastFetched, "auto-fetch is off for the rest")
    }

    func testFileWatchingFollowsEachGroup() async throws {
        let store = makeStore()
        await store.start()
        defer { store.stop() }
        let app = try await store.add(fixture.makeRepo("app"))
        let lib = try await store.add(fixture.makeRepo("lib"))
        XCTAssertEqual(store.watchers.count, 2)

        let group = store.addGroup(named: "Unwatched")
        store.move(app.id, toGroup: group.id)
        store.setSettings(GroupSettings(refreshesOnFileChange: false), forGroup: group.id)
        XCTAssertEqual(Set(store.watchers.keys), [lib.id])

        store.refreshesOnFileChange = false
        XCTAssertTrue(store.watchers.isEmpty)

        store.setSettings(GroupSettings(refreshesOnFileChange: true), forGroup: group.id)
        let watching = await waitUntil { Set(store.watchers.keys) == [app.id] }
        XCTAssertTrue(watching, "the group turns watching on though it's off app-wide")
    }
}
