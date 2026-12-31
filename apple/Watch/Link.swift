import CoreBluetooth
import CryptoKit
import Foundation

/// BLE central: finds the PC, pairs, and sends sealed commands. Everything runs on `queue`.
final class Link: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    enum Status: Equatable {
        case unavailable(String), unpaired, searching, connecting, ready, paused
        /// Pairing: looking for a PC with pairing open, comparing digits, waiting for the PC.
        case pairSearching, pairCode(String), pairWaiting

        var isPairing: Bool {
            switch self {
            case .pairSearching, .pairCode, .pairWaiting: true
            default: false
            }
        }
    }

    private struct Pairing {
        let key = P256.KeyAgreement.PrivateKey()
        let nonce = Wire.random(Wire.nonceSize)
        let id = Wire.random(8)
        var pcKey = Data(), commitment = Data(), shared = Data(), pairKey = Data()
        var stage = Stage.idle
        enum Stage { case idle, sentKey, sentNonce, comparing, confirmed }
    }

    let queue: DispatchQueue
    /// Called on `queue`.
    var onStatus: ((Status) -> Void)?
    var onRoundTrip: ((Double) -> Void)?

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var linkChar: CBCharacteristic?
    private var pairChar: CBCharacteristic?
    private var commandChar: CBCharacteristic?
    private var record = PairStore.load()
    private var pairing: Pairing?
    private var sessionKey: Data?
    private var seq: UInt32 = 0
    private var outbox: [Data] = []
    private var held: [UInt16] = []
    private var usesPad = false
    private var helloSent = false
    private var readStart: TimeInterval?
    private var beats = 0
    private var timer: DispatchSourceTimer?
    private var wanted = false
    /// PCs that turned us away, so that another one nearby gets its turn.
    private var rejected: [UUID: TimeInterval] = [:]
    private var status = Status.searching {
        didSet { if status != oldValue { onStatus?(status) } }
    }

    init(queue: DispatchQueue) {
        self.queue = queue
        super.init()
    }

    var isPaired: Bool { record != nil }

    // MARK: Control

    func start() {
        wanted = true
        if timer == nil {
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + 0.4, repeating: 0.4, leeway: .milliseconds(20))
            t.setEventHandler { [weak self] in self?.beat() }
            t.resume()
            timer = t
        }
        if central == nil { central = CBCentralManager(delegate: self, queue: queue) } else { search() }
        onStatus?(status)
    }

    func stop() {
        setHeld([])
        wanted = false
        pairing = nil
        timer?.cancel()
        timer = nil
        disconnect()
    }

    func startPairing() {
        pairing = Pairing()
        rejected = [:]
        status = .pairSearching
        if let p = peripheral, p.state == .connected, pairChar != nil { begin(p) } else { search() }
    }

    func cancelPairing() {
        guard pairing != nil else { return }
        pairing = nil
        disconnect()
        search()
    }

    /// The wearer says the digits match.
    func confirmPairing() {
        guard let p = peripheral, let c = pairChar, var pair = pairing, pair.stage == .comparing else { return }
        pair.stage = .confirmed
        pairing = pair
        status = .pairWaiting
        let name = Data("Apple Watch".utf8)
        p.writeValue(Data([3]) + Wire.proof(pair.pairKey, "watch", pair.id, name) + pair.id + name, for: c, type: .withResponse)
    }

    func tap(_ key: UInt16) { send(.tap, [key]) }

    func setHeld(_ keys: [UInt16]) {
        guard keys != held else { return }
        held = keys
        send(.state, keys)
    }

    func setUsesPad(_ value: Bool) {
        usesPad = value
        if value { send(.pad, []) }
    }

    private func send(_ frame: Wire.Frame, _ keys: [UInt16]) {
        guard let key = sessionKey, status == .ready else { return }
        seq += 1
        guard let d = Wire.seal(key, frame, seq: seq, keys: keys) else { return }
        if outbox.count >= 16 { outbox.removeFirst() }
        outbox.append(d)
        pump()
    }

    private func pump() {
        guard let p = peripheral, let c = commandChar else { return }
        while !outbox.isEmpty, p.canSendWriteWithoutResponse {
            p.writeValue(outbox.removeFirst(), for: c, type: .withoutResponse)
        }
    }

    /// Every 0.4 s: renew held keys. Every 2 s: ask the PC how it is, which also notices a
    /// restarted PC program, and repeat the full state in case a release was lost.
    private func beat() {
        beats += 1
        if !held.isEmpty { send(.state, held) }
        guard beats % 5 == 0 else { return }
        if held.isEmpty { send(.state, []) }
        if let pair = pairing {
            if pair.stage == .confirmed, let p = peripheral, let c = pairChar { p.readValue(for: c) }
        } else if sessionKey != nil {
            readLink()
        }
        if peripheral == nil { search() }
    }

    private func readLink() {
        guard let p = peripheral, let c = linkChar, readStart == nil else { return }
        readStart = ProcessInfo.processInfo.systemUptime
        p.readValue(for: c)
    }

    // MARK: Connecting

    private func search() {
        guard wanted, let central, central.state == .poweredOn, peripheral == nil else { return }
        if pairing == nil {
            guard record != nil else { status = .unpaired; return }
            status = .searching
        }
        let now = ProcessInfo.processInfo.systemUptime
        rejected = rejected.filter { now - $0.value < (pairing == nil ? 10 : 3) }
        // Restarting the scan reports PCs again that were skipped before.
        central.stopScan()
        central.scanForPeripherals(withServices: [CBUUID(string: Wire.service)])
    }

    private func forget() {
        linkChar = nil
        pairChar = nil
        commandChar = nil
        sessionKey = nil
        helloSent = false
        readStart = nil
        outbox = []
        held = []
    }

    private func disconnect() {
        central?.stopScan()
        let p = peripheral
        peripheral = nil
        // Let a last release leave the watch first.
        if let p { queue.asyncAfter(deadline: .now() + 0.1) { [central] in central?.cancelPeripheralConnection(p) } }
        forget()
        if status == .ready || status == .paused { status = .searching }
    }

    private func reject() {
        if let p = peripheral { rejected[p.identifier] = ProcessInfo.processInfo.systemUptime }
        disconnect()
        if pairing != nil { pairing = Pairing(); status = .pairSearching }
        // `beat` starts the next search.
    }

    /// Characteristics are known: pair or say hello.
    private func begin(_ p: CBPeripheral) {
        if pairing != nil, let c = pairChar {
            pairing!.stage = .sentKey
            p.writeValue(Data([1]) + pairing!.key.publicKey.rawRepresentation, for: c, type: .withResponse)
        } else {
            helloSent = false
            sessionKey = nil
            readLink()
        }
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        if c.state != .poweredOn { peripheral = nil; forget() }
        switch c.state {
        case .poweredOn: search()
        case .unauthorized: status = .unavailable("请在设置里允许蓝牙")
        case .poweredOff: status = .unavailable("蓝牙已关闭")
        default: status = .unavailable("蓝牙不可用")
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        guard peripheral == nil, rejected[p.identifier] == nil else { return }
        c.stopScan()
        peripheral = p
        p.delegate = self
        if pairing == nil { status = .connecting }
        c.connect(p)
        queue.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, self.peripheral === p, self.linkChar == nil else { return }
            self.reject()
        }
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        guard p === peripheral else { c.cancelPeripheralConnection(p); return }
        p.discoverServices([CBUUID(string: Wire.service)])
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        if p === peripheral { reject() }
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        guard p === peripheral else { return }
        peripheral = nil
        forget()
        if pairing != nil { pairing = Pairing(); status = .pairSearching } else { status = .searching }
        search()
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard p === peripheral else { return }
        guard let s = p.services?.first else { reject(); return }
        p.discoverCharacteristics(nil, for: s)
    }

    /// The PC program restarted: its old service is gone.
    func peripheral(_ p: CBPeripheral, didModifyServices invalidated: [CBService]) {
        guard p === peripheral else { return }
        forget()
        if pairing == nil { status = .connecting }
        p.discoverServices([CBUUID(string: Wire.service)])
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        guard p === peripheral else { return }
        func find(_ id: String) -> CBCharacteristic? { s.characteristics?.first { $0.uuid == CBUUID(string: id) } }
        linkChar = find(Wire.link)
        pairChar = find(Wire.pair)
        commandChar = find(Wire.command)
        guard linkChar != nil, pairChar != nil, commandChar != nil else { reject(); return }
        begin(p)
    }

    func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) { pump() }

    func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        guard p === peripheral else { return }
        if error != nil { reject(); return }
        if c === linkChar { readLink() } else if c === pairChar { p.readValue(for: c) }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard p === peripheral else { return }
        let value = c.value.map { Data($0) } ?? Data()
        if c === linkChar {
            let took = readStart.map { ProcessInfo.processInfo.systemUptime - $0 }
            readStart = nil
            if error != nil { return }
            if pairing == nil { gotLink(p, value) }
            if let took { onRoundTrip?(took * 1000) }
        } else if c === pairChar, pairing != nil {
            if error != nil { reject(); return }
            gotPair(p, c, value)
        }
    }

    // MARK: Sessions

    private func gotLink(_ p: CBPeripheral, _ d: Data) {
        guard d.count == 1 + Wire.nonceSize, let state = Wire.LinkState(rawValue: d[0]) else { reject(); return }
        if state != .noSession, sessionKey != nil {
            let now: Status = state == .paused ? .paused : .ready
            guard status != now else { return }
            held = []
            outbox = []
            status = now
            if usesPad { send(.pad, []) }
            return
        }
        // Turned away right after a hello: this PC does not know us.
        if helloSent { reject(); return }
        guard let record, let c = linkChar else { disconnect(); status = .unpaired; return }
        let pcNonce = d.dropFirst(), nonce = Wire.random(Wire.nonceSize)
        sessionKey = Wire.sessionKey(pairKey: record.key, pcNonce: Data(pcNonce), watchNonce: nonce)
        seq = 0
        helloSent = true
        if status == .ready || status == .paused { status = .connecting }
        p.writeValue(Data([1]) + record.id + nonce + Wire.proof(record.key, "hello", Data(pcNonce), nonce, record.id),
                     for: c, type: .withResponse)
        // Later on, "no session" means the PC forgot the session, not us.
        queue.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.helloSent = false }
    }

    private func gotPair(_ p: CBPeripheral, _ c: CBCharacteristic, _ d: Data) {
        guard var pair = pairing, let kind = d.first, kind != 0xFF else { reject(); return }
        switch (pair.stage, kind) {
        case (.sentKey, 1) where d.count == 1 + Wire.publicKeySize + 32:
            pair.pcKey = d.subdata(in: 1..<65)
            pair.commitment = d.subdata(in: 65..<97)
            guard let other = try? P256.KeyAgreement.PublicKey(rawRepresentation: pair.pcKey),
                  let shared = try? pair.key.sharedSecretFromKeyAgreement(with: other) else { reject(); return }
            pair.shared = shared.withUnsafeBytes { Data($0) }
            pair.stage = .sentNonce
            pairing = pair
            p.writeValue(Data([2]) + pair.nonce, for: c, type: .withResponse)
        case (.sentNonce, 2) where d.count == 1 + Wire.nonceSize:
            let pcNonce = d.subdata(in: 1..<17), mine = pair.key.publicKey.rawRepresentation
            guard Wire.commitment(pcKey: pair.pcKey, watchKey: mine, pcNonce: pcNonce) == pair.commitment else { reject(); return }
            pair.pairKey = Wire.pairKey(shared: pair.shared, watchNonce: pair.nonce, pcNonce: pcNonce)
            pair.stage = .comparing
            pairing = pair
            status = .pairCode(Wire.code(watchKey: mine, pcKey: pair.pcKey, watchNonce: pair.nonce, pcNonce: pcNonce))
        case (.confirmed, 3) where d.count == 18:
            guard d[1] == 1 else { return }  // the PC's user has not confirmed yet
            guard d.subdata(in: 2..<18) == Wire.proof(pair.pairKey, "pc") else { reject(); return }
            let made = PairStore.Record(id: pair.id, key: pair.pairKey)
            pairing = nil
            guard PairStore.save(made) else { disconnect(); status = .unavailable("配对没有存下来"); return }
            record = made
            status = .connecting
            begin(p)
        case (.confirmed, _):
            return
        default:
            reject()
        }
    }
}
