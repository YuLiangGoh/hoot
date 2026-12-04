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

    static func title(_ error: GitError, action: RepoAction?, remote: String?) -> String {
        let fromRemote = remote.map { " from \($0)" } ?? ""
        let toRemote = remote.map { " to \($0)" } ?? ""
        switch action {
        case .fetch: return "Couldn’t fetch\(fromRemote)"
        case .pull: return "Couldn’t pull\(fromRemote)"
        case .push: return "Couldn’t push\(toRemote)"
        case .commit: return "Couldn’t commit"
        case .discard: return "Couldn’t discard changes"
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
            return "Git isn’t installed where Hoot looks for it. Install the Command Line Tools with "
                + "`xcode-select --install`, then try again."
        case .pathMissing:
            return "The folder was moved, renamed or deleted. Locate it, or remove it from Hoot."
        case .notARepository:
            return "This folder no longer contains a Git repository. Locate the right folder, or remove it from Hoot."
        case .authenticationFailed:
            return "The remote asked for a username and password or token. Sign in once in Terminal "
                + "or with your credential helper, then try again."
        case .sshKeyRejected:
            return "The server rejected your SSH key. Check that the key is loaded with `ssh-add -l`, then try again."
        case .hostKeyVerificationFailed:
            return "The server’s SSH host key isn’t trusted yet, or it has changed. Connect once in Terminal "
                + "to check and accept it, then try again."
        case .networkUnavailable:
            return "The remote couldn’t be reached. Check your internet connection or VPN, then try again."
        case .remoteRepositoryNotFound:
            return "The remote URL doesn’t point to a repository you can access. Check it with `git remote -v`."
        case .pushRejected:
            return "The remote has commits you don’t have yet. Pull first, then push again."
        case let .mergeConflict(paths):
            return "The pull stopped with conflicts\(inFiles(paths)). Resolve them in your editor, then commit."
        case let .localChangesWouldBeOverwritten(paths):
            return "Pulling would overwrite your uncommitted changes\(inFiles(paths)). Commit or discard them first."
        case .divergentBranches:
            return "Your branch and its remote both have new commits, and Git needs to know how to combine them. "
                + "Choose with `git config pull.rebase false` (merge) or `true` (rebase), then pull again."
        case let .operationInProgress(operation):
            let name = operation.map { "A \($0.displayName)" } ?? "Another Git operation"
            return "\(name) is in progress. Finish or abort it in your editor or Terminal first."
        case .noUpstream:
            return action == .pull
                ? "This branch doesn’t track a remote branch, so there’s nothing to pull from."
                : "This branch doesn’t track a remote branch yet."
        case .noRemote:
            return "This repository has no remote. Add one with `git remote add origin <url>`."
        case .nothingToCommit:
            return "There are no changes in the selected files."
        case .emptyMessage:
            return "Write a commit message first."
        case .indexLocked:
            return "Another Git process is using this repository. Wait for it to finish, then try again."
        case .permissionDenied:
            return "Git couldn’t read or write a file here. Check the folder’s permissions."
        case .hookFailed:
            return "A Git hook stopped the operation. Its output is under Technical details."
        case .timedOut:
            return "Git took too long to respond. Check your connection, then try again."
        case .cancelled:
            return "The operation was cancelled."
        case .unknown:
            return "Git reported an error. Its output is under Technical details."
        }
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
