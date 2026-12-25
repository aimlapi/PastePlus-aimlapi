namespace PastePlus.Sync;

/// <summary>
/// 一条连接上要过、还没到的内容块，按要的先后排列。
///
/// 同时要几块看线路快慢：从要到收到不到 2 秒就多要一块，超过 4 秒就少要一块。
/// 一次要得太多，后来的复制就得排在几兆旧内容后面，慢线路上一等就是几分钟。
/// </summary>
internal sealed class SyncFetchQueue
{
    private const int Widest = 16;

    private readonly List<(string Blob, long Index, double AskedAt)> _pending = [];

    /// <summary>最多同时要几块。</summary>
    public int Window { get; private set; } = 1;

    public int Count => _pending.Count;

    /// <summary>接下来应该到的那一块。</summary>
    public (string Blob, long Index)? Next => _pending.Count == 0 ? null : (_pending[0].Blob, _pending[0].Index);

    public void Ask(string blob, long index, double now) => _pending.Add((blob, index, now));

    public void Arrived(string blob, long index, double now)
    {
        var position = _pending.FindIndex(item => item.Blob == blob && item.Index == index);
        if (position < 0) return;
        var waited = now - _pending[position].AskedAt;
        _pending.RemoveAt(position);
        if (waited < 2) Window = Math.Min(Window + 1, Widest); else if (waited > 4) Window = Math.Max(Window - 1, 1);
    }
}

/// <summary>最近半分钟到一分钟的平均速度。</summary>
internal sealed class SyncTransferPace
{
    private const double Span = 30;

    private (double Time, long Bytes)? _first;
    private (double Time, long Bytes)? _second;
    private (double Time, long Bytes) _latest;

    /// <summary>收到的总字节数变了就记一次。中间停过半分钟以上的，从头算起。</summary>
    public void Note(long bytes, double now)
    {
        if (now - _latest.Time > Span) (_first, _second) = (null, null);
        _latest = (now, bytes);
        if (_first is null) _first = _latest;
        else if (now - (_second ?? _first).Value.Time >= Span) (_first, _second) = (_second ?? _first, _latest);
    }

    /// <summary>每秒多少字节。刚开始几秒说不准，返回 null。</summary>
    public long? BytesPerSecond(double now) =>
        _first is { } first && now - first.Time >= 3 ? (long)((_latest.Bytes - first.Bytes) / (now - first.Time)) : null;
}
