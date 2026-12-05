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
}

/// Where keyboard focus is in the popover. Mirrored from the view so Esc can follow its order.
public enum PopoverFocus: Hashable, Sendable {
    case search
    case row(UUID)
    case commitMessage(UUID)
}

/// A brief message in the footer (R6), replacing the status line for a few seconds.
public struct FooterMessage: Equatable, Sendable {
    public var text: String
    public var isSuccess: Bool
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
    /// Incremented each time the popover opens, so the view can reset focus.
    public private(set) var openCount = 0
    /// Incremented by ⌘F.
    public private(set) var searchFocusRequests = 0

    @ObservationIgnored public weak var host: PopoverHost?
    @ObservationIgnored public let launcher: AppLauncher
    @ObservationIgnored private var footerTask: Task<Void, Never>?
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
            store.filter = newValue
            expandedID = nil
        }
    }

    public var owlState: OwlState {
        guard let store else { return .error }
        return OverviewPresentation.owlState(store.summary, isLoading: store.isLoading, hasRepositories: hasRepositories)
    }

    public var changedFileCount: Int {
        store?.summary.changedFileCount ?? 0
    }

    /// True when every repository has reported, none has a problem, and all are clean and synced.
    public var allClean: Bool {
        hasRepositories && !isLoading && items.allSatisfy { problem(for: $0) == nil && $0.snapshot.tier == .clean }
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

    public func addRepository() {
        Task {
            guard let store, let url = await host?.chooseFolder(
                title: "Add Repository",
                prompt: "Add",
                message: "Choose a folder inside a Git repository."
            ) else { return }
            do throws(GitError) {
                let repository = try await store.add(url)
                showFooter("Added \(repository.displayName).", isSuccess: true)
            } catch {
                showFooter(
                    error.kind == .notARepository ? "That folder isn’t in a Git repository." : ErrorCopy(error, action: nil)
                        .message,
                    isSuccess: false
                )
            }
        }
    }

    public func scanFolder() {
        Task {
            guard let store, let url = await host?.chooseFolder(
                title: "Scan Folder",
                prompt: "Scan",
                message: "Hoot adds every Git repository it finds in this folder."
            ) else { return }
            let outcome = await store.addRepositories(in: url)
            showFooter(Self.scanSummary(outcome, folder: url.lastPathComponent), isSuccess: !outcome.added.isEmpty)
        }
    }

    nonisolated static func scanSummary(_ outcome: RepositoryStore.ScanOutcome, folder: String) -> String {
        if !outcome.added.isEmpty {
            let count = OverviewPresentation.countLabel(outcome.added.count, "repository", plural: "repositories")
            return "Added \(count) from \(folder)."
        }
        if outcome.alreadyAdded > 0 {
            return "Every repository in \(folder) is already in Hoot."
        }
        return "No Git repositories found in \(folder)."
    }

    public func locate(_ id: UUID) {
        Task {
            guard let store, let item = item(id), let url = await host?.chooseFolder(
                title: "Locate \(item.repository.displayName)",
                prompt: "Choose",
                message: "Choose the folder where \(item.repository.displayName) is now."
            ) else { return }
            do throws(GitError) {
                try await store.relocate(id, to: url)
                showFooter("Found \(item.repository.displayName).", isSuccess: true)
            } catch {
                showFooter(
                    error.kind == .notARepository ? "That folder isn’t in a Git repository." : ErrorCopy(error, action: nil)
                        .message,
                    isSuccess: false
                )
            }
        }
    }

    public func remove(_ id: UUID) {
        Task {
            guard let store, let item = item(id),
                  await host?.confirmRemove(name: item.repository.displayName) == true else { return }
            if expandedID == id {
                expandedID = nil
            }
            failures[id] = nil
            drafts[id] = nil
            histories[id] = nil
            store.remove(id)
            showFooter("Removed \(item.repository.displayName) from Hoot.", isSuccess: true)
        }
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
        if focus == .search, let first = visibleItems.first {
            focus = .row(first.id)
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

    /// ↑/↓ between rows; ↑ from the first row goes back to the search field.
    func moveFocus(by offset: Int) {
        let ids = visibleItems.map(\.id)
        switch focus {
        case .commitMessage:
            return
        case .search, nil:
            if offset > 0, let first = ids.first {
                focus = .row(first)
            }
        case let .row(id):
            guard let index = ids.firstIndex(of: id) else {
                focus = ids.first.map(PopoverFocus.row)
                return
            }
            let next = index + offset
            if next < 0 {
                focus = .search
            } else if next < ids.count {
                focus = .row(ids[next])
            }
        }
    }

    /// One repository expanded at a time (R7). Busy and still-checking rows don't expand, but an
    /// expanded one can always collapse.
    func toggleExpanded(_ id: UUID) {
        if expandedID == id {
            expandedID = nil
            return
        }
        guard let item = item(id), OverviewPresentation.busyLabel(item.snapshot) == nil else { return }
        expandedID = id
    }
}
