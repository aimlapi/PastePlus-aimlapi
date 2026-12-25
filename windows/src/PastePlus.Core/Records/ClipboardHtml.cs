using System.Globalization;
using System.Text;

namespace PastePlus.Core.Records;

/// <summary>
/// Windows 剪贴板的“HTML Format”：UTF-8 网页前面有一段文件头，写明网页和选中部分各自的字节位置。
/// 其他系统没有这段文件头，跨设备同步时去掉，收到后再补上。
/// </summary>
public static class ClipboardHtml
{
    private const string StartMarker = "<!--StartFragment-->";
    private const string EndMarker = "<!--EndFragment-->";
    private const int HeaderLength = 105;

    private static readonly UTF8Encoding StrictUtf8 = new(encoderShouldEmitUTF8Identifier: false, throwOnInvalidBytes: true);

    /// <summary>
    /// 取出文件头后面的网页。优先取整个网页而不只是选中部分：Word 等应用把字体和段落样式写在选中部分的外面。
    /// 格式不对时返回 null。
    /// </summary>
    public static byte[]? Extract(ReadOnlySpan<byte> data)
    {
        var fragmentStart = Offset(data, "StartFragment:"u8);
        var fragmentEnd = Offset(data, "EndFragment:"u8);
        var html = Slice(data, Offset(data, "StartHTML:"u8), Offset(data, "EndHTML:"u8));
        if (html.IsEmpty) html = Slice(data, fragmentStart, fragmentEnd);
        html = html.TrimEnd((byte)0);
        if (html.IsEmpty) return null;
        try { _ = StrictUtf8.GetCharCount(html); }
        catch (DecoderFallbackException) { return null; }
        return html.ToArray();
    }

    /// <summary>补上文件头和选中部分的标记。</summary>
    public static byte[] Wrap(ReadOnlySpan<byte> html)
    {
        var page = Marked(Encoding.UTF8.GetString(html));
        var start = HeaderLength + Encoding.UTF8.GetByteCount(page.AsSpan(0, page.IndexOf(StartMarker, StringComparison.Ordinal) + StartMarker.Length));
        var end = HeaderLength + Encoding.UTF8.GetByteCount(page.AsSpan(0, page.LastIndexOf(EndMarker, StringComparison.Ordinal)));
        var header = string.Create(CultureInfo.InvariantCulture,
            $"Version:0.9\r\nStartHTML:{HeaderLength:D10}\r\nEndHTML:{HeaderLength + Encoding.UTF8.GetByteCount(page):D10}\r\nStartFragment:{start:D10}\r\nEndFragment:{end:D10}\r\n");
        // 各家应用都在末尾多放一个 0，有的程序靠它判断结尾。
        return Encoding.UTF8.GetBytes(header + page + "\0");
    }

    /// <summary>保证网页里有且能找到选中部分的标记。</summary>
    private static string Marked(string html)
    {
        var start = html.IndexOf(StartMarker, StringComparison.Ordinal);
        if (start >= 0 && html.LastIndexOf(EndMarker, StringComparison.Ordinal) > start) return html;
        // 只有一半标记的先去掉，免得和下面补上的混在一起。
        html = html.Replace(StartMarker, "", StringComparison.Ordinal).Replace(EndMarker, "", StringComparison.Ordinal);
        var body = html.IndexOf("<body", StringComparison.OrdinalIgnoreCase);
        var bodyStart = body < 0 ? -1 : html.IndexOf('>', body);
        if (bodyStart < 0) return $"<html><body>\r\n{StartMarker}{html}{EndMarker}\r\n</body></html>";
        var bodyEnd = html.LastIndexOf("</body", StringComparison.OrdinalIgnoreCase);
        if (bodyEnd <= bodyStart) bodyEnd = html.Length;
        return html[..(bodyStart + 1)] + StartMarker + html[(bodyStart + 1)..bodyEnd] + EndMarker + html[bodyEnd..];
    }

    private static ReadOnlySpan<byte> Slice(ReadOnlySpan<byte> data, int start, int end) =>
        start > 0 && end > start && end <= data.Length ? data[start..end] : [];

    /// <summary>读文件头里的一个数字；没有或不是数字时返回 -1。文件头很短，不往后面的网页里找。</summary>
    private static int Offset(ReadOnlySpan<byte> data, ReadOnlySpan<byte> key)
    {
        var header = data[..Math.Min(data.Length, 1024)];
        var index = header.IndexOf(key);
        if (index < 0) return -1;
        var digits = header[(index + key.Length)..];
        var length = digits.IndexOfAnyExceptInRange((byte)'0', (byte)'9');
        if (length < 0) length = digits.Length;
        return int.TryParse(digits[..length], NumberStyles.None, CultureInfo.InvariantCulture, out var value) ? value : -1;
    }
}
