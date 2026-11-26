import Foundation

/// Pure stick-shaping maths. No UIKit / GameController dependencies so it is unit-testable.
enum StickMath {
    /// Per-axis deadzone with rescaling: values inside the deadzone become 0, and the
    /// remaining travel is stretched so output goes smoothly from 0 (at the deadzone edge)
    /// to ±1 (at full deflection). No jump at the deadzone edge.
    static func applyDeadzone(_ value: Double, deadzone: Double) -> Double {
        guard value.isFinite, deadzone.isFinite else { return 0 }
        let dz = clamp(deadzone, 0, 0.95)
        let v = clamp(value, -1, 1)
        let magnitude = abs(v)
        if magnitude <= dz { return 0 }
        let scaled = (magnitude - dz) / (1 - dz)
        return v < 0 ? -scaled : scaled
    }

    /// Classic RC expo curve: out = (1 - e)·x + e·x³.
    /// e = 0 is linear, e = 1 is fully cubic (very soft around centre). Keeps 0 → 0 and ±1 → ±1.
    static func applyExpo(_ value: Double, expo: Double) -> Double {
        guard value.isFinite, expo.isFinite else { return 0 }
        let e = clamp(expo, 0, 1)
        let x = clamp(value, -1, 1)
        return (1 - e) * x + e * x * x * x
    }

    /// Full pipeline for one axis: deadzone → expo → sensitivity → speed-mode scale → clamp.
    static func shape(_ raw: Double, deadzone: Double, expo: Double, sensitivity: Double, speedScale: Double) -> Double {
        let d = applyDeadzone(raw, deadzone: deadzone)
        let e = applyExpo(d, expo: expo)
        let s = e * clamp(sensitivity, 0, 1) * clamp(speedScale, 0, 1)
        guard s.isFinite else { return 0 }
        return clamp(s, -1, 1)
    }

    /// Maps -1...1 to the Tello rc range -100...100 (rounded, clamped).
    static func toRC(_ value: Double) -> Int {
        guard value.isFinite else { return 0 }
        return Int((clamp(value, -1, 1) * 100).rounded())
    }

    static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
        if v < lo { return lo }
        if v > hi { return hi }
        return v
    }
}
