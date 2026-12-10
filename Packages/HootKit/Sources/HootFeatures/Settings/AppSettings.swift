import AppKit
import Carbon.HIToolbox
import Foundation
import HootCore
import Observation

/// System / Light / Dark (spec 4.1). The menu bar owl is a template image and always follows macOS.
public enum AppearanceMode: String, CaseIterable, Sendable {
    case system, light, dark

    public var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    public var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// A global keyboard shortcut: a key code and Carbon modifier flags, plus how to show it.
public struct HotKey: Equatable, Sendable, Codable {
    public var keyCode: UInt32
    public var carbonModifiers: UInt32
    /// The key's label without modifiers, e.g. "G" or "Space".
    public var key: String

    public init(keyCode: UInt32, carbonModifiers: UInt32, key: String) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        self.key = key
    }

    /// ⌥⌘G (spec 8.4).
    public static let standard = HotKey(keyCode: UInt32(kVK_ANSI_G), carbonModifiers: UInt32(cmdKey | optionKey), key: "G")

    /// "⌃⌥⇧⌘G", in the order macOS menus use.
    public var displayString: String {
        var text = ""
        if carbonModifiers & UInt32(controlKey) != 0 {
            text += "⌃"
        }
        if carbonModifiers & UInt32(optionKey) != 0 {
            text += "⌥"
        }
        if carbonModifiers & UInt32(shiftKey) != 0 {
            text += "⇧"
        }
        if carbonModifiers & UInt32(cmdKey) != 0 {
            text += "⌘"
        }
        return text + key
    }
}

/// Everything in Settings, saved in `defaults`. Changes are reported through `onChange` so the app
/// can apply them straight away (spec 9: no restart).
@MainActor
@Observable
public final class AppSettings {
    public enum Change: Sendable {
        case appearance, transparency, menuBar, autoFetch, fileWatching, gitPath, editor, hotKey, updates, notifications
    }

    public var appearance: AppearanceMode {
        didSet { save(appearance.rawValue, Keys.appearance, .appearance) }
    }

    /// How much of the desktop shows through the popover: 0 is solid, 1 is clearest, and the
    /// default is the design's tint. Reduce Transparency in macOS still makes it solid.
    public var transparency: Double {
        didSet {
            let clamped = Self.clampTransparency(transparency)
            if clamped != transparency {
                transparency = clamped // runs didSet again, which saves
                return
            }
            save(transparency, Keys.transparency, .transparency)
        }
    }

    public static let defaultTransparency = 0.5

    static func clampTransparency(_ value: Double) -> Double {
        value.isFinite ? min(max(value, 0), 1) : defaultTransparency
    }

    /// "Owl and count" (default) or owl only (spec 9.1).
    public var showsChangeCount: Bool {
        didSet { save(showsChangeCount, Keys.showsCount, .menuBar) }
    }

    public var autoFetchInterval: AutoFetchInterval {
        didSet { save(autoFetchInterval.rawValue, Keys.autoFetch, .autoFetch) }
    }

    public var refreshesOnFileChange: Bool {
        didSet { save(refreshesOnFileChange, Keys.fileWatching, .fileWatching) }
    }

    /// A `git` chosen in Settings; `nil` finds one automatically.
    public var gitPath: String? {
        didSet { save(gitPath, Keys.gitPath, .gitPath) }
    }

    /// The editor for Open in…; `nil` uses the first installed one.
    public var editorID: String? {
        didSet { save(editorID, Keys.editor, .editor) }
    }

    /// Whether Hoot asks GitHub once a day if there's a newer version.
    public var checksForUpdates: Bool {
        didSet { save(checksForUpdates, Keys.updates, .updates) }
    }

    /// Notify about new commits on remotes after a background fetch (Phase 17). Off by default.
    public var notifiesAboutNewCommits: Bool {
        didSet { save(notifiesAboutNewCommits, Keys.notifications, .notifications) }
    }

    /// `nil` when cleared: no shortcut.
    public var hotKey: HotKey? {
        didSet {
            let data = hotKey.flatMap { try? JSONEncoder().encode($0) }
            save(data ?? Data(), Keys.hotKey, .hotKey)
        }
    }

    /// While the shortcut recorder listens, the current shortcut is switched off so pressing it
    /// is recorded instead of toggling the popover.
    public var isRecordingHotKey = false {
        didSet {
            if isRecordingHotKey != oldValue {
                onChange?(.hotKey)
            }
        }
    }

    /// Set by the app when the shortcut couldn't be registered (another app has it).
    public var hotKeyProblem: String?

    @ObservationIgnored public var onChange: ((Change) -> Void)?
    @ObservationIgnored private let defaults: UserDefaults

    enum Keys {
        // The first four predate Settings, so existing preferences carry over.
        static let appearance = "appearance"
        static let transparency = "transparency"
        static let showsCount = "menuBarShowsCount"
        static let autoFetch = "autoFetchMinutes"
        static let gitPath = "gitPath"
        static let fileWatching = "refreshOnFileChange"
        static let editor = "editor"
        static let hotKey = "hotKey"
        static let updates = "checkForUpdates"
        static let notifications = "notifyAboutNewCommits"
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        appearance = defaults.string(forKey: Keys.appearance).flatMap(AppearanceMode.init(rawValue:)) ?? .system
        // `double(forKey:)` also reads a value given as text on the command line.
        transparency = defaults.object(forKey: Keys.transparency) == nil ? Self.defaultTransparency
            : Self.clampTransparency(defaults.double(forKey: Keys.transparency))
        showsChangeCount = defaults.object(forKey: Keys.showsCount) as? Bool ?? true
        // `integer(forKey:)` also reads "-autoFetchMinutes 0" given as a launch argument, which arrives as a string.
        autoFetchInterval = defaults.object(forKey: Keys.autoFetch) == nil ? .fifteenMinutes
            : AutoFetchInterval(rawValue: defaults.integer(forKey: Keys.autoFetch)) ?? .fifteenMinutes
        refreshesOnFileChange = defaults.object(forKey: Keys.fileWatching) as? Bool ?? true
        gitPath = defaults.string(forKey: Keys.gitPath).flatMap { $0.isEmpty ? nil : $0 }
        editorID = defaults.string(forKey: Keys.editor)
        checksForUpdates = defaults.object(forKey: Keys.updates) == nil ? true : defaults.bool(forKey: Keys.updates)
        notifiesAboutNewCommits = defaults.bool(forKey: Keys.notifications)
        if let data = defaults.data(forKey: Keys.hotKey) {
            // Saved empty when cleared.
            hotKey = data.isEmpty ? nil : (try? JSONDecoder().decode(HotKey.self, from: data)) ?? .standard
        } else {
            hotKey = .standard
        }
    }

    private func save(_ value: Any?, _ key: String, _ change: Change) {
        if let value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
        onChange?(change)
    }
}
