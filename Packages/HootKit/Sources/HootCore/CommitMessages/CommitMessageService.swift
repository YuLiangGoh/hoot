import Foundation
import Observation

/// Who writes commit message suggestions, and the Claude key (Phase 23).
///
/// The key is in the Keychain. Until Hoot has a Developer ID, macOS asks after each update whether
/// Hoot may read it (the Phase 20 spike), so it's read at most once per launch, and only when a
/// suggestion needs it.
@MainActor
@Observable
public final class CommitMessageService {
    /// The Keychain account the Claude key is saved under.
    public nonisolated static let keyAccount = "api.anthropic.com"

    /// Settings → Commit Messages. `.off` hides Suggest Message.
    public var kind: CommitMessageProviderKind
    /// Whether a Claude key is saved, without reading it.
    public private(set) var hasKey: Bool

    @ObservationIgnored private let keys: TokenStore
    @ObservationIgnored private let onDevice: any CommitMessageProvider
    @ObservationIgnored private let makeClaude: @Sendable (String) -> any CommitMessageProvider
    @ObservationIgnored private let testClaudeKey: @Sendable (String) async throws(CommitMessageError) -> Void
    /// `.some(nil)` once read and found missing.
    @ObservationIgnored private var readKey: String??
    @ObservationIgnored private var keyRead: Task<String?, Never>?

    public init(
        kind: CommitMessageProviderKind,
        keys: TokenStore = KeychainTokenStore(service: KeychainTokenStore.claudeKeyService),
        onDevice: any CommitMessageProvider = OnDeviceCommitMessageProvider(),
        makeClaude: @escaping @Sendable (String) -> any CommitMessageProvider = { ClaudeCommitMessageProvider(apiKey: $0) },
        testClaudeKey: @escaping @Sendable (String) async throws(CommitMessageError) -> Void = { key throws(CommitMessageError) in
            try await ClaudeCommitMessageProvider(apiKey: key).testKey()
        }
    ) {
        self.kind = kind
        self.keys = keys
        self.onDevice = onDevice
        self.makeClaude = makeClaude
        self.testClaudeKey = testClaudeKey
        hasKey = keys.hasToken(forHost: Self.keyAccount)
    }

    /// The default when nothing has been chosen: on this Mac where Apple's model can ever run, else off.
    public static func defaultKind(onDeviceUnavailability: OnDeviceUnavailability?) -> CommitMessageProviderKind {
        onDeviceUnavailability == .notSupported ? .off : .onDevice
    }

    /// The provider to ask now, or why there's none.
    public func provider() async throws(CommitMessageError) -> any CommitMessageProvider {
        switch kind {
        case .off:
            throw .unavailable(.notSupported)
        case .onDevice:
            return onDevice
        case .claude:
            guard let key = await key() else { throw .noKey }
            return makeClaude(key)
        }
    }

    /// Reads the key once, off the main thread (the Keychain may ask first, which blocks).
    private func key() async -> String? {
        if let readKey {
            return readKey
        }
        if keyRead == nil {
            let keys = keys
            keyRead = Task.detached { keys.token(forHost: Self.keyAccount) }
        }
        let key = await keyRead?.value
        readKey = .some(key)
        keyRead = nil
        return key
    }

    public func saveKey(_ key: String) throws {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        try keys.save(key, forHost: Self.keyAccount)
        readKey = .some(key)
        hasKey = true
    }

    public func removeKey() {
        keys.remove(forHost: Self.keyAccount)
        readKey = .some(nil)
        hasKey = false
    }

    /// Settings' Test Key: `key` as typed, else the saved one.
    public func testKey(_ typed: String? = nil) async throws(CommitMessageError) {
        let typed = typed?.trimmingCharacters(in: .whitespacesAndNewlines)
        let key: String? = if let typed, !typed.isEmpty {
            typed
        } else {
            await self.key()
        }
        guard let key else { throw .noKey }
        try await testClaudeKey(key)
    }
}
