import Foundation
import HootCore

public extension PopoverModel {
    // MARK: - Popover lifecycle & focus navigation

    func popoverDidOpen() {
        openCount += 1
        store?.holdSortOrder()
        refreshPullRequestsOnOpen()
        if let store {
            Task { await store.loadNewTrackedRemotes() }
        }
    }

    func popoverDidClose() {
        store?.releaseSortOrder()
    }

    func focusSearch() {
        searchFocusRequests += 1
    }

    /// Esc, in the design's order: clear the search, then leave the field, then collapse the
    /// expanded repository. Returns `false` when there's nothing left, so the popover closes.
    func handleEscape() -> Bool {
        if focus == .search, !searchText.isEmpty {
            searchText = ""
            return true
        }
        if focus == .search, let first = focusOrder.first {
            focus = first
            return true
        }
        if let mergeSheet {
            closeMerge(returningFocus: true, id: mergeSheet.repositoryID)
            return true
        }
        if let switcherID = openBranchSwitcherID {
            if isCreatingBranch {
                cancelNewBranch()
                return true
            }
            if !branchSearchText.isEmpty {
                branchSearchText = ""
                focus = .branchSearch(switcherID)
                branchSearchFocusRequests += 1
                return true
            }
            closeBranchSwitcher(returningFocus: true)
            return true
        }
        // From a file or a commit back to its repository; the side panel closed first (the host's Esc).
        switch focus {
        case let .file(id, _), let .incomingHeader(id), let .incomingCommit(id, _),
             let .stashHeader(id), let .stash(id, _),
             let .commit(id, _), let .commitMessage(id):
            focus = .row(id)
            return true
        default:
            break
        }
        if let expandedID {
            self.expandedID = nil
            focus = .row(expandedID)
            return true
        }
        return false
    }

    /// ↑/↓ between group headers and rows; ↑ from the top goes back to the search field.
    func moveFocus(by offset: Int) {
        let order = focusOrder
        switch focus {
        case .commitMessage, .newBranchName, .mergeMessage:
            return
        case .search, nil:
            if offset > 0, let first = order.first {
                focus = first
            }
        case .row, .group, .file, .incomingHeader, .incomingCommit, .stashHeader, .stash,
             .commit, .branchSearch, .branch, .newBranch:
            guard let current = focus, let index = order.firstIndex(of: current) else {
                focus = order.first
                return
            }
            let next = index + offset
            if next < 0 {
                focus = .search
            } else if next < order.count {
                focus = order[next]
                followFocusWithDiff()
                followFocusWithCommit()
                followFocusWithStash()
            }
        }
    }

    /// The list re-sorted under the keyboard focus. If the focused row is one that moved (pushed, so
    /// now in sync at the bottom), focus stays at its old place in the list instead of following it.
    /// The expanded repository keeps focus: you're working in it.
    func listOrderChanged(from old: [PopoverFocus], to new: [PopoverFocus]) {
        guard case let .row(id) = focus, id != expandedID else { return }
        focus = Self.focusAfterReorder(.row(id), from: old, to: new)
    }

    /// Where focus goes when the list goes from `old` to `new`: the same item unless it moved,
    /// otherwise whatever is now at its old place. The rows that stayed are the longest run that
    /// kept its order, so rows shifting because another moved (or a group opened above) don't count.
    static func focusAfterReorder(_ focus: PopoverFocus, from old: [PopoverFocus], to new: [PopoverFocus]) -> PopoverFocus {
        guard let oldIndex = old.firstIndex(of: focus), new.contains(focus), !new.isEmpty else { return focus }
        // Old positions, in the new order, of the items in both.
        let oldPositions = Dictionary(old.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let sequence = new.compactMap { oldPositions[$0] }
        guard let focused = sequence.firstIndex(of: oldIndex) else { return focus }
        // Longest increasing runs ending at and starting from each element.
        var ending = [Int](repeating: 1, count: sequence.count)
        for index in sequence.indices {
            for earlier in 0 ..< index where sequence[earlier] < sequence[index] {
                ending[index] = max(ending[index], ending[earlier] + 1)
            }
        }
        var starting = [Int](repeating: 1, count: sequence.count)
        for index in sequence.indices.reversed() {
            for later in index + 1 ..< sequence.count where sequence[later] > sequence[index] {
                starting[index] = max(starting[index], starting[later] + 1)
            }
        }
        let longest = ending.max() ?? 0
        let stayed = ending[focused] + starting[focused] - 1 == longest
        return stayed ? focus : new[min(oldIndex, new.count - 1)]
    }

    /// One repository expanded at a time (R7). Busy and still-checking rows don't expand, but an
    /// expanded one can always collapse.
    func toggleExpanded(_ id: UUID) {
        if expandedID == id {
            expandedID = nil
            switch focus {
            case .file(id, _), .incomingHeader(id), .incomingCommit(id, _),
                 .stashHeader(id), .stash(id, _), .commit(id, _),
                 .branchSearch(id), .branch(id, _), .newBranch(id), .newBranchName(id):
                focus = .row(id)
            default: break
            }
            return
        }
        guard let item = item(id), OverviewPresentation.busyLabel(item.snapshot) == nil else { return }
        expandedID = id
    }
}
