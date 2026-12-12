import Foundation

// Merging and conflicts (Phase 22): what a merge takes, how it went, and how a file conflicts.

/// A branch to merge into the current one: its name as shown, and the full ref Git is given, so a tag
/// or file with the same name can't be picked up instead.
public struct MergeSource: Sendable, Equatable, Hashable {
    /// `"feature/login"` or `"origin/feature/login"`.
    public let name: String
    /// `"refs/heads/feature/login"` or `"refs/remotes/origin/feature/login"`.
    public let ref: String
    public let isRemote: Bool

    public init(name: String, ref: String, isRemote: Bool) {
        self.name = name
        self.ref = ref
        self.isRemote = isRemote
    }

    public init(_ branch: Branch) {
        name = branch.name
        isRemote = branch.isRemote
        ref = branch.isRemote ? "refs/remotes/\(branch.name)" : "refs/heads/\(branch.name)"
    }
}

/// How a merge joins the histories: `git merge --ff`, `--no-ff` or `--ff-only`.
public enum MergeMode: String, Sendable, Equatable, CaseIterable {
    /// Moves the branch forward when it can, else makes a merge commit (Git's default).
    case fastForwardWhenPossible
    /// Always makes a merge commit.
    case mergeCommit
    /// Only moves the branch forward; refuses if both sides have new commits.
    case fastForwardOnly

    var flag: String {
        switch self {
        case .fastForwardWhenPossible: "--ff"
        case .mergeCommit: "--no-ff"
        case .fastForwardOnly: "--ff-only"
        }
    }

    /// The mode `merge.ff` asks for: `false` is a merge commit, `only` fast-forward only.
    public init(mergeFF value: String?) {
        switch value?.lowercased() {
        case "false", "no", "off", "0": self = .mergeCommit
        case "only": self = .fastForwardOnly
        default: self = .fastForwardWhenPossible
        }
    }
}

/// What merging `source` would bring in, read before asking (`git rev-list --left-right --count`).
public struct MergePreview: Sendable, Equatable {
    public let source: MergeSource
    /// The current branch, `nil` when `HEAD` is detached.
    public let currentBranch: String?
    /// The newest incoming commits, at most the limit asked for.
    public let incoming: [Commit]
    /// Commits `source` has that the current branch doesn't.
    public let incomingCount: Int
    /// Commits the current branch has that `source` doesn't.
    public let currentOnlyCount: Int
    /// From `merge.ff`.
    public let configuredMode: MergeMode
    /// What Git would write for the merge commit.
    public let defaultMessage: String

    public init(
        source: MergeSource,
        currentBranch: String?,
        incoming: [Commit],
        incomingCount: Int,
        currentOnlyCount: Int,
        configuredMode: MergeMode,
        defaultMessage: String
    ) {
        self.source = source
        self.currentBranch = currentBranch
        self.incoming = incoming
        self.incomingCount = incomingCount
        self.currentOnlyCount = currentOnlyCount
        self.configuredMode = configuredMode
        self.defaultMessage = defaultMessage
    }

    /// Nothing to merge: the current branch already has every commit.
    public var isUpToDate: Bool {
        incomingCount == 0
    }

    /// The current branch has nothing of its own, so it can simply move forward.
    public var canFastForward: Bool {
        incomingCount > 0 && currentOnlyCount == 0
    }

    /// The mode to start with: `merge.ff`, unless that can't work here.
    public var defaultMode: MergeMode {
        configuredMode == .fastForwardOnly && !canFastForward ? .fastForwardWhenPossible : configuredMode
    }

    /// Whether `mode` would make a merge commit, which is when the message is used.
    public func makesCommit(_ mode: MergeMode) -> Bool {
        switch mode {
        case .mergeCommit: true
        case .fastForwardWhenPossible: !canFastForward
        case .fastForwardOnly: false
        }
    }
}

/// What a merge did.
public struct MergeResult: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// The branch moved forward to `source`'s commit; no merge commit.
        case fastForwarded
        /// A merge commit was made.
        case merged
        /// Nothing to merge.
        case upToDate
    }

    /// What happened to uncommitted changes stashed for the merge ("Stash and Merge").
    public enum StashOutcome: Sendable, Equatable {
        /// Nothing was stashed.
        case none
        /// Stashed and put back.
        case restored
        /// Putting them back conflicted with the merge: the stash is kept and the files show the conflicts.
        case conflicted
    }

    public let kind: Kind
    /// `HEAD` after the merge.
    public let head: String
    public let shortHead: String
    public let stash: StashOutcome

    public init(kind: Kind, head: String, shortHead: String, stash: StashOutcome = .none) {
        self.kind = kind
        self.head = head
        self.shortHead = shortHead
        self.stash = stash
    }
}

/// Which side of a conflict to keep.
public enum ConflictSide: String, Sendable, Equatable {
    /// The current branch's version (`git checkout --ours`).
    case ours
    /// The merged branch's version (`git checkout --theirs`).
    case theirs
}

/// How a file conflicts, from porcelain v2's XY for unmerged entries.
public enum ConflictKind: Sendable, Equatable {
    /// Both sides changed it (`UU`).
    case bothChanged
    /// Both sides added it, differently (`AA`).
    case bothAdded
    /// The current branch deleted it; the merged branch changed it (`DU`).
    case deletedByUs
    /// The merged branch deleted it; the current branch changed it (`UD`).
    case deletedByThem
    /// Added on the current branch only, conflicting with a rename (`AU`).
    case addedByUs
    /// Added on the merged branch only, conflicting with a rename (`UA`).
    case addedByThem
    /// Both sides deleted it (`DD`), usually after both renamed it.
    case bothDeleted

    init?(statusCode: String) {
        switch statusCode {
        case "UU": self = .bothChanged
        case "AA": self = .bothAdded
        case "DU": self = .deletedByUs
        case "UD": self = .deletedByThem
        case "AU": self = .addedByUs
        case "UA": self = .addedByThem
        case "DD": self = .bothDeleted
        default: return nil
        }
    }

    /// Both sides have a version of the file, so they can be compared.
    public var hasBothSides: Bool {
        self == .bothChanged || self == .bothAdded
    }

    /// Whether keeping `side` means deleting the file.
    func keepingDeletes(_ side: ConflictSide) -> Bool {
        switch (self, side) {
        case (.bothDeleted, _), (.deletedByUs, .ours), (.deletedByThem, .theirs), (.addedByUs, .theirs),
             (.addedByThem, .ours):
            true
        default:
            false
        }
    }
}

/// The two versions a conflicted file's diff compares, named for the header.
public struct ConflictSides: Sendable, Equatable {
    /// The current branch, or "HEAD".
    public let ours: String
    /// The branch being merged, or its short hash.
    public let theirs: String

    public init(ours: String, theirs: String) {
        self.ours = ours
        self.theirs = theirs
    }
}

public extension FileChange {
    /// How the file conflicts; `nil` unless it's unmerged.
    var conflict: ConflictKind? {
        kind == .conflicted ? ConflictKind(statusCode: statusCode) : nil
    }
}
