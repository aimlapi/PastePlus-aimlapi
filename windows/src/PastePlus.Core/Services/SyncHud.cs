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
/// <param name="schedule">过一段时间后执行，测试里用来代替真实的等待。</param>
public sealed class SyncHud(Action<TimeSpan, Action>? schedule = null)
{
    public sealed record Message(string Title, string? Detail, SyncHudIcon Icon, SyncHudAction? Action)
    {
        public Guid Id { get; } = Guid.NewGuid();
    }

    private readonly Action<TimeSpan, Action> _schedule = schedule ?? RunLater;
    /// <summary>全部进行中的传输。一秒内能传完的不显示，所以和 <see cref="Transfers"/> 分开。</summary>
    private readonly Dictionary<SyncTimestamp, SyncTransferStatus> _running = [];
    private readonly Dictionary<SyncTimestamp, (bool IsOnClipboard, string? File)> _received = [];
    private readonly List<SyncEvent.Offered> _offers = [];
    private readonly List<SyncTransferStatus> _transfers = [];
    private readonly List<Message> _messages = [];

    public IReadOnlyList<SyncEvent.Offered> Offers => _offers;
    public IReadOnlyList<SyncTransferStatus> Transfers => _transfers;
    public IReadOnlyList<Message> Messages => _messages;
    public bool IsEmpty => _offers.Count == 0 && _transfers.Count == 0 && _messages.Count == 0;

    public event EventHandler? Changed;

    /// <summary>用户点了「接收」「忽略」「取消」和卡片上的按钮。</summary>
    public event Action<SyncTimestamp>? Accepted;
    public event Action<SyncTimestamp>? Dismissed;
    public event Action<SyncTimestamp>? Cancelled;
    public event Action<SyncHudAction>? ActionRequested;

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
                var wasVisible = Finish(id);
                if (_received.Remove(id, out var arrival) && wasVisible)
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
                    $"{transfer.DeviceName} · {Line(transfer.Summary)}\n{Explain(transfer.Failure)}", SyncHudIcon.Warning);
                break;
        }
    }

    /// <summary>内容已经交给应用。随后引擎会报告传输完成。</summary>
    public void DidReceive(SyncIncomingClip clip, bool isOnClipboard)
    {
        if (_running.ContainsKey(clip.Id)) _received[clip.Id] = (isOnClipboard, clip.Content.Files.FirstOrDefault());
    }

    private void Reveal(SyncTimestamp id)
    {
        if (!_running.TryGetValue(id, out var transfer) || _transfers.Exists(item => item.Id == id)) return;
        _transfers.Add(transfer);
        Refresh();
    }

    private bool Finish(SyncTimestamp id)
    {
        _running.Remove(id);
        var wasVisible = _transfers.RemoveAll(item => item.Id == id) > 0;
        if (wasVisible) Refresh();
        return wasVisible;
    }

    private static string Explain(SyncError? error) => error switch
    {
        SyncError.DiskFull => L("磁盘空间不够。", "Not enough disk space."),
        SyncError.SourceUnavailable => L("那边已经没有这份内容了，请在那边重新复制一次。", "The other computer no longer has it. Copy it again there."),
        SyncError.Malformed or SyncError.AuthenticationFailed or SyncError.TooLarge =>
            L("内容校验不通过，已丢弃。", "The content failed verification and was discarded."),
        _ => L("连接中断。", "The connection was lost."),
    };

    // ───────────── 提示 ─────────────

    public void Show(string title, string? detail, SyncHudIcon icon, SyncHudAction? action = null)
    {
        var message = new Message(title, detail, icon, action);
        _messages.RemoveAll(item => item.Title == title);
        while (_messages.Count > 2) _messages.RemoveAt(0);
        _messages.Add(message);
        Refresh();
        _schedule(TimeSpan.FromSeconds(detail is null ? 5 : 9), () => Dismiss(message));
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
    private static async void RunLater(TimeSpan delay, Action action)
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
                var first = summary.Names.Count > 0 ? summary.Names[0] : L("文件", "File");
                if (first.Length > 36) first = $"{first[..22]}…{first[^12..]}";
                return summary.Count > 1 ? L($"「{first}」等 {summary.Count} 个", $"“{first}” and {summary.Count - 1} more") : first;
        }
    }

    public static string Line(SyncClipSummary summary) => $"{Label(summary)} · {Size(summary.Size)}";

    public static string Progress(SyncTransferStatus transfer) =>
        $"{Label(transfer.Summary)} · {Size(transfer.Completed)} / {Size(transfer.Summary.Size)}";

    /// <summary>数字和单位之间用不换行的空格，免得拆到两行。</summary>
    private static string Size(long bytes) => ClipboardRecordFactory.FormatBytes(bytes).Replace(' ', '\u00A0');
}
