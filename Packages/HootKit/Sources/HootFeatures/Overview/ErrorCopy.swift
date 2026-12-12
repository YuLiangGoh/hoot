import HootCore
import HootGit

/// User-facing wording for a failed Git operation (spec 10.3): what failed (`title`), then the
/// likely reason and what to do next (`message`). Raw output stays behind "Technical details".
///
/// Copy rules from the design README: sentence case, address the user as "you", Hoot never speaks
/// in the first person, name things the way Git does, and set commands in `backticks` (shown in mono).
public struct ErrorCopy: Equatable, Sendable {
    public var title: String
    public var message: String

    /// - Parameters:
    ///   - action: What was running. `nil` means reading the repository's status.
    ///   - remote: The remote involved, e.g. "origin", when known.
    public init(_ error: GitError, action: RepoAction?, remote: String? = nil) {
        title = Self.title(error, action: action, remote: remote)
        message = Self.message(error, action: action)
    }

    // One case per RepoAction.
    // swiftlint:disable:next cyclomatic_complexity
    static func title(_ error: GitError, action: RepoAction?, remote: String?) -> String {
        let fromRemote = remote.map { " from \($0)" } ?? ""
        let toRemote = remote.map { " to \($0)" } ?? ""
        switch action {
        case .fetch: return "Couldn’t fetch\(fromRemote)"
        case .pull: return "Couldn’t pull\(fromRemote)"
        case .push: return "Couldn’t push\(toRemote)"
        case .commit: return "Couldn’t commit"
        case .discard: return "Couldn’t discard changes"
        case .revert: return "Couldn’t revert the commit"
        case .switchBranch: return "Couldn’t switch branches"
        case .createBranch: return "Couldn’t create branch"
        case .stash: return "Couldn’t stash changes"
        case .popStash: return "Couldn’t pop stash"
        case .applyStash: return "Couldn’t apply stash"
        case .dropStash: return "Couldn’t drop stash"
        case .merge: return "Couldn’t merge"
        case .abortMerge: return "Couldn’t abort the merge"
        case .resolveConflict: return "Couldn’t resolve the conflict"
        case nil:
            if error.kind == .notARepository {
                return "Not a Git repository"
            }
            return "Couldn’t read this repository"
        }
    }

    // One case per Git error kind, each with its own sentence.
    // swiftlint:disable:next cyclomatic_complexity function_body_length
    static func message(_ error: GitError, action: RepoAction?) -> String {
        switch error.kind {
        case .gitNotFound:
            "Git isn’t installed where Hoot looks for it. Install the Command Line Tools with "
                + "`xcode-select --install`, then try again."
        case .pathMissing:
            "The folder was moved, renamed or deleted. Locate it, or remove it from Hoot."
        case .notARepository:
            "This folder no longer contains a Git repository. Locate the right folder, or remove it from Hoot."
        case .authenticationFailed:
            "The remote asked for a username and password or token. Sign in once in Terminal "
                + "or with your credential helper, then try again."
        case .sshKeyRejected:
            "The server rejected your SSH key. Check that the key is loaded with `ssh-add -l`, then try again."
        case .hostKeyVerificationFailed:
            "The server’s SSH host key isn’t trusted yet, or it has changed. Connect once in Terminal "
                + "to check and accept it, then try again."
        case .certificateUntrusted:
            "The server’s HTTPS certificate isn’t trusted. It may have expired, be self-signed, or be missing "
                + "intermediate certificates. Ask the server’s administrator to renew or fix it, then try again."
        case .networkUnavailable:
            "The remote couldn’t be reached. Check your internet connection or VPN, then try again."
        case .remoteRepositoryNotFound:
            "The remote URL doesn’t point to a repository you can access. Check it with `git remote -v`."
        case .pushRejected:
            "The remote has commits you don’t have yet. Pull first, then push again."
        case let .mergeConflict(paths):
            switch action {
            case .revert:
                "The revert stopped with conflicts\(inFiles(paths)). Resolve them in your editor, "
                    + "then commit every file to finish it."
            case .popStash:
                "Popping the stash stopped with conflicts\(inFiles(paths)). "
                    + "The stash was kept in place — resolve the conflicts in your editor."
            case .applyStash:
                "Applying the stash stopped with conflicts\(inFiles(paths)). "
                    + "Resolve them in your editor."
            case .merge:
                "The merge stopped with conflicts\(inFiles(paths)). Resolve them in Changes or your editor, "
                    + "then commit every file to finish it."
            default:
                "The pull stopped with conflicts\(inFiles(paths)). Resolve them in your editor, then commit."
            }
        case let .localChangesWouldBeOverwritten(paths):
            localChangesMessage(paths: paths, action: action)
        case .divergentBranches:
            "Your branch and its remote both have new commits, and Git needs to know how to combine them. "
                + "Choose with `git config pull.rebase false` (merge) or `true` (rebase), then pull again."
        case let .operationInProgress(operation):
            operationMessage(operation, action: action)
        case .noUpstream:
            action == .pull
                ? "This branch doesn’t track a remote branch, so there’s nothing to pull from."
                : "This branch doesn’t track a remote branch yet."
        case .upstreamMismatch:
            "This branch was renamed but still tracks its old remote branch. Push it under its new name "
                + "with `git push -u origin HEAD`, or rename it back."
        case .noRemote:
            "This repository has no remote. Add one with `git remote add origin <url>`."
        case .nothingToCommit:
            action == .revert
                ? "Its changes are already undone on this branch, so there’s nothing to revert."
                : "There are no changes in the selected files."
        case .emptyMessage:
            "Write a commit message first."
        case .indexLocked:
            "Another Git process is using this repository. Wait for it to finish, then try again."
        case .permissionDenied:
            "Git couldn’t read or write a file here. Check the folder’s permissions."
        case .hookFailed:
            "A Git hook stopped the operation. Its output is under Technical details."
        case .cannotRevertMerge:
            "Reverting a merge means choosing which side to keep, which Hoot leaves to Git. "
                + "Run `git revert -m 1 <commit>` in Terminal to keep the branch it was merged into."
        case .invalidBranchName:
            "That branch name isn’t valid in Git. Avoid spaces, `..`, `~`, `^`, `:` and leading dashes, then try again."
        case .branchAlreadyExists:
            "A branch with that name already exists. Choose a different name, or switch to it from the list."
        case .branchNotFound:
            "That branch no longer exists. Refresh the list and try again."
        case .nothingToStash:
            "There are no local changes to stash."
        case .stashNotFound:
            "That stash no longer exists. Refresh the list and try again."
        case .notFastForward:
            "Both branches have new commits, so this can’t be a fast-forward. Choose a merge commit instead."
        case .noMergeInProgress:
            "There’s no merge in progress any more. Refresh to see the current state."
        case .notConflicted:
            "That file isn’t conflicted any more. Refresh to see the current state."
        case .timedOut:
            "Git took too long to respond. Check your connection, then try again."
        case .cancelled:
            "The operation was cancelled."
        case .unknown:
            "Git reported an error. Its output is under Technical details."
        }
    }

    private static func operationMessage(_ operation: RepoOperation?, action: RepoAction?) -> String {
        switch (operation, action) {
        case (.merge?, .commit), (.cherryPick?, .commit), (.revert?, .commit):
            // Only possible if the files changed between choosing and committing.
            return "A \(operation?.displayName ?? "merge") is in progress, so the commit has to include every changed file. "
                + "Select all files, then commit."
        case (.rebase?, _):
            return "A rebase is in progress. Continue it with `git rebase --continue` or cancel it with "
                + "`git rebase --abort`, in Terminal or your editor."
        default:
            let name = operation.map { "A \($0.displayName)" } ?? "Another Git operation"
            return "\(name) is in progress. Finish or abort it in your editor or Terminal first."
        }
    }

    private static func localChangesMessage(paths: [String], action: RepoAction?) -> String {
        if action == .switchBranch {
            let target = switch paths.count {
            case 0: "Your local changes"
            case 1: "Your changes to `\(paths[0])`"
            default: "Your changes to \(paths.count) files"
            }
            return "\(target) would be overwritten by switching. Commit or stash them first."
        }
        if action == .merge {
            return "Merging would overwrite your uncommitted changes\(inFiles(paths)). "
                + "Commit them first, or stash them for the merge and put them back after."
        }
        let verb = switch action {
        case .revert: "Reverting"
        case .popStash: "Popping this stash"
        case .applyStash: "Applying this stash"
        case .merge: "Merging"
        default: "Pulling"
        }
        return "\(verb) would overwrite your uncommitted changes\(inFiles(paths)). "
            + "Commit or discard them first."
    }

    private static func inFiles(_ paths: [String]) -> String {
        switch paths.count {
        case 0: ""
        case 1: " in `\(paths[0])`"
        default: " in \(paths.count) files"
        }
    }
}

extension RepoOperation {
    var displayName: String {
        switch self {
        case .merge: "merge"
        case .rebase: "rebase"
        case .cherryPick: "cherry-pick"
        case .revert: "revert"
        case .bisect: "bisect"
        }
    }
}
