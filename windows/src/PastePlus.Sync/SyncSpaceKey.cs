using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using Org.BouncyCastle.Crypto.Parameters;

namespace PastePlus.Sync;

public enum SyncCodeError
{
    WrongLength,
    InvalidCharacter,
    ChecksumMismatch,
}

/// <summary>恢复码输入有误。</summary>
public sealed class SyncCodeException(SyncCodeError error) : Exception(error.ToString())
{
    public SyncCodeError Error { get; } = error;
}

/// <summary>
/// 空间密钥：150 比特随机数。写成 32 个字符（含 10 比特校验）就是给用户抄写的恢复码，
/// 其他钥匙都由它推导，用途互相独立。
/// </summary>
public sealed class SyncSpaceKey : IEquatable<SyncSpaceKey>
{
    internal const int SeedSize = 19;

    /// <summary>去掉了容易看错的 I、L、O、U。</summary>
    private const string Alphabet = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";

    private static readonly byte[] ChecksumLabel = "pasteplus-recovery-v1"u8.ToArray();
    private static readonly byte[] Salt = "pasteplus-sync-v1"u8.ToArray();

    private SyncSpaceKey(byte[] seed)
    {
        Seed = seed;
        KeyId = Convert.ToHexStringLower(Derive("key-id", 8));
        EnvelopeKey = Derive("envelope");
        LinkKeys = [Derive("link-psk0"), Derive("link-psk3")];
        LanTagKey = Derive("lan-tag");
    }

    /// <summary>19 字节，最后 2 比特恒为 0。</summary>
    internal byte[] Seed { get; }

    /// <summary>用来判断两台设备手里是不是同一把钥匙，本身不泄露钥匙。</summary>
    internal string KeyId { get; }

    internal byte[] EnvelopeKey { get; }
    internal byte[][] LinkKeys { get; }
    private byte[] LanTagKey { get; }

    public static SyncSpaceKey Create()
    {
        var seed = RandomNumberGenerator.GetBytes(SeedSize);
        seed[^1] &= 0b1111_1100;
        return new SyncSpaceKey(seed);
    }

    internal static SyncSpaceKey? FromSeed(byte[] seed) =>
        seed.Length == SeedSize && (seed[^1] & 0b11) == 0 ? new SyncSpaceKey([.. seed]) : null;

    /// <summary>接受大小写、空格和短横线的任意写法，并把常见的看错字符纠正过来。</summary>
    public static SyncSpaceKey FromRecoveryCode(string code)
    {
        var values = new List<int>(32);
        foreach (var character in code.ToUpperInvariant())
        {
            if (char.IsWhiteSpace(character) || character is '-' or '–' or '—') continue;
            var index = Alphabet.IndexOf(character switch { 'O' => '0', 'I' or 'L' => '1', _ => character });
            if (index < 0) throw new SyncCodeException(SyncCodeError.InvalidCharacter);
            values.Add(index);
        }
        if (values.Count != 32) throw new SyncCodeException(SyncCodeError.WrongLength);
        var packed = new byte[20];
        for (var position = 0; position < 160; position++)
        {
            if ((values[position / 5] >> (4 - position % 5) & 1) == 1) packed[position / 8] |= (byte)(0x80 >> (position % 8));
        }
        var seed = packed[..SeedSize];
        seed[^1] &= 0b1111_1100;
        if (((packed[18] & 0b11) << 8 | packed[19]) != Checksum(seed)) throw new SyncCodeException(SyncCodeError.ChecksumMismatch);
        return new SyncSpaceKey(seed);
    }

    /// <summary>8 组、每组 4 个字符，用短横线分开。</summary>
    public string RecoveryCode
    {
        get
        {
            var checksum = Checksum(Seed);
            byte[] packed = [.. Seed, (byte)checksum];
            packed[18] |= (byte)(checksum >> 8);
            var code = new StringBuilder(39);
            for (var index = 0; index < 32; index++)
            {
                if (index > 0 && index % 4 == 0) code.Append('-');
                var value = 0;
                for (var position = index * 5; position < index * 5 + 5; position++)
                {
                    value = value << 1 | packed[position / 8] >> (7 - position % 8) & 1;
                }
                code.Append(Alphabet[value]);
            }
            return code.ToString();
        }
    }

    private static int Checksum(byte[] seed)
    {
        var digest = SyncBytes.Sha256(ChecksumLabel, seed);
        return digest[0] << 2 | digest[1] >> 6;
    }

    private byte[] Derive(string info, int count = 32) =>
        HKDF.DeriveKey(HashAlgorithmName.SHA256, Seed, count, Salt, Encoding.UTF8.GetBytes(info));

    /// <summary>
    /// 局域网广播里的标签：每小时换一次，只有同一空间的设备算得出来。
    /// <paramref name="device"/> 为空时是整个空间的标签，否则是某台设备的标签。
    /// </summary>
    internal string LanTag(long hour, string device = "")
    {
        var message = Encoding.UTF8.GetBytes(string.Create(CultureInfo.InvariantCulture, $"{hour}|{device}"));
        return Convert.ToHexStringLower(HMACSHA256.HashData(LanTagKey, message).AsSpan(0, 8));
    }

    public bool Equals(SyncSpaceKey? other) => other is not null && Seed.AsSpan().SequenceEqual(other.Seed);
    public override bool Equals(object? other) => Equals(other as SyncSpaceKey);
    public override int GetHashCode() => KeyId.GetHashCode(StringComparison.Ordinal);
}

/// <summary>本机的长期身份：随机编号加一对 X25519 密钥。</summary>
internal sealed class SyncDeviceIdentity
{
    private SyncDeviceIdentity(string id, X25519PrivateKeyParameters privateKey)
    {
        Id = id;
        PrivateKey = privateKey;
        PublicKey = privateKey.GeneratePublicKey().GetEncoded();
    }

    public string Id { get; }
    public X25519PrivateKeyParameters PrivateKey { get; }
    public byte[] PublicKey { get; }

    public static SyncDeviceIdentity Create() =>
        new(SyncBytes.RandomId(), new X25519PrivateKeyParameters(RandomNumberGenerator.GetBytes(X25519PrivateKeyParameters.KeySize)));

    public static SyncDeviceIdentity? Restore(string id, byte[] privateKey) =>
        SyncBytes.IsId(id) && privateKey.Length == X25519PrivateKeyParameters.KeySize
            ? new SyncDeviceIdentity(id, new X25519PrivateKeyParameters(privateKey))
            : null;
}
