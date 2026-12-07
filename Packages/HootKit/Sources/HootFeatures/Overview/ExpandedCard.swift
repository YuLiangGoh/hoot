import HootCore
import HootDesign
import SwiftUI

/// A piece of the expanded repository, and whether it's the card's first or last.
struct CardPiece {
    let bounds: Anchor<CGRect>
    let isTop: Bool
    let isBottom: Bool
}

struct CardPiecesKey: PreferenceKey {
    static var defaultValue: [CardPiece] {
        []
    }

    static func reduce(value: inout [CardPiece], nextValue: () -> [CardPiece]) {
        value += nextValue()
    }
}

extension View {
    /// Reports this view's frame as part of the expanded repository's card (nothing when `isOn` is false).
    func cardPiece(_ isOn: Bool, top: Bool, bottom: Bool) -> some View {
        anchorPreference(key: CardPiecesKey.self, value: .bounds) {
            isOn ? [CardPiece(bounds: $0, isTop: top, isBottom: bottom)] : []
        }
    }
}

/// The expanded repository's raised card, behind the pieces the lazy list has built. When its first
/// or last piece isn't built (scrolled well out of view), the card runs on past the edge of the view.
struct ExpandedCard: View {
    let pieces: [CardPiece]

    var body: some View {
        GeometryReader { proxy in
            if let frame = Self.frame(of: pieces.map { ($0, proxy[$0.bounds]) }) {
                Color.clear
                    .hootGlass(.raised, cornerRadius: 14)
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
            }
        }
    }

    /// Further than the popover's list ever shows.
    private static let beyond: CGFloat = 1000

    static func frame(of pieces: [(piece: CardPiece, rect: CGRect)]) -> CGRect? {
        let rects = pieces.map(\.rect)
        guard let first = rects.first else { return nil }
        let union = rects.dropFirst().reduce(first) { $0.union($1) }
        let top = pieces.first { $0.piece.isTop }?.rect.minY ?? union.minY - beyond
        let bottom = pieces.first { $0.piece.isBottom }?.rect.maxY ?? union.maxY + beyond
        return CGRect(x: union.minX, y: top, width: union.width, height: bottom - top)
    }
}

/// A missing folder or an unreadable repository, in place of the workspace: what's wrong, and
/// how to recover.
struct ExpandedWell: View {
    let model: PopoverModel
    let item: RepoItem
    let problem: RepoProblem?

    /// Whether `problem` leaves no files or history to show.
    static func replacesWorkspace(_ problem: RepoProblem?) -> Bool {
        switch problem {
        case .unavailable, .failed(nil, _): true
        default: false
        }
    }

    var body: some View {
        Group {
            switch problem {
            case .unavailable:
                InlineFeedback(
                    .warning,
                    title: "Folder not found",
                    message: "`\(OverviewPresentation.abbreviatedPath(item.repository.path))` was moved, renamed or deleted. "
                        + "Hoot keeps the entry until you locate or remove it."
                ) {
                    HootButton("Locate…", size: .small) { model.locate(item.id) }
                    HootButton("Remove from Hoot…", kind: .danger, size: .small) { model.remove(item.id) }
                }
            case let .failed(nil, error):
                // The status can't be read, so there are no files to show.
                let copy = OverviewPresentation.errorCopy(.failed(action: nil, error: error), item: item)
                InlineFeedback(.error, title: copy?.title, message: copy?.message, details: error.technicalDetails) {
                    HootButton("Retry", size: .small) { model.retry(item.id) }
                    HootButton("Open in Terminal", systemImage: "terminal", kind: .plain, size: .small) {
                        model.open(item.id, in: .terminal)
                    }
                }
            default:
                EmptyView()
            }
        }
        .padding(.horizontal, HootSpace.s10)
        .padding(.bottom, HootSpace.s10)
    }
}
