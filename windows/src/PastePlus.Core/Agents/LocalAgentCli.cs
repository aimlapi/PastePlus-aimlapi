using System.Text;
using System.Text.Json.Nodes;

namespace PastePlus.Core.Agents;

/// <summary>一次对话 / 标注 / 翻译请求。模型与思考强度为空时跟随 CLI 自身配置。</summary>
public sealed record LocalAgentTurnRequest(string SystemPrompt, string UserPrompt, byte[]? ImagePng = null, TimeSpan? Timeout = null, string Model = "", string Effort = "")
{
    public static readonly TimeSpan DefaultTimeout = TimeSpan.FromSeconds(75);

    public LocalAgentTurnRequest With(LocalAgentCliPreference? preference) =>
        preference is null ? this : this with { Model = preference.Model, Effort = preference.Effort };
}

/// <summary>
/// 启动参数。提示词一律走标准输入：Windows 命令行上限 32767 字符（经 cmd.exe 只有 8191），
/// 而提示词带着整屏 OCR 文字，且可能含 %、&amp;、" 等会被 cmd 解释的字符。参数里只有固定选项、已过滤的模型名和临时路径。
/// </summary>
public sealed record LocalAgentLaunchPlan(IReadOnlyList<string> Arguments, string StandardInput, LocalAgentStreamFormat Format, string? LastMessageFile = null);

/// <summary>PastePlus 能直接调用的 CLI 及其能力，与 mac 的五个 Direct Adapter 对应。</summary>
public static class LocalAgentCli
{
    /// <summary>按推荐顺序排列。</summary>
    public static IReadOnlyList<string> SupportedIds { get; } = ["claude-code-cli", "codex-cli", "antigravity-cli", "gemini-cli", "opencode-cli"];

    /// <summary>传给子进程前要清除的变量：从某个 Claude Code 会话里启动 PastePlus 时，避免被当作嵌套会话拒绝。</summary>
    public static IReadOnlyList<string> StrippedEnvironmentKeys { get; } = ["CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SSE_PORT"];

    public static bool SupportsVision(string agentId) => agentId is "claude-code-cli" or "codex-cli" or "antigravity-cli";

    /// <summary>Antigravity 把强度写在模型名里，单独传会被部分模型拒绝。</summary>
    public static bool SupportsEffort(string agentId) => agentId is "claude-code-cli" or "codex-cli";

    /// <summary>查询模型列表的参数；没有查询命令的 CLI 返回 null。</summary>
    public static IReadOnlyList<string>? ModelListArguments(string agentId) => agentId switch
    {
        "codex-cli" => ["debug", "models"],
        "antigravity-cli" => ["models"],
        _ => null,
    };

    public static LocalAgentLaunchPlan? Plan(string agentId, LocalAgentTurnRequest request, string workingDirectory, string? imagePath)
    {
        var model = LocalAgentCliPreference.SanitizeModel(request.Model);
        var effort = LocalAgentCliPreference.NormalizeEffort(request.Effort);
        switch (agentId)
        {
            case "claude-code-cli":
            {
                List<string> args = ["--print", "--output-format", "stream-json", "--verbose", "--no-session-persistence", "--disable-slash-commands"];
                if (model.Length > 0) args.AddRange(["--model", model]);
                if (effort.Length > 0) args.AddRange(["--effort", effort]);
                if (imagePath is not null) args.AddRange(["--add-dir", workingDirectory, "--allowedTools", "Read", "--tools", "Read"]);
                else args.AddRange(["--tools", ""]);
                return new(args, Prompt(request, imagePath, readImage: true), LocalAgentStreamFormat.ClaudeStreamJson);
            }
            case "codex-cli":
            {
                var last = AgentCliLocator.Join(workingDirectory, "codex-last-message.txt");
                List<string> args = ["exec", "--skip-git-repo-check", "--ephemeral", "--sandbox", "read-only", "--json", "--color", "never", "-o", last];
                if (model.Length > 0) args.AddRange(["-m", model]);
                // 值不加引号：Codex 解析不成 TOML 时按原字符串处理，命令行里也就不会出现需要转义的引号。
                if (effort.Length > 0) args.AddRange(["-c", $"model_reasoning_effort={effort}"]);
                if (imagePath is not null) args.AddRange(["-i", imagePath]);
                args.Add("-");
                return new(args, Prompt(request, imagePath, readImage: false), LocalAgentStreamFormat.CodexJsonl, last);
            }
            case "antigravity-cli":
            {
                List<string> args = ["--input-format", "stream-json", "--output-format", "stream-json", "--disable-slash-commands"];
                if (model.Length > 0) args.Add($"--model={model}");
                if (imagePath is not null) args.AddRange(["--add-dir", workingDirectory]);
                var message = new JsonObject
                {
                    ["event"] = "user",
                    ["message"] = new JsonObject { ["role"] = "user", ["content"] = Prompt(request, imagePath, readImage: true) },
                };
                return new(args, AgentJson.Compact(message) + "\n", LocalAgentStreamFormat.AgyStreamJson);
            }
            case "gemini-cli":
                return new(model.Length > 0 ? ["-m", model] : [], Prompt(request, null, readImage: false), LocalAgentStreamFormat.PlainText);
            case "opencode-cli":
                return new(["run", "--format", "json", .. model.Length > 0 ? new[] { "-m", model } : []], Prompt(request, null, readImage: false), LocalAgentStreamFormat.OpenCodeJson);
            default:
                return null;
        }
    }

    private static string Prompt(LocalAgentTurnRequest request, string? imagePath, bool readImage)
    {
        var parts = new List<string>(3);
        if (request.SystemPrompt.Trim() is { Length: > 0 } system) parts.Add(system);
        if (imagePath is not null && readImage)
        {
            parts.Add($"""
                [Attached Screenshot Image]
                Path: {imagePath}
                Please look at this image file first (using your Read or view_file tool) before answering or generating annotations. Only read it; never modify it.
                """);
        }
        parts.Add(request.UserPrompt);
        return string.Join("\n\n", parts);
    }

    /// <summary>诊断日志用的参数：提示词不在参数里，只需把临时目录折叠掉。</summary>
    public static string DescribeForLog(LocalAgentLaunchPlan plan, string workingDirectory) =>
        string.Join(' ', plan.Arguments.Select(argument => argument.Replace(workingDirectory, "<work>", StringComparison.OrdinalIgnoreCase) is { Length: > 0 } text ? text : "\"\""));
}

/// <summary>实际要启动的程序：npm / pnpm 的 .cmd 外壳会还原成 node.exe + 脚本或真正的 exe。</summary>
public sealed record AgentExecutable(string FileName, IReadOnlyList<string> PrefixArguments, bool NeedsCommandShell = false);

/// <summary>
/// 在 Windows 上定位命令行 Agent。桌面程序拿到的 PATH 停留在登录或安装时，刚装好的 CLI 不在其中，
/// 所以调用方要另外传入注册表里最新的用户 / 系统 PATH，再补上各安装方式的固定目录。
/// </summary>
public static class AgentCliLocator
{
    private static readonly string[] Extensions = [".exe", ".com", ".cmd", ".bat"];

    /// <summary>路径规则固定按 Windows 处理，便于在 macOS 上测试。</summary>
    internal static string Join(string directory, string name) => directory.TrimEnd('\\', '/') + "\\" + name;

    public static IReadOnlyList<string> SearchDirectories(IEnumerable<string?> pathValues, Func<string, string?> environment)
    {
        var result = new List<string>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        void Add(string? raw)
        {
            var directory = raw?.Trim().Trim('"').Trim();
            // 相对路径（例如 PATH 里的 "."）会让当前目录里的同名程序被执行，一律忽略。
            if (string.IsNullOrEmpty(directory) || !IsRooted(directory)) return;
            var normalized = directory.Length > 3 ? directory.TrimEnd('\\', '/') : directory;
            if (seen.Add(normalized)) result.Add(normalized);
        }
        foreach (var value in pathValues)
            foreach (var entry in (value ?? "").Split(';')) Add(entry);
        void AddUnder(string variable, params ReadOnlySpan<string> children)
        {
            if (environment(variable) is not { Length: > 0 } root) return;
            foreach (var child in children) Add(Join(root, child));
        }
        AddUnder("USERPROFILE", @".local\bin", @".bun\bin", @".volta\bin", @".opencode\bin", @".cargo\bin", @"scoop\shims", @".npm-global");
        AddUnder("APPDATA", "npm");
        AddUnder("LOCALAPPDATA", "pnpm", @"pnpm\bin", @"Volta\bin", @"Microsoft\WinGet\Links", @"Microsoft\WindowsApps", @"Programs\Antigravity\bin");
        AddUnder("ProgramFiles", "nodejs");
        return result;
    }

    private static bool IsRooted(string path) =>
        (path.Length >= 3 && char.IsAsciiLetter(path[0]) && path[1] == ':' && path[2] is '\\' or '/') || path.StartsWith(@"\\", StringComparison.Ordinal);

    /// <summary>同一目录里 .exe 优先于 .cmd；无扩展名的 npm 脚本是给 Git Bash 用的，不能直接启动。</summary>
    public static string? Find(IEnumerable<string> commands, IReadOnlyList<string> directories, Func<string, bool> exists)
    {
        foreach (var command in commands)
        {
            var name = command.Trim();
            if (name.Length == 0) continue;
            if (IsRooted(name))
            {
                if (exists(name)) return name;
                continue;
            }
            // 命令名只能是文件名，不允许带路径跳出搜索目录。
            if (name.IndexOfAny(['\\', '/', ':', '"', '<', '>', '|', '*', '?']) >= 0) continue;
            var hasExtension = Extensions.Any(extension => name.EndsWith(extension, StringComparison.OrdinalIgnoreCase));
            foreach (var directory in directories)
            {
                if (hasExtension)
                {
                    if (Join(directory, name) is var exact && exists(exact)) return exact;
                    continue;
                }
                foreach (var extension in Extensions)
                    if (Join(directory, name + extension) is var candidate && exists(candidate)) return candidate;
            }
        }
        return null;
    }

    public static AgentExecutable Resolve(string path, IReadOnlyList<string> directories, Func<string, bool> exists, Func<string, string?> readText)
    {
        if (!path.EndsWith(".cmd", StringComparison.OrdinalIgnoreCase) && !path.EndsWith(".bat", StringComparison.OrdinalIgnoreCase)) return new(path, []);
        return ParseShim(path, readText(path), directories, exists) ?? new(path, [], NeedsCommandShell: true);
    }

    /// <summary>解析 npm / pnpm 生成的外壳；格式不认识或目标不存在时返回 null，改由 cmd.exe 运行。</summary>
    internal static AgentExecutable? ParseShim(string path, string? content, IReadOnlyList<string> directories, Func<string, bool> exists)
    {
        if (string.IsNullOrEmpty(content) || content.Length > 64 * 1024) return null;
        var directory = path[..path.LastIndexOfAny(['\\', '/'])];
        foreach (var line in content.Split('\n').Reverse())
        {
            if (!line.Contains("%*", StringComparison.Ordinal)) continue;
            var tokens = Tokens(line[..line.LastIndexOf("%*", StringComparison.Ordinal)]);
            var index = tokens.FindLastIndex(token => token.Contains("%dp0%", StringComparison.OrdinalIgnoreCase) || token.Contains("%~dp0", StringComparison.OrdinalIgnoreCase));
            if (index < 0) continue;
            var relative = tokens[index].Replace("%~dp0", "", StringComparison.OrdinalIgnoreCase).Replace("%dp0%", "", StringComparison.OrdinalIgnoreCase).TrimStart('\\', '/').Replace('/', '\\');
            if (relative.Contains('%', StringComparison.Ordinal)) return null;
            var target = Join(directory, relative);
            if (!exists(target)) return null;
            if (target.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) return new(target, []);
            if (!target.EndsWith(".js", StringComparison.OrdinalIgnoreCase) && !target.EndsWith(".cjs", StringComparison.OrdinalIgnoreCase) && !target.EndsWith(".mjs", StringComparison.OrdinalIgnoreCase)) return null;
            var node = Join(directory, "node.exe") is var local && exists(local) ? local : Find(["node.exe"], directories, exists);
            if (node is null) return null;
            // 脚本前可能带 node 自己的参数，例如 gemini 的 --no-warnings=DEP0040。
            var options = new List<string>();
            for (var current = index - 1; current >= 0 && tokens[current].StartsWith('-'); current--) options.Insert(0, tokens[current]);
            return new(node, [.. options, target]);
        }
        return null;
    }

    private static List<string> Tokens(string line)
    {
        var tokens = new List<string>();
        var current = new StringBuilder();
        var quoted = false;
        foreach (var ch in line)
        {
            if (ch == '"') { quoted = !quoted; continue; }
            if (!quoted && char.IsWhiteSpace(ch))
            {
                if (current.Length > 0) { tokens.Add(current.ToString()); current.Clear(); }
                continue;
            }
            current.Append(ch);
        }
        if (current.Length > 0) tokens.Add(current.ToString());
        return tokens;
    }

    /// <summary>
    /// cmd.exe 的参数串：/s 会去掉最外层引号，里面每一项各自加引号，&amp; | ( ) 就只是普通字符。
    /// 含引号、换行或 % 的参数无法在 cmd 里可靠转义，返回 null 拒绝启动。
    /// </summary>
    public static string? CommandShellArguments(string scriptPath, IEnumerable<string> arguments)
    {
        var builder = new StringBuilder("/d /s /c \"");
        var first = true;
        foreach (var item in arguments.Prepend(scriptPath))
        {
            if (item.IndexOfAny(['"', '\r', '\n', '%']) >= 0) return null;
            if (!first) builder.Append(' ');
            first = false;
            // 以反斜杠结尾的参数会把后面的引号转义掉。
            builder.Append('"').Append(item).Append(item.EndsWith('\\') ? "\\\"" : "\"");
        }
        return builder.Append('"').ToString();
    }
}
