using System.Security.Cryptography;
using PastePlus.Sync;

namespace PastePlus.Tests;

/// <summary>指定发给一台设备：只有它收到，两边都知道进度和结果，断线续传，哪一边都能取消。</summary>
public class SyncDeliveryTests
{
    private const int Megabyte = 1 << 20;

    private static SyncClipContent Text(string text) => new() { Kind = SyncClipKind.Text, Text = text };

    private static (SyncClipContent Content, byte[] Data) Random(SyncTestBench bench, string name, int size)
    {
        var path = Path.Combine(bench.NewFolder(), name);
        var data = RandomNumberGenerator.GetBytes(size);
        File.WriteAllBytes(path, data);
        return (new SyncClipContent { Kind = SyncClipKind.Files, Files = [path] }, data);
    }

    private static Task DeliveredAsync(SyncTestDevice device, Guid token) =>
        device.Until("对方收全", now => now.Deliveries.LastOrDefault(item => item.Id == token)?.Phase == SyncDeliveryPhase.Delivered);

    [Fact]
    public async Task OnlyTheChosenDeviceReceives()
    {
        using var bench = new SyncTestBench();
        var devices = await bench.SpaceAsync(["甲", "乙", "丙"]);
        var (a, b, c) = (devices[0], devices[1], devices[2]);
        var shared = await a.CopyAsync("大家都有的");
        await b.ReceivedAsync(shared);
        await c.ReceivedAsync(shared);
        // 就算关着「发送」，用户自己指定的照样发。
        a.Engine.Update(new SyncPreferences(Sends: false));
        var old = Text("以前复制的一段话");
        await DeliveredAsync(a, a.Deliver(old, b));
        await b.ReceivedAsync(SyncFingerprint.Text(old.Text!));
        Assert.Equal((old.Text, true, "测试应用"), (b.Now.Received[^1].Content.Text, b.Now.Received[^1].IsDirect, b.Now.Received[^1].Origin.Application));
        Assert.Equal(shared, a.Now.Clipboard);
        a.Engine.Update(new SyncPreferences());

        // 别的工具把它从乙搬回甲：不能当成新的复制再发给所有人。
        Assert.False((await a.CaptureAsync(old, SyncPresence.Away, after: 5)).Publication.IsSent);
        // 之后不管谁复制，三台又都一样。
        var next = await c.CopyAsync("新的一份");
        await a.ReceivedAsync(next);
        await b.ReceivedAsync(next);
        Assert.Equal(["大家都有的"], c.Now.Received.Select(clip => clip.Content.Text!));

        // 一次发好几份，按顺序到。
        string[] several = ["第 1 份", "第 2 份", "第 3 份", "第 4 份", "第 5 份"];
        foreach (var token in several.Select(text => a.Deliver(Text(text), b)).ToList()) await DeliveredAsync(a, token);
        await b.ReceivedAsync(SyncFingerprint.Text(several[^1]));
        Assert.Equal(several, b.Now.Received.TakeLast(5).Select(clip => clip.Content.Text!));
    }

    [Fact]
    public async Task LargeDeliveryReportsProgress()
    {
        using var bench = new SyncTestBench();
        var devices = await bench.SpaceAsync(["甲", "乙"], configuration => configuration with { Preferences = new SyncPreferences(AutomaticLimit: Megabyte) });
        var (a, b) = (devices[0], devices[1]);
        var (clip, data) = Random(bench, "大文件.bin", 40 * Megabyte);
        await a.CopyAsync(clip);
        await b.Until("先问要不要接收", now => now.Offers.Count == 1);
        var token = a.Deliver(clip, b);
        await DeliveredAsync(a, token);
        await b.Until("收到文件，不用再问了", now => now.Received.Count == 1 && now.Withdrawn.SequenceEqual([now.Offers[0].Id]));
        Assert.Equal(data, File.ReadAllBytes(b.Now.Received[0].Content.Files[0]));
        var steps = a.Now.Deliveries.Where(item => item.Id == token).Select(item => item.Completed).ToList();
        Assert.Equal(steps.Order(), steps);
        Assert.Equal(data.Length, steps[^1]);
        Assert.All(b.Now.Transfers, transfer => Assert.True(transfer.IsDirect));
    }

    [Fact]
    public async Task InterruptedDeliveryContinues()
    {
        using var bench = new SyncTestBench();
        var (a, b, cable) = await bench.CabledPairAsync();
        await bench.SettledAsync(a, b);
        cable.SlowDown(4 * Megabyte);
        var (clip, data) = Random(bench, "影片.bin", 12 * Megabyte);
        var token = a.Deliver(clip, b);
        await a.Until("看到进度", now => now.Deliveries.LastOrDefault()?.Completed > Megabyte);
        cable.Cut();
        await a.Until("等对方回来", now => now.Deliveries[^1].Phase == SyncDeliveryPhase.Waiting);
        var before = a.Now.Deliveries[^1].Completed;
        cable.Restore();
        await a.Until("接着传", now => now.Deliveries[^1].Phase == SyncDeliveryPhase.Running && now.Deliveries[^1].Completed >= before);
        await DeliveredAsync(a, token);
        await b.Until("收到文件", now => now.Received.Count == 1);
        Assert.Equal(data, File.ReadAllBytes(b.Now.Received[0].Content.Files[0]));
        Assert.True(cable.Carried < data.Length * 3L / 2, "不能从头再传一遍");
    }

    [Fact]
    public async Task EitherSideCanCancel()
    {
        using var bench = new SyncTestBench();
        var (a, b, cable) = await bench.CabledPairAsync();
        await bench.SettledAsync(a, b);
        cable.SlowDown(2 * Megabyte);

        a.Engine.CancelDelivery(await StartAsync("发的人取消.bin"));
        await a.Until("取消了", now => now.Deliveries[^1].Phase == SyncDeliveryPhase.Cancelled);
        await b.Until("对方也停下", now => now.Transfers[^1].Phase == SyncTransferPhase.Cancelled);

        var token = await StartAsync("收的人取消.bin");
        b.Engine.CancelTransfer(b.Now.Transfers[^1].Id);
        await a.Until("得知对方不要", now => now.Deliveries[^1] is { Phase: SyncDeliveryPhase.CancelledByPeer } last && last.Id == token);

        token = await StartAsync("断线时取消.bin");
        cable.Cut();
        await a.Until("断开了", now => now.Deliveries[^1].Phase == SyncDeliveryPhase.Waiting);
        await b.Until("断开了", now => now.Transfers[^1].Phase == SyncTransferPhase.Waiting);
        a.Engine.CancelDelivery(token);
        await a.Until("取消了", now => now.Deliveries[^1].Phase == SyncDeliveryPhase.Cancelled);
        cable.Restore();
        await b.Until("连上后得知取消", now => now.Transfers[^1].Phase == SyncTransferPhase.Cancelled);
        Assert.Empty(b.Now.Received);

        async Task<Guid> StartAsync(string name)
        {
            var before = b.Now.Transfers.Count;
            var started = a.Deliver(Random(bench, name, 30 * Megabyte).Content, b);
            await b.Until("开始收", now => now.Transfers.Count > before && now.Transfers[^1] is { Phase: SyncTransferPhase.Running, Completed: > 0 });
            return started;
        }
    }

    [Fact]
    public async Task UnwillingOrMissingDevicesAreReported()
    {
        using var bench = new SyncTestBench();
        var devices = await bench.SpaceAsync(["甲", "乙"]);
        var (a, b) = (devices[0], devices[1]);
        await a.Until("可以发", now => now.Device("乙")!.TakesDeliveries);
        b.Engine.Update(new SyncPreferences(Receives: false));
        await a.Until("看得出它关了接收", now => now.Device("乙")!.Direct == SyncDirectSupport.Off);
        a.Deliver(Text("请收下"), b);
        await a.Until("被婉拒", now => now.Deliveries.LastOrDefault()?.Phase == SyncDeliveryPhase.Declined);
        b.Engine.Update(new SyncPreferences());
        await a.Until("又可以发了", now => now.Device("乙")!.TakesDeliveries);

        // 原文件已经不在：对方收不到内容，发送的人要知道原因。
        a.Deliver(Random(bench, "会消失.bin", 2 * Megabyte).Content, b, prepared: clip => File.Delete(clip.Content.Files[0]));
        await a.Until("说明原因", now => now.Deliveries[^1] is { Phase: SyncDeliveryPhase.Failed, Failure: SyncError.SourceUnavailable });

        b.Engine.Stop();
        await a.Until("离线", now => !now.Device("乙")!.TakesDeliveries);
        a.Deliver(Text("请收下"), b);
        await a.Until("马上报告", now => now.Deliveries[^1] is { Phase: SyncDeliveryPhase.Failed, Failure: SyncError.Closed });
        Assert.Empty(b.Now.Received);
    }

    [Fact]
    public async Task DeliveryJoinsTheRunningTransfer()
    {
        using var bench = new SyncTestBench();
        var (a, b, cable) = await bench.CabledPairAsync();
        await bench.SettledAsync(a, b);
        cable.SlowDown(4 * Megabyte);
        var (clip, data) = Random(bench, "正在同步.bin", 8 * Megabyte);
        await a.CopyAsync(clip);
        await b.Until("自动同步已经开始", now => now.Transfers.LastOrDefault()?.Completed > 0);
        var token = a.Deliver(clip, b);
        await b.Until("算作指定发来的", now => now.Transfers[^1].IsDirect);
        var newer = await b.CopyAsync("乙自己又复制了一段");
        await DeliveredAsync(a, token);
        await b.Until("收到一份", now => now.Received.Count == 1);
        Assert.True(b.Now.Received[0].IsDirect);
        Assert.Equal(newer, b.Now.Clipboard);
        Assert.True(cable.Carried < data.Length * 3L / 2, "同一份内容不传两遍");
    }
}
