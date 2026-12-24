using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using Org.BouncyCastle.Crypto.Parameters;
using PastePlus.Sync;

namespace PastePlus.Tests;

/// <summary>
/// 与 macOS 版共用的对照数据（Sources/PastePlusCoreBehaviorTests/Fixtures/sync-vectors-v1.json）。
/// 两边的测试都读同一份文件，任何一端改动破坏互通，测试立即失败。
/// </summary>
public class SyncVectorTests
{
    private static readonly JsonElement Vectors =
        JsonDocument.Parse(File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "Fixtures", "sync-vectors-v1.json"))).RootElement;

    private static IEnumerable<JsonElement> All(string name)
    {
        var items = Vectors.GetProperty(name).EnumerateArray().ToList();
        Assert.NotEmpty(items);
        return items;
    }

    private static string Text(JsonElement item, string name) => item.GetProperty(name).GetString()!;
    private static string? Optional(JsonElement item, string name) => item.TryGetProperty(name, out var value) ? value.GetString() : null;
    private static byte[] Hex(JsonElement item, string name) => Convert.FromHexString(Text(item, name));
    private static T Value<T>(JsonElement item, System.Text.Json.Serialization.Metadata.JsonTypeInfo<T> info) => item.Deserialize(info)!;

    [Fact]
    public void HandshakesMatchThePublishedNoiseVectors()
    {
        Assert.Equal(2, All("noise").Count());
        foreach (var vector in All("noise"))
        {
            var initiator = Side("init", isInitiator: true);
            var responder = Side("resp", isInitiator: false);
            var messages = vector.GetProperty("messages").EnumerateArray().Select(item => (Payload: Hex(item, "payload"), Cipher: Hex(item, "ciphertext"))).ToList();
            for (var index = 0; index < 3; index++)
            {
                var (from, to) = index == 1 ? (responder, initiator) : (initiator, responder);
                var sent = from.Write(messages[index].Payload);
                Assert.Equal(messages[index].Cipher, sent);
                Assert.Equal(messages[index].Payload, to.Read(sent));
            }
            var (a, b) = (initiator.Finish(), responder.Finish());
            Assert.Equal(a.Transcript, b.Transcript);
            for (var index = 3; index < messages.Count; index++)
            {
                var (from, to) = index % 2 == 1 ? (b, a) : (a, b);
                var sent = from.Sending.Seal(messages[index].Payload);
                Assert.Equal(messages[index].Cipher, sent);
                Assert.Equal(messages[index].Payload, to.Receiving.Open(sent));
            }

            SyncHandshake Side(string name, bool isInitiator)
            {
                var keys = vector.GetProperty(name + "_psks").EnumerateArray().Select(key => Convert.FromHexString(key.GetString()!)).ToArray();
                return new SyncHandshake(
                    isInitiator, keys, new X25519PrivateKeyParameters(Hex(vector, name + "_static")),
                    new X25519PrivateKeyParameters(Hex(vector, name + "_ephemeral")), Hex(vector, name + "_prologue"));
            }
        }
    }

    [Fact]
    public void SpaceKeysAreDerivedTheSameWay()
    {
        foreach (var vector in All("spaceKeys"))
        {
            var key = SyncSpaceKey.FromSeed(Hex(vector, "seed"))!;
            Assert.Equal(Text(vector, "recoveryCode"), key.RecoveryCode);
            Assert.Equal(key, SyncSpaceKey.FromRecoveryCode(key.RecoveryCode));
            Assert.Equal(Text(vector, "keyID"), key.KeyId);
            Assert.Equal(Hex(vector, "envelopeKey"), key.EnvelopeKey);
            Assert.Equal(vector.GetProperty("linkKeys").EnumerateArray().Select(item => item.GetString()), key.LinkKeys.Select(Convert.ToHexStringLower));
            foreach (var tag in vector.GetProperty("lanTags").EnumerateArray())
            {
                Assert.Equal(Text(tag, "tag"), key.LanTag(tag.GetProperty("hour").GetInt64(), Text(tag, "device")));
            }
        }
        foreach (var vector in All("recoveryInputs"))
        {
            string result;
            try
            {
                result = Convert.ToHexStringLower(SyncSpaceKey.FromRecoveryCode(Text(vector, "input")).Seed);
            }
            catch (SyncCodeException error)
            {
                result = JsonNamingPolicy.CamelCase.ConvertName(error.Error.ToString());
            }
            Assert.Equal(Text(vector, "result"), result);
        }
    }

    [Fact]
    public void PairingCodesAndTimestampsMatch()
    {
        foreach (var vector in All("pairingCodes"))
        {
            var (joiner, host) = (Hex(vector, "joinerNonce"), Hex(vector, "hostNonce"));
            Assert.Equal(Hex(vector, "commitment"), SyncPairingCode.Commitment(joiner));
            Assert.Equal(Text(vector, "digits"), SyncPairingCode.Digits(Hex(vector, "transcript"), joiner, host));
        }
        foreach (var vector in All("timestamps"))
        {
            var latest = Optional(vector, "latest") is { } text ? SyncTimestamp.Parse(text) : null;
            Assert.Equal(Text(vector, "next"), SyncTimestamp.Next(latest, vector.GetProperty("now").GetInt64(), Text(vector, "device")).ToString());
        }
    }

    [Fact]
    public void FingerprintsMatch()
    {
        foreach (var vector in All("textFingerprints")) Assert.Equal(Text(vector, "fingerprint"), SyncFingerprint.Text(Text(vector, "value")));
        foreach (var vector in All("pixelFingerprints"))
        {
            Assert.Equal(Text(vector, "fingerprint"), SyncFingerprint.Pixels(
                vector.GetProperty("width").GetInt32(), vector.GetProperty("height").GetInt32(), Hex(vector, "rgba")));
        }
        foreach (var vector in All("fileFingerprints"))
        {
            var items = vector.GetProperty("items").EnumerateArray().Select(item => Value(item, SyncJson.Wire.SyncFileItem)).ToList();
            Assert.Equal(Text(vector, "fingerprint"), SyncFingerprint.Files(items));
        }
    }

    [Fact]
    public void EnvelopesAndChunksOpen()
    {
        foreach (var vector in All("envelopes"))
        {
            var (header, meta, body) = SyncEnvelope.Open(vector.GetProperty("sealed").GetBytesFromBase64(), Hex(vector, "key"));
            Assert.Equal(Value(vector.GetProperty("header"), SyncJson.Wire.SyncEnvelopeHeader), header);
            Assert.Equal(Text(vector, "meta"), Encoding.UTF8.GetString(meta));
            Assert.Equal(Text(vector, "body"), Encoding.UTF8.GetString(body));
        }
        foreach (var vector in All("chunks"))
        {
            var blob = Value(vector.GetProperty("blob"), SyncJson.Wire.SyncBlobReference);
            var plain = SyncBlobCipher.OpenInPlace(vector.GetProperty("sealed").GetBytesFromBase64(), vector.GetProperty("index").GetInt32(), blob).ToArray();
            Assert.Equal(Hex(vector, "plain"), plain);
        }
    }

    [Fact]
    public void FileNamesAreMadeSafeTheSameWay()
    {
        foreach (var vector in All("fileNames"))
        {
            foreach (var (platform, name) in new[] { (SyncPlatform.Mac, "mac"), (SyncPlatform.Windows, "windows") })
            {
                var resolver = new SyncFileNameResolver(platform);
                var results = vector.GetProperty("paths").EnumerateArray().Select(path => resolver.Resolve(path.GetString()!));
                Assert.Equal(vector.GetProperty(name).EnumerateArray().Select(item => item.GetString()), results);
            }
        }
    }

    [Fact]
    public void AddressesAreClassifiedTheSameWay()
    {
        foreach (var vector in All("addresses"))
        {
            Assert.Equal((Text(vector, "host"), Text(vector, "kind")), (Text(vector, "host"), JsonNamingPolicy.CamelCase.ConvertName(SyncAddress.Kind(Text(vector, "host")).ToString())));
        }
        foreach (var vector in All("endpoints"))
        {
            var endpoint = SyncEndpoint.Parse(Text(vector, "input"));
            Assert.Equal((Text(vector, "input"), Optional(vector, "host")), (Text(vector, "input"), endpoint?.Host));
            if (endpoint is { } found) Assert.Equal(vector.GetProperty("port").GetInt32(), found.Port);
        }
    }

    [Fact]
    public void RelayRulesDecideTheSameWay()
    {
        var policy = new SyncRelayPolicy("00000000000000aa");
        var steps = All("policy").ToList();
        for (var index = 0; index < steps.Count; index++)
        {
            var step = steps[index];
            var (fingerprint, now) = (Text(step, "fingerprint"), step.GetProperty("now").GetDouble());
            string result;
            if (Text(step, "op") == "local")
            {
                var presence = (SyncPresence)step.GetProperty("presence").GetInt32();
                var id = policy.DecideLocal(fingerprint, presence, now, step.GetProperty("wall").GetInt64(), out var reason);
                result = id is null ? "skip:" + JsonNamingPolicy.CamelCase.ConvertName(reason.ToString()) : $"send:{id}";
            }
            else if (Text(step, "op") == "arrive")
            {
                policy.DidArrive(fingerprint, now);
                result = "";
            }
            else
            {
                result = JsonNamingPolicy.CamelCase.ConvertName(policy.DecideRemote(SyncTimestamp.Parse(Text(step, "id"))!.Value, fingerprint, now).ToString());
            }
            Assert.Equal((index, Text(step, "expect")), (index, result));
        }
    }

    [Fact]
    public void MessagesSurviveARoundTrip()
    {
        foreach (var sample in All("messages"))
        {
            var decoded = SyncMessage.Decode(Encoding.UTF8.GetBytes(sample.GetString()!), []);
            Assert.IsNotType<SyncUnknownMessage>(decoded);
            AssertSameJson(sample.GetString()!, decoded.Encode().Meta);
        }
        foreach (var sample in All("pairingMessages"))
        {
            var decoded = SyncJson.Decode(Encoding.UTF8.GetBytes(sample.GetString()!), SyncJson.Wire.SyncPairingMessage);
            AssertSameJson(sample.GetString()!, SyncJson.Encode(decoded, SyncJson.Wire.SyncPairingMessage));
        }
        Assert.IsType<SyncUnknownMessage>(SyncMessage.Decode("""{"type":"future","x":1}"""u8.ToArray(), []));

        // 字段先后不同没关系，但字段名、取值和省略的规则必须一样。
        static void AssertSameJson(string expected, byte[] actual) =>
            Assert.True(JsonNode.DeepEquals(JsonNode.Parse(expected), JsonNode.Parse(actual)), $"{expected}\n{Encoding.UTF8.GetString(actual)}");
    }
}
