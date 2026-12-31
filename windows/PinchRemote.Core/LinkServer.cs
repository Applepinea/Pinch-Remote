using System.Security.Cryptography;
using System.Text;

namespace PinchRemote.Core;

public sealed record PairedDevice(string Id, string Name, byte[] Key);

public interface IDeviceStore
{
    IReadOnlyList<PairedDevice> All { get; }
    void Save(PairedDevice device);
    void Remove(string id);
}

/// Everything the radio layer hands over goes through here. `central` is only a label for
/// the connection: trust comes from the keys, never from the address.
public sealed class LinkServer(InputEngine engine, IDeviceStore store, Func<long> nowMs)
{
    public const int PairingWindowMs = 120_000;

    sealed record Session(string Central, PairedDevice Device, byte[] Key)
    {
        public readonly ReplayWindow Replay = new();
        public uint LastState;
    }

    sealed class Pairing(string central)
    {
        public readonly string Central = central;
        public byte[] Reply = [0xFF];
        public byte[] WatchKey = [], PcKey = [], PcNonce = [], Secret = [];
        public byte[]? Key;
        public string? Code;
        public PairedDevice? Watch;
        public bool PcConfirmed, Saved;
    }

    readonly Lock gate = new();
    byte[] nonce = RandomNumberGenerator.GetBytes(Protocol.NonceSize);
    Session? session;
    Pairing? pairing;
    long pairingUntil;

    /// Events run on the caller's thread while no lock is held.
    public event Action? Changed;
    public event Action<string>? Log;
    public event Action<ushort>? Tapped;
    public event Action? PadWanted;

    public string? ConnectedName { get { lock (gate) return session?.Device.Name; } }
    public bool PairingOpen { get { lock (gate) return nowMs() < pairingUntil; } }
    /// Six digits to compare with the watch, once both sides have them.
    public string? PairingCode { get { lock (gate) return nowMs() < pairingUntil ? pairing?.Code : null; } }

    public void OpenPairing() { lock (gate) { pairing = null; pairingUntil = nowMs() + PairingWindowMs; } Changed?.Invoke(); }
    public void ClosePairing() { lock (gate) { pairing = null; pairingUntil = 0; } Changed?.Invoke(); }

    /// The user says the digits match. Saved once the watch has confirmed too.
    public void ConfirmPairing()
    {
        lock (gate)
        {
            if (nowMs() >= pairingUntil || pairing?.Code is null) return;
            pairing.PcConfirmed = true;
            FinishPairing();
        }
        Changed?.Invoke();
    }

    public void Forget(string id)
    {
        lock (gate)
        {
            store.Remove(id);
            if (session?.Device.Id == id) EndSession();
        }
        Changed?.Invoke();
    }

    public void Closed(string central)
    {
        lock (gate)
        {
            if (pairing?.Central == central && !pairing.Saved) pairing = null;
            if (session?.Central != central) return;
            EndSession();
        }
        Log?.Invoke("手表断开，已松开所有按键");
        Changed?.Invoke();
    }

    void EndSession() { session = null; engine.ReleaseAll(); }

    // Link: read gives [state][nonce]; write takes a hello that proves the pairing key.

    public byte[] ReadLink(string central)
    {
        lock (gate)
        {
            var state = session?.Central != central ? LinkState.NoSession : engine.Paused ? LinkState.Paused : LinkState.Ready;
            return [(byte)state, .. nonce];
        }
    }

    public void WriteLink(string central, byte[] d)
    {
        string name;
        lock (gate)
        {
            if (d.Length != 1 + Protocol.IdSize + Protocol.NonceSize + Protocol.TagSize || d[0] != 1) return;
            var id = d[1..9];
            var watchNonce = d[9..25];
            var device = store.All.FirstOrDefault(x => x.Id == Convert.ToHexString(id));
            if (device is null || !CryptographicOperations.FixedTimeEquals(
                    Protocol.Proof(device.Key, "hello", nonce, watchNonce, id), d.AsSpan(25))) return;
            engine.ReleaseAll();
            session = new(central, device, Protocol.SessionKey(device.Key, nonce, watchNonce));
            nonce = RandomNumberGenerator.GetBytes(Protocol.NonceSize);
            name = device.Name;
        }
        Log?.Invoke($"已连接：{name}");
        Changed?.Invoke();
    }

    public void WriteCommand(string central, byte[] frame)
    {
        ushort tapped = 0;
        var pad = false;
        lock (gate)
        {
            if (session is not { } s || s.Central != central) return;
            if (Protocol.Open(s.Key, frame) is not { } f || !s.Replay.Accept(f.Seq)) return;
            if (Protocol.ParseKeys(f.Payload) is not { } keys) return;
            switch (f.Type)
            {
                case FrameType.State when f.Seq > s.LastState:
                    s.LastState = f.Seq;
                    engine.SetHeld(keys);
                    break;
                case FrameType.Tap when keys.Length == 1:
                    engine.Tap(keys[0]);
                    tapped = keys[0];
                    break;
                case FrameType.Pad when keys.Length == 0:
                    pad = true;
                    break;
            }
        }
        if (tapped != 0) Tapped?.Invoke(tapped);
        if (pad) PadWanted?.Invoke();
    }

    // Pairing: [1][watch key] -> [1][pc key][commitment]; [2][watch nonce] -> [2][pc nonce];
    // [3][proof][id][name] -> [3][0 waiting, 1 done][proof]. 0xFF means pairing is not open.

    public byte[] ReadPair(string central)
    {
        lock (gate) return nowMs() < pairingUntil && pairing?.Central == central ? pairing.Reply : [0xFF];
    }

    public void WritePair(string central, byte[] d)
    {
        lock (gate)
        {
            if (nowMs() >= pairingUntil || d.Length == 0) return;
            try { PairStep(central, d); }
            // Windows reports an invalid public key as an unsupported platform.
            catch (Exception e) when (e is CryptographicException or PlatformNotSupportedException) { pairing = null; }
        }
        Changed?.Invoke();
    }

    void PairStep(string central, byte[] d)
    {
        if (d[0] == 1 && d.Length == 1 + Protocol.PublicKeySize)
        {
            // While the user is comparing digits, nobody else may take the slot.
            if (pairing is { Code: not null } busy && busy.Central != central) return;
            using var ecdh = ECDiffieHellman.Create(ECCurve.NamedCurves.nistP256);
            var q = ecdh.ExportParameters(false).Q;
            var p = new Pairing(central) { WatchKey = d[1..], PcKey = Protocol.Join(q.X!, q.Y!), PcNonce = RandomNumberGenerator.GetBytes(Protocol.NonceSize) };
            using var other = ECDiffieHellman.Create(new ECParameters
            {
                Curve = ECCurve.NamedCurves.nistP256,
                Q = new() { X = d[1..33], Y = d[33..65] },
            });
            p.Secret = ecdh.DeriveRawSecretAgreement(other.PublicKey);
            p.Reply = [1, .. p.PcKey, .. Protocol.Commitment(p.PcKey, p.WatchKey, p.PcNonce)];
            pairing = p;
            return;
        }
        if (pairing is not { } cur || cur.Central != central) return;
        if (d[0] == 2 && d.Length == 1 + Protocol.NonceSize && cur.Key is null)
        {
            var watchNonce = d[1..];
            cur.Key = Protocol.PairKey(cur.Secret, watchNonce, cur.PcNonce);
            cur.Code = Protocol.Code(cur.WatchKey, cur.PcKey, watchNonce, cur.PcNonce);
            cur.Reply = [2, .. cur.PcNonce];
        }
        else if (d[0] == 3 && cur.Key is { } key && cur.Watch is null && d.Length is >= 25 and <= 25 + 40)
        {
            var id = d[17..25];
            var name = d[25..];
            if (!CryptographicOperations.FixedTimeEquals(Protocol.Proof(key, "watch", id, name), d.AsSpan(1, 16))) { pairing = null; return; }
            var text = new string(Encoding.UTF8.GetString(name).Where(c => !char.IsControl(c)).ToArray());
            cur.Watch = new(Convert.ToHexString(id), text.Length > 0 ? text : "Apple Watch", key);
            cur.Reply = [3, 0, .. new byte[Protocol.TagSize]];
            FinishPairing();
        }
    }

    void FinishPairing()
    {
        if (pairing is not { PcConfirmed: true, Watch: { } watch, Saved: false } p) return;
        store.Save(watch);
        p.Saved = true;
        p.Reply = [3, 1, .. Protocol.Proof(watch.Key, "pc")];
        // Long enough for the watch to read the result, then no further pairing.
        p.Code = null;
        pairingUntil = Math.Min(pairingUntil, nowMs() + 10_000);
    }
}
