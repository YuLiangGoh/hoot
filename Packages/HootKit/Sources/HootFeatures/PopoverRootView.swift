import HootCore
import HootDesign
import SwiftUI

/// Phase 0 popover: header, search field and the "No repositories yet" empty state.
///
/// It exists to prove the menu bar host (Spike A): sizing, focus, Esc, Settings and
/// vibrancy. The real Overview arrives in Phase 4.
public struct PopoverRootView: View {
    @ObservedObject private var model: PopoverModel
    @FocusState private var searchFocused: Bool

    public init(model: PopoverModel) {
        self.model = model
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(HootColor.separator)
            searchField
                .padding(.horizontal, HootMetrics.contentPadding)
                .padding(.vertical, 10)
            emptyState
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
            Divider().overlay(HootColor.separator)
            footer
        }
        .frame(width: HootMetrics.popoverWidth)
        .frame(maxHeight: HootMetrics.popoverMaxHeight)
        .onReceive(model.focusSearchRequests) { searchFocused = true }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "bird")
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(HootColor.textPrimary)
                .accessibilityHidden(true)
            Text("Hoot")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(HootColor.textPrimary)
            Spacer()
            iconButton("arrow.clockwise", label: "Refresh", action: model.refresh)
                .keyboardShortcut("r", modifiers: .command)
                .disabled(model.isRefreshing)
            iconButton("gearshape", label: "Settings", action: model.openSettings)
                .keyboardShortcut(",", modifiers: .command)
        }
        .padding(.horizontal, HootMetrics.contentPadding)
        .frame(height: HootMetrics.headerHeight)
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(HootColor.textSecondary)
        .help(label)
        .accessibilityLabel(label)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(HootColor.textTertiary)
                .accessibilityHidden(true)
            TextField("Search repositories", text: $model.searchText)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .font(.system(size: 13))
        }
        .padding(.horizontal, 8)
        .frame(height: HootMetrics.controlHeight)
        .background(HootColor.surface, in: RoundedRectangle(cornerRadius: HootMetrics.radiusSmall))
        .overlay(
            RoundedRectangle(cornerRadius: HootMetrics.radiusSmall)
                .strokeBorder(HootColor.controlBorder, lineWidth: 0.5)
        )
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "bird")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(HootColor.textTertiary)
                .accessibilityHidden(true)
            Text("No repositories yet")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(HootColor.textPrimary)
            Text("Add a repository or scan a folder to get started.")
                .font(.system(size: 12))
                .foregroundStyle(HootColor.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 24)
    }

    private var footer: some View {
        HStack {
            Text(model.gitSummary)
                .font(.system(size: 11))
                .foregroundStyle(HootColor.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(model.gitSummary)
            Spacer()
            Text(model.hostLabel)
                .font(.system(size: 11))
                .foregroundStyle(HootColor.textTertiary)
        }
        .padding(.horizontal, HootMetrics.contentPadding)
        .frame(height: 30)
    }
}
