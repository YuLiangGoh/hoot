import HootDesign
import SwiftUI

/// Until the real Settings window (Phase 7): a way to add repositories once the list isn't empty.
public struct SettingsPlaceholderView: View {
    let model: PopoverModel

    public init(model: PopoverModel) {
        self.model = model
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Settings")
                .font(.title2.weight(.semibold))
            Text("General, Appearance, Repositories and Git & Refresh arrive in Phase 7.")
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button("Scan Folder…", action: model.scanFolder)
                Button("Add Repository…", action: model.addRepository)
            }
            .padding(.top, 8)
        }
        .padding(24)
        .frame(width: 480, alignment: .leading)
    }
}
