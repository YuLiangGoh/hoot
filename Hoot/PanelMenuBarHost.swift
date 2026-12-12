import AppKit
import HootCore
import HootDesign
import HootFeatures
import SwiftUI

/// The menu bar item: an `NSStatusItem` that shows a borderless `NSPanel` hosting SwiftUI.
///
/// Chosen over SwiftUI `MenuBarExtra` in Phase 0 (Spike A): `MenuBarExtra` can't be opened
/// from code, which the global hotkey needs, and gives no control over focus, Esc or sizing.
@MainActor
final class PanelMenuBarHost: NSObject {
    private(set) var model: PopoverModel
    let settings: AppSettings
    private let onOpenSettings: () -> Void
    /// Opens Settings at a pane (a pull request badge opens Accounts).
    var onOpenSettingsPane: ((SettingsPane) -> Void)?
    private let onOpenGraph: (UUID, String?) -> Void
    private let owlMenu: OwlMenu
    private let statusItem: NSStatusItem
    let panel: PopoverPanel
    /// Diffs and commit detail, beside the popover (`PanelMenuBarHost+SidePanel`).
    let sidePanel = SidePanel()
    private var resignObservers: [NSObjectProtocol] = []
    /// While a picker or confirmation is up, the panel loses key status but must stay open.
    private var isPresentingModal = false
    /// Set while Hoot itself moves focus between the popover and the side panel.
    var isMovingFocus = false
    /// Clicking the owl while the popover is open first takes key status from the panel, which closes
    /// it, and then delivers the click. Without this, that click would open it again at once.
    private var closedOnResignAt: Date?
    /// Redraws the owl about 15 times a second while an action runs.
    private var animationTimer: Timer?
    private var animatingActivity: OwlActivity?

    init(
        model: PopoverModel,
        settings: AppSettings,
        updates: UpdateChecker,
        onOpenSettings: @escaping () -> Void,
        onOpenGraph: @escaping (UUID, String?) -> Void = { _, _ in }
    ) {
        self.model = model
        self.settings = settings
        owlMenu = OwlMenu(updates: updates, onOpenSettings: onOpenSettings)
        self.onOpenSettings = onOpenSettings
        self.onOpenGraph = onOpenGraph
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        panel = PopoverPanel()
        super.init()

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusItemClicked)
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
            button.imagePosition = .imageLeading
            button.setAccessibilityIdentifier("hoot-status-item")
        }
        install(model)
        // Clicking anywhere outside the popover and its side panel closes them, like a menu.
        resignObservers = [false, true].map { isSidePanel in
            NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification, object: isSidePanel ? sidePanel : panel, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let window: NSWindow = isSidePanel ? self.sidePanel : self.panel
                    guard !self.isPresentingModal, !self.focusStaysInHoot(leaving: window) else { return }
                    self.close()
                    self.closedOnResignAt = .now
                }
            }
        }
        sidePanel.onEscape = { [weak self] in
            // From a commit's file back to the commit first, then closed.
            // `self.model`: the model can be replaced after launch (`replaceModel`).
            guard let self, !self.model.handleSidePanelEscape() else { return }
            closeSidePanel(returningFocus: true)
        }
        panel.onGlassResize = { [weak self] in self?.placeSidePanel() }
    }

    /// Swaps in a model backed by another store: debug fixtures, or Git found after launch.
    func replaceModel(_ model: PopoverModel) {
        let wasOpen = isOpen
        closeSidePanel()
        self.model = model
        install(model)
        if wasOpen {
            panel.makeKeyAndOrderFront(nil)
            model.popoverDidOpen()
        }
    }

    private func install(_ model: PopoverModel) {
        panel.setContent(PopoverRootView(model: model, settings: settings) { [weak self] height in
            // Resizing the window from inside SwiftUI's layout pass can leave it laid out for the old size.
            DispatchQueue.main.async { self?.panel.contentHeightDidChange(height) }
        })
        panel.onEscape = { [weak self] in
            guard let self, !self.model.handleSidePanelEscape(), !closeSidePanel() else { return }
            if !self.model.handleEscape() {
                close()
            }
        }
        observeMenuBarState()
    }

    // MARK: - Menu bar icon

    /// Redraws the owl whenever the aggregate state, the count or the Settings choice changes (R8).
    private func observeMenuBarState() {
        let model = model
        let settings = settings
        let state = withObservationTracking {
            (model.owlState, model.changedFileCount, settings.showsChangeCount, model.menuBarActivity)
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.model === model else { return }
                self.observeMenuBarState()
            }
        }
        updateStatusItem(owl: state.0, count: state.1, showsCount: state.2)
        animate(state.3)
    }

    /// While a pull, push, commit or discard runs, the owl acts it out in the menu bar; then it goes
    /// back to showing the state. Under Reduce Motion it holds the activity's still pose.
    private func animate(_ activity: OwlActivity?) {
        animationTimer?.invalidate()
        animationTimer = nil
        animatingActivity = activity
        guard activity != nil else { return } // updateStatusItem has drawn the state
        drawAnimationFrame()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let timer = Timer(timeInterval: 1.0 / 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.drawAnimationFrame() }
        }
        RunLoop.main.add(timer, forMode: .common)
        animationTimer = timer
    }

    private func drawAnimationFrame() {
        guard let activity = animatingActivity else { return }
        statusItem.button?.image = OwlIcon.menuBarImage(
            activity, at: Date.timeIntervalSinceReferenceDate,
            animated: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        )
    }

    private func updateStatusItem(owl: OwlState, count: Int, showsCount: Bool) {
        guard let button = statusItem.button else { return }
        let image = OwlIcon.menuBarImage(owl)
        image.isTemplate = owl != .error
        button.image = image
        button.title = showsCount && count > 0 ? String(count) : ""
        button.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        button.setAccessibilityLabel(OverviewPresentation.menuBarLabel(
            MenuBarSummary(state: .clean, changedFileCount: count), state: owl
        ))
    }

    // MARK: - Opening and closing

    var isOpen: Bool {
        panel.isVisible
    }

    /// The display in use: the popover's while it's open, else the one with the pointer.
    var activeScreen: NSScreen? {
        if isOpen, let screen = panel.screen {
            return screen
        }
        return NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
    }

    func toggle() {
        if isOpen {
            close()
        } else {
            open()
        }
    }

    func open() {
        #if DEBUG
            let opened = PerformanceProbe.shared?.popoverWillOpen(panel)
            defer { opened?() }
        #endif
        panel.layoutToFit()
        let anchor = statusItemFrame()
        let screen = anchor.flatMap { frame in NSScreen.screens.first { $0.frame.intersects(frame) } }
            ?? NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
            ?? NSScreen.main
        guard let screen else { return }
        let origin = PopoverPlacement.origin(size: panel.frame.size, anchor: anchor, visibleFrame: screen.visibleFrame)
        statusItem.button?.highlight(anchor != nil)
        panel.appear(at: origin)
        model.popoverDidOpen()
    }

    /// The menu bar icon's frame on screen, or `nil` if macOS is hiding it
    /// (for example behind the notch when the menu bar is full).
    func statusItemFrame() -> NSRect? {
        guard let button = statusItem.button, let window = button.window, let screen = window.screen else { return nil }
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        let isOnScreen = window.isVisible && window.occlusionState.contains(.visible)
        return PopoverPlacement.isUsableAnchor(window.frame, isOnScreen: isOnScreen, screenFrame: screen.frame) ? frame : nil
    }

    func close() {
        guard panel.isVisible else { return }
        closeSidePanel()
        panel.orderOut(nil)
        statusItem.button?.highlight(false)
        model.popoverDidClose()
    }

    @objc private func statusItemClicked() {
        // Right-click (or Control-click) shows the menu: Settings, updates and Quit.
        if let event = NSApp.currentEvent,
           event.type == .rightMouseDown || event.modifierFlags.contains(.control)
        {
            showMenu()
            return
        }
        if !isOpen, let closedOnResignAt, Date.now.timeIntervalSince(closedOnResignAt) < 0.3 {
            self.closedOnResignAt = nil
            return
        }
        toggle()
    }

    /// The owl's menu, below the owl.
    private func showMenu() {
        close()
        if let button = statusItem.button {
            owlMenu.show(below: button)
        }
    }

    /// Runs an app-modal picker or alert above the popover, keeping the popover open behind it.
    private func presentModal<T>(_ body: () -> T) -> T {
        isPresentingModal = true
        // The popover is a non-activating panel, so Hoot is usually not the active app here. The
        // cooperative `activate()` would leave the picker behind the app in front; a picker the user
        // asked for must come forward. The popover also drops below the picker's modal level.
        NSApp.activate(ignoringOtherApps: true)
        panel.level = .floating
        sidePanel.level = .floating
        let result = body()
        panel.level = .popUpMenu
        sidePanel.level = .popUpMenu
        isPresentingModal = false
        if isOpen {
            panel.makeKeyAndOrderFront(nil)
        }
        return result
    }
}

extension PanelMenuBarHost: PopoverHost {
    func openSettings() {
        onOpenSettings()
    }

    func openSettings(showing pane: SettingsPane) {
        if let onOpenSettingsPane {
            onOpenSettingsPane(pane)
        } else {
            onOpenSettings()
        }
    }

    func openGraph(for repositoryID: UUID, selecting commitHash: String?) {
        onOpenGraph(repositoryID, commitHash)
    }

    func chooseFolder(title: String, prompt: String, message: String) async -> URL? {
        presentModal {
            let picker = NSOpenPanel()
            picker.title = title
            picker.prompt = prompt
            picker.message = message
            picker.canChooseDirectories = true
            picker.canChooseFiles = false
            picker.allowsMultipleSelection = false
            picker.directoryURL = FileManager.default.homeDirectoryForCurrentUser
            return picker.runModal() == .OK ? picker.url : nil
        }
    }

    func confirmRemove(name: String) async -> Bool {
        presentModal {
            let alert = NSAlert()
            alert.messageText = "Remove “\(name)” from Hoot?"
            alert.informativeText = "Hoot stops watching it. The folder and its Git data stay on your Mac, untouched."
            alert.addButton(withTitle: "Remove")
            alert.addButton(withTitle: "Cancel")
            alert.buttons.first?.hasDestructiveAction = true
            return alert.runModal() == .alertFirstButtonReturn
        }
    }

    func confirmDiscard(path: String, movesToTrash: Bool) async -> Bool {
        presentModal {
            let name = (path as NSString).lastPathComponent
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Discard changes to “\(name)”?"
            alert.informativeText = movesToTrash
                ? "\(path) isn’t committed yet, so it moves to the Trash. You can put it back from there."
                : "\(path) goes back to its last committed version. Your changes to it can’t be recovered."
            alert.addButton(withTitle: movesToTrash ? "Move to Trash" : "Discard Changes")
            alert.addButton(withTitle: "Cancel")
            alert.buttons.first?.hasDestructiveAction = true
            return alert.runModal() == .alertFirstButtonReturn
        }
    }

    func setSidePanel(_ content: SidePanelContent?) {
        switch content {
        case .diff?: showSidePanel(SidePanelView(model: model, settings: settings), label: "Diff")
        case .commit?: showSidePanel(SidePanelView(model: model, settings: settings), label: "Commit")
        case .stash?: showSidePanel(SidePanelView(model: model, settings: settings), label: "Stash")
        case nil: closeSidePanel()
        }
    }

    var isSidePanelFocused: Bool {
        sidePanel.isVisible && sidePanel.isKeyWindow
    }

    func confirmRevert(subject: String) async -> Bool {
        presentModal {
            let alert = NSAlert()
            alert.messageText = "Revert this commit?"
            alert.informativeText = "Revert creates a new commit that undoes “\(subject)”. Nothing is pushed."
            alert.addButton(withTitle: "Revert")
            alert.addButton(withTitle: "Cancel")
            return alert.runModal() == .alertFirstButtonReturn
        }
    }

    func promptStashMessage() async -> String? {
        presentModal {
            let alert = NSAlert()
            alert.messageText = "Stash changes?"
            alert.informativeText = "Tracked and untracked changes are saved to the stash list and your working tree is cleaned."
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
            field.placeholderString = "Optional message"
            field.setAccessibilityIdentifier("stash-message-field")
            alert.accessoryView = field
            alert.addButton(withTitle: "Stash")
            alert.addButton(withTitle: "Cancel")
            alert.window.initialFirstResponder = field
            return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
        }
    }

    func confirmAbortMerge(branch: String) async -> Bool {
        presentModal {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Abort the merge?"
            alert.informativeText = "\(branch) goes back to how it was before the merge. "
                + "Conflicts you’ve resolved so far are lost; other uncommitted changes are kept."
            alert.addButton(withTitle: "Abort Merge")
            alert.addButton(withTitle: "Cancel")
            alert.buttons.first?.hasDestructiveAction = true
            return alert.runModal() == .alertFirstButtonReturn
        }
    }

    func confirmDropStash(message: String) async -> Bool {
        presentModal {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Drop this stash?"
            alert.informativeText = "“\(message)” is permanently removed and can’t be recovered."
            alert.addButton(withTitle: "Drop Stash")
            alert.addButton(withTitle: "Cancel")
            alert.buttons.first?.hasDestructiveAction = true
            return alert.runModal() == .alertFirstButtonReturn
        }
    }
}
