using System.Text.Json;
using System.Text.Json.Nodes;

namespace PastePlus.Core.Services;

/// <summary>
/// 大模型接口协议类型。
/// </summary>
public enum ModelProtocolKind
{
    OpenAICompatible,
    AnthropicMessages,
}

/// <summary>
/// 常见本地或云端模型服务预设。
/// </summary>
public sealed record ModelEndpointPreset(
    string Id,
    string Name,
    string BaseUrl,
    ModelProtocolKind ProtocolKind,
    string DefaultModel,
    bool IsLocalLoopback);

/// <summary>
/// 用户保存的单个模型服务配置。
/// </summary>
public sealed record ModelEndpointConfiguration(
    string Id,
    string Name,
    string BaseUrl,
    string ModelIdentifier,
    ModelProtocolKind ProtocolKind = ModelProtocolKind.OpenAICompatible,
    bool? SupportsTools = null,
    bool? SupportsVision = null);

/// <summary>
/// 模型服务地址规范化、模型列表推导与错误报文提取（纯逻辑，Native AOT 零反射，跨平台可测）。
/// 支持 OpenAI 兼容（/v1/chat/completions）与 Anthropic Messages（/v1/messages）两种协议；
/// 远程地址强制 HTTPS，仅本机回环地址（localhost / 127.0.0.1 / ::1）允许 HTTP。
/// </summary>
public static class ModelEndpointPolicy
{
    public static IReadOnlyList<ModelEndpointPreset> BuiltInPresets { get; } =
    [
        new ModelEndpointPreset("ollama", "Ollama", "http://127.0.0.1:11434/v1", ModelProtocolKind.OpenAICompatible, "", IsLocalLoopback: true),
        new ModelEndpointPreset("lm-studio", "LM Studio", "http://127.0.0.1:1234/v1", ModelProtocolKind.OpenAICompatible, "", IsLocalLoopback: true),
        new ModelEndpointPreset("openai", "OpenAI", "https://api.openai.com/v1", ModelProtocolKind.OpenAICompatible, "gpt-4.1-mini", IsLocalLoopback: false),
        new ModelEndpointPreset("anthropic", "Anthropic", "https://api.anthropic.com/v1", ModelProtocolKind.AnthropicMessages, "claude-sonnet-4-20250514", IsLocalLoopback: false),
        new ModelEndpointPreset("deepseek", "DeepSeek", "https://api.deepseek.com/v1", ModelProtocolKind.OpenAICompatible, "deepseek-chat", IsLocalLoopback: false),
        new ModelEndpointPreset("openrouter", "OpenRouter", "https://openrouter.ai/api/v1", ModelProtocolKind.OpenAICompatible, "openai/gpt-4.1-mini", IsLocalLoopback: false),
        new ModelEndpointPreset("siliconflow", "SiliconFlow", "https://api.siliconflow.cn/v1", ModelProtocolKind.OpenAICompatible, "Qwen/Qwen2.5-VL-72B-Instruct", IsLocalLoopback: false),
        new ModelEndpointPreset("zhipu-glm", "Zhipu GLM", "https://open.bigmodel.cn/api/paas/v4", ModelProtocolKind.OpenAICompatible, "glm-4v-flash", IsLocalLoopback: false),
    ];

    /// <summary>校验并规范化模型 API 地址（默认 OpenAI 兼容协议）。</summary>
    public static bool TryNormalize(string? raw, out Uri? normalized, out string? error)
        => TryNormalize(raw, ModelProtocolKind.OpenAICompatible, out normalized, out error);

    /// <summary>按指定协议校验并规范化模型 API 地址。</summary>
    public static bool TryNormalize(
        string? raw,
        ModelProtocolKind protocolKind,
        out Uri? normalized,
        out string? error)
    {
        normalized = null;
        error = null;

        var trimmed = raw?.Trim() ?? string.Empty;
        if (trimmed.Length == 0)
        {
            error = L("请填写模型 API 地址。", "Enter a model API endpoint URL.");
            return false;
        }

        if (!Uri.TryCreate(trimmed, UriKind.Absolute, out var uri) || string.IsNullOrEmpty(uri.Host))
        {
            error = L("请输入有效的服务地址（例如 https://api.openai.com/v1）。", "Enter a valid API endpoint URL (for example, https://api.openai.com/v1).");
            return false;
        }

        if (!string.IsNullOrEmpty(uri.UserInfo))
        {
            error = L("模型地址不能包含用户名或密码。", "Endpoint URL cannot include a username or password.");
            return false;
        }

        var isHttps = string.Equals(uri.Scheme, Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase);
        var isLocalHttp = string.Equals(uri.Scheme, Uri.UriSchemeHttp, StringComparison.OrdinalIgnoreCase) && uri.IsLoopback;
        if (!isHttps && !isLocalHttp)
        {
            error = L("模型地址必须使用 HTTPS（本机地址 localhost / 127.0.0.1 除外）。", "Endpoint URL must use HTTPS (except local loopback addresses).");
            return false;
        }

        var builder = new UriBuilder(uri);
        if (string.IsNullOrEmpty(builder.Query))
        {
            builder.Path = NormalizePath(builder.Path, protocolKind);
        }

        normalized = builder.Uri;
        return true;
    }

    /// <summary>用于凭据存储索引的稳定服务键（按主机与端口区分）。</summary>
    public static string CredentialKey(Uri uri) => uri.Authority;

    /// <summary>根据规范化后的对话接口地址推导模型列表地址（/models）。</summary>
    public static bool TryDeriveModelsEndpoint(Uri chatEndpoint, out Uri? modelsEndpoint)
    {
        modelsEndpoint = null;
        if (chatEndpoint is null || !chatEndpoint.IsAbsoluteUri || string.IsNullOrEmpty(chatEndpoint.Host))
            return false;

        var builder = new UriBuilder(chatEndpoint) { Query = string.Empty, Fragment = string.Empty };
        var trimmed = builder.Path.TrimEnd('/');
        if (trimmed.EndsWith("/chat/completions", StringComparison.OrdinalIgnoreCase))
        {
            var prefix = trimmed[..^"/chat/completions".Length];
            builder.Path = prefix + "/models";
        }
        else if (trimmed.EndsWith("/messages", StringComparison.OrdinalIgnoreCase))
        {
            var prefix = trimmed[..^"/messages".Length];
            builder.Path = prefix + "/models";
        }
        else if (trimmed.EndsWith("/models", StringComparison.OrdinalIgnoreCase))
        {
            builder.Path = trimmed;
        }
        else if (trimmed.Length == 0)
        {
            builder.Path = "/v1/models";
        }
        else
        {
            builder.Path = trimmed + "/models";
        }

        modelsEndpoint = builder.Uri;
        return true;
    }

    /// <summary>解析 OpenAI 兼容或 Ollama /models 响应中的可用模型 ID 列表（去重并排序）。</summary>
    public static IReadOnlyList<string> ParseModelIds(string? body)
    {
        if (string.IsNullOrWhiteSpace(body)) return [];
        try
        {
            var root = JsonNode.Parse(body);
            var array = root?["data"] as JsonArray ?? root?["models"] as JsonArray;
            if (array is null || array.Count == 0) return [];

            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var ids = new List<string>(array.Count);
            foreach (var item in array)
            {
                string? rawId = item switch
                {
                    JsonValue value => value.TryGetValue<string>(out var s) ? s : null,
                    JsonObject obj => TryReadString(obj, "id") ?? TryReadString(obj, "name"),
                    _ => null,
                };
                var id = rawId?.Trim();
                if (!string.IsNullOrEmpty(id) && seen.Add(id))
                    ids.Add(id);
            }
            ids.Sort(StringComparer.OrdinalIgnoreCase);
            return ids;
        }
        catch (Exception error) when (error is JsonException or InvalidOperationException or FormatException)
        {
            return [];
        }
    }

    /// <summary>从模型接口错误响应体中提取可读错误信息；解析失败返回 null。</summary>
    public static string? TryExtractErrorMessage(string? body)
    {
        if (string.IsNullOrWhiteSpace(body)) return null;
        try
        {
            var node = JsonNode.Parse(body);
            var message = node?["error"]?["message"]?.GetValue<string>()
                ?? node?["message"]?.GetValue<string>()
                ?? node?["detail"]?.GetValue<string>();
            if (string.IsNullOrWhiteSpace(message)) return null;
            var compact = message.ReplaceLineEndings(" ").Trim();
            return compact.Length > 240 ? compact[..240] + "…" : compact;
        }
        catch (Exception error) when (error is JsonException or InvalidOperationException or FormatException)
        {
            return null;
        }
    }

    private static string? TryReadString(JsonObject obj, string property)
    {
        if (!obj.TryGetPropertyValue(property, out var node) || node is not JsonValue value) return null;
        return value.TryGetValue<string>(out var s) ? s : null;
    }

    private static string NormalizePath(string path, ModelProtocolKind protocolKind)
    {
        var trimmed = path.TrimEnd('/');
        var suffix = protocolKind switch
        {
            ModelProtocolKind.AnthropicMessages => "/messages",
            _ => "/chat/completions",
        };

        if (trimmed.Length == 0)
            return "/v1" + suffix;

        if (trimmed.EndsWith(suffix, StringComparison.OrdinalIgnoreCase))
            return trimmed;

        var lastSlash = trimmed.LastIndexOf('/');
        var lastSegment = lastSlash >= 0 ? trimmed[(lastSlash + 1)..] : trimmed;
        if (IsVersionSegment(lastSegment))
            return trimmed + suffix;

        return path;
    }

    private static bool IsVersionSegment(string segment)
    {
        if (segment.Length < 2 || (segment[0] != 'v' && segment[0] != 'V'))
            return false;
        for (var i = 1; i < segment.Length; i++)
        {
            if (segment[i] is < '0' or > '9') return false;
        }
        return true;
    }
}
