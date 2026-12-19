using Windows.Graphics.Imaging;
using Windows.Media.Ocr;
using Windows.Storage.Streams;
using System.Runtime.InteropServices;
using System.Text;
using Windows.Storage;

namespace PastePlus.Native.Capture;

/// <summary>系统图片编解码与 OCR，不需要额外渲染库。</summary>
public static class PixelImages
{
    /// <summary>文件钉图按系统方向解码并缩到 1600 像素，非图片返回名称卡片，不读取整份文件。</summary>
    public static Task<byte[]?> FilePinPreviewAsync(string path) => DecodeFileAsync(path, 1600);

    /// <summary>按 EXIF 方向解码图片文件，最长边不超过 <paramref name="maxEdge"/>，输出 PNG；不是图片时返回 null。</summary>
    public static async Task<byte[]?> DecodeFileAsync(string path, int maxEdge)
    {
        if (!File.Exists(path)) return null;
        try
        {
            var file = await StorageFile.GetFileFromPathAsync(Path.GetFullPath(path));
            using var input = await file.OpenReadAsync();
            var decoder = await BitmapDecoder.CreateAsync(input);
            var width = decoder.OrientedPixelWidth;
            var height = decoder.OrientedPixelHeight;
            if (width == 0 || height == 0 || (long)width * height > 200_000_000) return null;
            var scale = Math.Min(1, maxEdge / (double)Math.Max(width, height));
            var transform = new BitmapTransform { ScaledWidth = Math.Max(1, (uint)Math.Round(decoder.PixelWidth * scale)), ScaledHeight = Math.Max(1, (uint)Math.Round(decoder.PixelHeight * scale)) };
            using var bitmap = await decoder.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Straight, transform, ExifOrientationMode.RespectExifOrientation, ColorManagementMode.ColorManageToSRgb);
            var buffer = new Windows.Storage.Streams.Buffer((uint)checked(bitmap.PixelWidth * bitmap.PixelHeight * 4));
            bitmap.CopyToBuffer(buffer);
            using var reader = DataReader.FromBuffer(buffer);
            var pixels = new byte[buffer.Length]; reader.ReadBytes(pixels);
            return await EncodeAsync(pixels, bitmap.PixelWidth, bitmap.PixelHeight);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or COMException or ArgumentException or NotSupportedException)
        {
            return null;
        }
    }

    public static async Task<byte[]> EncodeAsync(byte[] pixels, int width, int height)
    {
        using var stream = new InMemoryRandomAccessStream();
        var encoder = await BitmapEncoder.CreateAsync(BitmapEncoder.PngEncoderId, stream);
        encoder.SetPixelData(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Straight, (uint)width, (uint)height, 96, 96, pixels);
        await encoder.FlushAsync();
        using var reader = new DataReader(stream.GetInputStreamAt(0));
        await reader.LoadAsync((uint)stream.Size);
        var result = new byte[stream.Size];
        reader.ReadBytes(result);
        return result;
    }

    public static async Task<(byte[] Pixels, int Width, int Height)> DecodeAsync(byte[] image)
    {
        using var stream = new InMemoryRandomAccessStream();
        using (var writer = new DataWriter(stream.GetOutputStreamAt(0))) { writer.WriteBytes(image); await writer.StoreAsync(); writer.DetachStream(); }
        stream.Seek(0);
        var decoder = await BitmapDecoder.CreateAsync(stream);
        if ((long)decoder.PixelWidth * decoder.PixelHeight > 80_000_000) throw new InvalidDataException(L("图片超过 8000 万像素，请缩小后重试", "Image exceeds 80 megapixels. Resize and try again."));
        var provider = await decoder.GetPixelDataAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Straight, new BitmapTransform(), ExifOrientationMode.IgnoreExifOrientation, ColorManagementMode.ColorManageToSRgb);
        return (provider.DetachPixelData(), (int)decoder.PixelWidth, (int)decoder.PixelHeight);
    }

    public static async Task<string> RecognizeAsync(byte[] png) =>
        (await RecognizeDetailedAsync(png).ConfigureAwait(false)).Text;

    public static async Task<(string Text, IReadOnlyList<PastePlus.Core.Services.StructuredOcrBlock> Blocks)> RecognizeDetailedAsync(byte[] png)
    {
        var engine = OcrEngine.TryCreateFromUserProfileLanguages() ?? throw new InvalidOperationException(L("请在 Windows 设置 → 时间和语言中安装对应语言的 OCR 组件。", "Install the OCR language pack in Windows Settings › Time & Language."));
        var decoded = await DecodeAsync(png);
        if (decoded.Width > OcrEngine.MaxImageDimension || decoded.Height > OcrEngine.MaxImageDimension)
            throw new InvalidOperationException(L("识别范围过大，请缩小截图范围后重试。", "Selection is too large for OCR. Choose a smaller region and try again."));
        using var bitmap = new SoftwareBitmap(BitmapPixelFormat.Bgra8, decoded.Width, decoded.Height, BitmapAlphaMode.Straight);
        using var writer = new DataWriter();
        writer.WriteBytes(decoded.Pixels);
        bitmap.CopyFromBuffer(writer.DetachBuffer());
        var result = await engine.RecognizeAsync(bitmap);
        var lines = new List<string>(result.Lines.Count);
        var blocks = new List<PastePlus.Core.Services.StructuredOcrBlock>();
        double imgW = Math.Max(1, decoded.Width);
        double imgH = Math.Max(1, decoded.Height);
        for (var index = 0; index < result.Lines.Count; index++)
        {
            var line = result.Lines[index];
            lines.Add(line.Text);
            AppendMergedLineBlocks(line, imgW, imgH, blocks);
        }
        return (string.Join(Environment.NewLine, lines), blocks);
    }

    private static void AppendMergedLineBlocks(
        OcrLine line,
        double imgW,
        double imgH,
        List<PastePlus.Core.Services.StructuredOcrBlock> blocks)
    {
        double lineHeight = 0;
        for (var i = 0; i < line.Words.Count; i++)
        {
            var word = line.Words[i];
            if (string.IsNullOrWhiteSpace(word.Text)) continue;
            var r = word.BoundingRect;
            if (!double.IsFinite(r.X) || !double.IsFinite(r.Y) || !double.IsFinite(r.Width) || !double.IsFinite(r.Height))
                continue;
            if (r.Height > lineHeight)
                lineHeight = r.Height;
        }
        if (!double.IsFinite(lineHeight) || lineHeight <= 0)
            lineHeight = 1.0;

        var hasSegment = false;
        var segText = new StringBuilder();
        double segMinX = 0, segMinY = 0, segMaxX = 0, segMaxY = 0;
        var prevToken = string.Empty;

        for (var i = 0; i < line.Words.Count; i++)
        {
            var word = line.Words[i];
            if (string.IsNullOrWhiteSpace(word.Text)) continue;
            var r = word.BoundingRect;
            if (!double.IsFinite(r.X) || !double.IsFinite(r.Y) || !double.IsFinite(r.Width) || !double.IsFinite(r.Height))
                continue;
            if (r.Width < 0 || r.Height < 0)
                continue;

            var token = word.Text.Trim();
            if (token.Length == 0) continue;

            double wx = r.X;
            double wy = r.Y;
            double wxMax = r.X + r.Width;
            double wyMax = r.Y + r.Height;

            if (!hasSegment)
            {
                hasSegment = true;
                segText.Clear();
                segText.Append(token);
                segMinX = wx;
                segMinY = wy;
                segMaxX = wxMax;
                segMaxY = wyMax;
                prevToken = token;
                continue;
            }

            double gap = wx - segMaxX;
            if (gap <= lineHeight * 0.85 && wx >= segMinX - lineHeight * 0.5)
            {
                if (ShouldInsertSpace(prevToken, token, gap, lineHeight))
                    segText.Append(' ');
                segText.Append(token);
                segMinX = Math.Min(segMinX, wx);
                segMinY = Math.Min(segMinY, wy);
                segMaxX = Math.Max(segMaxX, wxMax);
                segMaxY = Math.Max(segMaxY, wyMax);
                prevToken = token;
            }
            else
            {
                FlushSegment(segText, segMinX, segMinY, segMaxX, segMaxY, imgW, imgH, blocks);
                segText.Clear();
                segText.Append(token);
                segMinX = wx;
                segMinY = wy;
                segMaxX = wxMax;
                segMaxY = wyMax;
                prevToken = token;
            }
        }

        if (hasSegment)
            FlushSegment(segText, segMinX, segMinY, segMaxX, segMaxY, imgW, imgH, blocks);
    }

    private static void FlushSegment(
        StringBuilder text,
        double minX,
        double minY,
        double maxX,
        double maxY,
        double imgW,
        double imgH,
        List<PastePlus.Core.Services.StructuredOcrBlock> blocks)
    {
        var value = text.ToString();
        if (string.IsNullOrWhiteSpace(value)) return;
        double x = Math.Clamp(minX / imgW, 0, 1);
        double y = Math.Clamp(minY / imgH, 0, 1);
        double right = Math.Clamp(maxX / imgW, x, 1);
        double bottom = Math.Clamp(maxY / imgH, y, 1);
        blocks.Add(new PastePlus.Core.Services.StructuredOcrBlock(value, x, y, right - x, bottom - y));
    }

    private static bool ShouldInsertSpace(string previous, string current, double gap, double lineHeight)
    {
        if (previous.Length == 0 || current.Length == 0)
            return false;
        if (char.IsWhiteSpace(previous[^1]) || char.IsWhiteSpace(current[0]))
            return false;

        var lastStatus = Rune.DecodeLastFromUtf16(previous, out var lastRune, out _);
        var firstStatus = Rune.DecodeFromUtf16(current, out var firstRune, out _);
        if (lastStatus == System.Buffers.OperationStatus.Done && firstStatus == System.Buffers.OperationStatus.Done)
        {
            var lastIsCjk = IsCjkCharacter(lastRune);
            var firstIsCjk = IsCjkCharacter(firstRune);
            if (lastIsCjk && firstIsCjk)
                return false;
            if ((lastIsCjk || firstIsCjk) && gap <= lineHeight * 0.25)
                return false;
        }
        return true;
    }

    private static bool IsCjkCharacter(Rune rune)
    {
        int cp = rune.Value;
        return (cp >= 0x4E00 && cp <= 0x9FFF)
            || (cp >= 0x3400 && cp <= 0x4DBF)
            || (cp >= 0x3000 && cp <= 0x303F)
            || (cp >= 0x3040 && cp <= 0x30FF)
            || (cp >= 0xAC00 && cp <= 0xD7AF)
            || (cp >= 0xFF00 && cp <= 0xFFEF)
            || (cp >= 0x20000 && cp <= 0x2A6DF);
    }
}
