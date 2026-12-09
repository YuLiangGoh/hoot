import Foundation
import HootGit

// MARK: - Stashes (Phase 15)

public extension RepositoryStore {
    /// All stash entries in the repository, newest (`stash@{0}`) first.
    func stashes(_ id: UUID) async throws(GitError) -> [Stash] {
        guard let monitor = monitors[id] else { throw GitError(kind: .pathMissing) }
        return try await monitor.perform { try await $0.stashes() }
    }

    /// Stashes tracked and untracked changes, showing the repository as busy.
    func stash(_ id: UUID, message: String? = nil) async throws(GitError) {
        try await perform(.stash, on: id) { try await $0.stash(message: message) }
    }

    /// Applies and removes `ref` from the stash stack. If conflicts occur, Git keeps the stash in place.
    func popStash(_ id: UUID, ref: String) async throws(GitError) {
        try await perform(.popStash, on: id) { try await $0.popStash(ref) }
    }

    /// Applies `ref` to the working tree while keeping it in the stash stack.
    func applyStash(_ id: UUID, ref: String) async throws(GitError) {
        try await perform(.applyStash, on: id) { try await $0.applyStash(ref) }
    }

    /// Permanently removes `ref` from the stash stack.
    func dropStash(_ id: UUID, ref: String) async throws(GitError) {
        try await perform(.dropStash, on: id) { try await $0.dropStash(ref) }
    }

    /// Reads the unified diff of `ref` for the side panel.
    func stashDiff(_ id: UUID, ref: String) async throws(GitError) -> StashDiff {
        guard let monitor = monitors[id] else { throw GitError(kind: .pathMissing) }
        return try await monitor.perform { try await $0.stashDiff(ref) }
    }
}
