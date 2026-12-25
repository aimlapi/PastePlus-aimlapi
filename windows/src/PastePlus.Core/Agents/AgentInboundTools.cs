using System.Text.Json.Nodes;
using PastePlus.Core.Models;
using PastePlus.Core.Presentation;
using PastePlus.Core.Services;

namespace PastePlus.Core.Agents;

/// <summary>外部调用的错误，文字会原样返回给调用方（命令行或 AI 客户端），统一用英文。</summary>
public sealed class AgentCallException(string message) : Exception(message);

/// <summary>
/// 对外开放给命令行和 MCP 客户端的工具，名称与参数和 mac 版一致，两端的 Agent 配置可以通用。
/// 坐标一律是物理像素（Windows 多屏缩放不同，没有统一的逻辑坐标），原点是主屏左上角。
/// </summary>
public static class AgentInboundTools
{
    public const string Status = "pasteplus_status";
    public const string ClipboardSearch = "clipboard_search";
    public const string ClipboardGet = "clipboard_get";
    public const string ClipboardWrite = "clipboard_write";
    public const string GroupsList = "groups_list";
    public const string WindowsList = "windows_list";
    public const string CaptureWindow = "capture_window";
    public const string CaptureRegion = "capture_region";
    public const string ImageAnnotate = "image_annotate";

    private const string Text = "{\"type\":\"string\"}";
    private const string Flag = "{\"type\":\"boolean\"}";
    private const string Number = "{\"type\":\"number\"}";

    private static readonly (string Name, string Title, string Description, string Properties, string Required, bool ReadOnly)[] Definitions =
    [
        (Status, "PastePlus Status", "Check whether PastePlus is running, its version, and clipboard record counts.", "", "", true),
        (ClipboardSearch, "Search Clipboard", "Search clipboard history: text, URLs, file paths, and text recognized in images. Set redact to mask secrets in the results.",
            $"\"query\":{Text},\"kind\":{{\"type\":\"string\",\"enum\":[\"all\",\"text\",\"link\",\"image\",\"file\"]}},\"favorites\":{Flag},\"redact\":{Flag},\"limit\":{{\"type\":\"integer\",\"minimum\":1,\"maximum\":100}}", "", true),
        (ClipboardGet, "Get Clipboard Record", "Fetch the full text, recognized text, and image file path of one clipboard record by its id.", $"\"id\":{Text}", "\"id\"", true),
        (ClipboardWrite, "Write Clipboard", "Put text or a local file on the Windows clipboard and save it to PastePlus history, optionally adding it to a favorites folder.",
            $"\"text\":{Text},\"file\":{Text},\"group\":{Text}", "", false),
        (GroupsList, "List Favorite Folders", "List PastePlus favorites folders and their item counts.", "", "", true),
        (WindowsList, "List Windows", "List capturable desktop windows with windowID, app, title, and bounds in physical pixels. occluded is true when another window covers part of it.",
            $"\"app\":{Text},\"all\":{Flag}", "", true),
        (CaptureWindow, "Capture Window", "Capture one window into a PNG file, by windowID or by app name (optionally with a title substring). Covered windows are captured cleanly; minimized windows cannot be captured.",
            $"\"windowID\":{{\"type\":\"integer\"}},\"app\":{Text},\"title\":{Text},\"occluded\":{Flag},\"styled\":{Flag},\"outputPath\":{Text}", "", false),
        (CaptureRegion, "Capture Screen Region", "Capture a screen rectangle (physical pixels) into a PNG file.",
            $"\"rect\":{{\"type\":\"object\",\"properties\":{{\"x\":{Number},\"y\":{Number},\"width\":{Number},\"height\":{Number}}},\"required\":[\"x\",\"y\",\"width\",\"height\"]}},\"styled\":{Flag},\"outputPath\":{Text}", "\"rect\"", false),
        (ImageAnnotate, "Annotate Image", "Add numbered steps, boxes, redactions, or arrows to an image and save it as a new PNG. step, box, and redact find their position by targetText using local text recognition; arrow takes from/to points in image pixels or 0–1 normalized values.",
            $"\"inputPath\":{Text},\"annotations\":{{\"type\":\"array\",\"items\":{{\"type\":\"object\",\"properties\":{{\"type\":{{\"type\":\"string\",\"enum\":[\"step\",\"box\",\"redact\",\"arrow\"]}},\"targetText\":{Text},\"number\":{{\"type\":\"integer\"}},\"from\":{{\"type\":\"object\"}},\"to\":{{\"type\":\"object\"}}}},\"required\":[\"type\"]}}}},\"styled\":{Flag},\"outputPath\":{Text}",
            "\"inputPath\",\"annotations\"", false),
    ];

    public static bool Exists(string name) => Definitions.Any(definition => definition.Name == name);

    /// <summary>MCP tools/list 的内容。</summary>
    public static JsonArray Catalog() => new([.. Definitions.Select(definition => (JsonNode)new JsonObject
    {
        ["name"] = definition.Name,
        ["title"] = definition.Title,
        ["description"] = definition.Description,
        ["inputSchema"] = JsonNode.Parse($"{{\"type\":\"object\",\"properties\":{{{definition.Properties}}}{(definition.Required.Length == 0 ? "" : $",\"required\":[{definition.Required}]")}}}"),
        ["annotations"] = new JsonObject { ["readOnlyHint"] = definition.ReadOnly },
    })]);

    // ───────────── 参数 ─────────────

    public static (HistoryQuery Query, bool Redact) SearchQuery(JsonObject arguments)
    {
        var kind = arguments.String("kind")?.Trim().ToLowerInvariant();
        var filter = kind switch
        {
            null or "" or "all" => HistoryFilter.All,
            "text" => HistoryFilter.Text,
            "link" => HistoryFilter.Link,
            "image" => HistoryFilter.Image,
            "file" => HistoryFilter.File,
            _ => throw new AgentCallException("'kind' must be one of: all, text, link, image, file."),
        };
        var limit = (int)Math.Clamp(AgentJson.Number(arguments["limit"]) ?? 20, 1, 100);
        return (new HistoryQuery(arguments.String("query")?.Trim() ?? "", filter, arguments.Bool("favorites") ?? false, 0, limit), arguments.Bool("redact") ?? false);
    }

    public static Guid RecordId(JsonObject arguments) =>
        Guid.TryParse(arguments.String("id"), out var id) ? id : throw new AgentCallException("A valid record 'id' is required. Use clipboard_search to find one.");

    public static CaptureRegion Region(JsonObject arguments)
    {
        if (arguments.Object("rect") is not { } rect
            || AgentJson.Number(rect["x"]) is not { } x || AgentJson.Number(rect["y"]) is not { } y
            || AgentJson.Number(rect["width"]) is not { } width || AgentJson.Number(rect["height"]) is not { } height
            || width < 2 || height < 2 || new[] { x, y, width, height }.Any(value => Math.Abs(value) > 100_000))
            throw new AgentCallException("'rect' must contain x, y, width and height in physical pixels (at least 2x2).");
        return new((int)Math.Round(x), (int)Math.Round(y), (int)Math.Round(width), (int)Math.Round(height));
    }

    /// <summary>按窗口号，或按应用名 + 标题片段挑窗口；同时满足多个时取最上层。</summary>
    public static AgentWindow PickWindow(IReadOnlyList<AgentWindow> windows, JsonObject arguments)
    {
        if (arguments.Has("windowID"))
        {
            var id = AgentJson.Number(arguments["windowID"]) ?? throw new AgentCallException("'windowID' must be a number from windows_list.");
            return windows.FirstOrDefault(window => window.Id == (long)id) ?? throw new AgentCallException("No capturable window has this windowID. It may be closed or minimized.");
        }
        var app = arguments.String("app")?.Trim() ?? "";
        if (app.Length == 0) throw new AgentCallException("Provide 'windowID' or 'app'.");
        var title = arguments.String("title")?.Trim() ?? "";
        return windows.FirstOrDefault(window => !window.IsMinor && window.Matches(app) && window.Title.Contains(title, StringComparison.OrdinalIgnoreCase))
            ?? throw new AgentCallException("No matching window found. It may be minimized; use windows_list to see what is available.");
    }

    /// <summary>输出路径只接受 .png：避免参数写错时把别的文件覆盖成图片。</summary>
    public static string? OutputPath(JsonObject arguments)
    {
        var path = arguments.String("outputPath")?.Trim();
        if (string.IsNullOrEmpty(path)) return null;
        if (!path.EndsWith(".png", StringComparison.OrdinalIgnoreCase)) throw new AgentCallException("'outputPath' must end with .png.");
        return path;
    }

    /// <summary>
    /// 把相对路径按调用方的当前目录展开。必须在命令行 / MCP 进程里做：常驻的 PastePlus 有自己的工作目录。
    /// </summary>
    public static JsonObject ResolvePaths(JsonObject arguments, Func<string, string> resolve)
    {
        foreach (var key in new[] { "file", "inputPath", "outputPath" })
            if (arguments.String(key)?.Trim() is { Length: > 0 } path) arguments[key] = resolve(path);
        return arguments;
    }

    // ───────────── 结果 ─────────────

    public static JsonObject Summary(ClipboardRecord record, bool redact)
    {
        string Clean(string text) => redact ? ClipboardTextTransforms.Apply(ClipboardTextTransformKind.RedactSecrets, text)?.Output ?? text : text;
        var result = Describe(record, Clean(record.Preview));
        if (record.OcrText is { Length: > 0 } recognized) result["ocrText"] = Clean(recognized);
        return result;
    }

    public static JsonObject Full(ClipboardRecord record, string? imagePath)
    {
        var result = Describe(record, record.Preview);
        if (record.Text is { } text) result["text"] = text;
        if (record.OcrText is { Length: > 0 } recognized) result["ocrText"] = recognized;
        if (record.UrlString is { } url) result["urlString"] = url;
        if (imagePath is not null) result["imagePath"] = imagePath;
        return result;
    }

    private static JsonObject Describe(ClipboardRecord record, string preview)
    {
        var result = new JsonObject
        {
            ["id"] = record.Id.ToString(),
            ["kind"] = record.Kind.ToStorage(),
            ["preview"] = preview,
            ["isFavorite"] = record.IsFavorite,
            ["createdAt"] = record.CreatedAt.ToUnixTimeMilliseconds() / 1000.0,
        };
        if (record.SourceName is { } source) result["sourceApp"] = source;
        if (record.SourceDevice is { } device) result["sourceDevice"] = device.Name;
        return result;
    }

    // ───────────── 标注 ─────────────

    public static bool NeedsRecognition(JsonArray annotations) => annotations.OfType<JsonObject>().Any(item => item.String("targetText")?.Trim() is { Length: > 0 });

    /// <summary>
    /// 转成截图标注。与助手不同，这里找不到目标文字就整体报错：调用方看不到画面，静默跳过会让它以为已经打码。
    /// </summary>
    public static IReadOnlyList<CaptureAnnotation> Annotations(JsonArray items, int width, int height, IReadOnlyList<StructuredOcrBlock> texts)
    {
        // 线宽按图片短边取，与 mac 的归一化线宽一致；大图上的框才看得清。
        var stroke = Math.Max(2, Math.Min(width, height) * 0.008);
        var context = new CanvasAgentContext(width, height, 1, stroke, 16, texts);
        var result = new List<CaptureAnnotation>();
        foreach (var node in items)
        {
            if (node is not JsonObject item) throw new AgentCallException("Each annotation must be an object with a 'type'.");
            var type = item.String("type")?.Trim().ToLowerInvariant();
            var arguments = new JsonObject();
            string tool;
            switch (type)
            {
                case "step" or "box" or "redact":
                    var target = item.String("targetText")?.Trim();
                    if (string.IsNullOrEmpty(target)) throw new AgentCallException($"'{type}' annotations require 'targetText'.");
                    arguments["targetText"] = target;
                    if (type == "step") arguments["number"] = AgentJson.Number(item["number"]) ?? 1;
                    tool = type switch { "step" => "add_step_stamp", "box" => "add_highlight_box", _ => "add_mosaic" };
                    if (CanvasAgentTools.Apply([new(tool, arguments)], context).Added is not { Count: > 0 } found)
                        throw new AgentCallException($"Target text '{target}' was not found in the image.");
                    result.AddRange(type == "step" ? found.Select(annotation => annotation with { Size = Math.Max(4.4, Math.Min(width, height) * 0.008) }) : found);
                    break;
                case "arrow":
                    if (Point(item.Object("from")) is not { } from || Point(item.Object("to")) is not { } to) throw new AgentCallException("'arrow' annotations require 'from' and 'to' points with x and y.");
                    // 四个值都在 0–1 之间按归一化坐标理解，否则按图片像素。
                    var normalized = new[] { from.X, from.Y, to.X, to.Y }.All(value => value is >= 0 and <= 1);
                    CapturePoint Scale(CapturePoint point) => normalized ? point : CapturePoint.Inside(point.X, point.Y, width, height);
                    result.Add(new(CaptureTool.Arrow, Scale(from), Scale(to), AnnotationColors.Default, stroke));
                    break;
                default:
                    throw new AgentCallException("Annotation 'type' must be one of: step, box, redact, arrow.");
            }
        }
        return result;
    }

    private static CapturePoint? Point(JsonObject? node) =>
        node is not null && AgentJson.Number(node["x"]) is { } x && AgentJson.Number(node["y"]) is { } y ? new(x, y) : null;
}

/// <summary>列给外部调用方的一个桌面窗口。</summary>
public sealed record AgentWindow(long Id, uint ProcessId, string App, string Executable, string Title, CaptureRegion Bounds, bool Occluded)
{
    /// <summary>没有标题或很小的窗口多是托盘、提示框之类的辅助窗口，默认不列出。</summary>
    public bool IsMinor => Title.Length == 0 || Bounds.Width < 80 || Bounds.Height < 60;

    /// <summary>应用名是产品描述（「记事本」），也允许用 exe 文件名（notepad）查找。</summary>
    public bool Matches(string app) => App.Contains(app, StringComparison.OrdinalIgnoreCase) || Executable.Contains(app, StringComparison.OrdinalIgnoreCase);

    /// <summary>按从上到下的顺序，前面的窗口与它重叠就算被遮挡。</summary>
    public static bool IsOccluded(CaptureRegion bounds, IEnumerable<CaptureRegion> above) => above.Any(other => CaptureElementPolicy.Intersect(bounds, other) is not null);

    public JsonObject ToJson() => new()
    {
        ["windowID"] = Id,
        ["app"] = App,
        ["executable"] = Executable,
        ["ownerPID"] = ProcessId,
        ["title"] = Title,
        ["occluded"] = Occluded,
        ["bounds"] = new JsonObject { ["x"] = Bounds.X, ["y"] = Bounds.Y, ["width"] = Bounds.Width, ["height"] = Bounds.Height },
    };
}
