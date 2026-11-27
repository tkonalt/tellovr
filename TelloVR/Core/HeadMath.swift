import Foundation
import simd

/// Head-tracking maths for a phone in a VR headset (landscape, screen facing your eyes).
///
/// Frames:
///  - device: CoreMotion device axes (x right, y up, z out of the screen in portrait).
///  - reference: CoreMotion's reference frame with z pointing up (gravity aligned).
///  - view: what the eye sees: x right, y up, -z forward (into the headset).
///  - render: the virtual room: y up, -z = the direction you faced when you last re-centred.
enum HeadMath {
    /// Columns = view right, view up, view back, expressed in device axes.
    /// `landscapeRight` = UIInterfaceOrientation.landscapeRight (USB-C port on the right).
    static func viewBasis(landscapeRight: Bool) -> simd_double3x3 {
        if landscapeRight {
            return simd_double3x3(columns: (SIMD3(0, -1, 0), SIMD3(1, 0, 0), SIMD3(0, 0, 1)))
        } else {
            return simd_double3x3(columns: (SIMD3(0, 1, 0), SIMD3(-1, 0, 0), SIMD3(0, 0, 1)))
        }
    }

    /// Rotation taking view vectors into the reference frame.
    /// `attitude` maps device → reference. If a device turns out to use the opposite convention,
    /// `inverted` (a hidden debug toggle) flips it.
    static func headInReference(attitude: simd_quatd, basis: simd_double3x3, inverted: Bool = false) -> simd_double3x3 {
        let m = simd_double3x3(attitude)
        return (inverted ? m.transpose : m) * basis
    }

    /// Compass-style yaw (radians) of where the head is looking, in the reference frame.
    static func gazeYaw(_ head: simd_double3x3) -> Double {
        let g = head * SIMD3(0, 0, -1)
        return atan2(g.y, g.x)
    }

    /// Reference → render rotation for a given "forward" yaw (from `gazeYaw` at re-centre time).
    static func referenceToRender(forwardYaw psi: Double) -> simd_double3x3 {
        let s = sin(psi), c = cos(psi)
        // Rows: render x (right), render y (up), render z (back).
        return simd_double3x3(rows: [SIMD3(s, -c, 0), SIMD3(0, 0, 1), SIMD3(-c, -s, 0)])
    }

    /// Final rotation used by the shader: view → render.
    static func viewToRender(attitude: simd_quatd, landscapeRight: Bool, forwardYaw: Double,
                             inverted: Bool = false) -> simd_double3x3 {
        let head = headInReference(attitude: attitude, basis: viewBasis(landscapeRight: landscapeRight), inverted: inverted)
        return referenceToRender(forwardYaw: forwardYaw) * head
    }

    /// Predicts the attitude `dt` seconds ahead using the gyro rate (device axes, rad/s), to hide
    /// display latency.
    static func predict(_ attitude: simd_quatd, rotationRate: SIMD3<Double>, dt: Double) -> simd_quatd {
        let rate = simd_length(rotationRate)
        guard rate > 1e-6, dt > 0, rate.isFinite else { return attitude }
        let dq = simd_quatd(angle: rate * dt, axis: rotationRate / rate)
        return simd_normalize(attitude * dq) // body-frame rotation applies on the right
    }
}
