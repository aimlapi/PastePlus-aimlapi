using PastePlus.Core.Presentation;

namespace PastePlus.Tests;

public class CaptureToolbarAndResizeTests
{
    [Fact]
    public void HitTestCoversAllEightHandlesAndPrioritizesCorners()
    {
        const double left = 100, top = 100, right = 300, bottom = 220;
        const double screenW = 1920, screenH = 1080;

        Assert.Equal(CaptureResizeHitTest.TopLeft, CaptureResizeHitTest.HitTest(100, 100, left, top, right, bottom, screenW, screenH));
        Assert.Equal(CaptureResizeHitTest.Top, CaptureResizeHitTest.HitTest(200, 100, left, top, right, bottom, screenW, screenH));
        Assert.Equal(CaptureResizeHitTest.TopRight, CaptureResizeHitTest.HitTest(300, 100, left, top, right, bottom, screenW, screenH));
        Assert.Equal(CaptureResizeHitTest.Right, CaptureResizeHitTest.HitTest(300, 160, left, top, right, bottom, screenW, screenH));
        Assert.Equal(CaptureResizeHitTest.BottomRight, CaptureResizeHitTest.HitTest(300, 220, left, top, right, bottom, screenW, screenH));
        Assert.Equal(CaptureResizeHitTest.Bottom, CaptureResizeHitTest.HitTest(200, 220, left, top, right, bottom, screenW, screenH));
        Assert.Equal(CaptureResizeHitTest.BottomLeft, CaptureResizeHitTest.HitTest(100, 220, left, top, right, bottom, screenW, screenH));
        Assert.Equal(CaptureResizeHitTest.Left, CaptureResizeHitTest.HitTest(100, 160, left, top, right, bottom, screenW, screenH));
        Assert.Equal(0, CaptureResizeHitTest.HitTest(200, 160, left, top, right, bottom, screenW, screenH));

        // 10 DIP from corner & 5 DIP from edge -> corner wins (cornerTolerance = 11).
        Assert.Equal(CaptureResizeHitTest.TopLeft, CaptureResizeHitTest.HitTest(110, 105, left, top, right, bottom, screenW, screenH));

        for (var i = 0; i < 8; i++)
        {
            var mask = i switch
            {
                0 => CaptureResizeHitTest.TopLeft,
                1 => CaptureResizeHitTest.Top,
                2 => CaptureResizeHitTest.TopRight,
                3 => CaptureResizeHitTest.Right,
                4 => CaptureResizeHitTest.BottomRight,
                5 => CaptureResizeHitTest.Bottom,
                6 => CaptureResizeHitTest.BottomLeft,
                _ => CaptureResizeHitTest.Left,
            };
            Assert.Equal(i, CaptureResizeHitTest.HandleIndex(mask));
        }
    }

    [Fact]
    public void HitTestExpandsInnerToleranceOnFlushScreenEdges()
    {
        const double screenW = 1920, screenH = 1080;

        // Non-flush bottom edge misses at 10 DIP inside (edgeTolerance = 8).
        Assert.Equal(0, CaptureResizeHitTest.HitTest(500, 790, 100, 100, 900, 800, screenW, screenH));

        // Full-screen flush bottom and right edges hit at 10 DIP inside (screenEdgeTolerance = 12).
        Assert.Equal(CaptureResizeHitTest.Bottom, CaptureResizeHitTest.HitTest(960, 1070, 0, 0, screenW, screenH, screenW, screenH));
        Assert.Equal(CaptureResizeHitTest.Right, CaptureResizeHitTest.HitTest(1910, 540, 0, 0, screenW, screenH, screenW, screenH));
        Assert.Equal(CaptureResizeHitTest.Top, CaptureResizeHitTest.HitTest(960, 10, 0, 0, screenW, screenH, screenW, screenH));
        Assert.Equal(CaptureResizeHitTest.Left, CaptureResizeHitTest.HitTest(10, 540, 0, 0, screenW, screenH, screenW, screenH));
    }

    [Fact]
    public void ToolbarPlacementFitsContentAndFollowsThreeTierDock()
    {
        Assert.Equal(760, CaptureToolbarPlacement.FitWidth(740, 760, 1920));
        Assert.Equal(976, CaptureToolbarPlacement.FitWidth(1200, 760, 1000));
        Assert.Equal(676, CaptureToolbarPlacement.FitWidth(760, 760, 700));

        var below = CaptureToolbarPlacement.Resolve(400, 200, 800, 500, 0, 760, 88, 1920, 1080);
        Assert.Equal(CaptureToolbarDock.Below, below.Dock);
        Assert.Equal(510, below.Bounds.Top);

        var above = CaptureToolbarPlacement.Resolve(400, 650, 800, 1040, 0, 760, 88, 1920, 1080);
        Assert.Equal(CaptureToolbarDock.Above, above.Dock);
        Assert.Equal(640, above.Bounds.Bottom);

        var fullScreen = CaptureToolbarPlacement.Resolve(0, 0, 1920, 1080, 0, 760, 88, 1920, 1080);
        Assert.Equal(CaptureToolbarDock.InsideBottom, fullScreen.Dock);
        Assert.Equal(1080 - CaptureToolbarPlacement.BottomEdgeSafeMargin, fullScreen.Bounds.Bottom);
        Assert.Equal(760, fullScreen.Bounds.Width);
    }

    [Fact]
    public void ManualPlacementClampsAndBadgeAvoidsToolbar()
    {
        var manual = CaptureToolbarPlacement.Resolve(
            0, 0, 1920, 1080, 0, 760, 88, 1920, 1080, manualCenter: (50, 10));
        Assert.Equal(CaptureToolbarDock.Manual, manual.Dock);
        Assert.Equal(CaptureToolbarPlacement.ScreenMargin, manual.Bounds.Left);
        Assert.Equal(CaptureToolbarPlacement.ScreenMargin, manual.Bounds.Top);

        var toolbarAbove = new CaptureToolbarRect(220, 60, 760, 88);
        var (bx, by) = CaptureToolbarPlacement.SizeBadgeCenter(
            200, 160, 1000, 900, 0, 90, 22, toolbarAbove, 1920, 1080);
        Assert.True(by >= 160);
        Assert.True(bx < 300);

        Assert.True(CaptureToolbarPlacement.PreferFlyoutBelow(20, 88, 1080));
        Assert.False(CaptureToolbarPlacement.PreferFlyoutBelow(900, 88, 1080));

        var selection = new CaptureToolbarRect(400, 200, 400, 300);
        var outsideToolbar = new CaptureToolbarRect(220, 510, 760, 88);
        var insideToolbar = new CaptureToolbarRect(580, 966, 760, 88);
        var fullScreenSelection = new CaptureToolbarRect(0, 0, 1920, 1080);

        Assert.False(CaptureToolbarPlacement.ShouldDimDuringInteraction(outsideToolbar, selection, isInteracting: true));
        Assert.True(CaptureToolbarPlacement.ShouldDimDuringInteraction(insideToolbar, fullScreenSelection, isInteracting: true));
        Assert.False(CaptureToolbarPlacement.ShouldDimDuringInteraction(insideToolbar, fullScreenSelection, isInteracting: false));
    }
}
