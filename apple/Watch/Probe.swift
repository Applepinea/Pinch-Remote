import CoreMotion
import SwiftUI
import WatchKit

/// Runs the guided tests. Recording state lives on `queue`; published state on main.
final class Probe: NSObject, ObservableObject, WKExtendedRuntimeSessionDelegate {
    enum Step: String, CaseIterable, Identifiable {
        case latency, brightPinch, dimPinch, daily, endurance
        var id: String { rawValue }
        var title: String {
            switch self {
            case .latency: "1 延迟"
            case .brightPinch: "2 亮屏捏合"
            case .dimPinch: "3 变暗捏合"
            case .daily: "4 日常动作"
            case .endurance: "5 保活 30 分钟"
            }
        }
        var hint: String {
            switch self {
            case .latency: "手表靠近电脑，保持亮屏"
            case .brightPinch: "看着屏幕，每震一下就双指互点两次"
            case .dimPinch: "放下手腕等变暗，每震一下就双指互点两次"
            case .daily: "放下手腕，随意活动，不要捏手指"
            case .endurance: "放下手腕，照常躺着，不要按表冠"
            }
        }
    }

    @Published var status = "正在启动…"
    @Published var connected = false
    @Published var step: Step?
    @Published var progress = ""
    @Published var result = ""
    @Published var taps = 0
    @Published var sessionText = "未保活"

    private let queue = DispatchQueue(label: "probe", qos: .userInteractive)
    private lazy var link = Link(queue: queue)
    private let motion = CMMotionManager()
    private lazy var motionQueue: OperationQueue = {
        let q = OperationQueue()
        q.underlyingQueue = queue
        return q
    }()
    private var session: WKExtendedRuntimeSession?
    private var heartbeat: DispatchSourceTimer?
    private var runner: Task<Void, Never>?

    // queue-confined
    private var dim = false
    private var sessionOn = false
    private var phase: UInt8 = 2
    private var batch = Data()
    private var batchStart: TimeInterval = 0
    private var rtts: [Double] = []
    private var samples = 0

    func start() {
        link.onState = { [weak self] text, ok in
            DispatchQueue.main.async { self?.status = text; self?.connected = ok }
        }
        link.onEvent = { [weak self] in self?.record($0) }
        link.onRtt = { [weak self] in
            self?.rtts.append($0)
            self?.record(String(format: "rtt %.1f", $0))
        }
        queue.async { self.link.start() }
        let device = WKInterfaceDevice.current()
        event("hello watchOS=\(device.systemVersion) screen=\(Int(device.screenBounds.width))")
    }

    func event(_ text: String) { queue.async { self.record(text) } }

    private func record(_ text: String) {
        link.send(.event, body: Data(text.utf8.prefix(160)))
    }

    func setDim(_ value: Bool) {
        queue.async { self.dim = value; self.record("dim \(value ? 1 : 0)") }
    }

    func setPhase(_ value: ScenePhase) {
        let code: UInt8 = value == .active ? 2 : value == .inactive ? 1 : 0
        queue.async { self.phase = code; self.record("phase \(code)") }
    }

    func primary() {
        taps += 1
        event("primary")
    }

    // MARK: Running a step

    func run(_ next: Step) {
        guard step == nil else { return }
        step = next
        result = ""
        taps = 0
        startSession()
        startRecording(next)
        runner = Task { @MainActor [weak self] in
            await self?.script(next)
            self?.finish(cancelled: Task.isCancelled)
        }
    }

    func stop() { runner?.cancel() }

    @MainActor private func script(_ s: Step) async {
        switch s {
        case .latency:
            guard await wait(2) else { return }
            for i in 1...200 {
                queue.async { self.link.ping() }
                progress = "\(i)/200"
                guard await wait(0.1) else { return }
            }
        case .brightPinch:
            guard await countdown(3) else { return }
            await cues(20)
        case .dimPinch:
            progress = "放下手腕，等 15 秒"
            guard await wait(15) else { return }
            await cues(20)
        case .daily:
            for left in stride(from: 90, to: 0, by: -1) {
                progress = "\(left) 秒"
                guard await wait(1) else { return }
            }
        case .endurance:
            for left in stride(from: 1800, to: 0, by: -1) {
                progress = "\(left / 60):" + String(format: "%02d", left % 60)
                // Latency while dimmed, sampled sparsely.
                if left % 5 == 0 { queue.async { self.link.ping() } }
                guard await wait(1) else { return }
            }
        }
    }

    @MainActor private func cues(_ count: Int) async {
        for i in 1...count {
            progress = "\(i)/\(count)"
            event("cue \(i)")
            WKInterfaceDevice.current().play(.click)
            guard await wait(Double.random(in: 2.6...3.6)) else { return }
        }
    }

    @MainActor private func countdown(_ n: Int) async -> Bool {
        for i in stride(from: n, to: 0, by: -1) {
            progress = "\(i)"
            guard await wait(1) else { return false }
        }
        return true
    }

    private func wait(_ seconds: Double) async -> Bool {
        (try? await Task.sleep(for: .seconds(seconds))) != nil
    }

    @MainActor private func finish(cancelled: Bool) {
        let name = step?.rawValue ?? ""
        let count = taps
        motion.stopDeviceMotionUpdates()
        queue.async {
            self.flushMotion()
            self.heartbeat?.cancel()
            self.heartbeat = nil
            self.record("end \(name) cancelled=\(cancelled) samples=\(self.samples) taps=\(count) dropped=\(self.link.dropped)")
            let sorted = self.rtts.sorted()
            let text = sorted.isEmpty
                ? "传感器 \(self.samples) 条"
                : String(format: "往返 中位 %.0f / 95%% %.0f ms", sorted[sorted.count / 2], sorted[Int(Double(sorted.count - 1) * 0.95)])
            DispatchQueue.main.async { self.result = (cancelled ? "已停止 · " : "完成 · ") + text }
        }
        session?.invalidate()
        step = nil
        progress = ""
        WKInterfaceDevice.current().play(.success)
    }

    private func startRecording(_ s: Step) {
        queue.async {
            self.rtts = []
            self.samples = 0
            self.record("begin \(s.rawValue)")
            let t = DispatchSource.makeTimerSource(queue: self.queue)
            t.schedule(deadline: .now(), repeating: .milliseconds(100), leeway: .milliseconds(5))
            t.setEventHandler { [weak self] in self?.beat() }
            t.resume()
            self.heartbeat = t
        }
        guard motion.isDeviceMotionAvailable else { event("motion unavailable"); return }
        motion.deviceMotionUpdateInterval = 0.01
        motion.startDeviceMotionUpdates(to: motionQueue) { [weak self] m, error in
            guard let self else { return }
            if let m { self.append(m) } else if let error { self.record("motionError \((error as NSError).code)") }
        }
    }

    private func beat() {
        let flags: UInt8 = (dim ? 1 : 0) | (sessionOn ? 2 : 0) | (phase << 2)
        link.send(.heartbeat, body: Data([flags, UInt8(min(255, link.depth))]))
    }

    private func append(_ m: CMDeviceMotion) {
        samples += 1
        if batch.isEmpty { batchStart = m.timestamp }
        batch.append(le: UInt16(clamping: Int((m.timestamp - batchStart) * 1000)))
        for v in [m.userAcceleration.x, m.userAcceleration.y, m.userAcceleration.z] {
            batch.append(le: Wire.fixed(v, Wire.accelScale))
        }
        for v in [m.rotationRate.x, m.rotationRate.y, m.rotationRate.z] {
            batch.append(le: Wire.fixed(v, Wire.gyroScale))
        }
        let room = link.maxPacket - Wire.headerSize
        if batch.count >= 10 * Wire.sampleSize || batch.count + Wire.sampleSize > room { flushMotion() }
    }

    private func flushMotion() {
        guard !batch.isEmpty else { return }
        link.send(.motion, time: Wire.ms(batchStart), body: batch)
        batch = Data()
    }

    // MARK: Extended runtime session

    private func startSession() {
        let s = WKExtendedRuntimeSession()
        s.delegate = self
        session = s
        s.start()
    }

    private func sessionChanged(_ on: Bool, _ text: String, _ log: String) {
        queue.async { self.sessionOn = on; self.record(log) }
        DispatchQueue.main.async { self.sessionText = text }
    }

    func extendedRuntimeSessionDidStart(_ s: WKExtendedRuntimeSession) {
        let left = s.expirationDate.map { Int($0.timeIntervalSinceNow) } ?? -1
        sessionChanged(true, "保活中", "session start left=\(left)")
    }

    func extendedRuntimeSessionWillExpire(_ s: WKExtendedRuntimeSession) {
        event("session willExpire")
    }

    func extendedRuntimeSession(_ s: WKExtendedRuntimeSession,
                                didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason,
                                error: Error?) {
        guard s === session else { return }
        let code = (error as NSError?)?.code ?? 0
        sessionChanged(false, reason == .none ? "未保活" : "保活结束(\(reason.rawValue))",
                       "session end reason=\(reason.rawValue) error=\(code)")
    }
}
