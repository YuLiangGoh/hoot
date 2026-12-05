import AppKit
import SwiftUI

/// The Settings window (spec 9): General, Appearance, Repositories, Git & Refresh, as toolbar tabs
/// like other Mac apps' settings. A plain window the app owns (Phase 0 decision).
@MainActor
public enum SettingsWindow {
    public static let width: CGFloat = 520

    public static func make(model: PopoverModel, settings: AppSettings, loginItem: LoginItem) -> NSWindow {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        tabs.canPropagateSelectedChildViewControllerTitle = true
        add("General", "gearshape", GeneralPane(model: model, settings: settings, loginItem: loginItem), to: tabs)
        add("Appearance", "circle.lefthalf.filled", AppearancePane(settings: settings), to: tabs)
        add("Repositories", "folder", RepositoriesPane(model: model), to: tabs)
        add("Git & Refresh", "arrow.triangle.2.circlepath", GitRefreshPane(model: model, settings: settings), to: tabs)

        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.identifier = NSUserInterfaceItemIdentifier("settings-window")
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .preference
        window.center()
        return window
    }

    private static func add(_ title: String, _ symbol: String, _ pane: some View, to tabs: NSTabViewController) {
        let host = NSHostingController(rootView: pane
            .scrollDisabled(true)
            .frame(width: width)
            .fixedSize(horizontal: false, vertical: true))
        host.sizingOptions = .preferredContentSize
        host.title = title
        let item = NSTabViewItem(viewController: host)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        item.identifier = title
        tabs.addTabViewItem(item)
    }
}
