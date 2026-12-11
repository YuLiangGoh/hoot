import Foundation

/// A key Hoot made for one host: `~/.ssh/hoot_<host>` and its `.pub`.
public struct SSHKey: Sendable, Equatable {
    public var hostname: String
    public var privateKeyURL: URL
    /// The `.pub` file's one line: "ssh-ed25519 AAAA… comment".
    public var publicKey: String

    public init(hostname: String, privateKeyURL: URL, publicKey: String) {
        self.hostname = hostname
        self.privateKeyURL = privateKeyURL
        self.publicKey = publicKey
    }
}

public enum SSHSetupError: Error, Sendable, Equatable {
    /// A file is already at the key's path. Hoot never replaces a key.
    case keyExists(URL)
    /// `ssh-keygen` failed, with its last line.
    case generateFailed(String)
    /// The key was made, but its passphrase couldn't be saved in the Keychain.
    case keychainFailed(String)
    /// `~/.ssh/config` couldn't be backed up or written.
    case configUnwritable(String)
    /// `~/.ssh/known_hosts` couldn't be written.
    case knownHostsUnwritable(String)
}

/// SSH for an account's host (Settings → Accounts): checks `ssh -T git@<host>`, makes an ed25519
/// key, and adds a `Host` block for it to `~/.ssh/config`. Uses macOS's own `ssh`, `ssh-keygen`
/// and `ssh-add`; reads your existing keys only through `ssh`, and never replaces or rewrites a file:
/// the config is backed up, then appended to.
public struct SSHSetup: Sendable {
    /// `~/.ssh`.
    public let directory: URL
    private let home: URL
    let run: ToolRunner.Run
    private let now: @Sendable () -> Date

    static let ssh = URL(fileURLWithPath: "/usr/bin/ssh")
    static let keygen = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
    static let add = URL(fileURLWithPath: "/usr/bin/ssh-add")
    static let keyscan = URL(fileURLWithPath: "/usr/bin/ssh-keyscan")

    public init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        run: @escaping ToolRunner.Run = ToolRunner.run(timeout: 20),
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.home = home
        directory = home.appendingPathComponent(".ssh", isDirectory: true)
        self.run = run
        self.now = now
    }

    // MARK: - Checking

    /// `ssh -T git@<host>` without prompting: which of your keys, if any, the host accepts.
    /// SSH goes to port 22 of the host's name; a port in the account's host is its web port.
    public func check(_ account: ForgeAccount) async -> SSHStatus {
        let arguments = ["-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "git@\(account.hostname)"]
        return await SSHStatus.parse(run(Self.ssh, arguments, [:]))
    }

    // MARK: - The key

    /// `~/.ssh/hoot_gitlab_example_com`.
    public func keyURL(for account: ForgeAccount) -> URL {
        let name = account.hostname.map { $0.isLetter || $0.isNumber ? $0 : "_" }
        return directory.appendingPathComponent("hoot_" + String(name))
    }

    /// The key Hoot made for the account's host before, if its files are still there.
    public func existingKey(for account: ForgeAccount) -> SSHKey? {
        let url = keyURL(for: account)
        guard FileManager.default.fileExists(atPath: url.path),
              let text = try? String(contentsOf: url.appendingPathExtension("pub"), encoding: .utf8)
        else { return nil }
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return line.isEmpty ? nil : SSHKey(hostname: account.hostname, privateKeyURL: url, publicKey: line)
    }

    /// Makes an ed25519 key for the account's host. With a passphrase, it's saved in your Keychain
    /// (`ssh-add --apple-use-keychain`), so Git never has to ask for it.
    public func generate(for account: ForgeAccount, passphrase: String, comment: String) async throws(SSHSetupError) -> SSHKey {
        let url = keyURL(for: account)
        let files = FileManager.default
        if files.fileExists(atPath: url.path) || files.fileExists(atPath: url.path + ".pub") {
            throw .keyExists(url)
        }
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            throw .generateFailed("Couldn’t create \(display(directory)).")
        }
        let arguments = ["-q", "-t", "ed25519", "-f", url.path, "-N", passphrase, "-C", comment]
        let made = await run(Self.keygen, arguments, [:])
        guard made?.status == 0, let key = existingKey(for: account) else {
            throw .generateFailed(Self.lastLine(made) ?? "ssh-keygen didn’t finish.")
        }
        if !passphrase.isEmpty {
            try await saveInKeychain(key, passphrase: passphrase)
        }
        return key
    }

    /// `ssh-add --apple-use-keychain`, answered by a one-off askpass script that prints the passphrase
    /// from its environment; the script holds no secret and is deleted straight after.
    private func saveInKeychain(_ key: SSHKey, passphrase: String) async throws(SSHSetupError) {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("hoot-askpass-\(UUID().uuidString)")
        let script = folder.appendingPathComponent("askpass")
        defer { try? files.removeItem(at: folder) }
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try Data("#!/bin/sh\nprintf '%s\\n' \"$HOOT_SSH_PASSPHRASE\"\n".utf8).write(to: script)
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        } catch {
            throw .keychainFailed("Couldn’t prepare ssh-add.")
        }
        let environment = [
            "SSH_ASKPASS": script.path,
            "SSH_ASKPASS_REQUIRE": "force",
            "DISPLAY": ":0",
            "HOOT_SSH_PASSPHRASE": passphrase,
        ]
        let added = await run(Self.add, ["--apple-use-keychain", key.privateKeyURL.path], environment)
        guard added?.status == 0 else {
            throw .keychainFailed(Self.lastLine(added) ?? "ssh-add didn’t finish.")
        }
    }

    // MARK: - ~/.ssh/config

    public var configURL: URL {
        directory.appendingPathComponent("config")
    }

    /// What Add to SSH Config adds, or `nil` when the config already names the key.
    public func configAddition(for key: SSHKey) -> String? {
        let config = (try? String(contentsOf: configURL, encoding: .utf8)) ?? ""
        let path = identityPath(key.privateKeyURL)
        if config.contains(path) || config.contains(key.privateKeyURL.path) {
            return nil
        }
        // IdentityFile adds to the keys tried, so this works below a `Host *` block too.
        return """
        # Added by Hoot for \(key.hostname)
        Host \(key.hostname)
          IdentityFile \(path)
          AddKeysToAgent yes
          UseKeychain yes

        """
    }

    /// Backs the config up beside it (`config.hoot-backup-20261211-153000`), then appends the
    /// key's block. Returns the backup, or `nil` when there was no config to back up.
    @discardableResult
    public func addToConfig(_ key: SSHKey) throws(SSHSetupError) -> URL? {
        guard let addition = configAddition(for: key) else { return nil }
        let files = FileManager.default
        do {
            guard files.fileExists(atPath: configURL.path) else {
                try files.createDirectory(
                    at: directory,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
                files.createFile(atPath: configURL.path, contents: Data(addition.utf8), attributes: [.posixPermissions: 0o600])
                return nil
            }
            let existing = try Data(contentsOf: configURL)
            let backup = directory.appendingPathComponent("config.hoot-backup-" + Self.stamp(now()))
            try existing.write(to: backup, options: .withoutOverwriting)
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
            // Appended in place, so a config that's a link (to dotfiles) stays one.
            let handle = try FileHandle(forWritingTo: configURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            let separator = existing.last == UInt8(ascii: "\n") ? "\n" : "\n\n"
            try handle.write(contentsOf: Data((separator + addition).utf8))
            return backup
        } catch {
            throw .configUnwritable(error.localizedDescription)
        }
    }

    /// `~/.ssh/hoot_x` when the key is in your home folder, quoted when the path has a space.
    func identityPath(_ url: URL) -> String {
        let homePath = home.path.hasSuffix("/") ? home.path : home.path + "/"
        let path = url.path.hasPrefix(homePath) ? "~/" + url.path.dropFirst(homePath.count) : url.path
        return path.contains(" ") ? "\"\(path)\"" : path
    }

    /// `~/.ssh` for messages.
    public func display(_ url: URL) -> String {
        identityPath(url).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }

    private static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }

    private static func lastLine(_ output: ToolOutput?) -> String? {
        output?.output.split(whereSeparator: \.isNewline).last.map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
