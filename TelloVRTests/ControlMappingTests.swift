import XCTest
@testable import TelloVR

final class ControlMappingTests: XCTestCase {
    private let linear = ControlProfile(deadzone: 0.10, expo: 0, sensitivity: 1, speedScale: 1)

    func testGameTriggersPreset() {
        let layout = LayoutPreset.gameTriggers.layout
        // Left stick up = forward, left stick right = strafe right.
        XCTAssertEqual(RCCommand.from(sticks: StickInput(leftY: 1), profile: linear, layout: layout).commandString, "rc 0 100 0 0")
        XCTAssertEqual(RCCommand.from(sticks: StickInput(leftX: 1), profile: linear, layout: layout).commandString, "rc 100 0 0 0")
        // Right stick right = turn right.
        XCTAssertEqual(RCCommand.from(sticks: StickInput(rightX: 1), profile: linear, layout: layout).commandString, "rc 0 0 0 100")
        // RT climbs, LT descends, both = nothing.
        XCTAssertEqual(RCCommand.from(sticks: StickInput(rightTrigger: 1), profile: linear, layout: layout).throttle, 100)
        XCTAssertEqual(RCCommand.from(sticks: StickInput(leftTrigger: 1), profile: linear, layout: layout).throttle, -100)
        XCTAssertEqual(RCCommand.from(sticks: StickInput(leftTrigger: 1, rightTrigger: 1), profile: linear, layout: layout).throttle, 0)
        // Right stick up/down does nothing in this preset.
        XCTAssertEqual(RCCommand.from(sticks: StickInput(rightY: 1), profile: linear, layout: layout), .neutral)
        XCTAssertTrue(layout.usesTriggersAsAxis)
    }

    func testGameRightStickPreset() {
        let layout = LayoutPreset.gameRightStick.layout
        XCTAssertEqual(RCCommand.from(sticks: StickInput(rightY: 1), profile: linear, layout: layout).throttle, 100)
        XCTAssertEqual(RCCommand.from(sticks: StickInput(rightX: -1), profile: linear, layout: layout).yaw, -100)
        XCTAssertFalse(layout.usesTriggersAsAxis)
        XCTAssertEqual(layout.action(for: .lt), .snapLeft)
    }

    func testMode2PresetMatchesLegacyMapping() {
        let sticks = StickInput(leftX: 0.5, leftY: -0.7, rightX: 0.3, rightY: 0.9)
        XCTAssertEqual(RCCommand.from(sticks: sticks, profile: linear, layout: LayoutPreset.mode2.layout),
                       RCCommand.from(sticks: sticks, profile: linear))
    }

    func testMode1Preset() {
        let layout = LayoutPreset.mode1.layout
        XCTAssertEqual(RCCommand.from(sticks: StickInput(leftY: 1), profile: linear, layout: layout).pitch, 100)
        XCTAssertEqual(RCCommand.from(sticks: StickInput(rightY: 1), profile: linear, layout: layout).throttle, 100)
        XCTAssertEqual(RCCommand.from(sticks: StickInput(rightX: 1), profile: linear, layout: layout).roll, 100)
        XCTAssertEqual(RCCommand.from(sticks: StickInput(leftX: 1), profile: linear, layout: layout).yaw, 100)
    }

    func testInvertedAxis() {
        var layout = LayoutPreset.gameTriggers.layout
        layout.forward.inverted = true
        XCTAssertEqual(RCCommand.from(sticks: StickInput(leftY: 1), profile: linear, layout: layout).pitch, -100)
    }

    func testDefaultButtons() {
        let layout = LayoutPreset.gameTriggers.layout
        XCTAssertEqual(layout.action(for: .a), .takeOff)
        XCTAssertEqual(layout.action(for: .b), .land)
        XCTAssertEqual(layout.action(for: .y), .toggleVR)
        XCTAssertEqual(layout.action(for: .lb), .speedSlow)
        XCTAssertEqual(layout.action(for: .rb), .speedNormal)
        XCTAssertEqual(layout.action(for: .share), .record)
        XCTAssertEqual(layout.action(for: .r3), .recenterView)
        XCTAssertNil(layout.button(for: .flipForward)) // flips not bound by default
    }

    func testAssignMovesActionOffOtherButtons() {
        var layout = LayoutPreset.gameTriggers.layout
        layout.assign(.takeOff, to: .x)
        XCTAssertEqual(layout.action(for: .x), .takeOff)
        XCTAssertEqual(layout.action(for: .a), FlightAction.none)
        XCTAssertEqual(layout.button(for: .takeOff), .x)
        layout.assign(.land, to: .view) // View is fixed and can't be assigned
        XCTAssertEqual(layout.action(for: .view), FlightAction.none)
    }

    func testLayoutRoundTripsThroughJSON() throws {
        var layout = LayoutPreset.mode1.layout
        layout.assign(.flipLeft, to: .dpadDown)
        layout.turn.inverted = true
        let data = try JSONEncoder().encode(layout)
        XCTAssertEqual(try JSONDecoder().decode(ControlLayout.self, from: data), layout)
        XCTAssertEqual(LayoutPreset.matching(LayoutPreset.mode2.layout), .mode2)
        XCTAssertNil(LayoutPreset.matching(layout))
    }
}

final class MotionSmootherTests: XCTestCase {
    func testRampsUpOverRampTime() {
        var s = MotionSmoother(rampTime: 0.5)
        let full = RCCommand(roll: 0, pitch: 100, throttle: 0, yaw: 0)
        XCTAssertEqual(s.step(toward: full, dt: 0.05).pitch, 10)  // 100 per 0.5 s = 10 per 50 ms
        for _ in 0..<8 { _ = s.step(toward: full, dt: 0.05) }
        XCTAssertEqual(s.output.pitch, 90)
        XCTAssertEqual(s.step(toward: full, dt: 0.05).pitch, 100)
        XCTAssertEqual(s.step(toward: full, dt: 0.05).pitch, 100) // no overshoot
    }

    func testRampsDownToo() {
        var s = MotionSmoother(rampTime: 0.5)
        _ = s.step(toward: RCCommand(roll: -40, pitch: 0, throttle: 0, yaw: 0), dt: 1)
        XCTAssertEqual(s.output.roll, -40)
        XCTAssertEqual(s.step(toward: .neutral, dt: 0.05).roll, -30)
    }

    func testZeroRampTimeIsInstant() {
        var s = MotionSmoother(rampTime: 0)
        let t = RCCommand(roll: 10, pitch: -20, throttle: 30, yaw: -40)
        XCTAssertEqual(s.step(toward: t, dt: 0.05), t)
    }

    func testResetGoesToNeutral() {
        var s = MotionSmoother(rampTime: 0.1)
        _ = s.step(toward: RCCommand(roll: 50, pitch: 50, throttle: 50, yaw: 50), dt: 1)
        s.reset()
        XCTAssertEqual(s.output, .neutral)
    }

    func testFlickDetector() {
        var f = FlickDetector()
        XCTAssertEqual(f.update(0.5), 0)
        XCTAssertEqual(f.update(0.8), 1)
        XCTAssertEqual(f.update(1.0), 0)   // still held: no repeat
        XCTAssertEqual(f.update(0.5), 0)   // not back to centre yet
        XCTAssertEqual(f.update(0.1), 0)   // re-armed
        XCTAssertEqual(f.update(-0.9), -1)
    }
}

final class SnapTurnRunnerTests: XCTestCase {
    func testFadesThenTurnsUntilAngleThenSettles() {
        var s = SnapTurnRunner(direction: 1, angle: 45, start: 0, fadeTime: 0.16)
        XCTAssertEqual(s.step(time: 0.05, droneYaw: 10), .neutral)          // still fading out
        XCTAssertEqual(s.step(time: 0.20, droneYaw: 10).yaw, SnapTurnRunner.turnRate)
        XCTAssertEqual(s.phase, .turning)
        XCTAssertEqual(s.step(time: 0.40, droneYaw: 30).yaw, SnapTurnRunner.turnRate)
        XCTAssertEqual(s.step(time: 0.60, droneYaw: 50), .neutral)          // 40° ≥ 45 − 6 → stop
        XCTAssertEqual(s.phase, .settling)
        _ = s.step(time: 0.80, droneYaw: 52)
        XCTAssertEqual(s.phase, .done)
    }

    func testLeftTurnAcrossWrapAndNoFade() {
        var s = SnapTurnRunner(direction: -1, angle: 30, start: 0, fadeTime: 0)
        XCTAssertEqual(s.step(time: 0.0, droneYaw: -170).yaw, -SnapTurnRunner.turnRate)
        // −170 → 170 crosses the ±180 wrap: that's 20°, not 340°, so it keeps turning (20 < 30 − 6).
        XCTAssertEqual(s.step(time: 0.2, droneYaw: 170).yaw, -SnapTurnRunner.turnRate)
        XCTAssertEqual(s.yaw.total, -20, accuracy: 1e-9)
        // 160 → 30° total ≥ 24 → stop.
        XCTAssertEqual(s.step(time: 0.4, droneYaw: 160), .neutral)
        XCTAssertEqual(s.phase, .settling)
    }

    func testGivesUpWithoutTelemetry() {
        var s = SnapTurnRunner(direction: 1, angle: 45, start: 0, fadeTime: 0)
        XCTAssertEqual(s.step(time: 0.0, droneYaw: nil).yaw, SnapTurnRunner.turnRate)
        XCTAssertEqual(s.step(time: s.turnTimeout + 0.1, droneYaw: nil), .neutral)
        XCTAssertEqual(s.phase, .settling)
    }

    func testNoIMUErrorDetection() {
        XCTAssertTrue(PositionHoldIssue.isNoIMUError("error No valid imu"))
        XCTAssertFalse(PositionHoldIssue.isNoIMUError("error Not joystick"))
        XCTAssertEqual(PositionHoldIssue.evaluate(flying: true, tof: 100, brightness: 0.5, droneReportedNoIMU: true), .noValidIMU)
        XCTAssertNil(PositionHoldIssue.evaluate(flying: false, tof: 100, brightness: 0.5, droneReportedNoIMU: true))
    }
}
