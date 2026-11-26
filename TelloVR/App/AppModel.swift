import Foundation
import UIKit
import Combine
import QuartzCore

/// Central coordinator (main thread): owns settings, controller, drone client and the flight
/// safety logic (failsafe, low-battery warning, auto-land, emergency stop).
final class AppModel: ObservableObject {
    static let lowBatteryWarning = 20
    static let autoLandBattery = 10
    static let failsafeLandDelay: TimeInterval = 3.0
    static let emergencyHoldTime: CFTimeInterval = 1.0
    static let controlRate: TimeInterval = 1.0 / 20.0 // 20 Hz

    let settings: AppSettings
    let controllers: ControllerManager
    let frameStore: FrameStore
    let client: TelloClient

    @Published private(set) var status: ConnectionStatus = .idle
    @Published private(set) var telemetry = TelloState()
    @Published private(set) var wifiSNR: Int?
    @Published private(set) var isFlying = false
    @Published private(set) var speedMode: SpeedMode = .slow
    @Published private(set) var videoActive = false
    @Published private(set) var videoFPS = 0
    @Published private(set) var failsafeMessage: String?
    @Published private(set) var toast: String?
    @Published private(set) var networkHint: String?
    @Published private(set) var emergencyHoldProgress: Double = 0
    @Published private(set) var autoLanding = false

    var batteryPercent: Int? { telemetry.battery }
    var isLowBattery: Bool { (telemetry.battery ?? 100) <= AppModel.lowBatteryWarning }

    private var controlTimer: Timer?
    private var comboStart: CFTimeInterval?
    private var emergencyFired = false
    private var failsafeWork: DispatchWorkItem?
    private var failsafeDeadline: CFTimeInterval?
    private var failsafeLanded = false
    private var lowBatteryWarned = false
    private var autoLandTriggered = false
    private var suppressFlyingInferenceUntil: CFTimeInterval = 0
    private var landRequestedAt: CFTimeInterval?
    private var toastWork: DispatchWorkItem?
    private var lastFPSSample: (time: CFTimeInterval, count: UInt64) = (0, 0)
    private var tickCount = 0
    private let isRunningTests: Bool

    init() {
        isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        settings = AppSettings()
        controllers = ControllerManager()
        let store = FrameStore()
        frameStore = store
        client = TelloClient(frameStore: store)

        controllers.onButton = { [weak self] button in self?.handleButton(button) }
        controllers.onConnectionChange = { [weak self] connected in self?.controllerConnectionChanged(connected) }
        client.onStatus = { [weak self] s in self?.handleStatus(s) }
        client.onState = { [weak self] s in self?.handleState(s) }
        client.onWifi = { [weak self] snr in self?.wifiSNR = snr }
        client.onNetworkError = { [weak self] msg in self?.networkHint = msg }

        if !isRunningTests {
            client.start(host: settings.droneIP)
            let timer = Timer(timeInterval: AppModel.controlRate, repeats: true) { [weak self] _ in
                self?.controlTick()
            }
            RunLoop.main.add(timer, forMode: .common) // keeps running while sliders are dragged
            controlTimer = timer
        }
    }

    // MARK: - User actions

    func reconnect() {
        networkHint = nil
        client.start(host: settings.droneIP)
    }

    func takeOff() {
        guard status == .connected else { showToast("Not connected to the drone"); return }
        guard !isFlying else { return }
        guard controllers.isConnected else { showToast("Connect the controller before take-off"); return }
        if let b = telemetry.battery, b <= AppModel.autoLandBattery + 5 {
            showToast("Battery too low to take off (\(b)%)")
            return
        }
        showToast("Taking off…")
        failsafeLanded = false
        client.send("takeoff", timeout: 20) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success:
                self.isFlying = true
                self.landRequestedAt = nil
                self.showToast("Airborne – hovering")
            case .failure(let e):
                self.showToast("Take-off failed: \(e.text)")
            }
        }
    }

    func land(reason: String? = nil) {
        guard status.isActive else { return }
        landRequestedAt = CACurrentMediaTime()
        suppressFlyingInferenceUntil = CACurrentMediaTime() + 10
        showToast(reason ?? "Landing…")
        client.send("land", timeout: 15, immediate: true) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success:
                self.isFlying = false
                self.autoLanding = false
            case .failure(.superseded):
                break
            case .failure(let e):
                self.showToast("Land: \(e.text) – press B again")
                if self.autoLanding {
                    // Retry on the next state packet; give the pilot the sticks back meanwhile.
                    self.autoLanding = false
                    self.autoLandTriggered = false
                }
            }
        }
    }

    func emergencyStop() {
        client.emergency()
        isFlying = false
        suppressFlyingInferenceUntil = CACurrentMediaTime() + 10
        controllers.rumble(.emergency)
        showToast("EMERGENCY STOP – motors off")
    }

    func toggleVR() {
        settings.vrMode.toggle()
    }

    func setSpeedMode(_ mode: SpeedMode) {
        guard mode != speedMode else { return }
        speedMode = mode
        controllers.rumble(.tap)
        showToast("Speed: \(mode.label)")
    }

    // MARK: - Controller

    private func handleButton(_ button: ControllerButton) {
        switch button {
        case .a: takeOff()
        case .b: land()
        case .y: toggleVR()
        case .lb: setSpeedMode(.slow)
        case .rb: setSpeedMode(.normal)
        case .dpadUp: flip("f")
        case .dpadDown: flip("b")
        case .dpadLeft: flip("l")
        case .dpadRight: flip("r")
        case .x: break
        }
    }

    private func flip(_ direction: String) {
        guard isFlying else { return }
        guard settings.flipsEnabled else { showToast("Flips are disabled (Settings → Flight)"); return }
        if let b = telemetry.battery, b < 50 { showToast("Flips need ≥50% battery"); return }
        client.send("flip \(direction)", timeout: 6) { [weak self] result in
            if case .failure(let e) = result { self?.showToast("Flip failed: \(e.text)") }
        }
    }

    private func controllerConnectionChanged(_ connected: Bool) {
        if connected {
            if failsafeWork != nil || failsafeLanded {
                failsafeWork?.cancel()
                failsafeWork = nil
                failsafeDeadline = nil
                failsafeMessage = nil
                failsafeLanded = false
                controllers.rumble(.failsafe)
                showToast("Controller reconnected")
            } else {
                showToast("Controller connected")
            }
        } else {
            if isFlying { startFailsafe() } else { showToast("Controller disconnected") }
        }
    }

    /// Controller lost in flight: hover immediately, land after 3 s unless it comes back.
    private func startFailsafe() {
        client.sendRC(.neutral)
        failsafeDeadline = CACurrentMediaTime() + AppModel.failsafeLandDelay
        failsafeMessage = "CONTROLLER LOST – hovering"
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.failsafeWork = nil
            self.failsafeDeadline = nil
            guard !self.controllers.isConnected else { return }
            self.failsafeLanded = true
            self.failsafeMessage = "CONTROLLER LOST – landing"
            self.land(reason: "Failsafe: landing")
        }
        failsafeWork?.cancel()
        failsafeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + AppModel.failsafeLandDelay, execute: work)
    }

    // MARK: - 20 Hz control loop

    private func controlTick() {
        let now = CACurrentMediaTime()
        tickCount &+= 1
        var rc = RCCommand.neutral

        if let snap = controllers.snapshot() {
            // Emergency: hold View + Menu together for 1 s.
            if snap.view && snap.menu {
                let start = comboStart ?? now
                comboStart = start
                let progress = min(1, (now - start) / AppModel.emergencyHoldTime)
                if abs(progress - emergencyHoldProgress) > 0.01 { emergencyHoldProgress = progress }
                if progress >= 1 && !emergencyFired {
                    emergencyFired = true
                    emergencyStop()
                }
            } else {
                comboStart = nil
                emergencyFired = false
                if emergencyHoldProgress != 0 { emergencyHoldProgress = 0 }
            }

            var profile = settings.controlProfileBase
            profile.speedScale = speedMode.scale
            rc = RCCommand.from(sticks: snap.sticks, profile: profile)
            if autoLanding { rc = .neutral } // don't fight the auto-land
        } else if let deadline = failsafeDeadline {
            let remaining = max(0, deadline - now)
            let text = String(format: "CONTROLLER LOST – hovering, landing in %.0f s", remaining.rounded(.up))
            if failsafeMessage != text { failsafeMessage = text }
        }

        if status.isActive {
            client.sendRC(rc) // also the keep-alive (Tello auto-lands after 15 s of silence)
        }

        // Video state + fps (about every 0.5 s).
        if tickCount % 10 == 0 {
            let active = frameStore.secondsSinceLastFrame < 1.0
            if active != videoActive { videoActive = active }
            let count = frameStore.frameCount
            if lastFPSSample.time > 0 {
                let dt = now - lastFPSSample.time
                let fps = dt > 0 ? Int((Double(count &- lastFPSSample.count) / dt).rounded()) : 0
                if fps != videoFPS { videoFPS = fps }
            }
            lastFPSSample = (now, count)
        }
        if tickCount % 100 == 0 { controllers.refreshBattery() }
    }

    // MARK: - Drone callbacks

    private func handleStatus(_ new: ConnectionStatus) {
        let old = status
        status = new
        UIApplication.shared.isIdleTimerDisabled = new.isActive // screen never sleeps while connected
        switch new {
        case .connected:
            networkHint = nil
            if old == .linkLost { showToast("Drone link restored") }
        case .linkLost:
            if isFlying {
                controllers.rumble(.failsafe)
                showToast("Drone link lost – reconnecting (Tello lands itself after 15 s)")
            }
        default:
            break
        }
    }

    private func handleState(_ s: TelloState) {
        telemetry = s
        let now = CACurrentMediaTime()

        if let h = s.height {
            if isFlying, let t = landRequestedAt, now - t > 1.5, h <= 0 {
                isFlying = false
                autoLanding = false
                landRequestedAt = nil
            }
            // App restarted mid-flight, or a missed "ok": treat clearly airborne as flying so
            // failsafe and auto-land still protect the drone.
            if !isFlying, h >= 30, now > suppressFlyingInferenceUntil {
                isFlying = true
            }
        }

        if let b = s.battery {
            if b > AppModel.lowBatteryWarning + 5 {
                lowBatteryWarned = false
                autoLandTriggered = false
            }
            if b <= AppModel.lowBatteryWarning && !lowBatteryWarned {
                lowBatteryWarned = true
                controllers.rumble(.lowBattery)
            }
            if b <= AppModel.autoLandBattery && isFlying && !autoLandTriggered {
                autoLandTriggered = true
                autoLanding = true
                controllers.rumble(.failsafe)
                land(reason: "Battery \(b)% – auto-landing")
            }
        }
    }

    // MARK: - Toast

    func showToast(_ text: String) {
        toast = text
        toastWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.toast = nil }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
    }
}
