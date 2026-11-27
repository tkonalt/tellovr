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
        static let headsetFOV = 90.0
        static let cinemaDegrees = 60.0
        static let maxHeight = 5.0
        static let beginnerCeiling = 3.0
        static let snapAngle = 45
    }

    private let store: UserDefaults
    /// True while a comfort preset is being applied, so the individual setters don't flip the
    /// preset to "Custom".
    private var applyingPreset = false

    // MARK: Connection
    @Published var droneIP: String { didSet { store.set(droneIP, forKey: "droneIP") } }
    @Published var debugUnlocked: Bool { didSet { store.set(debugUnlocked, forKey: "debugUnlocked") } }
    @Published var autoFindDrone: Bool { didSet { store.set(autoFindDrone, forKey: "autoFindDrone") } }

    // MARK: Controls
    @Published var deadzone: Double { didSet { store.set(deadzone, forKey: "deadzone") } }
    @Published var expo: Double { didSet { store.set(expo, forKey: "expo") } }
    @Published var sensitivity: Double { didSet { store.set(sensitivity, forKey: "sensitivity") } }
    @Published var layout: ControlLayout { didSet { saveJSON(layout, "controlLayout") } }
    @Published var savedLayouts: [NamedLayout] { didSet { saveJSON(savedLayouts, "savedLayouts") } }

    // MARK: Flight & safety
    @Published var flipsEnabled: Bool { didSet { store.set(flipsEnabled, forKey: "flipsEnabled") } }
    @Published var maxHeightMeters: Double { didSet { store.set(maxHeightMeters, forKey: "maxHeightMeters") } }
    @Published var beginnerMode: Bool { didSet { store.set(beginnerMode, forKey: "beginnerMode") } }

    // MARK: VR view
    @Published var vrMode: Bool { didSet { store.set(vrMode, forKey: "vrMode") } }
    @Published var eyeSpacing: Double { didSet { store.set(eyeSpacing, forKey: "eyeSpacing") } }
    @Published var zoom: Double { didSet { store.set(zoom, forKey: "zoom") } }
    @Published var distortionEnabled: Bool { didSet { store.set(distortionEnabled, forKey: "distortionEnabled") } }
    @Published var distortionK1: Double { didSet { store.set(distortionK1, forKey: "distortionK1") } }
    @Published var distortionK2: Double { didSet { store.set(distortionK2, forKey: "distortionK2") } }
    @Published var headsetFOV: Double { didSet { store.set(headsetFOV, forKey: "headsetFOV") } }
    @Published var cinemaDegrees: Double { didSet { store.set(cinemaDegrees, forKey: "cinemaDegrees") } }
    @Published var hideIslandArea: Bool { didSet { store.set(hideIslandArea, forKey: "hideIslandArea") } }
    @Published var headsetSetupDone: Bool { didSet { store.set(headsetSetupDone, forKey: "headsetSetupDone") } }

    // MARK: Comfort
    @Published var comfortPreset: ComfortPreset { didSet { store.set(comfortPreset.rawValue, forKey: "comfortPreset") } }
    @Published var vrStyle: VRStyle { didSet { store.set(vrStyle.rawValue, forKey: "vrStyle"); markCustom() } }
    @Published var vignetteStrength: Double { didSet { store.set(vignetteStrength, forKey: "vignetteStrength"); markCustom() } }
    @Published var rampTime: Double { didSet { store.set(rampTime, forKey: "rampTime"); markCustom() } }
    @Published var turnLimit: Double { didSet { store.set(turnLimit, forKey: "turnLimit"); markCustom() } }
    @Published var snapTurnsOnly: Bool { didSet { store.set(snapTurnsOnly, forKey: "snapTurnsOnly"); markCustom() } }
    @Published var horizonLock: Bool { didSet { store.set(horizonLock, forKey: "horizonLock"); markCustom() } }
    @Published var comfortFrame: Bool { didSet { store.set(comfortFrame, forKey: "comfortFrame"); markCustom() } }
    @Published var snapAngle: Int { didSet { store.set(snapAngle, forKey: "snapAngle") } }
    @Published var comfortCheckEnabled: Bool { didSet { store.set(comfortCheckEnabled, forKey: "comfortCheckEnabled") } }
    @Published var comfortStreak: Int { didSet { store.set(comfortStreak, forKey: "comfortStreak") } }

    // MARK: HUD, voice, recording
    @Published var hudLevel: HUDLevel { didSet { store.set(hudLevel.rawValue, forKey: "hudLevel") } }
    @Published var voiceEnabled: Bool { didSet { store.set(voiceEnabled, forKey: "voiceEnabled") } }
    @Published var voiceBatteryCallouts: Bool { didSet { store.set(voiceBatteryCallouts, forKey: "voiceBatteryCallouts") } }
    @Published var keepRecordingCopy: Bool { didSet { store.set(keepRecordingCopy, forKey: "keepRecordingCopy") } }

    // MARK: Debug (hidden) – escape hatches for sign conventions I couldn't verify without hardware
    @Published var invertHeadTracking: Bool { didSet { store.set(invertHeadTracking, forKey: "invertHeadTracking") } }
    @Published var invertHorizonRoll: Bool { didSet { store.set(invertHorizonRoll, forKey: "invertHorizonRoll") } }
    @Published var invertHorizonPitch: Bool { didSet { store.set(invertHorizonPitch, forKey: "invertHorizonPitch") } }

    init(store: UserDefaults = .standard) {
        self.store = store
        func double(_ key: String, _ fallback: Double) -> Double {
            if let n = store.object(forKey: key) as? NSNumber, n.doubleValue.isFinite { return n.doubleValue }
            return fallback
        }
        func bool(_ key: String, _ fallback: Bool) -> Bool {
            store.object(forKey: key) == nil ? fallback : store.bool(forKey: key)
        }
        func int(_ key: String, _ fallback: Int) -> Int {
            store.object(forKey: key) == nil ? fallback : store.integer(forKey: key)
        }
        func json<T: Decodable>(_ key: String, _ type: T.Type) -> T? {
            guard let data = store.data(forKey: key) else { return nil }
            return try? JSONDecoder().decode(type, from: data)
        }

        let preset = ComfortPreset(rawValue: store.string(forKey: "comfortPreset") ?? "") ?? .comfortable
        let comfortDefaults = ComfortPreset.comfortable.values!

        droneIP = store.string(forKey: "droneIP") ?? AppSettings.defaultDroneIP
        debugUnlocked = bool("debugUnlocked", false)
        autoFindDrone = bool("autoFindDrone", true)

        deadzone = double("deadzone", Defaults.deadzone)
        expo = double("expo", Defaults.expo)
        sensitivity = double("sensitivity", Defaults.sensitivity)
        layout = json("controlLayout", ControlLayout.self) ?? LayoutPreset.gameTriggers.layout
        savedLayouts = json("savedLayouts", [NamedLayout].self) ?? []

        flipsEnabled = bool("flipsEnabled", false)
        maxHeightMeters = double("maxHeightMeters", Defaults.maxHeight)
        beginnerMode = bool("beginnerMode", false)

        vrMode = bool("vrMode", false)
        eyeSpacing = double("eyeSpacing", Defaults.eyeSpacing)
        zoom = double("zoom", Defaults.zoom)
        distortionEnabled = bool("distortionEnabled", false)
        distortionK1 = double("distortionK1", Defaults.k1)
        distortionK2 = double("distortionK2", Defaults.k2)
        headsetFOV = double("headsetFOV", Defaults.headsetFOV)
        cinemaDegrees = double("cinemaDegrees", Defaults.cinemaDegrees)
        hideIslandArea = bool("hideIslandArea", true)
        headsetSetupDone = bool("headsetSetupDone", false)

        comfortPreset = preset
        vrStyle = VRStyle(rawValue: store.string(forKey: "vrStyle") ?? "") ?? comfortDefaults.style
        vignetteStrength = double("vignetteStrength", comfortDefaults.vignette)
        rampTime = double("rampTime", comfortDefaults.rampTime)
        turnLimit = double("turnLimit", comfortDefaults.turnLimit)
        snapTurnsOnly = bool("snapTurnsOnly", comfortDefaults.snapTurnsOnly)
        horizonLock = bool("horizonLock", comfortDefaults.horizonLock)
        comfortFrame = bool("comfortFrame", comfortDefaults.comfortFrame)
        snapAngle = int("snapAngle", Defaults.snapAngle)
        comfortCheckEnabled = bool("comfortCheckEnabled", true)
        comfortStreak = int("comfortStreak", 0)

        hudLevel = HUDLevel(rawValue: store.string(forKey: "hudLevel") ?? "") ?? .full
        voiceEnabled = bool("voiceEnabled", true)
        voiceBatteryCallouts = bool("voiceBatteryCallouts", true)
        keepRecordingCopy = bool("keepRecordingCopy", false)

        invertHeadTracking = bool("invertHeadTracking", false)
        invertHorizonRoll = bool("invertHorizonRoll", false)
        invertHorizonPitch = bool("invertHorizonPitch", false)
    }

    // MARK: Derived

    var controlProfileBase: ControlProfile {
        ControlProfile(deadzone: deadzone, expo: expo, sensitivity: sensitivity, speedScale: 1.0)
    }

    /// Height limit actually enforced (beginner mode caps it at 3 m).
    var effectiveCeilingMeters: Double {
        beginnerMode ? min(maxHeightMeters, Defaults.beginnerCeiling) : maxHeightMeters
    }

    var flipsAllowed: Bool { flipsEnabled && !beginnerMode }

    // MARK: Comfort presets

    func applyComfortPreset(_ preset: ComfortPreset) {
        guard let v = preset.values else { comfortPreset = .custom; return }
        applyingPreset = true
        vrStyle = v.style
        vignetteStrength = v.vignette
        rampTime = v.rampTime
        turnLimit = v.turnLimit
        snapTurnsOnly = v.snapTurnsOnly
        horizonLock = v.horizonLock
        comfortFrame = v.comfortFrame
        if preset == .comfortable { flipsEnabled = false }
        applyingPreset = false
        comfortPreset = preset
    }

    private func markCustom() {
        guard !applyingPreset, comfortPreset != .custom else { return }
        if let v = comfortPreset.values, v != currentComfortValues {
            comfortPreset = .custom
        }
    }

    private var currentComfortValues: ComfortValues {
        ComfortValues(style: vrStyle, vignette: vignetteStrength, rampTime: rampTime, turnLimit: turnLimit,
                      snapTurnsOnly: snapTurnsOnly, horizonLock: horizonLock, comfortFrame: comfortFrame)
    }

    // MARK: Resets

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
        headsetFOV = Defaults.headsetFOV
        cinemaDegrees = Defaults.cinemaDegrees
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

    private func saveJSON<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { store.set(data, forKey: key) }
    }
}
