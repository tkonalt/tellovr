import SwiftUI

/// Live raw stick values so you can check for drift and pick a deadzone.
struct CalibrationView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var controllers: ControllerManager

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 30.0)) { _ in
            let snap = controllers.snapshot()
            ScrollView {
                VStack(spacing: 14) {
                    if let snap {
                        HStack(spacing: 24) {
                            StickPlot(title: "Left stick", x: snap.sticks.leftX, y: snap.sticks.leftY,
                                      deadzone: settings.deadzone)
                            StickPlot(title: "Right stick", x: snap.sticks.rightX, y: snap.sticks.rightY,
                                      deadzone: settings.deadzone)
                        }
                        rcLine(snap)
                        buttonsLine(snap)
                        driftAdvice(snap)
                    } else {
                        Text("No controller connected.\nPair your Xbox controller in iOS Settings → Bluetooth.")
                            .multilineTextAlignment(.center)
                            .padding(.top, 40)
                    }
                }
                .padding()
            }
        }
        .navigationTitle("Stick calibration")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func rcLine(_ snap: GamepadSnapshot) -> some View {
        var profile = settings.controlProfileBase
        profile.speedScale = model.speedMode.scale
        let rc = RCCommand.from(sticks: snap.sticks, profile: profile, layout: settings.layout)
        return VStack(spacing: 2) {
            Text("Would be sent to drone (before comfort smoothing)").font(.caption).foregroundStyle(.secondary)
            Text(rc.commandString)
                .font(.system(.body, design: .monospaced))
        }
    }

    private func buttonsLine(_ snap: GamepadSnapshot) -> some View {
        let pressed: [(String, Bool)] = [("A", snap.a), ("B", snap.b), ("X", snap.x), ("Y", snap.y),
                                         ("LB", snap.lb), ("RB", snap.rb), ("L3", snap.l3), ("R3", snap.r3),
                                         ("View", snap.view), ("Menu", snap.menu), ("Share", snap.share)]
        return HStack(spacing: 6) {
            ForEach(pressed.indices, id: \.self) { i in
                Text(pressed[i].0)
                    .font(.caption.bold())
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(pressed[i].1 ? Color.green : Color.gray.opacity(0.3), in: Capsule())
            }
            Text(String(format: "LT %.2f  RT %.2f", snap.leftTrigger, snap.rightTrigger))
                .font(.caption.monospacedDigit())
        }
    }

    private func driftAdvice(_ snap: GamepadSnapshot) -> some View {
        let values = [snap.sticks.leftX, snap.sticks.leftY, snap.sticks.rightX, snap.sticks.rightY]
        let maxAbs = values.map(abs).max() ?? 0
        let text: String
        if maxAbs < 0.001 {
            text = "Let go of both sticks. Readings are exactly 0 – no measurable drift."
        } else if maxAbs <= settings.deadzone {
            text = String(format: "With sticks released the largest reading is %.3f, inside your deadzone (%.2f). Good.", maxAbs, settings.deadzone)
        } else {
            text = String(format: "If you are NOT touching the sticks, %.3f is drift above your deadzone (%.2f). Increase the deadzone to at least %.2f.", maxAbs, settings.deadzone, min(0.30, maxAbs + 0.02))
        }
        return Text(text)
            .font(.footnote)
            .multilineTextAlignment(.center)
            .foregroundStyle(maxAbs > settings.deadzone ? Color.orange : Color.secondary)
    }
}

private struct StickPlot: View {
    let title: String
    let x: Double
    let y: Double
    let deadzone: Double

    var body: some View {
        VStack(spacing: 6) {
            Text(title).font(.caption.bold())
            ZStack {
                Circle().stroke(Color.white.opacity(0.4), lineWidth: 1)
                Rectangle().fill(Color.orange.opacity(0.25))
                    .frame(width: 120 * deadzone, height: 120 * deadzone) // per-axis deadzone square
                Path { p in
                    p.move(to: CGPoint(x: 60, y: 0)); p.addLine(to: CGPoint(x: 60, y: 120))
                    p.move(to: CGPoint(x: 0, y: 60)); p.addLine(to: CGPoint(x: 120, y: 60))
                }
                .stroke(Color.white.opacity(0.15))
                Circle().fill(Color.cyan)
                    .frame(width: 12, height: 12)
                    .offset(x: 60 * x, y: -60 * y)
            }
            .frame(width: 120, height: 120)
            Text(String(format: "X %+.3f\nY %+.3f", x, y))
                .font(.system(.caption, design: .monospaced))
                .multilineTextAlignment(.center)
        }
    }
}
