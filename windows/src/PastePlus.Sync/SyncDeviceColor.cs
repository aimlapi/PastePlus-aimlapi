namespace PastePlus.Sync;

/// <summary>设备颜色。名单里只记编号，具体是什么颜色由界面决定。</summary>
public static class SyncDeviceColor
{
    /// <summary>可选的颜色数。界面上的第 8 种是灰色，留给已经不在名单里的设备。</summary>
    public const int Count = 7;

    /// <summary>没有选过颜色的设备，按加入的先后各分一种还没人用的。名单相同，每台设备算出来的就相同。</summary>
    internal static Dictionary<string, int> Assign(IReadOnlyList<SyncDeviceRecord> devices)
    {
        Dictionary<string, int> colors = new(StringComparer.Ordinal);
        foreach (var device in devices)
        {
            if (device.Color is { } color) colors[device.Id] = (int)((color % Count + Count) % Count);
        }
        foreach (var device in devices.Where(device => device.Color is null).OrderBy(device => device.AddedAt).ThenBy(device => device.Id, StringComparer.Ordinal))
        {
            var free = Enumerable.Range(0, Count).Where(index => !colors.ContainsValue(index)).Cast<int?>().FirstOrDefault();
            colors[device.Id] = free ?? colors.Count % Count;
        }
        return colors;
    }

    /// <summary>
    /// 本机的颜色还没定，或者和别的设备撞了，就换一种没人用的。不用换时返回 null。
    /// 头一次连上别的设备就定下来，以后名单怎么变都不换。两台同时加入时，会各自挑中同一种，这时后加入的让开。
    /// 自动定的颜色，时间写成 1、2、3……，用户选的总能盖过它；用户选的不会被换掉。
    /// </summary>
    internal static SyncDeviceRecord? Settle(SyncDeviceRecord own, IReadOnlyList<SyncDeviceRecord> others)
    {
        if (own.Color is not null)
        {
            // 设备比颜色还多时，撞色免不了。
            if (!IsAutomatic(own) || others.Count >= Count) return null;
            if (!others.Any(other => other.Color == own.Color && IsAutomatic(other) && IsBefore(other))) return null;
        }
        var colors = Assign([own with { Color = null }, .. others]);
        return own with { Color = colors[own.Id], ColoredAt = (own.ColoredAt ?? 0) + 1 };

        static bool IsAutomatic(SyncDeviceRecord device) => (device.ColoredAt ?? 0) < 1000;
        bool IsBefore(SyncDeviceRecord other) =>
            other.AddedAt != own.AddedAt ? other.AddedAt < own.AddedAt : string.CompareOrdinal(other.Id, own.Id) < 0;
    }
}
