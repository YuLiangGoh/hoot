import AppKit
import HootCore
@testable import HootFeatures
import HootGit
import HootTestSupport
import SwiftUI
import XCTest

/// Renders views to PNG for visual review, in Light and Dark.
/// Only runs when HOOT_SNAPSHOT_DIR is set: `HOOT_SNAPSHOT_DIR=/some/dir make test`.
@MainActor
final class SnapshotRenderTests: XCTestCase {
    func testRenderPopover() throws {
        let dir = try XCTUnwrap(
            ProcessInfo.processInfo.environment["HOOT_SNAPSHOT_DIR"].map { URL(fileURLWithPath: $0) },
            "set HOOT_SNAPSHOT_DIR to render snapshots"
        )
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            let view = PopoverRootView(model: PopoverModel(store: nil))
                // The real panel uses a translucent material; render on the opaque fallback colour.
                .background(scheme == .dark ? Color(white: 0.125) : Color(white: 0.96))
                .environment(\.colorScheme, scheme)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.nsImage)
            let tiff = try XCTUnwrap(image.tiffRepresentation)
            let png = try XCTUnwrap(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
            try png.write(to: dir.appendingPathComponent("popover-\(name).png"))
        }
    }

    /// The mixed demo (real repositories) over a bright wallpaper, expanded on design-tokens, the way the
    /// popover shows on a desktop: its panel material is approximated by the wallpaper blurred.
    func testRenderDemoPopover() async throws {
        let dir = try XCTUnwrap(ProcessInfo.processInfo.environment["HOOT_SNAPSHOT_DIR"].map { URL(fileURLWithPath: $0) })
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let runner = try XCTUnwrap(GitRunner(preferredPath: nil))
        let (persistence, failing) = try await DemoWorkspace.make(.mixed, runner: runner)
        let store = RepositoryStore(runner: runner, persistence: persistence, watchesFiles: false)
        await store.start()
        for item in store.items where failing.contains(item.repository.displayName) {
            try? await store.fetch(item.id)
        }
        let model = PopoverModel(store: store, launcher: .inert)
        for (name, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            model.expandedID = nil
            try render(model, scheme: scheme, to: dir.appendingPathComponent("demo-\(name).png"))
            let tokens = try XCTUnwrap(store.items.first { $0.repository.displayName == "design-tokens" }).id
            model.expandedID = tokens
            model.setMessage("Tune the spacing scale", for: tokens)
            try await Task.sleep(for: .milliseconds(300))
            try render(model, scheme: scheme, to: dir.appendingPathComponent("demo-expanded-\(name).png"))
        }
    }

    /// The groups demo: Work open, Personal collapsed with its summary, the rest under no header;
    /// then Settings → Repositories with Work selected.
    func testRenderGroups() async throws {
        let dir = try XCTUnwrap(ProcessInfo.processInfo.environment["HOOT_SNAPSHOT_DIR"].map { URL(fileURLWithPath: $0) })
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let runner = try XCTUnwrap(GitRunner(preferredPath: nil))
        let (persistence, failing) = try await DemoWorkspace.make(.groups, runner: runner)
        let store = RepositoryStore(runner: runner, persistence: persistence, watchesFiles: false)
        await store.start()
        for item in store.items where failing.contains(item.repository.displayName) {
            try? await store.fetch(item.id)
        }
        let model = PopoverModel(store: store, launcher: .inert)
        let suite = "io.github.yulianggoh.hoot.tests.snapshot-groups"
        UserDefaults().removePersistentDomain(forName: suite)
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let settings = try AppSettings(defaults: XCTUnwrap(UserDefaults(suiteName: suite)))
        let work = try XCTUnwrap(store.groups.first)
        store.setSettings(GroupSettings(autoFetchInterval: .fiveMinutes), forGroup: work.id)
        for (name, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            try render(model, scheme: scheme, to: dir.appendingPathComponent("groups-\(name).png"))
            let pane = RepositoriesPane(model: model, settings: settings, expanded: .group(work.id))
            try writePNG(of: pane, scheme: scheme, to: dir.appendingPathComponent("settings-groups-\(name).png"))
        }
    }

    private func render(_ model: PopoverModel, scheme: ColorScheme, to url: URL) throws {
        let wallpaper = ZStack {
            Color(red: 0.87, green: 0.89, blue: 0.93)
            RadialGradient(
                colors: [Color(red: 0.56, green: 0.72, blue: 1), .clear],
                center: UnitPoint(x: 0.15, y: 0.2),
                startRadius: 0,
                endRadius: 300
            )
            RadialGradient(
                colors: [Color(red: 1, green: 0.76, blue: 0.54), .clear],
                center: UnitPoint(x: 0.85, y: 0.35),
                startRadius: 0,
                endRadius: 300
            )
            RadialGradient(
                colors: [Color(red: 0.72, green: 0.89, blue: 0.78), .clear],
                center: UnitPoint(x: 0.35, y: 0.85),
                startRadius: 0,
                endRadius: 300
            )
        }
        let view = PopoverRootView(model: model)
            .background {
                wallpaper.blur(radius: 30).overlay(scheme == .dark ? Color.black.opacity(0.6) : Color.white.opacity(0.2))
            }
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .padding(30)
            .background(wallpaper)
        try writePNG(of: view, scheme: scheme, to: url)
    }

    /// Settings → Appearance with transparency moved off the default, so Use Default shows.
    func testRenderAppearancePane() throws {
        let dir = try XCTUnwrap(ProcessInfo.processInfo.environment["HOOT_SNAPSHOT_DIR"].map { URL(fileURLWithPath: $0) })
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let suite = "io.github.yulianggoh.hoot.tests.snapshot-appearance"
        UserDefaults().removePersistentDomain(forName: suite)
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let settings = try AppSettings(defaults: XCTUnwrap(UserDefaults(suiteName: suite)))
        settings.transparency = 0.8
        for (name, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            let view = AppearancePane(settings: settings).frame(width: 520)
            try writePNG(of: view, scheme: scheme, to: dir.appendingPathComponent("settings-appearance-\(name).png"))
        }
    }

    /// Settings → Accounts with a gitlab.com account open whose host key isn't trusted yet (demo SSH), Generate Key…
    /// and Trust Host Key….
    func testRenderAccountsSSH() throws {
        let dir = try XCTUnwrap(ProcessInfo.processInfo.environment["HOOT_SNAPSHOT_DIR"].map { URL(fileURLWithPath: $0) })
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let suite = "io.github.yulianggoh.hoot.tests.snapshot-accounts"
        UserDefaults().removePersistentDomain(forName: suite)
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let settings = try AppSettings(defaults: XCTUnwrap(UserDefaults(suiteName: suite)))
        _ = settings.addForgeAccount(.github, host: "github.com")
        let gitlab = try settings.addForgeAccount(.gitlab, host: "gitlab.com").get()
        let tokens = ForgeTokenProvider(cli: CLITokenReader(directories: []), store: InMemoryTokenStore(["gitlab.com": "t"]))
        let store = PullRequestStore(client: DemoForge.Client(), tokens: tokens) { _, _ in nil }
        store.accounts = settings.forgeAccounts
        store.ssh = DemoForge.ssh
        for (name, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            let pane = AccountsPane(settings: settings, pullRequests: store, expanded: gitlab.id)
            try writePNG(of: pane, scheme: scheme, to: dir.appendingPathComponent("settings-accounts-ssh-\(name).png"))
            let sheet = GenerateKeySheet(account: gitlab, ssh: store.ssh, hasToken: true) { _ in }
            try writePNG(of: sheet, scheme: scheme, to: dir.appendingPathComponent("settings-generate-key-\(name).png"))
            let trust = TrustHostKeySheet(account: gitlab, ssh: store.ssh) {}
            try writePNG(of: trust, scheme: scheme, to: dir.appendingPathComponent("settings-trust-host-key-\(name).png"))
        }
    }

    /// Settings → Accounts → Git over SSH in each state: host key untrusted, no key, some repositories
    /// on HTTPS (real repositories), all on SSH.
    func testRenderSSHChecklistStates() async throws {
        let dir = try XCTUnwrap(ProcessInfo.processInfo.environment["HOOT_SNAPSHOT_DIR"].map { URL(fileURLWithPath: $0) })
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fixture = try GitFixture()
        let repos = try await gitLabRepositories(in: fixture)

        let account = ForgeAccount.cloud(.gitlab)
        let cases: [(String, String)] = [
            ("host-key", "Host key verification failed."),
            ("no-key", "git@gitlab.com: Permission denied (publickey)."),
            ("https", "Welcome to GitLab, @zachary.goh!"),
        ]
        for (name, answer) in cases {
            let tokens = ForgeTokenProvider(cli: CLITokenReader(directories: []), store: InMemoryTokenStore())
            let store = PullRequestStore(client: DemoForge.Client(), tokens: tokens) { _, _ in nil }
            store.ssh = SSHSetup(home: fixture.url("home-\(name)")) { _, _, _ in ToolOutput(status: 255, output: answer) }
            await store.checkSSH(account)
            for (suffix, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
                let view = AccountSSHSection(account: account, pullRequests: store, hasToken: true, repositories: repos)
                    .padding(16)
                    .frame(width: 470)
                    .background(scheme == .dark ? Color.black : Color.white)
                try writePNG(of: view, scheme: scheme, to: dir.appendingPathComponent("ssh-checklist-\(name)-\(suffix).png"))
            }
            if name == "https" {
                for item in repos.httpsRepositories(on: "gitlab.com") {
                    try await fixture.git(
                        ["remote", "set-url", "origin", "git@gitlab.com:x/\(item.repository.displayName).git"],
                        in: item.repository.path
                    )
                }
                await repos.loadTrackedRemotes()
                let view = AccountSSHSection(account: account, pullRequests: store, hasToken: true, repositories: repos)
                    .padding(16)
                    .frame(width: 470)
                    .background(Color.white)
                try writePNG(of: view, scheme: .light, to: dir.appendingPathComponent("ssh-checklist-all-ssh-light.png"))
            }
        }
    }

    /// Three repositories on gitlab.com over HTTPS and one over SSH, their remotes read.
    private func gitLabRepositories(in fixture: GitFixture) async throws -> RepositoryStore {
        var repositories: [Repository] = []
        for (name, url) in [
            ("loto", "https://gitlab.com/rsto/loto.git"), ("ilocsv2", "https://gitlab.com/rsto/ilocsv2.git"),
            ("omc-mobile", "https://gitlab.com/omc/omc-mobile.git"), ("esb", "git@gitlab.com:mes/esb.git"),
        ] {
            let repo = try await fixture.makeRepo(name)
            try await fixture.git(["remote", "add", "origin", url], in: repo)
            repositories.append(Repository(path: repo))
        }
        let persistence = RepositoryPersistence(fileURL: fixture.base.appendingPathComponent("repositories.json"))
        try persistence.save(repositories)
        let repos = RepositoryStore(runner: fixture.runner, persistence: persistence, watchesFiles: false)
        repos.loadSaved()
        await repos.refreshAll()
        await repos.loadTrackedRemotes()
        return repos
    }

    private func writePNG(of rootView: some View, scheme: ColorScheme, to url: URL) throws {
        let view = rootView.environment(\.colorScheme, scheme)
        // A window that's never ordered in: `ImageRenderer` leaves scroll views and text fields blank.
        let hosting = NSHostingView(rootView: view)
        let size = hosting.fittingSize
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = hosting
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        hosting.frame = NSRect(origin: .zero, size: size)
        for _ in 0 ..< 5 {
            hosting.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        }
        let rep = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: url)
    }

    override func invokeTest() {
        guard ProcessInfo.processInfo.environment["HOOT_SNAPSHOT_DIR"] != nil else { return }
        super.invokeTest()
    }
}
