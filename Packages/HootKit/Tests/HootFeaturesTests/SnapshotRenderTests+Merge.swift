import AppKit
import HootCore
@testable import HootFeatures
import HootGit
import SwiftUI
import XCTest

extension SnapshotRenderTests {
    /// Merge Into Current Branch… (Phase 22) on the merge demo: the sheet in the popover and the graph
    /// window, then the conflict in Changes and its ours/theirs diff.
    func testRenderMerge() async throws {
        let dir = try XCTUnwrap(ProcessInfo.processInfo.environment["HOOT_SNAPSHOT_DIR"].map { URL(fileURLWithPath: $0) })
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let runner = try XCTUnwrap(GitRunner(preferredPath: nil))
        let (persistence, _) = try await DemoWorkspace.make(.merge, runner: runner)
        let store = RepositoryStore(runner: runner, persistence: persistence, watchesFiles: false)
        await store.start()
        let model = PopoverModel(store: store, launcher: .inert)
        let id = try XCTUnwrap(store.items.first { $0.repository.displayName == "web-app" }).id
        model.expandedID = id
        await model.loadBranches(id)
        guard case let .loaded(branches)? = model.branchesByRepo[id] else { return XCTFail("no branches") }
        func open(_ name: String) async throws -> MergeSheetModel {
            try model.openMerge(id, branch: XCTUnwrap(branches.first { $0.name == name }))
            let sheet = try XCTUnwrap(model.mergeSheet)
            await sheet.load()
            return sheet
        }

        for (name, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            _ = try await open("feature/login")
            try await Task.sleep(for: .milliseconds(200))
            try render(model, scheme: scheme, to: dir.appendingPathComponent("merge-sheet-\(name).png"))
            _ = try await open("docs/changelog")
            try await Task.sleep(for: .milliseconds(200))
            try render(model, scheme: scheme, to: dir.appendingPathComponent("merge-sheet-ff-\(name).png"))
            let graph = GraphModel(repositoryID: id, repositoryName: "web-app", store: store)
            let sheet = try await open("feature/theme")
            try writePNG(
                of: GraphMergeSheet(model: graph, sheet: sheet),
                scheme: scheme,
                to: dir.appendingPathComponent("merge-graph-sheet-\(name).png")
            )
        }

        try await renderConflict(model, id: id, open: open, to: dir)
    }

    /// Merges feature/theme into a conflict, then renders Changes and the ours/theirs diff.
    private func renderConflict(
        _ model: PopoverModel,
        id: UUID,
        open: (String) async throws -> MergeSheetModel,
        to dir: URL
    ) async throws {
        _ = try await open("feature/theme")
        model.performMerge()
        for _ in 0 ..< 300 where model.pending[id] != nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        let conflicted = try XCTUnwrap(model.item(id)?.snapshot.status?.changes.first)
        XCTAssertEqual(conflicted.kind, .conflicted)
        for (name, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            try await Task.sleep(for: .milliseconds(200))
            try render(model, scheme: scheme, to: dir.appendingPathComponent("merge-conflict-\(name).png"))
        }
        model.showDiff(id, conflicted)
        for _ in 0 ..< 300 where model.openDiffConflictSides == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        for (name, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            try writePNG(
                of: DiffPanelView(model: model).frame(width: 900, height: 320),
                scheme: scheme,
                to: dir.appendingPathComponent("merge-conflict-diff-\(name).png")
            )
        }
    }
}
