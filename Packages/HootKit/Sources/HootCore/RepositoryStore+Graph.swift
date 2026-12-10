import Foundation
import HootGit

// MARK: - Full graph window (Phase 19)

public extension RepositoryStore {
    /// Every local branch, remote branch and tag (peeled) plus `HEAD`, for the graph window.
    func graphRefs(_ id: UUID) async throws(GitError) -> GraphRefs {
        guard let monitor = monitors[id] else { throw GitError(kind: .pathMissing) }
        return try await monitor.perform { try await $0.refs() }
    }

    /// Opens a streamed topological `git log` for the graph window. The stream runs independently of
    /// the monitor once launched so scrolling doesn't block status polling.
    func graphLog(_ id: UUID, refs: [String]? = nil) async throws(GitError) -> GraphLogStream {
        guard let monitor = monitors[id] else { throw GitError(kind: .pathMissing) }
        return try await monitor.perform { try $0.graphLog(refs: refs) }
    }

    /// Searches commits by message, author or hash prefix across `refs` (or all refs when `nil`).
    func searchCommits(
        _ id: UUID,
        query: String,
        refs: [String]? = nil,
        limit: Int = 200
    ) async throws(GitError) -> [Commit] {
        guard let monitor = monitors[id] else { throw GitError(kind: .pathMissing) }
        return try await monitor.perform { try await $0.searchCommits(query, refs: refs, limit: limit) }
    }
}
