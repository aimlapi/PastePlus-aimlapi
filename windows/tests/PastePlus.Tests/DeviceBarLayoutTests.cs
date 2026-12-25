using PastePlus.Core.Presentation;

namespace PastePlus.Tests;

/// <summary>和 mac 用同样的尺寸，两边排出来一样。</summary>
public sealed class DeviceBarLayoutTests
{
    [Fact]
    public void WideBarFollowsTheNames()
    {
        var layout = DeviceBarLayout.Strip([90, 150, 400], available: 900, chipHeight: 36);
        Assert.Equal([112, 150, 216], layout.Chips.Select(chip => chip.Width));
        Assert.Equal((14.0, 134.0, 292.0), (layout.Chips[0].X, layout.Chips[1].X, layout.Chips[2].X));
        Assert.Equal((112 + 150 + 216 + 16 + 28, 64.0), (layout.Width, layout.Height));
    }

    [Fact]
    public void NarrowBarShrinksTheWidestFirstAndThenDropsTheLast()
    {
        var narrow = DeviceBarLayout.Strip([120, 216, 216], available: 480, chipHeight: 36);
        Assert.Equal(120, narrow.Chips[0].Width);
        Assert.Equal(narrow.Chips[1].Width, narrow.Chips[2].Width);
        Assert.True(narrow.Width - 28 <= 464);
        Assert.Equal(2, DeviceBarLayout.Strip([120, 120, 120], available: 260, chipHeight: 36).Chips.Count);
        Assert.Single(DeviceBarLayout.Strip([120, 120], available: 60, chipHeight: 36).Chips);
    }

    [Theory]
    [InlineData(1, DeviceBarStyle.Shared, 1)]
    [InlineData(2, DeviceBarStyle.Shared, 2)]
    [InlineData(3, DeviceBarStyle.Tiles, 3)]
    [InlineData(6, DeviceBarStyle.Tiles, 4)]
    public void SmallPanelSplitsItsWidth(int count, DeviceBarStyle style, int shown)
    {
        var layout = DeviceBarLayout.Shared(count, width: 320, height: 84);
        Assert.Equal((style, shown), (layout.Style, layout.Chips.Count));
        Assert.Equal(22, layout.Chips[0].X);
        Assert.Equal(14 + 320 - 8, layout.Chips[^1].Right, precision: 6);
        Assert.All(layout.Chips, chip => Assert.Equal(14 + 42, chip.Y + chip.Height / 2, precision: 6));
    }

    [Fact]
    public void PointerReachesTheNearestDevice()
    {
        var layout = DeviceBarLayout.Strip([112, 112], available: 900, chipHeight: 36);
        Assert.Equal(0, layout.ChipAt(20, 20));
        // 两台之间的缝也算在近的那台上。
        Assert.Equal(0, layout.ChipAt(128, 30));
        Assert.Equal(1, layout.ChipAt(132, 30));
        Assert.Equal(1, layout.ChipAt(200, 57));
        Assert.Equal(-1, layout.ChipAt(200, 60));
        Assert.Equal(-1, layout.ChipAt(-5, 30));
    }
}
