using System.Collections.Concurrent;
using System.Runtime.CompilerServices;
using System.Text;
using PastePlus.Core.Models;
using PastePlus.Core.Platform;
using PastePlus.Core.Presentation;
using PastePlus.Core.Records;
using PastePlus.Core.Services;
using PastePlus.Core.Settings;
using PastePlus.Core.Storage;
using PastePlus.Sync;

namespace PastePlus.Tests;

/// <summary>只有一条线程的消息循环，代替真实应用的界面线程。</summary>
internal sealed class SyncUiThread : SynchronizationContext, IDisposable
{
    private readonly BlockingCollection<(SendOrPostCallback Callback, object? State)> _queue = [];

    public SyncUiThread()
    {
        new Thread(() =>
        {
            SetSynchronizationContext(this);
            foreach (var (callback, state) in _queue.GetConsumingEnumerable()) callback(state);
        }) { IsBackground = true }.Start();
    }

    public override void Post(SendOrPostCallback callback, object? state)
    {
        try { _queue.Add((callback, state)); }
        catch (InvalidOperationException) { } // 已经退出
    }

    public void Invoke(Action action) => InvokeAsync(() =>
    {
        action();
        return Task.CompletedTask;
    }).GetAwaiter().GetResult();

    public T Invoke<T>(Func<T> read)
    {
        T value = default!;
        Invoke(() => { value = read(); });
        return value;
    }

    public Task InvokeAsync(Func<Task> action)
    {
        var done = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        Post(async _ =>
        {
            try
            {
                await action();
                done.SetResult();
            }
            catch (Exception error)
            {
                done.SetException(error);
            }
        }, null);
        return done.Task;
    }

    public void Dispose() => _queue.CompleteAdding();
}

/// <summary>和真实的 Windows 剪贴板一样按序号计数，只在界面线程上改动。</summary>
internal sealed class SyncFakeClipboard : IClipboard, ISyncClipboard
{
    private ClipboardPayload? _foreign;

    public uint Sequence { get; private set; } = 100;
    public uint SeenSequence { get; private set; } = 100;
    public bool ReadsFormats { get; set; }
    public bool IsAboutToPaste { get; set; }

    /// <summary>其他设备的内容最后一次写成了什么样；之后本机又有复制就清空。</summary>
    public IReadOnlyList<ClipboardRawFormatEntry>? Received { get; private set; }
    public int ReceivedCount { get; private set; }
    public int BusyAttempts { get; set; }
    /// <summary>变化的通知还排在消息队列里，没有送到。</summary>
    public bool HoldsNotifications { get; set; }
    /// <summary>读一次要多久，模拟内容很大或对方应用很慢。</summary>
    public TimeSpan ReadDelay { get; set; }

    public event EventHandler? Changed;
    public event EventHandler<ClipboardPayload>? Written;

    /// <summary>某个应用里复制了内容。</summary>
    /// <param name="payload">为 null 时是密码之类标记为机密的内容，读过才知道。</param>
    public void CopyElsewhere(ClipboardPayload? payload)
    {
        (_foreign, Received) = (payload, null);
        Sequence += 3;
        Notify();
    }

    public async Task<ClipboardPayload?> ReadAsync(ClipboardHistoryLimits limits)
    {
        if (Sequence == SeenSequence) return null;
        var (payload, sequence) = (_foreign, Sequence);
        if (ReadDelay > TimeSpan.Zero) await Task.Delay(ReadDelay);
        SeenSequence = sequence;
        if (payload is ClipboardPayload.Text text && !ReadsFormats) payload = text with { Formats = null };
        return payload is null ? null : payload with { Sequence = sequence };
    }

    public void WriteText(string text) => Write(new ClipboardPayload.Text(text));

    public Task WriteImageAsync(byte[] png)
    {
        Write(new ClipboardPayload.Image(png));
        return Task.CompletedTask;
    }

    public void WriteFiles(string[] paths) => Write(new ClipboardPayload.Files(paths));

    private void Write(ClipboardPayload payload)
    {
        WriteOwn();
        Written?.Invoke(this, payload);
    }

    private void WriteOwn()
    {
        (_foreign, Received) = (null, null);
        SeenSequence = ++Sequence;
        Notify();
    }

    public void SkipUnseen() => SeenSequence = Sequence;

    public Task<IReadOnlyList<ClipboardRawFormatEntry>> PrepareAsync(ClipboardPayload payload) =>
        Task.FromResult(ClipboardSyncContent.Entries(payload) ?? [new ClipboardRawFormatEntry(0, "PNG", ClipboardRawFormatFlags.None, ((ClipboardPayload.Image)payload).Png)]);

    public bool TryWrite(IReadOnlyList<ClipboardRawFormatEntry> entries)
    {
        if (BusyAttempts > 0)
        {
            BusyAttempts--;
            return false;
        }
        if (Sequence != SeenSequence) return false;
        WriteOwn();
        Received = entries;
        ReceivedCount++;
        return true;
    }

    public bool TryWriteSecret(string text)
    {
        WriteOwn();
        return true;
    }

    private void Notify()
    {
        if (!HoldsNotifications) SynchronizationContext.Current!.Post(_ => Changed?.Invoke(this, EventArgs.Empty), null);
    }

    public byte[]? Data(string format) => Received?.FirstOrDefault(entry => entry.CustomFormatName == format)?.Data;

    public byte[]? Data(uint format) => Received?.FirstOrDefault(entry => entry.CustomFormatName is null && entry.StandardFormatId == format)?.Data;

    public string? ReceivedText => Data(13) is { } data ? Encoding.Unicode.GetString(data).TrimEnd('\0') : null;

    public string[]? ReceivedFiles => Data(15) is { } data ? Encoding.Unicode.GetString(data, 20, data.Length - 20).Split('\0', StringSplitOptions.RemoveEmptyEntries) : null;
}

/// <summary>一台装着 PastePlus 的 Windows 电脑：除了剪贴板和前台窗口，其余都是真的。</summary>
internal sealed class SyncDesktop : IDisposable, IForegroundApp, IPasteTarget, ISyncPlatform
{
    private readonly SyncTestBench _bench;
    private readonly SyncUiThread _ui = new();
    private readonly HistoryStore _store;

    /// <param name="secrets">代替默认的密钥存放处，用来模拟读不出来。</param>
    /// <param name="sharesAddresses">是否告诉另一台自己的地址，那样它就可以绕过测试用的线路直接连过来。</param>
    public SyncDesktop(SyncTestBench bench, string name, ISyncSecretStore? secrets, bool sharesAddresses)
    {
        (_bench, Name) = (bench, name);
        var root = bench.NewFolder();
        Directory = Path.Combine(root, "Sync");
        var images = new ImageFileStore(Path.Combine(root, "Images"));
        _store = HistoryStore.Open(Path.Combine(root, "database.sqlite3"), images, TimeProvider.System);
        Settings = new SettingsService(_store);
        History = new HistoryService(_store, images, Settings, Clipboard, this, this);
        Controller = _ui.Invoke(() => new SyncController(Settings, History, Clipboard, this, Directory, directory =>
        {
            OpenCount++;
            return new SyncConfiguration
            {
                Directory = directory, Secrets = secrets ?? new SyncMemorySecrets(), DeviceName = name, Host = name,
                Port = 0, IsLoopbackOnly = true, SharesAddresses = sharesAddresses,
                Timing = new SyncTiming { Heartbeat = 0.6, Probe = 2, Housekeeping = 0.1, Retry = [(double.PositiveInfinity, 0.15)] },
            };
        }));
        Settings.Changed += (_, _) => _ui.Post(_ => Controller.SettingsDidChange(), null);
        History.Start();
    }

    public string Name { get; }
    public string Directory { get; }
    public SyncFakeClipboard Clipboard { get; } = new();
    public SettingsService Settings { get; }
    public HistoryService History { get; }
    public SyncController Controller { get; }
    public int OpenCount { get; private set; }

    /// <summary>剪贴板变化时，这台电脑上的人在做什么。</summary>
    public ClipboardActivity Now { get; set; } = new(0, "notepad.exe", IsWriterInUse: true, IsPressing: true);

    /// <summary>前台应用。PastePlus 自己在前台时看不出来，是 null。</summary>
    public string? Application { get; set; } = "记事本";

    public T Read<T>(Func<SyncDesktop, T> read) => _ui.Invoke(() => read(this));

    public void Do(Action<SyncDesktop> action) => _ui.Invoke(() => action(this));

    public Task DoAsync(Func<SyncDesktop, Task> action) => _ui.InvokeAsync(() => action(this));

    public Task Until(string what, Func<SyncDesktop, bool> condition, double within = 15, [CallerLineNumber] int line = 0) =>
        _bench.UntilAsync($"{Name}：{what}", () => Read(condition), within, line);

    public Task ReceivedTextAsync(string text, [CallerLineNumber] int line = 0) => Until($"能粘贴“{text}”", me => me.Clipboard.ReceivedText == text, line: line);

    public void Copy(string text) => Do(me => me.Clipboard.CopyElsewhere(new ClipboardPayload.Text(text)));

    public void Copy(ClipboardPayload payload) => Do(me => me.Clipboard.CopyElsewhere(payload));

    public IReadOnlyList<ClipboardRecord> Records => History.Query(new HistoryQuery()).Records;

    /// <summary>历史面板里列出来的样子，还没传完的内容也占着位置。</summary>
    public IReadOnlyList<HistoryEntry> Entries =>
        new HistoryTimeline(new HistoryQuery(), Controller.Incoming.Select(transfer => transfer.Item)).Append(History.Query(new HistoryQuery()));

    /// <summary>把两台电脑连成一个空间。</summary>
    /// <param name="wire">两台之间要夹一条线路时给出，没有别的路可走。</param>
    public static async Task<(SyncDesktop A, SyncDesktop B)> PairAsync(SyncTestBench bench, Func<SyncEndpoint, SyncTestCable>? wire = null)
    {
        var (a, b) = (bench.Desktop("甲", sharesAddresses: wire is null), bench.Desktop("乙", sharesAddresses: wire is null));
        a.Do(me => me.Controller.CreateSpace());
        await a.Until("建好同步空间", me => me.Controller.Status is { IsConfigured: true, Port: not null });
        string? code = null;
        await a.DoAsync(async me => code = await me.Controller.RecoveryCodeAsync());
        var address = new SyncEndpoint("127.0.0.1", (ushort)a.Read(me => me.Controller.Status.Port!.Value));
        if (wire is not null) address = wire(address).Endpoint;
        b.Do(me => me.Controller.JoinSpace(code!, address));
        foreach (var desktop in new[] { a, b })
        {
            await desktop.Until("连上另一台", me => me.Controller.Status.Devices.Any(device => device.Connection != SyncConnection.Offline));
        }
        return (a, b);
    }

    SourceApp? IForegroundApp.Current() => Application is { } name ? new(name, @"C:\Windows\notepad.exe") : null;

    WindowHandle IPasteTarget.CaptureForeground() => new(1);

    Task<PasteOutcome> IPasteTarget.PasteIntoAsync(WindowHandle target) => Task.FromResult(PasteOutcome.Pasted);

    ClipboardActivity ISyncPlatform.Activity() => Now;

    double ISyncPlatform.SecondsSinceInput() => Now.SecondsSinceInput;

    string? ISyncPlatform.Fingerprint(SyncImage image) => SyncFingerprint.Pixels(30, 20, image.Data);

    /// <summary>假的 JPEG 解码：换成一张能认出来的 PNG。</summary>
    Task<byte[]?> ISyncPlatform.ToPngAsync(byte[] image) => Task.FromResult<byte[]?>(image is [0xFF, 0xD8, ..] ? TestData.Png(30, 20, 0xD8) : null);

    public void Dispose()
    {
        Do(me => me.Controller.ShutDown());
        History.DisposeAsync().AsTask().GetAwaiter().GetResult();
        _ui.Dispose();
        _store.Dispose();
    }
}
