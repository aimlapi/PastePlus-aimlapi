namespace PastePlus.Core.Records;

/// <summary>从剪贴板读到、尚未入库的内容。图片统一为 PNG 字节。</summary>
public abstract record ClipboardPayload
{
    private ClipboardPayload() { }

    public sealed record Text(string Value, bool HasRichText = false) : ClipboardPayload;

    public sealed record Image(byte[] Png, byte[]? RawSnapshot = null) : ClipboardPayload;
    public sealed record Files(string[] Paths) : ClipboardPayload;
}

/// <summary>内容来源应用。</summary>
public sealed record SourceApp(string? Name, string? Identifier);
