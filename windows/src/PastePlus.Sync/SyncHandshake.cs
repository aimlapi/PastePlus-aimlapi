using System.Buffers.Binary;
using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using Org.BouncyCastle.Crypto.Parameters;

namespace PastePlus.Sync;

/// <summary>
/// Noise 握手（https://noiseprotocol.org/noise.html）的 XX 模式，三条消息：
/// → e　← e, ee, s, es　→ s, se
///
/// 平时连接时混入两把由空间密钥推导的钥匙：不属于同一空间的设备，第一条消息就解不开。
/// 配对时新设备还没有空间密钥，不混入任何钥匙，靠用户核对 6 位数字来排除中间人。
/// </summary>
internal sealed class SyncHandshake
{
    private const int KeySize = 32;

    private readonly byte[][] _presharedKeys;
    private readonly X25519PrivateKeyParameters _staticKey;
    private readonly X25519PrivateKeyParameters _ephemeralKey;
    private X25519PublicKeyParameters? _remoteStatic;
    private X25519PublicKeyParameters? _remoteEphemeral;
    private byte[] _hash;
    private byte[] _chainingKey;
    private SyncCipherState? _cipher;
    private int _step;

    /// <param name="presharedKeys">平时连接用 <see cref="SyncSpaceKey.LinkKeys"/>；配对时给 null。</param>
    /// <param name="ephemeralKey">只在核对公开测试数据时指定，平时每次握手都新生成一把。</param>
    /// <param name="prologue">只在核对公开测试数据时指定。</param>
    public SyncHandshake(
        bool initiator, byte[][]? presharedKeys, X25519PrivateKeyParameters staticKey,
        X25519PrivateKeyParameters? ephemeralKey = null, byte[]? prologue = null)
    {
        IsInitiator = initiator;
        _presharedKeys = presharedKeys ?? [];
        _staticKey = staticKey;
        _ephemeralKey = ephemeralKey ?? new X25519PrivateKeyParameters(RandomNumberGenerator.GetBytes(KeySize));
        var isLink = _presharedKeys.Length > 0;
        var name = Encoding.ASCII.GetBytes(isLink ? "Noise_XXpsk0+psk3_25519_AESGCM_SHA256" : "Noise_XX_25519_AESGCM_SHA256");
        _hash = name.Length <= KeySize ? [.. name, .. new byte[KeySize - name.Length]] : SHA256.HashData(name);
        _chainingKey = _hash;
        MixHash(prologue ?? Encoding.ASCII.GetBytes(isLink ? "pasteplus-link-v1" : "pasteplus-pair-v1"));
    }

    internal sealed record Session(
        SyncCipherState Sending, SyncCipherState Receiving,
        // 双方独立算出的握手摘要，配对时用来生成 6 位数字。
        byte[] Transcript,
        byte[] RemotePublicKey);

    public bool IsInitiator { get; }

    /// <summary>是否轮到自己发送。</summary>
    public bool IsMyTurn => _step < 3 && _step % 2 == 0 == IsInitiator;

    public bool IsFinished => _step == 3;

    public byte[] Write(byte[]? payload = null)
    {
        if (!IsMyTurn) throw new SyncException(SyncError.Malformed);
        List<byte> output = [];
        switch (_step)
        {
            case 0:
                MixPresharedKey(0);
                output.AddRange(WriteEphemeral());
                break;
            case 1:
                output.AddRange(WriteEphemeral());
                MixAgreement(_ephemeralKey, _remoteEphemeral);
                output.AddRange(Encrypt(_staticKey.GeneratePublicKey().GetEncoded()));
                MixAgreement(_staticKey, _remoteEphemeral);
                break;
            default:
                output.AddRange(Encrypt(_staticKey.GeneratePublicKey().GetEncoded()));
                MixAgreement(_staticKey, _remoteEphemeral);
                MixPresharedKey(1);
                break;
        }
        output.AddRange(Encrypt(payload ?? []));
        _step++;
        return [.. output];
    }

    public byte[] Read(ReadOnlySpan<byte> message)
    {
        if (_step >= 3 || IsMyTurn) throw new SyncException(SyncError.Malformed);
        var reader = new SyncByteReader(message);
        switch (_step)
        {
            case 0:
                MixPresharedKey(0);
                ReadEphemeral(reader.Take(KeySize));
                break;
            case 1:
                ReadEphemeral(reader.Take(KeySize));
                MixAgreement(_ephemeralKey, _remoteEphemeral);
                _remoteStatic = new X25519PublicKeyParameters(Decrypt(reader.Take(KeySize + SyncCipher.TagSize)));
                MixAgreement(_ephemeralKey, _remoteStatic);
                break;
            default:
                _remoteStatic = new X25519PublicKeyParameters(Decrypt(reader.Take(KeySize + SyncCipher.TagSize)));
                MixAgreement(_ephemeralKey, _remoteStatic);
                MixPresharedKey(1);
                break;
        }
        var payload = Decrypt(reader.Rest());
        _step++;
        return payload;
    }

    public Session Finish()
    {
        if (!IsFinished || _remoteStatic is null) throw new SyncException(SyncError.Malformed);
        var keys = Expand(_chainingKey, [], 2);
        return new Session(
            new SyncCipherState(keys[IsInitiator ? 0 : 1]), new SyncCipherState(keys[IsInitiator ? 1 : 0]),
            _hash, _remoteStatic.GetEncoded());
    }

    // MARK: Noise 的基本运算

    private static byte[][] Expand(byte[] chainingKey, byte[] material, int count)
    {
        var extracted = HMACSHA256.HashData(chainingKey, material);
        var output = new byte[count][];
        for (var index = 0; index < count; index++)
        {
            byte[] input = index == 0 ? [1] : [.. output[index - 1], (byte)(index + 1)];
            output[index] = HMACSHA256.HashData(extracted, input);
        }
        return output;
    }

    private void MixHash(byte[] data) => _hash = SyncBytes.Sha256(_hash, data);

    private void MixKey(byte[] material)
    {
        var keys = Expand(_chainingKey, material, 2);
        _chainingKey = keys[0];
        _cipher = new SyncCipherState(keys[1]);
    }

    private void MixPresharedKey(int index)
    {
        if (_presharedKeys.Length == 0) return;
        var keys = Expand(_chainingKey, _presharedKeys[index], 3);
        _chainingKey = keys[0];
        MixHash(keys[1]);
        _cipher = new SyncCipherState(keys[2]);
    }

    private void MixAgreement(X25519PrivateKeyParameters mine, X25519PublicKeyParameters? theirs)
    {
        if (theirs is null) throw new SyncException(SyncError.Malformed);
        var secret = new byte[KeySize];
        try
        {
            mine.GenerateSecret(theirs, secret, 0);
        }
        catch (InvalidOperationException)
        {
            // 对方给了一个会让结果恒为零的公钥。
            throw new SyncException(SyncError.AuthenticationFailed);
        }
        MixKey(secret);
    }

    private byte[] WriteEphemeral()
    {
        var key = _ephemeralKey.GeneratePublicKey().GetEncoded();
        MixHash(key);
        if (_presharedKeys.Length > 0) MixKey(key);
        return key;
    }

    private void ReadEphemeral(ReadOnlySpan<byte> data)
    {
        var key = data.ToArray();
        _remoteEphemeral = new X25519PublicKeyParameters(key);
        MixHash(key);
        if (_presharedKeys.Length > 0) MixKey(key);
    }

    private byte[] Encrypt(byte[] plaintext)
    {
        var output = _cipher?.Seal(plaintext, _hash) ?? plaintext;
        MixHash(output);
        return output;
    }

    private byte[] Decrypt(ReadOnlySpan<byte> ciphertext)
    {
        var data = ciphertext.ToArray();
        var output = _cipher?.Open(data, _hash) ?? data;
        MixHash(data);
        return output;
    }
}

/// <summary>
/// 配对时给用户核对的 6 位数字。
///
/// 加入的一方先发出随机数的承诺值，等对方公开随机数以后，才公开自己的。中间人必须在看到对方的随机数之前
/// 就定下自己的，所以没有办法凑出两边相同的数字，每次尝试只有百万分之一的机会。
/// </summary>
internal static class SyncPairingCode
{
    private static readonly byte[] CommitLabel = "pasteplus-commit-v1"u8.ToArray();
    private static readonly byte[] DigitsLabel = "pasteplus-sas-v1"u8.ToArray();

    public static byte[] Commitment(byte[] nonce) => SyncBytes.Sha256(CommitLabel, nonce);

    public static string Digits(byte[] transcript, byte[] joinerNonce, byte[] hostNonce)
    {
        var digest = SyncBytes.Sha256(DigitsLabel, transcript, joinerNonce, hostNonce);
        return (BinaryPrimitives.ReadUInt64BigEndian(digest) % 1_000_000).ToString("D6", CultureInfo.InvariantCulture);
    }
}
