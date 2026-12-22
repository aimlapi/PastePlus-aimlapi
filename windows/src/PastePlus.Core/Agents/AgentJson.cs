using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace PastePlus.Core.Agents;

/// <summary>AI 功能共用的 JSON 读写（零反射）：输出不转义中文，读取遇到非法 JSON 返回 null。</summary>
internal static class AgentJson
{
    private static readonly JsonWriterOptions WriterOptions = new() { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping };

    public static string Compact(JsonNode node)
    {
        using var stream = new MemoryStream();
        using (var writer = new Utf8JsonWriter(stream, WriterOptions)) node.WriteTo(writer);
        return Encoding.UTF8.GetString(stream.GetBuffer(), 0, (int)stream.Length);
    }

    public static JsonNode? Parse(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return null;
        try
        {
            var node = JsonNode.Parse(text);
            // JsonObject 对重复键延迟到首次访问时才抛异常；在这里先触发，调用方就不必再处理。
            if (node is JsonObject obj) _ = obj.Count;
            return node;
        }
        catch (Exception error) when (error is JsonException or ArgumentException or InvalidOperationException)
        {
            return null;
        }
    }

    public static JsonObject? ParseObject(string? text) => Parse(text) as JsonObject;

    public static JsonObject? Object(this JsonObject obj, string key) => Read(obj, key) as JsonObject;

    public static JsonArray? Array(this JsonObject obj, string key) => Read(obj, key) as JsonArray;

    public static string? String(this JsonObject obj, string key) =>
        Read(obj, key) is JsonValue value && value.TryGetValue<string>(out var text) ? text : null;

    public static bool? Bool(this JsonObject obj, string key) =>
        Read(obj, key) is JsonValue value && value.TryGetValue<bool>(out var flag) ? flag : null;

    public static bool Has(this JsonObject obj, string key) => Read(obj, key) is not null;

    /// <summary>有限数值；字符串、布尔与 NaN/∞ 返回 null。</summary>
    public static double? Number(JsonNode? node)
    {
        if (node is not JsonValue value || value.GetValueKind() != JsonValueKind.Number) return null;
        if (value.TryGetValue<double>(out var number)) return double.IsFinite(number) ? number : null;
        return value.TryGetValue<int>(out var whole) ? whole : null;
    }

    /// <summary>数组元素全部是字符串时返回列表，否则返回 null。</summary>
    public static List<string>? Strings(JsonNode? node)
    {
        if (node is not JsonArray array) return null;
        var items = new List<string>(array.Count);
        foreach (var item in array)
        {
            if (item is not JsonValue value || !value.TryGetValue<string>(out var text)) return null;
            items.Add(text);
        }
        return items;
    }

    private static JsonNode? Read(JsonObject obj, string key)
    {
        try { return obj.TryGetPropertyValue(key, out var node) ? node : null; }
        catch (ArgumentException) { return null; }
    }
}
