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
    /// Tests: the tallest a pane may show, standing in for a short screen
    /// (`-HootSettingsMaxHeight <points>` in Debug builds).
    @MainActor static var contentHeightLimit: CGFloat? = {
        #if DEBUG
            let limit = UserDefaults.standard.double(forKey: "HootSettingsMaxHeight")
            return limit > 0 ? limit : nil
        #else
            return nil
        #endif
    }()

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
            pane("Commit Messages", "sparkles", CommitMessagesPane(settings: settings, service: model.commitMessages)),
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
        let height = PaneHeight()
        let host = NSHostingController(
            rootView: pane
                // The window's tint shows through: see `WindowTint`.
                .scrollContentBackground(.hidden)
                .scrollDisabled(!scrolls)
                .frame(width: width)
                .fixedSize(horizontal: false, vertical: true)
                // The pane's own height, as it grows and shrinks: AppKit isn't told while the window is open.
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height.changed($0) }
        )
        host.sizingOptions = .preferredContentSize
        host.title = title
        // VoiceOver names the pane after its tab.
        host.view.setAccessibilityLabel(title)
        return SettingsTabsController.Pane(title: title, symbol: symbol, controller: host, height: height)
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
///
/// A pane taller than the screen allows (Commit Messages with Claude's key on a laptop) stops the
/// window at the screen's edge and scrolls inside it, as System Settings does. Before, macOS shrank the
/// window to fit the screen while the pane kept its full height, so its top slid under the toolbar.
private final class SettingsTabsController: NSViewController, NSToolbarDelegate {
    struct Pane {
        let title: String
        let symbol: String
        let controller: NSViewController
        let height: PaneHeight
        var id: NSToolbarItem.Identifier {
            NSToolbarItem.Identifier(title)
        }
    }

    private let panes: [Pane]
    private var selected: Int?
    /// Per pane: a transparent scroll view holding it, top-aligned. It only scrolls when the pane is
    /// taller than the window can be.
    private var containers: [Int: NSScrollView] = [:]

    init(panes: [Pane]) {
        self.panes = panes
        super.init(nibName: nil, bundle: nil)
        for pane in panes {
            addChild(pane.controller)
            pane.height.onChange = { [weak self, weak controller = pane.controller] in
                guard let controller else { return }
                self?.paneMayHaveResized(controller)
            }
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
        // A fresh scroll view each time: one put back into the window keeps no accessibility children,
        // so VoiceOver (and UI tests) would find the pane empty on a second visit.
        containers[index] = nil
        let new = container(index)
        new.alphaValue = 1
        new.autoresizingMask = [.minYMargin] // keeps its distance from the top as the window resizes
        let height = layOut(index, top: view.bounds.height)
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
        selected.map { container($0) }
    }

    private func container(_ index: Int) -> NSScrollView {
        if let container = containers[index] {
            return container
        }
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.verticalScrollElasticity = .none
        scroll.horizontalScrollElasticity = .none
        let document = TopAlignedView()
        document.addSubview(panes[index].controller.view)
        scroll.documentView = document
        containers[index] = scroll
        return scroll
    }

    /// Sizes pane `index` to its content, at most as tall as the window can be, with its top at `top`
    /// in this view. Returns the height shown.
    @discardableResult
    private func layOut(_ index: Int, top: CGFloat) -> CGFloat {
        let scroll = container(index)
        let pane = panes[index].controller.view
        let content = paneHeight(index)
        let shown = min(content, maxContentHeight)
        pane.frame = NSRect(x: 0, y: 0, width: SettingsWindow.width, height: content)
        scroll.documentView?.frame = pane.frame
        scroll.frame = NSRect(x: 0, y: top - shown, width: SettingsWindow.width, height: shown)
        return shown
    }

    /// The pane's content height as SwiftUI last reported it; AppKit's fitting size can still hold the
    /// old, taller height right after the pane shrinks.
    private func paneHeight(_ index: Int) -> CGFloat {
        panes[index].height.value ?? panes[index].controller.view.fittingSize.height
    }

    /// The tallest the window's content can be: the screen's visible height less the title bar and toolbar.
    private var maxContentHeight: CGFloat {
        if let limit = SettingsWindow.contentHeightLimit {
            return limit
        }
        guard let window = view.window, let screen = window.screen ?? NSScreen.main else { return .greatestFiniteMagnitude }
        let chrome = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: SettingsWindow.width, height: 0)).height
        return max(screen.visibleFrame.height - chrome, 200)
    }

    /// The showing pane grew or shrank, so the window follows it.
    override func preferredContentSizeDidChange(for viewController: NSViewController) {
        paneMayHaveResized(viewController)
    }

    /// Lays out again when the showing pane's content is no longer the height the scroll view holds.
    private func paneMayHaveResized(_ viewController: NSViewController) {
        guard let selected, viewController === panes[selected].controller else { return }
        let scroll = container(selected)
        let content = paneHeight(selected)
        // Compare with what the scroll view holds: SwiftUI has often resized the pane's own view by now.
        guard abs(content - (scroll.documentView?.frame.height ?? 0)) > 0.5 else { return }
        let height = layOut(selected, top: scroll.frame.maxY)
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
        // Off the bottom of the screen: move up just enough, as macOS does, rather than be cut short.
        if let visible = (window.screen ?? NSScreen.main)?.visibleFrame, frame.minY < visible.minY {
            frame.origin.y = min(visible.minY, visible.maxY - frame.height)
        }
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

/// Holds a pane in its scroll view from the top down.
private final class TopAlignedView: NSView {
    override var isFlipped: Bool {
        true
    }

    /// Layout only: VoiceOver goes from the scroll area straight to the pane.
    override func isAccessibilityElement() -> Bool {
        false
    }
}

/// Tells the Settings window when a pane's SwiftUI content changes height.
@MainActor
final class PaneHeight {
    var onChange: (() -> Void)?
    private(set) var value: CGFloat?

    func changed(_ height: CGFloat) {
        guard height != value else { return }
        value = height
        // Not in the middle of SwiftUI's update: the window resizes on the next turn of the run loop.
        DispatchQueue.main.async { [weak self] in
            self?.onChange?()
        }
    }
}
