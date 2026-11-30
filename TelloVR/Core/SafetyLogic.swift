import Foundation

// Pure safety / warning logic. No UIKit, so every rule here is unit-tested.
// Thresholds marked "estimate" are not published by Ryze; they are conservative guesses and are
// listed in the README.

// MARK: - Link quality

enum LinkLevel: Int, Comparable {
    case lost = 0, weak, fair, good

    static func < (a: LinkLevel, b: LinkLevel) -> Bool { a.rawValue < b.rawValue }

    var label: String {
        switch self {
        case .lost: return "LOST"
        case .weak: return "WEAK"
        case .fair: return "FAIR"
        case .good: return "GOOD"
        }
    }

    /// 0…4 bars for the HUD.
    var bars: Int { rawValue + (self == .good ? 1 : 0) }
}

enum LinkQuality {
    /// Combines the drone's Wi-Fi reading, video frame rate and packet silence into 0…100.
    /// - wifiSNR: reply to `wifi?` (roughly 0…100, higher is better); nil = no reading yet.
    /// - videoFPS: decoded frames per second (the Tello sends ~30).
    /// - secondsSinceHeard: time since the last packet of any kind from the drone.
    static func score(wifiSNR: Int?, videoFPS: Int, secondsSinceHeard: Double) -> Int {
        let wifi = Double(min(100, max(0, wifiSNR ?? 70)))
        let fps = min(1, Double(max(0, videoFPS)) / 25) * 100
        var s = 0.5 * wifi + 0.5 * fps
        if secondsSinceHeard.isFinite, secondsSinceHeard > 1.0 {
            s *= max(0, 1 - (secondsSinceHeard - 1) / 2) // 0 after 3 s of silence
        } else if !secondsSinceHeard.isFinite {
            s = 0
        }
        return Int(min(100, max(0, s)).rounded())
    }

    static func level(score: Int, connected: Bool) -> LinkLevel {
        guard connected else { return .lost }
        switch score {
        case 60...: return .good
        case 35..<60: return .fair
        default: return .weak
        }
    }
}

// MARK: - Overheat

enum OverheatLevel: Int, Comparable {
    case normal = 0, warm, hot

    static func < (a: OverheatLevel, b: OverheatLevel) -> Bool { a.rawValue < b.rawValue }

    /// Estimate: Tellos idle in the 60s °C and can switch themselves off in the high 80s.
    static let warmAt = 80
    static let hotAt = 86

    static func from(tempHigh: Int?) -> OverheatLevel {
        guard let t = tempHigh else { return .normal }
        if t >= hotAt { return .hot }
        if t >= warmAt { return .warm }
        return .normal
    }
}

// MARK: - Position hold (downward vision sensor)

enum PositionHoldIssue: Equatable {
    case sensorOutOfRange   // too high / nothing under the drone the sensor can see
    case tooDark            // the camera image is very dark, so the vision sensor is likely too
    case noValidIMU         // the drone itself said "No valid imu": its position hold isn't working

    var message: String {
        switch self {
        case .sensorOutOfRange: return "POSITION HOLD LOST – may drift. Fly lower."
        case .tooDark: return "TOO DARK – position hold weak, may drift"
        case .noValidIMU: return "DRONE CAN'T HOLD POSITION – will drift. More light, patterned floor, or calibrate the IMU"
        }
    }

    var spoken: String {
        switch self {
        case .sensorOutOfRange: return "Position hold lost. Fly lower."
        case .tooDark: return "Too dark. The drone may drift."
        case .noValidIMU: return "The drone can't hold its position. It will drift."
        }
    }

    /// True for the drone's own "No valid imu" error text.
    static func isNoIMUError(_ text: String) -> Bool {
        text.lowercased().contains("imu")
    }

    /// tof ≥ this (cm) means out of range. The Tello reports 6553 when it can't measure.
    static let tofOutOfRange = 1000
    /// Average image brightness 0…1 below this counts as dark (estimate).
    static let darkBrightness = 0.10

    static func evaluate(flying: Bool, tof: Int?, brightness: Double?,
                         droneReportedNoIMU: Bool = false) -> PositionHoldIssue? {
        guard flying else { return nil }
        if droneReportedNoIMU { return .noValidIMU }
        if let tof, tof >= tofOutOfRange { return .sensorOutOfRange }
        if let b = brightness, b < darkBrightness { return .tooDark }
        return nil
    }
}

// MARK: - Wind / drift

/// Reports "windy" when the pilot is not commanding any movement but the drone keeps moving or
/// leaning for a while (it is fighting wind or drifting).
struct DriftDetector {
    /// Horizontal speed (Tello vgx/vgy units, ≈ dm/s) that counts as drifting. Estimate.
    var speedThreshold = 3.0
    /// Lean angle (degrees) while "hovering" that counts as fighting wind. Estimate.
    var tiltThreshold = 6.0
    var holdTime = 1.5
    var clearTime = 3.0

    private(set) var isWindy = false
    private var badSince: Double?
    private var goodSince: Double?

    mutating func reset() {
        isWindy = false; badSince = nil; goodSince = nil
    }

    /// - Returns: true when the windy state changed.
    @discardableResult
    mutating func update(time: Double, flying: Bool, pilotIdle: Bool,
                         speedX: Int?, speedY: Int?, pitch: Int?, roll: Int?) -> Bool {
        let before = isWindy
        guard flying else { reset(); return before != isWindy }
        var drifting = false
        if pilotIdle {
            let vx = Double(speedX ?? 0), vy = Double(speedY ?? 0)
            let speed = (vx * vx + vy * vy).squareRoot()
            let tilt = max(abs(Double(pitch ?? 0)), abs(Double(roll ?? 0)))
            drifting = speed >= speedThreshold || tilt >= tiltThreshold
        }
        if drifting {
            goodSince = nil
            let start = badSince ?? time
            badSince = start
            if time - start >= holdTime { isWindy = true }
        } else {
            badSince = nil
            if isWindy {
                let start = goodSince ?? time
                goodSince = start
                if time - start >= clearTime { isWindy = false; goodSince = nil }
            }
        }
        return before != isWindy
    }
}

// MARK: - Yaw tracking (for shots)

/// Accumulates yaw changes across the ±180° wrap.
struct YawAccumulator {
    private var last: Double?
    private(set) var total: Double = 0

    mutating func update(_ yaw: Double) {
        if let l = last {
            var d = yaw - l
            while d > 180 { d -= 360 }
            while d < -180 { d += 360 }
            total += d
        }
        last = yaw
    }
}

// MARK: - Pre-flight checks

enum CheckLevel: Int, Comparable {
    case ok = 0, warn, fail
    static func < (a: CheckLevel, b: CheckLevel) -> Bool { a.rawValue < b.rawValue }
}

struct PreflightItem: Identifiable, Equatable {
    let id: String
    let title: String
    let detail: String
    let level: CheckLevel
}

struct PreflightInputs {
    var connected = false
    var battery: Int?
    var tempHigh: Int?
    var wifiSNR: Int?
    var controllerConnected = false
    var controllerBattery: Float?
    var videoActive = false
    var brightness: Double?
}

enum Preflight {
    static let minTakeoffBattery = 16
    static let lowBatteryWarn = 40

    static func evaluate(_ i: PreflightInputs) -> [PreflightItem] {
        var items: [PreflightItem] = []

        items.append(i.connected
            ? PreflightItem(id: "link", title: "Drone connected", detail: "Talking to the drone.", level: .ok)
            : PreflightItem(id: "link", title: "Drone not connected", detail: "Join the TELLO Wi-Fi network.", level: .fail))

        if let b = i.battery {
            if b < minTakeoffBattery {
                items.append(PreflightItem(id: "battery", title: "Battery \(b)%", detail: "Too low to take off. Swap the battery.", level: .fail))
            } else if b < lowBatteryWarn {
                items.append(PreflightItem(id: "battery", title: "Battery \(b)%", detail: "Short flight only.", level: .warn))
            } else {
                items.append(PreflightItem(id: "battery", title: "Battery \(b)%", detail: "Good.", level: .ok))
            }
        } else {
            items.append(PreflightItem(id: "battery", title: "Battery unknown", detail: "No telemetry yet.", level: i.connected ? .warn : .fail))
        }

        switch OverheatLevel.from(tempHigh: i.tempHigh) {
        case .hot:
            items.append(PreflightItem(id: "temp", title: "Drone too hot (\(i.tempHigh ?? 0)°C)", detail: "Switch it off for a few minutes to cool down.", level: .fail))
        case .warm:
            items.append(PreflightItem(id: "temp", title: "Drone warm (\(i.tempHigh ?? 0)°C)", detail: "Take off soon or let it cool – it heats up while sitting still.", level: .warn))
        case .normal:
            items.append(PreflightItem(id: "temp", title: i.tempHigh.map { "Temperature \($0)°C" } ?? "Temperature unknown",
                                       detail: i.tempHigh == nil ? "No reading yet." : "Fine.",
                                       level: i.tempHigh == nil && i.connected ? .warn : .ok))
        }

        if let snr = i.wifiSNR {
            items.append(snr < 40
                ? PreflightItem(id: "wifi", title: "Wi-Fi signal weak (\(snr))", detail: "Stand closer or use the extender.", level: .warn)
                : PreflightItem(id: "wifi", title: "Wi-Fi signal \(snr)", detail: "Good.", level: .ok))
        } else {
            items.append(PreflightItem(id: "wifi", title: "Wi-Fi signal unknown", detail: "Waiting for a reading.", level: .warn))
        }

        if i.controllerConnected {
            if let level = i.controllerBattery, level >= 0, level < 0.2 {
                items.append(PreflightItem(id: "pad", title: "Controller battery \(Int(level * 100))%", detail: "Charge or swap the controller batteries.", level: .warn))
            } else {
                items.append(PreflightItem(id: "pad", title: "Controller connected", detail: i.controllerBattery.map { "Battery \(Int($0 * 100))%." } ?? "Ready.", level: .ok))
            }
        } else {
            items.append(PreflightItem(id: "pad", title: "No controller", detail: "Turn on and pair the Xbox controller.", level: .fail))
        }

        items.append(i.videoActive
            ? PreflightItem(id: "video", title: "Video working", detail: "Live picture received.", level: .ok)
            : PreflightItem(id: "video", title: "No video yet", detail: "You need video to fly in the headset.", level: .warn))

        if let b = i.brightness {
            items.append(b < PositionHoldIssue.darkBrightness
                ? PreflightItem(id: "light", title: "Too dark", detail: "The drone holds position with a camera underneath – it needs good light.", level: .warn)
                : PreflightItem(id: "light", title: "Light level OK", detail: "Enough light for position hold.", level: .ok))
        }
        return items
    }

    static func worst(_ items: [PreflightItem]) -> CheckLevel {
        items.map(\.level).max() ?? .ok
    }

    static func firstFailure(_ items: [PreflightItem]) -> PreflightItem? {
        items.first { $0.level == .fail }
    }
}

// MARK: - Drone Wi-Fi credentials

enum WifiCredentials {
    /// Returns an error message, or nil when the name and password can be sent with `wifi ssid pass`.
    static func validate(ssid: String, password: String) -> String? {
        func printableNoSpace(_ s: String) -> Bool {
            s.unicodeScalars.allSatisfy { $0.value > 0x20 && $0.value < 0x7F }
        }
        if ssid.isEmpty { return "Enter a network name." }
        if ssid.count > 32 { return "Network name must be 32 characters or fewer." }
        if !printableNoSpace(ssid) { return "Network name: letters, numbers and symbols only – no spaces." }
        if password.count < 8 { return "Password must be at least 8 characters." }
        if password.count > 63 { return "Password must be 63 characters or fewer." }
        if !printableNoSpace(password) { return "Password: letters, numbers and symbols only – no spaces." }
        return nil
    }

    static func command(ssid: String, password: String) -> String {
        "wifi \(ssid) \(password)"
    }
}

// MARK: - Subnet scan (auto-find)

enum SubnetScan {
    /// Parses dotted IPv4 into a host-order UInt32.
    static func parse(_ text: String) -> UInt32? {
        guard AppSettings.isValidIPv4(text) else { return nil }
        return text.split(separator: ".").reduce(UInt32(0)) { ($0 << 8) | UInt32($1)! }
    }

    static func format(_ v: UInt32) -> String {
        "\(v >> 24 & 0xFF).\(v >> 16 & 0xFF).\(v >> 8 & 0xFF).\(v & 0xFF)"
    }

    /// Every usable host address in the subnet, excluding our own address. Limited to networks of
    /// /22 or smaller (≤ 1022 hosts) so we never flood a big network.
    static func hosts(ip: String, netmask: String) -> [String] {
        guard let a = parse(ip), let m = parse(netmask) else { return [] }
        let hostBits = (~m).nonzeroBitCount
        guard m != 0, hostBits >= 2, hostBits <= 10 else { return [] }
        let network = a & m
        let broadcast = network | ~m
        var out: [String] = []
        out.reserveCapacity(Int(broadcast - network))
        var h = network + 1
        while h < broadcast {
            if h != a { out.append(format(h)) }
            h += 1
        }
        return out
    }

    static func isPrivate(_ ip: String) -> Bool {
        guard let v = parse(ip) else { return false }
        let b0 = v >> 24, b1 = (v >> 16) & 0xFF
        return b0 == 10 || (b0 == 172 && (16...31).contains(b1)) || (b0 == 192 && b1 == 168)
    }
}
