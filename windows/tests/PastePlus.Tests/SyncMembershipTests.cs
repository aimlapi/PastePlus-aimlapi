using PastePlus.Sync;

namespace PastePlus.Tests;

/// <summary>几台「设备」真实对连：移除设备、换钥匙、退出、克隆的身份。</summary>
public class SyncMembershipTests
{
    private static bool IsExpelled(SyncTestDevice.Snapshot now, SyncIssue issue = SyncIssue.Removed) =>
        !now.Status.IsConfigured && now.Status.Issues.SequenceEqual([issue]);

    private static IEnumerable<string> Names(SyncTestDevice device) => device.Status.Devices.Select(other => other.Name);

    private static Task OfflineAsync(SyncTestDevice device, string other) =>
        device.Until($"{other}离线", now => now.Device(other)?.Connection == SyncConnection.Offline);

    [Fact]
    public async Task RemovedDeviceLosesAccess()
    {
        using var bench = new SyncTestBench();
        var devices = await bench.SpaceAsync(["甲", "乙", "丙"]);
        var (a, b, c) = (devices[0], devices[1], devices[2]);
        var oldCode = a.RecoveryCode!;
        a.Engine.Remove(c.Id);
        await c.Until("得知自己被移除", now => IsExpelled(now));
        Assert.Null(c.RecoveryCode);
        await bench.UntilAsync("甲、乙换成新钥匙", () => a.RecoveryCode == b.RecoveryCode && a.RecoveryCode != oldCode);
        await bench.ConnectedAsync(a, b);
        Assert.Equal(["乙"], Names(a));
        await b.Until("乙的名单也更新", _ => Names(b).SequenceEqual(["甲"]));
        await a.ReceivedAsync(await b.CopyAsync("只有两台能看到"));
        Assert.Empty(c.Now.Received);

        // 旧恢复码作废。
        c.Engine.JoinSpace(oldCode);
        c.Engine.Connect(a.Endpoint);
        await c.Until("提示恢复码已更换", now => IsExpelled(now, SyncIssue.OutdatedCode));
        // 用新恢复码可以重新加入。
        c.Join(a, a.Endpoint);
        await bench.ConnectedAsync(devices);
        await c.Until("提示消失", now => now.Status.Issues.Count == 0);
    }

    [Fact]
    public async Task OfflineDevicesLearnAboutRemoval()
    {
        using var bench = new SyncTestBench();
        var devices = await bench.SpaceAsync(["甲", "乙", "丙"]);
        var (a, b, c) = (devices[0], devices[1], devices[2]);
        var oldCode = a.RecoveryCode!;
        // 甲移除丙的时候，乙不在线。
        b.Engine.Stop();
        await OfflineAsync(a, "乙");
        c.Engine.Stop();
        await OfflineAsync(a, "丙");
        a.Engine.Remove(c.Id);
        await a.Until("名单更新", _ => Names(a).SequenceEqual(["乙"]));
        a.Engine.Stop();

        // 丙换了身份，拿旧恢复码找到还不知情的乙。这时乙无从分辨，但甲一回来就要把它请出去。
        await b.RestartAsync();
        var impostor = bench.Device("丙换了身份");
        impostor.Engine.JoinSpace(oldCode);
        impostor.Engine.Connect(b.Endpoint);
        await bench.ConnectedAsync(b, impostor);
        await a.RestartAsync();
        a.Engine.Connect(b.Endpoint);
        await bench.ConnectedAsync(a, b);
        await bench.UntilAsync("乙拿到新钥匙", () => b.RecoveryCode == a.RecoveryCode);
        await impostor.Until("被请出去", now => IsExpelled(now));
        Assert.Equal(["乙"], Names(a));
        Assert.Equal(["甲"], Names(b));

        // 丙一直不知道自己被移除，上线后马上得知。
        await c.RestartAsync();
        c.Engine.Connect(a.Endpoint);
        await c.Until("得知自己被移除", now => IsExpelled(now));
    }

    [Fact]
    public async Task ConcurrentRemovalsConverge()
    {
        using var bench = new SyncTestBench();
        var devices = await bench.SpaceAsync(["甲", "乙", "丙", "丁"]);
        var (a, b, c, d) = (devices[0], devices[1], devices[2], devices[3]);
        // 甲、乙互相看不见的时候，一个移除了丙，一个移除了丁。
        b.Engine.Stop();
        await OfflineAsync(a, "乙");
        a.Engine.Remove(c.Id);
        await a.Until("甲移除了丙", now => now.Status.Devices.Count == 2);
        a.Engine.Stop();
        d.Engine.Stop();
        await b.RestartAsync();
        b.Engine.Remove(d.Id);
        await b.Until("乙移除了丁", now => now.Status.Devices.Count == 2);
        await a.RestartAsync();
        a.Engine.Connect(b.Endpoint);
        await bench.UntilAsync("名单和钥匙都一致", () => Names(a).SequenceEqual(["乙"]) && Names(b).SequenceEqual(["甲"]) && a.RecoveryCode == b.RecoveryCode);
        await bench.ConnectedAsync(a, b);
        // 第三代钥匙可能已经发给了其中一方还信任着的设备，所以必须再换到第四代。
        Assert.True(bench.Count("changing key after epoch 3") > 0, "被移除的设备还拿着现在的钥匙");
        await b.ReceivedAsync(await a.CopyAsync("只剩两台"));
        await d.RestartAsync();
        d.Engine.Connect(a.Endpoint);
        await d.Until("丁也得知自己被移除", now => !now.Status.IsConfigured);
    }

    /// <summary>换过很多次钥匙以后，旧的只留最近几把：每次握手都要逐把试。</summary>
    [Fact]
    public async Task RetiredKeysAreLimited()
    {
        using var bench = new SyncTestBench();
        var devices = await bench.SpaceAsync(["甲", "乙"]);
        var (a, b) = (devices[0], devices[1]);
        a.Engine.Stop();
        var stored = Stored();
        var retired = Enumerable.Range(0, 20).Select(age => new SyncRetiredKey(SyncSpaceKey.Create().Seed, SyncClock.WallMillis - age * 1000)).ToList();
        a.Secrets.Write(SyncJson.Encode(stored with { Retired = retired }, SyncJson.Wire.SyncSecrets));
        await a.RestartAsync();
        a.Engine.Remove(b.Id);
        await a.Until("名单更新", now => now.Status.Devices.Count == 0);
        Assert.Equal([stored.Seed!, .. retired.Take(15).Select(key => key.Seed)], Stored().Retired.Select(key => key.Seed));
        // 刚换掉的那把还认得，乙才能得知自己被移除。
        b.Engine.Connect(a.Endpoint);
        await b.Until("得知自己被移除", now => IsExpelled(now));

        SyncSecrets Stored() => SyncJson.Decode(a.Secrets.Read(), SyncJson.Wire.SyncSecrets);
    }

    [Fact]
    public async Task LeavingForgetsEverything()
    {
        using var bench = new SyncTestBench();
        var devices = await bench.SpaceAsync(["甲", "乙"]);
        var (a, b) = (devices[0], devices[1]);
        var (oldId, code) = (b.Id, a.RecoveryCode!);
        b.Engine.LeaveSpace();
        await b.Until("已退出", now => now.Status is { IsConfigured: false, Devices.Count: 0, Issues.Count: 0 });
        await a.Until("名单里没有它了", now => now.Status.Devices.Count == 0 && now.Notices.Contains(new SyncEvent.Notice(SyncNoticeKind.DeviceLeft, "乙")));
        // 主动退出不需要换钥匙。
        Assert.Equal(code, a.RecoveryCode);
        Assert.Null(b.RecoveryCode);
        b.Join(a, a.Endpoint);
        await bench.ConnectedAsync(devices);
        Assert.NotEqual(oldId, b.Id);
        await a.Until("提示加入", now => now.Notices.Contains(new SyncEvent.Notice(SyncNoticeKind.DeviceJoined, "乙")));
    }

    [Fact]
    public async Task ClonedIdentityIsReplaced()
    {
        using var bench = new SyncTestBench();
        var devices = await bench.SpaceAsync(["甲", "乙"]);
        var (a, b) = (devices[0], devices[1]);
        await bench.UntilAsync("名单已经存盘", () => a.HasSaved("乙"));
        // 整个用户目录连同密钥被搬到了另一台电脑。
        var moved = bench.Device("迁移到新电脑", configuration => configuration with { Host = "另一台电脑" }, copyOf: a);
        // 虚拟机快照之类，连系统编号都一样。
        var clone = bench.Device("克隆", copyOf: a);
        await moved.StartAsync();
        await bench.ConnectedAsync(a, b, moved);
        Assert.Equal("迁移到新电脑", moved.Status.DeviceName);
        await clone.StartAsync();
        clone.Engine.Connect(a.Endpoint);
        await bench.ConnectedAsync(a, b, moved, clone);
        Assert.Equal(4, new[] { a, b, moved, clone }.Select(device => device.Id).Distinct().Count());
    }

    /// <summary>系统一时存不了钥匙：照常同步，告诉用户，并一直重试到存好为止。</summary>
    [Fact]
    public async Task KeysThatCannotBeSavedAreRetried()
    {
        using var bench = new SyncTestBench();
        var (a, b, c) = (bench.Device("甲"), bench.Device("乙"), bench.Device("丙"));
        a.Secrets.IsReadOnly = true;
        await a.CreateSpaceAsync();
        await a.Until("提示没有存好", IsUnsaved);
        b.Join(a, a.Endpoint);
        c.Join(a, a.Endpoint);
        await bench.ConnectedAsync(a, b, c);
        a.Secrets.IsReadOnly = false;
        await a.Until("存好以后提示消失", now => now.Status.Issues.Count == 0);
        await a.RestartAsync();
        await bench.ConnectedAsync(a, b, c);

        // 换钥匙时乙存不进去。它重启后手里还是旧钥匙，要能重新领到新的。
        await bench.UntilAsync("乙记下了甲的新地址", () => b.HasSaved($"{a.Status.Port}"));
        b.Secrets.IsReadOnly = true;
        a.Engine.Remove(c.Id);
        await bench.UntilAsync("乙换成新钥匙", () => Names(b).SequenceEqual(["甲"]) && b.RecoveryCode == a.RecoveryCode);
        await b.Until("提示没有存好", IsUnsaved);
        await b.RestartAsync();
        await bench.UntilAsync("乙重新领到新钥匙", () => b.RecoveryCode == a.RecoveryCode);
        await bench.ConnectedAsync(a, b);

        // 退出同步也要存进去，否则重启后又回来了。
        b.Engine.LeaveSpace();
        await b.Until("退出了，但没有存好", now => !now.Status.IsConfigured && IsUnsaved(now));
        b.Secrets.IsReadOnly = false;
        await b.Until("存好以后提示消失", now => now.Status.Issues.Count == 0);
        await b.RestartAsync();
        Assert.False(b.Status.IsConfigured);

        static bool IsUnsaved(SyncTestDevice.Snapshot now) => now.Status.Issues.SequenceEqual([SyncIssue.CannotSave]);
    }

    [Fact]
    public async Task SendingAndReceivingCanBeTurnedOff()
    {
        using var bench = new SyncTestBench();
        var devices = await bench.SpaceAsync(["甲", "乙"]);
        var (a, b) = (devices[0], devices[1]);
        a.Engine.Update(new SyncPreferences(Sends: false));
        await a.CopyAsync("不该发出去");
        b.Engine.Update(new SyncPreferences(Receives: false));
        a.Engine.Update(new SyncPreferences());
        await a.CopyAsync("乙不接收");
        await bench.UntilAsync("乙看到了，但是没有接收", () => bench.Count("receiving is off") > 0);
        await a.ReceivedAsync(await b.CopyAsync("乙仍然可以发送"));
        b.Engine.Update(new SyncPreferences());
        await b.ReceivedAsync(await a.CopyAsync("恢复之后"));
        Assert.Equal(["恢复之后"], b.Now.Received.Select(clip => clip.Content.Text));

        // 关闭以后其他设备立刻知道；再打开自动连回来。
        b.Engine.Stop();
        await OfflineAsync(a, "乙");
        b.Engine.Start();
        await bench.ConnectedAsync(devices);
    }
}
