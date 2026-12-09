import Foundation
import HootCore
import HootDesign
@testable import HootFeatures
import HootGit
import HootTestSupport
import XCTest

/// Branch switcher model, error copy, detached HEAD, and keyboard navigation (Phase 14).
@MainActor
final class BranchSwitcherTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUp() async throws {
        fixture = try GitFixture()
    }

    override func tearDown() async throws {
        fixture = nil
    }

    private func makeModel(for repoURL: URL) async throws -> (model: PopoverModel, id: UUID) {
        let persistence = RepositoryPersistence(fileURL: fixture.base.appendingPathComponent("repositories.json"))
        try persistence.save([Repository(path: repoURL)])
        let store = RepositoryStore(runner: fixture.runner, persistence: persistence, watchesFiles: false)
        store.loadSaved()
        await store.refreshAll()
        let model = PopoverModel(store: store, launcher: .inert)
        let id = try XCTUnwrap(model.items.first).id
        model.toggleExpanded(id)
        return (model, id)
    }

    private func waitUntilIdle(_ model: PopoverModel, id: UUID) async throws {
        for _ in 0 ..< 200 {
            if model.pending[id] == nil, model.item(id)?.snapshot.busyAction == nil {
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("timed out waiting for branch action to finish")
    }

    func testSwitchLocalTrackRemoteAndCreateBranch() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        let teammate = try await fixture.makeTeammate(of: remote)
        try await fixture.git(["switch", "-q", "-c", "chore/remote"], in: teammate)
        try fixture.write("r\n", to: "r.txt", in: teammate)
        try await fixture.commitAll("Remote", in: teammate)
        try await fixture.git(["push", "-q", "origin", "chore/remote"], in: teammate)
        try await fixture.git(["fetch", "-q"], in: clone)
        try await fixture.git(["switch", "-q", "-c", "feat/local"], in: clone)
        try await fixture.git(["switch", "-q", "main"], in: clone)

        let (model, id) = try await makeModel(for: clone)
        model.openBranchSwitcher(id)
        await model.loadBranches(id)
        XCTAssertTrue(model.isBranchSwitcherOpen(id))

        // Filter narrows branches case-insensitively.
        model.branchSearchText = "LOCAL"
        XCTAssertEqual(model.filteredBranches(id).map(\.name), ["feat/local"])
        model.branchSearchText = ""

        // Switch to local branch.
        let local = try XCTUnwrap(model.filteredBranches(id).first { $0.name == "feat/local" })
        model.switchBranch(id, to: local)
        try await waitUntilIdle(model, id: id)
        XCTAssertEqual(model.item(id)?.snapshot.status?.branch.head, "feat/local")
        XCTAssertEqual(model.footerMessage?.text, "Switched to feat/local.")
        XCTAssertFalse(model.isBranchSwitcherOpen(id))

        // Track remote-only branch.
        model.openBranchSwitcher(id)
        await model.loadBranches(id)
        let remoteBranch = try XCTUnwrap(model.filteredBranches(id).first { $0.name == "origin/chore/remote" })
        model.switchBranch(id, to: remoteBranch)
        try await waitUntilIdle(model, id: id)
        XCTAssertEqual(model.item(id)?.snapshot.status?.branch.head, "chore/remote")
        XCTAssertEqual(model.item(id)?.snapshot.status?.branch.upstream, "origin/chore/remote")

        // Invalid branch name keeps the New Branch form open with inline error.
        model.openBranchSwitcher(id)
        model.openNewBranchForm(id)
        model.newBranchName = "bad branch name"
        model.createBranch(id)
        try await waitUntilIdle(model, id: id)
        XCTAssertTrue(model.isCreatingBranch)
        XCTAssertEqual(model.createBranchError?.kind, .invalidBranchName)

        // Valid name creates and switches to the new branch.
        model.newBranchName = "feat/fresh"
        model.createBranch(id)
        try await waitUntilIdle(model, id: id)
        XCTAssertFalse(model.isBranchSwitcherOpen(id))
        XCTAssertEqual(model.item(id)?.snapshot.status?.branch.head, "feat/fresh")
        XCTAssertEqual(model.footerMessage?.text, "Switched to new branch feat/fresh.")
    }

    func testSwitchBlockedByLocalChangesShowsMessageAndSwitchesToChangesTab() async throws {
        let dir = try await fixture.makeRepo()
        try fixture.write("v1\n", to: "app.ts", in: dir)
        try await fixture.commitAll("Add app.ts", in: dir)
        try await fixture.git(["switch", "-q", "-c", "feat/other"], in: dir)
        try fixture.write("v2\n", to: "app.ts", in: dir)
        try await fixture.commitAll("Update app.ts", in: dir)
        try await fixture.git(["switch", "-q", "main"], in: dir)
        try fixture.write("dirty\n", to: "app.ts", in: dir)

        let (model, id) = try await makeModel(for: dir)
        model.setTab(.history, for: id)
        model.openBranchSwitcher(id)
        await model.loadBranches(id)
        let other = try XCTUnwrap(model.filteredBranches(id).first { $0.name == "feat/other" })
        model.switchBranch(id, to: other)
        try await waitUntilIdle(model, id: id)

        XCTAssertEqual(model.draft(id).tab, .changes)
        let item = try XCTUnwrap(model.item(id))
        XCTAssertNil(model.problem(for: item), "a refused branch switch shouldn't mark the repository row as broken")
        let failure = try XCTUnwrap(model.switchErrors[id])
        XCTAssertEqual(failure.target.name, "feat/other")
        let copy = ErrorCopy(failure.error, action: .switchBranch)
        XCTAssertEqual(copy.title, "Couldn’t switch branches")
        XCTAssertEqual(copy.message, "Your changes to `app.ts` would be overwritten by switching. Commit or stash them first.")
        model.dismissSwitchError(id)
        XCTAssertNil(model.switchErrors[id])
    }

    func testDetachedHeadLabelAndKeyboardEscapeOrder() async throws {
        let dir = try await fixture.makeRepo()
        try await fixture.git(["switch", "-q", "--detach", "HEAD"], in: dir)
        let shortHash = try await String(fixture.git(["rev-parse", "HEAD"], in: dir).prefix(7))

        let (model, id) = try await makeModel(for: dir)
        XCTAssertEqual(OverviewPresentation.expandedBranchLabel(model.item(id)?.snapshot.status), "Detached at \(shortHash)")

        model.openBranchSwitcher(id)
        await model.loadBranches(id)
        XCTAssertEqual(model.focus, .branchSearch(id))
        XCTAssertEqual(model.focusOrder, [.row(id), .branchSearch(id), .branch(id, "local:main"), .newBranch(id)])

        // Esc order: New Branch form -> branch list -> clear search -> close switcher -> collapse repo.
        model.branchSearchText = "mai"
        model.openNewBranchForm(id)
        XCTAssertTrue(model.handleEscape())
        XCTAssertFalse(model.isCreatingBranch)
        XCTAssertTrue(model.isBranchSwitcherOpen(id))

        XCTAssertTrue(model.handleEscape())
        XCTAssertEqual(model.branchSearchText, "")
        XCTAssertTrue(model.isBranchSwitcherOpen(id))

        XCTAssertTrue(model.handleEscape())
        XCTAssertFalse(model.isBranchSwitcherOpen(id))
        XCTAssertEqual(model.expandedID, id)
        XCTAssertEqual(model.focus, .row(id))

        XCTAssertTrue(model.handleEscape())
        XCTAssertNil(model.expandedID)
    }

    func testMergeInProgressDisablesBranchSwitcher() async throws {
        let dir = try await fixture.makeRepo()
        try await fixture.git(["switch", "-q", "-c", "feature"], in: dir)
        try fixture.write("feature\n", to: "README.md", in: dir)
        try await fixture.commitAll("Feature", in: dir)
        try await fixture.git(["switch", "-q", "main"], in: dir)
        try fixture.write("main\n", to: "README.md", in: dir)
        try await fixture.commitAll("Main", in: dir)
        _ = try? await fixture.git(["merge", "feature"], in: dir)

        let (model, id) = try await makeModel(for: dir)
        XCTAssertNotNil(OverviewPresentation.branchDisabledReason(model.item(id)?.snapshot.status))
        model.openBranchSwitcher(id)
        XCTAssertFalse(model.isBranchSwitcherOpen(id))
    }
}
