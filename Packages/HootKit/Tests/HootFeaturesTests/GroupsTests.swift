import AppKit
import Foundation
import HootCore
import HootDesign
@testable import HootFeatures
import HootGit
import SwiftUI
import XCTest

/// Groups in the popover (Phase 10): keyboard order, collapsing, search, and per-group editors.
@MainActor
final class PopoverGroupTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// a and b in Work, c in Home (collapsed), d ungrouped. Statuses aren't read (no Git needed).
    private struct Fixture {
        let model: PopoverModel
        let work: RepoGroup
        let home: RepoGroup
    }

    private func makeFixture(launcher: AppLauncher = .inert) throws -> Fixture {
        let work = RepoGroup(name: "Work", settings: GroupSettings(editorID: "dev.zed.Zed"))
        let home = RepoGroup(name: "Home", isCollapsed: true)
        let persistence = RepositoryPersistence(fileURL: directory.appendingPathComponent("repositories.json"))
        try persistence.save([
            Repository(path: directory.appendingPathComponent("a"), groupID: work.id),
            Repository(path: directory.appendingPathComponent("b"), groupID: work.id),
            Repository(path: directory.appendingPathComponent("c"), groupID: home.id),
            Repository(path: directory.appendingPathComponent("d")),
        ], groups: [work, home])
        let runner = try XCTUnwrap(GitRunner(preferredPath: nil))
        let store = RepositoryStore(runner: runner, persistence: persistence, watchesFiles: false)
        store.loadSaved()
        return Fixture(model: PopoverModel(store: store, launcher: launcher), work: work, home: home)
    }

    private func id(_ model: PopoverModel, _ name: String) throws -> UUID {
        try XCTUnwrap(model.items.first { $0.repository.displayName == name }).id
    }

    func testArrowsVisitHeadersAndSkipCollapsedRows() throws {
        let fixture = try makeFixture()
        let (model, work, home) = (fixture.model, fixture.work, fixture.home)
        let (rowA, rowB, rowD) = try (id(model, "a"), id(model, "b"), id(model, "d"))
        XCTAssertEqual(model.focusOrder, [.group(work.id), .row(rowA), .row(rowB), .group(home.id), .row(rowD)])
        model.focus = .search
        model.moveFocus(by: 1)
        XCTAssertEqual(model.focus, .group(work.id))
        model.moveFocus(by: 3)
        XCTAssertEqual(model.focus, .group(home.id))
        model.moveFocus(by: 1)
        XCTAssertEqual(model.focus, .row(rowD), "c is inside the collapsed group")
    }

    func testCollapsingClosesTheExpandedRepositoryAndFocusesTheHeader() throws {
        let fixture = try makeFixture()
        let (model, work) = (fixture.model, fixture.work)
        let rowA = try id(model, "a")
        model.expandedID = rowA
        model.focus = .commitMessage(rowA)
        model.toggleGroup(work.id)
        XCTAssertNil(model.expandedID)
        XCTAssertEqual(model.focus, .group(work.id))
        XCTAssertEqual(model.groups.first?.isCollapsed, true)
    }

    func testLeftAndRightArrowsCollapseAndExpand() throws {
        let fixture = try makeFixture()
        let (model, work, home) = (fixture.model, fixture.work, fixture.home)
        model.focus = try .row(id(model, "b"))
        XCTAssertTrue(model.collapseFocusedGroup(true), "← on a row collapses its group")
        XCTAssertEqual(model.focus, .group(work.id))
        XCTAssertFalse(model.collapseFocusedGroup(true), "already collapsed")
        model.focus = .group(home.id)
        XCTAssertTrue(model.collapseFocusedGroup(false))
        XCTAssertEqual(model.groups.last?.isCollapsed, false)
        model.focus = try .row(id(model, "d"))
        XCTAssertFalse(model.collapseFocusedGroup(true), "ungrouped rows have no group to collapse")
    }

    func testSearchOpensCollapsedGroups() throws {
        let fixture = try makeFixture()
        let (model, home) = (fixture.model, fixture.home)
        model.searchText = "c"
        let section = try XCTUnwrap(model.visibleSections.first)
        XCTAssertEqual(section.group?.id, home.id)
        XCTAssertFalse(model.isCollapsed(section))
        XCTAssertEqual(model.visibleSections.count, 1, "groups without matches are left out")
    }

    func testMoveToGroup() throws {
        let fixture = try makeFixture()
        let (model, work) = (fixture.model, fixture.work)
        let rowD = try id(model, "d")
        model.move(rowD, toGroup: work.id)
        XCTAssertEqual(model.visibleSections.map(\.items.count), [3, 1])
        model.move(rowD, toGroup: nil)
        XCTAssertEqual(model.visibleSections.map(\.items.count), [2, 1, 1])
    }

    /// A group's editor wins over the app-wide one, if it's installed.
    func testGroupEditorIsUsedForItsRepositories() throws {
        var launcher = AppLauncher(isInstalled: { _ in true }, open: { _, _ in }, reveal: { _ in }, copy: { _ in })
        launcher.preferredEditorID = { "com.microsoft.VSCode" }
        let model = try makeFixture(launcher: launcher).model
        XCTAssertEqual(try model.editor(for: id(model, "a"))?.bundleIdentifier, "dev.zed.Zed")
        XCTAssertEqual(try model.editor(for: id(model, "d"))?.bundleIdentifier, "com.microsoft.VSCode")
    }

    func testFooterSaysWhenAutoFetchVariesByGroup() throws {
        let fixture = try makeFixture()
        let (model, work) = (fixture.model, fixture.work)
        let store = try XCTUnwrap(model.store)
        store.autoFetchInterval = .fifteenMinutes
        XCTAssertEqual(OverviewPresentation.autoFetchText(store), "Auto-fetch every 15 min")
        store.setSettings(GroupSettings(autoFetchInterval: .off), forGroup: work.id)
        XCTAssertEqual(OverviewPresentation.autoFetchText(store), "Auto-fetch varies by group")
    }

    func testCollapsedSummaryAndLabel() {
        let header = GroupHeaderModel(name: "Work", count: 3, summary: "1 error, 2 with changes")
        XCTAssertEqual(header.accessibilityLabel(isCollapsed: true), "Work, 3 repositories, 1 error, 2 with changes")
        XCTAssertEqual(header.accessibilityLabel(isCollapsed: false), "Work, 3 repositories")
        XCTAssertEqual(OverviewPresentation.groupSummary([]), "All up to date")
    }
}

/// Settings → Repositories with groups: the pane keeps one height whatever is selected, so the
/// window doesn't resize (and move rows under the pointer) on every click.
@MainActor
final class RepositoriesPaneLayoutTests: XCTestCase {
    func testPaneHeightDoesNotDependOnSelection() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let work = RepoGroup(name: "Work", settings: GroupSettings(autoFetchInterval: .fiveMinutes))
        let persistence = RepositoryPersistence(fileURL: directory.appendingPathComponent("repositories.json"))
        try persistence.save(
            ["a", "b", "c"].map { Repository(path: directory.appendingPathComponent($0), groupID: $0 == "c" ? nil : work.id) },
            groups: [work]
        )
        let runner = try XCTUnwrap(GitRunner(preferredPath: nil))
        let store = RepositoryStore(runner: runner, persistence: persistence, watchesFiles: false)
        store.loadSaved()
        let launcher = AppLauncher(isInstalled: { _ in true }, open: { _, _ in }, reveal: { _ in }, copy: { _ in })
        let model = PopoverModel(store: store, launcher: launcher)
        let suite = "io.github.yulianggoh.hoot.tests.pane-layout"
        UserDefaults().removePersistentDomain(forName: suite)
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let settings = try AppSettings(defaults: XCTUnwrap(UserDefaults(suiteName: suite)))
        let repository = try XCTUnwrap(store.items.first).id

        func height(_ selection: RepositoryListSelection?) -> CGFloat {
            // As the Settings window hosts its panes.
            let view = RepositoriesPane(model: model, settings: settings, selection: selection)
                .scrollDisabled(true)
                .frame(width: SettingsWindow.width)
                .fixedSize(horizontal: false, vertical: true)
            return NSHostingView(rootView: view).fittingSize.height
        }
        let none = height(nil)
        XCTAssertEqual(height(.repository(repository)), none, accuracy: 0.5)
        XCTAssertEqual(height(.group(work.id)), none, accuracy: 0.5, "the group's options fit the space kept for them")
    }
}
