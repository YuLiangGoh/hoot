import HootCore
import HootDesign
import SwiftUI

/// The commit message. Kept per repository; ⌘↩ commits and ⇧⌘↩ commits and pushes (spec 8.4).
struct CommitMessageField: View {
    let model: PopoverModel
    let item: RepoItem
    let focus: FocusState<PopoverFocus?>.Binding

    var body: some View {
        let id = item.id
        let isFocused = focus.wrappedValue == .commitMessage(id)
        let message = model.draft(id).message
        HStack(alignment: .firstTextBaseline, spacing: HootSpace.s6) {
            TextField(
                "Commit message",
                text: Binding(get: { model.draft(id).message }, set: { model.setMessage($0, for: id) }),
                prompt: Text("Commit message…").foregroundStyle(HootColor.textTertiary),
                axis: .vertical
            )
            .lineLimit(1 ... 4)
            .textFieldStyle(.plain)
            .font(HootType.input.font)
            .foregroundStyle(HootColor.textPrimary)
            .focused(focus, equals: .commitMessage(id))
            .disabled(!model.canStart(item))
            .accessibilityIdentifier("commit-message")
            .onKeyPress(.return, phases: .down) { press in
                guard press.modifiers.contains(.command) else { return .ignored }
                model.commit(id, andPush: press.modifiers.contains(.shift) && CommitActions.canPush(item))
                return .handled
            }
            // ⌘Z right after a suggestion puts back what was there; otherwise the field's own undo.
            .onKeyPress(characters: ["z"], phases: .down) { press in
                guard press.modifiers == .command, model.undoSuggestion(id) else { return .ignored }
                return .handled
            }
            if !message.isEmpty, isFocused {
                Text("⌘↩")
                    .font(HootType.meta.font)
                    .foregroundStyle(HootColor.textTertiary)
                    .accessibilityHidden(true)
            }
            if model.showsSuggestMessage {
                SuggestMessageButton(model: model, item: item)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            }
        }
        .padding(.horizontal, HootSpace.s8)
        .padding(.vertical, 5)
        .frame(minHeight: 30)
        .background(HootColor.background.opacity(0.7), in: RoundedRectangle(cornerRadius: HootRadius.md, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: HootRadius.md, style: .continuous)
                .strokeBorder(isFocused ? Color.clear : HootColor.controlBorder, lineWidth: 0.5)
        }
        .hootFocusRing(isFocused, cornerRadius: HootRadius.md, inset: 0)
    }
}

/// Suggest Message at the end of the commit field (Phase 23): a sparkle button, or a spinner and
/// Cancel while the model writes.
struct SuggestMessageButton: View {
    let model: PopoverModel
    let item: RepoItem

    var body: some View {
        let id = item.id
        if model.suggestion(id) == .running {
            HStack(spacing: HootSpace.s4) {
                ProgressView()
                    .controlSize(.mini)
                    .accessibilityLabel("Writing a suggestion")
                HootButton("Cancel", kind: .plain, size: .small) { model.cancelSuggestion(id) }
                    .help("Stop writing the suggestion (⌥⌘M)")
                    .accessibilityIdentifier("cancel-suggestion")
            }
        } else {
            let blocker = model.suggestBlocker(item)
            HootButton(systemImage: "sparkles", label: "Suggest Message") { model.suggestMessage(id) }
                .disabled(blocker != nil)
                .help(blocker ?? "Suggest a message for the selected files (⌥⌘M)")
                .accessibilityIdentifier("suggest-message")
        }
    }
}

/// Under the commit field: why a suggestion failed, or that secrets were left out of it.
struct SuggestionStatus: View {
    let model: PopoverModel
    let item: RepoItem

    var body: some View {
        let id = item.id
        switch model.suggestion(id) {
        case let .failed(error):
            if let copy = PopoverModel.failureCopy(error) {
                InlineFeedback(.warning, title: copy.title, message: copy.message, details: copy.details) {
                    if copy.opensSettings {
                        HootButton("Open Settings", size: .small) { model.openCommitMessageSettings() }
                    }
                    HootButton("Dismiss", kind: .plain, size: .small) { model.dismissSuggestionFailure(id) }
                }
                .accessibilityIdentifier("suggestion-error")
            }
        case let .suggested(_, _, secretCount):
            if let note = PopoverModel.secretNote(secretCount) {
                Label(note, systemImage: "lock")
                    .font(HootType.meta.font)
                    .foregroundStyle(HootColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("suggestion-secret-note")
            }
        case .running, nil:
            EmptyView()
        }
    }
}
