import Foundation

/// A repository the user added to Hoot. Only what must survive a relaunch; live Git state
/// lives in `RepoSnapshot`.
public struct Repository: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    /// The working tree root, as `git rev-parse --show-toplevel` reports it.
    public var path: URL
    public var displayName: String
    /// Pinned repositories lead their sort tier (R1).
    public var isPinned: Bool
    /// The group it's in, or `nil` when ungrouped. Saved only when set.
    public var groupID: UUID?

    public init(
        id: UUID = UUID(),
        path: URL,
        displayName: String? = nil,
        isPinned: Bool = false,
        groupID: UUID? = nil
    ) {
        self.id = id
        self.path = path
        self.displayName = displayName ?? path.lastPathComponent
        self.isPinned = isPinned
        self.groupID = groupID
    }
}

/// Everything `repositories.json` holds.
public struct SavedRepositories: Sendable, Equatable {
    public var repositories: [Repository]
    public var groups: [RepoGroup]

    public init(repositories: [Repository] = [], groups: [RepoGroup] = []) {
        self.repositories = repositories
        self.groups = groups
    }
}

/// Reads and writes the repository list as JSON, by default in
/// `~/Library/Application Support/Hoot/repositories.json`.
public struct RepositoryPersistence: Sendable {
    public let fileURL: URL

    /// Bumped when the format changes incompatibly. Groups (Phase 10) are optional fields, so the
    /// version stays 1: an older build ignores them instead of moving the whole file aside.
    static let formatVersion = 1

    private struct File: Codable {
        var version: Int
        var repositories: [Repository]
        var groups: [RepoGroup]?
    }

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public static var standard: RepositoryPersistence {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return RepositoryPersistence(fileURL: support.appendingPathComponent("Hoot/repositories.json"))
    }

    /// The saved list. A missing file means a first launch (empty list).
    ///
    /// A file that can't be read is moved aside (`repositories.json.unreadable-<timestamp>`) rather than
    /// overwritten by the next save, so the user's list can still be recovered by hand.
    public func load() -> [Repository] {
        loadAll().repositories
    }

    /// The saved repositories and groups. See `load()` for missing and unreadable files.
    public func loadAll() -> SavedRepositories {
        guard let data = try? Data(contentsOf: fileURL) else { return SavedRepositories() }
        if let file = try? JSONDecoder().decode(File.self, from: data), file.version <= Self.formatVersion {
            return SavedRepositories(repositories: file.repositories, groups: file.groups ?? [])
        }
        let stamp = Int(Date().timeIntervalSince1970)
        let aside = fileURL.appendingPathExtension("unreadable-\(stamp)")
        try? FileManager.default.moveItem(at: fileURL, to: aside)
        return SavedRepositories()
    }

    /// Writes the list. `groups` is left out of the file when empty.
    public func save(_ repositories: [Repository], groups: [RepoGroup] = []) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(File(
            version: Self.formatVersion,
            repositories: repositories,
            groups: groups.isEmpty ? nil : groups
        ))
        try data.write(to: fileURL, options: .atomic)
    }
}
