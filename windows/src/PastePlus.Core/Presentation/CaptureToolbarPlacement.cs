namespace PastePlus.Core.Presentation;

public enum CaptureToolbarDock
{
    Below,
    Above,
    InsideBottom,
    Manual,
}

public readonly record struct CaptureToolbarRect(double Left, double Top, double Width, double Height)
{
    public double Right => Left + Width;
    public double Bottom => Top + Height;
    public double CenterX => Left + Width / 2;
    public double CenterY => Top + Height / 2;

    public bool Intersects(CaptureToolbarRect other) =>
        Width > 0 && Height > 0 && other.Width > 0 && other.Height > 0
        && Left < other.Right && Right > other.Left
        && Top < other.Bottom && Bottom > other.Top;
}

public readonly record struct CaptureToolbarResult(
    double CenterX,
    double CenterY,
    CaptureToolbarDock Dock,
    CaptureToolbarRect Bounds);

/// <summary>
/// 截图工具栏智能三段式排布与手动拖拽边界限制，与 mac 端 ScreenshotToolbarPlacement 对齐。
/// </summary>
public static class CaptureToolbarPlacement
{
    public const double ScreenMargin = 12;
    public const double SelectionGap = 10;
    public const double BottomEdgeSafeMargin = 26;

    public static double FitWidth(
        double contentWidth,
        double minimumWidth,
        double screenWidth,
        double screenMargin = ScreenMargin)
    {
        var available = Math.Max(1, screenWidth - screenMargin * 2);
        return Math.Min(Math.Max(contentWidth, minimumWidth), available);
    }

    public static (double X, double Y) ClampCenter(
        double x,
        double y,
        double toolbarWidth,
        double toolbarHeight,
        double canvasWidth,
        double canvasHeight,
        double screenMargin = ScreenMargin)
    {
        var halfW = toolbarWidth / 2;
        var minX = screenMargin + halfW;
        var maxX = canvasWidth - screenMargin - halfW;
        var clampedX = minX <= maxX ? Math.Clamp(x, minX, maxX) : canvasWidth / 2;

        var halfH = toolbarHeight / 2;
        var minY = screenMargin + halfH;
        var maxY = canvasHeight - screenMargin - halfH;
        var clampedY = minY <= maxY ? Math.Clamp(y, minY, maxY) : canvasHeight / 2;

        return (clampedX, clampedY);
    }

    public static CaptureToolbarResult Resolve(
        double selectionLeft,
        double selectionTop,
        double selectionRight,
        double selectionBottom,
        double previewPadding,
        double toolbarWidth,
        double toolbarHeight,
        double canvasWidth,
        double canvasHeight,
        (double X, double Y)? manualCenter = null)
    {
        if (manualCenter is { } manual)
        {
            var clamped = ClampCenter(manual.X, manual.Y, toolbarWidth, toolbarHeight, canvasWidth, canvasHeight);
            var bounds = new CaptureToolbarRect(
                clamped.X - toolbarWidth / 2,
                clamped.Y - toolbarHeight / 2,
                toolbarWidth,
                toolbarHeight);
            return new CaptureToolbarResult(clamped.X, clamped.Y, CaptureToolbarDock.Manual, bounds);
        }

        if (selectionRight < selectionLeft) (selectionLeft, selectionRight) = (selectionRight, selectionLeft);
        if (selectionBottom < selectionTop) (selectionTop, selectionBottom) = (selectionBottom, selectionTop);

        var (autoX, _) = ClampCenter(
            (selectionLeft + selectionRight) / 2,
            0,
            toolbarWidth,
            toolbarHeight,
            canvasWidth,
            canvasHeight);
        var outerTop = selectionTop - previewPadding;
        var outerBottom = selectionBottom + previewPadding;

        // 1. 选区外部下方
        var belowTop = outerBottom + SelectionGap;
        if (belowTop + toolbarHeight <= canvasHeight - ScreenMargin)
        {
            var (_, cy) = ClampCenter(autoX, belowTop + toolbarHeight / 2, toolbarWidth, toolbarHeight, canvasWidth, canvasHeight);
            return new CaptureToolbarResult(
                autoX,
                cy,
                CaptureToolbarDock.Below,
                new CaptureToolbarRect(autoX - toolbarWidth / 2, cy - toolbarHeight / 2, toolbarWidth, toolbarHeight));
        }

        // 2. 选区外部上方
        var aboveTop = outerTop - SelectionGap - toolbarHeight;
        if (aboveTop >= ScreenMargin)
        {
            var (_, cy) = ClampCenter(autoX, aboveTop + toolbarHeight / 2, toolbarWidth, toolbarHeight, canvasWidth, canvasHeight);
            return new CaptureToolbarResult(
                autoX,
                cy,
                CaptureToolbarDock.Above,
                new CaptureToolbarRect(autoX - toolbarWidth / 2, cy - toolbarHeight / 2, toolbarWidth, toolbarHeight));
        }

        // 3. 选区内部底侧 + 底部安全通道（露出底边与中点圆点）
        var safeBottomLimit = Math.Max(ScreenMargin + toolbarHeight, canvasHeight - BottomEdgeSafeMargin);
        var targetBottom = Math.Min(selectionBottom - BottomEdgeSafeMargin, safeBottomLimit);
        var rawCenterY = targetBottom - toolbarHeight / 2;
        var clampedInside = ClampCenter(autoX, rawCenterY, toolbarWidth, toolbarHeight, canvasWidth, canvasHeight);
        return new CaptureToolbarResult(
            clampedInside.X,
            clampedInside.Y,
            CaptureToolbarDock.InsideBottom,
            new CaptureToolbarRect(
                clampedInside.X - toolbarWidth / 2,
                clampedInside.Y - toolbarHeight / 2,
                toolbarWidth,
                toolbarHeight));
    }

    public static (double X, double Y) SizeBadgeCenter(
        double selectionLeft,
        double selectionTop,
        double selectionRight,
        double selectionBottom,
        double previewPadding,
        double badgeWidth,
        double badgeHeight,
        CaptureToolbarRect? toolbarBounds,
        double canvasWidth,
        double canvasHeight)
    {
        if (selectionRight < selectionLeft) (selectionLeft, selectionRight) = (selectionRight, selectionLeft);
        if (selectionBottom < selectionTop) (selectionTop, selectionBottom) = (selectionBottom, selectionTop);

        var minCenterX = badgeWidth / 2 + 8;
        var maxCenterX = Math.Max(minCenterX, canvasWidth - badgeWidth / 2 - 8);
        var minCenterY = badgeHeight / 2 + 8;
        var maxCenterY = Math.Max(minCenterY, canvasHeight - badgeHeight / 2 - 8);

        var defaultX = Math.Clamp((selectionLeft + selectionRight) / 2, minCenterX, maxCenterX);
        var defaultY = Math.Max(14, selectionTop - previewPadding - 16);

        if (toolbarBounds is not { } toolbar)
            return (defaultX, defaultY);

        CaptureToolbarRect Inflated(double cx, double cy)
        {
            const double pad = 4;
            return new CaptureToolbarRect(
                cx - badgeWidth / 2 - pad,
                cy - badgeHeight / 2 - pad,
                badgeWidth + pad * 2,
                badgeHeight + pad * 2);
        }

        if (!Inflated(defaultX, defaultY).Intersects(toolbar))
            return (defaultX, defaultY);

        var insideY = Math.Clamp(selectionTop + 10 + badgeHeight / 2, minCenterY, maxCenterY);
        var insideLeftX = Math.Clamp(selectionLeft + 10 + badgeWidth / 2, minCenterX, maxCenterX);
        if (!Inflated(insideLeftX, insideY).Intersects(toolbar))
            return (insideLeftX, insideY);

        var insideRightX = Math.Clamp(selectionRight - 10 - badgeWidth / 2, minCenterX, maxCenterX);
        if (!Inflated(insideRightX, insideY).Intersects(toolbar))
            return (insideRightX, insideY);

        return (insideLeftX, insideY);
    }

    public static bool PreferFlyoutBelow(
        double toolbarTop,
        double toolbarHeight,
        double canvasHeight,
        double requiredSpace = 320)
    {
        var spaceAbove = Math.Max(0, toolbarTop);
        var spaceBelow = Math.Max(0, canvasHeight - (toolbarTop + toolbarHeight));
        return spaceAbove < requiredSpace && spaceBelow > spaceAbove;
    }

    public static bool ShouldDimDuringInteraction(
        CaptureToolbarRect? toolbarBounds,
        CaptureToolbarRect selection,
        bool isInteracting) =>
        isInteracting && toolbarBounds is { } tb && tb.Intersects(selection);
}
