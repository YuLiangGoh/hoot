import Foundation

/// One repository's incoming-commit count around a background fetch (Phase 17).
public struct FetchedBehind: Sendable, Equatable {
    public var id: UUID
    public var name: String
    /// The upstream branch, e.g. `origin/main`; `nil` when the branch doesn't track one.
    public var upstream: String?
    public var before: Int
    public var after: Int
    /// The repository's group's choice; `nil` follows the app-wide setting.
    public var groupSetting: Bool?

    public init(id: UUID, name: String, upstream: String?, before: Int, after: Int, groupSetting: Bool? = nil) {
        self.id = id
        self.name = name
        self.upstream = upstream
        self.before = before
        self.after = after
        self.groupSetting = groupSetting
    }
}

/// What to tell the user after a background fetch brought new commits.
public enum NewCommitsNotification: Sendable, Equatable {
    /// One repository: "web-frontend" / "3 new commits on origin/main".
    case repository(id: UUID, name: String, upstream: String, count: Int)
    /// Several at once, in one notification rather than a burst.
    case summary([Entry])

    public struct Entry: Sendable, Equatable {
        public var id: UUID
        public var name: String
        public var count: Int

        public init(id: UUID, name: String, count: Int) {
            self.id = id
            self.name = name
            self.count = count
        }
    }

    public var title: String {
        switch self {
        case let .repository(_, name, _, _): name
        case let .summary(entries): "New commits in \(entries.count) repositories"
        }
    }

    public var body: String {
        switch self {
        case let .repository(_, _, upstream, count):
            "\(count) new \(count == 1 ? "commit" : "commits") on \(upstream)"
        case let .summary(entries):
            Self.list(entries.map(\.name))
        }
    }

    /// "a, b and c", or "a, b, c and 2 others".
    static func list(_ names: [String]) -> String {
        let shown = names.count > 4 ? Array(names.prefix(3)) : names
        let rest = names.count - shown.count
        guard rest == 0 else { return shown.joined(separator: ", ") + " and \(rest) others" }
        guard let last = shown.last, shown.count > 1 else { return shown.first ?? "" }
        return shown.dropLast().joined(separator: ", ") + " and \(last)"
    }
}

/// When a background fetch is worth a notification (Phase 17). Pure, so every rule is tested.
///
/// Only when the count of incoming commits went up, for a repository whose branch tracks an
/// upstream and whose setting (its group's, or the app-wide one) is on. Never for a fetch you
/// started (Refresh, Fetch) and never while the popover is open: then you're already looking.
/// Several repositories at once become one summary.
public enum NotificationPolicy {
    public static func notification(
        for results: [FetchedBehind],
        isEnabled: Bool,
        fetchedByUser: Bool = false,
        popoverIsOpen: Bool
    ) -> NewCommitsNotification? {
        guard !fetchedByUser, !popoverIsOpen else { return nil }
        let rising = results.filter { result in
            result.upstream != nil && result.after > result.before && (result.groupSetting ?? isEnabled)
        }
        guard let first = rising.first, let upstream = first.upstream else { return nil }
        if rising.count == 1 {
            return .repository(id: first.id, name: first.name, upstream: upstream, count: first.after - first.before)
        }
        return .summary(rising.map { .init(id: $0.id, name: $0.name, count: $0.after - $0.before) })
    }
}
