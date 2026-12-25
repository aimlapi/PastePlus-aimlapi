using System.Text;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Records;
using PastePlus.Sync;

namespace PastePlus.Core.Services;

/// <summary>剪贴板内容和同步内容的互相转换。对应 mac 的 ClipboardSyncContent。</summary>
public static class ClipboardSyncContent
{
    /// <summary>文字超过这个长度就不再读附带格式：Excel 之类的应用要现场生成，大选区要等很久。</summary>
    public const int MaximumFormattedTextLength = 256 << 10;
    /// <summary>附带格式各自的上限。超过就只同步文字，免得一段话因为内嵌图片迟迟不能粘贴。</summary>
    public const int MaximumFormatBytes = 2 << 20;
    private const int MaximumNativeBytes = 20 << 20;

    private const uint UnicodeText = 13;
    private const uint DropFiles = 15;

    public static SyncClipContent Outgoing(ClipboardPayload payload) => payload switch
    {
        // 传输时换行统一成 LF，由收到的一端换成自己系统的写法。
        ClipboardPayload.Text text => new SyncClipContent
        {
            Kind = SyncClipKind.Text, Text = text.Value.Replace("\r\n", "\n", StringComparison.Ordinal),
            Html = text.Formats?.Html, Rtf = text.Formats?.Rtf, Url = text.Formats?.Url,
        },
        ClipboardPayload.Image { SourceFile: { } file } => new SyncClipContent { Kind = SyncClipKind.Files, Files = [file] },
        ClipboardPayload.Image image => new SyncClipContent
        {
            Kind = SyncClipKind.Image, Image = new SyncImage("image/png", image.Png),
            Native = image.RawSnapshot is { Length: <= MaximumNativeBytes } native ? native : null,
        },
        ClipboardPayload.Files files => new SyncClipContent { Kind = SyncClipKind.Files, Files = files.Paths },
        _ => throw new ArgumentOutOfRangeException(nameof(payload)),
    };

    /// <summary>收到的内容，写剪贴板和记历史都用它。没有这台电脑能用的内容时返回 null。</summary>
    public static async Task<ClipboardPayload?> IncomingAsync(SyncClipContent content, Func<byte[], Task<byte[]?>> toPng)
    {
        switch (content.Kind)
        {
            case SyncClipKind.Text when content.Text is { Length: > 0 } text:
                return new ClipboardPayload.Text(WindowsLineEndings(text), content.Html is not null || content.Rtf is not null)
                {
                    Formats = new ClipboardTextFormats(content.Html, content.Rtf, content.Url),
                };
            case SyncClipKind.Image when content.Image is { } image:
                var png = image.Type == "image/png" ? image.Data : await toPng(image.Data);
                if (png is null) Log.Warn($"同步：收到的 {image.Type} 图片解不开");
                return png is null ? null : new ClipboardPayload.Image(png, content.Native);
            case SyncClipKind.Files when content.Files.Count > 0:
                return new ClipboardPayload.Files([.. content.Files]);
            default:
                return null;
        }
    }

    /// <summary>
    /// 文字和文件写进剪贴板的样子，内容越丰富的格式越靠前。图片要靠系统转换成位图，由 Native 处理，这里返回 null。
    /// </summary>
    public static IReadOnlyList<ClipboardRawFormatEntry>? Entries(ClipboardPayload payload)
    {
        List<ClipboardRawFormatEntry> entries = [];
        switch (payload)
        {
            case ClipboardPayload.Text text:
                if (text.Formats?.Html is { Length: > 0 } html) Add("HTML Format", ClipboardHtml.Wrap(html));
                // RTF 末尾补一个 0：有的程序把它当成字符串来读。
                if (text.Formats?.Rtf is { Length: > 0 } rtf) Add("Rich Text Format", [.. rtf, 0]);
                if (text.Formats?.Url is { Length: > 0 } url) Add("UniformResourceLocatorW", Terminated(url));
                entries.Add(new ClipboardRawFormatEntry(UnicodeText, null, ClipboardRawFormatFlags.None, Terminated(text.Value)));
                return entries;
            case ClipboardPayload.Files files:
                entries.Add(new ClipboardRawFormatEntry(DropFiles, null, ClipboardRawFormatFlags.None, DropFileList(files.Paths)));
                // 粘贴是复制一份，不是移走 PastePlus 收下的那份。
                Add("Preferred DropEffect", BitConverter.GetBytes(1));
                return entries;
            default:
                return null;
        }

        void Add(string name, byte[] data) => entries.Add(new ClipboardRawFormatEntry(0, name, ClipboardRawFormatFlags.None, data));
    }

    /// <summary>CF_HDROP 的内容：20 字节的文件头，后面是每个路径以 0 结尾、最后再多一个 0。</summary>
    public static byte[] DropFileList(IReadOnlyList<string> paths)
    {
        var names = Encoding.Unicode.GetBytes(string.Join('\0', paths) + "\0\0");
        var data = new byte[20 + names.Length];
        BitConverter.GetBytes(20).CopyTo(data, 0);
        BitConverter.GetBytes(1).CopyTo(data, 16); // 路径是 UTF-16
        names.CopyTo(data, 20);
        return data;
    }

    private static byte[] Terminated(string text) => Encoding.Unicode.GetBytes(text + '\0');

    /// <summary>不少 Windows 程序只认 CRLF，单独的 LF 会让整段文字挤在一行。</summary>
    private static string WindowsLineEndings(string text) =>
        text.Replace("\r\n", "\n", StringComparison.Ordinal).Replace("\n", "\r\n", StringComparison.Ordinal);
}
