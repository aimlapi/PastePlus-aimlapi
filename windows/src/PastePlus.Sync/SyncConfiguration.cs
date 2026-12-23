namespace PastePlus.Sync;

public sealed record SyncConfiguration
{
    /// <summary>状态文件和收到的文件放在这里。</summary>
    public required string Directory { get; init; }
    public required ISyncSecretStore Secrets { get; init; }
    /// <summary>局域网自动发现。没有它也能靠地址直连。</summary>
    public ISyncDiscovery? Discovery { get; init; }
    public required string DeviceName { get; init; }
    /// <summary>用来识别「数据是从另一台电脑搬过来的」，例如系统安装编号的哈希。</summary>
    public required string Host { get; init; }
    public SyncPreferences Preferences { get; init; } = new();

    /// <summary>诊断日志。只写发生了什么和设备编号，不写内容、名字和密钥。</summary>
    public Action<string> Log { get; init; } = _ => { };

    /// <summary>清理收到的文件之前问一声：哪些还要留着，例如收藏了的。暂时说不准就返回 null。</summary>
    public Func<Task<IReadOnlyList<string>?>> FilesToKeep { get; init; } = () => Task.FromResult<IReadOnlyList<string>?>([]);

    internal ushort Port { get; init; } = SyncProtocol.DefaultPort;
    internal SyncTiming Timing { get; init; } = new();
    /// <summary>只在测试里打开：全部走本机回环，不监听真实网卡，也不广播。</summary>
    internal bool IsLoopbackOnly { get; init; }
    /// <summary>只在测试里打开：走本机回环时也用自动发现。</summary>
    internal bool DiscoversOnLoopback { get; init; }
    /// <summary>只在测试里关闭：不告诉其他设备自己的地址，让它们只能走指定的线路。</summary>
    internal bool SharesAddresses { get; init; } = true;
}

/// <summary>各种等待时间，单位都是秒。</summary>
internal sealed record SyncTiming
{
    public double Heartbeat { get; init; } = 20;
    public double Probe { get; init; } = 4;
    public double Handshake { get; init; } = 6;
    public double DialStagger { get; init; } = 0.15;
    public double Housekeeping { get; init; } = 5;
    /// <summary>断开不久的设备重试得勤一些，之后逐步放慢。</summary>
    public IReadOnlyList<(double Within, double Delay)> Retry { get; init; } = [(120, 5), (600, 15), (double.PositiveInfinity, 60)];
    public double BulkIdle { get; init; } = 60;
    public double PairingWindow { get; init; } = 300;
    public double ReceivedFiles { get; init; } = 7 * 24 * 3600;
}
