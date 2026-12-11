import Foundation

/// Reads pull request status from a forge. Hoot only reads: nothing here reviews, merges or comments.
public protocol ForgeClient: Sendable {
    /// The newest pull request whose source is `branch` (open ones first), or none.
    func lookup(_ repository: ForgeRepository, branch: String, token: String) async throws(ForgeError) -> ForgeLookup
    /// Settings → Accounts → Test Connection: the signed-in user's name.
    func verify(_ account: ForgeAccount, token: String) async throws(ForgeError) -> String
    /// Settings → Accounts → SSH: adds a public key to the signed-in user's account. The one call that
    /// writes, and only when asked.
    func addSSHKey(_ publicKey: String, title: String, to account: ForgeAccount, token: String) async throws(SSHUploadError)
        -> SSHKeyUpload
}

public extension ForgeClient {
    /// Clients that can't add keys (the demo, test fakes) send you to the site instead.
    func addSSHKey(_: String, title _: String, to _: ForgeAccount, token _: String) async throws(SSHUploadError)
        -> SSHKeyUpload
    {
        throw .notPermitted
    }
}

/// GitHub through GraphQL (one query per repository and branch, cost 1 of 5,000 points an hour),
/// GitLab through REST (`merge_requests?source_branch=`). The host decides the endpoint: api.github.com,
/// a GitHub Enterprise server's `/api/graphql`, or a GitLab's `/api/v4`.
public struct HTTPForgeClient: ForgeClient {
    let session: URLSession
    let now: @Sendable () -> Date

    public init(session: URLSession = HTTPForgeClient.defaultSession, now: @escaping @Sendable () -> Date = Date.init) {
        self.session = session
        self.now = now
    }

    /// No cookies or cache on disk: every answer is about a token, and none should outlive it.
    public static let defaultSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.httpAdditionalHeaders = ["User-Agent": "Hoot"]
        return URLSession(configuration: configuration)
    }()

    public func lookup(_ repository: ForgeRepository, branch: String, token: String) async throws(ForgeError) -> ForgeLookup {
        switch repository.kind {
        case .github: try await gitHubLookup(repository, branch: branch, token: token)
        case .gitlab: try await gitLabLookup(repository, branch: branch, token: token)
        }
    }

    public func verify(_ account: ForgeAccount, token: String) async throws(ForgeError) -> String {
        switch account.kind {
        case .github:
            let endpoint = account.kind.apiURL(host: account.host)
            let data = try await gitHubQuery("query { viewer { login } }", variables: [:], endpoint: endpoint, token: token)
            return try decode(GraphQLResponse<GitHubViewer>.self, data).data?.viewer.login ?? ""
        case .gitlab:
            struct User: Decodable { let username: String }
            let data = try await gitLabGet("user", host: account.host, token: token)
            return try decode(User.self, data).username
        }
    }

    // MARK: - GitHub

    static let gitHubPullRequestQuery = """
    query($owner: String!, $name: String!, $branch: String!) {
      repository(owner: $owner, name: $name) {
        defaultBranchRef { name }
        pullRequests(headRefName: $branch, first: 5, orderBy: {field: UPDATED_AT, direction: DESC}) {
          nodes {
            number title url state isDraft reviewDecision
            commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
          }
        }
      }
    }
    """

    private func gitHubLookup(
        _ repository: ForgeRepository,
        branch: String,
        token: String
    ) async throws(ForgeError) -> ForgeLookup {
        let parts = repository.path.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { throw .repositoryNotFound }
        let data = try await gitHubQuery(
            Self.gitHubPullRequestQuery,
            variables: ["owner": parts[0], "name": parts[1], "branch": branch],
            endpoint: repository.kind.apiURL(host: repository.host),
            token: token
        )
        let response = try decode(GraphQLResponse<GitHubRepositoryData>.self, data)
        guard let found = response.data?.repository else { throw .repositoryNotFound }
        let requests = found.pullRequests.nodes.map(\.pullRequest)
        if let request = requests.first(where: \.isActive) ?? requests.first {
            return .pullRequest(request)
        }
        return .none(isDefaultBranch: found.defaultBranchRef?.name == branch)
    }

    private func gitHubQuery(
        _ query: String,
        variables: [String: String],
        endpoint: URL,
        token: String
    ) async throws(ForgeError) -> Data {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
        let data = try await send(request)
        // GraphQL reports some failures with a 200 and an `errors` list, sometimes beside partial data.
        if let errors = (try? JSONDecoder().decode(GraphQLErrors.self, from: data))?.errors, !errors.isEmpty {
            if let error = Self.gitHubError(errors) {
                throw error
            }
        }
        return data
    }

    static func gitHubError(_ errors: [GraphQLErrors.Item]) -> ForgeError? {
        for error in errors {
            switch error.type {
            case "NOT_FOUND": return .repositoryNotFound
            case "RATE_LIMITED": return .rateLimited(resetsAt: nil)
            case "FORBIDDEN" where error.message.contains("SAML"): return .ssoRequired(nil)
            case "FORBIDDEN": return .repositoryNotFound
            default: continue
            }
        }
        return nil
    }

    // MARK: - GitLab

    private func gitLabLookup(
        _ repository: ForgeRepository,
        branch: String,
        token: String
    ) async throws(ForgeError) -> ForgeLookup {
        let project = "projects/" + Self.encodeSegment(repository.path)
        let host = repository.host
        struct Project: Decodable { let default_branch: String? } // swiftlint:disable:this identifier_name
        let info = try await decode(Project.self, gitLabGet(project, host: host, token: token))
        let list = try await decode([GitLabMergeRequest].self, gitLabGet(
            project + "/merge_requests",
            query: [("source_branch", branch), ("order_by", "updated_at"), ("sort", "desc"), ("per_page", "5")],
            host: host,
            token: token
        ))
        guard let summary = list.first(where: { $0.state == "opened" }) ?? list.first else {
            return .none(isDefaultBranch: info.default_branch == branch)
        }
        // The list leaves out the pipeline and the merge status; the request itself has them.
        let detail = try await decode(
            GitLabMergeRequest.self,
            gitLabGet(project + "/merge_requests/\(summary.iid)", host: host, token: token)
        )
        var request = detail.pullRequest
        if request.isActive, request.review == nil {
            struct Approvals: Decodable { let approved: Bool? }
            let approvals = try? await decode(
                Approvals.self,
                gitLabGet(project + "/merge_requests/\(summary.iid)/approvals", host: host, token: token)
            )
            if approvals?.approved == true {
                request.review = .approved
            }
        }
        return .pullRequest(request)
    }

    private func gitLabGet(
        _ path: String,
        query: [(String, String)] = [],
        host: String,
        token: String
    ) async throws(ForgeError) -> Data {
        let root = ForgeKind.gitlab.apiURL(host: host)
        var components = URLComponents()
        components.scheme = root.scheme
        components.host = root.host
        components.port = root.port
        components.percentEncodedPath = root.path + "/" + path
        if !query.isEmpty {
            components.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        }
        guard let url = components.url else { throw .repositoryNotFound }
        var request = URLRequest(url: url)
        request.setValue(token, forHTTPHeaderField: "PRIVATE-TOKEN")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return try await send(request)
    }

    /// GitLab takes a project's full path as one URL segment, slashes encoded.
    static func encodeSegment(_ path: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove("/")
        return path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
    }

    // MARK: - HTTP

    private func send(_ request: URLRequest) async throws(ForgeError) -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled {
                throw .cancelled
            }
            throw .unreachable
        }
        guard let http = response as? HTTPURLResponse else { throw .unexpected(status: 0) }
        if let error = Self.error(for: http, now: now()) {
            throw error
        }
        return data
    }

    /// Maps an HTTP failure to what Settings and the badge explain.
    static func error(for response: HTTPURLResponse, now: Date) -> ForgeError? {
        let status = response.statusCode
        guard !(200 ..< 300).contains(status) else { return nil }
        func header(_ name: String) -> String? {
            response.value(forHTTPHeaderField: name)
        }
        let remaining = header("X-RateLimit-Remaining") ?? header("RateLimit-Remaining")
        if status == 429 || (status == 403 && remaining == "0") {
            if let reset = (header("X-RateLimit-Reset") ?? header("RateLimit-Reset")).flatMap(TimeInterval.init) {
                return .rateLimited(resetsAt: Date(timeIntervalSince1970: reset))
            }
            if let retry = header("Retry-After").flatMap(TimeInterval.init) {
                return .rateLimited(resetsAt: now.addingTimeInterval(retry))
            }
            return .rateLimited(resetsAt: nil)
        }
        switch status {
        case 401:
            return .tokenRejected
        case 403:
            if let sso = header("X-GitHub-SSO") {
                // "required; url=https://github.com/orgs/acme/sso?authorization_request=…"
                let url = sso.components(separatedBy: "url=").dropFirst().first.flatMap { URL(string: $0) }
                return .ssoRequired(url)
            }
            return .repositoryNotFound
        case 404:
            return .repositoryNotFound
        default:
            return .unexpected(status: status)
        }
    }

    private func decode<T: Decodable>(_: T.Type, _ data: Data) throws(ForgeError) -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw .unexpected(status: 200)
        }
    }
}

// MARK: - Responses

struct GraphQLResponse<T: Decodable>: Decodable {
    let data: T?
}

struct GitHubViewer: Decodable {
    struct User: Decodable { let login: String }
    let viewer: User
}

struct GraphQLErrors: Decodable {
    struct Item: Decodable {
        let type: String?
        let message: String
    }

    let errors: [Item]?
}

// swiftlint:disable nesting
struct GitHubRepositoryData: Decodable {
    struct Repository: Decodable {
        struct Ref: Decodable { let name: String }
        struct Requests: Decodable { let nodes: [Node] }
        let defaultBranchRef: Ref?
        let pullRequests: Requests
    }

    struct Node: Decodable {
        struct Commits: Decodable {
            struct Item: Decodable {
                struct Commit: Decodable {
                    struct Rollup: Decodable { let state: String }
                    let statusCheckRollup: Rollup?
                }

                let commit: Commit
            }

            let nodes: [Item]
        }

        let number: Int
        let title: String
        let url: URL
        let state: String
        let isDraft: Bool
        let reviewDecision: String?
        let commits: Commits

        var pullRequest: PullRequest {
            let state: PullRequest.State = switch self.state {
            case "MERGED": .merged
            case "CLOSED": .closed
            default: isDraft ? .draft : .open
            }
            let checks: PullRequest.Checks = switch commits.nodes.last?.commit.statusCheckRollup?.state {
            case "SUCCESS": .passing
            case "FAILURE", "ERROR": .failing
            case "PENDING", "EXPECTED": .running
            default: .none
            }
            let review: PullRequest.Review? = switch reviewDecision {
            case "APPROVED": .approved
            case "CHANGES_REQUESTED": .changesRequested
            case "REVIEW_REQUIRED": .reviewRequired
            default: nil
            }
            return PullRequest(number: number, title: title, url: url, state: state, checks: checks, review: review)
        }
    }

    let repository: Repository?
}

// swiftlint:enable nesting

// swiftlint:disable identifier_name
struct GitLabMergeRequest: Decodable {
    struct Pipeline: Decodable { let status: String }
    let iid: Int
    let title: String
    let state: String
    let draft: Bool?
    let work_in_progress: Bool?
    let web_url: URL
    let detailed_merge_status: String?
    let head_pipeline: Pipeline?

    var pullRequest: PullRequest {
        let state: PullRequest.State = switch self.state {
        case "merged": .merged
        case "closed", "locked": .closed
        default: (draft ?? work_in_progress ?? false) ? .draft : .open
        }
        let checks: PullRequest.Checks = switch head_pipeline?.status {
        case "success": .passing
        case "failed": .failing
        case "running", "pending", "created", "preparing", "waiting_for_resource", "scheduled": .running
        default: .none
        }
        let review: PullRequest.Review? = switch detailed_merge_status {
        case "requested_changes": .changesRequested
        case "not_approved": .reviewRequired
        default: nil
        }
        return PullRequest(number: iid, title: title, url: web_url, state: state, checks: checks, review: review)
    }
}

// swiftlint:enable identifier_name
