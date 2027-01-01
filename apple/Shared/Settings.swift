import Foundation

// The Chinese raw values are what is stored and sent between the watch and the iPhone, so they must
// never change. They are shown through `L`.

enum Slot: String, CaseIterable, Hashable { case single = "捏一下", double = "捏两下" }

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
    var haptic = Haptic.crisp
    var gesture = PinchDetector.Gesture.both
    /// Chosen by use: letting go of a quick pinch looks much like a light second one, so doubles
    /// have to be firm, while singles may be light.
    var singleStep = 3
    var doubleStep = -3
    /// Use the watchOS double tap while the screen is lit. It does not work while dimmed,
    /// so our own recogniser always covers that.
    var systemDouble = false
    var gyro = Gyro.off
    var gyroStep = 0
    var crown = Crown.wheel
    /// When it was last edited, seconds since 1970; 0 is never.
    var edited = 0.0

    subscript(_ slot: Slot) -> UInt16 {
        get { slot == .single ? singleKey : doubleKey }
        set { if slot == .single { singleKey = newValue } else { doubleKey = newValue } }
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
        gyro == .left || gyro == .right || Slot.allCases.contains { Keys.group(self[$0]) == .gamepad }
    }

    static func load() -> Settings {
        UserDefaults.standard.data(forKey: "settings").flatMap { try? JSONDecoder().decode(Settings.self, from: $0) } ?? Settings()
    }

    func save() { UserDefaults.standard.set(data, forKey: "settings") }
    var data: Data { (try? JSONEncoder().encode(self)) ?? Data() }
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
