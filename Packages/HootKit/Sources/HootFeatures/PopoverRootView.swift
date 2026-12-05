import HootCore
import HootDesign
import SwiftUI

/// The popover: header, search and filters, the repository list, and the footer.
///
/// The header and footer stay put while the list scrolls. The view sizes itself to its content,
/// up to `popoverMaxHeight`, and reports its height through `onHeightChange` so the panel can follow.
public struct PopoverRootView: View {
    @Bindable private var model: PopoverModel
    private let onHeightChange: (CGFloat) -> Void
    @FocusState private var focus: PopoverFocus?
    @State private var listHeight: CGFloat = 0
    /// A repository just expanded, to scroll to the top once the panel has grown to fit it.
    @State private var pendingScroll: UUID?
    @State private var scrollRequest: ScrollRequest?
    /// The panel's actual height, which follows the content a moment later.
    @State private var panelHeight: CGFloat = 0
    @State private var chromeHeight: CGFloat = 0
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: PopoverModel, onHeightChange: @escaping (CGFloat) -> Void = { _ in }) {
        self.model = model
        self.onHeightChange = onHeightChange
    }

    private var showsTools: Bool {
        model.store != nil && model.hasRepositories
    }

    public var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                OverviewHeader(model: model)
                if showsTools {
                    VStack(spacing: HootSpace.s8) {
                        SearchField(model: model, focus: $focus)
                        FilterBar(model: model)
                    }
                    .padding(.horizontal, HootSpace.s14)
                    .padding(.bottom, HootSpace.s10)
                    separator
                }
            }
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { chromeHeight = $0 }

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    OverviewList(model: model, focus: $focus)
                        .onGeometryChange(for: CGFloat.self, of: \.size.height) { listHeight = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(listHeight, maxListHeight))
                .onChange(of: focus) { _, newValue in
                    if case let .row(id)? = newValue {
                        proxy.scrollTo(id)
                    }
                }
                .onChange(of: scrollRequest) { _, request in
                    // Not animated: an animated scroll started as the panel finishes growing is cut short.
                    if let request {
                        proxy.scrollTo(request.id, anchor: .top)
                    }
                }
            }

            separator
            OverviewFooter(model: model)
        }
        .frame(width: HootSize.popoverWidth)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { onHeightChange($0) }
        // Until the panel catches up with a new height, keep the header at the top.
        .frame(maxHeight: .infinity, alignment: .top)
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { panelHeight = $0 }
        // A repository expanded near the bottom would open out of sight, so its row scrolls to the
        // top. Not before the panel has grown to fit: resizing it cancels a scroll in progress.
        .onChange(of: model.expandedID) { _, id in
            // Not yet: the well isn't laid out, so there'd be nothing to scroll to. The list's
            // height changing says it is.
            pendingScroll = id
        }
        .onChange(of: listHeight) { scrollIfSettled() }
        .onChange(of: panelHeight) { scrollIfSettled() }
        // The panel blurs the desktop; the design's `material` tint goes on top, so text keeps its
        // contrast over any wallpaper. With Reduce Transparency, the opaque ground replaces both.
        .background(reduceTransparency ? HootColor.background : HootColor.material)
        .animation(HootMotion.animation(HootMotion.expand, reduceMotion: reduceMotion), value: model.expandedID)
        .onKeyPress(.downArrow) { moveFocus(by: 1) }
        .onKeyPress(.upArrow) { moveFocus(by: -1) }
        .background {
            // ⌘F focuses search (R3). A hidden button carries the shortcut.
            Button("Find") { focusSearch() }
                .keyboardShortcut("f", modifiers: .command)
                .hidden()
                .accessibilityHidden(true)
        }
        // Keep the model's copy of focus current, for Esc; and apply focus the model moves.
        .onChange(of: focus) { _, newValue in model.focus = newValue }
        .onChange(of: model.focus) { _, newValue in
            if focus != newValue {
                focus = newValue
            }
        }
        .onChange(of: model.openCount, initial: true) { focusSearch() }
        .onChange(of: model.searchFocusRequests) { focusSearch() }
        // The first repositories can arrive after the popover opened; search is focused once it exists.
        .onChange(of: showsTools) { _, shows in
            if shows, focus == nil {
                focusSearch()
            }
        }
    }

    private var maxListHeight: CGFloat {
        // 0.5 pt separator above the footer, and the 30 pt footer.
        max(0, HootSize.popoverMaxHeight - chromeHeight - 30.5)
    }

    private func scrollIfSettled() {
        guard let id = pendingScroll else { return }
        let wanted = min(chromeHeight + min(listHeight, maxListHeight) + 30.5, HootSize.popoverMaxHeight)
        guard abs(panelHeight - wanted) < 1 else { return }
        pendingScroll = nil
        scrollRequest = ScrollRequest(id: id)
    }

    private var separator: some View {
        Rectangle()
            .fill(HootColor.separator)
            .frame(height: 0.5)
    }

    private func focusSearch() {
        guard showsTools else { return }
        // Focus can't move to a field added in this same update; wait for the next one.
        Task { @MainActor in focus = .search }
    }

    private func moveFocus(by offset: Int) -> KeyPress.Result {
        // Arrows move the cursor inside the commit message.
        guard let focus else { return .ignored }
        if case .commitMessage = focus {
            return .ignored
        }
        model.moveFocus(by: offset)
        return .handled
    }
}

/// Asks the list to scroll a row to the top. A new value each time, so the same row can be asked again.
private struct ScrollRequest: Equatable {
    let id: UUID
    let nonce = UUID()
}
