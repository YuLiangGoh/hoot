import HootCore
import HootDesign
import SwiftUI

/// A row in Settings → Repositories: a repository or a group.
enum RepositoryListSelection: Hashable {
    case repository(UUID)
    case group(UUID)
}

/// Settings → Repositories (spec 9.3): the repositories under their groups, each row opening its own
/// options in place (a repository's group, Pin, Remove from Hoot…; a group's name and settings),
/// then Add Repository…, Scan Folder…, New Group and Group by Folder….
struct RepositoriesPane: View {
    let model: PopoverModel
    let settings: AppSettings
    @State private var expanded: RepositoryListSelection?
    @State private var message: FooterMessage?
    @State private var isWorking = false
    @State private var suggestions: [FolderSuggestion]?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: PopoverModel, settings: AppSettings, expanded: RepositoryListSelection? = nil) {
        self.model = model
        self.settings = settings
        _expanded = State(initialValue: expanded)
    }

    /// Shorter than nine repositories, so a long list scrolls inside it rather than growing the window.
    static let listHeight: CGFloat = 300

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
                    list
                }
            }
            .frame(height: Self.listHeight)

            HStack(spacing: HootSpace.s8) {
                Button("Add Repository…") { run { await model.addRepositoryFromPicker() } }
                    .accessibilityIdentifier("settings-add")
                Button("Scan Folder…") { run { await model.scanFolderFromPicker() } }
                    .accessibilityIdentifier("settings-scan")
                Spacer()
                Button("New Group") {
                    if let group = model.store?.addGroup(named: "New Group") {
                        expanded = .group(group.id)
                    }
                }
                .accessibilityIdentifier("settings-new-group")
                Button("Group by Folder…") { suggestions = model.store?.folderSuggestions ?? [] }
                    .disabled(model.items.count < 2)
                    .accessibilityIdentifier("settings-group-by-folder")
            }
            .disabled(isWorking)

            if let message {
                Label(message.text, systemImage: message.isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(message.isSuccess ? HootColor.success : HootColor.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("settings-repositories-message")
            }
            Text("""
            Click a repository or group for its options. Removing a repository only takes it out of Hoot; the folder \
            and its Git data aren’t touched.
            """)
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

    /// Repositories under their groups, ungrouped ones last. A repository's group is chosen in its
    /// row (or with Move to Group in the popover).
    private var list: some View {
        let groups = model.groups
        let known = Set(groups.map(\.id))
        let ungrouped = model.items.filter { $0.repository.groupID.map { !known.contains($0) } ?? true }
        return SettingsRowList(identifier: "settings-repositories", label: "Repositories") {
            ForEach(groups) { group in
                let members = model.items.filter { $0.repository.groupID == group.id }
                groupRow(group, count: members.count)
                ForEach(members) { item in
                    repositoryRow(item, indented: true)
                }
            }
            if !groups.isEmpty, !ungrouped.isEmpty {
                Text("Not in a group")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(HootColor.textSecondary)
                    .padding(.horizontal, HootSpace.s10)
                    .padding(.top, HootSpace.s8)
                    .padding(.bottom, HootSpace.s2)
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(ungrouped) { item in
                repositoryRow(item, indented: false)
            }
        }
    }

    private func groupRow(_ group: RepoGroup, count: Int) -> some View {
        let id = RepositoryListSelection.group(group.id)
        return ExpandableRow(
            isExpanded: $expanded.isExpanded(id, reduceMotion: reduceMotion),
            identifier: "settings-group-\(group.name)"
        ) {
            GroupLine(group: group, count: count)
        } detail: {
            GroupEditor(model: model, settings: settings, group: group) { expanded = nil }
                .id(group.id)
        }
    }

    private func repositoryRow(_ item: RepoItem, indented: Bool) -> some View {
        let id = RepositoryListSelection.repository(item.id)
        return ExpandableRow(
            isExpanded: $expanded.isExpanded(id, reduceMotion: reduceMotion),
            identifier: "settings-repo-\(item.repository.displayName)"
        ) {
            RepositoryLine(item: item)
        } detail: {
            RepositoryOptions(model: model, item: item) { remove(item.id) }
        }
        .padding(.leading, indented ? HootSpace.s16 : 0)
    }

    private func remove(_ id: UUID) {
        run {
            let result = await model.confirmAndRemove(id)
            if result != nil {
                expanded = nil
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
    }
}

/// A repository's options, in its row: its group, Pin to Top and Remove from Hoot….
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
