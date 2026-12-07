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
    private var model: PopoverModel
    private let settings: AppSettings
    private let onOpenSettings: () -> Void
    private let owlMenu: OwlMenu
    private let statusItem: NSStatusItem
    private let panel: PopoverPanel
    private var resignObserver: NSObjectProtocol?
    /// While a picker or confirmation is up, the panel loses key status but must stay open.
    private var isPresentingModal = false
    /// Clicking the owl while the popover is open first takes key status from the panel, which closes
    /// it, and then delivers the click. Without this, that click would open it again at once.
    private var closedOnResignAt: Date?
    /// Redraws the owl about 15 times a second while an action runs.
    private var animationTimer: Timer?
    private var animatingActivity: OwlActivity?

    init(model: PopoverModel, settings: AppSettings, updates: UpdateChecker, onOpenSettings: @escaping () -> Void) {
        self.model = model
        self.settings = settings
        owlMenu = OwlMenu(updates: updates, onOpenSettings: onOpenSettings)
        self.onOpenSettings = onOpenSettings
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
        // Clicking anywhere outside the panel closes it, like a menu.
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: panel, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isPresentingModal else { return }
                self.close()
                self.closedOnResignAt = .now
            }
        }
    }

    /// Swaps in a model backed by another store: debug fixtures, or Git found after launch.
    func replaceModel(_ model: PopoverModel) {
        let wasOpen = isOpen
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
            guard let self else { return }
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
        panel.setFrameOrigin(origin)
        statusItem.button?.highlight(anchor != nil)
        panel.makeKeyAndOrderFront(nil)
        model.popoverDidOpen()
    }

    /// The menu bar icon's frame on screen, or `nil` if macOS is hiding it
    /// (for example behind the notch when the menu bar is full).
    private func statusItemFrame() -> NSRect? {
        guard let button = statusItem.button, let window = button.window, let screen = window.screen else { return nil }
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        let isOnScreen = window.isVisible && window.occlusionState.contains(.visible)
        return PopoverPlacement.isUsableAnchor(window.frame, isOnScreen: isOnScreen, screenFrame: screen.frame) ? frame : nil
    }

    func close() {
        guard panel.isVisible else { return }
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
        let result = body()
        panel.level = .popUpMenu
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
}

/// A borderless panel that can take keyboard focus (for the search field)
/// without activating the app, like a menu.
///
/// The window and the SwiftUI view in it are always the popover's maximum height, and never resize.
/// The content is drawn at the top; only the glass behind it is sized to the content, and the rest
/// of the window is fully transparent, so clicks there go to whatever is underneath.
///
/// Resizing the window, or the SwiftUI view, while the popover shows made everything jump: the old
/// drawing stays pinned to the bottom edge until SwiftUI redraws, so for a frame or two the header
/// moved by the change in height.
final class PopoverPanel: NSPanel {
    var onEscape: (() -> Void)?
    private var hostingView: NSView?
    /// The glass behind the content, sized to it.
    private var backdropView: NSView?
    /// The height SwiftUI last reported. SwiftUI reports only changes, so a popover whose content
    /// never changes after launch (no repositories yet) must reuse it each time it opens.
    private var contentHeight: CGFloat?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: HootSize.popoverWidth, height: HootSize.popoverMaxHeight),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        isFloatingPanel = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        hidesOnDeactivate = false
        isMovable = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        animationBehavior = .utilityWindow
        identifier = NSUserInterfaceItemIdentifier("hoot-popover")
        setAccessibilityLabel("Hoot")
    }

    override var canBecomeKey: Bool {
        true
    }

    override var canBecomeMain: Bool {
        false
    }

    override func cancelOperation(_: Any?) {
        onEscape?()
    }

    func setContent(_ view: some View) {
        let hosting = LayoutHostingView(rootView: view)
        // Always the panel's full height, never resized: the content is drawn at its top, with its
        // own tint and rounded corners, and the rest stays clear. See the type's comment.
        hosting.sizingOptions = []
        hosting.frame = NSRect(x: 0, y: 0, width: HootSize.popoverWidth, height: HootSize.popoverMaxHeight)
        let backdrop = Self.backdrop()
        backdrop.frame = NSRect(x: 0, y: 0, width: HootSize.popoverWidth, height: contentHeight ?? 200)
        let container = TopDownView(frame: hosting.frame)
        container.addSubview(backdrop)
        container.addSubview(hosting)
        // Layout only: VoiceOver goes from the panel straight to the content.
        container.setAccessibilityElement(false)
        contentView = container
        hostingView = hosting
        backdropView = backdrop
    }

    /// One translucent layer behind the content, as the design system requires: Liquid Glass on
    /// macOS 26, the popover material before it. Both turn opaque under Reduce Transparency.
    private static func backdrop() -> NSView {
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = HootGlass.panelRadius
            return glass
        }
        let material = NSVisualEffectView()
        material.material = .popover
        material.blendingMode = .behindWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.cornerRadius = HootGlass.panelRadius
        material.layer?.cornerCurve = .continuous
        material.layer?.masksToBounds = true
        return material
    }

    /// Sizes the glass to its SwiftUI content before the panel opens.
    func layoutToFit() {
        guard let hostingView else { return }
        hostingView.layoutSubtreeIfNeeded()
        if let contentHeight {
            setHeight(contentHeight)
        }
    }

    func contentHeightDidChange(_ height: CGFloat) {
        contentHeight = height
        setHeight(height)
    }

    /// Sizes the glass to the content, top edge fixed. The window keeps its size.
    func setHeight(_ height: CGFloat) {
        guard let backdropView else { return }
        let height = min(max(height, 1).rounded(.up), HootSize.popoverMaxHeight)
        guard abs(backdropView.frame.height - height) > 0.5 else { return }
        backdropView.frame = NSRect(x: 0, y: 0, width: HootSize.popoverWidth, height: height)
        // The window's shadow follows what's drawn, so it has to be worked out again.
        invalidateShadow()
    }
}

/// Lays out from the top, so the glass stays under the menu bar whatever its height.
private final class TopDownView: NSView {
    override var isFlipped: Bool {
        true
    }
}
