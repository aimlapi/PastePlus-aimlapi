using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media.Imaging;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Presentation;
using PastePlus.Core.Records;
using PastePlus.Core.Settings;
using PastePlus.Native.Clipboard;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;

namespace PastePlus.App.Views;

/// <summary>预览与导出共用 WinUI 视觉树；按指定像素渲染，保留中文排版与透明度。</summary>
internal static class ImageRendering
{
    public static async Task<(byte[] Pixels, int Width, int Height)> RenderPixelsAsync(FrameworkElement element, int width, int height)
    {
        element.UpdateLayout();
        var bitmap = new RenderTargetBitmap();
        await bitmap.RenderAsync(element, width, height);
        if (bitmap.PixelWidth <= 0 || bitmap.PixelHeight <= 0
            || Math.Abs(bitmap.PixelWidth - width) > 2
            || Math.Abs(bitmap.PixelHeight - height) > 2)
        {
            Log.Warn($"渲染位图尺寸异常：期望 {width}x{height}，实际 {bitmap.PixelWidth}x{bitmap.PixelHeight}");
            throw new InvalidOperationException(L("截图超出当前图形设备可渲染的尺寸", "Image exceeds the maximum render size of this graphics device"));
        }
        var buffer = await bitmap.GetPixelsAsync();
        using var reader = DataReader.FromBuffer(buffer);
        var pixels = new byte[buffer.Length];
        reader.ReadBytes(pixels);
        if (bitmap.PixelWidth != width || bitmap.PixelHeight != height)
        {
            Log.Info($"渲染位图尺寸微调：期望 {width}x{height}，实际 {bitmap.PixelWidth}x{bitmap.PixelHeight}");
            pixels = CaptureExportLayout.CropBgraPixels(pixels, bitmap.PixelWidth, bitmap.PixelHeight, 0, 0, width, height);
        }
        return (pixels, width, height);
    }

    /// <summary>
    /// 渲染局部文字/序号标注图层：优先精确裁剪 ±2px 舍入差异；若受限于图形设备纹理上限而按比例缩小时，
    /// 自动双线性重采样恢复目标像素尺寸，避免标注导出失败。
    /// </summary>
    public static async Task<(byte[] Pixels, int Width, int Height)> RenderOverlayPixelsAsync(FrameworkElement element, int width, int height)
    {
        element.UpdateLayout();
        var bitmap = new RenderTargetBitmap();
        await bitmap.RenderAsync(element, width, height);
        if (bitmap.PixelWidth <= 0 || bitmap.PixelHeight <= 0)
        {
            Log.Warn($"局部标注渲染返回空位图：期望 {width}x{height}，实际 {bitmap.PixelWidth}x{bitmap.PixelHeight}");
            throw new InvalidOperationException(L("截图超出当前图形设备可渲染的尺寸", "Image exceeds the maximum render size of this graphics device"));
        }
        var buffer = await bitmap.GetPixelsAsync();
        using var reader = DataReader.FromBuffer(buffer);
        var pixels = new byte[buffer.Length];
        reader.ReadBytes(pixels);
        if (bitmap.PixelWidth != width || bitmap.PixelHeight != height)
        {
            if (Math.Abs(bitmap.PixelWidth - width) <= 2 && Math.Abs(bitmap.PixelHeight - height) <= 2)
            {
                Log.Info($"局部标注位图尺寸微调：期望 {width}x{height}，实际 {bitmap.PixelWidth}x{bitmap.PixelHeight}");
                pixels = CaptureExportLayout.CropBgraPixels(pixels, bitmap.PixelWidth, bitmap.PixelHeight, 0, 0, width, height);
            }
            else
            {
                Log.Info($"局部标注位图重采样：期望 {width}x{height}，实际 {bitmap.PixelWidth}x{bitmap.PixelHeight}");
                pixels = CaptureExportLayout.ResampleBgraPixels(pixels, bitmap.PixelWidth, bitmap.PixelHeight, width, height);
            }
        }
        return (pixels, width, height);
    }

    public static async Task<byte[]> EncodePremultipliedPngAsync(byte[] pixels, int width, int height)
    {
        using var stream = new InMemoryRandomAccessStream();
        var encoder = await BitmapEncoder.CreateAsync(BitmapEncoder.PngEncoderId, stream);
        encoder.SetPixelData(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied, (uint)width, (uint)height, 96, 96, pixels);
        await encoder.FlushAsync();
        using var encoded = new DataReader(stream.GetInputStreamAt(0));
        await encoded.LoadAsync((uint)stream.Size);
        var png = new byte[stream.Size];
        encoded.ReadBytes(png);
        return png;
    }

    public static async Task<byte[]> PngAsync(FrameworkElement element, int width, int height)
    {
        var (pixels, renderedWidth, renderedHeight) = await RenderPixelsAsync(element, width, height);
        return await EncodePremultipliedPngAsync(pixels, renderedWidth, renderedHeight);
    }

    /// <summary>
    /// 直接把 BGRA 像素交给界面显示，不经过 PNG 编码再解码（4K 整屏来回一趟要几百毫秒）。
    /// 截图的冻结画面没有透明度，按不透明处理。
    /// </summary>
    public static async Task<SoftwareBitmapSource> FromPixelsAsync(byte[] pixels, int width, int height, bool premultipliedAlpha = false)
    {
        using var writer = new DataWriter();
        writer.WriteBytes(pixels);
        // 不能在这里释放：SetBitmapAsync 返回以后，界面第一次显示它时才在后台读像素，那时已经释放的话整个应用会直接退出。
        var bitmap = SoftwareBitmap.CreateCopyFromBuffer(writer.DetachBuffer(), BitmapPixelFormat.Bgra8, width, height,
            premultipliedAlpha ? BitmapAlphaMode.Premultiplied : BitmapAlphaMode.Ignore);
        var source = new SoftwareBitmapSource();
        await source.SetBitmapAsync(bitmap);
        return source;
    }

    /// <summary>
    /// 从本地文件显示缩略图：立即返回图片源，内容随后在后台解码填入。
    /// 直接读文件流，不经过 file:// 网址，避免数据目录含中文、空格、# 等字符或位于网络路径时加载不出来（GitHub #19）。
    /// </summary>
    /// <param name="decodePixelWidth">解码宽度（物理像素），0 表示按原尺寸。</param>
    /// <param name="onFailed">读取或解码失败时在界面线程调用，用来换成占位内容。</param>
    public static BitmapImage FromFile(string path, int decodePixelWidth = 0, Action? onFailed = null)
    {
        var bitmap = new BitmapImage();
        if (decodePixelWidth > 0) bitmap.DecodePixelWidth = decodePixelWidth;
        _ = FillFromFileAsync(bitmap, path, onFailed);
        return bitmap;
    }

    private static async Task FillFromFileAsync(BitmapImage bitmap, string path, Action? onFailed)
    {
        try
        {
            // 允许读取期间删除文件，避免挡住历史清理。
            using var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 81920, FileOptions.Asynchronous);
            using var stream = file.AsRandomAccessStream();
            await bitmap.SetSourceAsync(stream);
        }
        catch (Exception error)
        {
            Core.Diagnostics.Log.Error($"加载缩略图失败：{Path.GetFileName(path)}", error);
            onFailed?.Invoke();
        }
    }

    public static async Task<BitmapImage> LoadAsync(byte[] png)
    {
        using var stream = new InMemoryRandomAccessStream();
        using (var writer = new DataWriter(stream.GetOutputStreamAt(0)))
        {
            writer.WriteBytes(png);
            await writer.StoreAsync();
            writer.DetachStream();
        }
        stream.Seek(0);
        var bitmap = new BitmapImage();
        await bitmap.SetSourceAsync(stream);
        return bitmap;
    }

    public static async Task WriteFileAtomicAsync(string path, byte[] data)
    {
        var directory = Path.GetDirectoryName(path);
        if (string.IsNullOrEmpty(directory)) directory = Path.GetTempPath();
        var temporary = Path.Combine(directory, ".PastePlus-" + Guid.NewGuid().ToString("N"));
        try
        {
            await File.WriteAllBytesAsync(temporary, data).ConfigureAwait(false);
            File.Move(temporary, path, overwrite: true);
        }
        finally
        {
            try { File.Delete(temporary); } catch { }
        }
    }

    public static async Task<bool> SaveAsAsync(byte[] png, nint owner, string? initialDirectory = null, ImageExportFormat format = ImageExportFormat.Png)
    {
        var extension = ImageExport.FileExtension(format);
        var path = Native.Windowing.SaveFileDialog.Choose(owner, extension, L("保存图片", "Save Image"), initialDirectory);
        if (path is null) return false;
        var data = await ImageCodec.EncodeImageAsync(png, format);
        await WriteFileAtomicAsync(path, data);
        return true;
    }
}
