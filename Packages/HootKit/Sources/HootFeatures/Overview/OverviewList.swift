import HootCore
import HootDesign
import HootGit
import SwiftUI

/// The list area: rows (with the expanded repository), or the right empty state.
struct OverviewList: View {
    @Bindable var model: PopoverModel
    let focus: FocusState<PopoverFocus?>.Binding

    var body: some View {
        // A new filter brings in a new page: from the right when it's further along the bar, from
        // the left when it's back towards All.
        content
            .modifier(PageIn(from: model.filterMovedForward ? .trailing : .leading, animated: model.hasSwitchedFilter))
            // Inside the identity, so each filter's page starts hidden and comes in.
            .id(model.filter)
    }

    @ViewBuilder private var content: some View {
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
            LazyVStack(spacing: HootSpace.s4) {
                if model.allClean, model.filter == .all, model.searchText.isEmpty {
                    InlineFeedback(.success, message: "All repositories are up to date.", compact: true)
                        .padding(.top, HootSpace.s2)
                        .padding(.bottom, HootSpace.s6)
                }
                ForEach(model.visibleSections) { section in
                    OverviewSection(model: model, section: section, focus: focus)
                }
            }
            .padding(.top, HootSpace.s4)
            .padding(.bottom, HootSpace.s10)
            .padding(.horizontal, HootSpace.s10)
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

/// Scroll target for a group's header.
struct GroupAnchor: Hashable {
    let id: UUID
}

/// A group's header and, unless it's collapsed, its rows. Without groups, just the rows.
private struct OverviewSection: View {
    let model: PopoverModel
    let section: RepoSection
    let focus: FocusState<PopoverFocus?>.Binding

    var body: some View {
        let isCollapsed = model.isCollapsed(section)
        if let group = section.group, let header = model.headerModel(for: section) {
            GroupHeader(header, isCollapsed: isCollapsed) { model.toggleGroup(group.id) }
                .focused(focus, equals: .group(group.id))
                .accessibilityIdentifier("group-header-\(group.name)")
                .id(GroupAnchor(id: group.id))
                // Space above every header but the first, so groups read as blocks.
                .padding(.top, model.visibleSections.first?.id == section.id ? 0 : HootSpace.s6)
        } else if !model.groups.isEmpty {
            // Ungrouped rows get a plain heading, or they'd read as part of the group above.
            HStack(spacing: HootSpace.s4) {
                Text("Other")
                    .hootText(HootType.section)
                    .foregroundStyle(HootColor.textSecondary)
                Text("\(section.items.count)")
                    .hootText(HootType.meta)
                    .foregroundStyle(HootColor.textTertiary)
                Spacer(minLength: 0)
            }
            // Lines up with the group names, after their chevrons.
            .padding(.leading, HootSpace.s6 + 10 + HootSpace.s4)
            .frame(height: 24)
            .padding(.top, model.visibleSections.first?.id == section.id ? 0 : HootSpace.s6)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("group-header-other")
        }
        if !isCollapsed {
            ForEach(section.items) { item in
                OverviewRow(model: model, item: item, focus: focus)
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
                busyActivity: OverviewPresentation.busyActivity(item.snapshot),
                onToggle: { model.toggleExpanded(item.id) },
                onRetry: { model.retry(item.id) },
                onLocate: { model.locate(item.id) }
            )
            .focused(focus, equals: .row(item.id))
            .contextMenu { RepoContextMenu(model: model, item: item) }
            .modifier(RowActions(model: model, item: item))
            .accessibilityIdentifier("repo-row-\(item.repository.displayName)")
            // Stays open while an action runs from inside it; only a still-checking row has nothing to show.
            if isExpanded, !item.snapshot.isChecking {
                ExpandedWell(model: model, item: item, focus: focus)
                    .transition(.opacity)
            }
        }
        // Expanded, the repository is one raised card: its row on top, its work below.
        .background {
            if isExpanded {
                Color.clear.hootGlass(.raised, cornerRadius: 14)
            }
        }
        .padding(.vertical, isExpanded ? HootSpace.s2 : 0)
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
            .accessibilityAction(named: item.repository.isPinned ? "Unpin" : "Pin to Top") {
                model.setPinned(item.id, !item.repository.isPinned)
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

    /// Something to push, or a branch to publish.
    var canPush: Bool {
        !isBlocked && (item.snapshot.ahead > 0 || item.snapshot.status?.branch.canPublish == true)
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
        ForEach(model.launcher.openInApps(preferring: model.store?.editorID(for: item.id))) { app in
            Button("Open in \(app.name)", systemImage: app.systemImage) { model.open(id, in: app) }
                .disabled(menu.isUnavailable)
        }
        Button("Reveal in Finder", systemImage: "folder") { model.reveal(id) }
            .disabled(menu.isUnavailable)
        Button("Copy Path", systemImage: "doc.on.doc") { model.copyPath(id) }
        Divider()
        PinButton(model: model, item: item)
        MoveToGroupMenu(model: model, item: item)
        Button("Remove from Hoot…", systemImage: "trash", role: .destructive) { model.remove(id) }
    }
}

/// Pin to Top / Unpin, in the row's context menu and in Settings → Repositories.
struct PinButton: View {
    let model: PopoverModel
    let item: RepoItem

    var body: some View {
        let isPinned = item.repository.isPinned
        Button(isPinned ? "Unpin" : "Pin to Top", systemImage: isPinned ? "pin.slash" : "pin") {
            model.setPinned(item.id, !isPinned)
        }
    }
}

/// Move to Group ▸ in the row's menu, once there are groups.
struct MoveToGroupMenu: View {
    let model: PopoverModel
    let item: RepoItem

    var body: some View {
        if !model.groups.isEmpty {
            let current = item.repository.groupID
            Menu("Move to Group", systemImage: "folder") {
                ForEach(model.groups) { group in
                    Toggle(group.name, isOn: Binding(
                        get: { current == group.id },
                        set: {
                            if $0 {
                                model.move(item.id, toGroup: group.id)
                            }
                        }
                    ))
                }
                Divider()
                Button("Remove from Group") { model.move(item.id, toGroup: nil) }
                    .disabled(current == nil)
            }
        }
    }
}

/// The expanded repository. A missing folder or an unreadable repository explains itself, with its
/// recovery; otherwise the workspace shows Changes and History, with any failed action inside.
private struct ExpandedWell: View {
    let model: PopoverModel
    let item: RepoItem
    let focus: FocusState<PopoverFocus?>.Binding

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
            case let .failed(nil, error):
                // The status can't be read, so there are no files to show.
                let copy = OverviewPresentation.errorCopy(.failed(action: nil, error: error), item: item)
                InlineFeedback(.error, title: copy?.title, message: copy?.message, details: error.technicalDetails) {
                    HootButton("Retry", size: .small) { model.retry(item.id) }
                    HootButton("Open in Terminal", systemImage: "terminal", kind: .plain, size: .small) {
                        model.open(item.id, in: .terminal)
                    }
                }
            case let problem:
                RepoWorkspace(model: model, item: item, failure: problem, focus: focus)
            }
        }
        .padding(.horizontal, HootSpace.s10)
        .padding(.bottom, HootSpace.s10)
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
