#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

var failed = false
func check(_ ok: Bool, _ name: String) { print(ok ? "ok  " : "FAIL", name); if !ok { failed = true } }

// What 0.6.2 saved has no keys for the second page and no crown speed.
var old = try JSONSerialization.jsonObject(with: Settings().data) as! [String: Any]
old["touchKeys"] = nil
old["crownStep"] = nil
old["touchLock"] = nil
old["singleStep"] = 3
old["singleKey"] = 0x20
old["edited"] = 5.5
let kept = Settings(data: try JSONSerialization.data(withJSONObject: old))
check(kept?.singleStep == 3 && kept?.singleKey == 0x20 && kept?.edited == 5.5, "settings of an older version survive")
check(kept?.touchKeys == [] && kept?.crownStep == 0 && kept?.touchLock == true, "and get the defaults for what is new")
old["later"] = "x"
check(Settings(data: try JSONSerialization.data(withJSONObject: old))?.singleStep == 3, "unknown settings are ignored")
check(Settings(data: Data("no".utf8)) == nil, "rubbish is refused")

var s = Settings()
for c in 0x41...0x48 { s[.touch(s.touchKeys.count)] = UInt16(c) }
check(s.touchKeys == [0x41, 0x42, 0x43, 0x44, 0x45, 0x46], "no more than six")
s[.touch(1)] = 0
s[.touch(0)] = 0x201
check(s.touchKeys == [0x201, 0x43, 0x44, 0x45, 0x46], "removed, moved up and changed")
check(s.usesPad, "a pad button on the second page plugs the pad in")
check(Settings(data: s.data) == s, "saved and loaded")

check((0...6).map { TouchLayout.rows($0).map(\.count) } == [[], [1], [1, 1], [1, 1, 1], [2, 2], [2, 2, 1], [2, 2, 2]], "rows")
let size = CGSize(width: 180, height: 130), all = CGRect(origin: .zero, size: size).insetBy(dx: -0.01, dy: -0.01)
for n in 1...6 {
    let f = TouchLayout.frames(n, in: size, gap: 6)
    check(f.count == n && f.allSatisfy(all.contains) && abs(f.last!.maxX - 180) < 0.01 && abs(f.last!.maxY - 130) < 0.01, "\(n) keys fill the page")
    check(!f.indices.contains { i in f.indices.contains { $0 > i && f[i].intersects(f[$0]) } }, "\(n) keys do not overlap")
}

var g = CrownGear()
check(g.turn(2, .wheel, step: 0) == 240 && g.turn(1, .reversed, step: 0) == -120, "crown as before")
check(g.turn(1, .wheel, step: -3) == 40 && g.turn(1, .wheel, step: 3) == 360, "crown slower and faster")
let volume = Crown.allCases.first { $0.code == 3 }!
check((0..<6).map { _ in g.turn(1, volume, step: -3) } == [0, 0, 120, 0, 0, 120], "volume waits for a whole notch")
check((0..<4).map { _ in g.turn(-1, volume, step: 1) } == [-120, -240, -120, -240], "and loses nothing")
exit(failed ? 1 : 0)
