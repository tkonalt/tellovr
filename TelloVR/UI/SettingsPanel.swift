import SwiftUI

/// Slide-in settings panel. The video stays visible on the left so VR tweaks show live.
struct SettingsPanel: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var controllers: ControllerManager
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
                    if let hint = model.networkHint {
                        Text(hint).font(.footnote).foregroundStyle(.orange)
                    }
                    Button("Reconnect") { model.reconnect() }
                }

                Section {
                    LabeledContent("Controller", value: controllers.name)
                    if let level = controllers.batteryLevel {
                        LabeledContent("Controller battery", value: "\(Int(level * 100))%")
                    }
                    NavigationLink("Stick calibration / drift check") { CalibrationView() }
                    sliderRow("Deadzone", value: $settings.deadzone, range: 0...0.30, step: 0.01, format: "%.2f")
                    sliderRow("Expo", value: $settings.expo, range: 0...1, step: 0.05, format: "%.2f")
                    sliderRow("Sensitivity", value: $settings.sensitivity, range: 0.2...1, step: 0.05, format: "%.2f")
                    Button("Reset control settings") { settings.resetControls() }
                } header: {
                    Text("Controller (Mode 2)")
                } footer: {
                    Text("A take off · B land · Y VR/normal · LB slow (40%) · RB normal (100%) · hold View + Menu 1 s = EMERGENCY motor stop")
                }

                Section {
                    Toggle("VR mode (side by side)", isOn: $settings.vrMode)
                    sliderRow("Eye spacing", value: $settings.eyeSpacing, range: -0.30...0.30, step: 0.01, format: "%+.2f")
                    sliderRow("Zoom", value: $settings.zoom, range: 0.5...2.0, step: 0.05, format: "%.2f×")
                    Toggle("Lens distortion correction", isOn: $settings.distortionEnabled)
                    if settings.distortionEnabled {
                        sliderRow("Distortion k1", value: $settings.distortionK1, range: 0...0.8, step: 0.01, format: "%.2f")
                        sliderRow("Distortion k2", value: $settings.distortionK2, range: 0...0.8, step: 0.01, format: "%.2f")
                    }
                    Button("Reset VR settings") { settings.resetVR() }
                } header: {
                    Text("VR view")
                } footer: {
                    Text("Eye spacing moves the two images apart (+) or together (−) to match your headset's lenses. Distortion correction is for cheap phone headsets; raise k1 if straight lines bow outwards at the edges.")
                }

                Section {
                    Toggle("Allow flips (D-pad)", isOn: $settings.flipsEnabled)
                } header: {
                    Text("Flight")
                } footer: {
                    Text("Off by default. When on, D-pad up/down/left/right flips forward/back/left/right while flying with ≥50% battery.")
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

                if settings.debugUnlocked {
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
                        Button("Hide debug settings", role: .destructive) { settings.debugUnlocked = false; versionTaps = 0 }
                    } header: {
                        Text("Debug")
                    } footer: {
                        Text("Current target: \(settings.droneIP). Point this at your PC's IP to use the mock Tello server.")
                    }
                }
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

    private func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                           step: Double, format: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: format, value.wrappedValue))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: step)
        }
    }
}
