import HootCore
import SwiftUI

/// Phase 0 Settings window content. Proves the window opens in front of other apps
/// from a menu-bar-only app. Real Settings arrive in Phase 7.
public struct SettingsPlaceholderView: View {
    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Settings")
                .font(.title2.weight(.semibold))
            Text("General, Appearance, Repositories and Git & Refresh arrive in Phase 7.")
                .foregroundStyle(.secondary)
            Text("Menu bar host: \(MenuBarHostKind.current().rawValue)")
                .font(.callout.monospaced())
                .foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(width: 480, alignment: .leading)
    }
}
