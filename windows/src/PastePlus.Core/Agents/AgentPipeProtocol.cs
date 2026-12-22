using System.Text;
using System.Text.Json.Nodes;

namespace PastePlus.Core.Agents;

/// <summary>
/// 命令行 / MCP 进程与常驻 PastePlus 之间的协议：一个连接一次调用，双方各发一行 JSON。
/// 请求 {"tool","arguments"}，响应 {"result"} 或 {"error"}。
/// </summary>
public static class AgentPipeProtocol
{
    /// <summary>请求里最大的是要写入剪贴板的文字；响应里图片只回路径，不回内容。</summary>
    public const int MaximumLineBytes = 16 * 1024 * 1024;

    public static string Request(string tool, JsonObject arguments) => AgentJson.Compact(new JsonObject { ["tool"] = tool, ["arguments"] = arguments.DeepClone() });

    public static string Success(JsonObject result) => AgentJson.Compact(new JsonObject { ["result"] = result });

    public static string Failure(string message) => AgentJson.Compact(new JsonObject { ["error"] = message });

    /// <summary>命令行 --json 的输出：一行紧凑 JSON，中文不转义。</summary>
    public static string Render(JsonObject result) => AgentJson.Compact(result);

    public static (string Tool, JsonObject Arguments) ParseRequest(string? line)
    {
        if (AgentJson.ParseObject(line) is not { } root || root.String("tool") is not { Length: > 0 } tool) throw new AgentCallException("Malformed request.");
        return (tool, root.Object("arguments")?.DeepClone() as JsonObject ?? []);
    }

    public static JsonObject ParseResponse(string? line)
    {
        if (AgentJson.ParseObject(line) is not { } root) throw new AgentCallException("PastePlus closed the connection without a reply.");
        if (root.String("error") is { } error) throw new AgentCallException(error);
        return root.Object("result")?.DeepClone() as JsonObject ?? throw new AgentCallException("Malformed reply from PastePlus.");
    }

    /// <summary>读一行 UTF-8；超过上限抛异常，流结束且没有内容返回 null。</summary>
    public static async Task<string?> ReadLineAsync(Stream stream, CancellationToken cancel)
    {
        using var line = new MemoryStream();
        var buffer = new byte[16 * 1024];
        while (true)
        {
            var read = await stream.ReadAsync(buffer, cancel).ConfigureAwait(false);
            if (read == 0) break;
            var end = Array.IndexOf(buffer, (byte)'\n', 0, read);
            line.Write(buffer, 0, end < 0 ? read : end);
            if (line.Length > MaximumLineBytes) throw new AgentCallException("Message is too large.");
            if (end >= 0) break;
        }
        return line.Length == 0 ? null : Encoding.UTF8.GetString(line.GetBuffer(), 0, (int)line.Length).TrimEnd('\r');
    }

    public static async Task WriteLineAsync(Stream stream, string line, CancellationToken cancel)
    {
        await stream.WriteAsync(Encoding.UTF8.GetBytes(line + "\n"), cancel).ConfigureAwait(false);
        await stream.FlushAsync(cancel).ConfigureAwait(false);
    }
}

/// <summary>标准输入输出上的 MCP 服务（JSON-RPC 2.0，每行一条），工具调用转交给 <paramref name="call"/>。</summary>
public sealed class AgentMcpServer(string version, Func<string, JsonObject, CancellationToken, Task<JsonObject>> call)
{
    private static readonly string[] SupportedVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"];

    /// <summary>处理一条消息；通知和空行返回 null，不回复。</summary>
    public async Task<string?> HandleAsync(string line, CancellationToken cancel)
    {
        if (string.IsNullOrWhiteSpace(line)) return null;
        var parsed = AgentJson.Parse(line.TrimStart('\uFEFF'));
        if (parsed is null) return Error(null, -32700, "Parse error");
        if (parsed is not JsonObject root) return Error(null, -32600, "JSON-RPC message must be an object");
        if (!root.Has("id")) return null;
        var id = root["id"]!.DeepClone();
        if (root.String("method") is not { Length: > 0 } method) return Error(id, -32600, "Missing or invalid method");
        var parameters = root.Object("params");
        if (parameters is null && root.Has("params")) return Error(id, -32602, "'params' must be an object");
        switch (method)
        {
            case "initialize":
                var requested = parameters?.String("protocolVersion");
                return Result(id, new JsonObject
                {
                    ["protocolVersion"] = SupportedVersions.Contains(requested) ? requested : SupportedVersions[0],
                    ["capabilities"] = new JsonObject { ["tools"] = new JsonObject { ["listChanged"] = false } },
                    ["serverInfo"] = new JsonObject { ["name"] = "PastePlus", ["version"] = version },
                });
            case "ping":
                return Result(id, []);
            case "tools/list":
                return Result(id, new JsonObject { ["tools"] = AgentInboundTools.Catalog() });
            case "tools/call":
                if (parameters?.String("name") is not { Length: > 0 } name) return Error(id, -32602, "tools/call requires a tool name");
                if (!AgentInboundTools.Exists(name)) return Error(id, -32602, $"Unknown tool: {name}");
                if (parameters.Object("arguments") is null && parameters.Has("arguments")) return Error(id, -32602, "'arguments' must be an object");
                try
                {
                    var result = await call(name, parameters.Object("arguments")?.DeepClone() as JsonObject ?? [], cancel).ConfigureAwait(false);
                    return Result(id, new JsonObject
                    {
                        ["content"] = Text(AgentJson.Compact(result)),
                        ["structuredContent"] = result,
                        ["isError"] = false,
                    });
                }
                // 工具执行失败按 MCP 约定放在结果里，模型才能看到原因并自行调整。
                catch (Exception error) when (error is not OperationCanceledException || !cancel.IsCancellationRequested)
                {
                    return Result(id, new JsonObject { ["content"] = Text(error.Message), ["isError"] = true });
                }
            default:
                return Error(id, -32601, $"Method not found: {method}");
        }
    }

    private static JsonArray Text(string text) => new(new JsonObject { ["type"] = "text", ["text"] = text });

    private static string Result(JsonNode id, JsonObject result) => AgentJson.Compact(new JsonObject { ["jsonrpc"] = "2.0", ["id"] = id, ["result"] = result });

    private static string Error(JsonNode? id, int code, string message) => AgentJson.Compact(new JsonObject { ["jsonrpc"] = "2.0", ["id"] = id, ["error"] = new JsonObject { ["code"] = code, ["message"] = message } });
}
