using System.Globalization;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace PastePlus.Sync;

/// <summary>
/// 混合时钟的一个时刻：毫秒时间、同一毫秒内的计数、产生它的设备。
///
/// 它同时是事件的编号：同一台设备只增不减，不同设备带着各自的编号，所以全局唯一。
/// 只要收到过对方的上一次复制，本机之后的复制就一定更新，不受两台电脑时钟误差影响。
/// </summary>
[JsonConverter(typeof(Converter))]
public readonly record struct SyncTimestamp(long Millis, int Counter, string Device) : IComparable<SyncTimestamp>
{
    private const int MaximumCounter = 9999;
    private const long MaximumMillis = 9_999_999_999_999;

    public static SyncTimestamp? Parse(string text)
    {
        if (text.Length <= 19 || text[13] != '-' || text[18] != '-' || text.AsSpan(19).Contains('-')) return null;
        var millis = text.AsSpan(0, 13);
        var counter = text.AsSpan(14, 4);
        if (millis.ContainsAnyExceptInRange('0', '9') || counter.ContainsAnyExceptInRange('0', '9')) return null;
        return new SyncTimestamp(
            long.Parse(millis, CultureInfo.InvariantCulture), int.Parse(counter, CultureInfo.InvariantCulture), text[19..]);
    }

    /// <summary>位数固定，所以按字符串比较先后，结果和按数值比较相同。</summary>
    public override string ToString() => string.Create(CultureInfo.InvariantCulture, $"{Millis:D13}-{Counter:D4}-{Device}");

    public int CompareTo(SyncTimestamp other)
    {
        if (Millis != other.Millis) return Millis.CompareTo(other.Millis);
        return Counter != other.Counter ? Counter.CompareTo(other.Counter) : string.CompareOrdinal(Device, other.Device);
    }

    public static bool operator <(SyncTimestamp left, SyncTimestamp right) => left.CompareTo(right) < 0;
    public static bool operator >(SyncTimestamp left, SyncTimestamp right) => left.CompareTo(right) > 0;

    /// <summary>本机的下一个时刻：不早于现在，也一定晚于见过的任何时刻。</summary>
    internal static SyncTimestamp Next(SyncTimestamp? after, long nowMillis, string device)
    {
        var now = Math.Clamp(nowMillis, 0, MaximumMillis);
        if (after is not { } latest || latest.Millis < now) return new SyncTimestamp(now, 0, device);
        // 同一毫秒里的计数用完了，就把毫秒加一。
        return latest.Counter < MaximumCounter
            ? new SyncTimestamp(latest.Millis, latest.Counter + 1, device)
            : new SyncTimestamp(latest.Millis + 1, 0, device);
    }

    internal sealed class Converter : JsonConverter<SyncTimestamp>
    {
        public override SyncTimestamp Read(ref Utf8JsonReader reader, Type type, JsonSerializerOptions options) =>
            Parse(reader.GetString() ?? "") ?? throw new JsonException();

        public override void Write(Utf8JsonWriter writer, SyncTimestamp value, JsonSerializerOptions options) =>
            writer.WriteStringValue(value.ToString());
    }
}
