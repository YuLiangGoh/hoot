#if DEBUG
    import Foundation

    extension DemoWorkspace.Builder {
        /// Spec 11's edge states that `mixed` doesn't cover, and Git's own (Phase 8). Each repository is
        /// named for what it shows in the UI tests.
        func edgeRepositories() async throws -> [URL] {
            // 2: Scan Folder… on this finds nothing.
            try FileManager.default.createDirectory(
                at: base.appendingPathComponent("no-repositories/notes"),
                withIntermediateDirectories: true
            )
            return try await edgeChanges() + edgeProblems() + gitEdgeCases()
        }

        /// 5 and 11: every kind of change, and no commits yet.
        private func edgeChanges() async throws -> [URL] {
            var repositories: [URL] = []
            // 5: added, deleted, renamed, modified and untracked files.
            let frontend = try await clone("web-frontend", files: [
                "src/app.ts": "app\n", "src/old-name.ts": "old\n", "docs/setup.md": "setup\n",
            ])
            try write("app\nchanged\n", to: "src/app.ts", in: frontend)
            try FileManager.default.removeItem(at: frontend.appendingPathComponent("docs/setup.md"))
            try await git(["mv", "src/old-name.ts", "src/new-name.ts"], in: frontend)
            try write("new\n", to: "src/added.ts", in: frontend)
            try await git(["add", "src/added.ts"], in: frontend)
            try write("scratch\n", to: "notes.txt", in: frontend)
            repositories.append(frontend)

            // 11: a repository without commits yet.
            let fresh = base.appendingPathComponent("code/new-service")
            try FileManager.default.createDirectory(at: fresh, withIntermediateDirectories: true)
            try await git(["init", "-q", "-b", "main"], in: fresh)
            try write("# new-service\n", to: "README.md", in: fresh)
            repositories.append(fresh)
            return repositories
        }

        /// 14 to 16: a slow fetch, an authentication failure and a pull that conflicts.
        private func edgeProblems() async throws -> [URL] {
            var repositories: [URL] = []
            // 15: fetching fails on authentication (the caller fetches it).
            let billing = try await clone("billing-service")
            try await fakeRemote(billing, script: """
            echo "remote: Invalid username or password." >&2
            echo "fatal: Authentication failed for 'https://github.com/acme/billing-service.git/'" >&2
            exit 128
            """)
            repositories.append(billing)

            // 16: Pull stops on a conflict: both sides changed README.md.
            let mobile = try await clone("mobile-app", branch: "release/2.4")
            try await git(["config", "pull.rebase", "false"], in: mobile)
            try write("# mobile-app\nlocal edit\n", to: "README.md", in: mobile)
            try await commitAll("Local README edit", in: mobile)
            try await teammateCommit(
                "mobile-app",
                branch: "release/2.4",
                path: "README.md",
                content: "# mobile-app\nteammate edit\n"
            )
            try await git(["fetch", "-q"], in: mobile)
            repositories.append(mobile)

            // 14: a fetch that takes a while, so "Fetching…" can be seen.
            let pipeline = try await clone("data-pipeline", branch: "develop")
            try await fakeRemote(pipeline, script: "sleep 20\nexit 128")
            repositories.append(pipeline)
            return repositories
        }

        /// An unfinished merge, a detached HEAD, a renamed branch and a submodule.
        private func gitEdgeCases() async throws -> [URL] {
            var repositories: [URL] = []
            // An unfinished merge, stopped on a conflict.
            let infra = try await clone("infra")
            try await git(["switch", "-q", "-c", "feature"], in: infra)
            try write("feature\n", to: "README.md", in: infra)
            try await commitAll("Feature README", in: infra)
            try await git(["switch", "-q", "main"], in: infra)
            try write("main\n", to: "README.md", in: infra)
            try await commitAll("Main README", in: infra)
            _ = try? await git(["merge", "feature"], in: infra)
            repositories.append(infra)

            // Detached HEAD.
            let docs = try await clone("docs-site")
            try await git(["switch", "-q", "--detach", "HEAD"], in: docs)
            try write("draft\n", to: "draft.md", in: docs)
            repositories.append(docs)

            // A branch renamed after it was pushed: it still tracks origin/main.
            let api = try await clone("track-api", ahead: 1)
            try await git(["branch", "-m", "main", "trunk"], in: api)
            repositories.append(api)

            // A submodule that points at a new commit.
            let library = try await clone("design-tokens")
            let shell = try await clone("app-shell")
            try await git(
                ["-c", "protocol.file.allow=always", "submodule", "add", "-q", library.path, "vendor/design-tokens"],
                in: shell
            )
            try await commitAll("Add design-tokens", in: shell)
            try await git(["push", "-q"], in: shell)
            let vendored = shell.appendingPathComponent("vendor/design-tokens")
            try write("tokens\n", to: "tokens.json", in: vendored)
            try await commitAll("Update tokens", in: vendored)
            repositories.append(shell)
            return repositories
        }

        /// 50 repositories (spec 13: many repositories), one with 5,000 changed files and one with
        /// 20,000 tracked files, for the performance targets.
        func stressRepositories() async throws -> [URL] {
            var repositories: [URL] = []
            let big = try await clone("monorepo")
            for folder in 0 ..< 200 {
                for file in 0 ..< 100 {
                    try write("// \(folder)/\(file)\n", to: "packages/p\(folder)/src/file\(file).ts", in: big)
                }
            }
            try await commitAll("Add 20,000 files", in: big)
            try await git(["push", "-q"], in: big)
            repositories.append(big)

            let generated = try await clone("generated-assets")
            for index in 0 ..< 5000 {
                try write("asset \(index)\n", to: "assets/a\(index / 100)/asset\(index).txt", in: generated)
            }
            repositories.append(generated)

            for index in 1 ... 48 {
                let name = String(format: "service-%02d", index)
                try await repositories.append(clone(
                    name,
                    changes: index % 4 == 0 ? index % 7 + 1 : 0,
                    ahead: index % 5 == 0 ? 1 : 0,
                    behind: index % 6 == 0 ? 2 : 0
                ))
            }
            return repositories
        }

        /// Points `origin` at a script, so fetching or pushing behaves like a failing server.
        /// (`ext::` doesn't understand shell quoting, so the transport is a script file.)
        func fakeRemote(_ repo: URL, script: String) async throws {
            let file = base.appendingPathComponent("remotes/\(repo.lastPathComponent)-fake.sh")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "#!/bin/sh\n\(script)\n".write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            try await git(["config", "protocol.ext.allow", "always"], in: repo)
            try await git(["remote", "set-url", "origin", "ext::\(file.path)"], in: repo)
        }

        /// A teammate pushes a commit changing `path` to the repository's remote.
        func teammateCommit(_ name: String, branch: String, path: String, content: String) async throws {
            let seed = base.appendingPathComponent("remotes/\(name)-seed")
            let remote = base.appendingPathComponent("remotes/\(name).git")
            try write(content, to: path, in: seed)
            try await commitAll("Teammate edit", in: seed)
            try await git(["push", "-q", remote.path, branch], in: seed)
        }
    }
#endif
