import Foundation

/// How the video is shown in the headset.
enum VRStyle: String, CaseIterable, Identifiable {
    /// Big screen in a still, dark room. Head tracked. The most comfortable.
    case cinema
    /// Real-size screen that fills your view, locked to the world (head tracked at 120 Hz).
    case immersive
    /// The original view: picture glued to your face, no head tracking.
    case classic

    var id: String { rawValue }

    var label: String {
        switch self {
        case .cinema: return "Cinema (most comfortable)"
        case .immersive: return "Immersive (real size)"
        case .classic: return "Classic (no head tracking)"
        }
    }

    var headTracked: Bool { self != .classic }
}

enum HUDLevel: String, CaseIterable, Identifiable {
    case full, minimal, off
    var id: String { rawValue }
    var label: String {
        switch self {
        case .full: return "Full"
        case .minimal: return "Minimal"
        case .off: return "Warnings only"
        }
    }
    var next: HUDLevel {
        switch self {
        case .full: return .minimal
        case .minimal: return .off
        case .off: return .full
        }
    }
}

/// One switch that sets all the comfort options together.
enum ComfortPreset: String, CaseIterable, Identifiable {
    case comfortable, medium, full, custom

    var id: String { rawValue }

    var label: String {
        switch self {
        case .comfortable: return "Comfortable"
        case .medium: return "Medium"
        case .full: return "Full immersion"
        case .custom: return "Custom"
        }
    }

    /// The three real levels, most comfortable first.
    static let ladder: [ComfortPreset] = [.comfortable, .medium, .full]

    var values: ComfortValues? {
        switch self {
        case .comfortable:
            return ComfortValues(style: .cinema, vignette: 0.8, rampTime: 0.8, turnLimit: 0.4,
                                 snapTurnsOnly: true, horizonLock: true, comfortFrame: true)
        case .medium:
            return ComfortValues(style: .immersive, vignette: 0.5, rampTime: 0.5, turnLimit: 0.6,
                                 snapTurnsOnly: false, horizonLock: true, comfortFrame: true)
        case .full:
            return ComfortValues(style: .immersive, vignette: 0.15, rampTime: 0.25, turnLimit: 1.0,
                                 snapTurnsOnly: false, horizonLock: true, comfortFrame: false)
        case .custom:
            return nil
        }
    }

    var stepUp: ComfortPreset? {
        switch self {
        case .comfortable: return .medium
        case .medium: return .full
        case .full, .custom: return nil
        }
    }

    var stepDown: ComfortPreset? {
        switch self {
        case .comfortable: return nil
        case .medium: return .comfortable
        case .full: return .medium
        case .custom: return .comfortable
        }
    }
}

struct ComfortValues: Equatable {
    var style: VRStyle
    var vignette: Double
    var rampTime: Double
    var turnLimit: Double
    var snapTurnsOnly: Bool
    var horizonLock: Bool
    var comfortFrame: Bool
}

/// After-flight "how do you feel?" logic.
enum ComfortAnswer: String {
    case fine, bitOff, queasy
}

struct ComfortAdvice: Equatable {
    /// Consecutive "fine" answers after this one.
    var streak: Int
    /// Preset switched to automatically (only ever a step down).
    var autoApply: ComfortPreset?
    /// Preset offered to the pilot (a step up); they accept with Y.
    var offer: ComfortPreset?
    var message: String
}

enum ComfortAdvisor {
    static func advise(_ answer: ComfortAnswer, preset: ComfortPreset, streak: Int) -> ComfortAdvice {
        switch answer {
        case .fine:
            let s = streak + 1
            if s >= 2, let up = preset.stepUp {
                return ComfortAdvice(streak: s, autoApply: nil, offer: up,
                                     message: "Feeling good \(s) flights in a row. Press Y to try \(up.label), or B to stay on \(preset.label).")
            }
            return ComfortAdvice(streak: s, autoApply: nil, offer: nil,
                                 message: "Great. Staying on \(preset.label).")
        case .bitOff:
            return ComfortAdvice(streak: 0, autoApply: nil, offer: preset.stepDown,
                                 message: preset.stepDown.map { "Take a 5-minute break. Press Y to switch to \($0.label) for the next flight, or B to keep \(preset.label)." }
                                    ?? "Take a 5-minute break before the next battery. Stop at the first hint of queasiness.")
        case .queasy:
            if let down = preset.stepDown {
                return ComfortAdvice(streak: 0, autoApply: down, offer: nil,
                                     message: "Switched to \(down.label). Take at least a 15-minute break – sickness builds up over the day.")
            }
            return ComfortAdvice(streak: 0, autoApply: nil, offer: nil,
                                 message: "You're already on the most comfortable setting. Take a 15+ minute break, and try a few flights on the phone screen (VR off) first.")
        }
    }
}

/// Camera facts for the standard Tello.
enum TelloCamera {
    /// Ryze quotes 82.6°; we treat it as the diagonal field of view of the 4:3 picture.
    static let diagonalFOV = 82.6
    static var halfDiagonalTan: Double { tan(diagonalFOV / 2 * .pi / 180) }
    /// tan(half horizontal FOV) for 4:3 (diagonal = 5, width = 4, height = 3).
    static var halfHorizontalTan: Double { halfDiagonalTan * 0.8 }
    static var halfVerticalTan: Double { halfDiagonalTan * 0.6 }
    static var horizontalFOVDegrees: Double { 2 * atan(halfHorizontalTan) * 180 / .pi }
}
