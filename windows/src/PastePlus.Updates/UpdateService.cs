using PastePlus.Core.Diagnostics;
using Velopack;

namespace PastePlus.Updates;

public enum UpdateStatus
{
    /// <summary>不是通过安装包安装的（例如在 IDE 里调试），不检查更新。</summary>
    Unavailable,
    Idle,
    Checking,
    Downloading,
    UpToDate,
    /// <summary>定时检查发现了新版本，但没开“自动下载并安装”，等用户决定。</summary>
    Available,
    /// <summary>新版本已下载完成，重启即可完成更新。</summary>
    ReadyToRestart,
    Failed,
}

public sealed record UpdateState(UpdateStatus Status, string? Version = null, string? Message = null, int Progress = 0, DownloadProgress? Download = null);

/// <summary>
/// 自动更新流程（与 mac 一致）：启动 30 秒后检查一次，之后每小时检查一次。
/// 开了“自动下载并安装”时发现新版本就静默下载，由 App 在空闲时安装并重新打开；
/// 没开时只报告有新版本，用户点“下载并安装”才下载。用户一直不重启的话，退出程序时自动应用。
/// </summary>
public sealed class UpdateService : IDisposable
{
    public static readonly TimeSpan FirstCheckDelay = TimeSpan.FromSeconds(30);
    public static readonly TimeSpan CheckInterval = TimeSpan.FromHours(1);

    /// <summary>解析 PASTEPLUS_DISABLE_UPDATES 环境变量；仅值为 1 / true / yes 时跳过后台自动检查。</summary>
    public static bool IsBackgroundCheckDisabled(string? value)
    {
        if (string.IsNullOrWhiteSpace(value)) return false;
        var trimmed = value.Trim();
        return string.Equals(trimmed, "1", StringComparison.Ordinal)
            || string.Equals(trimmed, "true", StringComparison.OrdinalIgnoreCase)
            || string.Equals(trimmed, "yes", StringComparison.OrdinalIgnoreCase);
    }

    private readonly UpdateManager _manager;
    private readonly SignedFeedSource? _source;
    private readonly CancellationTokenSource _shutdown = new();
    private readonly SemaphoreSlim _checking = new(1, 1);
    private volatile UpdateInfo? _pending;
    private readonly bool _detailedProgress;

    private volatile string? _downloading;
    private volatile bool _automaticChecks = true;
    private volatile bool _automaticInstall = true;
    private volatile UpdateState _state;
    private int _backgroundChecksStarted;
    private int _downloadRequested;

    /// <summary>为 false 时定时检查跳过（设置 › 关于与支持 › 自动检查更新）。手动检查不受影响。</summary>
    public bool AutomaticChecks { get => _automaticChecks; set => _automaticChecks = value; }

    /// <summary>为 false 时定时检查只报告有新版本，不下载（设置 › 关于与支持 › 自动下载并安装）。</summary>
    public bool AutomaticInstall { get => _automaticInstall; set => _automaticInstall = value; }

    /// <summary>为 true 时同时检查 <c>win-beta</c> 更新通道。</summary>
    public bool IncludeBeta
    {
        get => _source?.IncludeBeta ?? false;
        set
        {
            if (_source is not null) _source.IncludeBeta = value;
            if (!value && State.Status == UpdateStatus.Available && PastePlus.Core.Services.UpdateAnnouncementPolicy.IsBetaVersion(State.Version))
            {
                SetState(new UpdateState(UpdateStatus.Idle));
            }
        }
    }

    /// <param name="source">传入时用它的字节级进度（已下载 / 总大小 / 速度）代替 Velopack 的百分比。</param>
    public UpdateService(UpdateManager manager, SignedFeedSource? source = null)
    {
        _manager = manager;
        _source = source;
        _detailedProgress = source is not null;
        if (source is not null)
            source.DownloadProgressChanged += progress =>
            {
                if (_downloading is { } version) SetState(new UpdateState(UpdateStatus.Downloading, version, Progress: progress.Percent, Download: progress));
            };
        _state = manager.IsInstalled
            ? new UpdateState(UpdateStatus.Idle)
            : new UpdateState(UpdateStatus.Unavailable, Message: L("开发版本不检查更新", "Development builds do not check for updates"));
    }

    public UpdateState State => _state;

    /// <summary>当前运行的版本号；开发运行时为 null。</summary>
    public string? CurrentVersion => _manager.CurrentVersion?.ToString();

    /// <summary>状态变化时触发（在后台线程），界面需要切回 UI 线程再刷新。</summary>
    public event EventHandler<UpdateState>? StateChanged;

    public void StartBackgroundChecks()
    {
        if (State.Status == UpdateStatus.Unavailable) return;
        if (Interlocked.Exchange(ref _backgroundChecksStarted, 1) != 0) return;
        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(FirstCheckDelay, _shutdown.Token);
                using var timer = new PeriodicTimer(CheckInterval);
                do
                {
                    if (AutomaticChecks) await CheckAndDownloadAsync(download: AutomaticInstall);
                }
                while (await timer.WaitForNextTickAsync(_shutdown.Token));
            }
            catch (OperationCanceledException)
            {
                // 程序退出
            }
        });
    }

    /// <summary>
    /// 检查更新；<paramref name="download"/> 为 true 时发现新版本就下载。设置页的“检查更新”按钮也调用这里（总是下载）。
    /// </summary>
    public async Task CheckAndDownloadAsync(bool download = true)
    {
        if (State.Status is UpdateStatus.Unavailable or UpdateStatus.ReadyToRestart) return;
        if (download) Interlocked.Exchange(ref _downloadRequested, 1);
        if (!await _checking.WaitAsync(0)) return; // 已经在检查中

        var followUpDownload = false;
        try
        {
            var shouldDownload = download || Interlocked.Exchange(ref _downloadRequested, 0) != 0;
            SetState(new UpdateState(UpdateStatus.Checking));
            var update = await _manager.CheckForUpdatesAsync();
            if (update is null)
            {
                SetState(new UpdateState(UpdateStatus.UpToDate));
                return;
            }

            var version = update.TargetFullRelease.Version.ToString();
            if (!shouldDownload && Interlocked.Exchange(ref _downloadRequested, 0) == 0)
            {
                Log.Info($"发现新版本 {version}（未开启自动下载）");
                SetState(new UpdateState(UpdateStatus.Available, version, update.TargetFullRelease.NotesMarkdown));
                if (Interlocked.Exchange(ref _downloadRequested, 0) == 0) return;
            }
            SetState(new UpdateState(UpdateStatus.Downloading, version));
            _downloading = version;
            try
            {
                await _manager.DownloadUpdatesAsync(
                    update,
                    progress => { if (!_detailedProgress) SetState(new UpdateState(UpdateStatus.Downloading, version, Progress: progress)); },
                    _shutdown.Token);
            }
            finally { _downloading = null; }

            _pending = update;
            Log.Info($"新版本 {version} 已下载，等待重启");
            SetState(new UpdateState(UpdateStatus.ReadyToRestart, version, update.TargetFullRelease.NotesMarkdown));
        }
        catch (OperationCanceledException) when (_shutdown.IsCancellationRequested)
        {
            // 程序退出时取消下载，不向已关闭的界面报告错误。
        }
        catch (Exception error)
        {
            // 网络错误、验签失败等都只记录下来，不打断使用；下次定时检查会重试。
            Log.Error("检查更新失败", error);
            SetState(new UpdateState(UpdateStatus.Failed, Message: error.Message));
        }
        finally
        {
            if (!_shutdown.IsCancellationRequested &&
                State.Status is not (UpdateStatus.Unavailable or UpdateStatus.ReadyToRestart) &&
                Interlocked.Exchange(ref _downloadRequested, 0) != 0)
            {
                followUpDownload = true;
            }
            _checking.Release();
        }

        if (followUpDownload)
        {
            await CheckAndDownloadAsync(download: true);
        }
    }

    /// <summary>
    /// 安排在当前进程正常退出后安装已下载的版本并重新打开。<paramref name="automatic"/>：空闲时自动安装，
    /// 新进程带 <c>--updated</c> 启动，安静地回到托盘并发通知“已更新到 vX”（mac announceFinishedAutomaticUpdateIfNeeded）。
    /// 不直接调用 <c>ApplyUpdatesAndRestart</c>（其内部会立刻 <c>Environment.Exit(0)</c>，在 WinUI 3 UI 回调里强退容易触发快速失败），
    /// 由调用方在返回 true 后走正常 <c>Shutdown() + Exit()</c> 退出消息循环。
    /// </summary>
    public bool RestartToApply(bool automatic = false)
    {
        var pending = _pending;
        if (pending is null) return false;
        Log.Info($"安装新版本 {pending.TargetFullRelease.Version}（{(automatic ? "空闲时自动" : "用户确认")}）");
        _manager.WaitExitThenApplyUpdates(
            pending.TargetFullRelease,
            silent: true,
            restart: true,
            restartArgs: automatic ? ["--updated"] : null);
        return true;
    }

    /// <summary>程序退出前调用：有已下载的更新就在退出后静默应用，不自动重启。</summary>
    public void ApplyOnExitIfReady()
    {
        var pending = _pending;
        if (pending is not null) _manager.WaitExitThenApplyUpdates(pending.TargetFullRelease, silent: true, restart: false);
    }

    private void SetState(UpdateState state)
    {
        _state = state;
        if (StateChanged is not { } handlers) return;
        foreach (EventHandler<UpdateState> handler in handlers.GetInvocationList())
        {
            try
            {
                handler(this, state);
            }
            catch (Exception error)
            {
                Log.Error("更新状态监听处理异常", error);
            }
        }
    }

    public void Dispose()
    {
        // 检查任务退出前仍会使用令牌和信号量，不能在这里提前释放。
        _shutdown.Cancel();
        _source?.Dispose();
    }
}
