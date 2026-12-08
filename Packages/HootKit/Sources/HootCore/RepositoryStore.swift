import Foundation
import HootGit
import Observation

/// The list of repositories and their live state: what the popover and menu bar show.
///
/// Each repository has a `RepositoryMonitor` (its Git commands run one at a time) and, while the
/// store is started, a `FileWatcher` that refreshes it when files change. The store itself only
/// touches state on the main actor; Git work runs in the monitors.
@MainActor
@Observable
public final class RepositoryStore {
    /// Repositories in the order they were added. The UI uses `visibleItems`.
    public internal(set) var items: [RepoItem] = []
    /// The user's groups, in their order (Phase 10). Empty means the popover shows no headers.
    public internal(set) var groups: [RepoGroup] = []
    public var filter: RepoFilter = .all
    public var searchText = ""
    public var autoFetchInterval: AutoFetchInterval = .off {
        didSet { restartAutoFetch() }
    }

    /// Settings → Git & Refresh: refresh a repository when its files change. Off, statuses refresh
    /// on Refresh, after actions and on auto-fetch.
    public var refreshesOnFileChange = true {
        didSet {
            guard refreshesOnFileChange != oldValue else { return }
            applyWatchingSettings()
        }
    }

    public private(set) var isRefreshingAll = false
    /// Set when the repository list couldn't be saved.
    public private(set) var saveError: String?

    /// Rows to show: search and filter applied, sorted (R1, R3, R5).
    public var visibleItems: [RepoItem] {
        RepoList.visible(items, filter: filter, search: searchText, heldActivity: heldActivity ?? [:])
    }

    /// `visibleItems` split into the groups' sections, ungrouped last.
    public var visibleSections: [RepoSection] {
        RepoList.sections(visibleItems, groups: groups)
    }

    /// Activity times frozen by `holdSortOrder()`, or `nil` to sort by live activity.
    private var heldActivity: [UUID: Date]?

    /// Chip counts (R4).
    public var counts: [RepoFilter: Int] {
        RepoList.counts(items, search: searchText)
    }

    /// The menu bar owl's state and changed-file count (R8).
    public var summary: MenuBarSummary {
        RepoList.summary(items)
    }

    @ObservationIgnored private(set) var runner: GitRunner
    @ObservationIgnored private let persistence: RepositoryPersistence
    @ObservationIgnored private let conditions: FetchConditions
    @ObservationIgnored let canWatchFiles: Bool
    @ObservationIgnored private let autoFetchTick: Duration
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored var monitors: [UUID: RepositoryMonitor] = [:]
    @ObservationIgnored var watchers: [UUID: FileWatcher] = [:]
    @ObservationIgnored private var autoFetchTask: Task<Void, Never>?
    @ObservationIgnored private(set) var isStarted = false

    public init(
        runner: GitRunner,
        persistence: RepositoryPersistence = .standard,
        conditions: FetchConditions = SystemFetchConditions(),
        watchesFiles: Bool = true,
        autoFetchTick: Duration = .seconds(30),
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.runner = runner
        self.persistence = persistence
        self.conditions = conditions
        canWatchFiles = watchesFiles
        self.autoFetchTick = autoFetchTick
        self.now = now
    }

    // MARK: - Lifecycle

    /// Loads the saved list, refreshes everything, then keeps it up to date (file watching, auto-fetch).
    public func start() async {
        guard !isStarted else { return }
        isStarted = true
        loadSaved()
        restartAutoFetch()
        await refreshAll()
    }

    /// Lists the saved repositories without refreshing them, so the popover can show them as
    /// "Checking…" straight away (R10). `start()` calls this; calling it again does nothing.
    public func loadSaved() {
        let saved = persistence.loadAll()
        if groups.isEmpty {
            groups = saved.groups
        }
        for repository in saved.repositories where monitors[repository.id] == nil {
            items.append(RepoItem(repository: repository))
            monitors[repository.id] = RepositoryMonitor(path: repository.path, runner: runner)
        }
    }

    /// Whether any repository hasn't reported its status yet (the first load).
    public var isLoading: Bool {
        items.contains { $0.snapshot.isChecking }
    }

    public func stop() {
        isStarted = false
        autoFetchTask?.cancel()
        autoFetchTask = nil
        watchers.values.forEach { $0.stop() }
        watchers.removeAll()
    }

    // MARK: - Refreshing

    public func refreshAll() async {
        isRefreshingAll = true
        defer { isRefreshingAll = false }
        await refreshAllStatuses()
    }

    /// The `git` every repository runs with.
    public var gitExecutable: URL {
        runner.executableURL
    }

    /// Switches to another `git` (Settings → Git & Refresh) and re-reads every repository with it.
    public func useGit(_ runner: GitRunner) async {
        self.runner = runner
        watchers.values.forEach { $0.stop() }
        watchers.removeAll()
        for item in items {
            monitors[item.id] = RepositoryMonitor(path: item.repository.path, runner: runner)
        }
        await refreshAll()
    }

    func refreshAllStatuses() async {
        await withTaskGroup(of: Void.self) { group in
            for id in items.map(\.id) {
                group.addTask { await self.refresh(id) }
            }
        }
    }

    /// The header's Refresh (R12): re-reads every status, then fetches every repository that can be
    /// fetched, at most 4 at a time, so remote changes show up too. `isRefreshingAll` covers both.
    public func refreshAndFetchAll() async {
        guard !isRefreshingAll else { return }
        isRefreshingAll = true
        defer { isRefreshingAll = false }
        await refreshAllStatuses()
        let ids = items.filter { $0.snapshot.refreshError == nil && $0.snapshot.busyAction == nil }.map(\.id)
        await fetchLimited(ids)
    }

    public func refresh(_ id: UUID) async {
        guard let monitor = monitors[id] else { return }
        update(id) { $0.isRefreshing = true }
        do {
            let status = try await monitor.refresh()
            update(id) { snapshot in
                snapshot.status = status
                snapshot.refreshError = nil
            }
            await startWatching(id, monitor: monitor)
        } catch {
            update(id) { snapshot in
                snapshot.refreshError = error
                if error.kind == .pathMissing || error.kind == .notARepository {
                    snapshot.status = nil
                }
            }
            if error.kind == .pathMissing {
                watchers.removeValue(forKey: id)?.stop()
            }
        }
        update(id) { snapshot in
            snapshot.isRefreshing = false
            snapshot.lastRefreshed = now()
        }
    }

    // MARK: - Actions

    /// Fetches from all remotes. Records the result on the row: failures show as the row's error
    /// until the next successful fetch.
    public func fetch(_ id: UUID) async throws(GitError) {
        do {
            try await perform(.fetch, on: id) { try await $0.fetch() }
            update(id) { $0.fetchError = nil }
        } catch {
            if error.kind != .cancelled {
                update(id) { $0.fetchError = error }
            }
            update(id) { $0.lastFetched = now() }
            throw error
        }
        update(id) { $0.lastFetched = now() }
    }

    public func pull(_ id: UUID) async throws(GitError) {
        try await perform(.pull, on: id) { try await $0.pull() }
    }

    public func push(_ id: UUID) async throws(GitError) {
        try await perform(.push, on: id) { try await $0.push() }
    }

    /// Commits exactly `paths`. Returns the new commit's hash.
    @discardableResult
    public func commit(_ id: UUID, message: String, paths: [String]) async throws(GitError) -> String {
        try await perform(.commit, on: id) { try await $0.commit(message: message, paths: paths) }
    }

    public func discard(_ id: UUID, changes: [FileChange]) async throws(GitError) {
        try await perform(.discard, on: id) { try await $0.discard(changes) }
    }

    /// The last `limit` commits, for the History tab. Read through the monitor, so it waits for
    /// a running action instead of reading a half-finished one.
    public func history(_ id: UUID, limit: Int = 20) async throws(GitError) -> RepoHistory {
        guard let monitor = monitors[id] else { throw GitError(kind: .pathMissing) }
        return try await monitor.perform { try await $0.history(limit: limit) }
    }

    /// Runs an action through the repository's monitor, showing it as busy, then refreshes.
    func perform<T: Sendable>(
        _ action: RepoAction,
        on id: UUID,
        _ body: @escaping @Sendable (GitRepository) async throws -> T
    ) async throws(GitError) -> T {
        guard let monitor = monitors[id] else { throw GitError(kind: .pathMissing) }
        update(id) { $0.busyAction = action }
        let result: Result<T, GitError>
        do {
            result = try await .success(monitor.perform(body))
        } catch {
            result = .failure(error)
        }
        update(id) { $0.busyAction = nil }
        await refresh(id)
        return try result.get()
    }

    // MARK: - File watching

    private func startWatching(_ id: UUID, monitor: RepositoryMonitor) async {
        guard canWatchFiles, refreshesOnFileChange(for: id), isStarted, watchers[id] == nil else { return }
        let gitDirectory = await monitor.gitDirectory
        // The monitor may have been removed while we waited.
        guard monitors[id] != nil, watchers[id] == nil else { return }
        var paths = [monitor.path]
        if let gitDirectory, !realPath(gitDirectory.path).hasPrefix(realPath(monitor.path.path) + "/") {
            paths.append(gitDirectory) // e.g. a worktree, whose .git lives elsewhere
        }
        let watcher = FileWatcher(paths: paths, gitDirectory: gitDirectory) { [weak self] in
            Task { @MainActor in await self?.refresh(id) }
        }
        if watcher.start() {
            watchers[id] = watcher
        }
    }

    // MARK: - Auto-fetch

    /// Restarts the background fetch loop. Runs while any repository has auto-fetch on, its own
    /// group's interval or the app-wide one.
    func restartAutoFetch() {
        autoFetchTask?.cancel()
        autoFetchTask = nil
        guard isStarted, items.contains(where: { autoFetchInterval(for: $0.id).seconds != nil }) else { return }
        let startedAt = now()
        let tick = autoFetchTick
        autoFetchTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.runDueFetches(startedAt: startedAt)
                try? await Task.sleep(for: tick)
            }
        }
    }

    /// Fetches the repositories that are due, each by its own interval, at most 4 at a time.
    private func runDueFetches(startedAt: Date) async {
        guard conditions.allowsBackgroundFetch else { return }
        let eligible = items.filter { $0.snapshot.refreshError == nil && $0.snapshot.busyAction == nil }
        let lastFetched = Dictionary(
            uniqueKeysWithValues: eligible.compactMap { item in item.snapshot.lastFetched.map { (item.id, $0) } }
        )
        let byInterval = Dictionary(grouping: eligible.map(\.id)) { autoFetchInterval(for: $0).seconds }
        var due: [UUID] = []
        for case let (interval?, ids) in byInterval {
            due += AutoFetchPlanner.due(ids, lastFetched: lastFetched, startedAt: startedAt, now: now(), interval: interval)
        }
        await fetchLimited(due)
    }

    /// Fetches `ids`, at most 4 at a time, top of the list first. Failures are recorded on each row.
    private func fetchLimited(_ ids: [UUID]) async {
        let rank = Dictionary(uniqueKeysWithValues: displayOrder.enumerated().map { ($1, $0) })
        let ordered = ids.sorted { rank[$0, default: .max] < rank[$1, default: .max] }
        await withTaskGroup(of: Void.self) { group in
            for (index, id) in ordered.enumerated() {
                if index >= 4 {
                    await group.next()
                }
                group.addTask { try? await self.fetch(id) }
            }
        }
    }

    // MARK: - Helpers

    func update(_ id: UUID, _ change: (inout RepoSnapshot) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index].snapshot)
    }

    func save() {
        do {
            try persistence.save(items.map(\.repository), groups: groups)
            saveError = nil
        } catch {
            saveError = error.localizedDescription
        }
    }
}

// MARK: - Sort order while the popover is open

public extension RepositoryStore {
    /// Keeps the recent-activity order still while the popover is open, so working in one
    /// repository doesn't move rows under the pointer. Moves between tiers (a commit leaving the
    /// changes tier, say) still happen. Repositories without a known time yet use their live one.
    func holdSortOrder() {
        heldActivity = items.reduce(into: [:]) { held, item in
            held[item.id] = item.snapshot.status?.lastActivity
        }
    }

    /// Sorts by live activity again; called when the popover closes.
    func releaseSortOrder() {
        heldActivity = nil
    }
}

extension RepositoryStore {
    /// Every repository in the order the popover lists it (search and filter aside), group by group.
    /// Refresh and auto-fetch go down it, so the rows at the top update first.
    var displayOrder: [UUID] {
        let sorted = RepoList.sorted(items, heldActivity: heldActivity ?? [:])
        return RepoList.sections(sorted, groups: groups).flatMap { $0.items.map(\.id) }
    }
}

public extension RepositoryStore {
    /// What the next commit would change in one file, for the side panel. Read through the monitor
    /// like History, so it never runs alongside a commit or a pull.
    func diff(_ id: UUID, for change: FileChange) async throws(GitError) -> FileDiff {
        guard let monitor = monitors[id] else { throw GitError(kind: .pathMissing) }
        return try await monitor.perform { try await $0.diff(for: change) }
    }
}

// MARK: - Commit detail (Phase 12)

public extension RepositoryStore {
    /// One commit's message, people and files, for the side panel. Read through the monitor like History.
    func commitDetail(_ id: UUID, hash: String) async throws(GitError) -> CommitDetail {
        guard let monitor = monitors[id] else { throw GitError(kind: .pathMissing) }
        return try await monitor.perform { try await $0.commitDetail(hash) }
    }

    /// What one file of a commit changed.
    func diff(_ id: UUID, of file: CommitFile, in commit: CommitDetail) async throws(GitError) -> FileDiff {
        guard let monitor = monitors[id] else { throw GitError(kind: .pathMissing) }
        return try await monitor.perform { try await $0.diff(of: file, in: commit) }
    }

    /// Where the repository's commits are on the web, if on GitHub, GitLab or Bitbucket.
    func webRemote(_ id: UUID) async -> RemoteWebURL? {
        guard let monitor = monitors[id] else { return nil }
        return try? await monitor.perform { await $0.webRemote() }
    }

    /// Makes a new commit undoing `hash`, showing the repository as busy meanwhile. Returns the new commit.
    @discardableResult
    func revert(_ id: UUID, hash: String) async throws(GitError) -> String {
        try await perform(.revert, on: id) { try await $0.revert(hash) }
    }
}
