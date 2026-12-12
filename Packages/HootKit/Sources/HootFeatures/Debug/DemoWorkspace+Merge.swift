#if DEBUG
    import Foundation

    extension DemoWorkspace.Builder {
        /// The `merge` scenario (Phase 22): web-app on `main`, with `feature/login`, which merges cleanly
        /// (a merge commit: main has a commit of its own), `feature/theme`, which conflicts in
        /// `src/theme.css`, `docs/changelog`, which fast-forwards, and the remote-only `origin/fix/typo`.
        func mergeRepositories() async throws -> [URL] {
            let repo = try await clone("web-app", files: [
                "src/theme.css": ":root {\n  --accent: #3366ff;\n  --radius: 6px;\n}\n",
                "src/app.ts": "export const app = 'web-app'\n",
            ])
            let seed = base.appendingPathComponent("remotes/web-app-seed")
            let remote = base.appendingPathComponent("remotes/web-app.git")
            try await git(["remote", "add", "origin", remote.path], in: seed)
            try await git(["switch", "-q", "-c", "fix/typo"], in: seed)
            try write("# web-app\n\nThe web app.\n", to: "README.md", in: seed)
            try await commitAll("Fix typo in README", in: seed)
            try await git(["push", "-q", "origin", "fix/typo"], in: seed)
            try await git(["switch", "-q", "main"], in: seed)
            try await git(["fetch", "-q"], in: repo)

            try await git(["switch", "-q", "-c", "feature/login"], in: repo)
            try write("export function login() {}\n", to: "src/login.ts", in: repo)
            try await commitAll("Add login form", in: repo)
            try write("export function login() {}\nexport function logout() {}\n", to: "src/login.ts", in: repo)
            try await commitAll("Add logout", in: repo)
            try write("# Login\n\nSign in with your email.\n", to: "docs/login.md", in: repo)
            try await commitAll("Document login", in: repo)

            try await git(["switch", "-q", "-c", "feature/theme", "main"], in: repo)
            try write(":root {\n  --accent: #ff6633;\n  --radius: 6px;\n}\n", to: "src/theme.css", in: repo)
            try await commitAll("Warmer accent colour", in: repo)

            try await git(["switch", "-q", "main"], in: repo)
            try write(":root {\n  --accent: #2255dd;\n  --radius: 6px;\n}\n", to: "src/theme.css", in: repo)
            try await commitAll("Darker accent for contrast", in: repo)
            try await git(["switch", "-q", "-c", "docs/changelog"], in: repo)
            try write("# Changelog\n\n- Darker accent\n", to: "CHANGELOG.md", in: repo)
            try await commitAll("Start a changelog", in: repo)
            try await git(["switch", "-q", "main"], in: repo)

            let api = try await clone("api")
            return [repo, api]
        }
    }
#endif
