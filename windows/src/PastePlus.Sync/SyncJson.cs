using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;
using System.Text.Json.Serialization.Metadata;

namespace PastePlus.Sync;

/// <summary>同步用到的全部 JSON 类型，编译期生成代码，兼容 Native AOT。</summary>
[JsonSourceGenerationOptions(
    PropertyNamingPolicy = JsonKnownNamingPolicy.CamelCase,
    DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
    RespectNullableAnnotations = true,
    RespectRequiredConstructorParameters = true,
    Converters = [typeof(StrictEnumConverter<SyncLinkPurpose>), typeof(StrictEnumConverter<SyncPairingStep>)])]
[JsonSerializable(typeof(SyncEnvelopeHeader))]
[JsonSerializable(typeof(SyncMessageTag))]
[JsonSerializable(typeof(SyncReference))]
[JsonSerializable(typeof(SyncByeReason))]
[JsonSerializable(typeof(SyncHello))]
[JsonSerializable(typeof(SyncInfo))]
[JsonSerializable(typeof(SyncClipEvent))]
[JsonSerializable(typeof(SyncFetch))]
[JsonSerializable(typeof(SyncRekey))]
[JsonSerializable(typeof(SyncDirectReport))]
[JsonSerializable(typeof(SyncPairingMessage))]
[JsonSerializable(typeof(SyncState))]
[JsonSerializable(typeof(SyncSecrets))]
[JsonSerializable(typeof(JsonObject))]
internal sealed partial class SyncJsonContext : JsonSerializerContext;

/// <summary>按名字读写枚举，不接受数字。</summary>
internal sealed class StrictEnumConverter<T>() : JsonStringEnumConverter<T>(namingPolicy: null, allowIntegerValues: false) where T : struct, Enum;

internal static class SyncJson
{
    /// <summary>中文直接写成 UTF-8，不转成 \uXXXX：文件多的时候清单能小一半。</summary>
    public static readonly SyncJsonContext Wire = new(new JsonSerializerOptions(SyncJsonContext.Default.Options)
    {
        Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
    });

    public static byte[] Encode<T>(T value, JsonTypeInfo<T> info) => JsonSerializer.SerializeToUtf8Bytes(value, info);

    public static T Decode<T>(ReadOnlySpan<byte> data, JsonTypeInfo<T> info)
    {
        try
        {
            if (HasEmptyItem(data)) throw new SyncException(SyncError.Malformed);
            return JsonSerializer.Deserialize(data, info) ?? throw new SyncException(SyncError.Malformed);
        }
        // 不成对的 \uD800 之类会抛 InvalidOperationException，不是 JsonException。
        catch (Exception error) when (error is JsonException or InvalidOperationException or NotSupportedException)
        {
            throw new SyncException(SyncError.Malformed);
        }
    }

    /// <summary>列表里有没有空值。系统自带的检查只管字段，不管列表里的每一项。</summary>
    private static bool HasEmptyItem(ReadOnlySpan<byte> data)
    {
        var reader = new Utf8JsonReader(data);
        for (var previous = JsonTokenType.None; reader.Read(); previous = reader.TokenType)
        {
            if (reader.TokenType == JsonTokenType.Null && previous != JsonTokenType.PropertyName) return true;
        }
        return false;
    }

    public static string Name(SyncRejection reason) => reason switch
    {
        SyncRejection.Removed => "removed",
        SyncRejection.OutdatedCode => "outdated",
        SyncRejection.Duplicate => "duplicate",
        SyncRejection.Left => "left",
        _ => "stopped",
    };

    /// <summary>不认识的原因按「对方关闭了同步」处理。</summary>
    public static SyncRejection Rejection(string name) => name switch
    {
        "removed" => SyncRejection.Removed,
        "outdated" => SyncRejection.OutdatedCode,
        "duplicate" => SyncRejection.Duplicate,
        "left" => SyncRejection.Left,
        _ => SyncRejection.Stopped,
    };
}
