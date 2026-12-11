import Foundation
@testable import HootCore
import XCTest

/// GitHub Enterprise and self-hosted GitLab are asked on their own hosts.
final class SelfHostedForgeClientTests: XCTestCase {
    private func client(_ handler: @escaping (URLRequest) -> StubURLProtocol.Reply) -> HTTPForgeClient {
        HTTPForgeClient(session: StubURLProtocol.session(handler), now: { Date(timeIntervalSince1970: 1000) })
    }

    func testSelfHostedGitLabIsAskedOnItsOwnHost() async throws {
        let client = client { request in
            .init(body: request.url?.path.hasSuffix("merge_requests") == true ? "[]" : #"{"default_branch":"main"}"#)
        }
        let repository = try ForgeRepository(
            kind: .gitlab,
            path: "group/sub/api",
            webURL: XCTUnwrap(URL(string: "https://git.example.com:8443/group/sub/api"))
        )
        let lookup = try await client.lookup(repository, branch: "feat/x", token: "t")
        XCTAssertEqual(lookup, .none(isDefaultBranch: false))
        XCTAssertEqual(
            StubURLProtocol.requests.first?.url?.absoluteString,
            "https://git.example.com:8443/api/v4/projects/group%2Fsub%2Fapi"
        )
        XCTAssertEqual(StubURLProtocol.requests.first?.value(forHTTPHeaderField: "PRIVATE-TOKEN"), "t")
    }

    func testGitHubEnterpriseIsAskedOnItsOwnHost() async throws {
        let client = client { _ in .init(body: #"{"data":{"viewer":{"login":"mona"}}}"#) }
        let login = try await client.verify(ForgeAccount(kind: .github, host: "github.example.com"), token: "t")
        XCTAssertEqual(login, "mona")
        XCTAssertEqual(StubURLProtocol.requests.first?.url?.absoluteString, "https://github.example.com/api/graphql")
        XCTAssertEqual(
            ForgeKind.github.apiURL(host: "acme.ghe.com").absoluteString,
            "https://api.acme.ghe.com/graphql",
            "GHE.com has its own API host"
        )
    }
}
