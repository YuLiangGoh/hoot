import Foundation
import HootCore
import HootDesign
import HootGit

/// Loading state for a repository's stash list (Phase 15).
public enum StashListState: Equatable, Sendable {
    case loading
    case loaded([Stash])
    case failed(GitError)
}

/// A failed stash operation shown inline in Changes without marking the repository row as broken.
public struct StashFailure: Equatable, Sendable {
    public var action: RepoAction
    public var error: GitError

    public init(action: RepoAction, error: GitError) {
        self.action = action
        self.error = error
    }
}

/// The stash whose diff shows in the side panel (Phase 15).
public struct OpenStash: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case loading
        case loaded(StashDiff)
        /// Why, and what to do next (`ErrorCopy.message`).
        case failed(String)
    }

    public var repositoryID: UUID
    public var stash: Stash
    public var state: State
    public var model: StashDiffModel?

    public init(repositoryID: UUID, stash: Stash, state: State, model: StashDiffModel? = nil) {
        self.repositoryID = repositoryID
        self.stash = stash
        self.state = state
        self.model = model
    }
}

public extension PopoverModel {
    /// Reads the repository's stash list from Git.
    func loadStashes(_ id: UUID) async {
        guard let store else { return }
        if stashesByRepo[id] == nil {
            stashesByRepo[id] = .loading
        }
        do throws(GitError) {
            let loaded = try await store.stashes(id)
            stashesByRepo[id] = .loaded(loaded)
            if let open = openStash, open.repositoryID == id {
                if let updated = loaded.first(where: { $0.hash == open.stash.hash }) {
                    openStash?.stash = updated
                } else {
                    closeStash()
                }
            }
        } catch {
            guard error.kind != .cancelled else { return }
            stashesByRepo[id] = .failed(error)
        }
    }

    func stashes(for id: UUID) -> [Stash] {
        if case let .loaded(list)? = stashesByRepo[id] {
            return list
        }
        return []
    }

    func isStashesExpanded(_ id: UUID) -> Bool {
        expandedStashes.contains(id)
    }

    func toggleStashesExpanded(_ id: UUID) {
        if expandedStashes.contains(id) {
            expandedStashes.remove(id)
            closeStashIfHidden()
        } else {
            expandedStashes.insert(id)
        }
    }

    func isStashOpen(_ id: UUID, _ hash: String) -> Bool {
        openStash?.repositoryID == id && openStash?.stash.hash == hash
    }

    /// Clicking a stash, or Space / Return on it: opens its diff in the side panel, or closes it if showing.
    func toggleStash(_ id: UUID, _ stash: Stash) {
        if isStashOpen(id, stash.hash) {
            closeStash()
        } else {
            showStash(id, stash)
        }
    }

    func showStash(_ id: UUID, _ stash: Stash) {
        let wasOpen = openStash != nil
        if openDiff != nil {
            diffTask?.cancel()
            openDiff = nil
        }
        if openCommit != nil {
            commitTask?.cancel()
            openCommit = nil
        }
        stashTask?.cancel()
        openStash = OpenStash(repositoryID: id, stash: stash, state: .loading)
        if !wasOpen {
            host?.setSidePanel(.stash)
        }
        guard let store else { return }
        stashTask = Task {
            let state: OpenStash.State
            var diffModel: StashDiffModel?
            do throws(GitError) {
                let diff = try await store.stashDiff(id, ref: stash.ref)
                state = .loaded(diff)
                diffModel = StashPresentation.diffModel(stash, diff: diff)
            } catch {
                guard error.kind != .cancelled else { return }
                state = .failed(ErrorCopy.message(error, action: nil))
            }
            guard !Task.isCancelled, isStashOpen(id, stash.hash) else { return }
            openStash?.state = state
            openStash?.model = diffModel
        }
    }

    func closeStash() {
        stashTask?.cancel()
        guard openStash != nil else { return }
        openStash = nil
        host?.setSidePanel(nil)
    }

    /// ↑/↓ onto another stash while one shows: the side panel follows.
    func followFocusWithStash() {
        guard openStash != nil, case let .stash(id, hash) = focus,
              let stash = stashes(for: id).first(where: { $0.hash == hash }),
              !isStashOpen(id, hash) else { return }
        showStash(id, stash)
    }

    /// Closes the stash diff when its stash is no longer visible (collapsed repo, History tab, or folded list).
    func closeStashIfHidden() {
        guard let open = openStash else { return }
        let id = open.repositoryID
        guard expandedID == id, draft(id).tab == .changes, isStashesExpanded(id),
              stashes(for: id).contains(where: { $0.hash == open.stash.hash })
        else {
            closeStash()
            return
        }
    }

    // MARK: - Stash actions

    /// Stash Changes… from the More menu, with an optional message.
    func stashChanges(_ id: UUID) {
        Task {
            guard let store, let host, let before = item(id), canStart(before),
                  let message = await host.promptStashMessage(),
                  let item = item(id), canStart(item) else { return }
            stashErrors[id] = nil
            pending[id] = PendingAction(.stash)
            defer { pending[id] = nil }
            do throws(GitError) {
                try await store.stash(id, message: message)
                drafts[id]?.excluded = []
                switchErrors[id] = nil
                expandedStashes.insert(id)
                await loadStashes(id)
                showFooter(
                    OverviewPresentation.successMessage(
                        .stash, name: item.repository.displayName, before: item.snapshot, after: self.item(id)?.snapshot
                    ),
                    isSuccess: true
                )
            } catch {
                guard error.kind != .cancelled else { return }
                stashErrors[id] = StashFailure(action: .stash, error: error)
            }
        }
    }

    /// Pop: applies the stash and removes it. If Git hits conflicts, it keeps the stash in place and says so.
    func popStash(_ id: UUID, _ stash: Stash) {
        guard let store, let before = item(id), canStart(before) else { return }
        stashErrors[id] = nil
        pending[id] = PendingAction(.popStash)
        Task {
            defer { pending[id] = nil }
            do throws(GitError) {
                try await store.popStash(id, ref: stash.ref)
                if isStashOpen(id, stash.hash) {
                    closeStash()
                }
                await loadStashes(id)
                showFooter("Popped “\(stash.message)”.", isSuccess: true)
            } catch {
                guard error.kind != .cancelled else { return }
                await loadStashes(id)
                stashErrors[id] = StashFailure(action: .popStash, error: error)
                if case .mergeConflict = error.kind {
                    if isStashOpen(id, stash.hash) {
                        closeStash()
                    }
                    showFooter("Popping the stash stopped with conflicts. The stash was kept in place.", isSuccess: false)
                }
            }
        }
    }

    /// Apply: applies the stash and keeps it in the list.
    func applyStash(_ id: UUID, _ stash: Stash) {
        guard let store, let before = item(id), canStart(before) else { return }
        stashErrors[id] = nil
        pending[id] = PendingAction(.applyStash)
        Task {
            defer { pending[id] = nil }
            do throws(GitError) {
                try await store.applyStash(id, ref: stash.ref)
                await loadStashes(id)
                showFooter("Applied “\(stash.message)”.", isSuccess: true)
            } catch {
                guard error.kind != .cancelled else { return }
                await loadStashes(id)
                stashErrors[id] = StashFailure(action: .applyStash, error: error)
            }
        }
    }

    /// Drop…: confirms first, then permanently removes the stash.
    func dropStash(_ id: UUID, _ stash: Stash) {
        Task {
            guard let store, let host, let before = item(id), canStart(before),
                  await host.confirmDropStash(message: stash.message),
                  let item = item(id), canStart(item) else { return }
            stashErrors[id] = nil
            pending[id] = PendingAction(.dropStash)
            defer { pending[id] = nil }
            do throws(GitError) {
                try await store.dropStash(id, ref: stash.ref)
                if isStashOpen(id, stash.hash) {
                    closeStash()
                }
                await loadStashes(id)
                showFooter("Dropped “\(stash.message)”.", isSuccess: true)
            } catch {
                guard error.kind != .cancelled else { return }
                await loadStashes(id)
                stashErrors[id] = StashFailure(action: .dropStash, error: error)
            }
        }
    }
}

/// Pure formatting for stash rows and side-panel diffs.
public enum StashPresentation {
    public static func rowModel(_ stash: Stash, now: Date) -> StashRowModel {
        let message = stash.message.isEmpty ? stash.ref : stash.message
        let age = HistoryPresentation.age(stash.date, now: now)
        let spokenAge = HistoryPresentation.spokenAge(stash.date, now: now)
        let spokenBranch = stash.branch.map { ", on \($0)" } ?? ""
        return StashRowModel(
            ref: stash.ref,
            hash: stash.hash,
            message: message,
            branch: stash.branch,
            age: age,
            accessibilityLabel: "\(message)\(spokenBranch), \(spokenAge)"
        )
    }

    public static func diffModel(_ stash: Stash, diff: StashDiff) -> StashDiffModel {
        let date = stash.date.formatted(date: .abbreviated, time: .shortened)
        let files = diff.files.map(fileModel)
        return StashDiffModel(
            message: stash.message.isEmpty ? stash.ref : stash.message,
            branch: stash.branch,
            date: date,
            untrackedOmitted: diff.untrackedOmitted,
            files: files
        )
    }

    static func fileModel(_ file: FileDiff) -> StashDiffFileModel {
        let status = fileStatus(file)
        switch file.content {
        case let .text(hunks):
            let rows = DiffPresentation.rows(hunks)
            let additions = hunks.flatMap(\.lines).count { $0.kind == .added }
            let deletions = hunks.flatMap(\.lines).count { $0.kind == .removed }
            return StashDiffFileModel(
                path: file.path,
                oldPath: file.oldPath,
                status: status,
                additions: additions,
                deletions: deletions,
                rows: rows
            )
        case .binary:
            return StashDiffFileModel(path: file.path, oldPath: file.oldPath, status: status, notice: "Binary file")
        case .tooLarge:
            return StashDiffFileModel(
                path: file.path,
                oldPath: file.oldPath,
                status: status,
                notice: "This file’s diff is too large to show here."
            )
        case let .submodule(oldCommit, newCommit, _):
            return StashDiffFileModel(
                path: file.path,
                oldPath: file.oldPath,
                status: status,
                notice: submoduleSummary(old: oldCommit, new: newCommit)
            )
        case .conflicted:
            return StashDiffFileModel(path: file.path, oldPath: file.oldPath, status: .conflicted, notice: "Conflicted file")
        }
    }

    private static func fileStatus(_ file: FileDiff) -> FileStatus {
        if file.oldPath != nil {
            return .renamed
        }
        if file.isNew {
            return .added
        }
        if file.isDeleted {
            return .deleted
        }
        return .modified
    }

    private static func submoduleSummary(old: String?, new: String?) -> String {
        switch (old, new) {
        case let (old?, new?): "Submodule commit \(old.prefix(7)) → \(new.prefix(7))"
        case let (nil, new?): "Submodule added at \(new.prefix(7))"
        case let (old?, nil): "Submodule removed (was \(old.prefix(7)))"
        case (nil, nil): "Submodule changed"
        }
    }
}
