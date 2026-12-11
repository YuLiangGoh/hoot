import Foundation
import HootGit

// MARK: - Commit detail (Phase 12) & Incoming commits (Phase 13)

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

    /// The repository's page on the host its remote names, known or not.
    func remotePage(_ id: UUID) async -> URL? {
        guard let monitor = monitors[id] else { return nil }
        return try? await monitor.perform { await $0.remotePage() }
    }

    /// Makes a new commit undoing `hash`, showing the repository as busy meanwhile. Returns the new commit.
    @discardableResult
    func revert(_ id: UUID, hash: String) async throws(GitError) -> String {
        try await perform(.revert, on: id) { try await $0.revert(hash) }
    }

    /// Commits on `@{upstream}` that aren't in `HEAD` yet, cached per upstream commit.
    func incoming(_ id: UUID, limit: Int = 20) async throws(GitError) -> RepoIncoming {
        guard let monitor = monitors[id] else { throw GitError(kind: .pathMissing) }
        return try await monitor.incoming(limit: limit)
    }

    /// How `git pull` reconciles diverged branches (`pull.rebase`).
    func pullBehavior(_ id: UUID) async -> PullBehavior {
        guard let monitor = monitors[id] else { return .unset }
        return await (try? monitor.perform { await $0.pullBehavior() }) ?? .unset
    }
}
