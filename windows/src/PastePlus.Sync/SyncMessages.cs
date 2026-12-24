using System.Globalization;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;
using System.Text.Json.Serialization.Metadata;

namespace PastePlus.Sync;

// 信封里的消息。字段名尽量短，两端必须一致；新增字段要允许缺省，旧版本会忽略不认识的字段和类型。

internal abstract record SyncMessage
{
    public (byte[] Meta, byte[] Body) Encode() => this switch
    {
        SyncHello value => (Tagged("hello", value, SyncJson.Wire.SyncHello), []),
        SyncInfo value => (Tagged("info", value, SyncJson.Wire.SyncInfo), []),
        SyncClipMessage value => (Tagged("clip", value.Event, SyncJson.Wire.SyncClipEvent), value.Body),
        SyncAck value => (Tagged("ack", new SyncReference(value.Id), SyncJson.Wire.SyncReference), []),
        SyncWant value => (Tagged("want", new SyncReference(value.Id), SyncJson.Wire.SyncReference), []),
        SyncFetch value => (Tagged("fetch", value, SyncJson.Wire.SyncFetch), []),
        SyncDial => ("""{"type":"dial"}"""u8.ToArray(), []),
        SyncRekey value => (Tagged("rekey", value, SyncJson.Wire.SyncRekey), []),
        SyncDirectReport value => (Tagged("direct", value, SyncJson.Wire.SyncDirectReport), []),
        SyncBye value => (Tagged("bye", new SyncByeReason(SyncJson.Name(value.Reason)), SyncJson.Wire.SyncByeReason), []),
        _ => throw new SyncException(SyncError.Malformed),
    };

    public static SyncMessage Decode(byte[] meta, byte[] body) => SyncJson.Decode(meta, SyncJson.Wire.SyncMessageTag).Type switch
    {
        "hello" => SyncJson.Decode(meta, SyncJson.Wire.SyncHello),
        "info" => SyncJson.Decode(meta, SyncJson.Wire.SyncInfo),
        "clip" => new SyncClipMessage(SyncJson.Decode(meta, SyncJson.Wire.SyncClipEvent), body),
        "ack" => new SyncAck(SyncJson.Decode(meta, SyncJson.Wire.SyncReference).Id),
        "want" => new SyncWant(SyncJson.Decode(meta, SyncJson.Wire.SyncReference).Id),
        "fetch" => SyncJson.Decode(meta, SyncJson.Wire.SyncFetch),
        "dial" => new SyncDial(),
        "rekey" => SyncJson.Decode(meta, SyncJson.Wire.SyncRekey),
        "direct" => SyncJson.Decode(meta, SyncJson.Wire.SyncDirectReport),
        "bye" => new SyncBye(SyncJson.Rejection(SyncJson.Decode(meta, SyncJson.Wire.SyncByeReason).Reason)),
        // 更高版本新增的消息，忽略即可。
        _ => new SyncUnknownMessage(),
    };

    private static byte[] Tagged<T>(string type, T value, JsonTypeInfo<T> info)
    {
        var node = (JsonObject)JsonSerializer.SerializeToNode(value, info)!;
        node["type"] = type;
        return JsonSerializer.SerializeToUtf8Bytes(node, SyncJson.Wire.JsonObject);
    }
}

internal sealed record SyncMessageTag(string Type);
internal sealed record SyncReference(SyncTimestamp Id);
internal sealed record SyncByeReason(string Reason);

internal enum SyncLinkPurpose
{
    [JsonStringEnumMemberName("main")] Main,
    /// <summary>专门传大内容的连接，免得堵住小消息。</summary>
    [JsonStringEnumMemberName("bulk")] Bulk,
}

/// <summary>握手后的第一条消息。对方可能还拿着旧钥匙，甚至已经被移除，所以只放确认身份必需的内容。</summary>
/// <param name="Epoch">第几代空间密钥；用恢复码加入、还不知道是第几代时为 0。</param>
/// <param name="Instance">每次启动都不同。钥匙相同而它不同，说明有另一台电脑用着同一个身份。</param>
internal sealed record SyncHello(string Device, int Epoch, string KeyID, SyncLinkPurpose Purpose, string Instance) : SyncMessage;

/// <summary>确认是同一空间的设备以后才交换的内容。</summary>
/// <param name="Clock">见过的最大时刻。两台电脑的时钟可能差几小时，对齐之后，后复制的才总是排在后面。</param>
/// <param name="Latest">本机自己最近的一次复制，只在它仍是当前共享内容时才带上。</param>
/// <param name="Receives">本机现在愿不愿意接收。没有这一项的是早期版本，还不认识「指定发给一台设备」。</param>
internal sealed record SyncInfo(
    IReadOnlyList<SyncDeviceRecord> Devices, IReadOnlyList<string> Removed, SyncTimestamp? Clock = null, SyncLatest? Latest = null,
    bool? Receives = null) : SyncMessage;

/// <param name="Age">多少毫秒以前复制的，由发送方按自己的时钟算好，不跨设备比较时钟。</param>
internal sealed record SyncLatest(SyncTimestamp Id, long Age);

internal sealed record SyncClipMessage(SyncClipEvent Event, byte[] Body) : SyncMessage;

/// <summary>已经收到这个事件。</summary>
internal sealed record SyncAck(SyncTimestamp Id) : SyncMessage;

/// <summary>连接建立后，向最初复制的那台设备要它最近的一次复制。</summary>
internal sealed record SyncWant(SyncTimestamp Id) : SyncMessage;

/// <summary>取一份大内容里的一段。</summary>
internal sealed record SyncFetch(string Blob, long Index) : SyncMessage;

/// <summary>请对方再拨一条专门传大内容的连接过来。</summary>
internal sealed record SyncDial : SyncMessage;

/// <summary>换钥匙：移除设备之后，把新的空间密钥交给还在名单里的设备。</summary>
internal sealed record SyncRekey(int Epoch, byte[] Seed, IReadOnlyList<SyncDeviceRecord> Devices, IReadOnlyList<string> Removed) : SyncMessage;

internal sealed record SyncBye(SyncRejection Reason) : SyncMessage;

internal sealed record SyncUnknownMessage : SyncMessage;

/// <summary>名单里的一台设备。</summary>
/// <param name="RenamedAt">改名的时间，两边不一致时以较新的为准。</param>
/// <param name="AddressesAt">地址是什么时候由这台设备自己报告的。</param>
/// <param name="Color">颜色的编号，规则和名字一样，以较新的为准。早期版本没有这一项。</param>
internal sealed record SyncDeviceRecord(
    string Id,
    string Name,
    long RenamedAt,
    [property: JsonPropertyName("os")] SyncPlatform Platform,
    [property: JsonPropertyName("pub")] byte[] PublicKey,
    long AddedAt,
    [property: JsonPropertyName("addrs")] IReadOnlyList<SyncEndpoint> Addresses,
    [property: JsonPropertyName("addrsAt")] long AddressesAt,
    long? Color = null,
    [property: JsonPropertyName("colorAt")] long? ColoredAt = null)
{
    [JsonIgnore]
    public bool IsValid => SyncBytes.IsId(Id) && PublicKey.Length == 32 && Name.Length > 0
        // 按看到的字数算，和 macOS 版一致：一个表情可能占好几个字符。
        && new StringInfo(Name).LengthInTextElements <= 128 && Platform.Value.Length <= 32 && Addresses.Count <= 64;

    /// <summary>
    /// 合并另一台设备手里的同一条记录：名字、颜色和地址各取较新的。
    /// <paramref name="hasChanged"/>：内容有没有变化。只有时间变了不算，不值得再转告别人。
    /// </summary>
    public SyncDeviceRecord Merge(SyncDeviceRecord other, out bool hasChanged)
    {
        hasChanged = false;
        if (other.Id != Id || !other.PublicKey.AsSpan().SequenceEqual(PublicKey)) return this;
        var merged = this with { AddedAt = Math.Min(AddedAt, other.AddedAt) };
        if (other.RenamedAt > RenamedAt) merged = merged with { Name = other.Name, RenamedAt = other.RenamedAt };
        if ((other.ColoredAt ?? 0) > (ColoredAt ?? 0)) merged = merged with { Color = other.Color, ColoredAt = other.ColoredAt };
        if (other.AddressesAt > AddressesAt) merged = merged with { Addresses = other.Addresses, AddressesAt = other.AddressesAt };
        hasChanged = merged.Name != Name || merged.Color != Color || !merged.Addresses.SequenceEqual(Addresses);
        return merged;
    }
}

/// <summary>一次复制。</summary>
/// <param name="Direct">用户指定发给这台设备的。没有这一项就是平时的同步。</param>
internal sealed record SyncClipEvent(
    SyncTimestamp Id,
    [property: JsonPropertyName("fp")] string Fingerprint,
    [property: JsonPropertyName("reps")] IReadOnlyList<SyncRepresentation> Representations,
    [property: JsonPropertyName("src")] SyncClipSource Source,
    bool? Direct = null);

internal enum SyncDirectState
{
    /// <summary>更高版本新增的状态，忽略即可。</summary>
    Unknown,
    Running,
    Done,
    /// <summary>关着接收。</summary>
    Declined,
    Cancelled,
    Failed,
}

/// <summary>指定发给一台设备的内容现在怎么样了。发送的一方只会说「不发了」，其余都由接收的一方说。</summary>
/// <param name="Received">已经收到多少字节。</param>
internal sealed record SyncDirectReport(
    SyncTimestamp Id,
    [property: JsonPropertyName("state")] string StateName,
    [property: JsonPropertyName("got")] long? Received = null,
    string? Reason = null) : SyncMessage
{
    public static SyncDirectReport Create(SyncTimestamp id, SyncDirectState state, long? received = null, SyncError? error = null) => new(id, state switch
    {
        SyncDirectState.Running => "running",
        SyncDirectState.Done => "done",
        SyncDirectState.Declined => "declined",
        SyncDirectState.Cancelled => "cancelled",
        _ => "failed",
    }, received, error switch
    {
        null => null,
        SyncError.DiskFull => "diskFull",
        SyncError.SourceUnavailable => "source",
        SyncError.TimedOut => "timedOut",
        _ => "malformed",
    });

    [JsonIgnore]
    public SyncDirectState State => StateName switch
    {
        "running" => SyncDirectState.Running,
        "done" => SyncDirectState.Done,
        "declined" => SyncDirectState.Declined,
        "cancelled" => SyncDirectState.Cancelled,
        "failed" => SyncDirectState.Failed,
        _ => SyncDirectState.Unknown,
    };

    [JsonIgnore]
    public SyncError Error => Reason switch
    {
        "diskFull" => SyncError.DiskFull,
        "source" => SyncError.SourceUnavailable,
        "timedOut" => SyncError.TimedOut,
        _ => SyncError.Malformed,
    };
}

/// <param name="Id">Mac 应用的 Bundle ID。对方也装了这个应用的话，就能显示它的图标。</param>
internal sealed record SyncClipSource(string? App = null, string? Id = null);

/// <param name="Length">随事件一起发送时的长度，内容按顺序放在正文里。</param>
/// <param name="Files">只有文件才有：清单里的内容按顺序首尾相接，就是 <paramref name="Blob"/>。</param>
internal sealed record SyncRepresentation(
    [property: JsonPropertyName("t")] string Type,
    [property: JsonPropertyName("len")] int? Length = null,
    SyncBlobReference? Blob = null,
    IReadOnlyList<SyncFileItem>? Files = null);

internal static class SyncFormat
{
    public const string Text = "text/plain";
    public const string Html = "text/html";
    public const string Rtf = "text/rtf";
    public const string Url = "text/uri";
    public const string FileList = "files";

    /// <summary>设计软件等的私有格式，只在相同系统之间有用。</summary>
    public const string Native = "native/win";
}

/// <summary>文件清单里的一项。取默认值的字段不写，两千个文件的清单能小很多。</summary>
/// <param name="Path">相对路径，用 <c>/</c> 分隔。</param>
/// <param name="IsQuarantined">原文件带有「来自互联网」的标记，副本也要带上。</param>
/// <param name="Link">符号链接的目标，只在 Mac 之间有用。</param>
internal sealed record SyncFileItem(
    [property: JsonPropertyName("n")] string Path,
    [property: JsonPropertyName("s"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] long Size = 0,
    [property: JsonPropertyName("m"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] long ModifiedMillis = 0,
    [property: JsonPropertyName("d"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] bool IsDirectory = false,
    [property: JsonPropertyName("x"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] bool IsExecutable = false,
    [property: JsonPropertyName("q"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] bool IsQuarantined = false,
    [property: JsonPropertyName("l")] string? Link = null)
{
    /// <summary>占用传输流的字节数。</summary>
    [JsonIgnore] public long StreamSize => IsDirectory || Link is not null ? 0 : Size;

    [JsonIgnore] public bool IsTopLevel => !Path.Contains('/');
}

/// <summary>配对时的消息，走不带空间密钥的加密连接。</summary>
internal sealed record SyncPairingMessage(
    SyncPairingStep Step,
    string? Name = null,
    [property: JsonPropertyName("os")] SyncPlatform? Platform = null,
    byte[]? Value = null,
    SyncDeviceRecord? Device = null,
    SyncRekey? Space = null);

internal enum SyncPairingStep
{
    /// <summary>加入方 → 主人：随机数的承诺值。</summary>
    [JsonStringEnumMemberName("offer")] Offer,
    /// <summary>主人 → 加入方：随机数。</summary>
    [JsonStringEnumMemberName("nonce")] Nonce,
    /// <summary>加入方 → 主人：公开随机数，此后两边各自算出 6 位数字。</summary>
    [JsonStringEnumMemberName("reveal")] Reveal,
    /// <summary>加入方的用户确认数字一致，附上自己的名片。</summary>
    [JsonStringEnumMemberName("confirm")] Confirm,
    /// <summary>两边都确认后，主人交出空间密钥。</summary>
    [JsonStringEnumMemberName("welcome")] Welcome,
    [JsonStringEnumMemberName("done")] Done,
    [JsonStringEnumMemberName("cancel")] Cancel,
}
