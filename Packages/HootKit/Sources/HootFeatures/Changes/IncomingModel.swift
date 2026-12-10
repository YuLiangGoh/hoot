import Foundation
import HootCore
import HootDesign
import HootGit

/// Incoming commits loaded from `HEAD..@{upstream}` (Phase 13).
public enum IncomingState: Equatable, Sendable {
    case loading
    case loaded(RepoIncoming)
    case failed(GitError)
}

public extension PopoverModel {
    /// Maximum incoming commits listed before `"and N more"`.
    nonisolated static let incomingLimit = 20

    func isIncomingExpanded(_ id: UUID) -> Bool {
        expandedIncoming.contains(id)
    }

    func toggleIncomingExpanded(_ id: UUID) {
        if expandedIncoming.contains(id) {
            expandedIncoming.remove(id)
            if case .incomingCommit(id, _) = focus {
                focus = .incomingHeader(id)
            }
            closeCommitIfHidden()
        } else {
            expandedIncoming.insert(id)
        }
    }

    /// Reads incoming commits and, when the branch is also ahead, `pull.rebase`.
    /// Skips Git completely when `behind == 0`.
    func loadIncoming(_ id: UUID) async {
        guard let store, let item = item(id) else { return }
        let behind = item.snapshot.behind
        let ahead = item.snapshot.ahead
        guard behind > 0 else {
            incomings[id] = .loaded(RepoIncoming(commits: []))
            pullBehaviors[id] = nil
            expandedIncoming.remove(id)
            closeCommitIfHidden()
            return
        }
        if case .loaded = incomings[id] {} else {
            incomings[id] = .loading
        }
        do throws(GitError) {
            let incoming = try await store.incoming(id, limit: Self.incomingLimit)
            guard !Task.isCancelled else { return }
            incomings[id] = .loaded(incoming)
            if ahead > 0 {
                let behavior = await store.pullBehavior(id)
                guard !Task.isCancelled else { return }
                pullBehaviors[id] = behavior
            } else {
                pullBehaviors[id] = nil
            }
            closeCommitIfHidden()
        } catch {
            guard error.kind != .cancelled, !Task.isCancelled else { return }
            incomings[id] = .failed(error)
        }
    }

    func incomingCommits(_ id: UUID) -> [Commit] {
        guard case let .loaded(incoming)? = incomings[id] else { return [] }
        return incoming.commits
    }

    func isIncomingCommit(_ id: UUID, hash: String) -> Bool {
        incomingCommits(id).contains { $0.hash == hash }
    }
}

/// Text and models for incoming commit views (Changes & History), kept pure for unit testing.
enum IncomingPresentation {
    static func rowModel(_ commit: Commit, now: Date) -> IncomingCommitModel {
        let date = commit.date.formatted(date: .abbreviated, time: .shortened)
        return IncomingCommitModel(
            hash: commit.hash,
            shortHash: commit.shortHash,
            subject: commit.subject.isEmpty ? "(no message)" : commit.subject,
            authorName: commit.authorName,
            age: HistoryPresentation.age(commit.date, now: now),
            tooltip: "\(commit.subject)\n\(commit.shortHash) · \(commit.authorName) · \(date)",
            accessibilityLabel: "\(commit.subject)\(commit.isMerge ? ", merge commit" : ""), by \(commit.authorName), "
                + "\(HistoryPresentation.spokenAge(commit.date, now: now)), incoming"
        )
    }

    struct PullNote: Equatable {
        let label: String
        let isWarning: Bool
        let tooltip: String
    }

    /// Short label and tooltip explaining what Pull will do when the branch is both ahead and behind.
    static func pullNote(
        behavior: PullBehavior?,
        ahead: Int,
        behind: Int,
        upstream: String?
    ) -> PullNote? {
        guard ahead > 0, behind > 0, let behavior else { return nil }
        switch behavior {
        case .merge:
            return PullNote(
                label: "Pull will merge",
                isWarning: false,
                tooltip: "Your branch is \(ahead) ahead and \(behind) behind. Pulling will merge upstream commits."
            )
        case .rebase:
            return PullNote(
                label: "Pull will rebase",
                isWarning: false,
                tooltip: "Your branch is \(ahead) ahead and \(behind) behind. "
                    + "Pulling will rebase your commits onto \(upstream ?? "the remote branch")."
            )
        case .unset:
            return PullNote(
                label: "Set pull.rebase",
                isWarning: true,
                tooltip: "Your branch is \(ahead) ahead and \(behind) behind, and `pull.rebase` isn’t set. "
                    + "Choose with `git config pull.rebase false` (merge) or `true` (rebase)."
            )
        }
    }
}
