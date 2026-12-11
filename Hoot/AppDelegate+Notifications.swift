import AppKit
import HootCore
import HootFeatures

extension AppDelegate {
    // MARK: - Notifications (Phase 17)

    /// After a background fetch: tell the user about new commits on remotes, if the policy says so.
    func backgroundFetched(_ results: [FetchedBehind]) {
        // Pull request status rides on the auto-fetch round (Phase 20), at most once a minute each.
        if let pullRequests = popoverModel?.pullRequests {
            Task { await pullRequests.refresh(results.map(\.id)) }
        }
        let popoverIsOpen = panelHost?.isOpen ?? false
        let rising = results.filter { $0.after > $0.before }.map(\.name)
        UserNotifier.log.debug("""
        Background fetch: \(results.count) repositories, more incoming in \(rising, privacy: .public); \
        setting \(self.settings.notifiesAboutNewCommits), popover open \(popoverIsOpen)
        """)
        guard let notification = NotificationPolicy.notification(
            for: results,
            isEnabled: settings.notifiesAboutNewCommits,
            popoverIsOpen: popoverIsOpen
        ) else { return }
        Task { await notifier.post(notification) }
    }

    /// A click on a notification: the popover, at the repository's incoming commits.
    func show(_ click: UserNotifier.Click) {
        guard let model = popoverModel, let panelHost else { return }
        switch click {
        case let .repository(id):
            guard model.items.contains(where: { $0.id == id }) else {
                pendingClick = click // still loading; shown once the list is there
                panelHost.open()
                return
            }
            model.showIncoming(id)
        case .repositoriesToPull:
            model.showRepositoriesToPull()
        }
        settingsWindow?.close()
        panelHost.open()
    }

    func showPendingClick() {
        guard let click = pendingClick else { return }
        pendingClick = nil
        show(click)
    }
}
