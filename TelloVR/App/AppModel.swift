import Foundation
import UIKit
import Combine
import QuartzCore
import CoreVideo

enum TurnDirection { case left, right }

enum ShotKind: String {
    case spin, orbit, dronie

    var label: String {
        switch self {
        case .spin: return "360° spin"
        case .orbit: return "Orbit"
        case .dronie: return "Fly back and up"
        }
    }
}

enum ComfortCheckState: Equatable {
    case asking
    case advice(ComfortAdvice)
}

enum WizardStep: Int, CaseIterable {
    case center, eyeSpacing, distortion, fov, screen, done

    var title: String {
        switch self {
        case .center: return "Headset setup 1/5 – Centre"
        case .eyeSpacing: return "2/5 – Eye spacing"
        case .distortion: return "3/5 – Straight lines"
        case .fov: return "4/5 – Field of view"
        case .screen: return "5/5 – Screen size"
        case .done: return "All set"
        }
    }

    var instructions: String {
        switch self {
        case .center:
            return "Put the phone in the headset. Look straight ahead and press A. (R3 re-centres any time.)"
        case .eyeSpacing:
            return "If the grid looks doubled, press D-pad ◀ ▶ until the lines merge into one. Then A."
        case .distortion:
            return "Press ◀ ▶ until the grid lines look straight, especially near the edges. Then A."
        case .fov:
            return "Turn your head slowly left and right. If the grid follows your head press ◀; if it rushes the other way press ▶. Stop when it stays still. Then A."
        case .screen:
            return "Pick a comfortable cinema screen size with ◀ ▶. Smaller = more comfortable. Then A."
        case .done:
            return "Saved. Press A to finish. You can run this again from Settings → VR comfort."
        }
    }
}

/// Central coordinator (main thread): owns settings, controller, drone client and all flight
/// safety and comfort logic. Actions (buttons, shots, wizard, recording…) live in
/// AppModel+Actions.swift.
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
    let recorder: FlightRecorder
    let headTracker = HeadTracker()
    let live = LiveRenderState()
    let batteries: BatteryTracker
    let voice = VoiceAnnouncer()

    @Published private(set) var status: ConnectionStatus = .idle
    @Published private(set) var telemetry = TelloState()
    @Published private(set) var wifiSNR: Int?
    @Published private(set) var isFlying = false
    @Published var speedMode: SpeedMode = .slow
    @Published private(set) var videoActive = false
    @Published private(set) var videoFPS = 0
    @Published var failsafeMessage: String?
    @Published private(set) var toast: String?
    @Published var networkHint: String?
    @Published private(set) var emergencyHoldProgress: Double = 0
    @Published var autoLanding = false

    @Published private(set) var linkScore = 0
    @Published private(set) var linkLevel: LinkLevel = .lost
    @Published private(set) var overheat: OverheatLevel = .normal
    @Published private(set) var positionIssue: PositionHoldIssue?
    @Published private(set) var windy = false
    @Published private(set) var atCeiling = false
    @Published private(set) var climbRate: Double = 0
    @Published private(set) var brightness: Double?

    @Published var isRecording = false
    @Published var recordingStartedAt: Date?
    @Published var activeShot: ShotKind?
    @Published var snapTurning = false
    @Published var comfortCheck: ComfortCheckState?
    @Published var wizardStep: WizardStep?

    var batteryPercent: Int? { telemetry.battery }
    var isLowBattery: Bool { (telemetry.battery ?? 100) <= AppModel.lowBatteryWarning }

    var preflightInputs: PreflightInputs {
        PreflightInputs(connected: status == .connected,
                        battery: telemetry.battery,
                        tempHigh: telemetry.tempHigh,
                        wifiSNR: wifiSNR,
                        controllerConnected: controllers.isConnected,
                        controllerBattery: controllers.batteryLevel,
                        videoActive: videoActive,
                        brightness: brightness)
    }

    var preflightItems: [PreflightItem] { Preflight.evaluate(preflightInputs) }

    // Internal state shared with AppModel+Actions.swift.
    var flipping = false
    var buttonCapture: ((ControllerButton) -> Void)?
    var smoother = MotionSmoother(rampTime: 0.5)
    var flick = FlickDetector()
    var shot: (kind: ShotKind, start: CFTimeInterval, yaw: YawAccumulator)?
    var snap: SnapTurnRunner?
    /// Set when the drone answers a command with "No valid imu" (its position hold isn't working).
    var imuInvalidUntil: CFTimeInterval = 0
    var failsafeWork: DispatchWorkItem?
    var failsafeDeadline: CFTimeInterval?
    var failsafeLanded = false
    var autoLandTriggered = false
    var suppressFlyingInferenceUntil: CFTimeInterval = 0
    var landRequestedAt: CFTimeInterval?
    var flightStartedAt: CFTimeInterval?
    var flewInVR = false

    private var controlTimer: Timer?
    private var comboStart: CFTimeInterval?
    private var emergencyFired = false
    private var lowBatteryWarned = false
    private var lastBatteryDecade: Int?
    private var batteryCheckedThisConnection = false
    private var toastWork: DispatchWorkItem?
    private var lastFPSSample: (time: CFTimeInterval, count: UInt64) = (0, 0)
    private var lastTick: CFTimeInterval = 0
    private var tickCount = 0
    private var lastStateAt: CFTimeInterval = 0
    private var lastHeight: (time: CFTimeInterval, cm: Int)?
    private var smoothedLink: Double = 0
    private var drift = DriftDetector()
    private let isRunningTests: Bool

    init() {
        isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        settings = AppSettings()
        controllers = ControllerManager()
        batteries = BatteryTracker()
        let store = FrameStore()
        frameStore = store
        let rec = FlightRecorder()
        recorder = rec
        client = TelloClient(frameStore: store, recorder: rec)

        controllers.onButton = { [weak self] button in self?.handleButton(button) }
        controllers.onConnectionChange = { [weak self] connected in self?.controllerConnectionChanged(connected) }
        client.onStatus = { [weak self] s in self?.handleStatus(s) }
        client.onState = { [weak self] s in self?.handleState(s) }
        client.onWifi = { [weak self] snr in self?.wifiSNR = snr }
        client.onNetworkError = { [weak self] msg in self?.networkHint = msg }
        client.onDiscovered = { [weak self] ip in
            guard let self else { return }
            self.settings.droneIP = ip
            self.showToast("Found the drone at \(ip)")
        }
        recorder.onEvent = { [weak self] event in self?.handleRecorderEvent(event) }

        if !isRunningTests {
            client.start(host: settings.droneIP, autoFind: settings.autoFindDrone)
            let timer = Timer(timeInterval: AppModel.controlRate, repeats: true) { [weak self] _ in
                self?.controlTick()
            }
            RunLoop.main.add(timer, forMode: .common) // keeps running while sliders are dragged
            controlTimer = timer
        }
    }

    func reconnect() {
        networkHint = nil
        client.start(host: settings.droneIP, autoFind: settings.autoFindDrone)
    }

    func speak(_ text: String, key: String, every: TimeInterval = 8, urgent: Bool = false) {
        voice.enabled = settings.voiceEnabled && !isRunningTests
        voice.say(text, key: key, every: every, urgent: urgent)
    }

    // MARK: - Flying state transitions

    func setFlying(_ flying: Bool) {
        guard flying != isFlying else { return }
        isFlying = flying
        let now = CACurrentMediaTime()
        if flying {
            flightStartedAt = now
            flewInVR = settings.vrMode
            batteries.flightStarted(percent: telemetry.battery)
            lastBatteryDecade = telemetry.battery.map { $0 / 10 }
        } else {
            batteries.flightEnded(percent: telemetry.battery)
            autoLanding = false
            if activeShot != nil { endShot(aborted: true) }
            let duration = flightStartedAt.map { now - $0 } ?? 0
            flightStartedAt = nil
            drift.reset()
            if windy { windy = false }
            if settings.comfortCheckEnabled && flewInVR && duration >= 30 && wizardStep == nil {
                comfortCheck = .asking
                speak("Landed. How do you feel? A fine. X a bit off. B queasy.", key: "comfortAsk", every: 5)
            }
        }
    }

    // MARK: - 20 Hz control loop

    private func controlTick() {
        let now = CACurrentMediaTime()
        let dt = lastTick > 0 ? now - lastTick : AppModel.controlRate
        lastTick = now
        tickCount &+= 1
        var target = RCCommand.neutral
        var pilotIdle = true

        if let snap = controllers.snapshot() {
            // Emergency: hold View + Menu together for 1 s (fixed, can't be remapped).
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
            profile.speedScale = settings.beginnerMode ? min(speedMode.scale, SpeedMode.slow.scale) : speedMode.scale
            var rc = RCCommand.from(sticks: snap.sticks, profile: profile, layout: settings.layout)
            pilotIdle = rc.isNeutral

            if settings.snapTurnsOnly {
                // Quest-style: flick the turn stick to snap turn; no smooth turning at all.
                let f = flick.update(settings.layout.turn.read(snap.sticks))
                if f != 0 && buttonCapture == nil && wizardStep == nil { snapTurn(f > 0 ? .right : .left) }
                rc = rc.with(yaw: 0)
            } else {
                rc = rc.with(yaw: Int((Double(rc.yaw) * StickMath.clamp(settings.turnLimit, 0.1, 1)).rounded()))
            }
            // Overlays use the controller for menus: don't fly by accident meanwhile.
            if buttonCapture != nil || wizardStep != nil || comfortCheck != nil { rc = .neutral }
            target = rc
        } else if let deadline = failsafeDeadline {
            let remaining = max(0, deadline - now)
            let text = String(format: "CONTROLLER LOST – hovering, landing in %.0f s", remaining.rounded(.up))
            if failsafeMessage != text { failsafeMessage = text }
        }

        target = applyCeiling(target)

        if shot != nil {
            if !pilotIdle {
                endShot(aborted: true) // any stick input takes control back
            } else {
                target = shotCommand(now: now)
            }
        }

        smoother.rampTime = settings.rampTime
        var out: RCCommand
        if var s = snap {
            // Snap turn in progress: it owns the sticks until it's done (well under a second).
            out = s.step(time: now, droneYaw: telemetry.yaw.map(Double.init))
            snap = s
            smoother.reset()
            if s.phase == .done { finishSnapTurn() }
        } else {
            out = smoother.step(toward: target, dt: dt)
        }
        if autoLanding || flipping || !isFlying {
            smoother.reset()
            if snap != nil { finishSnapTurn() }
            out = autoLanding || flipping ? .neutral : target
        }

        if status.isActive && !flipping {
            client.sendRC(out) // also the keep-alive (Tello auto-lands after 15 s of silence)
        }

        // Comfort vignette input.
        live.motionAmount = isFlying ? max(out.translationAmount, min(1, out.turnAmount * 1.5)) : 0
        if isFlying && settings.vrMode { flewInVR = true }

        // Wind / drift.
        if drift.update(time: now, flying: isFlying && shot == nil && !snapTurning,
                        pilotIdle: target.isNeutral && out.isNeutral,
                        speedX: telemetry.speedX, speedY: telemetry.speedY,
                        pitch: telemetry.pitch, roll: telemetry.roll) {
            windy = drift.isWindy
            if windy {
                controllers.rumble(.wind)
                speak("The drone is drifting.", key: "wind", every: 30)
            }
        }

        // Video state, fps and link quality (about every 0.5 s).
        if tickCount % 10 == 0 {
            let active = frameStore.secondsSinceLastFrame < 1.0
            if active != videoActive { videoActive = active }
            let count = frameStore.frameCount
            if lastFPSSample.time > 0 {
                let span = now - lastFPSSample.time
                let fps = span > 0 ? Int((Double(count &- lastFPSSample.count) / span).rounded()) : 0
                if fps != videoFPS { videoFPS = fps }
            }
            lastFPSSample = (now, count)
            updateLinkQuality(now: now)
        }
        if tickCount % 20 == 0 { sampleBrightness() }
        if tickCount % 100 == 0 { controllers.refreshBattery() }
    }

    /// Height ceiling: stops climbing just below the limit, and gently descends if above it.
    private func applyCeiling(_ rc: RCCommand) -> RCCommand {
        guard isFlying, let h = telemetry.height else {
            if atCeiling { atCeiling = false }
            return rc
        }
        let ceiling = Int(settings.effectiveCeilingMeters * 100)
        let near = h >= ceiling - 15
        var out = rc
        if near && out.throttle > 0 {
            if !atCeiling {
                controllers.rumble(.ceiling)
                speak("Height limit.", key: "ceiling", every: 6)
            }
            out = out.with(throttle: 0)
        }
        if h > ceiling + 40 { out = out.with(throttle: min(out.throttle, -30)) }
        if near != atCeiling { atCeiling = near }
        return out
    }

    private func updateLinkQuality(now: CFTimeInterval) {
        let heard = min(lastStateAt > 0 ? now - lastStateAt : .infinity, frameStore.secondsSinceLastFrame)
        let raw = Double(LinkQuality.score(wifiSNR: wifiSNR, videoFPS: videoFPS, secondsSinceHeard: heard))
        smoothedLink = smoothedLink == 0 ? raw : smoothedLink * 0.6 + raw * 0.4
        let score = Int(smoothedLink.rounded())
        if score != linkScore { linkScore = score }
        let level = LinkQuality.level(score: score, connected: status == .connected)
        if level != linkLevel {
            let previous = linkLevel
            linkLevel = level
            if isFlying && level == .weak && previous > .weak {
                controllers.rumble(.linkWeak)
                speak("Signal weak. Turn back.", key: "linkWeak", every: 10, urgent: true)
            }
        }
    }

    /// Average brightness of the latest frame (0…1), from an 8×8 sample grid. Used to warn when it
    /// is too dark for the drone's downward position sensor.
    private func sampleBrightness() {
        guard frameStore.secondsSinceLastFrame < 1, let pb = frameStore.current().buffer,
              CVPixelBufferGetPixelFormatType(pb) == kCVPixelFormatType_32BGRA else { return }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb), bpr = CVPixelBufferGetBytesPerRow(pb)
        guard w > 16, h > 16 else { return }
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var sum = 0.0
        for gy in 0..<8 {
            for gx in 0..<8 {
                let x = (gx * 2 + 1) * w / 16, y = (gy * 2 + 1) * h / 16
                let p = bytes + y * bpr + x * 4
                sum += 0.0722 * Double(p[0]) + 0.7152 * Double(p[1]) + 0.2126 * Double(p[2])
            }
        }
        let value = sum / 64 / 255
        if brightness == nil || abs((brightness ?? 0) - value) > 0.01 { brightness = value }
    }

    // MARK: - Drone callbacks

    private func handleStatus(_ new: ConnectionStatus) {
        let old = status
        status = new
        UIApplication.shared.isIdleTimerDisabled = new.isActive // screen never sleeps while connected
        switch new {
        case .connected:
            networkHint = nil
            if old == .linkLost { showToast("Drone link restored"); speak("Link restored.", key: "link", every: 3) }
            if old != .linkLost { batteryCheckedThisConnection = false }
        case .linkLost:
            linkLevel = .lost
            if isFlying {
                controllers.rumble(.failsafe)
                showToast("Drone link lost – reconnecting (Tello lands itself after 15 s)")
                speak("Drone link lost.", key: "link", every: 3, urgent: true)
            }
        default:
            linkLevel = .lost
        }
    }

    private func handleState(_ s: TelloState) {
        telemetry = s
        let now = CACurrentMediaTime()
        lastStateAt = now
        live.droneRoll = Double(s.roll ?? 0)
        live.dronePitch = Double(s.pitch ?? 0)

        if let h = s.height {
            if isFlying, let t = landRequestedAt, now - t > 1.5, h <= 0 {
                landRequestedAt = nil
                setFlying(false)
            }
            // App restarted mid-flight, or a missed "ok": treat clearly airborne as flying so
            // failsafe and auto-land still protect the drone.
            if !isFlying, h >= 30, now > suppressFlyingInferenceUntil {
                setFlying(true)
            }
            if let last = lastHeight, now - last.time > 0.05 {
                let rate = Double(h - last.cm) / 100 / (now - last.time)
                climbRate = climbRate * 0.6 + rate * 0.4
            }
            lastHeight = (now, h)
        }

        if let b = s.battery {
            if !batteryCheckedThisConnection {
                batteryCheckedThisConnection = true
                if !isFlying { batteries.batteryFitted(percent: b) }
            }
            if b > AppModel.lowBatteryWarning + 5 {
                lowBatteryWarned = false
                autoLandTriggered = false
            }
            if isFlying && settings.voiceBatteryCallouts, b <= 60, b > AppModel.lowBatteryWarning {
                let decade = b / 10
                if let last = lastBatteryDecade, decade < last {
                    speak("Battery \(b) percent.", key: "battery", every: 20)
                }
                lastBatteryDecade = decade
            }
            if b <= AppModel.lowBatteryWarning && !lowBatteryWarned {
                lowBatteryWarned = true
                controllers.rumble(.lowBattery)
                speak("Battery \(b) percent. Land soon.", key: "batteryLow", every: 30, urgent: true)
            }
            if b <= AppModel.autoLandBattery && isFlying && !autoLandTriggered {
                autoLandTriggered = true
                autoLanding = true
                controllers.rumble(.failsafe)
                speak("Battery \(b) percent. Auto landing.", key: "autoLand", every: 10, urgent: true)
                land(reason: "Battery \(b)% – auto-landing")
            }
        }

        // Overheat with 3 °C hysteresis.
        var level = OverheatLevel.from(tempHigh: s.tempHigh)
        if level < overheat, let t = s.tempHigh {
            let threshold = overheat == .hot ? OverheatLevel.hotAt : OverheatLevel.warmAt
            if t > threshold - 3 { level = overheat }
        }
        if level != overheat {
            let rising = level > overheat
            overheat = level
            if rising {
                controllers.rumble(.overheat)
                if level == .hot {
                    speak(isFlying ? "Drone overheating. Land now." : "Drone overheating. Switch it off to cool.",
                          key: "heat", every: 20, urgent: true)
                } else {
                    speak(isFlying ? "Drone is getting hot." : "Drone is getting hot. Take off soon or switch it off.",
                          key: "heat", every: 30)
                }
            }
        }

        let issue = PositionHoldIssue.evaluate(flying: isFlying, tof: s.tof, brightness: brightness,
                                               droneReportedNoIMU: now < imuInvalidUntil)
        if issue != positionIssue {
            positionIssue = issue
            if let issue {
                controllers.rumble(.wind)
                speak(issue.spoken, key: "vps", every: 20)
            }
        }
    }

    // MARK: - Toast

    func showToast(_ text: String) {
        toast = text
        toastWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.toast = nil }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8, execute: work)
    }
}
