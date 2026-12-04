import Foundation

/// Which AppKit/SwiftUI mechanism hosts the popover.
///
/// Phase 0 Spike A builds both so they can be compared side by side.
/// Switch with: `defaults write io.github.yulianggoh.hoot menuBarHost extra` (or `panel`), then relaunch.
/// The losing option is deleted at the end of Phase 0.
public enum MenuBarHostKind: String, CaseIterable, Sendable {
    /// `NSStatusItem` + a custom `NSPanel` hosting SwiftUI. Can be opened from code.
    case panel
    /// SwiftUI `MenuBarExtra` with `.window` style. No public API to open it from code.
    case extra

    public static let defaultsKey = "menuBarHost"

    public static func current(_ defaults: UserDefaults = .standard) -> MenuBarHostKind {
        defaults.string(forKey: defaultsKey).flatMap(MenuBarHostKind.init(rawValue:)) ?? .panel
    }
}
