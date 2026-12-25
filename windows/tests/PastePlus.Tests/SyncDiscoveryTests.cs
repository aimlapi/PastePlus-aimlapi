using System.Net;
using System.Net.Sockets;
using PastePlus.Sync;

namespace PastePlus.Tests;

/// <summary>不告诉设备对方的地址，只靠自动发现找到彼此。</summary>
public class SyncDiscoveryTests
{
    /// <summary>
    /// 假的局域网，照 Windows 的脾气来：只通知新出现的名字，不通知谁离开了，也听得到自己的广播。
    /// </summary>
    private sealed class Air
    {
        private readonly Lock _lock = new();
        private readonly Dictionary<string, SyncService> _services = [];
        private readonly List<Radio> _radios = [];
        private int _count;

        private bool _isSilent;

        /// <summary>到现在为止出现过多少个名字。</summary>
        public int Count => Volatile.Read(ref _count);

        /// <summary>谁也听不见谁，例如路由器拦下了组播。恢复之后马上听得见。</summary>
        public bool IsSilent
        {
            set
            {
                lock (_lock)
                {
                    _isSilent = value;
                    foreach (var radio in _radios) radio.Tell();
                }
            }
        }

        /// <param name="canHear">关掉以后只广播，发现不了别人。</param>
        public SyncTestDevice Device(SyncTestBench bench, string name, bool canHear = true) =>
            bench.Device(name, configuration => SyncTestBench.Isolated(configuration) with
            {
                Discovery = new Radio(this, canHear),
                DiscoversOnLoopback = true,
            });

        private sealed class Radio(Air air, bool canHear) : ISyncDiscovery
        {
            private readonly Dictionary<string, SyncService> _heard = [];
            private Action<IReadOnlyList<SyncService>>? _onChange;
            private string? _name;

            public void Advertise(string name, ushort port, IReadOnlyDictionary<string, string> text)
            {
                lock (air._lock)
                {
                    StopAdvertising();
                    var service = new SyncService(name, text, [new SyncEndpoint("127.0.0.1", port)]);
                    // 名字已经有人用就会抛异常：同一个名字的内容不能变。
                    air._services.Add(_name = name, service);
                    air._count++;
                    foreach (var radio in air._radios)
                    {
                        radio._heard[name] = service;
                        radio.Tell();
                    }
                }
            }

            public void StopAdvertising()
            {
                lock (air._lock)
                {
                    if (_name is not null) air._services.Remove(_name);
                    _name = null;
                }
            }

            public void Browse(Action<IReadOnlyList<SyncService>> onChange)
            {
                lock (air._lock)
                {
                    _onChange = onChange;
                    foreach (var (name, service) in air._services) _heard[name] = service;
                    air._radios.Add(this);
                    Tell();
                }
            }

            public void StopBrowsing()
            {
                lock (air._lock)
                {
                    air._radios.Remove(this);
                    _heard.Clear();
                }
            }

            public void Confirm()
            {
                lock (air._lock)
                {
                    foreach (var name in _heard.Keys.Where(name => !air._services.ContainsKey(name)).ToList()) _heard.Remove(name);
                    Tell();
                }
            }

            public void Tell()
            {
                if (canHear && !air._isSilent) _onChange?.Invoke([.. _heard.Values]);
            }
        }
    }

    [Fact]
    public async Task DevicesFindEachOther()
    {
        using var bench = new SyncTestBench();
        var air = new Air();
        var (a, b) = (air.Device(bench, "甲"), air.Device(bench, "乙"));
        await a.CreateSpaceAsync();
        await b.StartAsync();
        b.Engine.JoinSpace(a.RecoveryCode!);
        await bench.ConnectedAsync(a, b);

        // 重启后换了端口，旧地址不能用了。
        await a.RestartAsync();
        await bench.ConnectedAsync(a, b);
        await b.RestartAsync();
        await bench.ConnectedAsync(a, b);
    }

    [Fact]
    public async Task NearbyListFollowsThePairingWindow()
    {
        using var bench = new SyncTestBench();
        var air = new Air();
        var (host, joiner) = (air.Device(bench, "主人"), air.Device(bench, "加入方"));
        await host.CreateSpaceAsync();
        await joiner.StartAsync();
        joiner.Engine.BrowseForNearbyDevices(true);
        for (var time = 0; time < 2; time++)
        {
            host.Engine.OpenPairingWindow();
            await joiner.Until("看到等待配对的设备", now => now.Nearby is [{ Name: "主人" }]);
            Assert.Equal(SyncPlatform.Windows, joiner.Now.Nearby[0].Platform);
            host.Engine.CancelPairing();
            await joiner.Until("关掉窗口就看不到了", now => now.Nearby is []);
        }

        host.Engine.OpenPairingWindow();
        await joiner.Until("看到等待配对的设备", now => now.Nearby is [{ Name: "主人" }]);
        joiner.Engine.PairWithNearby(joiner.Now.Nearby[0].Id);
        await bench.UntilAsync("两边都显示数字", () => host.Now.Pairing is SyncPairingState.Verifying && joiner.Now.Pairing is SyncPairingState.Verifying);
        joiner.Engine.ConfirmPairing(matches: true);
        host.Engine.ConfirmPairing(matches: true);
        await bench.ConnectedAsync(host, joiner);
        await joiner.Until("配对完就看不到了", now => now.Nearby is []);
    }

    /// <summary>换了网络之后，正在拨的旧地址要等几秒才超时，新发现的地址不能排在它后面。</summary>
    [Fact]
    public async Task NewAddressIsDialledAtOnce()
    {
        using var bench = new SyncTestBench();
        var air = new Air { IsSilent = true };
        var (a, b) = (air.Device(bench, "甲", canHear: false), air.Device(bench, "乙"));
        await a.CreateSpaceAsync();
        var cable = bench.Cable(a.Endpoint);
        b.Join(a, cable.Endpoint);
        await bench.ConnectedAsync(a, b);

        // 乙记住的地址现在能连上，但没有人回话。
        cable.Dispose();
        using var hole = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp);
        hole.Bind(new IPEndPoint(IPAddress.Loopback, cable.Endpoint.Port));
        hole.Listen();
        using var stuck = await hole.AcceptAsync();
        Assert.False(b.IsConnectedTo(a));
        air.IsSilent = false;
        await bench.UntilAsync("马上改拨新地址", () => b.IsConnectedTo(a), within: 3);
    }

    /// <summary>名字只跟着内容变，也不会把自己换下来的旧名字当成别的设备。</summary>
    [Fact]
    public async Task NameChangesOnlyWithTheContent()
    {
        using var bench = new SyncTestBench();
        var air = new Air();
        var device = air.Device(bench, "甲");
        await device.CreateSpaceAsync();
        await bench.UntilAsync("开始广播", () => air.Count == 1);
        for (var time = 1; time <= 3; time++)
        {
            device.Engine.OpenPairingWindow();
            device.Engine.OpenPairingWindow();
            await bench.UntilAsync("换名字", () => air.Count >= 2 * time);
            device.Engine.CancelPairing();
            await bench.UntilAsync("换名字", () => air.Count >= 2 * time + 1);
            // 平时不广播设备名，改名不影响广播。
            device.Engine.Rename(device.Id, $"第 {time} 个名字");
        }
        await Task.Delay(300);
        Assert.Equal(7, air.Count);

        // 唤醒之后重新开始广播。
        device.Engine.RefreshConnections();
        await bench.UntilAsync("重新广播", () => air.Count == 8);
        Assert.Equal(0, device.Engine.TotalLinkCount);
    }
}
