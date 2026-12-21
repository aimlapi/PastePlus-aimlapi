using PastePlus.Core.Records;
using PastePlus.Core.Settings;

namespace PastePlus.Core.Platform;

/// <summary>当前系统剪贴板中的纯文本快照，供全局“粘贴为纯文本”与“清除当前剪贴板格式”使用。</summary>
public sealed record PlainTextClipboardSnapshot(string Text, bool HadRichFormatting);

/// <summary>系统剪贴板。由 PastePlus.Native 实现，测试里用假实现替代。</summary>
public interface IClipboard
{
    /// <summary>剪贴板内容变化时触发，可能在任意线程上回调。</summary>
    event EventHandler? Changed;

    /// <summary>
    /// 读取当前内容。遇到以下情况返回 null：敏感内容（密码管理器标记）、
    /// PastePlus 自己刚写入的内容、不支持的格式、超出 <paramref name="limits"/> 字节上限的图片。
    /// 文本或位图在读入内存或解码前就明显超过上限时抛出 <see cref="ClipboardRejectedException"/>，
    /// 避免为必然被拒绝的内容分配大块内存。
    /// </summary>
    Task<ClipboardPayload?> ReadAsync(ClipboardHistoryLimits limits);

    /// <summary>
    /// 直接读取当前系统剪贴板的纯文本（忽略 PastePlus 自身序号），
    /// 敏感内容、文件、纯图片或设计软件图稿返回 null。
    /// </summary>
    Task<PlainTextClipboardSnapshot?> ReadCurrentPlainTextAsync() => Task.FromResult<PlainTextClipboardSnapshot?>(null);

    /// <summary>写入文本；写入的内容不会被当成新的历史记录。</summary>
    void WriteText(string text);

    /// <summary>写入 PNG 图片；写入的内容不会被当成新的历史记录。</summary>
    Task WriteImageAsync(byte[] png);

    /// <summary>按原始剪贴板格式快照恢复可编辑内容；失败时默认回退为普通 PNG。</summary>
    Task WriteImageSnapshotAsync(byte[] snapshot, byte[] previewPng) => WriteImageAsync(previewPng);

    void WriteFiles(string[] paths) => throw new NotSupportedException("当前剪贴板不支持文件");
}
