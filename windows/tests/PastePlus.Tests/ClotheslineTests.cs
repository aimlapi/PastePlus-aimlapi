using System.Text;
using PastePlus.Core.Presentation;
using PastePlus.Core.Settings;

namespace PastePlus.Tests;

public class ClotheslineTests
{
    [Fact]
    public void PanelStyleDefaultsToCardsAndRoundTrips()
    {
        Assert.Equal(HistoryPanelStyle.Cards, new AppSettings().HistoryPanelStyle);

        // 旧配置没有这个字段，或者是不认识的取值：回落到标准卡片栏。
        var legacy = SettingsCodec.Decode(SettingsCodec.Parse(Encoding.UTF8.GetBytes("""{"historyPanelStyle": "unknown"}""")));
        Assert.Equal(HistoryPanelStyle.Cards, legacy.HistoryPanelStyle);

        var encoded = SettingsCodec.Encode(new AppSettings { HistoryPanelStyle = HistoryPanelStyle.Clothesline });
        Assert.Contains("\"historyPanelStyle\":\"clothesline\"", Encoding.UTF8.GetString(encoded));
        Assert.Equal(HistoryPanelStyle.Clothesline, SettingsCodec.Decode(SettingsCodec.Parse(encoded)).HistoryPanelStyle);
        Assert.Equal(HistoryPanelStyle.Cards, SettingsCodec.Decode(SettingsCodec.Parse(
            SettingsCodec.Encode(new AppSettings { HistoryPanelStyle = HistoryPanelStyle.Cards }))).HistoryPanelStyle);
    }

    [Fact]
    public void GeometryMatchesMac()
    {
        Assert.Equal(20, ClotheslineLayout.CardTop);
        Assert.Equal(224, ClotheslineLayout.RailHeight);
        Assert.Equal(270, ClotheslineLayout.RequiredHeight);
        Assert.Equal(190, ClotheslineLayout.CardPitch);
        // 面板高度在 280–340 之间，且总能放下工具条和横杆区。
        Assert.Equal(280, ClotheslineLayout.PanelHeight(720));
        Assert.Equal(340, ClotheslineLayout.PanelHeight(2000));
        Assert.True(ClotheslineLayout.PanelHeight(0) >= ClotheslineLayout.RequiredHeight);
    }

    [Fact]
    public void SeedUsesFirstFourUuidBytesLikeMac()
    {
        var id = Guid.Parse("12345678-9abc-def0-1234-56789abcdef0");
        Assert.Equal(0x12345678u, ClotheslineLayout.Seed(id));
    }

    [Fact]
    public void RestingAngleIsStableAndBounded()
    {
        foreach (var seed in new uint[] { 0, 1, 499, 999, 1000, 123_456_789, uint.MaxValue })
        {
            var angle = ClotheslineLayout.RestingAngle(seed);
            Assert.InRange(angle, -ClotheslineLayout.MaxRestingAngle, ClotheslineLayout.MaxRestingAngle);
            Assert.Equal(angle, ClotheslineLayout.RestingAngle(seed));
        }
        Assert.Equal(-ClotheslineLayout.MaxRestingAngle, ClotheslineLayout.RestingAngle(0));
        Assert.Equal(ClotheslineLayout.MaxRestingAngle, ClotheslineLayout.RestingAngle(999), 6);
        Assert.Equal(8, ClotheslineLayout.IntroKick(2));
        Assert.Equal(-8, ClotheslineLayout.IntroKick(3));
        Assert.Equal(TimeSpan.FromSeconds(0.18), ClotheslineLayout.IntroDelay(6));
    }

    [Fact]
    public void DropOutcomeFollowsMacPolicy()
    {
        Assert.Equal(ClotheslineDropOutcome.AcceptedNatively, ClotheslineDropPolicy.Outcome(true, 0, cancelledByUser: false));
        Assert.Equal(ClotheslineDropOutcome.AcceptedNatively, ClotheslineDropPolicy.Outcome(true, 400, cancelledByUser: true));
        Assert.Equal(ClotheslineDropOutcome.Cancelled, ClotheslineDropPolicy.Outcome(false, ClotheslineDropPolicy.CancelDistance - 0.1, cancelledByUser: false));
        Assert.Equal(ClotheslineDropOutcome.NeedsSynthesizedPaste, ClotheslineDropPolicy.Outcome(false, ClotheslineDropPolicy.CancelDistance + 0.1, cancelledByUser: false));
        Assert.Equal(ClotheslineDropOutcome.NeedsSynthesizedPaste, ClotheslineDropPolicy.Outcome(false, ClotheslineDropPolicy.CancelDistance, cancelledByUser: false));
        Assert.Equal(ClotheslineDropOutcome.Cancelled, ClotheslineDropPolicy.Outcome(false, 500, cancelledByUser: true));
    }

    [Theory]
    [InlineData("Progman", false)]
    [InlineData("WorkerW", false)]
    [InlineData("Shell_TrayWnd", false)]
    [InlineData("CabinetWClass", false)]
    [InlineData("Notepad", true)]
    [InlineData("Chrome_WidgetWin_1", true)]
    public void DroppingOnTheDesktopOrTaskbarIsNotAPaste(string windowClass, bool takesPaste) =>
        Assert.Equal(takesPaste, ClotheslineDropPolicy.TakesPaste(windowClass));

    [Fact]
    public void ExplorerWindowsAreStillPasteTargetsForDoubleClick() => Assert.False(ClotheslineDropPolicy.IsShell("CabinetWClass"));

    [Fact]
    public void DragSessionTrackerValidatesActiveSession()
    {
        var tracker = new ClotheslineDropPolicy.SessionTracker();
        var first = Guid.NewGuid();
        var second = Guid.NewGuid();

        Assert.False(tracker.IsActive);
        Assert.False(tracker.Matches(first));

        // 发起拖拽后，即使源视图（如收藏夹气泡）已离窗，只要未复位，原会话仍有效。
        tracker.Begin(first);
        Assert.True(tracker.IsActive);
        Assert.True(tracker.Matches(first));
        Assert.False(tracker.Matches(second));

        // 新拖拽会取代旧会话，旧会话迟到的结束回调必须被忽略。
        tracker.Begin(second);
        Assert.False(tracker.Matches(first));
        Assert.True(tracker.Matches(second));

        // 面板隐藏或形态切换调用 Reset 后，当前会话失效。
        tracker.Reset();
        Assert.False(tracker.IsActive);
        Assert.False(tracker.Matches(second));
    }

    [Fact]
    public void ReopenSelectionFollowsHeadUnlessMovedOrScrolled()
    {
        Assert.False(ClotheslineReopenPolicy.ShouldKeepSelection(-1, 0));
        Assert.False(ClotheslineReopenPolicy.ShouldKeepSelection(0, 0));
        Assert.False(ClotheslineReopenPolicy.ShouldKeepSelection(0, 0.5));
        Assert.False(ClotheslineReopenPolicy.ShouldKeepSelection(0, ClotheslineReopenPolicy.LeadingScrollTolerance));
        Assert.True(ClotheslineReopenPolicy.ShouldKeepSelection(0, ClotheslineReopenPolicy.LeadingScrollTolerance + 0.1));
        Assert.True(ClotheslineReopenPolicy.ShouldKeepSelection(0, 120));
        Assert.True(ClotheslineReopenPolicy.ShouldKeepSelection(1, 0));
        Assert.True(ClotheslineReopenPolicy.ShouldKeepSelection(2, 480));
    }
}
