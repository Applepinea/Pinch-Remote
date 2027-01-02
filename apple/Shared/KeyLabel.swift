import SwiftUI

extension Keys {
    /// A, B, X, Y and the arrows are on the gamepad as well as on the keyboard. There they look
    /// like the real buttons.
    static func label(_ code: UInt16) -> Text {
        let symbol: String? = switch code {
        case 0x201: "a.circle"
        case 0x202: "b.circle"
        case 0x203: "x.circle"
        case 0x204: "y.circle"
        case 0x20D: "dpad.up.filled"
        case 0x20E: "dpad.down.filled"
        case 0x20F: "dpad.left.filled"
        case 0x210: "dpad.right.filled"
        default: nil
        }
        return symbol.map { Text(Image(systemName: $0)) } ?? Text(name(code))
    }

    static func spoken(_ code: UInt16) -> String { group(code) == .gamepad ? L("手柄 %@", name(code)) : name(code) }
}
