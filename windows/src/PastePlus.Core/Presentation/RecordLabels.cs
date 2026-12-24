using PastePlus.Core.Models;

namespace PastePlus.Core.Presentation;

/// <summary>历史卡片上的文字，与 mac 版 HistoryCardContent 保持一致。</summary>
public static class RecordLabels
{
    /// <summary>卡片左上角的类型名。</summary>
    public static string KindTitle(ClipboardRecord record) => record.Kind switch
    {
        ClipboardKind.Link => L("链接", "Link"),
        ClipboardKind.Image => L("图片", "Image"),
        ClipboardKind.File => L("文件", "File"),
        _ => ColorOf(record) is null ? L("文本", "Text") : L("颜色", "Color"),
    };

    /// <summary>来源应用的名字，没有记录时是 null。部分程序的文件描述就是 exe 文件名，显示时去掉 .exe。</summary>
    public static string? AppName(string? recorded)
    {
        var name = recorded?.Trim();
        if (string.IsNullOrEmpty(name)) return null;
        return name.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) && name.Length > 4 ? name[..^4] : name;
    }

    /// <summary>卡片右下角：文本和链接显示字符数，图片显示“图片”，文件显示项目数（mac panelFileSummaryText）。</summary>
    public static string Size(ClipboardRecord record) => record.Kind == ClipboardKind.Image
        ? L("图片", "Image")
        : record.Kind == ClipboardKind.File
            ? L($"{record.FilePaths.Length} 个项目", record.FilePaths.Length == 1 ? "1 item" : $"{record.FilePaths.Length} items")
            : L($"{(record.Text ?? record.UrlString ?? record.Preview).Length} 个字符", $"{(record.Text ?? record.UrlString ?? record.Preview).Length} chars");

    /// <summary>链接卡片显示的域名；解析失败时返回 null。</summary>
    public static string? LinkHost(ClipboardRecord record) =>
        record.Kind == ClipboardKind.Link && Uri.TryCreate(record.UrlString ?? record.Preview, UriKind.Absolute, out var uri) && uri.Host.Length > 0
            ? uri.Host
            : null;

    /// <summary>文本记录只是一个颜色值时，卡片整体用这个颜色填充。长文本不可能是颜色，直接跳过。</summary>
    public static ColorValue? ColorOf(ClipboardRecord record)
    {
        if (record.Kind != ClipboardKind.Text) return null;
        var candidate = record.Text ?? record.Preview;
        return candidate.Length <= 80 && System.Text.Encoding.UTF8.GetByteCount(candidate) <= 80
            ? ColorValue.Parse(candidate)
            : null;
    }
}
