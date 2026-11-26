import SwiftUI

/// Telemetry overlay. Drawn once in normal mode and once per eye in VR mode (`compact`).
struct HUDView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var controllers: ControllerManager
    let compact: Bool

    private var fontSize: CGFloat { compact ? 11 : 15 }

    var body: some View {
        ZStack {
            VStack(spacing: compact ? 4 : 8) {
                topBar
                Spacer()
                if let toast = model.toast {
                    Text(toast)
                        .font(.system(size: fontSize + 1, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.black.opacity(0.6), in: Capsule())
                }
                bottomBar
            }
            .padding(.top, compact ? 36 : 14)
            .padding(.bottom, compact ? 36 : 70)
            .padding(.horizontal, compact ? 30 : 0)

            centreWarnings
        }
        .foregroundStyle(.white)
        .allowsHitTesting(false)
    }

    // MARK: - Pieces

    private var topBar: some View {
        HStack(spacing: compact ? 8 : 16) {
            statusPill
            item(batteryIcon, model.batteryPercent.map { "\($0)%" } ?? "--%",
                 color: model.isLowBattery ? .red : .white)
            item("wifi", model.wifiSNR.map { "\($0)" } ?? "--")
            item("arrow.up.and.down", heightText)
            item("timer", flightTimeText)
            if !compact, let t = model.telemetry.tempHigh {
                item("thermometer.medium", "\(t)°C", color: t >= 85 ? .orange : .white)
            }
        }
        .font(.system(size: fontSize, weight: .semibold, design: .rounded))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(.black.opacity(0.45), in: Capsule())
    }

    private var bottomBar: some View {
        HStack(spacing: compact ? 8 : 16) {
            Text(model.speedMode.label)
                .foregroundStyle(model.speedMode == .slow ? Color.green : Color.yellow)
            Image(systemName: controllers.isConnected ? "gamecontroller.fill" : "gamecontroller")
                .foregroundStyle(controllers.isConnected ? Color.white : Color.red)
            if model.isFlying { Text("FLYING").foregroundStyle(.cyan) }
            if model.videoActive { Text("\(model.videoFPS) fps").foregroundStyle(.white.opacity(0.7)) }
        }
        .font(.system(size: fontSize, weight: .bold, design: .rounded))
        .monospacedDigit()
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(.black.opacity(0.45), in: Capsule())
    }

    @ViewBuilder
    private var centreWarnings: some View {
        VStack(spacing: compact ? 6 : 12) {
            if !model.videoActive {
                VStack(spacing: 6) {
                    if model.status == .connected {
                        ProgressView().tint(.white)
                        Text("Waiting for video…")
                    } else {
                        Text(model.status.label)
                        if let hint = model.networkHint {
                            Text(hint)
                                .font(.system(size: fontSize - 1))
                                .multilineTextAlignment(.center)
                                .foregroundStyle(.white.opacity(0.8))
                        } else if model.status == .connecting && !compact {
                            Text("Join the TELLO-xxxxxx Wi-Fi in iOS Settings, then come back.")
                                .font(.system(size: fontSize - 2))
                                .foregroundStyle(.white.opacity(0.7))
                        }
                    }
                }
                .font(.system(size: fontSize + 2, weight: .semibold, design: .rounded))
                .padding(14)
                .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
                .frame(maxWidth: compact ? 260 : 480)
            }

            if model.isLowBattery, let b = model.batteryPercent {
                Text(b <= AppModel.autoLandBattery ? "BATTERY \(b)% – AUTO-LANDING" : "LOW BATTERY \(b)% – LAND NOW")
                    .font(.system(size: compact ? 18 : 30, weight: .black, design: .rounded))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .background(Color.red.opacity(0.85), in: RoundedRectangle(cornerRadius: 10))
            }

            if let fs = model.failsafeMessage {
                Text(fs)
                    .font(.system(size: compact ? 15 : 24, weight: .heavy, design: .rounded))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(Color.orange.opacity(0.9), in: RoundedRectangle(cornerRadius: 10))
            }

            if model.emergencyHoldProgress > 0 {
                VStack(spacing: 4) {
                    Text("HOLD FOR EMERGENCY STOP")
                        .font(.system(size: compact ? 12 : 18, weight: .heavy))
                    ProgressView(value: model.emergencyHoldProgress)
                        .tint(.red)
                        .frame(width: compact ? 140 : 240)
                }
                .padding(10)
                .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private var statusPill: some View {
        HStack(spacing: 4) {
            Circle().fill(statusColor).frame(width: fontSize * 0.7, height: fontSize * 0.7)
            Text(shortStatus)
        }
    }

    private func item(_ icon: String, _ text: String, color: Color = .white) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
            Text(text)
        }
        .foregroundStyle(color)
    }

    // MARK: - Formatting

    private var statusColor: Color {
        switch model.status {
        case .connected: return .green
        case .connecting: return .yellow
        case .linkLost, .failed: return .red
        case .idle: return .gray
        }
    }

    private var shortStatus: String {
        switch model.status {
        case .connected: return "LINK"
        case .connecting: return "CONNECTING"
        case .linkLost: return "LINK LOST"
        case .failed: return "ERROR"
        case .idle: return "IDLE"
        }
    }

    private var batteryIcon: String {
        guard let b = model.batteryPercent else { return "battery.0percent" }
        switch b {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    private var heightText: String {
        guard let h = model.telemetry.height else { return "-- m" }
        return String(format: "%.1f m", Double(h) / 100)
    }

    private var flightTimeText: String {
        guard let t = model.telemetry.flightTime else { return "0:00" }
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}
