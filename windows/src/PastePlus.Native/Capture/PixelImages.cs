using Windows.Graphics.Imaging;
using Windows.Media.Ocr;
using Windows.Storage.Streams;
using System.Runtime.InteropServices;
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
            for (var wordIndex = 0; wordIndex < line.Words.Count; wordIndex++)
            {
                var word = line.Words[wordIndex];
                if (string.IsNullOrWhiteSpace(word.Text)) continue;
                var r = word.BoundingRect;
                blocks.Add(new PastePlus.Core.Services.StructuredOcrBlock(
                    word.Text,
                    Math.Clamp(r.X / imgW, 0, 1),
                    Math.Clamp(r.Y / imgH, 0, 1),
                    Math.Clamp(r.Width / imgW, 0, 1),
                    Math.Clamp(r.Height / imgH, 0, 1)));
            }
        }
        return (string.Join(Environment.NewLine, lines), blocks);
    }
}
