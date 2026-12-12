import AppKit
import SwiftUI

/// The menu bar owl's five states (design: MenuBarIcon). Priority across repositories (R8):
/// error › changes (awake) › push › pull › clean (asleep).
public enum OwlState: String, Sendable, CaseIterable {
    case asleep, awake, push, pull, error

    /// VoiceOver label, from the design.
    public var accessibilityLabel: String {
        switch self {
        case .asleep: "Hoot, all repositories clean and synced"
        case .awake: "Hoot, uncommitted changes"
        case .push: "Hoot, commits to push"
        case .pull: "Hoot, commits to pull"
        case .error: "Hoot, a repository needs attention"
        }
    }

    /// How the owl holds still in this state. Each has its own outline, so none relies on colour.
    var pose: OwlPose {
        switch self {
        case .asleep: OwlPose(headTilt: 9, headDrop: 96, lid: 1, doze: 1)
        case .awake: OwlPose()
        // A wing up, looking at the sky: ready to take off.
        case .push: OwlPose(headTilt: -9, look: CGPoint(x: 4, y: -16), wing: 80)
        // Leaning over to a commit waiting on the branch.
        case .pull: OwlPose(headTilt: 10, look: CGPoint(x: 8, y: 14), lean: 11, commit: 1.1)
        // Feathers puffed, pupils small, and the commit in `danger`.
        case .error: OwlPose(pupilScale: 0.62, scale: CGSize(width: 1.09, height: 1.05), commit: 1.1)
        }
    }
}

/// The owl as a SwiftUI view, drawn in the current foreground colour (template style).
/// Only the error state's commit has its own colour (`danger`).
public struct OwlIcon: View {
    public let state: OwlState
    public let height: CGFloat

    public init(_ state: OwlState, height: CGFloat = 18) {
        self.state = state
        self.height = height
    }

    public var body: some View {
        OwlCanvas(pose: state.pose, height: height, commit: state == .error ? HootColor.danger : nil)
            .accessibilityElement()
            .accessibilityLabel(state.accessibilityLabel)
            .accessibilityAddTraits(.isImage)
    }
}

/// One pose of the owl in the current foreground colour.
struct OwlCanvas: View {
    let pose: OwlPose
    let height: CGFloat
    /// The filled commit's colour, if not the foreground's.
    var commit: Color?

    var body: some View {
        Canvas { context, size in
            let scale = size.height / OwlDrawing.size.height
            context.scaleBy(x: scale, y: scale)
            let scene = OwlDrawing.scene(pose, height: height)
            paint(scene.branch, in: context)
            context.opacity = scene.birdOpacity
            context.drawLayer { paint(scene.bird, in: $0) }
        }
        .frame(width: height * OwlDrawing.aspect, height: height)
    }

    private func paint(_ parts: [OwlDrawing.Part], in context: GraphicsContext) {
        for part in parts {
            switch part.ink {
            case .ink, .pupil, .amber: context.fill(part.path, with: .foreground)
            case .commit: context.fill(part.path, with: commit.map { .color($0) } ?? .foreground)
            case .face:
                var hole = context
                hole.blendMode = .clear
                hole.fill(part.path, with: .color(.black))
            }
        }
    }
}

@MainActor
public extension OwlIcon {
    /// The owl's height in the menu bar: it needs a little more than 18 pt to read as a bird.
    static let menuBarHeight: CGFloat = 20

    /// An `NSImage` for the status item. A template image (macOS tints it for the menu bar and the
    /// pressed highlight), except for the error state: its red commit needs colour, so that image draws
    /// the owl in `labelColor`, which follows the menu bar's appearance.
    static func menuBarImage(_ state: OwlState, height: CGFloat = menuBarHeight) -> NSImage {
        let image = drawn(state.pose, height: height, isError: state == .error)
        image.accessibilityDescription = state.accessibilityLabel
        return image
    }

    /// The menu bar owl at one moment of its stage.
    static func menuBarImage(_ stage: OwlStage, at time: TimeInterval, height: CGFloat = menuBarHeight) -> NSImage {
        let image = drawn(stage.pose(at: time), height: height, isError: stage.showsError)
        image.accessibilityDescription = stage.state.accessibilityLabel
        return image
    }

    /// The menu bar owl while something runs under Reduce Motion.
    static func menuBarImage(stillFor activity: OwlActivity, height: CGFloat = menuBarHeight) -> NSImage {
        drawn(OwlPose.still(for: activity), height: height, isError: false)
    }

    private static func drawn(_ pose: OwlPose, height: CGFloat, isError: Bool) -> NSImage {
        let scene = OwlDrawing.scene(pose, height: height)
        let size = NSSize(width: (height * OwlDrawing.aspect).rounded(), height: height)
        let image = NSImage(size: size, flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            // Opaque: `labelColor` is slightly see-through, and the parts overlap.
            let ink = (isError ? NSColor.labelColor.withAlphaComponent(1) : NSColor.black).cgColor
            let scale = height / OwlDrawing.size.height
            context.scaleBy(x: scale, y: scale)
            OwlDrawing.draw(scene, in: context, colors: OwlDrawing.Colors(
                ink: ink, amber: ink, commit: isError ? HootPalette.danger.nsColor.cgColor : ink
            ))
            return true
        }
        image.isTemplate = !isError
        return image
    }
}
