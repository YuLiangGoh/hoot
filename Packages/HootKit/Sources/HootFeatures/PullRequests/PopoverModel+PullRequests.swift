import Foundation
import HootCore
import HootDesign

/// Pull request status in the popover (Phase 20): the expanded row's badge, the collapsed row's
/// failing-checks glyph, and Open / Create Pull Request in the menus.
public extension PopoverModel {
    func pullRequestStatus(_ id: UUID) -> PullRequestStore.Status? {
        pullRequests?.status(for: id)
    }

    func pullRequestBadge(_ id: UUID) -> PullRequestBadgeModel? {
        PullRequestPresentation.badge(pullRequestStatus(id))
    }

    func pullRequestMenuAction(_ id: UUID) -> PullRequestPresentation.MenuAction? {
        PullRequestPresentation.menuAction(pullRequestStatus(id))
    }

    /// The badge's click: the pull request in the browser, or Settings → Accounts when its status
    /// couldn't be read.
    func openPullRequest(_ id: UUID) {
        if let action = pullRequestMenuAction(id), case .open = action {
            launcher.openURL(action.url)
        } else if pullRequestStatus(id)?.error != nil {
            host?.openSettings(showing: .accounts)
        }
    }

    /// Open Pull Request or Create Pull Request… from a menu.
    func performPullRequestAction(_ id: UUID) {
        guard let action = pullRequestMenuAction(id) else { return }
        launcher.openURL(action.url)
    }

    /// Asks again about one repository (its branch changed, or it was expanded), at most once a minute.
    func refreshPullRequest(_ id: UUID) async {
        await pullRequests?.refresh([id])
    }

    /// On popover open: every repository, top of the list first, at most once a minute each.
    internal func refreshPullRequestsOnOpen() {
        guard let pullRequests, !pullRequests.enabledAccounts.isEmpty, let store else { return }
        let visible = store.visibleItems.map(\.id)
        let ids = visible + store.items.map(\.id).filter { !visible.contains($0) }
        Task { await pullRequests.refresh(ids) }
    }
}
