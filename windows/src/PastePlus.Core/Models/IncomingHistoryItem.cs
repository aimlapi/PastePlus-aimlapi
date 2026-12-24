namespace PastePlus.Core.Models;

/// <summary>
/// 正在从另一台设备接收、还没传完的内容。先在历史里占住位置，不能粘贴；传完后原地换成真正的记录。
/// 对应 mac 的 IncomingHistoryItem。
/// </summary>
/// <param name="title">文件名。文字和图片传完之前看不到内容，写成“一张图片”这样。</param>
/// <param name="source">“设备名 · 应用名”。</param>
public sealed class IncomingHistoryItem(ClipboardKind kind, string title, string source, DateTimeOffset startedAt)
{
    /// <summary>传完后的记录沿用这个编号，除非历史里已经有同样的内容。</summary>
    public Guid Id { get; } = Guid.NewGuid();
    public ClipboardKind Kind { get; } = kind;
    public string Title { get; } = title;
    public string Source { get; } = source;
    public DateTimeOffset StartedAt { get; } = startedAt;

    /// <summary>传完后存进历史的那条记录。在后台线程上填写，先于历史变化的通知。</summary>
    public ClipboardRecord? Record { get; internal set; }
}
