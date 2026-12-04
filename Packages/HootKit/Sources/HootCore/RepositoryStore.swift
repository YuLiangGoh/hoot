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
    public private(set) var items: [RepoItem] = []
    public var filter: RepoFilter = .all
    public var searchText = ""
    public var autoFetchInterval: AutoFetchInterval = .off {
        didSet { restartAutoFetch() }
    }

    public private(set) var isRefreshingAll = false
    /// Set when the repository list couldn't be saved.
    public private(set) var saveError: String?

    /// Rows to show: search and filter applied, sorted (R1, R3, R5).
    public var visibleItems: [RepoItem] {
        RepoList.visible(items, filter: filter, search: searchText)
    }

    /// Chip counts (R4).
    public var counts: [RepoFilter: Int] {
        RepoList.counts(items, search: searchText)
    }

    /// The menu bar owl's state and changed-file count (R8).
    public var summary: MenuBarSummary {
        RepoList.summary(items)
    }

    @ObservationIgnored private let runner: GitRunner
    @ObservationIgnored private let persistence: RepositoryPersistence
    @ObservationIgnored private let conditions: FetchConditions
    @ObservationIgnored private let watchesFiles: Bool
    @ObservationIgnored private let autoFetchTick: Duration
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var monitors: [UUID: RepositoryMonitor] = [:]
    @ObservationIgnored private var watchers: [UUID: FileWatcher] = [:]
    @ObservationIgnored private var autoFetchTask: Task<Void, Never>?
    @ObservationIgnored private var isStarted = false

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
        self.watchesFiles = watchesFiles
        self.autoFetchTick = autoFetchTick
        self.now = now
    }

    // MARK: - Lifecycle

    /// Loads the saved list, refreshes everything, then keeps it up to date (file watching, auto-fetch).
    public func start() async {
        guard !isStarted else { return }
        isStarted = true
        for repository in persistence.load() where monitors[repository.id] == nil {
            items.append(RepoItem(repository: repository))
            monitors[repository.id] = RepositoryMonitor(path: repository.path, runner: runner)
        }
        restartAutoFetch()
        await refreshAll()
    }

    public func stop() {
        isStarted = false
        autoFetchTask?.cancel()
        autoFetchTask = nil
        watchers.values.forEach { $0.stop() }
        watchers.removeAll()
    }

    // MARK: - Adding and removing

    /// Adds the repository containing `url` (any folder inside it). Adding one that's already
    /// in the list returns the existing entry.
    @discardableResult
    public func add(_ url: URL) async throws(GitError) -> Repository {
        let root: URL
        do {
            root = try await GitRepository.open(at: url, runner: runner).root
        } catch let error as GitError {
            throw error
        } catch {
            throw GitError(kind: .unknown, output: String(describing: error))
        }
        let key = realPath(root.path)
        if let existing = items.first(where: { realPath($0.repository.path.path) == key }) {
            return existing.repository
        }
        let repository = Repository(path: root)
        items.append(RepoItem(repository: repository))
        monitors[repository.id] = RepositoryMonitor(path: root, runner: runner)
        save()
        await refresh(repository.id)
        return repository
    }

    public struct ScanOutcome: Sendable, Equatable {
        /// Newly added repositories.
        public var added: [Repository]
        /// Repositories found that were already in the list.
        public var alreadyAdded: Int
        /// Folders with a `.git` entry that Git couldn't open.
        public var failed: [URL]
    }

    /// Adds every repository found under `folder` (Settings → Scan folder…).
    public func addRepositories(in folder: URL) async -> ScanOutcome {
        let found = await Task.detached { RepositoryScanner.scan(folder) }.value
        var outcome = ScanOutcome(added: [], alreadyAdded: 0, failed: [])
        for url in found {
            let countBefore = items.count
            do {
                let repository = try await add(url)
                if items.count > countBefore {
                    outcome.added.append(repository)
                } else {
                    outcome.alreadyAdded += 1
                }
            } catch {
                outcome.failed.append(url)
            }
        }
        return outcome
    }

    /// Removes the repository from Hoot. Nothing on disk changes.
    public func remove(_ id: UUID) {
        watchers.removeValue(forKey: id)?.stop()
        monitors.removeValue(forKey: id)
        items.removeAll { $0.id == id }
        save()
    }

    // MARK: - Refreshing

    public func refreshAll() async {
        isRefreshingAll = true
        defer { isRefreshingAll = false }
        await withTaskGroup(of: Void.self) { group in
            for id in items.map(\.id) {
                group.addTask { await self.refresh(id) }
            }
        }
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

    /// Runs an action through the repository's monitor, showing it as busy, then refreshes.
    private func perform<T: Sendable>(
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
        guard watchesFiles, isStarted, watchers[id] == nil else { return }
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

    private func restartAutoFetch() {
        autoFetchTask?.cancel()
        autoFetchTask = nil
        guard isStarted, let interval = autoFetchInterval.seconds else { return }
        let startedAt = now()
        let tick = autoFetchTick
        autoFetchTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.runDueFetches(startedAt: startedAt, interval: interval)
                try? await Task.sleep(for: tick)
            }
        }
    }

    /// Fetches the repositories that are due, at most 4 at a time.
    private func runDueFetches(startedAt: Date, interval: TimeInterval) async {
        guard conditions.allowsBackgroundFetch else { return }
        let eligible = items.filter { $0.snapshot.refreshError == nil && $0.snapshot.busyAction == nil }
        let lastFetched = Dictionary(
            uniqueKeysWithValues: eligible.compactMap { item in item.snapshot.lastFetched.map { (item.id, $0) } }
        )
        let due = AutoFetchPlanner.due(
            eligible.map(\.id), lastFetched: lastFetched, startedAt: startedAt, now: now(), interval: interval
        )
        await withTaskGroup(of: Void.self) { group in
            for (index, id) in due.enumerated() {
                if index >= 4 {
                    await group.next()
                }
                group.addTask { try? await self.fetch(id) }
            }
        }
    }

    // MARK: - Helpers

    private func update(_ id: UUID, _ change: (inout RepoSnapshot) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index].snapshot)
    }

    private func save() {
        do {
            try persistence.save(items.map(\.repository))
            saveError = nil
        } catch {
            saveError = error.localizedDescription
        }
    }
}
