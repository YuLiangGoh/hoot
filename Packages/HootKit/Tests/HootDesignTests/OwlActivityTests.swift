import AppKit
@testable import HootDesign
import SwiftUI
import XCTest

/// The owl: each state has its own pose, and each activity moves the way it says.
final class OwlActivityTests: XCTestCase {
    private func poses(_ activity: OwlActivity) -> [OwlPose] {
        stride(from: 0.0, to: activity.period * 2, by: 0.01).map { OwlPose.at($0, for: activity) }
    }

    func testPupilsStayInTheFaceAndBlinksStayBrief() {
        for activity in OwlActivity.allCases {
            let poses = poses(activity)
            for pose in poses {
                XCTAssert((-16 ... 8).contains(pose.look.x) && (-16 ... 16).contains(pose.look.y), "\(activity)")
                XCTAssert((0 ... 1).contains(pose.lid), "\(activity)")
                XCTAssertLessThan(pose.commit, 1.2, "\(activity): a bigger commit is cut off at the edge")
            }
            let shut = poses.filter { $0.lid > 0.75 }.count
            XCTAssertLessThan(Double(shut) / Double(poses.count), 0.1, "\(activity): the eyes are mostly open")
        }
        for state in OwlState.allCases {
            let look = state.pose.look
            XCTAssert((-16 ... 8).contains(look.x) && (-16 ... 16).contains(look.y), "\(state)")
        }
    }

    func testEachActivityShowsWhatItDoes() throws {
        let height = OwlDrawing.size.height
        let push = poses(.push), pull = poses(.pull)
        XCTAssertEqual(push[0].lift, .zero, "push starts on the branch")
        XCTAssert(push.contains { $0.lift.y < -height && $0.opacity > 0 && $0.isFlying }, "push flies out of the picture")
        XCTAssertLessThan(pull[0].lift.y, -850, "pull starts out of sight: the tail ends at 850")
        XCTAssertEqual(try XCTUnwrap(pull.dropFirst(170).first).lift, .zero, "pull ends on the branch")
        XCTAssert(pull.contains { $0.branchDip > 1 }, "the branch dips under it")
        XCTAssert(poses(.fetch).contains { $0.turn < -40 } && poses(.fetch).contains { $0.headTilt > 8 }, "fetch looks both ways")
        XCTAssert(poses(.commit).contains { $0.commit > 1 } && poses(.commit).contains { $0.commit == 0 }, "a commit appears")
        XCTAssert(poses(.discard).contains { $0.turn < -30 } && poses(.discard).contains { $0.headTilt > 5 }, "discard shakes")
        XCTAssertEqual(OwlPose.still(for: .pull), OwlState.pull.pose, "Reduce Motion holds the state's pose")
        XCTAssertEqual(OwlPose.still(for: .fetch), OwlPose())
    }

    /// Nothing jumps, not even where an animation starts over, unless the bird is out of sight.
    func testAnimationsAreContinuous() {
        let height = OwlDrawing.size.height
        func isHidden(_ pose: OwlPose) -> Bool {
            pose.opacity < 0.05 || pose.lift.y < -height
        }
        for activity in OwlActivity.allCases {
            let poses = poses(activity)
            for (index, pair) in zip(poses, poses.dropFirst()).enumerated() where !isHidden(pair.0) && !isHidden(pair.1) {
                let (before, after) = pair
                XCTAssertLessThan(abs(before.lift.y - after.lift.y), 40, "\(activity) at \(index)")
                XCTAssertLessThan(abs(before.headTilt - after.headTilt), 3, "\(activity) at \(index)")
                XCTAssertLessThan(abs(before.turn - after.turn), 12, "\(activity) at \(index)")
                XCTAssertLessThan(abs(before.commit - after.commit), 0.2, "\(activity) at \(index)")
            }
        }
    }

    /// Each state can be told from the others in one colour, at the menu bar's size.
    @MainActor
    func testStatesLookDifferentInOneColour() throws {
        func pixels(_ state: OwlState) throws -> [Bool] {
            let rep = try XCTUnwrap(NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 52, pixelsHigh: 40, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            ))
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            OwlIcon.menuBarImage(state).draw(in: NSRect(x: 0, y: 0, width: 52, height: 40))
            return (0 ..< 40).flatMap { y in (0 ..< 52).map { x in (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 } }
        }
        for (index, state) in OwlState.allCases.enumerated() {
            for other in OwlState.allCases.dropFirst(index + 1) {
                let changed = try zip(pixels(state), pixels(other)).count { $0 != $1 }
                XCTAssertGreaterThan(changed, 50, "\(state) and \(other)")
            }
        }
    }

    @MainActor
    func testMenuBarImages() {
        let width = OwlIcon.menuBarImage(.awake).size.width
        for state in OwlState.allCases {
            let image = OwlIcon.menuBarImage(state)
            XCTAssertEqual(image.isTemplate, state != .error, "macOS tints every state but the error's red commit")
            XCTAssertEqual(image.size.width, width, "the menu bar item never changes width")
            XCTAssertEqual(image.accessibilityDescription, state.accessibilityLabel)
        }
        func frame(_ activity: OwlActivity, _ time: TimeInterval) -> NSImage {
            var stage = OwlStage(.awake)
            stage.show(.awake, activity: activity, at: 0)
            return OwlIcon.menuBarImage(stage, at: time)
        }
        let pull = (0 ..< 36).map { frame(.pull, Double($0) / 15) }
        XCTAssert(pull.allSatisfy { $0.isTemplate && $0.size.width == width })
        XCTAssertNotEqual(pull[0].tiffRepresentation, pull[10].tiffRepresentation, "it moves")
    }

    /// The error owl isn't a template, so it has to follow the menu bar's appearance itself.
    @MainActor
    func testErrorOwlFollowsTheMenuBarsAppearance() throws {
        func inkBrightness(_ name: NSAppearance.Name) throws -> CGFloat {
            var rep: NSBitmapImageRep?
            try XCTUnwrap(NSAppearance(named: name)).performAsCurrentDrawingAppearance {
                rep = OwlIcon.menuBarImage(.error, height: 180).tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))
            }
            let image = try XCTUnwrap(rep)
            // The middle of the branch, left of the bird.
            let color = try XCTUnwrap(image.colorAt(x: image.pixelsWide * 130 / 1150, y: image.pixelsHigh * 718 / 900))
            XCTAssertEqual(color.alphaComponent, 1, accuracy: 0.01)
            return try XCTUnwrap(color.usingColorSpace(.sRGB)).brightnessComponent
        }
        XCTAssertLessThan(try inkBrightness(.aqua), 0.1)
        XCTAssertGreaterThan(try inkBrightness(.darkAqua), 0.9)
    }

    // MARK: Pictures for review, only with HOOT_SNAPSHOT_DIR set

    private func directory(_ name: String = "") throws -> URL? {
        guard let path = ProcessInfo.processInfo.environment["HOOT_SNAPSHOT_DIR"] else { return nil }
        let dir = URL(fileURLWithPath: path).appendingPathComponent(name)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @MainActor
    private func write(_ view: some View, to url: URL) throws {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let tiff = try XCTUnwrap(renderer.nsImage?.tiffRepresentation)
        try XCTUnwrap(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])).write(to: url)
    }

    /// Every state large, at header size and in the menu bar, Light and Dark.
    @MainActor
    func testRenderStates() throws {
        guard let dir = try directory() else { return }
        let sheet = VStack(spacing: 0) {
            ForEach([ColorScheme.light, .dark], id: \.self) { scheme in
                HStack(spacing: 24) {
                    ForEach(OwlState.allCases, id: \.self) { state in
                        VStack(spacing: 14) {
                            OwlIcon(state, height: 130)
                            OwlIcon(state, height: 26)
                            Image(nsImage: OwlIcon.menuBarImage(state)).renderingMode(state == .error ? .original : .template)
                            OwlIcon(state, height: 14)
                            Text(state.rawValue).font(.system(size: 12))
                        }
                    }
                }
                .padding(20)
                .foregroundStyle(scheme == .dark ? Color.white : .black)
                .background(scheme == .dark ? Color(white: 0.13) : .white)
                .environment(\.colorScheme, scheme)
            }
        }
        try write(sheet, to: dir.appendingPathComponent("OwlStates.png"))
    }

    /// A filmstrip of each activity.
    @MainActor
    func testRenderFilmstrip() throws {
        guard let dir = try directory() else { return }
        let strip = VStack(alignment: .leading, spacing: 10) {
            ForEach(OwlActivity.allCases, id: \.self) { activity in
                HStack(spacing: 6) {
                    Text(String(describing: activity)).font(.system(size: 13, weight: .semibold)).frame(
                        width: 64,
                        alignment: .leading
                    )
                    ForEach(0 ..< 14, id: \.self) { frame in
                        OwlCanvas(pose: OwlPose.at(Double(frame) / 14 * activity.period, for: activity), height: 60)
                            .background(Color(white: 0.96))
                            .clipped()
                    }
                }
            }
        }
        .padding(16)
        .background(Color.white)
        .foregroundStyle(.black)
        try write(strip, to: dir.appendingPathComponent("OwlActivity.png"))
    }

    @MainActor
    private func writeGIF(_ frames: [some View], every delay: TimeInterval, scale: CGFloat, to url: URL) throws {
        let type = "com.compuserve.gif" as CFString
        let file = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type, frames.count, nil))
        let loop = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]]
        CGImageDestinationSetProperties(file, loop as CFDictionary)
        let properties = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]]
        for frame in frames {
            let renderer = ImageRenderer(content: frame)
            renderer.scale = scale
            try CGImageDestinationAddImage(file, XCTUnwrap(renderer.cgImage), properties as CFDictionary)
        }
        XCTAssert(CGImageDestinationFinalize(file))
    }

    /// Every movement as one animated picture.
    @MainActor
    func testRenderMovements() throws {
        guard let dir = try directory() else { return }
        let frames = (0 ..< 144).map { index in
            OwlGalleryFrame(time: Double(index) / 12, columns: 5).padding(20).background(Color.white)
                .environment(\.colorScheme, .light)
        }
        try writeGIF(frames, every: 1.0 / 12, scale: 2, to: dir.appendingPathComponent("OwlMovements.gif"))
    }

    private struct ReadmeOwl {
        let state: OwlState
        let gesture: OwlGesture
        let label: String
    }

    /// The README's picture of the five states: each owl makes one of its idle movements, then rests.
    @MainActor
    func testRenderReadmeOwl() throws {
        guard let dir = try directory() else { return }
        let owls = [
            ReadmeOwl(state: .asleep, gesture: .breathe, label: "All clean"), ReadmeOwl(
                state: .awake,
                gesture: .lookAround,
                label: "Changes"
            ), ReadmeOwl(state: .push, gesture: .flutter, label: "To push"),
            ReadmeOwl(state: .pull, gesture: .peer, label: "To pull"), ReadmeOwl(
                state: .error,
                gesture: .shiver,
                label: "Needs attention"
            ),
        ]
        let frames = (0 ..< 60).map { index in
            HStack(spacing: 8) {
                ForEach(owls, id: \.label) { owl in
                    VStack(spacing: 8) {
                        OwlCanvas(
                            pose: owl.gesture.pose(at: Double(index) / 15, on: owl.state.pose), height: 66,
                            commit: owl.state == .error ? Color(red: 1, green: 0.42, blue: 0.4) : nil
                        )
                        Text(owl.label).font(.system(size: 13, weight: .medium)).opacity(0.75)
                    }
                    .frame(width: 118)
                }
            }
            .foregroundStyle(.white)
            .frame(width: 640, height: 132)
            .background(Color(red: 0.08, green: 0.13, blue: 0.25))
        }
        try writeGIF(frames, every: 1.0 / 15, scale: 2, to: dir.appendingPathComponent("owl.gif"))
    }
}
