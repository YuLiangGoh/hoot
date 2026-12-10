import Foundation
import HootCore
import HootDesign
import HootGit

/// What the side panel shows: a file's diff from Changes, a commit from History, or a stash diff.
public enum SidePanelContent: Sendable, Equatable {
    case diff, commit, stash
}

/// The commit whose detail shows in the side panel (Phase 12).
public struct OpenCommit: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case loading
        case loaded(CommitDetail)
        /// Why, and what to do next (`ErrorCopy.message`).
        case failed(String)
    }

    public var repositoryID: UUID
    public var hash: String
    public var state: State
    /// Where Open on GitHub goes; `nil` hides it.
    public var webRemote: RemoteWebURL?
    /// A file of the commit whose diff shows in place of the detail.
    public var file: OpenCommitFile?
    /// The file whose diff was last closed, so focus goes back to it.
    public var lastFile: String?
    /// A revert that failed, shown in the panel under the message.
    public var revertError: GitError?

    public var detail: CommitDetail? {
        if case let .loaded(detail) = state {
            return detail
        }
        return nil
    }
}

public struct OpenCommitFile: Equatable, Sendable {
    public var file: CommitFile
    public var state: OpenDiff.State
    public var rows: [DiffRow] = []
}

public extension PopoverModel {
    func isCommitOpen(_ id: UUID, _ hash: String) -> Bool {
        openCommit?.repositoryID == id && openCommit?.hash == hash
    }

    /// Opens the full graph window for `id`, optionally selecting and scrolling to `commitHash`.
    func openGraph(_ id: UUID, selecting commitHash: String? = nil) {
        host?.openGraph(for: id, selecting: commitHash)
    }

    /// ⇧⌘G in the popover: opens the full graph window for the expanded repository (or focused commit).
    func openGraphFromShortcut() {
        if let open = openCommit {
            openGraph(open.repositoryID, selecting: open.hash)
        } else if let expandedID {
            openGraph(expandedID, selecting: nil)
        }
    }

    /// A click on a commit in History, or Space or Return on it: opens its detail, or closes it if it's showing.
    func toggleCommit(_ id: UUID, _ hash: String) {
        if isCommitOpen(id, hash) {
            closeCommit()
        } else {
            showCommit(id, hash)
        }
    }

    func showCommit(_ id: UUID, _ hash: String) {
        let wasOpen = openCommit != nil
        if openDiff != nil {
            diffTask?.cancel()
            openDiff = nil
        }
        if openStash != nil {
            stashTask?.cancel()
            openStash = nil
        }
        commitTask?.cancel()
        openCommit = OpenCommit(repositoryID: id, hash: hash, state: .loading)
        if !wasOpen {
            host?.setSidePanel(.commit)
        }
        guard let store else { return }
        commitTask = Task {
            let state: OpenCommit.State
            var remote: RemoteWebURL?
            do throws(GitError) {
                state = try await .loaded(store.commitDetail(id, hash: hash))
                remote = await store.webRemote(id)
            } catch {
                guard error.kind != .cancelled else { return }
                state = .failed(ErrorCopy.message(error, action: nil))
            }
            guard !Task.isCancelled, isCommitOpen(id, hash) else { return }
            openCommit?.state = state
            openCommit?.webRemote = remote
        }
    }

    func closeCommit() {
        commitTask?.cancel()
        guard openCommit != nil else { return }
        openCommit = nil
        host?.setSidePanel(nil)
    }

    /// The side panel closed itself (Esc, the popover closing, another app): forget what it showed.
    func sidePanelDidClose() {
        diffTask?.cancel()
        commitTask?.cancel()
        stashTask?.cancel()
        openDiff = nil
        openCommit = nil
        openStash = nil
    }

    /// ↑/↓ onto another commit while one shows: the detail follows.
    func followFocusWithCommit() {
        guard openCommit != nil else { return }
        switch focus {
        case let .commit(id, hash), let .incomingCommit(id, hash):
            if !isCommitOpen(id, hash) {
                showCommit(id, hash)
            }
        default:
            break
        }
    }

    /// Closes the detail when its commit is no longer in reach: the repository collapsed, switched
    /// to Changes (unless it's an incoming commit visible there), or was pulled into HEAD.
    func closeCommitIfHidden() {
        guard let openCommit else { return }
        let id = openCommit.repositoryID
        guard expandedID == id else {
            closeCommit()
            return
        }
        switch draft(id).tab {
        case .history:
            break
        case .changes:
            let behind = item(id)?.snapshot.behind ?? 0
            let visibleIncoming = behind > 0 && isIncomingExpanded(id) && isIncomingCommit(id, hash: openCommit.hash)
            if !visibleIncoming {
                closeCommit()
            }
        }
    }

    /// Tab on the commit whose detail is open: focus goes into its files. `false` for any other row.
    func focusCommit() -> Bool {
        let isFocusedCommit = switch focus {
        case let .commit(id, hash), let .incomingCommit(id, hash):
            isCommitOpen(id, hash)
        default:
            false
        }
        guard isFocusedCommit, openCommit?.detail != nil else { return false }
        host?.focusSidePanel(true)
        if openCommit?.file != nil {
            diffFocusRequests += 1
        } else {
            commitFocusRequests += 1
        }
        return true
    }

    // MARK: - A file of the commit

    func showCommitFile(_ path: String) {
        guard let open = openCommit, let detail = open.detail, let store,
              let file = detail.files.first(where: { $0.path == path }) else { return }
        openCommit?.file = OpenCommitFile(file: file, state: .loading)
        openCommit?.lastFile = path
        commitTask?.cancel()
        commitTask = Task {
            let state: OpenDiff.State
            var rows: [DiffRow] = []
            do throws(GitError) {
                let diff = try await store.diff(open.repositoryID, of: file, in: detail)
                if case let .text(hunks) = diff.content {
                    rows = DiffPresentation.rows(hunks)
                }
                state = .loaded(diff)
            } catch {
                guard error.kind != .cancelled else { return }
                state = .failed(ErrorCopy.message(error, action: nil))
            }
            guard !Task.isCancelled, openCommit?.hash == open.hash, openCommit?.file?.file.path == path else { return }
            openCommit?.file?.state = state
            openCommit?.file?.rows = rows
            // Opened from the keyboard: its lines take focus, so ↑ and ↓ go through them.
            if host?.isSidePanelFocused == true {
                diffFocusRequests += 1
            }
        }
    }

    /// Back from a file's diff to the commit.
    func closeCommitFile() {
        guard openCommit?.file != nil else { return }
        commitTask?.cancel()
        openCommit?.file = nil
        commitFocusRequests += 1
    }

    /// Esc while the side panel shows a commit's file: back to the commit. `false` when there's
    /// nothing to go back from, so Esc closes the panel.
    func handleSidePanelEscape() -> Bool {
        guard openCommit?.file != nil else { return false }
        closeCommitFile()
        return true
    }

    // MARK: - Actions

    func copyCommitHash(_ hash: String, shortHash: String) {
        launcher.copy(hash)
        showFooter("Copied \(shortHash).", isSuccess: true)
    }

    func openCommitOnWeb() {
        guard let open = openCommit, let remote = open.webRemote else { return }
        launcher.openURL(remote.commit(open.hash))
    }

    /// Whether Revert… shows for the open commit, and why it can't run now.
    func revertAvailability(_ detail: CommitDetail) -> RevertAvailability {
        guard !detail.isMerge, let open = openCommit, let item = item(open.repositoryID) else { return .hidden }
        if isIncomingCommit(open.repositoryID, hash: open.hash) {
            return .unavailable(reason: "Pull this commit before reverting it.")
        }
        if let operation = item.snapshot.status?.operationInProgress, operation != .bisect {
            return .unavailable(reason: "A \(operation.displayName) is in progress. Finish or abort it first.")
        }
        if !canStart(item) {
            return .unavailable(reason: CommitBlocker.busy.hint)
        }
        return .available
    }

    /// Revert…: after confirming, a new commit that undoes the open one. Nothing is pushed. A revert that
    /// conflicts leaves a revert in progress, which the Changes tab explains, so it switches there.
    func revertOpenCommit() {
        guard let open = openCommit, let detail = open.detail, revertAvailability(detail) == .available else { return }
        let id = open.repositoryID
        Task {
            guard let store, let host, await host.confirmRevert(subject: detail.subject),
                  let item = item(id), canStart(item) else { return }
            openCommit?.revertError = nil
            pending[id] = PendingAction(.revert)
            defer { pending[id] = nil }
            do throws(GitError) {
                try await store.revert(id, hash: detail.hash)
                showFooter("Reverted “\(detail.subject)”. Nothing was pushed.", isSuccess: true)
            } catch {
                guard error.kind != .cancelled else { return }
                if case .mergeConflict = error.kind {
                    closeCommit()
                    setTab(.changes, for: id)
                    showFooter("The revert stopped with conflicts. Resolve them, then commit.", isSuccess: false)
                } else if isCommitOpen(id, detail.hash) {
                    openCommit?.revertError = error
                }
            }
        }
    }
}

/// Text for the commit's side panel, kept apart from the views so it can be tested.
enum CommitPresentation {
    static func model(_ detail: CommitDetail, isPushed: Bool) -> CommitDetailModel {
        let date = { (date: Date) in date.formatted(date: .abbreviated, time: .shortened) }
        return CommitDetailModel(
            shortHash: detail.shortHash,
            subject: detail.subject.isEmpty ? "(no message)" : detail.subject,
            body: detail.body,
            author: detail.author.name,
            authorEmail: detail.author.email,
            date: date(detail.author.date),
            committer: detail.committedBySomeoneElse
                ? "Committed by \(detail.committer.name) on \(date(detail.committer.date))" : nil,
            mergeNote: detail.mergeDescription.map { "\($0). Files are shown against \(String(detail.parents[0].prefix(7)))." },
            isPushed: isPushed,
            files: detail.files.map(fileRow),
            moreFiles: detail.fileCount - detail.files.count
        )
    }

    static func fileRow(_ file: CommitFile) -> FileRowModel {
        FileRowModel(
            path: file.path,
            status: FileStatus(rawValue: file.kind.rawValue) ?? .modified,
            additions: file.additions,
            deletions: file.deletions,
            note: file.oldPath.map { "from \($0)" }
        )
    }

    /// A commit's file as Changes' notices take it (`DiffPresentation.notice`).
    static func change(_ file: CommitFile) -> FileChange {
        FileChange(
            path: file.path,
            originalPath: file.oldPath,
            kind: file.kind,
            statusCode: "",
            additions: file.additions,
            deletions: file.deletions,
            isBinary: file.isBinary
        )
    }
}
