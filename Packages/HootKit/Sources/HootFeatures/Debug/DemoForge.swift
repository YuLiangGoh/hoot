#if DEBUG
    import Foundation
    import HootCore

    /// Pull request status for the demo repositories (Phase 20), with `-HootDemoPullRequests`: every
    /// badge state, without the network, your Keychain or `gh`.
    public enum DemoForge {
        /// The forge and answer for each of `mixed`'s repositories.
        static let fixtures: [String: (kind: ForgeKind, answer: Result<ForgeLookup, ForgeError>)] = [
            "web-frontend": (.github, .success(.pullRequest(PullRequest(
                number: 128,
                title: "Redesign the login page",
                url: page(.github, "web-frontend", 128),
                state: .open,
                checks: .failing,
                review: .changesRequested
            )))),
            "mobile-app": (.gitlab, .success(.pullRequest(PullRequest(
                number: 57,
                title: "Release 2.4",
                url: page(.gitlab, "mobile-app", 57),
                state: .draft,
                checks: .running
            )))),
            "design-tokens": (.github, .success(.pullRequest(PullRequest(
                number: 42,
                title: "Dark mode tokens",
                url: page(.github, "design-tokens", 42),
                state: .open,
                checks: .passing,
                review: .approved
            )))),
            "docs-site": (.gitlab, .success(.pullRequest(PullRequest(
                number: 12,
                title: "Getting started guide",
                url: page(.gitlab, "docs-site", 12),
                state: .merged,
                checks: .passing
            )))),
            "billing-service": (.github, .success(.none(isDefaultBranch: true))),
            "data-pipeline": (.github, .success(.none(isDefaultBranch: false))),
            "infra": (.gitlab, .failure(.tokenRejected)),
        ]

        /// The demo pull request's page: `https://github.com/acme/<name>/pull/<number>`.
        private static func page(_ kind: ForgeKind, _ name: String, _ number: Int) -> URL {
            let path = kind == .github ? "pull/\(number)" : "-/merge_requests/\(number)"
            return URL(string: "https://\(kind.defaultHost)/acme/\(name)/\(path)")!
        }

        public struct Client: ForgeClient {
            public init() {}

            public func lookup(
                _ repository: ForgeRepository,
                branch _: String,
                token _: String
            ) async throws(ForgeError) -> ForgeLookup {
                let name = String(repository.path.split(separator: "/").last ?? "")
                guard let fixture = fixtures[name] else { return .none(isDefaultBranch: false) }
                return try fixture.answer.get()
            }

            public func verify(_: ForgeAccount, token _: String) async throws(ForgeError) -> String {
                "hoot-demo"
            }

            public func addSSHKey(
                _: String,
                title _: String,
                to _: ForgeAccount,
                token _: String
            ) async throws(SSHUploadError) -> SSHKeyUpload {
                .added
            }
        }

        /// A store answering from `fixtures`, with a github.com and a gitlab.com account signed in with a demo token.
        @MainActor
        public static func store(for repositories: RepositoryStore) -> PullRequestStore {
            let tokens = ForgeTokenProvider(
                cli: CLITokenReader(directories: []),
                store: InMemoryTokenStore(["github.com": "demo", "gitlab.com": "demo"])
            )
            let store = PullRequestStore(client: Client(), tokens: tokens) { [weak repositories] id, _ in
                guard let item = repositories?.items.first(where: { $0.id == id }),
                      let branch = item.snapshot.status?.branch, let head = branch.head,
                      let fixture = fixtures[item.repository.displayName]
                else { return nil }
                let path = "acme/\(item.repository.displayName)"
                let repository = ForgeRepository(
                    kind: fixture.kind,
                    path: path,
                    webURL: URL(string: "https://\(fixture.kind.defaultHost)/\(path)")!
                )
                return PullRequestTarget(repository: repository, branch: head, isPushed: branch.upstream != nil)
            }
            store.accounts = ForgeKind.allCases.map { ForgeAccount.cloud($0) }
            store.ssh = ssh
            return store
        }

        /// SSH for demo runs, never `~/.ssh` or the Keychain: keys go to a folder in the temporary directory,
        /// github.com accepts a key; gitlab.com needs its host key trusted, then a key generated there.
        public static var ssh: SSHSetup {
            let home = FileManager.default.temporaryDirectory
                .appendingPathComponent("HootDemoSSH-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
            let keygen = ToolRunner.run(timeout: 20)
            return SSHSetup(home: home) { tool, arguments, environment in
                switch tool.lastPathComponent {
                case "ssh-keygen":
                    return await keygen(tool, arguments, environment)
                case "ssh-add":
                    return ToolOutput(status: 0, output: "Identity added")
                case "ssh-keyscan":
                    // gitlab.com's published Ed25519 key, so Trust Host Key… shows a match.
                    let key = "gitlab.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAfuCHKVTjquxvt6CM6tdG4SLp1Btn/nOeHHE5UOzRdf"
                    return ToolOutput(status: 0, output: arguments.last == "gitlab.com" ? key : "")
                default:
                    let host = arguments.last ?? ""
                    let generated = FileManager.default
                        .fileExists(atPath: home.appendingPathComponent(".ssh/hoot_gitlab_com").path)
                    if host.hasSuffix("github.com") {
                        return ToolOutput(
                            status: 1,
                            output: "Hi hoot-demo! You've successfully authenticated, but GitHub does not provide shell access."
                        )
                    }
                    // gitlab.com starts untrusted, so the checklist begins at its first step.
                    let hostname = String(host.split(separator: "@").last ?? "")
                    let knownHosts = (
                        try? String(contentsOf: home.appendingPathComponent(".ssh/known_hosts"), encoding: .utf8)
                    ) ??
                        ""
                    if !knownHosts.split(separator: "\n").contains(where: { $0.hasPrefix("\(hostname) ") }) {
                        return ToolOutput(status: 255, output: "Host key verification failed.")
                    }
                    return generated
                        ? ToolOutput(status: 0, output: "Welcome to GitLab, @hoot-demo!")
                        : ToolOutput(status: 255, output: "\(host): Permission denied (publickey).")
                }
            }
        }

        /// Repositories that never touch your Keychain or `gh`: demo runs without `-HootDemoPullRequests`.
        public static var offlineTokens: ForgeTokenProvider {
            ForgeTokenProvider(cli: CLITokenReader(directories: []), store: InMemoryTokenStore())
        }
    }
#endif
