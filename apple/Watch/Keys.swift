import Foundation

/// The keys a gesture can be mapped to. Codes mirror KeyCodes in windows/PinchRemote.Core/Protocol.cs.
enum Keys {
    enum Group: String, CaseIterable, Hashable {
        case keyboard = "键盘", mouse = "鼠标", gamepad = "手柄"
    }

    struct Section { let title: String; let keys: [(code: UInt16, name: String)] }

    /// Shown as soon as the group is opened.
    static func common(_ group: Group) -> [(code: UInt16, name: String)] {
        switch group {
        case .keyboard:
            [(0x20, "Space"), (0x0D, "Enter"), (0x11, "Ctrl"), (0x10, "Shift"), (0x1B, "Esc"),
             (0x25, "←"), (0x27, "→"), (0x26, "↑"), (0x28, "↓")]
        case .mouse:
            [(0x101, "左键"), (0x102, "右键"), (0x103, "中键"), (0x104, "侧键 1"), (0x105, "侧键 2"),
             (0x106, "滚轮上"), (0x107, "滚轮下")]
        case .gamepad:
            [(0x201, "A"), (0x202, "B"), (0x203, "X"), (0x204, "Y")]
        }
    }

    /// Shown after "expand".
    static func more(_ group: Group) -> [Section] {
        switch group {
        case .keyboard:
            [Section(title: "字母", keys: (0x41...0x5A).map { ($0, String(UnicodeScalar(UInt8($0)))) }),
             Section(title: "数字", keys: (0x30...0x39).map { ($0, String(UnicodeScalar(UInt8($0)))) }),
             Section(title: "F 键", keys: (0x70...0x7B).map { ($0, "F\($0 - 0x6F)") }),
             Section(title: "其他", keys: [(0x09, "Tab"), (0x12, "Alt"), (0x08, "Back"), (0x2E, "Del"),
                                         (0x21, "PgUp"), (0x22, "PgDn"), (0x24, "Home"), (0x23, "End"), (0x2D, "Ins")]),
             Section(title: "媒体", keys: [(0xB3, "播放"), (0xB1, "上一曲"), (0xB0, "下一曲"),
                                         (0xAE, "音量−"), (0xAF, "音量+"), (0xAD, "静音")])]
        case .mouse:
            []
        case .gamepad:
            [Section(title: "肩键", keys: [(0x205, "LB"), (0x206, "RB"), (0x207, "LT"), (0x208, "RT")]),
             Section(title: "十字键", keys: [(0x20F, "←"), (0x210, "→"), (0x20D, "↑"), (0x20E, "↓")]),
             Section(title: "其他", keys: [(0x209, "Back"), (0x20A, "Start"), (0x20B, "LS"), (0x20C, "RS")])]
        }
    }

    static func group(_ code: UInt16) -> Group? {
        switch code {
        case 0: nil
        case 0x201...: .gamepad
        case 0x101...: .mouse
        default: .keyboard
        }
    }

    static func name(_ code: UInt16) -> String {
        guard let group = group(code) else { return "无" }
        return (common(group) + more(group).flatMap(\.keys)).first { $0.code == code }?.name ?? "?"
    }

    /// A wheel notch has no "held" state.
    static func canHold(_ code: UInt16) -> Bool { code != 0 && code != 0x106 && code != 0x107 }
}

/// What one gesture does. Stored as "<code>" or "<code>h".
struct KeyAction: RawRepresentable, Equatable {
    var code: UInt16
    /// Trigger once to hold the key down, again to let go.
    var toggle: Bool

    init(_ code: UInt16, toggle: Bool = false) {
        self.code = code
        self.toggle = toggle && Keys.canHold(code)
    }

    init?(rawValue: String) {
        guard let code = UInt16(rawValue.filter(\.isNumber)) else { return nil }
        self.init(code, toggle: rawValue.hasSuffix("h"))
    }

    var rawValue: String { "\(code)\(toggle ? "h" : "")" }
}
