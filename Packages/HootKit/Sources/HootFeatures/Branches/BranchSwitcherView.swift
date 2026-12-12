import HootCore
import HootDesign
import HootGit
import SwiftUI

/// Searchable branch list and New Branch… form inside the expanded repository card (Phase 14).
struct BranchSwitcherView: View {
    @Bindable var model: PopoverModel
    let item: RepoItem
    let focus: FocusState<PopoverFocus?>.Binding

    @State private var listHeight: CGFloat = 0

    private static let maxListHeight: CGFloat = 240

    var body: some View {
        let id = item.id
        VStack(alignment: .leading, spacing: HootSpace.s8) {
            if model.isCreatingBranch {
                newBranchForm(id: id)
            } else {
                branchListContent(id: id)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, HootSpace.s4)
        .padding(.horizontal, Workspace.inset)
        .padding(.bottom, HootSpace.s10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("branch-switcher")
    }

    // MARK: - Searchable branch list

    @ViewBuilder
    private func branchListContent(id: UUID) -> some View {
        branchSearchField(id: id)
        switch model.branchesByRepo[id] {
        case nil, .loading:
            HStack(spacing: HootSpace.s6) {
                ProgressView().controlSize(.small)
                Text("Loading branches…")
                    .font(HootType.meta.font)
                    .foregroundStyle(HootColor.textSecondary)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
        case let .failed(error):
            InlineFeedback(
                .error,
                title: "Couldn’t list branches",
                message: ErrorCopy.message(error, action: nil),
                details: error.technicalDetails
            ) {
                HootButton("Retry", size: .small) {
                    Task { await model.loadBranches(id) }
                }
            }
        case let .loaded(allBranches):
            let filtered = BranchSwitcherModel.filter(allBranches, query: model.branchSearchText)
            if filtered.isEmpty {
                emptyBranches(id: id, hadAny: !allBranches.isEmpty)
            } else {
                branchScrollList(id: id, branches: filtered)
            }
        }
        Rectangle()
            .fill(HootColor.separator)
            .frame(height: 0.5)
        NewBranchTrigger(isFocused: focus.wrappedValue == .newBranch(id)) {
            model.openNewBranchForm(id)
        }
        .focused(focus, equals: .newBranch(id))
        .id(PopoverFocus.newBranch(id))
        .accessibilityIdentifier("new-branch-button")
    }

    private func branchSearchField(id: UUID) -> some View {
        let isFocused = focus.wrappedValue == .branchSearch(id)
        return HStack(spacing: HootSpace.s6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(HootColor.textSecondary)
                .accessibilityHidden(true)
            TextField(
                "Filter branches",
                text: $model.branchSearchText,
                prompt: Text("Filter branches…").foregroundStyle(HootColor.textTertiary)
            )
            .textFieldStyle(.plain)
            .font(HootType.input.font)
            .foregroundStyle(HootColor.textPrimary)
            .focused(focus, equals: .branchSearch(id))
            .accessibilityLabel("Filter branches")
            .accessibilityIdentifier("branch-search-field")
            .onKeyPress(.downArrow) {
                model.moveFocus(by: 1)
                return .handled
            }
            .onKeyPress(.upArrow) {
                model.moveFocus(by: -1)
                return .handled
            }
            if !model.branchSearchText.isEmpty {
                clearSearchButton(id: id)
            }
        }
        .padding(.horizontal, HootSpace.s8)
        .frame(height: HootSize.controlHeight)
        .background(HootColor.background.opacity(0.7), in: RoundedRectangle(cornerRadius: HootRadius.sm, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: HootRadius.sm, style: .continuous)
                .strokeBorder(isFocused ? Color.clear : HootColor.controlBorder, lineWidth: 0.5)
        }
        .hootFocusRing(isFocused, cornerRadius: HootRadius.sm, inset: 0)
        .onAppear { focusBranchSearch(id) }
        .onChange(of: model.branchSearchFocusRequests) { focusBranchSearch(id) }
    }

    private func clearSearchButton(id: UUID) -> some View {
        Button {
            model.branchSearchText = ""
            focus.wrappedValue = .branchSearch(id)
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 7, weight: .bold))
                .foregroundStyle(HootColor.surface)
                .frame(width: 14, height: 14)
                .background(HootColor.textTertiary, in: Circle())
                .frame(width: 16, height: 16)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Clear branch search")
        .accessibilityLabel("Clear branch search")
    }

    private func branchScrollList(id: UUID, branches: [Branch]) -> some View {
        let local = branches.filter { !$0.isRemote }
        let remote = branches.filter(\.isRemote)
        let now = Date()
        return ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(local) { branch in
                        branchItemRow(id: id, branch: branch, now: now)
                    }
                    if !remote.isEmpty {
                        Text("Remote")
                            .font(HootType.section.font)
                            .foregroundStyle(HootColor.textSecondary)
                            .padding(.horizontal, HootSpace.s8)
                            .padding(.top, local.isEmpty ? 0 : HootSpace.s6)
                            .padding(.bottom, HootSpace.s2)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(remote) { branch in
                            branchItemRow(id: id, branch: branch, now: now)
                        }
                    }
                }
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { listHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(listHeight, Self.maxListHeight))
            .onChange(of: focus.wrappedValue) { _, newValue in
                if case let .branch(repoID, branchID) = newValue, repoID == id {
                    proxy.scrollTo(PopoverFocus.branch(repoID, branchID))
                }
            }
        }
    }

    private func branchItemRow(id: UUID, branch: Branch, now: Date) -> some View {
        let current = item.snapshot.status?.branch.head
        let canMerge = !branch.isCurrent && item.snapshot.status?.operationInProgress == nil
        return BranchRow(
            BranchSwitcherModel.rowModel(branch, now: now),
            merge: canMerge ? (MergePresentation.menuTitle(branch.name, into: current), { model.openMerge(id, branch: branch) }) :
                nil
        ) {
            model.switchBranch(id, to: branch)
        }
        .focused(focus, equals: .branch(id, branch.id))
        .id(PopoverFocus.branch(id, branch.id))
        .accessibilityIdentifier("branch-row-\(branch.name)")
    }

    @ViewBuilder
    private func emptyBranches(id: UUID, hadAny: Bool) -> some View {
        if hadAny {
            VStack(spacing: HootSpace.s6) {
                Text("No branches match “\(model.branchSearchText)”")
                    .font(HootType.meta.font)
                    .foregroundStyle(HootColor.textSecondary)
                HootButton("Clear Search", size: .small) {
                    model.branchSearchText = ""
                    focus.wrappedValue = .branchSearch(id)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 56)
        } else {
            Text("No commits yet. Create a branch below to start one on your first commit.")
                .font(HootType.meta.font)
                .foregroundStyle(HootColor.textSecondary)
                .padding(.vertical, HootSpace.s6)
        }
    }

    // MARK: - New branch form

    private func newBranchForm(id: UUID) -> some View {
        let source = OverviewPresentation.expandedBranchLabel(item.snapshot.status)
        let trimmed = model.newBranchName.trimmingCharacters(in: .whitespacesAndNewlines)
        let loading = model.pending[id] == .action(.createBranch) ? "Creating branch…" : nil
        return VStack(alignment: .leading, spacing: HootSpace.s8) {
            Text("New branch from \(source)")
                .font(HootType.meta.font.weight(.medium))
                .foregroundStyle(HootColor.textSecondary)
                .lineLimit(1)
            newBranchField(id: id)
            if let error = model.createBranchError {
                InlineFeedback(
                    .error,
                    title: ErrorCopy.title(error, action: .createBranch, remote: nil),
                    message: ErrorCopy.message(error, action: .createBranch),
                    details: error.technicalDetails
                )
                .accessibilityIdentifier("new-branch-error")
            }
            HStack(spacing: HootSpace.s6) {
                HootButton("Cancel", kind: .secondary) { model.cancelNewBranch() }
                    .accessibilityIdentifier("cancel-new-branch-button")
                Spacer(minLength: 0)
                HootButton("Create Branch", kind: .primary, loadingTitle: loading, loadingActivity: .switchBranch) {
                    model.createBranch(id)
                }
                .disabled(trimmed.isEmpty || (!model.canStart(item) && loading == nil))
                .accessibilityIdentifier("create-branch-button")
            }
        }
    }

    private func newBranchField(id: UUID) -> some View {
        let isFocused = focus.wrappedValue == .newBranchName(id)
        return TextField(
            "Branch name",
            text: $model.newBranchName,
            prompt: Text("Branch name…").foregroundStyle(HootColor.textTertiary)
        )
        .textFieldStyle(.plain)
        .font(HootType.mono.font)
        .foregroundStyle(HootColor.textPrimary)
        .focused(focus, equals: .newBranchName(id))
        .accessibilityLabel("Branch name")
        .accessibilityIdentifier("new-branch-field")
        .onSubmit { model.createBranch(id) }
        .padding(.horizontal, HootSpace.s8)
        .frame(height: HootSize.controlHeight)
        .background(HootColor.background.opacity(0.7), in: RoundedRectangle(cornerRadius: HootRadius.sm, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: HootRadius.sm, style: .continuous)
                .strokeBorder(isFocused ? Color.clear : HootColor.controlBorder, lineWidth: 0.5)
        }
        .hootFocusRing(isFocused, cornerRadius: HootRadius.sm, inset: 0)
        .onAppear { focusNewBranchField(id) }
        .onChange(of: model.newBranchFocusRequests) { focusNewBranchField(id) }
    }

    private func focusBranchSearch(_ id: UUID) {
        Task { @MainActor in focus.wrappedValue = .branchSearch(id) }
    }

    private func focusNewBranchField(_ id: UUID) {
        Task { @MainActor in focus.wrappedValue = .newBranchName(id) }
    }
}

/// The "New Branch…" action at the bottom of the branch list, reachable by both pointer and ↑/↓.
private struct NewBranchTrigger: View {
    let isFocused: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: HootSpace.s6) {
            Image(systemName: "plus")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(HootColor.accentText)
                .frame(width: 14)
                .accessibilityHidden(true)
            Text("New Branch…")
                .font(HootType.button.font)
                .foregroundStyle(HootColor.textPrimary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, HootSpace.s8)
        .frame(height: HootSize.fileRowHeight)
        .background(
            isHovered ? HootColor.fillHover : .clear,
            in: RoundedRectangle(cornerRadius: HootRadius.sm, style: .continuous)
        )
        .hootFocusRing(isFocused, cornerRadius: HootRadius.sm, inset: 0)
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .trackingHover($isHovered)
        .help("Create a new branch from here")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("New Branch…")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, action)
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.return) { action(); return .handled }
        .onKeyPress(.space) { action(); return .handled }
    }
}

/// Inline error when switching branches fails: names the target branch and lets you dismiss
/// without turning the repository row itself into a broken/error state.
struct SwitchFailureBanner: View {
    let model: PopoverModel
    let item: RepoItem
    let failure: SwitchFailure

    private var canRetryDirectly: Bool {
        if case .localChangesWouldBeOverwritten = failure.error.kind {
            return false
        }
        return true
    }

    var body: some View {
        InlineFeedback(
            .error,
            title: "Couldn’t switch to \(failure.target.name)",
            message: ErrorCopy.message(failure.error, action: .switchBranch),
            details: failure.error.technicalDetails
        ) {
            if canRetryDirectly {
                HootButton("Retry", size: .small) { model.switchBranch(item.id, to: failure.target) }
                    .disabled(!model.canStart(item))
            } else {
                HootButton("Open in Terminal", systemImage: "terminal", kind: .plain, size: .small) {
                    model.open(item.id, in: .terminal)
                }
            }
            HootButton("Dismiss", kind: .plain, size: .small) {
                model.dismissSwitchError(item.id)
            }
            .accessibilityIdentifier("dismiss-switch-error")
        }
        .accessibilityIdentifier("switch-error")
    }
}
