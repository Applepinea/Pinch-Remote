import Foundation

/// Recognises single and double pinches (thumb and index finger) from 100 Hz wrist motion.
///
/// Each pinch is a short spike in the second difference of acceleration. A double pinch is
/// two spikes 90-250 ms apart, scored by how much they stand out from a steady wrist.
/// A single pinch is one strong spike after a steady wrist.
/// No Apple-only frameworks, so it can be tested on its own.
struct PinchDetector {
    enum Pinch: String { case single, double }

    /// Which pinches to listen for. With `both`, a single is reported only after the time
    /// for a second pinch has passed, about 0.3 s, so that a double is never split.
    enum Gesture: String, CaseIterable { case double, single, both }

    enum Sensitivity: String, CaseIterable {
        case low, medium, high

        fileprivate var doubleScore: Double {
            switch self {
            case .low: 1.75
            case .medium: 1.25
            case .high: 0.75
            }
        }

        /// Smallest single spike and largest preceding median motion, both in g.
        fileprivate var single: (spike: Double, quiet: Double) {
            switch self {
            case .low: (0.28, 0.015)
            case .medium: (0.28, 0.02)
            case .high: (0.25, 0.03)
            }
        }
    }

    private struct Point { var time = 0.0, jolt = 0.0, spin = 0.0 }

    private static let floor = 0.06
    private static let gap = 0.09...0.25
    private static let rebound = 0.36       // a weaker second spike is the hand settling
    private static let singleBefore = 0.8
    private static let maxSpin = 1.1        // rad/s; a turning wrist is not a pinch
    private static let refractory = 0.6
    private static let history = 25         // samples needed before the first spike
    private static let lookahead = 32       // samples needed after it, at 100 Hz

    let gesture: Gesture
    let sensitivity: Sensitivity
    private var points: [Point] = []
    private var last: [(time: Double, x: Double, y: Double, z: Double)] = []
    private var readyAt = -Double.infinity

    init(gesture: Gesture = .both, sensitivity: Sensitivity = .medium) {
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
        switch gesture {
        // A lone single needs only enough later samples to confirm the peak.
        case .single: return checkSingle(points.count - 7) ? .single : nil
        case .double: return checkDouble(Self.history) ? .double : nil
        case .both:
            if checkDouble(Self.history) { return .double }
            return checkSingle(Self.history) ? .single : nil
        }
    }

    private func isSpike(_ i: Int) -> Bool {
        let v = points[i].jolt
        guard v > Self.floor else { return false }
        for j in (i - 5)..<i where points[j].jolt >= v { return false }
        for j in (i + 1)...(i + 5) where points[j].jolt > v { return false }
        return true
    }

    private func median(_ range: Range<Int>) -> Double {
        let v = points[range].map(\.jolt).sorted()
        return v[v.count / 2]
    }

    private func peak(_ range: Range<Int>, _ key: KeyPath<Point, Double>) -> Double {
        points[range].map { $0[keyPath: key] }.max() ?? 0
    }

    private mutating func checkSingle(_ a: Int) -> Bool {
        let spike = points[a]
        guard spike.time >= readyAt, isSpike(a), spike.jolt >= sensitivity.single.spike,
              median((a - 18)..<(a - 3)) <= sensitivity.single.quiet,
              peak((a - 25)..<(a - 3), \.jolt) <= Self.singleBefore * spike.jolt,
              peak((a - 18)..<(a + 6), \.spin) <= Self.maxSpin
        else { return false }
        readyAt = spike.time + Self.refractory
        return true
    }

    private mutating func checkDouble(_ a: Int) -> Bool {
        let first = points[a]
        guard first.time >= readyAt, isSpike(a) else { return false }
        var best: (score: Double, time: Double)?
        for b in (a + 8)..<(points.count - 5) {
            let gap = points[b].time - first.time
            guard Self.gap.contains(gap), isSpike(b),
                  points[b].jolt >= Self.rebound * first.jolt,
                  peak((a - 18)..<(b + 1), \.spin) <= Self.maxSpin else { continue }
            let s = score(a, b, gap)
            if best == nil || s > best!.score { best = (s, points[b].time) }
        }
        guard let best, best.score >= sensitivity.doubleScore else { return false }
        readyAt = best.time + Self.refractory
        return true
    }

    /// Logistic score fitted on recorded pinches and on ordinary motion while lying down.
    private func score(_ a: Int, _ b: Int, _ gap: Double) -> Double {
        let weak = min(points[a].jolt, points[b].jolt), strong = max(points[a].jolt, points[b].jolt)
        return -1.445
            + 1.620 * log(weak)
            + 0.718 * log(strong / weak)
            - 1.602 * log(median((a - 18)..<(a - 3)) + 0.003)
            - 0.386 * log(peak((a - 25)..<(a - 3), \.jolt) + 0.01)
            + 0.647 * log(median((a + 4)..<max(a + 5, b - 3)) + 0.005)
            - 1.003 * log(peak((a - 18)..<(b + 1), \.spin) + 0.05)
            - 0.879 * abs(gap - 0.18) * 10
    }
}
