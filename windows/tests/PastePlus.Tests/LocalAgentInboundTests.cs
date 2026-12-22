using System.Text;
using System.Text.Json.Nodes;
using PastePlus.Core.Agents;
using PastePlus.Core.Models;
using PastePlus.Core.Presentation;
using PastePlus.Core.Services;

namespace PastePlus.Tests;

public class LocalAgentInboundTests
{
    private static JsonObject Object(string json) => (JsonObject)JsonNode.Parse(json)!;

    private static (string? Tool, string Arguments) Parse(params string[] args)
    {
        var command = AgentCommandLine.Parse(args, "1.0");
        return (command.Tool, command.Arguments.ToJsonString());
    }

    // ───────────── 命令行 ─────────────

    [Fact]
    public void ParsesEveryCommand()
    {
        Assert.Equal(("pasteplus_status", "{}"), Parse("status", "--json"));
        Assert.Equal(("clipboard_search", """{"kind":"link","limit":5,"redact":true,"favorites":true,"query":"hello world"}"""), Parse("clipboard", "search", "hello", "--kind", "link", "--limit", "5", "--redact", "--favorites", "world"));
        Assert.Equal(("clipboard_get", """{"id":"abc"}"""), Parse("clipboard", "get", "abc"));
        Assert.Equal(("clipboard_write", """{"text":"--json","group":"g"}"""), Parse("clipboard", "copy", "--text", "--json", "--group", "g"));
        Assert.Equal(("groups_list", "{}"), Parse("groups", "list"));
        Assert.Equal(("windows_list", """{"app":"edge","all":true}"""), Parse("windows", "list", "--app", "edge", "--all"));
        Assert.Equal(("capture_window", """{"app":"notepad","title":"a","occluded":true,"styled":true,"outputPath":"o.png"}"""), Parse("capture", "window", "--app", "notepad", "--title", "a", "--occluded", "--styled", "-o", "o.png"));
        Assert.Equal(("capture_region", """{"rect":{"x":-10,"y":0,"width":20.5,"height":30}}"""), Parse("capture", "region", "--rect", "-10, 0,20.5,30"));
        Assert.Equal(("image_annotate", """{"inputPath":"in.png","outputPath":"out.png","annotations":[{"type":"step","number":2,"targetText":"Save@Home"},{"type":"redact","targetText":"tok"},{"type":"arrow","from":{"x":1,"y":2},"to":{"x":3,"y":4}}]}"""),
            Parse("annotate", "in.png", "--step", "2@Save@Home", "--redact", "tok", "--arrow", "1,2,3,4", "-o", "out.png"));
    }

    [Fact]
    public void ParsesGlobalOptions()
    {
        var command = AgentCommandLine.Parse(["--timeout", "2.5", "status", "--no-launch", "--json"], "1.0");
        Assert.Equal((TimeSpan.FromSeconds(2.5), false, true), (command.Timeout, command.Launch, command.Json));
        Assert.Equal("pasteplus 1.0", AgentCommandLine.Parse(["--version"], "1.0").Message);
        Assert.Contains("USAGE", AgentCommandLine.Parse([], "1.0").Message);
        Assert.Null(AgentCommandLine.Parse(["capture", "--help"], "1.0").Tool);
    }

    [Theory]
    [InlineData("nope")]
    [InlineData("status extra")]
    [InlineData("clipboard")]
    [InlineData("clipboard get")]
    [InlineData("clipboard search --what")]
    [InlineData("clipboard search --limit -3")]
    [InlineData("clipboard copy --text a --file b")]
    [InlineData("clipboard copy --text")]
    [InlineData("capture window")]
    [InlineData("capture window --id 3 --app x")]
    [InlineData("capture region --rect 1,2,3")]
    [InlineData("annotate in.png")]
    [InlineData("annotate in.png --step Save")]
    [InlineData("annotate --box a")]
    [InlineData("--timeout zero status")]
    public void RejectsBadUsage(string line) => Assert.Throws<AgentUsageException>(() => AgentCommandLine.Parse(line.Split(' '), "1.0"));

    [Fact]
    public void FormatsForPeople()
    {
        Assert.Equal("No matching records.", AgentCommandLine.Format("clipboard_search", Object("""{"items":[]}""")));
        Assert.Equal("id1  text   a b", AgentCommandLine.Format("clipboard_search", Object("""{"items":[{"id":"id1","kind":"text","preview":"a\n  b"}]}""")));
        Assert.Equal("42  记事本  无标题  [covered]", AgentCommandLine.Format("windows_list", Object("""{"windows":[{"windowID":42,"app":"记事本","title":"无标题","occluded":true}]}""")));
        Assert.Equal(@"C:\a.png", AgentCommandLine.Format("capture_window", Object("""{"outputPath":"C:\\a.png","width":3}""")));
        Assert.Equal("running: true\nversion: 1.0", AgentCommandLine.Format("pasteplus_status", Object("""{"running":true,"version":"1.0"}""")).ReplaceLineEndings("\n"));
    }

    // ───────────── MCP ─────────────

    private static async Task<JsonObject?> Ask(string message, Func<string, JsonObject, CancellationToken, Task<JsonObject>>? call = null)
    {
        var reply = await new AgentMcpServer("9.9", call ?? ((_, _, _) => throw new AgentCallException("offline"))).HandleAsync(message, CancellationToken.None);
        return reply is null ? null : Object(reply);
    }

    [Fact]
    public async Task McpHandshakeListsTools()
    {
        var hello = await Ask("""{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}""");
        Assert.Equal("2025-06-18", hello!["result"]!["protocolVersion"]!.GetValue<string>());
        Assert.Equal(0, hello["id"]!.GetValue<int>());
        Assert.Equal("2025-11-25", (await Ask("""{"id":"a","method":"initialize","params":{"protocolVersion":"1999"}}"""))!["result"]!["protocolVersion"]!.GetValue<string>());
        Assert.Null(await Ask("""{"jsonrpc":"2.0","method":"notifications/initialized"}"""));
        Assert.Null(await Ask("  "));
        var tools = (await Ask("""{"id":1,"method":"tools/list"}"""))!["result"]!["tools"]!.AsArray();
        Assert.Equal(9, tools.Count);
        Assert.All(tools, tool => Assert.Equal("object", tool!["inputSchema"]!["type"]!.GetValue<string>()));
        Assert.All(tools, tool => Assert.True(AgentInboundTools.Exists(tool!["name"]!.GetValue<string>())));
    }

    [Fact]
    public async Task McpReportsToolResultsAndErrors()
    {
        var ok = await Ask("""{"id":1,"method":"tools/call","params":{"name":"groups_list","arguments":{"a":1}}}""", (tool, args, _) => Task.FromResult(new JsonObject { ["tool"] = tool, ["a"] = args["a"]!.DeepClone() }));
        Assert.Equal("groups_list", ok!["result"]!["structuredContent"]!["tool"]!.GetValue<string>());
        Assert.False(ok["result"]!["isError"]!.GetValue<bool>());
        var failed = await Ask("""{"id":1,"method":"tools/call","params":{"name":"groups_list"}}""");
        Assert.True(failed!["result"]!["isError"]!.GetValue<bool>());
        Assert.Equal("offline", failed["result"]!["content"]![0]!["text"]!.GetValue<string>());
        foreach (var (message, code) in new[]
        {
            ("{oops", -32700), ("[]", -32600), ("""{"id":1}""", -32600), ("""{"id":1,"method":"x"}""", -32601),
            ("""{"id":1,"method":"tools/call","params":{}}""", -32602), ("""{"id":1,"method":"tools/call","params":{"name":"rm"}}""", -32602), ("""{"id":1,"method":"ping","params":3}""", -32602),
        }) Assert.Equal(code, (await Ask(message))!["error"]!["code"]!.GetValue<int>());
    }

    // ───────────── 管道协议 ─────────────

    [Fact]
    public async Task PipeMessagesRoundTrip()
    {
        using var stream = new MemoryStream();
        await AgentPipeProtocol.WriteLineAsync(stream, AgentPipeProtocol.Request("clipboard_write", Object("""{"text":"一\n二"}""")), CancellationToken.None);
        stream.Position = 0;
        var (tool, arguments) = AgentPipeProtocol.ParseRequest(await AgentPipeProtocol.ReadLineAsync(stream, CancellationToken.None));
        Assert.Equal("clipboard_write", tool);
        Assert.Equal("一\n二", arguments["text"]!.GetValue<string>());
        Assert.Null(await AgentPipeProtocol.ReadLineAsync(stream, CancellationToken.None));
        Assert.Equal(3, AgentPipeProtocol.ParseResponse(AgentPipeProtocol.Success(Object("""{"n":3}""")))["n"]!.GetValue<int>());
        Assert.Equal("denied", Assert.Throws<AgentCallException>(() => AgentPipeProtocol.ParseResponse(AgentPipeProtocol.Failure("denied"))).Message);
        Assert.Throws<AgentCallException>(() => AgentPipeProtocol.ParseResponse(null));
        Assert.Throws<AgentCallException>(() => AgentPipeProtocol.ParseRequest("{}"));
        using var huge = new MemoryStream(Encoding.ASCII.GetBytes(new string('a', AgentPipeProtocol.MaximumLineBytes + 1)));
        await Assert.ThrowsAsync<AgentCallException>(() => AgentPipeProtocol.ReadLineAsync(huge, CancellationToken.None));
    }

    // ───────────── 参数与结果 ─────────────

    [Fact]
    public void ValidatesArguments()
    {
        var (query, redact) = AgentInboundTools.SearchQuery(Object("""{"query":" a ","kind":"Image","limit":9999,"redact":true}"""));
        Assert.Equal(("a", HistoryFilter.Image, 100, true), (query.Text, query.Filter, query.Limit, redact));
        Assert.Throws<AgentCallException>(() => AgentInboundTools.SearchQuery(Object("""{"kind":"video"}""")));
        Assert.Throws<AgentCallException>(() => AgentInboundTools.RecordId(Object("""{"id":"x"}""")));
        Assert.Equal(new CaptureRegion(-5, 3, 10, 11), AgentInboundTools.Region(Object("""{"rect":{"x":-5,"y":3,"width":10,"height":11}}""")));
        Assert.Throws<AgentCallException>(() => AgentInboundTools.Region(Object("""{"rect":{"x":0,"y":0,"width":1,"height":10}}""")));
        Assert.Throws<AgentCallException>(() => AgentInboundTools.OutputPath(Object("""{"outputPath":"C:\\Users\\me\\.ssh\\config"}""")));
        Assert.Null(AgentInboundTools.OutputPath([]));
        var resolved = AgentInboundTools.ResolvePaths(Object("""{"inputPath":"a.png","outputPath":" ","text":"a.png"}"""), path => @"C:\cwd\" + path);
        Assert.Equal((@"C:\cwd\a.png", " ", "a.png"), (resolved["inputPath"]!.GetValue<string>(), resolved["outputPath"]!.GetValue<string>(), resolved["text"]!.GetValue<string>()));
    }

    [Fact]
    public void PicksWindowsByIdOrName()
    {
        AgentWindow[] windows =
        [
            new(1, 10, "记事本", "notepad", "", new(0, 0, 500, 500), false),
            new(2, 10, "记事本", "notepad", "a.txt", new(0, 0, 500, 500), true),
            new(3, 11, "Microsoft Edge", "msedge", "Docs", new(900, 0, 500, 500), false),
        ];
        Assert.Equal(2, AgentInboundTools.PickWindow(windows, Object("""{"app":"NOTEPAD"}""")).Id);
        Assert.Equal(1, AgentInboundTools.PickWindow(windows, Object("""{"windowID":1}""")).Id);
        Assert.Equal(3, AgentInboundTools.PickWindow(windows, Object("""{"app":"edge","title":"docs"}""")).Id);
        foreach (var bad in new[] { "{}", """{"windowID":9}""", """{"windowID":"x"}""", """{"app":"edge","title":"zzz"}""" })
            Assert.Throws<AgentCallException>(() => AgentInboundTools.PickWindow(windows, Object(bad)));
        Assert.True(AgentWindow.IsOccluded(new(0, 0, 10, 10), [new(5, 5, 10, 10)]));
        Assert.False(AgentWindow.IsOccluded(new(0, 0, 10, 10), [new(10, 0, 10, 10)]));
    }

    [Fact]
    public void RedactsSecretsInSearchResults()
    {
        var record = new ClipboardRecord { Kind = ClipboardKind.Text, Preview = "key sk" + "-" + "abcdefghijklmnopqrstuvwxyz1234567890ABCD", Text = "full", ContentHash = "h", CreatedAt = DateTimeOffset.UnixEpoch, SourceName = "Edge" };
        Assert.DoesNotContain("abcdefghijklmnopqrstuvwxyz", AgentInboundTools.Summary(record, redact: true)["preview"]!.GetValue<string>());
        Assert.Contains("abcdefghijklmnopqrstuvwxyz", AgentInboundTools.Summary(record, redact: false)["preview"]!.GetValue<string>());
        Assert.False(AgentInboundTools.Summary(record, redact: false).ContainsKey("text"));
        var full = AgentInboundTools.Full(record, @"C:\i.png");
        Assert.Equal(("full", @"C:\i.png", "Edge"), (full["text"]!.GetValue<string>(), full["imagePath"]!.GetValue<string>(), full["sourceApp"]!.GetValue<string>()));
    }

    [Fact]
    public void BuildsAnnotationsOrExplainsWhatIsMissing()
    {
        StructuredOcrBlock[] texts = [new("保 存", 0.5, 0.5, 0.1, 0.05), new("token abc", 0.1, 0.1, 0.2, 0.05), new("TOKEN def", 0.1, 0.3, 0.2, 0.05)];
        var items = JsonNode.Parse("""[{"type":"step","number":3,"targetText":"保存"},{"type":"redact","targetText":"token"},{"type":"arrow","from":{"x":100,"y":50},"to":{"x":500,"y":250}},{"type":"arrow","from":{"x":0,"y":0},"to":{"x":1,"y":1}}]""")!.AsArray();
        Assert.True(AgentInboundTools.NeedsRecognition(items));
        var annotations = AgentInboundTools.Annotations(items, 1000, 500, texts);
        Assert.Equal([CaptureTool.StepStamp, CaptureTool.Mosaic, CaptureTool.Mosaic, CaptureTool.Arrow, CaptureTool.Arrow], annotations.Select(annotation => annotation.Tool));
        Assert.Equal(3, annotations[0].SequenceNumber);
        Assert.Equal(new CapturePoint(0.1, 0.1), annotations[3].Start);
        Assert.Equal(new CapturePoint(1, 1), annotations[4].End);
        foreach (var bad in new[] { """[{"type":"redact","targetText":"missing"}]""", """[{"type":"box"}]""", """[{"type":"arrow","from":{"x":1}}]""", """[{"type":"circle"}]""", "[3]" })
            Assert.Throws<AgentCallException>(() => AgentInboundTools.Annotations(JsonNode.Parse(bad)!.AsArray(), 10, 10, texts));
    }

    [Theory]
    [InlineData(1)]
    [InlineData(8)]
    [InlineData(27)]
    [InlineData(400)]
    public void DrawsNumberedBadgeInsideItsCircle(int number)
    {
        var pixels = new byte[100 * 100 * 4];
        StepBadgeRasterizer.Draw(pixels, 100, 100, new(CaptureTool.StepStamp, new(0.5, 0.5), new(0.5, 0.5), 0xFF3B30, 12, "", number));
        int White() => Enumerable.Range(0, 100 * 100).Count(index => Math.Abs(index % 100 - 50) < 20 && Math.Abs(index / 100 - 50) < 20 && pixels[index * 4] > 240);
        Assert.InRange(White(), 30, 900);
        Assert.Equal(0, pixels[0]);
        Assert.Equal(0, pixels[(50 * 100 + 15) * 4 + 2]);
        // 贴边时只画可见部分。
        StepBadgeRasterizer.Draw(pixels, 100, 100, new(CaptureTool.StepStamp, new(0, 1), new(0, 1), 0xFFFFFF, 12, "", number));
    }

    // ───────────── 终端命令 ─────────────

    [Fact]
    public void ShimSurvivesNonAsciiProfiles()
    {
        string? Env(string name) => name == "LOCALAPPDATA" ? @"C:\Users\张三\AppData\Local" : null;
        Assert.Equal("@\"%LOCALAPPDATA%\\PastePlus\\current\\PastePlus.exe\" cli %*\r\n", AgentShim.Content(@"C:\Users\张三\AppData\Local\PastePlus\current\PastePlus.exe", Env));
        Assert.Equal("@\"D:\\Apps\\PastePlus.exe\" cli %*\r\n", AgentShim.Content(@"D:\Apps\PastePlus.exe", Env));
        Assert.Null(AgentShim.Content(@"D:\应用\PastePlus.exe", Env));
        Assert.Null(AgentShim.Content(@"D:\100%\PastePlus.exe", Env));
        Assert.Equal(@"C:\a;%X%\b;C:\cli", AgentShim.AppendPath(@"C:\a;%X%\b;", @"C:\cli"));
        Assert.Equal(@"C:\cli", AgentShim.AppendPath(null, @"C:\cli"));
        Assert.Null(AgentShim.AppendPath(@"C:\a;c:\CLI\", @"C:\cli"));
        Assert.Equal(@"C:\P\PastePlus.exe", JsonNode.Parse(AgentShim.McpConfiguration(@"C:\P\PastePlus.exe"))!["mcpServers"]!["pasteplus"]!["command"]!.GetValue<string>());
        Assert.Contains("clipboard search", AgentShim.SkillGuide(@"C:\P\PastePlus.exe"));
    }
}
