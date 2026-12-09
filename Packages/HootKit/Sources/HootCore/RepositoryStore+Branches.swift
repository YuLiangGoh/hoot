import Foundation
import HootGit

// MARK: - Branches (Phase 14)

public extension RepositoryStore {
    /// Local branches first (most recent commit first), then remote branches without a local branch.
    func branches(_ id: UUID) async throws(GitError) -> [Branch] {
        guard let monitor = monitors[id] else { throw GitError(kind: .pathMissing) }
        return try await monitor.perform { try await $0.branches() }
    }

    /// Switches to `branch` (tracking the remote when remote-only), showing the repository as busy.
    func switchBranch(_ id: UUID, to branch: Branch) async throws(GitError) {
        try await perform(.switchBranch, on: id) { try await $0.switchBranch(branch) }
    }

    /// Creates and checks out a new branch named `name`, showing the repository as busy.
    func createBranch(_ id: UUID, named name: String) async throws(GitError) {
        try await perform(.createBranch, on: id) { try await $0.createBranch(name) }
    }
}
