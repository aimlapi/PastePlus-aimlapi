using System.Buffers.Binary;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Serialization;

namespace PastePlus.Sync;

/// <summary>大内容的描述，随事件一起发送。钥匙是一次性的，每份内容一把。</summary>
internal sealed record SyncBlobReference(string Id, long Size, byte[] Key)
{
    public static SyncBlobReference Create(long size) => new(SyncBytes.RandomId(), size, RandomNumberGenerator.GetBytes(32));

    [JsonIgnore] public bool IsValid => SyncBytes.IsId(Id) && Size > 0 && Key.Length == 32;
    [JsonIgnore] public long ChunkCount => (Size + SyncProtocol.ChunkSize - 1) / SyncProtocol.ChunkSize;

    public (long Start, int Length) ChunkRange(long index)
    {
        var start = index * SyncProtocol.ChunkSize;
        return (start, (int)Math.Clamp(Size - start, 0, SyncProtocol.ChunkSize));
    }
}

/// <summary>
/// 分块加密：<c>nonce 12 | 密文 | 校验 16</c>。编号、序号和总大小都参与校验，换位置、截断或拼接都会被发现。
/// nonce 用随机数而不是序号：来源文件中途被改写时，也不会用同样的钥匙和 nonce 加密两份不同的内容。
/// </summary>
internal static class SyncBlobCipher
{
    public static byte[] Seal(ReadOnlySpan<byte> chunk, long index, SyncBlobReference blob)
    {
        if (chunk.Length != blob.ChunkRange(index).Length) throw new SyncException(SyncError.SourceUnavailable);
        return SyncCipher.Seal(chunk, blob.Key, Associated(index, blob));
    }

    public static byte[] Open(ReadOnlySpan<byte> data, long index, SyncBlobReference blob)
    {
        if (index < 0 || index >= blob.ChunkCount) throw new SyncException(SyncError.Malformed);
        var chunk = SyncCipher.Open(data, blob.Key, Associated(index, blob));
        return chunk.Length == blob.ChunkRange(index).Length ? chunk : throw new SyncException(SyncError.Malformed);
    }

    private static byte[] Associated(long index, SyncBlobReference blob)
    {
        var data = new byte[28];
        Encoding.ASCII.GetBytes(blob.Id, data);
        BinaryPrimitives.WriteUInt32BigEndian(data.AsSpan(16), (uint)index);
        BinaryPrimitives.WriteInt64BigEndian(data.AsSpan(20), blob.Size);
        return data;
    }
}
