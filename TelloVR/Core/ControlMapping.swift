import Foundation

/// Physical controller buttons that can be remapped. View and Menu are not listed: View+Menu held
/// is the fixed emergency stop, and a short tap of View alone always cycles the HUD.
enum ControllerButton: String, Codable, CaseIterable, Identifiable {
    case a, b, x, y, lb, rb, lt, rt, l3, r3, dpadUp, dpadDown, dpadLeft, dpadRight, share
    /// Not remappable (fixed: tap = cycle HUD). Delivered so overlays can use it.
    case view

    var id: String { rawValue }

    static var remappable: [ControllerButton] { allCases.filter { $0 != .view } }

    var label: String {
        switch self {
        case .a: return "A"
        case .b: return "B"
        case .x: return "X"
        case .y: return "Y"
        case .lb: return "LB"
        case .rb: return "RB"
        case .lt: return "LT"
        case .rt: return "RT"
        case .l3: return "Left stick click (L3)"
        case .r3: return "Right stick click (R3)"
        case .dpadUp: return "D-pad up"
        case .dpadDown: return "D-pad down"
        case .dpadLeft: return "D-pad left"
        case .dpadRight: return "D-pad right"
        case .share: return "Share"
        case .view: return "View"
        }
    }
}

/// Things a button can do.
enum FlightAction: String, Codable, CaseIterable, Identifiable {
    case none
    case takeOff, land
    case toggleVR
    case speedSlow, speedNormal, toggleSpeed
    case snapLeft, snapRight
    case recenterView
    case record, snapshot
    case speakStatus
    case cycleHUD
    case shotSpin, shotOrbit, shotDronie
    case flipForward, flipBack, flipLeft, flipRight

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: return "Nothing"
        case .takeOff: return "Take off"
        case .land: return "Land"
        case .toggleVR: return "VR on / off"
        case .speedSlow: return "Slow speed (40%)"
        case .speedNormal: return "Normal speed (100%)"
        case .toggleSpeed: return "Toggle slow / normal"
        case .snapLeft: return "Snap turn left"
        case .snapRight: return "Snap turn right"
        case .recenterView: return "Re-centre VR view"
        case .record: return "Start / stop recording"
        case .snapshot: return "Take a photo"
        case .speakStatus: return "Speak status"
        case .cycleHUD: return "Cycle HUD (full / minimal / off)"
        case .shotSpin: return "Shot: 360° spin"
        case .shotOrbit: return "Shot: orbit"
        case .shotDronie: return "Shot: fly back and up"
        case .flipForward: return "Flip forward"
        case .flipBack: return "Flip back"
        case .flipLeft: return "Flip left"
        case .flipRight: return "Flip right"
        }
    }
}

/// Where a flight axis reads its value from.
enum AxisSource: String, Codable, CaseIterable, Identifiable {
    case none, leftX, leftY, rightX, rightY
    /// RT minus LT (each 0…1), so RT = +1 and LT = −1.
    case triggers

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: return "Not used"
        case .leftX: return "Left stick ← →"
        case .leftY: return "Left stick ↑ ↓"
        case .rightX: return "Right stick ← →"
        case .rightY: return "Right stick ↑ ↓"
        case .triggers: return "Triggers (RT + / LT −)"
        }
    }

    func read(_ s: StickInput) -> Double {
        switch self {
        case .none: return 0
        case .leftX: return s.leftX
        case .leftY: return s.leftY
        case .rightX: return s.rightX
        case .rightY: return s.rightY
        case .triggers: return s.rightTrigger - s.leftTrigger
        }
    }
}

struct AxisBinding: Codable, Equatable {
    var source: AxisSource
    var inverted: Bool = false

    func read(_ s: StickInput) -> Double {
        let v = source.read(s)
        return inverted ? -v : v
    }
}

enum FlightAxis: String, CaseIterable, Identifiable {
    case forward, sideways, climb, turn
    var id: String { rawValue }

    var label: String {
        switch self {
        case .forward: return "Forward / back"
        case .sideways: return "Sideways (strafe)"
        case .climb: return "Climb / descend"
        case .turn: return "Turn left / right"
        }
    }
}

/// A complete controller layout: which input drives each flight axis plus what each button does.
struct ControlLayout: Codable, Equatable {
    var forward: AxisBinding
    var sideways: AxisBinding
    var climb: AxisBinding
    var turn: AxisBinding
    /// ControllerButton.rawValue → action. String keys keep the JSON simple and forward compatible.
    var buttons: [String: FlightAction]

    func binding(_ axis: FlightAxis) -> AxisBinding {
        switch axis {
        case .forward: return forward
        case .sideways: return sideways
        case .climb: return climb
        case .turn: return turn
        }
    }

    mutating func setBinding(_ b: AxisBinding, for axis: FlightAxis) {
        switch axis {
        case .forward: forward = b
        case .sideways: sideways = b
        case .climb: climb = b
        case .turn: turn = b
        }
    }

    func action(for button: ControllerButton) -> FlightAction {
        buttons[button.rawValue] ?? FlightAction.none
    }

    /// Assigns `action` to `button`. Any other button that had the same action is cleared, so one
    /// action never ends up on two buttons by accident.
    mutating func assign(_ action: FlightAction, to button: ControllerButton) {
        guard button != .view else { return }
        if action != .none {
            for (key, value) in buttons where value == action && key != button.rawValue {
                buttons[key] = FlightAction.none
            }
        }
        buttons[button.rawValue] = action
    }

    /// True when the triggers drive an axis, so LT / RT presses are not treated as buttons.
    var usesTriggersAsAxis: Bool {
        FlightAxis.allCases.contains { binding($0).source == .triggers }
    }

    func button(for action: FlightAction) -> ControllerButton? {
        ControllerButton.remappable.first { self.action(for: $0) == action }
    }

    /// Human readable one-liner, e.g. for the settings footer.
    var summary: String {
        func src(_ b: AxisBinding) -> String { b.source.label + (b.inverted ? " (inverted)" : "") }
        return "Forward: \(src(forward)) · Sideways: \(src(sideways)) · Climb: \(src(climb)) · Turn: \(src(turn))"
    }
}

enum LayoutPreset: String, CaseIterable, Identifiable {
    case gameTriggers, gameRightStick, mode2, mode1
    var id: String { rawValue }

    var title: String {
        switch self {
        case .gameTriggers: return "Game – triggers climb"
        case .gameRightStick: return "Game – right stick climbs"
        case .mode2: return "Drone Mode 2"
        case .mode1: return "Drone Mode 1"
        }
    }

    var detail: String {
        switch self {
        case .gameTriggers: return "Left stick moves, right stick turns, RT climbs, LT descends."
        case .gameRightStick: return "Left stick moves, right stick turns (← →) and climbs (↑ ↓)."
        case .mode2: return "Standard drone layout: left stick climbs + turns, right stick moves."
        case .mode1: return "Left stick forward/back + turn, right stick climb + sideways."
        }
    }

    private static let commonButtons: [ControllerButton: FlightAction] = [
        .a: .takeOff, .b: .land, .x: .snapshot, .y: .toggleVR,
        .lb: .speedSlow, .rb: .speedNormal,
        .l3: .speakStatus, .r3: .recenterView, .share: .record,
        .dpadUp: .shotDronie, .dpadLeft: .shotOrbit, .dpadRight: .shotSpin, .dpadDown: FlightAction.none
    ]

    var layout: ControlLayout {
        var buttons = Dictionary(uniqueKeysWithValues: LayoutPreset.commonButtons.map { ($0.key.rawValue, $0.value) })
        let layout: ControlLayout
        switch self {
        case .gameTriggers:
            buttons[ControllerButton.lt.rawValue] = FlightAction.none
            buttons[ControllerButton.rt.rawValue] = FlightAction.none
            layout = ControlLayout(forward: AxisBinding(source: .leftY), sideways: AxisBinding(source: .leftX),
                                   climb: AxisBinding(source: .triggers), turn: AxisBinding(source: .rightX),
                                   buttons: buttons)
        case .gameRightStick:
            buttons[ControllerButton.lt.rawValue] = .snapLeft
            buttons[ControllerButton.rt.rawValue] = .snapRight
            layout = ControlLayout(forward: AxisBinding(source: .leftY), sideways: AxisBinding(source: .leftX),
                                   climb: AxisBinding(source: .rightY), turn: AxisBinding(source: .rightX),
                                   buttons: buttons)
        case .mode2:
            buttons[ControllerButton.lt.rawValue] = .snapLeft
            buttons[ControllerButton.rt.rawValue] = .snapRight
            layout = ControlLayout(forward: AxisBinding(source: .rightY), sideways: AxisBinding(source: .rightX),
                                   climb: AxisBinding(source: .leftY), turn: AxisBinding(source: .leftX),
                                   buttons: buttons)
        case .mode1:
            buttons[ControllerButton.lt.rawValue] = .snapLeft
            buttons[ControllerButton.rt.rawValue] = .snapRight
            layout = ControlLayout(forward: AxisBinding(source: .leftY), sideways: AxisBinding(source: .rightX),
                                   climb: AxisBinding(source: .rightY), turn: AxisBinding(source: .leftX),
                                   buttons: buttons)
        }
        return layout
    }

    /// The preset this layout exactly matches, if any.
    static func matching(_ layout: ControlLayout) -> LayoutPreset? {
        allCases.first { $0.layout == layout }
    }
}

/// A user-saved layout.
struct NamedLayout: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var layout: ControlLayout
}
