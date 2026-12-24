using System.Buffers.Binary;
using System.Collections.Immutable;
using System.Net;
using System.Net.Sockets;
using System.Runtime.CompilerServices;
using PastePlus.Sync;

namespace PastePlus.Tests;

/// <summary>一次测试用到的全部设备、线路和临时文件，用完一起清理。等不到结果时，把各台设备的日志一起报出来。</summary>
internal sealed class SyncTestBench : IDisposable
{
    private readonly TestData.TempDirectory _directory = new();
    private readonly List<IDisposable> _items = [];
    private readonly List<string> _log = [];
    private readonly double _start = SyncClock.Now;

    public string NewFolder(string name = "")
    {
        var path = _directory.File(Guid.NewGuid().ToString("N") + name);
        Directory.CreateDirectory(path);
        return path;
    }

    public SyncTestDevice Device(string name, Func<SyncConfiguration, SyncConfiguration>? adjust = null, SyncTestDevice? copyOf = null)
    {
        var device = new SyncTestDevice(this, name, NewFolder(), adjust ?? (configuration => configuration), copyOf);
        _items.Add(device);
        return device;
    }

    public SyncDesktop Desktop(string name, ISyncSecretStore? secrets = null, bool sharesAddresses = true)
    {
        var desktop = new SyncDesktop(this, name, secrets, sharesAddresses);
        _items.Add(desktop);
        return desktop;
    }

    public SyncTestCable Cable(SyncEndpoint target)
    {
        var cable = new SyncTestCable(target);
        _items.Add(cable);
        return cable;
    }

    /// <summary>用恢复码把几台设备连成一个空间。</summary>
    public async Task<SyncTestDevice[]> SpaceAsync(string[] names, Func<SyncConfiguration, SyncConfiguration>? adjust = null)
    {
        var devices = names.Select(name => Device(name, adjust)).ToArray();
        await devices[0].CreateSpaceAsync();
        foreach (var device in devices.Skip(1)) device.Join(devices[0], devices[0].Endpoint);
        await ConnectedAsync(devices);
        return devices;
    }

    /// <summary>两台设备之间夹一条可以剪断的线路，没有别的路可走。</summary>
    public async Task<(SyncTestDevice A, SyncTestDevice B, SyncTestCable Cable)> CabledPairAsync(Func<SyncConfiguration, SyncConfiguration>? adjust = null)
    {
        var (a, b) = (Device("甲", Adjust), Device("乙", Adjust));
        await a.CreateSpaceAsync();
        var cable = Cable(a.Endpoint);
        b.Join(a, cable.Endpoint);
        await ConnectedAsync(a, b);
        return (a, b, cable);

        SyncConfiguration Adjust(SyncConfiguration configuration) => Isolated(adjust?.Invoke(configuration) ?? configuration);
    }

    /// <summary>不告诉其他设备自己的地址。</summary>
    public static SyncConfiguration Isolated(SyncConfiguration configuration) => configuration with { SharesAddresses = false };

    public Task ConnectedAsync(params SyncTestDevice[] devices) => UntilAsync(
        $"{string.Join('、', devices.Select(device => device.Name))} 互相连上",
        () => devices.All(a => devices.All(b => a == b || a.IsConnectedTo(b))));

    /// <summary>刚连上时可能同时拨通了两条，等到每两台之间只剩一条，并且不再变化。</summary>
    public Task SettledAsync(params SyncTestDevice[] devices)
    {
        var since = SyncClock.Now;
        return UntilAsync("每两台之间只留一条连接", () =>
        {
            if (devices.Any(device => device.Engine.OpenLinkCount != devices.Length - 1)) since = SyncClock.Now;
            return SyncClock.Now - since > 0.3;
        });
    }

    public async Task UntilAsync(string what, Func<bool> condition, double within = 15, [CallerLineNumber] int line = 0)
    {
        var deadline = SyncClock.Now + within;
        while (!condition())
        {
            if (SyncClock.Now > deadline) Assert.Fail($"第 {line} 行等不到：{what}\n{Recent()}");
            await Task.Delay(2);
        }
    }

    public void Log(string line)
    {
        lock (_log) _log.Add($"{SyncClock.Now - _start,8:F3} {line}");
    }

    public int Count(string text)
    {
        lock (_log) return _log.Count(line => line.Contains(text, StringComparison.Ordinal));
    }

    private string Recent()
    {
        lock (_log) return string.Join('\n', _log.TakeLast(300));
    }

    public void Dispose()
    {
        foreach (var item in _items) item.Dispose();
        _directory.Dispose();
    }
}

/// <summary>测试用的密钥存放处。</summary>
internal sealed class SyncMemorySecrets : ISyncSecretStore
{
    private volatile byte[]? _data;
    private volatile bool _isReadOnly;

    /// <summary>像磁盘写满时一样，读得出来但存不进去。</summary>
    public bool IsReadOnly { get => _isReadOnly; set => _isReadOnly = value; }

    public byte[]? Read() => _data;
    public void Write(byte[] data) => _data = _isReadOnly ? throw new IOException("存不进去") : data;
}

/// <summary>一台「设备」：真实的引擎加一块假剪贴板，设备之间走本机回环的真实连接。</summary>
internal sealed class SyncTestDevice : IDisposable
{
    /// <param name="Clipboard">假剪贴板现在的内容指纹。</param>
    public sealed record Snapshot(
        SyncStatus Status, SyncPairingState Pairing, string? Clipboard,
        ImmutableList<SyncIncomingClip> Received, ImmutableList<SyncEvent.Offered> Offers, ImmutableList<SyncTimestamp> Withdrawn,
        ImmutableList<SyncTransferStatus> Transfers, ImmutableList<SyncDeliveryStatus> Deliveries, ImmutableList<SyncEvent.Notice> Notices, IReadOnlyList<SyncNearbyDevice> Nearby)
    {
        public static readonly Snapshot Empty = new(SyncStatus.Empty, new SyncPairingState.Idle(), null, [], [], [], [], [], [], []);

        /// <summary>名单里叫这个名字的设备。</summary>
        public SyncDeviceStatus? Device(string name) => Status.Devices.FirstOrDefault(device => device.Name == name);
    }

    private readonly SyncTestBench _bench;
    private readonly Lock _lock = new();
    private CancellationTokenSource _reading = new();
    private Snapshot _now = Snapshot.Empty;

    public SyncTestDevice(
        SyncTestBench bench, string name, string directory, Func<SyncConfiguration, SyncConfiguration> adjust, SyncTestDevice? copyOf)
    {
        (_bench, Name) = (bench, name);
        if (copyOf is not null)
        {
            File.Copy(Path.Combine(copyOf.Configuration.Directory, "sync-state.json"), Path.Combine(directory, "sync-state.json"));
            Secrets.Write(copyOf.Secrets.Read()!);
        }
        Configuration = adjust(new SyncConfiguration
        {
            Directory = directory,
            Secrets = Secrets,
            DeviceName = name,
            Host = copyOf?.Configuration.Host ?? name,
            Log = line => bench.Log($"{name}  {line}"),
            Port = 0,
            IsLoopbackOnly = true,
            IsOnClipboard = fingerprint => Task.FromResult(Now.Clipboard == fingerprint),
            // 等回音的时间太短的话，构建机器一忙就会误判成断线。
            Timing = new SyncTiming { Heartbeat = 0.6, Probe = 2, Housekeeping = 0.1, Retry = [(double.PositiveInfinity, 0.15)], Reconnecting = 0.5 },
        });
        Engine = Open();
    }

    public string Name { get; }
    public SyncConfiguration Configuration { get; }
    public SyncMemorySecrets Secrets { get; } = new();
    public SyncEngine Engine { get; private set; }

    public Snapshot Now => Volatile.Read(ref _now);
    public SyncStatus Status => Now.Status;
    public string Id => Status.DeviceId;
    public SyncEndpoint Endpoint => new("127.0.0.1", (ushort)(Status.Port ?? 0));
    public string? RecoveryCode => Engine.RecoveryCodeAsync().GetAwaiter().GetResult();

    /// <summary>存盘的名单里已经有这段文字。</summary>
    public bool HasSaved(string text)
    {
        try
        {
            // 不妨碍引擎同时替换这个文件。
            using var file = new FileStream(
                Path.Combine(Configuration.Directory, "sync-state.json"), FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            using var reader = new StreamReader(file);
            return reader.ReadToEnd().Contains(text, StringComparison.Ordinal);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            return false;
        }
    }

    public bool IsConnectedTo(SyncTestDevice other) =>
        Status.Devices.Any(device => device.Id == other.Id && device.IsConnected);

    private SyncEngine Open()
    {
        var engine = new SyncEngine(Configuration);
        _reading = new CancellationTokenSource();
        _ = ReadAsync(engine, _reading.Token);
        return engine;
    }

    private async Task ReadAsync(SyncEngine engine, CancellationToken token)
    {
        await foreach (var change in engine.Events.ReadAllAsync(token))
        {
            // 和真实的应用一样：写入前再问一声。
            var isCurrent = change is SyncEvent.ClipReceived received && await engine.IsCurrentAsync(received.Clip.Id);
            Update(now => change switch
            {
                SyncEvent.StatusChanged(var status) => now with { Status = status },
                SyncEvent.Notice notice => now with { Notices = now.Notices.Add(notice) },
                SyncEvent.PairingChanged(var state) => now with { Pairing = state },
                SyncEvent.Offered offer => now with { Offers = now.Offers.Add(offer) },
                SyncEvent.OfferWithdrawn(var id) => now with { Withdrawn = now.Withdrawn.Add(id) },
                SyncEvent.TransferChanged(var transfer) => now with { Transfers = now.Transfers.Add(transfer) },
                SyncEvent.DeliveryChanged(var delivery) => now with { Deliveries = now.Deliveries.Add(delivery) },
                SyncEvent.NearbyChanged(var devices) => now with { Nearby = devices },
                SyncEvent.ClipReceived(var clip) => now with { Received = now.Received.Add(clip), Clipboard = isCurrent ? clip.Fingerprint : now.Clipboard },
                _ => now,
            });
        }
    }

    private void Update(Func<Snapshot, Snapshot> change)
    {
        lock (_lock) Volatile.Write(ref _now, change(_now));
    }

    public Task StartAsync()
    {
        Engine.Start();
        // 刚打开时还没收到状态，不能把空状态当成「没有加入同步」。
        return Until("开始监听", now => now.Status.DeviceId.Length > 0 && (!now.Status.IsConfigured || now.Status.Port is not null));
    }

    public Task CreateSpaceAsync()
    {
        Engine.Start();
        Engine.CreateSpace();
        return Until("建好同步空间", now => now.Status is { IsConfigured: true, Port: not null });
    }

    public void Join(SyncTestDevice host, SyncEndpoint endpoint)
    {
        Engine.JoinSpace(host.RecoveryCode!);
        Engine.Connect(endpoint);
    }

    /// <summary>彻底退出再打开，状态从磁盘和密码库里恢复。</summary>
    public Task RestartAsync()
    {
        Engine.Stop();
        _reading.Cancel();
        Update(now => Snapshot.Empty with { Clipboard = now.Clipboard });
        Engine = Open();
        return StartAsync();
    }

    /// <summary>现在没有人用的端口。重启后端口不变，和真实的应用一样。</summary>
    public static ushort FreePort()
    {
        using var socket = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp);
        socket.Bind(new IPEndPoint(IPAddress.Loopback, 0));
        return (ushort)((IPEndPoint)socket.LocalEndPoint!).Port;
    }

    /// <summary>剪贴板换上了一份没有交给引擎的内容，例如从历史粘贴。</summary>
    public void Put(string fingerprint) => Update(now => now with { Clipboard = fingerprint });

    /// <summary>在这台设备上复制。返回内容指纹。</summary>
    public async Task<string> CopyAsync(SyncClipContent content, SyncPresence presence = SyncPresence.Acting) =>
        (await CaptureAsync(content, presence)).Fingerprint;

    /// <summary>这台设备的剪贴板上出现了新内容：用户复制的，或者别的工具搬来的。</summary>
    /// <param name="after">当作过了这么多秒才出现。防循环规则按时间判断，测试不能真的等。</param>
    public async Task<(string Fingerprint, SyncPublication Publication)> CaptureAsync(
        SyncClipContent content, SyncPresence presence = SyncPresence.Acting, double after = 0)
    {
        var clip = SyncLocalClip.Prepare(content, presence, SyncClock.Now + after, "测试应用", image => SyncFingerprint.Pixels(30, 20, image.Data))!;
        Put(clip.Fingerprint);
        var publication = await Engine.PublishAsync(clip);
        // 先后按毫秒比较。真实的人不可能在一毫秒内换一台电脑再复制一次。
        await Task.Delay(2);
        return (clip.Fingerprint, publication);
    }

    /// <summary>从历史里选一份内容，指定发给另一台设备。本机的剪贴板不变。</summary>
    /// <param name="prepared">读完文件清单、发送之前要做的事。</param>
    public Guid Deliver(SyncClipContent content, SyncTestDevice other, Action<SyncLocalClip>? prepared = null)
    {
        var clip = SyncLocalClip.Prepare(content, SyncPresence.Acting, SyncClock.Now, "测试应用", image => SyncFingerprint.Pixels(30, 20, image.Data))!;
        prepared?.Invoke(clip);
        var token = Guid.NewGuid();
        Engine.Deliver(clip, other.Id, token);
        return token;
    }

    public Task<string> CopyAsync(string text) => CopyAsync(new SyncClipContent { Kind = SyncClipKind.Text, Text = text });

    public Task<string> CopyFilesAsync(params string[] files) => CopyAsync(new SyncClipContent { Kind = SyncClipKind.Files, Files = files });

    /// <summary>等到条件成立，太久就报错。</summary>
    public Task Until(string what, Func<Snapshot, bool> condition, double within = 15, [CallerLineNumber] int line = 0) =>
        _bench.UntilAsync($"{Name}：{what}", () => condition(Now), within, line);

    public Task ReceivedAsync(string fingerprint, double within = 15, [CallerLineNumber] int line = 0) =>
        Until("收到内容", now => now.Clipboard == fingerprint, within, line);

    public void Dispose()
    {
        Engine.Stop();
        _reading.Cancel();
    }
}

/// <summary>直接按协议收发的一方，可以在任何一步不守规矩。</summary>
internal sealed class SyncRawPeer : IDisposable
{
    private readonly Socket _socket = new(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp);
    private SyncHandshake.Session _session = null!;

    public required SyncDeviceIdentity Identity { get; init; }
    public byte[] Transcript => _session.Transcript;

    /// <summary>给出钥匙就作为已经加入的设备连接，否则请求配对。</summary>
    public static async Task<SyncRawPeer> ConnectAsync(SyncEndpoint endpoint, SyncSpaceKey? key = null, SyncDeviceIdentity? identity = null)
    {
        var peer = new SyncRawPeer { Identity = identity ?? SyncDeviceIdentity.Create() };
        await peer._socket.ConnectAsync(IPAddress.Parse(endpoint.Host), endpoint.Port);
        var handshake = new SyncHandshake(initiator: true, key?.LinkKeys, peer.Identity.PrivateKey);
        await peer.TransmitAsync([.. key is null ? "PPP1"u8 : "PPL1"u8, .. handshake.Write()]);
        handshake.Read(await peer.FrameAsync() ?? throw new SyncException(SyncError.Closed));
        await peer.TransmitAsync(handshake.Write());
        peer._session = handshake.Finish();
        return peer;
    }

    public Task SendAsync(SyncPairingMessage message) =>
        TransmitAsync(_session.Sending.Seal([6, .. SyncJson.Encode(message, SyncJson.Wire.SyncPairingMessage)]));

    public Task SendAsync(SyncMessage message, SyncSpaceKey key)
    {
        var (meta, body) = message.Encode();
        return SendAsync(meta, body, key);
    }

    public Task SendAsync(byte[] meta, byte[] body, SyncSpaceKey key)
    {
        return TransmitAsync(_session.Sending.Seal([1, .. SyncEnvelope.Seal(SyncEnvelopeHeader.Create(key.KeyId, Identity.Id), meta, body, key.EnvelopeKey)]));
    }

    /// <summary>把收到的都丢掉，直到对方断开。</summary>
    public async Task UntilClosedAsync()
    {
        while (await FrameAsync() is not null) { }
    }

    /// <summary>对方断开时返回 null。</summary>
    public async Task<SyncPairingMessage?> ReceiveAsync() =>
        await FrameAsync() is { } frame ? SyncJson.Decode(_session.Receiving.Open(frame).AsSpan(1), SyncJson.Wire.SyncPairingMessage) : null;

    private async Task TransmitAsync(byte[] data)
    {
        var length = new byte[4];
        BinaryPrimitives.WriteInt32BigEndian(length, data.Length);
        await _socket.SendAsync((byte[])[.. length, .. data]);
    }

    private async Task<byte[]?> FrameAsync() =>
        await TakeAsync(4) is { } head ? await TakeAsync(BinaryPrimitives.ReadInt32BigEndian(head)) : null;

    private async Task<byte[]?> TakeAsync(int count)
    {
        var output = new byte[count];
        try
        {
            for (var filled = 0; filled < count;)
            {
                var got = await _socket.ReceiveAsync(output.AsMemory(filled));
                if (got == 0) return null;
                filled += got;
            }
            return output;
        }
        catch (SocketException)
        {
            return null;
        }
    }

    public void Dispose() => _socket.Dispose();
}
