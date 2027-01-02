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
    public const int PairingWindowMs = 600_000;

    sealed record Session(string Central, PairedDevice Device, byte[] Key)
    {
        public readonly ReplayWindow Replay = new();
        public uint LastState, LastStick;
    }

    readonly Lock gate = new();
    byte[] nonce = RandomNumberGenerator.GetBytes(Protocol.NonceSize);
    Session? session;
    (string Central, byte[] Reply)? paired;
    long pairingUntil;

    /// Events run on the caller's thread while no lock is held.
    public event Action? Changed;
    public event Action<string>? Log;
    /// What the watch made of a pinch. Goes into recordings, so the wording never changes.
    public event Action<string>? Pinched;
    public event Action<ushort[]>? Tapped;
    public event Action? PadWanted;
    /// Pointer (dx, dy) or, with dx 0 and true, the wheel.
    public event Action<int, int, bool>? Moved;
    /// The crown did something other than scroll: what, and notches, up positive.
    public event Action<CrownUse, int>? Turned;
    public event Action? ResetWanted;

    /// IPv4 address and port (6 bytes) for the Wi-Fi fallback, or zeros while it is off.
    public Func<byte[]> WifiAddress { get; init; } = () => new byte[6];

    /// The watch speaks of Windows keys. This turns keys pressed together into what does the same here.
    public Func<ushort[], ushort[]> Translate { get; init; } = k => k;

    /// While set, the watch sends pointer movement whatever its settings are, all of it goes
    /// here, and nothing reaches Windows.
    public Action<IReadOnlyList<(int X, int Y)>>? Calibrating
    {
        get { lock (gate) return calibrating; }
        set { lock (gate) { calibrating = value; engine.ReleaseAll(); } }
    }
    Action<IReadOnlyList<(int X, int Y)>>? calibrating;

    /// While set, the watch sends its raw motion, which goes here, and nothing reaches Windows.
    public Action<byte[]>? Recording
    {
        get { lock (gate) return recording; }
        set { lock (gate) { recording = value; engine.ReleaseAll(); } }
    }
    Action<byte[]>? recording;

    public string? ConnectedName { get { lock (gate) return session?.Device.Name; } }
    public bool PairingOpen { get { lock (gate) return nowMs() < pairingUntil; } }
    public void OpenPairing() { lock (gate) { paired = null; pairingUntil = nowMs() + PairingWindowMs; } Changed?.Invoke(); }
    public void ClosePairing() { lock (gate) pairingUntil = 0; Changed?.Invoke(); }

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
            if (session?.Central != central) return;
            EndSession();
        }
        Log?.Invoke(Lang.T("手表断开，已松开所有按键"));
        Changed?.Invoke();
    }

    void EndSession() { session = null; engine.ReleaseAll(); }

    // Link: read gives [state][nonce][wifi address][calibrating]; write takes a hello that proves the pairing key.

    public byte[] ReadLink(string central)
    {
        lock (gate)
        {
            var state = session?.Central != central ? LinkState.NoSession : engine.Paused && calibrating is null && recording is null ? LinkState.Paused : LinkState.Ready;
            return [(byte)state, .. nonce, .. WifiAddress(), (byte)(calibrating is not null ? 1 : recording is not null ? 2 : 0)];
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
        Log?.Invoke(Lang.T("已连接：{0}", name));
        Changed?.Invoke();
    }

    public void WriteCommand(string central, byte[] frame)
    {
        Action? after = null;
        lock (gate)
        {
            if (session is not { } s || s.Central != central) return;
            if (Protocol.Open(s.Key, frame) is not { } f || !s.Replay.Accept(f.Seq)) return;
            var d = f.Payload;
            if (calibrating is { } sink)
            {
                if (f.Type == FrameType.Move && Protocol.ParseMoves(d) is { } hand) after = () => sink(hand);
            }
            else if (recording is { } raw && f.Type != FrameType.Note)
            {
                if (f.Type == FrameType.Motion && d.Length > 4 && (d.Length - 4) % 14 == 0) after = () => raw(d);
            }
            else
            switch (f.Type)
            {
                case FrameType.State when f.Seq > s.LastState && Protocol.ParseKeys(d) is { } wanted:
                    var keys = Translate(wanted);
                    s.LastState = f.Seq;
                    var fresh = keys.Except(engine.Down).ToArray();
                    engine.SetHeld(keys);
                    if (!engine.Paused) after = () => { if (fresh.Length > 0) Tapped?.Invoke(fresh); };
                    break;
                case FrameType.Tap when Protocol.ParseKeys(d) is { Length: > 0 } combo && combo.Distinct().Count() == combo.Length:
                    combo = Translate(combo);
                    engine.Tap(combo);
                    if (!engine.Paused) after = () => Tapped?.Invoke(combo);
                    break;
                case FrameType.Pad when d.Length == 0:
                    after = () => PadWanted?.Invoke();
                    break;
                case FrameType.Move when Protocol.ParseMoves(d) is { } m:
                    engine.Move(m);
                    if (!engine.Paused) after = () => Moved?.Invoke(m.Sum(p => p.X), m.Sum(p => p.Y), false);
                    break;
                case FrameType.Scroll when d.Length == 2 || d.Length == 3 && Enum.IsDefined((CrownUse)d[2]):
                    var w = Protocol.Shorts(d[..2])[0];
                    var use = d.Length == 3 ? (CrownUse)d[2] : CrownUse.Wheel;
                    engine.Crown(use, w);
                    if (engine.Paused) break;
                    after = use == CrownUse.Wheel ? () => Moved?.Invoke(0, w, true) : () => Turned?.Invoke(use, w / 120);
                    break;
                case FrameType.Reset when d.Length == 0:
                    after = () => ResetWanted?.Invoke();
                    break;
                case FrameType.Note when d.Length == 12:
                    var n = Protocol.Shorts(d);
                    after = () => { Pinched?.Invoke(Describe(n, Lang.Source)); Log?.Invoke(Describe(n, Lang.Current)); };
                    break;
                case FrameType.Stick when d.Length == 5 && d[0] < 2 && f.Seq > s.LastStick:
                    s.LastStick = f.Seq;
                    var p = Protocol.Shorts(d, 1);
                    engine.SetStick(d[0], p[0], p[1]);
                    break;
            }
        }
        after?.Invoke();
    }

    static string Describe(short[] n, string language) =>
        Lang.In(language, n[0] == 2 ? "捏合 双击 力度 {0:0.00}" : "捏合 单击 力度 {0:0.00}", n[1] / 1000.0)
        + (n[2] == 0 ? "" : Lang.In(language, "，第二下 {0} 毫秒 强度 {1:0.00} 相似 {2:0.00} 分 {3:0.0}", n[2], n[3] / 100.0, n[4] / 100.0, n[5] / 100.0));

    // Pairing, only while the user has it open: write [1][watch key][watch nonce][id][name],
    // read [1][pc key][pc nonce][proof]. The first watch to ask gets in and closes it.
    // 0xFF means pairing is not open.

    public byte[] ReadPair(string central)
    {
        lock (gate) return paired is { } p && p.Central == central ? p.Reply : [0xFF];
    }

    public void WritePair(string central, byte[] d)
    {
        const int nameAt = 1 + Protocol.PublicKeySize + Protocol.NonceSize + Protocol.IdSize;
        string name;
        lock (gate)
        {
            if (nowMs() >= pairingUntil || d.Length is < nameAt or > nameAt + 40 || d[0] != 1) return;
            var id = d[81..89];
            name = new string(Encoding.UTF8.GetString(d[nameAt..]).Where(c => !char.IsControl(c)).ToArray());
            if (name.Length == 0) name = "Apple Watch";
            byte[] key, reply;
            try
            {
                using var ecdh = ECDiffieHellman.Create(ECCurve.NamedCurves.nistP256);
                using var other = ECDiffieHellman.Create(new ECParameters
                {
                    Curve = ECCurve.NamedCurves.nistP256,
                    Q = new() { X = d[1..33], Y = d[33..65] },
                });
                var q = ecdh.ExportParameters(false).Q;
                var pcNonce = RandomNumberGenerator.GetBytes(Protocol.NonceSize);
                key = Protocol.PairKey(ecdh.DeriveRawSecretAgreement(other.PublicKey), d[65..81], pcNonce);
                reply = [1, .. q.X!, .. q.Y!, .. pcNonce, .. Protocol.Proof(key, "pc", id)];
            }
            // Windows reports an invalid public key as an unsupported platform.
            catch (Exception e) when (e is CryptographicException or PlatformNotSupportedException) { return; }
            store.Save(new(Convert.ToHexString(id), name, key));
            paired = (central, reply);
            pairingUntil = 0;
        }
        Log?.Invoke(Lang.T("已配对：{0}", name));
        Changed?.Invoke();
    }
}
