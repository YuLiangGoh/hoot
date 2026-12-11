import Foundation
import HootCore

/// One step of an account's Git over SSH checklist: host key, key, repositories.
struct SSHStep: Equatable {
    enum State: Equatable {
        /// Finished: one line, no buttons.
        case done
        /// The next thing to do, or a problem: its button and why.
        case attention
        /// Can't start until the step before is done.
        case waiting
        case checking
        /// Nothing to do here (no repositories use the host).
        case none
    }

    var state: State
    var title: String
    /// Why, and what next, under the title.
    var help: String?
}

/// Turns what's known about a host's SSH into the three steps. Pure, so the rules are tested
/// without views.
enum SSHSteps {
    /// 1. Can SSH talk to the host at all: reachable, and its host key trusted.
    static func hostKey(_ status: SSHStatus?, isChecking: Bool, hostname: String) -> SSHStep {
        switch status {
        case nil:
            SSHStep(state: isChecking ? .checking : .waiting, title: isChecking ? "Checking \(hostname)…" : "Not checked")
        case .authenticated?, .noKeyAccepted?:
            SSHStep(state: .done, title: "Host key trusted")
        case .hostKeyUnknown?:
            SSHStep(
                state: .attention,
                title: "Host key not trusted yet",
                help: "SSH hasn’t connected to \(hostname) before. Trust Host Key… shows its fingerprint first."
            )
        case .hostKeyChanged?:
            SSHStep(
                state: .attention,
                title: "Host key changed",
                help: "\(hostname)’s key differs from the one SSH saved. Unless its server was replaced, ask its admin "
                    + "before running `ssh-keygen -R \(hostname)`."
            )
        case .unreachable?:
            SSHStep(
                state: .attention,
                title: "Couldn’t reach \(hostname)",
                help: "Check your connection or VPN. Hoot checks port 22; a server on another port needs a `Port` line "
                    + "in ~/.ssh/config."
            )
        case let .failed(line)?:
            SSHStep(state: .attention, title: "SSH failed", help: line)
        }
    }

    /// 2. Does the host accept one of your keys.
    static func key(
        _ status: SSHStatus?,
        hasHootKey: Bool,
        needsConfig: Bool,
        siteName: String,
        hostname: String
    ) -> SSHStep {
        switch status {
        case let .authenticated(login)?:
            return SSHStep(state: .done, title: login.map { "Key accepted, signed in as \($0)" } ?? "Key accepted")
        case .noKeyAccepted?:
            let help = if !hasHootKey {
                "\(hostname) didn’t accept any of your SSH keys. Generate a key for it, or add one you have on \(siteName)."
            } else if needsConfig {
                "\(hostname) doesn’t accept Hoot’s key yet. Add it to your SSH config and to \(siteName), then check again."
            } else {
                "\(hostname) doesn’t accept Hoot’s key yet. Add it to \(siteName), then check again."
            }
            return SSHStep(state: .attention, title: "No key accepted", help: help)
        default:
            return SSHStep(state: .waiting, title: "Key", help: "Waiting for the host key.")
        }
    }

    /// 3. Do the repositories on the host push and pull over SSH.
    static func repositories(sshWorks: Bool, https: Int, total: Int) -> SSHStep {
        if total == 0 {
            return SSHStep(state: .none, title: "No repositories in Hoot use this host")
        }
        if https == 0 {
            return SSHStep(
                state: .done,
                title: total == 1 ? "The repository here uses SSH" : "All \(total) repositories here use SSH"
            )
        }
        let title = total == 1 ? "The repository here still uses HTTPS" : "\(https) of \(total) repositories still use HTTPS"
        guard sshWorks else {
            return SSHStep(state: .waiting, title: title, help: "Once SSH works, they can switch to it.")
        }
        return SSHStep(state: .attention, title: title)
    }

    /// The closed row's few words: "SSH works", "SSH needs attention", or nothing before a check.
    static func summary(_ status: SSHStatus?) -> String? {
        switch status {
        case nil: nil
        case .authenticated?: "SSH works"
        default: "SSH needs attention"
        }
    }
}
