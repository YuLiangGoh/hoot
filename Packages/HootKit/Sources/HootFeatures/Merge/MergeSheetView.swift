import HootCore
import HootDesign
import HootGit
import SwiftUI

/// Merge Into Current Branch… (Phase 22): the incoming commits, how to merge, the message, then Merge.
/// In the popover it takes the branch switcher's place in the expanded repository; in the graph window
/// it's a sheet. `Focus` is the focus type of where it's shown, so the message field joins its focus.
struct MergeSheetView<Focus: Hashable>: View {
    enum Style {
        case popover, sheet
    }

    let sheet: MergeSheetModel
    let style: Style
    let focus: FocusState<Focus?>.Binding
    let messageFocus: Focus
    let focusRequests: Int
    let onCancel: () -> Void
    let onMerge: (_ stashingChanges: Bool) -> Void

    private var listHeight: CGFloat {
        style == .popover ? 132 : 200
    }

    var body: some View {
        VStack(alignment: .leading, spacing: HootSpace.s10) {
            Text(MergePresentation.title(sheet.source.name, into: sheet.preview?.currentBranch ?? sheet.currentBranch))
                .font(HootType.dialogTitle.font)
                .foregroundStyle(HootColor.textPrimary)
                .lineLimit(2)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("merge-title")
            content
            buttons
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("merge-sheet")
    }

    @ViewBuilder
    private var content: some View {
        switch sheet.state {
        case .loading:
            HStack(spacing: HootSpace.s6) {
                ProgressView().controlSize(.small)
                Text("Reading commits…")
                    .font(HootType.meta.font)
                    .foregroundStyle(HootColor.textSecondary)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
        case let .failed(error):
            InlineFeedback(
                .error,
                title: "Couldn’t compare the branches",
                message: ErrorCopy.message(error, action: nil),
                details: error.technicalDetails
            ) {
                HootButton("Retry", size: .small) { Task { await sheet.load() } }
            }
        case let .loaded(preview):
            loaded(preview)
        }
    }

    @ViewBuilder
    private func loaded(_ preview: MergePreview) -> some View {
        Text(MergePresentation.summary(preview))
            .font(HootType.meta.font)
            .foregroundStyle(HootColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("merge-summary")
        if !preview.isUpToDate {
            commitList(preview)
            modes(preview)
            messageField(preview)
            if let error = sheet.error {
                InlineFeedback(
                    .error,
                    title: ErrorCopy.title(error, action: .merge, remote: nil),
                    message: ErrorCopy.message(error, action: .merge),
                    details: error.technicalDetails
                ) {
                    if sheet.offersStash {
                        HootButton("Stash and Merge", size: .small) { onMerge(true) }
                            .disabled(sheet.isMerging)
                            .help("Stash your uncommitted changes, merge, then put them back")
                            .accessibilityIdentifier("stash-and-merge-button")
                    }
                }
                .accessibilityIdentifier("merge-error")
            }
        }
    }

    private func commitList(_ preview: MergePreview) -> some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(preview.incoming) { commit in
                        MergeCommitRow(commit: commit, now: context.date)
                    }
                    if preview.incomingCount > preview.incoming.count {
                        Text("and \(preview.incomingCount - preview.incoming.count) more")
                            .font(HootType.meta.font)
                            .foregroundStyle(HootColor.textSecondary)
                            .padding(.horizontal, HootSpace.s6)
                            .padding(.vertical, HootSpace.s4)
                    }
                }
                .padding(HootSpace.s4)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: listHeight)
            .fixedSize(horizontal: false, vertical: true)
            .background(HootColor.surfaceSecondary.opacity(0.6), in: RoundedRectangle(cornerRadius: HootRadius.sm))
            .overlay(RoundedRectangle(cornerRadius: HootRadius.sm).strokeBorder(HootColor.separator, lineWidth: 0.5))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Incoming commits")
        .accessibilityIdentifier("merge-commits")
    }

    private func modes(_ preview: MergePreview) -> some View {
        VStack(alignment: .leading, spacing: HootSpace.s2) {
            ForEach(MergeMode.allCases, id: \.self) { mode in
                MergeModeRow(
                    title: MergePresentation.modeTitle(mode),
                    detail: MergePresentation.modeDetail(mode, preview),
                    isSelected: sheet.mode == mode,
                    isAvailable: sheet.unavailableReason(mode) == nil
                ) {
                    sheet.mode = mode
                }
                .accessibilityIdentifier("merge-mode-\(mode.rawValue)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("How to merge")
    }

    @ViewBuilder
    private func messageField(_: MergePreview) -> some View {
        if sheet.usesMessage {
            let isFocused = focus.wrappedValue == messageFocus
            TextField(
                "Merge commit message",
                text: Binding(get: { sheet.message }, set: { sheet.message = $0 }),
                prompt: Text("Merge commit message…").foregroundStyle(HootColor.textTertiary),
                axis: .vertical
            )
            .lineLimit(1 ... 3)
            .textFieldStyle(.plain)
            .font(HootType.input.font)
            .foregroundStyle(HootColor.textPrimary)
            .focused(focus, equals: messageFocus)
            .disabled(sheet.isMerging)
            .onSubmit {
                if sheet.canMerge {
                    onMerge(false)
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
            .accessibilityIdentifier("merge-message")
            .onAppear { requestFocus() }
            .onChange(of: focusRequests) { requestFocus() }
        } else {
            Text("No merge commit, so no message.")
                .font(HootType.meta.font)
                .foregroundStyle(HootColor.textSecondary)
                .accessibilityIdentifier("merge-no-message")
        }
    }

    private var buttons: some View {
        HStack(spacing: HootSpace.s6) {
            if sheet.preview?.isUpToDate == true {
                Spacer(minLength: 0)
                HootButton("Done", kind: .primary) { onCancel() }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("merge-done-button")
            } else {
                HootButton("Cancel", kind: .secondary) { onCancel() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("merge-cancel-button")
                Spacer(minLength: 0)
                HootButton("Merge", kind: .primary, loadingTitle: sheet.isMerging ? "Merging…" : nil, loadingActivity: .merge) {
                    onMerge(false)
                }
                .disabled(!sheet.canMerge && !sheet.isMerging)
                .help(mergeHelp)
                .accessibilityIdentifier("merge-button")
            }
        }
    }

    private var mergeHelp: String {
        guard let preview = sheet.preview else { return "Reading what the merge would bring in" }
        if sheet.usesMessage, sheet.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Write a merge commit message first."
        }
        return "Merge \(preview.source.name) into \(preview.currentBranch ?? "HEAD"). Nothing is pushed."
    }

    private func requestFocus() {
        Task { @MainActor in focus.wrappedValue = messageFocus }
    }
}

/// One incoming commit: short hash, subject, age. Read-only: the sheet is about whether to merge.
private struct MergeCommitRow: View {
    let commit: Commit
    let now: Date

    var body: some View {
        HStack(spacing: HootSpace.s6) {
            Text(commit.shortHash)
                .font(HootType.mono.font)
                .foregroundStyle(HootColor.textSecondary)
                .fixedSize()
            Text(commit.subject)
                .font(HootType.body.font)
                .foregroundStyle(HootColor.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: HootSpace.s6)
            Text(HistoryPresentation.age(commit.date, now: now))
                .font(HootType.meta.font.monospacedDigit())
                .foregroundStyle(HootColor.textSecondary)
                .fixedSize()
        }
        .padding(.horizontal, HootSpace.s6)
        .frame(height: HootSize.fileRowHeight)
        .help("\(commit.subject)\n\(commit.authorName)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(commit.subject), \(commit.authorName), \(HistoryPresentation.spokenAge(commit.date, now: now))"
        )
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier("merge-commit-\(commit.shortHash)")
    }
}

/// A radio choice with a line saying what it does, or why it can't be chosen (disabled, not hidden).
private struct MergeModeRow: View {
    let title: String
    let detail: String
    let isSelected: Bool
    let isAvailable: Bool
    let onSelect: () -> Void

    @FocusState private var isFocused: Bool
    @State private var isHovered = false
    @State private var focusedByPointer = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: HootSpace.s6) {
            Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                .font(.system(size: 12))
                .foregroundStyle(isAvailable ? (isSelected ? HootColor.accentText : HootColor.textSecondary) : HootColor.disabled)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(HootType.body.font)
                    .foregroundStyle(isAvailable ? HootColor.textPrimary : HootColor.disabled)
                Text(detail)
                    .font(HootType.meta.font)
                    .foregroundStyle(HootColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, HootSpace.s6)
        .padding(.vertical, HootSpace.s4)
        .background(
            isHovered && isAvailable ? HootColor.fillHover : .clear,
            in: RoundedRectangle(cornerRadius: HootRadius.sm, style: .continuous)
        )
        .hootFocusRing(isFocused && !focusedByPointer, cornerRadius: HootRadius.sm, inset: 0)
        .contentShape(Rectangle())
        .onTapGesture {
            guard isAvailable else { return }
            focusedByPointer = true
            onSelect()
        }
        .onChange(of: isFocused) { _, focused in
            if !focused {
                focusedByPointer = false
            }
        }
        .trackingHover($isHovered)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isAvailable ? "\(title). \(detail)" : "\(title), unavailable. \(detail)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default) {
            if isAvailable {
                onSelect()
            }
        }
        .focusable(isAvailable)
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(.space) {
            guard isAvailable else { return .ignored }
            onSelect()
            return .handled
        }
    }
}
