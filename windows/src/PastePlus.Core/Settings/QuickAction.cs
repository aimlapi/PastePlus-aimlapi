using PastePlus.Core.Models;

namespace PastePlus.Core.Settings;

/// <summary>快速操作支持粘贴、下载、钉图与发送到 AI。</summary>
public enum QuickAction { Paste, Download, Pin, SendToPreferredAgent, SendToDevice }

/// <summary>从完整历史中取记录的范围，文本包含链接。</summary>
public enum QuickActionSource { All, Text, Image, Favorites }

/// <summary>一条全局快捷规则，序号从 1 开始。</summary>
public sealed record QuickActionBinding
{
    public Guid Id { get; init; } = Guid.NewGuid();
    public QuickAction Action { get; init; }
    public QuickActionSource Source { get; init; }
    public int Position { get; init; } = 1;
    public HotKey HotKey { get; init; } = HotKey.Unset;
    /// <summary>「发送到设备」发给哪一台。没有选过时发给排在最前面的那台。</summary>
    public string? DeviceId { get; init; }

    public string Title => L(
        $"{Action switch { QuickAction.Paste => "粘贴", QuickAction.Pin => "钉图", QuickAction.SendToPreferredAgent => "发送到 AI", QuickAction.SendToDevice => "发送到设备", _ => "下载" }} · {Source switch
        {
            QuickActionSource.Text => "文本",
            QuickActionSource.Image => "图片",
            QuickActionSource.Favorites => "收藏",
            _ => "全部",
        }} · 第 {Position} 项",
        $"{Action switch { QuickAction.Paste => "Paste", QuickAction.Pin => "Pin", QuickAction.SendToPreferredAgent => "Send to AI", QuickAction.SendToDevice => "Send to Device", _ => "Download" }} · {Source switch
        {
            QuickActionSource.Text => "Text",
            QuickActionSource.Image => "Images",
            QuickActionSource.Favorites => "Starred",
            _ => "All",
        }} · #{Position}");

    public HistoryQuery HistoryQuery => new(
        Filter: Source switch
        {
            QuickActionSource.Text => HistoryFilter.TextAndLink,
            QuickActionSource.Image => HistoryFilter.Image,
            _ => HistoryFilter.All,
        },
        FavoritesOnly: Source == QuickActionSource.Favorites,
        Offset: Math.Clamp(Position, 1, 5) - 1, Limit: 1);
}
