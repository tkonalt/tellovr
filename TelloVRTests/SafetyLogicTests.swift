import XCTest
import simd
@testable import TelloVR

final class SafetyLogicTests: XCTestCase {
    func testLinkQuality() {
        XCTAssertEqual(LinkQuality.score(wifiSNR: 90, videoFPS: 30, secondsSinceHeard: 0.1), 95)
        XCTAssertEqual(LinkQuality.score(wifiSNR: 90, videoFPS: 30, secondsSinceHeard: 3.5), 0)
        XCTAssertEqual(LinkQuality.score(wifiSNR: 20, videoFPS: 5, secondsSinceHeard: 0.1), 20)
        XCTAssertEqual(LinkQuality.score(wifiSNR: 90, videoFPS: 30, secondsSinceHeard: .infinity), 0)
        XCTAssertEqual(LinkQuality.level(score: 80, connected: true), .good)
        XCTAssertEqual(LinkQuality.level(score: 40, connected: true), .fair)
        XCTAssertEqual(LinkQuality.level(score: 10, connected: true), .weak)
        XCTAssertEqual(LinkQuality.level(score: 99, connected: false), .lost)
    }

    func testOverheat() {
        XCTAssertEqual(OverheatLevel.from(tempHigh: nil), .normal)
        XCTAssertEqual(OverheatLevel.from(tempHigh: 70), .normal)
        XCTAssertEqual(OverheatLevel.from(tempHigh: 80), .warm)
        XCTAssertEqual(OverheatLevel.from(tempHigh: 90), .hot)
    }

    func testPositionHold() {
        XCTAssertNil(PositionHoldIssue.evaluate(flying: false, tof: 6553, brightness: 0))
        XCTAssertEqual(PositionHoldIssue.evaluate(flying: true, tof: 6553, brightness: 0.5), .sensorOutOfRange)
        XCTAssertEqual(PositionHoldIssue.evaluate(flying: true, tof: 120, brightness: 0.05), .tooDark)
        XCTAssertNil(PositionHoldIssue.evaluate(flying: true, tof: 120, brightness: 0.5))
    }

    func testDriftDetectorNeedsSustainedDrift() {
        var d = DriftDetector()
        XCTAssertFalse(d.update(time: 0, flying: true, pilotIdle: true, speedX: 5, speedY: 0, pitch: 0, roll: 0))
        XCTAssertFalse(d.update(time: 1.0, flying: true, pilotIdle: true, speedX: 5, speedY: 0, pitch: 0, roll: 0))
        XCTAssertTrue(d.update(time: 1.6, flying: true, pilotIdle: true, speedX: 5, speedY: 0, pitch: 0, roll: 0))
        XCTAssertTrue(d.isWindy)
        // Calm again: clears only after 3 s.
        d.update(time: 2.0, flying: true, pilotIdle: true, speedX: 0, speedY: 0, pitch: 0, roll: 0)
        XCTAssertTrue(d.isWindy)
        d.update(time: 5.1, flying: true, pilotIdle: true, speedX: 0, speedY: 0, pitch: 0, roll: 0)
        XCTAssertFalse(d.isWindy)
    }

    func testDriftIgnoredWhilePilotFlies() {
        var d = DriftDetector()
        for t in stride(from: 0.0, through: 3.0, by: 0.5) {
            d.update(time: t, flying: true, pilotIdle: false, speedX: 20, speedY: 0, pitch: 10, roll: 0)
        }
        XCTAssertFalse(d.isWindy)
    }

    func testYawAccumulatorUnwraps() {
        var y = YawAccumulator()
        for v in [170.0, 179, -179, -170] { y.update(v) }
        XCTAssertEqual(y.total, 20, accuracy: 1e-9)
        var z = YawAccumulator()
        for v in [0.0, -90, -180, 90, 0] { z.update(v) }
        XCTAssertEqual(z.total, -360, accuracy: 1e-9)
    }

    func testPreflight() {
        var i = PreflightInputs(connected: true, battery: 80, tempHigh: 65, wifiSNR: 90,
                                controllerConnected: true, controllerBattery: 0.9, videoActive: true, brightness: 0.4)
        XCTAssertEqual(Preflight.worst(Preflight.evaluate(i)), .ok)
        i.battery = 12
        XCTAssertEqual(Preflight.firstFailure(Preflight.evaluate(i))?.id, "battery")
        i.battery = 30
        XCTAssertNil(Preflight.firstFailure(Preflight.evaluate(i)))
        XCTAssertEqual(Preflight.worst(Preflight.evaluate(i)), .warn)
        i.battery = 80
        i.controllerConnected = false
        XCTAssertEqual(Preflight.firstFailure(Preflight.evaluate(i))?.id, "pad")
        i.controllerConnected = true
        i.tempHigh = 90
        XCTAssertEqual(Preflight.firstFailure(Preflight.evaluate(i))?.id, "temp")
        i.tempHigh = 65
        i.connected = false
        XCTAssertEqual(Preflight.firstFailure(Preflight.evaluate(i))?.id, "link")
    }

    func testWifiCredentials() {
        XCTAssertNil(WifiCredentials.validate(ssid: "TELLO-Kai", password: "secret123"))
        XCTAssertNotNil(WifiCredentials.validate(ssid: "", password: "secret123"))
        XCTAssertNotNil(WifiCredentials.validate(ssid: "TELLO Kai", password: "secret123"))
        XCTAssertNotNil(WifiCredentials.validate(ssid: "TELLO-Kai", password: "short"))
        XCTAssertNotNil(WifiCredentials.validate(ssid: "TELLO-Kai", password: "has space1"))
        XCTAssertNotNil(WifiCredentials.validate(ssid: String(repeating: "x", count: 33), password: "secret123"))
        XCTAssertEqual(WifiCredentials.command(ssid: "TELLO-Kai", password: "secret123"), "wifi TELLO-Kai secret123")
    }

    func testSubnetScan() {
        let hosts = SubnetScan.hosts(ip: "192.168.10.2", netmask: "255.255.255.0")
        XCTAssertEqual(hosts.count, 253) // .1 … .254 without ourselves
        XCTAssertEqual(hosts.first, "192.168.10.1")
        XCTAssertFalse(hosts.contains("192.168.10.2"))
        XCTAssertFalse(hosts.contains("192.168.10.255"))
        XCTAssertTrue(SubnetScan.hosts(ip: "10.0.0.5", netmask: "255.0.0.0").isEmpty) // too big to scan
        XCTAssertTrue(SubnetScan.isPrivate("192.168.10.2"))
        XCTAssertTrue(SubnetScan.isPrivate("172.20.1.1"))
        XCTAssertFalse(SubnetScan.isPrivate("8.8.8.8"))
    }
}

final class ComfortTests: XCTestCase {
    func testPresetLadder() {
        XCTAssertEqual(ComfortPreset.comfortable.stepUp, .medium)
        XCTAssertEqual(ComfortPreset.full.stepUp, nil)
        XCTAssertEqual(ComfortPreset.comfortable.stepDown, nil)
        XCTAssertEqual(ComfortPreset.custom.stepDown, .comfortable)
        XCTAssertEqual(ComfortPreset.comfortable.values?.style, .cinema)
        XCTAssertEqual(ComfortPreset.comfortable.values?.snapTurnsOnly, true)
    }

    func testAdvisorOffersStepUpAfterTwoFineFlights() {
        let first = ComfortAdvisor.advise(.fine, preset: .comfortable, streak: 0)
        XCTAssertEqual(first.streak, 1)
        XCTAssertNil(first.offer)
        let second = ComfortAdvisor.advise(.fine, preset: .comfortable, streak: 1)
        XCTAssertEqual(second.offer, .medium)
        XCTAssertNil(second.autoApply)
    }

    func testAdvisorStepsDownWhenQueasy() {
        let a = ComfortAdvisor.advise(.queasy, preset: .full, streak: 4)
        XCTAssertEqual(a.streak, 0)
        XCTAssertEqual(a.autoApply, .medium)
        let b = ComfortAdvisor.advise(.queasy, preset: .comfortable, streak: 0)
        XCTAssertNil(b.autoApply)
        let c = ComfortAdvisor.advise(.bitOff, preset: .medium, streak: 2)
        XCTAssertEqual(c.offer, .comfortable)
        XCTAssertNil(c.autoApply)
    }

    func testSettingsPresetAndCustom() {
        let suite = "tellovr.tests.\(UUID().uuidString)"
        let store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        let s = AppSettings(store: store)
        XCTAssertEqual(s.comfortPreset, .comfortable)
        XCTAssertEqual(s.vrStyle, .cinema)
        XCTAssertEqual(s.layout, LayoutPreset.gameTriggers.layout)
        s.applyComfortPreset(.full)
        XCTAssertEqual(s.comfortPreset, .full)
        XCTAssertEqual(s.vrStyle, .immersive)
        s.turnLimit = 0.3
        XCTAssertEqual(s.comfortPreset, .custom)
        // Persisted.
        let again = AppSettings(store: store)
        XCTAssertEqual(again.comfortPreset, .custom)
        XCTAssertEqual(again.turnLimit, 0.3, accuracy: 1e-9)
    }

    func testBeginnerCeiling() {
        let suite = "tellovr.tests.\(UUID().uuidString)"
        let store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        let s = AppSettings(store: store)
        s.maxHeightMeters = 10
        XCTAssertEqual(s.effectiveCeilingMeters, 10)
        s.beginnerMode = true
        XCTAssertEqual(s.effectiveCeilingMeters, 3)
        s.flipsEnabled = true
        XCTAssertFalse(s.flipsAllowed)
    }

    func testTelloCameraFOV() {
        XCTAssertEqual(TelloCamera.horizontalFOVDegrees, 70.2, accuracy: 0.2)
    }
}

final class BatteryStatsTests: XCTestCase {
    func testDrainAndEstimate() {
        var r = BatteryRecord(label: "A")
        r.addFlight(startPercent: 100, endPercent: 40, seconds: 360, at: Date())
        XCTAssertEqual(r.flights, 1)
        XCTAssertEqual(try XCTUnwrap(r.drainPerMinute), 10, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(r.estimatedMinutes), 9, accuracy: 1e-9)
    }

    func testWeakBatteryFlag() {
        func record(_ label: String, drainPerMin: Double) -> BatteryRecord {
            var r = BatteryRecord(label: label)
            for _ in 0..<3 { r.addFlight(startPercent: 100, endPercent: 100 - Int(drainPerMin * 5), seconds: 300, at: Date()) }
            return r
        }
        let a = record("A", drainPerMin: 8), b = record("B", drainPerMin: 8), c = record("C", drainPerMin: 12)
        let all = [a, b, c]
        XCTAssertTrue(BatteryStats.isWeak(c, among: all))
        XCTAssertFalse(BatteryStats.isWeak(a, among: all))
    }

    func testSuggestNextPicksLeastRecentlyUsed() {
        var a = BatteryRecord(label: "A"); a.lastUsed = Date(timeIntervalSince1970: 300)
        var b = BatteryRecord(label: "B"); b.lastUsed = Date(timeIntervalSince1970: 100)
        var c = BatteryRecord(label: "C"); c.lastUsed = Date(timeIntervalSince1970: 200)
        XCTAssertEqual(BatteryStats.suggestNext(current: 0, records: [a, b, c]), 1)
        XCTAssertEqual(BatteryStats.suggestNext(current: 1, records: [a, b, c]), 2)
    }
}

final class HeadMathTests: XCTestCase {
    private func assertClose(_ a: SIMD3<Double>, _ b: SIMD3<Double>, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertLessThan(simd_length(a - b), 1e-6, "\(a) vs \(b)", file: file, line: line)
    }

    /// Phone upright in landscape, screen facing the user, looking along reference +x.
    private func uprightAttitude(landscapeRight: Bool, yaw: Double) -> simd_quatd {
        // Build the device→reference rotation from where the view axes should point.
        let forward = SIMD3(cos(yaw), sin(yaw), 0)           // gaze in reference
        let up = SIMD3<Double>(0, 0, 1)
        let right = simd_cross(forward, up)
        let back = -forward
        // view basis in reference frame:
        let viewInRef = simd_double3x3(columns: (right, up, back))
        let basis = HeadMath.viewBasis(landscapeRight: landscapeRight)
        // device→reference = viewInRef * basis⁻¹
        let m = viewInRef * basis.transpose
        return simd_quatd(m)
    }

    func testBasisIsRightHanded() {
        for lr in [true, false] {
            let b = HeadMath.viewBasis(landscapeRight: lr)
            assertClose(simd_cross(b.columns.0, b.columns.1), b.columns.2)
        }
    }

    func testRecentredGazeIsForward() {
        for lr in [true, false] {
            for yaw in [0.0, 1.0, -2.5] {
                let q = uprightAttitude(landscapeRight: lr, yaw: yaw)
                let head = HeadMath.headInReference(attitude: q, basis: HeadMath.viewBasis(landscapeRight: lr))
                let psi = HeadMath.gazeYaw(head)
                let r = HeadMath.viewToRender(attitude: q, landscapeRight: lr, forwardYaw: psi)
                assertClose(r * SIMD3(0, 0, -1), SIMD3(0, 0, -1))   // looking at the screen
                assertClose(r * SIMD3(0, 1, 0), SIMD3(0, 1, 0))     // head upright
            }
        }
    }

    func testTurningHeadLeftLooksLeftInRoom() {
        let start = uprightAttitude(landscapeRight: true, yaw: 0)
        let psi = HeadMath.gazeYaw(HeadMath.headInReference(attitude: start, basis: HeadMath.viewBasis(landscapeRight: true)))
        // Turn the head 90° to the left (counter-clockwise seen from above = +yaw in reference).
        let turned = uprightAttitude(landscapeRight: true, yaw: .pi / 2)
        let r = HeadMath.viewToRender(attitude: turned, landscapeRight: true, forwardYaw: psi)
        assertClose(r * SIMD3(0, 0, -1), SIMD3(-1, 0, 0)) // now looking at the room's left wall
    }

    func testPredictionWithNoRotationIsIdentity() {
        let q = simd_quatd(angle: 0.3, axis: SIMD3(0, 1, 0))
        let p = HeadMath.predict(q, rotationRate: SIMD3(0, 0, 0), dt: 0.02)
        XCTAssertEqual(p.real, q.real, accuracy: 1e-12)
    }
}
