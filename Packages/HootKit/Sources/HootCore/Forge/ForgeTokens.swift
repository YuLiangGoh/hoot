import Foundation
import Security

/// Where personal access tokens pasted in Settings → Accounts are kept.
/// Tokens are kept per host ("github.com", "git.example.com"): one account per host for now.
public protocol TokenStore: Sendable {
    func token(forHost host: String) -> String?
    func save(_ token: String, forHost host: String) throws
    func remove(forHost host: String)
    /// Whether a token is saved, without reading it (reading may ask for Keychain access).
    func hasToken(forHost host: String) -> Bool
}

/// Tokens in the login Keychain, one generic password per host. Those saved before accounts
/// existed, under github.com and gitlab.com, are found the same way.
///
/// Until Hoot has a Developer ID, every update is signed differently, and macOS asks once per
/// update whether Hoot may read the item it saved (the Phase 20 spike). So the token is read at most
/// once per launch, and only when a host's status is on and its command-line tool isn't signed in.
public struct KeychainTokenStore: TokenStore {
    public static let service = "io.github.yulianggoh.hoot.forge-token"
    /// The Claude API key for commit message suggestions (Phase 23), under the account "api.anthropic.com".
    public static let claudeKeyService = "io.github.yulianggoh.hoot.claude-key"

    /// The Keychain service the items are saved under.
    public let serviceName: String

    public init(service: String = KeychainTokenStore.service) {
        serviceName = service
    }

    private func query(_ host: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: host,
        ]
    }

    public func token(forHost host: String) -> String? {
        var query = query(host)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func hasToken(forHost host: String) -> Bool {
        var query = query(host)
        query[kSecReturnAttributes as String] = true
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    public func save(_ token: String, forHost host: String) throws {
        remove(forHost: host)
        var item = query(host)
        item[kSecValueData as String] = Data(token.utf8)
        item[kSecAttrLabel as String] = "Hoot: \(host) token"
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    public func remove(forHost host: String) {
        SecItemDelete(query(host) as CFDictionary)
    }
}

/// Tokens in memory, for tests and demo runs (which never touch your Keychain).
public final class InMemoryTokenStore: TokenStore, @unchecked Sendable {
    // @unchecked: `tokens` is guarded by `lock`.
    private let lock = NSLock()
    private var tokens: [String: String]

    /// Tokens by host: `["github.com": "ghp_…"]`.
    public init(_ tokens: [String: String] = [:]) {
        self.tokens = tokens
    }

    public func token(forHost host: String) -> String? {
        lock.withLock { tokens[host] }
    }

    public func hasToken(forHost host: String) -> Bool {
        token(forHost: host) != nil
    }

    public func save(_ token: String, forHost host: String) throws {
        lock.withLock { tokens[host] = token }
    }

    public func remove(forHost host: String) {
        _ = lock.withLock { tokens.removeValue(forKey: host) }
    }
}

/// Reads the token of a signed-in `gh` or `glab`. Found the way `GitLocator` finds Git, since a GUI
/// app doesn't get the shell's `PATH`.
public struct CLITokenReader: Sendable {
    public static let defaultDirectories = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]

    /// Runs a tool and returns its standard output, or `nil` when it fails or takes too long.
    public typealias Run = @Sendable (URL, [String]) async -> String?

    private let directories: [String]
    private let isExecutable: @Sendable (String) -> Bool
    private let run: Run

    public init(
        directories: [String] = CLITokenReader.defaultDirectories,
        isExecutable: @escaping @Sendable (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) },
        run: @escaping Run = CLITokenReader.runProcess
    ) {
        self.directories = directories
        self.isExecutable = isExecutable
        self.run = run
    }

    /// The tool, when it's installed.
    public func executable(for kind: ForgeKind) -> URL? {
        directories.lazy.map { "\($0)/\(kind.cliName)" }.first(where: isExecutable).map { URL(fileURLWithPath: $0) }
    }

    /// `gh auth token --hostname <host>`, or `glab config get token --host <host>`.
    /// `nil` when the tool isn't installed or isn't signed in to that host.
    public func token(for account: ForgeAccount) async -> String? {
        guard let tool = executable(for: account.kind) else { return nil }
        let arguments = switch account.kind {
        case .github: ["auth", "token", "--hostname", account.host]
        case .gitlab: ["config", "get", "token", "--host", account.host]
        }
        let token = await run(tool, arguments)?.trimmingCharacters(in: .whitespacesAndNewlines)
        // One line, no spaces: anything else is a message, not a token.
        guard let token, !token.isEmpty, !token.contains(where: \.isWhitespace) else { return nil }
        return token
    }

    /// Runs `tool` with a 5-second limit and no terminal, so it can never wait for input.
    public static let runProcess: Run = { tool, arguments in
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = tool
            process.arguments = arguments
            var environment = ProcessInfo.processInfo.environment
            environment["GH_PROMPT_DISABLED"] = "1"
            environment["NO_COLOR"] = "1"
            process.environment = environment
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            let resumed = ResumeOnce(continuation)
            process.terminationHandler = { process in
                let data = output.fileHandleForReading.readDataToEndOfFile()
                resumed.resume(process.terminationStatus == 0 ? String(data: data, encoding: .utf8) : nil)
            }
            do {
                try process.run()
            } catch {
                resumed.resume(nil)
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
                if process.isRunning {
                    process.terminate()
                }
                resumed.resume(nil)
            }
        }
    }
}

/// Resumes a continuation once, whichever of exit and timeout comes first.
private final class ResumeOnce: @unchecked Sendable {
    // @unchecked: guarded by `lock`.
    private let lock = NSLock()
    private var continuation: CheckedContinuation<String?, Never>?

    init(_ continuation: CheckedContinuation<String?, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: String?) {
        let pending = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        pending?.resume(returning: value)
    }
}

/// Finds a forge's token, in order: its command-line tool if signed in, then the token pasted in
/// Settings. Not `git credential fill`: with an SSH remote there's nothing to find, and a helper may prompt.
public struct ForgeTokenProvider: Sendable {
    public let cli: CLITokenReader
    public let store: TokenStore

    public init(cli: CLITokenReader = CLITokenReader(), store: TokenStore = KeychainTokenStore()) {
        self.cli = cli
        self.store = store
    }

    public func token(for account: ForgeAccount) async -> ForgeToken? {
        if let token = await cli.token(for: account) {
            return ForgeToken(value: token, source: .cli(account.kind.cliName))
        }
        let store = store
        let host = account.host
        // The Keychain may ask for access, which blocks the calling thread until answered.
        let saved = await Task.detached { store.token(forHost: host) }.value
        return saved.map { ForgeToken(value: $0, source: .personalAccessToken) }
    }
}
