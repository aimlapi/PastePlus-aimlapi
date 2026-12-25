using PastePlus.Core.Diagnostics;
using PastePlus.Core.Models;
using PastePlus.Core.Platform;
using PastePlus.Core.Records;
using PastePlus.Core.Settings;
using PastePlus.Sync;

namespace PastePlus.Core.Services;

/// <summary>
/// 把同步引擎接到应用上：剪贴板、历史、设置页和屏幕角落的提示都通过它。对应 mac 的 SyncController。
/// 没有开始同步的用户不会创建引擎：不读密钥、不监听端口，也不会引出防火墙的询问。
/// </summary>
/// <remarks>在界面线程上创建，全部成员也只在界面线程上使用。</remarks>
public sealed class SyncController
{
    /// <summary>剪贴板上现在这份内容。</summary>
    private sealed record Current(string Fingerprint, uint Sequence, bool IsFormatted);

    /// <summary>最近一次剪贴板变化的那一刻。读内容要等几十毫秒以后，那时再看人在做什么就晚了。</summary>
    private sealed record Change(uint Sequence, double At, SyncPresence Presence);

    /// <summary>PastePlus 最近一次自己写进剪贴板的内容。从历史粘贴之类的不会发给其他设备，但别的工具照样会搬过去。</summary>
    private sealed record Written(ClipboardPayload Payload, uint Sequence);

    private readonly SettingsService _settings;
    private readonly HistoryService _history;
    private readonly ISyncClipboard _clipboard;
    private readonly ISyncPlatform _platform;
    private readonly string _directory;
    private readonly Func<string, SyncConfiguration> _configure;
    private readonly SynchronizationContext _ui;
    private readonly int _uiThread = Environment.CurrentManagedThreadId;

    private SyncEngine? _engine;
    private Task<SyncEngine>? _opening;
    private bool _isShutDown;
    private Current? _current;
    private Change? _change;
    private Written? _written;
    private Task _sharing = Task.CompletedTask;
    private int _shareNumber;
    private int _publishedNumber;
    private Task _recording = Task.CompletedTask;
    /// <summary>正在接收的内容，包括刚开始、还没在历史里占位的。</summary>
    private readonly Dictionary<SyncTimestamp, IncomingTransfer> _receiving = [];
    private readonly List<IncomingTransfer> _incoming = [];
    private readonly Dictionary<string, double> _lastPulses = [];
    private bool _isWatched;

    /// <param name="directory">状态文件和收到的文件放在这里。</param>
    /// <param name="configure">给出设备名、密钥保存处等系统相关的配置，在后台线程上调用。</param>
    public SyncController(
        SettingsService settings, HistoryService history, ISyncClipboard clipboard, ISyncPlatform platform,
        string directory, Func<string, SyncConfiguration> configure)
    {
        _settings = settings;
        _history = history;
        _clipboard = clipboard;
        _platform = platform;
        _directory = directory;
        _configure = configure;
        _ui = SynchronizationContext.Current ?? throw new InvalidOperationException("必须在界面线程上创建");
        clipboard.Changed += OnClipboardChanged;
        history.Copied += OnCopied;
        clipboard.Written += OnWritten;
        Hud = new SyncHud(platform.SecondsSinceInput);
        Hud.Accepted += id => _engine?.AcceptOffer(id);
        Hud.Dismissed += id => _engine?.DismissOffer(id);
        Hud.Cancelled += id => _engine?.CancelTransfer(id);
        Hud.DeliveryCancelled += Cancel;
        Outgoing.Changed += Hud.Update;
    }

    public SyncHud Hud { get; }

    /// <summary>指定发给某台设备的内容。</summary>
    public OutgoingDeliveries Outgoing { get; } = new();

    public SyncStatus Status { get; private set; } = SyncStatus.Empty;
    public SyncPairingState Pairing { get; private set; } = new SyncPairingState.Idle();
    public IReadOnlyList<SyncNearbyDevice> Nearby { get; private set; } = [];

    /// <summary>同步打不开的原因，例如密钥文件读不出来。</summary>
    public string? Failure { get; private set; }

    /// <summary>上面几项有变化，设置页需要刷新。</summary>
    public event EventHandler? Changed;

    /// <summary>各台设备现在的名字和颜色。有变化时换成新的对象。</summary>
    public SyncDevices Devices { get; private set; } = SyncDevices.None;

    /// <summary>有设备改了名字或颜色，历史卡片需要刷新。</summary>
    public event EventHandler? DevicesChanged;

    /// <summary>有一份内容正在两台设备之间走。</summary>
    public event EventHandler<SyncPulse>? Carried;

    /// <summary>还没传完、在历史里占着位置的内容。</summary>
    public IReadOnlyList<IncomingTransfer> Incoming => _incoming;

    /// <summary>上面这份名单每变一次加一，作用与 <see cref="HistoryService.Version"/> 相同。</summary>
    public long IncomingVersion { get; private set; }

    /// <summary>多了或少了一份还没传完的内容，历史面板需要重排。</summary>
    public event EventHandler? IncomingChanged;

    /// <summary>某一份的进度变了，一秒可能有好几次，只需要刷新那张卡片上的数字。</summary>
    public event EventHandler? IncomingProgressed;

    // ───────────── 启停 ─────────────

    private SyncSettings Settings => _settings.Current.Sync;

    private SyncPreferences Preferences => new(Settings.SendsClipboard, Settings.ReceivesClipboard, (long)Settings.AutomaticLimitMB << 20);

    /// <summary>启动应用时调用。以前加入过同步空间才会打开引擎。</summary>
    public void Start()
    {
        if (!File.Exists(Path.Combine(_directory, SyncEngine.StateFileName))) return;
        WithEngine(engine =>
        {
            if (Settings.IsEnabled) engine.Start();
        });
    }

    public void SettingsDidChange()
    {
        UpdateFormats();
        if (_engine is not { } engine) return;
        engine.Update(Preferences);
        if (Settings.IsEnabled) engine.Start(); else engine.Stop();
    }

    /// <summary>电脑从睡眠唤醒或解锁后调用。</summary>
    public void RefreshConnections() => _engine?.RefreshConnections();

    /// <summary>退出应用前调用，等状态写完才返回。</summary>
    public void ShutDown()
    {
        _isShutDown = true;
        _clipboard.Changed -= OnClipboardChanged;
        _history.Copied -= OnCopied;
        _clipboard.Written -= OnWritten;
        _engine?.Stop();
        _engine = null;
    }

    /// <summary>引擎要读写磁盘上的密钥和名单，所以放在后台打开。</summary>
    private async void WithEngine(Action<SyncEngine> action)
    {
        try
        {
            if (_engine is null)
            {
                var configuration = Preferences;
                var engine = await (_opening ??= Task.Run(() => Open(configuration)));
                if (_isShutDown) return;
                if (_engine is null)
                {
                    _engine = engine;
                    Failure = null;
                    Listen(engine);
                    if (_isWatched) engine.WatchConnections(true);
                    NotifyChanged();
                }
            }
            action(_engine);
        }
        catch (Exception error)
        {
            _opening = null;
            Failure = error.Message;
            Log.Error("同步：引擎打不开", error);
            NotifyChanged();
        }
    }

    private SyncEngine Open(SyncPreferences preferences) => new(_configure(_directory) with
    {
        Preferences = preferences,
        Log = message => Log.Info($"同步：{message}"),
        FilesToKeep = () => Task.Run(_history.FavoriteFiles),
        IsOnClipboard = fingerprint => OnUiThread(() => HoldsAsync(fingerprint)),
    });

    /// <summary>到界面线程上做一件事。出错时返回默认值。</summary>
    private Task<T?> OnUiThread<T>(Func<Task<T?>> work)
    {
        if (Environment.CurrentManagedThreadId == _uiThread) return RunAsync();
        var done = new TaskCompletionSource<T?>(TaskCreationOptions.RunContinuationsAsynchronously);
        _ui.Post(async _ => done.SetResult(await RunAsync()), null);
        return done.Task;

        async Task<T?> RunAsync()
        {
            try
            {
                return await work();
            }
            catch (Exception error)
            {
                Log.Error("同步：读取剪贴板状态失败", error);
                return default;
            }
        }
    }

    // ───────────── 引擎的消息 ─────────────

    private async void Listen(SyncEngine engine)
    {
        await foreach (var message in engine.Events.ReadAllAsync())
        {
            if (_isShutDown) return;
            try { await HandleAsync(engine, message); }
            catch (Exception error) { Log.Error($"同步：处理 {message.GetType().Name} 失败", error); }
        }
    }

    private async Task HandleAsync(SyncEngine engine, SyncEvent message)
    {
        switch (message)
        {
            case SyncEvent.StatusChanged changed:
                Status = changed.Status;
                UpdateFormats();
                UpdateDevices();
                NotifyChanged();
                break;
            case SyncEvent.PairingChanged changed:
                Pairing = changed.State;
                NotifyChanged();
                break;
            case SyncEvent.NearbyChanged changed:
                Nearby = changed.Devices;
                NotifyChanged();
                break;
            case SyncEvent.ClipReceived received: await ReceiveAsync(engine, received.Clip); break;
            case SyncEvent.Offered offer: Hud.Add(offer); break;
            case SyncEvent.OfferWithdrawn withdrawn: Hud.RemoveOffer(withdrawn.Id); break;
            case SyncEvent.TransferChanged changed:
                Hud.Update(changed.Transfer);
                Follow(changed.Transfer);
                break;
            case SyncEvent.DeliveryChanged changed: Outgoing.Handle(changed.Delivery); break;
            case SyncEvent.Notice notice: Show(notice); break;
        }
    }

    private void UpdateDevices()
    {
        var devices = new SyncDevices(Status);
        if (devices.Equals(Devices)) return;
        Devices = devices;
        DevicesChanged?.Invoke(this, EventArgs.Empty);
    }

    private void NotifyChanged() => Changed?.Invoke(this, EventArgs.Empty);

    private void Show(SyncEvent.Notice notice)
    {
        var name = notice.DeviceName;
        switch (notice.Kind)
        {
            case SyncNoticeKind.DeviceJoined:
                Hud.Show(
                    L($"「{name}」加入了同步", $"“{name}” joined sync"),
                    L("如果不是你添加的，请在设置里移除它。", "If this wasn't you, remove it in Settings."),
                    SyncHudIcon.Device, new SyncHudAction.OpenSettings());
                break;
            case SyncNoticeKind.DeviceLeft:
                Hud.Show(L($"「{name}」退出了同步", $"“{name}” left sync"), null, SyncHudIcon.Device);
                break;
            case SyncNoticeKind.AnotherToolIsCarrying:
                Hud.Show(
                    L("还有别的工具在同步剪贴板", "Another tool is also syncing the clipboard"),
                    L("远程桌面、虚拟机等和 PastePlus 同时开着时，可能用旧内容盖掉新内容，建议只留一个。",
                        "Remote desktop, virtual machines and similar tools can overwrite newer content. Keep only one."),
                    SyncHudIcon.Warning);
                break;
            case SyncNoticeKind.SendingPaused:
                Hud.Show(L("剪贴板变化太频繁，暂停发送 1 分钟", "Too many clipboard changes; sending is paused for 1 minute"), null, SyncHudIcon.Paused);
                break;
            case SyncNoticeKind.PeerNeedsUpgrade:
                Hud.Show(
                    L($"「{name}」的 PastePlus 版本不同，请更新到最新版", $"“{name}” runs a different PastePlus version. Please update."),
                    null, SyncHudIcon.Update);
                break;
        }
    }

    // ───────────── 发出本机的复制 ─────────────

    /// <summary>是否要把本机的复制告诉引擎。关闭了「发送」时也要告诉，引擎靠它判断先后。</summary>
    private bool TracksClipboard => _engine is not null && Status.IsRunning && Status.Devices.Count > 0;

    private bool IsLive =>
        TracksClipboard && Settings.SendsClipboard && Status.Devices.Any(device => device.IsConnected);

    private void UpdateFormats() => _clipboard.ReadsFormats = TracksClipboard && Settings.SendsClipboard;

    private void OnClipboardChanged(object? sender, EventArgs e)
    {
        if (TracksClipboard) _change = CurrentChange();
        // 可能是很大的图片，用不上了就放掉。
        if (_written?.Sequence != _clipboard.Sequence) _written = null;
    }

    private void OnWritten(object? sender, ClipboardPayload payload)
    {
        if (TracksClipboard) _written = new Written(payload, _clipboard.SeenSequence);
    }

    private Change CurrentChange() => new(_clipboard.Sequence, SyncClock.Now, _platform.Activity().Presence());

    private void OnCopied(object? sender, LocalCopy copy)
    {
        // 没有用同步的人，复制时不必等界面线程有空。
        if (_engine is not null) copy.Origin = OnUiThread(() => ShareAsync(copy));
    }

    /// <returns>内容其实是别的设备复制的话，是在那台设备上的来源。</returns>
    private Task<SourceApp?> ShareAsync(LocalCopy copy)
    {
        var skipped = Task.FromResult<SourceApp?>(null);
        if (!TracksClipboard || _engine is not { } engine || copy.Payload.IsLocalOnly) return skipped;
        var sequence = copy.IsOwn ? _clipboard.SeenSequence : copy.Payload.Sequence;
        // 读内容的这段时间里剪贴板又换了：那一份自己会来，这份已经过时。
        if (sequence != _clipboard.SeenSequence) return skipped;
        // 截图、识字都由用户发起，但出结果可能已经是几秒之后。
        var change = copy.IsOwn ? new Change(sequence, SyncClock.Now, SyncPresence.Acting)
            : _change is { } noticed && noticed.Sequence == sequence ? noticed
            : CurrentChange();
        _shareNumber++;
        var sharing = ShareAsync(engine, copy, change, _shareNumber, _sharing);
        _sharing = sharing;
        return sharing;
    }

    private async Task<SourceApp?> ShareAsync(SyncEngine engine, LocalCopy copy, Change change, int number, Task previous)
    {
        SyncLocalClip? clip;
        try
        {
            clip = await Task.Run(() => SyncLocalClip.Prepare(
                ClipboardSyncContent.Outgoing(copy.Payload), change.Presence, change.At, copy.Source?.Name, _platform.Fingerprint));
        }
        catch (Exception error)
        {
            Explain(error);
            return null;
        }
        await SettleAsync(previous);
        // 前面的等不及了先走：等它终于准备好，已经不是最新的，不再发。
        if (clip is null || number <= _publishedNumber) return null;
        _publishedNumber = number;
        _current = new Current(clip.Fingerprint, change.Sequence, clip.Content.Html is not null || clip.Content.Rtf is not null);
        var publication = await engine.PublishAsync(clip);
        if (publication.IsSent)
        {
            foreach (var device in Status.Devices.Where(device => device.IsConnected)) Carried?.Invoke(this, new SyncPulse(device.Id, IsOutgoing: true));
        }
        return publication.Origin is { } origin ? Source(origin) : null;
    }

    /// <summary>历史里记录来源的写法。</summary>
    internal static SourceApp Source(SyncClipOrigin origin) =>
        new(origin.Application, origin.ApplicationId, new SourceDevice(origin.DeviceId, origin.DeviceName));

    /// <summary>剪贴板上现在是不是这份内容。</summary>
    private async Task<bool> HoldsAsync(string fingerprint)
    {
        await CatchUpAsync();
        if (_current is { } current && current.Sequence == _clipboard.Sequence) return current.Fingerprint == fingerprint;
        if (_written is not { } written || written.Sequence != _clipboard.Sequence) return false;
        var clip = await Task.Run(() => SyncLocalClip.Prepare(
            ClipboardSyncContent.Outgoing(written.Payload), SyncPresence.Away, SyncClock.Now, application: null, _platform.Fingerprint));
        return clip?.Fingerprint == fingerprint;
    }

    /// <summary>本机刚刚也有复制、还没轮到处理的，先处理完。</summary>
    private async Task CatchUpAsync()
    {
        if (_settings.Current.IsMonitoringPaused) _clipboard.SkipUnseen(); else await SettleAsync(_history.CheckNowAsync());
        await SettleAsync(_sharing);
    }

    private void Explain(Exception error)
    {
        Log.Warn($"同步：准备要发送的内容失败：{error.GetType().Name}");
        if (!IsLive) return;
        Hud.Show(
            L("这次复制没有发给其他设备", "This copy wasn't sent to your other devices"),
            error is SyncException { Error: SyncError.TooLarge }
                ? L($"一次最多同步 {SyncProtocol.MaximumFileItems} 个文件和文件夹。", $"Up to {SyncProtocol.MaximumFileItems:N0} files and folders can be synced at once.")
                : L("文件读不出来，可能没有访问权限。", "The files can't be read. Check access permissions."),
            SyncHudIcon.Warning);
    }

    /// <summary>等前面的处理完，但最多等一秒：文件在网络盘上时可能很久没有回应，不能让后面的一直卡着。</summary>
    private static Task SettleAsync(Task task) => task.IsCompleted ? Task.CompletedTask : Task.WhenAny(task, Task.Delay(1000));

    // ───────────── 发给指定的设备 ─────────────

    /// <summary>可以指定发送的设备，能收到的排在前面。没有加入同步，或者关掉了同步时是空的，界面上也就没有任何入口。</summary>
    public IReadOnlyList<SyncDeviceStatus> DeliveryTargets =>
        Status.IsRunning ? [.. Status.Devices.OrderBy(device => device.TakesDeliveries ? 0 : 1)] : [];

    /// <summary>把历史里的内容发给一台设备。先发旧的，最后到的、能直接粘贴的就是最新的一条。</summary>
    public OutgoingDelivery Send(IReadOnlyList<ClipboardRecord> records, string device)
    {
        ClipboardRecord[] ordered = [.. records.OrderBy(record => record.CreatedAt)];
        var delivery = new OutgoingDelivery(ordered, device, Devices.NameOf(device) ?? "");
        Outgoing.Add(delivery);
        SendAsync(delivery, ordered);
        return delivery;
    }

    private async void SendAsync(OutgoingDelivery delivery, ClipboardRecord[] records)
    {
        foreach (var record in records)
        {
            var token = delivery.TokenOf(record.Id);
            try
            {
                // 图片要先读进内存，一次只准备几份。
                while (delivery.IsBusy) await Task.Delay(60);
                if (!delivery.IsUnfinished(token)) continue;
                if (_engine is not { } engine) throw new SyncException(SyncError.Closed);
                var clip = await Task.Run(() => SyncLocalClip.Prepare(
                    ClipboardSyncContent.Outgoing(_history.Read(record)), SyncPresence.Acting, SyncClock.Now, record.SourceName, _platform.Fingerprint));
                // 准备的这会儿用户已经取消了。
                if (!delivery.IsUnfinished(token)) continue;
                if (clip is null) throw new SyncException(SyncError.SourceUnavailable);
                delivery.MarkStarted(token);
                engine.Deliver(clip, delivery.DeviceId, token);
                Carried?.Invoke(this, new SyncPulse(delivery.DeviceId, IsOutgoing: true));
            }
            catch (Exception error)
            {
                Log.Warn($"同步：准备指定发送的内容失败：{error.GetType().Name}");
                Outgoing.Fail(token, error is FileNotFoundException or DirectoryNotFoundException ? new SyncException(SyncError.SourceUnavailable) : error);
            }
        }
    }

    public void Cancel(OutgoingDelivery delivery)
    {
        foreach (var token in delivery.UnfinishedTokens)
        {
            _engine?.CancelDelivery(token);
            // 还没交给引擎的，由这里收尾。
            Outgoing.Cancel(token);
        }
    }

    // ───────────── 收到其他设备的复制 ─────────────

    private async Task ReceiveAsync(SyncEngine engine, SyncIncomingClip clip)
    {
        Pulse(clip.Origin.DeviceId);
        var payload = await ClipboardSyncContent.IncomingAsync(clip.Content, _platform.ToPngAsync);
        var isReady = payload is not null && await WriteAsync(engine, clip, payload);
        Hud.DidReceive(clip, isReady);
        if (clip.IsDirect && payload is not null) Hud.Announce(clip, Devices.NameOf(clip.Origin.DeviceId) ?? clip.Origin.DeviceName, isReady);
        _recording = RecordAsync(_recording, clip, payload);
    }

    private async Task<bool> WriteAsync(SyncEngine engine, SyncIncomingClip clip, ClipboardPayload payload)
    {
        var entries = await _clipboard.PrepareAsync(payload);
        // 剪贴板同一时间只能被一个程序打开，写不进去就隔一会儿再试。
        for (var deadline = SyncClock.Now + 3; SyncClock.Now < deadline; await Task.Delay(50))
        {
            // 先处理完本机的复制，再比较哪一份更新。
            await CatchUpAsync();
            var number = _shareNumber;
            if (!await engine.IsCurrentAsync(clip.Id)) return false;
            // 正从历史粘贴：这时换掉内容，粘贴出去的就不是用户选的那条。
            if (_clipboard.IsAboutToPaste)
            {
                deadline = SyncClock.Now + 3;
                continue;
            }
            if (_shareNumber == number && _clipboard.Sequence == _clipboard.SeenSequence && TryWrite(clip, entries)) return true;
        }
        Log.Warn("同步：剪贴板一直被占用，没有写进去");
        return false;
    }

    private bool TryWrite(SyncIncomingClip clip, IReadOnlyList<ClipboardRawFormatEntry> entries)
    {
        var isFormatted = clip.Content.Html is not null || clip.Content.Rtf is not null;
        // 已经是同一份内容就不动它，免得惊动其他盯着剪贴板的工具。
        if (_current is { } current && current.Fingerprint == clip.Fingerprint && current.Sequence == _clipboard.SeenSequence
            && (current.IsFormatted || !isFormatted)) return true;
        if (!_clipboard.TryWrite(entries)) return false;
        _current = new Current(clip.Fingerprint, _clipboard.SeenSequence, isFormatted);
        return true;
    }

    /// <summary>记进本机历史，来源是那台设备和当时在用的应用。一条一条来，保持先后顺序。</summary>
    private async Task RecordAsync(Task previous, SyncIncomingClip clip, ClipboardPayload? payload)
    {
        var transfer = _receiving.GetValueOrDefault(clip.Id);
        if (transfer is not null) transfer.HasArrived = true;
        await previous;
        if (payload is not null) await _history.RecordReceivedAsync(payload, Source(clip.Origin), transfer?.Item, clip.IsDirect);
        Forget(clip.Id);
    }

    // ───────────── 还没传完的内容 ─────────────

    /// <summary>一开始传就在历史里放一张锁着的卡片，传完后原地换成真正的记录。</summary>
    private void Follow(SyncTransferStatus status)
    {
        switch (status.Phase)
        {
            case SyncTransferPhase.Running or SyncTransferPhase.Waiting:
                if (status.Phase == SyncTransferPhase.Running) Pulse(status.Origin.DeviceId);
                if (_receiving.TryGetValue(status.Id, out var transfer))
                {
                    transfer.Status = status;
                    IncomingProgressed?.Invoke(this, EventArgs.Empty);
                }
                else if (status.IsDirect || !_settings.Current.IsMonitoringPaused)
                {
                    _receiving[status.Id] = transfer = new IncomingTransfer(status);
                    ListLater(transfer);
                }
                break;
            case SyncTransferPhase.Cancelled or SyncTransferPhase.Failed:
                Forget(status.Id);
                break;
        }
    }

    /// <summary>大内容传着的时候进度一秒报告好几次，设置页里的点隔一会儿走一趟就够了。</summary>
    private void Pulse(string device)
    {
        var now = SyncClock.Now;
        if (now - _lastPulses.GetValueOrDefault(device, double.NegativeInfinity) < 0.9) return;
        _lastPulses[device] = now;
        Carried?.Invoke(this, new SyncPulse(device, IsOutgoing: false));
    }

    /// <summary>一眨眼就传完的不占位，免得闪一下。</summary>
    private async void ListLater(IncomingTransfer transfer)
    {
        await Task.Delay(300);
        if (transfer.HasArrived || !_receiving.ContainsKey(transfer.Status.Id)) return;
        _incoming.Add(transfer);
        NotifyIncomingChanged();
    }

    private void Forget(SyncTimestamp id)
    {
        if (_receiving.Remove(id, out var transfer) && _incoming.Remove(transfer)) NotifyIncomingChanged();
    }

    private void NotifyIncomingChanged()
    {
        IncomingVersion++;
        IncomingChanged?.Invoke(this, EventArgs.Empty);
    }

    public void CancelTransfer(IncomingTransfer transfer) => _engine?.CancelTransfer(transfer.Status.Id);

    // ───────────── 设置页 ─────────────

    public string? ReceivedDirectory => _engine?.ReceivedDirectory;

    public Task<string?> RecoveryCodeAsync() => _engine?.RecoveryCodeAsync() ?? Task.FromResult<string?>(null);

    public bool CopyRecoveryCode(string code) => _clipboard.TryWriteSecret(code);

    public void CreateSpace()
    {
        TurnOn();
        WithEngine(engine => engine.CreateSpace());
    }

    /// <param name="address">不在同一局域网时，另一台设备的地址。</param>
    /// <exception cref="SyncCodeException">恢复码输入有误。</exception>
    public void JoinSpace(string recoveryCode, SyncEndpoint? address)
    {
        _ = SyncSpaceKey.FromRecoveryCode(recoveryCode);
        TurnOn();
        WithEngine(engine =>
        {
            engine.JoinSpace(recoveryCode);
            if (address is { } endpoint) engine.Connect(endpoint);
        });
    }

    private void TurnOn()
    {
        if (!Settings.IsEnabled) _settings.Update(settings => settings with { Sync = settings.Sync with { IsEnabled = true } });
    }

    public void LeaveSpace() => _engine?.LeaveSpace();

    public void Connect(SyncEndpoint endpoint) => _engine?.Connect(endpoint);

    public void Rename(string deviceId, string name) => _engine?.Rename(deviceId, name);

    public void SetColor(string deviceId, int color) => _engine?.SetColor(deviceId, color);

    /// <summary>设备列表显示在屏幕上时，让引擎更及时地更新连接状态。</summary>
    public void WatchConnections(bool isWatched)
    {
        _isWatched = isWatched;
        _engine?.WatchConnections(isWatched);
    }

    public void Remove(string deviceId) => _engine?.Remove(deviceId);

    public void OpenPairingWindow() => _engine?.OpenPairingWindow();

    public void CancelPairing() => _engine?.CancelPairing();

    public void ConfirmPairing(bool matches) => _engine?.ConfirmPairing(matches);

    public void BrowseForNearbyDevices(bool isEnabled)
    {
        if (isEnabled || _engine is not null) WithEngine(engine => engine.BrowseForNearbyDevices(isEnabled));
    }

    public void PairWithNearby(string id)
    {
        TurnOn();
        WithEngine(engine => engine.PairWithNearby(id));
    }

    public void PairAt(SyncEndpoint endpoint)
    {
        TurnOn();
        WithEngine(engine => engine.PairAt(endpoint));
    }
}
