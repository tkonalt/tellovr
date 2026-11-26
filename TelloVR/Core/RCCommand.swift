import Foundation

/// Raw stick positions, -1...1, as reported by GameController (Y up = positive).
struct StickInput: Equatable {
    var leftX: Double = 0
    var leftY: Double = 0
    var rightX: Double = 0
    var rightY: Double = 0
}

/// User tuning + current speed mode.
struct ControlProfile: Equatable {
    var deadzone: Double = 0.10
    var expo: Double = 0.30
    var sensitivity: Double = 1.0
    /// 0.4 in slow mode, 1.0 in normal mode.
    var speedScale: Double = 1.0
}

/// One Tello SDK `rc a b c d` command. All values clamped to -100...100.
///  a = roll (left/right), b = pitch (forward/back), c = throttle (up/down), d = yaw.
struct RCCommand: Equatable {
    let roll: Int
    let pitch: Int
    let throttle: Int
    let yaw: Int

    static let neutral = RCCommand(roll: 0, pitch: 0, throttle: 0, yaw: 0)

    init(roll: Int, pitch: Int, throttle: Int, yaw: Int) {
        self.roll = RCCommand.clamp(roll)
        self.pitch = RCCommand.clamp(pitch)
        self.throttle = RCCommand.clamp(throttle)
        self.yaw = RCCommand.clamp(yaw)
    }

    var commandString: String { "rc \(roll) \(pitch) \(throttle) \(yaw)" }

    var isNeutral: Bool { roll == 0 && pitch == 0 && throttle == 0 && yaw == 0 }

    /// Mode 2 mapping: left stick = throttle (Y) + yaw (X), right stick = pitch (Y) + roll (X).
    static func from(sticks: StickInput, profile: ControlProfile) -> RCCommand {
        func axis(_ v: Double) -> Int {
            StickMath.toRC(StickMath.shape(v,
                                           deadzone: profile.deadzone,
                                           expo: profile.expo,
                                           sensitivity: profile.sensitivity,
                                           speedScale: profile.speedScale))
        }
        return RCCommand(roll: axis(sticks.rightX),
                         pitch: axis(sticks.rightY),
                         throttle: axis(sticks.leftY),
                         yaw: axis(sticks.leftX))
    }

    private static func clamp(_ v: Int) -> Int { min(100, max(-100, v)) }
}
