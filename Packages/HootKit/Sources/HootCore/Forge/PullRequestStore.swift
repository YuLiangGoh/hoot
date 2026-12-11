import Foundation
import HootGit
import Observation

/// Which repository and branch to ask a forge about.
public struct PullRequestTarget: Sendable, Equatable, Hashable {
    public var repository: ForgeRepository
    /// The branch's name on the remote: the upstream's, or the local name when it has none.
    public var branch: String
    /// Whether the branch is on the remote yet. A pull request can only be opened from one that is.
    public var isPushed: Bool

    public init(repository: ForgeRepository, branch: String, isPushed: Bool = true) {
        self.repository = repository
        self.branch = branch
        self.isPushed = isPushed
    }
}

/// The pull request status of each repository's current branch (Phase 20), for the popover's badge
/// and menus.
///
/// Off until an account is added in Settings → Accounts, and only for its host. Asked on popover open (at most once a
/// minute per repository and branch), after a push, and with each auto-fetch round; never otherwise.
/// A failure stays here and in Settings, and never stands in the way of Git.
@MainActor
@Observable
public final class PullRequestStore {
    public enum State: Sendable, Equatable {
        case loading
        case loaded(ForgeLookup)
        case failed(ForgeError)
    }

    public struct Status: Sendable, Equatable {
        public var target: PullRequestTarget
        public var state: State
        /// When the last answer arrived; `nil` while the first is on its way.
        public var checkedAt: Date?

        public init(target: PullRequestTarget, state: State, checkedAt: Date? = nil) {
            self.target = target
            self.state = state
            self.checkedAt = checkedAt
        }

        /// The pull request, once known.
        public var pullRequest: PullRequest? {
            if case let .loaded(.pullRequest(request)) = state {
                return request
            }
            return nil
        }

        public var error: ForgeError? {
            if case let .failed(error) = state {
                return error
            }
            return nil
        }
    }

    /// The accounts in Settings → Accounts. Only enabled ones are asked. Empty by default: nothing
    /// leaves the Mac.
    public var accounts: [ForgeAccount] = [] {
        didSet {
            guard accounts != oldValue else { return }
            // An account removed, turned off or pointed elsewhere starts over; a new login doesn't.
            for old in oldValue
                where !enabledAccounts.contains(where: { $0.id == old.id && $0.host == old.host && $0.kind == old.kind })
            {
                tokens[old.id] = nil
                tokenReads[old.id] = nil
                hostErrors[old.id] = nil
                pausedUntil[old.id] = nil
            }
            statuses = statuses.filter { account(for: $0.value.target.repository) != nil }
        }
    }

    public var enabledAccounts: [ForgeAccount] {
        accounts.filter(\.isEnabled)
    }

    public private(set) var statuses: [UUID: Status] = [:]
    /// The last problem that concerns a whole account (no token, rejected, rate limited, offline), by
    /// account, for Settings. Cleared by the next answer.
    public private(set) var hostErrors: [UUID: ForgeError] = [:]

    /// How often one repository's branch is asked, at most, outside pushes.
    public static let minimumInterval: TimeInterval = 60
    /// Lookups in flight at once.
    static let concurrency = 4

    @ObservationIgnored public let client: ForgeClient
    @ObservationIgnored public let tokenProvider: ForgeTokenProvider
    /// A host Settings → Accounts should open (its account, or Add Account… for it), set by the
    /// popover's Set Up SSH… and Use SSH…; Settings clears it once shown.
    public var accountRequest: String?

    /// The last SSH check of each account's host, for Settings → Accounts (the closed row says it too).
    public private(set) var sshStatuses: [UUID: SSHStatus] = [:]

    /// `ssh -T git@<host>` for the account, remembered for its row.
    @discardableResult
    public func checkSSH(_ account: ForgeAccount) async -> SSHStatus {
        let status = await ssh.check(account)
        sshStatuses[account.id] = status
        return status
    }

    /// SSH for the accounts' hosts in Settings. Demo runs swap in one that never touches `~/.ssh`.
    @ObservationIgnored public var ssh = SSHSetup()
    /// The repository's current branch, on one of the given accounts' hosts.
    public typealias TargetLookup = @MainActor (UUID, [ForgeAccount]) async -> PullRequestTarget?

    @ObservationIgnored private let target: TargetLookup
    @ObservationIgnored private let now: @Sendable () -> Date
    /// Read once per launch per account (the Keychain may ask), including "none found", until Settings changes.
    @ObservationIgnored private var tokens: [UUID: ForgeToken?] = [:]
    /// A read in progress per account: lookups running at once share it, so the Keychain (which may
    /// ask) is read once, not once per repository.
    @ObservationIgnored private var tokenReads: [UUID: Task<ForgeToken?, Never>] = [:]
    @ObservationIgnored private var pausedUntil: [UUID: Date] = [:]
    @ObservationIgnored private var inFlight: Set<UUID> = []

    public init(
        client: ForgeClient,
        tokens: ForgeTokenProvider,
        now: @escaping @Sendable () -> Date = Date.init,
        target: @escaping TargetLookup
    ) {
        self.client = client
        tokenProvider = tokens
        self.now = now
        self.target = target
    }

    /// A store asking about `repositories`' current branches, on the remote their branch tracks.
    public convenience init(
        repositories: RepositoryStore,
        client: ForgeClient = HTTPForgeClient(),
        tokens: ForgeTokenProvider = ForgeTokenProvider()
    ) {
        self.init(client: client, tokens: tokens) { [weak repositories] id, accounts in
            guard let repositories else { return nil }
            return await Self.target(for: id, in: repositories, accounts: accounts)
        }
    }

    /// The repository's current branch, if its remote is on one of `accounts`' hosts.
    public static func target(
        for id: UUID,
        in repositories: RepositoryStore,
        accounts: [ForgeAccount]
    ) async -> PullRequestTarget? {
        guard let item = repositories.items.first(where: { $0.id == id }),
              let branch = item.snapshot.status?.branch, let head = branch.head,
              let page = await repositories.remotePage(id), let repository = ForgeRepository(page: page, accounts: accounts)
        else { return nil }
        // "origin/feat/x" → "feat/x"
        let upstream = branch.upstream.flatMap { name in name.firstIndex(of: "/").map { String(name[name.index(after: $0)...]) } }
        return PullRequestTarget(repository: repository, branch: upstream ?? head, isPushed: upstream != nil)
    }

    /// The status to show for a repository, when its host is on.
    public func status(for id: UUID) -> Status? {
        statuses[id]
    }

    // MARK: - Refreshing

    /// Asks the forge about each repository's branch, at most `concurrency` at a time. Without `force`,
    /// a repository asked less than a minute ago on the same branch is skipped.
    public func refresh(_ ids: [UUID], force: Bool = false) async {
        guard !enabledAccounts.isEmpty else { return }
        await withTaskGroup(of: Void.self) { group in
            for (index, id) in ids.enumerated() {
                if index >= Self.concurrency {
                    await group.next()
                }
                group.addTask { await self.refresh(id, force: force) }
            }
        }
    }

    private func refresh(_ id: UUID, force: Bool) async {
        guard !inFlight.contains(id) else { return }
        inFlight.insert(id)
        defer { inFlight.remove(id) }
        guard let target = await target(id, enabledAccounts), let account = account(for: target.repository) else {
            statuses[id] = nil
            return
        }
        let previous = statuses[id]
        guard force || !isFresh(previous, for: target), !isPaused(account) else { return }
        // A new branch shows nothing until its answer: the old branch's badge would be wrong.
        if previous?.target != target {
            statuses[id] = Status(target: target, state: .loading)
        }
        guard let token = await token(for: account) else {
            record(.failed(.noToken), for: id, target: target)
            return
        }
        do {
            let lookup = try await client.lookup(target.repository, branch: target.branch, token: token.value)
            hostErrors[account.id] = nil
            record(.loaded(lookup), for: id, target: target)
        } catch {
            guard error != .cancelled else { return }
            react(to: error, account: account, token: token)
            record(.failed(error), for: id, target: target)
        }
    }

    /// Asked less than a minute ago about the same branch.
    private func isFresh(_ status: Status?, for target: PullRequestTarget) -> Bool {
        guard let status, status.target == target, let checkedAt = status.checkedAt else { return false }
        return now().timeIntervalSince(checkedAt) < Self.minimumInterval
    }

    /// The enabled account for the repository's host.
    public func account(for repository: ForgeRepository) -> ForgeAccount? {
        enabledAccounts.first { $0.serves(repository) }
    }

    /// Rate limited: nothing is asked of the host until the limit resets, even after a push.
    private func isPaused(_ account: ForgeAccount) -> Bool {
        pausedUntil[account.id].map { now() < $0 } ?? false
    }

    /// A rejected token is read again (`gh` may have signed in since; a pasted one stays until
    /// replaced), and a rate limit pauses the host until it resets.
    private func react(to error: ForgeError, account: ForgeAccount, token: ForgeToken) {
        switch error {
        case .tokenRejected where token.source != .personalAccessToken:
            tokens[account.id] = nil
        case let .rateLimited(resetsAt):
            pausedUntil[account.id] = resetsAt ?? now().addingTimeInterval(15 * 60)
        default:
            break
        }
    }

    private func record(_ state: State, for id: UUID, target: PullRequestTarget) {
        // Turned off, or the branch moved, while the forge answered.
        guard let account = account(for: target.repository) else { return }
        if case let .failed(error) = state, Self.concernsHost(error) {
            hostErrors[account.id] = error
        }
        statuses[id] = Status(target: target, state: state, checkedAt: now())
    }

    /// Errors about the account or the connection rather than one repository.
    static func concernsHost(_ error: ForgeError) -> Bool {
        switch error {
        case .noToken, .tokenRejected, .ssoRequired, .rateLimited, .unreachable: true
        case .repositoryNotFound, .unexpected, .cancelled: false
        }
    }

    /// Forgets a removed repository.
    public func forget(_ id: UUID) {
        statuses[id] = nil
    }

    // MARK: - Accounts

    private func token(for account: ForgeAccount) async -> ForgeToken? {
        if let cached = tokens[account.id] {
            return cached
        }
        if let reading = tokenReads[account.id] {
            return await reading.value
        }
        let provider = tokenProvider
        let reading = Task { await provider.token(for: account) }
        tokenReads[account.id] = reading
        let token = await reading.value
        // Settings may have changed the account while it was read; then the next lookup reads again.
        if tokenReads[account.id] == reading {
            tokens[account.id] = .some(token)
            tokenReads[account.id] = nil
        }
        return token
    }

    /// Where the account's token would come from, without reading the Keychain item (which may ask).
    public func tokenSource(for account: ForgeAccount) async -> TokenSource? {
        if await tokenProvider.cli.token(for: account) != nil {
            return .cli(account.kind.cliName)
        }
        let store = tokenProvider.store
        let host = account.host
        return await Task.detached { store.hasToken(forHost: host) }.value ? .personalAccessToken : nil
    }

    /// Whether the platform's command-line tool is installed (signed in or not).
    public func hasCLI(for kind: ForgeKind) -> Bool {
        tokenProvider.cli.executable(for: kind) != nil
    }

    public func savePersonalToken(_ token: String, for account: ForgeAccount) throws {
        try tokenProvider.store.save(token.trimmingCharacters(in: .whitespacesAndNewlines), forHost: account.host)
        accountChanged(account)
    }

    public func removePersonalToken(for account: ForgeAccount) {
        tokenProvider.store.remove(forHost: account.host)
        accountChanged(account)
    }

    /// Settings → Accounts → Test Connection: who the token signs in as.
    public func testConnection(_ account: ForgeAccount) async -> Result<String, ForgeError> {
        // `gh` may have signed in since; a pasted token stays until Settings replaces it, so it isn't
        // read from the Keychain (which may ask) again.
        if tokens[account.id]??.source != .personalAccessToken {
            tokens[account.id] = nil
        }
        guard let token = await token(for: account) else { return .failure(.noToken) }
        do {
            let login = try await client.verify(account, token: token.value)
            hostErrors[account.id] = nil
            pausedUntil[account.id] = nil
            return .success(login)
        } catch {
            return .failure(error)
        }
    }

    /// Settings → Accounts → SSH: adds `key` to the account with its token.
    public func addSSHKey(_ key: SSHKey, title: String, for account: ForgeAccount) async -> Result<SSHKeyUpload, SSHUploadError> {
        guard let token = await token(for: account) else { return .failure(.forge(.noToken)) }
        do {
            return try await .success(client.addSSHKey(key.publicKey, title: title, to: account, token: token.value))
        } catch {
            if case .forge(.tokenRejected) = error {
                tokens[account.id] = nil
            }
            return .failure(error)
        }
    }

    /// A token was added or removed: read it again and ask again.
    private func accountChanged(_ account: ForgeAccount) {
        tokens[account.id] = nil
        tokenReads[account.id] = nil
        hostErrors[account.id] = nil
        pausedUntil[account.id] = nil
        for (id, status) in statuses where account.serves(status.target.repository) {
            statuses[id]?.checkedAt = nil
            if status.error != nil {
                statuses[id] = nil
            }
        }
    }
}
