namespace PastePlus.Sync;

/// <summary>局域网里广播着的一个 PastePlus。</summary>
/// <param name="Name">随机的名字，不包含设备信息。内容变了就换一个，所以同一个名字的内容和地址不会变。</param>
/// <param name="Endpoints">系统解析出来的地址，局域网 IPv4 在前。</param>
public sealed record SyncService(string Name, IReadOnlyDictionary<string, string> Text, IReadOnlyList<SyncEndpoint> Endpoints);

/// <summary>局域网自动发现（mDNS）。Windows 上由 PastePlus.Native 用系统自带的接口实现。</summary>
public interface ISyncDiscovery
{
    /// <summary>开始广播本机。之前的广播随之停止。</summary>
    void Advertise(string name, ushort port, IReadOnlyDictionary<string, string> text);

    void StopAdvertising();

    /// <summary>开始寻找。每次有变化都给出完整的名单，可以在任何线程上调用 <paramref name="onChange"/>。</summary>
    void Browse(Action<IReadOnlyList<SyncService>> onChange);

    void StopBrowsing();

    /// <summary>确认名单里的每一个是不是还在，去掉已经不在的。</summary>
    void Confirm();
}
