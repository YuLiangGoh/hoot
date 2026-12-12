import HootCore
import HootDesign
import HootGit
import SwiftUI

/// An unfinished merge, rebase, cherry-pick, revert or bisect: what it means here and how to get out of it.
/// Hoot finishes merges, cherry-picks and reverts by committing every file, and leaves the rest to Git.
struct OperationNotice: View {
    let model: PopoverModel
    let item: RepoItem
    let operation: RepoOperation

    var body: some View {
        let copy = Self.copy(operation, conflicts: item.snapshot.status?.changes.count(where: { $0.kind == .conflicted }) ?? 0)
        InlineFeedback(.info, title: copy.title, message: copy.message) {
            if operation == .merge {
                // Phase 22: Hoot aborts merges itself.
                HootButton(
                    "Abort Merge…",
                    kind: .plain,
                    size: .small,
                    loadingTitle: model.pending[item.id] == .action(.abortMerge) ? "Aborting merge…" : nil
                ) {
                    model.abortMerge(item.id)
                }
                .disabled(!model.canStart(item))
                .help("Cancel the merge and go back to how the branch was before it")
                .accessibilityIdentifier("abort-merge-button")
            } else {
                HootButton("Open in Terminal", systemImage: "terminal", kind: .plain, size: .small) {
                    model.open(item.id, in: .terminal)
                }
            }
        }
        .accessibilityIdentifier("operation-notice")
    }

    static func copy(_ operation: RepoOperation, conflicts: Int = 0) -> (title: String, message: String) {
        switch operation {
        case .merge:
            (
                "Merge in progress",
                conflicts > 0
                    ? "Resolve the \(conflicts == 1 ? "conflicted file" : "\(conflicts) conflicted files") below: keep a side, "
                    + "or edit in your editor and mark it resolved. Then commit every file to finish the merge."
                    : "Commit every file to finish the merge, or abort it to go back."
            )
        case .cherryPick:
            (
                "Cherry-pick in progress",
                "Resolve any conflicts, then commit every file to finish it. "
                    + "To cancel it, run `git cherry-pick --abort` in Terminal."
            )
        case .revert:
            (
                "Revert in progress",
                "Resolve any conflicts, then commit every file to finish it. "
                    + "To cancel it, run `git revert --abort` in Terminal."
            )
        case .rebase:
            (
                "Rebase in progress",
                "Hoot doesn’t commit during a rebase. Continue it with `git rebase --continue` "
                    + "or cancel it with `git rebase --abort`, in Terminal or your editor."
            )
        case .bisect:
            ("Bisect in progress", "When you’re done, run `git bisect reset` in Terminal to go back to your branch.")
        }
    }
}
