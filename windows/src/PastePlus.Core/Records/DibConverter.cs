using System.Buffers.Binary;

namespace PastePlus.Core.Records;

/// <summary>
/// 剪贴板里的 CF_DIB / CF_DIBV5 只有位图头和像素，没有 BMP 文件头。
/// 补上 14 字节的 BITMAPFILEHEADER 后，就能交给系统图片解码器转成 PNG。
/// </summary>
public static class DibConverter
{
    private const int FileHeaderSize = 14;
    private const int BiBitfields = 3;

    public static byte[]? ToBmpFile(ReadOnlySpan<byte> dib)
    {
        if (dib.Length < 40) return null;
        var headerSize = BinaryPrimitives.ReadInt32LittleEndian(dib);
        if (headerSize < 40 || headerSize > dib.Length) return null;

        var bitCount = BinaryPrimitives.ReadUInt16LittleEndian(dib[14..]);
        var compression = BinaryPrimitives.ReadInt32LittleEndian(dib[16..]);
        var colorsUsed = BinaryPrimitives.ReadInt32LittleEndian(dib[32..]);
        if (bitCount > 32 || colorsUsed < 0) return null;

        // BITMAPINFOHEADER（40 字节）使用 BI_BITFIELDS 时，三个颜色掩码跟在头后面；V4/V5 头已经包含掩码。
        // 但剪贴板里只有 CF_BITMAP 时，系统自动转出来的 CF_DIBV5 会在头后面再放一份掩码，不跳过的话整张图会错开 3 个像素。
        var hasMasksAfterHeader = compression == BiBitfields && (headerSize == 40
            || headerSize >= 52 && dib.Length - headerSize >= 12
                && dib[40..52].ContainsAnyExcept((byte)0) && dib.Slice(headerSize, 12).SequenceEqual(dib[40..52]));
        var masksSize = hasMasksAfterHeader ? 12 : 0;
        // 用 long 计算：位图头来自其他程序，颜色数过大时 int 乘法会溢出成看似合法的偏移。
        long colorTableEntries = colorsUsed > 0 ? colorsUsed : bitCount <= 8 ? 1 << bitCount : 0;
        var pixelOffset = FileHeaderSize + headerSize + masksSize + colorTableEntries * 4;
        if (pixelOffset - FileHeaderSize > dib.Length) return null;

        var file = new byte[FileHeaderSize + dib.Length];
        file[0] = (byte)'B';
        file[1] = (byte)'M';
        BinaryPrimitives.WriteInt32LittleEndian(file.AsSpan(2), file.Length);
        BinaryPrimitives.WriteInt32LittleEndian(file.AsSpan(10), (int)pixelOffset);
        dib.CopyTo(file.AsSpan(FileHeaderSize));
        if (bitCount == 32 && headerSize >= 56 && BinaryPrimitives.ReadUInt32LittleEndian(dib[52..]) == 0xFF000000)
        {
            long width = BinaryPrimitives.ReadInt32LittleEndian(dib[4..]);
            long height = Math.Abs((long)BinaryPrimitives.ReadInt32LittleEndian(dib[8..]));
            var available = file.Length - pixelOffset;
            if (width > 0 && height > 0 && width <= available / 4 / height)
                MakeOpaqueIfFullyTransparent(file.AsSpan((int)pixelOffset, (int)(width * height * 4)));
        }
        return file;
    }

    /// <summary>
    /// 有些程序（以及系统从旧格式自动转换时）声明了透明通道，却把每个像素的透明度都留成 0，
    /// 照字面解码会得到一张完全看不见的图。整张都是 0 时按不透明处理；只要有一个像素不为 0 就保持原样。
    /// </summary>
    private static void MakeOpaqueIfFullyTransparent(Span<byte> bgra)
    {
        for (var index = 3; index < bgra.Length; index += 4)
        {
            if (bgra[index] != 0) return;
        }
        for (var index = 3; index < bgra.Length; index += 4) bgra[index] = 0xFF;
    }
}
