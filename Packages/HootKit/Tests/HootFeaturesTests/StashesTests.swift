import Foundation
import HootCore
import HootDesign
@testable import HootFeatures
import HootGit
import HootTestSupport
import XCTest

/// Stashes model, side-panel diff, pop conflict handling, and keyboard focus (Phase 15).
@MainActor
final class StashesTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUp() async throws {
        fixture = try GitFixture()
    }

    override func tearDown() async throws {
        fixture = nil
    }

    private final class StubHost: PopoverHost {
        var stashMessage: String?
        var confirmsDrop = true
        var sidePanel: SidePanelContent?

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

        func promptStashMessage() async -> String? {
            stashMessage
        }

        func confirmDropStash(message _: String) async -> Bool {
            confirmsDrop
        }
    }

    private struct Harness {
        let model: PopoverModel
        let id: UUID
        let host: StubHost
    }

    private func makeModel(for repoURL: URL) async throws -> Harness {
        let persistence = RepositoryPersistence(fileURL: fixture.base.appendingPathComponent("repositories.json"))
        try persistence.save([Repository(path: repoURL)])
        let store = RepositoryStore(runner: fixture.runner, persistence: persistence, watchesFiles: false)
        store.loadSaved()
        await store.refreshAll()
        let host = StubHost()
        let model = PopoverModel(store: store, launcher: .inert)
        model.host = host
        let id = try XCTUnwrap(model.items.first).id
        model.toggleExpanded(id)
        return Harness(model: model, id: id, host: host)
    }

    private func waitUntilIdle(_ model: PopoverModel, id: UUID) async throws {
        for _ in 0 ..< 200 {
            if model.pending[id] == nil, model.item(id)?.snapshot.busyAction == nil {
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("timed out waiting for stash action to finish")
    }

    private func waitForStashLoaded(_ model: PopoverModel) async throws {
        for _ in 0 ..< 200 {
            if case .loaded? = model.openStash?.state {
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("timed out waiting for stash diff to load")
    }

    func testStashApplyPopAndDropLifecycle() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("edited\n", to: "README.md", in: dir)
        try fixture.write("scratch\n", to: "notes.txt", in: dir)

        let harness = try await makeModel(for: dir)
        let (model, id, host) = (harness.model, harness.id, harness.host)
        host.stashMessage = "WIP notes"
        model.stashChanges(id)
        // Wait for Task to enter pending and finish.
        try await Task.sleep(for: .milliseconds(50))
        try await waitUntilIdle(model, id: id)

        XCTAssertEqual(model.item(id)?.snapshot.changedFileCount, 0)
        XCTAssertTrue(model.isStashesExpanded(id))
        let stashes = model.stashes(for: id)
        XCTAssertEqual(stashes.map(\.message), ["WIP notes"])

        // Click opens stash diff in side panel with both tracked and untracked files.
        let entry = try XCTUnwrap(stashes.first)
        model.toggleStash(id, entry)
        XCTAssertEqual(host.sidePanel, .stash)
        try await waitForStashLoaded(model)
        let paths = Set(model.openStash?.model?.files.map(\.path) ?? [])
        XCTAssertTrue(paths.contains("README.md"))
        XCTAssertTrue(paths.contains("notes.txt"))

        // Apply restores files and keeps stash.
        model.applyStash(id, entry)
        try await Task.sleep(for: .milliseconds(30))
        try await waitUntilIdle(model, id: id)
        XCTAssertEqual(model.stashes(for: id).count, 1)
        XCTAssertEqual(model.item(id)?.snapshot.changedFileCount, 2)

        // Drop cancelled leaves stash intact.
        host.confirmsDrop = false
        model.dropStash(id, entry)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(model.stashes(for: id).count, 1)

        // Drop confirmed removes stash and closes side panel.
        host.confirmsDrop = true
        model.dropStash(id, entry)
        try await Task.sleep(for: .milliseconds(50))
        try await waitUntilIdle(model, id: id)
        XCTAssertTrue(model.stashes(for: id).isEmpty)
        XCTAssertNil(model.openStash)
        XCTAssertNil(host.sidePanel)
    }

    func testPopStashConflictKeepsStashAndShowsError() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("base\n", to: "README.md", in: dir)
        try await fixture.commitAll("Base", in: dir)

        try fixture.write("stash version\n", to: "README.md", in: dir)
        try await fixture.git(["stash", "push", "--include-untracked", "-m", "Conflicting edit"], in: dir)

        try fixture.write("main version\n", to: "README.md", in: dir)
        try await fixture.commitAll("Main edit", in: dir)

        let harness = try await makeModel(for: dir)
        let (model, id, host) = (harness.model, harness.id, harness.host)
        await model.loadStashes(id)
        model.toggleStashesExpanded(id)
        let entry = try XCTUnwrap(model.stashes(for: id).first)

        model.showStash(id, entry)
        try await waitForStashLoaded(model)

        model.popStash(id, entry)
        try await Task.sleep(for: .milliseconds(50))
        try await waitUntilIdle(model, id: id)

        // Stash remains in place, error is recorded inline, side panel closes, footer informs user.
        XCTAssertEqual(model.stashes(for: id).map(\.message), ["Conflicting edit"])
        XCTAssertEqual(model.stashErrors[id]?.action, .popStash)
        if case .mergeConflict = model.stashErrors[id]?.error.kind {
            // expected
        } else {
            XCTFail("Expected .mergeConflict, got \(String(describing: model.stashErrors[id]?.error.kind))")
        }
        XCTAssertNil(model.openStash)
        XCTAssertNil(host.sidePanel)
        XCTAssertEqual(model.footerMessage?.isSuccess, false)
        XCTAssertTrue(model.footerMessage?.text.contains("kept in place") == true)
    }

    func testKeyboardFocusVisitsStashesAndFollowsDiff() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("one\n", to: "README.md", in: dir)
        try await fixture.git(["stash", "push", "--include-untracked", "-m", "First"], in: dir)
        try fixture.write("two\n", to: "README.md", in: dir)
        try await fixture.git(["stash", "push", "--include-untracked", "-m", "Second"], in: dir)

        let harness = try await makeModel(for: dir)
        let (model, id) = (harness.model, harness.id)
        await model.loadStashes(id)

        // Folded: header is in focusOrder, rows aren't.
        XCTAssertTrue(model.focusOrder.contains(.stashHeader(id)))
        XCTAssertFalse(model.focusOrder.contains {
            if case .stash = $0 {
                true
            } else {
                false
            }
        })

        // Unfolded: header + both stash rows.
        model.toggleStashesExpanded(id)
        let stashes = model.stashes(for: id)
        XCTAssertEqual(stashes.count, 2)
        XCTAssertTrue(model.focusOrder.contains(.stash(id, stashes[0].hash)))
        XCTAssertTrue(model.focusOrder.contains(.stash(id, stashes[1].hash)))

        // Opening first stash and pressing ↓ swaps side panel to second stash.
        model.focus = .stash(id, stashes[0].hash)
        model.showStash(id, stashes[0])
        model.moveFocus(by: 1)
        XCTAssertEqual(model.focus, .stash(id, stashes[1].hash))
        XCTAssertEqual(model.openStash?.stash.hash, stashes[1].hash)

        // Esc from stash row returns focus to repository row.
        XCTAssertTrue(model.handleEscape())
        XCTAssertEqual(model.focus, .row(id))
    }
}
