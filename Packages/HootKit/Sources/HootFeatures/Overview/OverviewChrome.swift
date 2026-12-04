import HootCore
import HootDesign
import SwiftUI

/// Owl mark and title on the left; Refresh (⌘R) and Settings (⌘,) on the right (R12).
struct OverviewHeader: View {
    let model: PopoverModel

    private var isRefreshing: Bool {
        model.store?.isRefreshingAll == true && !model.isLoading
    }

    var body: some View {
        HStack(spacing: HootSpace.s6) {
            OwlIcon(.awake, height: 16)
                .foregroundStyle(HootColor.textPrimary)
                .accessibilityHidden(true)
            Text("Hoot")
                .hootText(HootType.appTitle)
                .foregroundStyle(HootColor.textPrimary)
            Spacer()
            HootButton(
                systemImage: "arrow.clockwise",
                label: isRefreshing ? "Refreshing" : "Refresh all repositories",
                isSpinning: isRefreshing,
                action: model.refresh
            )
            .help("Refresh (⌘R)")
            .keyboardShortcut("r", modifiers: .command)
            .disabled(!model.hasRepositories || model.isLoading)
            .accessibilityIdentifier("refresh-button")
            HootButton(systemImage: "gearshape", label: "Settings", action: model.openSettings)
                .help("Settings (⌘,)")
                .keyboardShortcut(",", modifiers: .command)
                .accessibilityIdentifier("settings-button")
        }
        .padding(.leading, HootSpace.s14)
        .padding(.trailing, HootSpace.s8)
        .frame(height: HootSize.headerHeight)
    }
}

/// Always visible above the chips (R3). ⌘F focuses it; Esc clears it, then leaves it.
struct SearchField: View {
    @Bindable var model: PopoverModel
    let focus: FocusState<PopoverFocus?>.Binding

    private var isFocused: Bool {
        focus.wrappedValue == .search
    }

    var body: some View {
        HStack(spacing: HootSpace.s6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(HootColor.textSecondary)
                .accessibilityHidden(true)
            TextField(
                "Search repositories",
                text: $model.searchText,
                prompt: Text("Search repositories").foregroundStyle(HootColor.textTertiary)
            )
            .textFieldStyle(.plain)
            .font(HootType.input.font)
            .foregroundStyle(HootColor.textPrimary)
            .focused(focus, equals: .search)
            .accessibilityIdentifier("search-field")
            .onKeyPress(.downArrow) {
                model.moveFocus(by: 1)
                return .handled
            }
            if !model.searchText.isEmpty {
                Button {
                    model.searchText = ""
                    focus.wrappedValue = .search
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(HootColor.surface)
                        .frame(width: 14, height: 14)
                        .background(HootColor.textTertiary, in: Circle())
                        .frame(width: 16, height: 16)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Clear search")
                .accessibilityLabel("Clear search")
            } else if !isFocused {
                Text("⌘F")
                    .font(HootType.meta.font)
                    .foregroundStyle(HootColor.textTertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, HootSpace.s8)
        .padding(.trailing, HootSpace.s6)
        .frame(height: HootSize.controlHeight)
        .background(HootColor.surface, in: RoundedRectangle(cornerRadius: HootRadius.sm))
        .overlay {
            RoundedRectangle(cornerRadius: HootRadius.sm)
                .strokeBorder(isFocused ? Color.clear : HootColor.controlBorder, lineWidth: 0.5)
        }
        .hootFocusRing(isFocused, cornerRadius: HootRadius.sm, inset: 0)
        .contentShape(Rectangle())
        .onTapGesture { focus.wrappedValue = .search }
    }
}

/// All, Changed, Needs push, Needs pull. Every chip but All shows a count (R4); counts are hidden
/// while the first statuses load, because they'd be wrong.
struct FilterBar: View {
    @Bindable var model: PopoverModel

    var body: some View {
        let counts = model.store?.counts ?? [:]
        HStack(spacing: HootSpace.s6) {
            ForEach(RepoFilter.allCases, id: \.self) { filter in
                FilterChip(
                    filter.title,
                    count: filter == .all || model.isLoading ? nil : counts[filter] ?? 0,
                    isSelected: model.filter == filter
                ) {
                    model.filter = filter
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Filter repositories")
    }
}

extension RepoFilter {
    var title: String {
        switch self {
        case .all: "All"
        case .changed: "Changed"
        case .needsPush: "Needs push"
        case .needsPull: "Needs pull"
        }
    }
}
