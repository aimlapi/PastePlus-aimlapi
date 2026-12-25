using PastePlus.Core.Records;
using PastePlus.Core.Settings;
using Windows.Foundation;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;

namespace PastePlus.Native.Clipboard;

/// <summary>用系统的 WinRT 图片编解码器在剪贴板位图（DIB）、PNG 与导出格式之间转换。</summary>
public static class ImageCodec
{
    /// <summary>将已有图片字节（通常为 PNG）按目标格式编码；PNG 输入导出 PNG 时直接复用原字节。</summary>
    public static async Task<byte[]> EncodeImageAsync(byte[] imageBytes, ImageExportFormat format)
    {
        ArgumentNullException.ThrowIfNull(imageBytes);
        if (imageBytes.Length == 0)
            throw new ArgumentException(L("图片内容为空", "Image content is empty"), nameof(imageBytes));

        if (format == ImageExportFormat.Png && PngInfo.TryReadSize(imageBytes, out _, out _))
            return imageBytes;

        using var input = await ToStreamAsync(imageBytes).ConfigureAwait(false);
        var decoder = await BitmapDecoder.CreateAsync(input);
        using var bitmap = await decoder.GetSoftwareBitmapAsync(
            BitmapPixelFormat.Bgra8,
            BitmapAlphaMode.Premultiplied,
            new BitmapTransform(),
            ExifOrientationMode.RespectExifOrientation,
            ColorManagementMode.ColorManageToSRgb);
        var buffer = new Windows.Storage.Streams.Buffer((uint)checked(bitmap.PixelWidth * bitmap.PixelHeight * 4));
        bitmap.CopyToBuffer(buffer);
        using var reader = DataReader.FromBuffer(buffer);
        var pixels = new byte[buffer.Length];
        reader.ReadBytes(pixels);
        return await EncodePixelsAsync(pixels, bitmap.PixelWidth, bitmap.PixelHeight, premultipliedAlpha: true, format).ConfigureAwait(false);
    }

    /// <summary>将 BGRA8 像素编码为 PNG 或 JPEG（JPEG 先合成到白底并设画质 0.9）。</summary>
    public static async Task<byte[]> EncodePixelsAsync(
        byte[] bgraPixels,
        int width,
        int height,
        bool premultipliedAlpha,
        ImageExportFormat format)
    {
        ArgumentNullException.ThrowIfNull(bgraPixels);
        if (width <= 0 || height <= 0 || bgraPixels.Length != checked(width * height * 4))
            throw new ArgumentException("BGRA 像素尺寸不匹配", nameof(bgraPixels));

        if (format == ImageExportFormat.Jpeg)
        {
            var composited = bgraPixels.ToArray();
            if (premultipliedAlpha)
                ImageExport.CompositePremultipliedBgraOverWhite(composited);
            else
                ImageExport.CompositeStraightBgraOverWhite(composited);

            var properties = new BitmapPropertySet();
            properties.Add("ImageQuality", new BitmapTypedValue(0.9f, PropertyType.Single));
            return await EncodePixelDataAsync(BitmapEncoder.JpegEncoderId, composited, width, height, BitmapAlphaMode.Ignore, properties).ConfigureAwait(false);
        }

        return await EncodePixelDataAsync(
            BitmapEncoder.PngEncoderId,
            bgraPixels,
            width,
            height,
            premultipliedAlpha ? BitmapAlphaMode.Premultiplied : BitmapAlphaMode.Straight,
            properties: null).ConfigureAwait(false);
    }

    /// <summary>异步读取图片文件并按目标导出格式转码。</summary>
    public static async Task<byte[]> TranscodeFileAsync(string path, ImageExportFormat format)
    {
        var bytes = await File.ReadAllBytesAsync(path).ConfigureAwait(false);
        return await EncodeImageAsync(bytes, format).ConfigureAwait(false);
    }

    /// <summary>
    /// 位图头里的宽高可能远大于实际数据（例如 RLE 压缩），解码会按头里的尺寸分配内存；
    /// 先按像素上限检查头部尺寸，超限时不解码。
    /// </summary>
    internal static async Task<byte[]?> DibToPngAsync(byte[] dib, long maximumPixels)
    {
        var bmp = DibConverter.ToBmpFile(dib);
        if (bmp is null) return null;

        using var input = await ToStreamAsync(bmp);
        var decoder = await BitmapDecoder.CreateAsync(BitmapDecoder.BmpDecoderId, input);
        if ((long)decoder.PixelWidth * decoder.PixelHeight > maximumPixels) throw new ClipboardRejectedException("图片超过像素上限");
        // PNG 使用非预乘的透明通道（Straight）。
        using var bitmap = await decoder.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Straight);
        return await EncodeAsync(BitmapEncoder.PngEncoderId, bitmap);
    }

    /// <summary>
    /// 读取应用缓存里的图片文件（钉钉等复制图片时只给文件路径）。PNG 原样使用，其他格式转成 PNG；
    /// 文件不存在、太大或解码失败时返回 null，这次复制不记录。
    /// </summary>
    internal static async Task<byte[]?> FileToPngAsync(string path, long maximumBytes, long maximumPixels)
    {
        try
        {
            // 非 PNG 转码后通常会变大或变小，原始文件按 PNG 上限的两倍放宽；用流式读取并限额，避免 TOCTOU 竞争读入超大文件。
            var limit = maximumBytes * 2;
            await using var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 81920, FileOptions.Asynchronous | FileOptions.SequentialScan);
            if (file.Length == 0 || file.Length > limit) return null;
            using var memory = new MemoryStream((int)Math.Min(file.Length, limit));
            var buffer = new byte[81920];
            long total = 0;
            while (true)
            {
                var read = await file.ReadAsync(buffer);
                if (read == 0) break;
                total += read;
                if (total > limit) return null;
                memory.Write(buffer, 0, read);
            }
            if (total == 0) return null;
            var bytes = memory.ToArray();
            using var input = await ToStreamAsync(bytes);
            var decoder = await BitmapDecoder.CreateAsync(input);
            if ((long)decoder.PixelWidth * decoder.PixelHeight > maximumPixels) throw new ClipboardRejectedException("图片超过像素上限");
            if (decoder.DecoderInformation.CodecId == BitmapDecoder.PngDecoderId && bytes.Length <= maximumBytes) return bytes;
            using var bitmap = await decoder.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Straight);
            return await EncodeAsync(BitmapEncoder.PngEncoderId, bitmap);
        }
        catch (Exception error) when (error is not ClipboardRejectedException) // 系统解码器对无法识别的文件抛出普通 Exception
        {
            return null;
        }
    }

    /// <summary>解码成 RGBA8：颜色已经乘过透明度，统一到 sRGB，不理会拍摄方向。解不开时返回 null。</summary>
    internal static async Task<(int Width, int Height, byte[] Pixels)?> ToPixelsAsync(byte[] image)
    {
        try
        {
            using var input = await ToStreamAsync(image).ConfigureAwait(false);
            var decoder = await BitmapDecoder.CreateAsync(input);
            if (decoder.PixelWidth > 32768 || decoder.PixelHeight > 32768) return null;
            var data = await decoder.GetPixelDataAsync(
                BitmapPixelFormat.Rgba8, BitmapAlphaMode.Premultiplied, new BitmapTransform(),
                ExifOrientationMode.IgnoreExifOrientation, ColorManagementMode.ColorManageToSRgb);
            return ((int)decoder.PixelWidth, (int)decoder.PixelHeight, data.DetachPixelData());
        }
        catch (Exception) // 系统解码器对无法识别的文件抛出普通 Exception
        {
            return null;
        }
    }

    /// <summary>PNG 转成不带 14 字节文件头的 DIB，写给只认 CF_DIB 的老程序。</summary>
    internal static async Task<byte[]> PngToDibAsync(byte[] png)
    {
        using var input = await ToStreamAsync(png);
        var decoder = await BitmapDecoder.CreateAsync(BitmapDecoder.PngDecoderId, input);
        using var bitmap = await decoder.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Straight);
        var bmp = await EncodeAsync(BitmapEncoder.BmpEncoderId, bitmap);
        return bmp[14..];
    }

    private static async Task<byte[]> EncodePixelDataAsync(
        Guid encoderId,
        byte[] pixels,
        int width,
        int height,
        BitmapAlphaMode alphaMode,
        BitmapPropertySet? properties)
    {
        using var output = new InMemoryRandomAccessStream();
        var encoder = properties is null
            ? await BitmapEncoder.CreateAsync(encoderId, output)
            : await BitmapEncoder.CreateAsync(encoderId, output, properties);
        encoder.SetPixelData(BitmapPixelFormat.Bgra8, alphaMode, (uint)width, (uint)height, 96, 96, pixels);
        await encoder.FlushAsync();

        using var reader = new DataReader(output.GetInputStreamAt(0));
        await reader.LoadAsync((uint)output.Size);
        var bytes = new byte[output.Size];
        reader.ReadBytes(bytes);
        return bytes;
    }

    private static async Task<byte[]> EncodeAsync(Guid encoderId, SoftwareBitmap bitmap)
    {
        using var output = new InMemoryRandomAccessStream();
        var encoder = await BitmapEncoder.CreateAsync(encoderId, output);
        encoder.SetSoftwareBitmap(bitmap);
        await encoder.FlushAsync();

        using var reader = new DataReader(output.GetInputStreamAt(0));
        await reader.LoadAsync((uint)output.Size);
        var bytes = new byte[output.Size];
        reader.ReadBytes(bytes);
        return bytes;
    }

    private static async Task<InMemoryRandomAccessStream> ToStreamAsync(byte[] bytes)
    {
        var stream = new InMemoryRandomAccessStream();
        using (var writer = new DataWriter(stream.GetOutputStreamAt(0)))
        {
            writer.WriteBytes(bytes);
            await writer.StoreAsync();
            await writer.FlushAsync();
            writer.DetachStream();
        }
        stream.Seek(0);
        return stream;
    }
}
