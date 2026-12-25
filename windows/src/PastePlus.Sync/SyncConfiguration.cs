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

    /// <summary>接收之前问一声：剪贴板上是不是已经有这份内容了。参数是内容指纹。不能抛异常。</summary>
    public Func<string, Task<bool>> IsOnClipboard { get; init; } = _ => Task.FromResult(false);

    internal ushort Port { get; init; } = SyncProtocol.DefaultPort;
    internal SyncTiming Timing { get; init; } = new();
    /// <summary>只在测试里打开：全部走本机回环，不监听真实网卡，也不广播。</summary>
    internal bool IsLoopbackOnly { get; init; }
    /// <summary>只在测试里打开：走本机回环时也用自动发现。</summary>
    internal bool DiscoversOnLoopback { get; init; }
    /// <summary>只在测试里关闭：不告诉其他设备自己的地址，让它们只能走指定的线路。</summary>
    internal bool SharesAddresses { get; init; } = true;
    /// <summary>只在测试里指定：多大以内的内容随事件一起发。平时看线路决定。</summary>
    internal int? InlineBudget { get; init; }
}

/// <summary>各种等待时间，单位都是秒。</summary>
internal sealed record SyncTiming
{
    public double Heartbeat { get; init; } = 20;
    /// <summary>问过对方以后，最多等多久。走组网工具的中转时，丢几个包就会晚好几秒。</summary>
    public double Probe { get; init; } = 15;
    /// <summary>等了这么久还没有回音，就先另拨一条备用，旧的继续等。</summary>
    public double Doubt { get; init; } = 3;
    public double Handshake { get; init; } = 15;
    public double DialStagger { get; init; } = 0.15;
    public double Housekeeping { get; init; } = 5;
    /// <summary>断开不久的设备重试得勤一些，之后逐步放慢。</summary>
    public IReadOnlyList<(double Within, double Delay)> Retry { get; init; } = [(20, 1.5), (120, 5), (600, 15), (double.PositiveInfinity, 60)];
    /// <summary>断开以后这么久还没连回来，就不再说「正在连接」，改说「离线」。</summary>
    public double Reconnecting { get; init; } = 20;
    /// <summary>用户正看着设备列表时，隔多久问一次对方还在不在。</summary>
    public double WatchedHeartbeat { get; init; } = 5;
    public double BulkIdle { get; init; } = 60;
    /// <summary>等专门传大内容的连接，最多等多久。</summary>
    public double BulkPatience { get; init; } = 5;
    /// <summary>传到一半对方离线了，最多等它多久。</summary>
    public double TransferPatience { get; init; } = SyncEngine.ContentLifetime;
    public double PairingWindow { get; init; } = 300;
    public double ReceivedFiles { get; init; } = 7 * 24 * 3600;
}
