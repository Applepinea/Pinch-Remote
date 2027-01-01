import Foundation

/// Recognises single and double pinches (thumb and index finger) from 100 Hz wrist motion.
///
/// Each pinch is a short spike in the second difference of acceleration ("jolt"). Two logistic
/// models trained on recordings decide: is this spike a pinch, and is the next one a second
/// pinch or only the finger leaving. See docs/PROBE_RESULTS.md.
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

        // Scores to reach, as log odds. Singles come first: at the lowest step no recorded
        // single was taken for a double.
        fileprivate var doubleScore: Double { [1.5, 1.0, 0.5, 0.0, -0.5, -1.0, -1.5][step + 3] }
        fileprivate var singleScore: Double { [2.0, 1.7, 1.4, 1.1, 0.9, 0.7, 0.5][step + 3] }
    }

    /// What the last decision was based on, for troubleshooting.
    struct Trace {
        var jolt = 0.0
        /// The best second spike, if there was one: seconds later, strength and likeness to the first, score.
        var gap = 0.0, ratio = 0.0, likeness = 0.0, score = 0.0
    }
    private(set) var trace = Trace()

    private struct Point {
        var time = 0.0, jolt = 0.0, spin = 0.0, turn = 0.0
        var pull = SIMD3<Double>(), rotation = SIMD3<Double>()
        var push = SIMD3<Double>()          // change of acceleration since the last sample; `turn` that of rotation
    }

    private static let floor = 0.06
    private static let gap = 0.09...0.25
    private static let singleFloor = 0.10
    /// The first spike of a double must be a pinch at least this surely.
    private static let firstScore = 0.0
    /// A second spike is at least this strong, relative to the first.
    private static let echo = 0.15
    /// rad/s. Beyond this the arm is swinging, before the spike or while it lasts.
    private static let maxSpin = (before: 2.5, during: 3.0)
    private static let refractory = 0.6
    private static let loneRefractory = 0.28
    private static let singleRefractory = 0.4
    private static let history = 25         // samples needed before the first spike
    private static let lookahead = 32       // samples needed after it, at 100 Hz

    let gesture: Gesture
    let single: Sensitivity
    let double: Sensitivity
    private var points: [Point] = []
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
        var p = Point(time: time, pull: SIMD3(ax, ay, az), rotation: SIMD3(gx, gy, gz))
        p.spin = length(p.rotation)
        if let l = points.last, time - l.time < 0.04 {
            p.push = p.pull - l.pull
            p.turn = length(p.rotation - l.rotation)
            if points.count > 1, time - points[points.count - 2].time < 0.04 { p.jolt = length(p.push - l.push) }
        }
        if time >= ignored.from, time < ignored.to { p.jolt = min(p.jolt, 0.01) }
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

    private func length(_ v: SIMD3<Double>) -> Double { (v * v).sum().squareRoot() }

    private func mean(_ range: Range<Int>, _ key: KeyPath<Point, Double>) -> Double {
        points[range].reduce(0) { $0 + $1[keyPath: key] } / Double(range.count)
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
        guard spike.time >= readyAt, spike.jolt >= Self.singleFloor, isSpike(a), pinchScore(a) >= single.singleScore else { return false }
        // The finger leaving, not another pinch.
        if spike.time - lastSingle.time < 0.7, spike.jolt < lastSingle.jolt, likeness(lastSingle.wave, a) < 0.2 { return false }
        lastSingle = (spike.time, spike.jolt, wave(a))
        if gesture == .single { trace = Trace(jolt: spike.jolt) }
        readyAt = spike.time + (gesture == .both ? Self.singleRefractory : Self.loneRefractory)
        return true
    }

    /// Is the spike at `a` a pinch? Strong, on a quiet wrist, and not one clean knock in a line.
    private func pinchScore(_ a: Int) -> Double {
        let before = (a - 18)..<(a - 3), around = (a - 3)..<(a + 6)
        guard peak(before, \.spin) <= Self.maxSpin.before, peak(around, \.spin) <= Self.maxSpin.during else { return -.infinity }
        let rest = points[before].reduce(SIMD3<Double>()) { $0 + $1.pull } / 15
        let unrest = points[before].reduce(0) { $0 + length($1.pull - rest) } / 15
        let lean = points[(a - 10)..<(a - 3)].reduce(SIMD3<Double>()) { $0 + $1.pull } / 7
        var s = -2.0418
        s += 3.8634 * log(points[a].jolt)
        s -= 2.5062 * log(median(before) + 0.003)
        s += 0.22396 * log(peak((a - 25)..<(a - 3), \.jolt) + 0.01)
        s -= 0.48175 * log(peak(before, \.spin) + 0.05)
        s -= 1.1431 * log(peak(around, \.turn) + 0.02)
        s += 0.92698 * log(mean((a + 3)..<(a + 7), \.jolt) + 0.01)
        s -= 0.64452 * log(unrest + 0.003)
        s -= 1.3621 * log((points[around].map { length($0.pull) }.max() ?? 0) + 0.01)
        s += 0.24389 * log(length(lean) + 0.005)
        s -= 4.593 * straightness(around)
        s += 0.47336 * log(length(points[a + 5].rotation - points[a - 5].rotation) + 0.02)
        return s
    }

    /// How much of the shaking is along one line: 1 all of it, 1/3 none in particular.
    private func straightness(_ range: Range<Int>) -> Double {
        var x = SIMD3<Double>(), y = x, z = x
        for p in points[range].map(\.push) { x += p * p.x; y += p * p.y; z += p * p.z }
        let total = x.x + y.y + z.z
        guard total > 1e-12 else { return 1 }
        // The largest eigenvalue, by repeated multiplication from the largest row.
        var v = [x, y, z].max { length($0) < length($1) } ?? x
        for _ in 0..<40 {
            v /= length(v)
            v = SIMD3((x * v).sum(), (y * v).sum(), (z * v).sum())
        }
        return length(v) / total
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

    private mutating func checkDouble(_ a: Int) -> Bool {
        let first = points[a]
        guard first.time >= readyAt, isSpike(a) else { return false }
        trace = Trace(jolt: first.jolt)
        guard pinchScore(a) >= Self.firstScore else { return false }
        var best: (score: Double, time: Double)?
        for b in (a + 8)..<(points.count - 6) {
            let gap = points[b].time - first.time
            guard Self.gap.contains(gap), isSpike(b), points[b].jolt >= Self.echo * first.jolt else { continue }
            let like = likeness(wave(a), b), s = secondScore(a, b, gap, like)
            if best == nil || s > best!.score {
                best = (s, points[b].time)
                trace = Trace(jolt: first.jolt, gap: gap, ratio: points[b].jolt / first.jolt, likeness: like, score: s)
            }
        }
        guard let best, best.score >= self.double.doubleScore else { return false }
        readyAt = best.time + Self.refractory
        lastSingle.time = -.infinity
        return true
    }

    /// Is the spike at `b` a second pinch, and not the finger leaving after the one at `a`?
    private func secondScore(_ a: Int, _ b: Int, _ gap: Double, _ like: Double) -> Double {
        let ratio = points[b].jolt / points[a].jolt
        let between = a + 6 < b - 3 ? peak((a + 6)..<(b - 3), \.jolt) : 0
        // In parts, or the compiler gives up.
        var s = 7.5207
        s += 0.50841 * log(min(points[a].jolt, points[b].jolt))
        s -= 0.97964 * abs(log(ratio))
        s += 1.0421 * min(0, log(ratio))
        s += 0.16747 * log(median((a - 18)..<(a - 3)) + 0.003)
        s -= 0.24883 * log(peak((a - 25)..<(a - 3), \.jolt) + 0.01)
        s += 0.3578 * log(median((a + 4)..<max(a + 5, b - 3)) + 0.005)
        s -= 0.18456 * log(peak((a - 18)..<(a - 3), \.spin) + 0.05)
        s -= 1.2478 * log(peak((a - 3)..<(b + 1), \.spin) + 0.05)
        s -= 1.8122 * abs(gap - 0.19) * 10
        s -= 4.6314 * max(0, 0.155 - gap) * 10
        s += 0.29544 * like
        s -= 0.69573 * max(0, -like)
        s -= 0.34343 * log(between / points[b].jolt + 0.05)
        s += 0.88129 * log(peak((b - 3)..<(b + 6), \.turn) + 0.02)
        s += 0.94469 * log(mean((b + 3)..<(b + 7), \.jolt) + 0.01)
        return s
    }
}
