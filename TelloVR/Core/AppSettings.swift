import Foundation
import Combine

enum SpeedMode: String {
    case slow, normal

    var scale: Double { self == .slow ? 0.4 : 1.0 }
    var label: String { self == .slow ? "SLOW 40%" : "NORMAL 100%" }
}

/// Persisted user settings (UserDefaults). Every change is saved immediately.
final class AppSettings: ObservableObject {
    static let defaultDroneIP = "192.168.10.1"

    enum Defaults {
        static let deadzone = 0.10
        static let expo = 0.30
        static let sensitivity = 1.0
        static let eyeSpacing = 0.0
        static let zoom = 1.0
        static let k1 = 0.22
        static let k2 = 0.10
    }

    private enum Key {
        static let droneIP = "droneIP"
        static let deadzone = "deadzone"
        static let expo = "expo"
        static let sensitivity = "sensitivity"
        static let vrMode = "vrMode"
        static let eyeSpacing = "eyeSpacing"
        static let zoom = "zoom"
        static let distortionEnabled = "distortionEnabled"
        static let k1 = "distortionK1"
        static let k2 = "distortionK2"
        static let flipsEnabled = "flipsEnabled"
        static let debugUnlocked = "debugUnlocked"
    }

    private let store: UserDefaults

    // Connection (hidden debug setting)
    @Published var droneIP: String { didSet { store.set(droneIP, forKey: Key.droneIP) } }
    @Published var debugUnlocked: Bool { didSet { store.set(debugUnlocked, forKey: Key.debugUnlocked) } }

    // Controls
    @Published var deadzone: Double { didSet { store.set(deadzone, forKey: Key.deadzone) } }
    @Published var expo: Double { didSet { store.set(expo, forKey: Key.expo) } }
    @Published var sensitivity: Double { didSet { store.set(sensitivity, forKey: Key.sensitivity) } }
    @Published var flipsEnabled: Bool { didSet { store.set(flipsEnabled, forKey: Key.flipsEnabled) } }

    // VR view
    @Published var vrMode: Bool { didSet { store.set(vrMode, forKey: Key.vrMode) } }
    @Published var eyeSpacing: Double { didSet { store.set(eyeSpacing, forKey: Key.eyeSpacing) } }
    @Published var zoom: Double { didSet { store.set(zoom, forKey: Key.zoom) } }
    @Published var distortionEnabled: Bool { didSet { store.set(distortionEnabled, forKey: Key.distortionEnabled) } }
    @Published var distortionK1: Double { didSet { store.set(distortionK1, forKey: Key.k1) } }
    @Published var distortionK2: Double { didSet { store.set(distortionK2, forKey: Key.k2) } }

    init(store: UserDefaults = .standard) {
        self.store = store
        droneIP = store.string(forKey: Key.droneIP) ?? AppSettings.defaultDroneIP
        debugUnlocked = store.bool(forKey: Key.debugUnlocked)
        deadzone = AppSettings.double(store, Key.deadzone, Defaults.deadzone)
        expo = AppSettings.double(store, Key.expo, Defaults.expo)
        sensitivity = AppSettings.double(store, Key.sensitivity, Defaults.sensitivity)
        flipsEnabled = store.bool(forKey: Key.flipsEnabled) // default false: flips disabled
        vrMode = store.bool(forKey: Key.vrMode)
        eyeSpacing = AppSettings.double(store, Key.eyeSpacing, Defaults.eyeSpacing)
        zoom = AppSettings.double(store, Key.zoom, Defaults.zoom)
        distortionEnabled = store.bool(forKey: Key.distortionEnabled)
        distortionK1 = AppSettings.double(store, Key.k1, Defaults.k1)
        distortionK2 = AppSettings.double(store, Key.k2, Defaults.k2)
    }

    var controlProfileBase: ControlProfile {
        ControlProfile(deadzone: deadzone, expo: expo, sensitivity: sensitivity, speedScale: 1.0)
    }

    func resetControls() {
        deadzone = Defaults.deadzone
        expo = Defaults.expo
        sensitivity = Defaults.sensitivity
    }

    func resetVR() {
        eyeSpacing = Defaults.eyeSpacing
        zoom = Defaults.zoom
        distortionK1 = Defaults.k1
        distortionK2 = Defaults.k2
    }

    /// Accepts dotted IPv4 only (the Tello SDK is IPv4).
    static func isValidIPv4(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { p in
            guard !p.isEmpty, p.count <= 3, p.allSatisfy({ $0.isNumber }), let n = Int(p) else { return false }
            return n >= 0 && n <= 255
        }
    }

    private static func double(_ store: UserDefaults, _ key: String, _ fallback: Double) -> Double {
        if let v = store.object(forKey: key) as? Double, v.isFinite { return v }
        if let n = store.object(forKey: key) as? NSNumber { return n.doubleValue }
        return fallback
    }
}
