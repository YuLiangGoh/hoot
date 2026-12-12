import Foundation
import HootCore
import HootDesign
import HootGit
import Observation

/// Where keyboard focus is in the popover. Mirrored from the view so Esc can follow its order.
public enum PopoverFocus: Hashable, Sendable {
    case search
    /// A group's header (Phase 10).
    case group(UUID)
    case row(UUID)
    /// A file in the expanded repository's Changes tab, by path (Phase 11).
    case file(UUID, String)
    /// The `"↓ N incoming"` disclosure bar in Changes (Phase 13).
    case incomingHeader(UUID)
    /// An incoming commit inside Changes' unfolded incoming section (Phase 13).
    case incomingCommit(UUID, String)
    /// The `"Stashes (N)"` disclosure bar in Changes (Phase 15).
    case stashHeader(UUID)
    /// A stash entry inside Changes' unfolded stashes section (Phase 15), by hash.
    case stash(UUID, String)
    /// A commit in the expanded repository's History tab, by hash (Phase 12).
    case commit(UUID, String)
    case commitMessage(UUID)
    /// The branch switcher's search field, branch rows, New Branch button, and name field (Phase 14).
    case branchSearch(UUID)
    case branch(UUID, String)
    case newBranch(UUID)
    case newBranchName(UUID)
    /// The merge sheet's message field (Phase 22).
    case mergeMessage(UUID)
}

/// A brief message in the footer (R6), replacing the status line for a few seconds.
public struct FooterMessage: Equatable, Sendable {
    public var text: String
    public var isSuccess: Bool

    public init(text: String, isSuccess: Bool) {
        self.text = text
        self.isSuccess = isSuccess
    }
}

/// State and actions for the popover's Overview.
@MainActor
@Observable
public final class PopoverModel {
    /// `nil` when no Git executable was found: the popover shows that error instead of the list.
    public let store: RepositoryStore?
    public var expandedID: UUID? {
        didSet {
            if expandedID != oldValue {
                if let oldValue {
                    switchErrors[oldValue] = nil
                    stashErrors[oldValue] = nil
                }
                if openBranchSwitcherID != nil, openBranchSwitcherID != expandedID {
                    closeBranchSwitcher(returningFocus: false)
                }
                if let mergeSheet, mergeSheet.repositoryID != expandedID {
                    self.mergeSheet = nil
                }
            }
        }
    }

    public var focus: PopoverFocus?
    public private(set) var footerMessage: FooterMessage?
    public internal(set) var failures: [UUID: ActionFailure] = [:]
    /// Per repository: the commit message, the files left out, and the open tab. Kept while the
    /// repository is collapsed, so nothing typed is lost.
    public internal(set) var drafts: [UUID: CommitDraft] = [:]
    /// Repositories with a user action in flight, including the gap between Commit and Push,
    /// so a second click can't start another.
    public internal(set) var pending: [UUID: PendingAction] = [:]
    /// Per repository: the History tab's commits, loaded when the tab shows.
    public internal(set) var histories: [UUID: HistoryState] = [:]
    /// Per repository: incoming commits on `@{upstream}` not in `HEAD` yet (Phase 13).
    public internal(set) var incomings: [UUID: IncomingState] = [:]
    /// Per repository: `pull.rebase` for diverged branches (Phase 13).
    public internal(set) var pullBehaviors: [UUID: PullBehavior] = [:]
    /// Repositories whose Changes `"↓ N incoming"` section is unfolded (folded by default).
    public internal(set) var expandedIncoming: Set<UUID> = []
    /// Expanded repository whose branch switcher is currently open (Phase 14).
    public internal(set) var openBranchSwitcherID: UUID?
    /// Per repository: branches loaded from `git for-each-ref` (Phase 14).
    public internal(set) var branchesByRepo: [UUID: BranchListState] = [:]
    public var branchSearchText = ""
    public internal(set) var isCreatingBranch = false
    public var newBranchName = ""
    public internal(set) var createBranchError: GitError?
    /// A failed branch switch, shown inline at the top of the workspace without marking the row as broken.
    public internal(set) var switchErrors: [UUID: SwitchFailure] = [:]
    /// Merge Into Current Branch…, shown in place of the branch switcher (Phase 22).
    public internal(set) var mergeSheet: MergeSheetModel?
    public internal(set) var mergeFocusRequests = 0
    public internal(set) var branchSearchFocusRequests = 0
    public internal(set) var newBranchFocusRequests = 0
    /// The file whose diff the side panel shows, if any.
    public internal(set) var openDiff: OpenDiff?
    /// Counts Tabs into the open diff's lines: each one focuses them.
    public internal(set) var diffFocusRequests = 0
    /// The commit whose detail the side panel shows, if any (Phase 12).
    public internal(set) var openCommit: OpenCommit?
    /// Counts moves of focus into the open commit's files.
    public internal(set) var commitFocusRequests = 0
    /// Per repository: stashes loaded from `git stash list` (Phase 15).
    public internal(set) var stashesByRepo: [UUID: StashListState] = [:]
    /// Repositories whose Changes `"Stashes (N)"` section is unfolded.
    public internal(set) var expandedStashes: Set<UUID> = []
    /// The stash whose diff the side panel shows, if any (Phase 15).
    public internal(set) var openStash: OpenStash?
    /// A failed stash operation shown inline in Changes without marking the row as broken.
    public internal(set) var stashErrors: [UUID: StashFailure] = [:]
    /// Incremented each time the popover opens, so the view can reset focus.
    public internal(set) var openCount = 0
    /// Incremented by ⌘F.
    public internal(set) var searchFocusRequests = 0
    /// Where focus goes when the popover next opens, instead of search (a notification's click).
    @ObservationIgnored var focusOnOpen: PopoverFocus?

    /// Pull request status (Phase 20); `nil` in tests and previews that don't need it.
    public var pullRequests: PullRequestStore?
    /// Who writes commit message suggestions (Phase 23); `nil` hides Suggest Message.
    public var commitMessages: CommitMessageService?
    /// Per repository: a suggestion running, made, or failed.
    public internal(set) var suggestions: [UUID: SuggestionState] = [:]
    @ObservationIgnored var suggestionTasks: [UUID: Task<Void, Never>] = [:]

    @ObservationIgnored public weak var host: PopoverHost?
    @ObservationIgnored public let launcher: AppLauncher
    @ObservationIgnored private var footerTask: Task<Void, Never>?
    @ObservationIgnored var diffTask: Task<Void, Never>?
    @ObservationIgnored var commitTask: Task<Void, Never>?
    @ObservationIgnored var stashTask: Task<Void, Never>?
    @ObservationIgnored private let footerDuration: Duration

    public init(store: RepositoryStore?, launcher: AppLauncher = .system, footerDuration: Duration = .seconds(3)) {
        self.store = store
        self.launcher = launcher
        self.footerDuration = footerDuration
    }

    // MARK: - Derived state

    public var items: [RepoItem] {
        store?.items ?? []
    }

    public var visibleItems: [RepoItem] {
        store?.visibleItems ?? []
    }

    public var hasRepositories: Bool {
        !items.isEmpty
    }

    public var isLoading: Bool {
        store?.isLoading ?? false
    }

    public var searchText: String {
        get { store?.searchText ?? "" }
        set {
            guard let store, store.searchText != newValue else { return }
            store.searchText = newValue
            expandedID = nil
        }
    }

    public var filter: RepoFilter {
        get { store?.filter ?? .all }
        set {
            guard let store else { return }
            let order = RepoFilter.allCases
            if newValue != store.filter, let old = order.firstIndex(of: store.filter), let new = order.firstIndex(of: newValue) {
                filterMovedForward = new > old
                hasSwitchedFilter = true
            }
            store.filter = newValue
            expandedID = nil
        }
    }

    /// Whether the last filter chosen is to the right of the one before, so the list slides in from
    /// that side.
    private(set) var filterMovedForward = true
    /// Set once a filter is chosen, so the list doesn't slide in when the popover first fills.
    private(set) var hasSwitchedFilter = false

    public var owlState: OwlState {
        guard let store else { return .error }
        return OverviewPresentation.owlState(store.summary, isLoading: store.isLoading, hasRepositories: hasRepositories)
    }

    /// What the menu bar owl acts out while an action runs, or nil when it shows the state.
    public var menuBarActivity: OwlActivity? {
        OverviewPresentation.menuBarActivity(items.compactMap(\.snapshot.busyAction))
    }

    public var changedFileCount: Int {
        store?.summary.changedFileCount ?? 0
    }

    /// True when every repository has reported, none has a problem, and all are clean and synced.
    public var allClean: Bool {
        hasRepositories && !isLoading && items.allSatisfy { problem(for: $0) == nil && $0.snapshot.tier == .clean }
    }

    /// Repositories with changes, commits to sync, or a problem: the header's "3 need attention".
    public var attentionCount: Int {
        items.count { !$0.snapshot.isChecking && (problem(for: $0) != nil || $0.snapshot.tier != .clean) }
    }

    public func problem(for item: RepoItem) -> RepoProblem? {
        OverviewPresentation.problem(item, failure: failures[item.id])
    }

    public func rowModel(for item: RepoItem) -> RepoRowModel {
        var row = OverviewPresentation.rowModel(item, failure: failures[item.id])
        row.pullRequest = pullRequestBadge(item.id)
        return row
    }

    func item(_ id: UUID) -> RepoItem? {
        items.first { $0.id == id }
    }

    // MARK: - Actions

    public func openSettings() {
        host?.openSettings()
    }

    public func refresh() {
        guard let store, !store.isRefreshingAll else { return }
        Task { await store.refreshAndFetchAll() }
    }

    public func fetch(_ id: UUID) {
        run(.fetch, on: id) { store throws(GitError) in try await store.fetch(id) }
    }

    public func pull(_ id: UUID) {
        run(.pull, on: id) { store throws(GitError) in try await store.pull(id) }
    }

    public func push(_ id: UUID) {
        run(.push, on: id) { store throws(GitError) in try await store.push(id) }
    }

    /// Runs again whatever failed: the push or pull, the fetch, or reading the status.
    public func retry(_ id: UUID) {
        guard let item = item(id) else { return }
        switch problem(for: item) {
        case let .failed(action, _):
            switch action {
            case .pull: pull(id)
            case .push: push(id)
            case .fetch: fetch(id)
            case .commit: commit(id, andPush: failures[id]?.thenPush ?? false)
            default: Task { await store?.refresh(id) }
            }
        case .unavailable, nil:
            Task { await store?.refresh(id) }
        }
    }

    private func run(
        _ action: RepoAction,
        on id: UUID,
        _ body: @escaping @MainActor (RepositoryStore) async throws(GitError) -> Void
    ) {
        guard let store, let before = item(id), canStart(before) else { return }
        pending[id] = PendingAction(action)
        Task {
            defer { pending[id] = nil }
            do throws(GitError) {
                try await body(store)
                failures[id] = nil
                let after = item(id)?.snapshot
                showFooter(
                    OverviewPresentation.successMessage(
                        action,
                        name: before.repository.displayName,
                        before: before.snapshot,
                        after: after
                    ),
                    isSuccess: true
                )
            } catch {
                if action != .fetch, error.kind != .cancelled {
                    failures[id] = ActionFailure(action: action, error: error)
                }
            }
        }
    }

    public func open(_ id: UUID, in app: ExternalApp) {
        guard let item = item(id) else { return }
        launcher.open(item.repository.path, app.bundleIdentifier)
    }

    public func reveal(_ id: UUID) {
        guard let item = item(id) else { return }
        launcher.reveal(item.repository.path)
    }

    /// Pin to Top / Unpin. The row moves straight away, even while the popover holds its order.
    public func setPinned(_ id: UUID, _ isPinned: Bool) {
        store?.setPinned(id, isPinned)
    }

    public func copyPath(_ id: UUID) {
        guard let item = item(id) else { return }
        launcher.copy(item.repository.path.path)
        showFooter("Copied \(OverviewPresentation.abbreviatedPath(item.repository.path)).", isSuccess: true)
    }

    // MARK: - Footer

    public func showFooter(_ text: String, isSuccess: Bool) {
        footerMessage = FooterMessage(text: text, isSuccess: isSuccess)
        footerTask?.cancel()
        let duration = footerDuration
        footerTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.footerMessage = nil
        }
    }
}
