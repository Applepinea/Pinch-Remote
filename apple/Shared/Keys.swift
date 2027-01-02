import Foundation

/// The keys a gesture can be mapped to. Codes mirror KeyCodes in windows/PinchRemote.Core/Protocol.cs.
enum Keys {
    /// Shown through `L`, as is the title of a section.
    enum Group: String, CaseIterable, Hashable {
        case keyboard = "键盘", mouse = "鼠标", gamepad = "手柄"
    }

    struct Section { let title: String; let keys: [(code: UInt16, name: String)] }

    /// Held down together with a key. They sit in the top four bits, which no key code uses.
    static let modifiers: [(bit: UInt16, code: UInt16, name: String)] =
        [(0x1000, 0x11, "Ctrl"), (0x2000, 0x10, "Shift"), (0x4000, 0x12, "Alt"), (0x8000, 0x5B, "Win")]
    static func base(_ code: UInt16) -> UInt16 { code & 0x0FFF }
    static func held(_ code: UInt16) -> UInt16 { code & 0xF000 }

    /// The gamepad has no modifiers, and no key is held down with itself.
    static func combine(_ held: UInt16, _ key: UInt16) -> UInt16 {
        let key = base(key)
        guard key != 0, group(key) != .gamepad else { return key }
        var held = held & 0xF000
        for m in modifiers where m.code == key { held &= ~m.bit }
        return held | key
    }

    /// What the PC presses, in this order.
    static func parts(_ code: UInt16) -> [UInt16] {
        modifiers.filter { code & $0.bit != 0 }.map(\.code) + [base(code)]
    }

    /// Ready to pick, so that they need not be put together on the watch. The names are shown through `L`.
    static let combos: [(code: UInt16, name: String)] = [
        (0x1043, "复制"), (0x1056, "粘贴"), (0x105A, "撤销"), (0x1053, "保存"), (0x4009, "切换窗口"),
        (0x8044, "显示桌面"), (0xA053, "截图"), (0x4073, "关闭窗口"),
    ]

    /// Shown as soon as the group is opened.
    static func common(_ group: Group) -> [(code: UInt16, name: String)] {
        switch group {
        case .keyboard:
            [(0x20, "Space"), (0x0D, "Enter"), (0x11, "Ctrl"), (0x10, "Shift"), (0x1B, "Esc"),
             (0x25, "←"), (0x27, "→"), (0x26, "↑"), (0x28, "↓")]
        case .mouse:
            [(0x101, L("左键")), (0x102, L("右键")), (0x103, L("中键")), (0x104, L("侧键 1")), (0x105, L("侧键 2")),
             (0x106, L("滚轮上")), (0x107, L("滚轮下"))]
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
             Section(title: "其他", keys: [(0x09, "Tab"), (0x12, "Alt"), (0x5B, "Win"), (0x08, L("退格")), (0x2E, "Del"),
                                         (0x21, "PgUp"), (0x22, "PgDn"), (0x24, "Home"), (0x23, "End"), (0x2D, "Ins")]),
             Section(title: "媒体", keys: [(0xB3, L("播放")), (0xB1, L("上一曲")), (0xB0, L("下一曲")),
                                         (0xAE, L("音量−")), (0xAF, L("音量+")), (0xAD, L("静音"))])]
        case .mouse:
            []
        case .gamepad:
            [Section(title: "肩键", keys: [(0x205, "LB"), (0x206, "RB"), (0x207, "LT"), (0x208, "RT")]),
             Section(title: "十字键", keys: [(0x20F, "←"), (0x210, "→"), (0x20D, "↑"), (0x20E, "↓")]),
             Section(title: "其他", keys: [(0x209, "Back"), (0x20A, "Start"), (0x20B, "LS"), (0x20C, "RS")])]
        }
    }

    static func group(_ code: UInt16) -> Group? {
        switch base(code) {
        case 0: nil
        case 0x201...: .gamepad
        case 0x101...: .mouse
        default: .keyboard
        }
    }

    /// "Ctrl+Shift+"
    static func prefix(_ code: UInt16) -> String {
        modifiers.filter { code & $0.bit != 0 }.map { $0.name + "+" }.joined()
    }

    static func name(_ code: UInt16) -> String {
        guard let group = group(code) else { return L("无") }
        let key = (common(group) + more(group).flatMap(\.keys)).first { $0.code == base(code) }?.name ?? "?"
        return prefix(code) + key
    }
}
