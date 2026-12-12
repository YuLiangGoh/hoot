@testable import HootDesign
import XCTest

/// What the owl does when: acts play to their end, however quick Git was.
final class OwlStageTests: XCTestCase {
    /// Steps a stage through time, as the menu bar's timer does, and lists what it acted out.
    private func play(_ stage: inout OwlStage, from start: Double, to end: Double) -> [OwlActivity] {
        var acts: [OwlActivity] = []
        for time in stride(from: start, through: end, by: 0.05) {
            stage.advance(to: time)
            if let activity = stage.activity, acts.last != activity {
                acts.append(activity)
            }
        }
        return acts
    }

    func testAQuickPullStillLands() {
        var stage = OwlStage(.pull)
        stage.show(.pull, activity: .pull, at: 10)
        stage.show(.awake, activity: nil, at: 10.1)
        XCTAssertEqual(stage.activity, .pull, "the owl is still in the air")
        stage.advance(to: 11.5)
        XCTAssertEqual(stage.activity, .pull)
        stage.advance(to: 11.7)
        XCTAssertNil(stage.activity, "landed")
        stage.advance(to: 12.1)
        XCTAssertFalse(stage.isMoving)
        XCTAssertEqual(stage.pose(at: 13), OwlState.awake.pose)
    }

    func testAQuickCommitAndPushShowsBoth() {
        var stage = OwlStage(.awake)
        stage.show(.awake, activity: .commit, at: 0)
        stage.show(.push, activity: .push, at: 0.1)
        stage.show(.asleep, activity: nil, at: 0.2)
        XCTAssertEqual(play(&stage, from: 0.2, to: 10), [.commit, .push])
        XCTAssertFalse(stage.isMoving)
        XCTAssertEqual(stage.pose(at: 10), OwlState.asleep.pose)
    }

    func testALongActionRepeatsUntilItEnds() {
        var stage = OwlStage(.push)
        stage.show(.push, activity: .push, at: 0)
        XCTAssertEqual(play(&stage, from: 0, to: 60), [.push])
        XCTAssertNil(stage.nextChange)
        stage.show(.awake, activity: nil, at: 60)
        XCTAssertLessThanOrEqual(stage.nextChange ?? .infinity, 60 + OwlActivity.push.period)
    }

    func testRepeatedActionsDontPileUp() {
        var stage = OwlStage(.awake)
        for index in 0 ..< 10 {
            stage.show(.awake, activity: .discard, at: Double(index) * 0.05)
            stage.show(.awake, activity: nil, at: Double(index) * 0.05 + 0.02)
        }
        XCTAssertEqual(play(&stage, from: 0.5, to: 2), [.discard])
        XCTAssertFalse(stage.isMoving)
    }

    func testAnErrorCutsTheActShort() {
        var stage = OwlStage(.push)
        stage.show(.push, activity: .push, at: 0)
        stage.show(.error, activity: nil, at: 0.3)
        XCTAssertNil(stage.activity)
        XCTAssertTrue(stage.showsError)
        stage.advance(to: 0.3 + OwlStage.settleDuration)
        XCTAssertFalse(stage.isMoving)
    }

    func testStateChangesSettleOnce() {
        var stage = OwlStage(.asleep)
        stage.show(.push, activity: nil, at: 5)
        XCTAssertEqual(stage.pose(at: 5), OwlState.asleep.pose)
        XCTAssertEqual(stage.pose(at: 5 + OwlStage.settleDuration), OwlState.push.pose)
        let before = stage
        stage.show(.push, activity: nil, at: 5.1)
        XCTAssertEqual(stage, before, "an unrelated change leaves it alone")
        XCTAssertLessThan(OwlStage.settleDuration, 0.4)
    }

    func testCheersOnlyWhenAnActionLeavesEverythingClean() {
        var stage = OwlStage(.awake)
        stage.show(.asleep, activity: nil, at: 0)
        stage.advance(to: 1)
        XCTAssertEqual(stage.pose(at: 1.4).lift, .zero, "no action, no cheer: it just dozes off")
        stage.advance(to: 4.5)
        XCTAssertFalse(stage.isMoving)
        stage.show(.asleep, activity: .pull, at: 5)
        stage.show(.asleep, activity: nil, at: 5.1)
        stage.advance(to: 7)
        XCTAssertNil(stage.activity)
        XCTAssertTrue(stage.isMoving)
        XCTAssertGreaterThan((0 ..< 30).map { -stage.pose(at: 7 + Double($0) * 0.05).lift.y }.max() ?? 0, 100)
    }

    func testGesturesStartAndEndInTheState() {
        for state in OwlState.allCases {
            for gesture in OwlGesture.idle(in: state) {
                var stage = OwlStage(state)
                stage.play(gesture, at: 1)
                XCTAssertTrue(stage.isMoving && stage.isFidgeting)
                stage.advance(to: 1 + gesture.duration)
                XCTAssertFalse(stage.isMoving, "\(gesture) plays once")
                let poses = stride(from: 0, through: gesture.duration, by: 0.01).map { gesture.pose(at: $0, on: state.pose) }
                XCTAssert(poses.contains { $0 != state.pose }, "\(gesture) moves")
                for pose in poses {
                    XCTAssert((-16 ... 8).contains(pose.look.x) && (-16 ... 16).contains(pose.look.y), "\(gesture)")
                    XCTAssert((0 ... 1).contains(pose.lid), "\(gesture)")
                    XCTAssertLessThan(pose.commit, 1.2, "\(gesture): a bigger commit is cut off at the edge")
                }
                for (before, after) in zip(poses, poses.dropFirst()) {
                    XCTAssertLessThan(abs(before.headTilt - after.headTilt), 3, "\(gesture)")
                    XCTAssertLessThan(abs(before.turn - after.turn), 12, "\(gesture)")
                    XCTAssertLessThan(abs(before.lift.y - after.lift.y), 40, "\(gesture)")
                    XCTAssertLessThan(abs(before.wing - after.wing), 14, "\(gesture)")
                }
            }
        }
    }

    /// Only a sleeping owl has z's: they'd say the wrong thing about commits waiting to be pulled.
    func testOnlyTheSleepingOwlHasZs() {
        for state in OwlState.allCases {
            XCTAssertEqual(state.pose.doze, state == .asleep ? 1 : 0, "\(state)")
        }
        // Whole steps look the same, so the z's don't jump when a breath ends.
        for height in [20.0, 60] {
            var floated = OwlState.asleep.pose
            floated.dozeDrift = 2
            let before = OwlDrawing.scene(OwlState.asleep.pose, height: height).branch.map(\.path.boundingRect)
            let after = OwlDrawing.scene(floated, height: height).branch.map(\.path.boundingRect)
            XCTAssertEqual(before.count, after.count)
            for rect in before {
                XCTAssert(after.contains { abs($0.midY - rect.midY) < 0.1 && abs($0.width - rect.width) < 0.1 })
            }
        }
    }

    func testZsKeepFloatingWhileItSleeps() {
        var stage = OwlStage(.asleep)
        XCTAssertTrue(stage.isDozing)
        func zs() -> [CGFloat] {
            OwlDrawing.scene(stage.pose(at: 0), height: 20).branch.dropFirst().map(\.path.boundingRect.midY)
        }
        var seen: [[CGFloat]] = [zs()]
        for _ in 0 ..< 2 {
            stage.driftZs()
            XCTAssertFalse(seen.contains(zs()), "each step moves them")
            seen.append(zs())
        }
        // Other movements start and end where the z's are.
        stage.play(.breathe, at: 1)
        XCTAssertFalse(stage.isDozing)
        stage.advance(to: 1 + OwlGesture.breathe.duration)
        XCTAssertFalse(stage.isMoving)
        stage.show(.awake, activity: nil, at: 10)
        stage.advance(to: 11)
        stage.driftZs()
        XCTAssertEqual(stage.pose(at: 12), OwlState.awake.pose)
    }

    /// Under a raised wing there's belly, not a dark shape that looks like a second wing.
    func testARaisedWingShowsTheBelly() {
        let side = CGPoint(x: 380, y: 600)
        func isBelly(_ pose: OwlPose) -> Bool {
            OwlDrawing.scene(pose, height: 60).bird.last { $0.path.contains(side) }?.ink == .face
        }
        XCTAssertFalse(isBelly(OwlPose()), "the folded wing covers it")
        XCTAssertTrue(isBelly(OwlPose(wing: 60)))
        XCTAssertTrue(isBelly(OwlState.push.pose))
    }

    func testIdleMovementsNeverInterrupt() {
        var stage = OwlStage(.awake)
        stage.show(.awake, activity: .push, at: 0)
        stage.fidget(at: 0.5)
        XCTAssertEqual(stage.activity, .push)
    }
}
