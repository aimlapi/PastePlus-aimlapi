using System.Globalization;
using System.Text;
using PastePlus.Core.Models;
using PastePlus.Core.Settings;

namespace PastePlus.Core.Records;

public sealed class ClipboardRejectedException(string reason) : Exception(reason);

/// <summary>把剪贴板内容转换成 <see cref="ClipboardRecord"/>，规则与 mac 版 ClipboardRecordFactory 一致。</summary>
public static class ClipboardRecordFactory
{
    public const int PreviewLength = 240;

    public static ClipboardRecord Create(
        ClipboardPayload payload,
        ClipboardHistoryLimits limits,
        DateTimeOffset now,
        SourceApp? source = null)
    {
        // switch 表达式 + 类型模式：按 payload 的具体类型分支。
        var record = payload switch
        {
            ClipboardPayload.Text text => FromText(text.Value, text.HasRichText, limits, now),
            ClipboardPayload.Image image => FromImage(image.Png, image.RawSnapshot, limits, now),
            ClipboardPayload.Files files => FromFiles(files.Paths, now),
            _ => throw new ArgumentOutOfRangeException(nameof(payload)),
        };
        return record with { SourceName = source?.Name, SourceBundle = source?.Identifier };
    }

    private static ClipboardRecord FromFiles(string[] incoming, DateTimeOffset now)
    {
        var paths = incoming.Where(path => Path.IsPathFullyQualified(path) && !path.Contains('\n')).Take(200).ToArray();
        if (paths.Length == 0) throw new ClipboardRejectedException(L("文件路径为空", "File path list is empty"));
        var text = string.Join('\n', paths);
        return new ClipboardRecord { Kind = ClipboardKind.File, Preview = Prefix(string.Join(L("、", ", "), paths.Select(Path.GetFileName)), PreviewLength), Text = text,
            ContentHash = ContentHasher.Hash(ClipboardKind.File, Encoding.UTF8.GetBytes(text)), CreatedAt = now };
    }

    private static ClipboardRecord FromText(string raw, bool hasRichText, ClipboardHistoryLimits limits, DateTimeOffset now)
    {
        var text = raw.Trim();
        if (text.Length == 0) throw new ClipboardRejectedException(L("文本为空", "Text is empty"));

        var bytes = Encoding.UTF8.GetBytes(text);
        if (bytes.Length > limits.MaximumTextItemBytes) throw new ClipboardRejectedException(L("文本超过单条上限", "Text exceeds single-item size limit"));

        var url = UrlDetector.FirstUrl(text);
        var kind = url is null ? ClipboardKind.Text : ClipboardKind.Link;
        return new ClipboardRecord
        {
            Kind = kind,
            Preview = Prefix(text, PreviewLength),
            Text = text,
            UrlString = url,
            ContentHash = ContentHasher.Hash(kind, bytes),
            CreatedAt = now,
            HasRichText = hasRichText,
        };
    }

    private static ClipboardRecord FromImage(byte[] png, byte[]? rawSnapshot, ClipboardHistoryLimits limits, DateTimeOffset now)
    {
        if (png.Length == 0) throw new ClipboardRejectedException(L("图片为空", "Image is empty"));
        var snapshot = rawSnapshot is { Length: > 0 } ? rawSnapshot : null;
        if ((long)png.Length + (snapshot?.Length ?? 0) > limits.MaximumImageBytes)
            throw new ClipboardRejectedException(L("图片超过单张上限", "Image exceeds single-image size limit"));
        if (!PngInfo.TryReadSize(png, out var width, out var height)) throw new ClipboardRejectedException(L("图片格式无效", "Invalid image format"));
        if ((long)width * height > limits.MaximumImagePixels) throw new ClipboardRejectedException(L("图片超过像素上限", "Image exceeds pixel limit"));

        var hash = snapshot is not null
            ? ContentHasher.Hash(ClipboardKind.Image, [snapshot, png]) + ".source.png"
            : ContentHasher.Hash(ClipboardKind.Image, png) + ".png";
        return new ClipboardRecord
        {
            Kind = ClipboardKind.Image,
            Preview = L($"图片 {FormatBytes(png.Length)}", $"Image {FormatBytes(png.Length)}"),
            ImagePath = hash,
            ContentHash = hash,
            CreatedAt = now,
        };
    }

    /// <summary>按“用户看到的字符”截取，避免把 emoji 或组合字符切成两半。</summary>
    internal static string Prefix(string text, int length)
    {
        var enumerator = StringInfo.GetTextElementEnumerator(text);
        var count = 0;
        while (count < length && enumerator.MoveNext()) count++;
        if (count < length) return text;
        return text[..(enumerator.ElementIndex + enumerator.GetTextElement().Length)];
    }

    /// <summary>十进制单位（1 KB = 1000 字节），与 macOS 文件大小的显示方式一致。</summary>
    public static string FormatBytes(long bytes) => bytes switch
    {
        // InvariantCulture：小数点固定为“.”，不随系统区域设置变成“,”。
        < 1_000 => L($"{bytes} 字节", $"{bytes} B"),
        < 1_000_000 => string.Create(CultureInfo.InvariantCulture, $"{Math.Round(bytes / 1_000.0):0} KB"),
        < 1_000_000_000 => string.Create(CultureInfo.InvariantCulture, $"{bytes / 1_000_000.0:0.#} MB"),
        _ => string.Create(CultureInfo.InvariantCulture, $"{bytes / 1_000_000_000.0:0.##} GB"),
    };
}
