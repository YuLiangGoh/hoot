import Foundation

/// The remote a repository pushes and pulls through: the current branch's, else `origin` or the only one.
public struct TrackedRemote: Sendable, Equatable {
    public var name: String
    /// As configured (`remote.<name>.url`), not rewritten by `insteadOf`.
    public var url: String

    public init(name: String, url: String) {
        self.name = name
        self.url = url
    }

    /// Over HTTPS (or HTTP) rather than SSH.
    public var isHTTP: Bool {
        let lower = url.lowercased()
        return lower.hasPrefix("https://") || lower.hasPrefix("http://")
    }

    /// The host's name, without a port: "gitlab.example.com".
    public var hostname: String? {
        RemoteWebURL.page(remoteURL: url)?.host?.lowercased()
    }

    /// The same repository over SSH: `https://host:8443/group/repo` → `git@host:group/repo.git`.
    /// A port is dropped (it's the web server's); `nil` when the URL isn't HTTPS or has no path.
    public var sshURL: String? {
        guard isHTTP, let page = RemoteWebURL.page(remoteURL: url), let host = page.host else { return nil }
        let path = page.path.drop { $0 == "/" }
        guard !path.isEmpty else { return nil }
        return "git@\(host):\(path).git"
    }
}

public extension GitRepository {
    /// The remote Hoot fetches, pulls and pushes through, with its configured URL.
    func trackedRemote() async -> TrackedRemote? {
        guard let name = await remoteForWeb(),
              let url = try? await git(["config", "--get", "remote.\(name).url"], allowFailure: true), url.succeeded
        else { return nil }
        let value = url.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : TrackedRemote(name: name, url: value)
    }

    /// Points `remote` at `url`, then checks it with `git ls-remote`. If the check fails, the old URL
    /// is put back and the check's error thrown, so a repository is never left on a URL that doesn't work.
    /// A separate `pushurl` on the same old URL moves with it.
    func switchRemote(_ remote: TrackedRemote, to url: String) async throws {
        let pushKey = "remote.\(remote.name).pushurl"
        let pushURL = try? await git(["config", "--get", pushKey], allowFailure: true)
        let movesPushURL = pushURL?.succeeded == true && pushURL?.output.trimmingCharacters(in: .whitespacesAndNewlines) == remote
            .url
        try await git(["remote", "set-url", remote.name, url], readOnly: false)
        if movesPushURL {
            try await git(["remote", "set-url", "--push", remote.name, url], readOnly: false)
        }
        do {
            try await git(["ls-remote", "--heads", remote.name], network: true)
        } catch {
            _ = try? await git(["remote", "set-url", remote.name, remote.url], readOnly: false)
            if movesPushURL {
                _ = try? await git(["remote", "set-url", "--push", remote.name, remote.url], readOnly: false)
            }
            throw error
        }
    }
}
