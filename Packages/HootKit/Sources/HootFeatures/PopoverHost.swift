import Foundation

/// A pane of the Settings window, for opening it at the right place.
public enum SettingsPane: String, Sendable {
    case general = "General"
    case appearance = "Appearance"
    case repositories = "Repositories"
    case gitAndRefresh = "Git & Refresh"
    case accounts = "Accounts"
    case commitMessages = "Commit Messages"
}

/// What the popover asks of the app around it: windows, pickers and confirmations.
@MainActor
public protocol PopoverHost: AnyObject {
    func openSettings()
    /// Opens Settings at `pane` (Settings → Accounts from a pull request badge, Phase 20).
    func openSettings(showing pane: SettingsPane)
    /// A folder picker. `nil` if cancelled.
    func chooseFolder(title: String, prompt: String, message: String) async -> URL?
    /// Asks before removing a repository from Hoot. `true` to remove.
    func confirmRemove(name: String) async -> Bool
    /// Asks before discarding a file's changes (spec 10.4). `movesToTrash` for files Git doesn't
    /// have a committed copy of: they go to the Trash instead of being restored.
    func confirmDiscard(path: String, movesToTrash: Bool) async -> Bool
    /// Shows the side panel with `openDiff` or `openCommit` in it, swaps what it shows, or hides it (`nil`).
    func setSidePanel(_ content: SidePanelContent?)
    /// Gives keyboard focus to the side panel (Tab into the diff), or back to the popover (⇧Tab).
    func focusSidePanel(_ focused: Bool)
    /// Whether the side panel has keyboard focus.
    var isSidePanelFocused: Bool { get }
    /// Asks before reverting a commit (Phase 12). `true` to revert.
    func confirmRevert(subject: String) async -> Bool
    /// Prompts for an optional message before stashing changes (Phase 15). `nil` if cancelled.
    func promptStashMessage() async -> String?
    /// Asks before dropping a stash (Phase 15). `true` to drop.
    func confirmDropStash(message: String) async -> Bool
    /// Opens (or brings forward) the full graph window for `repositoryID` (Phase 19).
    func openGraph(for repositoryID: UUID, selecting commitHash: String?)
    /// The side panel's content wants another width: a conflict's diff is always side by side (Phase 22).
    func sidePanelWidthChanged()
    /// Asks before Abort Merge… (Phase 22): it drops the resolutions made so far. `true` to abort.
    func confirmAbortMerge(branch: String) async -> Bool
}

public extension PopoverHost {
    func openSettings(showing _: SettingsPane) {
        openSettings()
    }

    func setSidePanel(_: SidePanelContent?) {}
    func focusSidePanel(_: Bool) {}
    var isSidePanelFocused: Bool {
        false
    }

    func confirmRevert(subject _: String) async -> Bool {
        false
    }

    func promptStashMessage() async -> String? {
        nil
    }

    func confirmDropStash(message _: String) async -> Bool {
        false
    }

    func openGraph(for _: UUID, selecting _: String?) {}

    func sidePanelWidthChanged() {}

    func confirmAbortMerge(branch _: String) async -> Bool {
        false
    }
}
