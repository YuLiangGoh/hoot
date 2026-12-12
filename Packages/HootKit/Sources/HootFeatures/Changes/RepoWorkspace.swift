import HootCore
import HootDesign
import HootGit
import SwiftUI

/// The expanded repository (spec 6): Changes | History tabs, then Open in…. A failed action shows its
/// error inside, next to the actions, so the files stay in reach.
///
/// It comes in pieces, each its own item in the popover's lazy list, so only the file rows in view
/// are built: `WorkspaceHead` (the tabs and what's above the files), one `WorkspaceFile` per file,
/// and `WorkspaceTail` (the rest). With an accessibility client attached (VoiceOver, XCTest),
/// building 200 file rows at once blocked the main thread for over 30 seconds. The list draws the
/// raised card behind the pieces.
enum Workspace {
    /// Very long lists stop here, with "and N more files".
    static let fileLimit = 200

    /// The files listed as their own rows: those of the Changes tab, when it shows the list.
    @MainActor static func files(_ model: PopoverModel, _ item: RepoItem) -> ArraySlice<FileChange> {
        guard model.draft(item.id).tab == .changes else { return [] }
        return (item.snapshot.status?.changes ?? []).prefix(fileLimit)
    }

    /// Keyboard focus stops for the Changes tab's `"↓ N incoming"` section.
    @MainActor static func changesIncomingFocus(_ model: PopoverModel, _ item: RepoItem) -> [PopoverFocus] {
        guard model.draft(item.id).tab == .changes, item.snapshot.behind > 0 else { return [] }
        var stops: [PopoverFocus] = [.incomingHeader(item.id)]
        if model.isIncomingExpanded(item.id) {
            stops += model.incomingCommits(item.id).map { .incomingCommit(item.id, $0.hash) }
        }
        return stops
    }

    /// Keyboard focus stops for the Changes tab's `"Stashes (N)"` section (Phase 15).
    @MainActor static func changesStashesFocus(_ model: PopoverModel, _ item: RepoItem) -> [PopoverFocus] {
        guard model.draft(item.id).tab == .changes else { return [] }
        let stashes = model.stashes(for: item.id)
        guard !stashes.isEmpty else { return [] }
        var stops: [PopoverFocus] = [.stashHeader(item.id)]
        if model.isStashesExpanded(item.id) {
            stops += stashes.map { .stash(item.id, $0.hash) }
        }
        return stops
    }

    /// The commits listed in the History tab, when it shows, in the list's order.
    @MainActor static func commits(_ model: PopoverModel, _ item: RepoItem) -> [Commit] {
        guard model.draft(item.id).tab == .history, case let .loaded(history)? = model.histories[item.id] else { return [] }
        let incoming: RepoIncoming? = if case let .loaded(loaded)? = model.incomings[item.id] {
            loaded
        } else {
            nil
        }
        return HistoryPresentation.rows(history, incoming: incoming, behind: item.snapshot.behind).flatMap { row -> [Commit] in
            switch row {
            case let .commit(commit): [commit]
            case let .incoming(loaded, _): loaded.commits
            case .marker: []
            }
        }
    }

    /// The expanded repository's content inset from the card's edges.
    static let inset = HootSpace.s10 + HootSpace.s2
}

/// The tabs, then what comes above the files: an operation in progress and select-all. With no
/// files to list (History, or nothing changed) the whole tab is here.
struct WorkspaceHead: View {
    let model: PopoverModel
    let item: RepoItem
    let failure: RepoProblem?
    let focus: FocusState<PopoverFocus?>.Binding
    /// Set once a tab is chosen, so the first tab doesn't slide in as the repository expands.
    @Binding var hasSwitched: Bool

    var body: some View {
        let id = item.id
        let changes = item.snapshot.status?.changes ?? []
        VStack(alignment: .leading, spacing: HootSpace.s10) {
            if let switchError = model.switchErrors[id] {
                SwitchFailureBanner(model: model, item: item, failure: switchError)
            }
            HStack(spacing: HootSpace.s8) {
                tabs
                    .layoutPriority(1)
                Spacer(minLength: 0)
                // The branch's pull request (Phase 20), where there's room for its state in words.
                if let badge = model.pullRequestBadge(id) {
                    PullRequestBadge(badge) { model.openPullRequest(id) }
                }
            }
            switch model.draft(id).tab {
            case .changes:
                VStack(alignment: .leading, spacing: HootSpace.s10) {
                    if let operation = item.snapshot.status?.operationInProgress {
                        OperationNotice(model: model, item: item, operation: operation)
                    }
                    if changes.isEmpty, item.snapshot.status?.operationInProgress == .merge {
                        MergeReadyNote(branch: item.snapshot.status?.branch.head)
                    } else if changes.isEmpty {
                        NoChanges(model: model, item: item, focus: focus)
                    } else {
                        SelectAll(model: model, item: item, changes: changes)
                    }
                }
                .modifier(PageIn(from: .leading, animated: hasSwitched))
            case .history:
                HistoryTab(model: model, item: item, focus: focus)
                    .modifier(PageIn(from: .trailing, animated: hasSwitched))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // On the expanded repository's raised card, which the list draws behind the pieces.
        .padding(.top, HootSpace.s4)
        .padding(.horizontal, Workspace.inset)
        // Loaded ahead, while Changes shows, so History opens at its full height instead of showing
        // "Loading commits…" and then growing. Reloads when the branch moves: a commit, push, pull or fetch.
        .task(id: HistoryKey(item.snapshot)) {
            await model.loadHistory(id)
            await model.loadIncoming(id)
        }
        .task(id: item.snapshot.lastRefreshed) {
            await model.loadStashes(id)
        }
        // A switched or newly published branch has its own pull request (at most once a minute otherwise).
        .task(id: [item.snapshot.status?.branch.head, item.snapshot.status?.branch.upstream]) {
            await model.refreshPullRequest(id)
        }
    }

    private var tabs: some View {
        let id = item.id
        return HootSegmentedControl(
            "\(item.repository.displayName) views",
            selection: Binding(
                get: { model.draft(id).tab },
                set: { tab in
                    hasSwitched = true
                    model.setTab(tab, for: id)
                }
            ),
            segments: [
                HootSegment(
                    .changes,
                    title: "Changes",
                    systemImage: "pencil",
                    badge: item.snapshot.changedFileCount > 0 ? String(item.snapshot.changedFileCount) : nil
                ),
                HootSegment(.history, title: "History", systemImage: "clock"),
            ]
        )
        .accessibilityIdentifier("repo-tabs")
    }
}

/// One file of the Changes tab.
struct WorkspaceFile: View {
    let model: PopoverModel
    let id: UUID
    let change: FileChange
    let focus: FocusState<PopoverFocus?>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The rows' own padding lines their text up with the content above.
            FileLine(model: model, id: id, change: change)
                .focused(focus, equals: .file(id, change.path))
                .id(PopoverFocus.file(id, change.path))
            if model.showsConflictActions(id, change) {
                ConflictActions(model: model, id: id, change: change)
                    .padding(.leading, HootSpace.s6 + 16 + HootSpace.s8)
                    .padding(.bottom, HootSpace.s4)
            }
        }
        .padding(.horizontal, Workspace.inset - HootSpace.s6)
    }
}

/// After the files: how many more, the message, any failure, the actions, then Open in….
struct WorkspaceTail: View {
    let model: PopoverModel
    let item: RepoItem
    let failure: RepoProblem?
    let focus: FocusState<PopoverFocus?>.Binding
    @Binding var hasSwitched: Bool

    var body: some View {
        let changes = item.snapshot.status?.changes ?? []
        let onChanges = model.draft(item.id).tab == .changes
        // A merge with nothing left changed still shows the message and Commit, to finish it.
        let listsFiles = onChanges && (!changes.isEmpty || item.snapshot.status?.operationInProgress == .merge)
        VStack(alignment: .leading, spacing: HootSpace.s10) {
            if listsFiles {
                VStack(alignment: .leading, spacing: HootSpace.s10) {
                    if changes.count > Workspace.fileLimit {
                        Text("and \(OverviewPresentation.countLabel(changes.count - Workspace.fileLimit, "more file"))")
                            .font(HootType.meta.font)
                            .foregroundStyle(HootColor.textSecondary)
                            .padding(.top, HootSpace.s4 - HootSpace.s10)
                    }
                    CommitMessageField(model: model, item: item, focus: focus)
                    if item.snapshot.behind > 0 {
                        IncomingChangesSection(model: model, item: item, focus: focus)
                    }
                    StashesSection(model: model, item: item, focus: focus)
                    Problems(model: model, item: item, failure: failure)
                    CommitActions(model: model, item: item)
                }
                .modifier(PageIn(from: .leading, animated: hasSwitched))
            } else if model.draft(item.id).tab == .changes {
                Problems(model: model, item: item, failure: failure)
                    .modifier(PageIn(from: .leading, animated: hasSwitched))
            } else if case .failed = failure {
                Problems(model: model, item: item, failure: failure)
            }
            Rectangle()
                .fill(HootColor.separator)
                .frame(height: 0.5)
            OpenInBar(model: model, item: item)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, HootSpace.s10)
        .padding(.horizontal, Workspace.inset)
        .padding(.bottom, HootSpace.s10)
    }
}

/// A failed action, or a remote that couldn't be reached.
private struct Problems: View {
    let model: PopoverModel
    let item: RepoItem
    let failure: RepoProblem?

    var body: some View {
        if let failure {
            FailureFeedback(model: model, item: item, problem: failure)
        } else if item.snapshot.remoteUnreachable, let error = item.snapshot.fetchError {
            UnreachableRemoteNotice(model: model, item: item, error: error)
        }
    }
}

/// Select-all and how many files the next commit takes.
private struct SelectAll: View {
    let model: PopoverModel
    let item: RepoItem
    let changes: [FileChange]

    var body: some View {
        let id = item.id
        let selected = model.selectedChanges(item).count
        HStack(spacing: HootSpace.s8) {
            Toggle(isOn: Binding(get: { selected == changes.count }, set: { model.setAllIncluded($0, in: id) })) {
                Text("Include all files in commit")
            }
            .toggleStyle(HootCheckboxStyle(isMixed: selected > 0 && selected < changes.count))
            .frame(width: 16)
            Text(selectionText(selected: selected))
                .font(HootType.label.font)
                .foregroundStyle(HootColor.textSecondary)
                .accessibilityIdentifier("selection-summary")
        }
        .frame(height: 22)
    }

    private func selectionText(selected: Int) -> String {
        let files = OverviewPresentation.countLabel(changes.count, "file")
        return selected == changes.count ? files : "\(selected) of \(files) selected"
    }
}

private struct FileLine: View {
    let model: PopoverModel
    let id: UUID
    let change: FileChange

    var body: some View {
        let editor = model.editor(for: id)
        // Submodules are shown, not managed (spec 1.2): their changes are undone inside the submodule.
        let canDiscard = change.submodule == nil
        FileRow(
            FileRowModel(
                path: change.path,
                status: FileStatus(rawValue: change.kind.rawValue) ?? .modified,
                additions: change.submodule == nil ? change.additions : nil,
                deletions: change.submodule == nil ? change.deletions : nil,
                note: change.submodule.map(Self.submoduleNote) ?? change.conflictNote
                    ?? (change.isPartlyStaged ? "partly staged" : nil)
            ),
            isIncluded: Binding(
                get: { model.isIncluded(change, in: id) },
                set: { model.setIncluded($0, change, in: id) }
            ),
            openLabel: editor == nil ? "Show in Finder" : "Open",
            onOpen: { model.openFile(id, change) },
            onDiscard: canDiscard ? { model.discard(id, change) } : nil,
            isSelected: model.isDiffOpen(id, change),
            onSelect: { model.toggleDiff(id, change) }
        )
        .help(change.submodule.map(Self.submoduleHelp) ?? (change.isPartlyStaged ? Self.partlyStagedHelp : change.path))
        .contextMenu {
            Button(editor.map { "Open in \($0.name)" } ?? "Open", systemImage: "arrow.up.right.square") {
                model.openFile(id, change)
            }
            Button(model.isDiffOpen(id, change) ? "Hide Diff" : "Show Diff", systemImage: "text.alignleft") {
                model.toggleDiff(id, change)
            }
            ConflictMenuItems(model: model, id: id, change: change)
            Button("Reveal in Finder", systemImage: "folder") { model.revealFile(id, change) }
            Button("Copy Path", systemImage: "doc.on.doc") { model.copyFilePath(id, change) }
            if canDiscard {
                Divider()
                Button("Discard Changes…", systemImage: "arrow.uturn.backward", role: .destructive) {
                    model.discard(id, change)
                }
            }
        }
        .accessibilityIdentifier("file-row-\(change.path)")
    }

    /// Some of the file is staged and some isn't. Hoot has no staging step, so the commit takes all of it.
    static let partlyStagedHelp = "Partly staged: Hoot commits the whole file."

    /// Short, so the path keeps its room; the tooltip says what changed.
    static func submoduleNote(_: SubmoduleChange) -> String {
        "submodule"
    }

    static func submoduleHelp(_ submodule: SubmoduleChange) -> String {
        submodule.commitChanged
            ? "This submodule points at a new commit. Committing records it here."
            : "This submodule has changes of its own. Commit them inside the submodule."
    }
}

/// The commit message. Kept per repository; ⌘↩ commits and ⇧⌘↩ commits and pushes (spec 8.4).
private struct CommitMessageField: View {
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
            if !message.isEmpty, isFocused {
                Text("⌘↩")
                    .font(HootType.meta.font)
                    .foregroundStyle(HootColor.textTertiary)
                    .accessibilityHidden(true)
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

/// The last fetch couldn't reach the remote (offline, VPN down). A warning, not an error: the
/// files and the commit still work, and the next fetch clears it.
private struct UnreachableRemoteNotice: View {
    let model: PopoverModel
    let item: RepoItem
    let error: GitError

    var body: some View {
        let copy = OverviewPresentation.errorCopy(.failed(action: .fetch, error: error), item: item)
        InlineFeedback(.warning, title: copy?.title, message: copy?.message, details: error.technicalDetails) {
            HootButton("Fetch Again", size: .small) { model.fetch(item.id) }
                .disabled(!model.canStart(item))
        }
        .accessibilityIdentifier("unreachable-remote")
    }
}
