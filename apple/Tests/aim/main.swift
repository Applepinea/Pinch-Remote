import Foundation

var failed = false
func check(_ ok: Bool, _ name: String, _ detail: Any) { print(ok ? "ok  " : "FAIL", name, detail); if !ok { failed = true } }

/// One second at 100 Hz of turning at a steady rate.
func run(_ w: Aim.Vector, gravity: Aim.Vector, hand: Double = 1, speed: Int = 0, seconds: Double = 1, shake: Bool = false) -> (x: Int, y: Int, stick: (x: Int16, y: Int16)) {
    var aim = Aim()
    aim.towardHand = hand
    aim.speed = speed
    var x = 0, y = 0
    for i in 0..<Int(seconds * 100) {
        aim.add(time: Double(i) / 100, rotation: w, gravity: gravity, acceleration: Aim.Vector(x: shake && i % 5 == 0 ? 0.3 : 0))
        if let m = aim.takeMove() { x += Int(m.dx); y += Int(m.dy) }
    }
    return (x, y, aim.stick)
}
typealias V = Aim.Vector
let flat = V(z: -1)             // face up, forearm level
let onEdge = V(y: -1)           // 12 o'clock up, forearm level

var r = run(V(z: -0.5), gravity: flat)
check(r.x > 200 && r.y == 0, "face up: hand to the right moves right", r)
r = run(V(z: 0.5), gravity: flat)
check(r.x < -200 && r.y == 0, "face up: hand to the left moves left", r)
r = run(V(y: -0.5), gravity: flat)
check(r.y < -200 && r.x == 0, "face up: hand lifted moves up", r)
r = run(V(y: -0.5), gravity: onEdge)
check(r.x > 200 && r.y == 0, "on edge: hand to the right moves right", r)
r = run(V(z: 0.5), gravity: onEdge)
check(r.y < -200 && r.x == 0, "on edge: hand lifted moves up", r)
r = run(V(y: 0.5), gravity: flat, hand: -1)
check(r.y < -200, "crown towards the elbow: hand lifted moves up", r)
r = run(V(x: 2), gravity: flat)
check(r.x == 0 && r.y == 0, "rolling the forearm moves nothing", r)
r = run(V(x: 0.01, y: 0.02, z: -0.02), gravity: flat, seconds: 10)
check(r.x == 0 && r.y == 0 && r.stick == (0, 0), "a resting wrist does not drift", r)
check(run(V(z: -0.5), gravity: flat, speed: 2).x > run(V(z: -0.5), gravity: flat).x, "faster setting is faster", "")
r = run(V(z: -0.5), gravity: flat, shake: true)
check(r.x < 40, "pinching holds the pointer", r)
r = run(V(z: -0.6), gravity: flat, seconds: 3)
check(r.stick.x == 32767 && r.stick.y == 0, "stick reaches its end", r)
/// A turn at 0.5 rad/s for a second with vibration from 0.30 to `end`; pixels moved after 0.25 s.
func buzzed(until end: Double, sure: Double, latest: Double) -> (during: Int, after: Int) {
    var aim = Aim(), during = 0, after = 0
    for i in 0..<100 {
        let t = Double(i) / 100, on = t >= 0.30 && t < end
        if i == 25 { aim.expectShake(from: 0.28, sure: sure, latest: latest) }
        aim.add(time: t, rotation: V(z: -0.5 + (on ? (i % 2 == 0 ? 0.3 : -0.3) : 0)), gravity: flat, acceleration: V())
        if let m = aim.takeMove(), t >= 0.28 { if t < end { during += Int(m.dx) } else { after += Int(m.dx) } }
    }
    return (during, after)
}
let click = buzzed(until: 0.35, sure: 0.38, latest: 0.38)
check(click.during == 0 && click.after > 200, "a click does not move the pointer, and then it goes on", click)
let long = buzzed(until: 0.6, sure: 0.45, latest: 0.85)
check(long.during == 0 && long.after > 120, "a long haptic is waited out", long)
let endless = buzzed(until: 1, sure: 0.45, latest: 0.5)
check(endless.during > 0, "but not for ever", endless)

var aim = Aim()
for i in 0..<300 { aim.add(time: Double(i) / 100, rotation: V(z: i < 200 ? -1 : 1), gravity: flat, acceleration: V()) }
check(aim.stick.x < 0, "stick comes back at once after turning too far", aim.stick)
aim.recenter()
check(aim.stick == (0, 0), "recentre", aim.stick)
exit(failed ? 1 : 0)
