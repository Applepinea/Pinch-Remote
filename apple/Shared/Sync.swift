import WatchConnectivity

/// Keeps the settings on the watch and the iPhone the same.
final class Sync: NSObject, WCSessionDelegate {
    /// Called on main with settings that came from the other side.
    var onSettings: ((Settings) -> Void)?
    var onState: (() -> Void)?
    private var latest = Settings()

    func start(_ current: Settings) {
        latest = current
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(_ s: Settings) {
        latest = s
        let session = WCSession.default
        guard session.activationState == .activated, s.edited > 0 else { return }
        // The context arrives eventually; the message arrives now, if the other app is open.
        try? session.updateApplicationContext(["settings": s.data])
        if session.isReachable { session.sendMessage(["settings": s.data], replyHandler: nil, errorHandler: nil) }
    }

    private func receive(_ d: [String: Any]) {
        guard let raw = d["settings"] as? Data, let s = try? JSONDecoder().decode(Settings.self, from: raw) else { return }
        DispatchQueue.main.async {
            guard s.edited > self.latest.edited else { return }
            self.latest = s
            self.onSettings?(s)
        }
    }

    private func changed() { DispatchQueue.main.async { self.onState?() } }

    func session(_ s: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        receive(s.receivedApplicationContext)
        DispatchQueue.main.async { self.send(self.latest); self.onState?() }
    }

    func session(_ s: WCSession, didReceiveApplicationContext d: [String: Any]) { receive(d) }
    func session(_ s: WCSession, didReceiveMessage d: [String: Any]) { receive(d) }
    func sessionReachabilityDidChange(_ s: WCSession) { changed() }

    #if os(iOS)
    func sessionDidBecomeInactive(_ s: WCSession) {}
    func sessionDidDeactivate(_ s: WCSession) { s.activate() }
    func sessionWatchStateDidChange(_ s: WCSession) { changed() }
    #endif
}
