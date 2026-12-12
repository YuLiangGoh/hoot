import Foundation
import HootCore
import HootDesign
import HootGit

/// The expanded repository's tabs (spec 6.1).
public enum RepoTab: String, Hashable, Sendable {
    case changes, history
}

/// What's typed and chosen in a repository's Changes tab.
public struct CommitDraft: Equatable, Sendable {
    public var message = ""
    /// Files left out of the next commit. Only exclusions are kept, so a file that changes
    /// later is included by default.
    public var excluded: Set<String> = []
    public var tab: RepoTab = .changes

    public init() {}
}

/// A user action in flight. Commit & Push is one action from the user's point of view, though Git
/// runs it as two, so the buttons stay disabled until both finish.
public enum PendingAction: Equatable, Sendable {
    case action(RepoAction)
    case commitAndPush

    init(_ action: RepoAction) {
        self = .action(action)
    }
}

/// Why Commit is disabled, shown as its tooltip.
public enum CommitBlocker: Equatable, Sendable {
    case noFilesSelected, emptyMessage, busy
    /// Rebases are continued or aborted outside Hoot.
    case rebaseInProgress
    /// A merge, cherry-pick or revert can only be committed whole.
    case mustIncludeAll(RepoOperation)
    /// A selected file still has conflict markers.
    case unresolvedConflicts(path: String)

    public var hint: String {
        switch self {
        case .noFilesSelected: "Select at least one file to commit."
        case .emptyMessage: "Write a commit message first."
        case .busy: "Wait for the current action to finish."
        case .rebaseInProgress: "A rebase is in progress. Continue or abort it in your editor or Terminal."
        case let .mustIncludeAll(operation): "A \(operation.displayName) commit includes every file. Select all files."
        case let .unresolvedConflicts(path):
            "\((path as NSString).lastPathComponent) still has conflict markers. Resolve them first."
        }
    }
}

// MARK: - Drafts and selection

public extension PopoverModel {
    func draft(_ id: UUID) -> CommitDraft {
        drafts[id] ?? CommitDraft()
    }

    func setMessage(_ message: String, for id: UUID) {
        drafts[id, default: CommitDraft()].message = message
    }

    func setTab(_ tab: RepoTab, for id: UUID) {
        drafts[id, default: CommitDraft()].tab = tab
    }

    func isIncluded(_ change: FileChange, in id: UUID) -> Bool {
        !draft(id).excluded.contains(change.path)
    }

    func setIncluded(_ isIncluded: Bool, _ change: FileChange, in id: UUID) {
        if isIncluded {
            drafts[id, default: CommitDraft()].excluded.remove(change.path)
        } else {
            drafts[id, default: CommitDraft()].excluded.insert(change.path)
        }
    }

    /// The select-all checkbox: every file, or none.
    func setAllIncluded(_ isIncluded: Bool, in id: UUID) {
        let paths = item(id)?.snapshot.status?.changes.map(\.path) ?? []
        drafts[id, default: CommitDraft()].excluded = isIncluded ? [] : Set(paths)
    }

    /// The files the next commit takes, in the list's order.
    func selectedChanges(_ item: RepoItem) -> [FileChange] {
        let excluded = draft(item.id).excluded
        return (item.snapshot.status?.changes ?? []).filter { !excluded.contains($0.path) }
    }

    /// `nil` when Commit can run.
    func commitBlocker(_ item: RepoItem) -> CommitBlocker? {
        if !canStart(item) {
            return .busy
        }
        let operation = item.snapshot.status?.operationInProgress
        if operation == .rebase {
            return .rebaseInProgress
        }
        let selected = selectedChanges(item)
        // A merge whose conflicts all went the current branch's way changes no file but still needs its commit.
        let finishesMergeWithNoChanges = operation == .merge && item.snapshot.changedFileCount == 0
        if selected.isEmpty, !finishesMergeWithNoChanges {
            return .noFilesSelected
        }
        if let operation, operation != .bisect, selected.count < item.snapshot.changedFileCount {
            return .mustIncludeAll(operation)
        }
        if let conflicted = selected.first(where: {
            $0.kind == .conflicted && ConflictMarkers.present(in: item.repository.path.appendingPathComponent($0.path))
        }) {
            return .unresolvedConflicts(path: conflicted.path)
        }
        if draft(item.id).message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .emptyMessage
        }
        return nil
    }

    /// Nothing running on the repository, and its status is known.
    func canStart(_ item: RepoItem) -> Bool {
        pending[item.id] == nil && item.snapshot.busyAction == nil && !item.snapshot.isChecking
    }
}

// MARK: - Commit and discard

public extension PopoverModel {
    /// Commits the selected files with the draft's message, then pushes if asked (spec 6.5).
    /// The message and selection clear once the commit exists, even if the push then fails:
    /// that commit is made, and Retry only pushes it.
    func commit(_ id: UUID, andPush: Bool) {
        guard let store, let item = item(id), commitBlocker(item) == nil else { return }
        let message = draft(id).message.trimmingCharacters(in: .whitespacesAndNewlines)
        let paths = selectedChanges(item).flatMap(\.allPaths)
        let branch = item.snapshot.status?.branch.head
        pending[id] = andPush ? .commitAndPush : PendingAction(.commit)
        Task {
            defer { pending[id] = nil }
            do throws(GitError) {
                try await store.commit(id, message: message, paths: paths)
            } catch {
                record(.commit, error, on: id, thenPush: andPush)
                return
            }
            drafts[id]?.message = ""
            drafts[id]?.excluded = []
            suggestions[id] = nil
            failures[id] = nil
            switchErrors[id] = nil
            guard andPush else {
                showFooter(OverviewPresentation.successMessage(
                    .commit, name: item.repository.displayName, before: item.snapshot, after: nil
                ), isSuccess: true)
                return
            }
            do throws(GitError) {
                try await store.push(id)
                showFooter(
                    OverviewPresentation.commitAndPushMessage(after: self.item(id)?.snapshot, branch: branch),
                    isSuccess: true
                )
            } catch {
                record(.push, error, on: id)
            }
        }
    }

    /// Discards one file's changes after confirming (spec 10.4). Files without a committed copy go
    /// to the Trash.
    func discard(_ id: UUID, _ change: FileChange) {
        Task {
            guard let store, let host else { return }
            let movesToTrash = Self.discardMovesToTrash(change)
            guard await host.confirmDiscard(path: change.path, movesToTrash: movesToTrash),
                  let item = item(id), canStart(item) else { return }
            pending[id] = PendingAction(.discard)
            defer { pending[id] = nil }
            do throws(GitError) {
                try await store.discard(id, changes: [change])
                drafts[id]?.excluded.remove(change.path)
                switchErrors[id] = nil
                let name = (change.path as NSString).lastPathComponent
                showFooter(movesToTrash ? "Moved \(name) to the Trash." : "Discarded changes to \(name).", isSuccess: true)
            } catch {
                record(.discard, error, on: id)
            }
        }
    }

    nonisolated static func discardMovesToTrash(_ change: FileChange) -> Bool {
        switch change.kind {
        case .untracked, .added, .renamed: true
        case .modified, .deleted, .conflicted: false
        }
    }

    internal func record(_ action: RepoAction, _ error: GitError, on id: UUID, thenPush: Bool = false) {
        guard error.kind != .cancelled else { return }
        failures[id] = ActionFailure(action: action, error: error, thenPush: thenPush)
    }
}

// MARK: - Files

public extension PopoverModel {
    /// The editor for Open in… in this repository: its group's choice, else the app-wide one.
    func editor(for id: UUID) -> ExternalApp? {
        launcher.editor(preferring: store?.editorID(for: id))
    }

    func fileURL(_ id: UUID, _ change: FileChange) -> URL? {
        item(id)?.repository.path.appendingPathComponent(change.path)
    }

    /// Opens the file in the editor; a deleted file has nothing to open.
    func openFile(_ id: UUID, _ change: FileChange) {
        guard let url = fileURL(id, change) else { return }
        guard FileManager.default.fileExists(atPath: url.path) else {
            showFooter("\(url.lastPathComponent) was deleted, so there’s nothing to open.", isSuccess: false)
            return
        }
        if let editor = editor(for: id) {
            launcher.open(url, editor.bundleIdentifier)
        } else {
            launcher.reveal(url)
        }
    }

    /// Where the diff's Open menu offers to open a file in this repository.
    func fileTargets(for id: UUID) -> [OpenTarget] {
        launcher.fileTargets(preferring: store?.editorID(for: id))
    }

    /// Opens the file where the user picked from the diff's Open menu.
    func openFile(_ id: UUID, _ change: FileChange, at target: OpenTarget) {
        guard let url = fileURL(id, change) else { return }
        guard FileManager.default.fileExists(atPath: url.path) else {
            showFooter("\(url.lastPathComponent) was deleted, so there’s nothing to open.", isSuccess: false)
            return
        }
        launcher.open(url, at: target)
    }

    func revealFile(_ id: UUID, _ change: FileChange) {
        guard let url = fileURL(id, change) else { return }
        launcher.reveal(FileManager.default.fileExists(atPath: url.path) ? url : url.deletingLastPathComponent())
    }

    func copyFilePath(_ id: UUID, _ change: FileChange) {
        guard let url = fileURL(id, change) else { return }
        launcher.copy(url.path)
        showFooter("Copied \(change.path).", isSuccess: true)
    }
}

/// Whether a file still has Git's conflict markers. A conflicted file stays "U" until it's added,
/// even after it's resolved in an editor, so Hoot checks the content before committing it.
enum ConflictMarkers {
    static let maxBytes = 4 * 1024 * 1024

    static func present(in url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maxBytes), let text = String(data: data, encoding: .utf8) else {
            return false
        }
        var start = false
        var separator = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("<<<<<<< ") || line == "<<<<<<<" {
                start = true
            } else if start, line.hasPrefix("=======") {
                separator = true
            } else if separator, line.hasPrefix(">>>>>>> ") || line == ">>>>>>>" {
                return true
            }
        }
        return false
    }
}
