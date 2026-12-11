import HootCore
import HootDesign
import HootGit
import SwiftUI

/// Step 3's list: the repositories on an account's host that still push and pull over HTTPS, a line
/// each with Use SSH…, then Use SSH for All…. The full old and new URLs are in each line's tooltip
/// and the confirmation. The new URL is checked with `git ls-remote` before it's kept; if that fails
/// the old one is put back. A switched repository leaves the list (the step then counts it).
struct SSHRepositoriesSection: View {
    let account: ForgeAccount
    let repositories: RepositoryStore
    let items: [RepoItem]

    @State private var confirming: [RepoItem] = []
    @State private var switching: Set<UUID> = []
    @State private var problems: [UUID: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: HootSpace.s4) {
            ForEach(items) { item in
                row(item)
            }
            if items.count > 1 {
                HStack {
                    Spacer(minLength: 0)
                    Button("Use SSH for All…") { confirming = items }
                        .disabled(!switching.isEmpty)
                        .accessibilityIdentifier("ssh-switch-all-\(account.host)")
                }
            }
        }
        .padding(.top, HootSpace.s2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ssh-repositories-\(account.host)")
        .confirmationDialog(
            confirmationTitle,
            isPresented: Binding(get: { !confirming.isEmpty }, set: {
                if !$0 {
                    confirming = []
                }
            })
        ) {
            Button(confirming.count == 1 ? "Use SSH" : "Use SSH for \(confirming.count) Repositories") {
                let items = confirming
                Task { await switchToSSH(items) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(confirmationMessage)
        }
    }

    private func row(_ item: RepoItem) -> some View {
        let remote = repositories.trackedRemotes[item.id]
        let name = item.repository.displayName
        return VStack(alignment: .leading, spacing: HootSpace.s2) {
            HStack(spacing: HootSpace.s8) {
                Image(systemName: "folder")
                    .foregroundStyle(HootColor.textSecondary)
                    .accessibilityHidden(true)
                Text(name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("HTTPS → SSH")
                    .font(.caption)
                    .foregroundStyle(HootColor.textSecondary)
                Spacer(minLength: 0)
                if switching.contains(item.id) {
                    ProgressView().controlSize(.small)
                    Text("Checking…")
                        .font(.callout)
                        .foregroundStyle(HootColor.textSecondary)
                } else {
                    Button("Use SSH…") { confirming = [item] }
                        .controlSize(.small)
                        .disabled(!switching.isEmpty)
                        .accessibilityIdentifier("ssh-switch-\(name)")
                }
            }
            .help(remote.flatMap { remote in remote.sshURL.map { "\(remote.name): \(remote.url) → \($0)" } } ?? "")
            if let problem = problems[item.id] {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(HootColor.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ssh-switch-problem-\(name)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(name), uses HTTPS")
    }

    private var confirmationTitle: String {
        confirming.count == 1
            ? "Use SSH for \(confirming[0].repository.displayName)?"
            : "Use SSH for \(confirming.count) repositories?"
    }

    private var confirmationMessage: String {
        let what = if confirming.count == 1, let remote = repositories.trackedRemotes[confirming[0].id], let ssh = remote.sshURL {
            "\(remote.name) changes from \(remote.url) to \(ssh)."
        } else {
            "Each one’s remote changes from its HTTPS URL to the SSH one: "
                + confirming.map(\.repository.displayName).joined(separator: ", ") + "."
        }
        return what + " Hoot checks the new URL with git ls-remote first and puts the old one back if it doesn’t work."
    }

    private func switchToSSH(_ items: [RepoItem]) async {
        for item in items {
            switching.insert(item.id)
            problems[item.id] = nil
            do {
                try await repositories.switchRemoteToSSH(item.id)
            } catch {
                problems[item.id] = "Still on HTTPS. " + ErrorCopy.message(error, action: nil)
            }
            switching.remove(item.id)
        }
    }
}
