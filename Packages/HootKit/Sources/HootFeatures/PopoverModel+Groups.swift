import Foundation
import HootCore
import HootDesign

/// Groups in the popover (Phase 10): collapsible sections, the keyboard order through them, and
/// Move to Group.
public extension PopoverModel {
    var groups: [RepoGroup] {
        store?.groups ?? []
    }

    /// The visible rows split into sections; one section without a header when there are no groups.
    var visibleSections: [RepoSection] {
        store?.visibleSections ?? []
    }

    /// Collapsed groups open while searching, so every match shows.
    func isCollapsed(_ section: RepoSection) -> Bool {
        guard let group = section.group else { return false }
        return group.isCollapsed && searchText.isEmpty
    }

    /// Group headers and rows, top to bottom, as ↑/↓ visit them, with the expanded repository's
    /// files after its row. Rows of collapsed groups are skipped.
    var focusOrder: [PopoverFocus] {
        visibleSections.flatMap { section -> [PopoverFocus] in
            let header = section.group.map { [PopoverFocus.group($0.id)] } ?? []
            guard !isCollapsed(section) else { return header }
            return header + section.items.flatMap { item -> [PopoverFocus] in
                guard item.id == expandedID, !item.snapshot.isChecking else { return [.row(item.id)] }
                if mergeSheet?.repositoryID == item.id {
                    return [.row(item.id), .mergeMessage(item.id)]
                }
                if openBranchSwitcherID == item.id {
                    return [.row(item.id)] + BranchSwitcherModel.focusStops(self, item: item)
                }
                let files = Workspace.files(self, item).map { PopoverFocus.file(item.id, $0.path) }
                let incomingFocus = Workspace.changesIncomingFocus(self, item)
                let stashFocus = Workspace.changesStashesFocus(self, item)
                let commits = Workspace.commits(self, item).map { PopoverFocus.commit(item.id, $0.hash) }
                return [.row(item.id)] + files + incomingFocus + stashFocus + commits
            }
        }
    }

    func toggleGroup(_ id: UUID) {
        guard let group = groups.first(where: { $0.id == id }) else { return }
        setGroupCollapsed(id, !group.isCollapsed)
    }

    /// Collapsing closes an expanded repository inside the group and moves focus from its rows to
    /// the header.
    func setGroupCollapsed(_ id: UUID, _ isCollapsed: Bool) {
        guard let store else { return }
        if isCollapsed {
            let members = Set(store.items.filter { $0.repository.groupID == id }.map(\.id))
            if let expandedID, members.contains(expandedID) {
                self.expandedID = nil
            }
            switch focus {
            case let .row(rowID) where members.contains(rowID), let .commitMessage(rowID) where members.contains(rowID),
                 let .file(rowID, _) where members.contains(rowID), let .incomingHeader(rowID) where members.contains(rowID),
                 let .incomingCommit(rowID, _) where members.contains(rowID),
                 let .stashHeader(rowID) where members.contains(rowID),
                 let .stash(rowID, _) where members.contains(rowID),
                 let .commit(rowID, _) where members.contains(rowID),
                 let .branchSearch(rowID) where members.contains(rowID),
                 let .branch(rowID, _) where members.contains(rowID),
                 let .newBranch(rowID) where members.contains(rowID),
                 let .newBranchName(rowID) where members.contains(rowID):
                focus = .group(id)
            default:
                break
            }
        }
        store.setCollapsed(id, isCollapsed)
    }

    /// ← on a header or a row collapses its group; → on a header expands it. Returns whether it
    /// did anything.
    func collapseFocusedGroup(_ collapse: Bool) -> Bool {
        let groupID: UUID? = switch focus {
        case let .group(id): id
        case let .row(id) where collapse: item(id)?.repository.groupID
        default: nil
        }
        guard let groupID, let group = groups.first(where: { $0.id == groupID }),
              group.isCollapsed != collapse else { return false }
        setGroupCollapsed(groupID, collapse)
        if collapse {
            focus = .group(groupID)
        }
        return true
    }

    /// Move to Group ▸ in the row's menu; `nil` takes it out of its group.
    func move(_ id: UUID, toGroup groupID: UUID?) {
        store?.move(id, toGroup: groupID)
        if let groupID, groups.first(where: { $0.id == groupID })?.isCollapsed == true {
            let name = groups.first { $0.id == groupID }?.name ?? ""
            showFooter("Moved \(item(id)?.repository.displayName ?? "") to \(name).", isSuccess: true)
        }
    }

    func headerModel(for section: RepoSection) -> GroupHeaderModel? {
        guard let group = section.group else { return nil }
        return GroupHeaderModel(
            name: group.name,
            count: section.items.count,
            summary: OverviewPresentation.groupSummary(section.items)
        )
    }
}

public extension OverviewPresentation {
    /// A collapsed group's state in words, worst first: "1 error, 2 with changes, 1 to push".
    static func groupSummary(_ items: [RepoItem]) -> String {
        let errors = items.count { $0.snapshot.error != nil }
        let healthy = items.filter { $0.snapshot.error == nil }
        let changed = healthy.count { $0.snapshot.changedFileCount > 0 }
        let toPush = healthy.count { $0.snapshot.ahead > 0 }
        let toPull = healthy.count { $0.snapshot.behind > 0 }
        var parts: [String] = []
        if errors > 0 {
            parts.append(errors == 1 ? "1 error" : "\(errors) errors")
        }
        if changed > 0 {
            parts.append("\(changed) with changes")
        }
        if toPush > 0 {
            parts.append("\(toPush) to push")
        }
        if toPull > 0 {
            parts.append("\(toPull) to pull")
        }
        if parts.isEmpty {
            return items.contains { $0.snapshot.isChecking } ? "Checking…" : "All up to date"
        }
        return parts.joined(separator: ", ")
    }
}
