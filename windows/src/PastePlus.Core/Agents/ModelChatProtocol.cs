using System.Text.Json.Nodes;
using PastePlus.Core.Services;

namespace PastePlus.Core.Agents;

/// <summary>模型服务的请求体与回复解析：OpenAI 兼容与 Anthropic Messages 两种协议。</summary>
public static class ModelChatProtocol
{
    public const string AnthropicVersion = "2023-06-01";
    private const int AnthropicMaxTokens = 4096;

    public static string BuildRequest(ModelProtocolKind protocol, string model, string systemPrompt, string userPrompt, byte[]? imagePng)
    {
        var image = imagePng is { Length: > 0 } ? Convert.ToBase64String(imagePng) : null;
        var body = new JsonObject { ["model"] = model };
        if (protocol == ModelProtocolKind.AnthropicMessages)
        {
            body["max_tokens"] = AnthropicMaxTokens;
            if (systemPrompt.Length > 0) body["system"] = systemPrompt;
            var content = new JsonArray();
            if (image is not null)
            {
                content.Add((JsonNode)new JsonObject
                {
                    ["type"] = "image",
                    ["source"] = new JsonObject { ["type"] = "base64", ["media_type"] = "image/png", ["data"] = image },
                });
            }
            content.Add((JsonNode)new JsonObject { ["type"] = "text", ["text"] = userPrompt });
            body["messages"] = new JsonArray(new JsonObject { ["role"] = "user", ["content"] = content });
            return AgentJson.Compact(body);
        }

        JsonNode user = image is null ? JsonValue.Create(userPrompt) : new JsonArray(
            new JsonObject { ["type"] = "text", ["text"] = userPrompt },
            new JsonObject { ["type"] = "image_url", ["image_url"] = new JsonObject { ["url"] = $"data:image/png;base64,{image}" } });
        var messages = new JsonArray();
        if (systemPrompt.Length > 0) messages.Add((JsonNode)new JsonObject { ["role"] = "system", ["content"] = systemPrompt });
        messages.Add((JsonNode)new JsonObject { ["role"] = "user", ["content"] = user });
        body["messages"] = messages;
        if (ModelEndpointPolicy.SupportsCustomTemperature(model)) body["temperature"] = 0.2;
        return AgentJson.Compact(body);
    }

    /// <summary>取出回复文字；格式不符返回 null，内容为空返回空字符串。</summary>
    public static string? ParseReply(ModelProtocolKind protocol, string body)
    {
        if (AgentJson.ParseObject(body) is not { } root) return null;
        if (protocol == ModelProtocolKind.AnthropicMessages) return root.Array("content") is { } blocks ? Join(blocks) : null;
        if (root.Array("choices")?.OfType<JsonObject>().FirstOrDefault()?.Object("message") is not { } message) return null;
        return message.String("content")?.Trim() ?? (message.Array("content") is { } parts ? Join(parts) : "");
    }

    private static string Join(JsonArray blocks) => string.Join('\n', blocks.OfType<JsonObject>()
        .Where(block => block.String("type") is null or "text" or "output_text")
        .Select(block => block.String("text"))
        .Where(text => !string.IsNullOrEmpty(text))).Trim();
}
