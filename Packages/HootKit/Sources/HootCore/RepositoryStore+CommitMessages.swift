import Foundation
import HootGit

public extension RepositoryStore {
    /// What a commit message suggestion is written from (Phase 23), read through the monitor like a
    /// diff, so it never runs alongside a commit.
    func commitMessageInput(
        _ id: UUID,
        changes: [FileChange],
        byteBudget: Int
    ) async throws(GitError) -> CommitMessageInput {
        guard let monitor = monitors[id] else { throw GitError(kind: .pathMissing) }
        let branch = items.first { $0.id == id }?.snapshot.status?.branch.head
        return try await monitor.perform {
            try await $0.commitMessageInput(for: changes, branch: branch, byteBudget: byteBudget)
        }
    }
}
