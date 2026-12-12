import Foundation
import HootCore
import HootGit

// MARK: - Merge Into Current Branch… in the graph window (Phase 22)

public extension GraphModel {
    /// The current branch, `nil` when `HEAD` is detached.
    private var currentBranch: String? {
        store.items.first { $0.id == repositoryID }?.snapshot.status?.branch.head ?? graphRefs.headBranch
    }

    /// The menu title for merging `ref` into the current branch, or `nil` when it can't be: a tag, the
    /// current branch itself, or another operation unfinished.
    func mergeMenuTitle(for ref: GraphRef) -> String? {
        if case .tag = ref.kind {
            return nil
        }
        guard !ref.isHead, ref.name != currentBranch,
              store.items.first(where: { $0.id == repositoryID })?.snapshot.status?.operationInProgress == nil
        else { return nil }
        return MergePresentation.menuTitle(ref.name, into: currentBranch)
    }

    func openMerge(_ ref: GraphRef) {
        guard mergeMenuTitle(for: ref) != nil else { return }
        let isRemote = if case .remoteBranch = ref.kind {
            true
        } else {
            false
        }
        let sheet = MergeSheetModel(
            repositoryID: repositoryID,
            source: MergeSource(name: ref.name, ref: ref.fullName, isRemote: isRemote),
            currentBranch: currentBranch,
            store: store
        )
        mergeSheet = sheet
        Task { await sheet.load() }
    }

    func closeMerge() {
        mergeSheet = nil
    }

    /// Merges, then shows the result in the status line and selects the new `HEAD`.
    func performMerge(stashingChanges: Bool = false) {
        guard let sheet = mergeSheet else { return }
        Task {
            guard let outcome = await sheet.merge(stashingChanges: stashingChanges) else { return }
            if mergeSheet === sheet {
                mergeSheet = nil
            }
            switch outcome {
            case let .merged(result, preview):
                showStatus(MergePresentation.successMessage(result, preview))
                await load(selecting: result.head)
            case let .conflicted(paths, _, stashed):
                showStatus(MergePresentation.conflictMessage(paths: paths, stashed: stashed) + " Resolve them in Changes.")
                await load(selecting: nil)
            }
        }
    }
}
