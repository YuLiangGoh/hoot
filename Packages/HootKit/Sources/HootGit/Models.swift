import Foundation

/// The kind of change shown for a file. Maps to the M / A / D / ? markers in the design,
/// plus renames and unresolved conflicts.
public enum ChangeKind: String, Sendable, Equatable, CaseIterable {
    case modified = "M"
    case added = "A"
    case deleted = "D"
    case renamed = "R"
    case untracked = "?"
    case conflicted = "U"
}

/// One changed file, combining what's staged and what's in the working tree,
/// compared with `HEAD`. Hoot has no staging step, so the split doesn't matter to the UI.
public struct FileChange: Sendable, Equatable, Identifiable {
    /// Path relative to the repository root.
    public let path: String
    /// The old path, for renames.
    public let originalPath: String?
    public let kind: ChangeKind
    /// Raw two-letter porcelain status (index, worktree), e.g. "M.", ".M", "A.", "??".
    public let statusCode: String
    public var additions: Int?
    public var deletions: Int?
    public var isBinary: Bool
    /// Set when the path is a submodule. Hoot shows submodules but doesn't manage them.
    public var submodule: SubmoduleChange?

    public var id: String {
        path
    }

    /// Every path the change touches. Selecting a rename for commit must include both.
    public var allPaths: [String] {
        [originalPath, path].compactMap(\.self)
    }

    public init(
        path: String,
        originalPath: String? = nil,
        kind: ChangeKind,
        statusCode: String,
        additions: Int? = nil,
        deletions: Int? = nil,
        isBinary: Bool = false,
        submodule: SubmoduleChange? = nil
    ) {
        self.path = path
        self.originalPath = originalPath
        self.kind = kind
        self.statusCode = statusCode
        self.additions = additions
        self.deletions = deletions
        self.isBinary = isBinary
        self.submodule = submodule
    }
}

/// What changed in a submodule, from porcelain v2's `S<c><m><u>` field.
public struct SubmoduleChange: Sendable, Equatable {
    /// It points at a different commit: committing records the new commit.
    public var commitChanged: Bool
    /// Modified or untracked files inside it, which are committed in the submodule itself.
    public var hasLocalChanges: Bool

    public init(commitChanged: Bool, hasLocalChanges: Bool) {
        self.commitChanged = commitChanged
        self.hasLocalChanges = hasLocalChanges
    }

    /// `nil` for "N..." (not a submodule).
    init?(field: Substring) {
        let flags = Array(field)
        guard flags.count == 4, flags[0] == "S" else { return nil }
        commitChanged = flags[1] == "C"
        hasLocalChanges = flags[2] == "M" || flags[3] == "U"
    }
}

/// Branch and tracking information from `git status --branch`.
public struct BranchStatus: Sendable, Equatable {
    /// Branch name, or `nil` when HEAD is detached.
    public var head: String?
    /// Current commit, or `nil` before the first commit.
    public var commit: String?
    /// Upstream, e.g. "origin/main", or `nil` when not tracking anything.
    public var upstream: String?
    public var ahead: Int
    public var behind: Int

    public var isDetached: Bool {
        head == nil && commit != nil
    }

    public var isInitial: Bool {
        commit == nil
    }

    public var hasUpstream: Bool {
        upstream != nil
    }

    public init(head: String? = nil, commit: String? = nil, upstream: String? = nil, ahead: Int = 0, behind: Int = 0) {
        self.head = head
        self.commit = commit
        self.upstream = upstream
        self.ahead = ahead
        self.behind = behind
    }
}

/// A multi-step Git operation left unfinished in the repository.
public enum RepoOperation: String, Sendable, Equatable {
    case merge
    case rebase
    case cherryPick = "cherry-pick"
    case revert
    case bisect
}

/// Everything the UI needs about a repository's local state.
public struct RepoStatus: Sendable, Equatable {
    public var branch: BranchStatus
    public var changes: [FileChange]
    public var operationInProgress: RepoOperation?
    /// When the repository last had activity: the newer of its last Git action (commit, checkout,
    /// pull, reset…) and its most recently edited changed file. Sorts the list (R1). `nil` if unknown.
    public var lastActivity: Date?

    public var hasChanges: Bool {
        !changes.isEmpty
    }

    public var hasConflicts: Bool {
        changes.contains { $0.kind == .conflicted }
    }

    public init(
        branch: BranchStatus,
        changes: [FileChange],
        operationInProgress: RepoOperation? = nil,
        lastActivity: Date? = nil
    ) {
        self.branch = branch
        self.changes = changes
        self.operationInProgress = operationInProgress
        self.lastActivity = lastActivity
    }
}

/// One commit in the History tab.
public struct Commit: Sendable, Equatable, Identifiable {
    public let hash: String
    public let shortHash: String
    public let subject: String
    public let authorName: String
    public let authorEmail: String
    public let date: Date
    /// `false` for local commits that no remote has yet (highlighted in the UI).
    public var isPushed: Bool
    /// Full hashes of the parents, first parent first. Empty for a root commit, two or more for a merge.
    public let parents: [String]

    public var id: String {
        hash
    }

    public var isMerge: Bool {
        parents.count > 1
    }

    public init(
        hash: String,
        shortHash: String,
        subject: String,
        authorName: String,
        authorEmail: String,
        date: Date,
        isPushed: Bool = true,
        parents: [String] = []
    ) {
        self.hash = hash
        self.parents = parents
        self.shortHash = shortHash
        self.subject = subject
        self.authorName = authorName
        self.authorEmail = authorEmail
        self.date = date
        self.isPushed = isPushed
    }
}

/// The History tab's data: recent commits plus where the upstream points.
public struct RepoHistory: Sendable, Equatable {
    public var commits: [Commit]
    /// Upstream name and the commit it points at, for the `origin/main` marker.
    public var upstream: String?
    public var upstreamCommit: String?

    public init(commits: [Commit], upstream: String? = nil, upstreamCommit: String? = nil) {
        self.commits = commits
        self.upstream = upstream
        self.upstreamCommit = upstreamCommit
    }
}

/// How `git pull` reconciles diverged branches, from `pull.rebase`.
public enum PullBehavior: Sendable, Equatable {
    /// `pull.rebase` is `false` (merge).
    case merge
    /// `pull.rebase` is `true`, `merges`, or `interactive` (rebase).
    case rebase
    /// `pull.rebase` isn't set (Git refuses to pull when diverged until you choose).
    case unset
}

/// Commits on the upstream branch that aren't in `HEAD` yet (`HEAD..@{upstream}`).
public struct RepoIncoming: Sendable, Equatable {
    public var commits: [Commit]
    /// Total incoming commits (may exceed `commits.count` when capped by `limit`).
    public var totalCount: Int
    public var upstream: String?
    public var upstreamCommit: String?

    public init(
        commits: [Commit],
        totalCount: Int? = nil,
        upstream: String? = nil,
        upstreamCommit: String? = nil
    ) {
        self.commits = commits
        self.totalCount = totalCount ?? commits.count
        self.upstream = upstream
        self.upstreamCommit = upstreamCommit
    }
}

/// A local or remote-tracking branch from `git for-each-ref` (Phase 14).
public struct Branch: Sendable, Equatable, Hashable, Identifiable {
    public enum Kind: Sendable, Equatable, Hashable {
        case local
        case remote(remote: String, shortName: String)
    }

    /// `"main"` for a local branch, or `"origin/feat/x"` for a remote-tracking branch.
    public let name: String
    public let kind: Kind
    public let isCurrent: Bool
    /// Tracking upstream for local branches, e.g. `"origin/main"`, or `nil`.
    public let upstream: String?
    public let lastCommitDate: Date?

    public var id: String {
        switch kind {
        case .local: "local:\(name)"
        case .remote: "remote:\(name)"
        }
    }

    public var isRemote: Bool {
        if case .remote = kind {
            return true
        }
        return false
    }

    /// The local branch name checked out when switching (`name` for local, `shortName` for remote).
    public var localName: String {
        switch kind {
        case .local: name
        case let .remote(_, shortName): shortName
        }
    }

    public init(
        name: String,
        kind: Kind = .local,
        isCurrent: Bool = false,
        upstream: String? = nil,
        lastCommitDate: Date? = nil
    ) {
        self.name = name
        self.kind = kind
        self.isCurrent = isCurrent
        self.upstream = upstream
        self.lastCommitDate = lastCommitDate
    }
}

/// One entry in `git stash list` (Phase 15).
public struct Stash: Sendable, Equatable, Hashable, Identifiable {
    /// Zero-based position in the stash stack (`stash@{index}`).
    public let index: Int
    /// The Git reflog selector, e.g. `"stash@{0}"`.
    public let ref: String
    /// Commit hash of the stash entry.
    public let hash: String
    /// The stash message, without Git's `"WIP on <branch>: "` / `"On <branch>: "` prefix.
    public let message: String
    /// The branch the stash was created on, if known.
    public let branch: String?
    /// When the stash was created.
    public let date: Date

    public var id: String {
        hash
    }

    public init(
        index: Int,
        ref: String,
        hash: String,
        message: String,
        branch: String? = nil,
        date: Date
    ) {
        self.index = index
        self.ref = ref
        self.hash = hash
        self.message = message
        self.branch = branch
        self.date = date
    }
}
