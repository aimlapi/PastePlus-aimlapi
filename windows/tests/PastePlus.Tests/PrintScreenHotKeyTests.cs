using PastePlus.Core.Settings;

namespace PastePlus.Tests;

public class PrintScreenHotKeyTests
{
    private static readonly HotKey PrintScreen = new(HotKey.PrintScreenKey, 0);

    [Fact]
    public void BarePrintScreenIsNamedAndSurvivesSettingsRoundTrip()
    {
        Assert.Equal("PrtSc", PrintScreen.ToString());
        Assert.Equal("Alt+PrtSc", new HotKey(HotKey.PrintScreenKey, HotKey.ModAlt).ToString());
        Assert.True(PrintScreen.IsBarePrintScreen);
        Assert.False(new HotKey(HotKey.PrintScreenKey, HotKey.ModAlt).IsBarePrintScreen);

        var assigned = HotKeyAssignment.Assign(new AppSettings(), HotKeySlot.Screenshot, PrintScreen);
        Assert.Null(assigned.BlockedBy);
        Assert.Equal(PrintScreen, assigned.Settings.ScreenshotHotKey);
        var decoded = SettingsCodec.Decode(SettingsCodec.Parse(SettingsCodec.Encode(assigned.Settings)));
        Assert.Equal(PrintScreen, decoded.ScreenshotHotKey);
    }

    [Theory]
    [InlineData(null, 19045, false)] // Windows 10：默认不占用
    [InlineData(null, 22000, false)]
    [InlineData(null, 22621, true)]  // Windows 11 22H2 起默认占用
    [InlineData(null, 26100, true)]
    [InlineData(0, 26100, false)]    // 用户已关闭
    [InlineData(1, 19045, true)]     // 用户手动开启
    public void DetectsWhenWindowsKeepsPrintScreenForItself(int? setting, int build, bool expected) =>
        Assert.Equal(expected, HotKey.IsPrintScreenTakenBySystem(setting, build));

    [Fact]
    public void OnlySystemWideSlotsAreGlobal()
    {
        Assert.True(HotKeySlot.Screenshot.IsGlobal);
        Assert.True(HotKeySlot.History.IsGlobal);
        Assert.True(new HotKeySlot(HotKeySlotKind.ScreenshotQuickPreset, Guid.NewGuid()).IsGlobal);
        Assert.False(HotKeySlot.Pin.IsGlobal);
        Assert.False(HotKeySlot.Favorite.IsGlobal);
        Assert.False(HotKeySlot.ScreenshotSave.IsGlobal);
        Assert.False(HotKeySlot.NextRegion.IsGlobal);
    }
}
