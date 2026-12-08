import Foundation
import HootGit

/// Runs Git commands on one repository, one at a time.
///
/// Swift actors are re-entrant at every `await`, so the actor alone wouldn't stop a refresh from
/// starting while a pull is still running. Commands are therefore chained: each waits for the one
/// before it. Repositories each have their own monitor, so different repositories still run in parallel.
public actor RepositoryMonitor {
    public nonisolated let path: URL
    private let runner: GitRunner
    private var repository: GitRepository?
    /// Completes when the last queued command has finished.
    private var tail: Task<Void, Never>?
    /// A refresh that's queued but hasn't started. Further refresh requests share it, so a burst
    /// of file events causes one `git status`, not one per event.
    private var queuedRefresh: Task<RepoStatus, Error>?
    /// How many refreshes actually ran `git status`. For tests.
    private(set) var refreshesStarted = 0
    private var cachedIncoming: (key: IncomingCacheKey, value: RepoIncoming)?
    /// How many times `incoming` ran `git log` instead of returning the cache. For tests.
    private(set) var incomingLogReads = 0

    private struct IncomingCacheKey: Equatable {
        let headCommit: String
        let upstreamCommit: String
        let limit: Int
    }

    public init(path: URL, runner: GitRunner) {
        self.path = path
        self.runner = runner
    }

    /// The `.git` directory, once the repository has been opened. Used to filter file events.
    public var gitDirectory: URL? {
        repository?.gitDirectory
    }

    /// Current status. Throws `GitError` (`.pathMissing` if the folder has gone).
    public func refresh() async throws(GitError) -> RepoStatus {
        if let queuedRefresh {
            return try await Self.value(of: queuedRefresh)
        }
        let task = enqueue(onStart: { await $0.refreshStarted() }, { try await $0.status() })
        queuedRefresh = task
        return try await Self.value(of: task)
    }

    /// Runs an action (fetch, pull, push, commit, discard) after any queued command.
    public func perform<T: Sendable>(
        _ body: @escaping @Sendable (GitRepository) async throws -> T
    ) async throws(GitError) -> T {
        try await Self.value(of: enqueue(onStart: nil, body))
    }

    /// Incoming commits (`HEAD..@{upstream}`), cached per `(HEAD, upstream)` commit pair so
    /// repeated opens and tab switches don't re-run `git log`.
    public func incoming(limit: Int = 20) async throws(GitError) -> RepoIncoming {
        try await Self.value(of: enqueue(onStart: nil) { repo in
            try await self.readIncoming(repo, limit: limit)
        })
    }

    private func readIncoming(_ repo: GitRepository, limit: Int) async throws -> RepoIncoming {
        let refs = await repo.incomingRefPair()
        guard let head = refs.head, let upstream = refs.upstream else {
            cachedIncoming = nil
            return RepoIncoming(commits: [])
        }
        let key = IncomingCacheKey(headCommit: head, upstreamCommit: upstream, limit: limit)
        if let cached = cachedIncoming, cached.key == key {
            return cached.value
        }
        let value = try await repo.incoming(limit: limit)
        incomingLogReads += 1
        cachedIncoming = (key, value)
        return value
    }

    // MARK: - Queue

    private func enqueue<T: Sendable>(
        onStart: (@Sendable (RepositoryMonitor) async -> Void)?,
        _ body: @escaping @Sendable (GitRepository) async throws -> T
    ) -> Task<T, Error> {
        let previous = tail
        let task = Task<T, Error> {
            await previous?.value
            await onStart?(self)
            let repository = try await self.openRepository()
            return try await body(repository)
        }
        tail = Task { _ = await task.result }
        return task
    }

    private func refreshStarted() {
        queuedRefresh = nil
        refreshesStarted += 1
    }

    /// Opens the repository on first use, and re-checks the folder every time so a deleted or moved
    /// repository reports `.pathMissing` rather than a confusing Git error.
    private func openRepository() async throws -> GitRepository {
        guard FileManager.default.fileExists(atPath: path.path) else {
            repository = nil
            throw GitError(kind: .pathMissing)
        }
        if let repository {
            return repository
        }
        let opened = try await GitRepository.open(at: path, runner: runner)
        repository = opened
        return opened
    }

    private static func value<T>(of task: Task<T, Error>) async throws(GitError) -> T {
        do {
            return try await task.value
        } catch let error as GitError {
            throw error
        } catch is CancellationError {
            throw GitError(kind: .cancelled)
        } catch {
            throw GitError(kind: .unknown, output: String(describing: error))
        }
    }
}
