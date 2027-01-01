import Foundation

// Built with swiftc together with PinchDetector.swift; no Xcode test host needed.
/// The shaking of one pinch: it swings out within a tenth of a second, not all along one line.
/// Scaled so that its strongest second difference is 1.
let shape: [SIMD3<Double>] = {
    let raw = (0..<14).map { i -> SIMD3<Double> in
        let q = Double(i), fade = exp(-q / 2.5)
        return SIMD3(fade * cos(1.8 * q), 0.6 * fade * sin(1.8 * q), 0.4 * fade * cos(2.6 * q + 1))
    }
    func at(_ i: Int) -> SIMD3<Double> { raw.indices.contains(i) ? raw[i] : SIMD3() }
    let top = (0..<16).map { i -> Double in let d = at(i) - 2 * at(i - 1) + at(i - 2); return (d * d).sum().squareRoot() }.max()!
    return raw.map { $0 / top }
}()

func count(_ step: Int = 0, _ gesture: PinchDetector.Gesture = .double, spikes: [(Double, Double)],
           spin: Double = 0.1, turn: (Double, from: Double, to: Double)? = nil, noise: Double = 0.001, seconds: Double = 4, dropFrom: Double = .infinity, only: PinchDetector.Pinch? = nil) -> Int {
    var d = PinchDetector(gesture: gesture, single: .init(step), double: .init(step))
    var hits = 0
    for i in 0..<Int(seconds * 100) {
        let t = Double(i) / 100
        if t > dropFrom, t < dropFrom + 0.1 { continue }
        var a = SIMD3(i % 2 == 0 ? noise : -noise, 0, 0), twist = 0.0
        for (at, size) in spikes {
            let since = i - Int((at * 100).rounded())
            if shape.indices.contains(since) { a += shape[since] * size; twist += abs(size) * exp(-Double(since) / 5) }
        }
        var w = spin
        if let turn, t >= turn.from, t < turn.to { w = turn.0 }
        if let found = d.add(time: t, ax: a.x, ay: a.y, az: a.z, gx: w, gy: twist, gz: 0),
           only == nil || only == found { hits += 1 }
    }
    return hits
}
var failed = false
func expect(_ got: Int, _ want: Int, _ name: String) {
    print(got == want ? "ok  " : "FAIL", name, got)
    if got != want { failed = true }
}
expect(count(spikes: []), 0, "still wrist")
expect(count(spikes: [(1, 0.3), (1.19, 0.25)]), 1, "double pinch")
expect(count(spikes: [(1, 0.3)]), 0, "single pinch")
expect(count(spikes: [(1, 0.3), (1.5, 0.3)]), 0, "too far apart")
expect(count(spikes: [(1, 0.3), (1.19, 0.05)]), 0, "second spike too weak")
expect(count(spikes: [(1, 0.3), (1.19, 0.3)], spin: 2.8), 0, "turning wrist")
expect(count(spikes: [(1, 0.3), (1.19, 0.3), (2.5, 0.3), (2.7, 0.3)]), 2, "two double pinches")
expect(count(spikes: [(1, 0.3), (1.2, 0.3), (1.4, 0.3), (1.6, 0.3)]), 1, "burst counts once")
expect(count(spikes: [(1, 0.12), (1.19, 0.09)]), 1, "light double pinch")
expect(count(spikes: [(1, 0.12), (1.19, 0.12)], noise: 0.02), 0, "restless wrist")
expect(count(spikes: [(1, 0.3), (1.19, 0.3)], dropFrom: 2), 1, "survives a sensor gap")
expect(count(0, .single, spikes: [(1, 0.3)]), 1, "single mode: one pinch")
expect(count(0, .single, spikes: [(1, 0.3), (1.19, 0.3)]), 1, "single mode: double pinch counts once")
expect(count(0, .single, spikes: [(1, 0.3), (2, 0.3)]), 2, "single mode: two pinches")
expect(count(0, .single, spikes: [(1, 0.3)], spin: 2.8), 0, "single mode: turning wrist")
// A firm pinch turns the wrist itself; a wrist that turned already is not pinching.
for (mode, name) in [(PinchDetector.Gesture.single, "single"), (.both, "both")] {
    expect(count(0, mode, spikes: [(1, 0.5)], turn: (1.6, 0.98, 1.1)), 1, "\(name) mode: a pinch that turns the wrist")
    expect(count(0, mode, spikes: [(1, 0.5)], turn: (2.8, 0.85, 0.95)), 0, "\(name) mode: turning just before")
    expect(count(0, mode, spikes: [(1, 0.5)], turn: (3.5, 0.98, 1.1)), 0, "\(name) mode: a wild turn")
}
expect(count(0, .both, spikes: [(1, 0.5), (1.19, 0.45)], turn: (1.6, 0.98, 1.3), only: .double), 1, "both mode: a double pinch that turns the wrist")
expect(count(0, .single, spikes: [(1, 0.08)]), 0, "single mode: weak bump")
expect(count(0, .both, spikes: [(1, 0.45), (1.12, 0.12)], only: .single), 1, "both mode: rebound is a single")
expect(count(0, .both, spikes: [(1, 0.3), (1.18, 0.18)], only: .double), 1, "both mode: a lighter second pinch is a double")
expect(count(0, .both, spikes: [(1, 0.3), (1.18, 0.18)], only: .single), 0, "both mode: and not a single")
expect(count(0, .single, spikes: [(1, 0.16)]), 1, "single mode: light pinch")
expect(count(0, .single, spikes: [(1, 0.16)], noise: 0.02), 0, "single mode: restless wrist")
let quick = stride(from: 1.0, to: 3.9, by: 0.32).map { ($0, 0.3) }
expect(count(0, .single, spikes: quick), quick.count, "single mode: quick pinches all count")
expect(count(0, .single, spikes: [(1, 0.5), (1.4, 0.45)], noise: 0.004), 2, "single mode: an equal pinch follows soon")
expect(count(0, .single, spikes: [(1, 0.5), (1.4, 0.08)], noise: 0.004), 1, "single mode: a weak shake after it does not count")
// A finger pressing and leaving again: the second bump points the other way.
let leaving = [(1.0, 0.4), (1.16, -0.1)], again = [(1.0, 0.4), (1.16, 0.2)]
expect(count(0, .both, spikes: leaving, only: .double), 0, "both mode: a finger leaving is not a second pinch")
expect(count(0, .both, spikes: leaving, only: .single), 1, "both mode: it leaves one single")
expect(count(0, .both, spikes: again, only: .double), 1, "both mode: a weaker second pinch is still a double")
expect(count(0, .single, spikes: [(1, 0.4), (1.4, -0.3)]), 1, "single mode: a finger leaving later does not count")
expect(count(0, .single, spikes: [(1, 0.4), (1.4, 0.3)]), 2, "single mode: another pinch does")
var own = PinchDetector(gesture: .single), heard = 0
own.ignore(from: 0.95, to: 1.05)
for i in 0..<300 {
    let bump = i == 100 || i == 200 ? 0.15 : 0
    if own.add(time: Double(i) / 100, ax: bump, ay: 0, az: 0, gx: 0.1, gy: 0, gz: 0) != nil { heard += 1 }
}
expect(heard, 1, "our own haptic is not a pinch")
for (light, heavy) in zip(-3...2, -2...3) {
    let faint = [(1.0, 0.13), (2.0, 0.17), (3.0, 0.10), (3.18, 0.07)]
    let less = count(light, .both, spikes: faint, noise: 0.004), more = count(heavy, .both, spikes: faint, noise: 0.004)
    expect(more >= less ? 1 : 0, 1, "step \(heavy) hears at least as much as \(light): \(less) to \(more)")
}
expect(count(-3, .both, spikes: [(1, 0.4), (1.18, 0.35)], only: .double), 1, "lowest step still hears a firm double")
expect(count(9, .single, spikes: [(1, 0.3)]), 1, "out of range step is clamped")
let mixed = [(1.0, 0.3), (2.0, 0.3), (2.19, 0.3), (3.2, 0.3)]
expect(count(0, .both, spikes: mixed, only: .single), 2, "both mode: singles")
expect(count(0, .both, spikes: mixed, only: .double), 1, "both mode: double")
expect(count(0, .both, spikes: [(1, 0.3), (1.19, 0.3)], only: .single), 0, "both mode: double is not split")
exit(failed ? 1 : 0)
