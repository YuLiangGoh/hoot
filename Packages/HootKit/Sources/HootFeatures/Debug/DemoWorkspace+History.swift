#if DEBUG
    import Foundation

    extension DemoWorkspace.Builder {
        /// docs-site for `mixed`: a history worth opening (Phase 12). A commit with a body, written by
        /// someone else than its committer, that renames a file; a merge of a feature branch; all pushed.
        /// Its remote reads as GitHub (an `insteadOf` rewrite sends Git to the local one), so the detail
        /// offers Open on GitHub.
        func docsSite() async throws -> URL {
            let repo = try await clone("docs-site", files: ["docs/setup.md": Self.setup, "docs/index.md": "# Docs\n"])
            let web = "https://github.com/hoot-demo/docs-site.git"
            let remote = base.appendingPathComponent("remotes/docs-site.git").path
            try await git(["config", "url.\(remote).insteadOf", web], in: repo)
            try await git(["remote", "set-url", "origin", web], in: repo)

            try await git(["mv", "docs/setup.md", "docs/getting-started.md"], in: repo)
            try write(Self.setup + "\n## Next steps\n\nRead the guides.\n", to: "docs/getting-started.md", in: repo)
            try write("# Docs\n\n- [Getting started](getting-started.md)\n", to: "docs/index.md", in: repo)
            try await git(["add", "-A"], in: repo)
            try await git(
                [
                    "-c", "user.name=Hoot Demo", "-c", "user.email=demo@hoot.invalid",
                    "commit", "-q", "--author", "Ada Lovelace <ada@example.com>",
                    "-m", "Rename the setup guide to Getting started",
                    "-m", "It's the first page people open, so it says what it is.\nThe index links to it under its new name.",
                ],
                in: repo
            )

            try await git(["switch", "-q", "-c", "feature/search"], in: repo)
            try write("# Search\n\nPress / to search the docs.\n", to: "docs/search.md", in: repo)
            try await commitAll("Document search", in: repo)
            try await git(["switch", "-q", "main"], in: repo)
            try await git(
                [
                    "-c",
                    "user.name=Hoot Demo",
                    "-c",
                    "user.email=demo@hoot.invalid",
                    "merge",
                    "-q",
                    "--no-ff",
                    "--no-edit",
                    "feature/search",
                ],
                in: repo
            )
            try await git(["push", "-q", "origin", "main"], in: repo)
            try await git(["branch", "-q", "-D", "feature/search"], in: repo)
            return repo
        }

        static let setup = """
        # Setup

        Install the tools, then run `make docs`.

        """
    }
#endif
