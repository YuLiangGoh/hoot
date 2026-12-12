import Foundation
import HootCore
import HootDesign
@testable import HootFeatures
import HootGit
import HootTestSupport
import XCTest

/// Answers the abort confirmation and records side panel width changes.
private final class MergeStubHost: PopoverHost {
    var confirmsAbort = true
    var abortAskedFor: String?
    var sidePanel: SidePanelContent?
    var widthChanges = 0

    func openSettings() {}
    func chooseFolder(title _: String, prompt _: String, message _: String) async -> URL? {
        nil
    }

    func confirmRemove(name _: String) async -> Bool {
        false
    }

    func confirmDiscard(path _: String, movesToTrash _: Bool) async -> Bool {
        false
    }

    func setSidePanel(_ content: SidePanelContent?) {
        sidePanel = content
    }

    func sidePanelWidthChanged() {
        widthChanges += 1
    }

    func confirmAbortMerge(branch: String) async -> Bool {
        abortAskedFor = branch
        return confirmsAbort
    }
}

private struct MergeSetup {
    let model: PopoverModel
    let id: UUID
    let host: MergeStubHost
}

/// Merge Into Current Branch… and conflicts in the popover and graph window (Phase 22), on real repositories.
@MainActor
final class MergeTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUp() async throws {
        fixture = try GitFixture()
    }

    override func tearDown() async throws {
        fixture = nil
    }

    private func makeModel(for repoURL: URL) async throws -> MergeSetup {
        let persistence = RepositoryPersistence(fileURL: fixture.base.appendingPathComponent("repositories.json"))
        try persistence.save([Repository(path: repoURL)])
        let store = RepositoryStore(runner: fixture.runner, persistence: persistence, watchesFiles: false)
        store.loadSaved()
        await store.refreshAll()
        let model = PopoverModel(store: store, launcher: .inert)
        let host = MergeStubHost()
        model.host = host
        let id = try XCTUnwrap(model.items.first).id
        model.toggleExpanded(id)
        return MergeSetup(model: model, id: id, host: host)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0 ..< 300 {
            if condition() {
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("timed out")
    }

    private func waitUntilIdle(_ model: PopoverModel, id: UUID) async throws {
        try await waitUntil { model.pending[id] == nil && model.item(id)?.snapshot.busyAction == nil }
    }

    /// `main` and `feature` both change shared.txt; `clean` adds a file of its own.
    private func repo() async throws -> URL {
        let dir = try await fixture.makeRepo()
        try fixture.write("base\n", to: "shared.txt", in: dir)
        try await fixture.commitAll("Add shared", in: dir)
        try await fixture.git(["switch", "-q", "-c", "feature"], in: dir)
        try fixture.write("theirs\n", to: "shared.txt", in: dir)
        try await fixture.commitAll("Feature edit", in: dir)
        try await fixture.git(["switch", "-q", "-c", "clean", "main"], in: dir)
        try fixture.write("new\n", to: "new.txt", in: dir)
        try await fixture.commitAll("Add new", in: dir)
        try await fixture.git(["switch", "-q", "main"], in: dir)
        try fixture.write("ours\n", to: "shared.txt", in: dir)
        try await fixture.commitAll("Main edit", in: dir)
        return dir
    }

    private func branch(_ model: PopoverModel, _ id: UUID, _ name: String) async throws -> Branch {
        model.openBranchSwitcher(id)
        await model.loadBranches(id)
        return try XCTUnwrap(model.filteredBranches(id).first { $0.name == name })
    }

    private func openLoadedSheet(_ model: PopoverModel, _ id: UUID, _ name: String) async throws -> MergeSheetModel {
        let target = try await branch(model, id, name)
        model.openMerge(id, branch: target)
        let sheet = try XCTUnwrap(model.mergeSheet)
        try await waitUntil { sheet.preview != nil }
        return sheet
    }

    // MARK: - Popover

    func testSwitcherOpensTheSheetAndMergesCleanly() async throws {
        let setup = try await makeModel(for: repo())
        let model = setup.model
        let id = setup.id
        let sheet = try await openLoadedSheet(model, id, "clean")
        XCTAssertFalse(model.isBranchSwitcherOpen(id), "the sheet takes the switcher's place")
        XCTAssertEqual(model.focus, .mergeMessage(id))
        XCTAssertEqual(sheet.preview?.incomingCount, 1)
        XCTAssertEqual(sheet.mode, .fastForwardWhenPossible)
        XCTAssertEqual(sheet.message, "Merge branch 'clean' into main")
        XCTAssertTrue(sheet.usesMessage)
        XCTAssertNotNil(sheet.unavailableReason(.fastForwardOnly))
        XCTAssertTrue(model.focusOrder.contains(.mergeMessage(id)))

        sheet.message = "  "
        XCTAssertFalse(sheet.canMerge, "a merge commit needs a message")
        sheet.message = "Merge clean"
        model.performMerge()
        try await waitUntilIdle(model, id: id)
        XCTAssertNil(model.mergeSheet)
        XCTAssertEqual(model.focus, .row(id))
        let footer = try XCTUnwrap(model.footerMessage)
        XCTAssertTrue(footer.isSuccess)
        XCTAssertTrue(footer.text.hasPrefix("Merged clean into main, "), footer.text)
        XCTAssertEqual(model.item(id)?.snapshot.status?.operationInProgress, nil)
    }

    func testEscapeClosesTheSheet() async throws {
        let setup = try await makeModel(for: repo())
        let model = setup.model
        let id = setup.id
        _ = try await openLoadedSheet(model, id, "clean")
        XCTAssertTrue(model.handleEscape())
        XCTAssertNil(model.mergeSheet)
        XCTAssertEqual(model.focus, .row(id))
    }

    func testConflictThenKeepTheirsThenCommit() async throws {
        let dir = try await repo()
        let setup = try await makeModel(for: dir)
        let model = setup.model
        let id = setup.id
        let host = setup.host
        _ = try await openLoadedSheet(model, id, "feature")
        model.performMerge()
        try await waitUntilIdle(model, id: id)
        XCTAssertNil(model.mergeSheet)
        XCTAssertEqual(model.draft(id).tab, .changes)
        XCTAssertEqual(model.draft(id).message, "Merge branch 'feature' into main", "the merge message waits in Changes")
        XCTAssertEqual(model.footerMessage?.isSuccess, false)

        let item = try XCTUnwrap(model.item(id))
        XCTAssertEqual(item.snapshot.status?.operationInProgress, .merge)
        let conflicted = try XCTUnwrap(item.snapshot.status?.changes.first)
        XCTAssertEqual(conflicted.path, "shared.txt")
        XCTAssertEqual(conflicted.conflictNote, "both changed")
        XCTAssertTrue(model.showsConflictActions(id, conflicted))
        XCTAssertTrue(model.conflictMarkersLeft(id, conflicted))
        XCTAssertEqual(model.commitBlocker(item), .unresolvedConflicts(path: "shared.txt"))

        // The diff compares ours with theirs, side by side, and the panel widens for it.
        model.showDiff(id, conflicted)
        try await waitUntil { model.openDiffConflictSides != nil }
        XCTAssertEqual(model.openDiffConflictSides, ConflictSides(ours: "main", theirs: "feature"))
        XCTAssertEqual(host.widthChanges, 1)
        model.closeDiff()

        // Mark Resolved does nothing while the markers are there.
        model.markResolved(id, conflicted)
        XCTAssertNil(model.pending[id])

        model.resolveConflict(id, conflicted, keeping: .theirs)
        try await waitUntilIdle(model, id: id)
        XCTAssertEqual(try fixture.read("shared.txt", in: dir), "theirs\n")
        XCTAssertEqual(model.footerMessage?.text, "Kept theirs for shared.txt.")
        let resolved = try XCTUnwrap(model.item(id))
        XCTAssertFalse(resolved.snapshot.status?.hasConflicts ?? true)
        XCTAssertNil(model.commitBlocker(resolved))

        model.commit(id, andPush: false)
        try await waitUntilIdle(model, id: id)
        XCTAssertNil(model.item(id)?.snapshot.status?.operationInProgress)
        let parents = try await fixture.git(["log", "-1", "--format=%P"], in: dir)
        XCTAssertEqual(parents.split(separator: " ").count, 2)
    }

    func testKeepOursLeavesNothingChangedButCommitStillFinishes() async throws {
        let dir = try await repo()
        let setup = try await makeModel(for: dir)
        let model = setup.model
        let id = setup.id
        _ = try await openLoadedSheet(model, id, "feature")
        model.performMerge()
        try await waitUntilIdle(model, id: id)
        let conflicted = try XCTUnwrap(model.item(id)?.snapshot.status?.changes.first)
        model.resolveConflict(id, conflicted, keeping: .ours)
        try await waitUntilIdle(model, id: id)
        let item = try XCTUnwrap(model.item(id))
        XCTAssertEqual(item.snapshot.changedFileCount, 0)
        XCTAssertEqual(item.snapshot.status?.operationInProgress, .merge)
        XCTAssertNil(model.commitBlocker(item), "Commit finishes the merge even with nothing changed")
        model.commit(id, andPush: false)
        try await waitUntilIdle(model, id: id)
        XCTAssertNil(model.item(id)?.snapshot.status?.operationInProgress)
    }

    func testAbortMergeConfirmsFirst() async throws {
        let dir = try await repo()
        let setup = try await makeModel(for: dir)
        let model = setup.model
        let id = setup.id
        let host = setup.host
        _ = try await openLoadedSheet(model, id, "feature")
        model.performMerge()
        try await waitUntilIdle(model, id: id)

        host.confirmsAbort = false
        model.abortMerge(id)
        try await Task.sleep(for: .milliseconds(50))
        try await waitUntilIdle(model, id: id)
        XCTAssertEqual(host.abortAskedFor, "main")
        XCTAssertEqual(model.item(id)?.snapshot.status?.operationInProgress, .merge)

        host.confirmsAbort = true
        model.abortMerge(id)
        try await waitUntil { model.item(id)?.snapshot.status?.operationInProgress == nil }
        try await waitUntilIdle(model, id: id)
        XCTAssertEqual(try fixture.read("shared.txt", in: dir), "ours\n")
        XCTAssertEqual(model.draft(id).message, "")
        XCTAssertEqual(model.footerMessage?.text, "Aborted the merge. main is back to how it was.")
    }

    func testDirtyTreeOffersStashAndMerge() async throws {
        let dir = try await repo()
        try fixture.write("my edit\n", to: "shared.txt", in: dir)
        let setup = try await makeModel(for: dir)
        let model = setup.model
        let id = setup.id
        let sheet = try await openLoadedSheet(model, id, "feature")
        model.performMerge()
        try await waitUntilIdle(model, id: id)
        XCTAssertNotNil(model.mergeSheet, "the sheet stays open to say why")
        XCTAssertTrue(sheet.offersStash)
        XCTAssertEqual(
            try ErrorCopy.message(XCTUnwrap(sheet.error), action: .merge),
            "Merging would overwrite your uncommitted changes in `shared.txt`. "
                + "Commit them first, or stash them for the merge and put them back after."
        )

        model.performMerge(stashingChanges: true)
        try await waitUntilIdle(model, id: id)
        // It conflicts, so the changes stay stashed and the footer says so.
        XCTAssertNil(model.mergeSheet)
        XCTAssertEqual(model.item(id)?.snapshot.status?.operationInProgress, .merge)
        XCTAssertEqual(model.footerMessage?.text, "Conflicts in 1 file. Your changes are in the stash.")
    }

    func testNothingToMergeShowsDone() async throws {
        let dir = try await repo()
        try await fixture.git(["merge", "-q", "clean", "-m", "Merge clean"], in: dir)
        let setup = try await makeModel(for: dir)
        let model = setup.model
        let id = setup.id
        let sheet = try await openLoadedSheet(model, id, "clean")
        XCTAssertTrue(sheet.preview?.isUpToDate ?? false)
        XCTAssertFalse(sheet.canMerge)
    }

    func testCurrentBranchHasNoMergeItem() async throws {
        let setup = try await makeModel(for: repo())
        let model = setup.model
        let id = setup.id
        let current = try await branch(model, id, "main")
        model.openMerge(id, branch: current)
        XCTAssertNil(model.mergeSheet)
    }

    // MARK: - Graph window

    func testGraphMergeMenuAndMerge() async throws {
        let dir = try await repo()
        let setup = try await makeModel(for: dir)
        let model = setup.model
        let id = setup.id
        let store = try XCTUnwrap(model.store)
        let graph = GraphModel(
            repositoryID: id,
            repositoryName: "repo",
            store: store,
            defaults: UserDefaults(suiteName: "MergeTests-\(UUID().uuidString)") ?? .standard
        )
        await graph.load()
        let clean = try XCTUnwrap(graph.localBranches.first { $0.name == "clean" })
        let main = try XCTUnwrap(graph.localBranches.first { $0.name == "main" })
        XCTAssertEqual(graph.mergeMenuTitle(for: clean), "Merge “clean” into main…")
        XCTAssertNil(graph.mergeMenuTitle(for: main), "not the current branch")

        graph.openMerge(clean)
        let sheet = try XCTUnwrap(graph.mergeSheet)
        try await waitUntil { sheet.preview != nil }
        graph.performMerge()
        try await waitUntil { graph.mergeSheet == nil && graph.statusMessage != nil }
        XCTAssertTrue(graph.statusMessage?.hasPrefix("Merged clean into main, ") ?? false, graph.statusMessage ?? "")
    }
}
