import Foundation

public enum SSHKeyUpload: Sendable, Equatable {
    case added
    /// The host already has this key (an earlier try, or another account).
    case alreadyAdded
}

public enum SSHUploadError: Error, Sendable, Equatable {
    /// The token can't add keys: GitHub needs `admin:public_key` (classic) or Git SSH keys write
    /// (fine-grained), GitLab the `api` scope. The key is added on the site instead.
    case notPermitted
    case forge(ForgeError)
}

public extension ForgeKind {
    /// `POST` here adds a key: `/user/keys` on GitHub's REST API (api.github.com, `api.<host>` on
    /// GHE.com, `<host>/api/v3` on GitHub Enterprise Server) or GitLab's `/api/v4`.
    func sshKeysAPIURL(host: String) -> URL {
        let url = switch self {
        case .github where host == defaultHost: "https://api.github.com/user/keys"
        case .github where ForgeAccount.hostname(host).hasSuffix(".ghe.com"): "https://api.\(host)/user/keys"
        case .github: "https://\(host)/api/v3/user/keys"
        case .gitlab: "https://\(host)/api/v4/user/keys"
        }
        return URL(string: url)!
    }

    /// The page where a key is pasted by hand.
    func newSSHKeyURL(host: String) -> URL {
        switch self {
        case .github: URL(string: "https://\(host)/settings/ssh/new")!
        case .gitlab: URL(string: "https://\(host)/-/user_settings/ssh_keys")!
        }
    }
}

public extension ForgeAccount {
    var newSSHKeyURL: URL {
        kind.newSSHKeyURL(host: host)
    }
}

public extension HTTPForgeClient {
    func addSSHKey(_ publicKey: String, title: String, to account: ForgeAccount, token: String) async throws(SSHUploadError)
        -> SSHKeyUpload
    {
        var request = URLRequest(url: account.kind.sshKeysAPIURL(host: account.host))
        request.httpMethod = "POST"
        switch account.kind {
        case .github:
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        case .gitlab:
            request.setValue(token, forHTTPHeaderField: "PRIVATE-TOKEN")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["title": title, "key": publicKey])

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw .forge((error as? URLError)?.code == .cancelled ? .cancelled : .unreachable)
        }
        guard let http = response as? HTTPURLResponse else { throw .forge(.unexpected(status: 0)) }
        return try Self.sshKeyResult(status: http.statusCode, body: data, response: http, now: now())
    }

    /// Reads the answer: added; already there (GitHub's 422 "key is already in use", GitLab's 400
    /// "has already been taken"); or a token that can't add keys (403, or GitHub's 404 for a missing scope).
    internal static func sshKeyResult(
        status: Int,
        body: Data,
        response: HTTPURLResponse,
        now: Date
    ) throws(SSHUploadError) -> SSHKeyUpload {
        if (200 ..< 300).contains(status) {
            return .added
        }
        let text = String(decoding: body, as: UTF8.self)
        if status == 422 || status == 400, text.contains("already in use") || text.contains("already been taken") {
            return .alreadyAdded
        }
        switch error(for: response, now: now) {
        case let .rateLimited(resetsAt)?: throw .forge(.rateLimited(resetsAt: resetsAt))
        case .tokenRejected?: throw .forge(.tokenRejected)
        case .repositoryNotFound?, .ssoRequired?: throw .notPermitted
        default: throw .forge(.unexpected(status: status))
        }
    }
}
