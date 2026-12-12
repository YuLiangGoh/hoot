import Foundation
import HootDesign
import HootGit
import SwiftUI

/// Under a conflicted file while a merge is in progress (Phase 22): open it, take one side whole, or
/// mark it resolved once its conflict markers are gone. No merge editor: editing happens in the editor.
struct ConflictActions: View {
    let model: PopoverModel
    let id: UUID
    let change: FileChange

    var body: some View {
        let enabled = model.item(id).map(model.canStart) ?? false
        let markersLeft = model.conflictMarkersLeft(id, change)
        let editor = model.editor(for: id)
        HStack(spacing: HootSpace.s2) {
            if FileManager.default.fileExists(atPath: model.fileURL(id, change)?.path ?? "") {
                HootButton("Open", kind: .plain, size: .small) { model.openFile(id, change) }
                    .help(editor.map { "Open in \($0.name)" } ?? "Show in Finder")
                    .accessibilityLabel(editor.map { "Open \(change.path) in \($0.name)" } ?? "Show \(change.path) in Finder")
                    .accessibilityIdentifier("conflict-open-\(change.path)")
                dot
            }
            HootButton("Keep Ours", kind: .plain, size: .small) { model.resolveConflict(id, change, keeping: .ours) }
                .disabled(!enabled)
                .help(Self.keepHelp(change.conflict, side: .ours))
                .accessibilityLabel("Keep ours for \(change.path)")
                .accessibilityIdentifier("keep-ours-\(change.path)")
            dot
            HootButton("Keep Theirs", kind: .plain, size: .small) { model.resolveConflict(id, change, keeping: .theirs) }
                .disabled(!enabled)
                .help(Self.keepHelp(change.conflict, side: .theirs))
                .accessibilityLabel("Keep theirs for \(change.path)")
                .accessibilityIdentifier("keep-theirs-\(change.path)")
            dot
            HootButton("Mark Resolved", kind: .plain, size: .small) { model.markResolved(id, change) }
                .disabled(!enabled || markersLeft)
                .help(
                    markersLeft ? "Remove the conflict markers (<<<<<<<, =======, >>>>>>>) first." :
                        "Use the file as it is now"
                )
                .accessibilityLabel("Mark \(change.path) resolved")
                .accessibilityIdentifier("mark-resolved-\(change.path)")
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
    }

    private var dot: some View {
        Text("·")
            .font(HootType.meta.font)
            .foregroundStyle(HootColor.textTertiary)
            .accessibilityHidden(true)
    }

    /// What keeping a side does to this file, including when that side deleted it.
    static func keepHelp(_ conflict: ConflictKind?, side: ConflictSide) -> String {
        let deletes = switch (conflict, side) {
        case (.deletedByUs?, .ours), (.deletedByThem?, .theirs), (.bothDeleted?, _),
             (.addedByUs?, .theirs), (.addedByThem?, .ours):
            true
        default:
            false
        }
        let whose = side == .ours ? "the current branch’s" : "the merged branch’s"
        return deletes ? "Delete the file, as \(side == .ours ? "the current branch" : "the merged branch") did"
            : "Use \(whose) version of the whole file"
    }
}

/// Keep Ours, Keep Theirs and Mark Resolved in a conflicted file's context menu.
struct ConflictMenuItems: View {
    let model: PopoverModel
    let id: UUID
    let change: FileChange

    var body: some View {
        if model.showsConflictActions(id, change) {
            Divider()
            Button("Keep Ours", systemImage: "arrow.left.square") { model.resolveConflict(id, change, keeping: .ours) }
            Button("Keep Theirs", systemImage: "arrow.right.square") { model.resolveConflict(id, change, keeping: .theirs) }
            Button("Mark Resolved", systemImage: "checkmark.circle") { model.markResolved(id, change) }
                .disabled(model.conflictMarkersLeft(id, change))
            Divider()
        }
    }
}

/// A merge whose conflicts all went the current branch's way: nothing is left changed, but its commit is.
struct MergeReadyNote: View {
    let branch: String?

    var body: some View {
        Text("Every conflict is resolved and no file differs from \(branch ?? "HEAD"). Commit to finish the merge.")
            .font(HootType.meta.font)
            .foregroundStyle(HootColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The merge sheet in the expanded repository, in place of the branch switcher.
struct PopoverMergeSheet: View {
    let model: PopoverModel
    let sheet: MergeSheetModel
    let id: UUID
    let focus: FocusState<PopoverFocus?>.Binding

    var body: some View {
        MergeSheetView(
            sheet: sheet,
            style: .popover,
            focus: focus,
            messageFocus: .mergeMessage(id),
            focusRequests: model.mergeFocusRequests,
            onCancel: { model.closeMerge(returningFocus: true, id: id) },
            onMerge: { model.performMerge(stashingChanges: $0) }
        )
        .padding(.top, HootSpace.s4)
        .padding(.horizontal, Workspace.inset)
        .padding(.bottom, HootSpace.s10)
    }
}
