using PastePlus.Core.Models;
using PastePlus.Sync;

namespace PastePlus.Core.Services;

public enum OutgoingPhase
{
    Sending,
    /// <summary>对方刚断开，连上后继续。</summary>
    Waiting,
    Delivered,
    Cancelled,
    Failed,
}

public static class OutgoingPhases
{
    public static bool IsFinished(this OutgoingPhase phase) => phase is not (OutgoingPhase.Sending or OutgoingPhase.Waiting);
}

/// <summary>用户发给一台设备的一次内容，可能有好几条。对应 mac 的 OutgoingDelivery，只在界面线程上使用。</summary>
public sealed class OutgoingDelivery
{
    /// <summary>同时在路上的不超过这么多份，免得一批图片一起占着内存。</summary>
    private const int MaximumInFlight = 4;

    private sealed class Part(Guid record)
    {
        public Guid Record { get; } = record;
        /// <summary>已经交给引擎。</summary>
        public bool IsStarted { get; set; }
        public double Fraction { get; set; }
        public OutgoingPhase Phase { get; set; }
        public string? Failure { get; set; }
    }

    /// <summary>每条内容一次发送，键是交给引擎的编号。</summary>
    private readonly Dictionary<Guid, Part> _parts;

    public OutgoingDelivery(IReadOnlyList<ClipboardRecord> records, string deviceId, string deviceName)
    {
        (DeviceId, DeviceName, Label) = (deviceId, deviceName, Describe(records));
        _parts = records.ToDictionary(_ => Guid.NewGuid(), record => new Part(record.Id));
    }

    public Guid Id { get; } = Guid.NewGuid();
    public string DeviceId { get; }
    public string DeviceName { get; }

    /// <summary>例如「一张图片」「3 条内容」。</summary>
    public string Label { get; }

    /// <summary>全部内容的平均进度，只增不减。</summary>
    public double Fraction { get; private set; }

    public OutgoingPhase Phase { get; private set; }

    /// <summary>没有送到的原因，只在失败时有。</summary>
    public string? Failure { get; private set; }

    /// <summary>进度显示在原来的卡片上。设备栏还显示着的时候不重复显示。</summary>
    public bool ShowsOnCards { get; internal set; }

    /// <summary>正由屏幕角落的提示显示：用快捷键发送时面板没有打开。</summary>
    public bool IsInHud { get; internal set; }

    public int Count => _parts.Count;
    public IEnumerable<Guid> Records => _parts.Values.Select(part => part.Record);
    public IReadOnlyList<Guid> UnfinishedTokens => [.. _parts.Where(part => !part.Value.Phase.IsFinished()).Select(part => part.Key)];

    /// <summary>例如「35%」。很小的内容一次就到，没有中间过程。</summary>
    public string? Percent => Fraction is > 0 and < 1 ? $"{(int)(Fraction * 100)}%" : null;

    internal bool IsBusy => _parts.Values.Count(part => part.IsStarted && !part.Phase.IsFinished()) >= MaximumInFlight;

    /// <summary>一条内容自己的进度。</summary>
    public double FractionOf(Guid record) => _parts.Values.FirstOrDefault(part => part.Record == record)?.Fraction ?? 0;

    public OutgoingPhase? PhaseOf(Guid record) => _parts.Values.FirstOrDefault(part => part.Record == record)?.Phase;

    internal Guid TokenOf(Guid record) => _parts.First(part => part.Value.Record == record).Key;

    internal bool IsUnfinished(Guid token) => _parts.TryGetValue(token, out var part) && !part.Phase.IsFinished();

    internal void MarkStarted(Guid token) => _parts[token].IsStarted = true;

    internal void Update(Guid token, double? fraction, OutgoingPhase phase, string? failure)
    {
        if (!_parts.TryGetValue(token, out var part) || part.Phase.IsFinished()) return;
        (part.Phase, part.Failure) = (phase, failure);
        part.Fraction = phase == OutgoingPhase.Delivered ? 1 : Math.Max(part.Fraction, fraction ?? 0);
        Fraction = Math.Max(Fraction, _parts.Values.Average(item => item.Fraction));
        (Phase, Failure) = Overall();
    }

    private (OutgoingPhase Phase, string? Failure) Overall()
    {
        var parts = _parts.Values;
        if (parts.Any(part => part.Phase == OutgoingPhase.Sending)) return (OutgoingPhase.Sending, null);
        if (parts.Any(part => part.Phase == OutgoingPhase.Waiting)) return (OutgoingPhase.Waiting, null);
        if (parts.FirstOrDefault(part => part.Phase == OutgoingPhase.Failed)?.Failure is { } reason)
        {
            var missing = parts.Count(part => part.Phase != OutgoingPhase.Delivered);
            return (OutgoingPhase.Failed, parts.Count == 1 ? reason
                : L($"{parts.Count} 条里有 {missing} 条没送到：{reason}", $"{missing} of {parts.Count} not delivered: {reason}"));
        }
        return (parts.Any(part => part.Phase == OutgoingPhase.Cancelled) ? OutgoingPhase.Cancelled : OutgoingPhase.Delivered, null);
    }

    private static string Describe(IReadOnlyList<ClipboardRecord> records)
    {
        if (records is not [var record]) return L($"{records.Count} 条内容", $"{records.Count} items");
        return record.Kind switch
        {
            ClipboardKind.Text => L("一段文字", "Text"),
            ClipboardKind.Link => L("一个链接", "Link"),
            ClipboardKind.Image => L("一张图片", "Image"),
            _ => SyncHud.Label([.. record.FilePaths.Select(FileName)], record.FilePaths.Length),
        };
    }

    /// <summary>两种分隔符都认，不靠运行的系统决定。</summary>
    private static string FileName(string path) => path.TrimEnd('\\', '/').Split('\\', '/')[^1];
}

/// <summary>正在发出的内容，以及原来的卡片上要不要显示进度。对应 mac 的 OutgoingDeliveries。</summary>
/// <param name="schedule">过一段时间后执行，测试里用来代替真实的等待。</param>
public sealed class OutgoingDeliveries(Action<TimeSpan, Action>? schedule = null)
{
    private readonly Action<TimeSpan, Action> _schedule = schedule ?? SyncHud.RunLater;
    /// <summary>键是历史记录。同一条内容又发了一次时，以后一次为准。</summary>
    private readonly Dictionary<Guid, OutgoingDelivery> _byRecord = [];
    private readonly Dictionary<Guid, OutgoingDelivery> _byToken = [];

    /// <summary>进度或结果变了，或者卡片上的进度该收起来了。</summary>
    public event Action<OutgoingDelivery>? Changed;

    /// <summary>一次发送有了结果，或者被取消。</summary>
    public event Action<OutgoingDelivery>? Finished;

    public OutgoingDelivery? ForRecord(Guid record) => _byRecord.GetValueOrDefault(record);

    /// <summary>还没有结果的那次发送。</summary>
    public OutgoingDelivery? Active(Guid record) =>
        _byRecord.GetValueOrDefault(record) is { } delivery && delivery.PhaseOf(record) is { } phase && !phase.IsFinished() ? delivery : null;

    /// <summary>设备栏让出了位置，进度转到原来的卡片上。</summary>
    public void ShowOnCards(OutgoingDelivery delivery)
    {
        if (delivery.Phase.IsFinished() || delivery.ShowsOnCards) return;
        delivery.ShowsOnCards = true;
        Changed?.Invoke(delivery);
    }

    internal void Add(OutgoingDelivery delivery)
    {
        foreach (var token in delivery.UnfinishedTokens) _byToken[token] = delivery;
        foreach (var record in delivery.Records) _byRecord[record] = delivery;
        Changed?.Invoke(delivery);
    }

    internal void Handle(SyncDeliveryStatus status)
    {
        double? fraction = status.Total > 0 ? (double)status.Completed / status.Total : null;
        var (phase, failure) = status.Phase switch
        {
            SyncDeliveryPhase.Running => (OutgoingPhase.Sending, null),
            SyncDeliveryPhase.Waiting => (OutgoingPhase.Waiting, null),
            SyncDeliveryPhase.Delivered => (OutgoingPhase.Delivered, null),
            SyncDeliveryPhase.Cancelled => (OutgoingPhase.Cancelled, null),
            SyncDeliveryPhase.CancelledByPeer => (OutgoingPhase.Failed, L("对方取消了接收", "It was cancelled on the other computer")),
            SyncDeliveryPhase.Declined => (OutgoingPhase.Failed, L("那边关了接收", "Receiving is turned off there")),
            _ => (OutgoingPhase.Failed, (string?)Explain(status.Failure)),
        };
        Update(status.Id, fraction, phase, failure);
    }

    internal void Fail(Guid token, Exception error) => Update(token, null, OutgoingPhase.Failed, Explain((error as SyncException)?.Error));

    internal void Cancel(Guid token) => Update(token, null, OutgoingPhase.Cancelled, null);

    private void Update(Guid token, double? fraction, OutgoingPhase phase, string? failure)
    {
        if (!_byToken.TryGetValue(token, out var delivery)) return;
        delivery.Update(token, fraction, phase, failure);
        if (phase.IsFinished()) _byToken.Remove(token);
        Changed?.Invoke(delivery);
        if (!delivery.Phase.IsFinished()) return;
        Finished?.Invoke(delivery);
        // 打勾或叹号在卡片上停一下再消失。
        _schedule(TimeSpan.FromSeconds(delivery.Phase == OutgoingPhase.Cancelled ? 0.1 : 1.6), () =>
        {
            foreach (var record in delivery.Records.Where(record => ReferenceEquals(ForRecord(record), delivery)).ToList()) _byRecord.Remove(record);
            Changed?.Invoke(delivery);
        });
    }

    private static string Explain(SyncError? error) => error switch
    {
        SyncError.Closed or SyncError.TimedOut => L("那边离线了", "It went offline"),
        SyncError.SourceUnavailable => L("原文件已经不在了", "The original file is gone"),
        SyncError.TooLarge => L($"一次最多发 {SyncProtocol.MaximumFileItems} 个文件", $"Up to {SyncProtocol.MaximumFileItems:N0} files at once"),
        SyncError.DiskFull => L("那边磁盘空间不够", "Not enough disk space there"),
        null => L("文件读不出来", "The file can't be read"),
        _ => L("传输中断了", "The transfer was interrupted"),
    };

    /// <summary>现在不能发给这台设备的原因。能发时为 null。</summary>
    public static string? Obstacle(SyncDeviceStatus device)
    {
        if (device.TakesDeliveries) return null;
        return (device.Connection, device.Direct) switch
        {
            (SyncConnection.Connecting, _) => L("正在连接…", "Connecting…"),
            (SyncConnection.Offline or SyncConnection.Stopped, _) => L("离线", "Offline"),
            (_, SyncDirectSupport.Off) => L("那边关了接收", "Receiving is off"),
            (_, SyncDirectSupport.Outdated) => L("需要更新 PastePlus", "Needs an update"),
            _ => L("正在连接…", "Connecting…"),
        };
    }
}
