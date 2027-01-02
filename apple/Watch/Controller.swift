import CoreMotion
import SwiftUI
import WatchKit

extension Haptic {
    var type: WKHapticType? {
        switch self {
        case .crisp: .click
        case .strong: .start
        case .double: .directionUp
        case .off: nil
        }
    }
}

/// Turns pinches, touches, the crown and the wrist into input. Published state lives on
/// main, motion on `queue`.
final class Controller: NSObject, ObservableObject, WKExtendedRuntimeSessionDelegate {
    @Published var status = Link.Status.searching
    /// The key that fired last, for a moment, so the button can light up.
    @Published var lit: Target?
    /// Touches do nothing: the screen is dimmed, or has only just lit up.
    @Published private(set) var locked = false
    private var dimmed = false, unlocks = 0
    /// Held down on the screen right now.
    private var touch: (code: UInt16, beat: Timer)?
    private var finger = false
    private var touchedAt = 0.0, heldAt = 0.0
    private var gear = CrownGear()
    /// The wearer can stop the pointer for a while without going into the settings.
    @Published var gyroPaused = false { didSet { configure() } }
    @Published var settings = Settings.load() {
        didSet {
            // Setting a published property in its own didSet runs didSet again.
            guard !assigning, settings != oldValue else { return }
            assign { settings.edited = Date().timeIntervalSince1970 }
            sync.send(settings)
            settingsChanged(from: oldValue)
        }
    }

    private let sync = Sync()
    private var assigning = false
    private let queue = DispatchQueue(label: "controller", qos: .userInteractive)
    private lazy var link = Link(queue: queue)
    private let motion = CMMotionManager()
    private lazy var motionQueue: OperationQueue = {
        let q = OperationQueue()
        q.underlyingQueue = queue
        return q
    }()
    private var session: WKExtendedRuntimeSession?
    private var started = false
    private var phase = ScenePhase.inactive
    private var onMainScreen = true
    private var fades = 0

    // queue-confined
    private var detector = PinchDetector()
    private var aim = Aim()
    private var gyro = Gyro.off
    private var stickSent = (x: Int16(0), y: Int16(0))
    private var stickAt = 0.0
    private var dim = false
    private var skipLitDouble = false
    private var deafUntil = 0.0
    private var calibrating = false
    private var recording = false
    /// Raw motion not sent yet, and the time of its last sample in ms.
    private var rawSize = 1
    /// While recording nothing is sent, and our own haptics would spoil the motion. Main only.
    private var quiet = false
    private var raw = (data: Data(), count: 0, at: UInt32(0))
    /// Pointer movement not sent yet: dx, dy for every 10 ms.
    private var moves: [Int16] = []
    private var movesAt = 0.0

    override init() {
        super.init()
        #if targetEnvironment(simulator)
        // The simulator has no Bluetooth; screenshots ask for a state with `-demo ready`.
        if let demo = UserDefaults.standard.string(forKey: "demo") {
            status = demo == "searching" ? .searching : demo == "pairing" ? .pairing : .ready
            if demo == "lit" { lit = .pinch(.single) }
            settings.touchKeys = Array([0x102, 0x1B, 0xB3, 0x201, 0xAE, 0x3053].prefix(UserDefaults.standard.integer(forKey: "touch")))
            if demo == "gyro" || demo == "both" { settings.doubleKey = 0x0D }
            if demo == "gyro" { settings.gyro = .mouse }
            return
        }
        #endif
        link.onStatus = { [weak self] s in DispatchQueue.main.async { self?.statusChanged(s) } }
        link.onCalibrating = { [weak self] on in
            guard let self, on != self.calibrating else { return }
            self.centerStick()
            self.calibrating = on
            self.aim.recenter()
            self.moves = []
        }
        link.onRecording = { [weak self] on in
            guard let self, on != self.recording else { return }
            self.recording = on
            self.raw = (Data(), 0, 0)
            self.rawSize = 1    // answers the PC at once
            DispatchQueue.main.async { self.quiet = on }
        }
        sync.onSettings = { [weak self] s in
            guard let self else { return }
            let old = self.settings
            self.assign { self.settings = s }
            self.settingsChanged(from: old)
        }
        sync.start(settings)
    }

    // MARK: Life cycle

    func setPhase(_ next: ScenePhase) {
        let before = phase
        phase = next
        if next == .background {
            release()
            queue.async { self.link.stop() }
            session?.invalidate()
        } else if before == .background || !started {
            started = true
            configure()
            queue.async { self.link.start() }
        }
        update()
    }

    func setDim(_ value: Bool) {
        queue.async { self.dim = value }
        dimmed = value
        updateLock()
    }

    private func updateLock() {
        unlocks += 1
        if !settings.touchLock { locked = false }
        else if dimmed {
            // A key that a finger already holds stays down until the finger lifts.
            if !finger { locked = true }
        } else if locked {
            // The touch that lit the screen must not press anything either.
            let mine = unlocks
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { if self.unlocks == mine { self.locked = false } }
        }
    }

    /// A touch that does nothing still knocks the watch like a pinch.
    func knock() { deafen() }

    /// Input counts only on the main screen, not while a setting or the second page is being changed.
    func setMainScreen(_ value: Bool) {
        onMainScreen = value
        if !value { release() }
        update()
    }

    private func update() {
        let run = started && phase != .background && onMainScreen
        if run, !motion.isDeviceMotionActive, motion.isDeviceMotionAvailable {
            configure()
            motion.deviceMotionUpdateInterval = 0.01
            motion.startDeviceMotionUpdates(to: motionQueue) { [weak self] m, _ in if let m { self?.feed(m) } }
        } else if !run, motion.isDeviceMotionActive {
            motion.stopDeviceMotionUpdates()
            queue.async { self.centerStick() }
        }
        if run, phase == .active, session == nil {
            let s = WKExtendedRuntimeSession()
            s.delegate = self
            session = s
            s.start()
        }
    }

    /// Changes `settings` without counting it as an edit made here.
    private func assign(_ change: () -> Void) {
        assigning = true
        change()
        assigning = false
    }

    private func settingsChanged(from old: Settings) {
        settings.save()
        if settings.gyro != old.gyro { gyroPaused = false }
        if settings.touchLock != old.touchLock { updateLock() }
        configure()
    }

    private func configure() {
        let s = settings, gyro = gyroPaused ? Gyro.off : s.gyro
        let device = WKInterfaceDevice.current()
        let handFirst = (device.wristLocation == .left) == (device.crownOrientation == .right)
        queue.async {
            self.detector = PinchDetector(gesture: s.listening, single: .init(s.singleStep), double: .init(s.doubleStep))
            self.skipLitDouble = s.systemDouble
            self.centerStick()
            self.aim.speed = s.gyroStep
            self.aim.towardHand = handFirst ? 1 : -1
            self.aim.recenter()
            self.gyro = gyro
            self.link.setUsesPad(s.usesPad)
        }
    }

    private func statusChanged(_ s: Link.Status) {
        let before = status
        status = s
        if s != .ready { release() }
        // Felt without looking: the pinches stop working, or work again.
        if (s == .ready) != (before == .ready), phase != .background { buzz(s == .ready ? .start : .stop) }
    }

    // MARK: Actions

    /// A finger landing on the screen or leaving it.
    func finger(_ down: Bool) {
        finger = down
        touchedAt = ProcessInfo.processInfo.systemUptime
        deafen()
        if !down, dimmed { updateLock() }
    }

    /// A finger that holds a key down does not turn the page.
    var canSwipe: Bool { touch == nil && ProcessInfo.processInfo.systemUptime - heldAt > 0.2 }

    /// A finger resting on the key holds it down until it lifts.
    func press(_ target: Target) {
        let code = settings[target]
        guard touch == nil, code != 0, status == .ready else { return }
        queue.async { self.link.hold(Keys.parts(code)) }
        let beat = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.queue.async { self.link.hold(Keys.parts(code)) }
        }
        touch = (code, beat)
        if let h = settings.haptic.type, !quiet { buzz(h) }
        fades += 1
        lit = target
    }

    func release() {
        guard let touch else { return }
        touch.beat.invalidate()
        self.touch = nil
        heldAt = ProcessInfo.processInfo.systemUptime
        queue.async { self.link.hold([]) }
        lit = nil
    }

    /// A finger landing on the screen or leaving it knocks the watch like a pinch.
    private func deafen() {
        let until = ProcessInfo.processInfo.systemUptime + 0.45
        queue.async { self.deafUntil = max(self.deafUntil, until) }
    }

    /// The button's own action also follows a touch, which has done its work already. It
    /// comes alone from the system double tap and from VoiceOver.
    func activate(_ target: Target) {
        if !finger, ProcessInfo.processInfo.systemUptime - touchedAt > 0.3 { fire(target) }
    }

    func fire(_ target: Target) {
        let code = settings[target]
        // No haptic means nothing was sent.
        guard code != 0, status == .ready, !quiet else { return }
        queue.async { self.link.tap(Keys.parts(code)) }
        if let h = settings.haptic.type { buzz(h) }
        lit = target
        fades += 1
        let mine = fades
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { if self.fades == mine { self.lit = nil } }
    }

    /// Crown notches; up is positive.
    func scroll(_ notches: Int) {
        guard onMainScreen, settings.crown != .off, notches != 0 else { return }
        let delta = Int16(clamping: gear.turn(notches, settings.crown, step: settings.crownStep)), use = settings.crown.code
        let now = ProcessInfo.processInfo.systemUptime
        queue.async {
            if delta != 0 { self.link.scroll(delta, as: use) }
            // Every notch clicks.
            self.aim.expectShake(from: now, sure: now + 0.13, latest: now + 0.13)
            self.detector.ignore(from: now, to: now + 0.13)
        }
    }

    /// Back to the plain directions, with where the wrist is now as the centre.
    func resetPointing() {
        buzz(.click)
        queue.async {
            self.centerStick()
            self.aim.recenter()
            self.moves = []
            self.link.resetPointing()
        }
    }

    func startPairing() { queue.async { self.link.startPairing() } }
    func cancelPairing() { queue.async { self.link.cancelPairing() } }

    /// Haptics shake the watch, so neither pinches nor the pointer may listen to our own. In
    /// recordings a click shakes it from 50 to 100 ms after this call.
    private func buzz(_ type: WKHapticType) {
        let now = ProcessInfo.processInfo.systemUptime
        queue.async {
            if type == .click {
                self.aim.expectShake(from: now + 0.03, sure: now + 0.13, latest: now + 0.13)
                self.detector.ignore(from: now + 0.03, to: now + 0.13)
            } else {
                self.aim.expectShake(from: now + 0.03, sure: now + 0.2, latest: now + 0.6)
                self.deafUntil = max(self.deafUntil, now + 0.6)
            }
        }
        WKInterfaceDevice.current().play(type)
    }

    private func feed(_ m: CMDeviceMotion) {
        let a = m.userAcceleration, w = m.rotationRate, g = m.gravity
        if recording { record(m) }
        if calibrating || gyro != .off && !recording {
            aim.add(time: m.timestamp, rotation: .init(x: w.x, y: w.y, z: w.z),
                    gravity: .init(x: g.x, y: g.y, z: g.z), acceleration: .init(x: a.x, y: a.y, z: a.z))
            sendAim(m.timestamp)
        }
        if calibrating { return }
        guard let found = detector.add(time: m.timestamp, ax: a.x, ay: a.y, az: a.z, gx: w.x, gy: w.y, gz: w.z),
              m.timestamp >= deafUntil else { return }
        let t = detector.trace
        link.note([found == .single ? 1 : 2, Int16(min(t.jolt, 30) * 1000), Int16(t.gap * 1000), Int16(min(t.ratio, 300) * 100),
                   Int16(t.likeness * 100), Int16(max(-300, min(300, t.score)) * 100)])
        // Still recognised, so that it cannot turn into singles, but the system reports it.
        if found == .double && skipLitDouble && !dim { return }
        DispatchQueue.main.async { if self.onMainScreen { self.fire(.pinch(found == .single ? .single : .double)) } }
    }

    /// A few samples at a time, as many as fit in 95 bytes with the envelope. The layout is in docs/PROTOCOL.md.
    private func record(_ m: CMDeviceMotion) {
        func short(_ v: Double, _ k: Double) -> Int16 { Int16(max(-32767, min(32767, v * k))) }
        let now = UInt32(truncatingIfNeeded: Int(m.timestamp * 1000)), a = m.userAcceleration, w = m.rotationRate
        if raw.count == 0 { raw = (Wire.bytes(now), 0, now) }
        raw.data.append(UInt8(min(255, now &- raw.at)))
        raw.data.append((m.timestamp < deafUntil ? 1 : 0) | (dim ? 2 : 0))
        raw.data += Wire.bytes(short(a.x, 4096), short(a.y, 4096), short(a.z, 4096), short(w.x, 1000), short(w.y, 1000), short(w.z, 1000))
        raw.at = now
        raw.count += 1
        guard raw.count >= rawSize else { return }
        link.motion(raw.data)
        raw.count = 0
        rawSize = max(1, min(5, (link.room - 4) / 14))
    }

    private func sendAim(_ now: Double) {
        if gyro == .mouse || calibrating {
            if let m = aim.takeMove() { moves += [m.dx, m.dy] } else if !moves.isEmpty { moves += [0, 0] }
            if moves.count > 40 { moves[2] &+= moves[0]; moves[3] &+= moves[1]; moves.removeFirst(2) }
            guard !moves.isEmpty, now - movesAt > 0.018, link.isIdle else { return }
            movesAt = now
            link.move(moves)
            moves = []
            return
        }
        guard link.isIdle else { return }
        let s = aim.stick
        // The PC centres a stick it has not heard about for 1.5 s.
        let due = now - stickAt
        guard (s != stickSent && due > 0.02) || (s != (0, 0) && due > 0.4) else { return }
        stickSent = s
        stickAt = now
        link.stick(gyro == .left ? 0 : 1, s.x, s.y)
    }

    private func centerStick() {
        guard stickSent != (0, 0) else { return }
        stickSent = (0, 0)
        link.stick(gyro == .left ? 0 : 1, 0, 0)
    }

    // MARK: Extended runtime session: keeps us in front, up to an hour at a time.

    func extendedRuntimeSessionDidStart(_ s: WKExtendedRuntimeSession) {}
    func extendedRuntimeSessionWillExpire(_ s: WKExtendedRuntimeSession) {}

    func extendedRuntimeSession(_ s: WKExtendedRuntimeSession,
                                didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason, error: Error?) {
        DispatchQueue.main.async {
            guard s === self.session else { return }
            self.session = nil
            // A new one can only start while the app is active; otherwise the next wrist raise does it.
            if reason == .expired { self.update() }
        }
    }
}
