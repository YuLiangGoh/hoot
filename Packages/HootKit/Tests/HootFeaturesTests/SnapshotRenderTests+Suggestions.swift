import AppKit
import HootCore
@testable import HootFeatures
import HootGit
import SwiftUI
import XCTest

extension SnapshotRenderTests {
    /// Suggest Message (Phase 23) on the mixed demo's design-tokens: the button, writing, a suggestion
    /// that left a secret out, and a failure; then Settings → Commit Messages for each provider.
    func testRenderSuggestions() async throws {
        let dir = try XCTUnwrap(ProcessInfo.processInfo.environment["HOOT_SNAPSHOT_DIR"].map { URL(fileURLWithPath: $0) })
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let runner = try XCTUnwrap(GitRunner(preferredPath: nil))
        let (persistence, _) = try await DemoWorkspace.make(.mixed, runner: runner)
        let store = RepositoryStore(runner: runner, persistence: persistence, watchesFiles: false)
        await store.start()
        let model = PopoverModel(store: store, launcher: .inert)
        model.commitMessages = DemoCommitMessages.service(mode: .ready, chosen: nil)
        let item = try XCTUnwrap(store.items.first { $0.repository.displayName == "design-tokens" })
        let id = item.id
        try "TOKEN=demo\n".write(to: item.repository.path.appendingPathComponent(".env"), atomically: true, encoding: .utf8)
        await store.refreshAll()
        model.expandedID = id

        for (name, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            model.commitMessages?.kind = .onDevice
            model.suggestions[id] = nil
            model.setMessage("", for: id)
            try await Task.sleep(for: .milliseconds(200))
            try render(model, scheme: scheme, to: dir.appendingPathComponent("suggest-idle-\(name).png"))

            model.suggestions[id] = .running
            try await Task.sleep(for: .milliseconds(200))
            try render(model, scheme: scheme, to: dir.appendingPathComponent("suggest-running-\(name).png"))

            model.suggestions[id] = nil
            model.suggestMessage(id)
            for _ in 0 ..< 300 where model.suggestion(id) == .running {
                try await Task.sleep(for: .milliseconds(10))
            }
            try await Task.sleep(for: .milliseconds(200))
            try render(model, scheme: scheme, to: dir.appendingPathComponent("suggest-done-\(name).png"))

            model.suggestions[id] = .failed(.keyRejected)
            try await Task.sleep(for: .milliseconds(200))
            try render(model, scheme: scheme, to: dir.appendingPathComponent("suggest-failed-\(name).png"))

            let defaults = try XCTUnwrap(UserDefaults(suiteName: "hoot-snapshot-\(UUID().uuidString)"))
            let settings = AppSettings(defaults: defaults)
            for kind in CommitMessageProviderKind.allCases {
                settings.commitMessageProvider = kind
                model.commitMessages?.kind = kind
                try writePNG(
                    of: CommitMessagesPane(settings: settings, service: model.commitMessages, onDeviceUnavailability: nil)
                        .frame(width: SettingsWindow.width),
                    scheme: scheme,
                    to: dir.appendingPathComponent("settings-commit-messages-\(kind.rawValue)-\(name).png")
                )
            }
        }
    }
}
