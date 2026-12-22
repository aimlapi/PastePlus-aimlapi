using System.IO.Pipes;
using System.Text.Json.Nodes;
using Microsoft.UI.Dispatching;
using PastePlus.Core.Agents;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Models;
using PastePlus.Core.Presentation;
using PastePlus.Core.Records;
using PastePlus.Core.Services;
using PastePlus.Core.Settings;
using PastePlus.Native.Capture;
using PastePlus.Native.Clipboard;
using PastePlus.Native.Lifecycle;
using PastePlus.Native.Processes;
using PastePlus.Native.Windowing;
using Path = System.IO.Path;

namespace PastePlus.App.Services;

/// <summary>
/// 给命令行和 MCP 客户端用的本机接口（对应 mac AgentRuntimeHost），默认关闭。
/// 用命名管道而不是网络端口：只有当前用户能连，防火墙和局域网都接触不到；
/// 而且只接受 PastePlus 自己的进程作为客户端，其他程序要经过用户配置的命令行或 MCP 才能进来。
/// </summary>
internal sealed class AgentInboundHost(HistoryService history, SettingsService settings, DispatcherQueue dispatcher) : IDisposable
{
    /// <summary>同时处理的调用数；AI 客户端偶尔会并发几个工具调用。</summary>
    private const int Listeners = 4;
    private static readonly TimeSpan ReadTimeout = TimeSpan.FromSeconds(10);
    private readonly ProcessInfo _processes = new();
    private CancellationTokenSource? _running;

    public static string PipeName => SingleInstance.ScopedName("PastePlus_Agent");

    public void Apply(bool enabled)
    {
        if (enabled == _running is not null) return;
        if (!enabled) { Stop(); return; }
        var cancel = _running = new CancellationTokenSource();
        for (var index = 0; index < Listeners; index++) _ = Task.Run(() => ListenAsync(cancel.Token));
        Log.Info("本机 Agent 接口已开启");
    }

    public void Dispose() => Stop();

    private void Stop()
    {
        if (_running is not { } running) return;
        _running = null;
        running.Cancel();
        running.Dispose();
        Log.Info("本机 Agent 接口已关闭");
    }

    private async Task ListenAsync(CancellationToken cancel)
    {
        while (!cancel.IsCancellationRequested)
        {
            try
            {
                await using var pipe = new NamedPipeServerStream(PipeName, PipeDirection.InOut, Listeners, PipeTransmissionMode.Byte, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
                await pipe.WaitForConnectionAsync(cancel).ConfigureAwait(false);
                await ServeAsync(pipe, cancel).ConfigureAwait(false);
            }
            catch (OperationCanceledException) when (cancel.IsCancellationRequested) { return; }
            catch (Exception error)
            {
                if (error is not (IOException or OperationCanceledException)) Log.Error("本机 Agent 接口出错", error);
                try { await Task.Delay(300, cancel).ConfigureAwait(false); }
                catch (OperationCanceledException) { return; }
            }
        }
    }

    private async Task ServeAsync(NamedPipeServerStream pipe, CancellationToken cancel)
    {
        string reply;
        try
        {
            using var reading = CancellationTokenSource.CreateLinkedTokenSource(cancel);
            reading.CancelAfter(ReadTimeout);
            // 先读完请求再检查来源：管道没有缓冲，对方还在写时就回复拒绝，双方会互相等到超时。
            var line = await AgentPipeProtocol.ReadLineAsync(pipe, reading.Token).ConfigureAwait(false);
            var caller = AgentPipePeer.ExecutablePath(pipe.SafePipeHandle);
            // 两边都用系统查到的真实路径比较；经目录联接安装时，启动路径和真实路径会不一样。
            if (caller is null || !caller.Equals(ProcessInfo.PathOf((uint)Environment.ProcessId), StringComparison.OrdinalIgnoreCase))
            {
                Log.Warn($"拒绝了直接连接本机 Agent 接口的程序：{(caller is null ? "未知" : Path.GetFileName(caller))}");
                throw new AgentCallException("Connect through the pasteplus command or its MCP server.");
            }
            var (tool, arguments) = AgentPipeProtocol.ParseRequest(line);
            // 只记工具名，不记搜索词和内容。
            Log.Info($"本机 Agent 接口：{tool}");
            reply = AgentPipeProtocol.Success(await CallAsync(tool, arguments, cancel).ConfigureAwait(false));
        }
        catch (AgentCallException error) { reply = AgentPipeProtocol.Failure(error.Message); }
        catch (Exception error) when (error is not OperationCanceledException && error is not IOException { HResult: unchecked((int)0x8007006D) })
        {
            Log.Error("本机 Agent 工具执行失败", error);
            reply = AgentPipeProtocol.Failure(error.Message);
        }
        using var finishing = CancellationTokenSource.CreateLinkedTokenSource(cancel);
        finishing.CancelAfter(ReadTimeout);
        await AgentPipeProtocol.WriteLineAsync(pipe, reply, finishing.Token).ConfigureAwait(false);
        // 等对方读完主动断开再关管道，否则没读走的数据会丢。
        await pipe.ReadAsync(new byte[1], finishing.Token).ConfigureAwait(false);
    }

    private async Task<JsonObject> CallAsync(string tool, JsonObject arguments, CancellationToken cancel)
    {
        switch (tool)
        {
            case AgentInboundTools.Status:
                return new JsonObject { ["running"] = true, ["version"] = AppInfo.Version, ["platform"] = "windows", ["recordCount"] = history.Usage().RecordCount, ["groupCount"] = history.Groups().Count };
            case AgentInboundTools.ClipboardSearch:
            {
                var (query, redact) = AgentInboundTools.SearchQuery(arguments);
                var page = history.Query(query, cancel);
                return new JsonObject
                {
                    ["count"] = page.Records.Count,
                    ["hasMore"] = page.HasMore,
                    ["items"] = new JsonArray([.. page.Records.Select(record => (JsonNode)AgentInboundTools.Summary(record, redact))]),
                };
            }
            case AgentInboundTools.ClipboardGet:
            {
                var record = history.FindRecord(AgentInboundTools.RecordId(arguments)) ?? throw new AgentCallException("Clipboard record not found.");
                return AgentInboundTools.Full(record, history.ImageFilePath(record));
            }
            case AgentInboundTools.ClipboardWrite:
                return await WriteClipboardAsync(arguments).ConfigureAwait(false);
            case AgentInboundTools.GroupsList:
                return new JsonObject
                {
                    ["groups"] = new JsonArray([.. history.Groups().Select(group => (JsonNode)new JsonObject { ["id"] = group.Id.ToString(), ["name"] = group.Group.Name, ["count"] = group.MemberCount })]),
                };
            case AgentInboundTools.WindowsList:
            {
                var app = arguments["app"] is JsonValue value && value.TryGetValue<string>(out var name) ? name.Trim() : "";
                var all = arguments["all"] is JsonValue flag && flag.TryGetValue<bool>(out var include) && include;
                return new JsonObject
                {
                    ["windows"] = new JsonArray([.. AgentWindows.List(_processes).Where(window => (all || !window.IsMinor) && (app.Length == 0 || window.Matches(app))).Select(window => (JsonNode)window.ToJson())]),
                };
            }
            case AgentInboundTools.CaptureWindow:
                return await CaptureWindowAsync(arguments).ConfigureAwait(false);
            case AgentInboundTools.CaptureRegion:
                return await CaptureRegionAsync(arguments).ConfigureAwait(false);
            case AgentInboundTools.ImageAnnotate:
                return await AnnotateAsync(arguments, cancel).ConfigureAwait(false);
            default:
                throw new AgentCallException($"Unknown tool: {tool}");
        }
    }

    private async Task<JsonObject> WriteClipboardAsync(JsonObject arguments)
    {
        string? Read(string key) => arguments[key] is JsonValue value && value.TryGetValue<string>(out var text) && text.Length > 0 ? text : null;
        ClipboardPayload payload;
        if (Read("text") is { } text && Read("file") is null) payload = new ClipboardPayload.Text(text);
        else if (Read("file") is { } file && Read("text") is null)
        {
            if (!File.Exists(file) && !Directory.Exists(file)) throw new AgentCallException($"File does not exist: {file}");
            payload = new ClipboardPayload.Files([file]);
        }
        else throw new AgentCallException("Provide exactly one of 'text' or 'file'.");
        ClipboardGroupSummary? group = null;
        // 收藏夹写错时在动剪贴板之前就报错。
        if (Read("group")?.Trim() is { Length: > 0 } groupName)
            group = history.Groups().FirstOrDefault(item => item.Group.Name.Equals(groupName, StringComparison.OrdinalIgnoreCase)) ?? throw new AgentCallException($"No favorites folder is named '{groupName}'. Use groups_list to see them.");

        var record = await OnInterfaceThreadAsync(() => history.CopyPayloadAsync(payload)).ConfigureAwait(false)
            ?? throw new AgentCallException("The content is on the clipboard but was not saved to history (it may exceed the size limit).");
        if (group is not null) history.SetGroupMembership([record.Id], group.Id, true);
        return new JsonObject { ["id"] = record.Id.ToString(), ["kind"] = record.Kind.ToStorage() };
    }

    private async Task<JsonObject> CaptureWindowAsync(JsonObject arguments)
    {
        var output = AgentInboundTools.OutputPath(arguments);
        var window = AgentInboundTools.PickWindow(AgentWindows.List(_processes), arguments);
        // 独立抓取窗口画面，被遮住也完整；个别窗口不支持时，只有没被遮挡才能退回屏幕画面，否则会截到别的窗口。
        var frame = await WindowCapture.CaptureAsync((nint)window.Id, window.Bounds).ConfigureAwait(false);
        if (frame is null && window.Occluded) throw new AgentCallException("This window does not support background capture and is covered by another window. Bring it to the front and retry.");
        var bounds = frame?.Bounds ?? CaptureElementPolicy.Intersect(window.Bounds, AgentWindows.VirtualScreen()) ?? throw new AgentCallException("The window is outside the visible screen area.");
        var pixels = frame?.Pixels ?? ScreenCapture.Freeze(bounds.X, bounds.Y, bounds.Width, bounds.Height, enableHdrToneMapping: settings.Current.ScreenshotHdrToneMapping).Pixels;
        var result = await SaveAsync(pixels, bounds, arguments, output, "window").ConfigureAwait(false);
        result["windowID"] = window.Id;
        result["app"] = window.App;
        return result;
    }

    private async Task<JsonObject> CaptureRegionAsync(JsonObject arguments)
    {
        var output = AgentInboundTools.OutputPath(arguments);
        var region = CaptureElementPolicy.Intersect(AgentInboundTools.Region(arguments), AgentWindows.VirtualScreen()) ?? throw new AgentCallException("The rectangle is outside every display.");
        var frame = ScreenCapture.Freeze(region.X, region.Y, region.Width, region.Height, enableHdrToneMapping: settings.Current.ScreenshotHdrToneMapping);
        return await SaveAsync(frame.Pixels, region, arguments, output, "region").ConfigureAwait(false);
    }

    private async Task<JsonObject> AnnotateAsync(JsonObject arguments, CancellationToken cancel)
    {
        var output = AgentInboundTools.OutputPath(arguments);
        if (arguments["inputPath"] is not JsonValue value || !value.TryGetValue<string>(out var input) || !File.Exists(input)) throw new AgentCallException("'inputPath' must point to an existing image.");
        if (new FileInfo(input).Length > 64 * 1024 * 1024) throw new AgentCallException("The image is larger than 64 MB.");
        var items = arguments["annotations"] as JsonArray ?? throw new AgentCallException("'annotations' must be an array.");
        var bytes = await File.ReadAllBytesAsync(input, cancel).ConfigureAwait(false);
        (byte[] Pixels, int Width, int Height) image;
        try { image = await PixelImages.DecodeAsync(bytes).ConfigureAwait(false); }
        catch (Exception error) when (error is not OperationCanceledException) { throw new AgentCallException("Unable to read the image. Supported formats: PNG, JPEG, BMP, GIF, TIFF, WebP."); }
        var texts = AgentInboundTools.NeedsRecognition(items) ? (await OcrService.RecognizeDetailedAsync(bytes).ConfigureAwait(false)).Blocks : [];
        var annotations = AgentInboundTools.Annotations(items, image.Width, image.Height, texts);
        var pixels = CaptureAnnotationRenderer.Render(image.Pixels, image.Width, image.Height, [.. annotations.Where(annotation => annotation.Tool != CaptureTool.StepStamp)]);
        foreach (var badge in annotations.Where(annotation => annotation.Tool == CaptureTool.StepStamp)) StepBadgeRasterizer.Draw(pixels, image.Width, image.Height, badge);
        var result = await SaveAsync(pixels, new(0, 0, image.Width, image.Height), arguments, output, "annotated", scale: 1).ConfigureAwait(false);
        result["annotationCount"] = annotations.Count;
        return result;
    }

    /// <summary>按需套用截图输出样式后写成 PNG；没指定位置时放在临时导出目录，24 小时后自动清理。</summary>
    private async Task<JsonObject> SaveAsync(byte[] pixels, CaptureRegion region, JsonObject arguments, string? output, string prefix, double? scale = null)
    {
        int width = region.Width, height = region.Height;
        CaptureExportLayout.SetOpaqueAlphaInPlace(pixels);
        if (arguments["styled"] is JsonValue flag && flag.TryGetValue<bool>(out var styled) && styled)
        {
            var current = settings.Current;
            var style = CaptureExportLayout.ResolveOutputStyle(forPin: false, current.ScreenshotOutputRadius, current.ScreenshotPadding, current.ScreenshotShadow, current.ScreenshotBackground);
            (pixels, width, height) = CaptureExportLayout.ApplyOutputDirect(pixels, width, height, style, scale ?? WindowHelper.DpiForRect(region.X, region.Y, region.Width, region.Height) / 96.0, sourceOpaque: true);
        }
        var png = await ImageCodec.EncodePixelsAsync(pixels, width, height, premultipliedAlpha: false, ImageExportFormat.Png).ConfigureAwait(false);
        if (output is null) output = await AgentOutboundService.WriteExportBytesAsync(png, ".png", prefix).ConfigureAwait(false);
        else
        {
            try
            {
                if (Path.GetDirectoryName(output) is { Length: > 0 } folder) Directory.CreateDirectory(folder);
                await File.WriteAllBytesAsync(output, png).ConfigureAwait(false);
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException or NotSupportedException) { throw new AgentCallException($"Unable to write {output}: {error.Message}"); }
        }
        return new JsonObject { ["outputPath"] = output, ["width"] = width, ["height"] = height };
    }

    /// <summary>剪贴板由界面线程的窗口持有，写入必须回到那里。</summary>
    private Task<T> OnInterfaceThreadAsync<T>(Func<Task<T>> action)
    {
        var completion = new TaskCompletionSource<T>(TaskCreationOptions.RunContinuationsAsynchronously);
        if (!dispatcher.TryEnqueue(async () =>
        {
            try { completion.SetResult(await action()); }
            catch (Exception error) { completion.SetException(error); }
        })) completion.SetException(new AgentCallException("PastePlus is shutting down."));
        return completion.Task;
    }
}
