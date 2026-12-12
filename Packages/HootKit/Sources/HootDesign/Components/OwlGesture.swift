import Foundation

/// A small movement the owl makes once, on top of the pose it holds, and returns to that pose.
public enum OwlGesture: Sendable, CaseIterable {
    /// Awake: two blinks.
    case blink
    /// It looks back, then ahead.
    case lookAround
    /// It lifts a wing, stretches and folds it.
    case stretch
    /// It shakes its feathers into place.
    case ruffle
    /// A little hop on the branch.
    case hop
    /// Asleep: two slow breaths, and two z's float up.
    case breathe
    /// Asleep: the head sinks, and comes back up with a start.
    case nod
    /// Asleep: it opens its eyes, looks, and goes back to sleep.
    case peek
    /// Commits to push: it beats its raised wing, ready to go.
    case flutter
    /// Commits to pull: it leans closer to the commit, which swells.
    case peer
    /// A problem: it shivers.
    case shiver
    /// The popover opens: it waves.
    case wave
    /// Everything is clean after an action: two hops with both wings out.
    case cheer

    /// Seconds it takes.
    var duration: TimeInterval {
        switch self {
        case .blink: 0.6
        case .shiver, .ruffle, .hop: 0.8
        case .flutter: 1
        case .wave: 1.2
        case .cheer: 1.5
        case .stretch, .nod, .peer: 1.8
        case .lookAround, .peek: 2.4
        case .breathe: 3
        }
    }

    /// What the owl may do now and then while it shows `state`.
    static func idle(in state: OwlState) -> [OwlGesture] {
        switch state {
        case .asleep: [.breathe, .nod, .peek]
        case .awake: [.blink, .lookAround, .stretch, .ruffle, .hop]
        case .push: [.flutter, .blink, .hop]
        case .pull: [.peer, .blink, .hop]
        case .error: [.shiver, .blink, .lookAround]
        }
    }

    /// The pose `time` seconds in, starting from and returning to `base`.
    func pose(at time: TimeInterval, on base: OwlPose) -> OwlPose {
        let phase = min(max(time / duration, 0), 1)
        guard phase > 0, phase < 1 else { return base }
        // Rises from 0 to 1 and back.
        let swell = CGFloat(pow(sin(phase * .pi), 2))
        var pose = base
        switch self {
        case .blink, .lookAround, .stretch, .ruffle, .hop: moveAwake(&pose, phase, swell)
        case .breathe, .nod, .peek: moveAsleep(&pose, phase)
        case .flutter, .peer, .shiver, .wave, .cheer: moveForNews(&pose, phase, swell)
        }
        return pose
    }

    private func moveAwake(_ pose: inout OwlPose, _ phase: Double, _ swell: CGFloat) {
        switch self {
        case .blink:
            pose.lid = max(pose.lid, OwlPose.along([(0, 0), (0.15, 1), (0.35, 0), (0.6, 0), (0.75, 1), (0.95, 0), (1, 0)], phase))
        case .lookAround:
            let side = OwlPose.along([(0, 0), (0.15, -1), (0.42, -1), (0.6, 1), (0.82, 1), (1, 0)], phase)
            pose.headTilt += side * 8
            pose.turn += side < 0 ? side * 48 : side * 10
            pose.look.x = min(max(pose.look.x + side * 8, -16), 8)
        case .stretch:
            let reach = OwlPose.along([(0, 0), (0.35, 1), (0.65, 1), (1, 0)], phase)
            pose.wing += reach * 95
            pose.headTilt -= reach * 7
            pose.lid = max(pose.lid, reach * 0.6)
        case .ruffle:
            pose.lean += CGFloat(sin(phase * 8 * .pi)) * 3 * swell
            pose.headTilt += CGFloat(sin(phase * 8 * .pi + 1)) * 5 * swell
            pose.scale.width += 0.09 * swell
        case .hop:
            pose.hop(phase, height: 80)
        default: break
        }
    }

    private func moveAsleep(_ pose: inout OwlPose, _ phase: Double) {
        switch self {
        case .breathe:
            let breath = CGFloat(pow(sin(phase * 2 * .pi), 2))
            pose.scale.height += breath * 0.05
            pose.scale.width += breath * 0.025
            pose.dozeDrift += CGFloat(phase) * 2
        case .nod:
            let sink = OwlPose.along([(0, 0), (0.6, 1), (0.72, -0.5), (1, 0)], phase)
            pose.headDrop += sink * 34
            pose.dozeDrift += OwlPose.along([(0, 0), (1, 1)], phase)
            pose.headTilt += sink * 7
        case .peek:
            pose.lid = min(pose.lid, OwlPose.along([(0, 1), (0.12, 0.1), (0.8, 0.1), (0.95, 1), (1, 1)], phase))
            pose.doze *= OwlPose.along([(0, 1), (0.1, 0), (0.85, 0), (1, 1)], phase)
            pose.headDrop -= OwlPose.along([(0, 0), (0.15, 1), (0.78, 1), (1, 0)], phase) * 50
            pose.look.x = OwlPose.along([(0, 0), (0.25, -12), (0.45, -12), (0.6, 8), (0.78, 8), (1, 0)], phase)
        default: break
        }
    }

    private func moveForNews(_ pose: inout OwlPose, _ phase: Double, _ swell: CGFloat) {
        switch self {
        case .flutter:
            pose.wing += CGFloat(sin(phase * 8 * .pi)) * 28 * swell
            pose.lift.y -= swell * 24
        case .peer:
            pose.lean += swell * 5
            pose.headTilt += swell * 5
            pose.commit += swell * 0.08
        case .shiver:
            pose.lift.x += CGFloat(sin(phase * 12 * .pi)) * 14 * swell
            pose.headDrop += swell * 24
        case .wave:
            pose.wing += OwlPose.along([(0, 0), (0.25, 100), (0.42, 60), (0.58, 100), (0.75, 60), (1, 0)], phase)
            pose.headTilt -= swell * 8
        case .cheer:
            let half = (phase * 2).truncatingRemainder(dividingBy: 1)
            pose.hop(half, height: 130)
            pose.wing += OwlPose.along([(0, 0), (0.15, 95), (0.85, 95), (1, 0)], phase)
            pose.isFlying = phase > 0.08 && phase < 0.92
        default: break
        }
    }
}

private extension OwlPose {
    /// Adds a hop: a crouch, up, and a landing that bends the branch. `phase` runs from 0 to 1.
    mutating func hop(_ phase: Double, height: CGFloat) {
        let crouch = OwlPose.along([(0, 0), (0.15, 1), (0.25, 0), (0.7, 0), (0.8, 1), (1, 0)], phase)
        lift.y -= OwlPose.along([(0, 0), (0.15, 0), (0.42, height), (0.7, 0), (1, 0)], phase)
        scale.height -= crouch * 0.05
        branchDip += OwlPose.along([(0, 0), (0.68, 0), (0.8, 1.6), (1, 0)], phase)
    }
}
