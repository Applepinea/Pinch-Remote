#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// The Chinese raw values are what is stored and sent between the watch and the iPhone, so they must
// never change. They are shown through `L`.

enum Slot: String, CaseIterable, Hashable { case single = "捏一下", double = "捏两下" }

/// What a key belongs to: a pinch, or a place on the second page, where it is only touched.
enum Target: Hashable { case pinch(Slot), touch(Int) }

/// What a sent key feels like. Which one is crisp depends on the wrist, so it can be tried.
enum Haptic: String, CaseIterable, Codable { case crisp = "清脆", strong = "有力", double = "双响", off = "关" }

/// What turning the wrist does.
enum Gyro: String, CaseIterable, Codable { case off = "关", mouse = "鼠标", left = "左摇杆", right = "右摇杆" }

/// What turning the crown does.
enum Crown: String, CaseIterable, Codable {
    case wheel = "滚轮", reversed = "反向滚轮", sideways = "左右滚动", zoom = "缩放", volume = "音量"
    case upDown = "上下键", leftRight = "左右键", tabs = "切换标签页", off = "关"

    /// How the PC knows it.
    var code: UInt8 {
        switch self {
        case .wheel, .reversed, .off: 0
        case .sideways: 1
        case .zoom: 2
        case .volume: 3
        case .upDown: 4
        case .leftRight: 5
        case .tabs: 6
        }
    }
}

/// Everything that can be configured. Edited on the watch or the iPhone; the newer one wins.
struct Settings: Codable, Equatable {
    /// Key codes; 0 is none.
    var doubleKey: UInt16 = 0
    var singleKey: UInt16 = 0x101
    /// The second page, in order.
    var touchKeys: [UInt16] = []
    static let maxTouchKeys = 6
    var haptic = Haptic.crisp
    var gesture = PinchDetector.Gesture.both
    /// Chosen by use: letting go of a quick pinch looks much like a light second one, so doubles
    /// have to be firm, while singles may be light.
    var singleStep = 1
    var doubleStep = -3
    /// Use the watchOS double tap while the screen is lit. It does not work while dimmed,
    /// so our own recogniser always covers that.
    var systemDouble = false
    var gyro = Gyro.off
    var gyroStep = 0
    var crown = Crown.wheel
    var crownStep = 0
    /// While the screen is dimmed a touch only lights it up. Pinches, the crown and the wrist go on.
    var touchLock = true
    /// When it was last edited, seconds since 1970; 0 is never.
    var edited = 0.0

    subscript(_ slot: Slot) -> UInt16 {
        get { slot == .single ? singleKey : doubleKey }
        set { if slot == .single { singleKey = newValue } else { doubleKey = newValue } }
    }

    /// A place past the end adds a key; 0 takes one away and the rest move up.
    subscript(_ target: Target) -> UInt16 {
        get {
            switch target {
            case .pinch(let s): self[s]
            case .touch(let i): touchKeys.indices.contains(i) ? touchKeys[i] : 0
            }
        }
        set {
            switch target {
            case .pinch(let s): self[s] = newValue
            case .touch(let i) where touchKeys.indices.contains(i):
                if newValue == 0 { touchKeys.remove(at: i) } else { touchKeys[i] = newValue }
            case .touch: if newValue != 0, touchKeys.count < Self.maxTouchKeys { touchKeys.append(newValue) }
            }
        }
    }

    /// Whether this pinch is listened for at all.
    func uses(_ slot: Slot) -> Bool { gesture == .both || gesture == (slot == .single ? .single : .double) }

    /// What to listen for. If only one pinch has a key there is no need to tell them apart,
    /// and a single is then reported at once instead of after waiting for a second one.
    var listening: PinchDetector.Gesture {
        guard gesture == .both else { return gesture }
        return doubleKey == 0 ? .single : singleKey == 0 ? .double : .both
    }

    var usesPad: Bool {
        gyro == .left || gyro == .right || ([singleKey, doubleKey] + touchKeys).contains { Keys.group($0) == .gamepad }
    }

    static func load() -> Settings {
        UserDefaults.standard.data(forKey: "settings").flatMap(Settings.init(data:)) ?? Settings()
    }

    func save() { UserDefaults.standard.set(data, forKey: "settings") }
    var data: Data { (try? JSONEncoder().encode(self)) ?? Data() }
}

extension Settings {
    /// Settings saved by an older version lack the newer ones, which then keep their defaults.
    init?(data: Data) {
        guard let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let all = try? JSONSerialization.jsonObject(with: Settings().data) as? [String: Any],
              let merged = try? JSONSerialization.data(withJSONObject: all.merging(saved) { $1 }),
              let s = try? JSONDecoder().decode(Settings.self, from: merged) else { return nil }
        self = s
    }
}

/// How far a notch of the crown goes. 120 is one notch of a mouse wheel.
struct CrownGear {
    private var rest = 0

    /// What to send for this many notches, up positive; 0 is nothing yet. Only the plain wheel
    /// can move by less than a notch. The others wait until a whole one has come together.
    mutating func turn(_ notches: Int, _ crown: Crown, step: Int) -> Int {
        let size = [40, 60, 90, 120, 180, 240, 360][max(-3, min(3, step)) + 3]
        let d = notches * size * (crown == .reversed ? -1 : 1)
        if crown == .wheel || crown == .reversed { rest = 0; return d }
        if rest.signum() != d.signum() { rest = 0 }
        rest += d
        let whole = rest / 120 * 120
        rest -= whole
        return whole
    }
}

/// Where the keys of the second page go. Up to three take a row each. From four on they stand in
/// pairs, and an odd one at the end takes the whole row.
enum TouchLayout {
    static func rows(_ count: Int) -> [[Int]] {
        let across = count <= 3 ? 1 : 2
        var rows: [[Int]] = []
        for first in stride(from: 0, to: count, by: across) { rows.append(Array(first..<min(first + across, count))) }
        return rows
    }

    static func frames(_ count: Int, in size: CGSize, gap: CGFloat) -> [CGRect] {
        let rows = rows(count)
        let gaps = gap * CGFloat(rows.count - 1)
        let h: CGFloat = max(0, size.height - gaps) / CGFloat(max(1, rows.count))
        var frames: [CGRect] = []
        var y: CGFloat = 0
        for row in rows {
            let between = gap * CGFloat(row.count - 1)
            let w: CGFloat = max(0, size.width - between) / CGFloat(row.count)
            var x: CGFloat = 0
            for _ in row {
                frames.append(CGRect(x: x, y: y, width: w, height: h))
                x += w + gap
            }
            y += h + gap
        }
        return frames
    }
}

/// Shown small at the end of the settings.
enum About {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    static let address = "github.com/Applepinea/Pinch-Remote"
    static let licence = L("开源软件，AGPL‑3.0")
    static let site = "csacsa.cn"
    static func url(_ address: String) -> URL { URL(string: "https://" + address)! }
}

extension PinchDetector.Gesture {
    var label: String {
        switch self {
        case .double: L("只用捏两下")
        case .single: L("只用捏一下")
        case .both: L("两种都用")
        }
    }
}

func stepLabel(_ n: Int, standard: Int = 0) -> String {
    let step = n > 0 ? "+\(n)" : "\(n)"
    return n == standard ? L("%@（默认）", step) : step
}
