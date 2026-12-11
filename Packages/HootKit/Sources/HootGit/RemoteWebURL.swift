import Foundation

/// A remote's repository page on GitHub, GitLab or Bitbucket, read from its Git URL, for
/// Open on GitHub (Phase 12). Other hosts have no known commit page, so they give `nil`.
public struct RemoteWebURL: Sendable, Equatable {
    public enum Host: String, Sendable, Equatable {
        case github, gitlab, bitbucket

        /// "GitHub", for "Open on GitHub".
        public var name: String {
            switch self {
            case .github: "GitHub"
            case .gitlab: "GitLab"
            case .bitbucket: "Bitbucket"
            }
        }
    }

    public var host: Host
    /// The repository's page, e.g. https://github.com/owner/repo.
    public var repository: URL

    public init(host: Host, repository: URL) {
        self.host = host
        self.repository = repository
    }

    /// Reads `git@host:owner/repo.git`, `ssh://git@host:2222/owner/repo.git`, `https://host/owner/repo`
    /// and `git://host/owner/repo`. GitLab's subgroups (`group/subgroup/repo`) keep every level.
    public init?(remoteURL raw: String) {
        guard let page = Self.page(remoteURL: raw), let name = page.host, let host = Self.host(for: name) else { return nil }
        self.init(host: host, repository: page)
    }

    /// The repository's page on whatever host the remote names, known or not (a self-hosted GitLab
    /// at `git.example.com`, say). Settings → Accounts decides what the host is.
    public static func page(remoteURL raw: String) -> URL? {
        let remote = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = split(remote) else { return nil }
        var segments = parts.path.split(separator: "/").map(String.init)
        if let last = segments.last, last.hasSuffix(".git") {
            segments[segments.count - 1] = String(last.dropLast(4))
        }
        segments.removeAll { $0.isEmpty }
        guard segments.count >= 2, !segments.contains(where: { $0 == "." || $0 == ".." }) else { return nil }

        var components = URLComponents()
        components.scheme = parts.isPlainHTTP ? "http" : "https"
        components.host = parts.host.web
        components.port = parts.port
        components.path = "/" + segments.joined(separator: "/")
        return components.url
    }

    /// The page of one commit.
    public func commit(_ hash: String) -> URL {
        let path = switch host {
        case .github: "commit/\(hash)"
        case .gitlab: "-/commit/\(hash)"
        case .bitbucket: "commits/\(hash)"
        }
        return repository.appendingPathComponent(path, isDirectory: false)
    }

    // MARK: - Parsing

    /// The host as written, and as its website is named. SSH aliases for a second key
    /// (`github.com-work` in `~/.ssh/config`) and `ssh.github.com` are the same site.
    private struct HostName {
        var host: String
        var web: String
    }

    private struct Parts {
        var host: HostName
        /// Kept for HTTP, not for SSH.
        var port: Int?
        var path: String
        var isPlainHTTP: Bool
    }

    private static func split(_ remote: String) -> Parts? {
        if let schemeEnd = remote.range(of: "://") {
            let scheme = remote[..<schemeEnd.lowerBound].lowercased()
            guard ["https", "http", "ssh", "git", "git+ssh", "ssh+git"].contains(scheme),
                  let components = URLComponents(string: remote), let host = components.host, !host.isEmpty
            else { return nil }
            let isWeb = scheme == "https" || scheme == "http"
            return Parts(
                host: webHost(host),
                port: isWeb ? components.port : nil,
                path: components.path,
                isPlainHTTP: scheme == "http"
            )
        }
        // scp-like: [user@]host:path. A colon after a slash (or none) means a local path.
        guard let colon = remote.firstIndex(of: ":"), !remote[..<colon].contains("/") else { return nil }
        var host = remote[..<colon]
        if let atSign = host.lastIndex(of: "@") {
            host = host[host.index(after: atSign)...]
        }
        guard !host.isEmpty else { return nil }
        return Parts(host: webHost(String(host)), path: String(remote[remote.index(after: colon)...]), isPlainHTTP: false)
    }

    private static func webHost(_ host: String) -> HostName {
        let lower = host.lowercased()
        for site in ["github.com", "gitlab.com", "bitbucket.org"] where lower == "ssh.\(site)" || lower.hasPrefix("\(site)-") {
            return HostName(host: site, web: site)
        }
        return HostName(host: lower, web: lower)
    }

    private static func host(for name: String) -> Host? {
        switch name {
        case "github.com": .github
        case "bitbucket.org": .bitbucket
        // gitlab.com, and self-hosted GitLab, which is usually named for it (gitlab.example.com).
        case let name where name == "gitlab.com" || name.split(separator: ".").contains(where: { $0.hasPrefix("gitlab") }):
            .gitlab
        default: nil
        }
    }
}
