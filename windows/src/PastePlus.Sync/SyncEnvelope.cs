using System.Buffers.Binary;
using System.IO.Compression;

namespace PastePlus.Sync;

/// <summary>信封外面的明文，只放中继转发需要的编号。它参与校验，改一位就解不开。</summary>
/// <param name="V">协议版本。</param>
/// <param name="K">用的是哪一把空间密钥。换钥匙的前后，两把会短暂并存。</param>
/// <param name="To"><c>*</c> 表示空间里的所有设备。</param>
internal sealed record SyncEnvelopeHeader(int V, string K, string From, string To, string Mid)
{
    public static SyncEnvelopeHeader Create(string key, string from, string to = "*") =>
        new(SyncProtocol.Version, key, from, to, SyncBytes.RandomId());
}

/// <summary>
/// 每条消息在离开设备前都装进信封，所以换任何通道都是同一份密文。
/// <code>
/// "PPE1" | 头长 u32 | 头 JSON | nonce 12 | 密文 | 校验 16
/// 密文解开后：压缩标志 u8 | 原长 u32 | 内长 u32 | 内容 | 补齐到 256 的倍数
/// 内容（标志为 1 时先解压）：元数据长 u32 | 元数据 JSON | 正文长 u32 | 正文
/// </code>
/// </summary>
internal static class SyncEnvelope
{
    private const int MaximumHeader = 1024;

    private static ReadOnlySpan<byte> Magic => "PPE1"u8;

    public static byte[] Seal(SyncEnvelopeHeader header, byte[] meta, byte[] body, byte[] key)
    {
        var encoded = SyncJson.Encode(header, SyncJson.Wire.SyncEnvelopeHeader);
        if (encoded.Length > MaximumHeader || 8L + meta.Length + body.Length > SyncProtocol.MaximumMessage)
        {
            throw new SyncException(SyncError.TooLarge);
        }
        var content = new byte[8 + meta.Length + body.Length];
        BinaryPrimitives.WriteInt32BigEndian(content, meta.Length);
        meta.CopyTo(content, 4);
        BinaryPrimitives.WriteInt32BigEndian(content.AsSpan(4 + meta.Length), body.Length);
        body.CopyTo(content, 8 + meta.Length);

        var original = content.Length;
        byte flag = 0;
        if (SyncDeflate.Compress(content) is { } compressed) (content, flag) = (compressed, 1);

        var prefix = 8 + encoded.Length;
        // 按 256 字节取整，不暴露短文字的长度。
        var output = new byte[prefix + (9 + content.Length + 255) / 256 * 256 + SyncCipher.Overhead];
        Magic.CopyTo(output);
        BinaryPrimitives.WriteInt32BigEndian(output.AsSpan(4), encoded.Length);
        encoded.CopyTo(output, 8);
        var plaintext = output.AsSpan(prefix + SyncCipher.NonceSize);
        plaintext[0] = flag;
        BinaryPrimitives.WriteInt32BigEndian(plaintext[1..], original);
        BinaryPrimitives.WriteInt32BigEndian(plaintext[5..], content.Length);
        content.CopyTo(plaintext[9..]);
        SyncCipher.SealInPlace(output.AsSpan(prefix), key, output.AsSpan(0, prefix));
        return output;
    }

    /// <summary>只读信封外面的编号，不解密。</summary>
    public static SyncEnvelopeHeader Header(ReadOnlySpan<byte> envelope) => Split(envelope, out _);

    public static (SyncEnvelopeHeader Header, byte[] Meta, byte[] Body) Open(ReadOnlySpan<byte> envelope, byte[] key)
    {
        var header = Split(envelope, out var prefix);
        if (header.V != SyncProtocol.Version) throw new SyncException(SyncError.UnsupportedVersion, header.V);
        var reader = new SyncByteReader(SyncCipher.Open(envelope[prefix..], key, envelope[..prefix]));
        var flag = reader.U8();
        var original = reader.U32();
        var content = reader.Take(reader.U32());
        if (original > SyncProtocol.MaximumMessage) throw new SyncException(SyncError.TooLarge);
        var inner = new SyncByteReader(flag switch
        {
            0 => content,
            1 => SyncDeflate.Decompress(content.ToArray(), (int)original),
            _ => throw new SyncException(SyncError.Malformed),
        });
        var meta = inner.Take(inner.U32()).ToArray();
        return (header, meta, inner.Take(inner.U32()).ToArray());
    }

    private static SyncEnvelopeHeader Split(ReadOnlySpan<byte> envelope, out int prefix)
    {
        var reader = new SyncByteReader(envelope);
        if (!reader.Take(4).SequenceEqual(Magic)) throw new SyncException(SyncError.Malformed);
        var count = reader.U32();
        if (count > MaximumHeader) throw new SyncException(SyncError.Malformed);
        prefix = 8 + (int)count;
        return SyncJson.Decode(reader.Take(count), SyncJson.Wire.SyncEnvelopeHeader);
    }
}

/// <summary>不带文件头的 DEFLATE，两端系统库都支持。</summary>
internal static class SyncDeflate
{
    /// <summary>太短，或省不到 10% 时返回 null，按原样发送。</summary>
    public static byte[]? Compress(byte[] data)
    {
        if (data.Length <= 512) return null;
        using var output = new MemoryStream(data.Length / 2);
        using (var stream = new DeflateStream(output, CompressionLevel.Fastest, leaveOpen: true)) stream.Write(data);
        return output.Length * 10 < data.Length * 9L ? output.ToArray() : null;
    }

    public static byte[] Decompress(byte[] data, int count)
    {
        if (count == 0 || data.Length == 0) throw new SyncException(SyncError.Malformed);
        var output = new byte[count];
        try
        {
            using var stream = new DeflateStream(new MemoryStream(data), CompressionMode.Decompress);
            stream.ReadExactly(output);
        }
        catch (Exception error) when (error is InvalidDataException or EndOfStreamException)
        {
            throw new SyncException(SyncError.Malformed);
        }
        return output;
    }
}
