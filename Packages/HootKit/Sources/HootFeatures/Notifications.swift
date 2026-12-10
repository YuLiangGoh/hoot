import Foundation
import HootCore

/// Whether macOS lets Hoot show notifications (Phase 17).
public enum NotificationPermission: Sendable, Equatable {
    /// Hoot hasn't asked yet.
    case notAsked
    case allowed
    /// Turned off in System Settings, or refused when asked.
    case denied
}

/// macOS notifications, as Settings needs them: asking for permission and sending the user to
/// System Settings when it's off. The app implements it with `UNUserNotificationCenter`.
@MainActor
public protocol NotificationPermissions: AnyObject {
    func permission() async -> NotificationPermission
    /// Shows macOS's prompt the first time; afterwards returns the current answer at once.
    func requestPermission() async -> NotificationPermission
    /// System Settings → Notifications → Hoot.
    func openSystemSettings()
}

/// For tests and previews.
@MainActor
public final class FixedNotificationPermissions: NotificationPermissions {
    public var current: NotificationPermission
    public var answer: NotificationPermission
    public private(set) var requests = 0
    public private(set) var openedSystemSettings = 0

    public init(current: NotificationPermission = .notAsked, answer: NotificationPermission = .allowed) {
        self.current = current
        self.answer = answer
    }

    public func permission() async -> NotificationPermission {
        current
    }

    public func requestPermission() async -> NotificationPermission {
        requests += 1
        if current == .notAsked {
            current = answer
        }
        return current
    }

    public func openSystemSettings() {
        openedSystemSettings += 1
    }
}

public extension AppSettings {
    /// Turns "Notify about new commits on remotes" on or off. Turning it on asks macOS; if macOS
    /// says no, the setting goes back off. Returns whether macOS is blocking notifications.
    func setNotifiesAboutNewCommits(_ isOn: Bool, permissions: NotificationPermissions) async -> Bool {
        notifiesAboutNewCommits = isOn
        guard isOn else { return false }
        let allowed = await permissions.requestPermission() == .allowed
        if !allowed {
            notifiesAboutNewCommits = false
        }
        return !allowed
    }

    /// On, but notifications have since been turned off for Hoot in System Settings.
    func notificationsBlocked(permissions: NotificationPermissions) async -> Bool {
        guard notifiesAboutNewCommits else { return false }
        return await permissions.permission() == .denied
    }
}

public extension PopoverModel {
    /// What a click on a notification shows, before the app opens the popover: one repository
    /// expanded at its incoming commits, or, for a summary, every repository with commits to pull.
    func show(_ notification: NewCommitsNotification) {
        switch notification {
        case let .repository(id, _, _, _):
            showIncoming(id)
        case .summary:
            showRepositoriesToPull()
        }
    }

    /// Expands the repository on its Changes tab with the incoming commits unfolded, and puts
    /// focus on them when the popover opens. Clears a search or filter that would hide it.
    func showIncoming(_ id: UUID) {
        guard let item = item(id) else { return }
        if !store.map({ $0.visibleItems.contains { $0.id == id } }, default: true) {
            searchText = ""
            filter = .all
        }
        expandedID = id
        setTab(.changes, for: id)
        if item.snapshot.behind > 0 {
            expandedIncoming.insert(id)
            focusOnOpen = .incomingHeader(id)
        } else {
            focusOnOpen = .row(id) // pulled in the meantime
        }
    }

    /// The Pull filter: every repository with incoming commits.
    func showRepositoriesToPull() {
        searchText = ""
        expandedID = nil
        filter = .needsPull
    }

    /// The focus a notification asked for, once: the popover's next opening uses it instead of
    /// the search field.
    func takeFocusOnOpen() -> PopoverFocus? {
        defer { focusOnOpen = nil }
        return focusOnOpen
    }
}

private extension Optional {
    func map<T>(_ transform: (Wrapped) -> T, default value: T) -> T {
        map(transform) ?? value
    }
}
