import CryptoKit
import Foundation

/// One of a host's SSH keys, as `ssh-keyscan` printed it.
public struct SSHHostKey: Sendable, Equatable, Hashable {
    public var hostname: String
    /// "ssh-ed25519", "ecdsa-sha2-nistp256", "ssh-rsa".
    public var type: String
    public var base64: String

    /// "SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU", as `ssh-keygen -l` and the sites write it.
    public var fingerprint: String? {
        guard let blob = Data(base64Encoded: base64) else { return nil }
        let digest = Data(SHA256.hash(data: blob)).base64EncodedString()
        return "SHA256:" + digest.trimmingCharacters(in: CharacterSet(charactersIn: "="))
    }

    /// "ED25519", for people.
    public var displayType: String {
        switch type {
        case "ssh-ed25519": "ED25519"
        case "ssh-rsa": "RSA"
        default: type.hasPrefix("ecdsa") ? "ECDSA" : type
        }
    }

    /// The `known_hosts` line.
    var knownHostsLine: String {
        "\(hostname) \(type) \(base64)"
    }

    /// Reads `ssh-keyscan`'s lines ("host type base64"), skipping its "# host:22 SSH-2.0-…" comments.
    static func parse(_ output: String, hostname: String) -> [SSHHostKey] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(separator: " ")
            guard fields.count >= 3, !line.hasPrefix("#"), fields[0] == hostname,
                  Data(base64Encoded: String(fields[2])) != nil
            else { return nil }
            return SSHHostKey(hostname: hostname, type: String(fields[1]), base64: String(fields[2]))
        }
    }
}

/// What can be said about a host's keys before trusting them.
public enum SSHHostKeyVerdict: Sendable, Equatable {
    /// Every key matches the fingerprints the site publishes (github.com, gitlab.com).
    case matchesPublished
    /// A key isn't one the site publishes: someone may be in between. Never trusted.
    case differsFromPublished
    /// A self-hosted server: only its admin can confirm the fingerprint.
    case unpublished
}

public extension SSHSetup {
    /// The fingerprints github.com and gitlab.com publish in their docs (checked 2026-12-11).
    static let publishedFingerprints: [String: Set<String>] = [
        "github.com": [
            "SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU",
            "SHA256:p2QAMXNIC1TJYWeIOttrVc98/R1BUFWu3/LiyKgUfQM",
            "SHA256:uNiVztksCsDhcc0u9e8BujQXVUpKZIDTMczCvj3tD2s",
        ],
        "gitlab.com": [
            "SHA256:eUXGGm1YGsMAS7vkcx6JOJdOGHPem5gQp4taiCfCLB8",
            "SHA256:HbW3g8zUjNSksFbqTiUWPWg2Bq1x8xdGUrliXFzSnUw",
            "SHA256:ROQFvPThGrW4RuWLoL9tq9I9zJ42fK4XywyRtbOz/EQ",
        ],
    ]

    /// `ssh-keyscan` of the account's host on port 22. Empty when it can't be reached.
    func scanHostKeys(_ account: ForgeAccount) async -> [SSHHostKey] {
        let arguments = ["-T", "10", "-t", "ed25519,ecdsa,rsa", account.hostname]
        guard let output = await run(Self.keyscan, arguments, [:]) else { return [] }
        return SSHHostKey.parse(output.output, hostname: account.hostname)
    }

    static func verdict(_ keys: [SSHHostKey], hostname: String) -> SSHHostKeyVerdict {
        guard let published = publishedFingerprints[hostname] else { return .unpublished }
        let all = keys.allSatisfy { $0.fingerprint.map(published.contains) == true }
        return all && !keys.isEmpty ? .matchesPublished : .differsFromPublished
    }

    var knownHostsURL: URL {
        directory.appendingPathComponent("known_hosts")
    }

    /// Adds the keys to `~/.ssh/known_hosts`, at its end; creates it (private) when missing.
    /// Keys from a site whose published fingerprints they don't match are refused.
    func trust(_ keys: [SSHHostKey]) throws(SSHSetupError) {
        guard let hostname = keys.first?.hostname else { return }
        guard Self.verdict(keys, hostname: hostname) != .differsFromPublished else {
            throw .knownHostsUnwritable("The keys don’t match the ones \(hostname) publishes.")
        }
        let lines = keys.map(\.knownHostsLine).joined(separator: "\n") + "\n"
        let files = FileManager.default
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            guard files.fileExists(atPath: knownHostsURL.path) else {
                files.createFile(atPath: knownHostsURL.path, contents: Data(lines.utf8), attributes: [.posixPermissions: 0o600])
                return
            }
            let existing = try Data(contentsOf: knownHostsURL)
            let handle = try FileHandle(forWritingTo: knownHostsURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            let separator = existing.isEmpty || existing.last == UInt8(ascii: "\n") ? "" : "\n"
            try handle.write(contentsOf: Data((separator + lines).utf8))
        } catch {
            throw .knownHostsUnwritable(error.localizedDescription)
        }
    }
}
