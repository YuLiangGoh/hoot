import Foundation
import HootCore
import HootDesign
import HootGit

/// Branches loaded for the branch switcher (Phase 14).
public enum BranchListState: Equatable, Sendable {
    case loading
    case loaded([Branch])
    case failed(GitError)
}

/// A failed branch switch, shown inline at the top of the workspace without turning the row red.
public struct SwitchFailure: Equatable, Sendable {
    public let target: Branch
    public let error: GitError

    public init(target: Branch, error: GitError) {
        self.target = target
        self.error = error
    }
}

public extension PopoverModel {
    func isBranchSwitcherOpen(_ id: UUID) -> Bool {
        openBranchSwitcherID == id
    }

    func toggleBranchSwitcher(_ id: UUID) {
        if openBranchSwitcherID == id {
            closeBranchSwitcher(returningFocus: true)
        } else {
            openBranchSwitcher(id)
        }
    }

    /// ⌘B: toggles the expanded repository's branch switcher, or expands the focused row and opens it.
    func toggleBranchSwitcherFromShortcut() {
        if let expandedID {
            toggleBranchSwitcher(expandedID)
        } else if case let .row(id) = focus {
            openBranchSwitcher(id)
        }
    }

    func openBranchSwitcher(_ id: UUID) {
        guard let item = item(id),
              canStart(item),
              OverviewPresentation.branchDisabledReason(item.snapshot.status) == nil else { return }
        closeDiff()
        closeCommit()
        if expandedID != id {
            expandedID = id
        }
        openBranchSwitcherID = id
        switchErrors[id] = nil
        branchSearchText = ""
        isCreatingBranch = false
        newBranchName = ""
        createBranchError = nil
        focus = .branchSearch(id)
        branchSearchFocusRequests += 1
        Task { await loadBranches(id) }
    }

    func closeBranchSwitcher(returningFocus: Bool) {
        let closedID = openBranchSwitcherID
        openBranchSwitcherID = nil
        branchSearchText = ""
        isCreatingBranch = false
        newBranchName = ""
        createBranchError = nil
        if returningFocus, let closedID {
            focus = .row(closedID)
        }
    }

    func loadBranches(_ id: UUID) async {
        guard let store else { return }
        if case .loaded = branchesByRepo[id] {} else {
            branchesByRepo[id] = .loading
        }
        do throws(GitError) {
            let branches = try await store.branches(id)
            guard !Task.isCancelled else { return }
            branchesByRepo[id] = .loaded(branches)
        } catch {
            guard error.kind != .cancelled, !Task.isCancelled else { return }
            branchesByRepo[id] = .failed(error)
        }
    }

    func filteredBranches(_ id: UUID) -> [Branch] {
        guard case let .loaded(branches)? = branchesByRepo[id] else { return [] }
        return BranchSwitcherModel.filter(branches, query: branchSearchText)
    }

    func switchBranch(_ id: UUID, to branch: Branch) {
        if branch.isCurrent {
            closeBranchSwitcher(returningFocus: true)
            return
        }
        guard let store, let before = item(id), canStart(before) else { return }
        switchErrors[id] = nil
        closeBranchSwitcher(returningFocus: true)
        pending[id] = PendingAction(.switchBranch)
        Task {
            defer { pending[id] = nil }
            do throws(GitError) {
                try await store.switchBranch(id, to: branch)
                failures[id] = nil
                switchErrors[id] = nil
                let after = self.item(id)?.snapshot
                showFooter(
                    OverviewPresentation.successMessage(
                        .switchBranch,
                        name: before.repository.displayName,
                        before: before.snapshot,
                        after: after
                    ),
                    isSuccess: true
                )
            } catch {
                guard error.kind != .cancelled else { return }
                switchErrors[id] = SwitchFailure(target: branch, error: error)
                if case .localChangesWouldBeOverwritten = error.kind {
                    setTab(.changes, for: id)
                }
            }
        }
    }

    func dismissSwitchError(_ id: UUID) {
        switchErrors[id] = nil
    }

    func openNewBranchForm(_ id: UUID) {
        guard openBranchSwitcherID == id else { return }
        isCreatingBranch = true
        newBranchName = ""
        createBranchError = nil
        focus = .newBranchName(id)
        newBranchFocusRequests += 1
    }

    func cancelNewBranch() {
        guard let id = openBranchSwitcherID else { return }
        isCreatingBranch = false
        newBranchName = ""
        createBranchError = nil
        focus = .branchSearch(id)
        branchSearchFocusRequests += 1
    }

    func createBranch(_ id: UUID) {
        let name = newBranchName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let store, let before = item(id), canStart(before), !name.isEmpty else { return }
        createBranchError = nil
        pending[id] = PendingAction(.createBranch)
        Task {
            defer { pending[id] = nil }
            do throws(GitError) {
                try await store.createBranch(id, named: name)
                failures[id] = nil
                switchErrors[id] = nil
                let after = self.item(id)?.snapshot
                closeBranchSwitcher(returningFocus: true)
                showFooter(
                    OverviewPresentation.successMessage(
                        .createBranch,
                        name: before.repository.displayName,
                        before: before.snapshot,
                        after: after
                    ),
                    isSuccess: true
                )
            } catch {
                guard error.kind != .cancelled else { return }
                switch error.kind {
                case .invalidBranchName, .branchAlreadyExists, .operationInProgress:
                    createBranchError = error
                    focus = .newBranchName(id)
                    newBranchFocusRequests += 1
                default:
                    closeBranchSwitcher(returningFocus: true)
                    record(.createBranch, error, on: id)
                    if case .localChangesWouldBeOverwritten = error.kind {
                        setTab(.changes, for: id)
                    }
                }
            }
        }
    }
}

/// Pure helpers for filtering, formatting, and keyboard focus order inside the branch switcher.
enum BranchSwitcherModel {
    static func filter(_ branches: [Branch], query: String) -> [Branch] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return branches }
        return branches.filter { branch in
            branch.name.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    @MainActor
    static func focusStops(_ model: PopoverModel, item: RepoItem) -> [PopoverFocus] {
        let id = item.id
        if model.isCreatingBranch {
            return [.newBranchName(id)]
        }
        let branchStops = model.filteredBranches(id).map { PopoverFocus.branch(id, $0.id) }
        return [.branchSearch(id)] + branchStops + [.newBranch(id)]
    }

    static func rowModel(_ branch: Branch, now: Date) -> BranchRowModel {
        let age = branch.lastCommitDate.map { HistoryPresentation.age($0, now: now) } ?? ""
        let spokenAge = branch.lastCommitDate.map { HistoryPresentation.spokenAge($0, now: now) } ?? ""
        var parts = [branch.name]
        if branch.isCurrent {
            parts.append("current branch")
        } else if branch.isRemote {
            parts.append("remote branch")
        }
        if !spokenAge.isEmpty {
            parts.append("updated \(spokenAge) ago")
        }
        let tooltip: String = if branch.isRemote {
            "\(branch.name) (creates local branch \(branch.localName))"
        } else if let upstream = branch.upstream {
            "\(branch.name) → \(upstream)"
        } else {
            branch.name
        }
        return BranchRowModel(
            id: branch.id,
            name: branch.name,
            isCurrent: branch.isCurrent,
            isRemote: branch.isRemote,
            age: age,
            tooltip: tooltip,
            accessibilityLabel: parts.joined(separator: ", ")
        )
    }
}
