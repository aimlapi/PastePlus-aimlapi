using PastePlus.Core.Models;
using PastePlus.Core.Search;

namespace PastePlus.Core.Presentation;

/// <summary>历史列表里的一项：一条记录，或者一份还没传完的内容。两者只有一个不为空。</summary>
public readonly record struct HistoryEntry(ClipboardRecord? Record, IncomingHistoryItem? Incoming);

/// <summary>
/// 把没传完的内容插进一页页读出来的记录里：按开始接收的时间排；搜索结果按匹配程度排，它们放在最前面。
/// 规则与 mac 的 HistoryPanelItems 一致。
/// </summary>
public sealed class HistoryTimeline
{
    private readonly bool _isSearching;
    /// <summary>还没轮到的，新的在前。</summary>
    private readonly List<IncomingHistoryItem> _waiting;

    public HistoryTimeline(HistoryQuery query, IEnumerable<IncomingHistoryItem> incoming)
    {
        var needle = SearchText.Normalize(query.Text);
        _isSearching = needle.Length > 0;
        _waiting = [.. incoming
            .Where(item => !query.FavoritesOnly && Matches(item.Kind, query.Filter)
                && SearchText.Matches(needle, SearchText.Normalize($"{item.Title} {item.Source.Label}")))
            .OrderByDescending(item => item.StartedAt)];
    }

    /// <summary>从第一页开始按顺序调用。比这一页都早的，留到后面的页再插。</summary>
    public IReadOnlyList<HistoryEntry> Append(HistoryPage page)
    {
        // 记录已经列出来了，占位的卡片让开。
        if (_waiting.Count > 0)
        {
            var listed = page.Records.Select(record => record.Id).ToHashSet();
            _waiting.RemoveAll(item => listed.Contains(item.Record?.Id ?? item.Id));
        }
        List<HistoryEntry> entries = new(page.Records.Count + _waiting.Count);
        foreach (var record in page.Records)
        {
            while (_waiting.Count > 0 && (_isSearching || _waiting[0].StartedAt >= record.CreatedAt)) AddWaiting();
            entries.Add(new HistoryEntry(record, null));
        }
        while (!page.HasMore && _waiting.Count > 0) AddWaiting();
        return entries;

        void AddWaiting()
        {
            entries.Add(new HistoryEntry(null, _waiting[0]));
            _waiting.RemoveAt(0);
        }
    }

    private static bool Matches(ClipboardKind kind, HistoryFilter filter) => filter switch
    {
        HistoryFilter.All => true,
        HistoryFilter.Text => kind == ClipboardKind.Text,
        HistoryFilter.Link => kind == ClipboardKind.Link,
        HistoryFilter.Image => kind == ClipboardKind.Image,
        HistoryFilter.TextAndLink => kind is ClipboardKind.Text or ClipboardKind.Link,
        HistoryFilter.File => kind == ClipboardKind.File,
        _ => false,
    };
}
