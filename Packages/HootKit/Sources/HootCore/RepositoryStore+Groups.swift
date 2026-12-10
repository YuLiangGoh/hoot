import Foundation

/// Groups (Phase 10): made by hand in Settings → Repositories or by "Group by Folder…". Every change
/// is saved at once.
public extension RepositoryStore {
    // MARK: - Groups

    /// Adds an empty group at the end. A blank name becomes "New Group".
    @discardableResult
    func addGroup(named name: String) -> RepoGroup {
        let group = RepoGroup(name: Self.groupName(name))
        groups.append(group)
        save()
        return group
    }

    func renameGroup(_ id: UUID, to name: String) {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
        let name = Self.groupName(name)
        guard groups[index].name != name else { return }
        groups[index].name = name
        save()
    }

    /// Deletes the group. Its repositories stay in Hoot, ungrouped.
    func deleteGroup(_ id: UUID) {
        guard groups.contains(where: { $0.id == id }) else { return }
        groups.removeAll { $0.id == id }
        for index in items.indices where items[index].repository.groupID == id {
            items[index].repository.groupID = nil
        }
        save()
        applyGroupSettings()
    }

    /// Reorders groups, as `Array.move(fromOffsets:toOffset:)` does.
    func moveGroups(fromOffsets source: IndexSet, toOffset destination: Int) {
        let moved = source.sorted().filter { groups.indices.contains($0) }.map { groups[$0] }
        guard !moved.isEmpty else { return }
        let before = source.filter { $0 < destination }.count
        groups.removeAll { group in moved.contains { $0.id == group.id } }
        groups.insert(contentsOf: moved, at: min(max(destination - before, 0), groups.count))
        save()
    }

    func setCollapsed(_ id: UUID, _ isCollapsed: Bool) {
        guard let index = groups.firstIndex(where: { $0.id == id }),
              groups[index].isCollapsed != isCollapsed else { return }
        groups[index].isCollapsed = isCollapsed
        save()
    }

    func setSettings(_ settings: GroupSettings, forGroup id: UUID) {
        guard let index = groups.firstIndex(where: { $0.id == id }), groups[index].settings != settings else { return }
        groups[index].settings = settings
        save()
        applyGroupSettings()
    }

    /// Moves a repository into a group, or out of every group with `nil`.
    func move(_ repositoryID: UUID, toGroup groupID: UUID?) {
        guard groupID == nil || groups.contains(where: { $0.id == groupID }),
              let index = items.firstIndex(where: { $0.id == repositoryID }),
              items[index].repository.groupID != groupID else { return }
        items[index].repository.groupID = groupID
        save()
        applyGroupSettings()
    }

    /// Makes the groups "Group by Folder…" suggested, one per folder, and moves their repositories in.
    /// Repositories that joined a group meanwhile stay where they are.
    func applyFolderSuggestions(_ suggestions: [FolderSuggestion]) {
        guard !suggestions.isEmpty else { return }
        for suggestion in suggestions {
            let group = RepoGroup(name: Self.groupName(suggestion.name))
            groups.append(group)
            for index in items.indices
                where suggestion.repositoryIDs.contains(items[index].id) && items[index].repository.groupID == nil
            {
                items[index].repository.groupID = group.id
            }
        }
        save()
        applyGroupSettings()
    }

    /// What "Group by Folder…" would offer now.
    var folderSuggestions: [FolderSuggestion] {
        RepoList.folderSuggestions(items.map(\.repository))
    }

    func group(of repositoryID: UUID) -> RepoGroup? {
        guard let groupID = items.first(where: { $0.id == repositoryID })?.repository.groupID else { return nil }
        return groups.first { $0.id == groupID }
    }

    // MARK: - Settings in effect

    /// The repository's group's interval, or the app-wide one.
    func autoFetchInterval(for repositoryID: UUID) -> AutoFetchInterval {
        group(of: repositoryID)?.settings.autoFetchInterval ?? autoFetchInterval
    }

    /// The repository's group's choice, or the app-wide one.
    func refreshesOnFileChange(for repositoryID: UUID) -> Bool {
        group(of: repositoryID)?.settings.refreshesOnFileChange ?? refreshesOnFileChange
    }

    /// The repository's group's choice about new-commit notifications; `nil` follows the app-wide setting.
    func notifiesAboutNewCommits(for repositoryID: UUID) -> Bool? {
        group(of: repositoryID)?.settings.notifiesAboutNewCommits
    }

    /// The editor for Open in… chosen for the repository's group, if any.
    func editorID(for repositoryID: UUID) -> String? {
        group(of: repositoryID)?.settings.editorID
    }

    private static func groupName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "New Group" : trimmed
    }
}

extension RepositoryStore {
    /// Re-applies the settings groups override after a group or membership change.
    func applyGroupSettings() {
        applyWatchingSettings()
        restartAutoFetch()
    }

    /// Stops watchers for repositories that shouldn't be watched now, and starts the missing ones
    /// (a refresh starts them).
    func applyWatchingSettings() {
        for id in Array(watchers.keys) where !refreshesOnFileChange(for: id) {
            watchers.removeValue(forKey: id)?.stop()
        }
        guard canWatchFiles, isStarted else { return }
        let missing = items.map(\.id).filter { watchers[$0] == nil && refreshesOnFileChange(for: $0) }
        guard !missing.isEmpty else { return }
        Task {
            for id in missing {
                await refresh(id)
            }
        }
    }
}
