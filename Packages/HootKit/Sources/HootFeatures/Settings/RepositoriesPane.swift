import HootCore
import HootDesign
import SwiftUI

/// Settings → Repositories (spec 9.3): the list, Add…, Scan Folder… and Remove from Hoot….
struct RepositoriesPane: View {
    let model: PopoverModel
    @State private var selection: UUID?
    @State private var message: FooterMessage?
    @State private var isWorking = false

    var body: some View {
        VStack(alignment: .leading, spacing: HootSpace.s10) {
            Group {
                if model.items.isEmpty {
                    Text("No repositories yet. Add one, or scan a folder such as ~/code.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.background, in: RoundedRectangle(cornerRadius: HootRadius.sm))
                        .overlay(RoundedRectangle(cornerRadius: HootRadius.sm).strokeBorder(.separator))
                } else {
                    List(selection: $selection) {
                        ForEach(model.items) { item in
                            RepositoryLine(item: item)
                                .tag(item.id)
                        }
                    }
                    .listStyle(.bordered(alternatesRowBackgrounds: true))
                    // The pane sits on glass, but the list keeps its solid well, as dense content should.
                    .scrollContentBackground(.visible)
                    .accessibilityIdentifier("settings-repositories")
                }
            }
            .frame(height: 260)

            HStack(spacing: HootSpace.s8) {
                Button("Add Repository…") { run { await model.addRepositoryFromPicker() } }
                    .accessibilityIdentifier("settings-add")
                Button("Scan Folder…") { run { await model.scanFolderFromPicker() } }
                    .accessibilityIdentifier("settings-scan")
                Spacer()
                if let item = selection.flatMap({ id in model.items.first { $0.id == id } }) {
                    PinButton(model: model, item: item)
                        .labelStyle(.titleOnly)
                        .accessibilityIdentifier("settings-pin")
                }
                Button("Remove from Hoot…") {
                    guard let id = selection else { return }
                    run {
                        let result = await model.confirmAndRemove(id)
                        if result != nil {
                            selection = nil
                        }
                        return result
                    }
                }
                .disabled(selection == nil)
                .accessibilityIdentifier("settings-remove")
            }
            .disabled(isWorking)

            if let message {
                Label(message.text, systemImage: message.isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(message.isSuccess ? HootColor.success : HootColor.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("settings-repositories-message")
            }
            Text("Removing a repository only takes it out of Hoot. The folder and its Git data aren’t touched.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(width: 520)
    }

    private func run(_ body: @escaping @MainActor () async -> FooterMessage?) {
        isWorking = true
        Task {
            if let result = await body() {
                message = result
            }
            isWorking = false
        }
    }
}

private struct RepositoryLine: View {
    let item: RepoItem

    var body: some View {
        let isMissing = item.snapshot.refreshError?.kind == .pathMissing
        HStack(spacing: HootSpace.s8) {
            Image(systemName: isMissing ? "questionmark.folder" : "folder")
                .foregroundStyle(.secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.repository.displayName)
                    .fontWeight(.medium)
                Text(OverviewPresentation.abbreviatedPath(item.repository.path))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if item.repository.isPinned {
                Image(systemName: "pin.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Pinned")
            }
            Spacer()
            if isMissing {
                Text("Folder not found")
                    .font(.caption)
                    .foregroundStyle(HootColor.warning)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings-repo-\(item.repository.displayName)")
    }
}
