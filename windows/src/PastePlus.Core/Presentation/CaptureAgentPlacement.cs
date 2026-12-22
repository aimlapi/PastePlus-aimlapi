namespace PastePlus.Core.Presentation;

/// <summary>截图 AI 助手三个浮层的位置（DIP），规则与 mac ScreenshotModels 中的同名策略一致。</summary>
public static class CaptureAgentPlacement
{
    public const double DockWidth = 560;
    private const double ScreenMargin = 12;
    private const double DockGap = 10;
    private const double BubbleGap = 8;
    private const double BadgeMargin = 8;
    private const double BadgeGap = 8;
    private const double BadgeInset = 10;
    /// <summary>选区外侧剩余高度低于它时不再贴边，改为浮在屏幕顶部，用户可以拖开。</summary>
    public const double MinimumDockHeight = 184;
    /// <summary>面板除对话区以外的高度：标题、快捷操作、输入框、选项、间距和内边距。</summary>
    private const double DockChromeHeight = 178;
    /// <summary>快捷操作一行连同间距的高度。</summary>
    private const double QuickRowHeight = 36;
    private const double ComfortableConversation = 72;

    public readonly record struct DockResult(CaptureToolbarRect Frame, double MaxHeight);

    /// <summary>
    /// 对话面板：优先在选区与工具栏下方，其次上方。贴上方时以底边为锚点向上长，对话变长也不会被推出屏幕。
    /// </summary>
    /// <param name="expandedHeight">对话展开后的参考高度：按它选边，避免第一条回复到来时面板跳到另一侧。</param>
    public static DockResult Dock(CaptureToolbarRect selection, CaptureToolbarRect? toolbar, double height, double expandedHeight,
        double canvasWidth, double canvasHeight, (double X, double Y)? manual = null)
    {
        var width = Math.Max(1, Math.Min(DockWidth, canvasWidth - ScreenMargin * 2));
        var screenMaximum = Math.Max(1, canvasHeight - ScreenMargin * 2);
        DockResult Place(double x, double y, double maximum)
        {
            var actual = Math.Max(1, Math.Min(height, maximum));
            return new(new(Limit(x, width, canvasWidth, ScreenMargin), Limit(y, actual, canvasHeight, ScreenMargin), width, actual), maximum);
        }
        if (manual is { } origin) return Place(origin.X, origin.Y, screenMaximum);

        double top = selection.Top, bottom = selection.Bottom;
        if (toolbar is { Width: > 0, Height: > 0 } bar)
        {
            top = Math.Min(top, bar.Top);
            bottom = Math.Max(bottom, bar.Bottom);
        }
        var x = selection.CenterX - width / 2;
        var below = canvasHeight - ScreenMargin - (bottom + DockGap);
        var above = top - DockGap - ScreenMargin;
        var reference = Math.Min(Math.Max(expandedHeight, height), screenMaximum);
        DockResult Below() => Place(x, bottom + DockGap, below);
        DockResult Above() => Place(x, top - DockGap - Math.Max(1, Math.Min(height, above)), above);
        if (below >= reference) return Below();
        if (above >= reference) return Above();
        if (Math.Max(above, below) >= MinimumDockHeight) return below >= above ? Below() : Above();
        return Place(x, ScreenMargin, Math.Min(screenMaximum, Math.Max(reference, canvasHeight * 0.6)));
    }

    /// <summary>
    /// 给定面板高度上限时对话区能占多高。空间紧张时让已经有对话的面板收起快捷操作那一行，
    /// 保证输入框和引擎选项始终完整可见。
    /// </summary>
    public static (double ConversationHeight, bool HideQuickActions) DockContent(double maxHeight, bool hasConversation)
    {
        var hide = hasConversation && maxHeight < DockChromeHeight + ComfortableConversation;
        return (Math.Clamp(maxHeight - DockChromeHeight + (hide ? QuickRowHeight : 0), 40, 460), hide);
    }

    /// <summary>工具栏图标的快捷气泡：先下后上，尽量不遮选区。</summary>
    public static (CaptureToolbarRect Frame, bool Above) Bubble(CaptureToolbarRect button, CaptureToolbarRect toolbar, CaptureToolbarRect selection,
        double width, double height, double canvasWidth, double canvasHeight)
    {
        width = Math.Max(1, Math.Min(width, canvasWidth - ScreenMargin * 2));
        height = Math.Max(1, Math.Min(height, canvasHeight - ScreenMargin * 2));
        var anchor = toolbar is { Width: > 0, Height: > 0 } ? toolbar : button;
        var x = Limit((button.Width > 0 ? button.CenterX : anchor.CenterX) - width / 2, width, canvasWidth, ScreenMargin);
        var below = new CaptureToolbarRect(x, anchor.Bottom + BubbleGap, width, height);
        var above = below with { Top = anchor.Top - BubbleGap - height };
        bool InBounds(CaptureToolbarRect rect) => rect.Top >= ScreenMargin && rect.Bottom <= canvasHeight - ScreenMargin;
        var belowFits = InBounds(below);
        var aboveFits = InBounds(above);
        if (belowFits && !below.Intersects(selection)) return (below, false);
        if (aboveFits && !above.Intersects(selection)) return (above, true);
        if (belowFits) return (below, false);
        if (aboveFits) return (above, true);
        var preferAbove = anchor.Top - ScreenMargin > canvasHeight - ScreenMargin - anchor.Bottom;
        var chosen = preferAbove ? above : below;
        return (chosen with { Top = Limit(chosen.Top, height, canvasHeight, ScreenMargin) }, preferAbove);
    }

    /// <summary>「正在处理」徽章：选区左上角外侧 → 内侧 → 左下角内侧，避开工具栏和尺寸标签。</summary>
    public static CaptureToolbarRect WorkingBadge(CaptureToolbarRect selection, double previewPadding, double width, double height,
        IEnumerable<CaptureToolbarRect> obstacles, double canvasWidth, double canvasHeight)
    {
        width = Math.Max(1, Math.Min(width, canvasWidth - BadgeMargin * 2));
        height = Math.Max(1, Math.Min(height, canvasHeight - BadgeMargin * 2));
        var blocked = obstacles.ToArray();
        CaptureToolbarRect At(double x, double y) => new(Limit(x, width, canvasWidth, BadgeMargin), Limit(y, height, canvasHeight, BadgeMargin), width, height);
        bool Clear(CaptureToolbarRect rect) => !blocked.Any(new CaptureToolbarRect(rect.Left - 4, rect.Top - 4, rect.Width + 8, rect.Height + 8).Intersects);

        var outerTop = selection.Top - previewPadding - BadgeGap - height;
        if (outerTop >= BadgeMargin && At(selection.Left, outerTop) is var outer && Clear(outer)) return outer;
        var inner = At(selection.Left + BadgeInset, selection.Top + BadgeInset);
        if (Clear(inner)) return inner;
        var bottom = At(selection.Left + BadgeInset, selection.Bottom - BadgeInset - height);
        return Clear(bottom) ? bottom : inner;
    }

    private static double Limit(double value, double length, double canvas, double margin) =>
        Math.Min(Math.Max(value, margin), Math.Max(margin, canvas - margin - length));
}
