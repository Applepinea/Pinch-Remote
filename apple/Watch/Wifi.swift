import Foundation

/// The fallback when Bluetooth cannot reach the PC: the same session and the same sealed
/// frames over plain HTTP, which is the only networking watchOS gives an app like this.
/// Everything runs on `queue`.
final class Wifi {
    private(set) var state: Wire.LinkState?
    var onChange: (() -> Void)?

    private let queue: DispatchQueue
    private lazy var http: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 2
        c.waitsForConnectivity = false
        c.httpMaximumConnectionsPerHost = 4
        let q = OperationQueue()
        q.underlyingQueue = queue
        return URLSession(configuration: c, delegate: nil, delegateQueue: q)
    }()
    private var client = ""
    private var record: PairStore.Record?
    private var key: Data?
    private var seq: UInt32 = 0
    private var busy = false
    private var sending = 0
    private var misses = 0
    /// Answers from an earlier attempt are ignored.
    private var round = 0

    init(queue: DispatchQueue) { self.queue = queue }

    var isIdle: Bool { state == .ready && sending == 0 }

    /// Called every two seconds while Bluetooth is not connected: connects, or checks on the PC.
    func beat(_ record: PairStore.Record) {
        guard !busy, record.host != nil else { return }
        if self.record?.id != record.id || self.record?.host != record.host || client.isEmpty {
            stop()
            self.record = record
            client = Wire.random(8).map { String(format: "%02x", $0) }.joined()
        }
        busy = true
        ask()
    }

    func stop() {
        round += 1
        key = nil
        client = ""
        busy = false
        sending = 0
        misses = 0
        set(nil)
    }

    func send(_ frame: Wire.Frame, _ payload: Data) {
        guard state == .ready, let key else { return }
        seq += 1
        guard let d = Wire.seal(key, frame, seq: seq, payload) else { return }
        sending += 1
        let mine = round
        call("command", d) { [weak self] _ in
            guard let self, mine == self.round else { return }
            self.sending -= 1
        }
    }

    private func ask() {
        let mine = round
        call("link", nil) { [weak self] d in
            guard let self, mine == self.round else { return }
            guard let d, d.count >= 17, let now = Wire.LinkState(rawValue: d[0]) else {
                self.busy = false
                self.misses += 1
                if self.misses > 1 { self.stop() }
                return
            }
            self.misses = 0
            if now != .noSession, self.key != nil { self.busy = false; self.set(now); return }
            // Told "no session" right after a hello: this is not our PC.
            guard let record = self.record, self.key == nil || self.state != nil else { self.stop(); return }
            self.set(nil)
            let pc = d.subdata(in: 1..<17), nonce = Wire.random(Wire.nonceSize)
            self.key = Wire.sessionKey(pairKey: record.key, pcNonce: pc, watchNonce: nonce)
            self.seq = 0
            self.call("link", Data([1]) + record.id + nonce + Wire.proof(record.key, "hello", pc, nonce, record.id)) { [weak self] ok in
                guard let self, mine == self.round else { return }
                if ok == nil { self.stop() } else { self.ask() }
            }
        }
    }

    private func set(_ s: Wire.LinkState?) {
        guard s != state else { return }
        state = s
        onChange?()
    }

    private func call(_ path: String, _ body: Data?, _ done: @escaping (Data?) -> Void) {
        guard let host = record?.host, let url = URL(string: "http://\(host)/v1/\(path)?c=\(client)") else { done(nil); return }
        var r = URLRequest(url: url)
        if let body { r.httpMethod = "POST"; r.httpBody = body }
        http.dataTask(with: r) { d, response, _ in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            done((200..<300).contains(code) ? d ?? Data() : nil)
        }.resume()
    }
}
