using System.Threading.Channels;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Models;
using PastePlus.Core.Platform;
using PastePlus.Core.Records;
using PastePlus.Core.Settings;
using PastePlus.Core.Storage;

namespace PastePlus.Core.Services;

/// <summary>
/// 剪贴板历史的应用服务：监听剪贴板入库、查询、复制、粘贴、删除。
/// 只依赖平台接口，不直接调用 Win32，因此可以在任何系统上测试。
/// </summary>
public sealed class HistoryService : IAsyncDisposable
{
    /// <summary>剪贴板连续变化时等待的时间，有些应用会分几次写入同一份内容。</summary>
    public static readonly TimeSpan Debounce = TimeSpan.FromMilliseconds(50);

    private readonly HistoryStore _store;
    private readonly ImageFileStore _images;
    private readonly SettingsService _settings;
    private readonly IClipboard _clipboard;
    private readonly IForegroundApp _foreground;
    private readonly IPasteTarget _pasteTarget;
    private readonly TimeProvider _clock;
    // Channel 是线程安全的生产者/消费者队列：剪贴板事件只往里放信号，由一个后台循环串行入库。
    private readonly Channel<SourceApp?> _changes = Channel.CreateUnbounded<SourceApp?>(new() { SingleReader = true });
    private readonly CancellationTokenSource _shutdown = new();
    private readonly Lock _collectingGate = new();
    private Guid? _collectingGroupId;
    private Task? _ingestLoop;
    private int _started;
    private int _disposed;

    public HistoryService(
        HistoryStore store,
        ImageFileStore images,
        SettingsService settings,
        IClipboard clipboard,
        IForegroundApp foreground,
        IPasteTarget pasteTarget,
        TimeProvider? clock = null)
    {
        _store = store;
        _images = images;
        _settings = settings;
        _clipboard = clipboard;
        _foreground = foreground;
        _pasteTarget = pasteTarget;
        _clock = clock ?? TimeProvider.System;
    }

    /// <summary>历史有增删改时触发（在后台线程），界面收到后重新查询。</summary>
    public event EventHandler? Changed;

    /// <summary>外部剪贴板变化真实入库时触发（在后台线程），排除暂停监听、被策略拒绝与 PastePlus 自写内容。</summary>
    public event EventHandler<ClipboardRecord>? RecordCaptured;

    /// <summary>粘贴操作成功向目标窗口发送粘贴指令后触发（排除仅复制未粘贴的情况）。</summary>
    public event EventHandler<ClipboardRecord>? PasteCompleted;

    private long _version;

    /// <summary>
    /// 每次增删改加一。面板记下自己显示的是哪个版本：重新呼出时版本没变、查询条件也没变，
    /// 就直接复用已有卡片，不必重新查询和重建界面。
    /// </summary>
    public long Version => Interlocked.Read(ref _version);

    private void NotifyChanged()
    {
        Interlocked.Increment(ref _version);
        Changed?.Invoke(this, EventArgs.Empty);
    }

    /// <summary>供后台图片 OCR 索引等外部写入方通知面板刷新搜索索引。</summary>
    public void NotifyStoreUpdated() => NotifyChanged();

    public void Start()
    {
        if (Volatile.Read(ref _disposed) != 0) return;
        if (Interlocked.Exchange(ref _started, 1) != 0) return;
        _clipboard.Changed += OnClipboardChanged;
        _ingestLoop = Task.Run(() => IngestLoopAsync(_shutdown.Token));
    }

    public HistoryPage Query(HistoryQuery query, CancellationToken cancellation = default) =>
        _store.Query(query, cancellation);

    /// <summary>按主键查询单条记录（不受当前面板分页与筛选影响）。</summary>
    public ClipboardRecord? FindRecord(Guid id) => _store.FindById(id);

    public HistoryUsage Usage() => _store.Usage();

    /// <summary>图片记录在磁盘上的完整路径，用于显示缩略图。</summary>
    public string? ImageFilePath(ClipboardRecord record) =>
        record.ImagePath is null ? null : _images.Resolve(record.ImagePath);

    public async Task CopyAsync(ClipboardRecord record)
    {
        if (record.Kind == ClipboardKind.File)
        {
            if (record.FilePaths.Any(path => !File.Exists(path) && !Directory.Exists(path))) throw new FileNotFoundException(L("文件已不存在", "File no longer exists"));
            _clipboard.WriteFiles(record.FilePaths);
        }
        else if (record.Kind == ClipboardKind.Image)
        {
            var path = ImageFilePath(record);
            if (path is null || !File.Exists(path)) throw new FileNotFoundException(L("图片文件已不存在", "Image file no longer exists"), record.ImagePath);
            var previewPng = await File.ReadAllBytesAsync(path);
            if (record.ImagePath is not null && ImageFileStore.IsSourceImage(record.ImagePath))
            {
                var snapshot = _images.ReadSnapshot(record.ImagePath);
                if (snapshot is { Length: > 0 })
                {
                    try
                    {
                        await _clipboard.WriteImageSnapshotAsync(snapshot, previewPng);
                        return;
                    }
                    catch (Exception error)
                    {
                        Log.Warn($"写入剪贴板原始快照失败，已回退为普通图片：{error.Message}");
                    }
                }
            }
            await _clipboard.WriteImageAsync(previewPng);
        }
        else
        {
            _clipboard.WriteText(record.Text ?? record.UrlString ?? record.Preview);
        }
    }

    /// <summary>PastePlus 自己复制的内容（截图、拼图、识别出的文字、取色值）在历史里的来源。</summary>
    private static SourceApp PastePlusSource => new("PastePlus", Environment.ProcessPath);

    /// <summary>
    /// 复制截图或拼图：写入剪贴板后显式入库，来源记为 PastePlus。自己写入的内容监听时会跳过，不会记两次；
    /// 暂停监听时仍然记录。与 mac 的 <c>ClipboardWritePolicy.ingestOnce</c> 相同。
    /// </summary>
    public async Task CopyImageAsync(byte[] png)
    {
        await _clipboard.WriteImageAsync(png);
        await Task.Run(() => IngestAsync(new ClipboardPayload.Image(png), PastePlusSource));
    }

    /// <summary>
    /// 截图钉图主动入库（不覆盖系统剪贴板），来源记为 PastePlus；
    /// 暂停监听时仍然记录，遵循收集模式；命中去重时返回已有记录（保留原 ID 与收藏状态）；
    /// 超出预算或写库失败时返回 null，不阻塞钉图打开。
    /// </summary>
    public Task<ClipboardRecord?> IngestImageAsync(byte[] png) =>
        Task.Run(() => IngestAsync(new ClipboardPayload.Image(png), PastePlusSource));

    /// <summary>复制识别出的文字、译文或取色值：与 <see cref="CopyImageAsync"/> 相同，写入剪贴板后显式入库。</summary>
    public async Task CopyTextAsync(string text)
    {
        if (text.Length == 0) return;
        _clipboard.WriteText(text);
        await Task.Run(() => IngestAsync(new ClipboardPayload.Text(text), PastePlusSource));
    }

    /// <summary>外部 Agent 写入文字或文件：写入剪贴板后显式入库，返回历史记录；超出上限没有入库时返回 null。</summary>
    public async Task<ClipboardRecord?> CopyPayloadAsync(ClipboardPayload payload)
    {
        switch (payload)
        {
            case ClipboardPayload.Text text: _clipboard.WriteText(text.Value); break;
            case ClipboardPayload.Files files: _clipboard.WriteFiles(files.Paths); break;
            default: throw new ArgumentException("只支持文字和文件", nameof(payload));
        }
        return await Task.Run(() => IngestAsync(payload, PastePlusSource));
    }

    /// <summary>写入剪贴板后粘贴到 <paramref name="target"/>，成功后把记录移到最前。</summary>
    public async Task<PasteOutcome> PasteAsync(ClipboardRecord record, WindowHandle target)
    {
        await CopyAsync(record);
        var outcome = target.IsEmpty ? PasteOutcome.CopiedOnly : await _pasteTarget.PasteIntoAsync(target);
        _store.MarkUsed(record.Id, _clock.GetUtcNow());
        NotifyChanged();
        if (outcome == PasteOutcome.Pasted)
        {
            PasteCompleted?.Invoke(this, record);
        }
        return outcome;
    }

    public void Delete(ClipboardRecord record)
    {
        _store.Delete(record.Id);
        NotifyChanged();
    }

    /// <summary>按分类批量删除，返回删除条数。待办和二维码不受影响。</summary>
    public int DeleteRecords(HistoryDeletion deletion)
    {
        var removed = _store.DeleteRecords(deletion);
        lock (_collectingGate)
        {
            if (_collectingGroupId is { } collecting && !_store.GroupExists(collecting))
                _collectingGroupId = null;
        }
        Log.Info($"批量删除 {removed} 条（分类 {deletion.Filter}，仅收藏 {deletion.FavoritesOnly}，含收藏 {deletion.IncludingFavorites}）");
        NotifyChanged();
        return removed;
    }

    public int CountRecords(HistoryDeletion deletion) => _store.CountRecords(deletion);

    /// <summary>收藏时间决定收藏列表的顺序；取消收藏会立即移出所有收藏夹并按普通历史预算清理。</summary>
    public void ToggleFavorite(ClipboardRecord record)
    {
        _store.SetFavorite(
            record.Id,
            record.IsFavorite ? null : _clock.GetUtcNow(),
            record.IsFavorite ? _settings.Current.HistoryLimits : null);
        NotifyChanged();
    }

    // ───────────── 收藏夹（代码里沿用 group） ─────────────

    /// <summary>当前处于收集模式的收藏夹；只在本次运行内有效，退出或被删除后清空。</summary>
    public Guid? CollectingGroupId
    {
        get { lock (_collectingGate) return _collectingGroupId; }
    }

    public void StartCollecting(Guid groupId)
    {
        lock (_collectingGate) _collectingGroupId = groupId;
        NotifyChanged();
    }

    public void StopCollecting()
    {
        lock (_collectingGate)
        {
            if (_collectingGroupId is null) return;
            _collectingGroupId = null;
        }
        NotifyChanged();
    }

    public IReadOnlyList<ClipboardGroupSummary> Groups() => _store.FetchGroups();

    public IReadOnlyList<ClipboardRecord> GroupMembers(Guid groupId, int limit = 200) =>
        _store.FetchGroupMembers(groupId, limit);

    public IReadOnlyList<ClipboardRecord> ListGroupRecordsForExport(Guid groupId) =>
        _store.ListGroupRecordsForExport(groupId);

    public Dictionary<Guid, List<Guid>> GroupMembershipIndex() => _store.FetchGroupMembershipIndex();

    public ClipboardGroup CreateGroup(string name, int colorIndex, IReadOnlyList<Guid> recordIds, bool startCollecting = false)
    {
        var trimmed = name.Trim();
        var now = _clock.GetUtcNow();
        var group = new ClipboardGroup
        {
            Id = Guid.NewGuid(),
            Name = trimmed.Length == 0 ? L("新收藏夹", "New Folder") : trimmed,
            ColorIndex = ClipboardGroupPalette.Normalize(colorIndex),
            CreatedAt = now,
            UpdatedAt = now,
        };
        _store.CreateGroup(group, recordIds);
        if (startCollecting)
        {
            lock (_collectingGate) _collectingGroupId = group.Id;
        }
        NotifyChanged();
        return group;
    }

    public void UpdateGroup(Guid id, string? name = null, int? colorIndex = null, bool? collecting = null)
    {
        _store.UpdateGroup(id, name, colorIndex, _clock.GetUtcNow());
        if (collecting is { } value)
        {
            lock (_collectingGate)
            {
                if (value) _collectingGroupId = id;
                else if (_collectingGroupId == id) _collectingGroupId = null;
            }
        }
        NotifyChanged();
    }

    public void DeleteGroup(Guid id)
    {
        lock (_collectingGate)
        {
            if (_collectingGroupId == id) _collectingGroupId = null;
        }
        _store.DeleteGroup(id);
        NotifyChanged();
    }

    public void SetGroupMembership(IReadOnlyList<Guid> recordIds, Guid groupId, bool isMember)
    {
        _store.SetGroupMembership(recordIds, groupId, isMember, _clock.GetUtcNow());
        NotifyChanged();
    }

    public void SetFavoriteBatch(IReadOnlyList<ClipboardRecord> records, bool isFavorite)
    {
        var ids = records.Where(r => r.IsFavorite != isFavorite).Select(r => r.Id).ToList();
        if (ids.Count == 0) return;
        _store.SetFavoriteBatch(ids, isFavorite ? _clock.GetUtcNow() : null, isFavorite ? null : _settings.Current.HistoryLimits);
        NotifyChanged();
    }

    public int DeleteBatch(IReadOnlyList<ClipboardRecord> records)
    {
        var removed = _store.DeleteBatch(records.Select(r => r.Id).ToList());
        if (removed > 0) NotifyChanged();
        return removed;
    }

    /// <summary>只读预览新历史配额将清理的记录数与释放空间，不修改数据库。</summary>
    public CleanupResult PreviewCleanup(ClipboardHistoryLimits limits) => _store.PreviewCleanup(limits);

    /// <summary>按天数等预算清理过期记录。启动时和之后每天调用一次。</summary>
    public CleanupResult RunMaintenance()
    {
        var result = _store.EnforceBudgets(_settings.Current.HistoryLimits);
        if (result.RecordCount > 0)
        {
            Log.Info($"预算清理：删除 {result.RecordCount} 条（{result.Reason}）");
            NotifyChanged();
        }
        return result;
    }

    private void OnClipboardChanged(object? sender, EventArgs e)
    {
        // 来源应用必须在事件发生时立刻记录，等防抖结束时前台可能已经换了。
        _changes.Writer.TryWrite(_foreground.Current());
    }

    private async Task IngestLoopAsync(CancellationToken cancellation)
    {
        try
        {
            while (await _changes.Reader.WaitToReadAsync(cancellation))
            {
                await Task.Delay(Debounce, _clock, cancellation);
                // 防抖：只处理这段时间内最后一次变化。
                SourceApp? source = null;
                while (_changes.Reader.TryRead(out var latest)) source = latest;
                await IngestCurrentAsync(source);
            }
        }
        catch (OperationCanceledException)
        {
            // 正常退出
        }
    }

    /// <summary>读取当前剪贴板并入库。暂停监听时直接跳过。</summary>
    internal Task IngestCurrentAsync(SourceApp? source) =>
        _settings.Current.IsMonitoringPaused ? Task.CompletedTask : IngestAsync(null, source, isExternalCapture: true);

    private async Task<ClipboardRecord?> IngestAsync(ClipboardPayload? payload, SourceApp? source, bool isExternalCapture = false)
    {
        var settings = _settings.Current;
        try
        {
            payload ??= await _clipboard.ReadAsync(settings.HistoryLimits);
            if (payload is null) return null;

            var record = ClipboardRecordFactory.Create(payload, settings.HistoryLimits, _clock.GetUtcNow(), source);
            var imagePayload = payload as ClipboardPayload.Image;
            var imageBytes = imagePayload?.Png;
            var rawSnapshot = imagePayload?.RawSnapshot is { Length: > 0 } s ? s : null;
            var persisted = _store.Upsert(record, settings.HistoryLimits, addingToGroup: CollectingGroupId, imageBytes: imageBytes, rawSnapshot: rawSnapshot);
            NotifyChanged();
            if (isExternalCapture && persisted is not null)
            {
                RecordCaptured?.Invoke(this, persisted);
            }
            return persisted;
        }
        catch (ClipboardRejectedException rejected)
        {
            Log.Info($"跳过剪贴板内容：{rejected.Message}");
            return null;
        }
        catch (Exception error)
        {
            Log.Error("剪贴板入库失败", error);
            return null;
        }
    }

    public async ValueTask DisposeAsync()
    {
        if (Interlocked.Exchange(ref _disposed, 1) != 0) return;
        _clipboard.Changed -= OnClipboardChanged;
        _changes.Writer.TryComplete();
        // ConfigureAwait(false)：退出时界面线程会同步等待这里完成，后续代码不能再排队回界面线程，否则会互相等待。
        await _shutdown.CancelAsync().ConfigureAwait(false);
        if (_ingestLoop is null)
        {
            _shutdown.Dispose();
            return;
        }

        var completed = false;
        try
        {
            await _ingestLoop.WaitAsync(TimeSpan.FromSeconds(2)).ConfigureAwait(false);
            completed = true;
        }
        catch (TimeoutException)
        {
            Log.Warn("退出等待剪贴板入库循环超时（2 秒），已跳过等待");
        }
        catch (OperationCanceledException)
        {
            completed = true;
        }

        if (completed)
        {
            _shutdown.Dispose();
        }
        else
        {
            _ = _ingestLoop.ContinueWith(
                static (_, state) => ((CancellationTokenSource)state!).Dispose(),
                _shutdown,
                CancellationToken.None,
                TaskContinuationOptions.ExecuteSynchronously,
                TaskScheduler.Default);
        }
    }
}
