using System.Globalization;
using System.Security.Cryptography;
using System.Text;

namespace PastePlus.Sync;

/// <summary>
/// 规范内容指纹：用来认出「同一份内容又从别的渠道回来了」。
///
/// 不能用历史记录的 ContentHash：两个平台对链接的判定、图片的转码方式不同，同一份内容算出来不一样。
/// 图片和文件的指纹分两段，用点隔开：前一段是「族」，搬运工具改写之后通常还是一样的。
/// </summary>
public static class SyncFingerprint
{
    /// <summary>两端必须用同一份空白字符表，系统自带的 Trim 在 macOS 和 Windows 上范围不同。</summary>
    private static bool IsBlank(char character) => character is (>= '\u0009' and <= '\u000D') or '\u0020' or '\u0085' or '\u00A0' or '\u1680'
        or (>= '\u2000' and <= '\u200B') or '\u2028' or '\u2029' or '\u202F' or '\u205F' or '\u3000' or '\uFEFF';

    /// <summary>统一换行、去掉首尾空白，和历史记录现有的处理一致。</summary>
    internal static string CanonicalText(string text)
    {
        var (start, end) = (0, text.Length);
        while (start < end && IsBlank(text[start])) start++;
        while (end > start && IsBlank(text[end - 1])) end--;
        return text[start..end].Replace("\r\n", "\n", StringComparison.Ordinal).Replace('\r', '\n');
    }

    public static string Text(string text) => Finish("t|", Encoding.UTF8.GetBytes(CanonicalText(text)));

    /// <summary>
    /// 解码成像素后再算，同一张图存成 PNG 或 BMP 得到同一个指纹。
    /// <paramref name="rgba"/> 每个像素 4 字节，颜色已经乘过透明度。
    /// </summary>
    public static string Pixels(int width, int height, ReadOnlySpan<byte> rgba)
    {
        var size = string.Create(CultureInfo.InvariantCulture, $"{width}x{height}");
        return $"i{size}.{Finish($"i|{size}|", rgba)}";
    }

    /// <summary>
    /// 只看最外层的文件和文件夹。副本保留原修改时间，所以换了存放位置仍然是同一个指纹。
    /// 「族」不看修改时间：虚拟机之类的工具每搬一次都会换掉它。
    /// </summary>
    internal static string Files(IEnumerable<SyncFileItem> items)
    {
        var top = items.Where(item => item.IsTopLevel).ToList();
        var family = Digest(item => string.Create(CultureInfo.InvariantCulture, $"{item.Size}"));
        return $"f{family[..16]}.{Digest(item => string.Create(CultureInfo.InvariantCulture, $"{item.Size}|{item.ModifiedMillis / 1000}"))}";

        string Digest(Func<SyncFileItem, string> describe)
        {
            // 按 UTF-8 字节排序：.NET 的字符串按 UTF-16 比较，遇到生僻字和表情时顺序不同。
            var lines = top
                .Select(item => Encoding.UTF8.GetBytes($"{SyncBytes.Nfc(item.Path)}|{(item.IsDirectory ? "d" : describe(item))}\n"))
                .Order(Comparer<byte[]>.Create((a, b) => a.AsSpan(0, a.Length - 1).SequenceCompareTo(b.AsSpan(0, b.Length - 1))))
                .SelectMany(line => line)
                .ToArray();
            return Finish("f|", lines.AsSpan(0, Math.Max(0, lines.Length - 1)));
        }
    }

    /// <summary>图片的尺寸，或一批文件的名称和大小。文字没有，返回 null。</summary>
    internal static string? Family(string fingerprint)
    {
        var dot = fingerprint.IndexOf('.');
        return dot < 0 ? null : fingerprint[..dot];
    }

    private static string Finish(string label, ReadOnlySpan<byte> content)
    {
        using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        hash.AppendData(Encoding.UTF8.GetBytes(label));
        hash.AppendData(content);
        return Convert.ToHexStringLower(hash.GetHashAndReset().AsSpan(0, 16));
    }
}
