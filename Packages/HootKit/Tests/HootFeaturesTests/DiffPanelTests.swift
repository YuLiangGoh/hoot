import Foundation
import HootCore
import HootDesign
@testable import HootFeatures
import HootGit
import HootTestSupport
import XCTest

/// Quick diff (Phase 11) in the model, against real repositories: opening, swapping, reloading and
/// closing the side panel's diff, and the keyboard's way to it.
@MainActor
final class DiffPanelTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUp() async throws {
        fixture = try GitFixture()
    }

    override func tearDown() async throws {
        fixture = nil
    }

    final class PanelHost: PopoverHost {
        var visible: [Bool] = []
        func openSettings() {}
        func chooseFolder(title _: String, prompt _: String, message _: String) async -> URL? {
            nil
        }

        func confirmRemove(name _: String) async -> Bool {
            false
        }

        func confirmDiscard(path _: String, movesToTrash _: Bool) async -> Bool {
            true
        }

        var contents: [SidePanelContent?] = []
        func setSidePanel(_ content: SidePanelContent?) {
            visible.append(content != nil)
            contents.append(content)
        }

        var confirmsRevert = true
        var revertPrompts: [String] = []
        func confirmRevert(subject: String) async -> Bool {
            revertPrompts.append(subject)
            return confirmsRevert
        }

        var sidePanelFocus: [Bool] = []
        func focusSidePanel(_ focused: Bool) {
            sidePanelFocus.append(focused)
        }
    }

    fileprivate var host = PanelHost()

    fileprivate struct Setup {
        let model: PopoverModel
        let id: UUID
        let repo: URL
    }

    /// A repository with `a.txt` modified and `b.txt` new, expanded on Changes.
    fileprivate func makeModel() async throws -> Setup {
        let repo = try await fixture.makeRepo()
        try fixture.write("one\n", to: "a.txt", in: repo)
        try await fixture.commitAll("A", in: repo)
        try fixture.write("one\ntwo\n", to: "a.txt", in: repo)
        try fixture.write("new\n", to: "b.txt", in: repo)
        let persistence = RepositoryPersistence(fileURL: fixture.base.appendingPathComponent("repositories.json"))
        try persistence.save([Repository(path: repo)])
        let store = RepositoryStore(runner: fixture.runner, persistence: persistence, watchesFiles: false)
        store.loadSaved()
        await store.refreshAll()
        let model = PopoverModel(store: store, launcher: .inert)
        model.host = host
        let id = try XCTUnwrap(model.items.first).id
        model.toggleExpanded(id)
        return Setup(model: model, id: id, repo: repo)
    }

    fileprivate func change(_ model: PopoverModel, _ id: UUID, _ path: String) throws -> FileChange {
        try XCTUnwrap(model.item(id)?.snapshot.status?.changes.first { $0.path == path })
    }

    /// Waits until the open diff has loaded, and returns its lines' text.
    fileprivate func loadedLines(_ model: PopoverModel) async throws -> [String] {
        for _ in 0 ..< 200 {
            if case .loaded = model.openDiff?.state {
                return model.openDiff?.rows.filter { $0.kind != .hunk }.map(\.text) ?? []
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("the diff didn't load: \(String(describing: model.openDiff?.state))")
        return []
    }

    func testOpenSwapAndClose() async throws {
        let setup = try await makeModel()
        let (model, id) = (setup.model, setup.id)
        try model.toggleDiff(id, change(model, id, "a.txt"))
        XCTAssertEqual(host.visible, [true], "the side panel opens")
        let first = try await loadedLines(model)
        XCTAssertEqual(first, ["one", "two"])
        XCTAssertTrue(try model.isDiffOpen(id, change(model, id, "a.txt")))

        try model.toggleDiff(id, change(model, id, "b.txt"))
        let second = try await loadedLines(model)
        XCTAssertEqual(second, ["new"])
        XCTAssertEqual(host.visible, [true], "swapping doesn't close and reopen the panel")

        try model.toggleDiff(id, change(model, id, "b.txt"))
        XCTAssertNil(model.openDiff, "the same file again closes it")
        XCTAssertEqual(host.visible, [true, false])
    }

    func testReloadsWhenTheFileChanges() async throws {
        let setup = try await makeModel()
        let (model, id, repo) = (setup.model, setup.id, setup.repo)
        try model.showDiff(id, change(model, id, "a.txt"))
        _ = try await loadedLines(model)
        try fixture.write("one\ntwo\nthree\n", to: "a.txt", in: repo)
        await model.store?.refresh(id)
        model.reloadDiff()
        model.openDiff?.state = .loading
        let lines = try await loadedLines(model)
        XCTAssertEqual(lines, ["one", "two", "three"])
    }

    func testClosesWhenTheFileIsNoLongerChanged() async throws {
        let setup = try await makeModel()
        let (model, id, repo) = (setup.model, setup.id, setup.repo)
        try model.showDiff(id, change(model, id, "b.txt"))
        _ = try await loadedLines(model)
        try FileManager.default.removeItem(at: repo.appendingPathComponent("b.txt"))
        await model.store?.refresh(id)
        model.reloadDiff()
        XCTAssertNil(model.openDiff)
        XCTAssertEqual(host.visible, [true, false])
    }

    func testClosesWhenTheRepositoryCollapsesOrShowsHistory() async throws {
        let setup = try await makeModel()
        let (model, id) = (setup.model, setup.id)
        try model.showDiff(id, change(model, id, "a.txt"))
        model.setTab(.history, for: id)
        model.reloadDiff()
        XCTAssertNil(model.openDiff, "History has no files to diff")

        model.setTab(.changes, for: id)
        try model.showDiff(id, change(model, id, "a.txt"))
        model.toggleExpanded(id)
        model.reloadDiff()
        XCTAssertNil(model.openDiff, "collapsed")
    }

    func testFilesAreInTheKeyboardOrderAndTheDiffFollowsFocus() async throws {
        let setup = try await makeModel()
        let (model, id) = (setup.model, setup.id)
        XCTAssertEqual(model.focusOrder, [.row(id), .file(id, "a.txt"), .file(id, "b.txt")])

        model.focus = .row(id)
        model.moveFocus(by: 1)
        XCTAssertEqual(model.focus, .file(id, "a.txt"))
        XCTAssertNil(model.openDiff, "moving focus alone doesn't open a diff")

        try model.toggleDiff(id, change(model, id, "a.txt"))
        model.moveFocus(by: 1)
        XCTAssertEqual(model.focus, .file(id, "b.txt"))
        XCTAssertEqual(model.openDiff?.path, "b.txt", "with a diff open, it follows")

        XCTAssertTrue(model.handleEscape())
        XCTAssertEqual(model.focus, .row(id), "Esc from a file goes back to its repository")

        model.focus = .file(id, "a.txt")
        model.toggleExpanded(id)
        XCTAssertEqual(model.focus, .row(id), "collapsing moves focus off its files")
        XCTAssertEqual(model.focusOrder, [.row(id)])
    }

    func testRowsAndNotices() throws {
        let hunk = DiffHunk(oldStart: 1, oldCount: 1, newStart: 1, newCount: 2, context: "func a()", lines: [
            DiffLine(kind: .removed, text: "x", oldNumber: 1, endsWithCR: false, noNewlineAtEnd: true),
            DiffLine(kind: .added, text: "x", newNumber: 1, endsWithCR: true),
            DiffLine(kind: .added, text: "y", newNumber: 2, endsWithCR: true),
        ])
        let rows = DiffPresentation.rows([hunk])
        XCTAssertEqual(rows.map(\.kind), [.hunk, .removed, .noNewline, .added, .added])
        XCTAssertEqual(rows.map(\.id), Array(0 ..< 5))
        XCTAssertEqual(rows[0].detail, "func a()")
        XCTAssertEqual(rows.map(\.showsCR), [false, false, false, true, true], "␍ where line endings differ")
        XCTAssertEqual(rows[0].accessibilityLabel, "Lines 1 to 2, in func a()")
        XCTAssertEqual(rows[3].accessibilityLabel, "Added, line 1: x")

        let allCRLF = DiffHunk(oldStart: 1, oldCount: 0, newStart: 1, newCount: 1, lines: [
            DiffLine(kind: .added, text: "x", newNumber: 1, endsWithCR: true),
        ])
        XCTAssertFalse(try XCTUnwrap(DiffPresentation.rows([allCRLF]).last).showsCR, "not on a file that's CRLF throughout")

        let change = FileChange(path: "big.txt", kind: .modified, statusCode: ".M", additions: 6000, deletions: 2214)
        let tooLarge = DiffPresentation.notice(FileDiff(path: "big.txt", content: .tooLarge), change)
        XCTAssertEqual(tooLarge?.detail, "8,214 lines changed.")
        XCTAssertEqual(tooLarge?.offersOpen, true)
        let mode = FileDiff(path: "run.sh", oldMode: "100644", newMode: "100755", content: .text([]))
        XCTAssertEqual(DiffPresentation.notice(mode, change)?.detail, "Now executable (100644 → 100755)")
        XCTAssertEqual(DiffPresentation.sizes(2048, nil), "Deleted, was 2 KB")
        let submodule = FileDiff(
            path: "lib",
            content: .submodule(oldCommit: "a1b2c3d4e5", newCommit: "e4f5a6b7c8", isDirty: false)
        )
        XCTAssertEqual(DiffPresentation.notice(submodule, change)?.detail, "Commit a1b2c3d → e4f5a6b")
    }
}

extension DiffPanelTests {
    /// Tab from the file whose diff is open goes into its lines, and ⇧Tab comes back; the diff stays open.
    func testTabGoesIntoTheOpenDiff() async throws {
        let setup = try await makeModel()
        let (model, id) = (setup.model, setup.id)
        model.focus = .file(id, "a.txt")
        XCTAssertFalse(model.focusDiff(), "no diff open: Tab works as usual")

        try model.toggleDiff(id, change(model, id, "a.txt"))
        _ = try await loadedLines(model)
        model.focus = .file(id, "b.txt")
        XCTAssertFalse(model.focusDiff(), "another file than the one showing")

        model.focus = .file(id, "a.txt")
        XCTAssertTrue(model.focusDiff())
        XCTAssertEqual(model.diffFocusRequests, 1)
        model.leaveDiff()
        XCTAssertEqual(host.sidePanelFocus, [true, false])
        XCTAssertNotNil(model.openDiff, "going back leaves it open")
    }
}
