import HootCore
import HootDesign
import SwiftUI

/// Add Account…: GitHub or GitLab, on its own site (the host left empty) or on another host.
struct AddAccountSheet: View {
    @Bindable var settings: AppSettings
    let onAdd: (ForgeAccount) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var kind: ForgeKind = .github
    @State private var host = ""
    @State private var problem: ForgeAccount.HostProblem?

    /// `host`: filled in for a host the popover asked about (Set Up SSH…), the platform guessed from its name.
    init(settings: AppSettings, host: String = "", onAdd: @escaping (ForgeAccount) -> Void) {
        self.settings = settings
        self.onAdd = onAdd
        _host = State(initialValue: host)
        _kind = State(
            initialValue: host.contains("github") || host.hasSuffix(".ghe.com") ? .github : host
                .isEmpty ? .github : .gitlab
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: HootSpace.s12) {
            Text("Add Account")
                .font(.headline)

            Form {
                Picker("Platform", selection: $kind) {
                    ForEach(ForgeKind.allCases) { kind in
                        Text(kind.name).tag(kind)
                    }
                }
                .accessibilityIdentifier("add-account-platform")

                TextField("Host", text: $host, prompt: Text(kind.defaultHost))
                    .onSubmit(add)
                    .onChange(of: host) { problem = nil }
                    .accessibilityIdentifier("add-account-host")
            }

            Text("""
            Leave the host empty for \(kind.defaultHost). For \(kind == .github ? "GitHub Enterprise" : "a self-hosted GitLab"), \
            enter its host, like \(kind == .github ? "github.example.com" : "gitlab.example.com").
            """)
            .font(.callout)
            .foregroundStyle(HootColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)

            if let problem {
                Label(problem.message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(HootColor.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("add-account-problem")
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add Account", action: add)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("add-account-confirm")
            }
        }
        .padding(20)
        .frame(width: 400)
    }

    private func add() {
        let typed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        switch settings.addForgeAccount(kind, host: typed.isEmpty ? kind.defaultHost : typed) {
        case let .success(account):
            onAdd(account)
            dismiss()
        case let .failure(failure):
            problem = failure
        }
    }
}
