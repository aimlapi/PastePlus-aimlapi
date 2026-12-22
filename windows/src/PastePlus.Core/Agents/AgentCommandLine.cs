using System.Globalization;
using System.Text;
using System.Text.Json.Nodes;

namespace PastePlus.Core.Agents;

public sealed class AgentUsageException(string message) : Exception(message);

/// <summary>解析后的一条 pasteplus 命令。<see cref="Tool"/> 为 null 时只输出 <see cref="Message"/>（帮助、版本）。</summary>
public sealed record AgentCommand(string? Tool, JsonObject Arguments, bool Json, bool Launch, TimeSpan Timeout, string Message = "");

/// <summary>pasteplus 命令行，子命令与选项沿用 mac 版。</summary>
public static class AgentCommandLine
{
    public const string Help = """
        PastePlus command line & MCP server

        USAGE:
          pasteplus <command> [options]

        COMMANDS:
          status                                  Check PastePlus status
          clipboard search [<query>] [--kind all|text|link|image|file] [--favorites] [--limit <n>] [--redact]
                                                  Search clipboard history and recognized image text
          clipboard get <id>                      Fetch one record in full
          clipboard copy (--text <v> | --file <path>) [--group <name>]
                                                  Put text or a file on the clipboard
          groups list                             List favorites folders
          windows list [--app <name>] [--all]     List capturable windows
          capture window (--id <windowID> | --app <name> [--title <text>]) [--occluded] [--styled] [-o <out.png>]
                                                  Capture a window, even if other windows cover it
          capture region --rect x,y,w,h [--styled] [-o <out.png>]
                                                  Capture a screen rectangle (physical pixels)
          annotate <input> [annotations...] [--styled] [-o <out.png>]
            --step "1@Text"                       Numbered badge next to recognized text (repeatable)
            --box "Text"                          Box around recognized text (repeatable)
            --redact "Text"                       Pixelate recognized text (repeatable)
            --arrow x1,y1,x2,y2                   Arrow in image pixels (repeatable)
          mcp                                     Run as a stdio MCP server

        OPTIONS:
          --json                                  Print JSON
          --no-launch                             Do not start PastePlus when it is not running
          --timeout <seconds>                     Request timeout (default: 30)
          --version                               Print version
          -h, --help                              Show this help
        """;

    public static AgentCommand Parse(IReadOnlyList<string> raw, string version)
    {
        var json = false;
        var launch = true;
        var timeout = TimeSpan.FromSeconds(30);
        var rest = new Queue<string>();
        var arguments = new Queue<string>(raw);
        while (arguments.TryDequeue(out var argument))
        {
            // 带值的选项把值一起搬走，值恰好叫 --json 之类时不会被当成全局选项。
            if (argument is "--text" or "--file" or "--group" or "--app" or "--id" or "--title" or "-o" or "--output" or "--rect" or "--step" or "--box" or "--redact" or "--arrow" or "--kind" or "--limit")
            {
                rest.Enqueue(argument);
                if (!(argument == "--redact" && rest.Contains("clipboard")) && arguments.TryDequeue(out var value)) rest.Enqueue(value);
                continue;
            }
            switch (argument)
            {
                case "--json": json = true; break;
                case "--no-launch": launch = false; break;
                case "-h" or "--help": return new(null, [], json, false, timeout, Help);
                case "--version": return new(null, [], json, false, timeout, $"pasteplus {version}");
                case "--timeout":
                    if (!arguments.TryDequeue(out var seconds) || !double.TryParse(seconds, NumberStyles.Float, CultureInfo.InvariantCulture, out var parsed) || parsed is not (> 0 and <= 3600)) throw new AgentUsageException("--timeout expects a number of seconds.");
                    timeout = TimeSpan.FromSeconds(parsed);
                    break;
                default: rest.Enqueue(argument); break;
            }
        }
        if (rest.Count == 0 || rest.Peek() == "help") return new(null, [], json, false, timeout, Help);
        var (tool, parameters) = Command(rest);
        return new(tool, parameters, json, launch, timeout);
    }

    private static (string Tool, JsonObject Arguments) Command(Queue<string> args)
    {
        var name = args.Dequeue();
        if (name is "clipboard" or "groups" or "windows" or "capture") name += " " + (args.TryDequeue(out var action) ? action : "");
        var result = new JsonObject();
        switch (name)
        {
            case "status":
                Done(args);
                return (AgentInboundTools.Status, result);
            case "groups list":
                Done(args);
                return (AgentInboundTools.GroupsList, result);
            case "clipboard search":
            {
                var words = new List<string>();
                while (args.TryDequeue(out var option))
                {
                    switch (option)
                    {
                        case "--kind": result["kind"] = Value(option, args); break;
                        case "--limit": result["limit"] = Integer(option, args); break;
                        case "--favorites": result["favorites"] = true; break;
                        case "--redact": result["redact"] = true; break;
                        default: words.Add(Positional(option)); break;
                    }
                }
                if (words.Count > 0) result["query"] = string.Join(' ', words);
                return (AgentInboundTools.ClipboardSearch, result);
            }
            case "clipboard get":
                result["id"] = args.TryDequeue(out var id) ? Positional(id) : throw new AgentUsageException("Usage: pasteplus clipboard get <id>");
                Done(args);
                return (AgentInboundTools.ClipboardGet, result);
            case "clipboard copy":
                while (args.TryDequeue(out var option)) result[Key(option, ("--text", "text"), ("--file", "file"), ("--group", "group"))] = Value(option, args);
                if (result.ContainsKey("text") == result.ContainsKey("file")) throw new AgentUsageException("Specify exactly one of --text <value> or --file <path>.");
                return (AgentInboundTools.ClipboardWrite, result);
            case "windows list":
                while (args.TryDequeue(out var option))
                {
                    if (option == "--all") result["all"] = true;
                    else result[Key(option, ("--app", "app"))] = Value(option, args);
                }
                return (AgentInboundTools.WindowsList, result);
            case "capture window":
                while (args.TryDequeue(out var option))
                {
                    if (option is "--occluded" or "--styled") result[option[2..]] = true;
                    else if (option == "--id") result["windowID"] = Integer(option, args);
                    else result[Key(option, ("--app", "app"), ("--title", "title"), ("-o", "outputPath"), ("--output", "outputPath"))] = Value(option, args);
                }
                if (result.ContainsKey("windowID") == result.ContainsKey("app")) throw new AgentUsageException("Specify exactly one of --id <windowID> or --app <name>.");
                return (AgentInboundTools.CaptureWindow, result);
            case "capture region":
                while (args.TryDequeue(out var option))
                {
                    if (option == "--styled") result["styled"] = true;
                    else if (option == "--rect")
                    {
                        var rect = Numbers(option, args);
                        result["rect"] = new JsonObject { ["x"] = rect[0], ["y"] = rect[1], ["width"] = rect[2], ["height"] = rect[3] };
                    }
                    else result[Key(option, ("-o", "outputPath"), ("--output", "outputPath"))] = Value(option, args);
                }
                if (!result.ContainsKey("rect")) throw new AgentUsageException("Usage: pasteplus capture region --rect x,y,w,h [--styled] [-o <out.png>]");
                return (AgentInboundTools.CaptureRegion, result);
            case "annotate":
            {
                var items = new JsonArray();
                while (args.TryDequeue(out var option))
                {
                    switch (option)
                    {
                        case "--styled": result["styled"] = true; break;
                        case "-o" or "--output": result["outputPath"] = Value(option, args); break;
                        case "--box" or "--redact": items.Add((JsonNode)new JsonObject { ["type"] = option[2..], ["targetText"] = Value(option, args) }); break;
                        case "--step":
                            var step = Value(option, args).Split('@', 2);
                            if (step.Length != 2 || !int.TryParse(step[0], out var number) || step[1].Trim().Length == 0) throw new AgentUsageException("--step expects \"<number>@<text>\", for example \"1@Save\".");
                            items.Add((JsonNode)new JsonObject { ["type"] = "step", ["number"] = number, ["targetText"] = step[1].Trim() });
                            break;
                        case "--arrow":
                            var points = Numbers(option, args);
                            items.Add((JsonNode)new JsonObject { ["type"] = "arrow", ["from"] = new JsonObject { ["x"] = points[0], ["y"] = points[1] }, ["to"] = new JsonObject { ["x"] = points[2], ["y"] = points[3] } });
                            break;
                        default:
                            if (result.ContainsKey("inputPath")) throw new AgentUsageException($"Unexpected argument: {option}");
                            result["inputPath"] = Positional(option);
                            break;
                    }
                }
                if (!result.ContainsKey("inputPath")) throw new AgentUsageException("Usage: pasteplus annotate <input> [--step \"1@Text\"] [--box \"Text\"] [--redact \"Text\"] [--arrow x1,y1,x2,y2] [-o <out.png>]");
                if (items.Count == 0 && !result.ContainsKey("styled")) throw new AgentUsageException("Specify at least one of --step, --box, --redact, --arrow or --styled.");
                result["annotations"] = items;
                return (AgentInboundTools.ImageAnnotate, result);
            }
            default:
                throw new AgentUsageException($"Unknown command '{name.Trim()}'. Run 'pasteplus --help'.");
        }
    }

    private static void Done(Queue<string> args)
    {
        if (args.TryPeek(out var extra)) throw new AgentUsageException($"Unexpected argument: {extra}");
    }

    private static string Positional(string value) => value.StartsWith('-') ? throw new AgentUsageException($"Unknown option: {value}") : value;

    private static string Key(string option, params ReadOnlySpan<(string Option, string Name)> known)
    {
        foreach (var item in known) if (item.Option == option) return item.Name;
        throw new AgentUsageException($"Unknown option: {option}");
    }

    private static string Value(string option, Queue<string> args) => args.TryDequeue(out var value) && value.Trim().Length > 0 ? value : throw new AgentUsageException($"Missing value for {option}.");

    private static int Integer(string option, Queue<string> args) =>
        int.TryParse(Value(option, args), NumberStyles.Integer, CultureInfo.InvariantCulture, out var value) && value > 0 ? value : throw new AgentUsageException($"{option} expects a positive integer.");

    private static double[] Numbers(string option, Queue<string> args)
    {
        var values = Value(option, args).Split(',').Select(part => double.TryParse(part.Trim(), NumberStyles.Float, CultureInfo.InvariantCulture, out var number) && double.IsFinite(number) ? number : double.NaN).ToArray();
        return values.Length == 4 && !values.Any(double.IsNaN) ? values : throw new AgentUsageException($"{option} expects four comma-separated numbers.");
    }

    /// <summary>终端里给人看的输出；要给程序处理时用 --json。</summary>
    public static string Format(string tool, JsonObject result)
    {
        var lines = new StringBuilder();
        void Rows(string key, Func<JsonObject, string> format, string empty)
        {
            foreach (var item in (result.Array(key) ?? []).OfType<JsonObject>()) lines.AppendLine(format(item));
            if (lines.Length == 0) lines.AppendLine(empty);
        }
        switch (tool)
        {
            case AgentInboundTools.ClipboardSearch:
                Rows("items", item => $"{item.String("id")}  {item.String("kind"),-5}  {OneLine(item.String("preview") ?? "")}", "No matching records.");
                break;
            case AgentInboundTools.GroupsList:
                Rows("groups", item => $"{item.String("name")} ({AgentJson.Number(item["count"]):0})", "No favorites folders.");
                break;
            case AgentInboundTools.WindowsList:
                Rows("windows", item => $"{AgentJson.Number(item["windowID"]):0}  {item.String("app")}  {OneLine(item.String("title") ?? "")}{(item.Bool("occluded") == true ? "  [covered]" : "")}", "No capturable windows.");
                break;
            case AgentInboundTools.ClipboardGet:
                lines.AppendLine(result.String("text") ?? result.String("urlString") ?? result.String("imagePath") ?? result.String("preview") ?? "");
                break;
            default:
                if (result.String("outputPath") is { } path) lines.AppendLine(path);
                else foreach (var (key, value) in result) lines.AppendLine($"{key}: {(value is JsonValue text && text.TryGetValue<string>(out var plain) ? plain : value?.ToJsonString() ?? "")}");
                break;
        }
        return lines.ToString().TrimEnd();
    }

    private static string OneLine(string text)
    {
        var line = string.Join(' ', text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
        return line.Length > 100 ? line[..100] + "…" : line;
    }
}

/// <summary>终端命令 pasteplus.cmd 的内容与安装判断。</summary>
public static class AgentShim
{
    /// <summary>
    /// 批处理文件按系统代码页读取，路径里的中文会变成乱码：能用环境变量表示的部分换成变量，剩下仍有非 ASCII 字符就返回 null。
    /// 放在批处理里还有一个作用：cmd 会等图形程序结束，直接在终端运行 PastePlus.exe 则不会等。
    /// </summary>
    public static string? Content(string executable, Func<string, string?> environment)
    {
        var path = executable;
        foreach (var variable in new[] { "LOCALAPPDATA", "USERPROFILE", "ProgramFiles" })
        {
            if (environment(variable) is not { Length: > 3 } root || !path.StartsWith(root.TrimEnd('\\') + "\\", StringComparison.OrdinalIgnoreCase)) continue;
            path = $"%{variable}%{path[root.TrimEnd('\\').Length..]}";
            break;
        }
        var literal = path[(path.StartsWith('%') ? path.IndexOf('%', 1) + 1 : 0)..];
        return literal.All(ch => ch is >= ' ' and <= '~' and not ('%' or '"')) ? $"@\"{path}\" cli %*\r\n" : null;
    }

    /// <summary>给 PATH 追加目录；已经在里面返回 null。</summary>
    public static string? AppendPath(string? current, string directory)
    {
        var entries = (current ?? "").Split(';', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        return entries.Any(entry => entry.TrimEnd('\\').Equals(directory.TrimEnd('\\'), StringComparison.OrdinalIgnoreCase)) ? null : string.Join(';', entries.Append(directory));
    }

    /// <summary>可直接贴进 Claude / Cursor 等客户端的 MCP 配置。</summary>
    public static string McpConfiguration(string executable) =>
        "{\n  \"mcpServers\": {\n    \"pasteplus\": {\n      \"command\": " + AgentJson.Compact(JsonValue.Create(executable)) + ",\n      \"args\": [\"mcp\"]\n    }\n  }\n}";

    public static string SkillGuide(string executable) => $"""
        # PastePlus CLI & MCP Skill (Windows)
        - MCP server (stdio): `"{executable}" mcp`
        - CLI: `pasteplus <command>` (install it in PastePlus Settings > AI & Agents), or `"{executable}" cli <command>`
        - Search clipboard & recognized image text: `pasteplus clipboard search "<query>" --json`
        - List windows: `pasteplus windows list --json`
        - Capture a covered window: `pasteplus capture window --app "<AppName>" --occluded --json`
        - Capture a region (physical pixels): `pasteplus capture region --rect 0,0,800,600 -o shot.png`
        - Annotate by recognized text: `pasteplus annotate shot.png --step "1@Save" --box "Error" --redact "Token" -o out.png`
        """;
}
