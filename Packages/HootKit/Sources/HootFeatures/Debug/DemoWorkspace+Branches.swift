#if DEBUG
    import Foundation

    extension DemoWorkspace.Builder {
        /// infra for `mixed`: clean on `main`, with another local branch and a remote-only branch
        /// for testing the branch switcher (Phase 14).
        func infra() async throws -> URL {
            let repo = try await clone("infra")
            let seed = base.appendingPathComponent("remotes/infra-seed")
            let remote = base.appendingPathComponent("remotes/infra.git")
            try await git(["remote", "add", "origin", remote.path], in: seed)
            try await git(["switch", "-q", "-c", "chore/upgrade-deps"], in: seed)
            try write("terraform = \"1.9\"\n", to: "versions.tf", in: seed)
            try await commitAll("Bump terraform", in: seed)
            try await git(["push", "-q", "origin", "chore/upgrade-deps"], in: seed)
            try await git(["switch", "-q", "main"], in: seed)
            try await git(["fetch", "-q"], in: repo)

            try await git(["switch", "-q", "-c", "feat/terraform-v2"], in: repo)
            try write("provider {}\n", to: "main.tf", in: repo)
            try await commitAll("Draft terraform v2", in: repo)
            // Stash 1: created on feat/terraform-v2 with tracked + untracked changes (Phase 15).
            try write("provider \"aws\" {}\n", to: "main.tf", in: repo)
            try write("region = \"us-east-1\"\n", to: "dev.tfvars", in: repo)
            try await git(["stash", "push", "--include-untracked", "-m", "WIP provider config"], in: repo)
            try await git(["switch", "-q", "main"], in: repo)
            // Stash 2: created on main.
            try write("# infra notes\n", to: "README.md", in: repo)
            try await git(["stash", "push", "--include-untracked", "-m", "Draft runbook notes"], in: repo)
            return repo
        }
    }
#endif
