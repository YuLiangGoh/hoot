import Foundation

/// A failed Git operation, classified into the cases the UI explains (spec section 10.3).
///
/// The classification is what failed and why. User-facing wording lives in the UI layer (Phase 5),
/// following the design system's copy rules. The raw output is kept for "Technical details".
public struct GitError: Error, Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// No usable `git` executable.
        case gitNotFound
        /// The repository folder no longer exists.
        case pathMissing
        /// The folder exists but isn't a Git repository.
        case notARepository
        /// HTTPS credentials missing or rejected.
        case authenticationFailed
        /// SSH key missing, not loaded in the agent, or rejected by the server.
        case sshKeyRejected
        /// The server's SSH host key isn't trusted yet (not in known_hosts) or has changed.
        case hostKeyVerificationFailed
        /// The HTTPS server's TLS certificate isn't trusted: expired, self-signed, wrong host name,
        /// or served without its intermediate certificates.
        case certificateUntrusted
        /// DNS, connection, or timeout problems reaching the remote.
        case networkUnavailable
        /// The remote URL doesn't point at a repository you can see.
        case remoteRepositoryNotFound
        /// Push rejected because the remote has commits you don't have. Pull first.
        case pushRejected
        /// Pull stopped with conflicts in these paths.
        case mergeConflict(paths: [String])
        /// Pull refused because it would overwrite uncommitted changes in these paths.
        case localChangesWouldBeOverwritten(paths: [String])
        /// Local and remote both have new commits and the user hasn't configured how `git pull` reconciles them.
        case divergentBranches
        /// A merge, rebase, cherry-pick or revert is unfinished.
        case operationInProgress(RepoOperation?)
        /// The branch has no upstream to push to or pull from.
        case noUpstream
        /// The branch was renamed and still tracks a branch with its old name, so `git push` refuses.
        case upstreamMismatch
        /// The repository has no remote configured.
        case noRemote
        /// There was nothing selected or nothing changed to commit.
        case nothingToCommit
        /// The commit message is empty.
        case emptyMessage
        /// Another Git process holds `index.lock`.
        case indexLocked
        /// A file or folder couldn't be read or written.
        case permissionDenied
        /// A hook (e.g. pre-commit) rejected the operation.
        case hookFailed
        /// A merge commit can't be reverted without choosing which parent to keep (`git revert -m`).
        case cannotRevertMerge
        /// Branch name failed `git check-ref-format --branch`.
        case invalidBranchName
        /// `git switch -c` when a branch with that name already exists.
        case branchAlreadyExists
        /// The target branch ref no longer exists.
        case branchNotFound
        /// `git stash push` when the working tree has no local changes to save.
        case nothingToStash
        /// The target stash ref no longer exists.
        case stashNotFound
        /// `git merge --ff-only` when both branches have new commits (Phase 22).
        case notFastForward
        /// Abort Merge… when no merge is in progress.
        case noMergeInProgress
        /// Keep Ours, Keep Theirs or Mark Resolved on a file that isn't conflicted (any more).
        case notConflicted
        case timedOut
        case cancelled
        case unknown
    }

    public let kind: Kind
    /// The git arguments that failed, e.g. ["push"].
    public let command: [String]
    public let exitCode: Int32?
    /// Raw stderr (and stdout where git reports there), for "Technical details".
    public let output: String

    public init(kind: Kind, command: [String] = [], exitCode: Int32? = nil, output: String = "") {
        self.kind = kind
        self.command = command
        self.exitCode = exitCode
        self.output = output
    }

    /// The text shown under "Technical details".
    public var technicalDetails: String {
        var lines = ["$ git \(command.joined(separator: " "))"]
        if let exitCode {
            lines.append("exit code \(exitCode)")
        }
        if !output.isEmpty {
            lines.append(output.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return lines.joined(separator: "\n")
    }
}

/// Maps git's output to a `GitError.Kind`. Git runs with `LC_ALL=C`, so messages are in English.
public enum GitErrorClassifier {
    /// Checked in order; the first rule with a matching phrase wins.
    /// Order matters: e.g. an HTTPS auth failure also says "unable to access".
    static let rules: [(kind: GitError.Kind, phrases: [String])] = [
        (.indexLocked, ["index.lock"]),
        (.hostKeyVerificationFailed, ["Host key verification failed", "REMOTE HOST IDENTIFICATION HAS CHANGED"]),
        (.sshKeyRejected, ["Permission denied (publickey", "Permission denied (keyboard-interactive", "sign_and_send_pubkey"]),
        (.authenticationFailed, [
            "terminal prompts disabled", "could not read Username", "could not read Password",
            "Authentication failed", "Invalid username or password", "HTTP Basic: Access denied",
            "The requested URL returned error: 401", "The requested URL returned error: 403",
        ]),
        // Before the network rule: these also say "unable to access".
        (.certificateUntrusted, [
            "SSL certificate problem", "server certificate verification failed", "SSL: certificate subject name",
            "SSL: no alternative certificate subject name", "certificate has expired",
        ]),
        (.remoteRepositoryNotFound, [
            "Repository not found", "does not appear to be a git repository",
            "The requested URL returned error: 404", "' not found",
        ]),
        (.networkUnavailable, [
            "Could not resolve host", "Could not resolve hostname", "Network is unreachable", "Connection timed out",
            "Operation timed out", "Failed to connect to", "Connection refused", "Connection reset",
            "Could not read from remote repository", "unable to access",
            // The connection dropped part-way through (Wi-Fi lost, VPN down, laptop slept).
            "the remote end hung up unexpectedly", "unexpected disconnect", "RPC failed", "early EOF",
            "Broken pipe",
        ]),
        (.divergentBranches, ["Need to specify how to reconcile divergent branches", "Not possible to fast-forward"]),
        (.pushRejected, ["[rejected]", "Updates were rejected", "non-fast-forward", "fetch first"]),
        (.localChangesWouldBeOverwritten(paths: []), [
            "would be overwritten by merge", "would be overwritten by checkout", "local changes to the following files",
            "local changes would be overwritten",
        ]),
        (.mergeConflict(paths: []), ["CONFLICT (", "Automatic merge failed", "could not apply", "Resolve all conflicts"]),
        (.operationInProgress(.merge), [
            "You have not concluded your merge", "cannot do a partial commit during a merge",
            "cannot switch branches while merging", "you need to resolve your current index first",
        ]),
        (.operationInProgress(.rebase), ["rebase in progress", "It seems that there is already a rebase"]),
        (.operationInProgress(.cherryPick), ["cherry-pick is already in progress"]),
        (.invalidBranchName, ["is not a valid branch name"]),
        (.branchAlreadyExists, ["a branch named"]),
        (.stashNotFound, ["is not a valid reference", "No stash entries found"]),
        (.nothingToStash, ["No local changes to save"]),
        (.branchNotFound, ["invalid reference:"]),
        (.upstreamMismatch, ["upstream branch of your current branch does not match"]),
        (.noUpstream, ["has no upstream branch", "There is no tracking information", "no upstream configured"]),
        (.noRemote, ["No configured push destination", "No remote repository specified"]),
        (.nothingToCommit, ["nothing to commit", "no changes added to commit", "nothing added to commit"]),
        (.emptyMessage, ["Aborting commit due to empty commit message"]),
        (.hookFailed, ["hook declined", "pre-commit hook", "commit-msg hook", "pre-push hook"]),
        (.notARepository, ["not a git repository"]),
        (.permissionDenied, ["Permission denied", "Operation not permitted", "unable to create", "insufficient permission"]),
    ]

    public static func classify(output: String) -> GitError.Kind {
        let match = rules.first { rule in
            rule.phrases.contains { output.range(of: $0, options: .caseInsensitive) != nil }
        }
        guard let kind = match?.kind else { return .unknown }
        if case .localChangesWouldBeOverwritten = kind {
            return .localChangesWouldBeOverwritten(paths: indentedPaths(in: output))
        }
        return kind
    }

    /// Git lists affected files on lines indented with a tab, e.g. after
    /// "Your local changes to the following files would be overwritten by merge:".
    static func indentedPaths(in text: String) -> [String] {
        text.split(separator: "\n")
            .filter { $0.hasPrefix("\t") }
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
