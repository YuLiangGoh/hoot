import HootCore
import HootDesign
import SwiftUI

/// What's selected in Settings → Repositories: a repository or a group.
enum RepositoryListSelection: Hashable {
    case repository(UUID)
    case group(UUID)
}

/// Settings → Repositories (spec 9.3): the list with its groups, Add…, Scan Folder…, New Group,
/// Group by Folder…, and the selected repository's or group's options below.
struct RepositoriesPane: View {
    let model: PopoverModel
    let settings: AppSettings
    @State private var selection: RepositoryListSelection?
    @State private var message: FooterMessage?
    @State private var isWorking = false
    @State private var suggestions: [FolderSuggestion]?

    init(model: PopoverModel, settings: AppSettings, selection: RepositoryListSelection? = nil) {
        self.model = model
        self.settings = settings
        _selection = State(initialValue: selection)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: HootSpace.s10) {
            Group {
                if model.items.isEmpty, model.groups.isEmpty {
                    Text("No repositories yet. Add one, or scan a folder such as ~/code.")
                        .foregroundStyle(HootColor.textSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.background, in: RoundedRectangle(cornerRadius: HootRadius.sm))
                        .overlay(RoundedRectangle(cornerRadius: HootRadius.sm).strokeBorder(.separator))
                } else {
                    RepositoryList(model: model, selection: $selection)
                }
            }
            .frame(height: 260)

            HStack(spacing: HootSpace.s8) {
                Button("Add Repository…") { run { await model.addRepositoryFromPicker() } }
                    .accessibilityIdentifier("settings-add")
                Button("Scan Folder…") { run { await model.scanFolderFromPicker() } }
                    .accessibilityIdentifier("settings-scan")
                Spacer()
                Button("New Group") {
                    if let group = model.store?.addGroup(named: "New Group") {
                        selection = .group(group.id)
                    }
                }
                .accessibilityIdentifier("settings-new-group")
                Button("Group by Folder…") { suggestions = model.store?.folderSuggestions ?? [] }
                    .disabled(model.items.count < 2)
                    .accessibilityIdentifier("settings-group-by-folder")
            }
            .disabled(isWorking)

            inspector

            if let message {
                Label(message.text, systemImage: message.isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(message.isSuccess ? HootColor.success : HootColor.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("settings-repositories-message")
            }
            Text("Removing a repository only takes it out of Hoot. The folder and its Git data aren’t touched.")
                .font(.callout)
                .foregroundStyle(HootColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(width: 520)
        .sheet(item: Binding(
            get: { suggestions.map(SuggestionList.init) },
            set: { suggestions = $0?.suggestions }
        )) { list in
            FolderSuggestionsSheet(suggestions: list.suggestions, model: model) { message = $0 }
        }
    }

    /// Room for the tallest options (a group's), whatever is selected, so the pane and the window
    /// keep their size and the rows don't move under the pointer.
    static let inspectorHeight: CGFloat = 196

    private var inspector: some View {
        inspectorContent
            .frame(maxWidth: .infinity, minHeight: Self.inspectorHeight, maxHeight: Self.inspectorHeight, alignment: .top)
    }

    @ViewBuilder private var inspectorContent: some View {
        switch selection {
        case let .repository(id):
            if let item = model.items.first(where: { $0.id == id }) {
                RepositoryOptions(model: model, item: item) { remove(id) }
            }
        case let .group(id):
            if let group = model.groups.first(where: { $0.id == id }) {
                GroupEditor(model: model, settings: settings, group: group) { selection = nil }
                    .id(group.id)
            }
        case nil:
            Text(model.groups.isEmpty
                ? "Select a repository to pin or remove it. New Group sorts repositories into sections of the popover."
                : "Select a repository to move, pin or remove it, or a group to change its settings.")
                .foregroundStyle(HootColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func remove(_ id: UUID) {
        run {
            let result = await model.confirmAndRemove(id)
            if result != nil {
                selection = nil
            }
            return result
        }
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

/// Makes the suggestions identifiable for `.sheet(item:)`.
private struct SuggestionList: Identifiable {
    let suggestions: [FolderSuggestion]
    var id: String {
        suggestions.map(\.id).joined(separator: "|")
    }
}

/// Repositories under their groups, ungrouped ones last. A repository's group is chosen below the
/// list (or with Move to Group in the popover). Rows aren't draggable: a drag gesture on a `List`
/// row takes the click that should select it.
private struct RepositoryList: View {
    let model: PopoverModel
    @Binding var selection: RepositoryListSelection?

    var body: some View {
        let groups = model.groups
        let known = Set(groups.map(\.id))
        let ungrouped = model.items.filter { $0.repository.groupID.map { !known.contains($0) } ?? true }
        List(selection: $selection) {
            ForEach(groups) { group in
                let members = model.items.filter { $0.repository.groupID == group.id }
                GroupLine(group: group, count: members.count)
                    .tag(RepositoryListSelection.group(group.id))
                ForEach(members) { item in
                    repositoryLine(item, indented: true)
                }
            }
            if !groups.isEmpty, !ungrouped.isEmpty {
                Text("Not in a group")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(HootColor.textSecondary)
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(ungrouped) { item in
                repositoryLine(item, indented: false)
            }
        }
        .listStyle(.bordered(alternatesRowBackgrounds: true))
        // The pane sits on glass, but the list keeps its solid well, as dense content should.
        .scrollContentBackground(.visible)
        .accessibilityLabel("Repositories")
        .accessibilityIdentifier("settings-repositories")
    }

    private func repositoryLine(_ item: RepoItem, indented: Bool) -> some View {
        RepositoryLine(item: item)
            .padding(.leading, indented ? HootSpace.s16 : 0)
            .tag(RepositoryListSelection.repository(item.id))
    }
}

private struct GroupLine: View {
    let group: RepoGroup
    let count: Int

    var body: some View {
        HStack(spacing: HootSpace.s8) {
            Image(systemName: "folder.fill")
                .foregroundStyle(HootColor.textSecondary)
                .frame(width: 18)
            Text(group.name)
                .fontWeight(.semibold)
            Text(count == 1 ? "1 repository" : "\(count) repositories")
                .font(.caption)
                .foregroundStyle(HootColor.textSecondary)
            Spacer()
            if !group.settings.isDefault {
                Text("Own settings")
                    .font(.caption)
                    .foregroundStyle(HootColor.textSecondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings-group-\(group.name)")
    }
}

struct RepositoryLine: View {
    let item: RepoItem

    var body: some View {
        let isMissing = item.snapshot.refreshError?.kind == .pathMissing
        HStack(spacing: HootSpace.s8) {
            Image(systemName: isMissing ? "questionmark.folder" : "folder")
                .foregroundStyle(HootColor.textSecondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.repository.displayName)
                    .fontWeight(.medium)
                Text(OverviewPresentation.abbreviatedPath(item.repository.path))
                    .font(.caption)
                    .foregroundStyle(HootColor.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if item.repository.isPinned {
                Image(systemName: "pin.fill")
                    .font(.caption)
                    .foregroundStyle(HootColor.textSecondary)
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

/// The selected repository: its group, Pin to Top and Remove from Hoot….
private struct RepositoryOptions: View {
    let model: PopoverModel
    let item: RepoItem
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: HootSpace.s8) {
            if !model.groups.isEmpty {
                Picker("Group", selection: Binding(
                    get: { item.repository.groupID },
                    set: { model.move(item.id, toGroup: $0) }
                )) {
                    Text("None").tag(UUID?.none)
                    Divider()
                    ForEach(model.groups) { group in
                        Text(group.name).tag(UUID?.some(group.id))
                    }
                }
                .fixedSize()
                .accessibilityIdentifier("settings-repo-group")
            }
            Spacer()
            PinButton(model: model, item: item)
                .labelStyle(.titleOnly)
                .accessibilityIdentifier("settings-pin")
            Button("Remove from Hoot…", action: onRemove)
                .accessibilityIdentifier("settings-remove")
        }
    }
}
