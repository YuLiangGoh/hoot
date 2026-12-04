import Combine
import Foundation
import HootCore

/// State and actions for the Phase 0 popover.
///
/// Uses `ObservableObject` rather than `@Observable` because the deployment target is macOS 13.
@MainActor
public final class PopoverModel: ObservableObject {
    @Published public var searchText = ""
    @Published public private(set) var gitSummary = "Checking Git…"
    @Published public private(set) var isRefreshing = false

    public let hostLabel: String
    /// Fires when the popover opens, so the view can focus the search field.
    public let focusSearchRequests = PassthroughSubject<Void, Never>()

    private let onOpenSettings: () -> Void

    public init(hostKind: MenuBarHostKind, onOpenSettings: @escaping () -> Void) {
        hostLabel = "Host: \(hostKind.rawValue)"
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
        focusSearchRequests.send()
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
