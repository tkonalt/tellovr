import Foundation

/// Raw controller positions as reported by GameController. Sticks are -1...1 (Y up = positive),
/// triggers 0...1.
struct StickInput: Equatable {
    var leftX: Double = 0
    var leftY: Double = 0
    var rightX: Double = 0
    var rightY: Double = 0
    var leftTrigger: Double = 0
    var rightTrigger: Double = 0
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

    /// Largest translation component, 0…1 (used for the comfort vignette).
    var translationAmount: Double { Double(max(abs(roll), abs(pitch), abs(throttle))) / 100 }
    var turnAmount: Double { Double(abs(yaw)) / 100 }

    func with(roll: Int? = nil, pitch: Int? = nil, throttle: Int? = nil, yaw: Int? = nil) -> RCCommand {
        RCCommand(roll: roll ?? self.roll, pitch: pitch ?? self.pitch,
                  throttle: throttle ?? self.throttle, yaw: yaw ?? self.yaw)
    }

    /// Mode 2 mapping: left stick = throttle (Y) + yaw (X), right stick = pitch (Y) + roll (X).
    static func from(sticks: StickInput, profile: ControlProfile) -> RCCommand {
        from(sticks: sticks, profile: profile, layout: LayoutPreset.mode2.layout)
    }

    /// Any layout: each flight axis reads its bound input, then deadzone → expo → sensitivity → speed.
    static func from(sticks: StickInput, profile: ControlProfile, layout: ControlLayout) -> RCCommand {
        func axis(_ binding: AxisBinding) -> Int {
            StickMath.toRC(StickMath.shape(binding.read(sticks),
                                           deadzone: profile.deadzone,
                                           expo: profile.expo,
                                           sensitivity: profile.sensitivity,
                                           speedScale: profile.speedScale))
        }
        return RCCommand(roll: axis(layout.sideways),
                         pitch: axis(layout.forward),
                         throttle: axis(layout.climb),
                         yaw: axis(layout.turn))
    }

    private static func clamp(_ v: Int) -> Int { min(100, max(-100, v)) }
}
