/// Recognises a double pinch (thumb and index finger, twice) from 100 Hz wrist motion.
///
/// Each pinch is a short spike in the second difference of acceleration. A match is two
/// spikes 120-260 ms apart, similar in size, with a steady wrist before and between them.
/// Pure logic with no Apple frameworks, so it can be tested on its own.
struct PinchDetector {
    enum Sensitivity: String, CaseIterable {
        case low, medium, high

        fileprivate var limits: Limits {
            switch self {
            case .low: Limits(spike: 0.14, quiet: 0.45, before: .infinity)
            case .medium: Limits(spike: 0.10, quiet: 0.15, before: 1)
            case .high: Limits(spike: 0.10, quiet: 0.45, before: .infinity)
            }
        }
    }

    fileprivate struct Limits {
        /// Smallest accepted spike, in g.
        let spike: Double
        /// Median and peak motion before the pair, relative to the weaker spike.
        let quiet: Double
        let before: Double
    }

    private struct Point { var time = 0.0, jolt = 0.0, spin = 0.0 }

    static let minGap = 0.120, maxGap = 0.260
    private static let floor = 0.08
    private static let maxSpin = 0.85       // rad/s; a turning wrist is not a pinch
    private static let maxBetween = 0.6
    private static let maxRatio = 2.5
    private static let refractory = 0.7
    private static let history = 25         // samples needed before the first spike
    private static let lookahead = 32       // samples needed after it, at 100 Hz

    var sensitivity: Sensitivity
    private var points: [Point] = []
    private var last: [(time: Double, x: Double, y: Double, z: Double)] = []
    private var readyAt = -Double.infinity

    init(sensitivity: Sensitivity = .medium) { self.sensitivity = sensitivity }

    /// Feed one sample: time in seconds, user acceleration in g, rotation rate in rad/s.
    /// Returns true when a double pinch has just been recognised.
    mutating func add(time: Double, ax: Double, ay: Double, az: Double,
                      gx: Double, gy: Double, gz: Double) -> Bool {
        var p = Point(time: time, jolt: 0, spin: (gx * gx + gy * gy + gz * gz).squareRoot())
        if last.count == 2, time - last[0].time < 0.04 {
            let x = ax - 2 * last[1].x + last[0].x
            let y = ay - 2 * last[1].y + last[0].y
            let z = az - 2 * last[1].z + last[0].z
            p.jolt = (x * x + y * y + z * z).squareRoot()
        }
        if last.count == 2 { last.removeFirst() }
        last.append((time, ax, ay, az))
        points.append(p)
        if points.count > Self.history + Self.lookahead + 1 { points.removeFirst() }
        guard points.count == Self.history + Self.lookahead + 1 else { return false }
        return check(Self.history)
    }

    private func isSpike(_ i: Int) -> Bool {
        let v = points[i].jolt
        guard v > Self.floor else { return false }
        for j in (i - 5)..<i where points[j].jolt >= v { return false }
        for j in (i + 1)...(i + 5) where points[j].jolt > v { return false }
        return true
    }

    private mutating func check(_ a: Int) -> Bool {
        let first = points[a]
        guard first.time >= readyAt, isSpike(a) else { return false }

        var b: Int?
        for j in (a + 1)..<(points.count - 5) {
            let gap = points[j].time - first.time
            guard gap >= Self.minGap, gap <= Self.maxGap, isSpike(j) else { continue }
            if b == nil || points[j].jolt > points[b!].jolt { b = j }
        }
        guard let b else { return false }

        let limits = sensitivity.limits
        let weak = min(first.jolt, points[b].jolt), strong = max(first.jolt, points[b].jolt)
        let quiet = points[(a - 18)..<(a - 3)].map(\.jolt).sorted()
        let between = points[(a + 4)..<max(a + 5, b - 3)].map(\.jolt).sorted()
        guard weak >= limits.spike, strong <= Self.maxRatio * weak,
              quiet[quiet.count / 2] <= limits.quiet * weak,
              between[between.count / 2] <= Self.maxBetween * weak,
              points[(a - 25)..<(a - 3)].allSatisfy({ $0.jolt <= limits.before * weak }),
              points[(a - 18)...b].allSatisfy({ $0.spin <= Self.maxSpin })
        else { return false }
        readyAt = points[b].time + Self.refractory
        return true
    }
}
