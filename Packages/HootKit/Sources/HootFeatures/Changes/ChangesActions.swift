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
                HootButton("Commit", loadingTitle: pending == .action(.commit) ? "Committing…" : nil) {
                    model.commit(id, andPush: false)
                }
                .disabled(blocker != nil && pending != .action(.commit))
                .help(blocker?.hint ?? "Commit the selected files (⌘↩)")
                .accessibilityIdentifier("commit-button")
                HootButton(
                    "Commit & Push",
                    kind: .primary,
                    loadingTitle: pending == .commitAndPush ? busy ?? "Committing…" : nil
                ) {
                    model.commit(id, andPush: true)
                }
                .disabled(blocker != nil && pending != .commitAndPush)
                .help(blocker?.hint ?? "Commit the selected files, then push (⇧⌘↩)")
                .accessibilityIdentifier("commit-push-button")
            } else {
                HootButton("Commit", kind: .primary, loadingTitle: pending == .action(.commit) ? "Committing…" : nil) {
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
                loadingTitle: pending == .action(.pull) ? "Pulling…" : nil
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
                loadingTitle: pending == .action(.push) ? "Pushing…" : nil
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
            .disabled(!enabled || item.snapshot.ahead == 0)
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
            HStack(spacing: HootSpace.s6) {
                SyncButtons(model: model, item: item, prominentOnly: false)
                RepoActionsMenu(model: model, item: item)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
            let app = Self.recoveryApp(problem, editor: model.launcher.editor)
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
            if let editor = model.launcher.editor {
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
