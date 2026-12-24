using PastePlus.Sync;

namespace PastePlus.Tests;

/// <summary>设备列表里显示的颜色和连接状态，与 mac 的 SyncEngineTests 一致。</summary>
public sealed class SyncDeviceStatusTests : IDisposable
{
    private readonly SyncTestBench _bench = new();

    public void Dispose() => _bench.Dispose();

    [Fact]
    public async Task DevicesAgreeOnColors()
    {
        var devices = await _bench.SpaceAsync(["甲", "乙", "丙"]);
        var ids = devices.Select(device => device.Id).ToArray();
        // 乙和丙同时加入，各自挑颜色，不能挑到同一种。
        await _bench.UntilAsync("各分到一种颜色，大家看到的一样", () =>
        {
            var seen = devices.Select(device => Colors(device.Status).ToArray()).ToArray();
            return seen.All(colors => colors.SequenceEqual(seen[0])) && seen[0].Distinct().Count() == 3;
        });
        var first = devices[0].Status.DeviceColor;
        // 在甲上给丙换，丙自己也跟着换；编号不像话的，也落在可选的范围里。
        devices[0].Engine.SetColor(ids[2], 5);
        foreach (var device in devices) await device.Until("看到丙的新颜色", now => Colors(now.Status).Last() == 5);
        devices[1].Engine.SetColor(ids[1], -1);
        await ExpectColorsAsync([first, 6, 5], "看到新颜色");

        // 移除甲以后，剩下的不会跟着换颜色。
        devices[1].Engine.Remove(ids[0]);
        foreach (var device in devices.Skip(1))
        {
            await device.Until("甲不在名单里", now => now.Status.Devices.Count == 1);
            Assert.Equal([6, 5], Colors(device.Status).Skip(1));
        }
        await devices[2].RestartAsync();
        Assert.Equal(5, devices[2].Status.DeviceColor);

        IEnumerable<int?> Colors(SyncStatus status) =>
            ids.Select(id => id == status.DeviceId ? status.DeviceColor : status.Devices.FirstOrDefault(device => device.Id == id)?.Color);

        async Task ExpectColorsAsync(int?[] wanted, string what)
        {
            foreach (var device in devices) await device.Until(what, now => Colors(now.Status).SequenceEqual(wanted));
        }
    }

    [Fact]
    public async Task ConnectionStatesAreAccurate()
    {
        var (a, b, cable) = await _bench.CabledPairAsync(configuration => configuration with { Timing = configuration.Timing with { Reconnecting = 1 } });
        var lost = SyncClock.Now;
        cable.Cut();
        await b.Until("先说正在连接", now => now.Device("甲")?.Connection == SyncConnection.Connecting);
        await b.Until("连不回来才说离线", now => now.Device("甲")?.Connection == SyncConnection.Offline);
        Assert.True(SyncClock.Now - lost >= 1);
        cable.Restore();
        await _bench.ConnectedAsync(a, b);

        // 主动退出的会告诉对方，不用等。
        a.Engine.Stop();
        await b.Until("知道甲退出了", now => now.Device("甲")?.Connection == SyncConnection.Stopped);
        Assert.Equal(SyncConnection.Offline, a.Now.Device("乙")?.Connection);
    }
}
