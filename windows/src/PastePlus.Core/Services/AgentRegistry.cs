namespace PastePlus.Core.Services;

/// <summary>
/// Agent 能力位掩码，用于描述桌面端 AI 应用或 CLI Agent 支持的交互与集成方式。
/// </summary>
[Flags]
public enum AgentCapabilities
{
    None = 0,
    AcceptsImagePaste = 1 << 0,
    AcceptsTextPaste = 1 << 1,
    AcceptsCliPathReference = 1 << 2,
    SupportsHeadlessExecution = 1 << 3,
    SupportsMcpClient = 1 << 4,
}

/// <summary>
/// 将本地文件路径格式化为目标 Agent 可直接识别的引用文本格式。
/// </summary>
public enum AgentPathReferenceStyle
{
    AtPrefix,
    PlainQuotedPath,
    MarkdownImage,
}

public static class AgentPathReferenceStyleExtensions
{
    public static string Format(this AgentPathReferenceStyle style, string path)
    {
        ArgumentNullException.ThrowIfNull(path);

        return style switch
        {
            AgentPathReferenceStyle.AtPrefix => ContainsWhitespace(path) ? $"@\"{path}\" " : $"@{path} ",
            AgentPathReferenceStyle.PlainQuotedPath => ContainsWhitespace(path) ? $"\"{path}\"" : path,
            AgentPathReferenceStyle.MarkdownImage => $"![image]({path})",
            _ => path,
        };
    }

    private static bool ContainsWhitespace(string value)
    {
        foreach (var ch in value)
        {
            if (char.IsWhiteSpace(ch))
                return true;
        }
        return false;
    }
}

/// <summary>
/// 单个 AI Agent（桌面端应用或命令行工具）的注册描述信息。
/// </summary>
public sealed record AgentDescriptor(
    string Id,
    string DisplayName,
    IReadOnlyList<string> MacosBundleIdentifiers,
    IReadOnlyList<string> MacosAppNames,
    IReadOnlyList<string> WindowsExecutableHints,
    IReadOnlyList<string> CliCommandNames,
    AgentCapabilities Capabilities,
    AgentPathReferenceStyle PathReferenceStyle = AgentPathReferenceStyle.PlainQuotedPath,
    bool IsBuiltIn = false,
    bool IsEnabled = true);

/// <summary>
/// 内置及自定义 Agent 注册表（与 macOS AgentRegistry 严格对齐）。
/// </summary>
public static class AgentRegistry
{
    public static IReadOnlyList<AgentDescriptor> BuiltInDescriptors { get; } =
    [
        // Desktop apps
        new AgentDescriptor(
            Id: "claude-desktop",
            DisplayName: "Claude",
            MacosBundleIdentifiers: ["com.anthropic.claudefordesktop"],
            MacosAppNames: ["Claude.app"],
            WindowsExecutableHints: ["Claude.exe"],
            CliCommandNames: [],
            Capabilities: AgentCapabilities.AcceptsImagePaste | AgentCapabilities.AcceptsTextPaste,
            PathReferenceStyle: AgentPathReferenceStyle.PlainQuotedPath,
            IsBuiltIn: true,
            IsEnabled: true),
        new AgentDescriptor(
            Id: "chatgpt-desktop",
            DisplayName: "ChatGPT",
            MacosBundleIdentifiers: ["com.openai.chat", "com.openai.codex"],
            MacosAppNames: ["ChatGPT.app"],
            WindowsExecutableHints: ["ChatGPT.exe"],
            CliCommandNames: [],
            Capabilities: AgentCapabilities.AcceptsImagePaste | AgentCapabilities.AcceptsTextPaste,
            PathReferenceStyle: AgentPathReferenceStyle.PlainQuotedPath,
            IsBuiltIn: true,
            IsEnabled: true),
        new AgentDescriptor(
            Id: "antigravity-desktop",
            DisplayName: "Antigravity",
            MacosBundleIdentifiers: ["com.google.antigravity"],
            MacosAppNames: ["Antigravity.app"],
            WindowsExecutableHints: ["Antigravity.exe"],
            CliCommandNames: [],
            Capabilities: AgentCapabilities.AcceptsImagePaste | AgentCapabilities.AcceptsTextPaste,
            PathReferenceStyle: AgentPathReferenceStyle.PlainQuotedPath,
            IsBuiltIn: true,
            IsEnabled: true),
        new AgentDescriptor(
            Id: "cursor-desktop",
            DisplayName: "Cursor",
            MacosBundleIdentifiers: ["com.todesktop.230313mzl4w4u92"],
            MacosAppNames: ["Cursor.app"],
            WindowsExecutableHints: ["Cursor.exe"],
            CliCommandNames: [],
            Capabilities: AgentCapabilities.AcceptsImagePaste | AgentCapabilities.AcceptsTextPaste,
            PathReferenceStyle: AgentPathReferenceStyle.PlainQuotedPath,
            IsBuiltIn: true,
            IsEnabled: true),
        new AgentDescriptor(
            Id: "windsurf-desktop",
            DisplayName: "Windsurf",
            MacosBundleIdentifiers: ["com.exafunction.windsurf"],
            MacosAppNames: ["Windsurf.app"],
            WindowsExecutableHints: ["Windsurf.exe"],
            CliCommandNames: [],
            Capabilities: AgentCapabilities.AcceptsImagePaste | AgentCapabilities.AcceptsTextPaste,
            PathReferenceStyle: AgentPathReferenceStyle.PlainQuotedPath,
            IsBuiltIn: true,
            IsEnabled: true),
        new AgentDescriptor(
            Id: "cherry-studio",
            DisplayName: "Cherry Studio",
            MacosBundleIdentifiers: ["com.kangfenmao.CherryStudio"],
            MacosAppNames: ["Cherry Studio.app"],
            WindowsExecutableHints: ["Cherry Studio.exe"],
            CliCommandNames: [],
            Capabilities: AgentCapabilities.AcceptsImagePaste | AgentCapabilities.AcceptsTextPaste,
            PathReferenceStyle: AgentPathReferenceStyle.PlainQuotedPath,
            IsBuiltIn: true,
            IsEnabled: true),
        new AgentDescriptor(
            Id: "doubao-desktop",
            DisplayName: "豆包 / Doubao",
            MacosBundleIdentifiers: ["com.bytedance.doubao.desktop", "com.larus.nova.desktop"],
            MacosAppNames: ["Doubao.app", "豆包.app"],
            WindowsExecutableHints: ["Doubao.exe"],
            CliCommandNames: [],
            Capabilities: AgentCapabilities.AcceptsImagePaste | AgentCapabilities.AcceptsTextPaste,
            PathReferenceStyle: AgentPathReferenceStyle.PlainQuotedPath,
            IsBuiltIn: true,
            IsEnabled: true),
        // CLI agents
        new AgentDescriptor(
            Id: "claude-code-cli",
            DisplayName: "Claude Code",
            MacosBundleIdentifiers: [],
            MacosAppNames: [],
            WindowsExecutableHints: [],
            CliCommandNames: ["claude"],
            Capabilities: AgentCapabilities.AcceptsCliPathReference | AgentCapabilities.SupportsHeadlessExecution | AgentCapabilities.SupportsMcpClient,
            PathReferenceStyle: AgentPathReferenceStyle.AtPrefix,
            IsBuiltIn: true,
            IsEnabled: true),
        new AgentDescriptor(
            Id: "codex-cli",
            DisplayName: "Codex CLI",
            MacosBundleIdentifiers: [],
            MacosAppNames: [],
            WindowsExecutableHints: [],
            CliCommandNames: ["codex"],
            Capabilities: AgentCapabilities.AcceptsCliPathReference | AgentCapabilities.SupportsHeadlessExecution | AgentCapabilities.SupportsMcpClient,
            PathReferenceStyle: AgentPathReferenceStyle.AtPrefix,
            IsBuiltIn: true,
            IsEnabled: true),
        new AgentDescriptor(
            Id: "antigravity-cli",
            DisplayName: "Antigravity CLI",
            MacosBundleIdentifiers: [],
            MacosAppNames: [],
            WindowsExecutableHints: [],
            CliCommandNames: ["agy"],
            Capabilities: AgentCapabilities.AcceptsCliPathReference | AgentCapabilities.SupportsHeadlessExecution | AgentCapabilities.SupportsMcpClient,
            PathReferenceStyle: AgentPathReferenceStyle.AtPrefix,
            IsBuiltIn: true,
            IsEnabled: true),
        new AgentDescriptor(
            Id: "gemini-cli",
            DisplayName: "Gemini CLI",
            MacosBundleIdentifiers: [],
            MacosAppNames: [],
            WindowsExecutableHints: [],
            CliCommandNames: ["gemini"],
            Capabilities: AgentCapabilities.AcceptsCliPathReference | AgentCapabilities.SupportsHeadlessExecution | AgentCapabilities.SupportsMcpClient,
            PathReferenceStyle: AgentPathReferenceStyle.AtPrefix,
            IsBuiltIn: true,
            IsEnabled: true),
        new AgentDescriptor(
            Id: "opencode-cli",
            DisplayName: "OpenCode",
            MacosBundleIdentifiers: [],
            MacosAppNames: [],
            WindowsExecutableHints: [],
            CliCommandNames: ["opencode"],
            Capabilities: AgentCapabilities.AcceptsCliPathReference | AgentCapabilities.SupportsHeadlessExecution | AgentCapabilities.SupportsMcpClient,
            PathReferenceStyle: AgentPathReferenceStyle.AtPrefix,
            IsBuiltIn: true,
            IsEnabled: true),
        new AgentDescriptor(
            Id: "qwen-cli",
            DisplayName: "Qwen Code",
            MacosBundleIdentifiers: [],
            MacosAppNames: [],
            WindowsExecutableHints: [],
            CliCommandNames: ["qwen"],
            Capabilities: AgentCapabilities.AcceptsCliPathReference | AgentCapabilities.SupportsHeadlessExecution | AgentCapabilities.SupportsMcpClient,
            PathReferenceStyle: AgentPathReferenceStyle.AtPrefix,
            IsBuiltIn: true,
            IsEnabled: true),
        new AgentDescriptor(
            Id: "kimi-cli",
            DisplayName: "Kimi CLI",
            MacosBundleIdentifiers: [],
            MacosAppNames: [],
            WindowsExecutableHints: [],
            CliCommandNames: ["kimi"],
            Capabilities: AgentCapabilities.AcceptsCliPathReference | AgentCapabilities.SupportsHeadlessExecution | AgentCapabilities.SupportsMcpClient,
            PathReferenceStyle: AgentPathReferenceStyle.AtPrefix,
            IsBuiltIn: true,
            IsEnabled: true),
    ];

    /// <summary>合并内置注册表与已启用的自定义 Agent 描述（按 Id 去重，已启用的自定义项可覆盖同 Id 内置项）。</summary>
    public static IReadOnlyList<AgentDescriptor> MergedDescriptors(IEnumerable<AgentDescriptor>? custom = null)
    {
        var result = new List<AgentDescriptor>(BuiltInDescriptors.Count);
        var indexById = new Dictionary<string, int>(StringComparer.Ordinal);

        foreach (var descriptor in BuiltInDescriptors)
        {
            if (string.IsNullOrEmpty(descriptor.Id) || indexById.ContainsKey(descriptor.Id))
                continue;
            indexById[descriptor.Id] = result.Count;
            result.Add(descriptor);
        }

        if (custom is not null)
        {
            foreach (var descriptor in custom)
            {
                if (!descriptor.IsEnabled || string.IsNullOrEmpty(descriptor.Id))
                    continue;
                if (indexById.TryGetValue(descriptor.Id, out var existingIndex))
                {
                    result[existingIndex] = descriptor;
                }
                else
                {
                    indexById[descriptor.Id] = result.Count;
                    result.Add(descriptor);
                }
            }
        }

        return result;
    }

    /// <summary>按 Id 查询合并后的 Agent 描述。</summary>
    public static AgentDescriptor? Descriptor(string id, IEnumerable<AgentDescriptor>? custom = null)
    {
        if (string.IsNullOrEmpty(id))
            return null;

        foreach (var descriptor in MergedDescriptors(custom))
        {
            if (string.Equals(descriptor.Id, id, StringComparison.Ordinal))
                return descriptor;
        }
        return null;
    }
}
