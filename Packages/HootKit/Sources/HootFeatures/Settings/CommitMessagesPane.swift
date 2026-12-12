import AppKit
import HootCore
import HootDesign
import SwiftUI

/// Settings → Commit Messages (Phase 23): who writes suggestions, the Claude key, and what's sent.
struct CommitMessagesPane: View {
    @Bindable var settings: AppSettings
    let service: CommitMessageService?
    var onDeviceUnavailability: OnDeviceUnavailability? = OnDeviceCommitMessageProvider.unavailability()

    @State private var keyText = ""
    @State private var keyStatus: KeyStatus?
    @State private var isTesting = false

    enum KeyStatus: Equatable {
        case saved, connected, problem(String)
    }

    static let keysURL = URL(string: "https://console.anthropic.com/settings/keys")!

    var body: some View {
        // What suggestions use now: the service's choice (demo runs keep their own), else the setting's.
        let provider = service?.kind ?? settings.effectiveCommitMessageProvider(onDeviceUnavailability: onDeviceUnavailability)
        Form {
            Section {
                Picker("Suggest messages with", selection: Binding(
                    get: { provider },
                    set: { settings.commitMessageProvider = $0 }
                )) {
                    ForEach(CommitMessageProviderKind.allCases, id: \.self) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .pickerStyle(.radioGroup)
                .accessibilityIdentifier("commit-message-provider")
                if provider == .onDevice {
                    onDeviceStatus
                }
            } header: {
                Text("Suggestions")
            } footer: {
                Text(
                    "Suggest Message (⌥⌘M) in the commit field writes a message for the selected files. "
                        + "It runs only when pressed and never commits by itself."
                )
                .foregroundStyle(HootColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            if provider == .claude {
                claudeSection
            }

            Section {
                Text(Self.whatsSent(provider))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("whats-sent")
            } header: {
                Text("What’s sent")
            }
        }
        .formStyle(.grouped)
    }

    private var onDeviceStatus: some View {
        let (text, isProblem) = Self.onDeviceStatus(onDeviceUnavailability)
        return Label(text, systemImage: isProblem ? "exclamationmark.triangle.fill" : "checkmark.circle")
            .foregroundStyle(isProblem ? HootColor.warning : HootColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("on-device-status")
    }

    private var claudeSection: some View {
        Section {
            LabeledContent("API key") {
                HStack(spacing: HootSpace.s6) {
                    SecureField(
                        "API key",
                        text: $keyText,
                        prompt: Text(service?.hasKey == true ? "Saved in your Keychain" : "sk-ant-…")
                    )
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.leading)
                    .frame(minWidth: 180)
                    .onSubmit(saveKey)
                    .accessibilityIdentifier("claude-key-field")
                    Button("Save", action: saveKey)
                        .disabled(keyText.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            HStack(spacing: HootSpace.s8) {
                Button("Test Key", action: testKey)
                    .disabled(isTesting || (service?.hasKey != true && keyText.isEmpty))
                    .accessibilityIdentifier("test-claude-key")
                if service?.hasKey == true {
                    Button("Remove Key") {
                        service?.removeKey()
                        keyText = ""
                        keyStatus = nil
                    }
                }
                if isTesting {
                    ProgressView().controlSize(.small)
                }
                Spacer()
                Link("Get a Key", destination: Self.keysURL)
            }
            if let keyStatus {
                let (text, isProblem) = Self.keyStatusText(keyStatus)
                Label(text, systemImage: isProblem ? "exclamationmark.triangle.fill" : "checkmark.circle")
                    .foregroundStyle(isProblem ? HootColor.warning : HootColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("claude-key-status")
            }
        } header: {
            Text("Claude")
        } footer: {
            Text("""
            Uses \(ClaudeCommitMessageProvider.model) with your own key, billed to your Anthropic account. \
            The key is kept in your Keychain. Until Hoot is signed with a Developer ID, macOS may ask once \
            after each update whether Hoot may read it.
            """)
            .foregroundStyle(HootColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func saveKey() {
        let key = keyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, let service else { return }
        do {
            try service.saveKey(key)
            keyText = ""
            keyStatus = .saved
        } catch {
            keyStatus = .problem("The key couldn’t be saved in your Keychain. \(error.localizedDescription)")
        }
    }

    private func testKey() {
        guard let service else { return }
        let typed = keyText
        isTesting = true
        Task {
            defer { isTesting = false }
            do throws(CommitMessageError) {
                try await service.testKey(typed)
                keyStatus = .connected
            } catch {
                keyStatus = .problem(PopoverModel.failureCopy(error).map { "\($0.title). \($0.message)" } ?? "")
            }
        }
    }

    static func keyStatusText(_ status: KeyStatus) -> (String, Bool) {
        switch status {
        case .saved: ("Saved in your Keychain.", false)
        case .connected: ("Claude accepted the key.", false)
        case let .problem(text): (text, true)
        }
    }

    static func onDeviceStatus(_ unavailability: OnDeviceUnavailability?) -> (String, Bool) {
        switch unavailability {
        case nil: ("Apple Intelligence is ready on this Mac.", false)
        case .appleIntelligenceOff: (
                "Apple Intelligence is off. Turn it on in System Settings → Apple Intelligence & Siri.",
                true
            )
        case .modelNotReady: ("The on-device model isn’t ready yet. macOS may still be downloading it.", true)
        case .notSupported: ("This needs macOS 26 on a Mac with Apple Intelligence. Choose Claude instead.", true)
        }
    }

    static func whatsSent(_ provider: CommitMessageProviderKind) -> String {
        switch provider {
        case .onDevice:
            "Suggestions are written by Apple’s model on this Mac. Nothing leaves it."
        case .claude:
            """
            When you press Suggest Message, Hoot sends Anthropic the diff of the files selected for the commit, \
            their paths and line counts, the branch name and the last 10 commit subjects. Nothing is sent before that. \
            Files that look like secrets (.env files, keys, certificates, encrypted files, or anything marked \
            hoot-private in .gitattributes) are never sent, not even their names. Binary and generated files, \
            such as lockfiles, go as line counts only.
            """
        case .off:
            "Suggest Message is hidden, and nothing is sent anywhere."
        }
    }
}
