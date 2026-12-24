namespace PastePlus.Core.Records;

/// <summary>从剪贴板读到、尚未入库的内容。图片统一为 PNG 字节。</summary>
public abstract record ClipboardPayload
{
    private ClipboardPayload() { }

    /// <summary>读到这份内容时剪贴板的变更序号；不是从剪贴板读来的为 0。</summary>
    public uint Sequence { get; init; }

    /// <summary>复制它的应用声明了不要送到其他设备。</summary>
    public bool IsLocalOnly { get; init; }

    public sealed record Text(string Value, bool HasRichText = false) : ClipboardPayload
    {
        /// <summary>随文字一起复制的其他格式。历史不存这些，只有跨设备同步开着时才读。</summary>
        public ClipboardTextFormats? Formats { get; init; }
    }

    public sealed record Image(byte[] Png, byte[]? RawSnapshot = null) : ClipboardPayload
    {
        /// <summary>剪贴板上只有这个图片文件、没有图像本身。历史按图片记录，在其他设备上则应该能粘贴出文件。</summary>
        public string? SourceFile { get; init; }
    }

    public sealed record Files(string[] Paths) : ClipboardPayload;
}

/// <param name="Html">UTF-8 编码的网页内容，不带 Windows 剪贴板要的文件头，见 <see cref="ClipboardHtml"/>。</param>
public sealed record ClipboardTextFormats(byte[]? Html, byte[]? Rtf, string? Url);

/// <summary>内容来源应用。</summary>
public sealed record SourceApp(string? Name, string? Identifier);
