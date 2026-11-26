import Foundation

/// Telemetry from the Tello state stream (UDP 8890), e.g.
/// `pitch:0;roll:0;yaw:0;vgx:0;vgy:0;vgz:0;templ:60;temph:63;tof:10;h:0;bat:87;baro:12.3;time:0;agx:0;agy:0;agz:-1000;`
struct TelloState: Equatable {
    var battery: Int?        // %
    var height: Int?         // cm, relative to take-off point
    var tof: Int?            // cm, time-of-flight distance sensor
    var tempLow: Int?        // °C
    var tempHigh: Int?       // °C
    var flightTime: Int?     // s, motor-on time
    var pitch: Int?
    var roll: Int?
    var yaw: Int?
    var speedX: Int?
    var speedY: Int?
    var speedZ: Int?
    var barometer: Double?

    /// Returns nil if the string does not look like a Tello state packet.
    static func parse(_ text: String) -> TelloState? {
        var fields: [String: String] = [:]
        for part in text.split(whereSeparator: { $0 == ";" || $0 == "\r" || $0 == "\n" }) {
            let kv = part.split(separator: ":", maxSplits: 1)
            guard kv.count == 2 else { continue }
            let key = kv[0].trimmingCharacters(in: .whitespaces)
            let value = kv[1].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { fields[key] = value }
        }
        guard fields["bat"] != nil || fields["h"] != nil else { return nil }

        func int(_ key: String) -> Int? {
            guard let raw = fields[key] else { return nil }
            if let i = Int(raw) { return i }
            if let d = Double(raw), d.isFinite { return Int(d.rounded()) }
            return nil
        }

        var s = TelloState()
        s.battery = int("bat")
        s.height = int("h")
        s.tof = int("tof")
        s.tempLow = int("templ")
        s.tempHigh = int("temph")
        s.flightTime = int("time")
        s.pitch = int("pitch")
        s.roll = int("roll")
        s.yaw = int("yaw")
        s.speedX = int("vgx")
        s.speedY = int("vgy")
        s.speedZ = int("vgz")
        s.barometer = fields["baro"].flatMap { Double($0) }
        return s
    }
}
