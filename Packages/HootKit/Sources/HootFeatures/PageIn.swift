import HootDesign
import SwiftUI

/// Brings content in like a page when it replaces what was there: it slides a little from the side
/// it comes from as it fades in. Used for the Changes / History tabs and the list under the filters.
///
/// Only the content moves: the popover takes the new height at once, and nothing around it shifts.
/// With Reduce Motion, or when `animated` is false (content showing for the first time), it just appears.
struct PageIn: ViewModifier {
    let edge: HorizontalEdge
    let animated: Bool
    @State private var isShown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(from edge: HorizontalEdge, animated: Bool) {
        self.edge = edge
        self.animated = animated
    }

    func body(content: Content) -> some View {
        let settled = isShown || reduceMotion || !animated
        content
            .opacity(settled ? 1 : 0)
            .offset(x: settled ? 0 : (edge == .leading ? -Self.distance : Self.distance))
            .onAppear {
                withAnimation(HootMotion.animation(HootMotion.expand, reduceMotion: reduceMotion)) {
                    isShown = true
                }
            }
    }

    private static let distance: CGFloat = 16
}
