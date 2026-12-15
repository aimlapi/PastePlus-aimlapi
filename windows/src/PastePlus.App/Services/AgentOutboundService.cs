using System.Diagnostics;
using System.Text;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Models;
using PastePlus.Core.Platform;
using PastePlus.Core.Services;
using PastePlus.Core.Settings;
using PastePlus.Native.Clipboard;
using Path = System.IO.Path;

namespace PastePlus.App.Services;

/// <summary>
/// 负责向已注册桌面 AI 应用发送内容，或生成 CLI Agent 可识别的 @path 引用文本（纯 Native AOT，无反射）。
/// </summary>
internal static class AgentOutboundService
{
    private static readonly TimeSpan ExportTtl = TimeSpan.FromHours(24);

    public static string ExportsDirectory => Path.Combine(Path.GetTempPath(), "PastePlus", "AgentExports");

    public static IReadOnlyList<AgentDescriptor> EnabledAgents(AppSettings settings)
    {
        var merged = AgentRegistry.MergedDescriptors(settings.CustomAgentDescriptors)
            .Where(a => a.IsEnabled)
            .ToList();

        if (!string.IsNullOrWhiteSpace(settings.PreferredOutboundAgentID))
        {
            merged.Sort((a, b) =>
            {
                bool aPref = string.Equals(a.Id, settings.PreferredOutboundAgentID, StringComparison.OrdinalIgnoreCase);
                bool bPref = string.Equals(b.Id, settings.PreferredOutboundAgentID, StringComparison.OrdinalIgnoreCase);
                if (aPref != bPref) return aPref ? -1 : 1;
                return 0;
            });
        }
        return merged;
    }

    public static AgentDescriptor ResolvePreferredAgent(AppSettings settings)
    {
        var agents = EnabledAgents(settings);
        return agents.Count > 0 ? agents[0] : AgentRegistry.BuiltInDescriptors[0];
    }

    /// <summary>将历史记录落盘为临时文件并把 @path 引用写入剪贴板（必须在 UI 线程调用以写入文本剪贴板）。</summary>
    public static async Task<string> CopyCliPathReferenceAsync(
        ClipboardRecord record,
        HistoryService history,
        WindowsClipboard clipboard,
        AgentPathReferenceStyle style = AgentPathReferenceStyle.AtPrefix)
    {
        string path = await MaterializeRecordAsync(record, history).ConfigureAwait(true);
        string formatted = style.Format(path);
        clipboard.WriteText(formatted);
        return formatted;
    }

    /// <summary>将内存 PNG（如钉图未入库图片）落盘并写入 @path 引用（必须在 UI 线程调用）。</summary>
    public static async Task<string> CopyCliPathReferenceFromPngAsync(
        byte[] png,
        WindowsClipboard clipboard,
        AgentPathReferenceStyle style = AgentPathReferenceStyle.AtPrefix)
    {
        if (png is null || png.Length == 0)
            throw new InvalidOperationException(L("没有可导出的图片数据。", "No image data to export."));

        string path = await WriteExportBytesAsync(png, ".png").ConfigureAwait(true);
        string formatted = style.Format(path);
        clipboard.WriteText(formatted);
        return formatted;
    }

    /// <summary>发送历史记录给指定 AI Agent；CLI 工具写入 @path 引用，桌面应用尽量激活并自动粘贴。</summary>
    public static async Task<string> SendToAgentAsync(
        ClipboardRecord record,
        AgentDescriptor agent,
        HistoryService history,
        WindowsClipboard clipboard,
        IPasteTarget pasteTarget)
    {
        bool supportsDesktopPaste = agent.Capabilities.HasFlag(AgentCapabilities.AcceptsImagePaste)
            || agent.Capabilities.HasFlag(AgentCapabilities.AcceptsTextPaste);

        if (agent.Capabilities.HasFlag(AgentCapabilities.AcceptsCliPathReference) && !supportsDesktopPaste)
        {
            await CopyCliPathReferenceAsync(record, history, clipboard, agent.PathReferenceStyle).ConfigureAwait(true);
            return L($"已复制 {agent.DisplayName} 引用路径（可直接粘贴到终端）。", $"Copied {agent.DisplayName} path reference.");
        }

        await history.CopyAsync(record).ConfigureAwait(true);
        if (FindRunningWindow(agent) is { } window)
        {
            var outcome = await pasteTarget.PasteIntoAsync(window).ConfigureAwait(true);
            if (outcome == PasteOutcome.Pasted)
                return L($"已发送到 {agent.DisplayName}。", $"Sent to {agent.DisplayName}.");
        }

        return L($"已复制内容，请切到 {agent.DisplayName} 后粘贴（Ctrl+V）。", $"Copied to clipboard. Switch to {agent.DisplayName} and paste.");
    }

    /// <summary>发送钉图（PNG）给指定 AI Agent。</summary>
    public static async Task<string> SendPngToAgentAsync(
        byte[] png,
        AgentDescriptor agent,
        Func<byte[], Task> copyPng,
        WindowsClipboard clipboard,
        IPasteTarget pasteTarget)
    {
        bool supportsDesktopPaste = agent.Capabilities.HasFlag(AgentCapabilities.AcceptsImagePaste)
            || agent.Capabilities.HasFlag(AgentCapabilities.AcceptsTextPaste);

        if (agent.Capabilities.HasFlag(AgentCapabilities.AcceptsCliPathReference) && !supportsDesktopPaste)
        {
            await CopyCliPathReferenceFromPngAsync(png, clipboard, agent.PathReferenceStyle).ConfigureAwait(true);
            return L($"已复制 {agent.DisplayName} 引用路径（可直接粘贴到终端）。", $"Copied {agent.DisplayName} path reference.");
        }

        await copyPng(png).ConfigureAwait(true);
        if (FindRunningWindow(agent) is { } window)
        {
            var outcome = await pasteTarget.PasteIntoAsync(window).ConfigureAwait(true);
            if (outcome == PasteOutcome.Pasted)
                return L($"已发送到 {agent.DisplayName}。", $"Sent to {agent.DisplayName}.");
        }

        return L($"已复制图片，请切到 {agent.DisplayName} 后粘贴（Ctrl+V）。", $"Copied image. Switch to {agent.DisplayName} and paste.");
    }

    private static WindowHandle? FindRunningWindow(AgentDescriptor agent)
    {
        foreach (var hint in agent.WindowsExecutableHints)
        {
            var processName = Path.GetFileNameWithoutExtension(hint);
            if (string.IsNullOrWhiteSpace(processName)) continue;

            try
            {
                foreach (var process in Process.GetProcessesByName(processName))
                {
                    try
                    {
                        if (process.MainWindowHandle != 0)
                            return new WindowHandle(process.MainWindowHandle);
                    }
                    finally
                    {
                        process.Dispose();
                    }
                }
            }
            catch (Exception error)
            {
                Log.Warn($"查找 AI 窗口失败（{processName}）：{error.Message}");
            }
        }
        return null;
    }

    private static async Task<string> MaterializeRecordAsync(ClipboardRecord record, HistoryService history)
    {
        if (record.Kind == ClipboardKind.File && record.FilePaths.Length > 0)
        {
            return record.FilePaths[0];
        }

        if (record.Kind == ClipboardKind.Image)
        {
            var sourcePath = history.ImageFilePath(record);
            if (sourcePath is null || !File.Exists(sourcePath))
                throw new FileNotFoundException(L("图片文件已不存在。", "Image file no longer exists."));
            var ext = Path.GetExtension(sourcePath);
            if (string.IsNullOrWhiteSpace(ext)) ext = ".png";
            var bytes = await File.ReadAllBytesAsync(sourcePath).ConfigureAwait(false);
            return await WriteExportBytesAsync(bytes, ext).ConfigureAwait(false);
        }

        var text = record.Text ?? record.UrlString ?? record.Preview;
        if (string.IsNullOrWhiteSpace(text))
            throw new InvalidOperationException(L("没有可导出的文本内容。", "No text content to export."));

        return await WriteExportBytesAsync(Encoding.UTF8.GetBytes(text), ".txt").ConfigureAwait(false);
    }

    private static async Task<string> WriteExportBytesAsync(byte[] bytes, string extension)
    {
        var dir = ExportsDirectory;
        Directory.CreateDirectory(dir);
        PruneExpiredExports(dir);

        var shortId = Guid.NewGuid().ToString("N")[..8];
        var fileName = $"pasteplus-{DateTimeOffset.UtcNow:yyyyMMdd-HHmmss}-{shortId}{extension}";
        var fullPath = Path.Combine(dir, fileName);
        await File.WriteAllBytesAsync(fullPath, bytes).ConfigureAwait(false);
        return fullPath;
    }

    private static void PruneExpiredExports(string dir)
    {
        try
        {
            var cutoff = DateTime.UtcNow - ExportTtl;
            foreach (var file in Directory.EnumerateFiles(dir))
            {
                try
                {
                    if (File.GetLastWriteTimeUtc(file) < cutoff)
                        File.Delete(file);
                }
                catch
                {
                }
            }
        }
        catch
        {
        }
    }
}
