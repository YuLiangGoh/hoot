import Foundation

/// A repository the user added to Hoot. Only what must survive a relaunch; live Git state
/// lives in `RepoSnapshot`.
public struct Repository: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    /// The working tree root, as `git rev-parse --show-toplevel` reports it.
    public var path: URL
    public var displayName: String
    /// Reserved for v2 (pinned repositories lead their sort tier). Always `false` in the MVP UI.
    public var isPinned: Bool

    public init(id: UUID = UUID(), path: URL, displayName: String? = nil, isPinned: Bool = false) {
        self.id = id
        self.path = path
        self.displayName = displayName ?? path.lastPathComponent
        self.isPinned = isPinned
    }
}

/// Reads and writes the repository list as JSON, by default in
/// `~/Library/Application Support/Hoot/repositories.json`.
public struct RepositoryPersistence: Sendable {
    public let fileURL: URL

    /// Bumped when the format changes incompatibly.
    static let formatVersion = 1

    private struct File: Codable {
        var version: Int
        var repositories: [Repository]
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
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        if let file = try? JSONDecoder().decode(File.self, from: data), file.version <= Self.formatVersion {
            return file.repositories
        }
        let stamp = Int(Date().timeIntervalSince1970)
        let aside = fileURL.appendingPathExtension("unreadable-\(stamp)")
        try? FileManager.default.moveItem(at: fileURL, to: aside)
        return []
    }

    public func save(_ repositories: [Repository]) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(File(version: Self.formatVersion, repositories: repositories))
        try data.write(to: fileURL, options: .atomic)
    }
}
