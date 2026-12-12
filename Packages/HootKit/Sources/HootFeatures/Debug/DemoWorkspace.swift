#if DEBUG
    import Foundation
    import HootCore
    import HootGit

    /// Real Git repositories in a temporary folder, set up to show each Overview state (spec 5.6)
    /// without touching your own list. Debug builds only: launch with `-HootDemo <scenario>`.
    ///
    /// The mixed scenario matches the Overview prototype's sample data: changes, ahead, behind,
    /// both, a fetch error (a remote that doesn't exist), clean repositories and a missing folder.
    public enum DemoWorkspace {
        public enum Scenario: String, CaseIterable, Sendable {
            /// Every kind of row.
            case mixed
            /// Every repository clean and synced.
            case clean
            /// No repositories.
            case empty
            /// Like `mixed`, but the first statuses are held back for a few seconds ("Checking…", R10).
            case loading
            /// The edge states of spec 11 that `mixed` doesn't cover, plus Git's own edge cases.
            case edge
            /// 50 repositories, one with 5,000 changed files and one with 20,000 tracked files (Phase 8).
            case stress
            /// `mixed` in groups (Phase 10): Work, Personal (collapsed), and the rest ungrouped.
            case groups
            /// Full graph window demo (Phase 19): 20,000 commits, branches, tags, merges and an octopus merge.
            case graph
            /// Merge Into Current Branch… (Phase 22): one branch merges cleanly, one conflicts, one fast-forwards, one is remote.
            case merge
        }

        /// For checking notifications by hand (`-HootDemoNewCommits <count>`, Phase 17): teammates push
        /// one commit each to the first `count` of `mixed`'s web-frontend and mobile-app remotes.
        public static func pushTeammateCommits(count: Int, runner: GitRunner) async throws {
            let base = FileManager.default.temporaryDirectory
                .appendingPathComponent("HootDemo-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
            let builder = Builder(base: base, runner: runner)
            let targets = [("web-frontend", "feat/login-redesign"), ("mobile-app", "release/2.4")].prefix(count)
            for (name, branch) in targets {
                try await builder.teammateCommit(
                    name,
                    branch: branch,
                    path: "news-\(UUID().uuidString.prefix(6)).txt",
                    content: "new\n"
                )
            }
        }

        /// An empty `HootDemo-<pid>` folder, after removing those of earlier runs.
        private static func freshFolder() throws -> URL {
            removeLeftovers()
            let base = FileManager.default.temporaryDirectory
                .appendingPathComponent("HootDemo-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
            try? FileManager.default.removeItem(at: base)
            try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            return base
        }

        /// Removes the folders of earlier demo runs whose app is no longer running. The stress
        /// scenario alone writes about 30,000 files, so they add up quickly in UI test runs.
        private static func removeLeftovers() {
            let temporary = FileManager.default.temporaryDirectory
            let names = (try? FileManager.default.contentsOfDirectory(atPath: temporary.path)) ?? []
            for name in names where name.hasPrefix("HootDemo-") {
                guard let pid = Int32(name.dropFirst("HootDemo-".count)),
                      pid != ProcessInfo.processInfo.processIdentifier,
                      kill(pid, 0) != 0 else { continue }
                try? FileManager.default.removeItem(at: temporary.appendingPathComponent(name))
            }
        }

        /// Builds the scenario's repositories and returns the persistence file that lists them.
        /// `failingFetches` names the repositories whose fetch fails; the caller fetches them after starting.
        public static func make(
            _ scenario: Scenario,
            runner: GitRunner
        ) async throws -> (persistence: RepositoryPersistence, failingFetches: [String]) {
            let base = try freshFolder()
            let builder = Builder(base: base, runner: runner)
            let persistence = RepositoryPersistence(fileURL: base.appendingPathComponent("repositories.json"))

            var repositories: [URL] = []
            var failingFetches: [String] = []
            switch scenario {
            case .empty:
                break
            case .clean:
                for name in [
                    "track-api",
                    "web-frontend",
                    "mobile-app",
                    "design-tokens",
                    "billing-service",
                    "data-pipeline",
                    "docs-site",
                    "infra",
                ] {
                    try await repositories.append(builder.clone(name))
                }
            case .mixed, .loading, .groups:
                try await repositories.append(builder.trackAPI())
                try await repositories.append(builder.clone("web-frontend", branch: "feat/login-redesign", behind: 3))
                try await repositories.append(builder.clone("mobile-app", branch: "release/2.4", ahead: 1, behind: 2))
                // Every file already committed, so all seven show as modified (spec 11, state 4).
                try await repositories.append(builder.clone("design-tokens", files: Builder.samplePaths.reduce(into: [:]) {
                    $0[$1] = "original\n"
                }, changes: 7))
                try await repositories.append(builder.clone("billing-service", ahead: 3))
                let pipeline = try await builder.clone("data-pipeline", branch: "develop")
                try await builder.git(
                    ["remote", "set-url", "origin", base.appendingPathComponent("gone/data-pipeline.git").path],
                    in: pipeline
                )
                repositories.append(pipeline)
                failingFetches = ["data-pipeline"]
                try await repositories.append(builder.docsSite())
                try await repositories.append(builder.infra())
                repositories.append(base.appendingPathComponent("old-prototype"))
                try builder.staggerActivity(of: repositories)
            case .edge:
                repositories = try await builder.edgeRepositories()
                failingFetches = ["billing-service"]
            case .stress:
                repositories = try await builder.stressRepositories()
            case .graph, .merge:
                repositories = try await scenario == .graph ? makeGraph(builder: builder) : builder.mergeRepositories()
            }
            try save(repositories, scenario: scenario, to: persistence)
            return (persistence, failingFetches)
        }

        /// Saves the list: billing-service is pinned (it leads the push/pull tier although it's the
        /// least recent there), and the `groups` scenario puts repositories in groups.
        private static func save(_ repositories: [URL], scenario: Scenario, to persistence: RepositoryPersistence) throws {
            let pinned: Set<String> = [.mixed, .loading, .groups].contains(scenario) ? ["billing-service"] : []
            let groups = scenario == .groups ? demoGroups : []
            try persistence.save(
                repositories.map { url in
                    let name = url.lastPathComponent
                    return Repository(
                        path: url,
                        isPinned: pinned.contains(name),
                        groupID: groups.first { $0.members.contains(name) }?.group.id
                    )
                },
                groups: groups.map(\.group)
            )
        }

        /// The `groups` scenario's groups and the repositories in each.
        private static var demoGroups: [(group: RepoGroup, members: Set<String>)] {
            [
                (RepoGroup(name: "Work"), ["track-api", "web-frontend", "billing-service", "data-pipeline"]),
                (RepoGroup(name: "Personal", isCollapsed: true), ["design-tokens", "docs-site"]),
            ]
        }

        struct Builder {
            let base: URL
            let runner: GitRunner

            /// A clone of a fresh remote on `branch`, `behind` commits behind it (a teammate pushed and
            /// the clone fetched), with `ahead` local commits and `changes` uncommitted files.
            func clone(
                _ name: String,
                branch: String = "main",
                files: [String: String] = [:],
                changes: Int = 0,
                ahead: Int = 0,
                behind: Int = 0
            ) async throws -> URL {
                let seed = base.appendingPathComponent("remotes/\(name)-seed")
                let remote = base.appendingPathComponent("remotes/\(name).git")
                let clone = base.appendingPathComponent("code/\(name)")
                try FileManager.default.createDirectory(at: seed, withIntermediateDirectories: true)
                try FileManager.default.createDirectory(at: clone.deletingLastPathComponent(), withIntermediateDirectories: true)
                try await git(["init", "-q", "-b", branch], in: seed)
                try write("# \(name)\n", to: "README.md", in: seed)
                for (path, content) in files {
                    try write(content, to: path, in: seed)
                }
                try await commitAll("Initial commit", in: seed)
                try await git(["clone", "-q", "--bare", seed.path, remote.path], in: base)
                try await git(["clone", "-q", remote.path, clone.path], in: base)
                // So commits made from Hoot work on machines (and CI) without a global Git identity.
                try await git(["config", "user.name", "Hoot Demo"], in: clone)
                try await git(["config", "user.email", "demo@hoot.invalid"], in: clone)
                if behind > 0 {
                    try await git(["remote", "add", "origin", remote.path], in: seed)
                    for index in 1 ... behind {
                        try write("change \(index)\n", to: "teammate-\(index).txt", in: seed)
                        try await commitAll("Teammate change \(index)", in: seed)
                    }
                    try await git(["push", "-q", "origin", branch], in: seed)
                    try await git(["fetch", "-q"], in: clone)
                }
                for index in 0 ..< ahead {
                    try write("local \(index)\n", to: "local-\(index).txt", in: clone)
                    try await commitAll("Local change \(index + 1)", in: clone)
                }
                let paths = Self.samplePaths
                for index in 0 ..< changes {
                    try write(
                        "edited \(index)\nmore\n",
                        to: paths[index % paths.count] + (index < paths.count ? "" : "\(index)"),
                        in: clone
                    )
                }
                return clone
            }

            static let samplePaths = [
                "README.md",
                "src/routes/user.ts",
                "src/app.ts",
                "package.json",
                "docs/setup.md",
                "tokens/color.json",
                "tokens/space.json",
            ]

            /// Staggered last activity for the mixed scenario, so each tier shows the recent-first order
            /// (R1) rather than the order the repositories were just created in.
            func staggerActivity(of repositories: [URL]) throws {
                let minutesAgo: [String: Double] = [
                    "track-api": 2, "design-tokens": 45,
                    "web-frontend": 60, "mobile-app": 180, "billing-service": 1440,
                    "infra": 2880, "docs-site": 7200,
                ]
                for repo in repositories {
                    guard let minutes = minutesAgo[repo.lastPathComponent] else { continue }
                    try backdate(repo, by: minutes * 60)
                }
            }

            /// Sets the repository's last Git action and every working tree file to `interval` ago.
            func backdate(_ repo: URL, by interval: TimeInterval) throws {
                let date = Date(timeIntervalSinceNow: -interval)
                let fileManager = FileManager.default
                var paths = [repo.appendingPathComponent(".git/logs/HEAD").path]
                let files = fileManager.enumerator(at: repo, includingPropertiesForKeys: nil)
                while let file = files?.nextObject() as? URL {
                    if file.lastPathComponent == ".git" {
                        files?.skipDescendants()
                        continue
                    }
                    paths.append(file.path)
                }
                for path in paths {
                    try fileManager.setAttributes([.modificationDate: date], ofItemAtPath: path)
                }
            }

            func write(_ content: String, to path: String, in repo: URL) throws {
                let file = repo.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try content.write(to: file, atomically: true, encoding: .utf8)
            }

            func commitAll(_ message: String, in repo: URL) async throws {
                try await git(["add", "-A"], in: repo)
                try await git(
                    ["-c", "user.name=Hoot Demo", "-c", "user.email=demo@hoot.invalid", "commit", "-q", "-m", message],
                    in: repo
                )
            }

            func git(_ args: [String], in dir: URL) async throws {
                let result = try await runner.run(args, in: dir, readOnly: false, timeout: .seconds(30))
                guard result.succeeded else {
                    throw GitError(kind: .unknown, command: args, exitCode: result.exitCode, output: result.stderr)
                }
            }
        }
    }
#endif
