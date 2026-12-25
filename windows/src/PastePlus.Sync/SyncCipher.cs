using System.Buffers.Binary;
using System.Security.Cryptography;

namespace PastePlus.Sync;

/// <summary>AES-256-GCM，输出 <c>nonce 12 | 密文 | 校验 16</c>，nonce 每次随机。</summary>
internal static class SyncCipher
{
    public const int NonceSize = 12;
    public const int TagSize = 16;
    public const int Overhead = NonceSize + TagSize;

    /// <summary>就地加密：开头留给 nonce，结尾留给校验，明文已经放在中间。</summary>
    public static void SealInPlace(Span<byte> combined, byte[] key, ReadOnlySpan<byte> associated)
    {
        var nonce = combined[..NonceSize];
        var text = combined[NonceSize..^TagSize];
        RandomNumberGenerator.Fill(nonce);
        using var cipher = new AesGcm(key, TagSize);
        cipher.Encrypt(nonce, text, text, combined[^TagSize..], associated);
    }

    public static byte[] Open(ReadOnlySpan<byte> combined, byte[] key, ReadOnlySpan<byte> associated)
    {
        var plaintext = new byte[Math.Max(0, combined.Length - Overhead)];
        Open(combined, plaintext, key, associated);
        return plaintext;
    }

    /// <summary>就地解密，返回明文所在的那一段。</summary>
    public static Span<byte> OpenInPlace(Span<byte> combined, byte[] key, ReadOnlySpan<byte> associated)
    {
        if (combined.Length < Overhead) throw new SyncException(SyncError.AuthenticationFailed);
        var text = combined[NonceSize..^TagSize];
        Open(combined, text, key, associated);
        return text;
    }

    private static void Open(ReadOnlySpan<byte> combined, Span<byte> plaintext, byte[] key, ReadOnlySpan<byte> associated)
    {
        if (combined.Length < Overhead) throw new SyncException(SyncError.AuthenticationFailed);
        using var cipher = new AesGcm(key, TagSize);
        try
        {
            cipher.Decrypt(combined[..NonceSize], combined[NonceSize..^TagSize], combined[^TagSize..], plaintext, associated);
        }
        catch (CryptographicException)
        {
            throw new SyncException(SyncError.AuthenticationFailed);
        }
    }
}

/// <summary>一个方向的加密状态。同一把钥匙下计数器只增不减，收发两端各自同步递增。</summary>
internal sealed class SyncCipherState(byte[] key) : IDisposable
{
    private readonly AesGcm _cipher = new(key, SyncCipher.TagSize);
    private ulong _counter;

    public byte[] Seal(ReadOnlySpan<byte> plaintext, ReadOnlySpan<byte> associated = default)
    {
        var output = new byte[plaintext.Length + SyncCipher.TagSize];
        plaintext.CopyTo(output);
        SealInPlace(output, associated);
        return output;
    }

    /// <summary>就地加密：明文已经放在前面，最后 16 字节留给校验。</summary>
    public void SealInPlace(Span<byte> frame, ReadOnlySpan<byte> associated = default)
    {
        Span<byte> nonce = stackalloc byte[SyncCipher.NonceSize];
        BinaryPrimitives.WriteUInt64BigEndian(nonce[4..], _counter);
        var text = frame[..^SyncCipher.TagSize];
        _cipher.Encrypt(nonce, text, text, frame[^SyncCipher.TagSize..], associated);
        _counter++;
    }

    public byte[] Open(ReadOnlySpan<byte> ciphertext, ReadOnlySpan<byte> associated = default)
    {
        var copy = ciphertext.ToArray();
        return OpenInPlace(copy, associated).ToArray();
    }

    /// <summary>就地解密，返回明文所在的那一段。</summary>
    public Span<byte> OpenInPlace(Span<byte> frame, ReadOnlySpan<byte> associated = default)
    {
        if (frame.Length < SyncCipher.TagSize) throw new SyncException(SyncError.AuthenticationFailed);
        Span<byte> nonce = stackalloc byte[SyncCipher.NonceSize];
        BinaryPrimitives.WriteUInt64BigEndian(nonce[4..], _counter);
        var text = frame[..^SyncCipher.TagSize];
        try
        {
            _cipher.Decrypt(nonce, text, frame[^SyncCipher.TagSize..], text, associated);
        }
        catch (CryptographicException)
        {
            throw new SyncException(SyncError.AuthenticationFailed);
        }
        _counter++;
        return text;
    }

    public void Dispose() => _cipher.Dispose();
}
