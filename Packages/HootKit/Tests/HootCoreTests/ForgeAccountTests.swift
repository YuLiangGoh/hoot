import Foundation
@testable import HootCore
import XCTest

/// Accounts in Settings → Accounts: the host as typed, one account per host, and where each is asked.
final class ForgeAccountTests: XCTestCase {
    func testHostIsMadePlain() {
        XCTAssertEqual(ForgeAccount.normalizedHost("  https://Git.Example.com/group/repo "), "git.example.com")
        XCTAssertEqual(ForgeAccount.normalizedHost("git.example.com:8443"), "git.example.com:8443")
        XCTAssertEqual(ForgeAccount.normalizedHost("git@git.example.com"), "git.example.com")
        XCTAssertEqual(ForgeAccount.normalizedHost("gitlab.com."), "gitlab.com")
        for bad in ["", "   ", "https://", "git example.com", "host:port", "host:70000", "-host", ".host", "a..b", "a:1:2"] {
            XCTAssertNil(ForgeAccount.normalizedHost(bad), bad)
        }
    }

    func testOneAccountPerHost() {
        let accounts: [ForgeAccount] = [.cloud(.github), ForgeAccount(kind: .gitlab, host: "git.example.com:8443")]
        XCTAssertEqual(ForgeAccount.validateNewHost("gitlab.com", among: accounts), .success("gitlab.com"))
        XCTAssertEqual(ForgeAccount.validateNewHost("GitHub.com", among: accounts), .failure(.duplicate("github.com")))
        XCTAssertEqual(
            ForgeAccount.validateNewHost("git.example.com", among: accounts),
            .failure(.duplicate("git.example.com")),
            "the same server on another port is the same host"
        )
        XCTAssertEqual(ForgeAccount.validateNewHost("not a host", among: accounts), .failure(.invalid))
        XCTAssertFalse(ForgeAccount.HostProblem.invalid.message.isEmpty)
    }

    func testNamesAndPages() {
        let cloud = ForgeAccount.cloud(.gitlab)
        XCTAssertTrue(cloud.isCloud)
        XCTAssertEqual(cloud.siteName, "GitLab")
        XCTAssertEqual(cloud.title, "GitLab (gitlab.com)")
        XCTAssertEqual(cloud.newTokenURL.host, "gitlab.com")

        let selfHosted = ForgeAccount(kind: .gitlab, host: "git.example.com:8443")
        XCTAssertFalse(selfHosted.isCloud)
        XCTAssertEqual(selfHosted.siteName, "git.example.com")
        XCTAssertEqual(selfHosted.hostname, "git.example.com")
        XCTAssertEqual(
            selfHosted.newTokenURL.absoluteString,
            "https://git.example.com:8443/-/user_settings/personal_access_tokens?name=Hoot&scopes=read_api"
        )
        XCTAssertEqual(
            ForgeKind.gitlab.apiURL(host: "git.example.com:8443").absoluteString,
            "https://git.example.com:8443/api/v4"
        )
        XCTAssertEqual(ForgeAccount(kind: .github, host: "github.example.com").newTokenURL.host, "github.example.com")
    }

    func testServesOnlyItsPlatformAndHost() throws {
        let account = ForgeAccount(kind: .gitlab, host: "git.example.com:8443")
        let onIt = try ForgeRepository(
            kind: .gitlab,
            path: "g/r",
            webURL: XCTUnwrap(URL(string: "https://git.example.com:8443/g/r"))
        )
        let elsewhere = try ForgeRepository(kind: .gitlab, path: "g/r", webURL: XCTUnwrap(URL(string: "https://gitlab.com/g/r")))
        XCTAssertTrue(account.serves(onIt))
        XCTAssertFalse(account.serves(elsewhere))
    }

    func testSavedTokensAreKeptPerHost() async {
        let store = InMemoryTokenStore(["git.example.com:8443": "glpat_self", "gitlab.com": "glpat_cloud"])
        let provider = ForgeTokenProvider(cli: CLITokenReader(directories: []), store: store)
        let selfHosted = await provider.token(for: ForgeAccount(kind: .gitlab, host: "git.example.com:8443"))
        let cloud = await provider.token(for: .cloud(.gitlab))
        XCTAssertEqual(selfHosted?.value, "glpat_self")
        XCTAssertEqual(cloud?.value, "glpat_cloud")
    }

    func testCLIIsAskedForTheAccountsHost() async {
        let asked = LockedArguments()
        let reader = CLITokenReader(directories: ["/fake"], isExecutable: { _ in true }, run: { _, arguments in
            asked.append(arguments)
            return "glpat_x\n"
        })
        _ = await reader.token(for: ForgeAccount(kind: .gitlab, host: "git.example.com"))
        _ = await reader.token(for: ForgeAccount(kind: .github, host: "github.example.com"))
        XCTAssertEqual(asked.all, [
            ["config", "get", "token", "--host", "git.example.com"],
            ["auth", "token", "--hostname", "github.example.com"],
        ])
    }
}

private final class LockedArguments: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [[String]] = []
    var all: [[String]] {
        lock.withLock { items }
    }

    func append(_ arguments: [String]) {
        lock.withLock { items.append(arguments) }
    }
}
