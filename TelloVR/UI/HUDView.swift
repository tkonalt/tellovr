import SwiftUI

/// Telemetry overlay. Drawn once in normal mode and once per eye in VR mode (`compact`).
/// Fixed to your face; kept small and near the middle so it doesn't add visual motion.
struct HUDView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var controllers: ControllerManager
    let compact: Bool

    private var fontSize: CGFloat { compact ? 11 : 15 }
    private var level: HUDLevel { settings.hudLevel }

    var body: some View {
        ZStack {
            if level == .full && model.isFlying {
                AttitudeIndicator(roll: Double(model.telemetry.roll ?? 0),
                                  pitch: Double(model.telemetry.pitch ?? 0),
                                  compact: compact)
            }
            VStack(spacing: compact ? 4 : 8) {
                if level != .off { topBar }
                if level == .full, model.isFlying, let yaw = model.telemetry.yaw {
                    HeadingTape(yaw: Double(yaw), width: compact ? 150 : 260)
                }
                Spacer()
                if let toast = model.toast {
                    Text(toast)
                        .font(.system(size: fontSize + 1, weight: .semibold, design: .rounded))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.black.opacity(0.6), in: Capsule())
                }
                if level != .off { bottomBar }
            }
            .padding(.top, compact ? 36 : 14)
            .padding(.bottom, compact ? 36 : 70)
            .padding(.horizontal, compact ? 40 : 0)

            centreWarnings
        }
        .foregroundStyle(.white)
        .allowsHitTesting(false)
    }

    // MARK: - Bars

    private var topBar: some View {
        HStack(spacing: compact ? 8 : 16) {
            statusPill
            item(batteryIcon, model.batteryPercent.map { "\($0)%" } ?? "--%",
                 color: model.isLowBattery ? .red : .white)
            LinkBars(level: model.linkLevel, size: fontSize)
            item("arrow.up.and.down", heightText, color: model.atCeiling ? .orange : .white)
            if level == .full {
                item("timer", flightTimeText)
                if model.isFlying && !compact {
                    Text(String(format: "%+.1f m/s", abs(model.climbRate) < 0.05 ? 0 : model.climbRate))
                        .foregroundStyle(.white.opacity(0.8))
                }
                if !compact, let t = model.telemetry.tempHigh {
                    item("thermometer.medium", "\(t)°C", color: model.overheat == .normal ? .white : .orange)
                }
            }
            if model.isRecording { RecordingBadge(start: model.recordingStartedAt, size: fontSize) }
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
            Text(settings.beginnerMode ? "BEGINNER" : model.speedMode.label)
                .foregroundStyle(model.speedMode == .slow || settings.beginnerMode ? Color.green : Color.yellow)
            Image(systemName: controllers.isConnected ? "gamecontroller.fill" : "gamecontroller")
                .foregroundStyle(controllers.isConnected ? Color.white : Color.red)
            if model.isFlying {
                Text(model.activeShot.map { $0.label.uppercased() } ?? "FLYING").foregroundStyle(.cyan)
            } else if model.status == .connected {
                readiness
            }
            if level == .full && model.videoActive {
                Text("\(model.videoFPS) fps").foregroundStyle(.white.opacity(0.7))
            }
            if level == .full && !compact {
                Text("MAX \(String(format: "%.0f", settings.effectiveCeilingMeters)) m")
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .font(.system(size: fontSize, weight: .bold, design: .rounded))
        .monospacedDigit()
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(.black.opacity(0.45), in: Capsule())
    }

    @ViewBuilder
    private var readiness: some View {
        let items = model.preflightItems
        if let fail = Preflight.firstFailure(items) {
            Text("NOT READY: \(fail.title)").foregroundStyle(.red)
        } else if Preflight.worst(items) == .warn {
            Text("READY (check warnings)").foregroundStyle(.yellow)
        } else {
            Text("READY TO FLY").foregroundStyle(.green)
        }
    }

    // MARK: - Warnings (always shown, even with the HUD off)

    @ViewBuilder
    private var centreWarnings: some View {
        VStack(spacing: compact ? 6 : 10) {
            if !model.videoActive && model.wizardStep == nil {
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
                            Text("Join the TELLO-xxxxxx Wi-Fi in iOS Settings, then come back.\(settings.autoFindDrone ? " Searching the network too…" : "")")
                                .font(.system(size: fontSize - 2))
                                .multilineTextAlignment(.center)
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
                banner(b <= AppModel.autoLandBattery ? "BATTERY \(b)% – AUTO-LANDING" : "LOW BATTERY \(b)% – LAND NOW",
                       color: .red, big: true)
            }
            if let fs = model.failsafeMessage {
                banner(fs, color: .orange, big: true)
            }
            if model.overheat == .hot {
                banner(model.isFlying ? "OVERHEATING – LAND NOW" : "DRONE TOO HOT – SWITCH OFF TO COOL", color: .red, big: false)
            } else if model.overheat == .warm {
                banner(model.isFlying ? "DRONE GETTING HOT" : "DRONE WARM – TAKE OFF SOON OR SWITCH OFF", color: .orange, big: false)
            }
            if model.isFlying && model.linkLevel == .weak {
                banner("SIGNAL WEAK – TURN BACK", color: .orange, big: false)
            }
            if let issue = model.positionIssue {
                banner(issue.message, color: .orange, big: false)
            }
            if model.windy {
                banner("DRIFTING – not holding position", color: .yellow, big: false)
            }
            if model.atCeiling && model.isFlying && level != .off {
                banner("HEIGHT LIMIT \(String(format: "%.0f", settings.effectiveCeilingMeters)) m", color: .orange, big: false)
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

    private func banner(_ text: String, color: Color, big: Bool) -> some View {
        Text(text)
            .font(.system(size: big ? (compact ? 16 : 26) : (compact ? 12 : 18), weight: .heavy, design: .rounded))
            .multilineTextAlignment(.center)
            .foregroundStyle(color == .yellow ? Color.black : Color.white)
            .padding(.horizontal, 14).padding(.vertical, big ? 9 : 6)
            .background(color.opacity(0.88), in: RoundedRectangle(cornerRadius: 10))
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

/// Four signal bars coloured by link quality.
struct LinkBars: View {
    let level: LinkLevel
    let size: CGFloat

    private var color: Color {
        switch level {
        case .good: return .green
        case .fair: return .yellow
        case .weak: return .orange
        case .lost: return .red
        }
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 1.5) {
            ForEach(0..<4, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1)
                    .fill(i < level.bars ? color : Color.white.opacity(0.25))
                    .frame(width: size * 0.22, height: size * (0.35 + 0.2 * CGFloat(i)))
            }
        }
        .frame(height: size)
        .accessibilityLabel("Signal \(level.label)")
    }
}

struct RecordingBadge: View {
    let start: Date?
    let size: CGFloat

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let seconds = start.map { Int(context.date.timeIntervalSince($0)) } ?? 0
            HStack(spacing: 3) {
                Circle().fill(Color.red).frame(width: size * 0.6, height: size * 0.6)
                Text(String(format: "REC %d:%02d", seconds / 60, seconds % 60))
            }
            .foregroundStyle(.red)
        }
    }
}

/// Simple horizon line showing the drone's lean (the video may already be levelled by the horizon
/// lock; this shows what the drone itself is doing).
struct AttitudeIndicator: View {
    let roll: Double
    let pitch: Double
    let compact: Bool

    var body: some View {
        let width: CGFloat = compact ? 90 : 170
        ZStack {
            Rectangle()
                .fill(Color.white.opacity(0.55))
                .frame(width: width, height: 1.5)
                .offset(y: CGFloat(max(-20, min(20, pitch))) * (compact ? 1.2 : 2))
                .rotationEffect(.degrees(-roll))
            // Fixed aircraft symbol.
            HStack(spacing: compact ? 14 : 24) {
                Rectangle().frame(width: compact ? 12 : 20, height: 2)
                Circle().frame(width: 4, height: 4)
                Rectangle().frame(width: compact ? 12 : 20, height: 2)
            }
            .foregroundStyle(.yellow.opacity(0.8))
        }
        .allowsHitTesting(false)
    }
}

/// Compass-style heading tape. The Tello has no compass, so 0° is the direction it faced at power-on.
struct HeadingTape: View {
    let yaw: Double
    let width: CGFloat

    var body: some View {
        Canvas { context, size in
            let span = 90.0 // degrees shown across the tape
            let pxPerDeg = Double(size.width) / span
            let mid = Double(size.width) / 2
            let start = Int((yaw - span / 2).rounded(.down))
            let end = Int((yaw + span / 2).rounded(.up))
            for d in start...end where d % 15 == 0 {
                let x = mid + (Double(d) - yaw) * pxPerDeg
                let major = d % 45 == 0
                var path = Path()
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: major ? 7 : 4))
                context.stroke(path, with: .color(.white.opacity(0.8)), lineWidth: 1)
                if major {
                    let norm = ((d % 360) + 360) % 360
                    context.draw(Text("\(norm)").font(.system(size: 8, weight: .semibold)).foregroundColor(.white),
                                 at: CGPoint(x: x, y: 14))
                }
            }
            var marker = Path()
            marker.move(to: CGPoint(x: mid - 4, y: Double(size.height)))
            marker.addLine(to: CGPoint(x: mid + 4, y: Double(size.height)))
            marker.addLine(to: CGPoint(x: mid, y: Double(size.height) - 5))
            marker.closeSubpath()
            context.fill(marker, with: .color(.yellow))
        }
        .frame(width: width, height: 24)
        .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 6))
    }
}
