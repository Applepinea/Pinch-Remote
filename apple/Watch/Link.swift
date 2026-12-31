import CoreBluetooth
import Foundation

/// BLE central. Everything runs on `queue`.
/// Unsent packets are kept (bounded) so a drop while dimmed does not lose the evidence.
final class Link: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    let queue: DispatchQueue
    var onState: ((String, Bool) -> Void)?
    var onEvent: ((String) -> Void)?
    var onRtt: ((Double) -> Void)?

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var dataChar: CBCharacteristic?
    private var pingChar: CBCharacteristic?
    private var outbox: [Data] = []
    private var head = 0
    private var seq: UInt16 = 0
    private var pingStart: TimeInterval?
    private let outboxLimit = 40_000

    var ready: Bool { dataChar != nil && pingChar != nil }
    var depth: Int { outbox.count - head }
    private(set) var dropped = 0
    var maxPacket: Int {
        min(244, peripheral?.maximumWriteValueLength(for: .withoutResponse) ?? 182)
    }

    init(queue: DispatchQueue) {
        self.queue = queue
        super.init()
    }

    func start() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: queue)
    }

    func send(_ kind: Wire.Kind, time: UInt32 = Wire.nowMs(), body: Data) {
        if depth >= outboxLimit { dropped += 1; return }
        outbox.append(Wire.packet(kind, seq: seq, time: time, body: body))
        seq &+= 1
        pump()
    }

    /// One outstanding write-with-response; its round trip is the latency figure.
    func ping() {
        guard let p = peripheral, let c = pingChar, pingStart == nil else { return }
        pingStart = ProcessInfo.processInfo.systemUptime
        p.writeValue(Wire.packet(.ping, seq: 0, time: Wire.nowMs(), body: Data()), for: c, type: .withResponse)
    }

    private func pump() {
        guard let p = peripheral, let c = dataChar else { return }
        while head < outbox.count, p.canSendWriteWithoutResponse {
            p.writeValue(outbox[head], for: c, type: .withoutResponse)
            head += 1
        }
        if head > 512 || head == outbox.count {
            outbox.removeFirst(head)
            head = 0
        }
    }

    private func scan() {
        onState?("正在找电脑…", false)
        central.scanForPeripherals(withServices: [Wire.service])
    }

    private func reset() {
        dataChar = nil
        pingChar = nil
        pingStart = nil
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOn: scan()
        case .unauthorized: onState?("没有蓝牙权限", false)
        case .poweredOff: reset(); onState?("蓝牙已关闭", false)
        default: reset(); onState?("蓝牙不可用", false)
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData: [String: Any], rssi: NSNumber) {
        c.stopScan()
        peripheral = p
        p.delegate = self
        onState?("正在连接…", false)
        c.connect(p)
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        p.discoverServices([Wire.service])
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        reset()
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in self?.scan() }
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        reset()
        onState?("断开，正在重连…", false)
        onEvent?("disconnect \((error as NSError?).map { "\($0.domain)/\($0.code)" } ?? "clean")")
        c.connect(p)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let s = p.services?.first(where: { $0.uuid == Wire.service }) else {
            central.cancelPeripheralConnection(p)
            return
        }
        p.discoverCharacteristics([Wire.data, Wire.ping], for: s)
    }

    /// The PC app was restarted: its old service is gone, so look it up again.
    func peripheral(_ p: CBPeripheral, didModifyServices invalidated: [CBService]) {
        reset()
        p.discoverServices([Wire.service])
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        dataChar = s.characteristics?.first { $0.uuid == Wire.data }
        pingChar = s.characteristics?.first { $0.uuid == Wire.ping }
        guard ready else { central.cancelPeripheralConnection(p); return }
        onState?("已连接", true)
        onEvent?("connected mtu=\(maxPacket)")
        pump()
    }

    func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) { pump() }

    func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        guard let start = pingStart else { return }
        pingStart = nil
        if let error { onEvent?("pingError \((error as NSError).code)"); return }
        onRtt?((ProcessInfo.processInfo.systemUptime - start) * 1000)
    }
}
