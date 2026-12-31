import CoreBluetooth
import Foundation

/// Probe wire format, little endian. Mirrored by windows/PinchProbe/Wire.cs.
/// Header: type u8, seq u16, time u32 (ms of system uptime).
enum Wire {
    static let service = CBUUID(string: "7A1E0001-5B1C-4E0B-9C43-2D7E5A90C1F0")
    static let data = CBUUID(string: "7A1E0002-5B1C-4E0B-9C43-2D7E5A90C1F0")
    static let ping = CBUUID(string: "7A1E0003-5B1C-4E0B-9C43-2D7E5A90C1F0")

    enum Kind: UInt8 { case event = 1, heartbeat = 2, motion = 3, ping = 4 }

    static let headerSize = 7
    static let sampleSize = 14
    static let accelScale = 4096.0  // counts per g
    static let gyroScale = 900.0    // counts per rad/s

    static func nowMs() -> UInt32 { ms(ProcessInfo.processInfo.systemUptime) }
    static func ms(_ seconds: TimeInterval) -> UInt32 {
        UInt32(truncatingIfNeeded: Int64(seconds * 1000))
    }

    static func packet(_ kind: Kind, seq: UInt16, time: UInt32, body: Data) -> Data {
        var d = Data([kind.rawValue])
        d.append(le: seq)
        d.append(le: time)
        d.append(body)
        return d
    }

    static func fixed(_ value: Double, _ scale: Double) -> Int16 {
        Int16(max(-32767, min(32767, (value * scale).rounded())))
    }
}

extension Data {
    mutating func append<T: FixedWidthInteger>(le value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
