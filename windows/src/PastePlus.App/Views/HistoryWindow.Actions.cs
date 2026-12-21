using PastePlus.App.Services;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Models;
using PastePlus.Core.Records;
using PastePlus.Core.Services;
using PastePlus.Native.Clipboard;
using PastePlus.Native.Shell;
using PastePlus.Native.Windowing;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

/// <summary>历史卡片栏、晾衣架、托盘与收藏夹网格共用的记录导出与资源管理器定位动作。</summary>
internal static class RecordExportActions
{
    public static string RevealLabel => L("在资源管理器中显示", "Show in File Explorer");

    public static string DownloadFailedMessage =>
        L("无法保存记录，请检查文件和保存目录。", "Could not save item. Check the file and save folder.");

    public static async Task<(string Path, string Notice)> DownloadAsync(
        ClipboardRecord record,
        HistoryService history,
        SettingsService settings)
    {
        var directory = ExportPaths.ResolveExportDirectory(settings.Current);
        var format = settings.Current.ImageExportFormat;
        var savedPath = await ClipboardRecordExport.SaveAsync(
            record,
            history.ImageFilePath(record),
            directory,
            format,
            path => ImageCodec.TranscodeFileAsync(path, format));
        var savedDirectory = Path.GetDirectoryName(savedPath) is { Length: > 0 } parent ? parent : directory;
        return (savedPath, ExportPaths.SavedNotice(savedDirectory));
    }

    public static async Task<(string Path, string Notice)?> SaveAsAsync(
        ClipboardRecord record,
        nint ownerHwnd,
        HistoryService history,
        SettingsService settings,
        Action<bool>? setModalOpen = null,
        Func<bool>? isCancelled = null)
    {
        var initialDirectory = ExportPaths.ResolveExportDirectory(settings.Current);
        var format = settings.Current.ImageExportFormat;
        string? destination;
        setModalOpen?.Invoke(true);
        try
        {
            var (extension, isImage) = await Task.Run(() => (
                ClipboardRecordExport.SuggestedSaveAsExtension(record, format),
                ClipboardRecordExport.IsImageExportable(record)));
            if (isCancelled?.Invoke() == true) return null;

            var title = isImage ? L("图片另存为", "Save Image As") : L("另存为", "Save As");
            destination = SaveFileDialog.Choose(ownerHwnd, extension, title, initialDirectory);
        }
        finally
        {
            setModalOpen?.Invoke(false);
        }
        if (string.IsNullOrWhiteSpace(destination) || isCancelled?.Invoke() == true) return null;

        await ClipboardRecordExport.ExportToAsync(
            record,
            history.ImageFilePath(record),
            destination,
            format,
            path => ImageCodec.TranscodeFileAsync(path, format));
        var savedDirectory = Path.GetDirectoryName(destination) is { Length: > 0 } parent ? parent : initialDirectory;
        return (destination, ExportPaths.SavedNotice(savedDirectory));
    }
}

public sealed partial class HistoryWindow
{
    private bool _savingAs;

    private void PinSelected()
    {
        if (Selected is { } record) PinRecord(record);
    }

    private void PinRecord(ClipboardRecord record) => PinRequested?.Invoke(this, record);

    private async Task ToggleSelectedFavoriteAsync()
    {
        if (Selected is not { } record) return;
        try
        {
            await Task.Run(() => _history.ToggleFavorite(record));
            if (_destroying) return;
            ShowBanner(record.IsFavorite ? L("已取消收藏", "Removed star") : L("已收藏", "Starred"), Icons.Favorite, _palette.Warning);
        }
        catch (Exception error)
        {
            Log.Error("修改收藏失败", error);
            if (!_destroying) ShowBanner(L("无法修改收藏，请检查磁盘空间和文件权限。", "Could not update star. Check disk space and permissions."), Icons.Warning, _palette.Danger);
        }
    }

    private async Task DownloadRecordAsync(ClipboardRecord record)
    {
        try
        {
            var (savedPath, notice) = await RecordExportActions.DownloadAsync(record, _history, _settings);
            if (_destroying) return;
            if (AppWindow.IsVisible)
            {
                ShowBanner(notice, Icons.Download, _palette.Success, RecordExportActions.RevealLabel, () => FileExplorer.Reveal(savedPath));
            }
            else
            {
                Notice?.Invoke(this, notice);
            }
        }
        catch (Exception error)
        {
            Log.Error("下载记录失败", error);
            if (_destroying) return;
            if (AppWindow.IsVisible) ShowBanner(RecordExportActions.DownloadFailedMessage, Icons.Warning, _palette.Danger);
            else Notice?.Invoke(this, RecordExportActions.DownloadFailedMessage);
        }
    }

    private async Task SaveRecordAsAsync(ClipboardRecord record)
    {
        if (_destroying || _savingAs) return;
        try
        {
            var saved = await RecordExportActions.SaveAsAsync(
                record,
                Hwnd,
                _history,
                _settings,
                open =>
                {
                    _savingAs = open;
                    if (!open && !_destroying && AppWindow.IsVisible)
                    {
                        WindowHelper.BringToForeground(Hwnd);
                        ScheduleToolbarCollapse();
                    }
                },
                () => _destroying);
            if (_destroying || saved is not { } result) return;
            if (AppWindow.IsVisible)
            {
                ShowBanner(result.Notice, Icons.Save, _palette.Success, RecordExportActions.RevealLabel, () => FileExplorer.Reveal(result.Path));
            }
            else
            {
                Notice?.Invoke(this, result.Notice);
            }
        }
        catch (Exception error)
        {
            Log.Error("另存记录失败", error);
            if (_destroying) return;
            if (AppWindow.IsVisible) ShowBanner(RecordExportActions.DownloadFailedMessage, Icons.Warning, _palette.Danger);
            else Notice?.Invoke(this, RecordExportActions.DownloadFailedMessage);
        }
    }

    private async Task CopyImageOcrTextAsync(ClipboardRecord record)
    {
        if (_destroying) return;
        try
        {
            string text = record.OcrText?.Trim() ?? "";
            if (text.Length == 0)
            {
                var path = _history.ImageFilePath(record);
                var bytes = path is null
                    ? null
                    : await Task.Run(async () => File.Exists(path) ? await File.ReadAllBytesAsync(path).ConfigureAwait(false) : null);
                if (bytes is null)
                {
                    if (!_destroying) ShowBanner(L("图片文件已不存在", "Image file no longer exists"), Icons.Warning, _palette.Danger);
                    return;
                }
                text = (await OcrService.RecognizeAsync(bytes)).Trim();
                await Task.Run(() =>
                {
                    _store.UpdateImageOcrText(record.Id, text, DateTimeOffset.UtcNow);
                    _history.NotifyStoreUpdated();
                });
            }
            if (_destroying) return;
            if (text.Length == 0)
            {
                ShowBanner(L("未识别到图片文字", "No text recognized in image"), Icons.Info, _palette.TextSecondary);
                return;
            }
            await _history.CopyTextAsync(text);
            if (!_destroying) ShowBanner(L("已复制图中文字", "Copied text from image"), Icons.Ocr, _palette.Success);
        }
        catch (Exception error)
        {
            Log.Error("复制图中文字失败", error);
            if (!_destroying) ShowBanner(L($"识别失败：{error.Message}", $"OCR failed: {error.Message}"), Icons.Warning, _palette.Danger);
        }
    }

    private async Task ApplyTextTransformAsync(ClipboardRecord record, ClipboardTextTransformKind kind, bool pasteAfter = false)
    {
        if (_destroying) return;
        try
        {
            var source = ClipboardTextTransforms.SourceText(record);
            if (source is null || ClipboardTextTransforms.Apply(kind, source) is not { } result)
                return;

            if (pasteAfter)
            {
                var target = QuickActionTarget;
                HideForQuickAction();
                if (_clipboard is not null) _clipboard.WriteText(result.Output);
                else await _history.CopyTextAsync(result.Output);
                var outcome = target.IsEmpty
                    ? PastePlus.Core.Platform.PasteOutcome.CopiedOnly
                    : await _pasteTarget.PasteIntoAsync(target);
                if (outcome == PastePlus.Core.Platform.PasteOutcome.CopiedOnly && !_destroying)
                    Notice?.Invoke(this, L("已复制到剪贴板，请在目标窗口手动粘贴。", "Copied to clipboard. Paste manually in the target window."));
            }
            else
            {
                await _history.CopyTextAsync(result.Output);
                if (!_destroying) ShowBanner(result.Summary, Icons.Copy, _palette.Success);
            }
        }
        catch (Exception error)
        {
            Log.Error("文本处理失败", error);
            if (!_destroying) ShowBanner(L($"文本处理失败：{error.Message}", $"Text action failed: {error.Message}"), Icons.Warning, _palette.Danger);
        }
    }

    private async Task SendRecordToAgentAsync(ClipboardRecord record, AgentDescriptor agent)
    {
        if (_destroying || _clipboard is null) return;
        try
        {
            HideForQuickAction();
            var notice = await AgentOutboundService.SendToAgentAsync(
                record,
                agent,
                _history,
                _clipboard,
                _pasteTarget,
                _settings.Current.AgentImageMaxPixelEdge);
            if (!_destroying)
            {
                if (AppWindow.IsVisible) ShowBanner(notice, Icons.Export, _palette.Success);
                else Notice?.Invoke(this, notice);
            }
        }
        catch (Exception error)
        {
            Log.Error("发送到 AI 失败", error);
            if (!_destroying)
            {
                var message = L($"发送到 {agent.DisplayName} 失败：{error.Message}", $"Failed to send to {agent.DisplayName}: {error.Message}");
                if (AppWindow.IsVisible) ShowBanner(message, Icons.Warning, _palette.Danger);
                else Notice?.Invoke(this, message);
            }
        }
    }

    private async Task CopyRecordCliReferenceAsync(ClipboardRecord record)
    {
        if (_destroying || _clipboard is null) return;
        try
        {
            await AgentOutboundService.CopyCliPathReferenceAsync(
                record,
                _history,
                _clipboard,
                maxImagePixelEdge: _settings.Current.AgentImageMaxPixelEdge);
            if (!_destroying)
            {
                var message = L("已复制 CLI 引用 (@path)", "Copied CLI reference (@path)");
                if (AppWindow.IsVisible) ShowBanner(message, Icons.Copy, _palette.Success);
                else Notice?.Invoke(this, message);
            }
        }
        catch (Exception error)
        {
            Log.Error("复制 CLI 引用失败", error);
            if (!_destroying)
            {
                var message = L($"复制 CLI 引用失败：{error.Message}", $"Failed to copy CLI reference: {error.Message}");
                if (AppWindow.IsVisible) ShowBanner(message, Icons.Warning, _palette.Danger);
                else Notice?.Invoke(this, message);
            }
        }
    }
}
