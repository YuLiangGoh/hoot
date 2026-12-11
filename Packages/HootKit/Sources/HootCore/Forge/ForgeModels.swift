import Foundation
import HootGit

/// A platform that hosts repositories and their pull requests (Phase 20): GitHub and GitLab, on their
/// own sites or self-hosted (an account in Settings → Accounts names the host).
public enum ForgeKind: String, Sendable, Codable, CaseIterable, Identifiable {
    case github, gitlab

    public var id: String {
        rawValue
    }

    /// "GitHub".
    public var name: String {
        switch self {
        case .github: "GitHub"
        case .gitlab: "GitLab"
        }
    }

    /// The platform's own site.
    public var defaultHost: String {
        switch self {
        case .github: "github.com"
        case .gitlab: "gitlab.com"
        }
    }

    /// The forge's own command-line tool, whose sign-in Hoot reuses.
    public var cliName: String {
        switch self {
        case .github: "gh"
        case .gitlab: "glab"
        }
    }

    /// Each forge's own word: GitHub has pull requests, GitLab merge requests.
    public var requestNoun: String {
        switch self {
        case .github: "pull request"
        case .gitlab: "merge request"
        }
    }

    /// "Pull Request", for menu items.
    public var requestTitle: String {
        switch self {
        case .github: "Pull Request"
        case .gitlab: "Merge Request"
        }
    }

    /// "#128" on GitHub, "!128" on GitLab.
    public var numberPrefix: String {
        switch self {
        case .github: "#"
        case .gitlab: "!"
        }
    }
}

/// A repository on a forge, read from its remote's URL.
public struct ForgeRepository: Sendable, Equatable, Hashable {
    public var kind: ForgeKind
    /// "owner/repo", or GitLab's "group/subgroup/repo".
    public var path: String
    /// The repository's page, e.g. https://github.com/owner/repo.
    public var webURL: URL

    public init(kind: ForgeKind, path: String, webURL: URL) {
        self.kind = kind
        self.path = path
        self.webURL = webURL
    }

    /// The repository a remote's page names, when an account in `accounts` is for its host;
    /// `nil` for any other host. Its page is on the account's host, port included.
    public init?(page: URL, accounts: [ForgeAccount]) {
        guard let host = page.host?.lowercased(),
              let account = accounts.first(where: { $0.hostname == host })
        else { return nil }
        let path = page.path.split(separator: "/").joined(separator: "/")
        guard path.contains("/"), let webURL = URL(string: "https://\(account.host)/\(path)") else { return nil }
        self.init(kind: account.kind, path: path, webURL: webURL)
    }

    /// "github.com", or "git.example.com:8443" with a port.
    public var host: String {
        let name = webURL.host?.lowercased() ?? ""
        return webURL.port.map { "\(name):\($0)" } ?? name
    }

    /// The host without its port.
    public var hostname: String {
        webURL.host?.lowercased() ?? ""
    }

    /// "GitHub", or the host for a self-hosted one.
    public var siteName: String {
        kind.siteName(host: host)
    }

    /// The forge's page for opening a pull request from `branch`.
    public func newRequestURL(branch: String) -> URL {
        switch kind {
        case .github:
            // Branch names may hold slashes, which the compare page takes as they are.
            let encoded = branch.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? branch
            return URL(string: webURL.absoluteString + "/compare/" + encoded + "?expand=1") ?? webURL
        case .gitlab:
            var components = URLComponents(
                url: webURL.appendingPathComponent("-/merge_requests/new"),
                resolvingAgainstBaseURL: false
            )
            components?.queryItems = [URLQueryItem(name: "merge_request[source_branch]", value: branch)]
            return components?.url ?? webURL
        }
    }
}

/// A pull request (or merge request) for the current branch.
public struct PullRequest: Sendable, Equatable {
    public enum State: String, Sendable, CaseIterable {
        case open, draft, merged, closed
    }

    /// The combined state of its checks (GitHub's status checks, GitLab's pipeline).
    public enum Checks: String, Sendable, CaseIterable {
        case passing, failing, running, none
    }

    public enum Review: String, Sendable, CaseIterable {
        case approved, changesRequested, reviewRequired
    }

    public var number: Int
    public var title: String
    public var url: URL
    public var state: State
    public var checks: Checks
    /// `nil` when the forge doesn't say (no review rules).
    public var review: Review?

    public init(number: Int, title: String, url: URL, state: State, checks: Checks = .none, review: Review? = nil) {
        self.number = number
        self.title = title
        self.url = url
        self.state = state
        self.checks = checks
        self.review = review
    }

    /// Open or draft: still being worked on.
    public var isActive: Bool {
        state == .open || state == .draft
    }
}

/// What the forge says about a branch.
public enum ForgeLookup: Sendable, Equatable {
    case pullRequest(PullRequest)
    /// No pull request from this branch. `isDefaultBranch` when it's the repository's default
    /// branch, which pull requests go into rather than come from.
    case none(isDefaultBranch: Bool)
}

/// Why the forge couldn't be asked. Shown in the badge's tooltip and in Settings → Accounts, never
/// in the way of Git.
public enum ForgeError: Error, Sendable, Equatable {
    /// Status is on, but there's no `gh`/`glab` sign-in and no token in Settings.
    case noToken
    /// 401: expired or revoked.
    case tokenRejected
    /// The organisation uses SAML single sign-on and the token isn't authorised for it.
    case ssoRequired(URL?)
    case rateLimited(resetsAt: Date?)
    /// Offline, VPN down, DNS.
    case unreachable
    /// 404, or no access with this token: the two look the same from outside.
    case repositoryNotFound
    /// Anything else the forge answered (a 5xx, an unreadable response).
    case unexpected(status: Int)
    case cancelled
}

/// Where a forge's token comes from.
public enum TokenSource: Sendable, Equatable {
    /// The forge's command-line tool (`gh`, `glab`), signed in.
    case cli(String)
    /// Pasted in Settings → Accounts and kept in the Keychain.
    case personalAccessToken
}

public struct ForgeToken: Sendable, Equatable {
    public var value: String
    public var source: TokenSource

    public init(value: String, source: TokenSource) {
        self.value = value
        self.source = source
    }
}
