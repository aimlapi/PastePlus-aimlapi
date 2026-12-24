using System.Buffers;
using System.Buffers.Binary;
using System.Security.Cryptography;
using System.Text;

namespace PastePlus.Sync;

/// <summary>跨设备同步的错误。界面按类型给出说明，日志只写类型，不写内容。</summary>
public enum SyncError
{
    /// <summary>格式不对或被截断。</summary>
    Malformed,
    /// <summary>解不开：钥匙不对，或内容被改过。</summary>
    AuthenticationFailed,
    /// <summary>对方用了这个版本不认识的协议。</summary>
    UnsupportedVersion,
    TooLarge,
    TimedOut,
    Closed,
    /// <summary>来源内容在传输途中变了，或已经不在了。</summary>
    SourceUnavailable,
    DiskFull,
}

public sealed class SyncException(SyncError error, int version = 0) : Exception(error.ToString())
{
    public SyncError Error { get; } = error;

    /// <summary>对方的协议版本，只用于 <see cref="SyncError.UnsupportedVersion"/>。</summary>
    public int Version { get; } = version;
}

/// <summary>对方断开连接的原因。</summary>
public enum SyncRejection
{
    /// <summary>自己已被其他设备移除。</summary>
    Removed,
    /// <summary>恢复码是换钥匙之前的旧码。</summary>
    OutdatedCode,
    /// <summary>已经有一条更合适的连接。</summary>
    Duplicate,
    /// <summary>对方关闭了同步。</summary>
    Stopped,
    /// <summary>对方退出了同步空间。</summary>
    Left,
}

/// <summary>按大端序读取。协议里的整数都是大端序。</summary>
internal ref struct SyncByteReader(ReadOnlySpan<byte> data)
{
    private ReadOnlySpan<byte> _rest = data;

    public ReadOnlySpan<byte> Take(long count)
    {
        if (count < 0 || count > _rest.Length) throw new SyncException(SyncError.Malformed);
        var taken = _rest[..(int)count];
        _rest = _rest[(int)count..];
        return taken;
    }

    public byte U8() => Take(1)[0];

    /// <summary>返回 long：对方可能写任何数，不能变成负数。</summary>
    public long U32() => BinaryPrimitives.ReadUInt32BigEndian(Take(4));

    public ReadOnlySpan<byte> Rest() => Take(_rest.Length);
}

internal static class SyncBytes
{
    private static readonly SearchValues<char> HexDigits = SearchValues.Create("0123456789abcdefABCDEF");

    /// <summary>设备编号和内容编号都是 8 个字节，写成 16 个十六进制字符。</summary>
    public static bool IsId(string text) => text.Length == 16 && !text.AsSpan().ContainsAnyExcept(HexDigits);

    public static string RandomId() => Convert.ToHexStringLower(RandomNumberGenerator.GetBytes(8));

    public static byte[] Sha256(params ReadOnlySpan<byte[]> parts)
    {
        using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        foreach (var part in parts) hash.AppendData(part);
        return hash.GetHashAndReset();
    }

    /// <summary>不成对的代理项写不进 UTF-8，也会让规范化函数抛异常，先换成占位字符。NTFS 允许这种文件名。</summary>
    public static string WellFormed(string text) => Encoding.UTF8.GetString(Encoding.UTF8.GetBytes(text));

    /// <summary>两种写法的「é」统一成一种。macOS 的文件名常用拆开的写法。</summary>
    public static string Nfc(string text) => WellFormed(text).Normalize(NormalizationForm.FormC);
}

/// <summary>协议常量。改动任何一个都会让新旧版本互不相通。</summary>
public static class SyncProtocol
{
    public const int Version = 1;

    /// <summary>IANA 未登记；被占用时改用系统分配的端口。</summary>
    public const ushort DefaultPort = 47823;

    public const string ServiceType = "_pasteplus-sync._tcp";

    /// <summary>随事件一起发送的内容上限，超过的部分改为对方来取。</summary>
    internal const int InlineBudget = 256 * 1024;

    /// <summary>块越小，线路慢的时候断开重连要重传的越少。</summary>
    internal const int ChunkSize = 256 * 1024;

    /// <summary>握手完成前只接受很小的数据，避免陌生连接占用内存。</summary>
    internal const int MaximumHandshakeFrame = 1024;

    internal const int MaximumFrame = 1536 * 1024;

    /// <summary>解压后的消息上限，防止很小的密文解出巨大的内容。</summary>
    internal const int MaximumMessage = 8 << 20;

    /// <summary>一次复制里文件和文件夹的数量上限。</summary>
    public const int MaximumFileItems = 2000;

    /// <summary>第几代空间密钥的上限。没有人会换上百万次钥匙，超出的一定是坏数据。</summary>
    internal const int MaximumEpoch = 1_000_000;
}
