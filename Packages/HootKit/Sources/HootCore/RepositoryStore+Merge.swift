import Foundation
import HootGit

// MARK: - Merging (Phase 22)

public extension RepositoryStore {
    /// What merging `source` into the current branch would bring in.
    func mergePreview(_ id: UUID, source: MergeSource, limit: Int = 20) async throws(GitError) -> MergePreview {
        guard let monitor = monitors[id] else { throw GitError(kind: .pathMissing) }
        return try await monitor.perform { try await $0.mergePreview(source, limit: limit) }
    }

    /// Merges `source` into the current branch, showing the repository as busy. Never pushes.
    @discardableResult
    func merge(
        _ id: UUID,
        source: MergeSource,
        mode: MergeMode,
        message: String,
        stashingChanges: Bool = false
    ) async throws(GitError) -> MergeResult {
        try await perform(.merge, on: id) {
            try await $0.merge(source, mode: mode, message: message, stashingChanges: stashingChanges)
        }
    }

    /// `git merge --abort`.
    func abortMerge(_ id: UUID) async throws(GitError) {
        try await perform(.abortMerge, on: id) { try await $0.abortMerge() }
    }

    /// Keep Ours / Keep Theirs on a conflicted file.
    func resolveConflict(_ id: UUID, _ change: FileChange, keeping side: ConflictSide) async throws(GitError) {
        try await perform(.resolveConflict, on: id) { try await $0.resolveConflict(change, keeping: side) }
    }

    /// Mark Resolved: the file as it is on disk.
    func markResolved(_ id: UUID, _ change: FileChange) async throws(GitError) {
        try await perform(.resolveConflict, on: id) { try await $0.markResolved(change) }
    }
}
