import HootCore
import HootDesign
import SwiftUI

/// A group's options, in its row in Settings → Repositories: its name, its order, the settings it overrides
/// ("Use default (…)" follows the app-wide setting), and Delete Group….
struct GroupEditor: View {
    let model: PopoverModel
    let settings: AppSettings
    let group: RepoGroup
    let onDelete: () -> Void

    @State private var name = ""
    @State private var confirmsDelete = false
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: HootSpace.s8) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: HootSpace.s8, verticalSpacing: HootSpace.s8) {
                GridRow {
                    Text("Name").gridColumnAlignment(.trailing)
                    HStack {
                        TextField("Name", text: $name)
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .focused($nameFocused)
                            .onSubmit(commitName)
                            .accessibilityIdentifier("group-name")
                        Button("Move Up") { move(by: -1) }
                            .disabled(index == 0)
                        Button("Move Down") { move(by: 1) }
                            .disabled(index == model.groups.count - 1)
                    }
                }
                GridRow {
                    Text("Fetch automatically")
                    picker(
                        \.autoFetchInterval,
                        default: GitRefreshPane.title(settings.autoFetchInterval),
                        id: "group-auto-fetch"
                    ) {
                        ForEach(AutoFetchInterval.allCases, id: \.self) { interval in
                            Text(GitRefreshPane.title(interval)).tag(AutoFetchInterval?.some(interval))
                        }
                    }
                }
                GridRow {
                    Text("Refresh when files change")
                    picker(
                        \.refreshesOnFileChange,
                        default: settings.refreshesOnFileChange ? "On" : "Off",
                        id: "group-watching"
                    ) {
                        Text("On").tag(Bool?.some(true))
                        Text("Off").tag(Bool?.some(false))
                    }
                }
                GridRow {
                    Text("Notify about new commits")
                    picker(
                        \.notifiesAboutNewCommits,
                        default: settings.notifiesAboutNewCommits ? "On" : "Off",
                        id: "group-notifications"
                    ) {
                        Text("On").tag(Bool?.some(true))
                        Text("Off").tag(Bool?.some(false))
                    }
                }
                GridRow {
                    Text("Open in")
                    picker(\.editorID, default: model.launcher.editor?.name ?? "None found", id: "group-editor") {
                        ForEach(model.launcher.installedEditors) { editor in
                            Text(editor.name).tag(String?.some(editor.bundleIdentifier))
                        }
                    }
                }
            }
            HStack(alignment: .firstTextBaseline) {
                Text("""
                For a different commit name or email in these repositories, use Git’s `includeIf` in \
                ~/.gitconfig.
                """)
                .font(.callout)
                .foregroundStyle(HootColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Delete Group…") { confirmsDelete = true }
                    .accessibilityIdentifier("group-delete")
            }
        }
        .onAppear { name = group.name }
        .onChange(of: nameFocused) { _, focused in
            if !focused {
                commitName()
            }
        }
        .onDisappear(perform: commitName)
        .confirmationDialog("Delete the group “\(group.name)”?", isPresented: $confirmsDelete) {
            Button("Delete Group", role: .destructive) {
                model.store?.deleteGroup(group.id)
                onDelete()
            }
        } message: {
            Text("Its repositories stay in Hoot, outside any group.")
        }
    }

    private var index: Int? {
        model.groups.firstIndex { $0.id == group.id }
    }

    private func commitName() {
        model.store?.renameGroup(group.id, to: name)
        if let saved = model.groups.first(where: { $0.id == group.id })?.name, saved != name {
            name = saved // a blank name became "New Group"
        }
    }

    private func move(by offset: Int) {
        guard let index else { return }
        let destination = offset < 0 ? index - 1 : index + 2
        model.store?.moveGroups(fromOffsets: [index], toOffset: destination)
    }

    /// A picker for one override: "Use default (…)" (`nil`), then the choices.
    private func picker<Value: Hashable>(
        _ keyPath: WritableKeyPath<GroupSettings, Value?>,
        default defaultText: String,
        id: String,
        @ViewBuilder choices: () -> some View
    ) -> some View {
        Picker("", selection: Binding(
            get: { group.settings[keyPath: keyPath] },
            set: { value in
                var changed = group.settings
                changed[keyPath: keyPath] = value
                model.store?.setSettings(changed, forGroup: group.id)
            }
        )) {
            Text("Use default (\(defaultText))").tag(Value?.none)
            Divider()
            choices()
        }
        .labelsHidden()
        .fixedSize()
        .accessibilityIdentifier(id)
    }
}

/// Group by Folder…: the groups it would make, each with a checkbox. Applied once; later changes
/// to the folders don't move anything.
struct FolderSuggestionsSheet: View {
    let suggestions: [FolderSuggestion]
    let model: PopoverModel
    let onDone: (FooterMessage) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: HootSpace.s10) {
            Text("Group by Folder")
                .font(.headline)
            if suggestions.isEmpty {
                Text("No folder holds two or more repositories that aren’t in a group yet.")
                    .foregroundStyle(HootColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Make a group for each folder that holds several repositories. Repositories added later stay ungrouped.")
                    .foregroundStyle(HootColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(suggestions) { suggestion in
                    Toggle(isOn: Binding(
                        get: { chosen.contains(suggestion.id) },
                        set: {
                            if $0 {
                                chosen.insert(suggestion.id)
                            } else {
                                chosen.remove(suggestion.id)
                            }
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(suggestion.name).fontWeight(.medium)
                            let path = OverviewPresentation.abbreviatedPath(suggestion.folder)
                            Text("\(path) · \(suggestion.repositoryIDs.count) repositories")
                                .font(.caption)
                                .foregroundStyle(HootColor.textSecondary)
                        }
                    }
                    .accessibilityIdentifier("suggestion-\(suggestion.name)")
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if !suggestions.isEmpty {
                    Button(chosen.count == 1 ? "Make 1 Group" : "Make \(chosen.count) Groups", action: apply)
                        .keyboardShortcut(.defaultAction)
                        .disabled(chosen.isEmpty)
                        .accessibilityIdentifier("suggestions-apply")
                }
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear { chosen = Set(suggestions.map(\.id)) }
    }

    private func apply() {
        let picked = suggestions.filter { chosen.contains($0.id) }
        model.store?.applyFolderSuggestions(picked)
        let names = picked.map(\.name).joined(separator: ", ")
        onDone(FooterMessage(
            text: picked.count == 1 ? "Made the group \(names)." : "Made \(picked.count) groups: \(names).",
            isSuccess: true
        ))
        dismiss()
    }
}
