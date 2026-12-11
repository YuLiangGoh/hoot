import Foundation

/// One forge account in Settings → Accounts: a platform on a host, github.com and gitlab.com or a
/// self-hosted GitLab and GitHub Enterprise.
///
/// One account per host for now. Its token is kept under the host's name, so the tokens saved before
/// accounts existed (one per platform, under github.com and gitlab.com) still belong to their host.
public struct ForgeAccount: Sendable, Codable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var kind: ForgeKind
    /// "github.com", "gitlab.example.com", or with a port, "gitlab.example.com:8443". Lowercased.
    public var host: String
    /// Whether its repositories' status is shown. On when added: adding the account is the opt-in.
    public var isEnabled: Bool
    /// Who the last successful Test Connection signed in as.
    public var login: String?

    public init(id: UUID = UUID(), kind: ForgeKind, host: String, isEnabled: Bool = true, login: String? = nil) {
        self.id = id
        self.kind = kind
        self.host = host
        self.isEnabled = isEnabled
        self.login = login
    }

    /// The platform's own site: github.com or gitlab.com.
    public static func cloud(_ kind: ForgeKind, isEnabled: Bool = true) -> ForgeAccount {
        ForgeAccount(kind: kind, host: kind.defaultHost, isEnabled: isEnabled)
    }

    /// The host without its port, as remotes and URLs name it.
    public var hostname: String {
        Self.hostname(host)
    }

    /// github.com or gitlab.com rather than a self-hosted one.
    public var isCloud: Bool {
        host == kind.defaultHost
    }

    /// "GitHub", or the host for a self-hosted one, in messages ("Couldn’t reach git.example.com").
    public var siteName: String {
        kind.siteName(host: host)
    }

    /// "GitLab (git.example.com)", the account's heading.
    public var title: String {
        "\(kind.name) (\(host))"
    }

    /// Where a personal access token is created.
    public var newTokenURL: URL {
        kind.newTokenURL(host: host)
    }

    /// Whether `repository` is on this account's platform and host.
    public func serves(_ repository: ForgeRepository) -> Bool {
        repository.kind == kind && repository.hostname == hostname
    }

    static func hostname(_ host: String) -> String {
        String(host.split(separator: ":", maxSplits: 1).first ?? "")
    }

    // MARK: - Adding

    public enum HostProblem: Error, Equatable, Sendable {
        case invalid
        case duplicate(String)

        /// What's wrong and what to do (copy rules: what, why, what next).
        public var message: String {
            switch self {
            case .invalid: "Enter a host name, like gitlab.example.com."
            case let .duplicate(host): "\(host) is already in the list. Each host has one account for now."
            }
        }
    }

    /// The host as typed, made plain: `https://Git.Example.com/` → `git.example.com`. A port is kept;
    /// a scheme, a path and a trailing dot are dropped.
    public static func normalizedHost(_ text: String) -> String? {
        var host = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for scheme in ["https://", "http://"] where host.hasPrefix(scheme) {
            host.removeFirst(scheme.count)
        }
        if let slash = host.firstIndex(of: "/") {
            host = String(host[..<slash])
        }
        if let atSign = host.lastIndex(of: "@") {
            host = String(host[host.index(after: atSign)...])
        }
        let parts = host.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return nil }
        var name = String(parts[0])
        while name.hasSuffix(".") {
            name.removeLast()
        }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789.-")
        guard !name.isEmpty, name.unicodeScalars.allSatisfy(allowed.contains),
              !name.hasPrefix("."), !name.hasPrefix("-"), !name.contains("..")
        else { return nil }
        if parts.count == 2 {
            guard let port = Int(parts[1]), (1 ... 65535).contains(port) else { return nil }
            return "\(name):\(port)"
        }
        return name
    }

    /// The host for a new account, or why it can't be added.
    public static func validateNewHost(_ text: String, among accounts: [ForgeAccount]) -> Result<String, HostProblem> {
        guard let host = normalizedHost(text) else { return .failure(.invalid) }
        let name = hostname(host)
        if accounts.contains(where: { $0.hostname == name }) {
            return .failure(.duplicate(name))
        }
        return .success(host)
    }
}

public extension ForgeKind {
    /// "GitHub" on its own site, the host anywhere else.
    func siteName(host: String) -> String {
        host == defaultHost ? name : ForgeAccount.hostname(host)
    }

    /// GitHub's GraphQL endpoint (api.github.com, `<host>/api/graphql` on GitHub Enterprise Server,
    /// `api.<host>` on GHE.com), or GitLab's REST root (`<host>/api/v4`).
    func apiURL(host: String) -> URL {
        let url = switch self {
        case .github where host == defaultHost: "https://api.github.com/graphql"
        case .github where ForgeAccount.hostname(host).hasSuffix(".ghe.com"): "https://api.\(host)/graphql"
        case .github: "https://\(host)/api/graphql"
        case .gitlab: "https://\(host)/api/v4"
        }
        return URL(string: url)!
    }

    /// Where a personal access token is created on `host`.
    func newTokenURL(host: String) -> URL {
        switch self {
        case .github where host == defaultHost:
            URL(string: "https://github.com/settings/personal-access-tokens/new")!
        case .github:
            URL(string: "https://\(host)/settings/tokens/new?description=Hoot&scopes=repo")!
        case .gitlab:
            URL(string: "https://\(host)/-/user_settings/personal_access_tokens?name=Hoot&scopes=read_api")!
        }
    }
}
