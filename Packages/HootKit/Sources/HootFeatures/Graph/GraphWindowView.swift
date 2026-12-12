import HootCore
import HootDesign
import SwiftUI

/// Root view of the full graph window: toolbar + 3-pane split (sidebar, graph list, commit detail).
public struct GraphWindowView: View {
    @Bindable var model: GraphModel
    let store: RepositoryStore
    let settings: AppSettings?
    @FocusState private var isSearchFocused: Bool

    public init(model: GraphModel, store: RepositoryStore, settings: AppSettings? = nil) {
        self.model = model
        self.store = store
        self.settings = settings
    }

    private var currentSnapshot: RepoSnapshot? {
        store.items.first { $0.id == model.repositoryID }?.snapshot
    }

    public var body: some View {
        VStack(spacing: 0) {
            topBar
            Rectangle()
                .fill(HootColor.separator)
                .frame(height: 0.5)
            HSplitView {
                if model.isSidebarVisible {
                    GraphSidebarView(model: model)
                }
                GraphListView(model: model)
                GraphDetailPane(model: model, settings: settings)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(HootColor.background)
        .sheet(isPresented: Binding(get: { model.mergeSheet != nil }, set: {
            if !$0 {
                model.closeMerge()
            }
        })) {
            if let sheet = model.mergeSheet {
                GraphMergeSheet(model: model, sheet: sheet)
            }
        }
        .onChange(of: currentSnapshot) { _, newValue in
            if let newValue {
                model.snapshotDidChange(newValue)
            }
        }
        .onChange(of: model.searchFocusRequests) { _, _ in
            isSearchFocused = true
        }
        .onKeyPress(.upArrow) {
            guard !isSearchFocused else { return .ignored }
            model.selectPreviousCommit()
            return .handled
        }
        .onKeyPress(.downArrow) {
            guard !isSearchFocused else { return .ignored }
            model.selectNextCommit()
            return .handled
        }
        .onKeyPress(.escape) {
            if model.openFile != nil {
                model.closeCommitFile()
                return .handled
            }
            if !model.searchQuery.isEmpty {
                model.clearSearch()
                isSearchFocused = false
                return .handled
            }
            if isSearchFocused {
                isSearchFocused = false
                return .handled
            }
            return .ignored
        }
        .background {
            // Hidden keyboard shortcut buttons for ⌘F, ⌘G, ⇧⌘G, ⌘R.
            Group {
                Button("") { model.focusSearch() }
                    .keyboardShortcut("f", modifiers: .command)
                Button("") { Task { await model.nextMatch() } }
                    .keyboardShortcut("g", modifiers: .command)
                Button("") { Task { await model.previousMatch() } }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                Button("") { Task { await model.refresh() } }
                    .keyboardShortcut("r", modifiers: .command)
            }
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("graph-window-root")
    }

    private var topBar: some View {
        HStack(spacing: HootSpace.s10) {
            Button {
                model.isSidebarVisible.toggle()
            } label: {
                Image(systemName: "sidebar.leading")
                    .font(.system(size: 13))
                    .foregroundStyle(HootColor.textSecondary)
            }
            .buttonStyle(.plain)
            .help(model.isSidebarVisible ? "Hide Refs Sidebar" : "Show Refs Sidebar")
            .accessibilityLabel(model.isSidebarVisible ? "Hide Refs Sidebar" : "Show Refs Sidebar")
            .accessibilityIdentifier("graph-toggle-sidebar")

            Text(model.repositoryName)
                .font(HootType.repoName.font)
                .foregroundStyle(HootColor.textPrimary)
                .lineLimit(1)

            if let status = model.statusMessage {
                Text(status)
                    .font(HootType.meta.font)
                    .foregroundStyle(HootColor.textSecondary)
                    .transition(.opacity)
            }

            Spacer(minLength: HootSpace.s12)

            searchField

            if !model.searchMatches.isEmpty, let index = model.currentMatchIndex {
                HStack(spacing: HootSpace.s4) {
                    Text("\(index + 1) of \(model.searchMatches.count)")
                        .font(HootType.meta.font)
                        .foregroundStyle(HootColor.textSecondary)
                        .monospacedDigit()
                        .accessibilityIdentifier("graph-search-count")
                    Button {
                        Task { await model.previousMatch() }
                    } label: {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .help("Previous Match (⇧⌘G)")
                    .accessibilityLabel("Previous Match")
                    .accessibilityIdentifier("graph-search-prev")

                    Button {
                        Task { await model.nextMatch() }
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .help("Next Match (⌘G)")
                    .accessibilityLabel("Next Match")
                    .accessibilityIdentifier("graph-search-next")
                }
            } else if !model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !model.isSearching {
                Text("No matches")
                    .font(HootType.meta.font)
                    .foregroundStyle(HootColor.textSecondary)
                    .accessibilityIdentifier("graph-search-empty")
            }

            Button {
                Task { await model.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(HootColor.textSecondary)
            }
            .buttonStyle(.plain)
            .help("Refresh (⌘R)")
            .accessibilityLabel("Refresh Graph")
            .accessibilityIdentifier("graph-refresh")
        }
        .padding(.horizontal, HootSpace.s12)
        .frame(height: 40)
        .background(HootColor.background)
    }

    private var searchField: some View {
        HStack(spacing: HootSpace.s6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(HootColor.textTertiary)
                .accessibilityHidden(true)
            TextField("Search message, author or hash…", text: $model.searchQuery)
                .textFieldStyle(.plain)
                .font(HootType.input.font)
                .focused($isSearchFocused)
                .onSubmit {
                    if model.searchMatches.isEmpty {
                        Task { await model.performSearch() }
                    } else {
                        Task { await model.nextMatch() }
                    }
                }
                .onChange(of: model.searchQuery) { _, newValue in
                    if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        model.clearSearch()
                    } else {
                        Task { await model.performSearch() }
                    }
                }
                .accessibilityIdentifier("graph-search-field")

            if model.isSearching {
                ProgressView().controlSize(.mini)
            } else if !model.searchQuery.isEmpty {
                Button {
                    model.clearSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(HootColor.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear Search")
                .accessibilityIdentifier("graph-search-clear")
            }
        }
        .padding(.horizontal, HootSpace.s8)
        .frame(width: 240, height: 26)
        .background(HootColor.surface, in: RoundedRectangle(cornerRadius: HootRadius.sm, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: HootRadius.sm, style: .continuous)
                .strokeBorder(isSearchFocused ? Color.clear : HootColor.controlBorder, lineWidth: 0.5)
        )
        .hootFocusRing(isSearchFocused, cornerRadius: HootRadius.sm, inset: 0)
    }
}
