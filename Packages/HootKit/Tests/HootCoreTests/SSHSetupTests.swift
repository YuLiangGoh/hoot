import Foundation
@testable import HootCore
import XCTest

/// SSH for an account's host. Keys are made by the real `ssh-keygen`, in a throwaway home folder;
/// `ssh` and `ssh-add` (which would reach a server and your Keychain) answer from a table.
final class SSHSetupTests: XCTestCase {
    private var home: URL!
    private let gitlab = ForgeAccount(kind: .gitlab, host: "git.example.com:8443")

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("hoot-ssh-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    /// Records what was run; `ssh-keygen` is real, the others answer `reply`.
    private final class Calls: @unchecked Sendable {
        let lock = NSLock()
        var all: [SSHCall] = []
    }

    private func setup(
        _ calls: Calls = Calls(),
        reply: @escaping @Sendable (String, [String]) -> ToolOutput? = { _, _ in ToolOutput(status: 0, output: "") }
    ) -> SSHSetup {
        let real = ToolRunner.run(timeout: 20)
        return SSHSetup(home: home, run: { tool, arguments, environment in
            calls.lock.withLock { calls.all.append(SSHCall(
                tool: tool.lastPathComponent,
                arguments: arguments,
                environment: environment
            )) }
            if tool.lastPathComponent == "ssh-keygen" {
                return await real(tool, arguments, environment)
            }
            return reply(tool.lastPathComponent, arguments)
        }, now: { Date(timeIntervalSince1970: 1_800_000_000) })
    }

    // MARK: - Checking

    func testSSHOutputIsRead() {
        let table: [(String, Int32, SSHStatus)] = [ // swiftlint:disable:this large_tuple
            (
                "Hi octocat! You've successfully authenticated, but GitHub does not provide shell access.",
                1,
                .authenticated("octocat")
            ),
            ("Hi acme/api! You've successfully authenticated, but GitHub does not provide shell access.", 1, .authenticated(nil)),
            ("Welcome to GitLab, @zach.goh!", 0, .authenticated("zach.goh")),
            ("git@github.com: Permission denied (publickey).", 255, .noKeyAccepted),
            ("Host key verification failed.", 255, .hostKeyUnknown),
            ("@@@ WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED! @@@\nHost key verification failed.", 255, .hostKeyChanged),
            ("ssh: Could not resolve hostname nowhere.invalid: nodename nor servname provided", 255, .unreachable),
            ("ssh: connect to host 10.0.0.1 port 22: Operation timed out", 255, .unreachable),
            (
                "Received disconnect: Bye\n  kex_exchange_identification: read: reset ",
                255,
                .failed("kex_exchange_identification: read: reset")
            ),
        ]
        for (output, status, expected) in table {
            XCTAssertEqual(SSHStatus.parse(ToolOutput(status: status, output: output)), expected, output)
        }
        XCTAssertEqual(SSHStatus.parse(nil), .unreachable, "Stopped after its time limit")
    }

    func testTheCheckNeverPromptsAndUsesTheHostNameWithoutTheWebPort() async {
        let calls = Calls()
        let status = await setup(calls) { _, _ in ToolOutput(status: 0, output: "Welcome to GitLab, @mona!") }.check(gitlab)
        XCTAssertEqual(status, .authenticated("mona"))
        XCTAssertEqual(calls.all.first?.tool, "ssh")
        XCTAssertEqual(calls.all.first?.arguments.last, "git@git.example.com")
        XCTAssertTrue(calls.all.first?.arguments.contains("BatchMode=yes") == true)
    }

    // MARK: - Generating

    func testGeneratesAnEd25519KeyForTheHost() async throws {
        let calls = Calls()
        let ssh = setup(calls)
        XCTAssertNil(ssh.existingKey(for: gitlab))
        let key = try await ssh.generate(for: gitlab, passphrase: "", comment: "Hoot on test")
        XCTAssertEqual(key.privateKeyURL.lastPathComponent, "hoot_git_example_com")
        XCTAssertTrue(key.publicKey.hasPrefix("ssh-ed25519 "))
        XCTAssertTrue(key.publicKey.hasSuffix("Hoot on test"))
        XCTAssertEqual(ssh.existingKey(for: gitlab), key)
        let mode = try FileManager.default.attributesOfItem(atPath: key.privateKeyURL.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        XCTAssertFalse(calls.all.contains { $0.tool == "ssh-add" }, "No passphrase: nothing for the Keychain")
    }

    func testAPassphraseGoesToTheKeychainThroughAnAskpassScript() async throws {
        let calls = Calls()
        let key = try await setup(calls).generate(for: gitlab, passphrase: "correct horse", comment: "c")
        let add = try XCTUnwrap(calls.all.first { $0.tool == "ssh-add" })
        XCTAssertEqual(add.arguments, ["--apple-use-keychain", key.privateKeyURL.path])
        XCTAssertEqual(add.environment["HOOT_SSH_PASSPHRASE"], "correct horse")
        XCTAssertEqual(add.environment["SSH_ASKPASS_REQUIRE"], "force")
        let script = try XCTUnwrap(add.environment["SSH_ASKPASS"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: script), "The askpass script is deleted afterwards")
    }

    func testAKeyIsNeverReplaced() async throws {
        let ssh = setup()
        let first = try await ssh.generate(for: gitlab, passphrase: "", comment: "c")
        do {
            _ = try await ssh.generate(for: gitlab, passphrase: "", comment: "c")
            XCTFail("A second key was made over the first")
        } catch {
            XCTAssertEqual(error, .keyExists(first.privateKeyURL))
        }
        XCTAssertEqual(ssh.existingKey(for: gitlab), first)
    }

    func testAKeychainFailureKeepsTheKey() async throws {
        let ssh = setup { tool, _ in tool == "ssh-add" ? ToolOutput(status: 1, output: "Could not add identity") : nil }
        do {
            _ = try await ssh.generate(for: gitlab, passphrase: "p", comment: "c")
            XCTFail("Expected the Keychain step to fail")
        } catch {
            XCTAssertEqual(error, .keychainFailed("Could not add identity"))
        }
        XCTAssertNotNil(ssh.existingKey(for: gitlab))
    }

    // MARK: - ~/.ssh/config

    func testTheConfigIsBackedUpThenAppendedToOnce() async throws {
        let ssh = setup()
        try FileManager.default.createDirectory(at: ssh.directory, withIntermediateDirectories: true)
        let original = "Host *\n  User me\n  IdentityFile ~/.ssh/id_ed25519"
        try original.write(to: ssh.configURL, atomically: true, encoding: .utf8)
        let key = try await ssh.generate(for: gitlab, passphrase: "", comment: "c")

        let addition = try XCTUnwrap(ssh.configAddition(for: key))
        XCTAssertTrue(addition.contains("Host git.example.com\n  IdentityFile ~/.ssh/hoot_git_example_com\n"))
        let backup = try XCTUnwrap(ssh.addToConfig(key))
        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), original)
        XCTAssertEqual(backup.lastPathComponent, "config.hoot-backup-" + stamp())
        let config = try String(contentsOf: ssh.configURL, encoding: .utf8)
        XCTAssertEqual(config, original + "\n\n" + addition, "Appended after the old text, untouched")

        XCTAssertNil(ssh.configAddition(for: key), "Already there")
        XCTAssertNil(try ssh.addToConfig(key))
        XCTAssertEqual(try String(contentsOf: ssh.configURL, encoding: .utf8), config, "Not added twice")
    }

    func testAMissingConfigIsCreatedPrivate() async throws {
        let ssh = setup()
        let key = try await ssh.generate(for: gitlab, passphrase: "", comment: "c")
        XCTAssertNil(try ssh.addToConfig(key), "Nothing to back up")
        let mode = try FileManager.default.attributesOfItem(atPath: ssh.configURL.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        XCTAssertTrue(try String(contentsOf: ssh.configURL, encoding: .utf8).hasPrefix("# Added by Hoot for git.example.com"))
    }

    private func stamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date(timeIntervalSince1970: 1_800_000_000))
    }

    // MARK: - Adding the key on the site

    private func upload(_ account: ForgeAccount, _ reply: StubURLProtocol.Reply) async -> Result<SSHKeyUpload, SSHUploadError> {
        let client = HTTPForgeClient(session: StubURLProtocol.session { _ in reply }, now: { Date(timeIntervalSince1970: 1000) })
        do {
            return try await .success(client.addSSHKey("ssh-ed25519 AAAA c", title: "Hoot", to: account, token: "t"))
        } catch {
            return .failure(error)
        }
    }

    func testKeysAreAddedOnEachHostsAPI() async throws {
        let cases: [(ForgeAccount, String)] = [
            (.cloud(.github), "https://api.github.com/user/keys"),
            (ForgeAccount(kind: .github, host: "github.example.com"), "https://github.example.com/api/v3/user/keys"),
            (ForgeAccount(kind: .github, host: "acme.ghe.com"), "https://api.acme.ghe.com/user/keys"),
            (gitlab, "https://git.example.com:8443/api/v4/user/keys"),
        ]
        for (account, url) in cases {
            let result = await upload(account, .init(status: 201))
            XCTAssertEqual(result, .success(.added))
            let request = try XCTUnwrap(StubURLProtocol.requests.first)
            XCTAssertEqual(request.url?.absoluteString, url)
            XCTAssertEqual(request.httpMethod, "POST")
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: String])
            XCTAssertEqual(body, ["title": "Hoot", "key": "ssh-ed25519 AAAA c"])
        }
        XCTAssertEqual(StubURLProtocol.requests.first?.value(forHTTPHeaderField: "PRIVATE-TOKEN"), "t")
    }

    func testAnswersAreRead() async {
        let github = ForgeAccount.cloud(.github)
        let alreadyGitHub = #"{"errors":[{"message":"key is already in use"}]}"#
        let alreadyGitLab = #"{"message":{"key":["has already been taken"]}}"#
        await assertUpload(github, .init(status: 422, body: alreadyGitHub), .success(.alreadyAdded))
        await assertUpload(gitlab, .init(status: 400, body: alreadyGitLab), .success(.alreadyAdded))
        await assertUpload(github, .init(status: 404), .failure(.notPermitted), "GitHub hides a missing scope as 404")
        await assertUpload(gitlab, .init(status: 403, body: #"{"error":"insufficient_scope"}"#), .failure(.notPermitted))
        await assertUpload(github, .init(status: 401), .failure(.forge(.tokenRejected)))
        await assertUpload(
            github,
            .init(status: 422, body: #"{"message":"key is invalid"}"#),
            .failure(.forge(.unexpected(status: 422)))
        )
        await assertUpload(github, .init(error: URLError(.notConnectedToInternet)), .failure(.forge(.unreachable)))
    }

    private func assertUpload(
        _ account: ForgeAccount,
        _ reply: StubURLProtocol.Reply,
        _ expected: Result<SSHKeyUpload, SSHUploadError>,
        _ message: String = "",
        line: UInt = #line
    ) async {
        let result = await upload(account, reply)
        XCTAssertEqual(result, expected, message, line: line)
    }

    @MainActor
    func testTheStoreAddsKeysWithTheAccountsToken() async {
        let account = gitlab
        let store = PullRequestStore(
            client: HTTPForgeClient(session: StubURLProtocol.session { _ in .init(status: 201) }),
            tokens: ForgeTokenProvider(cli: CLITokenReader(directories: []), store: InMemoryTokenStore([account.host: "saved"]))
        ) { _, _ in nil }
        store.accounts = [account]
        let key = SSHKey(hostname: account.hostname, privateKeyURL: home.appendingPathComponent("k"), publicKey: "ssh-ed25519 A")
        let added = await store.addSSHKey(key, title: "Hoot", for: account)
        XCTAssertEqual(added, .success(.added))
        XCTAssertEqual(StubURLProtocol.requests.first?.value(forHTTPHeaderField: "PRIVATE-TOKEN"), "saved")

        let other = ForgeAccount(kind: .github, host: "github.example.com")
        let none = await store.addSSHKey(key, title: "Hoot", for: other)
        XCTAssertEqual(none, .failure(.forge(.noToken)))
    }
}

/// One tool run by `SSHSetup`.
private struct SSHCall {
    var tool: String
    var arguments: [String]
    var environment: [String: String]
}
