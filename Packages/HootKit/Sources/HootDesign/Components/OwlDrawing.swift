import SwiftUI

// The owl's geometry: shared by the menu bar, the popover and the app icon (`make icon` compiles this
// file into its script), so it depends on nothing else in Hoot but `SVGPath`.

/// How the owl holds itself at one moment, in the drawing's units (900 high). The default is awake, at rest.
struct OwlPose: Equatable {
    /// Degrees, about the neck; positive leans towards the commits.
    var headTilt: CGFloat = 0
    /// How far the head sinks into the shoulders.
    var headDrop: CGFloat = 0
    /// Moves the face across the head, as if it turned: negative looks back, away from the commits.
    var turn: CGFloat = 0
    /// Moves the pupils.
    var look = CGPoint.zero
    /// 0 open, 1 shut.
    var lid: CGFloat = 0
    var pupilScale: CGFloat = 1
    /// Degrees the wing is raised; 0 is folded.
    var wing: CGFloat = 0
    /// In the air, both wings show.
    var isFlying = false
    /// Moves the whole bird off its perch; negative y is up.
    var lift = CGPoint.zero
    /// Degrees the whole bird leans, about its feet.
    var lean: CGFloat = 0
    var scale = CGSize(width: 1, height: 1)
    var opacity: CGFloat = 1
    /// Degrees the branch bends under the bird.
    var branchDip: CGFloat = 0
    /// The commit on the branch's upper end: 0 an empty ring, 1 filled, more is bigger.
    var commit: CGFloat = 0
    /// The z's above a sleeping owl: 0 none, 1 full size.
    var doze: CGFloat = 0
    /// How far the z's have floated. Each whole number looks the same: one z has taken the next one's place.
    var dozeDrift: CGFloat = 0

    /// The pose part of the way to `other`; `amount` runs from 0 to 1.
    func blended(with other: OwlPose, amount: CGFloat) -> OwlPose {
        func mix(_ start: CGFloat, _ end: CGFloat) -> CGFloat {
            start + (end - start) * amount
        }
        return OwlPose(
            headTilt: mix(headTilt, other.headTilt),
            headDrop: mix(headDrop, other.headDrop),
            turn: mix(turn, other.turn),
            look: CGPoint(x: mix(look.x, other.look.x), y: mix(look.y, other.look.y)),
            lid: mix(lid, other.lid),
            pupilScale: mix(pupilScale, other.pupilScale),
            wing: mix(wing, other.wing),
            isFlying: other.isFlying,
            lift: CGPoint(x: mix(lift.x, other.lift.x), y: mix(lift.y, other.lift.y)),
            lean: mix(lean, other.lean),
            scale: CGSize(width: mix(scale.width, other.scale.width), height: mix(scale.height, other.scale.height)),
            opacity: mix(opacity, other.opacity),
            branchDip: mix(branchDip, other.branchDip),
            commit: mix(commit, other.commit),
            doze: mix(doze, other.doze),
            dozeDrift: mix(dozeDrift, other.dozeDrift)
        )
    }
}

/// The owl on its branch: a bird perched on a Git branch that forks into two commits.
enum OwlDrawing {
    /// The drawing's size. Everything below is in these units, y down.
    static let size = CGSize(width: 1150, height: 900)
    /// Width over height.
    static let aspect = size.width / size.height

    /// What a part is painted with. A one-colour owl paints `pupil` and `amber` like `ink`, and leaves
    /// `face` empty.
    enum Ink {
        case ink, face, pupil, amber, commit
    }

    struct Part {
        let path: Path
        let ink: Ink
    }

    /// The branch, and the bird drawn over it. The bird is a layer of its own: its face is a hole in
    /// the bird, not in the branch behind it.
    struct Scene {
        let branch: [Part]
        let bird: [Part]
        let birdOpacity: CGFloat
    }

    /// Below this height the owl is drawn simpler: no feet or feather line, bigger eyes, a thicker branch.
    static let detailHeight: CGFloat = 32

    /// - Parameter branchRunsOff: Draws the branch on past the left edge, for the app icon.
    static func scene(_ pose: OwlPose, height: CGFloat, branchRunsOff: Bool = false) -> Scene {
        let isDetailed = height >= detailHeight
        return Scene(
            branch: branch(pose, isDetailed: isDetailed, runsOff: branchRunsOff) + dozing(pose, isDetailed: isDetailed),
            bird: bird(pose, isDetailed: isDetailed),
            birdOpacity: pose.opacity
        )
    }

    // MARK: Parts

    private static let feet = CGPoint(x: 500, y: 718)
    private static let neck = CGPoint(x: 590, y: 430)
    private static let shoulder = CGPoint(x: 400, y: 400)
    private static let commits = [CGPoint(x: 1060, y: 597), CGPoint(x: 969, y: 837)]

    private static let tail = SVGPath
        .parse("M250 660L198 815C190 855 245 852 282 825C320 845 365 805 430 660Z")
    private static let body = SVGPath
        .parse("M380 310C270 380 212 530 205 655L214 688H590C700 660 757 570 750 440L690 350Z")
    /// The belly. A raised wing uncovers the side under it: then the belly reaches the back, so the dark
    /// body isn't taken for a second, folded wing. `open` runs from 0 to 1. On its perch the branch closes
    /// the belly off; in the air `rim` leaves that much of the body below it.
    private static func belly(open: CGFloat, rim: CGFloat) -> Path {
        func mix(_ folded: CGPoint, _ raised: CGPoint) -> CGPoint {
            CGPoint(x: folded.x + (raised.x - folded.x) * open, y: folded.y + (raised.y - folded.y) * open)
        }
        var path = Path()
        path.move(to: CGPoint(x: 490, y: 345))
        path.addCurve(
            to: mix(CGPoint(x: 525, y: 465), CGPoint(x: 345, y: 465)),
            control1: mix(CGPoint(x: 512, y: 395), CGPoint(x: 430, y: 365)),
            control2: mix(CGPoint(x: 525, y: 425), CGPoint(x: 378, y: 405))
        )
        path.addCurve(
            to: mix(CGPoint(x: 384, y: 688 - rim), CGPoint(x: 268, y: 688 - rim)),
            control1: mix(CGPoint(x: 525, y: 550), CGPoint(x: 305, y: 538)),
            control2: mix(CGPoint(x: 470, y: 635), CGPoint(x: 276, y: 615))
        )
        path.addLine(to: CGPoint(x: 580, y: 688 - rim))
        path.addCurve(to: CGPoint(x: 704, y: 430), control1: CGPoint(x: 660, y: 630), control2: CGPoint(x: 712, y: 540))
        path.closeSubpath()
        return path
    }

    private static let featherLine = SVGPath
        .parse("M234 664C315 660 405 610 450 520C435 606 345 672 234 674Z")
    private static let wing = SVGPath
        .parse("M430 335C270 380 215 530 205 655C310 660 420 610 480 490Z")
    private static let toes = SVGPath
        .parse(
            "M420 688C440 655 500 660 499 712C498 735 485 748 468 748C455 748 470 695 420 688Z"
                + "M520 688C540 655 600 660 599 712C598 735 585 748 568 748C555 748 570 695 520 688Z"
        )
    private static let head = SVGPath
        .parse(
            "M365 345C366 240 410 160 482 120C470 88 475 55 497 28C510 60 535 85 568 94"
                + "C650 92 722 125 778 180C810 185 840 178 861 164C862 200 848 232 818 251"
                + "C832 330 800 405 750 452C730 462 705 452 680 450C580 440 440 420 365 345Z"
        )
    private static let face = SVGPath.parse(
        "M455 290C455 220 500 175 560 175C625 175 668 230 672 301C695 270 725 250 755 250"
            + "C785 250 795 270 795 300C795 360 755 415 704 446C640 475 540 440 490 370C465 345 455 320 455 290Z"
    )
    /// Joins the face to the belly. It stays put when the face turns.
    private static let throat = SVGPath.parse("M490 345L704 425L702 470L640 486L523 462C520 425 508 395 490 370Z")
    private static let beak = SVGPath.parse("M610 370L655 345C680 390 655 425 616 429C618 405 615 388 610 370Z")
    private static let shutEyes = SVGPath.parse("M524 300Q566 338 608 306M690 344Q722 378 756 356")

    /// The branch without its commit. Cutting the rings open is slow and the result never changes, so
    /// the two that are drawn over and over are kept.
    private static let plainBranch = emptyBranch(isDetailed: false, start: 74)
    private static let detailedBranch = emptyBranch(isDetailed: true, start: 74)

    private static func ringRadius(isDetailed: Bool) -> CGFloat {
        isDetailed ? 46 : 50
    }

    private static func emptyBranch(isDetailed: Bool, start: Int) -> Path {
        let ring = ringRadius(isDetailed: isDetailed)
        let wood = SVGPath.parse("M\(start) 718H690C790 718 800 597 905 597H1005M640 718C740 718 765 837 850 837H915")
            .strokedPath(StrokeStyle(lineWidth: isDetailed ? 60 : 72, lineCap: .round, lineJoin: .round))
        let rings = circles(radius: ring, at: commits).strokedPath(StrokeStyle(lineWidth: isDetailed ? 36 : 40))
        // The wood's round ends reach into the rings; keep their middles open.
        let holes = circles(radius: ring - (isDetailed ? 18 : 20), at: commits)
        return wood.subtracting(holes).union(rings)
    }

    private static func branch(_ pose: OwlPose, isDetailed: Bool, runsOff: Bool) -> [Part] {
        let empty = runsOff
            ? emptyBranch(isDetailed: isDetailed, start: -400)
            : isDetailed ? detailedBranch : plainBranch
        var parts = [Part(path: empty, ink: .ink)]
        if pose.commit > 0.01 {
            let ring = ringRadius(isDetailed: isDetailed)
            let radius = min(pose.commit, 1) * ring + max(0, pose.commit - 1) * 130 + (pose.commit >= 1 ? 18 : 0)
            parts.append(Part(path: circles(radius: radius, at: [commits[0]]), ink: .commit))
        }
        guard pose.branchDip != 0 else { return parts }
        let dip = turned(pose.branchDip, about: CGPoint(x: 74, y: 718))
        return parts.map { Part(path: $0.path.applying(dip), ink: $0.ink) }
    }

    /// The z's: they appear beside the head, sway up, grow, and are gone at the top.
    private static func dozing(_ pose: OwlPose, isDetailed: Bool) -> [Part] {
        guard pose.doze > 0.01 else { return [] }
        return (0 ..< 2).compactMap { index in
            let way = ((CGFloat(index) + 0.5 + pose.dozeDrift) / 2).truncatingRemainder(dividingBy: 1)
            let size = (80 + 85 * way) * min(way / 0.2, (1 - way) / 0.15, 1) * pose.doze
            guard size > 12 else { return nil }
            let center = CGPoint(x: 1005 + 35 * sin(way * 2 * .pi), y: 440 - 390 * way), half = size / 2
            var letter = Path()
            letter.addLines([
                CGPoint(x: center.x - half * 0.8, y: center.y - half), CGPoint(x: center.x + half * 0.8, y: center.y - half),
                CGPoint(x: center.x - half * 0.8, y: center.y + half), CGPoint(x: center.x + half * 0.8, y: center.y + half),
            ])
            let style = StrokeStyle(lineWidth: size * (isDetailed ? 0.2 : 0.28), lineCap: .round, lineJoin: .round)
            return Part(path: letter.strokedPath(style), ink: .ink)
        }
    }

    private static func bird(_ pose: OwlPose, isDetailed: Bool) -> [Part] {
        let raised = turned(pose.wing, about: shoulder)
        let open = min(max(pose.wing / 40, 0), 1)
        var parts: [Part] = []
        if pose.isFlying {
            let mirrored = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 1140, ty: 80)
            parts.append(Part(path: wing.applying(raised).applying(mirrored), ink: .ink))
        }
        parts += [
            Part(path: tail, ink: .ink),
            Part(path: body, ink: .ink),
            Part(path: belly(open: open, rim: min(max(-pose.lift.y, 0) / 2, 40)), ink: .face),
        ]
        if isDetailed, open < 0.2 {
            parts.append(Part(path: featherLine, ink: .face))
        }
        parts.append(Part(path: wing.applying(raised), ink: .ink))
        parts += headParts(pose, isDetailed: isDetailed)

        func placed(lean: CGFloat) -> CGAffineTransform {
            CGAffineTransform(translationX: -feet.x, y: -feet.y)
                .concatenating(CGAffineTransform(scaleX: pose.scale.width, y: pose.scale.height))
                .concatenating(CGAffineTransform(rotationAngle: lean * .pi / 180))
                .concatenating(CGAffineTransform(translationX: feet.x + pose.lift.x, y: feet.y + pose.lift.y))
        }
        let whole = placed(lean: pose.lean)
        let bird = parts.map { Part(path: $0.path.applying(whole), ink: $0.ink) }
        // The toes keep their grip when the bird leans.
        return isDetailed ? bird + [Part(path: toes.applying(placed(lean: 0)), ink: .amber)] : bird
    }

    private static func headParts(_ pose: OwlPose, isDetailed: Bool) -> [Part] {
        let turn = CGAffineTransform(translationX: pose.turn, y: 0)
        let still = [Part(path: head, ink: .ink), Part(path: throat, ink: .face)]
        var features = [Part(path: face, ink: .face)]
        if pose.lid > 0.75 {
            let style = StrokeStyle(lineWidth: isDetailed ? 26 : 40, lineCap: .round)
            features.append(Part(path: shutEyes.strokedPath(style), ink: .pupil))
        } else {
            var pupils = Path()
            let eyes: [(center: CGPoint, radius: CGFloat)] = isDetailed
                ? [(CGPoint(x: 568, y: 298), 40), (CGPoint(x: 724, y: 348), 34)]
                : [(CGPoint(x: 566, y: 298), 54), (CGPoint(x: 728, y: 346), 46)]
            for eye in eyes {
                let radius = eye.radius * pose.pupilScale, open = radius * (1 - pose.lid)
                pupils.addEllipse(in: CGRect(
                    x: eye.center.x + pose.look.x - radius, y: eye.center.y + pose.look.y - open,
                    width: radius * 2, height: open * 2
                ))
            }
            features.append(Part(path: pupils, ink: .pupil))
        }
        features.append(Part(path: beak, ink: .amber))
        let placed = turned(pose.headTilt, about: neck).concatenating(CGAffineTransform(translationX: 0, y: pose.headDrop))
        return (still + features.map { Part(path: $0.path.applying(turn), ink: $0.ink) })
            .map { Part(path: $0.path.applying(placed), ink: $0.ink) }
    }

    private static func turned(_ degrees: CGFloat, about point: CGPoint) -> CGAffineTransform {
        CGAffineTransform(translationX: -point.x, y: -point.y)
            .concatenating(CGAffineTransform(rotationAngle: degrees * .pi / 180))
            .concatenating(CGAffineTransform(translationX: point.x, y: point.y))
    }

    private static func circles(radius: CGFloat, at centers: [CGPoint]) -> Path {
        var path = Path()
        for center in centers {
            path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
        return path
    }

    // MARK: Painting

    /// Colours for `draw(_:in:colors:)`. Without a `face` colour the face is see-through.
    struct Colors {
        var ink: CGColor
        var face: CGColor?
        var amber: CGColor
        var commit: CGColor
        /// The ink's colour when nil.
        var pupil: CGColor?
    }

    /// Draws into a context in the drawing's units, y down.
    static func draw(_ scene: Scene, in context: CGContext, colors: Colors) {
        func paint(_ part: Part) {
            context.addPath(part.path.cgPath)
            switch part.ink {
            case .ink: context.setFillColor(colors.ink)
            case .pupil: context.setFillColor(colors.pupil ?? colors.ink)
            case .amber: context.setFillColor(colors.amber)
            case .commit: context.setFillColor(colors.commit)
            case .face:
                guard let face = colors.face else {
                    context.saveGState()
                    context.setBlendMode(.clear)
                    context.fillPath()
                    context.restoreGState()
                    return
                }
                context.setFillColor(face)
            }
            context.fillPath()
        }
        scene.branch.forEach(paint)
        guard scene.birdOpacity > 0 else { return }
        context.saveGState()
        context.setAlpha(scene.birdOpacity)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        scene.bird.forEach(paint)
        context.endTransparencyLayer()
        context.restoreGState()
    }
}
