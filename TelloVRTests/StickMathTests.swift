import XCTest
@testable import TelloVR

final class StickMathTests: XCTestCase {
    private let eps = 1e-9

    // MARK: Deadzone

    func testInsideDeadzoneIsZero() {
        XCTAssertEqual(StickMath.applyDeadzone(0.0, deadzone: 0.10), 0)
        XCTAssertEqual(StickMath.applyDeadzone(0.05, deadzone: 0.10), 0)
        XCTAssertEqual(StickMath.applyDeadzone(-0.09, deadzone: 0.10), 0)
        XCTAssertEqual(StickMath.applyDeadzone(0.10, deadzone: 0.10), 0, "edge counts as inside")
    }

    func testDeadzoneRescalesToFullRange() {
        XCTAssertEqual(StickMath.applyDeadzone(1.0, deadzone: 0.10), 1.0, accuracy: eps)
        XCTAssertEqual(StickMath.applyDeadzone(-1.0, deadzone: 0.10), -1.0, accuracy: eps)
        // Halfway through the live zone -> 0.5
        XCTAssertEqual(StickMath.applyDeadzone(0.55, deadzone: 0.10), 0.5, accuracy: eps)
        XCTAssertEqual(StickMath.applyDeadzone(-0.55, deadzone: 0.10), -0.5, accuracy: eps)
    }

    func testDeadzoneIsContinuousAtEdge() {
        let justOutside = StickMath.applyDeadzone(0.1001, deadzone: 0.10)
        XCTAssertGreaterThan(justOutside, 0)
        XCTAssertLessThan(justOutside, 0.001)
    }

    func testZeroDeadzoneIsIdentity() {
        for v in stride(from: -1.0, through: 1.0, by: 0.1) {
            XCTAssertEqual(StickMath.applyDeadzone(v, deadzone: 0), v, accuracy: eps)
        }
    }

    func testDeadzoneClampsInputAndRejectsGarbage() {
        XCTAssertEqual(StickMath.applyDeadzone(1.7, deadzone: 0.1), 1.0, accuracy: eps)
        XCTAssertEqual(StickMath.applyDeadzone(-3, deadzone: 0.1), -1.0, accuracy: eps)
        XCTAssertEqual(StickMath.applyDeadzone(.nan, deadzone: 0.1), 0)
        XCTAssertEqual(StickMath.applyDeadzone(.infinity, deadzone: 0.1), 0)
        // Silly deadzone values are clamped, never divide by zero.
        XCTAssertEqual(StickMath.applyDeadzone(1.0, deadzone: 5), 1.0, accuracy: eps)
        XCTAssertEqual(StickMath.applyDeadzone(0.5, deadzone: -1), 0.5, accuracy: eps)
    }

    // MARK: Expo

    func testExpoZeroIsLinear() {
        for v in stride(from: -1.0, through: 1.0, by: 0.25) {
            XCTAssertEqual(StickMath.applyExpo(v, expo: 0), v, accuracy: eps)
        }
    }

    func testExpoOneIsCubic() {
        XCTAssertEqual(StickMath.applyExpo(0.5, expo: 1), 0.125, accuracy: eps)
        XCTAssertEqual(StickMath.applyExpo(-0.5, expo: 1), -0.125, accuracy: eps)
    }

    func testExpoKeepsEndpointsAndCentre() {
        for e in [0.0, 0.3, 0.7, 1.0] {
            XCTAssertEqual(StickMath.applyExpo(0, expo: e), 0, accuracy: eps)
            XCTAssertEqual(StickMath.applyExpo(1, expo: e), 1, accuracy: eps)
            XCTAssertEqual(StickMath.applyExpo(-1, expo: e), -1, accuracy: eps)
        }
    }

    func testExpoSoftensCentreAndIsMonotonic() {
        XCTAssertLessThan(StickMath.applyExpo(0.3, expo: 0.5), 0.3)
        var previous = -Double.infinity
        for v in stride(from: -1.0, through: 1.0, by: 0.01) {
            let out = StickMath.applyExpo(v, expo: 0.6)
            XCTAssertGreaterThanOrEqual(out, previous)
            previous = out
        }
    }

    // MARK: Full shaping + rc conversion

    func testShapeAppliesSpeedScale() {
        let full = StickMath.shape(1.0, deadzone: 0.1, expo: 0.3, sensitivity: 1.0, speedScale: 0.4)
        XCTAssertEqual(full, 0.4, accuracy: eps)
        XCTAssertEqual(StickMath.toRC(full), 40)
    }

    func testShapeAppliesSensitivity() {
        let v = StickMath.shape(-1.0, deadzone: 0.1, expo: 0, sensitivity: 0.5, speedScale: 1.0)
        XCTAssertEqual(v, -0.5, accuracy: eps)
    }

    func testShapeIgnoresDrift() {
        XCTAssertEqual(StickMath.shape(0.07, deadzone: 0.10, expo: 0.3, sensitivity: 1, speedScale: 1), 0)
    }

    func testToRCRoundsAndClamps() {
        XCTAssertEqual(StickMath.toRC(0), 0)
        XCTAssertEqual(StickMath.toRC(1), 100)
        XCTAssertEqual(StickMath.toRC(-1), -100)
        XCTAssertEqual(StickMath.toRC(0.333), 33)
        XCTAssertEqual(StickMath.toRC(-0.666), -67)
        XCTAssertEqual(StickMath.toRC(1.2), 100)
        XCTAssertEqual(StickMath.toRC(-7), -100)
        XCTAssertEqual(StickMath.toRC(.nan), 0)
    }
}
