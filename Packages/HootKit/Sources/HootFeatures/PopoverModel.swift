import Foundation
import HootCore
import Observation

/// State and actions for the popover.
@MainActor
@Observable
public final class PopoverModel {
    public var searchText = ""
    public private(set) var gitSummary = "Checking Git…"
    public private(set) var isRefreshing = false
    /// Incremented each time the popover opens, so the view can focus the search field.
    public private(set) var openCount = 0

    @ObservationIgnored private let onOpenSettings: () -> Void

    public init(onOpenSettings: @escaping () -> Void) {
        self.onOpenSettings = onOpenSettings
    }

    public func refresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        Task {
            let environment = await GitEnvironment.detect()
            gitSummary = environment.summary
            isRefreshing = false
        }
    }

    public func openSettings() {
        onOpenSettings()
    }

    public func popoverDidOpen() {
        openCount += 1
    }

    /// Esc handling. Returns `true` when Esc was consumed (search cleared) and the popover should stay open.
    public func handleEscape() -> Bool {
        guard searchText.isEmpty else {
            searchText = ""
            return true
        }
        return false
    }
}
