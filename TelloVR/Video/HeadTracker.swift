import Foundation
import CoreMotion
import simd

/// Reads the phone's orientation (gyro + accelerometer) for head tracking. Pull based: the
/// renderer asks for the newest sample every display frame (120 Hz on iPhone 15 Pro), so there is
/// no queue between the sensor and the screen.
final class HeadTracker {
    private let motion = CMMotionManager()
    private var running = false
    private var recenterRequested = true
    private(set) var forwardYaw: Double = 0

    /// Display latency we predict ahead to hide (seconds).
    var prediction: Double = 0.02

    var isAvailable: Bool { motion.isDeviceMotionAvailable }

    func start() {
        guard !running, motion.isDeviceMotionAvailable else { return }
        running = true
        motion.deviceMotionUpdateInterval = 1.0 / 120.0
        let frames = CMMotionManager.availableAttitudeReferenceFrames()
        // Gyro + gravity only (no compass): no sudden jumps from magnets in the drone or controller.
        // Slow yaw drift is fixed by re-centring (R3 by default).
        let frame: CMAttitudeReferenceFrame = frames.contains(.xArbitraryZVertical) ? .xArbitraryZVertical : .xArbitraryCorrectedZVertical
        motion.startDeviceMotionUpdates(using: frame)
        recenterRequested = true
    }

    func stop() {
        guard running else { return }
        running = false
        motion.stopDeviceMotionUpdates()
    }

    /// The next pose read becomes "straight ahead".
    func recenter() {
        recenterRequested = true
    }

    /// View → render rotation for this display frame, or nil if no sensor data yet.
    func viewToRender(landscapeRight: Bool, inverted: Bool) -> simd_double3x3? {
        guard running, let dm = motion.deviceMotion else { return nil }
        let q = dm.attitude.quaternion
        var attitude = simd_quatd(ix: q.x, iy: q.y, iz: q.z, r: q.w)
        let rate = SIMD3(dm.rotationRate.x, dm.rotationRate.y, dm.rotationRate.z)
        attitude = HeadMath.predict(attitude, rotationRate: rate, dt: prediction)

        if recenterRequested {
            recenterRequested = false
            let head = HeadMath.headInReference(attitude: attitude,
                                                basis: HeadMath.viewBasis(landscapeRight: landscapeRight),
                                                inverted: inverted)
            forwardYaw = HeadMath.gazeYaw(head)
        }
        return HeadMath.viewToRender(attitude: attitude, landscapeRight: landscapeRight,
                                     forwardYaw: forwardYaw, inverted: inverted)
    }
}

/// Fast-changing values the renderer reads every frame (main thread only). Written by AppModel.
final class LiveRenderState {
    /// Drone attitude in degrees (from telemetry, ~10 Hz).
    var droneRoll: Double = 0
    var dronePitch: Double = 0
    /// 0…1: how much the drone is moving/turning (drives the comfort vignette).
    var motionAmount: Double = 0
    /// 0 = whole view faded to black (snap turns, flips), 1 = visible.
    var sceneFadeTarget: Double = 1
    /// Shots force cinema mode while they run (spins and orbits are sickness triggers).
    var forceCinema = false
    /// Headset setup wizard: draw the calibration grid instead of the scene.
    var calibrationGrid = false
}
