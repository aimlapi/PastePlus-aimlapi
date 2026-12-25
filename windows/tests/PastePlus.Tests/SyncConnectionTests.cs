using System.Security.Cryptography;
using PastePlus.Sync;

namespace PastePlus.Tests;

/// <summary>几台「设备」真实对连：断线、重连、同时拨号。</summary>
public class SyncConnectionTests
{
    [Fact]
    public async Task MissedCopyArrivesAfterReconnecting()
    {
        using var bench = new SyncTestBench();
        var (a, b, cable) = await bench.CabledPairAsync();
        cable.Cut();
        await a.Until("发现乙离线", now => now.Device("乙")?.IsConnected == false);
        await a.CopyAsync("第一条");
        var last = await a.CopyAsync("第二条");
        cable.Restore();
        await b.ReceivedAsync(last);
        Assert.Equal(["第二条"], b.Now.Received.Select(clip => clip.Content.Text));

        // 两边在断开期间各复制了一次：后复制的赢，两边一致。
        cable.Cut();
        await b.Until("发现甲离线", now => now.Device("甲")?.IsConnected == false);
        await a.CopyAsync("甲先复制");
        await Task.Delay(5);
        var newest = await b.CopyAsync("乙后复制");
        cable.Restore();
        await a.ReceivedAsync(newest);
        await bench.ConnectedAsync(a, b);
        await Task.Delay(100);
        Assert.Equal(newest, b.Now.Clipboard);
        Assert.Single(b.Now.Received);

        // 重新连接很多次，同一条也只送一次。
        for (var round = 0; round < 5; round++)
        {
            cable.Snap();
            await bench.ConnectedAsync(a, b);
        }
        Assert.Single(a.Now.Received);
    }

    /// <summary>只同步新内容：加入之前复制的，一条也不传给新设备。</summary>
    [Fact]
    public async Task NewDeviceGetsOnlyNewCopies()
    {
        using var bench = new SyncTestBench();
        // 先有两台在用，不然复制了也没有人可发，引擎不会留着内容。
        var pair = await bench.SpaceAsync(["甲", "乙"]);
        var (a, b, c) = (pair[0], pair[1], bench.Device("丙"));
        await b.ReceivedAsync(await a.CopyAsync("丙加入之前复制的"));
        await Task.Delay(1000);
        c.Engine.Start();
        c.Join(a, a.Endpoint);
        await bench.ConnectedAsync(a, b, c);
        // 补发走的是同一条连接，等两次新的复制都到了，要补的早该到了。
        await c.ReceivedAsync(await a.CopyAsync("加入之后的第一条"));
        await c.ReceivedAsync(await a.CopyAsync("加入之后的第二条"));
        Assert.Equal(["加入之后的第一条", "加入之后的第二条"], c.Now.Received.Select(clip => clip.Content.Text));
    }

    [Fact]
    public async Task SilentConnectionIsReplaced()
    {
        using var bench = new SyncTestBench();
        var (a, b, cable) = await bench.CabledPairAsync();
        // 拔掉网线那种断法：系统不会告诉任何一方。
        cable.Freeze();
        await b.Until("靠心跳发现断线", now => now.Device("甲")?.IsConnected == false);
        await a.Until("另一边也发现", now => now.Device("乙")?.IsConnected == false);
        cable.Restore();
        await bench.ConnectedAsync(a, b);
        await b.ReceivedAsync(await a.CopyAsync("恢复之后"));
    }

    /// <summary>旧的连接不通了，但网络是好的：先另拨一条换上，不用干等到确认断线。</summary>
    [Fact]
    public async Task QuietConnectionIsReplacedBeforeGivingUp()
    {
        using var bench = new SyncTestBench();
        var (a, b) = (Device("甲"), Device("乙"));
        await a.CreateSpaceAsync();
        var cable = bench.Cable(a.Endpoint);
        b.Join(a, cable.Endpoint);
        await bench.ConnectedAsync(a, b);
        await bench.SettledAsync(a, b);
        var before = bench.Count("connected #");
        cable.Freeze();
        await Task.Delay(1500);
        cable.Restore();
        await bench.UntilAsync("两边都换上新的连接", () => bench.Count("connected #") >= before + 2);
        await b.ReceivedAsync(await a.CopyAsync("换了连接之后"));

        SyncTestDevice Device(string name) => bench.Device(name, configuration => SyncTestBench.Isolated(configuration) with
        {
            Timing = configuration.Timing with { Probe = 60, Doubt = 0.5 },
        });
    }

    /// <summary>一块内容要传好几秒的慢线路：只要还在传，哪一边都不能当成断线，否则会断开重来，永远传不完。</summary>
    [Fact]
    public Task SlowLineIsNotMistakenForALostOne() => Task.WhenAll(
        SendOnSlowLineAsync(hasOwnLink: true, callerSends: true), SendOnSlowLineAsync(hasOwnLink: true, callerSends: false),
        SendOnSlowLineAsync(hasOwnLink: false, callerSends: true), SendOnSlowLineAsync(hasOwnLink: false, callerSends: false));

    /// <param name="hasOwnLink">走单独的连接；或者开不了那条连接，只能和小消息挤在一起。</param>
    /// <param name="callerSends">由拨号的一方发，或者由接听的一方发。</param>
    private static async Task SendOnSlowLineAsync(bool hasOwnLink, bool callerSends)
    {
        const int Speed = 56 << 10;
        using var bench = new SyncTestBench();
        var (host, caller) = (Device("甲"), Device("乙"));
        await host.CreateSpaceAsync();
        var cable = bench.Cable(host.Endpoint);
        cable.SlowDown(Speed);
        caller.Join(host, cable.Endpoint);
        await bench.ConnectedAsync(host, caller);
        await bench.SettledAsync(host, caller);
        if (!hasOwnLink) cable.SlowDown(Speed, redials: false);
        var closed = bench.Count("closed #");
        var file = Path.Combine(bench.NewFolder(), "截图.png");
        var content = RandomNumberGenerator.GetBytes(2 * SyncProtocol.ChunkSize + 5000);
        File.WriteAllBytes(file, content);
        var (from, to) = callerSends ? (caller, host) : (host, caller);
        await to.ReceivedAsync(await from.CopyFilesAsync(file), within: 30);
        Assert.Equal(content, File.ReadAllBytes(to.Now.Received[0].Content.Files[0]));
        Assert.Equal(closed, bench.Count("closed #"));

        SyncTestDevice Device(string name) => bench.Device(name, configuration => SyncTestBench.Isolated(configuration) with
        {
            // 都比传一块要用的时间短一点；再短的话，构建机器一忙就会误判。
            Timing = configuration.Timing with { BulkIdle = 4, Probe = 4, BulkPatience = hasOwnLink ? 15 : 0.1 },
        });
    }

    /// <summary>线路被大内容占满时，传消息的连接会很久没有回音。内容还在收，就不算离线，也不用另拨一条来抢线路。</summary>
    [Fact]
    public async Task BusyLineIsNotMistakenForALostOne()
    {
        using var bench = new SyncTestBench();
        var (host, caller) = (Device("甲"), Device("乙"));
        await host.CreateSpaceAsync();
        var cable = bench.Cable(host.Endpoint);
        cable.SlowDown(80 << 10);
        caller.Join(host, cable.Endpoint);
        await bench.ConnectedAsync(host, caller);
        await bench.SettledAsync(host, caller);
        var file = Path.Combine(bench.NewFolder(), "截图.png");
        File.WriteAllBytes(file, RandomNumberGenerator.GetBytes(2 * SyncProtocol.ChunkSize + 5000));
        var (before, carried) = (Changes(), cable.Carried);
        var fingerprint = await host.CopyFilesAsync(file);
        await bench.UntilAsync("开始传内容", () => cable.Carried > carried + 60_000);
        cable.FreezeOldest();
        await caller.ReceivedAsync(fingerprint);
        Assert.Equal(before, Changes());

        int Changes() => bench.Count("connected #") + bench.Count("closed #");
        SyncTestDevice Device(string name) => bench.Device(name, configuration => SyncTestBench.Isolated(configuration) with
        {
            Timing = configuration.Timing with { Doubt = 1.5, Probe = 3, BulkPatience = 15 },
        });
    }

    /// <summary>两台同时开机，互相拨通。两边要留下同一条，否则各自关掉对方留的那条，又得重来。</summary>
    [Fact]
    public async Task StartingTogetherKeepsOneConnection()
    {
        using var bench = new SyncTestBench();
        var pair = await bench.SpaceAsync(["早", "晚"], configuration => configuration with { Port = SyncTestDevice.FreePort() });
        for (var round = 1; round <= 5; round++)
        {
            foreach (var device in pair) device.Engine.Stop();
            var before = pair.Select(Connections).ToList();
            foreach (var device in pair) device.Engine.Start();
            await bench.UntilAsync($"第 {round} 次同时开机后连上", () => pair.Zip(before).All(item => Connections(item.First) > item.Second));
            await bench.SettledAsync(pair);
            Assert.All(pair.Zip(before), item => Assert.True(Connections(item.First) - item.Second <= 2, "连接换来换去"));
        }

        int Connections(SyncTestDevice device) => bench.Count($"{device.Name}  connected #");
    }

    [Fact]
    public async Task WakingTogetherKeepsOneConnection()
    {
        using var bench = new SyncTestBench();
        var devices = await bench.SpaceAsync(["甲", "乙", "丙"]);
        for (var round = 1; round <= 4; round++)
        {
            // 网络恢复、同时唤醒时，每一台都会立刻拨所有人。
            foreach (var device in devices) device.Engine.RefreshConnections();
            await Task.Delay(round * 30);
            await bench.ConnectedAsync(devices);
        }
        await bench.SettledAsync(devices);
        await Task.Delay(1000);
        Assert.All(devices, device => Assert.Equal(2, device.Engine.OpenLinkCount));
        await bench.ConnectedAsync(devices);
        var fingerprint = await devices[2].CopyAsync("稳定之后");
        foreach (var device in devices) await device.ReceivedAsync(fingerprint);
    }

    /// <summary>端口一直被别的程序占着时换一个；关掉同步又马上打开时要用回原来的端口。</summary>
    [Fact]
    public async Task OccupiedPortIsReplaced()
    {
        using var bench = new SyncTestBench();
        var occupied = bench.Cable(new SyncEndpoint("127.0.0.1", 1)).Endpoint.Port;
        var a = bench.Device("甲", configuration => configuration with { Port = occupied });
        var b = bench.Device("乙", configuration => configuration with { Port = SyncTestDevice.FreePort() });
        await a.CreateSpaceAsync();
        Assert.NotEqual(occupied, a.Status.Port);
        b.Join(a, a.Endpoint);
        await bench.ConnectedAsync(a, b);
        for (var round = 1; round <= 3; round++)
        {
            b.Engine.Stop();
            // 状态晚一步才读到，不等的话下面看到的可能还是关掉之前的端口。
            await b.Until("停止监听", now => now.Status.Port is null);
            b.Engine.Start();
            await b.Until("重新监听", now => now.Status.Port is not null);
            Assert.Equal(b.Configuration.Port, b.Status.Port);
            await bench.ConnectedAsync(a, b);
        }
    }

    /// <summary>更新 PastePlus 时，旧的还没完全退出，新的就启动了：等一会儿，仍然用原来的端口。</summary>
    [Fact]
    public async Task PortIsTakenBackOnceReleased()
    {
        using var bench = new SyncTestBench();
        var previous = bench.Cable(new SyncEndpoint("127.0.0.1", 1));
        var a = bench.Device("甲", configuration => configuration with { Port = previous.Endpoint.Port });
        a.Engine.Start();
        a.Engine.CreateSpace();
        await Task.Delay(400);
        Assert.Null(a.Status.Port);
        previous.Dispose();
        await a.Until("开始监听", now => now.Status.Port == previous.Endpoint.Port);
    }

    /// <summary>三台设备同时乱复制一通，停手后剪贴板一致，而且不再有任何自动发送。</summary>
    [Fact]
    public async Task BusyDevicesConverge()
    {
        using var bench = new SyncTestBench();
        var devices = await bench.SpaceAsync(["甲", "乙", "丙"]);
        await bench.SettledAsync(devices);
        await Task.WhenAll(devices.Select(async (device, index) =>
        {
            for (var step = 0; step < 35; step++)
            {
                await device.CopyAsync($"{index}-{step}-{new string('字', Random.Shared.Next(1, 3000))}");
                await Task.Delay(Random.Shared.Next(0, 12));
            }
        }));
        await bench.UntilAsync("三块剪贴板一致", () => devices.Select(device => device.Now.Clipboard).Distinct().Count() == 1);
        // 每条都到了每一台，没有重复也没有遗漏。
        await bench.UntilAsync("历史完整", () => devices.All(device => device.Now.Received.Count == 70));
        Assert.All(devices, device => Assert.Equal(70, device.Now.Received.Select(clip => clip.Id).Distinct().Count()));
        await Task.Delay(300);
        Assert.All(devices, device => Assert.Equal(70, device.Now.Received.Count));
    }
}
