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
        HStack(spacing: HootSpace.s10) {
            LiveOwl(activity: model.menuBarActivity, openCount: model.openCount, height: 26)
                .foregroundStyle(HootColor.textPrimary)
                .frame(width: 34, height: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Hoot")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(HootColor.textPrimary)
                if model.hasRepositories {
                    summary
                        .font(.system(size: 12))
                        .foregroundStyle(HootColor.textSecondary)
                        .lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer()
            HootButton(
                systemImage: "arrow.clockwise",
                label: isRefreshing ? "Refreshing" : "Refresh all repositories",
                isSpinning: isRefreshing,
                action: model.refresh
            )
            .frame(width: 30, height: 30)
            .hootGlass(cornerRadius: HootRadius.md)
            .help("Refresh (⌘R)")
            .keyboardShortcut("r", modifiers: .command)
            .disabled(!model.hasRepositories || model.isLoading)
            .accessibilityIdentifier("refresh-button")
            HootButton(systemImage: "gearshape", label: "Settings", action: model.openSettings)
                .frame(width: 30, height: 30)
                .hootGlass(cornerRadius: HootRadius.md)
                .help("Settings (⌘,)")
                .keyboardShortcut(",", modifiers: .command)
                .accessibilityIdentifier("settings-button")
        }
        .padding(.horizontal, HootSpace.s16)
        .padding(.top, HootSpace.s16)
        .padding(.bottom, HootSpace.s12)
    }

    /// "9 repositories · 3 need attention", the second part in the warning colour.
    private var summary: Text {
        let count = Text(OverviewPresentation.countLabel(model.items.count, "repository", plural: "repositories"))
        let attention = model.attentionCount
        guard !model.isLoading, attention > 0 else { return count }
        let needs = Text("\(attention) need\(attention == 1 ? "s" : "") attention")
            .fontWeight(.semibold)
            .foregroundColor(HootColor.warning)
        return Text("\(count) · \(needs)")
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
                .font(.system(size: 13, weight: .medium))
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
            // The prompt isn't read as the field's name.
            .accessibilityLabel("Search repositories")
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
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(HootColor.textSecondary)
                    .padding(.horizontal, 6)
                    .frame(height: 18)
                    .background(HootColor.fillHover, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, HootSpace.s10)
        .padding(.trailing, HootSpace.s8)
        .frame(height: 34)
        .hootGlass(cornerRadius: HootRadius.lg - 2)
        .hootFocusRing(isFocused, cornerRadius: HootRadius.lg - 2, inset: 0)
        .contentShape(Rectangle())
        .onTapGesture { focus.wrappedValue = .search }
    }
}

/// All, Changed, Needs push, Needs pull. Every chip but All shows a count (R4); counts are hidden
/// while the first statuses load, because they'd be wrong.
struct FilterBar: View {
    @Bindable var model: PopoverModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let counts = model.store?.counts ?? [:]
        HStack(spacing: 2) {
            ForEach(RepoFilter.allCases, id: \.self) { filter in
                FilterChip(
                    filter.title,
                    shortTitle: filter.shortTitle,
                    count: filter == .all || model.isLoading ? nil : counts[filter] ?? 0,
                    isSelected: model.filter == filter
                ) {
                    model.filter = filter
                }
            }
        }
        .padding(3)
        .hootGlass(cornerRadius: HootRadius.lg - 2)
        .animation(HootMotion.animation(HootMotion.hover, reduceMotion: reduceMotion), value: model.filter)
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

    /// Four segments share the popover's width, so the longer titles are shortened on screen.
    var shortTitle: String? {
        switch self {
        case .needsPush: "Push"
        case .needsPull: "Pull"
        default: nil
        }
    }
}
