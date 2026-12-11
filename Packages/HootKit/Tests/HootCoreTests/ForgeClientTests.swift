import Foundation
@testable import HootCore
import HootGit
import XCTest

/// Answers requests from a table instead of the network. Forge responses are HTTP, not Git output,
/// so stubbing them is fine (the testing rule against mocks is about Git).
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    struct Reply {
        var status: Int = 200
        var headers: [String: String] = [:]
        var body: String = "{}"
        var error: URLError?
    }

    nonisolated(unsafe) static var handler: ((URLRequest) -> Reply)?
    nonisolated(unsafe) static var requests: [URLRequest] = []
    static let lock = NSLock()

    static func session(_ handler: @escaping (URLRequest) -> Reply) -> URLSession {
        lock.withLock {
            self.handler = handler
            requests = []
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    override static func canInit(with _: URLRequest) -> Bool {
        true
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        var request = request
        // URLSession moves the body to a stream; read it back so tests can look at it.
        if request.httpBody == nil, let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                guard count > 0 else { break }
                data.append(buffer, count: count)
            }
            stream.close()
            request.httpBody = data
        }
        let reply = Self.lock.withLock {
            Self.requests.append(request)
            return Self.handler?(request) ?? Reply(status: 500)
        }
        if let error = reply.error {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: reply.status,
            httpVersion: "HTTP/1.1",
            headerFields: reply.headers
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// One row of a state table: what the forge said, and what Hoot reads from it.
private struct Expected {
    var payload: String
    var state: PullRequest.State
    var checks: PullRequest.Checks
    var review: PullRequest.Review?

    init(_ payload: String, _ state: PullRequest.State, _ checks: PullRequest.Checks, _ review: PullRequest.Review?) {
        self.payload = payload
        self.state = state
        self.checks = checks
        self.review = review
    }
}

/// `HTTPForgeClient` against recorded GitHub and GitLab responses (shapes from the Phase 20 spike).
final class ForgeClientTests: XCTestCase {
    private let github = ForgeRepository(kind: .github, path: "acme/web", webURL: URL(string: "https://github.com/acme/web")!)
    private let gitlab = ForgeRepository(
        kind: .gitlab,
        path: "acme/sub/api",
        webURL: URL(string: "https://gitlab.com/acme/sub/api")!
    )

    private func client(_ handler: @escaping (URLRequest) -> StubURLProtocol.Reply) -> HTTPForgeClient {
        HTTPForgeClient(session: StubURLProtocol.session(handler), now: { Date(timeIntervalSince1970: 1000) })
    }

    private func gitHubPayload(_ nodes: String, defaultBranch: String = "main") -> String {
        #"{"data":{"repository":{"defaultBranchRef":{"name":"\#(defaultBranch)"},"pullRequests":{"nodes":[\#(nodes)]}}}}"#
    }

    private func gitHubNode(
        _ number: Int,
        state: String = "OPEN",
        draft: Bool = false,
        review: String? = nil,
        checks: String? = nil
    ) -> String {
        let review = review.map { "\"\($0)\"" } ?? "null"
        let rollup = checks.map { #"{"state":"\#($0)"}"# } ?? "null"
        return #"{"number":\#(number),"title":"Fix login","url":"https://github.com/acme/web/pull/\#(number)","#
            + #""state":"\#(state)","isDraft":\#(draft),"reviewDecision":\#(review),"#
            + #""commits":{"nodes":[{"commit":{"statusCheckRollup":\#(rollup)}}]}}"#
    }

    // MARK: GitHub

    func testGitHubOpenPullRequestWithFailingChecks() async throws {
        let client = client { _ in .init(body: self.gitHubPayload(self.gitHubNode(
            128,
            review: "CHANGES_REQUESTED",
            checks: "FAILURE"
        ))) }
        let lookup = try await client.lookup(github, branch: "feat/login", token: "t0k")
        XCTAssertEqual(lookup, try .pullRequest(PullRequest(
            number: 128,
            title: "Fix login",
            url: XCTUnwrap(URL(string: "https://github.com/acme/web/pull/128")),
            state: .open,
            checks: .failing,
            review: .changesRequested
        )))
        let request = try XCTUnwrap(StubURLProtocol.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://api.github.com/graphql")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "bearer t0k")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(body["variables"] as? [String: String], ["owner": "acme", "name": "web", "branch": "feat/login"])
    }

    func testGitHubStatesChecksAndReviews() async throws {
        let cases: [Expected] = [
            Expected(gitHubNode(1, draft: true, checks: "PENDING"), .draft, .running, nil),
            Expected(gitHubNode(2, state: "MERGED", review: "APPROVED", checks: "SUCCESS"), .merged, .passing, .approved),
            Expected(
                gitHubNode(3, state: "CLOSED", review: "REVIEW_REQUIRED", checks: "ERROR"),
                .closed,
                .failing,
                .reviewRequired
            ),
            Expected(gitHubNode(4, checks: "EXPECTED"), .open, .running, nil),
            Expected(gitHubNode(5), .open, .none, nil),
        ]
        for row in cases {
            let (node, state, checks, review) = (row.payload, row.state, row.checks, row.review)
            let client = client { _ in .init(body: self.gitHubPayload(node)) }
            guard case let .pullRequest(request) = try await client.lookup(github, branch: "x", token: "t") else {
                return XCTFail("no pull request for \(node)")
            }
            XCTAssertEqual(request.state, state, node)
            XCTAssertEqual(request.checks, checks, node)
            XCTAssertEqual(request.review, review, node)
        }
    }

    func testGitHubPrefersAnOpenPullRequestOverANewerClosedOne() async throws {
        let nodes = gitHubNode(9, state: "CLOSED") + "," + gitHubNode(7)
        let client = client { _ in .init(body: self.gitHubPayload(nodes)) }
        guard case let .pullRequest(request) = try await client.lookup(github, branch: "x", token: "t")
        else { return XCTFail("no pull request") }
        XCTAssertEqual(request.number, 7)
    }

    func testGitHubNoPullRequest() async throws {
        let client = client { _ in .init(body: self.gitHubPayload("", defaultBranch: "main")) }
        let onFeature = try await client.lookup(github, branch: "feat/x", token: "t")
        let onMain = try await client.lookup(github, branch: "main", token: "t")
        XCTAssertEqual(onFeature, .none(isDefaultBranch: false))
        XCTAssertEqual(onMain, .none(isDefaultBranch: true))
    }

    func testGitHubErrors() async {
        let notFound = #"{"data":{"repository":null},"errors":[{"type":"NOT_FOUND","path":["repository"],"#
            + #""message":"Could not resolve to a Repository with the name 'acme/web'."}]}"#
        let saml = #"{"data":{"repository":null},"errors":[{"type":"FORBIDDEN","message":"Resource protected by organization "#
            + #"SAML enforcement. You must grant your Personal Access token access to this organization."}]}"#
        let cases: [(StubURLProtocol.Reply, ForgeError)] = [
            (.init(body: notFound), .repositoryNotFound),
            (.init(body: saml), .ssoRequired(nil)),
            (
                .init(body: #"{"errors":[{"type":"RATE_LIMITED","message":"API rate limit exceeded"}]}"#),
                .rateLimited(resetsAt: nil)
            ),
            (.init(status: 401, body: #"{"message":"Bad credentials"}"#), .tokenRejected),
            (
                .init(status: 403, headers: ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "1800"], body: "{}"),
                .rateLimited(resetsAt: Date(timeIntervalSince1970: 1800))
            ),
            (
                .init(
                    status: 403,
                    headers: ["X-GitHub-SSO": "required; url=https://github.com/orgs/acme/sso?authorization_request=abc"]
                ),
                .ssoRequired(URL(string: "https://github.com/orgs/acme/sso?authorization_request=abc"))
            ),
            (.init(status: 502, body: "Bad gateway"), .unexpected(status: 502)),
            (.init(body: "not json"), .unexpected(status: 200)),
            (.init(error: URLError(.notConnectedToInternet)), .unreachable),
            (.init(error: URLError(.cannotFindHost)), .unreachable),
        ]
        for (reply, expected) in cases {
            let client = client { _ in reply }
            do {
                _ = try await client.lookup(github, branch: "x", token: "t")
                XCTFail("expected \(expected)")
            } catch {
                XCTAssertEqual(error, expected)
            }
        }
    }

    func testGitHubVerifyReadsTheLogin() async throws {
        let client = client { _ in .init(body: #"{"data":{"viewer":{"login":"octocat"}}}"#) }
        let login = try await client.verify(.cloud(.github), token: "t")
        XCTAssertEqual(login, "octocat")
    }

    // MARK: GitLab

    private func gitLabReplies(
        list: String,
        detail: String? = nil,
        approved: Bool = false,
        defaultBranch: String = "main"
    ) -> (URLRequest) -> StubURLProtocol.Reply {
        { request in
            let path = request.url?.path(percentEncoded: true) ?? ""
            if path.hasSuffix("/approvals") {
                return .init(body: #"{"approved":\#(approved)}"#)
            }
            if path.hasSuffix("/merge_requests") {
                return .init(body: list)
            }
            if path.contains("/merge_requests/") {
                return .init(body: detail ?? "{}")
            }
            return .init(body: #"{"id":1,"default_branch":"\#(defaultBranch)"}"#)
        }
    }

    private func gitLabRequest(
        _ iid: Int,
        state: String = "opened",
        draft: Bool = false,
        merge: String? = nil,
        pipeline: String? = nil
    ) -> String {
        let merge = merge.map { "\"\($0)\"" } ?? "null"
        let pipeline = pipeline.map { #"{"status":"\#($0)"}"# } ?? "null"
        return #"{"iid":\#(iid),"title":"Add search","state":"\#(state)","draft":\#(draft),"#
            + #""web_url":"https://gitlab.com/acme/sub/api/-/merge_requests/\#(iid)","#
            + #""detailed_merge_status":\#(merge),"head_pipeline":\#(pipeline)}"#
    }

    func testGitLabMergeRequestReadsPipelineAndApproval() async throws {
        let client = client(gitLabReplies(
            list: "[" + gitLabRequest(42) + "]",
            detail: gitLabRequest(42, merge: "mergeable", pipeline: "running"),
            approved: true
        ))
        let lookup = try await client.lookup(gitlab, branch: "feat/search", token: "glpat")
        XCTAssertEqual(lookup, try .pullRequest(PullRequest(
            number: 42,
            title: "Add search",
            url: XCTUnwrap(URL(string: "https://gitlab.com/acme/sub/api/-/merge_requests/42")),
            state: .open,
            checks: .running,
            review: .approved
        )))
        let urls = StubURLProtocol.requests.compactMap { $0.url?.absoluteString }
        XCTAssertEqual(urls.first, "https://gitlab.com/api/v4/projects/acme%2Fsub%2Fapi")
        XCTAssertTrue(
            urls.contains { $0.contains("/projects/acme%2Fsub%2Fapi/merge_requests?source_branch=feat/search") },
            "\(urls)"
        )
        XCTAssertTrue(StubURLProtocol.requests.allSatisfy { $0.value(forHTTPHeaderField: "PRIVATE-TOKEN") == "glpat" })
    }

    func testGitLabStates() async throws {
        let cases: [Expected] = [
            Expected(gitLabRequest(1, draft: true, merge: "draft_status", pipeline: "failed"), .draft, .failing, nil),
            Expected(gitLabRequest(2, state: "merged", pipeline: "success"), .merged, .passing, nil),
            Expected(gitLabRequest(3, state: "closed"), .closed, .none, nil),
            Expected(gitLabRequest(4, merge: "not_approved", pipeline: "pending"), .open, .running, .reviewRequired),
            Expected(gitLabRequest(5, merge: "requested_changes", pipeline: "canceled"), .open, .none, .changesRequested),
        ]
        for row in cases {
            let (detail, state, checks, review) = (row.payload, row.state, row.checks, row.review)
            let client = client(gitLabReplies(list: "[" + detail + "]", detail: detail))
            guard case let .pullRequest(request) = try await client.lookup(gitlab, branch: "x", token: "t") else {
                return XCTFail(detail)
            }
            XCTAssertEqual(request.state, state, detail)
            XCTAssertEqual(request.checks, checks, detail)
            XCTAssertEqual(request.review, review, detail)
        }
    }

    func testGitLabNoMergeRequest() async throws {
        let onFeature = try await client(gitLabReplies(list: "[]")).lookup(gitlab, branch: "feat/x", token: "t")
        let onMain = try await client(gitLabReplies(list: "[]")).lookup(gitlab, branch: "main", token: "t")
        XCTAssertEqual(onFeature, .none(isDefaultBranch: false))
        XCTAssertEqual(onMain, .none(isDefaultBranch: true))
    }

    func testGitLabErrors() async {
        let cases: [(StubURLProtocol.Reply, ForgeError)] = [
            (.init(status: 401, body: #"{"message":"401 Unauthorized"}"#), .tokenRejected),
            (.init(status: 404, body: #"{"message":"404 Project Not Found"}"#), .repositoryNotFound),
            (.init(status: 429, headers: ["RateLimit-Reset": "2000"]), .rateLimited(resetsAt: Date(timeIntervalSince1970: 2000))),
            (.init(status: 429, headers: ["Retry-After": "60"]), .rateLimited(resetsAt: Date(timeIntervalSince1970: 1060))),
        ]
        for (reply, expected) in cases {
            do {
                _ = try await client { _ in reply }.lookup(gitlab, branch: "x", token: "t")
                XCTFail("expected \(expected)")
            } catch {
                XCTAssertEqual(error, expected)
            }
        }
    }

    func testGitLabVerifyReadsTheUsername() async throws {
        let login = try await client { _ in .init(body: #"{"id":1,"username":"tanuki"}"#) }.verify(.cloud(.gitlab), token: "t")
        XCTAssertEqual(login, "tanuki")
        XCTAssertEqual(StubURLProtocol.requests.first?.url?.absoluteString, "https://gitlab.com/api/v4/user")
    }
}

/// Remotes to forge repositories, and the pages for new pull requests.
final class ForgeRepositoryTests: XCTestCase {
    func testRemotesMatchAnAccountForTheirHost() {
        let accounts: [ForgeAccount] = [
            .cloud(.github), .cloud(.gitlab),
            ForgeAccount(kind: .gitlab, host: "code.example.org:8443"),
        ]
        func forge(_ remote: String, _ accounts: [ForgeAccount] = accounts) -> ForgeRepository? {
            RemoteWebURL.page(remoteURL: remote).flatMap { ForgeRepository(page: $0, accounts: accounts) }
        }
        XCTAssertEqual(forge("git@github.com:acme/web.git")?.kind, .github)
        XCTAssertEqual(forge("git@github.com:acme/web.git")?.path, "acme/web")
        XCTAssertEqual(forge("git@github.com-work:acme/web.git")?.path, "acme/web")
        XCTAssertEqual(forge("https://gitlab.com/group/sub/repo.git")?.kind, .gitlab)
        XCTAssertEqual(forge("https://gitlab.com/group/sub/repo.git")?.path, "group/sub/repo")

        // A self-hosted GitLab whose name says nothing about GitLab, reached over SSH: the account
        // says what it is, and its port is where the web pages are.
        let selfHosted = forge("git@code.example.org:team/mes/esb.git")
        XCTAssertEqual(selfHosted?.kind, .gitlab)
        XCTAssertEqual(selfHosted?.path, "team/mes/esb")
        XCTAssertEqual(selfHosted?.webURL.absoluteString, "https://code.example.org:8443/team/mes/esb")
        XCTAssertEqual(selfHosted?.siteName, "code.example.org")
        XCTAssertEqual(forge("git@github.com:acme/web.git")?.siteName, "GitHub")

        XCTAssertNil(forge("git@gitlab.example.com:group/repo.git"), "no account for that host")
        XCTAssertNil(forge("git@github.com:acme/web.git", []), "no accounts, nothing asked")
        XCTAssertNil(forge("git@bitbucket.org:team/repo.git"))
        XCTAssertNil(forge("/Users/me/remotes/repo.git"))
    }

    func testNewRequestPages() throws {
        let github = try ForgeRepository(
            kind: .github,
            path: "acme/web",
            webURL: XCTUnwrap(URL(string: "https://github.com/acme/web"))
        )
        XCTAssertEqual(
            github.newRequestURL(branch: "feat/login").absoluteString,
            "https://github.com/acme/web/compare/feat/login?expand=1"
        )
        let gitlab = try ForgeRepository(kind: .gitlab, path: "g/r", webURL: XCTUnwrap(URL(string: "https://gitlab.com/g/r")))
        XCTAssertEqual(
            gitlab.newRequestURL(branch: "feat/x").absoluteString,
            "https://gitlab.com/g/r/-/merge_requests/new?merge_request%5Bsource_branch%5D=feat/x"
        )
    }
}
