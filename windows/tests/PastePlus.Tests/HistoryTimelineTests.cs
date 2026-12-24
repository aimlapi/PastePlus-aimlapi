using PastePlus.Core.Models;
using PastePlus.Core.Presentation;
using PastePlus.Core.Records;
using PastePlus.Core.Settings;

namespace PastePlus.Tests;

/// <summary>还没传完的内容在历史列表里站在哪里。规则与 mac 的 HistoryPanelItems 一致。</summary>
public sealed class HistoryTimelineTests
{
    private static readonly DateTimeOffset Start = new(2026, 12, 23, 8, 0, 0, TimeSpan.Zero);

    private readonly ClipboardRecord _newest = Record("最近的", 30);
    private readonly ClipboardRecord _oldest = Record("最早的", 10);
    private readonly IncomingHistoryItem _movie = Incoming(ClipboardKind.File, "演示.mp4", 20);
    private readonly IncomingHistoryItem _picture = Incoming(ClipboardKind.Image, "一张图片", 40);

    private static ClipboardRecord Record(string text, int seconds) =>
        ClipboardRecordFactory.Create(new ClipboardPayload.Text(text), ClipboardHistoryLimits.Default, Start.AddSeconds(seconds));

    private static IncomingHistoryItem Incoming(ClipboardKind kind, string title, int seconds) =>
        new(kind, title, new SourceApp("访达", "com.apple.finder", new SourceDevice("mac", "MacBook Air")), Start.AddSeconds(seconds));

    private static IEnumerable<object?> Items(IEnumerable<HistoryEntry> entries) => entries.Select(entry => (object?)entry.Record ?? entry.Incoming);

    private IEnumerable<object?> List(HistoryQuery query, params ClipboardRecord[] records) =>
        Items(new HistoryTimeline(query, [_movie, _picture]).Append(new HistoryPage(records, HasMore: false, records.Length)));

    [Fact]
    public void UnfinishedContentSitsWhereItWasCopied()
    {
        Assert.Equal([_picture, _newest, _movie, _oldest], List(new HistoryQuery(), _newest, _oldest));
        Assert.Equal([_picture, _movie], List(new HistoryQuery()));
    }

    [Fact]
    public void FiltersAndSearchApply()
    {
        Assert.Equal([_picture], List(new HistoryQuery(Filter: HistoryFilter.Image)));
        Assert.Equal([_movie], List(new HistoryQuery(Filter: HistoryFilter.File)));
        foreach (var filter in new[] { HistoryFilter.Text, HistoryFilter.Link, HistoryFilter.TextAndLink }) Assert.Empty(List(new HistoryQuery(Filter: filter)));
        Assert.Empty(List(new HistoryQuery(FavoritesOnly: true)));
        // 搜索结果按匹配程度排，没传完的放在最前面；用设备名也能搜到。
        Assert.Equal([_movie, _newest, _oldest], List(new HistoryQuery("演示"), _newest, _oldest));
        Assert.Equal([_picture, _movie], List(new HistoryQuery("air")));
        Assert.Empty(List(new HistoryQuery("没有这个")));
    }

    /// <summary>列表一页页读出来，比这一页都早的留到后面的页。</summary>
    [Fact]
    public void LaterPagesGetTheirShare()
    {
        var timeline = new HistoryTimeline(new HistoryQuery(), [_movie, _picture, Incoming(ClipboardKind.File, "很早的", 0)]);
        Assert.Equal([_picture, _newest], Items(timeline.Append(new HistoryPage([_newest], HasMore: true, 2))));
        var last = Items(timeline.Append(new HistoryPage([_oldest], HasMore: false, 2))).ToList();
        Assert.Equal([_movie, _oldest], last.Take(2));
        Assert.Equal("很早的", Assert.IsType<IncomingHistoryItem>(Assert.Single(last.Skip(2))).Title);
    }

    /// <summary>传完以后，记录列出来之前卡片一直占着位置，列出来之后立刻让开：既不会少一张，也不会多一张。</summary>
    [Fact]
    public void FinishedContentTakesOverItsPlace()
    {
        var finished = Record("传完的", 20) with { Id = _movie.Id };
        Assert.Equal([_picture, _newest, finished, _oldest], List(new HistoryQuery(), _newest, finished, _oldest));
        _movie.Record = finished;
        Assert.Equal([_picture, _newest, _movie, _oldest], List(new HistoryQuery(), _newest, _oldest));
        Assert.Equal([_picture, _newest, finished, _oldest], List(new HistoryQuery(), _newest, finished, _oldest));
        // 历史里本来就有同样的内容，沿用的是那条的编号。
        _movie.Record = _newest;
        Assert.Equal([_picture, _newest, _oldest], List(new HistoryQuery(), _newest, _oldest));
    }
}
