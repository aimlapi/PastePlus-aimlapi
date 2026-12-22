using System.Text.Json.Nodes;
using PastePlus.Core.Presentation;
using PastePlus.Core.Settings;

namespace PastePlus.Tests;

public class WinVKeyFilterTests
{
    private static WinVKeyDecision Press(WinVKeyFilter filter, bool down, bool win, uint key = WinVKeyFilter.KeyV, bool control = false, bool alt = false, bool shift = false) =>
        filter.Handle(key, down, win, control, alt, shift);

    [Fact]
    public void HoldingWinVTriggersOnceAndSwallowsRepeatsAndRelease()
    {
        var filter = new WinVKeyFilter();
        Assert.Equal(WinVKeyDecision.Trigger, Press(filter, down: true, win: true));
        Assert.Equal(WinVKeyDecision.Swallow, Press(filter, down: true, win: true));
        Assert.Equal(WinVKeyDecision.Swallow, Press(filter, down: false, win: true));
        Assert.Equal(WinVKeyDecision.Trigger, Press(filter, down: true, win: true));
        // 先松开 Win 再松开 V：这次松开仍然要拦下。
        Assert.Equal(WinVKeyDecision.Swallow, Press(filter, down: false, win: false));
    }

    [Fact]
    public void OtherKeysAndCombinationsPassThrough()
    {
        var filter = new WinVKeyFilter();
        Assert.Equal(WinVKeyDecision.Pass, Press(filter, down: true, win: false));
        Assert.Equal(WinVKeyDecision.Pass, Press(filter, down: false, win: false));
        Assert.Equal(WinVKeyDecision.Pass, Press(filter, down: true, win: true, key: 0x43));
        Assert.Equal(WinVKeyDecision.Pass, Press(filter, down: true, win: false, control: true));
        Assert.Equal(WinVKeyDecision.Pass, Press(filter, down: true, win: true, control: true));
        Assert.Equal(WinVKeyDecision.Pass, Press(filter, down: true, win: true, alt: true));
        Assert.Equal(WinVKeyDecision.Pass, Press(filter, down: true, win: true, shift: true));
    }

    [Fact]
    public void MissedReleaseNeverLeavesTheVKeyBlocked()
    {
        var filter = new WinVKeyFilter();
        Assert.Equal(WinVKeyDecision.Trigger, Press(filter, down: true, win: true));
        // 松开 V 的消息丢失后，普通输入 V 必须照常工作，下一次 Win+V 也要能触发。
        Assert.Equal(WinVKeyDecision.Pass, Press(filter, down: true, win: false));
        Assert.Equal(WinVKeyDecision.Pass, Press(filter, down: false, win: false));
        Assert.Equal(WinVKeyDecision.Trigger, Press(filter, down: true, win: true));
    }

    [Fact]
    public void TakeoverIsOffByDefaultAndRoundTrips()
    {
        Assert.False(SettingsCodec.Decode(new JsonObject()).TakeOverWinV);
        var decoded = SettingsCodec.Decode(SettingsCodec.Parse(SettingsCodec.Encode(new AppSettings { TakeOverWinV = true })));
        Assert.True(decoded.TakeOverWinV);
    }
}
