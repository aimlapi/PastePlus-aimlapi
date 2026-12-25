using PastePlus.Core.Models;
using PastePlus.Core.Records;
using PastePlus.Core.Settings;

namespace PastePlus.Tests;

public class RecordFactoryTests
{
    private static readonly DateTimeOffset Now = new(2026, 11, 2, 8, 0, 0, TimeSpan.Zero);

    [Fact]
    public void TextIsTrimmedAndClassified()
    {
        var record = ClipboardRecordFactory.Create(new ClipboardPayload.Text("  看看 https://example.com  \n"), ClipboardHistoryLimits.Default, Now);

        Assert.Equal(ClipboardKind.Link, record.Kind);
        Assert.Equal("看看 https://example.com", record.Text);
        Assert.Equal("https://example.com", record.UrlString);
        Assert.Equal(Now, record.CreatedAt);
    }

    [Fact]
    public void BlankTextIsRejected()
    {
        Assert.Throws<ClipboardRejectedException>(() =>
            ClipboardRecordFactory.Create(new ClipboardPayload.Text(" \n\t "), ClipboardHistoryLimits.Default, Now));
    }

    [Fact]
    public void ImageUsesHashAsFileName()
    {
        using var _ = WithResolvedLanguage(PastePlus.Core.Localization.ResolvedAppLanguage.ZhHans);
        var png = TestData.Png(100, 50);
        var record = ClipboardRecordFactory.Create(new ClipboardPayload.Image(png), ClipboardHistoryLimits.Default, Now);

        Assert.Equal(ClipboardKind.Image, record.Kind);
        Assert.EndsWith(".png", record.ContentHash);
        Assert.Equal(record.ContentHash, record.ImagePath);
        Assert.StartsWith("图片 ", record.Preview);
    }

    [Fact]
    public void ImageOverPixelBudgetIsRejected()
    {
        var limits = ClipboardHistoryLimits.Default with { MaximumImagePixels = 1_000_000 };
        Assert.Throws<ClipboardRejectedException>(() =>
            ClipboardRecordFactory.Create(new ClipboardPayload.Image(TestData.Png(2000, 1000)), limits, Now));
    }

    [Fact]
    public void InvalidImageIsRejected()
    {
        Assert.Throws<ClipboardRejectedException>(() =>
            ClipboardRecordFactory.Create(new ClipboardPayload.Image([1, 2, 3]), ClipboardHistoryLimits.Default, Now));
    }

    [Theory]
    [InlineData(999, "999 字节")]
    [InlineData(345_678, "346 KB")]
    [InlineData(1_234_567, "1.2 MB")]
    public void FormatsBytesLikeMacOS(long bytes, string expected)
    {
        using var _ = WithResolvedLanguage(PastePlus.Core.Localization.ResolvedAppLanguage.ZhHans);
        Assert.Equal(expected, ClipboardRecordFactory.FormatBytes(bytes));
    }

    [Fact]
    public void DibGetsBitmapFileHeader()
    {
        // 2x1 的 32 位 BITMAPINFOHEADER，像素紧跟在 40 字节头后面。
        var dib = new byte[40 + 8];
        BitConverter.GetBytes(40).CopyTo(dib, 0);
        BitConverter.GetBytes(2).CopyTo(dib, 4);
        BitConverter.GetBytes(1).CopyTo(dib, 8);
        BitConverter.GetBytes((ushort)1).CopyTo(dib, 12);
        BitConverter.GetBytes((ushort)32).CopyTo(dib, 14);

        var bmp = DibConverter.ToBmpFile(dib)!;

        Assert.Equal((byte)'B', bmp[0]);
        Assert.Equal((byte)'M', bmp[1]);
        Assert.Equal(bmp.Length, BitConverter.ToInt32(bmp, 2));
        Assert.Equal(14 + 40, BitConverter.ToInt32(bmp, 10));
    }

    [Theory]
    [InlineData(0x40000001)] // ×4 在 int 里溢出成 4，看起来像一个合法的颜色表
    [InlineData(-1)]
    public void DibWithBogusColorTableIsRejected(int colorsUsed)
    {
        var dib = new byte[40 + 8];
        BitConverter.GetBytes(40).CopyTo(dib, 0);
        BitConverter.GetBytes(2).CopyTo(dib, 4);
        BitConverter.GetBytes(1).CopyTo(dib, 8);
        BitConverter.GetBytes((ushort)1).CopyTo(dib, 12);
        BitConverter.GetBytes((ushort)32).CopyTo(dib, 14);
        BitConverter.GetBytes(colorsUsed).CopyTo(dib, 32);

        Assert.Null(DibConverter.ToBmpFile(dib));
    }

    [Theory]
    [InlineData(true)] // 系统从 CF_BITMAP 自动转出来的 CF_DIBV5：头里有掩码，后面还有一份
    [InlineData(false)] // 程序自己放的 CF_DIBV5：像素紧跟在头后面
    public void DibSkipsMasksRepeatedAfterTheHeader(bool repeats)
    {
        byte[] masks = [0, 0, 0xFF, 0, 0, 0xFF, 0, 0, 0xFF, 0, 0, 0];
        byte[] pixels = [1, 2, 3, 0xFF, 4, 5, 6, 0xFF];
        var header = new byte[124];
        BitConverter.GetBytes(124).CopyTo(header, 0);
        BitConverter.GetBytes(2).CopyTo(header, 4);
        BitConverter.GetBytes(1).CopyTo(header, 8);
        BitConverter.GetBytes((short)1).CopyTo(header, 12);
        BitConverter.GetBytes((short)32).CopyTo(header, 14);
        BitConverter.GetBytes(3).CopyTo(header, 16);
        masks.CopyTo(header, 40);

        var bmp = DibConverter.ToBmpFile([.. header, .. repeats ? masks : [], .. pixels, 0, 0, 0, 0])!;

        Assert.Equal(pixels, bmp.AsSpan(BitConverter.ToInt32(bmp, 10), pixels.Length));
    }

    [Theory]
    [InlineData(0, 0, 0xFF, 0xFF)] // 声明了透明通道却全是 0：按不透明处理，否则存下来的图完全看不见
    [InlineData(0, 0x80, 0, 0x80)] // 真的有半透明像素：保持原样
    public void DibWithUnusedAlphaChannelBecomesOpaque(byte first, byte second, byte expectedFirst, byte expectedSecond)
    {
        // BITMAPV5HEADER（124 字节）、2×1、32 位、透明掩码 0xFF000000，像素后面跟着不应被改动的附加数据。
        var dib = new byte[124 + 8 + 4];
        BitConverter.GetBytes(124).CopyTo(dib, 0);
        BitConverter.GetBytes(2).CopyTo(dib, 4);
        BitConverter.GetBytes(-1).CopyTo(dib, 8);
        BitConverter.GetBytes((short)1).CopyTo(dib, 12);
        BitConverter.GetBytes((short)32).CopyTo(dib, 14);
        BitConverter.GetBytes(3).CopyTo(dib, 16);
        BitConverter.GetBytes(0xFF000000).CopyTo(dib, 52);
        dib[124 + 3] = first;
        dib[124 + 7] = second;

        var bmp = DibConverter.ToBmpFile(dib)!;

        Assert.Equal(expectedFirst, bmp[14 + 124 + 3]);
        Assert.Equal(expectedSecond, bmp[14 + 124 + 7]);
        Assert.Equal(0, bmp[14 + 124 + 8 + 3]);
        Assert.Equal(0, bmp[14 + 124]);
    }
}
