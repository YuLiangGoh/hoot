import AppKit
import HootCore
import HootFeatures
import os
import UserNotifications

/// New-commit notifications through `UNUserNotificationCenter` (Phase 17).
///
/// Works for the ad-hoc signed app (spike, 2026-12-10): permission follows the bundle id, so a new
/// release doesn't ask again. Each repository's notification replaces its previous one; a summary
/// replaces the previous summary.
@MainActor
final class UserNotifier: NSObject, NotificationPermissions {
    /// What a click asks for: one repository's incoming commits, or every repository to pull.
    enum Click: Equatable {
        case repository(UUID)
        case repositoriesToPull
    }

    var onClick: ((Click) -> Void)?
    private let center = UNUserNotificationCenter.current()

    /// Call before the app finishes launching, so a click that launched Hoot is delivered.
    func install() {
        center.delegate = self
    }

    // MARK: - Permission

    func permission() async -> NotificationPermission {
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional: .allowed
        case .denied: .denied
        case .notDetermined: .notAsked
        @unknown default: .denied
        }
    }

    func requestPermission() async -> NotificationPermission {
        // macOS refuses (UNErrorDomain 1) instead of asking when it won't let this copy of the app
        // ask at all, e.g. one run from a temporary folder: that's a no, too.
        do {
            _ = try await center.requestAuthorization(options: [.alert])
        } catch {
            Self.log.error("Notification permission request failed: \(error.localizedDescription, privacy: .public)")
        }
        let answer = await permission()
        Self.log.debug("Notification permission: \(String(describing: answer), privacy: .public)")
        return answer
    }

    func openSystemSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)")
            ?? URL(fileURLWithPath: "/System/Applications/System Settings.app")
        NSWorkspace.shared.open(url)
    }

    // MARK: - Sending

    /// Sends it, asking for permission first if Hoot never has (a group turned on while the
    /// app-wide setting was off). Does nothing if macOS says no.
    func post(_ notification: NewCommitsNotification) async {
        var allowed = await permission()
        if allowed == .notAsked {
            allowed = await requestPermission()
        }
        guard allowed == .allowed else {
            Self.log.debug("Not sending a notification: permission \(String(describing: allowed), privacy: .public)")
            return
        }
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.body
        let identifier: String
        switch notification {
        case let .repository(id, _, _, _):
            content.userInfo = [Keys.repository: id.uuidString]
            identifier = "new-commits-\(id.uuidString)"
        case .summary:
            content.userInfo = [Keys.summary: true]
            identifier = "new-commits-summary"
        }
        do {
            try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
            Self.log.debug("Sent notification \(identifier, privacy: .public)")
        } catch {
            Self.log.error("Couldn't send a notification: \(error.localizedDescription, privacy: .public)")
        }
    }

    nonisolated static let log = Logger(subsystem: "io.github.yulianggoh.hoot", category: "notifications")

    nonisolated enum Keys {
        static let repository = "repository"
        static let summary = "summary"
    }

    nonisolated static func click(from userInfo: [AnyHashable: Any]) -> Click? {
        if let text = userInfo[Keys.repository] as? String, let id = UUID(uuidString: text) {
            return .repository(id)
        }
        return userInfo[Keys.summary] != nil ? .repositoriesToPull : nil
    }
}

extension UserNotifier: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let click = Self.click(from: response.notification.request.content.userInfo)
        else { return }
        await MainActor.run { self.onClick?(click) }
    }

    /// Hoot is "active" while Settings is open; show the banner then too. (Never while the popover
    /// is open: the policy doesn't send any then.)
    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter,
        willPresent _: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
