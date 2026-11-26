import Foundation
import GameController
import CoreHaptics
import Combine

enum ControllerButton {
    case a, b, x, y, lb, rb, dpadUp, dpadDown, dpadLeft, dpadRight
}

enum RumblePattern {
    case lowBattery   // three medium pulses
    case failsafe     // two long strong pulses
    case emergency    // one long strong pulse
    case tap          // short confirmation
}

/// Raw controller state, sampled on demand (20 Hz control loop / calibration screen).
struct GamepadSnapshot: Equatable {
    var sticks = StickInput()
    var leftTrigger: Double = 0
    var rightTrigger: Double = 0
    var view = false   // "Options" in GameController terms
    var menu = false
    var a = false, b = false, x = false, y = false
    var lb = false, rb = false
    var dpadX: Double = 0, dpadY: Double = 0
}

/// Wraps the GameController framework: tracks the active extended gamepad (Xbox controller),
/// forwards button presses, exposes raw stick values, and plays rumble patterns.
final class ControllerManager: ObservableObject {
    @Published private(set) var isConnected = false
    @Published private(set) var name = "No controller"
    @Published private(set) var batteryLevel: Float?

    /// Called on the main queue when a button goes down.
    var onButton: ((ControllerButton) -> Void)?
    /// Called on the main queue when the active controller connects / disconnects.
    var onConnectionChange: ((Bool) -> Void)?

    private var controller: GCController?
    private var hapticEngine: CHHapticEngine?
    private var hapticPlayer: CHHapticPatternPlayer?
    private var observers: [NSObjectProtocol] = []

    init() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] note in
            guard let self, let c = note.object as? GCController, c.extendedGamepad != nil else { return }
            if self.controller == nil { self.attach(c) }
        })
        observers.append(nc.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] note in
            guard let self, let c = note.object as? GCController, c === self.controller else { return }
            self.detach()
            if let other = GCController.controllers().first(where: { $0 !== c && $0.extendedGamepad != nil }) {
                self.attach(other)
            }
        })
        if let c = GCController.controllers().first(where: { $0.extendedGamepad != nil }) {
            attach(c)
        }
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    func snapshot() -> GamepadSnapshot? {
        guard let pad = controller?.extendedGamepad else { return nil }
        var s = GamepadSnapshot()
        s.sticks = StickInput(leftX: Double(pad.leftThumbstick.xAxis.value),
                              leftY: Double(pad.leftThumbstick.yAxis.value),
                              rightX: Double(pad.rightThumbstick.xAxis.value),
                              rightY: Double(pad.rightThumbstick.yAxis.value))
        s.leftTrigger = Double(pad.leftTrigger.value)
        s.rightTrigger = Double(pad.rightTrigger.value)
        s.view = pad.buttonOptions?.isPressed ?? false
        s.menu = pad.buttonMenu.isPressed
        s.a = pad.buttonA.isPressed
        s.b = pad.buttonB.isPressed
        s.x = pad.buttonX.isPressed
        s.y = pad.buttonY.isPressed
        s.lb = pad.leftShoulder.isPressed
        s.rb = pad.rightShoulder.isPressed
        s.dpadX = Double(pad.dpad.xAxis.value)
        s.dpadY = Double(pad.dpad.yAxis.value)
        return s
    }

    func refreshBattery() {
        let level = controller?.battery?.batteryLevel
        if level != batteryLevel { batteryLevel = level }
    }

    func rumble(_ pattern: RumblePattern) {
        guard let c = controller, let haptics = c.haptics else { return }
        if hapticEngine == nil {
            hapticEngine = haptics.createEngine(withLocality: .default)
            hapticEngine?.isAutoShutdownEnabled = true
        }
        guard let engine = hapticEngine else { return }

        let count: Int
        let duration: TimeInterval
        let intensity: Float
        switch pattern {
        case .lowBattery: count = 3; duration = 0.25; intensity = 0.7
        case .failsafe:   count = 2; duration = 0.6;  intensity = 1.0
        case .emergency:  count = 1; duration = 1.0;  intensity = 1.0
        case .tap:        count = 1; duration = 0.08; intensity = 0.5
        }

        var events: [CHHapticEvent] = []
        for i in 0..<count {
            events.append(CHHapticEvent(
                eventType: .hapticContinuous,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5)
                ],
                relativeTime: Double(i) * (duration + 0.2),
                duration: duration))
        }
        do {
            try engine.start()
            let player = try engine.makePlayer(with: CHHapticPattern(events: events, parameters: []))
            try player.start(atTime: CHHapticTimeImmediate)
            hapticPlayer = player
        } catch {
            hapticEngine = nil // recreate next time (engine can be reset by the system)
        }
    }

    // MARK: - Private

    private func attach(_ c: GCController) {
        controller = c
        hapticEngine = nil
        hapticPlayer = nil
        name = c.vendorName ?? "Game controller"
        isConnected = true
        refreshBattery()

        if let pad = c.extendedGamepad {
            bind(pad.buttonA, .a)
            bind(pad.buttonB, .b)
            bind(pad.buttonX, .x)
            bind(pad.buttonY, .y)
            bind(pad.leftShoulder, .lb)
            bind(pad.rightShoulder, .rb)
            bind(pad.dpad.up, .dpadUp)
            bind(pad.dpad.down, .dpadDown)
            bind(pad.dpad.left, .dpadLeft)
            bind(pad.dpad.right, .dpadRight)
        }
        onConnectionChange?(true)
    }

    private func bind(_ input: GCControllerButtonInput, _ button: ControllerButton) {
        input.pressedChangedHandler = { [weak self] _, _, pressed in
            if pressed { self?.onButton?(button) }
        }
    }

    private func detach() {
        controller = nil
        hapticEngine = nil
        hapticPlayer = nil
        isConnected = false
        name = "No controller"
        batteryLevel = nil
        onConnectionChange?(false)
    }
}
