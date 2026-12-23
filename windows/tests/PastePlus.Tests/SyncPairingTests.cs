using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using Org.BouncyCastle.Crypto.Parameters;
using PastePlus.Sync;

namespace PastePlus.Tests;

/// <summary>几台「设备」真实对连：配对，以及不该连上的人连不上。</summary>
public class SyncPairingTests
{
    private static SyncPairingState.Verifying? Verification(SyncTestDevice device) => device.Now.Pairing as SyncPairingState.Verifying;

    private static bool IsFailed(SyncTestDevice.Snapshot now, SyncPairingFailure reason) => now.Pairing is SyncPairingState.Failed failed && failed.Reason == reason;

    private static Task HostingAsync(SyncTestDevice device)
    {
        device.Engine.OpenPairingWindow();
        return device.Until("等待配对", now => now.Pairing is SyncPairingState.Hosting);
    }

    [Fact]
    public async Task PairingShowsTheSameDigitsAndConnects()
    {
        using var bench = new SyncTestBench();
        var (a, b) = (bench.Device("书房 PC"), bench.Device("MacBook"));
        await a.CreateSpaceAsync();
        await b.StartAsync();
        await HostingAsync(a);
        b.Engine.PairAt(a.Endpoint);
        await bench.UntilAsync("两边都显示数字", () => Verification(a) is not null && Verification(b) is not null);
        var (shownOnA, shownOnB) = (Verification(a)!, Verification(b)!);
        Assert.Equal(shownOnA.Digits, shownOnB.Digits);
        Assert.Equal(6, shownOnA.Digits.Length);
        Assert.Equal("MacBook", shownOnA.DeviceName);
        Assert.Equal("书房 PC", shownOnB.DeviceName);

        // 只有一边确认时，还不能交出任何东西。
        b.Engine.ConfirmPairing(matches: true);
        await Task.Delay(100);
        Assert.False(b.Status.IsConfigured, "主人还没确认");
        a.Engine.ConfirmPairing(matches: true);
        await bench.ConnectedAsync(a, b);
        await bench.UntilAsync("两边都提示完成", () =>
            a.Now.Pairing is SyncPairingState.Finished { DeviceName: "MacBook" } && b.Now.Pairing is SyncPairingState.Finished { DeviceName: "书房 PC" });
        Assert.Equal(a.RecoveryCode, b.RecoveryCode);

        // 窗口用一次就关。
        var c = bench.Device("第三台");
        await c.StartAsync();
        c.Engine.PairAt(a.Endpoint);
        await c.Until("连不上", now => IsFailed(now, SyncPairingFailure.CannotConnect));

        // 重启之后不用再配对。
        await b.RestartAsync();
        await bench.ConnectedAsync(a, b);
    }

    [Fact]
    public async Task RejectedPairingSharesNothing()
    {
        using var bench = new SyncTestBench();
        var a = bench.Device("主人");
        var b = bench.Device("加入方");
        await a.CreateSpaceAsync();
        await b.StartAsync();
        for (var attempt = 1; attempt <= 5; attempt++)
        {
            await HostingAsync(a);
            b.Engine.PairAt(a.Endpoint);
            await bench.UntilAsync("两边都显示数字", () => Verification(a) is not null && Verification(b) is not null);
            // 主人和加入方轮流说「不一致」。
            var (refuser, other) = attempt % 2 == 0 ? (a, b) : (b, a);
            refuser.Engine.ConfirmPairing(matches: false);
            await other.Until("得知已取消", now => IsFailed(now, SyncPairingFailure.CancelledByPeer));
            Assert.False(b.Status.IsConfigured);
        }
        Assert.Empty(a.Status.Devices);
        a.Engine.OpenPairingWindow();
        await a.Until("失败太多次", now => IsFailed(now, SyncPairingFailure.TooManyAttempts));

        var c = bench.Device("另一位主人", configuration => configuration with { Timing = configuration.Timing with { PairingWindow = 0.1 } });
        await c.CreateSpaceAsync();
        c.Engine.OpenPairingWindow();
        await c.Until("没人来就关闭", now => IsFailed(now, SyncPairingFailure.Expired));
    }

    /// <summary>中间人分别和两边握手，两边看到的数字不会一样。</summary>
    [Fact]
    public void DigitsAreBoundToTheHandshake()
    {
        var (joinerNonce, hostNonce) = (RandomNumberGenerator.GetBytes(32), RandomNumberGenerator.GetBytes(32));
        var digits = Enumerable.Range(0, 100).Select(_ => SyncPairingCode.Digits(Handshake(), joinerNonce, hostNonce)).Distinct().Count();
        Assert.True(digits >= 98);

        static byte[] Handshake()
        {
            var joiner = new SyncHandshake(initiator: true, presharedKeys: null, Key());
            var host = new SyncHandshake(initiator: false, presharedKeys: null, Key());
            host.Read(joiner.Write());
            joiner.Read(host.Write());
            host.Read(joiner.Write());
            Assert.Equal(joiner.Finish().Transcript, host.Finish().Transcript);
            return joiner.Finish().Transcript;
        }

        static X25519PrivateKeyParameters Key() => new(RandomNumberGenerator.GetBytes(32));
    }

    [Fact]
    public async Task CheatingJoinerIsCutOff()
    {
        using var bench = new SyncTestBench();
        var host = bench.Device("主人");
        await host.CreateSpaceAsync();
        var nonce = RandomNumberGenerator.GetBytes(32);
        var offer = new SyncPairingMessage(SyncPairingStep.Offer, "骗子", SyncPlatform.Mac, SyncPairingCode.Commitment(nonce));

        // 先承诺一个随机数，看到对方的之后换成另一个，想凑出想要的数字。
        using (var cheat = await JoinerAsync())
        {
            await cheat.SendAsync(offer);
            Assert.Equal(SyncPairingStep.Nonce, (await cheat.ReceiveAsync())?.Step);
            await cheat.SendAsync(new SyncPairingMessage(SyncPairingStep.Reveal, Value: RandomNumberGenerator.GetBytes(32)));
            Assert.Null(await cheat.ReceiveAsync());
            await host.Until("没有显示数字", now => IsFailed(now, SyncPairingFailure.ConnectionLost));
        }

        // 数字对上了，却报出一把不是自己的长期密钥。
        var forged = new SyncDeviceRecord("0011223344556677", "骗子", 1, SyncPlatform.Mac, RandomNumberGenerator.GetBytes(32), 1, [], 0);
        using (var cheat = await JoinerAsync())
        {
            await cheat.SendAsync(offer);
            var theirs = (await cheat.ReceiveAsync())!.Value!;
            await cheat.SendAsync(new SyncPairingMessage(SyncPairingStep.Reveal, Value: nonce));
            await host.Until("数字与加入方算出的一致", _ => Verification(host)?.Digits == SyncPairingCode.Digits(cheat.Transcript, nonce, theirs));
            host.Engine.ConfirmPairing(matches: true);
            await cheat.SendAsync(new SyncPairingMessage(SyncPairingStep.Confirm, Device: forged));
            Assert.Null(await cheat.ReceiveAsync());
        }

        // 跳过核对，直接要钥匙。
        foreach (var step in new[] { SyncPairingStep.Confirm, SyncPairingStep.Done, SyncPairingStep.Reveal, SyncPairingStep.Welcome })
        {
            using var cheat = await JoinerAsync();
            await cheat.SendAsync(new SyncPairingMessage(step, Value: nonce, Device: forged));
            Assert.Null(await cheat.ReceiveAsync());
            await host.Until("断开", now => IsFailed(now, SyncPairingFailure.ConnectionLost));
        }
        Assert.Empty(host.Status.Devices);

        async Task<SyncRawPeer> JoinerAsync()
        {
            await HostingAsync(host);
            return await SyncRawPeer.ConnectAsync(host.Endpoint);
        }
    }

    [Fact]
    public async Task StrangersGetNothing()
    {
        using var bench = new SyncTestBench();
        var (a, stranger) = (bench.Device("主人"), bench.Device("陌生人"));
        await a.CreateSpaceAsync();
        await stranger.CreateSpaceAsync();
        stranger.Engine.Connect(a.Endpoint);
        // 随便发些东西，对方不回复任何字节就断开。
        byte[][] junk =
        [
            "GET / HTTP/1.1\r\n\r\n"u8.ToArray(), [0, 0, 0, 36, .. "PPL1"u8, .. RandomNumberGenerator.GetBytes(32)], [0, 0, 0, 0], [255, 255, 255, 255],
        ];
        foreach (var data in junk) Assert.Equal(0, await ReplyAsync(data, a.Endpoint));
        await Task.Delay(300);
        Assert.Empty(a.Status.Devices);
        Assert.Empty(stranger.Status.Devices);
        Assert.Equal(0, a.Engine.OpenLinkCount);

        static async Task<int> ReplyAsync(byte[] data, SyncEndpoint endpoint)
        {
            using var socket = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp);
            await socket.ConnectAsync(IPAddress.Parse(endpoint.Host), endpoint.Port);
            await socket.SendAsync(data);
            try
            {
                return await socket.ReceiveAsync(new byte[4096]).WaitAsync(TimeSpan.FromSeconds(10));
            }
            catch (SocketException)
            {
                return 0;
            }
        }
    }

    [Fact]
    public async Task RecoveryCodeJoinsEveryDevice()
    {
        using var bench = new SyncTestBench();
        var devices = await bench.SpaceAsync(["甲", "乙", "丙"]);
        // 乙和丙都只连过甲，靠甲的名单找到了彼此。
        foreach (var device in devices)
        {
            Assert.Equal(devices.Where(other => other != device).Select(other => other.Name).Order(), device.Status.Devices.Select(other => other.Name).Order());
        }
        devices[1].Engine.Rename(devices[2].Id, "客厅 Mac");
        foreach (var device in devices.SkipLast(1)) await device.Until("看到新名字", now => now.Device("客厅 Mac") is not null);
        await devices[2].Until("自己的名字也变了", now => now.Status.DeviceName == "客厅 Mac");
        Assert.Equal(SyncCodeError.WrongLength, Assert.Throws<SyncCodeException>(() => devices[0].Engine.JoinSpace("0000-0000")).Error);
    }

    /// <summary>乙和丙连不到彼此，只能靠甲转告。</summary>
    [Fact]
    public async Task ChangesReachIndirectDevices()
    {
        using var bench = new SyncTestBench();
        var (a, b, c) = (bench.Device("甲", SyncTestBench.Isolated), bench.Device("乙", SyncTestBench.Isolated), bench.Device("丙", SyncTestBench.Isolated));
        await a.CreateSpaceAsync();
        Assert.False(a.Status.IsLookingForDevices);
        foreach (var device in new[] { b, c })
        {
            device.Engine.JoinSpace(a.RecoveryCode!);
            await device.Until("还没找到其他设备", now => now.Status.IsLookingForDevices);
            device.Engine.Connect(a.Endpoint);
            await bench.ConnectedAsync(a, device);
            await device.Until("已经找到了", now => !now.Status.IsLookingForDevices);
        }
        await b.Until("知道有丙", now => now.Device("丙")?.Connection == SyncConnection.Offline);
        c.Engine.Rename(c.Id, "客厅 Mac");
        await b.Until("看到丙的新名字", now => now.Device("客厅 Mac") is not null);
        b.Engine.Remove(c.Id);
        await c.Until("得知自己被移除", now => !now.Status.IsConfigured && now.Status.Issues.SequenceEqual([SyncIssue.Removed]));
        await bench.UntilAsync("甲、乙换成同一把新钥匙", () => a.RecoveryCode == b.RecoveryCode);
        Assert.Equal(["乙"], a.Status.Devices.Select(device => device.Name));
    }

    /// <summary>每台设备只能发自己的复制，不能替别人发，否则转发就可能绕成圈。</summary>
    [Fact]
    public async Task ForgedCopiesAreIgnored()
    {
        using var bench = new SyncTestBench();
        var devices = await bench.SpaceAsync(["甲", "乙"]);
        var (a, b) = (devices[0], devices[1]);
        var key = SyncSpaceKey.FromRecoveryCode(a.RecoveryCode!);
        using var c = await SyncRawPeer.ConnectAsync(a.Endpoint, key);
        await c.SendAsync(new SyncHello(c.Identity.Id, 1, key.KeyId, SyncLinkPurpose.Main, "raw"), key);
        await c.SendAsync(new SyncInfo([new SyncDeviceRecord(c.Identity.Id, "丙", 1, SyncPlatform.Mac, c.Identity.PublicKey, 1, [], 0)], []), key);
        await a.Until("丙连上了", now => now.Device("丙") is { Connection: not SyncConnection.Offline });
        var now = SyncClock.WallMillis;
        // 同一条送来两次，也只算一次。
        foreach (var (device, text) in new[] { (b.Id, "冒充乙发的"), (c.Identity.Id, "丙自己复制的"), (c.Identity.Id, "丙自己复制的") })
        {
            var body = Encoding.UTF8.GetBytes(text);
            await c.SendAsync(new SyncClipMessage(new SyncClipEvent(
                new SyncTimestamp(now, 0, device), text, [new SyncRepresentation(SyncFormat.Text, body.Length)], new SyncClipSource()), body), key);
        }
        await a.ReceivedAsync("丙自己复制的");
        await Task.Delay(100);
        Assert.Equal(["丙自己复制的"], a.Now.Received.Select(clip => clip.Content.Text));
    }
}
