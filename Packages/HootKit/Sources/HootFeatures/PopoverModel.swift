import Foundation
import HootCore
import HootDesign
import HootGit
import Observation

/// What the popover asks of the app around it: windows, pickers and confirmations.
@MainActor
public protocol PopoverHost: AnyObject {
    func openSettings()
    /// A folder picker. `nil` if cancelled.
    func chooseFolder(title: String, prompt: String, message: String) async -> URL?
    /// Asks before removing a repository from Hoot. `true` to remove.
    func confirmRemove(name: String) async -> Bool
    /// Asks before discarding a file's changes (spec 10.4). `movesToTrash` for files Git doesn't
    /// have a committed copy of: they go to the Trash instead of being restored.
    func confirmDiscard(path: String, movesToTrash: Bool) async -> Bool
    /// Shows or hides the side panel with `openDiff` in it.
    func setDiffVisible(_ visible: Bool)
    /// Gives keyboard focus to the side panel (Tab into the diff), or back to the popover (⇧Tab).
    func focusSidePanel(_ focused: Bool)
}

public extension PopoverHost {
    func setDiffVisible(_: Bool) {}
    func focusSidePanel(_: Bool) {}
}

/// Where keyboard focus is in the popover. Mirrored from the view so Esc can follow its order.
public enum PopoverFocus: Hashable, Sendable {
    case search
    /// A group's header (Phase 10).
    case group(UUID)
    case row(UUID)
    /// A file in the expanded repository's Changes tab, by path (Phase 11).
    case file(UUID, String)
    case commitMessage(UUID)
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
    public var expandedID: UUID?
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
    /// The file whose diff the side panel shows, if any.
    public internal(set) var openDiff: OpenDiff?
    /// Counts Tabs into the open diff's lines: each one focuses them.
    public internal(set) var diffFocusRequests = 0
    /// Incremented each time the popover opens, so the view can reset focus.
    public private(set) var openCount = 0
    /// Incremented by ⌘F.
    public private(set) var searchFocusRequests = 0

    @ObservationIgnored public weak var host: PopoverHost?
    @ObservationIgnored public let launcher: AppLauncher
    @ObservationIgnored private var footerTask: Task<Void, Never>?
    @ObservationIgnored var diffTask: Task<Void, Never>?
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
        OverviewPresentation.rowModel(item, failure: failures[item.id])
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

public extension PopoverModel {
    // MARK: - Popover lifecycle

    func popoverDidOpen() {
        openCount += 1
        store?.holdSortOrder()
    }

    func popoverDidClose() {
        store?.releaseSortOrder()
    }

    func focusSearch() {
        searchFocusRequests += 1
    }

    /// Esc, in the design's order: clear the search, then leave the field, then collapse the
    /// expanded repository. Returns `false` when there's nothing left, so the popover closes.
    func handleEscape() -> Bool {
        if focus == .search, !searchText.isEmpty {
            searchText = ""
            return true
        }
        if focus == .search, let first = focusOrder.first {
            focus = first
            return true
        }
        // From a file back to its repository; the side panel closed first (the host's Esc).
        if case let .file(id, _) = focus {
            focus = .row(id)
            return true
        }
        // Leaving the commit message keeps what's typed.
        if case let .commitMessage(id) = focus {
            focus = .row(id)
            return true
        }
        if let expandedID {
            self.expandedID = nil
            focus = .row(expandedID)
            return true
        }
        return false
    }

    /// ↑/↓ between group headers and rows; ↑ from the top goes back to the search field.
    func moveFocus(by offset: Int) {
        let order = focusOrder
        switch focus {
        case .commitMessage:
            return
        case .search, nil:
            if offset > 0, let first = order.first {
                focus = first
            }
        case .row, .group, .file:
            guard let current = focus, let index = order.firstIndex(of: current) else {
                focus = order.first
                return
            }
            let next = index + offset
            if next < 0 {
                focus = .search
            } else if next < order.count {
                focus = order[next]
                followFocusWithDiff()
            }
        }
    }

    /// The list re-sorted under the keyboard focus. If the focused row is one that moved (pushed, so
    /// now in sync at the bottom), focus stays at its old place in the list instead of following it.
    /// The expanded repository keeps focus: you're working in it.
    func listOrderChanged(from old: [PopoverFocus], to new: [PopoverFocus]) {
        guard case let .row(id) = focus, id != expandedID else { return }
        focus = Self.focusAfterReorder(.row(id), from: old, to: new)
    }

    /// Where focus goes when the list goes from `old` to `new`: the same item unless it moved,
    /// otherwise whatever is now at its old place. The rows that stayed are the longest run that
    /// kept its order, so rows shifting because another moved (or a group opened above) don't count.
    static func focusAfterReorder(_ focus: PopoverFocus, from old: [PopoverFocus], to new: [PopoverFocus]) -> PopoverFocus {
        guard let oldIndex = old.firstIndex(of: focus), new.contains(focus), !new.isEmpty else { return focus }
        // Old positions, in the new order, of the items in both.
        let oldPositions = Dictionary(old.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let sequence = new.compactMap { oldPositions[$0] }
        guard let focused = sequence.firstIndex(of: oldIndex) else { return focus }
        // Longest increasing runs ending at and starting from each element.
        var ending = [Int](repeating: 1, count: sequence.count)
        for index in sequence.indices {
            for earlier in 0 ..< index where sequence[earlier] < sequence[index] {
                ending[index] = max(ending[index], ending[earlier] + 1)
            }
        }
        var starting = [Int](repeating: 1, count: sequence.count)
        for index in sequence.indices.reversed() {
            for later in index + 1 ..< sequence.count where sequence[later] > sequence[index] {
                starting[index] = max(starting[index], starting[later] + 1)
            }
        }
        let longest = ending.max() ?? 0
        let stayed = ending[focused] + starting[focused] - 1 == longest
        return stayed ? focus : new[min(oldIndex, new.count - 1)]
    }

    /// One repository expanded at a time (R7). Busy and still-checking rows don't expand, but an
    /// expanded one can always collapse.
    func toggleExpanded(_ id: UUID) {
        if expandedID == id {
            expandedID = nil
            if case .file(id, _) = focus {
                focus = .row(id)
            }
            return
        }
        guard let item = item(id), OverviewPresentation.busyLabel(item.snapshot) == nil else { return }
        expandedID = id
    }
}
