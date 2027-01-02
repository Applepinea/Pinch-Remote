import Foundation

/// Usage: protocol-tests docs/vectors.txt
func bytes(_ start: Int, _ count: Int) -> Data { Data((start..<start + count).map { UInt8($0) }) }
func hex(_ d: Data) -> String { d.map { String(format: "%02X", $0) }.joined() }
var failed = false
func check(_ ok: Bool, _ name: String) { print(ok ? "ok  " : "FAIL", name); if !ok { failed = true } }

let pair = Wire.pairKey(shared: bytes(1, 32), watchNonce: bytes(50, 16), pcNonce: bytes(70, 16))
let session = Wire.sessionKey(pairKey: pair, pcNonce: bytes(90, 16), watchNonce: bytes(110, 16))
let got = [
    hex(pair), hex(session),
    hex(Wire.proof(pair, "hello", bytes(90, 16), bytes(110, 16), bytes(5, 8))),
    hex(Wire.seal(session, .state, seq: 258, Wire.bytes(UInt16(0x11), 0x101)) ?? Data()),
]
let want = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8).split(separator: "\n").map(String.init)
for (i, name) in ["pair key", "session key", "proof", "sealed frame"].enumerated() {
    check(want.indices.contains(i) && got[i] == want[i], "same as the PC: \(name)")
}

var all: [UInt16] = []
for g in Keys.Group.allCases { all += Keys.common(g).map(\.code) + Keys.more(g).flatMap(\.keys).map(\.code) }
check(Set(all).count == all.count, "no key is listed twice")
check(all.allSatisfy { Keys.name($0) != "?" }, "every key has a name")
check(Keys.parts(0xB053) == [0x11, 0x10, 0x5B, 0x53] && Keys.parts(0x20) == [0x20], "a combination is its keys in order")
check(Keys.combine(0x3000, 0x11) == 0x2011 && Keys.combine(0xF000, 0x201) == 0x201 && Keys.combine(0x1000, 0x2041) == 0x1041, "combined")
check(Keys.name(0x3053) == "Ctrl+Shift+S" && Keys.group(0x1101) == .mouse && Keys.name(0) == "无", "named")
check(all.allSatisfy { Keys.held($0) == 0 } && Keys.combos.allSatisfy { !Keys.name($0.code).contains("?") }, "no key uses the top bits")
exit(failed ? 1 : 0)
