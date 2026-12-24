using PastePlus.Core.Localization;
using PastePlus.Core.Services;
using PastePlus.Sync;

namespace PastePlus.Tests;

public sealed class SyncHudTests
{
    private readonly List<(TimeSpan Delay, Action Action)> _later = [];
    private readonly SyncHud _hud;
    private int _refreshes;

    public SyncHudTests()
    {
        _hud = new SyncHud((delay, action) => _later.Add((delay, action)));
        _hud.Changed += (_, _) => _refreshes++;
    }

    private void RunScheduled()
    {
        var due = _later.ToArray();
        _later.Clear();
        foreach (var (_, action) in due) action();
    }

    private static SyncTimestamp Id(long millis) => new(millis, 0, "a1b2c3d4e5f60718");

    private static SyncTransferStatus Transfer(long id, SyncTransferPhase phase, bool isRequested = false, SyncError? failure = null) =>
        new(Id(id), "书房的 Mac", new SyncClipSummary(SyncClipKind.Files, 3_000_000, ["报告.pdf"], 1), 1_000_000, phase, failure, isRequested);

    private static SyncIncomingClip Clip(long id, params string[] files) =>
        new(Id(id), "f", new SyncClipContent { Kind = files.Length > 0 ? SyncClipKind.Files : SyncClipKind.Text, Files = files }, "x", "书房的 Mac", null, false);

    [Fact]
    public void QuickTransfersStayInvisible()
    {
        _hud.Update(Transfer(1, SyncTransferPhase.Running));
        _hud.DidReceive(Clip(1), isOnClipboard: true);
        _hud.Update(Transfer(1, SyncTransferPhase.Finished));
        RunScheduled();
        Assert.True(_hud.IsEmpty);
        Assert.Equal(0, _refreshes);
    }

    [Fact]
    public void SlowTransfersAppearAndReportTheResult()
    {
        _hud.Update(Transfer(1, SyncTransferPhase.Running));
        _hud.Update(Transfer(1, SyncTransferPhase.Running));
        Assert.Equal(TimeSpan.FromSeconds(1), Assert.Single(_later).Delay);
        RunScheduled();
        Assert.Single(_hud.Transfers);

        _hud.DidReceive(Clip(1, @"C:\报告.pdf"), isOnClipboard: true);
        _hud.Update(Transfer(1, SyncTransferPhase.Finished));
        Assert.Empty(_hud.Transfers);
        var message = Assert.Single(_hud.Messages);
        Assert.Equal(SyncHudIcon.Done, message.Icon);
        Assert.Equal(new SyncHudAction.Reveal(@"C:\报告.pdf"), message.Action);

        SyncHudAction? requested = null;
        _hud.ActionRequested += action => requested = action;
        _hud.Perform(message);
        Assert.Equal(message.Action, requested);
        Assert.True(_hud.IsEmpty);
    }

    [Fact]
    public void RequestedTransfersAppearAtOnceAndFailuresAreExplained()
    {
        _hud.Update(Transfer(1, SyncTransferPhase.Waiting, isRequested: true));
        Assert.Single(_hud.Transfers);
        _hud.Update(Transfer(1, SyncTransferPhase.Failed, isRequested: true, SyncError.DiskFull));
        Assert.Empty(_hud.Transfers);
        Assert.Equal(SyncHudIcon.Warning, Assert.Single(_hud.Messages).Icon);

        // 用户自己取消的不用再提示。
        _hud.Update(Transfer(2, SyncTransferPhase.Running, isRequested: true));
        _hud.Update(Transfer(2, SyncTransferPhase.Cancelled, isRequested: true));
        Assert.Single(_hud.Messages);
    }

    [Fact]
    public void OffersCanBeAcceptedDismissedOrWithdrawn()
    {
        List<string> calls = [];
        _hud.Accepted += id => calls.Add($"accept {id.Millis}");
        _hud.Dismissed += id => calls.Add($"dismiss {id.Millis}");
        foreach (var id in new long[] { 1, 2, 3 })
        {
            _hud.Add(new SyncEvent.Offered(Id(id), "书房的 Mac", null, new SyncClipSummary(SyncClipKind.Files, 1, ["a"], 1)));
        }
        _hud.Accept(Id(1));
        _hud.Dismiss(Id(2));
        _hud.RemoveOffer(Id(3));
        Assert.True(_hud.IsEmpty);
        Assert.Equal(["accept 1", "dismiss 2"], calls);
    }

    [Fact]
    public void MessagesDisappearAndDoNotPileUp()
    {
        _hud.Show("一", null, SyncHudIcon.Device);
        _hud.Show("二", "说明", SyncHudIcon.Device);
        Assert.Equal([5, 9], _later.Select(item => item.Delay.TotalSeconds));
        _hud.Show("三", null, SyncHudIcon.Device);
        _hud.Show("四", null, SyncHudIcon.Device);
        Assert.Equal(["二", "三", "四"], _hud.Messages.Select(message => message.Title));
        _hud.Show("三", null, SyncHudIcon.Device);
        Assert.Equal(["二", "四", "三"], _hud.Messages.Select(message => message.Title));
        RunScheduled();
        Assert.True(_hud.IsEmpty);
    }

    [Fact]
    public void LongNamesKeepTheExtension()
    {
        var name = new string('长', 40) + ".xlsx";
        var one = SyncHud.Label(new SyncClipSummary(SyncClipKind.Files, 1, [name], 1));
        Assert.EndsWith(".xlsx", one, StringComparison.Ordinal);
        Assert.Equal(35, one.Length);
        var several = new SyncClipSummary(SyncClipKind.Files, 1, [name, "b", "c"], 3);
        using (WithResolvedLanguage(ResolvedAppLanguage.ZhHans)) Assert.EndsWith("等 3 个", SyncHud.Label(several), StringComparison.Ordinal);
        using (WithResolvedLanguage(ResolvedAppLanguage.En)) Assert.EndsWith("and 2 more", SyncHud.Label(several), StringComparison.Ordinal);
    }
}
