using System.Globalization;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Text;

namespace PastePlus.Sync;

/// <summary>
/// 监听端口、局域网广播与发现、网络变化。只在引擎的队列上使用。
///
/// 广播里只有每小时变化一次的标签，自己的设备才认得出；打开配对窗口时才加上设备名。
/// 发现只用来得到地址，是不是自己的设备由握手决定。
/// </summary>
internal sealed class SyncTransport(SyncEngine engine)
{
    private const string VersionKey = "v";
    private const string SpaceKey = "s";
    private const string DeviceKey = "d";
    private const string PlatformKey = "o";
    private const string PairingNameKey = "p";

    /// <summary>本机用过的广播名字，都是随机的，不包含设备信息。</summary>
    private readonly HashSet<string> _ownNames = new(StringComparer.Ordinal);
    private readonly Dictionary<string, double> _lastUnknownDial = new(StringComparer.Ordinal);
    private Dictionary<string, SyncService> _services = new(StringComparer.Ordinal);
    private IReadOnlyList<SyncNearbyDevice> _nearby = [];
    private Socket? _listener;
    /// <summary>正在广播的内容；没有在广播时是 null。</summary>
    private (ushort Port, Dictionary<string, string> Text)? _advertised;
    private SyncDelayedAction? _hourly;
    private SyncDelayedAction? _confirming;
    private bool _isActive;
    private bool _isBrowsing;
    private bool _isBrowsingForPairing;

    public ushort? Port { get; private set; }

    private ISyncDiscovery? Discovery => engine.Configuration.IsLoopbackOnly && !engine.Configuration.DiscoversOnLoopback ? null : engine.Configuration.Discovery;

    public void Start()
    {
        _isActive = true;
        Listen(engine.Configuration.Port);
        UpdateBrowser();
        NetworkChange.NetworkAddressChanged += OnNetworkChanged;
        ScheduleHourly();
    }

    public void Stop()
    {
        _isActive = false;
        NetworkChange.NetworkAddressChanged -= OnNetworkChanged;
        _hourly?.Cancel();
        _hourly = null;
        CloseListener();
        _advertised = null;
        Discovery?.StopAdvertising();
        UpdateBrowser();
    }

    private void OnNetworkChanged(object? sender, EventArgs e) => engine.Queue.Post(engine.NetworkDidChange);

    /// <summary>标签每小时换一次，整点过后更新广播。</summary>
    private void ScheduleHourly()
    {
        var untilNextHour = 3600 - DateTimeOffset.UtcNow.ToUnixTimeSeconds() % 3600;
        _hourly = engine.Queue.PostDelayed(untilNextHour + 1, () =>
        {
            RefreshAdvertisement();
            ScheduleHourly();
        });
    }

    /// <summary>还没加入同步的设备，也要能找到正在等待配对的设备。</summary>
    public void BrowseForPairing(bool isEnabled)
    {
        _isBrowsingForPairing = isEnabled;
        UpdateBrowser();
        PublishNearby();
        _confirming?.Cancel();
        if (isEnabled) ConfirmNearby();
    }

    /// <summary>系统不会通知哪台设备已经关掉配对窗口，列表显示着的时候要一直确认。</summary>
    private void ConfirmNearby() => _confirming = engine.Queue.PostDelayed(engine.Configuration.Timing.Housekeeping, () =>
    {
        Discovery?.Confirm();
        ConfirmNearby();
    });

    /// <summary>本机的地址变了，或者刚从睡眠中醒来。系统没有说明之前开始的广播和寻找这时还有没有效，所以重新开始。</summary>
    public void RestartDiscovery()
    {
        if (_isBrowsing) Discovery?.StopBrowsing();
        (_isBrowsing, _advertised) = (false, null);
        UpdateBrowser();
        RefreshAdvertisement();
    }

    // MARK: 监听

    private void Listen(ushort requested, int attempt = 1)
    {
        if (!_isActive || _listener is not null) return;
        Socket? socket = null;
        try
        {
            socket = Bind(requested);
            socket.Listen(16);
        }
        catch (SocketException)
        {
            socket?.Dispose();
            if (requested != 0 && attempt < 10)
            {
                // 刚关掉同步又打开时，系统还没来得及收回端口，等一会儿再试。
                engine.Queue.PostDelayed(0.25, () => Listen(requested, attempt + 1));
            }
            else if (requested != 0)
            {
                // 端口一直被别的程序占着，让系统分配一个。对方靠自动发现和交换地址得知新端口。
                Listen(0);
            }
            else
            {
                engine.Set(SyncIssue.CannotListen, isActive: true);
                engine.Queue.PostDelayed(5, () => Listen(engine.Configuration.Port));
            }
            return;
        }
        _listener = socket;
        Port = (ushort)((IPEndPoint)socket.LocalEndPoint!).Port;
        _ = AcceptAsync(socket);
        engine.Set(SyncIssue.CannotListen, isActive: false);
        engine.RefreshOwnEndpoints();
        RefreshAdvertisement();
        engine.EmitStatus();
    }

    private Socket Bind(ushort port)
    {
        if (engine.Configuration.IsLoopbackOnly) return Bind(IPAddress.Loopback, port);
        try
        {
            return Bind(IPAddress.IPv6Any, port);
        }
        catch (SocketException error) when (error.SocketErrorCode is SocketError.AddressFamilyNotSupported or SocketError.AddressNotAvailable)
        {
            // 用户关掉了 IPv6。
            return Bind(IPAddress.Any, port);
        }
    }

    private static Socket Bind(IPAddress address, ushort port)
    {
        var socket = new Socket(address.AddressFamily, SocketType.Stream, ProtocolType.Tcp);
        try
        {
            // 同一个端口同时接听 IPv4 和 IPv6。
            if (address.AddressFamily == AddressFamily.InterNetworkV6) socket.DualMode = true;
            socket.Bind(new IPEndPoint(address, port));
            return socket;
        }
        catch
        {
            socket.Dispose();
            throw;
        }
    }

    private async Task AcceptAsync(Socket listener)
    {
        while (true)
        {
            Socket accepted;
            try
            {
                accepted = await listener.AcceptAsync().ConfigureAwait(false);
            }
            catch (ObjectDisposedException)
            {
                return;
            }
            catch (SocketException error) when (error.SocketErrorCode is SocketError.ConnectionReset or SocketError.ConnectionAborted)
            {
                // 对方刚拨通就断开了，继续等下一个。
                continue;
            }
            catch (SocketException)
            {
                engine.Queue.Post(() =>
                {
                    if (_listener != listener) return;
                    CloseListener();
                    engine.Queue.PostDelayed(1, () => Listen(engine.Configuration.Port));
                });
                return;
            }
            engine.Queue.Post(() =>
            {
                if (_listener == listener) engine.Accept(accepted); else accepted.Dispose();
            });
        }
    }

    private void CloseListener()
    {
        _listener?.Dispose();
        (_listener, Port) = (null, null);
    }

    private static long Hour => DateTimeOffset.UtcNow.ToUnixTimeSeconds() / 3600;

    /// <summary>更新广播。内容一变就换一个新名字：Windows 只通知新出现的名字，不通知内容的变化；别人也更难靠名字长期跟踪。</summary>
    public void RefreshAdvertisement()
    {
        if (Discovery is not { } discovery || Port is not { } port || engine.Vault.Space is not { } space) return;
        var text = new Dictionary<string, string>
        {
            [VersionKey] = SyncProtocol.Version.ToString(CultureInfo.InvariantCulture),
            [SpaceKey] = space.LanTag(Hour),
            [DeviceKey] = space.LanTag(Hour, engine.Vault.Identity.Id),
        };
        if (engine.AcceptsPairing)
        {
            // 写成十六进制：各个系统对广播里中文的处理不一样。
            text[PairingNameKey] = Convert.ToHexStringLower(Encoding.UTF8.GetBytes(Fit(engine.Vault.State.Name, 120)));
            text[PlatformKey] = SyncPlatform.Windows.Value;
        }
        var isUnchanged = _advertised is { } current && current.Port == port && current.Text.Count == text.Count
            && text.All(pair => current.Text.GetValueOrDefault(pair.Key) == pair.Value);
        if (!isUnchanged)
        {
            var name = "pp-" + SyncBytes.RandomId()[..8];
            _ownNames.Add(name);
            _advertised = (port, text);
            discovery.Advertise(name, port, text);
        }
        EvaluateServices();
    }

    private static string Fit(string text, int bytes)
    {
        while (Encoding.UTF8.GetByteCount(text) > bytes) text = text[..^(char.IsLowSurrogate(text[^1]) ? 2 : 1)];
        return text;
    }

    private static string? ReadName(SyncService service)
    {
        try
        {
            return service.Text.GetValueOrDefault(PairingNameKey) is { Length: > 0 } hex ? Encoding.UTF8.GetString(Convert.FromHexString(hex)) : null;
        }
        catch (FormatException)
        {
            return null;
        }
    }

    // MARK: 发现

    private void UpdateBrowser()
    {
        var isWanted = Discovery is not null && (_isActive || _isBrowsingForPairing);
        if (isWanted == _isBrowsing) return;
        _isBrowsing = isWanted;
        if (isWanted)
        {
            Discovery!.Browse(services => engine.Queue.Post(() => DidFind(services)));
        }
        else
        {
            Discovery?.StopBrowsing();
            _services.Clear();
        }
    }

    private void DidFind(IReadOnlyList<SyncService> services)
    {
        if (!_isBrowsing) return;
        _services = services.Where(service => !_ownNames.Contains(service.Name)).ToDictionary(service => service.Name, StringComparer.Ordinal);
        EvaluateServices();
    }

    /// <summary>从广播里认出自己的设备。前后各留一小时，容忍两台电脑的时钟误差。</summary>
    public void EvaluateServices()
    {
        PublishNearby();
        if (!_isActive || engine.Vault.Space is not { } space) return;
        long[] hours = [Hour, Hour - 1, Hour + 1];
        var spaceTags = hours.Select(hour => space.LanTag(hour)).ToHashSet(StringComparer.Ordinal);
        var tags = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var device in engine.Vault.State.Devices)
        {
            foreach (var hour in hours) tags[space.LanTag(hour, device.Id)] = device.Id;
        }
        var located = new Dictionary<string, Dictionary<string, IReadOnlyList<SyncEndpoint>>>(StringComparer.Ordinal);
        foreach (var service in _services.Values)
        {
            if (service.Text.GetValueOrDefault(DeviceKey) is { } deviceTag && tags.TryGetValue(deviceTag, out var id))
            {
                if (!located.TryGetValue(id, out var places)) located[id] = places = new(StringComparer.Ordinal);
                places[service.Name] = service.Endpoints;
            }
            else if (service.Text.GetValueOrDefault(SpaceKey) is { } spaceTag && spaceTags.Contains(spaceTag))
            {
                // 用恢复码加入的新设备，名单里还没有它。
                var now = SyncClock.Now;
                if (_lastUnknownDial.TryGetValue(service.Name, out var last) && now - last <= 30) continue;
                _lastUnknownDial[service.Name] = now;
                engine.DialUnknown(service.Endpoints);
            }
        }
        foreach (var device in engine.Vault.State.Devices)
        {
            var peer = engine.Peer(device.Id);
            var services = located.GetValueOrDefault(device.Id) ?? [];
            var isNew = services.Any(service => !peer.Services.TryGetValue(service.Key, out var known) || !known.SequenceEqual(service.Value));
            peer.Services = services;
            if (!isNew) continue;
            peer.SaidGoodbye = false;
            // 正在拨的可能都是换网络之前的地址，不等它们一个个超时。
            peer.Attempt?.Cancel();
            peer.Attempt = null;
            engine.Dial(device.Id);
        }
    }

    private void PublishNearby()
    {
        IReadOnlyList<SyncNearbyDevice> found = !_isBrowsingForPairing ? [] :
        [
            .. _services.Values
                .Where(service => ReadName(service) is not null)
                .Select(service => new SyncNearbyDevice(
                    service.Name, SyncEngine.CleanName(ReadName(service)!),
                    service.Text.GetValueOrDefault(PlatformKey) is { } platform ? new SyncPlatform(platform) : SyncPlatform.Mac))
                .OrderBy(device => device.Name, StringComparer.Ordinal).ThenBy(device => device.Id, StringComparer.Ordinal),
        ];
        if (found.SequenceEqual(_nearby)) return;
        _nearby = found;
        engine.Emit(new SyncEvent.NearbyChanged(found));
    }

    public IReadOnlyList<SyncEndpoint> EndpointsOfNearby(string id) => _services.TryGetValue(id, out var service) ? service.Endpoints : [];
}
