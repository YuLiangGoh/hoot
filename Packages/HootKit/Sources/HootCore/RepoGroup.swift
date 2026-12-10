import Foundation

/// A group of repositories the user made (Settings → Repositories), shown as a section in the popover.
/// A repository belongs to at most one group (`Repository.groupID`).
public struct RepoGroup: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var name: String
    /// Whether the popover shows only the group's header.
    public var isCollapsed: Bool
    public var settings: GroupSettings

    public init(id: UUID = UUID(), name: String, isCollapsed: Bool = false, settings: GroupSettings = GroupSettings()) {
        self.id = id
        self.name = name
        self.isCollapsed = isCollapsed
        self.settings = settings
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, isCollapsed, settings
    }

    /// Fields added later may be missing from the file; they get their defaults.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        isCollapsed = try container.decodeIfPresent(Bool.self, forKey: .isCollapsed) ?? false
        settings = try container.decodeIfPresent(GroupSettings.self, forKey: .settings) ?? GroupSettings()
    }
}

/// Settings a group overrides. `nil` uses the app-wide setting.
public struct GroupSettings: Codable, Sendable, Equatable {
    public var autoFetchInterval: AutoFetchInterval?
    public var refreshesOnFileChange: Bool?
    /// Bundle identifier of the editor for Open in…; resolved by the app.
    public var editorID: String?
    /// Notify about new commits on remotes (Phase 17).
    public var notifiesAboutNewCommits: Bool?

    public init(
        autoFetchInterval: AutoFetchInterval? = nil,
        refreshesOnFileChange: Bool? = nil,
        editorID: String? = nil,
        notifiesAboutNewCommits: Bool? = nil
    ) {
        self.autoFetchInterval = autoFetchInterval
        self.refreshesOnFileChange = refreshesOnFileChange
        self.editorID = editorID
        self.notifiesAboutNewCommits = notifiesAboutNewCommits
    }

    public var isDefault: Bool {
        self == GroupSettings()
    }
}

/// A section of the popover's list: a group's rows, or the ungrouped rows ("Other").
public struct RepoSection: Sendable, Equatable, Identifiable {
    /// `nil` for the ungrouped section.
    public var group: RepoGroup?
    public var items: [RepoItem]

    public init(group: RepoGroup?, items: [RepoItem]) {
        self.group = group
        self.items = items
    }

    public var id: String {
        group?.id.uuidString ?? "other"
    }
}

public extension RepoList {
    /// Splits already sorted rows into sections, in the groups' order, ungrouped last. Sections with
    /// no rows are left out. With no groups there's one section without a group (no headers).
    static func sections(_ sorted: [RepoItem], groups: [RepoGroup]) -> [RepoSection] {
        guard !groups.isEmpty else { return [RepoSection(group: nil, items: sorted)] }
        let known = Set(groups.map(\.id))
        var byGroup: [UUID: [RepoItem]] = [:]
        var other: [RepoItem] = []
        for item in sorted {
            if let groupID = item.repository.groupID, known.contains(groupID) {
                byGroup[groupID, default: []].append(item)
            } else {
                other.append(item)
            }
        }
        var sections = groups.compactMap { group in
            byGroup[group.id].map { RepoSection(group: group, items: $0) }
        }
        if !other.isEmpty {
            sections.append(RepoSection(group: nil, items: other))
        }
        return sections
    }

    /// Groups suggested by "Group by Folder…": one per parent folder holding at least two
    /// repositories that aren't in a group yet, named after the folder, largest first.
    static func folderSuggestions(_ repositories: [Repository]) -> [FolderSuggestion] {
        let ungrouped = repositories.filter { $0.groupID == nil }
        let byFolder = Dictionary(grouping: ungrouped) { $0.path.deletingLastPathComponent().standardizedFileURL }
        return byFolder
            .filter { $0.value.count >= 2 }
            .map { FolderSuggestion(folder: $0.key, repositoryIDs: $0.value.map(\.id)) }
            .sorted {
                $0.repositoryIDs.count != $1.repositoryIDs.count
                    ? $0.repositoryIDs.count > $1.repositoryIDs.count
                    : $0.folder.path.localizedStandardCompare($1.folder.path) == .orderedAscending
            }
    }
}

/// One group "Group by Folder…" offers to make.
public struct FolderSuggestion: Sendable, Equatable, Identifiable {
    public var folder: URL
    public var repositoryIDs: [UUID]

    public init(folder: URL, repositoryIDs: [UUID]) {
        self.folder = folder
        self.repositoryIDs = repositoryIDs
    }

    public var id: String {
        folder.path
    }

    public var name: String {
        folder.lastPathComponent
    }
}
