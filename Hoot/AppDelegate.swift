import AppKit
import HootCore
import HootDesign
import HootFeatures
import HootGit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var popoverModel: PopoverModel?
    private(set) var panelHost: PanelMenuBarHost?
    private var hotKey: GlobalHotKey?
    private(set) var settingsWindow: NSWindow?
    /// Set while Hoot itself closes Settings to rebuild it, so the popover doesn't come back then.
    private var isReplacingSettings = false
    private var galleryWindow: NSWindow?
    /// Open full graph windows, one per repository (Phase 19).
    var graphWindows: [UUID: (window: NSWindow, model: GraphModel)] = [:]
    var settingsDefaults: UserDefaults = .standard
    private(set) var settings = AppSettings()
    private var loginItem: LoginItem = AppLoginItem()
    let notifier = UserNotifier()
    /// A notification clicked before the repositories had loaded (it launched Hoot).
    var pendingClick: UserNotifier.Click?
    private let updates = UpdateChecker(
        currentVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    )

    func applicationWillFinishLaunching(_: Notification) {
        notifier.install()
        notifier.onClick = { [weak self] click in self?.show(click) }
    }

    func applicationDidFinishLaunching(_: Notification) {
        #if DEBUG
            _ = PerformanceProbe.shared
            // UI tests keep their settings apart from yours, start from defaults, and never touch
            // your login items.
            if let suite = UserDefaults.standard.string(forKey: "HootDefaultsSuite"),
               let defaults = UserDefaults(suiteName: suite)
            {
                defaults.removePersistentDomain(forName: suite)
                settingsDefaults = defaults
                settings = AppSettings(defaults: defaults)
                loginItem = InMemoryLoginItem()
            }
        #endif
        NSApp.appearance = settings.appearance.appearance
        let store = GitRunner(preferredPath: settings.gitPath).map { RepositoryStore(runner: $0, persistence: repositoryList()) }
        let model = makeModel(store)
        popoverModel = model
        let host = PanelMenuBarHost(
            model: model,
            settings: settings,
            updates: updates,
            onOpenSettings: { [weak self] in self?.showSettings() },
            onOpenGraph: { [weak self] id, hash in self?.showGraph(for: id, selecting: hash) }
        )
        host.onOpenSettingsPane = { [weak self] pane in self?.showSettings(pane) }
        panelHost = host
        model.host = host
        settings.onChange = { [weak self] change in self?.apply(change) }
        registerHotKey()
        updates.setAutomaticChecks(checksForUpdatesAutomatically)

        if opensPopoverOnLaunch {
            host.openWhenPlaced()
        }
        Task { await startMonitoring(store) }

        #if DEBUG
            ScreenshotBackdrop.showIfRequested()
            if ProcessInfo.processInfo.arguments.contains("-HootDesignGallery") {
                showDesignGallery()
            }
            // For checking Settings by eye or in a screenshot, without clicking through the popover.
            if ProcessInfo.processInfo.arguments.contains("-HootOpenSettingsOnLaunch") {
                showSettings()
            }
        #endif
    }

    /// Hoot has no Dock icon and no window, so opening it from Finder, Launchpad or Spotlight would
    /// show nothing but the owl. It opens the popover instead, under the owl, so it's clear that Hoot
    /// is running and where it lives. Not when it starts at login: then it stays in the menu bar.
    private var opensPopoverOnLaunch: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        // UI tests launch with this argument to start with the popover open.
        if arguments.contains("-HootOpenPopoverOnLaunch") {
            return true
        }
        #if DEBUG
            // -HootDemoNewCommits checks notifications, which never come while the popover is open.
            if arguments.contains("-HootDesignGallery") || arguments.contains("-HootOpenSettingsOnLaunch")
                || arguments.contains("-HootDemoNewCommits")
            {
                return false
            }
        #endif
        return !Self.launchedAsLoginItem
    }

    /// Whether macOS opened Hoot at login, read from the event that launched it.
    private static var launchedAsLoginItem: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == kAEOpenApplication
        else { return false }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    /// Opening Hoot again while it runs (from Finder, Launchpad, Spotlight, or the Dock while a graph
    /// window is open) brings a graph window or Settings forward, or opens the popover.
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        if bringGraphWindowForward() {
            return false
        }
        if let settingsWindow, settingsWindow.isVisible {
            NSApp.activate()
            settingsWindow.makeKeyAndOrderFront(nil)
        } else {
            panelHost?.open()
        }
        return false
    }

    func applicationWillTerminate(_: Notification) {
        for entry in graphWindows.values {
            entry.model.close()
        }
        popoverModel?.store?.stop()
    }

    private func makeModel(_ store: RepositoryStore?) -> PopoverModel {
        store?.autoFetchInterval = settings.autoFetchInterval
        store?.refreshesOnFileChange = settings.refreshesOnFileChange
        store?.onBackgroundFetch = { [weak self] results in self?.backgroundFetched(results) }
        var launcher = AppLauncher.system
        launcher.preferredEditorID = { [settings] in settings.editorID }
        let model = PopoverModel(store: store, launcher: launcher)
        if let store {
            let pullRequests = makePullRequests(store)
            store.onPushed = { [weak pullRequests] id in
                Task { await pullRequests?.refresh([id], force: true) }
            }
            model.pullRequests = pullRequests
        }
        model.commitMessages = makeCommitMessages()
        return model
    }

    // MARK: - Settings

    /// Applies a change made in Settings straight away (spec 9).
    private func apply(_ change: AppSettings.Change) {
        let store = popoverModel?.store
        switch change {
        case .appearance:
            // Views keep their state: filters, the expanded repository and typed messages survive.
            NSApp.appearance = settings.appearance.appearance
        case .transparency, .menuBar, .editor, .notifications:
            // Read live by the popover, the menu bar item and Open in…; notifications when a background fetch finishes.
            break
        case .autoFetch:
            store?.autoFetchInterval = settings.autoFetchInterval
        case .fileWatching:
            store?.refreshesOnFileChange = settings.refreshesOnFileChange
        case .hotKey:
            registerHotKey()
        case .gitPath:
            useGit()
        case .updates:
            updates.setAutomaticChecks(checksForUpdatesAutomatically)
        case .pullRequests:
            accountsChanged()
        case .diffLayout:
            // Side by side wants a wider side panel.
            panelHost?.placeSidePanel()
        case .commitMessages:
            commitMessagesChanged()
        }
    }

    /// The daily update check, unless it's off in Settings. Demo runs (UI tests) never check.
    private var checksForUpdatesAutomatically: Bool {
        #if DEBUG
            if UserDefaults.standard.string(forKey: "HootDemo") != nil {
                return false
            }
        #endif
        return settings.checksForUpdates
    }

    /// The popover's shortcut, off while Settings records a new one.
    private func registerHotKey() {
        hotKey = nil
        settings.hotKeyProblem = nil
        guard !settings.isRecordingHotKey, let shortcut = settings.hotKey else { return }
        hotKey = GlobalHotKey(keyCode: shortcut.keyCode, modifiers: shortcut.carbonModifiers) { [weak self] in
            self?.panelHost?.toggle()
        }
        if hotKey == nil {
            settings.hotKeyProblem =
                "\(shortcut.displayString) is already used by another app or by macOS. Choose another shortcut."
        }
    }

    /// Switches every repository to the `git` chosen in Settings. If Hoot started without finding
    /// Git, this is where the repository list first appears.
    private func useGit() {
        guard let runner = GitRunner(preferredPath: settings.gitPath) else { return }
        if let store = popoverModel?.store {
            Task { await store.useGit(runner) }
            return
        }
        let store = RepositoryStore(runner: runner, persistence: repositoryList())
        let model = makeModel(store)
        popoverModel = model
        panelHost?.replaceModel(model)
        model.host = panelHost
        let wasShowingSettings = settingsWindow?.isVisible == true
        isReplacingSettings = true
        settingsWindow?.close()
        isReplacingSettings = false
        settingsWindow = nil
        if wasShowingSettings {
            showSettings()
        }
        Task { await store.start() }
    }

    private func repositoryList() -> RepositoryPersistence {
        if let path = UserDefaults.standard.string(forKey: "HootRepositoriesFile") {
            return RepositoryPersistence(fileURL: URL(fileURLWithPath: path))
        }
        return .standard
    }

    private func startMonitoring(_ store: RepositoryStore?) async {
        guard let store else { return }
        #if DEBUG
            if let demo = DemoWorkspace.Scenario(rawValue: UserDefaults.standard.string(forKey: "HootDemo") ?? "") {
                await startDemo(demo, store: store)
                return
            }
        #endif
        await store.start()
        refreshPullRequestsIfOpen()
        showPendingClick()
    }

    #if DEBUG
        /// `-HootDemo mixed|clean|empty|loading|edge|stress|groups`: fixture repositories in a temporary folder, so every
        /// Overview state can be shown (and screenshotted by the UI tests) without touching your own list.
        private func startDemo(_ scenario: DemoWorkspace.Scenario, store: RepositoryStore) async {
            guard let runner = GitRunner(preferredPath: nil),
                  let (persistence, failingFetches) = try? await DemoWorkspace.make(scenario, runner: runner)
            else { return }
            let demoStore = RepositoryStore(runner: runner, persistence: persistence)
            store.stop()
            replaceStore(with: demoStore)
            if scenario == .loading {
                demoStore.loadSaved()
                try? await Task.sleep(for: .seconds(4))
            }
            await demoStore.start()
            refreshPullRequestsIfOpen()
            for item in demoStore.items where failingFetches.contains(item.repository.displayName) {
                try? await demoStore.fetch(item.id)
            }
            showPendingClick()
            // `-HootDemoNewCommits 1|2`: teammates push, then a background fetch runs, so the
            // notification path can be checked by hand (Phase 17).
            let newCommits = UserDefaults.standard.integer(forKey: "HootDemoNewCommits")
            if newCommits > 0 {
                try? await Task.sleep(for: .seconds(3))
                try? await DemoWorkspace.pushTeammateCommits(count: newCommits, runner: runner)
                await demoStore.fetchAllInBackgroundNow()
            }
        }

        private func replaceStore(with store: RepositoryStore) {
            let model = makeModel(store)
            popoverModel = model
            panelHost?.replaceModel(model)
            model.host = panelHost
        }

        /// Every design-system component in Light and Dark, to compare with doc/Hoot/components/*/preview.html.
        func showDesignGallery() {
            if galleryWindow == nil {
                let window = NSWindow(contentViewController: NSHostingController(rootView: HootGallery()))
                window.title = "Hoot Design Gallery"
                window.identifier = NSUserInterfaceItemIdentifier("design-gallery")
                window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
                window.isReleasedWhenClosed = false
                window.setContentSize(NSSize(width: GallerySectionView.width, height: 900))
                window.center()
                galleryWindow = window
            }
            NSApp.activate()
            galleryWindow?.makeKeyAndOrderFront(nil)
        }
    #endif

    func showSettings() {
        openSettingsWindow()
    }
}

private extension AppDelegate {
    /// Opens Settings as a plain window we own. Closing it shows the popover again.
    ///
    /// Opening the SwiftUI `Settings` scene from AppKit code in a menu-bar-only app is unreliable
    /// (`openSettings` needs a SwiftUI view context), so Hoot owns the window instead.
    func openSettingsWindow() {
        let screen = panelHost?.activeScreen
        panelHost?.close()
        if settingsWindow == nil, let popoverModel {
            let window = SettingsWindow.make(
                model: popoverModel,
                settings: settings,
                loginItem: loginItem,
                updates: updates,
                notifications: notifier
            )
            // Settings opens from the popover, so closing it goes back there.
            NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.isReplacingSettings else { return }
                    self.panelHost?.open()
                }
            }
            settingsWindow = window
        }
        // One window for the whole run: open it on the display in use, not where it was last.
        if let window = settingsWindow, !window.isVisible, let screen,
           let frame = SettingsPlacement.frame(for: window.frame, in: screen.visibleFrame)
        {
            window.setFrame(frame, display: false)
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}
