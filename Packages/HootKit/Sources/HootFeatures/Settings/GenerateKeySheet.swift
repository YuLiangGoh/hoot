import HootCore
import HootDesign
import SwiftUI

/// Generate Key…: an ed25519 key for one host, with what it will add to `~/.ssh/config` and the
/// site shown before anything is made.
struct GenerateKeySheet: View {
    struct Choice {
        var passphrase: String
        var addToConfig: Bool
        var upload: Bool
    }

    let account: ForgeAccount
    let ssh: SSHSetup
    let hasToken: Bool
    let onGenerate: (Choice) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var passphrase = ""
    @State private var confirmation = ""
    @State private var addToConfig = true
    @State private var upload = true
    @State private var showsMismatch = false

    /// The block for the key about to be made, or `nil` when the config names it already.
    private var addition: String? {
        ssh.configAddition(for: SSHKey(hostname: account.hostname, privateKeyURL: ssh.keyURL(for: account), publicKey: ""))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: HootSpace.s12) {
            Text("Generate SSH Key")
                .font(.headline)
            Text("Hoot makes an ed25519 key at \(ssh.display(ssh.keyURL(for: account))) for \(account.hostname).")
                .fixedSize(horizontal: false, vertical: true)

            Form {
                SecureField("Passphrase", text: $passphrase, prompt: Text("Optional"))
                    .accessibilityIdentifier("ssh-passphrase")
                SecureField("Confirm", text: $confirmation)
                    .onSubmit(generate)
                    .accessibilityIdentifier("ssh-passphrase-confirm")
            }
            .onChange(of: passphrase) { showsMismatch = false }
            .onChange(of: confirmation) { showsMismatch = false }

            Text("A passphrase protects the key file. It’s saved in your Keychain, so Git doesn’t ask for it.")
                .font(.callout)
                .foregroundStyle(HootColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if let addition {
                Toggle("Add it to \(ssh.display(ssh.configURL))", isOn: $addToConfig)
                    .accessibilityIdentifier("ssh-add-config")
                if addToConfig {
                    SSHConfigPreview(path: ssh.display(ssh.configURL), addition: addition)
                }
            }

            Toggle("Add the public key to your \(account.siteName) account", isOn: $upload)
                .accessibilityIdentifier("ssh-upload-toggle")
            if upload, !hasToken {
                Text("Without a token, the key is copied and \(account.siteName)’s SSH keys page opens for you to paste it.")
                    .font(.callout)
                    .foregroundStyle(HootColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if showsMismatch {
                Label(
                    "The passphrases don’t match. Type the same one twice, or leave both empty.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .foregroundStyle(HootColor.warning)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("ssh-passphrase-problem")
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Generate Key", action: generate)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("ssh-generate-confirm")
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private func generate() {
        guard passphrase == confirmation else {
            showsMismatch = true
            return
        }
        onGenerate(Choice(passphrase: passphrase, addToConfig: addition != nil && addToConfig, upload: upload))
        dismiss()
    }
}

/// Add to SSH Config…, for a key made before without it.
struct SSHConfigSheet: View {
    let path: String
    let addition: String
    let onAdd: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: HootSpace.s12) {
            Text("Add to SSH Config")
                .font(.headline)
            SSHConfigPreview(path: path, addition: addition)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add to SSH Config") {
                    onAdd()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("ssh-config-confirm")
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}

/// Exactly what's appended, and that a backup comes first.
private struct SSHConfigPreview: View {
    let path: String
    let addition: String

    var body: some View {
        VStack(alignment: .leading, spacing: HootSpace.s6) {
            Text("\(path) is backed up beside it, then this is added at its end:")
                .font(.callout)
                .foregroundStyle(HootColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(addition.trimmingCharacters(in: .newlines))
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .padding(HootSpace.s8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.background, in: RoundedRectangle(cornerRadius: HootRadius.sm))
                .overlay(RoundedRectangle(cornerRadius: HootRadius.sm).strokeBorder(.separator))
                .accessibilityIdentifier("ssh-config-preview")
        }
    }
}
