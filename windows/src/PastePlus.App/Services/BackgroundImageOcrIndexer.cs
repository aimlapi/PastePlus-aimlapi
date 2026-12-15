using PastePlus.Core.Diagnostics;
using PastePlus.Core.Records;
using PastePlus.Core.Services;
using PastePlus.Core.Storage;

namespace PastePlus.App.Services;

/// <summary>
/// 后台低优先级离线图片 OCR 索引器：开启后逐条为未建立索引的图片补全 ocr_text，使历史搜索可直接命中截图内容。
/// </summary>
internal sealed class BackgroundImageOcrIndexer : IDisposable
{
    private readonly HistoryStore _store;
    private readonly HistoryService _history;
    private readonly SettingsService _settings;
    private readonly SemaphoreSlim _gate = new(1, 1);
    private readonly CancellationTokenSource _shutdown = new();
    private int _disposed;

    public BackgroundImageOcrIndexer(HistoryStore store, HistoryService history, SettingsService settings)
    {
        _store = store;
        _history = history;
        _settings = settings;
    }

    public void Trigger(TimeSpan? delay = null)
    {
        if (Volatile.Read(ref _disposed) != 0 || !_settings.Current.IndexClipboardImagesWithOcr)
            return;

        _ = Task.Run(async () =>
        {
            var token = _shutdown.Token;
            if (delay is { } wait && wait > TimeSpan.Zero)
            {
                await Task.Delay(wait, token).ConfigureAwait(false);
            }
            await DrainOnceAsync(token).ConfigureAwait(false);
        });
    }

    private async Task DrainOnceAsync(CancellationToken token)
    {
        if (!await _gate.WaitAsync(0, token).ConfigureAwait(false))
            return;

        try
        {
            while (!token.IsCancellationRequested && _settings.Current.IndexClipboardImagesWithOcr)
            {
                var pending = _store.FetchUnindexedImages(6);
                if (pending.Count == 0)
                    break;

                bool indexedAnyText = false;
                foreach (var record in pending)
                {
                    if (token.IsCancellationRequested || !_settings.Current.IndexClipboardImagesWithOcr)
                        break;

                    string? text = null;
                    try
                    {
                        var path = _history.ImageFilePath(record);
                        if (path is not null && File.Exists(path))
                        {
                            var bytes = await File.ReadAllBytesAsync(path, token).ConfigureAwait(false);
                            if (bytes.Length > 0)
                            {
                                text = (await OcrService.RecognizeAsync(bytes).ConfigureAwait(false)).Trim();
                            }
                        }
                    }
                    catch (OperationCanceledException) when (token.IsCancellationRequested)
                    {
                        throw;
                    }
                    catch (Exception error)
                    {
                        Log.Warn($"后台图片 OCR 索引跳过（{record.Id:N}）：{error.Message}");
                    }

                    // 即使未识别出文字也写入时间戳，避免同一张纯图重复扫描。
                    _store.UpdateImageOcrText(record.Id, text, DateTimeOffset.UtcNow);
                    if (!string.IsNullOrWhiteSpace(text))
                        indexedAnyText = true;
                }

                if (indexedAnyText)
                    _history.NotifyStoreUpdated();

                await Task.Delay(80, token).ConfigureAwait(false);
            }
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested)
        {
        }
        catch (Exception error)
        {
            Log.Error("后台图片 OCR 索引失败", error);
        }
        finally
        {
            _gate.Release();
        }
    }

    public void Dispose()
    {
        if (Interlocked.Exchange(ref _disposed, 1) != 0)
            return;
        try { _shutdown.Cancel(); }
        catch (ObjectDisposedException) { }
        _shutdown.Dispose();
        _gate.Dispose();
    }
}
