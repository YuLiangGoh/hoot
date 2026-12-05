import AppKit
@testable import HootDesign
import SwiftUI
import XCTest

/// The owl that replaces the spinner: each activity moves the way it says, and stays inside the drawing.
final class OwlActivityTests: XCTestCase {
    private let frames = stride(from: 0.0, to: 6.0, by: 0.01).map { $0 + 1_000_000 }

    func testPupilsStayInsideTheEyesAndBlinksStayBrief() {
        for activity in OwlActivity.allCases {
            let poses = frames.map { OwlPose.at($0, for: activity) }
            for pose in poses {
                // Ring radius 2.6, pupil radius 1.1, half the stroke: room for 0.85.
                XCTAssertLessThanOrEqual(hypot(pose.look.x, pose.look.y), 0.85, "\(activity)")
                XCTAssert((0 ... 1).contains(pose.lid), "\(activity)")
            }
            let shut = poses.filter { $0.lid > 0.75 }.count
            XCTAssertLessThan(Double(shut) / Double(poses.count), 0.1, "\(activity): the eyes are mostly open")
        }
    }

    func testEachActivityShowsWhatItDoes() {
        func poses(_ activity: OwlActivity) -> [OwlPose] {
            frames.map { OwlPose.at($0, for: activity) }
        }
        XCTAssert(poses(.pull).allSatisfy { $0.look.y > 0 && $0.arrowOffset >= 0 }, "pull looks and moves down")
        XCTAssert(poses(.push).allSatisfy { $0.look.y < 0 && $0.arrowOffset <= 0 }, "push looks and moves up")
        XCTAssert(poses(.fetch).contains { $0.look.x < -0.5 } && poses(.fetch).contains { $0.look.x > 0.5 }, "fetch scans")
        XCTAssert(poses(.commit).contains { $0.nod > 0.5 }, "commit nods")
        XCTAssert(poses(.discard).contains { $0.look.x < -0.5 } && poses(.discard).contains { $0.look.x > 0.5 }, "discard shakes")
        XCTAssertEqual(OwlPose.still(for: .pull).look.y, 0.8, "Reduce Motion still looks down for pull")
        XCTAssertEqual(OwlPose.still(for: .fetch), OwlPose())
    }

    /// The menu bar frames: template images (macOS tints them for the bar), as wide as the arrow needs, and
    /// moving. With HOOT_OWL_FRAMES set, 36 frames of pull, push and commit at 15 fps, as the menu bar shows them.
    @MainActor
    func testMenuBarFrames() throws {
        let pull = (0 ..< 36).map { OwlIcon.menuBarImage(.pull, at: 1_000_000 + Double($0) / 15) }
        XCTAssert(pull.allSatisfy(\.isTemplate))
        XCTAssertEqual(pull[0].size, NSSize(width: 24, height: 18))
        XCTAssertEqual(OwlIcon.menuBarImage(.commit, at: 0).size, NSSize(width: 18, height: 18))
        XCTAssertNotEqual(pull[0].tiffRepresentation, pull[5].tiffRepresentation, "the arrow moves")

        guard let dir = ProcessInfo.processInfo.environment["HOOT_OWL_FRAMES"].map({ URL(fileURLWithPath: $0) }) else { return }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for frame in 0 ..< 36 {
            let time = 1_000_000 + Double(frame) / 15
            let strip = NSImage(size: NSSize(width: 8 + 3 * 34, height: 26), flipped: false) { rect in
                NSColor.black.withAlphaComponent(0.04).setFill()
                rect.fill()
                for (index, activity) in [OwlActivity.pull, .push, .commit].enumerated() {
                    let image = OwlIcon.menuBarImage(activity, at: time)
                    image.draw(in: NSRect(x: 8 + CGFloat(index) * 34, y: 4, width: image.size.width, height: 18))
                }
                return true
            }
            let rep = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(strip.tiffRepresentation)))
            try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                .write(to: dir.appendingPathComponent(String(format: "menubar-%03d.png", frame)))
        }
    }

    /// Frames of every activity side by side, at 25 fps over 2.4 s, for an animated GIF. Only with HOOT_OWL_FRAMES set.
    @MainActor
    func testRenderAnimationFrames() throws {
        guard let dir = ProcessInfo.processInfo.environment["HOOT_OWL_FRAMES"].map({ URL(fileURLWithPath: $0) }) else { return }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let labels: [OwlActivity: String] = [
            .working: "Checking", .fetch: "Fetching", .pull: "Pulling",
            .push: "Pushing", .commit: "Committing", .discard: "Discarding",
        ]
        for frame in 0 ..< 60 {
            let time = Double(frame) * 0.04
            let grid = HStack(spacing: 22) {
                ForEach(OwlActivity.allCases, id: \.self) { activity in
                    VStack(spacing: 10) {
                        self.posed(activity, time: time, height: 56, color: .black)
                            .frame(width: 76, height: 60)
                        HStack(spacing: 5) {
                            self.posed(activity, time: time, height: 13, color: .white)
                            Text("\(labels[activity] ?? "")…").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                        .background(Color(red: 0.165, green: 0.4, blue: 0.79), in: Capsule())
                    }
                    .frame(width: 112)
                }
            }
            .padding(20)
            .background(Color.white)
            let renderer = ImageRenderer(content: grid)
            renderer.scale = 2
            let tiff = try XCTUnwrap(renderer.nsImage?.tiffRepresentation)
            try XCTUnwrap(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
                .write(to: dir.appendingPathComponent(String(format: "f%03d.png", frame)))
        }
    }

    private nonisolated func posed(_ activity: OwlActivity, time: Double, height: CGFloat, color: Color) -> some View {
        Canvas { context, size in
            context.scaleBy(x: size.height / 18, y: size.height / 18)
            let style = StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
            for part in OwlDrawing.parts(pose: OwlPose.at(time, for: activity), arrow: activity.arrow) {
                if part.style == .stroke {
                    context.stroke(part.path, with: .color(color), style: style)
                } else {
                    context.fill(part.path, with: .color(color))
                }
            }
        }
        .frame(width: height * (activity.arrow?.unitWidth ?? 18) / 18, height: height)
    }

    /// A filmstrip of each activity, for review. Only with HOOT_SNAPSHOT_DIR set.
    @MainActor
    func testRenderFilmstrip() throws {
        guard let dir = ProcessInfo.processInfo.environment["HOOT_SNAPSHOT_DIR"].map({ URL(fileURLWithPath: $0) }) else { return }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let times = stride(from: 0.0, through: 2.4, by: 0.15).map(\.self)
        let strip = VStack(alignment: .leading, spacing: 14) {
            ForEach(OwlActivity.allCases, id: \.self) { activity in
                HStack(spacing: 10) {
                    Text(String(describing: activity)).font(.system(size: 13, weight: .semibold)).frame(
                        width: 70,
                        alignment: .leading
                    )
                    ForEach(times, id: \.self) { time in
                        Canvas { context, size in
                            context.scaleBy(x: size.height / 18, y: size.height / 18)
                            let style = StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                            for part in OwlDrawing.parts(pose: OwlPose.at(time, for: activity), arrow: activity.arrow) {
                                if part.style == .stroke {
                                    context.stroke(part.path, with: .color(.black), style: style)
                                } else {
                                    context.fill(part.path, with: .color(.black))
                                }
                            }
                        }
                        .frame(width: 36 * (activity.arrow?.unitWidth ?? 18) / 18, height: 36)
                    }
                }
            }
        }
        .padding(16)
        .background(Color.white)
        let renderer = ImageRenderer(content: strip)
        renderer.scale = 2
        let tiff = try XCTUnwrap(renderer.nsImage?.tiffRepresentation)
        try XCTUnwrap(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
            .write(to: dir.appendingPathComponent("OwlActivity.png"))
    }
}
