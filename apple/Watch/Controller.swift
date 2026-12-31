import CoreMotion
import SwiftUI
import WatchKit

/// What a sent key feels like. Which one is crisp depends on the wrist, so it can be tried.
enum Haptic: String, CaseIterable {
    case crisp = "清脆", strong = "有力", double = "双响", off = "关"

    var type: WKHapticType? {
        switch self {
        case .crisp: .click
        case .strong: .start
        case .double: .directionUp
        case .off: nil
        }
    }
}

/// Turns pinches and touches into keys. Published state lives on main, motion on `queue`.
final class Controller: NSObject, ObservableObject, WKExtendedRuntimeSessionDelegate {
    enum Slot: String, CaseIterable, Hashable { case double = "捏两下", single = "捏一下" }

    @Published var status = Link.Status.searching
    /// The slot that fired last, for a moment, so the button can light up.
    @Published var lit: Slot?
    @Published var keepsAwake = false

    /// Key codes; 0 is none.
    @AppStorage("doubleCode") var doubleKey = 0x0D { didSet { mappingChanged() } }
    @AppStorage("singleCode") var singleKey = 0x20 { didSet { mappingChanged() } }
    @AppStorage("haptic") var haptic = Haptic.crisp
    @AppStorage("gesture") var gesture = PinchDetector.Gesture.both { didSet { configure() } }
    @AppStorage("singleStep") var singleStep = 0 { didSet { configure() } }
    @AppStorage("doubleStep") var doubleStep = 0 { didSet { configure() } }
    /// Use the watchOS double tap while the screen is lit. It does not work while dimmed,
    /// so our own recogniser always covers that.
    @AppStorage("systemDouble") var systemDouble = false { didSet { configure() } }

    private let queue = DispatchQueue(label: "controller", qos: .userInteractive)
    private lazy var link = Link(queue: queue)
    private let motion = CMMotionManager()
    private lazy var motionQueue: OperationQueue = {
        let q = OperationQueue()
        q.underlyingQueue = queue
        return q
    }()
    private var session: WKExtendedRuntimeSession?
    private var phase = ScenePhase.inactive
    private var onMainScreen = true
    private var fades = 0

    // queue-confined
    private var detector = PinchDetector()
    private var dim = false
    private var skipLitDouble = false
    private var deafUntil = 0.0

    override init() {
        super.init()
        #if targetEnvironment(simulator)
        // The simulator has no Bluetooth; screenshots ask for a state with `-demo ready`.
        if let demo = UserDefaults.standard.string(forKey: "demo") {
            status = demo == "ready" ? .ready : demo == "code" ? .pairCode("160411") : demo == "searching" ? .searching : .unpaired
            if demo == "lit" { status = .ready; lit = .double }
            return
        }
        #endif
        link.onStatus = { [weak self] s in DispatchQueue.main.async { self?.statusChanged(s) } }
    }

    // MARK: Life cycle

    func setPhase(_ next: ScenePhase) {
        let before = phase
        phase = next
        if next == .background {
            queue.async { self.link.stop() }
            session?.invalidate()
        } else if before == .background || !started {
            started = true
            configure()
            mappingChanged()
            queue.async { self.link.start() }
        }
        update()
    }
    private var started = false

    func setDim(_ value: Bool) { queue.async { self.dim = value } }

    /// Pinches count only on the main screen, not while a setting is being changed.
    func setMainScreen(_ value: Bool) {
        onMainScreen = value
        update()
    }

    private func update() {
        let run = started && phase != .background && onMainScreen
        if run, !motion.isDeviceMotionActive, motion.isDeviceMotionAvailable {
            configure()
            motion.deviceMotionUpdateInterval = 0.01
            motion.startDeviceMotionUpdates(to: motionQueue) { [weak self] m, _ in if let m { self?.feed(m) } }
        } else if !run {
            motion.stopDeviceMotionUpdates()
        }
        if run, phase == .active, session == nil {
            let s = WKExtendedRuntimeSession()
            s.delegate = self
            session = s
            s.start()
        }
    }

    private func configure() {
        let fresh = PinchDetector(gesture: gesture, single: .init(singleStep), double: .init(doubleStep))
        let system = systemDouble
        queue.async { self.detector = fresh; self.skipLitDouble = system }
    }

    private func mappingChanged() {
        let pad = [singleKey, doubleKey].contains { Keys.group(UInt16($0)) == .gamepad }
        queue.async { self.link.setUsesPad(pad) }
    }

    private func statusChanged(_ s: Link.Status) {
        let before = status
        status = s
        // Felt without looking: the pinches stop working, or work again.
        if (s == .ready) != (before == .ready), phase != .background { buzz(s == .ready ? .start : .stop) }
    }

    // MARK: Actions

    func fire(_ slot: Slot) {
        let code = key(slot)
        // No haptic means nothing was sent.
        guard code != 0, status == .ready else { return }
        queue.async { self.link.tap(code) }
        if let h = haptic.type { buzz(h) }
        lit = slot
        fades += 1
        let mine = fades
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { if self.fades == mine { self.lit = nil } }
    }

    func key(_ slot: Slot) -> UInt16 { UInt16(clamping: slot == .single ? singleKey : doubleKey) }

    func setKey(_ slot: Slot, _ code: UInt16) {
        if slot == .single { singleKey = Int(code) } else { doubleKey = Int(code) }
    }

    /// Whether this pinch is listened for at all.
    func uses(_ slot: Slot) -> Bool { gesture == .both || gesture == (slot == .single ? .single : .double) }

    func startPairing() { queue.async { self.link.startPairing() } }
    func confirmPairing() { queue.async { self.link.confirmPairing() } }
    func cancelPairing() { queue.async { self.link.cancelPairing() } }

    /// Stronger haptics shake the wrist, so do not listen to our own.
    private func buzz(_ type: WKHapticType) {
        if type != .click {
            queue.async { self.deafUntil = ProcessInfo.processInfo.systemUptime + 0.6 }
        }
        WKInterfaceDevice.current().play(type)
    }

    private func feed(_ m: CMDeviceMotion) {
        let a = m.userAcceleration, g = m.rotationRate
        guard let found = detector.add(time: m.timestamp, ax: a.x, ay: a.y, az: a.z, gx: g.x, gy: g.y, gz: g.z),
              m.timestamp >= deafUntil else { return }
        // Still recognised, so that it cannot turn into singles, but the system reports it.
        if found == .double && skipLitDouble && !dim { return }
        DispatchQueue.main.async { if self.onMainScreen { self.fire(found == .single ? .single : .double) } }
    }

    // MARK: Extended runtime session: keeps us in front, up to an hour at a time.

    func extendedRuntimeSessionDidStart(_ s: WKExtendedRuntimeSession) {
        DispatchQueue.main.async { if s === self.session { self.keepsAwake = true } }
    }

    func extendedRuntimeSessionWillExpire(_ s: WKExtendedRuntimeSession) {}

    func extendedRuntimeSession(_ s: WKExtendedRuntimeSession,
                                didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason, error: Error?) {
        DispatchQueue.main.async {
            guard s === self.session else { return }
            self.session = nil
            self.keepsAwake = false
            // A new one can only start while the app is active; otherwise the next wrist raise does it.
            if reason == .expired { self.update() }
        }
    }
}
