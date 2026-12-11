import AppKit
import HootCore
import HootDesign
import SwiftUI

/// Settings → Accounts (Phase 20), laid out like Repositories: the forge accounts (github.com,
/// gitlab.com, GitHub Enterprise, a self-hosted GitLab), each with its switch in its row and its
/// token, Test Connection, SSH and Remove Account… opening in place, then Add Account…. The list scrolls
/// inside a fixed height. Nothing is asked of a host until an account is added for it.
struct AccountsPane: View {
    @Bindable var settings: AppSettings
    let pullRequests: PullRequestStore?
    let repositories: RepositoryStore?

    @State private var expanded: UUID?
    @State private var isAdding = false
    @State private var addingHost = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let listHeight: CGFloat = 300

    /// `expanded`: an account open from the start (snapshots).
    init(settings: AppSettings, pullRequests: PullRequestStore?, repositories: RepositoryStore? = nil, expanded: UUID? = nil) {
        self.settings = settings
        self.pullRequests = pullRequests
        self.repositories = repositories
        _expanded = State(initialValue: expanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: HootSpace.s10) {
            if let pullRequests {
                Group {
                    if settings.forgeAccounts.isEmpty {
                        Text(
                            "No accounts yet. Add one to show pull request and merge request status for repositories on its host."
                        )
                        .multilineTextAlignment(.center)
                        .foregroundStyle(HootColor.textSecondary)
                        .padding(HootSpace.s16)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.background, in: RoundedRectangle(cornerRadius: HootRadius.sm))
                        .overlay(RoundedRectangle(cornerRadius: HootRadius.sm).strokeBorder(.separator))
                        .accessibilityIdentifier("accounts-empty")
                    } else {
                        SettingsRowList(identifier: "settings-accounts", label: "Accounts") {
                            ForEach(settings.forgeAccounts) { account in
                                row(account, pullRequests)
                            }
                        }
                    }
                }
                .frame(height: Self.listHeight)

                HStack {
                    Button("Add Account…") {
                        addingHost = ""
                        isAdding = true
                    }
                    .accessibilityIdentifier("add-account")
                    Spacer()
                }

                Text("""
                Click an account for its token, Test Connection and SSH. Tokens are kept in your Keychain; until Hoot is \
                signed with a Developer ID, macOS asks again after each update before Hoot can read them. Signing in \
                with gh or glab avoids that.
                """)
                .font(.callout)
                .foregroundStyle(HootColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Pull request status needs Git. Choose a git in Git & Refresh first.")
                    .foregroundStyle(HootColor.textSecondary)
            }
        }
        .padding(20)
        .frame(width: 520)
        .sheet(isPresented: $isAdding) {
            AddAccountSheet(settings: settings, host: addingHost) { added in
                expanded = added.id
            }
        }
        // Each account's SSH, at once, so its closed row can say whether SSH works.
        .task(id: settings.forgeAccounts.map(\.id)) {
            guard let pullRequests else { return }
            await withTaskGroup(of: Void.self) { group in
                for account in settings.forgeAccounts where pullRequests.sshStatuses[account.id] == nil {
                    group.addTask { await pullRequests.checkSSH(account) }
                }
            }
        }
        // The popover's Set Up SSH… and Use SSH…: the host's account, or Add Account… for it.
        .onChange(of: pullRequests?.accountRequest, initial: true) { _, hostname in
            guard let hostname else { return }
            pullRequests?.accountRequest = nil
            if let account = settings.forgeAccounts.first(where: { $0.hostname == hostname }) {
                expanded = account.id
            } else {
                addingHost = hostname
                isAdding = true
            }
        }
    }

    private func row(_ account: ForgeAccount, _ pullRequests: PullRequestStore) -> some View {
        ExpandableRow(
            isExpanded: $expanded.isExpanded(account.id, reduceMotion: reduceMotion),
            identifier: "account-row-\(account.host)"
        ) {
            AccountLine(account: account, problem: pullRequests.hostErrors[account.id], ssh: pullRequests.sshStatuses[account.id])
        } accessory: {
            Toggle("Show \(account.kind.requestNoun) status for \(account.title)", isOn: Binding(
                get: { account.isEnabled },
                set: { isOn in settings.updateForgeAccount(account.id) { $0.isEnabled = isOn } }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .accessibilityIdentifier("pull-requests-toggle-\(account.host)")
        } detail: {
            AccountDetail(account: account, settings: settings, pullRequests: pullRequests, repositories: repositories) {
                expanded = nil
            }
            .id(account.id)
        }
    }
}

private struct AccountLine: View {
    let account: ForgeAccount
    let problem: ForgeError?
    let ssh: SSHStatus?

    var body: some View {
        HStack(spacing: HootSpace.s8) {
            Image(systemName: "person.crop.circle")
                .foregroundStyle(HootColor.textSecondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(account.kind.name)
                    .fontWeight(.medium)
                Text(account.host)
                    .font(.caption)
                    .foregroundStyle(HootColor.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            status
        }
        .padding(.vertical, 2)
    }

    /// In words, never colour alone: pull request status, then SSH ("zachary.goh · SSH works").
    private var status: some View {
        let requests: String? = if !account.isEnabled {
            "Off"
        } else if problem != nil {
            "Needs attention"
        } else {
            account.login
        }
        let sshSummary = SSHSteps.summary(ssh)
        let needsAttention = (account.isEnabled && problem != nil) || (ssh != nil && ssh?.isAuthenticated != true)
        let words = [requests, sshSummary].compactMap(\.self).joined(separator: " · ")
        return HStack(spacing: HootSpace.s4) {
            if needsAttention {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(HootColor.warning)
            }
            Text(words)
                .foregroundStyle(HootColor.textSecondary)
                .lineLimit(1)
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
    }
}

/// An account's options, in its row: where its token comes from, Test Connection and Remove Account….
private struct AccountDetail: View {
    let account: ForgeAccount
    @Bindable var settings: AppSettings
    let pullRequests: PullRequestStore
    let repositories: RepositoryStore?
    let onRemove: () -> Void

    @State private var source: TokenSource?
    @State private var hasCheckedSource = false
    @State private var pasted = ""
    @State private var test: TestState = .idle
    @State private var saveError: String?
    @State private var isConfirmingRemoval = false

    enum TestState: Equatable {
        case idle, testing
        case connected(String)
        case failed(ForgeError)
    }

    private var kind: ForgeKind {
        account.kind
    }

    /// Stable across launches for UI tests: one account per host.
    private var key: String {
        account.host
    }

    var body: some View {
        VStack(alignment: .leading, spacing: HootSpace.s12) {
            VStack(alignment: .leading, spacing: HootSpace.s6) {
                SettingsSectionHeading(kind == .github ? "Pull request status" : "Merge request status")
                HStack(spacing: HootSpace.s6) {
                    Text("Token:")
                    Text(hasCheckedSource ? PullRequestPresentation.sourceDescription(source, kind: kind) : "Checking…")
                        .foregroundStyle(HootColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("token-source-\(key)")
                    Spacer(minLength: 0)
                    Button("Test Connection") { runTest() }
                        .controlSize(.small)
                        .disabled(test == .testing || !hasCheckedSource || source == nil)
                        .accessibilityIdentifier("test-connection-\(key)")
                }
                if test != .idle {
                    HStack(spacing: HootSpace.s6) { testResult }
                }
                tokenField
                if case let .failed(error) = test {
                    problem(error)
                } else if let error = pullRequests.hostErrors[account.id], account.isEnabled {
                    problem(error)
                }
                Text(footer)
                    .font(.callout)
                    .foregroundStyle(HootColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()
            AccountSSHSection(account: account, pullRequests: pullRequests, hasToken: source != nil, repositories: repositories)

            Divider()
            HStack {
                Link("Create a token on \(account.siteName)", destination: account.newTokenURL)
                    .accessibilityIdentifier("create-token-\(key)")
                Spacer(minLength: 0)
                Button("Remove Account…") { isConfirmingRemoval = true }
                    .accessibilityIdentifier("remove-account-\(key)")
            }
        }
        .task { await loadSource() }
        .confirmationDialog("Remove the \(account.title) account?", isPresented: $isConfirmingRemoval) {
            Button("Remove Account", role: .destructive, action: remove)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(removalMessage)
        }
    }

    @ViewBuilder private var tokenField: some View {
        if source == .personalAccessToken {
            HStack(spacing: HootSpace.s6) {
                Text("A personal access token is saved.")
                    .foregroundStyle(HootColor.textSecondary)
                Spacer(minLength: 0)
                Button("Remove Token") {
                    pullRequests.removePersonalToken(for: account)
                    test = .idle
                    Task { await loadSource() }
                }
                .controlSize(.small)
                .accessibilityIdentifier("remove-token-\(key)")
            }
        } else {
            HStack(spacing: HootSpace.s6) {
                SecureField("Personal access token", text: $pasted, prompt: Text("Paste a personal access token"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(saveToken)
                    .accessibilityIdentifier("token-field-\(key)")
                Button("Save", action: saveToken)
                    .disabled(pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let saveError {
                Label(saveError, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(HootColor.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var testResult: some View {
        switch test {
        case .idle, .failed:
            EmptyView()
        case .testing:
            ProgressView().controlSize(.small)
            Text("Connecting…").foregroundStyle(HootColor.textSecondary)
        case let .connected(login):
            Label("Connected as \(login)", systemImage: "checkmark.circle.fill")
                .foregroundStyle(HootColor.success)
                .accessibilityIdentifier("connection-result-\(key)")
        }
    }

    /// The failure: what, why and what next.
    private func problem(_ error: ForgeError) -> some View {
        let copy = PullRequestPresentation.errorCopy(error, kind: kind, host: account.host)
        return Label {
            VStack(alignment: .leading, spacing: HootSpace.s2) {
                Text(copy.title).fontWeight(.medium)
                Text(LocalizedStringKey(copy.message)).foregroundStyle(HootColor.textSecondary)
            }
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(HootColor.warning)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("account-problem-\(key)")
    }

    private var footer: String {
        let scopes = switch kind {
        case .github: "(fine-grained with read-only Pull requests and Commit statuses, or classic with repo)"
        case .gitlab: "with the read_api scope"
        }
        return "Hoot only reads each branch’s \(kind.requestNoun), checks and reviews. It uses \(kind.cliName)’s sign-in "
            + "for \(account.hostname) when there is one, otherwise a token \(scopes)."
    }

    private var removalMessage: String {
        let status = "Its repositories stop showing \(kind.requestNoun) status."
        return source == .personalAccessToken
            ? status + " Its token is deleted from your Keychain."
            : status + " \(kind.cliName)’s own sign-in isn’t changed."
    }

    private func remove() {
        if source == .personalAccessToken {
            pullRequests.removePersonalToken(for: account)
        }
        settings.removeForgeAccount(account.id)
        onRemove()
    }

    private func loadSource() async {
        source = await pullRequests.tokenSource(for: account)
        hasCheckedSource = true
    }

    private func saveToken() {
        let token = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        do {
            try pullRequests.savePersonalToken(token, for: account)
            pasted = ""
            saveError = nil
            Task {
                await loadSource()
                runTest()
            }
        } catch {
            saveError = "The token couldn’t be saved in your Keychain. Check that the login keychain is unlocked, then try again."
        }
    }

    private func runTest() {
        test = .testing
        Task {
            switch await pullRequests.testConnection(account) {
            case let .success(login):
                test = .connected(login)
                settings.updateForgeAccount(account.id) { $0.login = login }
            case let .failure(error):
                test = .failed(error)
            }
        }
    }
}
