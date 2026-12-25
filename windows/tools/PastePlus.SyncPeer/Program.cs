using System.Text.Json;
using System.Text.Json.Nodes;
using PastePlus.Sync;
using PastePlus.Tests;

// 由 macOS 版的测试程序操控的一台「Windows 设备」：从标准输入逐行读命令，把引擎的事件逐行写到标准输出，都是 JSON。
// 只走本机回环，数据放在 open 命令给出的临时文件夹里，标准输入关闭时退出。

if (args is ["--samples"])
{
    Console.WriteLine(Samples().ToJsonString());
    return;
}

var console = new Lock();
var secrets = new MemorySecrets();
SyncConfiguration? configuration = null;
SyncEngine? engine = null;
SyncTestCable? line = null;

while (Console.ReadLine() is { } input)
{
    var command = JsonNode.Parse(input)!.AsObject();
    try
    {
        await RunAsync(command);
    }
    catch (Exception error)
    {
        Send("failed", new() { ["command"] = Text("do"), ["reason"] = error.ToString() });
    }

    string? Text(string name) => command[name]?.GetValue<string>();
}
engine?.Stop();

async Task RunAsync(JsonObject command)
{
    switch (Text("do"))
    {
        case "open":
            configuration = new SyncConfiguration
            {
                Directory = Text("directory")!,
                Secrets = secrets,
                DeviceName = Text("name")!,
                Host = Text("name")!,
                Preferences = new SyncPreferences(AutomaticLimit: command["limit"]!.GetValue<long>()),
                Log = text => Send("log", new() { ["text"] = text }),
                Port = 0,
                IsLoopbackOnly = true,
                SharesAddresses = command["sharesAddresses"]!.GetValue<bool>(),
                Timing = new SyncTiming { Heartbeat = 0.6, Probe = 2, Housekeeping = 0.1, Retry = [(double.PositiveInfinity, 0.15)] },
            };
            engine = Open(configuration);
            engine.Start();
            break;
        case "restart":
            engine!.Stop();
            engine = Open(configuration!);
            engine.Start();
            break;
        case "start": engine!.Start(); break;
        case "stop": engine!.Stop(); break;
        case "create": engine!.CreateSpace(); break;
        case "join": engine!.JoinSpace(Text("code")!); break;
        case "code": Send("code", new() { ["text"] = await engine!.RecoveryCodeAsync() }); break;
        case "connect": engine!.Connect(Endpoint()); break;
        case "refresh": engine!.RefreshConnections(); break;
        case "line":
            // 和对方中间隔一条线路，之后拨回答里的端口。用 speed 限速，单位是字节每秒，不给出就不限。
            line = new SyncTestCable(Endpoint());
            Send("line", new() { ["port"] = line.Endpoint.Port });
            break;
        case "speed": line!.SlowDown(command["rate"]?.GetValue<int>()); break;
        case "openWindow": engine!.OpenPairingWindow(); break;
        case "pair": engine!.PairAt(Endpoint()); break;
        case "confirm": engine!.ConfirmPairing(true); break;
        case "rename": engine!.Rename(Text("id")!, Text("name")!); break;
        case "color": engine!.SetColor(Text("id")!, command["color"]!.GetValue<int>()); break;
        case "remove": engine!.Remove(Text("id")!); break;
        case "accept": engine!.AcceptOffer(SyncTimestamp.Parse(Text("id")!)!.Value); break;
        case "cancel": engine!.CancelTransfer(SyncTimestamp.Parse(Text("id")!)!.Value); break;
        case "copy": await CopyAsync(); break;
        case "deliver": engine!.Deliver(Prepare(), Text("to")!, Guid.Parse(Text("token")!)); break;
        case "cancelDelivery": engine!.CancelDelivery(Guid.Parse(Text("token")!)); break;
        case "receives": engine!.Update(new SyncPreferences(Receives: command["on"]!.GetValue<bool>())); break;
        case "usage":
            Send("usage", new() { ["links"] = engine!.OpenLinkCount, ["memory"] = Environment.WorkingSet, ["collections"] = GC.CollectionCount(2) });
            break;
        case var unknown: throw new InvalidOperationException($"unknown command {unknown}");
    }

    string? Text(string name) => command[name]?.GetValue<string>();
    byte[]? Data(string name) => Text(name) is { } text ? Convert.FromBase64String(text) : null;
    SyncEndpoint Endpoint() => new(Text("host") ?? "127.0.0.1", command["port"]!.GetValue<ushort>());

    async Task CopyAsync()
    {
        var clip = Prepare();
        Send("copied", new() { ["fingerprint"] = clip.Fingerprint, ["isSent"] = (await engine!.PublishAsync(clip)).IsSent });
    }

    SyncLocalClip Prepare()
    {
        var files = command["files"]?.AsArray().Select(item => item!.GetValue<string>()).ToList() ?? [];
        var content = new SyncClipContent
        {
            Kind = Enum.Parse<SyncClipKind>(Text("kind")!, ignoreCase: true),
            Text = Text("text"), Html = Data("html"), Rtf = Data("rtf"), Url = Text("url"), Native = Data("native"),
            Image = Data("image") is { } image ? new SyncImage(Text("imageType")!, image) : null,
            Files = files,
        };
        // 解码图片要靠 Windows 自带的组件，这里由测试程序给出指纹。
        return SyncLocalClip.Prepare(content, SyncPresence.Acting, SyncClock.Now, "测试应用", _ => Text("fingerprint"))!;
    }
}

SyncEngine Open(SyncConfiguration from)
{
    var opened = new SyncEngine(from);
    _ = ReadAsync(opened);
    return opened;
}

async Task ReadAsync(SyncEngine from)
{
    await foreach (var change in from.Events.ReadAllAsync())
    {
        switch (change)
        {
            case SyncEvent.StatusChanged(var status):
                Send("status", new()
                {
                    ["id"] = status.DeviceId, ["name"] = status.DeviceName, ["color"] = status.DeviceColor, ["isConfigured"] = status.IsConfigured, ["port"] = status.Port,
                    ["issues"] = new JsonArray([.. status.Issues.Select(issue => (JsonNode)issue.ToString())]),
                    ["devices"] = new JsonArray([.. status.Devices.Select(device => new JsonObject
                    {
                        ["id"] = device.Id, ["name"] = device.Name, ["platform"] = device.Platform.ToString(),
                        ["color"] = device.Color, ["isConnected"] = device.IsConnected, ["direct"] = device.Direct.ToString(),
                    })]),
                });
                break;
            case SyncEvent.ClipReceived(var clip):
                Send("clip", new()
                {
                    ["id"] = clip.Id.ToString(), ["fingerprint"] = clip.Fingerprint, ["isCurrent"] = await from.IsCurrentAsync(clip.Id), ["isDirect"] = clip.IsDirect,
                    ["name"] = clip.Origin.DeviceName, ["application"] = clip.Origin.Application, ["applicationID"] = clip.Origin.ApplicationId,
                    ["kind"] = clip.Content.Kind.ToString().ToLowerInvariant(), ["text"] = clip.Content.Text, ["url"] = clip.Content.Url,
                    ["html"] = Base64(clip.Content.Html), ["rtf"] = Base64(clip.Content.Rtf), ["native"] = Base64(clip.Content.Native),
                    ["image"] = Base64(clip.Content.Image?.Data), ["imageType"] = clip.Content.Image?.Type,
                    ["files"] = new JsonArray([.. clip.Content.Files.Select(file => (JsonNode)file)]),
                });
                break;
            case SyncEvent.Offered offer:
                Send("offer", new() { ["id"] = offer.Id.ToString(), ["name"] = offer.Origin.DeviceName, ["size"] = offer.Summary.Size });
                break;
            case SyncEvent.TransferChanged(var transfer):
                Send("transfer", new() { ["id"] = transfer.Id.ToString(), ["phase"] = transfer.Phase.ToString(), ["completed"] = transfer.Completed });
                break;
            case SyncEvent.DeliveryChanged(var delivery):
                Send("delivery", new()
                {
                    ["id"] = delivery.Id.ToString(), ["phase"] = delivery.Phase.ToString(), ["completed"] = delivery.Completed,
                    ["size"] = delivery.Total, ["reason"] = delivery.Failure?.ToString(),
                });
                break;
            case SyncEvent.PairingChanged(var state):
                Send("pairing", new()
                {
                    ["state"] = state.GetType().Name,
                    ["digits"] = (state as SyncPairingState.Verifying)?.Digits,
                    ["name"] = (state as SyncPairingState.Verifying)?.DeviceName ?? (state as SyncPairingState.Finished)?.DeviceName,
                });
                break;
            case SyncEvent.Notice notice:
                Send("notice", new() { ["text"] = notice.Kind.ToString(), ["name"] = notice.DeviceName });
                break;
        }
    }
}

void Send(string name, JsonObject content)
{
    content["event"] = name;
    lock (console) Console.WriteLine(content.ToJsonString());
}

static string? Base64(byte[]? data) => data is null ? null : Convert.ToBase64String(data);

// 供 macOS 版核对的样本，放进两端共用的对照数据，见 SyncVectors.swift。
static JsonObject Samples()
{
    var space = SyncSpaceKey.FromSeed(Convert.FromHexString("0123456789abcdeffedcba98765432100f1e2c"))!;
    const string Meta = """{"type":"test"}""";
    string[] bodies = ["", "你好，world", string.Concat(Enumerable.Repeat("<p style=\"color:#333\">rich 富文本</p>\n", 60))];
    var blob = new SyncBlobReference("00112233445566ff", SyncProtocol.ChunkSize + 10, Enumerable.Repeat((byte)9, 32).ToArray());
    var plain = "9876543210"u8.ToArray();
    byte[] chunk = [.. new byte[SyncCipher.NonceSize], .. plain, .. new byte[SyncCipher.TagSize]];
    SyncBlobCipher.SealInPlace(chunk, 1, blob);
    return new()
    {
        ["envelopes"] = new JsonArray([.. bodies.Select((body, index) =>
        {
            var header = new SyncEnvelopeHeader(SyncProtocol.Version, space.KeyId, "1122334455667788", index == 0 ? "*" : "a1b2c3d4e5f60718", $"100000000000000{index}");
            return new JsonObject
            {
                ["writer"] = "csharp", ["key"] = Convert.ToHexStringLower(space.EnvelopeKey), ["meta"] = Meta, ["body"] = body,
                ["header"] = JsonSerializer.SerializeToNode(header, SyncJson.Wire.SyncEnvelopeHeader),
                ["sealed"] = Convert.ToBase64String(SyncEnvelope.Seal(header, Utf8(Meta), Utf8(body), space.EnvelopeKey)),
            };
        })]),
        ["chunks"] = new JsonArray(new JsonObject
        {
            ["writer"] = "csharp", ["index"] = 1, ["plain"] = Convert.ToHexStringLower(plain),
            ["blob"] = JsonSerializer.SerializeToNode(blob, SyncJson.Wire.SyncBlobReference),
            ["sealed"] = Convert.ToBase64String(chunk),
        }),
    };
}

static byte[] Utf8(string text) => System.Text.Encoding.UTF8.GetBytes(text);

internal sealed class MemorySecrets : ISyncSecretStore
{
    private volatile byte[]? _data;

    public byte[]? Read() => _data;
    public void Write(byte[] data) => _data = data;
}
