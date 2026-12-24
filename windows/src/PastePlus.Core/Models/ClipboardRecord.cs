using PastePlus.Core.Records;

namespace PastePlus.Core.Models;

public enum ClipboardKind
{
    Text,
    Link,
    Image,
    File,
}

public static class ClipboardKindNames
{
    // 数据库里存小写字符串，与 mac 版保持一致。
    public static string ToStorage(this ClipboardKind kind) => kind switch
    {
        ClipboardKind.Text => "text",
        ClipboardKind.Link => "link",
        ClipboardKind.Image => "image",
        ClipboardKind.File => "file",
        _ => throw new ArgumentOutOfRangeException(nameof(kind)),
    };

    public static ClipboardKind FromStorage(string value) => value switch
    {
        "link" => ClipboardKind.Link,
        "image" => ClipboardKind.Image,
        "file" => ClipboardKind.File,
        _ => ClipboardKind.Text,
    };
}

/// <summary>一条剪贴板历史。字段与 mac 版 ClipboardRecord 一一对应。</summary>
/// <remarks>
/// record 是“值语义”的类：自动生成相等比较，修改时用 <c>record with { ... }</c> 得到新对象。
/// </remarks>
public sealed record ClipboardRecord
{
    public Guid Id { get; init; } = Guid.NewGuid();
    public required ClipboardKind Kind { get; init; }
    public required string Preview { get; init; }
    public string? Text { get; init; }
    public string? UrlString { get; init; }
    /// <summary>相对 Images 目录的文件名。</summary>
    public string? ImagePath { get; init; }
    public string? SourceName { get; init; }
    /// <summary>来源应用的唯一标识：Windows 上是 exe 完整路径。</summary>
    public string? SourceBundle { get; init; }
    /// <summary>从其他设备同步过来的，是在哪台设备上复制的。</summary>
    public SourceDevice? SourceDevice { get; init; }
    public required string ContentHash { get; init; }
    public required DateTimeOffset CreatedAt { get; init; }
    public DateTimeOffset? LastUsedAt { get; init; }
    public DateTimeOffset? FavoritedAt { get; init; }
    /// <summary>图片记录的后台离线 OCR 文本（独立于 Text，不计入文本容量预算）。</summary>
    public string? OcrText { get; init; }
    /// <summary>最近一次尝试图片 OCR 索引的时间。</summary>
    public DateTimeOffset? OcrIndexedAt { get; init; }
    /// <summary>复制时系统剪贴板是否同时包含富文本格式（HTML / RTF）。</summary>
    public bool HasRichText { get; init; }

    public SourceApp Source
    {
        get => new(SourceName, SourceBundle, SourceDevice);
        init => (SourceName, SourceBundle, SourceDevice) = (value.Name, value.Identifier, value.Device);
    }

    public bool IsFavorite => FavoritedAt is not null;
    public string[] FilePaths => Kind == ClipboardKind.File ? (Text ?? "").Split('\n', StringSplitOptions.RemoveEmptyEntries) : [];
}
