import Foundation
import HootGit

/// An action the user (or auto-fetch) runs on a repository. Shown as the row's busy state.
public enum RepoAction: String, Sendable, Equatable {
    case fetch, pull, push, commit, discard, revert, switchBranch, createBranch
    case stash, popStash, applyStash, dropStash
    case merge, abortMerge, resolveConflict
}

/// The live state of one repository, as the UI shows it.
public struct RepoSnapshot: Sendable, Equatable {
    /// The last successful `git status`. Kept through transient errors so the row doesn't flicker;
    /// cleared when the folder disappears.
    public var status: RepoStatus?
    /// Why the last refresh failed (missing folder, not a repository, index locked…).
    public var refreshError: GitError?
    /// Why the last fetch failed (auth, network…). Cleared by the next successful fetch.
    public var fetchError: GitError?
    public var busyAction: RepoAction?
    public var isRefreshing = false
    public var lastRefreshed: Date?
    public var lastFetched: Date?

    public init(status: RepoStatus? = nil, refreshError: GitError? = nil, fetchError: GitError? = nil) {
        self.status = status
        self.refreshError = refreshError
        self.fetchError = fetchError
    }

    /// The last fetch couldn't reach the remote: offline, or a remote only reachable over a VPN.
    /// The local state is still right, so it isn't an error: the row keeps its place in the list,
    /// filters still apply, and the menu bar owl stays calm. The row shows a note instead.
    public var remoteUnreachable: Bool {
        refreshError == nil && fetchError?.kind == .networkUnavailable
    }

    /// The problem to show on the row, if any.
    public var error: GitError? {
        refreshError ?? (remoteUnreachable ? nil : fetchError)
    }

    /// Not refreshed yet: the row shows "Checking…" (R10).
    public var isChecking: Bool {
        status == nil && refreshError == nil
    }

    public var changedFileCount: Int {
        status?.changes.count ?? 0
    }

    public var ahead: Int {
        status?.branch.ahead ?? 0
    }

    public var behind: Int {
        status?.branch.behind ?? 0
    }

    /// Sort tier (R1): errors and missing folders first, then uncommitted changes,
    /// then push/pull, then clean and synced.
    public var tier: RepoTier {
        if error != nil {
            return .attention
        }
        guard let status else { return .clean }
        if status.hasChanges || status.operationInProgress != nil {
            return .changes
        }
        if status.branch.ahead > 0 || status.branch.behind > 0 {
            return .sync
        }
        return .clean
    }
}

public enum RepoTier: Int, Sendable, Comparable {
    case attention, changes, sync, clean

    public static func < (lhs: RepoTier, rhs: RepoTier) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Filter chips (spec 5.3). Every chip except All shows a count (R4).
public enum RepoFilter: String, Sendable, CaseIterable {
    case all, changed, needsPush, needsPull

    /// Repositories with an error appear under All only (R5): the other filters can't be computed for them.
    public func matches(_ snapshot: RepoSnapshot) -> Bool {
        if self == .all {
            return true
        }
        guard snapshot.error == nil, let status = snapshot.status else { return false }
        switch self {
        case .all: return true
        case .changed: return status.hasChanges
        case .needsPush: return status.branch.ahead > 0
        case .needsPull: return status.branch.behind > 0
        }
    }
}

/// The menu bar owl's state (R8). Priority: error › changes › push › pull › clean.
public enum MenuBarState: Int, Sendable, Comparable {
    case error, changes, push, pull, clean

    public static func < (lhs: MenuBarState, rhs: MenuBarState) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public struct MenuBarSummary: Sendable, Equatable {
    public var state: MenuBarState
    /// Changed files across all repositories, for the "icon + count" mode.
    public var changedFileCount: Int

    public init(state: MenuBarState, changedFileCount: Int) {
        self.state = state
        self.changedFileCount = changedFileCount
    }
}

/// A repository with its live state: one row in the list.
public struct RepoItem: Sendable, Equatable, Identifiable {
    public var repository: Repository
    public var snapshot: RepoSnapshot

    public var id: UUID {
        repository.id
    }

    public init(repository: Repository, snapshot: RepoSnapshot = RepoSnapshot()) {
        self.repository = repository
        self.snapshot = snapshot
    }
}

/// Sorting, filtering, search and the aggregate state. Pure functions, so the rules are testable without Git.
public enum RepoList {
    /// R1: by tier, pinned first within a tier, then most recent activity first, then by name
    /// (Finder order), then path for identical names. Repositories with no known activity sort last
    /// in their tier.
    ///
    /// `heldActivity` replaces the live activity time of the repositories it lists, so rows don't
    /// swap places while the popover is open (see `RepositoryStore.holdSortOrder()`).
    public static func sorted(_ items: [RepoItem], heldActivity: [UUID: Date] = [:]) -> [RepoItem] {
        func activity(_ item: RepoItem) -> Date? {
            heldActivity[item.id] ?? item.snapshot.status?.lastActivity
        }
        return items.sorted { lhs, rhs in
            let (left, right) = (lhs.snapshot.tier, rhs.snapshot.tier)
            if left != right {
                return left < right
            }
            if lhs.repository.isPinned != rhs.repository.isPinned {
                return lhs.repository.isPinned
            }
            switch (activity(lhs), activity(rhs)) {
            case let (left?, right?) where left != right:
                return left > right
            case (.some, nil):
                return true
            case (nil, .some):
                return false
            default:
                break
            }
            let byName = lhs.repository.displayName.localizedStandardCompare(rhs.repository.displayName)
            if byName != .orderedSame {
                return byName == .orderedAscending
            }
            return lhs.repository.path.path < rhs.repository.path.path
        }
    }

    /// R3: matches the repository name or branch name, ignoring case and accents.
    public static func matches(_ item: RepoItem, search: String) -> Bool {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        let fields = [item.repository.displayName, item.snapshot.status?.branch.head].compactMap(\.self)
        return fields.contains { $0.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    /// The rows to show: matching the search and the filter, sorted.
    public static func visible(
        _ items: [RepoItem],
        filter: RepoFilter,
        search: String,
        heldActivity: [UUID: Date] = [:]
    ) -> [RepoItem] {
        sorted(items.filter { matches($0, search: search) && filter.matches($0.snapshot) }, heldActivity: heldActivity)
    }

    /// Chip counts (R4), over the repositories matching the search, so a count is what the chip would show.
    public static func counts(_ items: [RepoItem], search: String) -> [RepoFilter: Int] {
        let searched = items.filter { matches($0, search: search) }
        var counts: [RepoFilter: Int] = [:]
        for filter in RepoFilter.allCases {
            counts[filter] = searched.count { filter.matches($0.snapshot) }
        }
        return counts
    }

    /// R8: the most urgent state across all repositories, plus the total changed-file count.
    public static func summary(_ items: [RepoItem]) -> MenuBarSummary {
        let states = items.map { item -> MenuBarState in
            let snapshot = item.snapshot
            if snapshot.error != nil {
                return .error
            }
            if snapshot.changedFileCount > 0 {
                return .changes
            }
            if snapshot.ahead > 0 {
                return .push
            }
            if snapshot.behind > 0 {
                return .pull
            }
            return .clean
        }
        return MenuBarSummary(
            state: states.min() ?? .clean,
            changedFileCount: items.reduce(0) { $0 + $1.snapshot.changedFileCount }
        )
    }
}
