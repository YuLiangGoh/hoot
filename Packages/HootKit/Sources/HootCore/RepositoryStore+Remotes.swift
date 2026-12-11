import Foundation
import HootGit

public extension RepositoryStore {
    /// Reads every repository's push and pull remote (one `git config` each).
    func loadTrackedRemotes() async {
        for id in monitors.keys {
            await loadTrackedRemote(id)
        }
    }

    func loadTrackedRemote(_ id: UUID) async {
        guard let monitor = monitors[id] else { return }
        let remote = try? await monitor.perform { await $0.trackedRemote() }
        trackedRemotes[id] = remote ?? nil
    }

    /// Repositories whose push and pull remote is on `hostname`, over SSH or HTTPS.
    func repositories(on hostname: String) -> [RepoItem] {
        items.filter { trackedRemotes[$0.id]?.hostname == hostname.lowercased() }
    }

    /// Repositories whose remote is HTTPS on `hostname` and could use SSH instead.
    func httpsRepositories(on hostname: String) -> [RepoItem] {
        items.filter { item in
            guard let remote = trackedRemotes[item.id] else { return false }
            return remote.sshURL != nil && remote.hostname == hostname.lowercased()
        }
    }

    /// Points the repository's remote at its SSH URL, checked with `git ls-remote` first; on failure
    /// the HTTPS URL is put back and the error thrown.
    func switchRemoteToSSH(_ id: UUID) async throws(GitError) {
        guard let remote = trackedRemotes[id], let ssh = remote.sshURL else { throw GitError(kind: .noRemote) }
        do {
            try await perform(.fetch, on: id) { try await $0.switchRemote(remote, to: ssh) }
        } catch {
            await loadTrackedRemote(id)
            throw error
        }
        await loadTrackedRemote(id)
    }
}
