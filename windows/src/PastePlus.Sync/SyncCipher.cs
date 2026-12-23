using System.Buffers.Binary;
using System.Security.Cryptography;

namespace PastePlus.Sync;

/// <summary>AES-256-GCM，输出 <c>nonce 12 | 密文 | 校验 16</c>，nonce 每次随机。</summary>
internal static class SyncCipher
{
    public const int NonceSize = 12;
    public const int TagSize = 16;
    public const int Overhead = NonceSize + TagSize;

    public static byte[] Seal(ReadOnlySpan<byte> plaintext, byte[] key, ReadOnlySpan<byte> associated)
    {
        var output = new byte[plaintext.Length + Overhead];
        SealInto(output, plaintext, key, associated);
        return output;
    }

    public static void SealInto(Span<byte> output, ReadOnlySpan<byte> plaintext, byte[] key, ReadOnlySpan<byte> associated)
    {
        var nonce = output[..NonceSize];
        RandomNumberGenerator.Fill(nonce);
        using var cipher = new AesGcm(key, TagSize);
        cipher.Encrypt(nonce, plaintext, output.Slice(NonceSize, plaintext.Length), output[^TagSize..], associated);
    }

    public static byte[] Open(ReadOnlySpan<byte> combined, byte[] key, ReadOnlySpan<byte> associated)
    {
        if (combined.Length < Overhead) throw new SyncException(SyncError.AuthenticationFailed);
        var plaintext = new byte[combined.Length - Overhead];
        using var cipher = new AesGcm(key, TagSize);
        try
        {
            cipher.Decrypt(combined[..NonceSize], combined[NonceSize..^TagSize], combined[^TagSize..], plaintext, associated);
        }
        catch (CryptographicException)
        {
            throw new SyncException(SyncError.AuthenticationFailed);
        }
        return plaintext;
    }
}

/// <summary>一个方向的加密状态。同一把钥匙下计数器只增不减，收发两端各自同步递增。</summary>
internal sealed class SyncCipherState(byte[] key) : IDisposable
{
    private readonly AesGcm _cipher = new(key, SyncCipher.TagSize);
    private ulong _counter;

    public byte[] Seal(ReadOnlySpan<byte> plaintext, ReadOnlySpan<byte> associated = default)
    {
        Span<byte> nonce = stackalloc byte[SyncCipher.NonceSize];
        BinaryPrimitives.WriteUInt64BigEndian(nonce[4..], _counter);
        var output = new byte[plaintext.Length + SyncCipher.TagSize];
        _cipher.Encrypt(nonce, plaintext, output.AsSpan(0, plaintext.Length), output.AsSpan(plaintext.Length), associated);
        _counter++;
        return output;
    }

    /// <summary>就地加密：最后 16 字节留给校验，前面是明文。</summary>
    public void SealInPlace(Span<byte> frame)
    {
        Span<byte> nonce = stackalloc byte[SyncCipher.NonceSize];
        BinaryPrimitives.WriteUInt64BigEndian(nonce[4..], _counter);
        var text = frame[..^SyncCipher.TagSize];
        _cipher.Encrypt(nonce, text, text, frame[^SyncCipher.TagSize..]);
        _counter++;
    }

    public byte[] Open(ReadOnlySpan<byte> ciphertext, ReadOnlySpan<byte> associated = default)
    {
        if (ciphertext.Length < SyncCipher.TagSize) throw new SyncException(SyncError.AuthenticationFailed);
        Span<byte> nonce = stackalloc byte[SyncCipher.NonceSize];
        BinaryPrimitives.WriteUInt64BigEndian(nonce[4..], _counter);
        var output = new byte[ciphertext.Length - SyncCipher.TagSize];
        try
        {
            _cipher.Decrypt(nonce, ciphertext[..output.Length], ciphertext[output.Length..], output, associated);
        }
        catch (CryptographicException)
        {
            throw new SyncException(SyncError.AuthenticationFailed);
        }
        _counter++;
        return output;
    }

    public void Dispose() => _cipher.Dispose();
}
