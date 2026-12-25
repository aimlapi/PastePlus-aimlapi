using PastePlus.Core.Localization;
using PastePlus.Core.Models;
using PastePlus.Core.Services;
using PastePlus.Core.Settings;
using PastePlus.Sync;

namespace PastePlus.Tests;

/// <summary>从历史里指定发给一台设备：状态、提示，以及两台电脑之间真的发一遍。</summary>
public sealed class OutgoingDeliveryTests : IDisposable
{
    private readonly SyncTestBench _bench = new();
    private readonly IDisposable _language = WithResolvedLanguage(ResolvedAppLanguage.ZhHans);

    public void Dispose()
    {
        _bench.Dispose();
        _language.Dispose();
    }

    private static ClipboardRecord Record(string text, ClipboardKind kind = ClipboardKind.Text, int second = 0) => new()
    {
        Kind = kind, Preview = text, Text = text, ContentHash = text, CreatedAt = DateTimeOffset.UnixEpoch.AddSeconds(second),
    };

    private static (OutgoingDeliveries Deliveries, OutgoingDelivery Delivery, List<Action> Later) Start(params ClipboardRecord[] records)
    {
        List<Action> later = [];
        var deliveries = new OutgoingDeliveries((_, action) => later.Add(action));
        var delivery = new OutgoingDelivery(records, "mini", "Mac mini");
        deliveries.Add(delivery);
        return (deliveries, delivery, later);
    }

    [Fact]
    public void SeveralItemsReportOneProgressAndOneResult()
    {
        ClipboardRecord[] records = [Record("甲"), Record("乙")];
        var (deliveries, delivery, later) = Start(records);
        List<OutgoingPhase> finished = [];
        deliveries.Finished += item => finished.Add(item.Phase);
        var (first, second) = (delivery.TokenOf(records[0].Id), delivery.TokenOf(records[1].Id));
        Assert.Equal(("2 条内容", null), (delivery.Label, delivery.Percent));

        deliveries.Handle(new SyncDeliveryStatus(first, "mini", Total: 100, Completed: 50));
        Assert.Equal((0.25, "25%", 0.5, 0.0), (delivery.Fraction, delivery.Percent, delivery.FractionOf(records[0].Id), delivery.FractionOf(records[1].Id)));
        // 重新连上后对方说的数字可能更小，进度不往回走。
        deliveries.Handle(new SyncDeliveryStatus(first, "mini", Total: 100, Completed: 20));
        Assert.Equal(0.25, delivery.Fraction);

        deliveries.Handle(new SyncDeliveryStatus(first, "mini", Phase: SyncDeliveryPhase.Delivered));
        Assert.Equal((OutgoingPhase.Sending, OutgoingPhase.Delivered), (delivery.Phase, delivery.PhaseOf(records[0].Id)));
        Assert.Null(deliveries.Active(records[0].Id));
        Assert.Same(delivery, deliveries.Active(records[1].Id));

        deliveries.Handle(new SyncDeliveryStatus(second, "mini", Phase: SyncDeliveryPhase.Failed, Failure: SyncError.SourceUnavailable));
        Assert.Equal((OutgoingPhase.Failed, "2 条里有 1 条没送到：原文件已经不在了"), (delivery.Phase, delivery.Failure));
        Assert.Equal([OutgoingPhase.Failed], finished);
        // 有了结果以后，晚到的消息不算数。
        deliveries.Handle(new SyncDeliveryStatus(second, "mini", Phase: SyncDeliveryPhase.Delivered));
        Assert.Equal(OutgoingPhase.Failed, delivery.Phase);

        Assert.Same(delivery, deliveries.ForRecord(records[0].Id));
        Assert.Single(later)();
        Assert.Null(deliveries.ForRecord(records[0].Id));
    }

    [Fact]
    public void SendingAgainReplacesTheEarlierProgress()
    {
        var record = Record("甲");
        var (deliveries, first, later) = Start(record);
        deliveries.Cancel(first.UnfinishedTokens[0]);
        Assert.Equal(OutgoingPhase.Cancelled, first.Phase);
        var second = new OutgoingDelivery([record], "mini", "Mac mini");
        deliveries.Add(second);
        Assert.Single(later)();
        Assert.Same(second, deliveries.ForRecord(record.Id));
    }

    [Theory]
    [InlineData(SyncConnection.Lan, SyncDirectSupport.Ready, null)]
    [InlineData(SyncConnection.Lan, SyncDirectSupport.Off, "那边关了接收")]
    [InlineData(SyncConnection.Tailscale, SyncDirectSupport.Outdated, "需要更新 PastePlus")]
    [InlineData(SyncConnection.Lan, SyncDirectSupport.Unknown, "正在连接…")]
    [InlineData(SyncConnection.Connecting, SyncDirectSupport.Ready, "正在连接…")]
    [InlineData(SyncConnection.Stopped, SyncDirectSupport.Ready, "离线")]
    public void UnavailableDevicesSayWhy(SyncConnection connection, SyncDirectSupport direct, string? reason) =>
        Assert.Equal(reason, OutgoingDeliveries.Obstacle(new SyncDeviceStatus("x", "x", 0, SyncPlatform.Mac, connection, null, direct)));

    [Fact]
    public void NoticesFollowShortcutsAndDirectArrivals()
    {
        List<(TimeSpan Delay, Action Action)> later = [];
        var hud = new SyncHud(() => 0, (delay, action) => later.Add((delay, action)));
        var (deliveries, delivery, _) = Start(Record(@"C:\资料\报告.pdf", ClipboardKind.File));
        deliveries.Changed += hud.Update;
        var refreshes = 0;
        hud.Changed += (_, _) => refreshes++;
        hud.Follow(delivery);
        deliveries.Handle(new SyncDeliveryStatus(delivery.UnfinishedTokens[0], "mini", Total: 100, Completed: 35));
        Assert.Equal(("正在发送到「Mac mini」", "报告.pdf · 35%", 2), (SyncHud.Title(delivery), SyncHud.Detail(delivery), refreshes));
        deliveries.Handle(new SyncDeliveryStatus(delivery.UnfinishedTokens[0], "mini", Phase: SyncDeliveryPhase.Failed, Failure: SyncError.Closed));
        Assert.Equal(("没有送到「Mac mini」", "报告.pdf\n那边离线了", SyncHudIcon.Warning), (SyncHud.Title(delivery), SyncHud.Detail(delivery), SyncHud.Icon(delivery)));
        hud.DidFinish(delivery, isPanelVisible: false);
        // 原地变成结果，不另弹一张。
        Assert.Empty(hud.Messages);
        Assert.Single(later).Action();
        Assert.True(hud.IsEmpty);

        var origin = new SyncClipOrigin("air", "MacBook Air", null);
        SyncIncomingClip Clip(long id) => new(new SyncTimestamp(id, 0, "a1b2c3d4e5f60718"), "f", new SyncClipContent { Kind = SyncClipKind.Text, Text = "x" }, origin, false, IsDirect: true);
        hud.Announce(Clip(1), "书房的 Mac", isOnClipboard: true);
        Assert.Equal(("「书房的 Mac」发来一段文字", "可以粘贴了"), (hud.Messages[0].Title, hud.Messages[0].Detail));
        hud.Announce(Clip(2), "书房的 Mac", isOnClipboard: false);
        Assert.Equal(("「书房的 Mac」发来 2 条内容", "已放进历史，你刚复制的内容没有动"), (Assert.Single(hud.Messages).Title, hud.Messages[0].Detail));
    }

    [Fact]
    public async Task ChosenItemsReachOnlyTheHistoryAndClipboardOfThatComputer()
    {
        var (a, b) = await SyncDesktop.PairAsync(_bench);
        // 自动同步关着，对方也暂停了记录：指定发的照样送到，并且留在历史里。
        a.Settings.Update(settings => settings with { Sync = settings.Sync with { SendsClipboard = false } });
        b.Settings.Update(settings => settings with { IsMonitoringPaused = true });
        await a.Until("可以指定发送", me => me.Controller.DeliveryTargets is [{ TakesDeliveries: true }]);
        foreach (var text in new[] { "第一条", "第二条" })
        {
            a.Copy(text);
            await a.Until($"记下{text}", me => me.Records.Any(record => record.Text == text));
        }
        var delivery = a.Read(me => me.Controller.Send(me.Records, me.Controller.DeliveryTargets[0].Id));
        await a.Until("送到", _ => delivery.Phase == OutgoingPhase.Delivered);
        await b.ReceivedTextAsync("第二条");
        await b.Until("都在历史里", me => me.Records.Count == 2);
        Assert.Equal(["第二条", "第一条"], b.Records.Select(record => record.Text));
        Assert.All(b.Records, record => Assert.Equal("甲 · 记事本", record.Source.Label));
        Assert.Equal("「甲」发来 2 条内容", b.Read(me => Assert.Single(me.Controller.Hud.Messages, message => message.Sender is not null).Title));
        // 自己的剪贴板没有动过。
        Assert.Equal(0, a.Read(me => me.Clipboard.ReceivedCount));
    }

    [Fact]
    public async Task MissingFilesAndCancelledItemsAreReported()
    {
        SyncTestCable? cable = null;
        var (a, b) = await SyncDesktop.PairAsync(_bench, target => cable = _bench.Cable(target));
        a.Settings.Update(settings => settings with { Sync = settings.Sync with { SendsClipboard = false } });
        await a.Until("可以指定发送", me => me.Controller.DeliveryTargets is [{ TakesDeliveries: true }]);
        var device = a.Read(me => me.Controller.DeliveryTargets[0].Id);
        var missing = a.Read(me => me.Controller.Send([Record(Path.Combine(_bench.NewFolder(), "没有了.pdf"), ClipboardKind.File)], device));
        await a.Until("说明原因", _ => missing.Phase == OutgoingPhase.Failed);
        Assert.Equal("原文件已经不在了", missing.Failure);

        cable!.SlowDown(100 << 10);
        var file = Path.Combine(_bench.NewFolder(), "演示.mp4");
        await File.WriteAllBytesAsync(file, System.Security.Cryptography.RandomNumberGenerator.GetBytes(2_000_000));
        var slow = a.Read(me => me.Controller.Send([Record(file, ClipboardKind.File)], device));
        await a.Until("走了一点", _ => slow.Fraction > 0);
        a.Do(me => me.Controller.Cancel(slow));
        Assert.Equal(OutgoingPhase.Cancelled, slow.Phase);
        await b.Until("那边也收起来", me => me.Controller.Incoming.Count == 0 && me.Controller.Hud.Transfers.Count == 0);
        Assert.Empty(b.Records);
    }
}
