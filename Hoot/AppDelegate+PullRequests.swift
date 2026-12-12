import AppKit
import HootCore
import HootFeatures

extension AppDelegate {
    // MARK: - Pull request status (Phase 20)

    /// Pull request status (Phase 20), off until an account is added in Settings → Accounts.
    /// Demo runs never touch your Keychain or `gh`; `-HootDemoPullRequests` answers from fixtures.
    func makePullRequests(_ store: RepositoryStore) -> PullRequestStore {
        #if DEBUG
            if UserDefaults.standard.string(forKey: "HootDemo") != nil {
                if ProcessInfo.processInfo.arguments.contains("-HootDemoPullRequests") {
                    return DemoForge.store(for: store)
                }
                let offline = PullRequestStore(repositories: store, client: DemoForge.Client(), tokens: DemoForge.offlineTokens)
                offline.accounts = settings.forgeAccounts
                offline.ssh = DemoForge.ssh
                return offline
            }
        #endif
        let pullRequests = PullRequestStore(repositories: store)
        pullRequests.accounts = settings.forgeAccounts
        return pullRequests
    }

    /// The popover opened before the repositories had loaded (at launch), so its pull request
    /// refresh found none: ask now.
    func refreshPullRequestsIfOpen() {
        guard panelHost?.isOpen == true, let model = popoverModel, let pullRequests = model.pullRequests else { return }
        Task { await pullRequests.refresh(model.items.map(\.id)) }
    }

    /// Settings → Accounts changed: ask again for every repository with the new accounts.
    func accountsChanged() {
        guard let pullRequests = popoverModel?.pullRequests, let store = popoverModel?.store else { return }
        pullRequests.accounts = settings.forgeAccounts
        Task { await pullRequests.refresh(store.items.map(\.id)) }
    }

    func showSettings(_ pane: SettingsPane) {
        showSettings()
        if let settingsWindow {
            SettingsWindow.show(pane, in: settingsWindow)
        }
    }
}
