using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Models;
using PastePlus.Core.Platform;
using PastePlus.Core.Services;
using PastePlus.Core.Settings;
using PastePlus.Native.Capture;
using PastePlus.Native.Clipboard;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;
using Path = System.IO.Path;

namespace PastePlus.App.Services;

/// <summary>
/// 负责向已注册桌面 AI 应用发送内容，或生成 CLI Agent 可识别的 @path 引用文本（纯 Native AOT，无反射）。
/// </summary>
internal static class AgentOutboundService
{
    private const int GwlExStyle = -20;
    private const nint WsExToolWindow = 0x00000080;
    private const uint GwHwndNext = 2;
    private const uint GwOwner = 4;
    private const int SwRestore = 9;
    private const int DefaultMaxImagePixelEdge = 1600;
    private static readonly TimeSpan ExportTtl = TimeSpan.FromHours(24);

    public static string ExportsDirectory => Path.Combine(Path.GetTempPath(), "PastePlus", "AgentExports");

    public static IReadOnlyList<AgentDescriptor> EnabledAgents(AppSettings settings)
    {
        var preferredId = settings.PreferredOutboundAgentID;
        var enabled = AgentRegistry.MergedDescriptors(settings.CustomAgentDescriptors)
            .Where(a => a.IsEnabled);

        if (!string.IsNullOrWhiteSpace(preferredId))
        {
            return enabled
                .OrderByDescending(a => string.Equals(a.Id, preferredId, StringComparison.OrdinalIgnoreCase))
                .ToList();
        }
        return enabled.ToList();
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
        AgentPathReferenceStyle style = AgentPathReferenceStyle.AtPrefix,
        int maxImagePixelEdge = DefaultMaxImagePixelEdge)
    {
        string path = await MaterializeRecordAsync(record, history, maxImagePixelEdge).ConfigureAwait(true);
        string formatted = style.Format(path);
        clipboard.WriteText(formatted);
        return formatted;
    }

    /// <summary>将内存 PNG（如钉图未入库图片）落盘并写入 @path 引用（必须在 UI 线程调用）。</summary>
    public static async Task<string> CopyCliPathReferenceFromPngAsync(
        byte[] png,
        WindowsClipboard clipboard,
        AgentPathReferenceStyle style = AgentPathReferenceStyle.AtPrefix,
        int maxImagePixelEdge = DefaultMaxImagePixelEdge)
    {
        if (png is null || png.Length == 0)
            throw new InvalidOperationException(L("没有可导出的图片数据。", "No image data to export."));

        var (exportBytes, ext, _) = await DownscaleImageIfNeededAsync(png, ".png", maxImagePixelEdge).ConfigureAwait(true);
        string path = await WriteExportBytesAsync(exportBytes, ext).ConfigureAwait(true);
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
        IPasteTarget pasteTarget,
        int maxImagePixelEdge = DefaultMaxImagePixelEdge)
    {
        bool supportsDesktopPaste = agent.Capabilities.HasFlag(AgentCapabilities.AcceptsImagePaste)
            || agent.Capabilities.HasFlag(AgentCapabilities.AcceptsTextPaste);

        if (agent.Capabilities.HasFlag(AgentCapabilities.AcceptsCliPathReference) && !supportsDesktopPaste)
        {
            await CopyCliPathReferenceAsync(record, history, clipboard, agent.PathReferenceStyle, maxImagePixelEdge).ConfigureAwait(true);
            return L($"已复制 {agent.DisplayName} 引用路径（可直接粘贴到终端）。", $"Copied {agent.DisplayName} path reference.");
        }

        if (record.Kind == ClipboardKind.Image)
        {
            var downscaledPng = await DownscaleRecordImageIfNeededAsync(record, history, maxImagePixelEdge).ConfigureAwait(true);
            if (downscaledPng is not null)
                await clipboard.WriteImageAsync(downscaledPng).ConfigureAwait(true);
            else
                await history.WriteAsync(record).ConfigureAwait(true);
        }
        else
        {
            await history.WriteAsync(record).ConfigureAwait(true);
        }

        if (await Task.Run(() => FindRunningWindow(agent)).ConfigureAwait(true) is { } window)
        {
            if (IsIconic(window.Value))
                ShowWindow(window.Value, SwRestore);
            var outcome = await pasteTarget.PasteIntoAsync(window).ConfigureAwait(true);
            if (outcome == PasteOutcome.Pasted)
                return L($"已发送到 {agent.DisplayName}。", $"Sent to {agent.DisplayName}.");
        }

        if (await LaunchForPasteAsync(agent).ConfigureAwait(true) is { } opened) return opened;
        return L($"已复制内容，请切到 {agent.DisplayName} 后粘贴（Ctrl+V）。", $"Copied to clipboard. Switch to {agent.DisplayName} and paste.");
    }

    /// <summary>发送钉图（PNG）给指定 AI Agent。</summary>
    public static async Task<string> SendPngToAgentAsync(
        byte[] png,
        AgentDescriptor agent,
        Func<byte[], Task> copyPng,
        WindowsClipboard clipboard,
        IPasteTarget pasteTarget,
        int maxImagePixelEdge = DefaultMaxImagePixelEdge)
    {
        if (png is null || png.Length == 0)
            throw new InvalidOperationException(L("没有可导出的图片数据。", "No image data to export."));

        bool supportsDesktopPaste = agent.Capabilities.HasFlag(AgentCapabilities.AcceptsImagePaste)
            || agent.Capabilities.HasFlag(AgentCapabilities.AcceptsTextPaste);

        if (agent.Capabilities.HasFlag(AgentCapabilities.AcceptsCliPathReference) && !supportsDesktopPaste)
        {
            await CopyCliPathReferenceFromPngAsync(png, clipboard, agent.PathReferenceStyle, maxImagePixelEdge).ConfigureAwait(true);
            return L($"已复制 {agent.DisplayName} 引用路径（可直接粘贴到终端）。", $"Copied {agent.DisplayName} path reference.");
        }

        var (exportBytes, _, _) = await DownscaleImageIfNeededAsync(png, ".png", maxImagePixelEdge).ConfigureAwait(true);
        await copyPng(exportBytes).ConfigureAwait(true);
        if (await Task.Run(() => FindRunningWindow(agent)).ConfigureAwait(true) is { } window)
        {
            if (IsIconic(window.Value))
                ShowWindow(window.Value, SwRestore);
            var outcome = await pasteTarget.PasteIntoAsync(window).ConfigureAwait(true);
            if (outcome == PasteOutcome.Pasted)
                return L($"已发送到 {agent.DisplayName}。", $"Sent to {agent.DisplayName}.");
        }

        if (await LaunchForPasteAsync(agent).ConfigureAwait(true) is { } opened) return opened;
        return L($"已复制图片，请切到 {agent.DisplayName} 后粘贴（Ctrl+V）。", $"Copied image. Switch to {agent.DisplayName} and paste.");
    }

    /// <summary>
    /// 应用没在运行时替用户打开它，但不自动粘贴：刚启动的应用可能还停在加载或登录页，
    /// 按键会落到错误的地方。内容已在剪贴板，让用户自己按 Ctrl+V。
    /// </summary>
    private static async Task<string?> LaunchForPasteAsync(AgentDescriptor agent) => await DesktopAgentLocator.LaunchAsync(agent).ConfigureAwait(true)
        ? L($"已打开 {agent.DisplayName}，内容在剪贴板里，就绪后按 Ctrl+V 粘贴。", $"Opened {agent.DisplayName}. The content is on the clipboard; press Ctrl+V when it is ready.")
        : null;

    private static WindowHandle? FindRunningWindow(AgentDescriptor agent)
    {
        var candidatePids = new HashSet<uint>();
        foreach (var hint in agent.WindowsExecutableHints)
        {
            var processName = Path.GetFileNameWithoutExtension(hint);
            if (string.IsNullOrWhiteSpace(processName)) continue;

            Process[] processes = [];
            try
            {
                processes = Process.GetProcessesByName(processName);
                nint visibleMainWindow = 0;
                foreach (var process in processes)
                {
                    try
                    {
                        candidatePids.Add((uint)process.Id);
                        if (visibleMainWindow == 0)
                        {
                            var mainHwnd = process.MainWindowHandle;
                            if (mainHwnd != 0 && IsWindowVisible(mainHwnd))
                                visibleMainWindow = mainHwnd;
                        }
                    }
                    catch
                    {
                    }
                }
                if (visibleMainWindow != 0)
                    return new WindowHandle(visibleMainWindow);
            }
            catch (Exception error)
            {
                Log.Warn($"查找 AI 窗口失败（{processName}）：{error.Message}");
            }
            finally
            {
                foreach (var process in processes)
                {
                    try { process.Dispose(); }
                    catch { }
                }
            }
        }

        if (candidatePids.Count == 0)
            return null;

        nint matched = FindVisibleWindowForPids(candidatePids);
        return matched != 0 ? new WindowHandle(matched) : null;
    }

    private static nint FindVisibleWindowForPids(HashSet<uint> candidatePids)
    {
        nint fallback = 0;
        var current = GetTopWindow(0);
        int guard = 0;
        while (current != 0 && guard++ < 8192)
        {
            if (IsWindowVisible(current))
            {
                _ = GetWindowThreadProcessId(current, out var pid);
                if (candidatePids.Contains(pid))
                {
                    bool isOwned = GetWindow(current, GwOwner) != 0;
                    bool isToolWindow = (GetWindowLongPtrW(current, GwlExStyle) & WsExToolWindow) != 0;
                    if (!isOwned && !isToolWindow)
                        return current;
                    if (fallback == 0)
                        fallback = current;
                }
            }
            current = GetWindow(current, GwHwndNext);
        }
        return fallback;
    }

    private static async Task<byte[]?> DownscaleRecordImageIfNeededAsync(ClipboardRecord record, HistoryService history, int maxImagePixelEdge)
    {
        var sourcePath = history.ImageFilePath(record);
        if (sourcePath is null)
            throw new FileNotFoundException(L("图片文件已不存在。", "Image file no longer exists."));

        var bytes = await Task.Run(async () =>
        {
            if (!File.Exists(sourcePath))
                throw new FileNotFoundException(L("图片文件已不存在。", "Image file no longer exists."), sourcePath);
            return await File.ReadAllBytesAsync(sourcePath).ConfigureAwait(false);
        }).ConfigureAwait(false);

        var (scaledBytes, _, changed) = await DownscaleImageIfNeededAsync(bytes, Path.GetExtension(sourcePath), maxImagePixelEdge).ConfigureAwait(false);
        return changed ? scaledBytes : null;
    }

    private static async Task<string> MaterializeRecordAsync(ClipboardRecord record, HistoryService history, int maxImagePixelEdge)
    {
        if (record.Kind == ClipboardKind.File)
        {
            if (record.FilePaths.Length == 0)
                throw new FileNotFoundException(L("文件路径已不存在。", "File path no longer exists."));

            var firstPath = record.FilePaths[0];
            bool exists = await Task.Run(() => File.Exists(firstPath) || Directory.Exists(firstPath)).ConfigureAwait(false);
            if (!exists)
                throw new FileNotFoundException(L("文件或文件夹已不存在。", "File or folder no longer exists."), firstPath);

            return firstPath;
        }

        if (record.Kind == ClipboardKind.Image)
        {
            var sourcePath = history.ImageFilePath(record);
            if (sourcePath is null)
                throw new FileNotFoundException(L("图片文件已不存在。", "Image file no longer exists."));

            var bytes = await Task.Run(async () =>
            {
                if (!File.Exists(sourcePath))
                    throw new FileNotFoundException(L("图片文件已不存在。", "Image file no longer exists."), sourcePath);
                return await File.ReadAllBytesAsync(sourcePath).ConfigureAwait(false);
            }).ConfigureAwait(false);

            var ext = Path.GetExtension(sourcePath);
            var (exportBytes, exportExt, _) = await DownscaleImageIfNeededAsync(bytes, ext, maxImagePixelEdge).ConfigureAwait(false);
            return await WriteExportBytesAsync(exportBytes, exportExt).ConfigureAwait(false);
        }

        var text = record.Text ?? record.UrlString ?? record.Preview;
        if (string.IsNullOrWhiteSpace(text))
            throw new InvalidOperationException(L("没有可导出的文本内容。", "No text content to export."));

        return await WriteExportBytesAsync(Encoding.UTF8.GetBytes(text), ".txt").ConfigureAwait(false);
    }

    /// <summary>把 PNG 长边缩到上限以内；本来就不大时原样返回。</summary>
    public static async Task<byte[]> DownscalePngAsync(byte[] png, int maxPixelEdge) => (await DownscaleImageIfNeededAsync(png, ".png", maxPixelEdge).ConfigureAwait(false)).Bytes;

    private static async Task<(byte[] Bytes, string Extension, bool Changed)> DownscaleImageIfNeededAsync(
        byte[] bytes,
        string? originalExtension,
        int maxPixelEdge)
    {
        int limit = Math.Clamp(maxPixelEdge, 640, 4096);
        var normalizedExt = string.IsNullOrWhiteSpace(originalExtension) ? ".png" : originalExtension;

        return await Task.Run(async () =>
        {
            try
            {
                using var stream = new InMemoryRandomAccessStream();
                using (var writer = new DataWriter(stream.GetOutputStreamAt(0)))
                {
                    writer.WriteBytes(bytes);
                    await writer.StoreAsync();
                    writer.DetachStream();
                }
                stream.Seek(0);

                var decoder = await BitmapDecoder.CreateAsync(stream);
                uint orientedWidth = decoder.OrientedPixelWidth;
                uint orientedHeight = decoder.OrientedPixelHeight;
                uint maxDim = Math.Max(orientedWidth, orientedHeight);
                if (orientedWidth == 0 || orientedHeight == 0 || maxDim <= (uint)limit)
                    return (bytes, normalizedExt, false);

                double scale = limit / (double)maxDim;
                var transform = new BitmapTransform
                {
                    ScaledWidth = Math.Max(1, (uint)Math.Round(decoder.PixelWidth * scale)),
                    ScaledHeight = Math.Max(1, (uint)Math.Round(decoder.PixelHeight * scale)),
                    InterpolationMode = BitmapInterpolationMode.Fant,
                };

                using var bitmap = await decoder.GetSoftwareBitmapAsync(
                    BitmapPixelFormat.Bgra8,
                    BitmapAlphaMode.Straight,
                    transform,
                    ExifOrientationMode.RespectExifOrientation,
                    ColorManagementMode.ColorManageToSRgb);

                var buffer = new Windows.Storage.Streams.Buffer((uint)checked(bitmap.PixelWidth * bitmap.PixelHeight * 4));
                bitmap.CopyToBuffer(buffer);
                using var reader = DataReader.FromBuffer(buffer);
                var pixels = new byte[buffer.Length];
                reader.ReadBytes(pixels);
                var pngBytes = await PixelImages.EncodeAsync(pixels, bitmap.PixelWidth, bitmap.PixelHeight).ConfigureAwait(false);
                return (pngBytes, ".png", true);
            }
            catch (Exception error)
            {
                Log.Warn($"AI 导出图片缩放失败，将使用原图：{error.Message}");
                return (bytes, normalizedExt, false);
            }
        }).ConfigureAwait(false);
    }

    private static readonly TimeSpan PruneMinInterval = TimeSpan.FromMinutes(10);
    private static readonly Lock PruneGate = new();
    private static DateTime _lastPruneUtc = DateTime.MinValue;
    private static bool _pruningExports;

    internal static Task<string> WriteExportBytesAsync(byte[] bytes, string extension, string prefix = "pasteplus")
    {
        return Task.Run(async () =>
        {
            var dir = ExportsDirectory;
            Directory.CreateDirectory(dir);
            SchedulePruneExpiredExports(dir);

            var shortId = Guid.NewGuid().ToString("N")[..8];
            var fileName = $"{prefix}-{DateTimeOffset.UtcNow:yyyyMMdd-HHmmss}-{shortId}{extension}";
            var fullPath = Path.Combine(dir, fileName);
            await File.WriteAllBytesAsync(fullPath, bytes).ConfigureAwait(false);
            return fullPath;
        });
    }

    private static void SchedulePruneExpiredExports(string dir)
    {
        var now = DateTime.UtcNow;
        lock (PruneGate)
        {
            if (_pruningExports || now - _lastPruneUtc < PruneMinInterval)
                return;
            _pruningExports = true;
            _lastPruneUtc = now;
        }
        _ = Task.Run(() =>
        {
            try
            {
                PruneExpiredExports(dir);
            }
            finally
            {
                lock (PruneGate) _pruningExports = false;
            }
        });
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

    private static bool IsWindowVisible(nint hWnd) => NativeIsWindowVisible(hWnd) != 0;

    private static bool IsIconic(nint hWnd) => NativeIsIconic(hWnd) != 0;

    private static void ShowWindow(nint hWnd, int nCmdShow) => _ = NativeShowWindow(hWnd, nCmdShow);

    [DllImport("user32.dll", EntryPoint = "IsWindowVisible", ExactSpelling = true)]
    private static extern int NativeIsWindowVisible(nint hWnd);

    [DllImport("user32.dll", EntryPoint = "IsIconic", ExactSpelling = true)]
    private static extern int NativeIsIconic(nint hWnd);

    [DllImport("user32.dll", EntryPoint = "ShowWindow", ExactSpelling = true)]
    private static extern int NativeShowWindow(nint hWnd, int nCmdShow);

    [DllImport("user32.dll", ExactSpelling = true)]
    private static extern nint GetTopWindow(nint hWnd);

    [DllImport("user32.dll", ExactSpelling = true)]
    private static extern nint GetWindow(nint hWnd, uint uCmd);

    [DllImport("user32.dll", ExactSpelling = true)]
    private static extern uint GetWindowThreadProcessId(nint hWnd, out uint lpdwProcessId);

    [DllImport("user32.dll", ExactSpelling = true)]
    private static extern nint GetWindowLongPtrW(nint hWnd, int nIndex);
}
