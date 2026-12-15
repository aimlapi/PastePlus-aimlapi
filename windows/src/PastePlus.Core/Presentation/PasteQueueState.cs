using PastePlus.Core.Models;

namespace PastePlus.Core.Presentation;

public enum PasteQueueOrder
{
    Fifo,
    Lifo,
}

/// <summary>
/// 顺序粘贴队列的纯状态机（正序 FIFO / 倒序 LIFO），与 macOS 版 PasteQueueState 对齐。
/// </summary>
public sealed class PasteQueueState
{
    private readonly List<ClipboardRecord> _items = [];

    public PasteQueueOrder Order { get; private set; } = PasteQueueOrder.Fifo;
    public int Cursor { get; private set; }
    public IReadOnlyList<ClipboardRecord> Items => _items;

    public bool IsActive => _items.Count > 0 && Cursor < _items.Count;
    public int TotalCount => _items.Count;
    public int RemainingCount => Math.Max(0, _items.Count - Cursor);
    public int CurrentPositionOneBased => IsActive ? Cursor + 1 : 0;
    public ClipboardRecord? CurrentRecord => IsActive ? _items[Cursor] : null;

    public void Enqueue(IReadOnlyList<ClipboardRecord> records, PasteQueueOrder order)
    {
        _items.Clear();
        Cursor = 0;
        if (records.Count == 0) return;

        Order = order;
        if (order == PasteQueueOrder.Lifo)
        {
            for (var i = records.Count - 1; i >= 0; i--)
                _items.Add(records[i]);
        }
        else
        {
            _items.AddRange(records);
        }
    }

    public void ToggleOrder()
    {
        if (!IsActive) return;
        var remaining = _items.Skip(Cursor).Reverse().ToList();
        _items.Clear();
        _items.AddRange(remaining);
        Cursor = 0;
        Order = Order == PasteQueueOrder.Fifo ? PasteQueueOrder.Lifo : PasteQueueOrder.Fifo;
    }

    public ClipboardRecord? Advance()
    {
        var current = CurrentRecord;
        if (current is null) return null;
        Cursor++;
        if (Cursor >= _items.Count) Clear();
        return current;
    }

    public void Skip() => _ = Advance();

    public void Clear()
    {
        _items.Clear();
        Cursor = 0;
    }
}
