import Foundation
import QuartzCore

/// Everything the pilot can trigger: flight commands, comfort features, shots, recording,
/// overlays (comfort check, headset wizard) and drone Wi-Fi setup.
extension AppModel {

    // MARK: - Buttons

    func handleButton(_ button: ControllerButton) {
        if let capture = buttonCapture { capture(button); return }
        if wizardStep != nil { wizardButton(button); return }
        if comfortCheck != nil { comfortButton(button); return }
        if button == .view { cycleHUD(); return }
        if (button == .lt || button == .rt) && settings.layout.usesTriggersAsAxis { return }

        let action = settings.layout.action(for: button)
        if shot != nil && action != .land && action != .none {
            endShot(aborted: true) // any button stops a shot (land still lands)
            return
        }
        perform(action)
    }

    func perform(_ action: FlightAction) {
        switch action {
        case .none: break
        case .takeOff: takeOff()
        case .land: land()
        case .toggleVR: toggleVR()
        case .speedSlow: setSpeedMode(.slow)
        case .speedNormal: setSpeedMode(.normal)
        case .toggleSpeed: setSpeedMode(speedMode == .slow ? .normal : .slow)
        case .snapLeft: snapTurn(.left)
        case .snapRight: snapTurn(.right)
        case .recenterView: recenterView()
        case .record: toggleRecording()
        case .snapshot: takeSnapshot()
        case .speakStatus: speakStatus()
        case .cycleHUD: cycleHUD()
        case .shotSpin: startShot(.spin)
        case .shotOrbit: startShot(.orbit)
        case .shotDronie: startShot(.dronie)
        case .flipForward: flip("f")
        case .flipBack: flip("b")
        case .flipLeft: flip("l")
        case .flipRight: flip("r")
        }
    }

    /// Remapping screen: the next button press goes to `handler` instead of flying.
    func beginButtonCapture(_ handler: @escaping (ControllerButton) -> Void) {
        buttonCapture = handler
    }

    func endButtonCapture() {
        buttonCapture = nil
    }

    // MARK: - Flight

    func takeOff() {
        guard status == .connected else { showToast("Not connected to the drone"); return }
        guard !isFlying else { return }
        if let fail = Preflight.firstFailure(preflightItems) {
            showToast("Can't take off: \(fail.title). \(fail.detail)")
            speak("Can't take off. \(fail.title).", key: "takeoffBlocked", every: 3)
            return
        }
        showToast("Taking off…")
        speak("Taking off.", key: "takeoff", every: 3)
        failsafeLanded = false
        client.send("takeoff", timeout: 20) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success:
                self.landRequestedAt = nil
                self.setFlying(true)
                self.showToast("Airborne – hovering")
            case .failure(let e):
                self.noteDroneError(e)
                if case .drone(let text) = e, PositionHoldIssue.isNoIMUError(text) {
                    self.showToast("Take-off refused: the drone's position sensing isn't working. Try more light, a patterned surface, or calibrate the IMU in the Tello app.")
                } else {
                    self.showToast("Take-off failed: \(e.text)")
                }
            }
        }
    }

    func land(reason: String? = nil) {
        guard status.isActive else { return }
        if shot != nil { endShot(aborted: true) }
        landRequestedAt = CACurrentMediaTime()
        suppressFlyingInferenceUntil = CACurrentMediaTime() + 10
        showToast(reason ?? "Landing…")
        client.send("land", timeout: 15, immediate: true) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success:
                self.setFlying(false)
                self.autoLanding = false
            case .failure(.superseded):
                break
            case .failure(let e):
                self.noteDroneError(e)
                self.showToast("Land: \(e.text) – press land again")
                if self.autoLanding {
                    // Retry on the next state packet; give the pilot the sticks back meanwhile.
                    self.autoLanding = false
                    self.autoLandTriggered = false
                }
            }
        }
    }

    func emergencyStop() {
        if shot != nil { endShot(aborted: true) }
        client.emergency()
        suppressFlyingInferenceUntil = CACurrentMediaTime() + 10
        setFlying(false)
        comfortCheck = nil
        controllers.rumble(.emergency)
        showToast("EMERGENCY STOP – motors off")
        speak("Emergency stop.", key: "emergency", every: 2, urgent: true)
    }

    func toggleVR() {
        settings.vrMode.toggle()
        if settings.vrMode {
            headTracker.recenter()
            if !settings.headsetSetupDone { showToast("Tip: run Headset setup (Settings → VR comfort)") }
        }
    }

    func setSpeedMode(_ mode: SpeedMode) {
        guard mode != speedMode else { return }
        if mode == .normal && settings.beginnerMode {
            showToast("Beginner mode keeps the speed at 40%")
            return
        }
        speedMode = mode
        controllers.rumble(.tap)
        showToast("Speed: \(mode.label)")
        speak(mode == .slow ? "Slow." : "Normal speed.", key: "speed", every: 1)
    }

    func recenterView() {
        headTracker.recenter()
        controllers.rumble(.tap)
        showToast("View re-centred")
    }

    func cycleHUD() {
        settings.hudLevel = settings.hudLevel.next
        showToast("HUD: \(settings.hudLevel.label)")
    }

    // MARK: - Snap turns and flips (view fades to black while they happen)

    /// Snap turn: the view fades out, the drone turns by the snap angle using stick (rc) yaw, then
    /// the view fades back in. Driven by the 20 Hz control loop (see SnapTurnRunner). The SDK's own
    /// cw/ccw commands aren't used because the Tello refuses them ("No valid imu") whenever its
    /// position hold isn't working – exactly when you still need to turn.
    func snapTurn(_ direction: TurnDirection) {
        guard isFlying, status == .connected, snap == nil, !flipping, shot == nil, !autoLanding else { return }
        let fade = settings.vrMode
        snap = SnapTurnRunner(direction: direction == .right ? 1 : -1,
                              angle: Double(max(10, min(180, settings.snapAngle))),
                              start: CACurrentMediaTime(),
                              fadeTime: fade ? 0.16 : 0)
        snapTurning = true
        smoother.reset()
        if fade { live.sceneFadeTarget = 0 }
    }

    func finishSnapTurn() {
        snap = nil
        snapTurning = false
        live.sceneFadeTarget = 1
    }

    /// Records the drone's "No valid imu" answer so the HUD can explain the drifting.
    func noteDroneError(_ error: TelloError) {
        guard case .drone(let text) = error, PositionHoldIssue.isNoIMUError(text) else { return }
        imuInvalidUntil = CACurrentMediaTime() + 20
    }

    func flip(_ direction: String) {
        guard isFlying, !flipping, !snapTurning else { return }
        guard settings.flipsEnabled else { showToast("Flips are off (Settings → Flight & safety)"); return }
        guard !settings.beginnerMode else { showToast("Flips are off in beginner mode"); return }
        if let b = telemetry.battery, b < 50 {
            showToast("Flips need at least 50% battery (now \(b)%)")
            speak("Not enough battery to flip.", key: "flipGuard", every: 3)
            return
        }
        if let h = telemetry.height, h < 100 {
            showToast("Climb above 1 m before flipping")
            return
        }
        flipping = true
        smoother.reset()
        if settings.vrMode { live.sceneFadeTarget = 0 } // a flip in VR is instant motion sickness
        client.send("flip \(direction)", timeout: 6) { [weak self] result in
            guard let self else { return }
            self.flipping = false
            self.live.sceneFadeTarget = 1
            if case .failure(let e) = result {
                self.noteDroneError(e)
                self.showToast("Flip failed: \(e.text)")
            }
        }
    }

    // MARK: - One-button shots (scripted rc, any stick input cancels)

    func startShot(_ kind: ShotKind) {
        guard isFlying, status == .connected else { showToast("Shots work while flying"); return }
        guard shot == nil, !snapTurning, !flipping, !autoLanding else { return }
        if let b = telemetry.battery, b < 25 { showToast("Battery too low for a shot"); return }
        if kind != .spin, let h = telemetry.height, h < 80 { showToast("Climb above 0.8 m first"); return }
        if linkLevel == .weak || linkLevel == .lost { showToast("Signal too weak for a shot"); return }
        var acc = YawAccumulator()
        if let y = telemetry.yaw { acc.update(Double(y)) }
        shot = (kind, CACurrentMediaTime(), acc)
        activeShot = kind
        live.forceCinema = settings.vrMode // spins and orbits are sickness triggers
        showToast("\(kind.label) – move a stick to cancel")
        speak(kind.label + ".", key: "shot", every: 2)
    }

    func shotCommand(now: CFTimeInterval) -> RCCommand {
        guard var s = shot else { return .neutral }
        if let y = telemetry.yaw { s.yaw.update(Double(y)) }
        shot = s
        let elapsed = now - s.start
        switch s.kind {
        case .spin:
            if abs(s.yaw.total) >= 350 || elapsed > 15 { endShot(aborted: false); return .neutral }
            return RCCommand(roll: 0, pitch: 0, throttle: 0, yaw: 45)
        case .orbit:
            if abs(s.yaw.total) >= 350 || elapsed > 25 { endShot(aborted: false); return .neutral }
            return RCCommand(roll: 30, pitch: 0, throttle: 0, yaw: -40)
        case .dronie:
            if elapsed > 4.5 { endShot(aborted: false); return .neutral }
            return RCCommand(roll: 0, pitch: -35, throttle: atCeiling ? 0 : 30, yaw: 0)
        }
    }

    func endShot(aborted: Bool) {
        guard let s = shot else { return }
        shot = nil
        activeShot = nil
        live.forceCinema = false
        smoother.reset()
        showToast(aborted ? "\(s.kind.label) cancelled" : "\(s.kind.label) done")
    }

    // MARK: - Recording, photos, voice status

    func toggleRecording() {
        if recorder.isRecording {
            recorder.stop()
        } else {
            recorder.keepCopy = settings.keepRecordingCopy
            recorder.start()
        }
    }

    func handleRecorderEvent(_ event: FlightRecorder.Event) {
        switch event {
        case .started:
            isRecording = true
            recordingStartedAt = Date()
            controllers.rumble(.tap)
            showToast("● Recording")
            speak("Recording.", key: "rec", every: 1)
        case .stopped(let saved, let message):
            isRecording = false
            recordingStartedAt = nil
            showToast(message)
            speak(saved ? "Recording saved." : "Recording stopped.", key: "rec", every: 1)
        }
    }

    func takeSnapshot() {
        guard let buffer = frameStore.current().buffer, frameStore.secondsSinceLastFrame < 2 else {
            showToast("No video to photograph")
            return
        }
        controllers.rumble(.tap)
        MediaSaver.savePhoto(buffer) { [weak self] _, message in
            self?.showToast(message)
        }
    }

    func speakStatus() {
        var parts: [String] = []
        if let b = telemetry.battery { parts.append("Battery \(b) percent.") }
        if let h = telemetry.height { parts.append(String(format: "Height %.1f metres.", Double(h) / 100)) }
        parts.append("Signal \(linkLevel.label.lowercased()).")
        if let t = telemetry.flightTime, t > 0 { parts.append("\(t / 60) minutes \(t % 60) seconds flying.") }
        if let c = controllers.batteryLevel, c >= 0, c < 0.2 { parts.append("Controller battery low.") }
        speak(parts.joined(separator: " "), key: "status", every: 1, urgent: true)
    }

    // MARK: - Controller failsafe

    func controllerConnectionChanged(_ connected: Bool) {
        if connected {
            if failsafeWork != nil || failsafeLanded {
                failsafeWork?.cancel()
                failsafeWork = nil
                failsafeDeadline = nil
                failsafeMessage = nil
                failsafeLanded = false
                controllers.rumble(.failsafe)
                showToast("Controller reconnected")
                speak("Controller reconnected.", key: "pad", every: 2)
            } else {
                showToast("Controller connected")
            }
        } else {
            if isFlying { startFailsafe() } else { showToast("Controller disconnected") }
        }
    }

    /// Controller lost in flight: hover immediately, land after 3 s unless it comes back.
    private func startFailsafe() {
        if shot != nil { endShot(aborted: true) }
        smoother.reset()
        client.sendRC(.neutral)
        failsafeDeadline = CACurrentMediaTime() + AppModel.failsafeLandDelay
        failsafeMessage = "CONTROLLER LOST – hovering"
        speak("Controller lost. Hovering.", key: "pad", every: 2, urgent: true)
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

    // MARK: - Comfort check (after each VR flight)

    func comfortButton(_ button: ControllerButton) {
        guard let state = comfortCheck else { return }
        switch state {
        case .asking:
            switch button {
            case .a: answerComfort(.fine)
            case .x: answerComfort(.bitOff)
            case .b: answerComfort(.queasy)
            default: break
            }
        case .advice(let advice):
            if button == .y, let offer = advice.offer {
                settings.applyComfortPreset(offer)
                settings.comfortStreak = 0
                showToast("Comfort: \(offer.label)")
                comfortCheck = nil
            } else if button == .a || button == .b {
                comfortCheck = nil
            }
        }
    }

    func answerComfort(_ answer: ComfortAnswer) {
        let advice = ComfortAdvisor.advise(answer, preset: settings.comfortPreset, streak: settings.comfortStreak)
        settings.comfortStreak = advice.streak
        if let auto = advice.autoApply { settings.applyComfortPreset(auto) }
        comfortCheck = .advice(advice)
        speak(advice.message, key: "comfortAdvice", every: 1, urgent: true)
    }

    func dismissComfortCheck() {
        comfortCheck = nil
    }

    // MARK: - Headset setup wizard (controller driven, works inside the headset)

    func startHeadsetWizard() {
        guard !isFlying else { showToast("Land first – the setup wizard is for the ground"); return }
        settings.vrMode = true
        wizardStep = .center
        live.calibrationGrid = true
        live.forceCinema = false
        headTracker.recenter()
        speak("Headset setup. Look straight ahead and press A.", key: "wizard", every: 1)
    }

    func wizardButton(_ button: ControllerButton) {
        guard let step = wizardStep else { return }
        switch button {
        case .a: wizardAdvance()
        case .b: wizardBack()
        case .r3: headTracker.recenter()
        case .dpadLeft: wizardAdjust(-1)
        case .dpadRight: wizardAdjust(1)
        default: break
        }
        _ = step
    }

    func wizardAdvance() {
        guard let step = wizardStep else { return }
        if step == .center { headTracker.recenter() }
        guard let next = WizardStep(rawValue: step.rawValue + 1) else { finishWizard(); return }
        if step == .done { finishWizard(); return }
        setWizardStep(next)
    }

    func wizardBack() {
        guard let step = wizardStep else { return }
        if step == .center { cancelWizard(); return }
        if let prev = WizardStep(rawValue: step.rawValue - 1) { setWizardStep(prev) }
    }

    func wizardAdjust(_ direction: Int) {
        guard let step = wizardStep else { return }
        let d = Double(direction)
        switch step {
        case .eyeSpacing:
            settings.eyeSpacing = StickMath.clamp(settings.eyeSpacing + 0.005 * d, -0.30, 0.30)
        case .distortion:
            settings.distortionEnabled = true
            settings.distortionK1 = StickMath.clamp(settings.distortionK1 + 0.01 * d, 0, 0.8)
            settings.distortionK2 = (settings.distortionK1 * 0.45 * 100).rounded() / 100
        case .fov:
            settings.headsetFOV = StickMath.clamp(settings.headsetFOV + d, 60, 130)
        case .screen:
            settings.cinemaDegrees = StickMath.clamp(settings.cinemaDegrees + 2 * d, 30, 90)
        case .center, .done:
            return
        }
        controllers.rumble(.tap)
    }

    private func setWizardStep(_ step: WizardStep) {
        wizardStep = step
        live.calibrationGrid = step.rawValue <= WizardStep.fov.rawValue
        live.forceCinema = step == .screen
        if step == .distortion { settings.distortionEnabled = true }
        speak(step.instructions, key: "wizard", every: 0.5, urgent: true)
    }

    func finishWizard() {
        settings.headsetSetupDone = true
        wizardStep = nil
        live.calibrationGrid = false
        live.forceCinema = false
        showToast("Headset setup saved")
    }

    func cancelWizard() {
        wizardStep = nil
        live.calibrationGrid = false
        live.forceCinema = false
    }

    // MARK: - Drone Wi-Fi name and password

    func setDroneWifi(ssid: String, password: String, completion: @escaping (Bool, String) -> Void) {
        if let error = WifiCredentials.validate(ssid: ssid, password: password) {
            completion(false, error)
            return
        }
        guard status == .connected else { completion(false, "Connect to the drone first."); return }
        guard !isFlying else { completion(false, "Land first."); return }
        client.send(WifiCredentials.command(ssid: ssid, password: password), timeout: 6) { result in
            switch result {
            case .success:
                completion(true, "Saved. Turn the drone off and on, then join “\(ssid)” in iOS Settings → Wi-Fi with your new password. Forgot it? Hold the drone's power button for about 5 s while it's on to reset the Wi-Fi.")
            case .failure(let e):
                completion(false, "The drone said: \(e.text)")
            }
        }
    }
}
