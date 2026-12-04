import HootCore
import HootDesign
import HootGit
import SwiftUI

/// The list area: rows (with the expanded repository), or the right empty state.
struct OverviewList: View {
    @Bindable var model: PopoverModel
    let focus: FocusState<PopoverFocus?>.Binding

    var body: some View {
        if model.store == nil {
            GitMissingState()
        } else if !model.hasRepositories {
            EmptyState(
                symbol: nil,
                title: "No repositories yet",
                message: "Add a repository or scan a folder to get started."
            ) {
                HootButton("Scan Folder…", action: model.scanFolder)
                HootButton("Add Repository…", systemImage: "plus", kind: .primary, action: model.addRepository)
            }
        } else if model.visibleItems.isEmpty {
            noMatches
        } else {
            LazyVStack(spacing: 0) {
                if model.allClean, model.filter == .all, model.searchText.isEmpty {
                    InlineFeedback(.success, message: "All repositories are up to date.", compact: true)
                        .padding(.top, HootSpace.s2)
                        .padding(.bottom, HootSpace.s6)
                }
                ForEach(model.visibleItems) { item in
                    OverviewRow(model: model, item: item, focus: focus)
                }
            }
            .padding(.vertical, HootSpace.s6)
            .padding(.horizontal, HootSpace.s8)
        }
    }

    @ViewBuilder private var noMatches: some View {
        if !model.searchText.isEmpty {
            let within = model.filter == .all ? "." : " within \(model.filter.title)."
            EmptyState(
                symbol: "magnifyingglass",
                title: "No repositories match “\(model.searchText)”",
                message: "Search checks repository and branch names\(within)"
            ) {
                HootButton("Clear Search") {
                    model.searchText = ""
                    focus.wrappedValue = .search
                }
            }
        } else {
            let (title, message) = switch model.filter {
            case .changed: ("No uncommitted changes", "Every working tree is clean.")
            case .needsPush: ("Nothing to push", "No local commits are waiting for a remote.")
            case .needsPull: ("Nothing to pull", "You’re up to date with every remote.")
            case .all: ("No repositories", "")
            }
            EmptyState(symbol: "checkmark.circle", symbolColor: HootColor.success, title: title, message: message) {
                HootButton("Show All") { model.filter = .all }
            }
        }
    }
}

/// One repository: its row, its context menu and, when expanded, its well.
private struct OverviewRow: View {
    let model: PopoverModel
    let item: RepoItem
    let focus: FocusState<PopoverFocus?>.Binding

    var body: some View {
        let isExpanded = model.expandedID == item.id
        let busy = OverviewPresentation.busyLabel(item.snapshot)
        VStack(spacing: 0) {
            RepoRow(
                model.rowModel(for: item),
                isExpanded: isExpanded,
                busyLabel: busy,
                onToggle: { model.toggleExpanded(item.id) },
                onRetry: { model.retry(item.id) },
                onLocate: { model.locate(item.id) }
            )
            .focused(focus, equals: .row(item.id))
            .contextMenu { RepoContextMenu(model: model, item: item) }
            .modifier(RowActions(model: model, item: item))
            .accessibilityIdentifier("repo-row-\(item.repository.displayName)")
            if isExpanded, busy == nil {
                ExpandedWell(model: model, item: item)
                    .transition(.opacity)
            }
        }
    }
}

/// Fetch, Pull and Push for VoiceOver, which can't open the context menu from a single element.
private struct RowActions: ViewModifier {
    let model: PopoverModel
    let item: RepoItem

    func body(content: Content) -> some View {
        let menu = RepoMenuState(item: item, problem: model.problem(for: item))
        content
            .accessibilityAction(named: "Fetch") {
                if menu.canFetch {
                    model.fetch(item.id)
                }
            }
            .accessibilityAction(named: "Pull") {
                if menu.canPull {
                    model.pull(item.id)
                }
            }
            .accessibilityAction(named: "Push") {
                if menu.canPush {
                    model.push(item.id)
                }
            }
    }
}

/// Which row menu items apply.
struct RepoMenuState {
    let item: RepoItem
    let problem: RepoProblem?

    private var isBlocked: Bool {
        item.snapshot.busyAction != nil || item.snapshot.isChecking || item.snapshot.refreshError != nil
    }

    var canFetch: Bool {
        !isBlocked
    }

    var canPull: Bool {
        !isBlocked && item.snapshot.behind > 0
    }

    var canPush: Bool {
        !isBlocked && item.snapshot.ahead > 0
    }

    var isUnavailable: Bool {
        problem == .unavailable
    }
}

/// Right-click a row (spec 8.2): Git actions, then Open in…, then Remove from Hoot….
private struct RepoContextMenu: View {
    let model: PopoverModel
    let item: RepoItem

    var body: some View {
        let menu = RepoMenuState(item: item, problem: model.problem(for: item))
        let id = item.id
        Button("Fetch", systemImage: "arrow.clockwise") { model.fetch(id) }
            .disabled(!menu.canFetch)
        Button(item.snapshot.behind > 0 ? "Pull \(item.snapshot.behind)" : "Pull", systemImage: "arrow.down") { model.pull(id) }
            .disabled(!menu.canPull)
        Button(item.snapshot.ahead > 0 ? "Push \(item.snapshot.ahead)" : "Push", systemImage: "arrow.up") { model.push(id) }
            .disabled(!menu.canPush)
        Divider()
        ForEach(model.launcher.openInApps) { app in
            Button("Open in \(app.name)", systemImage: app.systemImage) { model.open(id, in: app) }
                .disabled(menu.isUnavailable)
        }
        Button("Reveal in Finder", systemImage: "folder") { model.reveal(id) }
            .disabled(menu.isUnavailable)
        Button("Copy Path", systemImage: "doc.on.doc") { model.copyPath(id) }
        Divider()
        Button("Remove from Hoot…", systemImage: "trash", role: .destructive) { model.remove(id) }
    }
}

/// The expanded repository. Errors and missing folders explain themselves here, with their recovery;
/// otherwise it lists what changed. The full Changes and History tabs arrive in Phases 5–6.
private struct ExpandedWell: View {
    let model: PopoverModel
    let item: RepoItem

    var body: some View {
        Group {
            switch model.problem(for: item) {
            case .unavailable:
                InlineFeedback(
                    .warning,
                    title: "Folder not found",
                    message: "`\(OverviewPresentation.abbreviatedPath(item.repository.path))` was moved, renamed or deleted. "
                        + "Hoot keeps the entry until you locate or remove it."
                ) {
                    HootButton("Locate…", size: .small) { model.locate(item.id) }
                    HootButton("Remove from Hoot…", kind: .danger, size: .small) { model.remove(item.id) }
                }
            case let .some(problem):
                let copy = OverviewPresentation.errorCopy(problem, item: item)
                InlineFeedback(
                    .error,
                    title: copy?.title,
                    message: copy?.message,
                    details: failedError(problem)?.technicalDetails
                ) {
                    HootButton("Retry", size: .small) { model.retry(item.id) }
                    if let terminal = model.launcher.openInApps.last {
                        HootButton("Open in \(terminal.name)", systemImage: terminal.systemImage, kind: .plain, size: .small) {
                            model.open(item.id, in: terminal)
                        }
                    }
                }
            case nil:
                ChangesSummary(status: item.snapshot.status)
                    .padding(.top, HootSpace.s10)
                    .padding(.horizontal, HootSpace.s12)
                    .padding(.bottom, HootSpace.s12)
                    .background(HootColor.surface, in: RoundedRectangle(cornerRadius: HootRadius.md))
                    .overlay(RoundedRectangle(cornerRadius: HootRadius.md).strokeBorder(HootColor.separator, lineWidth: 0.5))
            }
        }
        .padding(.leading, 22)
        .padding(.top, HootSpace.s2)
        .padding(.bottom, HootSpace.s6)
    }

    private func failedError(_ problem: RepoProblem) -> GitError? {
        if case let .failed(_, error) = problem {
            return error
        }
        return nil
    }
}

/// A read-only list of what changed and what the branch tracks.
private struct ChangesSummary: View {
    let status: RepoStatus?
    private let limit = 8

    var body: some View {
        let changes = status?.changes ?? []
        VStack(alignment: .leading, spacing: HootSpace.s4) {
            if changes.isEmpty {
                Text("No local changes.")
                    .font(HootType.path.font)
                    .foregroundStyle(HootColor.textSecondary)
            }
            ForEach(changes.prefix(limit)) { change in
                ChangeLine(change: change)
            }
            if changes.count > limit {
                Text("and \(OverviewPresentation.countLabel(changes.count - limit, "more file"))")
                    .font(HootType.meta.font)
                    .foregroundStyle(HootColor.textSecondary)
            }
            Text(trackingText)
                .font(HootType.meta.font)
                .foregroundStyle(HootColor.textSecondary)
                .padding(.top, HootSpace.s4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var trackingText: String {
        guard let branch = status?.branch else { return "" }
        guard let upstream = branch.upstream else { return "No upstream branch" }
        return "Tracking \(upstream)"
    }
}

private struct ChangeLine: View {
    let change: FileChange

    var body: some View {
        let slash = change.path.lastIndex(of: "/")
        let directory = slash.map { String(change.path[...$0]) } ?? ""
        let file = slash.map { String(change.path[change.path.index(after: $0)...]) } ?? change.path
        HStack(spacing: HootSpace.s8) {
            StatusMarker(FileStatus(rawValue: change.kind.rawValue) ?? .modified)
            HStack(spacing: 0) {
                Text(directory)
                    .foregroundStyle(HootColor.textSecondary)
                    .truncationMode(.head)
                Text(file)
                    .foregroundStyle(HootColor.textPrimary)
                    .layoutPriority(1)
            }
            .font(HootType.path.font)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: HootSpace.s6) {
                if let additions = change.additions, additions > 0 {
                    Text("+\(additions)").foregroundStyle(HootColor.success)
                }
                if let deletions = change.deletions, deletions > 0 {
                    Text("−\(deletions)").foregroundStyle(HootColor.danger)
                }
            }
            .font(HootType.mono.font)
            .monospacedDigit()
        }
        .frame(height: 20)
        .help(change.path)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(FileStatus(rawValue: change.kind.rawValue)?.name ?? "Changed"), \(change.path)")
    }
}

/// A calm, centred empty state: glyph, title, one line of help, and its actions.
struct EmptyState<Actions: View>: View {
    var symbol: String?
    var symbolColor: Color = HootColor.textSecondary
    let title: String
    let message: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: HootSpace.s6) {
            Group {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(symbolColor)
                } else {
                    OwlIcon(.asleep, height: 40)
                        .foregroundStyle(HootColor.textSecondary)
                }
            }
            .padding(.bottom, HootSpace.s4)
            .accessibilityHidden(true)
            Text(title)
                .hootText(HootType.emptyTitle)
                .foregroundStyle(HootColor.textPrimary)
                .multilineTextAlignment(.center)
            if !message.isEmpty {
                Text(message)
                    .font(.system(size: 12))
                    .lineSpacing(2)
                    .foregroundStyle(HootColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 260)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: HootSpace.s8) { actions }
                .padding(.top, HootSpace.s10)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, HootSpace.s24)
        .padding(.horizontal, HootSpace.s16)
        .padding(.bottom, 28)
    }
}

/// No Git executable: nothing else can work, so say how to fix it.
private struct GitMissingState: View {
    var body: some View {
        InlineFeedback(
            .error,
            title: "Git isn’t available",
            message: "Hoot needs Git to read your repositories. Install the Command Line Tools with "
                + "`xcode-select --install`, then reopen Hoot."
        )
        .padding(HootSpace.s14)
    }
}
