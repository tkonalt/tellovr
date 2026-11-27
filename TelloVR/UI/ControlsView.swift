import SwiftUI

/// Game-style control remapping: presets, stick/trigger assignment per flight axis, and
/// "press a button" assignment for every action. Saved profiles too.
struct ControlsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var controllers: ControllerManager

    @State private var capturingAction: FlightAction?
    @State private var newProfileName = ""

    var body: some View {
        Form {
            Section {
                ForEach(LayoutPreset.allCases) { preset in
                    Button {
                        settings.layout = preset.layout
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(preset.title).foregroundStyle(.primary)
                                Text(preset.detail).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if settings.layout == preset.layout {
                                Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                }
            } header: {
                Text("Presets")
            }

            Section {
                ForEach(FlightAxis.allCases) { axis in
                    axisRow(axis)
                }
            } header: {
                Text("Sticks & triggers")
            } footer: {
                Text("The camera can't tilt, so there's no \"look up/down\" – use that stick direction for climbing, or the triggers. Turn on Settings → Comfort details → Snap turns only to make the turn stick snap instead.")
            }

            Section {
                ForEach(FlightAction.allCases.filter { $0 != .none }) { action in
                    actionRow(action)
                }
            } header: {
                Text("Buttons")
            } footer: {
                Text(capturingAction != nil
                     ? "Press a button on the controller… (tap the row again to cancel, or \"Clear\")."
                     : "Tap an action, then press the controller button you want for it. Fixed: hold View + Menu = emergency stop, tap View = cycle HUD.\(settings.layout.usesTriggersAsAxis ? " LT/RT are used for climbing, so they can't be buttons." : "")")
            }

            Section {
                ForEach(settings.savedLayouts) { saved in
                    Button(saved.name) { settings.layout = saved.layout }
                        .swipeActions {
                            Button("Delete", role: .destructive) {
                                settings.savedLayouts.removeAll { $0.id == saved.id }
                            }
                        }
                }
                HStack {
                    TextField("Profile name", text: $newProfileName)
                    Button("Save current") {
                        let name = newProfileName.trimmingCharacters(in: .whitespaces)
                        guard !name.isEmpty else { return }
                        settings.savedLayouts.append(NamedLayout(name: name, layout: settings.layout))
                        newProfileName = ""
                    }
                    .disabled(newProfileName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("My profiles")
            }
        }
        .navigationTitle("Buttons & sticks")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { stopCapture() }
    }

    private func axisRow(_ axis: FlightAxis) -> some View {
        let binding = settings.layout.binding(axis)
        return VStack(alignment: .leading, spacing: 4) {
            Picker(axis.label, selection: Binding(
                get: { binding.source },
                set: { newSource in
                    var layout = settings.layout
                    layout.setBinding(AxisBinding(source: newSource, inverted: binding.inverted), for: axis)
                    // One input drives one axis: free it from any other axis.
                    for other in FlightAxis.allCases where other != axis && layout.binding(other).source == newSource && newSource != .none {
                        layout.setBinding(AxisBinding(source: .none), for: other)
                    }
                    if newSource == .triggers {
                        layout.buttons[ControllerButton.lt.rawValue] = FlightAction.none
                        layout.buttons[ControllerButton.rt.rawValue] = FlightAction.none
                    }
                    settings.layout = layout
                })) {
                ForEach(AxisSource.allCases) { s in Text(s.label).tag(s) }
            }
            Toggle("Invert", isOn: Binding(
                get: { binding.inverted },
                set: { inv in
                    var layout = settings.layout
                    layout.setBinding(AxisBinding(source: binding.source, inverted: inv), for: axis)
                    settings.layout = layout
                }))
            .font(.footnote)
        }
    }

    private func actionRow(_ action: FlightAction) -> some View {
        let current = settings.layout.button(for: action)
        let capturing = capturingAction == action
        return HStack {
            Button {
                if capturing { stopCapture() } else { startCapture(action) }
            } label: {
                HStack {
                    Text(action.label).foregroundStyle(.primary)
                    Spacer()
                    Text(capturing ? "Press a button…" : (current?.label ?? "—"))
                        .foregroundStyle(capturing ? Color.orange : Color.secondary)
                }
            }
            if current != nil && !capturing {
                Button("Clear") {
                    if let b = current {
                        var layout = settings.layout
                        layout.assign(FlightAction.none, to: b)
                        settings.layout = layout
                    }
                }
                .buttonStyle(.borderless)
                .font(.footnote)
            }
        }
    }

    private func startCapture(_ action: FlightAction) {
        guard controllers.isConnected else {
            model.showToast("Connect the controller first")
            return
        }
        capturingAction = action
        model.beginButtonCapture { button in
            guard button != .view else { return }
            if (button == .lt || button == .rt) && settings.layout.usesTriggersAsAxis {
                model.showToast("LT/RT are set to climb – change Climb first")
                return
            }
            var layout = settings.layout
            layout.assign(action, to: button)
            settings.layout = layout
            stopCapture()
        }
    }

    private func stopCapture() {
        capturingAction = nil
        model.endButtonCapture()
    }
}

/// Full pre-flight check list (Settings → Before you fly).
struct PreflightView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var batteries: BatteryTracker

    var body: some View {
        Form {
            Section {
                ForEach(model.preflightItems) { item in PreflightRow(item: item) }
            } footer: {
                Text("Red items block take-off. Thresholds for heat and darkness are estimates – see the README.")
            }
            Section {
                Picker("Battery fitted", selection: Binding(get: { batteries.selected }, set: { batteries.select($0) })) {
                    ForEach(batteries.records.indices, id: \.self) { i in
                        Text("Battery \(batteries.records[i].label)").tag(i)
                    }
                }
            }
        }
        .navigationTitle("Pre-flight checks")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Compact floating check list on the flight screen (normal mode).
struct PreflightCard: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var batteries: BatteryTracker
    @Binding var isPresented: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Pre-flight checks").font(.headline)
                Spacer()
                Button { isPresented = false } label: { Image(systemName: "xmark.circle.fill") }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(model.preflightItems) { item in PreflightRow(item: item) }
                }
            }
            Button {
                batteries.cycle()
            } label: {
                Label("Battery fitted: \(batteries.current.label) (tap to change)", systemImage: "battery.100percent")
                    .font(.footnote)
            }
        }
        .foregroundStyle(.white)
        .padding(14)
        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 14))
    }
}

struct PreflightRow: View {
    let item: PreflightItem

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(.subheadline.weight(.semibold))
                Text(item.detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var icon: String {
        switch item.level {
        case .ok: return "checkmark.circle.fill"
        case .warn: return "exclamationmark.triangle.fill"
        case .fail: return "xmark.octagon.fill"
        }
    }

    private var color: Color {
        switch item.level {
        case .ok: return .green
        case .warn: return .yellow
        case .fail: return .red
        }
    }
}
