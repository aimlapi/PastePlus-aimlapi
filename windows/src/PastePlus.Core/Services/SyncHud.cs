using PastePlus.Core.Diagnostics;
using PastePlus.Core.Records;
using PastePlus.Sync;

namespace PastePlus.Core.Services;

public enum SyncHudIcon
{
    Text,
    Image,
    File,
    Device,
    Done,
    Update,
    Paused,
    Warning,
    Send,
    Cancelled,
}

/// <summary>卡片上的按钮。</summary>
public abstract record SyncHudAction
{
    public sealed record OpenSettings : SyncHudAction;

    public sealed record Reveal(string Path) : SyncHudAction;
}

/// <summary>
/// 屏幕角落的小卡片要显示什么：等用户决定的大文件、比较慢的传输和提示。窗口由 App 按 <see cref="Changed"/> 刷新。
/// 对应 mac 的 SyncHUDController，只在界面线程上使用。
/// </summary>
/// <param name="secondsSinceInput">多久没有人动过这台电脑。</param>
/// <param name="schedule">过一段时间后执行，测试里用来代替真实的等待。</param>
public sealed class SyncHud(Func<double> secondsSinceInput, Action<TimeSpan, Action>? schedule = null)
{
    /// <param name="Sender">指定发来内容的设备。</param>
    public sealed record Message(string Title, string? Detail, SyncHudIcon Icon, SyncHudAction? Action, string? Sender = null)
    {
        public Guid Id { get; } = Guid.NewGuid();
    }

    private readonly Action<TimeSpan, Action> _schedule = schedule ?? RunLater;
    /// <summary>全部进行中的传输。一秒内能传完的不显示，用户收起来的也不再显示，所以和 <see cref="Transfers"/> 分开。</summary>
    private readonly Dictionary<SyncTimestamp, SyncTransferStatus> _running = [];
    /// <summary>显示过的传输。就算后来收起来了，结果也要说一声。</summary>
    private readonly HashSet<SyncTimestamp> _shown = [];
    private readonly Dictionary<SyncTimestamp, (bool IsOnClipboard, string? File)> _received = [];
    private readonly List<SyncEvent.Offered> _offers = [];
    private readonly List<SyncTransferStatus> _transfers = [];
    private readonly List<Message> _messages = [];
    private readonly List<OutgoingDelivery> _outgoing = [];
    /// <summary>同一台设备接连指定发来几份时合在一起说。</summary>
    private (string Device, int Count, double At)? _announced;

    public IReadOnlyList<SyncEvent.Offered> Offers => _offers;
    public IReadOnlyList<SyncTransferStatus> Transfers => _transfers;
    public IReadOnlyList<Message> Messages => _messages;
    /// <summary>用快捷键发出去的内容。面板没有打开，进度和结果都在这里说。</summary>
    public IReadOnlyList<OutgoingDelivery> Outgoing => _outgoing;
    public bool IsEmpty => _offers.Count == 0 && _transfers.Count == 0 && _messages.Count == 0 && _outgoing.Count == 0;

    public event EventHandler? Changed;

    /// <summary>用户点了「接收」「忽略」「取消」和卡片上的按钮。</summary>
    public event Action<SyncTimestamp>? Accepted;
    public event Action<SyncTimestamp>? Dismissed;
    public event Action<SyncTimestamp>? Cancelled;
    public event Action<SyncHudAction>? ActionRequested;
    public event Action<OutgoingDelivery>? DeliveryCancelled;

    // ───────────── 大内容 ─────────────

    public void Add(SyncEvent.Offered offer)
    {
        _offers.Add(offer);
        Refresh();
    }

    public void RemoveOffer(SyncTimestamp id)
    {
        if (_offers.RemoveAll(offer => offer.Id == id) > 0) Refresh();
    }

    public void Accept(SyncTimestamp id)
    {
        RemoveOffer(id);
        Accepted?.Invoke(id);
    }

    public void Dismiss(SyncTimestamp id)
    {
        RemoveOffer(id);
        Dismissed?.Invoke(id);
    }

    public void Cancel(SyncTimestamp id) => Cancelled?.Invoke(id);

    // ───────────── 传输 ─────────────

    public void Update(SyncTransferStatus transfer)
    {
        var id = transfer.Id;
        switch (transfer.Phase)
        {
            case SyncTransferPhase.Running or SyncTransferPhase.Waiting:
                var isNew = _running.TryAdd(id, transfer);
                _running[id] = transfer;
                var index = _transfers.FindIndex(item => item.Id == id);
                if (index >= 0)
                {
                    _transfers[index] = transfer;
                    Refresh();
                }
                else if (transfer.IsRequested)
                {
                    Reveal(id);
                }
                else if (isNew)
                {
                    _schedule(TimeSpan.FromSeconds(1), () => Reveal(id));
                }
                break;
            case SyncTransferPhase.Finished:
                var wasShown = Finish(id);
                // 指定发来的内容，到的时候已经说过了。
                if (_received.Remove(id, out var arrival) && wasShown && !transfer.IsDirect)
                {
                    Show(
                        arrival.IsOnClipboard ? L("已收到，可以粘贴了", "Ready to paste") : L("已收到，在历史里可以找到", "Saved to History"),
                        Line(transfer.Summary), SyncHudIcon.Done, arrival.File is { } file ? new SyncHudAction.Reveal(file) : null);
                }
                break;
            case SyncTransferPhase.Cancelled:
                Finish(id);
                break;
            case SyncTransferPhase.Failed:
                Finish(id);
                Show(
                    L("没有收完", "Couldn't finish receiving"),
                    $"{transfer.Origin.DeviceName} · {Line(transfer.Summary)}\n{Explain(transfer.Failure)}", SyncHudIcon.Warning);
                break;
        }
    }

    /// <summary>收起一张卡片，内容继续在后台传。</summary>
    public void Hide(SyncTimestamp id)
    {
        if (_transfers.RemoveAll(item => item.Id == id) > 0) Refresh();
    }

    /// <summary>内容已经交给应用。随后引擎会报告传输完成。</summary>
    public void DidReceive(SyncIncomingClip clip, bool isOnClipboard)
    {
        if (_running.ContainsKey(clip.Id)) _received[clip.Id] = (isOnClipboard, clip.Content.Files.FirstOrDefault());
    }

    private void Reveal(SyncTimestamp id)
    {
        if (!_running.TryGetValue(id, out var transfer) || !_shown.Add(id)) return;
        _transfers.Add(transfer);
        Refresh();
    }

    /// <returns>有没有显示过。</returns>
    private bool Finish(SyncTimestamp id)
    {
        _running.Remove(id);
        Hide(id);
        return _shown.Remove(id);
    }

    private static string Explain(SyncError? error) => error switch
    {
        SyncError.DiskFull => L("磁盘空间不够。", "Not enough disk space."),
        SyncError.SourceUnavailable => L("那边已经没有这份内容了，请在那边重新复制一次。", "The other computer no longer has it. Copy it again there."),
        SyncError.Malformed or SyncError.AuthenticationFailed or SyncError.TooLarge =>
            L("内容校验不通过，已丢弃。", "The content failed verification and was discarded."),
        _ => L("连接中断。", "The connection was lost."),
    };

    // ───────────── 指定发来的内容 ─────────────

    /// <summary>有人在另一台设备上指定发到这里来的。人可能不在那台设备旁边，所以再小也说一声是谁发来的。</summary>
    /// <param name="name">那台设备现在的名字。</param>
    public void Announce(SyncIncomingClip clip, string name, bool isOnClipboard)
    {
        var (device, now) = (clip.Origin.DeviceId, SyncClock.Now);
        var count = _announced is { } last && last.Device == device && now - last.At < 6 ? last.Count + 1 : 1;
        _announced = (device, count, now);
        _messages.RemoveAll(message => message.Sender == device);
        var files = clip.Content.Files;
        var (label, icon) = clip.Content.Kind switch
        {
            SyncClipKind.Text => (L("一段文字", "Text"), SyncHudIcon.Text),
            SyncClipKind.Image => (L("一张图片", "Image"), SyncHudIcon.Image),
            _ => (Label([.. files.Select(file => Path.GetFileName(file))], files.Count), SyncHudIcon.File),
        };
        Show(
            count > 1 ? L($"「{name}」发来 {count} 条内容", $"{count} items from “{name}”") : L($"「{name}」发来{label}", $"{label} from “{name}”"),
            !isOnClipboard ? L("已放进历史，你刚复制的内容没有动", "Saved to History. What you just copied is untouched.")
                : count > 1 ? L("最后一条可以直接粘贴，其余的在历史里", "The last one is ready to paste. The rest are in History.")
                : L("可以粘贴了", "Ready to paste"),
            icon, files.Count > 0 ? new SyncHudAction.Reveal(files[0]) : null, device);
    }

    // ───────────── 发出去的内容 ─────────────

    public void Follow(OutgoingDelivery delivery)
    {
        delivery.IsInHud = true;
        _outgoing.Add(delivery);
        Refresh();
    }

    public void CancelDelivery(OutgoingDelivery delivery) => DeliveryCancelled?.Invoke(delivery);

    internal void Update(OutgoingDelivery delivery)
    {
        if (_outgoing.Contains(delivery)) Refresh();
    }

    /// <summary>一次发送有了结果，而设备栏已经不在了。</summary>
    /// <param name="isPanelVisible">历史面板还开着的话，送到了由卡片上的勾来说，这里只说没送到的。</param>
    public void DidFinish(OutgoingDelivery delivery, bool isPanelVisible)
    {
        if (delivery.IsInHud)
        {
            var seconds = delivery.Phase switch { OutgoingPhase.Cancelled => 0, OutgoingPhase.Failed => 6, _ => 2.4 };
            _schedule(TimeSpan.FromSeconds(seconds), () =>
            {
                if (_outgoing.Remove(delivery)) Refresh();
            });
            return;
        }
        if (delivery.Phase == OutgoingPhase.Failed || (delivery.Phase == OutgoingPhase.Delivered && !isPanelVisible))
        {
            Show(Title(delivery), Detail(delivery), Icon(delivery));
        }
    }

    public static string Title(OutgoingDelivery delivery) => delivery.Phase switch
    {
        OutgoingPhase.Sending => L($"正在发送到「{delivery.DeviceName}」", $"Sending to “{delivery.DeviceName}”"),
        OutgoingPhase.Waiting => L($"「{delivery.DeviceName}」不在线", $"“{delivery.DeviceName}” is offline"),
        OutgoingPhase.Delivered => L($"已送到「{delivery.DeviceName}」", $"Delivered to “{delivery.DeviceName}”"),
        OutgoingPhase.Cancelled => L("已取消发送", "Sending cancelled"),
        _ => L($"没有送到「{delivery.DeviceName}」", $"Not delivered to “{delivery.DeviceName}”"),
    };

    public static string Detail(OutgoingDelivery delivery) => delivery.Phase switch
    {
        // 好几条时，原因里已经说了一共几条。
        OutgoingPhase.Failed => delivery.Count > 1 ? delivery.Failure! : $"{delivery.Label}\n{delivery.Failure}",
        OutgoingPhase.Waiting => $"{delivery.Label}\n{L("对方上线后继续", "Resumes when it's back online")}",
        OutgoingPhase.Sending when delivery.Percent is { } percent => $"{delivery.Label} · {percent}",
        _ => delivery.Label,
    };

    public static SyncHudIcon Icon(OutgoingDelivery delivery) => delivery.Phase switch
    {
        OutgoingPhase.Delivered => SyncHudIcon.Done,
        OutgoingPhase.Cancelled => SyncHudIcon.Cancelled,
        OutgoingPhase.Failed => SyncHudIcon.Warning,
        _ => SyncHudIcon.Send,
    };

    // ───────────── 提示 ─────────────

    public void Show(string title, string? detail, SyncHudIcon icon, SyncHudAction? action = null, string? sender = null)
    {
        var message = new Message(title, detail, icon, action, sender);
        _messages.RemoveAll(item => item.Title == title);
        while (_messages.Count > 2) _messages.RemoveAt(0);
        _messages.Add(message);
        Refresh();
        DismissLater(message);
    }

    private void DismissLater(Message message)
    {
        var seconds = message.Detail is null ? 5 : 9;
        _schedule(TimeSpan.FromSeconds(seconds), () =>
        {
            // 没有人在用这台电脑时一直留着，等人回来能看到。
            if (_messages.Contains(message) && secondsSinceInput() > seconds) DismissLater(message); else Dismiss(message);
        });
    }

    public void Dismiss(Message message)
    {
        if (_messages.RemoveAll(item => item.Id == message.Id) > 0) Refresh();
    }

    public void Perform(Message message)
    {
        Dismiss(message);
        if (message.Action is { } action) ActionRequested?.Invoke(action);
    }

    private void Refresh() => Changed?.Invoke(this, EventArgs.Empty);

    /// <summary>在界面线程上调用，等待之后也回到界面线程。</summary>
    internal static async void RunLater(TimeSpan delay, Action action)
    {
        try
        {
            await Task.Delay(delay);
            action();
        }
        catch (Exception error)
        {
            Log.Error("刷新同步提示失败", error);
        }
    }

    // ───────────── 文案 ─────────────

    public static SyncHudIcon Icon(SyncClipSummary summary) => summary.Kind switch
    {
        SyncClipKind.Text => SyncHudIcon.Text,
        SyncClipKind.Image => SyncHudIcon.Image,
        _ => SyncHudIcon.File,
    };

    /// <summary>例如「报告.pdf」等 3 个。</summary>
    public static string Label(SyncClipSummary summary)
    {
        switch (summary.Kind)
        {
            case SyncClipKind.Text: return L("一段文字", "Text");
            case SyncClipKind.Image: return L("一张图片", "Image");
            default:
                return Label(summary.Names, summary.Count);
        }
    }

    internal static string Label(IReadOnlyList<string> names, int count)
    {
        var first = names.Count > 0 ? names[0] : L("文件", "File");
        if (first.Length > 36) first = $"{first[..22]}…{first[^12..]}";
        return count > 1 ? L($"「{first}」等 {count} 个", $"“{first}” and {count - 1} more") : first;
    }

    public static string Line(SyncClipSummary summary) => $"{Label(summary)} · {Size(summary.Size)}";

    /// <summary>右上角卡片里的说明：是什么、传了多少，速度说得准时再加上速度和剩余时间。对方不在线时说明什么时候继续。</summary>
    public static string Progress(SyncTransferStatus transfer)
    {
        var text = $"{Label(transfer.Summary)}\n{Amount(transfer)}";
        if (Outlook(transfer) is not { } outlook) return text;
        if (transfer is { Phase: SyncTransferPhase.Running, BytesPerSecond: { } speed }) text += $" · {Size(speed)}/s";
        return $"{text}\n{outlook}";
    }

    /// <summary>传了几分之几，0 到 1。</summary>
    public static double Fraction(SyncTransferStatus transfer) =>
        (double)transfer.Completed / Math.Max(Math.Max(transfer.Summary.Size, transfer.Completed), 1);

    /// <summary>例如“3.4 MB / 10.9 MB”。</summary>
    public static string Amount(SyncTransferStatus transfer) => $"{Size(transfer.Completed)} / {Size(transfer.Summary.Size)}";

    /// <summary>接下来还要多久。速度说不准时返回 null。</summary>
    public static string? Outlook(SyncTransferStatus transfer)
    {
        if (transfer.Phase == SyncTransferPhase.Waiting) return L("对方上线后继续", "Resumes when it's back online");
        if (transfer.BytesPerSecond is not > 0) return null;
        var minutes = (transfer.Summary.Size - transfer.Completed) / (double)transfer.BytesPerSecond / 60;
        switch (minutes)
        {
            case < 1: return L("还需不到 1 分钟", "Less than a minute left");
            case < 60:
                var whole = Math.Round(minutes);
                return L($"约还需 {whole} 分钟", $"About {whole} min left");
            case < 24 * 60:
                var hours = Math.Round(minutes / 60);
                return L($"约还需 {hours} 小时", $"About {hours} hr left");
            default: return L("还需一天以上", "More than a day left");
        }
    }

    /// <summary>数字和单位之间用不换行的空格，免得拆到两行。</summary>
    private static string Size(long bytes) => ClipboardRecordFactory.FormatBytes(bytes).Replace(' ', '\u00A0');
}
