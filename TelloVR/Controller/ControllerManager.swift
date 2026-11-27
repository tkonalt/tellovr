import Foundation
import GameController
import CoreHaptics
import Combine
import QuartzCore

enum RumblePattern {
    case lowBattery   // three medium pulses (grips)
    case failsafe     // two long strong pulses (grips)
    case emergency    // one long strong pulse (grips)
    case tap          // short confirmation (grips)
    case ceiling      // quick ticks in the right trigger: you hit the height limit
    case linkWeak     // pulses in the left trigger: signal getting weak
    case overheat     // long low buzz in the grips
    case wind         // soft pulse in both triggers
}

/// Raw controller state, sampled on demand (20 Hz control loop / calibration screen).
struct GamepadSnapshot: Equatable {
    var sticks = StickInput()
    var view = false   // "Options" in GameController terms
    var menu = false
    var a = false, b = false, x = false, y = false
    var lb = false, rb = false
    var l3 = false, r3 = false
    var share = false
    var dpadX: Double = 0, dpadY: Double = 0

    var leftTrigger: Double { sticks.leftTrigger }
    var rightTrigger: Double { sticks.rightTrigger }
}

/// Wraps the GameController framework: tracks the active extended gamepad (Xbox controller),
/// forwards button presses, exposes raw stick values, and plays rumble patterns (grips and, on
/// Xbox controllers, the trigger motors).
final class ControllerManager: ObservableObject {
    @Published private(set) var isConnected = false
    @Published private(set) var name = "No controller"
    @Published private(set) var batteryLevel: Float?
    @Published private(set) var hasShareButton = false
    @Published private(set) var hasTriggerRumble = false

    /// Called on the main queue when a button goes down (View: on release after a short tap).
    var onButton: ((ControllerButton) -> Void)?
    /// Called on the main queue when the active controller connects / disconnects.
    var onConnectionChange: ((Bool) -> Void)?

    private var controller: GCController?
    private var engines: [String: CHHapticEngine] = [:]
    private var players: [CHHapticPatternPlayer] = []
    private var observers: [NSObjectProtocol] = []
    private var viewPressedAt: CFTimeInterval?
    private var menuUsedDuringView = false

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
                              rightY: Double(pad.rightThumbstick.yAxis.value),
                              leftTrigger: Double(pad.leftTrigger.value),
                              rightTrigger: Double(pad.rightTrigger.value))
        s.view = pad.buttonOptions?.isPressed ?? false
        s.menu = pad.buttonMenu.isPressed
        s.a = pad.buttonA.isPressed
        s.b = pad.buttonB.isPressed
        s.x = pad.buttonX.isPressed
        s.y = pad.buttonY.isPressed
        s.lb = pad.leftShoulder.isPressed
        s.rb = pad.rightShoulder.isPressed
        s.l3 = pad.leftThumbstickButton?.isPressed ?? false
        s.r3 = pad.rightThumbstickButton?.isPressed ?? false
        s.share = (pad as? GCXboxGamepad)?.buttonShare?.isPressed ?? false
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

        struct Pulse { let count: Int; let duration: TimeInterval; let gap: TimeInterval; let intensity: Float; let sharpness: Float }
        let pulse: Pulse
        var locality: GCHapticsLocality = .default
        switch pattern {
        case .lowBattery: pulse = Pulse(count: 3, duration: 0.25, gap: 0.2, intensity: 0.7, sharpness: 0.5)
        case .failsafe:   pulse = Pulse(count: 2, duration: 0.6, gap: 0.2, intensity: 1.0, sharpness: 0.5)
        case .emergency:  pulse = Pulse(count: 1, duration: 1.0, gap: 0, intensity: 1.0, sharpness: 0.5)
        case .tap:        pulse = Pulse(count: 1, duration: 0.08, gap: 0, intensity: 0.5, sharpness: 0.5)
        case .overheat:   pulse = Pulse(count: 1, duration: 1.2, gap: 0, intensity: 0.6, sharpness: 0.1)
        case .ceiling:
            pulse = Pulse(count: 3, duration: 0.05, gap: 0.08, intensity: 1.0, sharpness: 1.0)
            locality = .rightTrigger
        case .linkWeak:
            pulse = Pulse(count: 2, duration: 0.15, gap: 0.15, intensity: 0.9, sharpness: 0.8)
            locality = .leftTrigger
        case .wind:
            pulse = Pulse(count: 1, duration: 0.3, gap: 0, intensity: 0.6, sharpness: 0.3)
            locality = .triggers
        }
        if locality != .default && !haptics.supportedLocalities.contains(locality) {
            locality = .default // no trigger motors: fall back to the grips
        }

        var events: [CHHapticEvent] = []
        for i in 0..<pulse.count {
            events.append(CHHapticEvent(
                eventType: .hapticContinuous,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: pulse.intensity),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: pulse.sharpness)
                ],
                relativeTime: Double(i) * (pulse.duration + pulse.gap),
                duration: pulse.duration))
        }

        let key = locality.rawValue
        if engines[key] == nil {
            let engine = haptics.createEngine(withLocality: locality)
            engine?.isAutoShutdownEnabled = true
            engines[key] = engine
        }
        guard let engine = engines[key] else { return }
        do {
            try engine.start()
            let player = try engine.makePlayer(with: CHHapticPattern(events: events, parameters: []))
            try player.start(atTime: CHHapticTimeImmediate)
            players.append(player)
            if players.count > 8 { players.removeFirst(players.count - 8) }
        } catch {
            engines[key] = nil // recreate next time (engine can be reset by the system)
        }
    }

    // MARK: - Private

    private func attach(_ c: GCController) {
        controller = c
        engines = [:]
        players = []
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
            bind(pad.leftTrigger, .lt)
            bind(pad.rightTrigger, .rt)
            bind(pad.dpad.up, .dpadUp)
            bind(pad.dpad.down, .dpadDown)
            bind(pad.dpad.left, .dpadLeft)
            bind(pad.dpad.right, .dpadRight)
            if let l3 = pad.leftThumbstickButton { bind(l3, .l3) }
            if let r3 = pad.rightThumbstickButton { bind(r3, .r3) }
            if let xbox = pad as? GCXboxGamepad, let share = xbox.buttonShare {
                // Claim Share while TelloVR is open (iOS would otherwise take a screenshot).
                share.preferredSystemGestureState = .disabled
                bind(share, .share)
                hasShareButton = true
            } else {
                hasShareButton = false
            }
            // View: a short tap alone cycles the HUD. Held together with Menu it is the emergency
            // stop (handled by the control loop), so a tap that involved Menu is ignored.
            let menu = pad.buttonMenu
            pad.buttonOptions?.preferredSystemGestureState = .disabled
            pad.buttonOptions?.pressedChangedHandler = { [weak self, weak menu] _, _, pressed in
                guard let self else { return }
                let menuDown = menu?.isPressed ?? false
                if pressed {
                    self.viewPressedAt = CACurrentMediaTime()
                    self.menuUsedDuringView = menuDown
                } else if let t = self.viewPressedAt {
                    self.viewPressedAt = nil
                    if CACurrentMediaTime() - t < 0.5 && !self.menuUsedDuringView && !menuDown {
                        self.onButton?(.view)
                    }
                }
            }
            pad.buttonMenu.pressedChangedHandler = { [weak self] _, _, pressed in
                if pressed, self?.viewPressedAt != nil { self?.menuUsedDuringView = true }
            }
        }
        hasTriggerRumble = c.haptics?.supportedLocalities.contains(.leftTrigger) ?? false
        onConnectionChange?(true)
    }

    private func bind(_ input: GCControllerButtonInput, _ button: ControllerButton) {
        input.pressedChangedHandler = { [weak self] _, _, pressed in
            if pressed { self?.onButton?(button) }
        }
    }

    private func detach() {
        controller = nil
        engines = [:]
        players = []
        isConnected = false
        name = "No controller"
        batteryLevel = nil
        hasShareButton = false
        hasTriggerRumble = false
        onConnectionChange?(false)
    }
}
