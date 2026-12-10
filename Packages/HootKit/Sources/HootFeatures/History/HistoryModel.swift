import Foundation
import HootCore
import HootDesign
import HootGit

/// The History tab's data for one repository.
public enum HistoryState: Equatable, Sendable {
    case loading
    case loaded(RepoHistory)
    case failed(GitError)
}

/// What the History tab shows changes when any of these do, so the tab reloads on them.
struct HistoryKey: Hashable {
    var head: String?
    var commit: String?
    var upstream: String?
    var ahead: Int
    var behind: Int

    init(_ snapshot: RepoSnapshot) {
        let branch = snapshot.status?.branch
        head = branch?.head
        commit = branch?.commit
        upstream = branch?.upstream
        ahead = branch?.ahead ?? 0
        behind = branch?.behind ?? 0
    }
}

/// One line of the History list: a commit, an incoming commit block, or the upstream marker.
enum HistoryRow: Identifiable, Equatable {
    case commit(Commit)
    /// Incoming commits on `@{upstream}` not in `HEAD` yet, shown above the upstream marker.
    case incoming(RepoIncoming, upstream: String)
    /// `incoming` counts the upstream's commits that aren't in the list (you're behind): the
    /// upstream has moved on, and the commits below the marker are the ones it shares.
    case marker(upstream: String, incoming: Int)

    var id: String {
        switch self {
        case let .commit(commit): commit.hash
        case let .incoming(_, upstream): "incoming-\(upstream)"
        case let .marker(upstream, _): "marker-\(upstream)"
        }
    }
}

public extension PopoverModel {
    /// The number of commits the History tab lists (spec 7.1).
    nonisolated static let historyLimit = 20

    /// Reads the repository's recent commits. Already-loaded commits stay on screen while a newer
    /// copy loads, so the list doesn't flash after every commit or fetch.
    func loadHistory(_ id: UUID) async {
        guard let store else { return }
        if case .loaded = histories[id] {} else {
            histories[id] = .loading
        }
        do throws(GitError) {
            let history = try await store.history(id, limit: Self.historyLimit)
            guard !Task.isCancelled else { return }
            histories[id] = .loaded(history)
        } catch {
            guard error.kind != .cancelled, !Task.isCancelled else { return }
            histories[id] = .failed(error)
        }
    }

    func copyCommitHash(_ commit: Commit) {
        launcher.copy(commit.hash)
        showFooter("Copied \(commit.shortHash).", isSuccess: true)
    }
}

/// Text and layout decisions for the History tab, kept apart from the views so they can be tested.
enum HistoryPresentation {
    /// The commits, with incoming commits (if any) above the upstream marker, and the marker
    /// above the newest commit the upstream shares with `HEAD`.
    static func rows(_ history: RepoHistory, incoming: RepoIncoming? = nil, behind: Int) -> [HistoryRow] {
        var rows = history.commits.map(HistoryRow.commit)
        guard let upstream = history.upstream else { return rows }
        let index = history.commits.firstIndex { $0.hash == history.upstreamCommit }
            ?? history.commits.firstIndex(where: \.isPushed)
        if let index {
            rows.insert(.marker(upstream: upstream, incoming: behind), at: index)
            if let incoming, !incoming.commits.isEmpty {
                rows.insert(.incoming(incoming, upstream: upstream), at: index)
            }
        } else if let incoming, !incoming.commits.isEmpty {
            // More than 20 unpushed commits pushed the fork point out of the window; keep incoming visible at top.
            rows.insert(.incoming(incoming, upstream: upstream), at: 0)
        }
        return rows
    }

    /// The lane graph for `rows`, in the order they're shown: incoming commits take their own
    /// lane beside the unpushed ones, and both meet at the commit they share. `head` is the
    /// checked-out commit, whose first-parent line is drawn in accent.
    static func laneLayout(_ rows: [HistoryRow], head: String?) -> LaneLayout {
        let commits = rows.flatMap { row -> [Commit] in
            switch row {
            case let .commit(commit): [commit]
            case let .incoming(incoming, _): incoming.commits
            case .marker: []
            }
        }
        return LaneLayout(commits.map { LaneLayout.Commit(id: $0.hash, parents: $0.parents) }, mainTip: head)
    }

    /// The line above the list: how the branch stands against its upstream.
    static func summary(_ branch: BranchStatus?) -> String {
        guard let branch else { return "" }
        guard let head = branch.head else { return "Detached HEAD: these commits aren’t on a branch." }
        guard let upstream = branch.upstream else { return "\(head) doesn’t track a remote branch." }
        let toPush = OverviewPresentation.countLabel(branch.ahead, "commit")
        let incoming = OverviewPresentation.countLabel(branch.behind, "incoming commit")
        switch (branch.ahead > 0, branch.behind > 0) {
        case (true, true): return "\(toPush) to push · \(incoming) on \(upstream)"
        case (true, false): return "\(toPush) not pushed to \(upstream)"
        case (false, true): return "\(incoming) on \(upstream)"
        case (false, false): return "In sync with \(upstream)"
        }
    }

    /// A short age for the row: "now", "5m", "3h", "2d", then a date.
    static func age(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        switch seconds {
        case ..<60: return "now"
        case ..<3600: return "\(Int(seconds / 60))m"
        case ..<86400: return "\(Int(seconds / 3600))h"
        case ..<(7 * 86400): return "\(Int(seconds / 86400))d"
        default:
            let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
            return sameYear
                ? date.formatted(.dateTime.month(.abbreviated).day())
                : date.formatted(.dateTime.month(.abbreviated).day().year())
        }
    }

    /// The same age read out in full, for VoiceOver: "5 minutes ago".
    static func spokenAge(_ date: Date, now: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: min(date, now), relativeTo: now)
    }

    static func accessibilityLabel(_ commit: Commit, now: Date) -> String {
        var parts = [commit.subject, "by \(commit.authorName)", spokenAge(commit.date, now: now)]
        if commit.isMerge {
            parts.insert("merge commit", at: 1)
        }
        if !commit.isPushed {
            parts.append("not pushed")
        }
        return parts.joined(separator: ", ")
    }
}
