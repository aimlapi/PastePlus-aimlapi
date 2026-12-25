using Microsoft.UI.Xaml.Controls;
using PastePlus.Core.Models;
using PastePlus.Core.Services;
using PastePlus.Sync;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

/// <summary>右键菜单和多选操作条里的「发送到设备」。没有加入同步时什么都没有。对应 mac 的 DeviceMenu。</summary>
internal static class DeviceMenu
{
    /// <param name="host">从哪个面板发，设备栏出现在它上面。</param>
    /// <param name="sent">发出以后，例如退出多选。</param>
    public static IReadOnlyList<MenuFlyoutItemBase> Entries(DeviceBar? bar, IReadOnlyList<ClipboardRecord> records, IDeviceBarHost host, Action? sent = null)
    {
        if (bar is null || records.Count == 0 || bar.Sync.DeliveryTargets is not { Count: > 0 } targets) return [];
        // 还没送完的先给取消，免得又发一遍。
        if (records is [var only] && bar.Sync.Outgoing.Active(only.Id) is { } delivery)
        {
            var name = bar.Sync.Devices.NameOf(delivery.DeviceId) ?? delivery.DeviceName;
            return [Item(L($"取消发送到「{name}」", $"Cancel Sending to “{name}”"), Icons.Close, () => bar.Sync.Cancel(delivery))];
        }
        if (targets is [var device]) return [Entry(device, L($"发送到「{device.Name}」", $"Send to “{device.Name}”"))];
        var menu = new MenuFlyoutSubItem { Text = L("发送到设备", "Send to Device"), Icon = new FontIcon { Glyph = Icons.Laptop } };
        foreach (var target in targets) menu.Items.Add(Entry(target, target.Name));
        return [menu];

        MenuFlyoutItem Entry(SyncDeviceStatus target, string title)
        {
            var reason = OutgoingDeliveries.Obstacle(target);
            var item = Item(reason is null ? title : title + L($"（{reason}）", $" ({reason})"), GlyphOf(target.Platform), () =>
            {
                bar.Send(records, target.Id, host);
                sent?.Invoke();
            });
            item.IsEnabled = reason is null;
            return item;
        }
    }

    /// <summary>多选操作条上的按钮，加入同步以后才有。只有一台设备时点了就发，不用再选一次。</summary>
    public static Border? Button(DeviceBar? bar, Palette palette, IReadOnlyList<ClipboardRecord> records, IDeviceBarHost host, Action sent)
    {
        if (bar?.Sync.DeliveryTargets is not { Count: > 0 } targets) return null;
        var isEnabled = records.Count > 0 && targets.Any(target => target.TakesDeliveries);
        Border button = null!;
        button = ActionPillButton(palette, targets is [var device] ? L($"发送到「{Short(device.Name)}」", $"Send to “{Short(device.Name)}”") : L("发送到设备", "Send to Device"), Icons.Laptop, () =>
        {
            var entries = Entries(bar, records, host, sent);
            if (targets is [var target] && records.Count > 1)
            {
                bar.Send(records, target.Id, host);
                sent();
                return;
            }
            var menu = new MenuFlyout { ShouldConstrainToRootBounds = false };
            foreach (var entry in entries is [MenuFlyoutSubItem group] ? Detach(group) : entries) menu.Items.Add(entry);
            menu.ShowAt(button);
        }, enabled: isEnabled);
        ToolTipService.SetToolTip(button, targets.Any(target => target.TakesDeliveries)
            ? L("也可以直接把勾选的卡片拖到设备上", "You can also drag the selected cards onto a device")
            : OutgoingDeliveries.Obstacle(targets[0]));
        return button;
    }

    private static List<MenuFlyoutItemBase> Detach(MenuFlyoutSubItem group)
    {
        var items = group.Items.ToList();
        group.Items.Clear();
        return items;
    }

    /// <summary>操作条的位置有限。</summary>
    private static string Short(string name) => name.Length > 14 ? $"{name[..13]}…" : name;

    private static string GlyphOf(SyncPlatform platform) => platform == SyncPlatform.Mac ? Icons.Laptop : Icons.Desktop;

    private static MenuFlyoutItem Item(string text, string glyph, Action action)
    {
        var item = new MenuFlyoutItem { Text = text, Icon = new FontIcon { Glyph = glyph } };
        item.Click += (_, _) => action();
        return item;
    }
}
