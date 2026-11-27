import SwiftUI

/// Slide-in settings panel. The video stays visible on the left so VR tweaks show live.
struct SettingsPanel: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var controllers: ControllerManager
    @EnvironmentObject private var batteries: BatteryTracker
    @Binding var isPresented: Bool

    @State private var versionTaps = 0
    @State private var ipDraft = ""
    @State private var ipError: String?

    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(v) (\(b))"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Connection") {
                    LabeledContent("Status", value: model.status.label)
                    LabeledContent("Signal", value: model.status == .connected ? "\(model.linkLevel.label) (\(model.linkScore))" : "–")
                    if let hint = model.networkHint {
                        Text(hint).font(.footnote).foregroundStyle(.orange)
                    }
                    Button("Reconnect") { model.reconnect() }
                    Toggle("Auto-find the drone", isOn: $settings.autoFindDrone)
                    NavigationLink("Drone Wi-Fi name & password") { DroneWifiView() }
                }

                Section("Before you fly") {
                    NavigationLink {
                        PreflightView()
                    } label: {
                        LabeledContent("Pre-flight checks", value: preflightSummary)
                    }
                    NavigationLink {
                        BatteriesView()
                    } label: {
                        LabeledContent("Battery fitted", value: "Battery \(batteries.current.label)")
                    }
                }

                Section {
                    Picker("Comfort level", selection: Binding(
                        get: { settings.comfortPreset },
                        set: { settings.applyComfortPreset($0) })) {
                        ForEach(ComfortPreset.allCases) { p in Text(p.label).tag(p) }
                    }
                    NavigationLink("Comfort details") { ComfortSettingsView() }
                    Button("Headset setup wizard") {
                        isPresented = false
                        model.startHeadsetWizard()
                    }
                    .disabled(model.isFlying)
                    Toggle("VR mode (side by side)", isOn: $settings.vrMode)
                    NavigationLink("Lens & screen") { LensSettingsView() }
                } header: {
                    Text("VR comfort")
                } footer: {
                    Text("Start on Comfortable. After each VR flight the app asks how you feel and suggests when to step up. Run the headset setup wizard once with the phone in your headset.")
                }

                Section {
                    LabeledContent("Controller", value: controllers.name)
                    if let level = controllers.batteryLevel {
                        LabeledContent("Controller battery", value: "\(Int(level * 100))%")
                    }
                    NavigationLink {
                        ControlsView()
                    } label: {
                        LabeledContent("Buttons & sticks", value: LayoutPreset.matching(settings.layout)?.title ?? "Custom")
                    }
                    NavigationLink("Stick calibration / drift check") { CalibrationView() }
                    sliderRow("Deadzone", value: $settings.deadzone, range: 0...0.30, step: 0.01, format: "%.2f")
                    sliderRow("Expo", value: $settings.expo, range: 0...1, step: 0.05, format: "%.2f")
                    sliderRow("Sensitivity", value: $settings.sensitivity, range: 0.2...1, step: 0.05, format: "%.2f")
                    Button("Reset stick tuning") { settings.resetControls() }
                } header: {
                    Text("Controller")
                } footer: {
                    Text("Hold View + Menu for 1 s = EMERGENCY motor stop (always). Tap View = cycle the HUD.")
                }

                Section {
                    sliderRow("Height limit", value: $settings.maxHeightMeters, range: 2...30, step: 1, format: "%.0f m")
                    Toggle("Beginner mode", isOn: $settings.beginnerMode)
                    Toggle("Allow flips", isOn: $settings.flipsEnabled)
                        .disabled(settings.beginnerMode)
                } header: {
                    Text("Flight & safety")
                } footer: {
                    Text("Beginner mode: 40% speed, 3 m height limit, no flips. Flips also need ≥50% battery and 1 m height, and the VR view blanks during a flip. Map flips to buttons in Buttons & sticks.")
                }

                Section {
                    Toggle("Voice callouts", isOn: $settings.voiceEnabled)
                    Toggle("Announce battery every 10%", isOn: $settings.voiceBatteryCallouts)
                        .disabled(!settings.voiceEnabled)
                    Picker("HUD", selection: $settings.hudLevel) {
                        ForEach(HUDLevel.allCases) { l in Text(l.label).tag(l) }
                    }
                    Toggle("Keep a copy of videos in Files", isOn: $settings.keepRecordingCopy)
                } header: {
                    Text("Voice, HUD & recording")
                } footer: {
                    Text("Videos are saved to Photos with no quality loss. Share button = start/stop recording, X = photo (default layout).")
                }

                Section("About") {
                    LabeledContent("Version", value: version)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            versionTaps += 1
                            if versionTaps >= 5 && !settings.debugUnlocked {
                                settings.debugUnlocked = true
                                ipDraft = settings.droneIP
                            }
                        }
                    Text("Fly with a spotter next to you whenever you wear the headset.")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                if settings.debugUnlocked { debugSection }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { isPresented = false }
                }
            }
            .onAppear { ipDraft = settings.droneIP }
        }
    }

    private var preflightSummary: String {
        let items = model.preflightItems
        if let fail = Preflight.firstFailure(items) { return "✕ \(fail.title)" }
        return Preflight.worst(items) == .warn ? "⚠︎ Warnings" : "✓ Ready"
    }

    private var debugSection: some View {
        Section {
            TextField("Drone IP", text: $ipDraft)
                .keyboardType(.decimalPad)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if let ipError { Text(ipError).font(.footnote).foregroundStyle(.red) }
            Button("Apply & reconnect") {
                let ip = ipDraft.trimmingCharacters(in: .whitespaces)
                guard AppSettings.isValidIPv4(ip) else { ipError = "Not a valid IPv4 address"; return }
                ipError = nil
                settings.droneIP = ip
                model.reconnect()
            }
            Button("Reset to Tello (\(AppSettings.defaultDroneIP))") {
                ipDraft = AppSettings.defaultDroneIP
                settings.droneIP = AppSettings.defaultDroneIP
                model.reconnect()
            }
            Toggle("Invert head tracking", isOn: $settings.invertHeadTracking)
            Toggle("Invert horizon lock (roll)", isOn: $settings.invertHorizonRoll)
            Toggle("Invert horizon lock (pitch)", isOn: $settings.invertHorizonPitch)
            Button("Hide debug settings", role: .destructive) { settings.debugUnlocked = false; versionTaps = 0 }
        } header: {
            Text("Debug")
        } footer: {
            Text("Current target: \(settings.droneIP). Point this at your PC's IP to use the mock Tello server. The invert switches fix the direction if head tracking or the horizon lock moves the wrong way on your phone/drone.")
        }
    }

    private func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                           step: Double, format: String) -> some View {
        SliderRow(title: title, value: value, range: range, step: step, format: format)
    }
}

struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let format: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: format, value))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range, step: step)
        }
    }
}

/// All the individual comfort options (changing one makes the comfort level "Custom").
struct ComfortSettingsView: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Picker("VR view", selection: $settings.vrStyle) {
                    ForEach(VRStyle.allCases) { s in Text(s.label).tag(s) }
                }
                Toggle("Horizon lock", isOn: $settings.horizonLock)
                Toggle("Fixed frame around the picture", isOn: $settings.comfortFrame)
            } footer: {
                Text("Cinema shows the video on a big screen in a still, dark room – turning your head looks around the room. Immersive shows the picture at real size and fills your view. Horizon lock keeps the picture level when the drone leans.")
            }
            Section {
                SliderRow(title: "Tunnel vision when moving", value: $settings.vignetteStrength, range: 0...1, step: 0.05, format: "%.2f")
                SliderRow(title: "Smooth starts & stops", value: $settings.rampTime, range: 0...1.5, step: 0.05, format: "%.2f s")
                SliderRow(title: "Max turn speed", value: $settings.turnLimit, range: 0.2...1, step: 0.05, format: "%.2f")
            } footer: {
                Text("Smooth starts & stops = seconds to reach full speed. Sudden speed changes and fast turns cause the most sickness.")
            }
            Section {
                Toggle("Snap turns only", isOn: $settings.snapTurnsOnly)
                Picker("Snap angle", selection: $settings.snapAngle) {
                    Text("30°").tag(30)
                    Text("45°").tag(45)
                    Text("90°").tag(90)
                }
            } footer: {
                Text("Snap turns: flick the turn stick and the view fades out while the drone turns, then fades back in – like snap turning on a Quest.")
            }
            Section {
                Toggle("Ask how I feel after VR flights", isOn: $settings.comfortCheckEnabled)
            }
        }
        .navigationTitle("Comfort details")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct LensSettingsView: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                SliderRow(title: "Eye spacing", value: $settings.eyeSpacing, range: -0.30...0.30, step: 0.005, format: "%+.3f")
                SliderRow(title: "Headset field of view", value: $settings.headsetFOV, range: 60...130, step: 1, format: "%.0f°")
                SliderRow(title: "Cinema screen size", value: $settings.cinemaDegrees, range: 30...90, step: 2, format: "%.0f°")
                SliderRow(title: "Zoom (immersive / classic)", value: $settings.zoom, range: 0.5...2.0, step: 0.05, format: "%.2f×")
                Toggle("Lens distortion correction", isOn: $settings.distortionEnabled)
                if settings.distortionEnabled {
                    SliderRow(title: "Distortion k1", value: $settings.distortionK1, range: 0...0.8, step: 0.01, format: "%.2f")
                    SliderRow(title: "Distortion k2", value: $settings.distortionK2, range: 0...0.8, step: 0.01, format: "%.2f")
                }
                Toggle("Hide Dynamic Island area", isOn: $settings.hideIslandArea)
                Button("Reset lens settings") { settings.resetVR() }
            } footer: {
                Text("The setup wizard sets these for you. Hide Dynamic Island blanks the same thin strip at the outer edge of both eyes so the island never covers one eye's picture.")
            }
        }
        .navigationTitle("Lens & screen")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct DroneWifiView: View {
    @EnvironmentObject private var model: AppModel
    @State private var ssid = "TELLO-"
    @State private var password = ""
    @State private var result: (ok: Bool, text: String)?
    @State private var sending = false

    var body: some View {
        Form {
            Section {
                TextField("Network name", text: $ssid)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("New password (8+ characters)", text: $password)
                Button(sending ? "Sending…" : "Save to drone") {
                    sending = true
                    model.setDroneWifi(ssid: ssid, password: password) { ok, text in
                        sending = false
                        result = (ok, text)
                        if ok { password = "" }
                    }
                }
                .disabled(sending)
                if let result {
                    Text(result.text).font(.footnote).foregroundStyle(result.ok ? .green : .red)
                }
            } footer: {
                Text("Stops other people connecting to your drone. No spaces allowed. The password is sent to the drone only – TelloVR doesn't store it. Keeping the name starting with TELLO- makes it easy to spot. If you forget the password, switch the drone on and hold its power button for about 5 seconds to reset the Wi-Fi.")
            }
        }
        .navigationTitle("Drone Wi-Fi")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct BatteriesView: View {
    @EnvironmentObject private var batteries: BatteryTracker

    var body: some View {
        Form {
            Section {
                Picker("Fitted now", selection: Binding(get: { batteries.selected }, set: { batteries.select($0) })) {
                    ForEach(batteries.records.indices, id: \.self) { i in
                        Text("Battery \(batteries.records[i].label)").tag(i)
                    }
                }
                Stepper("Batteries owned: \(batteries.records.count)",
                        value: Binding(get: { batteries.records.count }, set: { batteries.setCount($0) }),
                        in: 1...BatteryStats.labels.count)
            } footer: {
                Text("Write A, B, C… on your batteries. When you fit a freshly charged one, the app guesses which it is (least recently used) – correct it here.")
            }
            Section("History") {
                ForEach(batteries.records) { r in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("Battery \(r.label)").font(.headline)
                            if batteries.isWeak(r) {
                                Text("WEAK?").font(.caption.bold()).foregroundStyle(.white)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Color.orange, in: Capsule())
                            }
                        }
                        Text(detail(r)).font(.footnote).foregroundStyle(.secondary)
                    }
                    .swipeActions {
                        if let i = batteries.records.firstIndex(of: r) {
                            Button("Reset", role: .destructive) { batteries.reset(i) }
                        }
                    }
                }
            }
        }
        .navigationTitle("Batteries")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func detail(_ r: BatteryRecord) -> String {
        var parts = ["\(r.flights) flights", String(format: "%.0f min total", r.totalFlightSeconds / 60)]
        if let d = r.drainPerMinute { parts.append(String(format: "%.1f%%/min", d)) }
        if let m = r.estimatedMinutes { parts.append(String(format: "≈%.0f min per charge", m)) }
        if let last = r.lastUsed { parts.append("last used \(last.formatted(date: .abbreviated, time: .shortened))") }
        return parts.joined(separator: " · ")
    }
}
