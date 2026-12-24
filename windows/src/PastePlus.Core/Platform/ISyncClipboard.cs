using PastePlus.Core.Records;
using PastePlus.Core.Services;
using PastePlus.Sync;

namespace PastePlus.Core.Platform;

/// <summary>跨设备同步还要用到的剪贴板功能。和 <see cref="IClipboard"/> 是同一个对象，由 PastePlus.Native 实现。</summary>
/// <remarks>除 <see cref="PrepareAsync"/> 外都只在界面线程上调用。</remarks>
public interface ISyncClipboard
{
    /// <summary>剪贴板内容变化时触发，在界面线程上。</summary>
    event EventHandler? Changed;

    /// <summary>通过 <see cref="IClipboard"/> 写进了内容，例如从历史粘贴，在界面线程上。</summary>
    event EventHandler<ClipboardPayload>? Written;

    /// <summary>剪贴板每变化一次就变大的序号。</summary>
    uint Sequence { get; }

    /// <summary>处理到哪个序号了：读过的、自己写的都算。和 <see cref="Sequence"/> 不同，说明还有没看到的复制。</summary>
    uint SeenSequence { get; }

    /// <summary>不读直接跳过，例如暂停监听期间的复制。</summary>
    void SkipUnseen();

    /// <summary>读文字时是否连同网页格式、RTF 一起读出来，见 <see cref="ClipboardPayload.Text.Formats"/>。</summary>
    bool ReadsFormats { get; set; }

    /// <summary>PastePlus 刚把历史里的内容写进剪贴板，马上要粘贴。这时不能换掉它。</summary>
    bool IsAboutToPaste { get; }

    /// <summary>转换成可以直接写进剪贴板的样子。图片要重新编码，可能要几百毫秒，所以和写入分开。</summary>
    Task<IReadOnlyList<ClipboardRawFormatEntry>> PrepareAsync(ClipboardPayload payload);

    /// <summary>
    /// 写入其他设备的内容，不会被当成本机的新复制，也不让系统的云剪贴板再传到别处。
    /// 剪贴板被占用，或者 <see cref="SeenSequence"/> 之后又有新的复制时，不写，返回 false。
    /// </summary>
    bool TryWrite(IReadOnlyList<ClipboardRawFormatEntry> entries);

    /// <summary>写入恢复码之类的机密：不进历史，不发给其他设备，也提示别的剪贴板工具不要记录。</summary>
    bool TryWriteSecret(string text);
}

/// <summary>跨设备同步要靠系统做的其他事。由 PastePlus.Native 实现，测试里用假实现替代。</summary>
public interface ISyncPlatform
{
    /// <summary>剪贴板刚变化时调用：这台电脑上的人在做什么，又是哪个程序写入的。</summary>
    ClipboardActivity Activity();

    /// <summary>多久没有人动过这台电脑。</summary>
    double SecondsSinceInput();

    /// <summary>把图片解码后算指纹；解不开时返回 null。</summary>
    string? Fingerprint(SyncImage image);

    /// <summary>转成 PNG；解不开时返回 null。</summary>
    Task<byte[]?> ToPngAsync(byte[] image);
}
