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
    hex(Wire.commitment(pcKey: bytes(0, 64), watchKey: bytes(64, 64), pcNonce: bytes(70, 16))),
    Wire.code(watchKey: bytes(64, 64), pcKey: bytes(0, 64), watchNonce: bytes(50, 16), pcNonce: bytes(70, 16)),
    hex(Wire.proof(pair, "hello", bytes(90, 16), bytes(110, 16), bytes(5, 8))),
    hex(Wire.seal(session, .state, seq: 258, keys: [0x11, 0x101]) ?? Data()),
]
let want = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8).split(separator: "\n").map(String.init)
for (i, name) in ["pair key", "session key", "commitment", "code", "proof", "sealed frame"].enumerated() {
    check(want.indices.contains(i) && got[i] == want[i], "same as the PC: \(name)")
}

var all: [UInt16] = []
for g in Keys.Group.allCases { all += Keys.common(g).map(\.code) + Keys.more(g).flatMap(\.keys).map(\.code) }
check(Set(all).count == all.count, "no key is listed twice")
check(all.allSatisfy { Keys.name($0) != "?" }, "every key has a name")
check(KeyAction(rawValue: "17h") == KeyAction(0x11, toggle: true), "stored mapping reads back")
check(KeyAction(rawValue: KeyAction(0x0D).rawValue) == KeyAction(0x0D), "stored tap reads back")
check(KeyAction(0x106, toggle: true).toggle == false, "the wheel cannot be held")
exit(failed ? 1 : 0)
