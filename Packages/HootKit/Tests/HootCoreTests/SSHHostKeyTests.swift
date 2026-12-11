import Foundation
@testable import HootCore
import XCTest

/// Trust Host Key…: what `ssh-keyscan` printed, its fingerprints, the check against the ones
/// github.com and gitlab.com publish, and `known_hosts`, in a throwaway home folder.
final class SSHHostKeyTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("hoot-hostkeys-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    /// github.com's Ed25519 key, as `ssh-keyscan -t ed25519 github.com` prints it.
    private let github = "github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl"

    private func setup(_ output: String) -> SSHSetup {
        SSHSetup(home: home, run: { tool, _, _ in
            tool.lastPathComponent == "ssh-keyscan" ? ToolOutput(status: 0, output: output) : nil
        })
    }

    func testKeysAndFingerprintsAreRead() async {
        let output = "# github.com:22 SSH-2.0-babeld-1\n\(github)\nnot a key line\n"
        let keys = await setup(output).scanHostKeys(.cloud(.github))
        XCTAssertEqual(keys.count, 1)
        XCTAssertEqual(keys.first?.displayType, "ED25519")
        XCTAssertEqual(keys.first?.fingerprint, "SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU", "As GitHub publishes it")
        XCTAssertEqual(SSHSetup.verdict(keys, hostname: "github.com"), .matchesPublished)
    }

    func testKeysTheSiteDoesntPublishAreRefused() throws {
        let impostor = SSHHostKey(
            hostname: "github.com",
            type: "ssh-ed25519",
            base64: Data(repeating: 7, count: 51).base64EncodedString()
        )
        XCTAssertEqual(SSHSetup.verdict([impostor], hostname: "github.com"), .differsFromPublished)
        XCTAssertEqual(SSHSetup.verdict([], hostname: "github.com"), .differsFromPublished)
        let ssh = setup("")
        XCTAssertThrowsError(try ssh.trust([impostor]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: ssh.knownHostsURL.path), "Nothing written")

        let selfHosted = SSHHostKey(hostname: "git.example.com", type: "ssh-ed25519", base64: impostor.base64)
        XCTAssertEqual(SSHSetup.verdict([selfHosted], hostname: "git.example.com"), .unpublished)
    }

    func testTrustedKeysAreAppendedToKnownHosts() async throws {
        let ssh = setup(github)
        try FileManager.default.createDirectory(at: ssh.directory, withIntermediateDirectories: true)
        try "gitlab.com ssh-ed25519 AAAA".write(to: ssh.knownHostsURL, atomically: true, encoding: .utf8)
        let keys = await ssh.scanHostKeys(.cloud(.github))
        try ssh.trust(keys)
        let text = try String(contentsOf: ssh.knownHostsURL, encoding: .utf8)
        XCTAssertEqual(text, "gitlab.com ssh-ed25519 AAAA\n\(github)\n", "Added after what was there, on its own line")
    }

    func testAMissingKnownHostsIsCreatedPrivate() async throws {
        let ssh = setup(github)
        try await ssh.trust(ssh.scanHostKeys(.cloud(.github)))
        let mode = try FileManager.default.attributesOfItem(atPath: ssh.knownHostsURL.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }
}
