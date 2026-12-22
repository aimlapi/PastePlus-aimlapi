using System.Text.Json.Nodes;
using PastePlus.Core.Agents;
using PastePlus.Core.Localization;
using PastePlus.Core.Presentation;
using PastePlus.Core.Services;
using PastePlus.Core.Settings;

namespace PastePlus.Tests;

public class LocalAgentTests
{
    private static LocalAgentStreamEvent[] Parse(string line, LocalAgentStreamFormat format) => [.. LocalAgentStreamParser.ParseLine(line, format)];

    [Fact]
    public void ProviderIdRoundTrips()
    {
        Assert.Equal("codex-cli", LocalAgentProviderId.ParseCli(LocalAgentProviderId.ForCli("codex-cli")));
        Assert.Null(LocalAgentProviderId.ParseCli("cli: "));
        Assert.Null(LocalAgentProviderId.ParseCli("ep-1"));
        Assert.False(LocalAgentProviderId.IsCli(""));
    }

    [Fact]
    public void ParsesClaudeStream()
    {
        const LocalAgentStreamFormat f = LocalAgentStreamFormat.ClaudeStreamJson;
        Assert.Equal([LocalAgentStreamEvent.Status("init")], Parse("""{"type":"system","subtype":"init"}""", f));
        Assert.Equal([LocalAgentStreamEvent.Status("reading_image")], Parse("""{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read"}]}}""", f));
        Assert.Equal([LocalAgentStreamEvent.Snapshot("你好")], Parse("""{"type":"assistant","message":{"content":[{"type":"text","text":"你好"}]}}""", f));
        Assert.Equal([LocalAgentStreamEvent.Final("OK"), LocalAgentStreamEvent.Completed], Parse("""{"type":"result","is_error":false,"result":" OK "}""", f));
        Assert.Equal([LocalAgentStreamEvent.Error("no login"), LocalAgentStreamEvent.Completed], Parse("""{"type":"result","is_error":true,"result":"no login"}""", f));
        Assert.Empty(Parse("not json", f));
        Assert.Empty(Parse("""{"type":"assistant","message":{"content":"plain"}}""", f));
    }

    [Fact]
    public void ParsesCodexStream()
    {
        const LocalAgentStreamFormat f = LocalAgentStreamFormat.CodexJsonl;
        Assert.Equal([LocalAgentStreamEvent.Status("thinking")], Parse("""{"type":"turn.started"}""", f));
        Assert.Equal([LocalAgentStreamEvent.Status("running_tool")], Parse("""{"type":"item.started","item":{"type":"command_execution"}}""", f));
        Assert.Equal([LocalAgentStreamEvent.Final("done")], Parse("""{"type":"item.completed","item":{"type":"agent_message","text":"done"}}""", f));
        Assert.Equal([LocalAgentStreamEvent.Snapshot("do")], Parse("""{"type":"item.updated","item":{"type":"agent_message","text":"do"}}""", f));
        Assert.Equal([LocalAgentStreamEvent.Error("quota"), LocalAgentStreamEvent.Completed], Parse("""{"type":"turn.failed","error":{"message":"quota"}}""", f));
    }

    [Fact]
    public void ParsesAgyStream()
    {
        const LocalAgentStreamFormat f = LocalAgentStreamFormat.AgyStreamJson;
        Assert.Empty(Parse("""{"event":"step_update","step_update":{"step_type":"user_input","state":"DONE"}}""", f));
        Assert.Equal([LocalAgentStreamEvent.Delta("O")], Parse("""{"event":"step_update","step_update":{"step_type":"agent_response","text_delta":"O"}}""", f));
        Assert.Equal([LocalAgentStreamEvent.Status("reading_image")], Parse("""{"event":"step_update","step_update":{"step_type":"view_file"}}""", f));
        Assert.Equal([LocalAgentStreamEvent.Final("OK"), LocalAgentStreamEvent.Completed], Parse("""{"event":"result","result":{"status":"SUCCESS","response":"OK\n"}}""", f));
        Assert.Equal([LocalAgentStreamEvent.Error("bad"), LocalAgentStreamEvent.Completed], Parse("""{"event":"result","result":{"status":"ERROR","response":"","error":"bad"}}""", f));
    }

    [Fact]
    public void ParsesOpenCodeStream()
    {
        const LocalAgentStreamFormat f = LocalAgentStreamFormat.OpenCodeJson;
        Assert.Equal([LocalAgentStreamEvent.Delta("hi")], Parse("""{"type":"text","part":{"text":"hi"}}""", f));
        Assert.Equal([LocalAgentStreamEvent.Error("update")], Parse("""{"type":"error","error":{"name":"APIError","data":{"message":"update"}}}""", f));
    }

    [Fact]
    public void TimingClampsAndSplits()
    {
        var saved = AppLocalization.Preference;
        AppLocalization.SetPreference(AppLanguage.ZhHans);
        try
        {
            Assert.Equal("用时 4.2s（调用 1.8s · 思考 2.4s）", new LocalAgentTiming(4.2, 1.8, 2.4).DetailedSummary);
            Assert.Equal("用时 14.2s（识别 10.0s · 调用 1.8s · 思考 2.4s）", new LocalAgentTiming(4.2, 1.8, 2.4).AddingRecognition(10).DetailedSummary);
            Assert.Equal("用时 3.2s", new LocalAgentTiming(3).AddingRecognition(0.2).DetailedSummary);
            Assert.Equal(2, new LocalAgentTiming(2, 9, 1).InvocationSeconds);
            Assert.Equal("调用 3s", LocalAgentTiming.Live(3.4, null, isCli: true));
            Assert.Equal("5s（调用 1.5s · 思考 3s）", LocalAgentTiming.Live(5, 1.5, isCli: true));
            Assert.Equal("5s", LocalAgentTiming.Live(5, null, isCli: false));
        }
        finally { AppLocalization.SetPreference(saved); }
    }

    [Fact]
    public void PlanAcceptsFencedInlineAndPlainReplies()
    {
        var plan = CanvasAgentPlan.Parse("好的 \"说明\"：\n```json\n{\"message\":\" 完成 \",\"actions\":[{\"tool\":\"add_arrow\",\"from\":[0,0],\"to\":[1,1]},{\"name\":\"add_mosaic\",\"args\":{\"targetText\":\"a\"}},{\"tool\":\" \"}]}\n```");
        Assert.True(plan.Structured);
        Assert.Equal("完成", plan.Message);
        Assert.Equal(["add_arrow", "add_mosaic"], plan.Actions.Select(action => action.Tool));
        Assert.False(plan.Actions[0].Arguments.ContainsKey("tool"));

        Assert.Equal("ok", CanvasAgentPlan.Parse("It's a \"quote then {\"message\":\"ok\"} tail").Message);
        Assert.Equal("{\"count\":3}", CanvasAgentPlan.Parse("{\"count\":3}").Message);
        Assert.Equal("就是普通回答", CanvasAgentPlan.Parse(" 就是普通回答 ").Message);
        var many = "{\"message\":\"\",\"actions\":[" + string.Join(',', Enumerable.Repeat("{\"tool\":\"add_line\"}", 40)) + "]}";
        Assert.Equal(CanvasAgentPlan.MaximumActions, CanvasAgentPlan.Parse(many).Actions.Count);
        // 重复键不能让整次对话崩掉。
        Assert.NotNull(CanvasAgentPlan.Parse("{\"message\":\"a\",\"message\":\"b\"}"));
    }

    [Fact]
    public void TranslationRequiresMatchingCount()
    {
        Assert.Equal(["甲", "乙"], LocalAgentTranslation.Parse("```json\n{\"translations\":[\"甲\",\"乙\"]}\n```", 2));
        Assert.Equal(["甲", "乙"], LocalAgentTranslation.Parse("[\"甲\",\"乙\"]", 2));
        Assert.Null(LocalAgentTranslation.Parse("{\"translations\":[\"甲\"]}", 2));
        Assert.Equal(["直接回答"], LocalAgentTranslation.Parse("```\n直接回答\n```", 1));
        var (system, user) = LocalAgentTranslation.BuildPrompts(["a\"b", "中"], "English");
        Assert.Contains("exactly 2 strings", system);
        Assert.Equal("a\"b", JsonNode.Parse(user)!["texts"]![0]!.GetValue<string>());
        Assert.Contains("中", user);
    }

    [Fact]
    public void PreferenceSanitizesAndUpserts()
    {
        Assert.Equal("", new LocalAgentCliPreference("a", "--dangerously").Model);
        Assert.Equal("", new LocalAgentCliPreference("a", "x & calc").Model);
        Assert.Equal("openai/gpt-6-luna[1m]", new LocalAgentCliPreference("a", " openai/gpt-6-luna[1m] ").Model);
        Assert.Equal("low", LocalAgentCliPreference.For("missing", []).Effort);
        Assert.Equal("", new LocalAgentCliPreference("a", "", "extreme").Effort);
        var list = LocalAgentCliPreference.Upsert(new("b", "m2"), [new("b", "m1"), new("c")]);
        Assert.Equal(["b", "c"], list.Select(item => item.AgentId));
        Assert.Equal("m2", list[0].Model);
        IReadOnlyList<LocalAgentModelOption> options = LocalAgentModelCatalog.ParseAgy("Fetching models…\ngem-high\tGem High\ngem-low\tGem Low\r\ngem-low\tdup\n");
        Assert.Equal(["gem-high", "gem-low"], options.Select(option => option.Id));
        Assert.Equal("Gem Low", options[1].DisplayName);
        Assert.Equal("gem-low", LocalAgentCliPreference.SuggestedModel("antigravity-cli", options));
        Assert.Null(LocalAgentCliPreference.SuggestedModel("codex-cli", options));
        Assert.Equal(3, LocalAgentCliPreference.ModelChoices("custom", options).Count);
        Assert.Equal(["a"], LocalAgentModelCatalog.ParseCodex("""{"models":[{"slug":"a","display_name":"A"},{"slug":"b","visibility":"hide"}]}""").Select(option => option.Id));
    }

    [Fact]
    public void PreferencesSurviveSettingsRoundTrip()
    {
        var settings = new AppSettings { LocalAgentCliPreferences = [new("codex-cli", "gpt-6-luna", "high"), new("claude-code-cli", "", "")] };
        var decoded = SettingsCodec.Decode(SettingsCodec.Parse(SettingsCodec.Encode(settings)));
        Assert.Equal(["claude-code-cli", "codex-cli"], decoded.LocalAgentCliPreferences.Select(item => item.AgentId));
        Assert.Equal("high", decoded.LocalAgentCliPreferences[1].Effort);
        Assert.Equal("", decoded.LocalAgentCliPreferences[0].Effort);
    }

    [Fact]
    public void LaunchPlansKeepPromptsOffTheCommandLine()
    {
        var request = new LocalAgentTurnRequest("SYS %PATH% \"q\"", "USER & more", Model: "some-model", Effort: "high");
        foreach (var id in LocalAgentCli.SupportedIds)
        {
            var plan = LocalAgentCli.Plan(id, request, @"C:\Temp\work", LocalAgentCli.SupportsVision(id) ? @"C:\Temp\work\capture.png" : null);
            Assert.NotNull(plan);
            Assert.DoesNotContain(plan.Arguments, argument => argument.Contains("SYS") || argument.Contains("USER") || argument.Contains('"'));
            Assert.Contains("USER & more", plan.StandardInput);
            Assert.Contains(plan.Arguments, argument => argument.Contains("some-model"));
            Assert.NotNull(AgentCliLocator.CommandShellArguments(@"C:\npm\x.cmd", plan.Arguments));
            Assert.DoesNotContain(@"C:\Temp\work", LocalAgentCli.DescribeForLog(plan, @"C:\Temp\work"));
        }
        Assert.Null(LocalAgentCli.Plan("kimi-cli", request, @"C:\Temp\work", null));

        var claude = LocalAgentCli.Plan("claude-code-cli", request with { Model = "", Effort = "" }, @"C:\w", null)!;
        Assert.Equal(["--tools", ""], claude.Arguments.TakeLast(2));
        Assert.DoesNotContain("--model", claude.Arguments);
        Assert.Contains("capture.png", LocalAgentCli.Plan("claude-code-cli", request, @"C:\w", @"C:\w\capture.png")!.StandardInput);
        var codex = LocalAgentCli.Plan("codex-cli", request, @"C:\w", @"C:\w\capture.png")!;
        Assert.Equal("-", codex.Arguments[^1]);
        Assert.Contains("model_reasoning_effort=high", codex.Arguments);
        Assert.Equal(@"C:\w\codex-last-message.txt", codex.LastMessageFile);
        var agy = LocalAgentCli.Plan("antigravity-cli", request, @"C:\w", null)!;
        var line = Assert.Single(agy.StandardInput.Split('\n', StringSplitOptions.RemoveEmptyEntries));
        Assert.Equal("SYS %PATH% \"q\"\n\nUSER & more", JsonNode.Parse(line)!["message"]!["content"]!.GetValue<string>());
        Assert.DoesNotContain("--effort", agy.Arguments);
    }

    [Fact]
    public void LocatorSearchesFreshPathAndKnownFolders()
    {
        string? Env(string name) => name switch { "USERPROFILE" => @"C:\Users\me", "APPDATA" => @"C:\Users\me\AppData\Roaming", _ => null };
        var directories = AgentCliLocator.SearchDirectories([@"C:\Windows;.;""C:\Tools\"";relative\bin", @"c:\tools;D:\cli", null], Env);
        Assert.Equal([@"C:\Windows", @"C:\Tools", @"D:\cli", @"C:\Users\me\.local\bin"], directories.Take(4));
        Assert.Contains(@"C:\Users\me\AppData\Roaming\npm", directories);

        var files = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { @"D:\cli\claude", @"D:\cli\claude.cmd", @"C:\Users\me\.local\bin\claude.exe", @"D:\evil.exe" };
        Assert.Equal(@"D:\cli\claude.cmd", AgentCliLocator.Find(["claude"], directories, files.Contains));
        files.Add(@"D:\cli\claude.exe");
        Assert.Equal(@"D:\cli\claude.exe", AgentCliLocator.Find(["claude"], directories, files.Contains));
        Assert.Null(AgentCliLocator.Find([@"..\evil"], directories, files.Contains));
        Assert.Equal(@"D:\evil.exe", AgentCliLocator.Find([@"D:\evil.exe"], directories, files.Contains));
    }

    [Fact]
    public void LocatorUnwrapsNpmAndPnpmShims()
    {
        const string npmJs = "@ECHO off\r\nGOTO start\r\n:find_dp0\r\nSET dp0=%~dp0\r\nEXIT /b\r\n:start\r\nSETLOCAL\r\nCALL :find_dp0\r\n\r\nIF EXIST \"%dp0%\\node.exe\" (\r\n  SET \"_prog=%dp0%\\node.exe\"\r\n) ELSE (\r\n  SET \"_prog=node\"\r\n)\r\n\r\nendLocal & goto #_undefined_# 2>NUL || title %COMSPEC% & \"%_prog%\" --no-warnings=DEP0040 \"%dp0%\\node_modules\\@google\\gemini-cli\\dist\\index.js\" %*\r\n";
        const string npmExe = "@ECHO off\r\nCALL :find_dp0\r\n\"%dp0%\\node_modules\\@anthropic-ai\\claude-code\\bin\\claude.exe\"   %*\r\n";
        const string pnpm = "@IF EXIST \"%~dp0\\node.exe\" (\r\n  \"%~dp0\\node.exe\"  \"%~dp0\\global\\5\\codex\\bin\\codex.js\" %*\r\n) ELSE (\r\n  node  \"%~dp0\\global\\5\\codex\\bin\\codex.js\" %*\r\n)\r\n";
        var files = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            @"C:\nodejs\node.exe", @"C:\npm\node_modules\@google\gemini-cli\dist\index.js", @"C:\npm\node_modules\@anthropic-ai\claude-code\bin\claude.exe", @"C:\npm\global\5\codex\bin\codex.js",
        };
        IReadOnlyList<string> directories = [@"C:\npm", @"C:\nodejs"];
        AgentExecutable Resolve(string? content) => AgentCliLocator.Resolve(@"C:\npm\tool.cmd", directories, files.Contains, _ => content);

        var gemini = Resolve(npmJs);
        Assert.Equal(@"C:\nodejs\node.exe", gemini.FileName);
        Assert.Equal(["--no-warnings=DEP0040", @"C:\npm\node_modules\@google\gemini-cli\dist\index.js"], gemini.PrefixArguments);
        Assert.Equal(@"C:\npm\node_modules\@anthropic-ai\claude-code\bin\claude.exe", Resolve(npmExe).FileName);
        Assert.Equal([@"C:\npm\global\5\codex\bin\codex.js"], Resolve(pnpm).PrefixArguments);

        Assert.True(Resolve("@echo custom %*").NeedsCommandShell);
        Assert.True(Resolve(null).NeedsCommandShell);
        files.Remove(@"C:\nodejs\node.exe");
        Assert.True(Resolve(npmJs).NeedsCommandShell);
        Assert.False(AgentCliLocator.Resolve(@"C:\npm\claude.exe", directories, files.Contains, _ => throw new InvalidOperationException()).NeedsCommandShell);
    }

    [Fact]
    public void CommandShellRefusesUnsafeArguments()
    {
        Assert.Equal("/d /s /c \"\"C:\\a b\\x.cmd\" \"--tools\" \"\" \"C:\\R&D\\\\\"\"", AgentCliLocator.CommandShellArguments(@"C:\a b\x.cmd", ["--tools", "", @"C:\R&D\"]));
        Assert.Null(AgentCliLocator.CommandShellArguments(@"C:\x.cmd", ["a\"b"]));
        Assert.Null(AgentCliLocator.CommandShellArguments(@"C:\x.cmd", ["%PATH%"]));
    }

    [Fact]
    public void ModelProtocolsBuildAndParse()
    {
        var openAi = JsonNode.Parse(ModelChatProtocol.BuildRequest(ModelProtocolKind.OpenAICompatible, "qwen3", "s", "u", [1, 2, 3]))!;
        Assert.Equal("data:image/png;base64,AQID", openAi["messages"]![1]!["content"]![1]!["image_url"]!["url"]!.GetValue<string>());
        Assert.Equal(0.2, openAi["temperature"]!.GetValue<double>());
        Assert.Null(JsonNode.Parse(ModelChatProtocol.BuildRequest(ModelProtocolKind.OpenAICompatible, "gpt-6-luna", "s", "u", null))!["temperature"]);
        var claude = JsonNode.Parse(ModelChatProtocol.BuildRequest(ModelProtocolKind.AnthropicMessages, "claude-sonnet-5-5", "s", "u", [1]))!;
        Assert.Equal("s", claude["system"]!.GetValue<string>());
        Assert.Equal("image", claude["messages"]![0]!["content"]![0]!["type"]!.GetValue<string>());
        Assert.NotNull(claude["max_tokens"]);

        Assert.Equal("hi", ModelChatProtocol.ParseReply(ModelProtocolKind.OpenAICompatible, """{"choices":[{"message":{"content":" hi "}}]}"""));
        Assert.Equal("a\nb", ModelChatProtocol.ParseReply(ModelProtocolKind.OpenAICompatible, """{"choices":[{"message":{"content":[{"type":"text","text":"a"},{"type":"text","text":"b"}]}}]}"""));
        Assert.Equal("ok", ModelChatProtocol.ParseReply(ModelProtocolKind.AnthropicMessages, """{"content":[{"type":"thinking","thinking":"x"},{"type":"text","text":"ok"}]}"""));
        Assert.Null(ModelChatProtocol.ParseReply(ModelProtocolKind.AnthropicMessages, "<html>"));
        Assert.Null(ModelChatProtocol.ParseReply(ModelProtocolKind.OpenAICompatible, """{"choices":[]}"""));
    }

    // ───────────── 画布动作 ─────────────

    private static readonly StructuredOcrBlock[] Texts =
    [
        new("手 机 号 138 0013 8000", 0.1, 0.1, 0.3, 0.04),
        new("提交订单", 0.5, 0.5, 0.1, 0.04),
        new("备用 138 0013 8000", 0.1, 0.8, 0.3, 0.04),
    ];

    private static CanvasAgentContext Context(Func<string, double, CapturePoint, CaptureTextBounds>? measure = null) => new(1000, 500, 2, 6, 36, Texts, measure);

    private static CanvasAgentEdits Run(string actions, CanvasAgentContext? context = null) =>
        CanvasAgentTools.Apply(CanvasAgentPlan.Parse($"{{\"message\":\"\",\"actions\":[{actions}]}}").Actions, context ?? Context());

    [Fact]
    public void ToolSchemasAreValidJsonAndEveryToolIsHandled()
    {
        foreach (var line in CanvasAgentTools.SystemPrompt.Split('\n').Where(line => line.Contains(" schema=")))
            Assert.IsType<JsonObject>(JsonNode.Parse(line[(line.IndexOf(" schema=", StringComparison.Ordinal) + 8)..]));
        Assert.Equal(10, CanvasAgentTools.ToolNames.Count());
        foreach (var name in CanvasAgentTools.ToolNames.Where(name => name != "clear_ai_annotations"))
        {
            var edits = Run($"{{\"tool\":\"{name}\",\"arguments\":{{\"rect\":[0.2,0.2,0.3,0.3],\"from\":[0,0],\"to\":[1,1],\"points\":[[0,0],[1,1]],\"text\":\"t\",\"number\":2}}}}");
            Assert.Equal(1, edits.AppliedCount);
            Assert.All(edits.Added, annotation => Assert.True(annotation.IsValid));
        }
    }

    [Fact]
    public void MosaicCoversEveryMatchAcrossOcrSpacing()
    {
        var edits = Run("""{"tool":"add_mosaic","arguments":{"targets":["13800138000"],"rect":[0.7,0.1,0.1,0.1]}}""");
        Assert.Equal(1, edits.AppliedCount);
        Assert.Equal(3, edits.Added.Count);
        Assert.All(edits.Added, annotation => Assert.Equal(CaptureTool.Mosaic, annotation.Tool));
        Assert.True(edits.Added[0].Start.X < 0.1 && edits.Added[0].End.X > 0.4);
        // 目标横跨识别块时，包含在目标里的整块也要打码。
        Assert.Single(Run("""{"tool":"add_mosaic","arguments":{"targetText":"点击提交订单继续"}}""").Added);
        Assert.Equal(0, Run("""{"tool":"add_mosaic","arguments":{"targetText":"不存在"}}""").AppliedCount);
    }

    [Fact]
    public void SizesColorsAndStylesFollowTheRequestOrTheToolbar()
    {
        var edits = Run("""
            {"tool":"add_highlight_box","arguments":{"targetText":"提交订单"}},
            {"tool":"add_ellipse","arguments":{"targetText":"提交订单","lineWidth":"thick","color":"blue","style":"dashed"}},
            {"tool":"add_line","arguments":{"from":[0,0.5],"to":[2,0.5],"lineWidth":500,"color":"#00FF00","style":"zigzag"}},
            {"tool":"add_spotlight","arguments":{"targetText":"提交订单","opacity":9}},
            {"tool":"add_step_stamp","arguments":{"number":-3,"x":0.5,"y":0.5}}
            """).Added;
        Assert.Equal(6, edits[0].Size);
        Assert.Equal(AnnotationColors.Default, edits[0].Color);
        Assert.Equal((16d, 0x337AFFu, "dashed"), (edits[1].Size, edits[1].Color, edits[1].LineStyle));
        Assert.True(edits[1].End.X - edits[1].Start.X > edits[0].End.X - edits[0].Start.X);
        Assert.Equal((40d, 0x00FF00u, "solid", 1d), (edits[2].Size, edits[2].Color, edits[2].LineStyle, edits[2].End.X));
        Assert.Equal((0xFFD60Au, 0.7, HighlighterStyle.Rectangle), (edits[3].Color, edits[3].Opacity, edits[3].HighlighterStyle));
        Assert.Equal(1, edits[4].SequenceNumber);
    }

    [Fact]
    public void CalloutsUseMeasuredBoundsAndAvoidTheTarget()
    {
        var above = Run("""{"tool":"add_text_callout","arguments":{"text":"点这里","targetText":"提交订单"}}""", Context((_, size, anchor) => new(anchor.X, anchor.Y, 120, size * 1.4))).Added[0];
        Assert.Equal(36, above.Size);
        Assert.Equal(0.12, above.End.X - above.Start.X, 6);
        Assert.True(above.End.Y <= 0.5);
        var context = Context() with { TextItems = [new("标题", 0.1, 0, 0.1, 0.05)] };
        var below = Run("""{"tool":"add_text_callout","arguments":{"text":"x","targetText":"标题","fontSize":72}}""", context).Added[0];
        Assert.True(below.Start.Y >= 0.05);
        Assert.Equal(45, below.Size); // 72pt × 2 会撑破 500 像素高的选区，按短边 9% 封顶
    }

    [Fact]
    public void InvalidActionsAreSkippedAndClearDropsEarlierOnes()
    {
        Assert.Equal(0, Run("""{"tool":"add_arrow","arguments":{"from":[0],"to":"x"}},{"tool":"rm","arguments":{}},{"tool":"add_text_callout","arguments":{"text":" "}},{"tool":"add_highlight_box","arguments":{"rect":[0,0,-1,1]}}""").AppliedCount);
        var edits = Run("""{"tool":"add_line","arguments":{"from":[0,0],"to":[1,1]}},{"tool":"clear_ai_annotations","arguments":{}},{"tool":"add_arrow","arguments":{"from":[0,0],"to":[1,1]}}""");
        Assert.True(edits.ClearsPrevious);
        Assert.Equal(CaptureTool.Arrow, Assert.Single(edits.Added).Tool);
    }

    [Fact]
    public void UserPromptCarriesSceneAndRecentTurns()
    {
        var annotation = new CaptureAnnotation(CaptureTool.StepStamp, new(0.5, 0.5), new(0.5, 0.5), 0, 6, "", 3);
        var prompt = CanvasAgentTools.BuildUserPrompt("圈出按钮", 1000, 500, Texts, [annotation], Enumerable.Range(1, 9).Select(index => (index % 2 == 1, $"第{index}条")));
        Assert.Contains("提交订单", prompt);
        Assert.Contains("\"kind\":\"stepStamp\"", prompt);
        Assert.Contains("\"number\":3", prompt);
        Assert.DoesNotContain("第3条", prompt);
        Assert.Contains("User: 第9条", prompt);
        Assert.EndsWith("圈出按钮", prompt);
        Assert.All(CanvasAgentQuickAction.All, action => Assert.NotEmpty(action.Prompt));
    }

    [Fact]
    public void BatchTakesOneUndoStepAndFollowsRegionChanges()
    {
        var document = new CaptureDocument();
        var old = new CaptureAnnotation(CaptureTool.Line, new(0, 0), new(1, 1), 0, 2);
        document.Add(old);
        var added = Run("""{"tool":"add_line","arguments":{"from":[0,0],"to":[1,1]}},{"tool":"add_arrow","arguments":{"from":[0,0],"to":[1,1]}}""").Added;
        Assert.Equal(3, document.ApplyBatch([old.Id], added));
        Assert.Equal(2, document.Annotations.Count);
        document.Undo();
        Assert.Equal(old, Assert.Single(document.Annotations));
        Assert.Equal(0, document.ApplyBatch([Guid.NewGuid()], []));
        Assert.True(document.CanRedo);

        var moved = CaptureDocument.Rebased(old, new(100, 100, 100, 100), new(100, 100, 200, 200));
        Assert.Equal(new CapturePoint(0.5, 0.5), moved.End);
    }

    // ───────────── 浮层位置 ─────────────

    [Fact]
    public void DockPrefersBelowThenAboveThenFloats()
    {
        var below = CaptureAgentPlacement.Dock(new(500, 100, 400, 200), new(500, 310, 400, 40), 160, 400, 1600, 900);
        Assert.Equal(360, below.Frame.Top);
        Assert.Equal(700 - 280, below.Frame.Left);
        var above = CaptureAgentPlacement.Dock(new(500, 600, 400, 200), new(500, 810, 400, 40), 160, 400, 1600, 900);
        Assert.Equal(590, above.Frame.Bottom, 6);
        var full = CaptureAgentPlacement.Dock(new(0, 0, 1600, 900), null, 160, 400, 1600, 900);
        Assert.Equal(12, full.Frame.Top);
        var dragged = CaptureAgentPlacement.Dock(new(0, 0, 100, 100), null, 160, 400, 1600, 900, (5000, -50));
        Assert.Equal((1600 - 12 - 560, 12), (dragged.Frame.Left, dragged.Frame.Top));
        Assert.True(CaptureAgentPlacement.Dock(new(0, 0, 100, 100), null, 160, 400, 300, 200).Frame.Width <= 276);
    }

    [Fact]
    public void DockContentAlwaysFitsItsMaximumHeight()
    {
        // 实测：标题 28 + 快捷操作 28 + 输入框 32 + 选项 24，四个间距和上下内边距，共 174。
        const double fixedParts = 174, quickRow = 36;
        for (var height = 184d; height <= 900; height++)
        {
            var (conversation, hidesQuick) = CaptureAgentPlacement.DockContent(height, hasConversation: true);
            Assert.True(fixedParts - (hidesQuick ? quickRow : 0) + conversation <= height, $"{height}");
        }
        Assert.Equal((74, true), CaptureAgentPlacement.DockContent(216, hasConversation: true));
        Assert.False(CaptureAgentPlacement.DockContent(216, hasConversation: false).HideQuickActions);
        Assert.False(CaptureAgentPlacement.DockContent(400, hasConversation: true).HideQuickActions);
    }

    [Fact]
    public void BubbleAndBadgeAvoidOtherChrome()
    {
        var selection = new CaptureToolbarRect(400, 100, 600, 400);
        var toolbar = new CaptureToolbarRect(450, 510, 500, 40);
        var (frame, above) = CaptureAgentPlacement.Bubble(new(800, 516, 28, 28), toolbar, selection, 300, 40, 1600, 900);
        Assert.False(above);
        Assert.Equal((558, 664), (frame.Top, frame.Left));
        Assert.True(CaptureAgentPlacement.Bubble(new(800, 846, 28, 28), new(450, 840, 500, 40), selection, 300, 40, 1600, 900).Above);

        var outer = CaptureAgentPlacement.WorkingBadge(selection, 0, 200, 26, [], 1600, 900);
        Assert.Equal((400, 66), (outer.Left, outer.Top));
        var inner = CaptureAgentPlacement.WorkingBadge(selection with { Top = 10 }, 0, 200, 26, [], 1600, 900);
        Assert.Equal((410, 20), (inner.Left, inner.Top));
        var bottom = CaptureAgentPlacement.WorkingBadge(selection with { Top = 10 }, 0, 200, 26, [new(400, 10, 500, 60)], 1600, 900);
        Assert.Equal(410 - 10 - 26, bottom.Top);
    }
}
