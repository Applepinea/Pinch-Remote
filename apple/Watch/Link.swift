import CoreBluetooth
import CryptoKit
import Foundation

/// BLE central: finds the PC, pairs, and sends sealed commands. Everything runs on `queue`.
final class Link: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    enum Status: Equatable {
        case unavailable(String), pairing, searching, connecting, ready, paused
    }

    let queue: DispatchQueue
    /// Called on `queue`.
    var onStatus: ((Status) -> Void)?
    var onRoundTrip: ((Double) -> Void)?
    /// The PC is calibrating: it wants pointer movement whatever the settings are.
    var onCalibrating: ((Bool) -> Void)?
    /// The PC is recording: it wants the raw motion.
    var onRecording: ((Bool) -> Void)?

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var linkChar: CBCharacteristic?
    private var pairChar: CBCharacteristic?
    private var commandChar: CBCharacteristic?
    private var record = PairStore.load()
    /// Our half of a pairing in progress.
    private var pairing: (key: P256.KeyAgreement.PrivateKey, nonce: Data, id: Data)?
    private var rePairing = false
    private var sessionKey: Data?
    private var seq: UInt32 = 0
    private var outbox: [Data] = []
    private var usesPad = false
    private var helloSent = false
    private var readStart: TimeInterval?
    private var timer: DispatchSourceTimer?
    private var wanted = false
    /// PCs that turned us away, so that another one nearby gets its turn.
    private var rejected: [UUID: TimeInterval] = [:]
    /// Bluetooth's own status. Wi-Fi may stand in for it.
    private var status = Status.searching { didSet { publish() } }
    private var published: Status?
    private lazy var wifi: Wifi = {
        let w = Wifi(queue: queue)
        w.onChange = { [weak self] in
            guard let self else { return }
            self.publish()
            if self.usesPad { self.send(.pad, Data()) }
        }
        return w
    }()
    private var offSince: TimeInterval?

    private var byRadio: Bool { status == .ready || status == .paused }

    private func publish() {
        var now = status
        if !byRadio, let w = wifi.state { now = w == .paused ? .paused : .ready }
        guard now != published else { return }
        published = now
        onStatus?(now)
    }

    init(queue: DispatchQueue) {
        self.queue = queue
        super.init()
    }

    // MARK: Control

    func start() {
        wanted = true
        if timer == nil {
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + 2, repeating: 2, leeway: .milliseconds(100))
            t.setEventHandler { [weak self] in self?.beat() }
            t.resume()
            timer = t
        }
        if central == nil { central = CBCentralManager(delegate: self, queue: queue) } else { search() }
        published = nil
        publish()
    }

    func stop() {
        wifi.stop()
        offSince = nil
        wanted = false
        pairing = nil
        rePairing = false
        timer?.cancel()
        timer = nil
        disconnect()
    }

    /// Look for a PC that accepts a new watch. Happens by itself when there is no pairing yet.
    func startPairing() {
        rePairing = true
        rejected = [:]
        disconnect()
        search()
    }

    func cancelPairing() {
        guard rePairing else { return }
        rePairing = false
        disconnect()
        search()
    }

    private var wantsPairing: Bool { record == nil || rePairing }

    /// The last key is pressed while the others are down.
    func tap(_ keys: [UInt16]) { send(.tap, keys.reduce(into: Data()) { $0 += Wire.bytes($1) }) }
    func scroll(_ delta: Int16, as use: UInt8) { send(.scroll, Wire.bytes(delta) + Data([use])) }
    /// Forget the pointer calibration.
    func resetPointing() { send(.reset, Data()) }
    func motion(_ samples: Data) { send(.motion, samples) }
    /// Most bytes one command can carry. The system drops a longer one without a word.
    var room: Int { (byRadio ? peripheral?.maximumWriteValueLength(for: .withoutResponse) ?? 100 : 182) - 21 }
    /// What a pinch looked like, for the PC's log.
    func note(_ values: [Int16]) { send(.note, values.reduce(into: Data()) { $0 += Wire.bytes($1) }) }
    /// dx, dy pairs, one for every 10 ms.
    func move(_ pairs: [Int16]) { send(.move, pairs.reduce(into: Data()) { $0 += Wire.bytes($1) }) }
    func stick(_ side: UInt8, _ x: Int16, _ y: Int16) { send(.stick, Data([side]) + Wire.bytes(x, y)) }

    /// Keys held on the screen. Must be repeated, or the PC lets go.
    func hold(_ keys: [UInt16]) { send(.state, keys.reduce(into: Data()) { $0 += Wire.bytes($1) }) }

    func setUsesPad(_ value: Bool) {
        usesPad = value
        if value { send(.pad, Data()) }
    }

    /// Streams wait for this, so that they never queue up behind a slow radio.
    var isIdle: Bool { !byRadio && wifi.isIdle || status == .ready && outbox.isEmpty && peripheral?.canSendWriteWithoutResponse == true }

    private func send(_ frame: Wire.Frame, _ payload: Data) {
        if !byRadio { wifi.send(frame, payload); return }
        guard let key = sessionKey, status == .ready else { return }
        seq += 1
        guard let d = Wire.seal(key, frame, seq: seq, payload) else { return }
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

    /// Asks the PC how it is, which also notices a restarted PC program.
    private func beat() {
        if pairing == nil, sessionKey != nil { readLink() }
        if peripheral == nil { search() }
        // Give Bluetooth a few seconds first; it is faster, and it goes on trying meanwhile.
        let now = ProcessInfo.processInfo.systemUptime
        if byRadio || wantsPairing { offSince = nil; return }
        if offSince == nil { offSince = now }
        if let record, now - offSince! > 4 { wifi.beat(record) }
    }

    private func learnHost(_ d: Data) {
        guard d.count >= 23, var r = record else { return }
        let port = Int(d[21]) | Int(d[22]) << 8
        let host = port == 0 ? nil : "\(d[17]).\(d[18]).\(d[19]).\(d[20]):\(port)"
        guard host != r.host else { return }
        r.host = host
        record = r
        _ = PairStore.save(r)
    }

    private func readLink() {
        guard let p = peripheral, let c = linkChar, readStart == nil else { return }
        readStart = ProcessInfo.processInfo.systemUptime
        p.readValue(for: c)
    }

    // MARK: Connecting

    private func search() {
        guard wanted, let central, central.state == .poweredOn, peripheral == nil else { return }
        status = wantsPairing ? .pairing : .searching
        let now = ProcessInfo.processInfo.systemUptime
        rejected = rejected.filter { now - $0.value < (wantsPairing ? 3 : 10) }
        // Restarting the scan reports PCs again that were skipped before.
        central.stopScan()
        central.scanForPeripherals(withServices: [CBUUID(string: Wire.service)])
    }

    private func forget() {
        linkChar = nil
        pairChar = nil
        commandChar = nil
        sessionKey = nil
        pairing = nil
        helloSent = false
        readStart = nil
        outbox = []
        onCalibrating?(false)
        onRecording?(false)
    }

    private func disconnect() {
        central?.stopScan()
        let p = peripheral
        peripheral = nil
        if let p { central?.cancelPeripheralConnection(p) }
        forget()
        if status == .ready || status == .paused { status = .searching }
    }

    private func reject() {
        if let p = peripheral { rejected[p.identifier] = ProcessInfo.processInfo.systemUptime }
        disconnect()
        // `beat` starts the next search.
    }

    /// Characteristics are known: pair or say hello.
    private func begin(_ p: CBPeripheral) {
        if wantsPairing, let c = pairChar {
            let mine = (key: P256.KeyAgreement.PrivateKey(), nonce: Wire.random(Wire.nonceSize), id: Wire.random(8))
            pairing = mine
            p.writeValue(Data([1]) + mine.key.publicKey.rawRepresentation + mine.nonce + mine.id + Data("Apple Watch".utf8),
                         for: c, type: .withResponse)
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
        case .unauthorized: status = .unavailable(L("请在设置里允许蓝牙"))
        case .poweredOff: status = .unavailable(L("蓝牙已关闭"))
        default: status = .unavailable(L("蓝牙不可用"))
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        guard peripheral == nil, rejected[p.identifier] == nil else { return }
        c.stopScan()
        peripheral = p
        p.delegate = self
        if !wantsPairing { status = .connecting }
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
        status = .searching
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
        if !wantsPairing { status = .connecting }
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
        guard d.count >= 1 + Wire.nonceSize, let state = Wire.LinkState(rawValue: d[0]) else { reject(); return }
        if state != .noSession, sessionKey != nil {
            let now: Status = state == .paused ? .paused : .ready
            learnHost(d)
            onCalibrating?(d.count >= 24 && d[23] == 1)
            onRecording?(d.count >= 24 && d[23] == 2)
            guard status != now else { return }
            outbox = []
            status = now
            wifi.stop()
            if usesPad { send(.pad, Data()) }
            return
        }
        // Turned away right after a hello: this PC does not know us.
        if helloSent { reject(); return }
        guard let record, let c = linkChar else { reject(); return }
        let pcNonce = d.subdata(in: 1..<17), nonce = Wire.random(Wire.nonceSize)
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
        // Anything but a proper answer means this PC is not taking new watches.
        guard let mine = pairing, d.count == 97, d[0] == 1,
              let other = try? P256.KeyAgreement.PublicKey(rawRepresentation: d.subdata(in: 1..<65)),
              let shared = try? mine.key.sharedSecretFromKeyAgreement(with: other) else { reject(); return }
        let key = Wire.pairKey(shared: shared.withUnsafeBytes { Data($0) }, watchNonce: mine.nonce, pcNonce: d.subdata(in: 65..<81))
        guard d.subdata(in: 81..<97) == Wire.proof(key, "pc", mine.id) else { reject(); return }
        let made = PairStore.Record(id: mine.id, key: key)
        guard PairStore.save(made) else { stop(); status = .unavailable(L("配对没有存下来")); return }
        record = made
        pairing = nil
        rePairing = false
        status = .connecting
        begin(p)
    }
}
