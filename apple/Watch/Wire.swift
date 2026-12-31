import CryptoKit
import Foundation

/// Wire format and cryptography, mirrored by windows/PinchRemote.Core/Protocol.cs. Both sides
/// are tested against docs/vectors.txt. Foundation and CryptoKit only.
enum Wire {
    static let service = "7A1E1001-5B1C-4E0B-9C43-2D7E5A90C1F0"
    static let link = "7A1E1002-5B1C-4E0B-9C43-2D7E5A90C1F0"
    static let pair = "7A1E1003-5B1C-4E0B-9C43-2D7E5A90C1F0"
    static let command = "7A1E1004-5B1C-4E0B-9C43-2D7E5A90C1F0"

    static let nonceSize = 16, publicKeySize = 64

    enum Frame: UInt8 { case state = 1, tap = 2, pad = 3 }
    enum LinkState: UInt8 { case noSession = 0, ready = 1, paused = 2 }

    static func random(_ count: Int) -> Data {
        var g = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: 0...255, using: &g) })
    }

    private static func derive(_ secret: Data, salt: Data, info: String) -> Data {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), salt: salt,
                               info: Data(info.utf8), outputByteCount: 32).withUnsafeBytes { Data($0) }
    }

    static func pairKey(shared: Data, watchNonce: Data, pcNonce: Data) -> Data {
        derive(shared, salt: watchNonce + pcNonce, info: "pinch-remote pair v1")
    }

    static func sessionKey(pairKey: Data, pcNonce: Data, watchNonce: Data) -> Data {
        derive(pairKey, salt: pcNonce + watchNonce, info: "pinch-remote session v1")
    }

    static func commitment(pcKey: Data, watchKey: Data, pcNonce: Data) -> Data {
        Data(SHA256.hash(data: pcKey + watchKey + pcNonce))
    }

    static func code(watchKey: Data, pcKey: Data, watchNonce: Data, pcNonce: Data) -> String {
        let h = SHA256.hash(data: Data("code".utf8) + watchKey + pcKey + watchNonce + pcNonce)
        let n = h.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) } % 1_000_000
        return String(format: "%06u", n)
    }

    static func proof(_ key: Data, _ role: String, _ parts: Data...) -> Data {
        let message = parts.reduce(Data(role.utf8), +)
        return Data(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: key))).prefix(16)
    }

    static func seal(_ key: Data, _ frame: Frame, seq: UInt32, keys: [UInt16]) -> Data? {
        let counter = withUnsafeBytes(of: seq.littleEndian) { Data($0) }
        let header = Data([frame.rawValue]) + counter
        let payload = keys.reduce(into: Data()) { d, k in d.append(UInt8(k & 0xFF)); d.append(UInt8(k >> 8)) }
        guard let nonce = try? AES.GCM.Nonce(data: Data(count: 8) + counter),
              let box = try? AES.GCM.seal(payload, using: SymmetricKey(data: key), nonce: nonce, authenticating: header)
        else { return nil }
        return header + box.ciphertext + box.tag
    }
}
