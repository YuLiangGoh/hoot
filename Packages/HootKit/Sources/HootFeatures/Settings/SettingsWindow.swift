import AppKit
import HootCore
import HootDesign
import SwiftUI

/// The Settings window (spec 9): General, Appearance, Repositories, Git & Refresh, as toolbar tabs
/// like other Mac apps' settings. A plain window the app owns (Phase 0 decision).
///
/// Like the popover, it's glass with a tint, and follows Settings → Appearance → Transparency as
/// the slider moves.
@MainActor
public enum SettingsWindow {
    public static let width: CGFloat = 520

    public static func make(
        model: PopoverModel,
        settings: AppSettings,
        loginItem: LoginItem,
        updates: UpdateChecker,
        notifications: NotificationPermissions
    ) -> NSWindow {
        let general = GeneralPane(
            model: model,
            settings: settings,
            loginItem: loginItem,
            updates: updates,
            notifications: notifications
        )
        let tabs = SettingsTabsController(panes: [
            pane("General", "gearshape", general),
            pane("Appearance", "circle.lefthalf.filled", AppearancePane(settings: settings)),
            pane("Repositories", "folder", RepositoriesPane(model: model, settings: settings), scrolls: true),
            pane("Git & Refresh", "arrow.triangle.2.circlepath", GitRefreshPane(model: model, settings: settings)),
            pane(
                "Accounts",
                "person.crop.circle",
                AccountsPane(settings: settings, pullRequests: model.pullRequests, repositories: model.store),
                scrolls: true
            ),
        ])

        let window = NSWindow(contentViewController: tabs)
        // The desktop blurred behind the whole window, title bar and toolbar included, with the tint
        // over it; the panes draw no background of their own. Both go in the window's frame view, under
        // everything.
        window.isOpaque = false
        window.backgroundColor = .clear
        // Otherwise the title bar draws its own material over the tint.
        window.titlebarAppearsTransparent = true
        if let frame = window.contentView?.superview {
            let backdrop = NSVisualEffectView(frame: frame.bounds)
            backdrop.material = .popover
            backdrop.blendingMode = .behindWindow
            backdrop.state = .active
            backdrop.autoresizingMask = [.width, .height]
            let tint = LayoutHostingView(rootView: WindowTint(settings: settings))
            tint.frame = backdrop.bounds
            tint.autoresizingMask = [.width, .height]
            backdrop.addSubview(tint)
            // Decoration: hidden from VoiceOver.
            backdrop.setAccessibilityElement(false)
            frame.addSubview(backdrop, positioned: .below, relativeTo: nil)
        }
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.identifier = NSUserInterfaceItemIdentifier("settings-window")
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .preference
        tabs.install(in: window)
        window.center()
        return window
    }

    /// Switches an open Settings window to `pane`.
    public static func show(_ pane: SettingsPane, in window: NSWindow) {
        (window.contentViewController as? SettingsTabsController)?.select(title: pane.rawValue)
    }

    /// `scrolls`: whether scrolling stays on inside the pane. The forms fit their pane, so it's off
    /// for them; a child can't turn it back on, so the Repositories list needs the pane to leave it on.
    private static func pane(
        _ title: String,
        _ symbol: String,
        _ pane: some View,
        scrolls: Bool = false
    ) -> SettingsTabsController.Pane {
        let host = NSHostingController(rootView: pane
            // The window's tint shows through: see `WindowTint`.
            .scrollContentBackground(.hidden)
            .scrollDisabled(!scrolls)
            .frame(width: width)
            .fixedSize(horizontal: false, vertical: true))
        host.sizingOptions = .preferredContentSize
        host.title = title
        // VoiceOver names the pane after its tab.
        host.view.setAccessibilityLabel(title)
        return SettingsTabsController.Pane(title: title, symbol: symbol, controller: host)
    }
}

/// The tint over the whole Settings window, following the transparency setting live.
private struct WindowTint: View {
    let settings: AppSettings

    var body: some View {
        Color.clear.hootPanelGround(transparency: settings.transparency)
            // Under the title bar and toolbar too, which are SwiftUI's safe area here.
            .ignoresSafeArea()
    }
}

/// Toolbar tabs that switch panes the way other Mac apps' settings do: the old pane fades out where it
/// is, the new one fades in, and the window grows or shrinks to fit in the same animation, its top
/// edge fixed. Every pane is pinned to the top of the window, so nothing slides or jumps. A pane that
/// changes height while it's showing (a repository added, say) animates the window too.
///
/// `NSTabViewController` can't do this: it sizes the new pane at once, pinned to the bottom of the
/// window, and snaps the window to fit a moment later.
private final class SettingsTabsController: NSViewController, NSToolbarDelegate {
    struct Pane {
        let title: String
        let symbol: String
        let controller: NSViewController
        var id: NSToolbarItem.Identifier {
            NSToolbarItem.Identifier(title)
        }
    }

    private let panes: [Pane]
    private var selected: Int?

    init(panes: [Pane]) {
        self.panes = panes
        super.init(nibName: nil, bundle: nil)
        for pane in panes {
            addChild(pane.controller)
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: SettingsWindow.width, height: 1))
        // Layout only: VoiceOver goes from the window straight to the pane.
        view.setAccessibilityElement(false)
    }

    /// Adds the tabs to `window`'s toolbar and shows the first pane.
    func install(in window: NSWindow) {
        let toolbar = NSToolbar(identifier: "settings-tabs")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        select(0, animated: false)
    }

    // MARK: Switching

    func select(title: String) {
        guard let index = panes.firstIndex(where: { $0.title == title }) else { return }
        select(index, animated: view.window?.isVisible == true)
    }

    private func select(_ index: Int, animated: Bool) {
        guard index != selected, let window = view.window else { return }
        let old = selected.map { panes[$0].controller.view }
        let pane = panes[index]
        selected = index
        window.toolbar?.selectedItemIdentifier = pane.id
        window.title = pane.title

        // Anything still fading out from a quick earlier switch goes now.
        for subview in view.subviews where subview !== old {
            subview.removeFromSuperview()
        }
        let new = pane.controller.view
        new.alphaValue = 1
        new.autoresizingMask = [.minYMargin] // keeps its distance from the top as the window resizes
        let height = new.fittingSize.height
        new.frame = NSRect(x: 0, y: view.bounds.height - height, width: SettingsWindow.width, height: height)
        view.addSubview(new)

        guard animated, let old, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            old?.removeFromSuperview()
            resizeWindow(toFit: height, animated: false)
            return
        }
        new.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = HootMotion.expand
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            new.animator().alphaValue = 1
            old.animator().alphaValue = 0
            resizeWindow(toFit: height, animated: true)
        } completionHandler: {
            MainActor.assumeIsolated {
                guard old.superview != nil, old !== self.selectedView else { return }
                old.removeFromSuperview()
                old.alphaValue = 1
            }
        }
    }

    private var selectedView: NSView? {
        selected.map { panes[$0].controller.view }
    }

    /// The showing pane grew or shrank, so the window follows it.
    override func preferredContentSizeDidChange(for viewController: NSViewController) {
        guard let selected, viewController === panes[selected].controller else { return }
        let pane = viewController.view
        let height = pane.fittingSize.height
        guard abs(height - pane.frame.height) > 0.5 else { return }
        pane.frame = NSRect(x: 0, y: pane.frame.maxY - height, width: SettingsWindow.width, height: height)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0 : HootMotion.expand
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            resizeWindow(toFit: height, animated: !reduceMotion)
        }
    }

    /// Resizes the window so its content is `height` tall, keeping its top edge where it is.
    private func resizeWindow(toFit height: CGFloat, animated: Bool) {
        guard let window = view.window, height > 0 else { return }
        var frame = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: SettingsWindow.width, height: height))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        guard frame != window.frame else { return }
        if animated {
            window.animator().setFrame(frame, display: true)
        } else {
            window.setFrame(frame, display: true)
        }
    }

    // MARK: NSToolbarDelegate

    func toolbarAllowedItemIdentifiers(_: NSToolbar) -> [NSToolbarItem.Identifier] {
        panes.map(\.id)
    }

    func toolbarDefaultItemIdentifiers(_: NSToolbar) -> [NSToolbarItem.Identifier] {
        panes.map(\.id)
    }

    func toolbarSelectableItemIdentifiers(_: NSToolbar) -> [NSToolbarItem.Identifier] {
        panes.map(\.id)
    }

    func toolbar(
        _: NSToolbar,
        itemForItemIdentifier identifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar _: Bool
    ) -> NSToolbarItem? {
        guard let index = panes.firstIndex(where: { $0.id == identifier }) else { return nil }
        let pane = panes[index]
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = pane.title
        item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: pane.title)
        item.tag = index
        item.target = self
        item.action = #selector(selectTab(_:))
        return item
    }

    @objc private func selectTab(_ sender: NSToolbarItem) {
        select(sender.tag, animated: true)
    }
}
