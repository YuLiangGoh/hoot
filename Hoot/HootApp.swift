import HootCore
import HootFeatures
import SwiftUI

@main
struct HootApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // Spike A, option "extra": SwiftUI MenuBarExtra. Only inserted when selected.
        MenuBarExtra(isInserted: .constant(appDelegate.hostKind == .extra)) {
            PopoverRootView(model: appDelegate.popoverModel)
                .onAppear { appDelegate.popoverModel.popoverDidOpen() }
        } label: {
            Image(systemName: "bird")
                .accessibilityLabel("Hoot")
        }
        .menuBarExtraStyle(.window)
    }
}
