import Foundation
@testable import HootCore
import XCTest

/// A forge that answers from a closure and counts what it was asked.
final class FakeForge: ForgeClient, @unchecked Sendable {
    private let lock = NSLock()
    struct Lookup {
        var repository: ForgeRepository
        var branch: String
        var token: String
    }

    private var asked: [Lookup] = []
    var answer: @Sendable (ForgeRepository, String) throws(ForgeError) -> ForgeLookup

    init(answer: @escaping @Sendable (ForgeRepository, String) throws(ForgeError) -> ForgeLookup = { _, _ in
        .none(isDefaultBranch: false)
    }) {
        self.answer = answer
    }

    var lookups: [Lookup] {
        lock.withLock { asked }
    }

    func lookup(_ repository: ForgeRepository, branch: String, token: String) async throws(ForgeError) -> ForgeLookup {
        let answer = lock.withLock {
            asked.append(Lookup(repository: repository, branch: branch, token: token))
            return self.answer
        }
        return try answer(repository, branch)
    }

    func verify(_: ForgeAccount, token: String) async throws(ForgeError) -> String {
        if token == "bad" {
            throw .tokenRejected
        }
        return "octocat"
    }
}

/// A clock the test moves by hand.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date = Date(timeIntervalSince1970: 0)
    var now: Date {
        get { lock.withLock { date } }
        set { lock.withLock { date = newValue } }
    }

    static func += (clock: TestClock, seconds: TimeInterval) {
        clock.now = clock.now.addingTimeInterval(seconds)
    }
}

/// Counts runs of the command-line tools.
final class CLICounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var runs: Int {
        lock.withLock { count }
    }

    func increment() {
        lock.withLock { count += 1 }
    }
}

@MainActor
final class PullRequestStoreTests: XCTestCase {
    private let web = ForgeRepository(kind: .github, path: "acme/web", webURL: URL(string: "https://github.com/acme/web")!)
    private let api = ForgeRepository(kind: .gitlab, path: "acme/api", webURL: URL(string: "https://gitlab.com/acme/api")!)
    private let webID = UUID()
    private let apiID = UUID()
    private let clock = TestClock()
    private let githubAccount = ForgeAccount.cloud(.github)
    private let gitlabAccount = ForgeAccount.cloud(.gitlab)

    private func cli(token: String?, counter: CLICounter = CLICounter()) -> CLITokenReader {
        CLITokenReader(directories: ["/fake"], isExecutable: { $0 == "/fake/gh" }, run: { _, _ in
            counter.increment()
            return token.map { $0 + "\n" }
        })
    }

    private func makeStore(
        forge: FakeForge,
        cli: CLITokenReader,
        saved: [String: String] = [:],
        targets: [UUID: PullRequestTarget]? = nil
    ) -> PullRequestStore {
        let targets = targets ?? [
            webID: PullRequestTarget(repository: web, branch: "feat/login"),
            apiID: PullRequestTarget(repository: api, branch: "main"),
        ]
        return PullRequestStore(
            client: forge,
            tokens: ForgeTokenProvider(cli: cli, store: InMemoryTokenStore(saved)),
            now: { [clock] in clock.now },
            target: { id, _ in targets[id] }
        )
    }

    func testOffByDefaultAsksNothing() async {
        let forge = FakeForge()
        let store = makeStore(forge: forge, cli: cli(token: "gho_1"))
        await store.refresh([webID, apiID])
        XCTAssertTrue(forge.lookups.isEmpty)
        XCTAssertTrue(store.statuses.isEmpty)
    }

    func testOnlyEnabledHostsAreAsked() async {
        let forge = FakeForge()
        let store = makeStore(forge: forge, cli: cli(token: "gho_1"), saved: ["gitlab.com": "glpat"])
        store.accounts = [githubAccount]
        await store.refresh([webID, apiID])
        XCTAssertEqual(forge.lookups.map(\.repository), [web])
        XCTAssertEqual(store.status(for: webID)?.state, .loaded(.none(isDefaultBranch: false)))
        XCTAssertNil(store.status(for: apiID))

        store.accounts = [gitlabAccount]
        XCTAssertNil(store.status(for: webID), "removing an account forgets its statuses")
    }

    func testTokenComesFromTheCLIFirstThenTheSavedToken() async {
        let forge = FakeForge()
        let store = makeStore(
            forge: forge,
            cli: cli(token: "gho_cli"),
            saved: ["github.com": "ghp_saved", "gitlab.com": "glpat_saved"]
        )
        store.accounts = [githubAccount, gitlabAccount]
        await store.refresh([webID, apiID])
        let tokens = Dictionary(uniqueKeysWithValues: forge.lookups.map { ($0.repository.kind, $0.token) })
        XCTAssertEqual(tokens[.github], "gho_cli", "gh is signed in")
        XCTAssertEqual(tokens[.gitlab], "glpat_saved", "glab isn't installed")
        let githubSource = await store.tokenSource(for: githubAccount)
        let gitlabSource = await store.tokenSource(for: gitlabAccount)
        XCTAssertEqual(githubSource, .cli("gh"))
        XCTAssertEqual(gitlabSource, .personalAccessToken)
    }

    func testNoTokenIsReportedForTheHost() async {
        let store = makeStore(forge: FakeForge(), cli: cli(token: nil))
        store.accounts = [githubAccount]
        await store.refresh([webID])
        XCTAssertEqual(store.status(for: webID)?.error, .noToken)
        XCTAssertEqual(store.hostErrors[githubAccount.id], .noToken)
        let source = await store.tokenSource(for: githubAccount)
        XCTAssertNil(source)

        try? store.savePersonalToken("  ghp_new \n", for: githubAccount)
        XCTAssertNil(store.hostErrors[githubAccount.id])
        await store.refresh([webID])
        XCTAssertEqual(store.status(for: webID)?.state, .loaded(.none(isDefaultBranch: false)))
    }

    func testTokenIsReadOncePerLaunch() async {
        let counter = CLICounter()
        let forge = FakeForge()
        let store = makeStore(forge: forge, cli: cli(token: "gho_1", counter: counter))
        store.accounts = [githubAccount]
        await store.refresh([webID])
        clock += 120
        await store.refresh([webID])
        XCTAssertEqual(forge.lookups.count, 2)
        XCTAssertEqual(counter.runs, 1)
    }

    /// While macOS shows its Keychain prompt the read blocks; lookups running at once must wait for
    /// that one read rather than each asking (which showed the prompt up to four times).
    func testTheKeychainIsReadOnceForRepositoriesAskedAtOnce() async {
        let keychain = SlowTokenStore(["gitlab.com": "glpat"])
        let ids = (0 ..< 6).map { _ in UUID() }
        let targets = Dictionary(uniqueKeysWithValues: ids.map { ($0, PullRequestTarget(repository: api, branch: "main")) })
        let store = PullRequestStore(
            client: FakeForge(),
            tokens: ForgeTokenProvider(cli: CLITokenReader(directories: []), store: keychain),
            now: { [clock] in clock.now },
            target: { id, _ in targets[id] }
        )
        store.accounts = [gitlabAccount]
        await store.refresh(ids)
        XCTAssertEqual(keychain.reads, 1)
        _ = await store.testConnection(gitlabAccount)
        XCTAssertEqual(keychain.reads, 1, "Test Connection reuses the pasted token")
    }

    func testThrottledToOnceAMinutePerBranchUnlessForced() async {
        let forge = FakeForge()
        var targets = [webID: PullRequestTarget(repository: web, branch: "feat/login")]
        let store = makeStore(forge: forge, cli: cli(token: "gho"), targets: targets)
        store.accounts = [githubAccount]
        await store.refresh([webID])
        clock += 30
        await store.refresh([webID])
        XCTAssertEqual(forge.lookups.count, 1, "asked again within a minute")
        await store.refresh([webID], force: true)
        XCTAssertEqual(forge.lookups.count, 2, "a push asks again at once")
        clock += 61
        await store.refresh([webID])
        XCTAssertEqual(forge.lookups.count, 3)

        // Another branch is asked straight away, and the old branch's answer isn't shown meanwhile.
        targets[webID] = PullRequestTarget(repository: web, branch: "feat/other")
        let switched = makeStore(forge: forge, cli: cli(token: "gho"), targets: targets)
        switched.accounts = [githubAccount]
        await switched.refresh([webID])
        XCTAssertEqual(forge.lookups.last?.branch, "feat/other")
    }

    func testRateLimitPausesTheHostUntilItResets() async {
        let forge = FakeForge { _, _ throws(ForgeError) in throw .rateLimited(resetsAt: Date(timeIntervalSince1970: 600)) }
        let store = makeStore(forge: forge, cli: cli(token: "gho"))
        store.accounts = [githubAccount]
        await store.refresh([webID])
        XCTAssertEqual(store.hostErrors[githubAccount.id], .rateLimited(resetsAt: Date(timeIntervalSince1970: 600)))
        clock += 300
        await store.refresh([webID], force: true)
        XCTAssertEqual(forge.lookups.count, 1, "paused until the limit resets")
        forge.answer = { _, _ in .none(isDefaultBranch: true) }
        clock.now = Date(timeIntervalSince1970: 601)
        await store.refresh([webID])
        XCTAssertEqual(forge.lookups.count, 2)
        XCTAssertNil(store.hostErrors[githubAccount.id])
    }

    func testRepositoryErrorsStayOnTheRepository() async {
        let forge = FakeForge { _, _ throws(ForgeError) in throw .repositoryNotFound }
        let store = makeStore(forge: forge, cli: cli(token: "gho"))
        store.accounts = [githubAccount]
        await store.refresh([webID])
        XCTAssertEqual(store.status(for: webID)?.error, .repositoryNotFound)
        XCTAssertNil(store.hostErrors[githubAccount.id])
    }

    func testRepositoryWithoutAForgeShowsNothing() async {
        let forge = FakeForge()
        let store = makeStore(forge: forge, cli: cli(token: "gho"), targets: [:])
        store.accounts = [githubAccount, gitlabAccount]
        await store.refresh([webID])
        XCTAssertTrue(forge.lookups.isEmpty)
        XCTAssertNil(store.status(for: webID))
    }

    func testConnectionTest() async {
        let good = makeStore(forge: FakeForge(), cli: cli(token: "gho"))
        let goodResult = await good.testConnection(githubAccount)
        XCTAssertEqual(goodResult, .success("octocat"))
        let bad = makeStore(forge: FakeForge(), cli: cli(token: nil), saved: ["github.com": "bad"])
        let badResult = await bad.testConnection(githubAccount)
        XCTAssertEqual(badResult, .failure(.tokenRejected))
        let none = makeStore(forge: FakeForge(), cli: cli(token: nil))
        let noneResult = await none.testConnection(githubAccount)
        XCTAssertEqual(noneResult, .failure(.noToken))
    }

    func testSelfHostedAccountHasItsOwnTokenAndProblems() async throws {
        let selfHosted = ForgeAccount(kind: .gitlab, host: "git.example.com")
        let esb = try ForgeRepository(
            kind: .gitlab,
            path: "mes/esb",
            webURL: XCTUnwrap(URL(string: "https://git.example.com/mes/esb"))
        )
        let esbID = UUID()
        let forge = FakeForge { repository, _ throws(ForgeError) in
            if repository.hostname == "gitlab.com" {
                throw .tokenRejected
            }
            return .none(isDefaultBranch: false)
        }
        let store = makeStore(
            forge: forge,
            cli: cli(token: nil),
            saved: ["gitlab.com": "glpat_cloud", "git.example.com": "glpat_self"],
            targets: [
                apiID: PullRequestTarget(repository: api, branch: "main"),
                esbID: PullRequestTarget(repository: esb, branch: "main"),
            ]
        )
        store.accounts = [gitlabAccount, selfHosted]
        await store.refresh([apiID, esbID])
        let tokens = Dictionary(uniqueKeysWithValues: forge.lookups.map { ($0.repository.hostname, $0.token) })
        XCTAssertEqual(tokens, ["gitlab.com": "glpat_cloud", "git.example.com": "glpat_self"])
        XCTAssertEqual(store.hostErrors[gitlabAccount.id], .tokenRejected)
        XCTAssertNil(store.hostErrors[selfHosted.id], "one host's problem isn't another's")
        XCTAssertEqual(store.status(for: esbID)?.state, .loaded(.none(isDefaultBranch: false)))

        var off = selfHosted
        off.isEnabled = false
        store.accounts = [gitlabAccount, off]
        XCTAssertNil(store.status(for: esbID), "turning an account off forgets its statuses")
        XCTAssertNotNil(store.status(for: apiID))
        clock += 120
        await store.refresh([esbID])
        XCTAssertEqual(forge.lookups.count, 2, "an account that's off is never asked")
    }

    func testANewLoginKeepsWhatWasRead() async {
        let forge = FakeForge { _, _ throws(ForgeError) in throw .rateLimited(resetsAt: Date(timeIntervalSince1970: 600)) }
        let store = makeStore(forge: forge, cli: cli(token: "gho"))
        store.accounts = [githubAccount]
        await store.refresh([webID])
        var renamed = githubAccount
        renamed.login = "octocat"
        store.accounts = [renamed]
        XCTAssertNotNil(store.hostErrors[githubAccount.id], "Test Connection saving the login changes nothing else")
        XCTAssertNotNil(store.status(for: webID))
    }

    func testCLIOutputThatIsntATokenIsIgnored() async {
        let reader = CLITokenReader(
            directories: ["/fake"],
            isExecutable: { _ in true },
            run: { _, _ in "no oauth token found for github.com\n" }
        )
        let token = await reader.token(for: githubAccount)
        XCTAssertNil(token)
        let missing = CLITokenReader(directories: ["/fake"], isExecutable: { _ in false }, run: { _, _ in "gho_x" })
        let none = await missing.token(for: githubAccount)
        XCTAssertNil(none, "gh isn't installed")
    }
}

/// A Keychain whose read takes a while, as it does while macOS asks for access; counts reads.
final class SlowTokenStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private let tokens: [String: String]
    private var count = 0

    init(_ tokens: [String: String]) {
        self.tokens = tokens
    }

    var reads: Int {
        lock.withLock { count }
    }

    func token(forHost host: String) -> String? {
        lock.withLock { count += 1 }
        Thread.sleep(forTimeInterval: 0.2)
        return tokens[host]
    }

    func hasToken(forHost host: String) -> Bool {
        tokens[host] != nil
    }

    func save(_: String, forHost _: String) throws {}
    func remove(forHost _: String) {}
}
