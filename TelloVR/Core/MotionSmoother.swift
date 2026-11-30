import Foundation

/// Comfort: limits how quickly each rc axis may change, so starts, stops and turns are eased in
/// instead of being instant. Sudden accelerations are the strongest VR-sickness trigger.
struct MotionSmoother {
    /// Seconds to go from 0 to full stick (100). 0 disables smoothing.
    var rampTime: Double

    private(set) var roll: Double = 0
    private(set) var pitch: Double = 0
    private(set) var throttle: Double = 0
    private(set) var yaw: Double = 0

    init(rampTime: Double) {
        self.rampTime = rampTime
    }

    mutating func reset() {
        roll = 0; pitch = 0; throttle = 0; yaw = 0
    }

    /// Moves the output toward `target` by at most the allowed step for `dt` seconds.
    mutating func step(toward target: RCCommand, dt: Double) -> RCCommand {
        guard rampTime > 0.001, dt.isFinite, dt > 0 else {
            roll = Double(target.roll); pitch = Double(target.pitch)
            throttle = Double(target.throttle); yaw = Double(target.yaw)
            return target
        }
        let maxStep = 100 * min(dt, 0.25) / rampTime
        func approach(_ current: Double, _ goal: Int) -> Double {
            let g = Double(goal)
            let d = g - current
            if abs(d) <= maxStep { return g }
            return current + (d > 0 ? maxStep : -maxStep)
        }
        roll = approach(roll, target.roll)
        pitch = approach(pitch, target.pitch)
        throttle = approach(throttle, target.throttle)
        yaw = approach(yaw, target.yaw)
        return output
    }

    var output: RCCommand {
        RCCommand(roll: Int(roll.rounded()), pitch: Int(pitch.rounded()),
                  throttle: Int(throttle.rounded()), yaw: Int(yaw.rounded()))
    }
}

/// A snap turn driven by `rc` yaw: fade out → turn at a fixed rate until the yaw telemetry has
/// moved by the requested angle → settle → done. Unlike the SDK's `cw`/`ccw` commands this works
/// even when the drone's position hold is unavailable (the Tello answers those with
/// "error No valid imu").
struct SnapTurnRunner {
    enum Phase: Equatable { case fadingOut, turning, settling, done }

    static let turnRate = 70          // rc yaw value while turning
    static let stopEarly = 6.0        // degrees: telemetry is ~10 Hz, the drone coasts a little
    static let settleTime = 0.15

    let direction: Int                // +1 = clockwise (right), -1 = left
    let angle: Double
    let fadeTime: Double
    private(set) var phase: Phase = .fadingOut
    private(set) var yaw = YawAccumulator()
    private var phaseStart: Double

    init(direction: Int, angle: Double, start: Double, fadeTime: Double) {
        self.direction = direction >= 0 ? 1 : -1
        self.angle = angle
        self.fadeTime = fadeTime
        self.phaseStart = start
    }

    /// Longest the turning phase may take before giving up (e.g. no yaw telemetry).
    var turnTimeout: Double { angle / 45 + 1.5 }

    mutating func step(time: Double, droneYaw: Double?) -> RCCommand {
        if let y = droneYaw { yaw.update(y) }
        switch phase {
        case .fadingOut:
            if time - phaseStart >= fadeTime { phase = .turning; phaseStart = time }
            return phase == .turning ? turningCommand : .neutral
        case .turning:
            if abs(yaw.total) >= angle - SnapTurnRunner.stopEarly || time - phaseStart > turnTimeout {
                phase = .settling
                phaseStart = time
                return .neutral
            }
            return turningCommand
        case .settling:
            if time - phaseStart >= SnapTurnRunner.settleTime { phase = .done }
            return .neutral
        case .done:
            return .neutral
        }
    }

    private var turningCommand: RCCommand {
        RCCommand(roll: 0, pitch: 0, throttle: 0, yaw: direction * SnapTurnRunner.turnRate)
    }
}

/// Detects a "flick" of an axis past a threshold (used for snap turning, like VR games). The axis
/// must return near the centre before another flick is reported.
struct FlickDetector {
    var fireThreshold = 0.7
    var rearmThreshold = 0.3
    private var armed = true

    /// Returns -1 / +1 when a flick happens, otherwise 0.
    mutating func update(_ value: Double) -> Int {
        guard value.isFinite else { return 0 }
        if armed && abs(value) >= fireThreshold {
            armed = false
            return value > 0 ? 1 : -1
        }
        if !armed && abs(value) <= rearmThreshold { armed = true }
        return 0
    }
}
