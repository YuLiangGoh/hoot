import Foundation
import HootCore
import HootGit

// MARK: - Merge Into Current Branch… and conflicts (Phase 22)

public extension PopoverModel {
    /// The switcher's ⌥-click or context menu: asks how to merge `branch` into the current branch.
    func openMerge(_ id: UUID, branch: Branch) {
        guard let store, !branch.isCurrent, let item = item(id), canStart(item) else { return }
        closeBranchSwitcher(returningFocus: false)
        let sheet = MergeSheetModel(
            repositoryID: id, source: MergeSource(branch), currentBranch: item.snapshot.status?.branch.head, store: store
        )
        mergeSheet = sheet
        focus = .mergeMessage(id)
        mergeFocusRequests += 1
        Task { await sheet.load() }
    }

    func closeMerge(returningFocus: Bool, id: UUID) {
        mergeSheet = nil
        if returningFocus {
            focus = .row(id)
        }
    }

    /// Merge (or Stash and Merge). On conflicts the sheet closes onto Changes, where they're listed first.
    func performMerge(stashingChanges: Bool = false) {
        guard let sheet = mergeSheet, let item = item(sheet.repositoryID), canStart(item) else { return }
        let id = sheet.repositoryID
        pending[id] = PendingAction(.merge)
        Task {
            defer { pending[id] = nil }
            guard let outcome = await sheet.merge(stashingChanges: stashingChanges) else { return }
            if mergeSheet === sheet {
                closeMerge(returningFocus: true, id: id)
            }
            failures[id] = nil
            switch outcome {
            case let .merged(result, preview):
                showFooter(MergePresentation.successMessage(result, preview), isSuccess: true)
            case let .conflicted(paths, message, stashed):
                setTab(.changes, for: id)
                if draft(id).message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    setMessage(message, for: id)
                }
                showFooter(MergePresentation.conflictMessage(paths: paths, stashed: stashed), isSuccess: false)
            }
        }
    }

    /// Abort Merge…: confirms, since it drops the resolutions made so far.
    func abortMerge(_ id: UUID) {
        Task {
            guard let store, let host, let item = item(id), item.snapshot.status?.operationInProgress == .merge else { return }
            let branch = item.snapshot.status?.branch.head ?? "The branch"
            guard await host.confirmAbortMerge(branch: branch), let current = self.item(id), canStart(current) else { return }
            pending[id] = PendingAction(.abortMerge)
            defer { pending[id] = nil }
            do throws(GitError) {
                try await store.abortMerge(id)
                failures[id] = nil
                drafts[id]?.message = ""
                showFooter("Aborted the merge. \(branch) is back to how it was.", isSuccess: true)
            } catch {
                record(.abortMerge, error, on: id)
            }
        }
    }

    /// Keep Ours / Keep Theirs: the whole file from one side.
    func resolveConflict(_ id: UUID, _ change: FileChange, keeping side: ConflictSide) {
        guard let store, let item = item(id), canStart(item) else { return }
        pending[id] = PendingAction(.resolveConflict)
        Task {
            defer { pending[id] = nil }
            do throws(GitError) {
                try await store.resolveConflict(id, change, keeping: side)
                failures[id] = nil
                let name = (change.path as NSString).lastPathComponent
                showFooter("Kept \(side == .ours ? "ours" : "theirs") for \(name).", isSuccess: true)
            } catch {
                record(.resolveConflict, error, on: id)
            }
        }
    }

    /// Mark Resolved: the file as edited, once no conflict markers are left.
    func markResolved(_ id: UUID, _ change: FileChange) {
        guard let store, let item = item(id), canStart(item), conflictMarkersLeft(id, change) == false else { return }
        pending[id] = PendingAction(.resolveConflict)
        Task {
            defer { pending[id] = nil }
            do throws(GitError) {
                try await store.markResolved(id, change)
                failures[id] = nil
                showFooter("Marked \((change.path as NSString).lastPathComponent) resolved.", isSuccess: true)
            } catch {
                record(.resolveConflict, error, on: id)
            }
        }
    }

    /// Whether the file still has `<<<<<<<` … `>>>>>>>` markers.
    func conflictMarkersLeft(_ id: UUID, _ change: FileChange) -> Bool {
        guard let url = fileURL(id, change) else { return false }
        return ConflictMarkers.present(in: url)
    }

    /// The conflict actions show while a merge is in progress, on files Git left unmerged.
    func showsConflictActions(_ id: UUID, _ change: FileChange) -> Bool {
        change.conflict != nil && item(id)?.snapshot.status?.operationInProgress == .merge
    }
}

public extension FileChange {
    /// The file row's note for a conflict: "both changed", "deleted on one side".
    var conflictNote: String? {
        switch conflict {
        case .bothChanged?, .bothAdded?: "both changed"
        case .deletedByUs?, .deletedByThem?, .bothDeleted?: "deleted on one side"
        case .addedByUs?, .addedByThem?: "added on one side"
        case nil: nil
        }
    }
}
