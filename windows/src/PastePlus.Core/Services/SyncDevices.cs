using PastePlus.Core.Presentation;
using PastePlus.Core.Records;
using PastePlus.Sync;

namespace PastePlus.Core.Services;

/// <summary>有一份内容正在两台设备之间走，设置页里的连线据此画出来。</summary>
public readonly record struct SyncPulse(string DeviceId, bool IsOutgoing);

/// <summary>
/// 各台设备现在的名字和颜色，给历史卡片用。连接状态一直在变，卡片只在改名、换颜色时才需要更新，所以单独放在这里。
/// </summary>
public sealed class SyncDevices : IEquatable<SyncDevices>
{
    /// <summary>已经不在名单里的设备用灰色，见 <see cref="ClipboardGroupPalette"/>。</summary>
    private const int Gray = SyncDeviceColor.Count;

    public static readonly SyncDevices None = new(SyncStatus.Empty);

    private readonly Dictionary<string, (string Name, int Color)> _entries = new(StringComparer.Ordinal);

    public SyncDevices(SyncStatus status)
    {
        foreach (var device in status.Devices) _entries[device.Id] = (device.Name, device.Color);
        _entries[status.DeviceId] = (status.DeviceName, status.DeviceColor);
    }

    public string NameOf(SourceDevice device) => _entries.TryGetValue(device.Id, out var entry) ? entry.Name : device.Name;

    public string? NameOf(string device) => _entries.TryGetValue(device, out var entry) ? entry.Name : null;

    public int ColorOf(string device) => _entries.TryGetValue(device, out var entry) ? entry.Color : Gray;

    /// <summary>颜色的编号。</summary>
    public int ColorOf(SourceDevice device) => _entries.TryGetValue(device.Id, out var entry) ? entry.Color : Gray;

    /// <summary>卡片左下角写的来源：应用的名字。那台设备没说是哪个应用时，写设备的名字。</summary>
    public string Title(SourceApp source) =>
        RecordLabels.AppName(source.Name) ?? (source.Device is { } device ? NameOf(device) : L("未知来源", "Unknown"));

    /// <summary>“设备名 · 应用名”，设备用现在的名字。什么都没记录时是空的。</summary>
    public string Label(SourceApp source) => (source with
    {
        Name = RecordLabels.AppName(source.Name),
        Device = source.Device is { } device ? device with { Name = NameOf(device) } : null,
    }).Label;

    public bool Equals(SyncDevices? other) => other is not null && _entries.Count == other._entries.Count
        && _entries.All(entry => other._entries.TryGetValue(entry.Key, out var value) && value == entry.Value);

    public override bool Equals(object? obj) => Equals(obj as SyncDevices);

    public override int GetHashCode() => _entries.Count;
}
