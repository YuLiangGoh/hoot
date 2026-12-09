import HootCore
import HootDesign
import HootGit
import SwiftUI

/// The `"Stashes (N)"` disclosure section in Changes (Phase 15), shown whenever the repository has stashes,
/// plus any inline stash error (e.g. a conflicting pop that kept the stash in place).
struct StashesSection: View {
    let model: PopoverModel
    let item: RepoItem
    let focus: FocusState<PopoverFocus?>.Binding
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let id = item.id
        let stashes = model.stashes(for: id)
        let isExpanded = model.isStashesExpanded(id)
        let error = model.stashErrors[id]

        if !stashes.isEmpty || error != nil {
            VStack(alignment: .leading, spacing: HootSpace.s6) {
                if !stashes.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        StashDisclosureHeader(
                            count: stashes.count,
                            isExpanded: isExpanded,
                            onToggle: { model.toggleStashesExpanded(id) }
                        )
                        .focused(focus, equals: .stashHeader(id))
                        .id(PopoverFocus.stashHeader(id))
                        .accessibilityIdentifier("stash-disclosure")
                        if isExpanded {
                            stashList(id: id, stashes: stashes)
                        }
                    }
                    .background(HootColor.surfaceSecondary, in: RoundedRectangle(cornerRadius: HootRadius.sm))
                    .overlay(
                        RoundedRectangle(cornerRadius: HootRadius.sm)
                            .strokeBorder(HootColor.separator, lineWidth: 0.5)
                    )
                    .animation(HootMotion.animation(HootMotion.expand, reduceMotion: reduceMotion), value: isExpanded)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("stashes-section")
                }
                if let error {
                    let copy = ErrorCopy(error.error, action: error.action)
                    let app = FailureFeedback.recoveryApp(
                        .failed(action: error.action, error: error.error),
                        editor: model.editor(for: id)
                    )
                    InlineFeedback(.error, title: copy.title, message: copy.message, details: error.error.technicalDetails) {
                        HootButton("Open in \(app.name)", systemImage: app.systemImage, kind: .plain, size: .small) {
                            model.open(id, in: app)
                        }
                    }
                    .accessibilityIdentifier("stash-error")
                }
            }
        }
    }

    private func stashList(id: UUID, stashes: [Stash]) -> some View {
        let disabled = !model.canStart(item)
        return TimelineView(.periodic(from: .now, by: 60)) { context in
            VStack(alignment: .leading, spacing: HootSpace.s2) {
                ForEach(stashes) { stash in
                    StashRow(
                        StashPresentation.rowModel(stash, now: context.date),
                        isSelected: model.isStashOpen(id, stash.hash),
                        isDisabled: disabled,
                        onSelect: { model.toggleStash(id, stash) },
                        onPop: { model.popStash(id, stash) },
                        onApply: { model.applyStash(id, stash) },
                        onDrop: { model.dropStash(id, stash) }
                    )
                    .focused(focus, equals: .stash(id, stash.hash))
                    .id(PopoverFocus.stash(id, stash.hash))
                    .accessibilityIdentifier("stash-row-\(stash.ref)")
                }
            }
            .padding(.horizontal, HootSpace.s4)
            .padding(.bottom, HootSpace.s4)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("stash-list")
    }
}
