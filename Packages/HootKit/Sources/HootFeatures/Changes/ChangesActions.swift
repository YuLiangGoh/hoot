import HootCore
import HootDesign
import HootGit
import SwiftUI

/// Pull when there's something to pull, a menu for the rest, then Commit and Commit & Push (primary).
struct CommitActions: View {
    let model: PopoverModel
    let item: RepoItem

    /// Commit & Push needs a branch to push; a detached HEAD can only commit.
    static func canPush(_ item: RepoItem) -> Bool {
        item.snapshot.status?.branch.head != nil
    }

    var body: some View {
        let id = item.id
        let pending = model.pending[id]
        let blocker = model.commitBlocker(item)
        let busy = item.snapshot.busyAction?.progressLabel
        HStack(spacing: HootSpace.s6) {
            SyncButtons(model: model, item: item, prominentOnly: true)
            RepoActionsMenu(model: model, item: item)
            Spacer(minLength: 0)
            if Self.canPush(item) {
                HootButton("Commit", loadingTitle: pending == .action(.commit) ? "Committing…" : nil, loadingActivity: .commit) {
                    model.commit(id, andPush: false)
                }
                .disabled(blocker != nil && pending != .action(.commit))
                .help(blocker?.hint ?? "Commit the selected files (⌘↩)")
                .accessibilityIdentifier("commit-button")
                HootButton(
                    "Commit & Push",
                    kind: .primary,
                    loadingTitle: pending == .commitAndPush ? busy ?? "Committing…" : nil,
                    // Commits, then the push shows as the busy action.
                    loadingActivity: item.snapshot.busyAction == .push ? .push : .commit
                ) {
                    model.commit(id, andPush: true)
                }
                .disabled(blocker != nil && pending != .commitAndPush)
                .help(blocker?.hint ?? "Commit the selected files, then push (⇧⌘↩)")
                .accessibilityIdentifier("commit-push-button")
            } else {
                HootButton(
                    "Commit",
                    kind: .primary,
                    loadingTitle: pending == .action(.commit) ? "Committing…" : nil,
                    loadingActivity: .commit
                ) {
                    model.commit(id, andPush: false)
                }
                .disabled(blocker != nil && pending != .action(.commit))
                .help(blocker?.hint ?? "Commit the selected files (⌘↩)")
                .accessibilityIdentifier("commit-button")
            }
        }
    }
}

/// Pull N and Push N buttons. In the Changes tab only Pull shows, and only when behind
/// (Commit & Push already pushes); with no local changes both show when they apply.
struct SyncButtons: View {
    let model: PopoverModel
    let item: RepoItem
    let prominentOnly: Bool

    var body: some View {
        let id = item.id
        let snapshot = item.snapshot
        let pending = model.pending[id]
        let enabled = model.canStart(item)
        if snapshot.behind > 0 {
            HootButton(
                "Pull \(snapshot.behind)",
                systemImage: "arrow.down",
                loadingTitle: pending == .action(.pull) ? "Pulling…" : nil,
                loadingActivity: .pull
            ) { model.pull(id) }
                .disabled(!enabled && pending != .action(.pull))
                .help("Pull \(OverviewPresentation.countLabel(snapshot.behind, "commit")) into your branch")
                .accessibilityIdentifier("pull-button")
        }
        if !prominentOnly, snapshot.ahead > 0 {
            HootButton(
                "Push \(snapshot.ahead)",
                systemImage: "arrow.up",
                kind: .primary,
                loadingTitle: pending == .action(.push) ? "Pushing…" : nil,
                loadingActivity: .push
            ) { model.push(id) }
                .disabled(!enabled && pending != .action(.push))
                .accessibilityIdentifier("push-button")
        }
    }
}

/// Fetch, Pull and Push, so they stay in reach without crowding the commit actions (spec 6.5).
struct RepoActionsMenu: View {
    let model: PopoverModel
    let item: RepoItem

    var body: some View {
        let id = item.id
        let enabled = model.canStart(item)
        Menu {
            Button("Fetch", systemImage: "arrow.clockwise") { model.fetch(id) }
                .disabled(!enabled)
            Button(item.snapshot.behind > 0 ? "Pull \(item.snapshot.behind)" : "Pull", systemImage: "arrow.down") {
                model.pull(id)
            }
            .disabled(!enabled || item.snapshot.behind == 0)
            Button(item.snapshot.ahead > 0 ? "Push \(item.snapshot.ahead)" : "Push", systemImage: "arrow.up") {
                model.push(id)
            }
            .disabled(!enabled || (item.snapshot.ahead == 0 && item.snapshot.status?.branch.canPublish != true))
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: 24, height: HootSize.controlHeight)
        .help("More actions")
        .accessibilityLabel("More actions")
        .accessibilityIdentifier("repo-actions-menu")
    }
}

/// A clean working tree: say so, and offer Push and Pull when they apply.
struct NoChanges: View {
    let model: PopoverModel
    let item: RepoItem
    let focus: FocusState<PopoverFocus?>.Binding

    var body: some View {
        let branch = item.snapshot.status?.branch
        VStack(alignment: .leading, spacing: HootSpace.s8) {
            VStack(alignment: .leading, spacing: HootSpace.s2) {
                Text("No local changes")
                    .font(HootType.body.font.weight(.medium))
                    .foregroundStyle(HootColor.textPrimary)
                Text(branch?.upstream.map { "Tracking \($0)" } ?? "This branch doesn’t track a remote branch.")
                    .font(HootType.meta.font)
                    .foregroundStyle(HootColor.textSecondary)
            }
            if item.snapshot.behind > 0 {
                IncomingChangesSection(model: model, item: item, focus: focus)
            }
            HStack(spacing: HootSpace.s6) {
                SyncButtons(model: model, item: item, prominentOnly: false)
                if let branch, branch.canPublish {
                    HootButton(
                        "Publish Branch",
                        systemImage: "arrow.up",
                        loadingTitle: model.pending[item.id] == .action(.push) ? "Pushing…" : nil,
                        loadingActivity: .push
                    ) { model.push(item.id) }
                        .disabled(!model.canStart(item) && model.pending[item.id] != .action(.push))
                        .help("Push \(branch.head ?? "this branch") and track it on the remote")
                        .accessibilityIdentifier("publish-button")
                }
                RepoActionsMenu(model: model, item: item)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The `"↓ N incoming"` disclosure section above Pull in Changes (Phase 13), folded by default.
struct IncomingChangesSection: View {
    let model: PopoverModel
    let item: RepoItem
    let focus: FocusState<PopoverFocus?>.Binding
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let id = item.id
        let isExpanded = model.isIncomingExpanded(id)
        let note = IncomingPresentation.pullNote(
            behavior: model.pullBehaviors[id],
            ahead: item.snapshot.ahead,
            behind: item.snapshot.behind,
            upstream: item.snapshot.status?.branch.upstream
        )
        VStack(alignment: .leading, spacing: 0) {
            IncomingDisclosureHeader(
                count: item.snapshot.behind,
                isExpanded: isExpanded,
                pullNote: note?.label,
                pullNoteIsWarning: note?.isWarning ?? false,
                tooltip: note?.tooltip,
                onToggle: { model.toggleIncomingExpanded(id) }
            )
            .focused(focus, equals: .incomingHeader(id))
            .id(PopoverFocus.incomingHeader(id))
            .accessibilityIdentifier("incoming-disclosure")
            if isExpanded {
                incomingList(id: id)
            }
        }
        .background(
            HootColor.infoFill.opacity(IncomingCommitRow.containerTintOpacity),
            in: RoundedRectangle(cornerRadius: HootRadius.sm)
        )
        .overlay(
            RoundedRectangle(cornerRadius: HootRadius.sm)
                .strokeBorder(HootColor.info.opacity(0.2), lineWidth: 0.5)
        )
        .animation(HootMotion.animation(HootMotion.expand, reduceMotion: reduceMotion), value: isExpanded)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("incoming-section")
    }

    @ViewBuilder
    private func incomingList(id: UUID) -> some View {
        switch model.incomings[id] {
        case nil, .loading:
            HStack(spacing: HootSpace.s6) {
                ProgressView().controlSize(.small)
                Text("Loading incoming commits…")
                    .font(HootType.meta.font)
                    .foregroundStyle(HootColor.textSecondary)
            }
            .padding(.horizontal, HootSpace.s8)
            .padding(.vertical, HootSpace.s6)
        case let .failed(error):
            InlineFeedback(
                .error,
                title: "Couldn’t read incoming commits",
                message: "Git couldn’t list commits from the upstream branch.",
                details: error.technicalDetails
            ) {
                HootButton("Retry", size: .small) {
                    Task { await model.loadIncoming(id) }
                }
            }
            .padding(HootSpace.s6)
        case let .loaded(incoming):
            loadedList(id: id, incoming: incoming)
        }
    }

    private func loadedList(id: UUID, incoming: RepoIncoming) -> some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            VStack(alignment: .leading, spacing: 0) {
                ForEach(incoming.commits) { commit in
                    IncomingCommitRow(
                        IncomingPresentation.rowModel(commit, now: context.date),
                        isSelected: model.isCommitOpen(id, commit.hash),
                        showsTag: false,
                        onSelect: { model.toggleCommit(id, commit.hash) },
                        onCopyHash: { model.copyCommitHash(commit) }
                    )
                    .focused(focus, equals: .incomingCommit(id, commit.hash))
                    .id(PopoverFocus.incomingCommit(id, commit.hash))
                    .accessibilityIdentifier("incoming-commit-row-\(commit.shortHash)")
                }
                if incoming.totalCount > incoming.commits.count {
                    Text("and \(incoming.totalCount - incoming.commits.count) more")
                        .font(HootType.meta.font)
                        .foregroundStyle(HootColor.textSecondary)
                        .padding(.horizontal, HootSpace.s6)
                        .padding(.vertical, HootSpace.s4)
                }
            }
            .padding(.horizontal, HootSpace.s4)
            .padding(.bottom, HootSpace.s4)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("incoming-commit-list")
    }
}

extension BranchStatus {
    /// A branch with commits that tracks nothing yet can be pushed, which sets its upstream.
    var canPublish: Bool {
        head != nil && commit != nil && upstream == nil
    }
}

/// A failed push, pull, commit, discard or fetch, with Retry (spec 10.3).
struct FailureFeedback: View {
    let model: PopoverModel
    let item: RepoItem
    let problem: RepoProblem

    var body: some View {
        let copy = OverviewPresentation.errorCopy(problem, item: item)
        let details: String? = if case let .failed(_, error) = problem {
            error.technicalDetails
        } else {
            nil
        }
        InlineFeedback(.error, title: copy?.title, message: copy?.message, details: details) {
            HootButton("Retry", size: .small) { model.retry(item.id) }
                .disabled(!model.canStart(item))
            // Hoot doesn't resolve conflicts (spec 6.5): it hands them to the editor.
            let app = Self.recoveryApp(problem, editor: model.editor(for: item.id))
            HootButton("Open in \(app.name)", systemImage: app.systemImage, kind: .plain, size: .small) {
                model.open(item.id, in: app)
            }
        }
        .accessibilityIdentifier("action-error")
    }

    static func recoveryApp(_ problem: RepoProblem, editor: ExternalApp?) -> ExternalApp {
        if case let .failed(_, error) = problem, case .mergeConflict = error.kind, let editor {
            return editor
        }
        return .terminal
    }
}

/// "Open in: VS Code · Terminal · Finder" (spec 6.6). With no editor installed, the slot stays,
/// disabled, saying what to install.
struct OpenInBar: View {
    let model: PopoverModel
    let item: RepoItem

    var body: some View {
        let id = item.id
        HStack(spacing: HootSpace.s2) {
            Text("Open in")
                .font(HootType.meta.font)
                .foregroundStyle(HootColor.textSecondary)
            if let editor = model.editor(for: id) {
                HootButton(editor.name, kind: .plain, size: .small) { model.open(id, in: editor) }
            } else {
                HootButton("Editor", kind: .plain, size: .small) {}
                    .disabled(true)
                    .help("Install VS Code, Cursor, Zed, Sublime Text or Xcode to open repositories from Hoot.")
            }
            dot
            HootButton(ExternalApp.terminal.name, kind: .plain, size: .small) { model.open(id, in: .terminal) }
            dot
            HootButton("Finder", kind: .plain, size: .small) { model.reveal(id) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Open in")
    }

    private var dot: some View {
        Text("·")
            .font(HootType.meta.font)
            .foregroundStyle(HootColor.textTertiary)
            .accessibilityHidden(true)
    }
}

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
