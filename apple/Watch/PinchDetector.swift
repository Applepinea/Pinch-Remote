/// Recognises a single or double pinch (thumb and index finger) from 100 Hz wrist motion.
///
/// Each pinch is a short spike in the second difference of acceleration. A double pinch is
/// two spikes 120-260 ms apart, similar in size, with a steady wrist before and between them.
/// A single pinch is one spike after a steady wrist: quicker, but easier to trigger by accident.
/// Pure logic with no Apple frameworks, so it can be tested on its own.
struct PinchDetector {
    enum Pinch: String { case single, double }

    /// Which pinches to listen for. With `both`, a single is reported only after the time
    /// for a second pinch has passed, about 0.3 s, so that a double is never split.
    enum Gesture: String, CaseIterable { case double, single, both }

    enum Sensitivity: String, CaseIterable {
        case low, medium, high

        fileprivate var limits: Limits {
            switch self {
            case .low: Limits(spike: 0.14, quiet: 0.45, before: .infinity)
            case .medium: Limits(spike: 0.10, quiet: 0.15, before: 1)
            case .high: Limits(spike: 0.10, quiet: 0.45, before: .infinity)
            }
        }

        fileprivate var singleLimits: Limits {
            switch self {
            case .low: Limits(spike: 0.15, quiet: 0.05, before: 0.3, spin: 0.6)
            case .medium: Limits(spike: 0.15, quiet: 0.05, before: 0.5)
            case .high: Limits(spike: 0.18, quiet: 0.3, before: 1)
            }
        }
    }

    fileprivate struct Limits {
        /// Smallest accepted spike, in g.
        let spike: Double
        /// Median and peak motion before the pair, relative to the weaker spike.
        let quiet: Double
        let before: Double
        /// Fastest accepted rotation in rad/s; a turning wrist is not a pinch.
        var spin = 0.85
    }

    private struct Point { var time = 0.0, jolt = 0.0, spin = 0.0 }

    static let minGap = 0.120, maxGap = 0.260
    private static let floor = 0.08
    private static let maxBetween = 0.6
    private static let maxRatio = 2.5
    private static let refractory = 0.7
    private static let history = 25         // samples needed before the first spike
    private static let lookahead = 32       // samples needed after it, at 100 Hz

    let gesture: Gesture
    let sensitivity: Sensitivity
    private var points: [Point] = []
    private var last: [(time: Double, x: Double, y: Double, z: Double)] = []
    private var readyAt = -Double.infinity

    init(gesture: Gesture = .double, sensitivity: Sensitivity = .medium) {
        self.gesture = gesture
        self.sensitivity = sensitivity
    }

    /// Feed one sample: time in seconds, user acceleration in g, rotation rate in rad/s.
    /// Returns the pinch that has just been recognised, if any.
    mutating func add(time: Double, ax: Double, ay: Double, az: Double,
                      gx: Double, gy: Double, gz: Double) -> Pinch? {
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
        guard points.count == Self.history + Self.lookahead + 1 else { return nil }
        // A single pinch needs only enough later samples to confirm the peak.
        switch gesture {
        case .single: return checkSingle(points.count - 7) ? .single : nil
        case .double: return checkDouble(Self.history) ? .double : nil
        case .both:
            if checkDouble(Self.history) { return .double }
            return checkSingle(Self.history) ? .single : nil
        }
    }

    private mutating func checkSingle(_ a: Int) -> Bool {
        let spike = points[a]
        let limits = sensitivity.singleLimits
        guard spike.time >= readyAt, isSpike(a), spike.jolt >= limits.spike,
              isSteady(before: a, through: a + 5, size: spike.jolt, limits)
        else { return false }
        readyAt = spike.time + Self.refractory
        return true
    }

    private func isSteady(before a: Int, through end: Int, size: Double, _ limits: Limits) -> Bool {
        let quiet = points[(a - 18)..<(a - 3)].map(\.jolt).sorted()
        return quiet[quiet.count / 2] <= limits.quiet * size
            && points[(a - 25)..<(a - 3)].allSatisfy { $0.jolt <= limits.before * size }
            && points[(a - 18)...end].allSatisfy { $0.spin <= limits.spin }
    }

    private func isSpike(_ i: Int) -> Bool {
        let v = points[i].jolt
        guard v > Self.floor else { return false }
        for j in (i - 5)..<i where points[j].jolt >= v { return false }
        for j in (i + 1)...(i + 5) where points[j].jolt > v { return false }
        return true
    }

    private mutating func checkDouble(_ a: Int) -> Bool {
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
        let between = points[(a + 4)..<max(a + 5, b - 3)].map(\.jolt).sorted()
        guard weak >= limits.spike, strong <= Self.maxRatio * weak,
              between[between.count / 2] <= Self.maxBetween * weak,
              isSteady(before: a, through: b, size: weak, limits)
        else { return false }
        readyAt = points[b].time + Self.refractory
        return true
    }
}
