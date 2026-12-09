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
        let copy = Self.copy(operation)
        InlineFeedback(.info, title: copy.title, message: copy.message) {
            HootButton("Open in Terminal", systemImage: "terminal", kind: .plain, size: .small) {
                model.open(item.id, in: .terminal)
            }
        }
        .accessibilityIdentifier("operation-notice")
    }

    static func copy(_ operation: RepoOperation) -> (title: String, message: String) {
        switch operation {
        case .merge:
            (
                "Merge in progress",
                "Resolve any conflicts, then commit every file to finish the merge. "
                    + "To cancel it, run `git merge --abort` in Terminal."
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
