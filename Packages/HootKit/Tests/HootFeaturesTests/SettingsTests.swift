import Carbon.HIToolbox
import Foundation
import HootCore
@testable import HootFeatures
import HootGit
import HootTestSupport
import XCTest

@MainActor
final class SettingsTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "io.github.yulianggoh.hoot.tests.settings"

    override func setUp() {
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
    }

    func testDefaults() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.appearance, .system)
        XCTAssertEqual(settings.transparency, AppSettings.defaultTransparency)
        XCTAssertTrue(settings.showsChangeCount)
        XCTAssertEqual(settings.autoFetchInterval, .fifteenMinutes)
        XCTAssertTrue(settings.refreshesOnFileChange)
        XCTAssertNil(settings.gitPath)
        XCTAssertNil(settings.editorID)
        XCTAssertEqual(settings.hotKey, .standard)
        XCTAssertEqual(settings.hotKey?.displayString, "⌥⌘G")
    }

    func testChangesAreSavedAndReported() {
        let settings = AppSettings(defaults: defaults)
        var changes: [AppSettings.Change] = []
        settings.onChange = { changes.append($0) }
        settings.appearance = .dark
        settings.showsChangeCount = false
        settings.autoFetchInterval = .off
        settings.refreshesOnFileChange = false
        settings.gitPath = "/opt/homebrew/bin/git"
        settings.editorID = "dev.zed.Zed"
        settings.hotKey = nil
        XCTAssertEqual(changes, [.appearance, .menuBar, .autoFetch, .fileWatching, .gitPath, .editor, .hotKey])

        let reloaded = AppSettings(defaults: defaults)
        XCTAssertEqual(reloaded.appearance, .dark)
        XCTAssertFalse(reloaded.showsChangeCount)
        XCTAssertEqual(reloaded.autoFetchInterval, .off)
        XCTAssertFalse(reloaded.refreshesOnFileChange)
        XCTAssertEqual(reloaded.gitPath, "/opt/homebrew/bin/git")
        XCTAssertEqual(reloaded.editorID, "dev.zed.Zed")
        XCTAssertNil(reloaded.hotKey, "a cleared shortcut stays cleared")

        reloaded.gitPath = nil
        XCTAssertNil(AppSettings(defaults: defaults).gitPath)
    }

    func testDiffLayoutIsSavedAndReported() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.diffLayout, .inline, "inline until switched")
        var changes: [AppSettings.Change] = []
        settings.onChange = { changes.append($0) }
        settings.toggleDiffLayout()
        XCTAssertEqual(settings.diffLayout, .sideBySide)
        XCTAssertEqual(changes.count, 1)
        XCTAssertEqual(AppSettings(defaults: defaults).diffLayout, .sideBySide, "remembered")
        settings.toggleDiffLayout()
        XCTAssertEqual(AppSettings(defaults: defaults).diffLayout, .inline)
    }

    func testTransparencyIsSavedReportedAndKeptInRange() {
        let settings = AppSettings(defaults: defaults)
        var changes: [AppSettings.Change] = []
        settings.onChange = { changes.append($0) }
        settings.transparency = 0.8
        XCTAssertEqual(changes, [.transparency])
        XCTAssertEqual(AppSettings(defaults: defaults).transparency, 0.8)

        settings.transparency = 3
        XCTAssertEqual(settings.transparency, 1)
        settings.transparency = .nan
        XCTAssertEqual(settings.transparency, AppSettings.defaultTransparency)

        // "-transparency 0.2" on the command line arrives as text; out of range is clamped.
        defaults.set("0.2", forKey: "transparency")
        XCTAssertEqual(AppSettings(defaults: defaults).transparency, 0.2)
        defaults.set(-1, forKey: "transparency")
        XCTAssertEqual(AppSettings(defaults: defaults).transparency, 0)
    }

    func testPreferencesFromBeforeSettingsCarryOver() {
        defaults.set("light", forKey: "appearance")
        defaults.set(false, forKey: "menuBarShowsCount")
        defaults.set(30, forKey: "autoFetchMinutes")
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.appearance, .light)
        XCTAssertFalse(settings.showsChangeCount)
        XCTAssertEqual(settings.autoFetchInterval, .thirtyMinutes)
    }

    /// "-autoFetchMinutes 0" on the command line arrives as a string; an unknown value keeps the default.
    func testAutoFetchReadsTextAndIgnoresUnknownIntervals() {
        defaults.set("0", forKey: "autoFetchMinutes")
        XCTAssertEqual(AppSettings(defaults: defaults).autoFetchInterval, .off)
        defaults.set(7, forKey: "autoFetchMinutes")
        XCTAssertEqual(AppSettings(defaults: defaults).autoFetchInterval, .fifteenMinutes)
    }

    func testShortcutsReadInMenuOrder() {
        let all = UInt32(cmdKey | optionKey | controlKey | shiftKey)
        XCTAssertEqual(HotKey(keyCode: 0, carbonModifiers: all, key: "A").displayString, "⌃⌥⇧⌘A")
        XCTAssertEqual(HotKey(keyCode: 49, carbonModifiers: UInt32(controlKey), key: "Space").displayString, "⌃Space")
    }

    func testRecordingNeedsCommandOptionOrControl() throws {
        func press(_ characters: String, _ flags: NSEvent.ModifierFlags, keyCode: UInt16 = UInt16(kVK_ANSI_H)) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
            ))
        }
        XCTAssertNil(try HotKeyRecorder.hotKey(for: press("h", [])))
        XCTAssertNil(try HotKeyRecorder.hotKey(for: press("H", [.shift])))
        let recorded = try XCTUnwrap(HotKeyRecorder.hotKey(for: press("h", [.control, .option])))
        XCTAssertEqual(recorded.displayString, "⌃⌥H")
        XCTAssertEqual(recorded.keyCode, UInt32(kVK_ANSI_H))
        let space = try XCTUnwrap(HotKeyRecorder.hotKey(for: press(" ", [.command], keyCode: UInt16(kVK_Space))))
        XCTAssertEqual(space.displayString, "⌘Space")
    }

    func testGitStatusExplainsAFallback() async {
        let usable: @Sendable (String) -> Bool = { $0 == "/usr/bin/git" }
        let fallback = await GitStatusLine.check("/nope/git", isUsable: usable)
        XCTAssertTrue(fallback.isProblem)
        XCTAssertEqual(fallback.text, "There’s no git Hoot can run at /nope/git. Using /usr/bin/git instead.")
        let none = await GitStatusLine.check(nil, isUsable: { _ in false })
        XCTAssertTrue(none.isProblem)
        XCTAssertTrue(none.text.hasPrefix("Hoot can’t find Git."))
    }

    func testGitStatusNamesTheVersion() async throws {
        let fixture = try GitFixture()
        let status = await GitStatusLine.check(fixture.runner.executableURL.path)
        XCTAssertFalse(status.isProblem)
        XCTAssertTrue(status.text.hasPrefix("Using \(fixture.runner.executableURL.path) (git version "), status.text)
    }

    func testTheChosenEditorWinsWhileInstalled() {
        var chosen: String?
        var launcher = AppLauncher(
            isInstalled: { ["com.microsoft.VSCode", "dev.zed.Zed"].contains($0) },
            open: { _, _ in }, reveal: { _ in }, copy: { _ in }
        )
        launcher.preferredEditorID = { chosen }
        XCTAssertEqual(launcher.installedEditors.map(\.name), ["VS Code", "Zed"])
        XCTAssertEqual(launcher.editor?.name, "VS Code", "automatic: the first installed")
        chosen = "dev.zed.Zed"
        XCTAssertEqual(launcher.editor?.name, "Zed")
        chosen = "com.sublimetext.4"
        XCTAssertEqual(launcher.editor?.name, "VS Code", "not installed: back to automatic")
    }

    func testLoginItemFailuresAreReported() {
        let item = InMemoryLoginItem()
        XCTAssertNoThrow(try item.setEnabled(true))
        XCTAssertEqual(item.status, .enabled)
        item.failure = CocoaError(.featureUnsupported)
        XCTAssertThrowsError(try item.setEnabled(false))
        XCTAssertEqual(item.status, .enabled)
    }

    func testForgeAccountsStartEmptyAndAreSaved() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertTrue(settings.forgeAccounts.isEmpty, "nothing is asked of a forge until an account is added")
        var changes: [AppSettings.Change] = []
        settings.onChange = { changes.append($0) }

        let added = settings.addForgeAccount(.gitlab, host: "https://Git.Example.com/")
        XCTAssertEqual(try? added.get().host, "git.example.com")
        XCTAssertEqual(settings.addForgeAccount(.github, host: "git.example.com").failureValue, .duplicate("git.example.com"))
        settings.addForgeAccount(.github, host: "github.com")
        let id = settings.forgeAccounts[0].id
        settings.updateForgeAccount(id) { $0.isEnabled = false }
        XCTAssertEqual(changes.count, 3, "a failed add changes nothing")

        let reloaded = AppSettings(defaults: defaults)
        XCTAssertEqual(reloaded.forgeAccounts, settings.forgeAccounts)
        XCTAssertEqual(reloaded.forgeAccounts.map(\.isEnabled), [false, true])
        reloaded.removeForgeAccount(id)
        XCTAssertEqual(AppSettings(defaults: defaults).forgeAccounts.map(\.host), ["github.com"])
    }

    func testPlatformsSwitchedOnBeforeAccountsBecomeAccounts() {
        defaults.set(["gitlab", "github"], forKey: "pullRequestHosts")
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.forgeAccounts.map(\.host), ["github.com", "gitlab.com"])
        XCTAssertTrue(settings.forgeAccounts.allSatisfy(\.isEnabled))
        XCTAssertNil(defaults.object(forKey: "pullRequestHosts"))
        XCTAssertEqual(AppSettings(defaults: defaults).forgeAccounts, settings.forgeAccounts, "migrated once, same accounts")
    }
}

/// Settings → Repositories: what Add… and Remove… report.
@MainActor
final class RepositorySettingsTests: XCTestCase {
    private final class PickerHost: PopoverHost {
        var folder: URL?
        var removeAnswer = true
        func openSettings() {}
        func chooseFolder(title _: String, prompt _: String, message _: String) async -> URL? {
            folder
        }

        func confirmRemove(name _: String) async -> Bool {
            removeAnswer
        }

        func confirmDiscard(path _: String, movesToTrash _: Bool) async -> Bool {
            false
        }
    }

    func testAddExplainsAFolderThatIsNotARepositoryAndRemoveForgetsTheDraft() async throws {
        let fixture = try GitFixture()
        let persistence = RepositoryPersistence(fileURL: fixture.base.appendingPathComponent("repositories.json"))
        let store = RepositoryStore(runner: fixture.runner, persistence: persistence, watchesFiles: false)
        let model = PopoverModel(store: store, launcher: .inert)
        let host = PickerHost()
        model.host = host

        let cancelled = await model.addRepositoryFromPicker()
        XCTAssertNil(cancelled, "cancelled")
        let plain = fixture.url("plain")
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        host.folder = plain
        let notRepo = await model.addRepositoryFromPicker()
        XCTAssertEqual(notRepo?.isSuccess, false)
        XCTAssertEqual(notRepo?.text, "plain isn’t in a Git repository. Choose the repository’s folder, or one inside it.")

        host.folder = try await fixture.makeRepo("app")
        let added = await model.addRepositoryFromPicker()
        XCTAssertEqual(added, FooterMessage(text: "Added app.", isSuccess: true))
        let again = await model.addRepositoryFromPicker()
        XCTAssertEqual(again, FooterMessage(text: "app is already in Hoot.", isSuccess: true))

        let id = try XCTUnwrap(model.items.first).id
        model.setMessage("Draft", for: id)
        host.removeAnswer = false
        let kept = await model.confirmAndRemove(id)
        XCTAssertNil(kept)
        XCTAssertEqual(model.items.count, 1)
        host.removeAnswer = true
        let removed = await model.confirmAndRemove(id)
        XCTAssertEqual(removed, FooterMessage(text: "Removed app from Hoot.", isSuccess: true))
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertNil(model.drafts[id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.url("app").path), "the folder stays")
    }
}

private extension Result {
    var failureValue: Failure? {
        if case let .failure(failure) = self {
            return failure
        }
        return nil
    }
}
