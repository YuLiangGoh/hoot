import AppKit
import Carbon.HIToolbox
import HootCore
import HootDesign
import HootFeatures
import HootGit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var popoverModel: PopoverModel?
    private var panelHost: PanelMenuBarHost?
    private var hotKey: GlobalHotKey?
    private var settingsWindow: NSWindow?
    private var galleryWindow: NSWindow?

    func applicationDidFinishLaunching(_: Notification) {
        Appearance.apply()
        let runner = GitRunner(preferredPath: UserDefaults.standard.string(forKey: "gitPath"))
        let store = runner.map { RepositoryStore(runner: $0, persistence: repositoryList()) }
        store?.autoFetchInterval = Preferences.autoFetchInterval
        let model = PopoverModel(store: store)
        popoverModel = model
        let host = PanelMenuBarHost(model: model) { [weak self] in self?.showSettings() }
        panelHost = host
        model.host = host

        // ⌥⌘G toggles the popover (spec 8.4). Phase 7 makes this configurable.
        hotKey = GlobalHotKey(keyCode: UInt32(kVK_ANSI_G), modifiers: UInt32(cmdKey | optionKey)) { [weak self] in
            self?.panelHost?.toggle()
        }
        // UI tests launch with this argument to start with the popover open.
        if ProcessInfo.processInfo.arguments.contains("-HootOpenPopoverOnLaunch") {
            host.open()
        }
        Task { await startMonitoring(store) }

        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-HootDesignGallery") {
                showDesignGallery()
            }
        #endif
    }

    func applicationWillTerminate(_: Notification) {
        popoverModel?.store?.stop()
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
    }

    #if DEBUG
        /// `-HootDemo mixed|clean|empty|loading`: fixture repositories in a temporary folder, so every
        /// Overview state can be shown (and screenshotted by the UI tests) without touching your own list.
        private func startDemo(_ scenario: DemoWorkspace.Scenario, store: RepositoryStore) async {
            guard let runner = GitRunner(preferredPath: nil),
                  let (persistence, failingFetch) = try? await DemoWorkspace.make(scenario, runner: runner)
            else { return }
            let demoStore = RepositoryStore(runner: runner, persistence: persistence)
            store.stop()
            replaceStore(with: demoStore)
            if scenario == .loading {
                demoStore.loadSaved()
                try? await Task.sleep(for: .seconds(4))
            }
            await demoStore.start()
            if let failingFetch, let item = demoStore.items.first(where: { $0.repository.displayName == failingFetch }) {
                try? await demoStore.fetch(item.id)
            }
        }

        private func replaceStore(with store: RepositoryStore) {
            store.autoFetchInterval = Preferences.autoFetchInterval
            let model = PopoverModel(store: store)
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

    /// Opens Settings as a plain window we own.
    ///
    /// Opening the SwiftUI `Settings` scene from AppKit code in a menu-bar-only app is unreliable
    /// (`openSettings` needs a SwiftUI view context), so Hoot owns the window instead.
    func showSettings() {
        panelHost?.close()
        if settingsWindow == nil, let popoverModel {
            let window =
                NSWindow(contentViewController: NSHostingController(rootView: SettingsPlaceholderView(model: popoverModel)))
            window.title = "Hoot Settings"
            window.identifier = NSUserInterfaceItemIdentifier("settings-window")
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

/// Preferences read at launch. Settings (Phase 7) will edit them.
enum Preferences {
    static var autoFetchInterval: AutoFetchInterval {
        let minutes = UserDefaults.standard.object(forKey: "autoFetchMinutes") as? Int
        return minutes.flatMap(AutoFetchInterval.init(rawValue:)) ?? .fifteenMinutes
    }

    /// "Icon + count" (default) or icon only (spec 9.1).
    static var showsChangeCount: Bool {
        UserDefaults.standard.object(forKey: "menuBarShowsCount") as? Bool ?? true
    }
}

/// System / Light / Dark (spec 9.2). The menu bar icon is a template image and always follows macOS.
@MainActor
enum Appearance {
    static func apply() {
        switch UserDefaults.standard.string(forKey: "appearance") {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }
}
