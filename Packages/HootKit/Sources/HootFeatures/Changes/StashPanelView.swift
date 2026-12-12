import HootCore
import HootDesign
import HootGit
import SwiftUI

/// A stash's diff in the side panel (Phase 15). Follows the model as ↑/↓ move through stashes.
struct StashPanelView: View {
    let model: PopoverModel
    let settings: AppSettings?

    var body: some View {
        VStack(spacing: 0) {
            if let open = model.openStash {
                let item = model.item(open.repositoryID)
                let disabled = item.map { !model.canStart($0) } ?? true
                StashHeader(
                    ref: open.stash.ref,
                    isDisabled: disabled,
                    onPop: { model.popStash(open.repositoryID, open.stash) },
                    onApply: { model.applyStash(open.repositoryID, open.stash) },
                    onDrop: { model.dropStash(open.repositoryID, open.stash) },
                    onClose: { model.closeStash() },
                    layout: settings?.diffLayout,
                    onToggleLayout: { settings?.toggleDiffLayout() }
                )
                Rectangle()
                    .fill(HootColor.separator)
                    .frame(height: 0.5)
                content(open)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .hootPanelGround(transparency: settings?.transparency ?? AppSettings.defaultTransparency)
        .clipShape(RoundedRectangle(cornerRadius: HootGlass.panelRadius, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("stash-panel")
    }

    @ViewBuilder
    private func content(_ open: OpenStash) -> some View {
        switch open.state {
        case .loading:
            DelayedSpinner(label: "Loading the stash diff")
        case let .failed(message):
            DiffNotice(systemImage: "exclamationmark.triangle", title: "Couldn’t show the stash", detail: message)
        case let .loaded(diff):
            if diff.isTooLarge {
                DiffNotice(
                    systemImage: "doc.text",
                    title: "This diff is too large to show here",
                    detail: "It has more than 5,000 lines or is larger than 1 MB."
                )
            } else if let diffModel = open.model, !diffModel.files.isEmpty {
                StashDiffView(diffModel, layout: settings?.diffLayout ?? .inline)
                    .id(open.stash.hash)
                    .accessibilityIdentifier("stash-diff-content")
            } else {
                DiffNotice(
                    systemImage: "doc.text",
                    title: "No file changes",
                    detail: "This stash doesn’t contain any text differences."
                )
            }
        }
    }
}
