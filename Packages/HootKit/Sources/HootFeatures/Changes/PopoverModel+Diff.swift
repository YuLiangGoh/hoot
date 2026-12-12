import Foundation
import HootCore
import HootDesign
import HootGit

/// The file whose diff shows in the side panel.
public struct OpenDiff: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case loading
        case loaded(FileDiff)
        /// Why, and what to do next (`ErrorCopy.message`).
        case failed(String)
    }

    public var repositoryID: UUID
    public var path: String
    public var state: State
    /// `state`'s lines as the side panel draws them, built once per load.
    public var rows: [DiffRow] = []
}

/// Quick diff (Phase 11): clicking a file, or Space on it, shows what the next commit would change in
/// it, beside the popover. One file at a time; another file swaps it.
public extension PopoverModel {
    /// The change the open diff is of, as status last reported it. `nil` once it's committed or discarded.
    var openDiffChange: FileChange? {
        guard let openDiff else { return nil }
        return item(openDiff.repositoryID)?.snapshot.status?.changes.first { $0.path == openDiff.path }
    }

    /// The two sides when the open diff is of a conflicted file (Phase 22): it then shows side by side,
    /// and the side panel widens for it.
    var openDiffConflictSides: ConflictSides? {
        if case let .loaded(diff)? = openDiff?.state {
            return diff.conflictSides
        }
        return nil
    }

    func isDiffOpen(_ id: UUID, _ change: FileChange) -> Bool {
        openDiff?.repositoryID == id && openDiff?.path == change.path
    }

    /// Clicking a file, or Space on it: opens its diff, or closes it if it's the one showing.
    func toggleDiff(_ id: UUID, _ change: FileChange) {
        if isDiffOpen(id, change) {
            closeDiff()
        } else {
            showDiff(id, change)
        }
    }

    func showDiff(_ id: UUID, _ change: FileChange) {
        let wasOpen = openDiff != nil
        if openCommit != nil {
            commitTask?.cancel()
            openCommit = nil
        }
        if openStash != nil {
            stashTask?.cancel()
            openStash = nil
        }
        openDiff = OpenDiff(repositoryID: id, path: change.path, state: .loading)
        if !wasOpen {
            host?.setSidePanel(.diff)
        }
        reloadDiff()
    }

    /// ↑/↓ onto another file while a diff shows: the diff follows. Onto anything else, it stays.
    func followFocusWithDiff() {
        guard openDiff != nil, case let .file(id, path) = focus,
              let change = item(id)?.snapshot.status?.changes.first(where: { $0.path == path }),
              !isDiffOpen(id, change) else { return }
        showDiff(id, change)
    }

    /// Tab on the file whose diff is open: focus goes into its lines, to select and copy them. `false`
    /// (Tab works as usual) for any other file, or while the diff shows a notice instead of lines.
    func focusDiff() -> Bool {
        guard case let .file(id, path) = focus, openDiff?.repositoryID == id, openDiff?.path == path,
              openDiff?.rows.isEmpty == false else { return false }
        host?.focusSidePanel(true)
        diffFocusRequests += 1
        return true
    }

    /// ⇧Tab in the diff's lines: back to the file in the popover, with the diff still open.
    func leaveDiff() {
        host?.focusSidePanel(false)
    }

    func closeDiff() {
        diffTask?.cancel()
        guard openDiff != nil else { return }
        openDiff = nil
        host?.setSidePanel(nil)
    }

    /// Reads the open diff again: when it opens, and when the file changes on disk. Closes it when
    /// there's nothing left to show: the file was committed or discarded, or its repository collapsed
    /// or switched to History.
    func reloadDiff() {
        guard let openDiff else { return }
        guard let store, let change = openDiffChange, expandedID == openDiff.repositoryID,
              draft(openDiff.repositoryID).tab == .changes
        else {
            closeDiff()
            return
        }
        diffTask?.cancel()
        diffTask = Task {
            let state: OpenDiff.State
            var rows: [DiffRow] = []
            do throws(GitError) {
                let diff = try await store.diff(openDiff.repositoryID, for: change)
                if case let .text(hunks) = diff.content {
                    rows = DiffPresentation.rows(hunks)
                }
                state = .loaded(diff)
            } catch {
                guard error.kind != .cancelled else { return }
                state = .failed(ErrorCopy.message(error, action: nil))
            }
            guard !Task.isCancelled, self.openDiff?.repositoryID == openDiff.repositoryID,
                  self.openDiff?.path == openDiff.path else { return }
            let wasConflict = self.openDiffConflictSides != nil
            self.openDiff?.state = state
            self.openDiff?.rows = rows
            if (self.openDiffConflictSides != nil) != wasConflict {
                host?.sidePanelWidthChanged()
            }
        }
    }
}
