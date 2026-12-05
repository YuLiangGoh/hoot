import Foundation
import ServiceManagement

/// Whether Hoot opens at login (spec 9.1).
public enum LoginItemStatus: Equatable, Sendable {
    case enabled
    case disabled
    /// Registered, but macOS is waiting for the user to allow it in System Settings → Login Items.
    case requiresApproval
}

/// Launch at login, behind a protocol so tests and UI tests never register a real login item.
@MainActor
public protocol LoginItem: AnyObject {
    var status: LoginItemStatus { get }
    func setEnabled(_ enabled: Bool) throws
    func openSystemSettings()
}

/// The app itself as a login item, through `SMAppService` (macOS 13+).
@MainActor
public final class AppLoginItem: LoginItem {
    public init() {}

    public var status: LoginItemStatus {
        switch SMAppService.mainApp.status {
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        default: .disabled
        }
    }

    public func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    public func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

/// Remembers the choice without telling macOS. For tests and UI tests.
@MainActor
public final class InMemoryLoginItem: LoginItem {
    public private(set) var status: LoginItemStatus = .disabled
    public var failure: Error?

    public init() {}

    public func setEnabled(_ enabled: Bool) throws {
        if let failure {
            throw failure
        }
        status = enabled ? .enabled : .disabled
    }

    public func openSystemSettings() {}
}
