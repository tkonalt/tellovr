import XCTest
@testable import TelloVR

final class RCCommandTests: XCTestCase {
    private let linear = ControlProfile(deadzone: 0.10, expo: 0, sensitivity: 1, speedScale: 1)

    func testNeutralFormatting() {
        XCTAssertEqual(RCCommand.neutral.commandString, "rc 0 0 0 0")
        XCTAssertTrue(RCCommand.neutral.isNeutral)
    }

    func testFormattingOrderIsRollPitchThrottleYaw() {
        let rc = RCCommand(roll: 1, pitch: -2, throttle: 3, yaw: -4)
        XCTAssertEqual(rc.commandString, "rc 1 -2 3 -4")
    }

    func testValuesAreClamped() {
        let rc = RCCommand(roll: 150, pitch: -150, throttle: 101, yaw: -999)
        XCTAssertEqual(rc.commandString, "rc 100 -100 100 -100")
    }

    func testMode2LeftStickIsThrottleAndYaw() {
        let up = RCCommand.from(sticks: StickInput(leftX: 0, leftY: 1, rightX: 0, rightY: 0), profile: linear)
        XCTAssertEqual(up.commandString, "rc 0 0 100 0")
        let yawLeft = RCCommand.from(sticks: StickInput(leftX: -1, leftY: 0, rightX: 0, rightY: 0), profile: linear)
        XCTAssertEqual(yawLeft.commandString, "rc 0 0 0 -100")
    }

    func testMode2RightStickIsPitchAndRoll() {
        let forward = RCCommand.from(sticks: StickInput(leftX: 0, leftY: 0, rightX: 0, rightY: 1), profile: linear)
        XCTAssertEqual(forward.commandString, "rc 0 100 0 0")
        let rollLeft = RCCommand.from(sticks: StickInput(leftX: 0, leftY: 0, rightX: -1, rightY: 0), profile: linear)
        XCTAssertEqual(rollLeft.commandString, "rc -100 0 0 0")
    }

    func testSlowModeLimitsTo40() {
        var slow = linear
        slow.speedScale = 0.4
        let rc = RCCommand.from(sticks: StickInput(leftX: 1, leftY: -1, rightX: -1, rightY: 1), profile: slow)
        XCTAssertEqual(rc.commandString, "rc -40 40 -40 40")
    }

    func testDriftInsideDeadzoneSendsNeutral() {
        let drifting = StickInput(leftX: 0.04, leftY: -0.08, rightX: 0.09, rightY: -0.02)
        let rc = RCCommand.from(sticks: drifting, profile: ControlProfile(deadzone: 0.10, expo: 0.3, sensitivity: 1, speedScale: 1))
        XCTAssertEqual(rc, .neutral)
    }

    func testHalfStickWithDeadzoneAndNoExpo() {
        let rc = RCCommand.from(sticks: StickInput(leftX: 0, leftY: 0.55, rightX: 0, rightY: 0), profile: linear)
        XCTAssertEqual(rc.throttle, 50)
    }
}
