import SwiftUI

/// Main screen: live video (single or side-by-side VR), HUD and overlays, settings panel.
struct FlightView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @State private var showSettings = false
    @State private var showChecks = false

    private var renderParams: RenderParams {
        RenderParams(vrMode: settings.vrMode,
                     style: settings.vrStyle,
                     eyeSpacing: Float(settings.eyeSpacing),
                     zoom: Float(settings.zoom),
                     distortion: settings.distortionEnabled,
                     k1: Float(settings.distortionK1),
                     k2: Float(settings.distortionK2),
                     headsetFOV: Float(settings.headsetFOV),
                     cinemaDegrees: Float(settings.cinemaDegrees),
                     horizonLock: settings.horizonLock,
                     invertRoll: settings.invertHorizonRoll,
                     invertPitch: settings.invertHorizonPitch,
                     invertHead: settings.invertHeadTracking,
                     comfortFrame: settings.comfortFrame,
                     hideIsland: settings.hideIslandArea,
                     vignetteStrength: Float(settings.vignetteStrength))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black

                VideoView(frameStore: model.frameStore, live: model.live, head: model.headTracker,
                          params: renderParams)

                PerEye(vr: settings.vrMode, eyeSpacing: settings.eyeSpacing, size: geo.size) { compact in
                    ZStack {
                        HUDView(compact: compact)
                        if let step = model.wizardStep {
                            WizardOverlay(step: step, compact: compact)
                        } else if let check = model.comfortCheck {
                            ComfortCheckOverlay(state: check, compact: compact)
                        }
                    }
                }

                controls(size: geo.size)

                if showChecks && !settings.vrMode {
                    HStack {
                        PreflightCard(isPresented: $showChecks)
                            .frame(width: min(360, geo.size.width * 0.45))
                        Spacer()
                    }
                    .padding(.leading, 44)
                    .padding(.vertical, 60)
                    .transition(.move(edge: .leading))
                }

                if showSettings {
                    HStack(spacing: 0) {
                        Spacer(minLength: 0)
                        SettingsPanel(isPresented: $showSettings)
                            .frame(width: min(440, geo.size.width * 0.58))
                            .background(.ultraThinMaterial)
                    }
                    .transition(.move(edge: .trailing))
                }
            }
        }
        .ignoresSafeArea()
        .animation(.easeOut(duration: 0.2), value: showSettings)
        .animation(.easeOut(duration: 0.2), value: showChecks)
        .onChange(of: model.isFlying) { _, flying in
            if flying { showChecks = false }
        }
    }

    @ViewBuilder
    private func controls(size: CGSize) -> some View {
        if settings.vrMode {
            // Tiny buttons between the eyes (you can't tap in a headset anyway).
            VStack {
                Spacer()
                HStack(spacing: 10) {
                    if model.wizardStep != nil || model.comfortCheck != nil {
                        Button { model.cancelWizard(); model.dismissComfortCheck() } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 14, weight: .bold))
                                .padding(10)
                                .background(.black.opacity(0.4), in: Circle())
                        }
                    }
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 16))
                            .padding(10)
                            .background(.black.opacity(0.4), in: Circle())
                    }
                }
                .opacity(0.6)
                .padding(.bottom, 8)
            }
            .foregroundStyle(.white)
        } else {
            VStack {
                HStack {
                    Spacer()
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 20))
                            .padding(12)
                            .background(.black.opacity(0.45), in: Circle())
                    }
                }
                Spacer()
                HStack(spacing: 12) {
                    Button { model.toggleVR() } label: {
                        Label("VR", systemImage: "eyeglasses")
                            .font(.headline)
                            .padding(.horizontal, 14).padding(.vertical, 10)
                            .background(.black.opacity(0.45), in: Capsule())
                    }
                    if !model.isFlying {
                        Button { showChecks.toggle() } label: {
                            Label("Checks", systemImage: checksIcon)
                                .font(.headline)
                                .foregroundStyle(checksColor)
                                .padding(.horizontal, 14).padding(.vertical, 10)
                                .background(.black.opacity(0.45), in: Capsule())
                        }
                    }
                    if model.isRecording || model.videoActive {
                        Button { model.toggleRecording() } label: {
                            Image(systemName: model.isRecording ? "stop.circle.fill" : "record.circle")
                                .font(.title2)
                                .foregroundStyle(.red)
                                .padding(8)
                                .background(.black.opacity(0.45), in: Circle())
                        }
                    }
                    Spacer()
                    if model.isFlying {
                        Button { model.land() } label: {
                            Text("LAND")
                                .font(.headline.weight(.heavy))
                                .padding(.horizontal, 22).padding(.vertical, 12)
                                .background(Color.red.opacity(0.85), in: Capsule())
                        }
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 44)
            .padding(.vertical, 20)
        }
    }

    private var checksLevel: CheckLevel { Preflight.worst(model.preflightItems) }
    private var checksIcon: String {
        switch checksLevel {
        case .ok: return "checkmark.circle.fill"
        case .warn: return "exclamationmark.triangle.fill"
        case .fail: return "xmark.octagon.fill"
        }
    }
    private var checksColor: Color {
        switch checksLevel {
        case .ok: return .green
        case .warn: return .yellow
        case .fail: return .red
        }
    }
}

/// Draws `content` once full screen, or once per eye (shifted with the eye spacing) in VR.
struct PerEye<Content: View>: View {
    let vr: Bool
    let eyeSpacing: Double
    let size: CGSize
    @ViewBuilder let content: (_ compact: Bool) -> Content

    var body: some View {
        if vr {
            let eyeWidth = size.width / 2
            let shift = CGFloat(eyeSpacing) * eyeWidth / 2
            HStack(spacing: 0) {
                content(true)
                    .frame(width: eyeWidth)
                    .offset(x: -shift)
                content(true)
                    .frame(width: eyeWidth)
                    .offset(x: shift)
            }
        } else {
            content(false)
        }
    }
}

/// "How do you feel?" after a VR flight. Answered with the controller (or by tapping).
struct ComfortCheckOverlay: View {
    @EnvironmentObject private var model: AppModel
    let state: ComfortCheckState
    let compact: Bool

    var body: some View {
        VStack(spacing: compact ? 8 : 14) {
            switch state {
            case .asking:
                Text("How do you feel?")
                    .font(.system(size: compact ? 16 : 26, weight: .heavy, design: .rounded))
                HStack(spacing: compact ? 6 : 12) {
                    choice("A", "Fine", .green) { model.answerComfort(.fine) }
                    choice("X", "A bit off", .blue) { model.answerComfort(.bitOff) }
                    choice("B", "Queasy", .red) { model.answerComfort(.queasy) }
                }
            case .advice(let advice):
                Text(advice.message)
                    .font(.system(size: compact ? 12 : 18, weight: .semibold, design: .rounded))
                    .multilineTextAlignment(.center)
                HStack(spacing: compact ? 6 : 12) {
                    if let offer = advice.offer {
                        choice("Y", "Try \(offer.label)", .yellow) {
                            model.comfortButton(.y)
                        }
                        choice("B", "No thanks", .gray) { model.dismissComfortCheck() }
                    } else {
                        choice("A", "OK", .green) { model.dismissComfortCheck() }
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .padding(compact ? 12 : 22)
        .frame(maxWidth: compact ? 280 : 520)
        .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 16))
    }

    private func choice(_ button: String, _ title: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(button)
                    .font(.system(size: compact ? 11 : 15, weight: .black))
                    .frame(width: compact ? 18 : 26, height: compact ? 18 : 26)
                    .background(color, in: Circle())
                Text(title).font(.system(size: compact ? 11 : 16, weight: .semibold))
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(Color.white.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Instructions for the headset setup wizard (the grid itself is drawn by the renderer).
struct WizardOverlay: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    let step: WizardStep
    let compact: Bool

    private var valueText: String? {
        switch step {
        case .eyeSpacing: return String(format: "Eye spacing %+.3f", settings.eyeSpacing)
        case .distortion: return String(format: "Lens correction %.2f", settings.distortionK1)
        case .fov: return String(format: "Field of view %.0f°", settings.headsetFOV)
        case .screen: return String(format: "Screen %.0f°", settings.cinemaDegrees)
        case .center, .done: return nil
        }
    }

    var body: some View {
        VStack {
            VStack(spacing: compact ? 4 : 8) {
                Text(step.title)
                    .font(.system(size: compact ? 13 : 20, weight: .heavy, design: .rounded))
                Text(step.instructions)
                    .font(.system(size: compact ? 10 : 15, weight: .medium))
                    .multilineTextAlignment(.center)
                if let valueText {
                    Text(valueText)
                        .font(.system(size: compact ? 11 : 16, weight: .bold).monospacedDigit())
                        .foregroundStyle(.cyan)
                }
                if !compact {
                    HStack(spacing: 10) {
                        Button("◀") { model.wizardAdjust(-1) }
                        Button("Back") { model.wizardBack() }
                        Button(step == .done ? "Finish" : "Next") { model.wizardAdvance() }
                        Button("▶") { model.wizardAdjust(1) }
                    }
                    .buttonStyle(.bordered)
                }
            }
            .foregroundStyle(.white)
            .padding(compact ? 10 : 16)
            .frame(maxWidth: compact ? 260 : 520)
            .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 14))
            .padding(.top, compact ? 50 : 30)
            Spacer()
        }
    }
}
