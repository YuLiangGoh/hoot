import AppKit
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
    /// Read live, so moving the slider in Settings changes the popover straight away.
    private let settings: AppSettings?
    @FocusState private var focus: PopoverFocus?
    @State private var listHeight: CGFloat = 0
    /// A repository just expanded, to scroll to the top once the panel has grown to fit it.
    @State private var pendingScroll: UUID?
    @State private var scrollRequest: ScrollRequest?
    /// The content's height, which the panel's glass follows.
    @State private var panelHeight: CGFloat = 0
    @State private var chromeHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        model: PopoverModel,
        settings: AppSettings? = nil,
        onHeightChange: @escaping (CGFloat) -> Void = { _ in }
    ) {
        self.model = model
        self.settings = settings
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
                    VStack(spacing: HootSpace.s10) {
                        SearchField(model: model, focus: $focus)
                        FilterBar(model: model)
                    }
                    .padding(.horizontal, HootSpace.s16)
                    .padding(.bottom, HootSpace.s6)
                }
            }
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { chromeHeight = $0 }

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: 0).id(Self.listTop)
                        OverviewList(model: model, focus: $focus)
                            .accessibilityElement(children: .contain)
                            .accessibilityLabel("Repositories")
                    }
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { listHeight = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(listHeight, maxListHeight))
                // New results start at the top. Left scrolled down, a list that shrinks (one search
                // result after scrolling past 30 rows) kept its offset and showed nothing.
                .onChange(of: model.searchText) { proxy.scrollTo(Self.listTop, anchor: .top) }
                .onChange(of: model.filter) { proxy.scrollTo(Self.listTop, anchor: .top) }
                .onChange(of: focus) { _, newValue in
                    // Scrolling the focused row out of the lazy list tears it down, and SwiftUI moves
                    // focus to a row still on screen. Scrolling to that row would pull the list back
                    // against the scroll, a few rows at a time.
                    guard NSApp.currentEvent?.type != .scrollWheel else { return }
                    switch newValue {
                    case let .row(id)?: proxy.scrollTo(id)
                    case let .file(id, path)?: proxy.scrollTo(PopoverFocus.file(id, path))
                    case let .incomingHeader(id)?: proxy.scrollTo(PopoverFocus.incomingHeader(id))
                    case let .incomingCommit(id, hash)?: proxy.scrollTo(PopoverFocus.incomingCommit(id, hash))
                    case let .commit(id, hash)?: proxy.scrollTo(PopoverFocus.commit(id, hash))
                    case let .newBranch(id)?: proxy.scrollTo(PopoverFocus.newBranch(id))
                    case let .group(id)?: proxy.scrollTo(GroupAnchor(id: id))
                    default: break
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
        // The panel blurs the desktop (glass on macOS 26); a tint goes on top, so text keeps its
        // contrast over any wallpaper. Settings → Appearance sets how strong it is. With Reduce
        // Transparency, the opaque ground replaces both. Drawn around the content only: the view
        // itself is the panel's full height, and the rest of it stays clear.
        .hootPanelGround(transparency: settings?.transparency ?? AppSettings.defaultTransparency)
        .clipShape(RoundedRectangle(cornerRadius: HootGlass.panelRadius, style: .continuous))
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { height in
            onHeightChange(height)
            panelHeight = height
        }
        // The panel never resizes this view, so a new height can't shift what's drawn: the content
        // stays at the top, and the glass behind it is sized to match.
        .frame(maxHeight: .infinity, alignment: .top)
        // A repository expanded near the bottom would open out of sight, so its row scrolls to the
        // top. Not before the panel has grown to fit: resizing it cancels a scroll in progress.
        .onChange(of: model.expandedID) { _, id in
            // Not yet: the well isn't laid out, so there'd be nothing to scroll to. The list's
            // height changing says it is.
            pendingScroll = id
        }
        .onChange(of: listHeight) { scrollIfSettled() }
        .onChange(of: panelHeight) { scrollIfSettled() }
        .animation(HootMotion.animation(HootMotion.expand, reduceMotion: reduceMotion), value: model.expandedID)
        .animation(HootMotion.animation(HootMotion.expand, reduceMotion: reduceMotion), value: model.openBranchSwitcherID)
        .animation(HootMotion.animation(HootMotion.expand, reduceMotion: reduceMotion), value: model.mergeSheet?.repositoryID)
        .onKeyPress(.downArrow) { moveFocus(by: 1) }
        .onKeyPress(.upArrow) { moveFocus(by: -1) }
        // ←/→ collapse and expand the focused group (from its header or one of its rows).
        .onKeyPress(.leftArrow) { collapseGroup(true) }
        .onKeyPress(.rightArrow) { collapseGroup(false) }
        // Tab on the file whose diff is open goes into its lines (⇧Tab there comes back).
        .onKeyPress(keys: [.tab], action: tabIntoDiff)
        .background {
            // ⌘F focuses search (R3), ⌘Q quits. Hidden buttons carry the shortcuts: the popover
            // doesn't make Hoot the active app, so the app menu's shortcuts don't reach it.
            Group {
                Button("Find") { focusSearch() }
                    .keyboardShortcut("f", modifiers: .command)
                Button("Switch Branch") { model.toggleBranchSwitcherFromShortcut() }
                    .keyboardShortcut("b", modifiers: .command)
                Button("Open Full Graph") { model.openGraphFromShortcut() }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                Button("Suggest Message") { model.suggestMessageFromShortcut() }
                    .keyboardShortcut("m", modifiers: [.command, .option])
                Button("Quit Hoot") { NSApplication.shared.terminate(nil) }
                    .keyboardShortcut("q", modifiers: .command)
            }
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
        .onChange(of: model.focusOrder) { old, new in model.listOrderChanged(from: old, to: new) }
        // The commit's detail and stash diff go when their view does: another tab, or the repository collapsed.
        .onChange(of: model.expandedID) {
            model.closeCommitIfHidden()
            model.closeStashIfHidden()
        }
        .onChange(of: model.expandedID.map { model.draft($0).tab }) {
            model.closeCommitIfHidden()
            model.closeStashIfHidden()
        }
        .onChange(of: model.openCount, initial: true) {
            if let target = model.takeFocusOnOpen() {
                Task { @MainActor in focus = target }
            } else {
                focusSearch()
            }
        }
        .onChange(of: model.searchFocusRequests) { focusSearch() }
        // The first repositories can arrive after the popover opened; search is focused once it exists.
        .onChange(of: showsTools) { _, shows in
            if shows, focus == nil {
                focusSearch()
            }
        }
    }

    /// Scroll target at the top of the list.
    private static let listTop = "list-top"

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

    private func collapseGroup(_ collapse: Bool) -> KeyPress.Result {
        switch focus {
        case .row, .group: model.collapseFocusedGroup(collapse) ? .handled : .ignored
        default: .ignored
        }
    }

    private func tabIntoDiff(_ press: KeyPress) -> KeyPress.Result {
        guard !press.modifiers.contains(.shift) else { return .ignored }
        return model.focusDiff() || model.focusCommit() ? .handled : .ignored
    }

    private func moveFocus(by offset: Int) -> KeyPress.Result {
        // Arrows move the cursor inside the commit message.
        guard let focus else { return .ignored }
        if case .commitMessage = focus {
            return .ignored
        }
        if case .newBranchName = focus {
            return .ignored
        }
        if case .mergeMessage = focus {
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
