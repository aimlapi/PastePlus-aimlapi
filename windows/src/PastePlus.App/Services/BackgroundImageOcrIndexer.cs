using PastePlus.Core.Diagnostics;
using PastePlus.Core.Models;
using PastePlus.Core.Records;
using PastePlus.Core.Services;
using PastePlus.Core.Storage;

namespace PastePlus.App.Services;

/// <summary>
/// 后台低优先级离线图片 OCR 索引器：开启后逐条为未建立索引的图片补全 ocr_text，使历史搜索可直接命中截图内容。
/// </summary>
internal sealed class BackgroundImageOcrIndexer : IDisposable
{
    private const long MaxImageFileBytes = 50L * 1024 * 1024;
    private readonly HistoryStore _store;
    private readonly HistoryService _history;
    private readonly SettingsService _settings;
    private readonly Lock _sync = new();
    private readonly CancellationTokenSource _shutdown = new();
    private Task? _activeTask;
    private bool _running;
    private bool _dirty;
    private bool _disposed;

    public BackgroundImageOcrIndexer(HistoryStore store, HistoryService history, SettingsService settings)
    {
        _store = store;
        _history = history;
        _settings = settings;
    }

    public void Trigger(TimeSpan? delay = null)
    {
        if (!_settings.Current.IndexClipboardImagesWithOcr)
            return;

        CancellationToken token;
        lock (_sync)
        {
            if (_disposed)
                return;

            _dirty = true;
            if (_running)
                return;

            try
            {
                token = _shutdown.Token;
            }
            catch (ObjectDisposedException)
            {
                return;
            }

            if (token.IsCancellationRequested)
                return;

            _running = true;
            _activeTask = Task.Run(() => RunLoopAsync(delay, token));
        }
    }

    private async Task RunLoopAsync(TimeSpan? initialDelay, CancellationToken token)
    {
        try
        {
            if (initialDelay is { } wait && wait > TimeSpan.Zero)
            {
                await Task.Delay(wait, token).ConfigureAwait(false);
            }

            while (true)
            {
                lock (_sync)
                {
                    if (_disposed || token.IsCancellationRequested || !_settings.Current.IndexClipboardImagesWithOcr)
                    {
                        _dirty = false;
                        break;
                    }
                    _dirty = false;
                }

                await DrainOnceAsync(token).ConfigureAwait(false);

                lock (_sync)
                {
                    if (!_dirty || _disposed || token.IsCancellationRequested || !_settings.Current.IndexClipboardImagesWithOcr)
                        break;
                }
            }
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested)
        {
        }
        catch (ObjectDisposedException)
        {
        }
        catch (Exception error)
        {
            Log.Error("后台图片 OCR 索引失败", error);
        }
        finally
        {
            lock (_sync)
            {
                _running = false;
                _activeTask = null;
            }
        }
    }

    private async Task DrainOnceAsync(CancellationToken token)
    {
        while (!token.IsCancellationRequested && _settings.Current.IndexClipboardImagesWithOcr)
        {
            IReadOnlyList<ClipboardRecord> pending;
            try
            {
                pending = _store.FetchUnindexedImages(6);
            }
            catch (ObjectDisposedException)
            {
                break;
            }

            if (pending.Count == 0)
                break;

            bool indexedAnyText = false;
            foreach (var record in pending)
            {
                if (token.IsCancellationRequested || !_settings.Current.IndexClipboardImagesWithOcr)
                    break;

                while (OcrService.HasActiveForegroundRequest && !token.IsCancellationRequested)
                {
                    await Task.Delay(150, token).ConfigureAwait(false);
                }
                if (token.IsCancellationRequested || !_settings.Current.IndexClipboardImagesWithOcr)
                    break;

                string? text = null;
                try
                {
                    var path = _history.ImageFilePath(record);
                    if (path is not null && File.Exists(path))
                    {
                        var info = new FileInfo(path);
                        if (info.Length > 0 && info.Length <= MaxImageFileBytes)
                        {
                            var bytes = await File.ReadAllBytesAsync(path, token).ConfigureAwait(false);
                            if (bytes.Length > 0 && !token.IsCancellationRequested)
                            {
                                text = (await OcrService.RecognizeAsync(bytes, isBackground: true, cancellationToken: token).ConfigureAwait(false)).Trim();
                            }
                        }
                        else if (info.Length > MaxImageFileBytes)
                        {
                            Log.Info($"后台图片 OCR 索引跳过超大图片（{record.Id:N}）：{info.Length} bytes");
                        }
                    }
                }
                catch (OperationCanceledException) when (token.IsCancellationRequested)
                {
                    throw;
                }
                catch (ObjectDisposedException)
                {
                    return;
                }
                catch (Exception error)
                {
                    Log.Warn($"后台图片 OCR 索引跳过（{record.Id:N}）：{error.Message}");
                }

                if (token.IsCancellationRequested)
                    break;

                // 即使未识别出文字也写入时间戳，避免同一张纯图重复扫描。
                try
                {
                    _store.UpdateImageOcrText(record.Id, text, DateTimeOffset.UtcNow);
                }
                catch (ObjectDisposedException)
                {
                    return;
                }

                if (!string.IsNullOrWhiteSpace(text))
                    indexedAnyText = true;
            }

            if (indexedAnyText && !token.IsCancellationRequested)
                _history.NotifyStoreUpdated();

            await Task.Delay(80, token).ConfigureAwait(false);
        }
    }

    public void Dispose()
    {
        Task? active;
        lock (_sync)
        {
            if (_disposed)
                return;
            _disposed = true;
            _dirty = false;
            active = _activeTask;
            try { _shutdown.Cancel(); }
            catch (ObjectDisposedException) { }
        }

        if (active is not null)
        {
            try { active.Wait(TimeSpan.FromSeconds(2)); }
            catch (AggregateException) { }
            catch (ObjectDisposedException) { }
        }

        if (active is null || active.IsCompleted)
        {
            _shutdown.Dispose();
        }
    }
}
