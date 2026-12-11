import Foundation
import HootCore
import HootGit

/// SSH from the popover: a fetch or push the server refused over SSH offers Set Up SSH…, and a
/// repository on HTTPS offers Use SSH for Pushing and Pulling…. Both open the host's account in
/// Settings → Accounts, where the key, the host key and the switch are.
public extension PopoverModel {
    /// Whether a Git failure is one SSH setup fixes: no key accepted, or a host key not trusted yet.
    static func isSSHProblem(_ error: GitError) -> Bool {
        switch error.kind {
        case .sshKeyRejected, .hostKeyVerificationFailed: true
        default: false
        }
    }

    /// The row menu's Use SSH… shows for a repository whose remote is HTTPS.
    func canUseSSH(_ id: UUID) -> Bool {
        pullRequests != nil && store?.trackedRemotes[id]?.sshURL != nil
    }

    /// Opens the account for the repository's host in Settings → Accounts (Add Account… when there's none).
    func openSSHSetup(_ id: UUID) {
        guard let pullRequests, let store else { return }
        Task {
            if store.trackedRemotes[id] == nil {
                await store.loadTrackedRemote(id)
            }
            var hostname = store.trackedRemotes[id]?.hostname
            if hostname == nil {
                hostname = await store.remotePage(id)?.host?.lowercased()
            }
            pullRequests.accountRequest = hostname
            host?.openSettings(showing: .accounts)
        }
    }
}
