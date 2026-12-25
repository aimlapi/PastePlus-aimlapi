using System.Globalization;
using System.Threading.Channels;

namespace PastePlus.Sync;

/// <summary>
/// 实时剪贴板的引擎：管理名单、连接、配对和传输。界面层只调用这里的公开方法，并读取 <see cref="Events"/>。
///
/// 全部状态都只在 <see cref="Queue"/> 上读写，网络回调也投递到这条队列，所以不需要锁，也没有先后不定的问题。
/// 读写文件和大块加解密放在 <see cref="_files"/> 队列，不会堵住小消息。
/// </summary>
public sealed partial class SyncEngine
{
    /// <summary>数据目录里的状态文件。用过同步才会有它，应用据此决定启动时要不要打开引擎。</summary>
    public const string StateFileName = "sync-state.json";

    /// <summary>断线期间的复制，超过这个时间就不再补写。</summary>
    internal const double CatchUpWindow = 600;

    /// <summary>复制过的文件，其他设备在这段时间里随时可以来取。</summary>
    internal const double ContentLifetime = 24 * 3600;

    /// <summary>名单里一定有名字，这里只是兜底。</summary>
    private const string UnknownDevice = "PastePlus";

    private readonly Channel<SyncEvent> _events = Channel.CreateUnbounded<SyncEvent>();
    private readonly SyncQueue _files;
    private readonly string _instance = SyncBytes.RandomId();
    private readonly SyncTransport _transport;
    private readonly Dictionary<string, SyncPeer> _peers = new(StringComparer.Ordinal);
    private readonly Dictionary<int, SyncLink> _links = [];
    /// <summary>用户手动输入、还不知道对应哪台设备的地址。</summary>
    private readonly List<SyncEndpoint> _manualEndpoints = [];
    private readonly List<SyncIssue> _issues = [];

    private SyncRelayPolicy _policy;
    private SyncPreferences _preferences;
    private bool _isRunning;
    /// <summary>用户正看着设备列表，状态要更及时。</summary>
    private bool _isWatched;
    /// <summary>其他设备可以用来连接本机的地址，以及它们最近一次变化的时间。</summary>
    private IReadOnlyList<SyncEndpoint> _ownEndpoints = [];
    private long _ownEndpointsAt;
    private int _nextLinkNumber;
    private SyncDelayedAction? _housekeeping;
    private SyncDelayedAction? _pendingSave;
    private bool _hasFailedToSave;
    private SyncStatus? _lastStatus;
    private double? _lastCarrierNotice;
    private double? _lastCarrierSighting;
    private double _lastCleaning = SyncClock.Now;

    public SyncEngine(SyncConfiguration configuration)
    {
        Configuration = configuration;
        _preferences = configuration.Preferences;
        Vault = new SyncVault(configuration.Directory, configuration.Secrets, configuration.DeviceName, configuration.Host, SyncClock.WallMillis);
        _policy = new SyncRelayPolicy(Vault.Identity.Id, Vault.State.Latest, Vault.State.Seen);
        Queue = new SyncQueue(error => Log($"unexpected {error.GetType().Name}: {error.StackTrace}"));
        _files = new SyncQueue(error => Log($"unexpected {error.GetType().Name} on files: {error.StackTrace}"));
        _transport = new SyncTransport(this);
        // 还没有启动（用户关着同步）时，设置页也要能看到名单。
        Queue.Post(EmitStatus);
    }

    /// <summary>引擎发给界面层的事件，按发生的顺序排列。</summary>
    public ChannelReader<SyncEvent> Events => _events.Reader;

    internal SyncConfiguration Configuration { get; }
    internal SyncQueue Queue { get; }
    internal SyncVault Vault { get; }

    // MARK: 公开方法

    /// <summary>开始监听和拨号。没有加入同步空间时什么也不做。</summary>
    public void Start() => Queue.Post(StartNetwork);

    /// <summary>停止全部网络活动，保留名单和钥匙。等状态写完才返回，可以在退出应用时调用。</summary>
    public void Stop() => Queue.Invoke(() =>
    {
        StopNetwork(SyncRejection.Stopped);
        SaveNow();
        return true;
    });

    public void Update(SyncPreferences preferences) => Queue.Post(() =>
    {
        var isNews = _preferences.Receives != preferences.Receives;
        _preferences = preferences;
        if (isNews) BroadcastInfo();
    });

    /// <summary>在这台设备上新建同步空间。</summary>
    public void CreateSpace() => Queue.Post(() =>
    {
        if (!Vault.IsConfigured) Join(SyncSpaceKey.Create(), epoch: 1, [], []);
    });

    /// <summary>用恢复码加入。不在同一局域网时，还要用 <see cref="Connect"/> 给出另一台设备的地址。</summary>
    /// <exception cref="SyncCodeException">恢复码输入有误。</exception>
    public void JoinSpace(string recoveryCode)
    {
        var key = SyncSpaceKey.FromRecoveryCode(recoveryCode);
        Queue.Post(() =>
        {
            if (!Vault.IsConfigured) Join(key, epoch: 0, [], []);
        });
    }

    public Task<string?> RecoveryCodeAsync() => Queue.InvokeAsync(() => Vault.Space?.RecoveryCode);

    /// <summary>退出同步空间，忘掉名单和钥匙。其他设备之间的同步不受影响。</summary>
    public void LeaveSpace() => Queue.Post(() => ForgetSpace(SyncRejection.Left));

    /// <summary>手动添加地址，例如 Tailscale 地址。已知设备会连得更快，未知设备要已经在同一个空间里。</summary>
    public void Connect(SyncEndpoint endpoint) => Queue.Post(() =>
    {
        _manualEndpoints.Remove(endpoint);
        _manualEndpoints.Add(endpoint);
        DialManualEndpoints();
    });

    public void Rename(string deviceId, string name)
    {
        var cleaned = CleanName(name);
        if (cleaned.Length > 0) Edit(deviceId, device => device with { Name = cleaned, RenamedAt = SyncClock.WallMillis });
    }

    /// <summary>给设备换一种颜色，所有设备上都跟着变。</summary>
    public void SetColor(string deviceId, int color) => Edit(deviceId, device => device with { Color = color, ColoredAt = SyncClock.WallMillis });

    private void Edit(string deviceId, Func<SyncDeviceRecord, SyncDeviceRecord> change) => Queue.Post(() =>
    {
        var devices = Vault.State.Devices;
        if (deviceId == Vault.Identity.Id)
        {
            Vault.State.DescribeItselfAs(change(SelfRecord));
        }
        else if (devices.FindIndex(device => device.Id == deviceId) is >= 0 and var index)
        {
            devices[index] = change(devices[index]);
        }
        SaveSoon();
        BroadcastInfo();
        _transport.RefreshAdvertisement();
        EmitStatus();
    });

    /// <summary>设备列表正显示在屏幕上：马上问一遍各台设备还在不在，不在的试着连一次，之后也问得更勤。</summary>
    public void WatchConnections(bool isWatched) => Queue.Post(() =>
    {
        if (_isWatched == isWatched) return;
        _isWatched = isWatched;
        if (!isWatched || !_isRunning) return;
        foreach (var device in Vault.State.Devices.ToList())
        {
            var peer = Peer(device.Id);
            if (peer.Main is { } main) Probe(main, peer); else Dial(device.Id);
        }
        DialManualEndpoints();
    });

    /// <summary>移除设备并更换空间密钥。恢复码会随之改变。</summary>
    public void Remove(string deviceId) => Queue.Post(() => RotateKey(deviceId));

    /// <summary>系统刚唤醒，或者用户想立即重连。</summary>
    public void RefreshConnections() => Queue.Post(Reconnect);

    // MARK: 空间

    private void Join(SyncSpaceKey key, int epoch, IReadOnlyList<SyncDeviceRecord> devices, IReadOnlyList<string> removed)
    {
        var now = SyncClock.WallMillis;
        Vault.State.JoinedAt = now;
        Vault.State.Devices = [.. devices.Where(device => device.Id != Vault.Identity.Id)];
        Vault.State.Removed = [.. removed];
        _issues.RemoveAll(issue => issue is SyncIssue.Removed or SyncIssue.OutdatedCode);
        Vault.Adopt(key, epoch, now);
        SaveNow();
        if (_isRunning) _transport.RefreshAdvertisement(); else StartNetwork();
        DialEveryone();
        EmitStatus();
    }

    private void ForgetSpace(SyncRejection? telling)
    {
        StopNetwork(telling);
        Vault.Forget();
        _policy = new SyncRelayPolicy(Vault.Identity.Id, Vault.State.Latest);
        _manualEndpoints.Clear();
        _outgoing.Clear();
        (_currentArrival, _lastLocal) = (null, null);
        _issues.RemoveAll(issue => issue is not (SyncIssue.Removed or SyncIssue.OutdatedCode));
        SaveNow();
        EmitStatus();
    }

    private void RotateKey(string? removing)
    {
        if (!Vault.IsConfigured) return;
        Log($"changing key after epoch {Vault.State.Epoch}, removing {removing ?? "nobody"}");
        if (removing is not null) Drop(removing);
        Vault.Adopt(SyncSpaceKey.Create(), Vault.State.Epoch + 1, SyncClock.WallMillis);
        SaveNow();
        foreach (var link in MainLinks()) SendRekey(link);
        _transport.RefreshAdvertisement();
        DialEveryone();
        EmitStatus();
    }

    // MARK: 名单

    private SyncDeviceRecord SelfRecord => new(
        Vault.Identity.Id, Vault.State.Name, Vault.State.RenamedAt, SyncPlatform.Windows,
        Vault.Identity.PublicKey, Vault.State.JoinedAt, _ownEndpoints, _ownEndpointsAt, Vault.State.Color, Vault.State.ColoredAt);

    internal void NetworkDidChange()
    {
        if (!_isRunning) return;
        if (RefreshOwnEndpoints() && _ownEndpoints.Count > 0) Reconnect();
        EmitStatus();
    }

    /// <summary>端口就绪或网络变化后调用。返回地址有没有变。</summary>
    internal bool RefreshOwnEndpoints()
    {
        IReadOnlyList<string> hosts = !Configuration.SharesAddresses ? [] : Configuration.IsLoopbackOnly ? ["127.0.0.1"] : SyncAddress.LocalAddresses();
        IReadOnlyList<SyncEndpoint> endpoints = _transport.Port is { } port ? [.. hosts.Select(host => new SyncEndpoint(host, port))] : [];
        if (endpoints.SequenceEqual(_ownEndpoints)) return false;
        (_ownEndpoints, _ownEndpointsAt) = (endpoints, SyncClock.WallMillis);
        BroadcastInfo();
        return true;
    }

    private SyncDeviceRecord? Record(string id) => Vault.State.Devices.Find(device => device.Id == id);

    private string NameOf(string id) => Record(id)?.Name ?? UnknownDevice;

    private Dictionary<string, int> Colors() => SyncDeviceColor.Assign([SelfRecord, .. Vault.State.Devices]);

    private SyncConnection ConnectionTo(string id)
    {
        if (!_isRunning || !_peers.TryGetValue(id, out var peer)) return SyncConnection.Offline;
        var timing = Configuration.Timing;
        if (peer.Main is { } main)
        {
            // 问它没有回音，还不能算断线，但也别说还连着。线路慢时晚几秒很正常，所以多等一会儿再改口。
            var isInDoubt = main.HasBeenSilent(timing.Doubt * 2) && !peer.IsTransferring(timing.Probe);
            return isInDoubt ? SyncConnection.Connecting : SyncAddress.Route(main.RemoteHost ?? "");
        }
        if (peer.SaidGoodbye) return SyncConnection.Stopped;
        return SyncClock.Now - peer.LostAt < timing.Reconnecting ? SyncConnection.Connecting : SyncConnection.Offline;
    }

    internal SyncPeer Peer(string id)
    {
        if (!_peers.TryGetValue(id, out var peer)) _peers[id] = peer = new SyncPeer(id);
        return peer;
    }

    /// <summary>现在能用来传消息的全部连接。返回副本，边发边断开也没有关系。</summary>
    private List<SyncLink> MainLinks() => [.. _peers.Values.Select(peer => peer.Main).OfType<SyncLink>()];

    /// <summary>合并对方手里的名单。有变化就转告其他设备，没有变化就到此为止，所以不会来回传。</summary>
    private void Merge(IReadOnlyList<SyncDeviceRecord> devices, IReadOnlyList<string> removed, string from)
    {
        var state = Vault.State;
        List<string> joined = [];
        var hasChanged = false;
        foreach (var record in devices.Take(64).Where(record => record.IsValid))
        {
            var index = state.Devices.FindIndex(device => device.Id == record.Id);
            if (record.Id == Vault.Identity.Id)
            {
                // 在另一台设备上给本机改了名、换了颜色。
                var before = SelfRecord;
                var own = before.Merge(record, out _);
                state.DescribeItselfAs(own);
                hasChanged |= (own.Name, own.Color) != (before.Name, before.Color);
            }
            else if (index >= 0)
            {
                state.Devices[index] = state.Devices[index].Merge(record, out var isDifferent);
                hasChanged |= isDifferent;
            }
            else if (!state.Removed.Contains(record.Id))
            {
                state.Devices.Add(record);
                hasChanged = true;
                if (record.AddedAt > state.JoinedAt) joined.Add(record.Name);
                ScheduleDial(record.Id, 0);
            }
        }
        foreach (var id in removed.Take(256).Where(id => id != from && id != Vault.Identity.Id && !state.Removed.Contains(id)).ToList())
        {
            Drop(id);
            hasChanged = true;
        }
        if (SyncDeviceColor.Settle(SelfRecord, state.Devices) is { } settled)
        {
            state.DescribeItselfAs(settled);
            hasChanged = true;
        }
        foreach (var name in joined) Emit(new SyncEvent.Notice(SyncNoticeKind.DeviceJoined, name));
        if (!hasChanged) return;
        BroadcastInfo(except: from);
        SaveSoon();
        EmitStatus();
    }

    /// <summary>从名单里去掉一台设备。它还连着的话，告诉它一声。</summary>
    private void Drop(string id)
    {
        var state = Vault.State;
        if (!state.Removed.Contains(id)) state.Removed.Add(id);
        state.Devices.RemoveAll(device => device.Id == id);
        state.Reachable.Remove(id);
        state.LastSeen.Remove(id);
        if (_peers.Remove(id, out var peer))
        {
            if (peer.Main is { } link) Reject(link, SyncRejection.Removed);
            peer.Close();
        }
        foreach (var transfer in _transfers.Values.Where(transfer => transfer.PeerId == id).ToList()) Cancel(transfer);
        foreach (var offer in _offers.Where(offer => offer.Value.PeerId == id).Select(offer => offer.Key).ToList()) WithdrawOffer(offer);
        FailDeliveries(id);
    }

    // MARK: 存盘与状态

    private void SaveSoon(double delay = 1) => _pendingSave ??= Queue.PostDelayed(delay, SaveNow);

    private void SaveNow()
    {
        _pendingSave?.Cancel();
        _pendingSave = null;
        Vault.State.Latest = _policy.Latest;
        Vault.State.Seen = [.. _policy.Remembered];
        try
        {
            Vault.Save();
            _hasFailedToSave = false;
            Set(SyncIssue.CannotSave, isActive: false);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            // 内存里的仍然有效，这次运行期间照常同步。隔一会儿再试，直到存进去为止。
            // 第一次不行多半只是文件一时被占用（例如杀毒软件正在检查），第二次还不行才告诉用户。
            if (!_hasFailedToSave) Log($"cannot save: {error.GetType().Name}");
            Set(SyncIssue.CannotSave, isActive: _hasFailedToSave);
            _hasFailedToSave = true;
            SaveSoon(Configuration.Timing.Housekeeping);
        }
    }

    internal void Emit(SyncEvent value) => _events.Writer.TryWrite(value);

    internal void EmitStatus()
    {
        var colors = Colors();
        var status = new SyncStatus(
            Vault.IsConfigured, _isRunning, Vault.IsConfigured && Vault.State.Epoch == 0, Vault.Identity.Id, Vault.State.Name, colors[Vault.Identity.Id],
            [.. Vault.State.Devices.Select(Describe)], [.. _issues], _transport.Port, [.. _ownEndpoints.Select(endpoint => endpoint.Host)]);
        if (status.Equals(_lastStatus)) return;
        _lastStatus = status;
        Emit(new SyncEvent.StatusChanged(status));

        SyncDeviceStatus Describe(SyncDeviceRecord record) => new(
            record.Id, record.Name, colors[record.Id], record.Platform, ConnectionTo(record.Id),
            Vault.State.LastSeen.TryGetValue(record.Id, out var seen) ? DateTimeOffset.FromUnixTimeMilliseconds(seen) : null,
            _peers.GetValueOrDefault(record.Id)?.Direct ?? SyncDirectSupport.Unknown);
    }

    internal void Set(SyncIssue issue, bool isActive)
    {
        if (_issues.Contains(issue) == isActive) return;
        if (isActive) _issues.Add(issue); else _issues.Remove(issue);
        EmitStatus();
    }

    /// <summary>同一个提示一小时最多出现一次。</summary>
    private void NoticeCarrier()
    {
        var now = SyncClock.Now;
        var sighting = _lastCarrierSighting;
        _lastCarrierSighting = now;
        // 只见到一次多半是误会：用户也可能把刚才的内容又复制了一遍。
        if (sighting is not { } last || now - last >= 600) return;
        if (now - _lastCarrierNotice < 3600) return;
        _lastCarrierNotice = now;
        Emit(new SyncEvent.Notice(SyncNoticeKind.AnotherToolIsCarrying));
    }

    // MARK: 启停

    private void StartNetwork()
    {
        if (!Vault.IsConfigured || _isRunning)
        {
            EmitStatus();
            return;
        }
        _isRunning = true;
        _transport.Start();
        ScheduleHousekeeping();
        DiscardUnfinishedFiles();
        CleanReceivedFiles();
        DialEveryone();
        EmitStatus();
    }

    private void StopNetwork(SyncRejection? telling)
    {
        ClosePairing();
        if (!_isRunning) return;
        _isRunning = false;
        _housekeeping?.Cancel();
        _housekeeping = null;
        foreach (var transfer in _transfers.Values.ToList()) Cancel(transfer);
        CancelDeliveries();
        foreach (var id in _offers.Keys.ToList()) WithdrawOffer(id);
        foreach (var peer in _peers.Values)
        {
            if (telling is { } reason && peer.Main is { } link) Reject(link, reason);
            peer.Close();
        }
        _peers.Clear();
        foreach (var link in _links.Values.ToList()) link.CloseAfterSending();
        _transport.Stop();
        _ownEndpoints = [];
        EmitStatus();
    }

    /// <summary>测试用：现在还开着的连接数。</summary>
    internal int OpenLinkCount => Queue.Invoke(() => _links.Values.Count(link => !link.IsClosed));

    /// <summary>测试用：到现在为止拨出和接听过的连接数。</summary>
    internal int TotalLinkCount => Queue.Invoke(() => _nextLinkNumber);

    private int MakeLinkNumber() => ++_nextLinkNumber;

    private void ScheduleHousekeeping() => _housekeeping = Queue.PostDelayed(Configuration.Timing.Housekeeping, () =>
    {
        ScheduleHousekeeping();
        KeepHouse();
    });

    private void KeepHouse()
    {
        var now = SyncClock.Now;
        var timing = Configuration.Timing;
        var heartbeat = _isWatched ? Math.Min(timing.WatchedHeartbeat, timing.Heartbeat) : timing.Heartbeat;
        foreach (var peer in _peers.Values.ToList())
        {
            foreach (var link in peer.OpenLinks.ToList())
            {
                var idle = now - link.LastReceived;
                if (link.Purpose == SyncLinkPurpose.Bulk && link.IsInitiator && !IsBusy(link) && idle > timing.BulkIdle)
                {
                    link.Close();
                }
                else if (idle >= heartbeat && (link.Purpose == SyncLinkPurpose.Main || IsBusy(link)))
                {
                    Probe(link, peer);
                }
            }
            if (peer.Main?.HasBeenSilent(timing.Doubt) == true && !peer.IsTransferring(timing.Probe)) Dial(peer.Id);
        }
        // 一直没有数据进来时，也要让界面上的速度跟着降下来。
        foreach (var transfer in _transfers.Values.Where(item => item is { Status.Phase: SyncTransferPhase.Running, Draft.TransferSize: > 0 }))
        {
            Report(transfer, SyncTransferPhase.Running);
        }
        // 用恢复码加入后还没找到任何设备：附近有的话隔一会儿再试一次。
        if (Vault.State.Devices.Count == 0) _transport.EvaluateServices();
        ExpireOutgoing(now);
        SyncBuffer.Trim();
        if (now - _lastCleaning > 3600) CleanReceivedFiles();
        // 「正在连接」和「离线」的分界只看过了多久，没有别的事情会来提醒。
        EmitStatus();
    }

    /// <summary>
    /// 传大内容的连接上一直有数据时，不因为传消息的连接安静就当成离线。反过来不行：内容卡住了要换一条接着传。
    /// 中转线路挤满时，两次收到数据可能隔十几秒，所以多看一段时间。
    /// </summary>
    private void Probe(SyncLink link, SyncPeer peer)
    {
        var patience = Configuration.Timing.Probe;
        link.Probe(patience, () => peer.Main == link && peer.IsTransferring(patience * 2));
    }

    private void Log(string text) => Configuration.Log(text);

    internal static string CleanName(string name)
    {
        var cleaned = string.Concat(SyncBytes.WellFormed(name).Where(character => !char.IsControl(character)
            && char.GetUnicodeCategory(character) != UnicodeCategory.Format)).Trim();
        // 按看到的字数截断，和 macOS 版一致：不会把一个表情切成两半。
        var text = new StringInfo(cleaned);
        return text.LengthInTextElements <= 40 ? cleaned : text.SubstringByTextElements(0, 40);
    }
}

/// <summary>一台其他设备的连接状况。</summary>
internal sealed class SyncPeer(string id)
{
    public string Id { get; } = id;

    /// <summary>传消息的连接，最多一条。</summary>
    public SyncLink? Main { get; set; }

    /// <summary>专门传大内容的连接。</summary>
    public List<SyncLink> Bulk { get; } = [];

    public SyncDialAttempt? Attempt { get; set; }
    public SyncDelayedAction? Retry { get; set; }
    public double LostAt { get; set; } = SyncClock.Now;

    /// <summary>对方主动说了要停止同步，不用急着重连。</summary>
    public bool SaidGoodbye { get; set; }

    /// <summary>没有连接，或者现有的连接问了还没有回音。</summary>
    public bool NeedsDial => Main?.IsAwaitingPong ?? true;

    public SyncDirectSupport Direct { get; set; }

    /// <summary>它断开的时候取消的，等连上再告诉它。</summary>
    public List<SyncTimestamp> Cancelled { get; } = [];

    /// <summary>自动发现得到的位置，按服务名区分。</summary>
    public Dictionary<string, IReadOnlyList<SyncEndpoint>> Services { get; set; } = [];

    public IEnumerable<SyncLink> OpenLinks => Main is null ? Bulk : [Main, .. Bulk];

    /// <summary>传大内容的连接最近收到过数据：对方还在，传消息的连接没有回音只是因为线路太挤。</summary>
    public bool IsTransferring(double seconds) => Bulk.Exists(link => SyncClock.Now - link.LastReceived < seconds);

    public void Close()
    {
        Attempt?.Cancel();
        Attempt = null;
        Retry?.Cancel();
        Retry = null;
        var open = OpenLinks.ToList();
        Main = null;
        Bulk.Clear();
        foreach (var link in open)
        {
            link.IsRegistered = false;
            link.CloseAfterSending();
        }
    }
}
