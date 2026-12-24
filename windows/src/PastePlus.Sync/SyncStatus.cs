namespace PastePlus.Sync;

/// <param name="Sends">本机的复制是否发给其他设备。</param>
/// <param name="Receives">是否接收其他设备的复制。</param>
/// <param name="AutomaticLimit">不超过这个大小的内容自动接收，更大的要用户点一下。</param>
public sealed record SyncPreferences(bool Sends = true, bool Receives = true, long AutomaticLimit = 50L << 20);

public enum SyncConnection
{
    Offline,
    /// <summary>那台设备说过它要停了：退出了应用，或者关了同步。</summary>
    Stopped,
    /// <summary>刚断开不久，正在重新连；或者刚才还连着，现在问它没有回音。</summary>
    Connecting,
    Lan,
    Tailscale,
    /// <summary>连着，但说不准走的是哪种网络，例如别的组网工具。</summary>
    Other,
}

/// <summary>能不能指定发给一台设备。</summary>
public enum SyncDirectSupport
{
    /// <summary>还没有连上，不知道。</summary>
    Unknown,
    Ready,
    /// <summary>那台设备关了接收。</summary>
    Off,
    /// <summary>那台设备的版本太旧，不认识。</summary>
    Outdated,
}

/// <param name="Color">颜色的编号。没有选过的，是自动分到的那一种。</param>
public sealed record SyncDeviceStatus(
    string Id, string Name, int Color, SyncPlatform Platform, SyncConnection Connection, DateTimeOffset? LastSeen,
    SyncDirectSupport Direct = SyncDirectSupport.Unknown)
{
    /// <summary>现在就能指定发给它。</summary>
    public bool TakesDeliveries => IsConnected && Direct == SyncDirectSupport.Ready;

    public bool IsConnected => Connection is SyncConnection.Lan or SyncConnection.Tailscale or SyncConnection.Other;
}

/// <summary>需要用户处理的问题，一直显示到解决为止。</summary>
public enum SyncIssue
{
    /// <summary>本机被其他设备移出了同步。</summary>
    Removed,
    /// <summary>输入的恢复码已经更换。</summary>
    OutdatedCode,
    CannotListen,
    /// <summary>名单或钥匙存不进磁盘。这次运行期间照常同步，并且一直在重试。</summary>
    CannotSave,
}

/// <param name="IsLookingForDevices">用恢复码加入后，还没有连上过任何设备。</param>
/// <param name="Addresses">其他设备手动添加本机时可以输入的地址。</param>
public sealed record SyncStatus(
    bool IsConfigured,
    bool IsRunning,
    bool IsLookingForDevices,
    string DeviceId,
    string DeviceName,
    int DeviceColor,
    IReadOnlyList<SyncDeviceStatus> Devices,
    IReadOnlyList<SyncIssue> Issues,
    int? Port,
    IReadOnlyList<string> Addresses)
{
    public static readonly SyncStatus Empty = new(false, false, false, "", "", 0, [], [], null, []);

    /// <summary>记录类型默认按引用比较列表，这里要比较内容，没有变化就不通知界面。</summary>
    public bool Equals(SyncStatus? other) => other is not null
        && (IsConfigured, IsRunning, IsLookingForDevices, DeviceId, DeviceName, DeviceColor, Port)
            == (other.IsConfigured, other.IsRunning, other.IsLookingForDevices, other.DeviceId, other.DeviceName, other.DeviceColor, other.Port)
        && Devices.SequenceEqual(other.Devices) && Issues.SequenceEqual(other.Issues) && Addresses.SequenceEqual(other.Addresses);

    public override int GetHashCode() => HashCode.Combine(DeviceId, IsConfigured, IsRunning, Devices.Count);
}

public enum SyncNoticeKind
{
    DeviceJoined,
    DeviceLeft,
    /// <summary>远程桌面、虚拟机之类的工具也在搬运剪贴板。</summary>
    AnotherToolIsCarrying,
    SendingPaused,
    PeerNeedsUpgrade,
}

/// <summary>收到的内容的概要，用在提示和卡片里。</summary>
/// <param name="Names">最外层的前几个文件名。</param>
/// <param name="Count">最外层一共有几项。</param>
public sealed record SyncClipSummary(SyncClipKind Kind, long Size, IReadOnlyList<string> Names, int Count);

public enum SyncTransferPhase
{
    Running,
    /// <summary>对方不在线，连上后继续。</summary>
    Waiting,
    Finished,
    Cancelled,
    Failed,
}

/// <param name="BytesPerSecond">最近的速度。刚开始、或者没在传的时候说不准，是 null。</param>
/// <param name="Failure">失败的原因，只在 <see cref="SyncTransferPhase.Failed"/> 时有。</param>
/// <param name="IsRequested">由用户点了「接收」。</param>
/// <param name="IsDirect">另一台设备上的人指定发到这里来的。</param>
public sealed record SyncTransferStatus(
    SyncTimestamp Id, SyncClipOrigin Origin, SyncClipSummary Summary, long Completed, long? BytesPerSecond,
    SyncTransferPhase Phase, SyncError? Failure, bool IsRequested, bool IsDirect = false);

public enum SyncDeliveryPhase
{
    Running,
    /// <summary>对方刚断开，连上后继续。</summary>
    Waiting,
    /// <summary>对方已经收全。</summary>
    Delivered,
    /// <summary>对方关了接收。</summary>
    Declined,
    Cancelled,
    CancelledByPeer,
    Failed,
}

/// <summary>指定发给一台设备的内容，现在怎么样了。</summary>
/// <param name="Id">发送时由界面层给的编号。</param>
/// <param name="Total">要另外传的字节数。很小的内容一次就到，是 0。</param>
/// <param name="Failure">
/// 只在 <see cref="SyncDeliveryPhase.Failed"/> 时有。<see cref="SyncError.Closed"/> 是对方不在线，
/// <see cref="SyncError.SourceUnavailable"/> 是原文件变了或不在了。
/// </param>
public sealed record SyncDeliveryStatus(
    Guid Id, string DeviceId, long Total = 0, long Completed = 0, long? BytesPerSecond = null,
    SyncDeliveryPhase Phase = SyncDeliveryPhase.Running, SyncError? Failure = null);

/// <summary>正在等待配对的设备。</summary>
public sealed record SyncNearbyDevice(string Id, string Name, SyncPlatform Platform);

public enum SyncPairingFailure
{
    CannotConnect,
    CancelledByPeer,
    Expired,
    /// <summary>10 分钟内失败次数太多。</summary>
    TooManyAttempts,
    ConnectionLost,
}

public abstract record SyncPairingState
{
    public sealed record Idle : SyncPairingState;

    /// <summary>窗口已打开，等另一台设备来连。</summary>
    public sealed record Hosting(DateTimeOffset Until) : SyncPairingState;

    public sealed record Connecting : SyncPairingState;

    /// <summary>两边核对 6 位数字。</summary>
    public sealed record Verifying(string Digits, string DeviceName, SyncPlatform Platform, bool IsConfirmed) : SyncPairingState;

    public sealed record Finished(string DeviceName) : SyncPairingState;

    public sealed record Failed(SyncPairingFailure Reason) : SyncPairingState;
}

public abstract record SyncEvent
{
    public sealed record StatusChanged(SyncStatus Status) : SyncEvent;

    /// <summary>一次性的提示。</summary>
    public sealed record Notice(SyncNoticeKind Kind, string DeviceName = "") : SyncEvent;

    public sealed record ClipReceived(SyncIncomingClip Clip) : SyncEvent;

    /// <summary>太大、没有自动接收的内容，等用户决定。</summary>
    public sealed record Offered(SyncTimestamp Id, SyncClipOrigin Origin, SyncClipSummary Summary) : SyncEvent;

    /// <summary>有了更新的复制，或内容已经开始接收，之前的卡片可以收起。</summary>
    public sealed record OfferWithdrawn(SyncTimestamp Id) : SyncEvent;

    public sealed record TransferChanged(SyncTransferStatus Transfer) : SyncEvent;

    public sealed record DeliveryChanged(SyncDeliveryStatus Delivery) : SyncEvent;

    public sealed record PairingChanged(SyncPairingState State) : SyncEvent;

    public sealed record NearbyChanged(IReadOnlyList<SyncNearbyDevice> Devices) : SyncEvent;
}
