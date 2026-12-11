import HootCore
import HootDesign
import SwiftUI

/// Trust Host Key…: the host's SSH keys and their fingerprints, checked against the ones github.com
/// and gitlab.com publish, before they go in `~/.ssh/known_hosts`. Keys that don't match a site's
/// published ones can't be trusted from here.
struct TrustHostKeySheet: View {
    let account: ForgeAccount
    let ssh: SSHSetup
    let onTrusted: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var keys: [SSHHostKey]?
    @State private var problem: String?

    private var verdict: SSHHostKeyVerdict? {
        keys.map { SSHSetup.verdict($0, hostname: account.hostname) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: HootSpace.s12) {
            Text("Trust Host Key")
                .font(.headline)

            if let keys {
                if keys.isEmpty {
                    message(
                        "\(account.hostname) didn’t answer on port 22. Check your connection or VPN, then try again.",
                        isProblem: true
                    )
                } else {
                    Text("\(account.hostname) offers these keys:")
                    fingerprints(keys)
                    verdictText
                }
            } else {
                HStack(spacing: HootSpace.s6) {
                    ProgressView().controlSize(.small)
                    Text("Asking \(account.hostname) for its keys…")
                        .foregroundStyle(HootColor.textSecondary)
                }
            }

            if let problem {
                message(problem, isProblem: true)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Trust Host Key", action: trust)
                    .keyboardShortcut(.defaultAction)
                    .disabled(keys?.isEmpty != false || verdict == .differsFromPublished)
                    .accessibilityIdentifier("ssh-trust-confirm")
            }
        }
        .padding(20)
        .frame(width: 500)
        .task { keys = await ssh.scanHostKeys(account) }
    }

    private func fingerprints(_ keys: [SSHHostKey]) -> some View {
        VStack(alignment: .leading, spacing: HootSpace.s4) {
            ForEach(keys, id: \.self) { key in
                HStack(alignment: .firstTextBaseline, spacing: HootSpace.s8) {
                    Text(key.displayType)
                        .frame(width: 60, alignment: .leading)
                        .foregroundStyle(HootColor.textSecondary)
                    Text(key.fingerprint ?? "—")
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(HootSpace.s8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: HootRadius.sm))
        .overlay(RoundedRectangle(cornerRadius: HootRadius.sm).strokeBorder(.separator))
        .accessibilityIdentifier("ssh-fingerprints")
    }

    @ViewBuilder private var verdictText: some View {
        switch verdict {
        case .matchesPublished?:
            Label("These match the fingerprints \(account.siteName) publishes.", systemImage: "checkmark.seal.fill")
                .foregroundStyle(HootColor.success)
                .accessibilityIdentifier("ssh-verdict")
        case .differsFromPublished?:
            message(
                "These don’t match the fingerprints \(account.siteName) publishes, so something between this Mac and "
                    + "\(account.hostname) may be intercepting the connection. Don’t trust them; try another network.",
                isProblem: true
            )
            .accessibilityIdentifier("ssh-verdict")
        case .unpublished?, nil:
            message(
                "Hoot can’t check a self-hosted server’s keys. Compare these fingerprints with the ones its admin gives you "
                    + "before trusting them.",
                isProblem: false
            )
            .accessibilityIdentifier("ssh-verdict")
        }
    }

    private func message(_ text: String, isProblem: Bool) -> some View {
        Label(text, systemImage: isProblem ? "exclamationmark.triangle.fill" : "info.circle")
            .foregroundStyle(isProblem ? HootColor.warning : HootColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func trust() {
        guard let keys else { return }
        do {
            try ssh.trust(keys)
            onTrusted()
            dismiss()
        } catch {
            problem = AccountSSHSection.note(error, ssh: ssh).text
        }
    }
}
