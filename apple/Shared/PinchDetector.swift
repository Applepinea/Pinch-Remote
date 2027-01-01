import Foundation

/// Recognises single and double pinches (thumb and index finger) from 100 Hz wrist motion.
///
/// Each pinch is a short spike in the second difference of acceleration. A double pinch is
/// two spikes 90-250 ms apart, scored by how much they stand out from a steady wrist.
/// A single pinch is one spike after a steady wrist, scored the same way.
/// The finger leaving makes a spike too. It pushes the wrist another way than the pinch did,
/// so its waveform is not alike.
/// No Apple-only frameworks, so it can be tested on its own.
struct PinchDetector {
    enum Pinch: String { case single, double }

    /// Which pinches to listen for. With `both`, a single is reported only after the time
    /// for a second pinch has passed, about 0.3 s, so that a double is never split.
    enum Gesture: String, CaseIterable, Codable { case double, single, both }

    /// Seven steps, -3 (fewest accidental triggers) to 3 (lightest pinches).
    struct Sensitivity: Equatable {
        static let range = -3...3
        let step: Int

        init(_ step: Int = 0) {
            self.step = min(Self.range.upperBound, max(Self.range.lowerBound, step))
        }

        // Scores a pinch must reach. Chosen from recordings; see docs/PROBE_RESULTS.md.
        fileprivate var doubleScore: Double { [2.6, 2.45, 2.3, 2.1, 1.7, 1.25, 0.9][step + 3] }
        fileprivate var singleScore: Double { [2.0, 1.75, 1.5, 1.25, 1.0, 0.75, 0.5][step + 3] }
    }

    /// What the last decision was based on, for troubleshooting.
    struct Trace {
        var jolt = 0.0
        /// The best second spike, if there was one: seconds later, strength and likeness to the first, score.
        var gap = 0.0, ratio = 0.0, likeness = 0.0, score = 0.0
    }
    private(set) var trace = Trace()

    private struct Point {
        var time = 0.0, jolt = 0.0, spin = 0.0
        var push = SIMD3<Double>()          // change of acceleration since the last sample
    }

    private static let floor = 0.06
    private static let gap = 0.09...0.25
    private static let singleFloor = 0.10
    /// rad/s. A wrist that turns before the spike is not pinching, but a firm pinch turns it too.
    private static let maxSpin = (before: 1.1, during: 2.0)
    /// A second spike weaker than `weak` times the first must look at least this much like it.
    private static let alike = (weak: 0.7, least: 0.4)
    private static let refractory = 0.6
    private static let loneRefractory = 0.28
    private static let singleRefractory = 0.4
    private static let history = 25         // samples needed before the first spike
    private static let lookahead = 32       // samples needed after it, at 100 Hz

    let gesture: Gesture
    let single: Sensitivity
    let double: Sensitivity
    private var points: [Point] = []
    private var last: [(time: Double, x: Double, y: Double, z: Double)] = []
    private var readyAt = -Double.infinity
    private var ignored = (from: 0.0, to: 0.0)
    private var lastSingle = (time: -Double.infinity, jolt: 0.0, wave: [SIMD3<Double>]())

    init(gesture: Gesture = .both, single: Sensitivity = Sensitivity(), double: Sensitivity = Sensitivity()) {
        self.gesture = gesture
        self.single = single
        self.double = double
    }

    /// Our own haptic shakes the watch during this time.
    mutating func ignore(from: Double, to: Double) { ignored = (from, to) }

    /// Feed one sample: time in seconds, user acceleration in g, rotation rate in rad/s.
    /// Returns the pinch that has just been recognised, if any.
    mutating func add(time: Double, ax: Double, ay: Double, az: Double,
                      gx: Double, gy: Double, gz: Double) -> Pinch? {
        var p = Point(time: time, jolt: 0, spin: (gx * gx + gy * gy + gz * gz).squareRoot())
        if let l = last.last, time - l.time < 0.04 { p.push = SIMD3(ax - l.x, ay - l.y, az - l.z) }
        if last.count == 2, time - last[0].time < 0.04 {
            let x = ax - 2 * last[1].x + last[0].x
            let y = ay - 2 * last[1].y + last[0].y
            let z = az - 2 * last[1].z + last[0].z
            p.jolt = (x * x + y * y + z * z).squareRoot()
        }
        if time >= ignored.from, time < ignored.to { p.jolt = min(p.jolt, 0.01) }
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
            // A stronger spike right behind this one is the real pinch; let it decide.
            return !strongerFollows(Self.history) && checkSingle(Self.history) ? .single : nil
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

    private func steady(_ a: Int) -> Bool { peak((a - 18)..<(a - 3), \.spin) <= Self.maxSpin.before }

    private mutating func checkSingle(_ a: Int) -> Bool {
        let spike = points[a]
        guard spike.time >= readyAt, spike.jolt >= Self.singleFloor, isSpike(a) else { return false }
        let spin = peak((a - 18)..<(a + 6), \.spin)
        let score = -2.325
            + 2.200 * log(spike.jolt)
            - 1.327 * log(median((a - 18)..<(a - 3)) + 0.003)
            - 0.262 * log(peak((a - 25)..<(a - 3), \.jolt) + 0.01)
            - 0.756 * log(min(spin, Self.maxSpin.before) + 0.05)
        guard steady(a) && spin <= Self.maxSpin.during && score >= single.singleScore || follows(a) else { return false }
        // The finger leaving, not another pinch.
        if spike.time - lastSingle.time < 0.7, spike.jolt < lastSingle.jolt, likeness(lastSingle.wave, a) < 0.2 { return false }
        lastSingle = (spike.time, spike.jolt, wave(a))
        if gesture == .single { trace = Trace(jolt: spike.jolt) }
        readyAt = spike.time + (gesture == .both ? Self.singleRefractory : Self.loneRefractory)
        return true
    }

    /// Right after a pinch the wrist has not settled, so the next one cannot stand out from a
    /// steady wrist. It counts if it is about as strong as the one before.
    private func follows(_ a: Int) -> Bool {
        gesture == .single && points[a].time - lastSingle.time < 0.8
            && points[a].jolt >= max(0.15, 0.6 * lastSingle.jolt)
            && peak((a - 6)..<(a + 6), \.spin) <= 1.5
    }

    private func wave(_ i: Int) -> [SIMD3<Double>] { points[(i - 3)...(i + 4)].map(\.push) }

    /// How alike the movement around spike `b` is to an earlier one: 1 the same, -1 the opposite.
    private func likeness(_ first: [SIMD3<Double>], _ b: Int) -> Double {
        func dot(_ u: [SIMD3<Double>], _ v: [SIMD3<Double>]) -> Double { zip(u, v).reduce(0) { $0 + ($1.0 * $1.1).sum() } }
        return (-2...2).map { shift in
            let second = wave(b + shift)
            return dot(first, second) / (dot(first, first) * dot(second, second) + 1e-12).squareRoot()
        }.max { abs($0) < abs($1) } ?? 0
    }

    private func strongerFollows(_ a: Int) -> Bool {
        ((a + 1)..<(points.count - 5)).contains {
            points[$0].time - points[a].time <= 0.27 && points[$0].jolt > points[a].jolt && isSpike($0)
        }
    }

    /// Smallest second spike, relative to the first. Soon after a hard pinch a weak spike is
    /// the hand settling; later on it is a light second pinch.
    private func rebound(_ gap: Double) -> Double { gap >= 0.155 ? 0.22 : 0.36 }

    private mutating func checkDouble(_ a: Int) -> Bool {
        let first = points[a]
        guard first.time >= readyAt, isSpike(a) else { return false }
        trace = Trace(jolt: first.jolt)
        guard steady(a) else { return false }
        var best: (score: Double, time: Double)?
        for b in (a + 8)..<(points.count - 6) {
            let gap = points[b].time - first.time
            guard Self.gap.contains(gap), isSpike(b),
                  points[b].jolt >= rebound(gap) * first.jolt,
                  peak((a - 18)..<(b + 1), \.spin) <= Self.maxSpin.during else { continue }
            // A weaker spike that does not look like the first is the finger leaving.
            let s = score(a, b, gap), ratio = points[b].jolt / first.jolt, like = likeness(wave(a), b)
            if trace.gap == 0 || s > trace.score { trace = Trace(jolt: first.jolt, gap: gap, ratio: ratio, likeness: like, score: s) }
            if ratio < Self.alike.weak, like < Self.alike.least { continue }
            if best == nil || s > best!.score { best = (s, points[b].time) }
        }
        guard let best, best.score >= self.double.doubleScore else { return false }
        readyAt = best.time + Self.refractory
        lastSingle.time = -.infinity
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
            - 1.003 * log(min(peak((a - 18)..<(b + 1), \.spin), Self.maxSpin.before) + 0.05)
            - 0.879 * abs(gap - 0.18) * 10
    }
}
