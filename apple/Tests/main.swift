import Foundation

// Built with swiftc together with PinchDetector.swift; no Xcode test host needed.
func count(_ level: PinchDetector.Sensitivity = .medium, _ gesture: PinchDetector.Gesture = .double, spikes: [(Double, Double)],
           spin: Double = 0.1, noise: Double = 0.001, seconds: Double = 4, dropFrom: Double = .infinity, only: PinchDetector.Pinch? = nil) -> Int {
    var d = PinchDetector(gesture: gesture, single: level, double: level)
    var hits = 0
    for i in 0..<Int(seconds * 100) {
        let t = Double(i) / 100
        if t > dropFrom, t < dropFrom + 0.1 { continue }
        var a = i % 2 == 0 ? noise : -noise
        // A single-sample bump of h gives a second difference of 2h at its centre.
        for (at, size) in spikes where Int((at * 100).rounded()) == i { a += size / 2 }
        if let found = d.add(time: t, ax: a, ay: 0, az: 0, gx: spin, gy: 0, gz: 0),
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
expect(count(spikes: [(1, 0.3), (1.19, 0.3)], spin: 1.5), 0, "turning wrist")
expect(count(spikes: [(1, 0.3), (1.19, 0.3), (2.5, 0.3), (2.7, 0.3)]), 2, "two double pinches")
expect(count(spikes: [(1, 0.3), (1.2, 0.3), (1.4, 0.3), (1.6, 0.3)]), 1, "burst counts once")
expect(count(spikes: [(1, 0.12), (1.19, 0.09)]), 1, "light double pinch")
expect(count(spikes: [(1, 0.12), (1.19, 0.12)], noise: 0.02), 0, "restless wrist")
expect(count(spikes: [(1, 0.3), (1.19, 0.3)], dropFrom: 2), 1, "survives a sensor gap")
expect(count(.medium, .single, spikes: [(1, 0.3)]), 1, "single mode: one pinch")
expect(count(.medium, .single, spikes: [(1, 0.3), (1.19, 0.3)]), 1, "single mode: double pinch counts once")
expect(count(.medium, .single, spikes: [(1, 0.3), (2, 0.3)]), 2, "single mode: two pinches")
expect(count(.medium, .single, spikes: [(1, 0.3)], spin: 1.5), 0, "single mode: turning wrist")
expect(count(.medium, .single, spikes: [(1, 0.08)]), 0, "single mode: weak bump")
expect(count(.medium, .both, spikes: [(1, 0.45), (1.12, 0.12)], only: .single), 1, "both mode: rebound is a single")
expect(count(.medium, .both, spikes: [(1, 0.3), (1.18, 0.08)], only: .double), 1, "both mode: light second pinch is a double")
expect(count(.medium, .both, spikes: [(1, 0.3), (1.18, 0.08)], only: .single), 0, "both mode: and not a single")
expect(count(.medium, .single, spikes: [(1, 0.16)]), 1, "single mode: light pinch")
expect(count(.medium, .single, spikes: [(1, 0.16)], noise: 0.02), 0, "single mode: restless wrist")
let mixed = [(1.0, 0.3), (2.0, 0.3), (2.19, 0.3), (3.2, 0.3)]
expect(count(.medium, .both, spikes: mixed, only: .single), 2, "both mode: singles")
expect(count(.medium, .both, spikes: mixed, only: .double), 1, "both mode: double")
expect(count(.medium, .both, spikes: [(1, 0.3), (1.19, 0.3)], only: .single), 0, "both mode: double is not split")
exit(failed ? 1 : 0)
