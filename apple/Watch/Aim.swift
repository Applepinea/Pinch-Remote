import Foundation

/// Turns wrist rotation into pointer movement or a stick position. Works from gravity, so it
/// does not matter how the arm is lying. Foundation only, so it can be tested on its own.
struct Aim {
    struct Vector {
        var x = 0.0, y = 0.0, z = 0.0
        static func * (a: Vector, k: Double) -> Vector { Vector(x: a.x * k, y: a.y * k, z: a.z * k) }
        static func + (a: Vector, b: Vector) -> Vector { Vector(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z) }
        func dot(_ b: Vector) -> Double { x * b.x + y * b.y + z * b.z }
        func cross(_ b: Vector) -> Vector { Vector(x: y * b.z - z * b.y, y: z * b.x - x * b.z, z: x * b.y - y * b.x) }
        var length: Double { dot(self).squareRoot() }
    }

    private static let still = 0.035        // rad/s; below this the wrist is resting
    private static let bump = 0.10          // g; a pinch shakes the wrist, so hold still for it
    private static let shaking = 0.12       // rad/s; second difference, 0.03 for a calm wrist
    private static let fullTilt = 0.42      // rad of turning for a stick at its end
    private static let stickRest = 0.10

    /// +1 when the watch's x axis points at the hand, -1 when it points at the elbow.
    var towardHand = 1.0
    /// -3...3
    var speed = 0

    private var last: Double?
    private var quietFrom = 0.0
    private var shake = (from: 0.0, sure: 0.0, latest: 0.0)
    private var turns: [Vector] = []
    private var recent: [Vector] = []
    private var right = Vector(y: -1)
    private var move = (x: 0.0, y: 0.0)
    private var tilt = (x: 0.0, y: 0.0)

    /// Our own haptic is about to shake the watch, too softly to look like a bump but enough to
    /// push the pointer. Hold still until `sure`, then until the shaking ends, at most to `latest`.
    mutating func expectShake(from: Double, sure: Double, latest: Double) { shake = (from, sure, latest) }

    mutating func add(time: Double, rotation w: Vector, gravity: Vector, acceleration a: Vector) {
        let dt = min(0.05, max(0, time - (last ?? time)))
        last = time
        if recent.count == 2 {
            let j = Vector(x: a.x - 2 * recent[1].x + recent[0].x, y: a.y - 2 * recent[1].y + recent[0].y, z: a.z - 2 * recent[1].z + recent[0].z)
            if j.length > Self.bump { quietFrom = time + 0.08 }
            recent.removeFirst()
        }
        recent.append(a)
        var jerk = 0.0
        if turns.count == 2 {
            jerk = (w + turns[1] * -2 + turns[0]).length
            turns.removeFirst()
        }
        turns.append(w)
        if time >= shake.from, time < shake.sure || (time < shake.latest && jerk > Self.shaking) {
            quietFrom = max(quietFrom, time < shake.sure ? shake.sure : time + 0.03)
        }
        guard time >= quietFrom else { return }

        let up = gravity * -1
        let side = Vector(x: towardHand).cross(up)
        // With the forearm straight up there is no "right"; keep the last one.
        if side.length > 0.25 { right = side * (1 / side.length) }
        let turn = -w.dot(up), lift = w.dot(right)  // to the right, upwards; rad/s
        let rate = (turn * turn + lift * lift).squareRoot()
        guard rate > Self.still else { return }
        let gain = (rate - Self.still) / rate * pow(1.35, Double(speed)) * dt
        let faster = min(2.2, 0.8 + rate * 0.6)     // slow is precise, fast crosses the screen
        move.x += turn * gain * faster * 1000
        move.y -= lift * gain * faster * 1000
        // Turning past the end drags the centre along, so turning back responds at once.
        tilt.x = max(-1, min(1, tilt.x + turn * gain / Self.fullTilt))
        tilt.y = max(-1, min(1, tilt.y + lift * gain / Self.fullTilt))
    }

    /// Whole pixels to move since the last call; y is down. Fractions are kept.
    mutating func takeMove() -> (dx: Int16, dy: Int16)? {
        let x = move.x.rounded(.towardZero), y = move.y.rounded(.towardZero)
        guard x != 0 || y != 0 else { return nil }
        move.x -= x
        move.y -= y
        return (Int16(max(-3000, min(3000, x))), Int16(max(-3000, min(3000, y))))
    }

    /// Stick position; y is up.
    var stick: (x: Int16, y: Int16) {
        let r = (tilt.x * tilt.x + tilt.y * tilt.y).squareRoot()
        guard r > Self.stickRest else { return (0, 0) }
        let k = min(1, (r - Self.stickRest) / (1 - Self.stickRest)) / r * 32767
        return (Int16(tilt.x * k), Int16(tilt.y * k))
    }

    /// Where the wrist is now becomes the centre.
    mutating func recenter() { tilt = (0, 0); move = (0, 0) }
}
