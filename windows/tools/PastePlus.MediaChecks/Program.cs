using PastePlus.Core.Diagnostics;
using PastePlus.Core.Presentation;
using PastePlus.Core.Recording;
using PastePlus.Native.Capture;
using PastePlus.Native.Recording;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;

// 在 Windows runner 上用与产品相同的 Native 层和 Native AOT 跑一遍系统编解码：二维码、文件钉图、
// 录屏引擎（Media Foundation 写入 / 读取、自动运镜重新渲染、GIF 导出、真实抓屏 2 秒），以及跨设备同步用到的系统接口。不以假实现代替系统组件。
var directory = Path.Combine(Path.GetTempPath(), "PastePlus-MediaChecks-" + Guid.NewGuid().ToString("N"));
Directory.CreateDirectory(directory);
Log.Initialize(Path.Combine(directory, "Logs"));
var failed = false;
try
{
    const int screenshotWidth = 1920, screenshotHeight = 1080;
    var screenshotPixels = new byte[screenshotWidth * screenshotHeight * 4];
    for (var offset = 0; offset < screenshotPixels.Length; offset += 4)
    {
        var pixel = offset / 4;
        screenshotPixels[offset] = (byte)(pixel % screenshotWidth % 256);
        screenshotPixels[offset + 1] = (byte)(pixel / screenshotWidth % 256);
        screenshotPixels[offset + 2] = (byte)(pixel % 2 == 0 ? 0 : 255);
        screenshotPixels[offset + 3] = 255;
    }
    var screenshot = new ScreenFrame(0, 0, screenshotWidth, screenshotHeight, screenshotPixels);
    foreach (var region in new[] { new CaptureRegion(0, 0, screenshotWidth, screenshotHeight), new CaptureRegion(137, 91, 641, 359) })
    {
        var decoded = await PixelImages.DecodeAsync(await screenshot.PngAsync(region));
        Require(decoded.Width == region.Width && decoded.Height == region.Height, "Screenshot PNG keeps physical dimensions");
        var unchanged = true;
        for (var row = 0; row < region.Height; row++)
            unchanged &= screenshotPixels.AsSpan(((region.Y + row) * screenshotWidth + region.X) * 4, region.Width * 4).SequenceEqual(decoded.Pixels.AsSpan(row * region.Width * 4, region.Width * 4));
        Require(unchanged, "Screenshot PNG keeps every pixel without resampling");
        var styled = new ScreenshotOutput().Apply(decoded.Pixels, decoded.Width, decoded.Height, 1);
        var exported = await PixelImages.DecodeAsync(await PixelImages.EncodeAsync(styled.Pixels, styled.Width, styled.Height));
        Require(exported.Width == styled.Width && exported.Height == styled.Height && exported.Pixels.AsSpan().SequenceEqual(styled.Pixels), "Styled screenshot PNG round trip is lossless");
    }

    var qr = await QrImages.GenerateAsync("中文二维码 https://pasteplus.akang.store");
    Require(await QrImages.ReadAsync(qr) == "中文二维码 https://pasteplus.akang.store", "QR UTF8 round trip");
    var imagePath = Path.Combine(directory, "single-image.png");
    await File.WriteAllBytesAsync(imagePath, qr);
    var pin = await PixelImages.FilePinPreviewAsync(imagePath);
    Require(pin is not null && PastePlus.Core.Records.PngInfo.TryReadSize(pin, out var pinWidth, out var pinHeight) && pinWidth == 512 && pinHeight == 512, "Single image file pins as PNG");
    var textPath = Path.Combine(directory, "plain.txt"); await File.WriteAllTextAsync(textPath, "not an image");
    Require(await PixelImages.FilePinPreviewAsync(textPath) is null, "Non-image file keeps name card");
    Require(await PixelImages.FilePinPreviewAsync(Path.Combine(directory, "missing.png")) is null, "Missing file keeps name card");
    var largePath = Path.Combine(directory, "large.png");
    await File.WriteAllBytesAsync(largePath, await PixelImages.EncodeAsync(Enumerable.Repeat((byte)255, 2000 * 100 * 4).ToArray(), 2000, 100));
    var largePin = await PixelImages.FilePinPreviewAsync(largePath);
    Require(largePin is not null && PastePlus.Core.Records.PngInfo.TryReadSize(largePin, out var previewWidth, out var previewHeight) && previewWidth == 1600 && previewHeight == 80, "File pin decoding bounds memory and keeps aspect");
    using (var jpegStream = new InMemoryRandomAccessStream())
    {
        var encoder = await BitmapEncoder.CreateAsync(BitmapEncoder.JpegEncoderId, jpegStream);
        encoder.SetPixelData(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Ignore, 2000, 100, 96, 96, Enumerable.Repeat((byte)255, 2000 * 100 * 4).ToArray());
        await encoder.FlushAsync();
        using var reader = new DataReader(jpegStream.GetInputStreamAt(0)); await reader.LoadAsync((uint)jpegStream.Size);
        var jpeg = new byte[jpegStream.Size]; reader.ReadBytes(jpeg);
        byte[] orientation = [0xFF, 0xE1, 0, 34, 0x45, 0x78, 0x69, 0x66, 0, 0, 0x49, 0x49, 42, 0, 8, 0, 0, 0, 1, 0, 0x12, 1, 3, 0, 1, 0, 0, 0, 6, 0, 0, 0, 0, 0, 0, 0];
        var rotatedPath = Path.Combine(directory, "rotated.jpg");
        await File.WriteAllBytesAsync(rotatedPath, jpeg[..2].Concat(orientation).Concat(jpeg[2..]).ToArray());
        var rotatedPin = await PixelImages.FilePinPreviewAsync(rotatedPath);
        Require(rotatedPin is not null && PastePlus.Core.Records.PngInfo.TryReadSize(rotatedPin, out var rotatedWidth, out var rotatedHeight) && rotatedWidth == 80 && rotatedHeight == 1600, "File pin honors JPEG EXIF orientation after scaling");
    }

    // ── 文件卡片缩略图：图片有内容预览，普通文件是程序图标，缺失文件没有 ──
    var thumbnail = await PastePlus.Native.Shell.FileThumbnails.GetAsync(largePath, 192);
    Require(thumbnail is { Width: > 0 and <= 192, Height: > 0 and <= 192 } && thumbnail.Pixels.Length == thumbnail.Width * thumbnail.Height * 4,
        $"Shell thumbnail for an image ({thumbnail?.Width}x{thumbnail?.Height})");
    var icon = await PastePlus.Native.Shell.FileThumbnails.GetAsync(textPath, 96);
    Require(icon is { Width: > 0, Height: > 0 }, $"Shell icon for a text file ({icon?.Width}x{icon?.Height})");
    Require(await PastePlus.Native.Shell.FileThumbnails.GetAsync(Path.Combine(directory, "missing.png"), 96) is null, "No thumbnail for a missing file");

    await SyncChecks.RunAsync(directory, Require);

    // ── 录屏：Media Foundation 写入器（H.264 + AAC），上半红、下半蓝，检查没有上下颠倒 ──
    const int width = 320, height = 240, fps = 30;
    var mp4 = Path.Combine(directory, "writer.mp4");
    await OnMta(() =>
    {
        using var writer = MediaWriter.Create(mp4, width, height, fps, RecordingQuality.AverageBitrate(false, width, height, fps), audio: true);
        var frame = new byte[width * height * 4];
        var pcm = new short[MediaWriter.AudioSampleRate / fps * 2];
        for (var index = 0; index < fps * 2; index++)
        {
            for (var y = 0; y < height; y++)
            for (var x = 0; x < width; x++)
            {
                var offset = (y * width + x) * 4;
                var square = x >= index * 4 && x < index * 4 + 40 && y >= 100 && y < 140;
                frame[offset] = (byte)(square ? 255 : y < height / 2 ? 0 : 255);
                frame[offset + 1] = (byte)(square ? 255 : 0);
                frame[offset + 2] = (byte)(square ? 255 : y < height / 2 ? 255 : 0);
                frame[offset + 3] = 255;
            }
            writer.WriteVideo(frame, index * 10_000_000L / fps, 10_000_000L / fps);
            for (var sample = 0; sample < pcm.Length / 2; sample++)
            {
                var value = (short)(Math.Sin((index * pcm.Length / 2 + sample) * 2 * Math.PI * 440 / MediaWriter.AudioSampleRate) * 8000);
                pcm[sample * 2] = pcm[sample * 2 + 1] = value;
            }
            writer.WriteAudio(pcm, index * 10_000_000L / fps, 10_000_000L / fps);
        }
        writer.Finish();
    });
    var bytes = await File.ReadAllBytesAsync(mp4);
    Require(bytes.Length > 1000 && System.Text.Encoding.ASCII.GetString(bytes, 4, 4) == "ftyp", $"MP4 writer produced a file ({bytes.Length} bytes)");
    await RequireVideo(mp4, width, height, 1.8, 2.3, audio: true, "MP4 writer");
    await RequireOrientation(mp4, width, height);

    // ── 自动运镜：按镜头重新渲染（叠加层随镜头画，音轨原样沿用） ──
    var options = new ScreenRecorderOptions { Region = new CaptureRegion(0, 0, width, height), Fps = fps, AutoZoom = true, TemporaryDirectory = directory };
    var telemetry = new RecordingTelemetry([new(0.5, 0.7, 0.7), new(1.5, 0.72, 0.7)],
        [new(0.8, RecordingInputKind.MouseDown, 0.7, 0.7, RecordingMouseButton.Left), new(0.85, RecordingInputKind.MouseUp, 0.7, 0.7, RecordingMouseButton.Left)],
        2, 640, 480); // 选区按 640×480 逻辑像素算，足够大才会推近
    var zoomed = Path.Combine(directory, "zoomed.mp4");
    var recording = new ScreenRecording(options, mp4, null, width, height, width, height, 2, fps * 2, telemetry,
        [new RecordingClickPulse(448, 336, RecordingMouseButton.Left, 0.8)], [new RecordingKeyChip("Ctrl+S", 1.0)], OverlaysPending: true);
    await RecordingExporter.ExportAsync(recording, zoomed, null, CancellationToken.None);
    await RequireVideo(zoomed, width, height, 1.8, 2.3, audio: true, "Auto zoom render keeps size, duration and audio");

    // ── GIF：全局调色板 + 帧间差分 ──
    var gifFrames = GifFrameSpool.Create(Path.Combine(directory, "gif-frames.bin"), 64 * 48 * 4);
    for (var index = 0; index < 8; index++)
    {
        var pixels = new byte[64 * 48 * 4];
        for (var offset = 0; offset < pixels.Length; offset += 4)
        {
            var x = offset / 4 % 64;
            pixels[offset] = 40; pixels[offset + 1] = (byte)(x < index * 8 ? 200 : 80); pixels[offset + 2] = 220; pixels[offset + 3] = 255;
        }
        gifFrames.Append(pixels, index / 10.0);
    }
    gifFrames.Complete();
    var gifRecording = recording with { Options = options with { Gif = true, AutoZoom = false }, VideoPath = null, GifFrames = gifFrames, Width = 64, Height = 48, OutputWidth = 64, OutputHeight = 48, Duration = 0.8, FrameCount = 8, OverlaysPending = false };
    var gifPath = Path.Combine(directory, "check.gif");
    await RecordingExporter.ExportAsync(gifRecording, gifPath, null, CancellationToken.None);
    using (var stream = new InMemoryRandomAccessStream())
    {
        using (var writer = new DataWriter(stream.GetOutputStreamAt(0))) { writer.WriteBytes(await File.ReadAllBytesAsync(gifPath)); await writer.StoreAsync(); writer.DetachStream(); }
        stream.Seek(0);
        var decoder = await BitmapDecoder.CreateAsync(stream);
        Require(decoder.FrameCount == 8, $"GIF has all frames ({decoder.FrameCount})");
        // 不指定格式时 GIF 帧按 RGBA 返回，这里明确要 BGRA。
        var first = (await decoder.GetPixelDataAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Ignore, new BitmapTransform(), ExifOrientationMode.IgnoreExifOrientation, ColorManagementMode.DoNotColorManage)).DetachPixelData();
        Require(Math.Abs(first[2] - 220) <= 8 && Math.Abs(first[1] - 80) <= 8, $"GIF palette keeps colors (R{first[2]} G{first[1]} B{first[0]})");
        Console.WriteLine($"GIF size {new FileInfo(gifPath).Length} bytes");
    }

    // ── 真实录屏：抓屏 2 秒（DXGI 桌面复制，不可用时 GDI），边录边编码，含系统声音（runner 没有声卡时应安全跳过） ──
    var live = new ScreenRecorderOptions
    {
        Region = new CaptureRegion(0, 0, 480, 320), Fps = 30, MaxDuration = 2, SystemAudio = true, Microphone = true,
        Clicks = true, Keys = true, TemporaryDirectory = Path.Combine(directory, "live"),
    };
    var recorder = await ScreenRecorder.StartAsync(live);
    foreach (var warning in recorder.Warnings) Console.WriteLine("Recorder warning: " + warning);
    var captured = await recorder.Completion.WaitAsync(TimeSpan.FromSeconds(20));
    recorder.Dispose();
    Console.WriteLine($"Live recording: {captured.FrameCount} frames in {captured.Duration:F2}s ({captured.FrameCount / captured.Duration:F1} fps), {captured.Width}x{captured.Height}");
    Require(captured.FrameCount >= 20 && captured.Duration >= 1.9, "Live recording reaches the frame rate floor");
    var livePath = Path.Combine(directory, "live.mp4");
    await RecordingExporter.ExportAsync(captured, livePath, null, CancellationToken.None);
    await RequireVideo(livePath, 480, 320, 1.7, 2.3, audio: null, "Live recording exports a playable MP4");

    var liveGif = await ScreenRecorder.StartAsync(live with { Gif = true, MaxDuration = 1.5, TemporaryDirectory = Path.Combine(directory, "live-gif") });
    var gifCaptured = await liveGif.Completion.WaitAsync(TimeSpan.FromSeconds(20));
    liveGif.Dispose();
    var liveGifPath = Path.Combine(directory, "live.gif");
    await RecordingExporter.ExportAsync(gifCaptured, liveGifPath, null, CancellationToken.None);
    Require(new FileInfo(liveGifPath).Length > 100, $"Live GIF export ({gifCaptured.FrameCount} frames, {new FileInfo(liveGifPath).Length} bytes)");

    Console.WriteLine("MediaChecks passed: Native AOT QR, file pins, sync keys and discovery, Media Foundation MP4 writer/reader, auto zoom render, GIF export and live screen recording.");
}
catch (Exception error)
{
    failed = true;
    Console.WriteLine("FAIL " + error);
}
finally
{
    foreach (var log in Directory.EnumerateFiles(Path.Combine(directory, "Logs"))) Console.WriteLine(File.ReadAllText(log));
    try { Directory.Delete(directory, recursive: true); } catch (IOException) { }
}
return failed ? 1 : 0;

static void Require(bool condition, string label)
{
    if (!condition) throw new InvalidOperationException(label);
    Console.WriteLine("PASS " + label);
}

static async Task RequireVideo(string path, int width, int height, double minimum, double maximum, bool? audio, string label)
{
    var file = await Windows.Storage.StorageFile.GetFileFromPathAsync(path);
    var properties = await file.Properties.GetVideoPropertiesAsync();
    var profile = await Windows.Media.MediaProperties.MediaEncodingProfile.CreateFromFileAsync(file);
    Console.WriteLine($"{label}: {properties.Width}x{properties.Height}, {properties.Duration.TotalSeconds:F2}s, audio {(profile.Audio is { } a ? $"{a.SampleRate} Hz {a.ChannelCount} ch" : "none")}");
    Require(properties.Width == width && properties.Height == height, label + " size");
    Require(properties.Duration.TotalSeconds >= minimum && properties.Duration.TotalSeconds <= maximum, label + " duration");
    if (audio is { } expected) Require((profile.Audio is { SampleRate: > 0, ChannelCount: > 0 }) == expected, label + (expected ? " has audio" : " has no audio"));
}

static async Task RequireOrientation(string path, int width, int height)
{
    var composition = new Windows.Media.Editing.MediaComposition();
    composition.Clips.Add(await Windows.Media.Editing.MediaClip.CreateFromFileAsync(await Windows.Storage.StorageFile.GetFileFromPathAsync(path)));
    using var thumbnail = await composition.GetThumbnailAsync(TimeSpan.FromSeconds(0.05), width, height, Windows.Media.Editing.VideoFramePrecision.NearestFrame);
    var decoder = await BitmapDecoder.CreateAsync(thumbnail);
    var data = (await decoder.GetPixelDataAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Ignore, new BitmapTransform(), ExifOrientationMode.IgnoreExifOrientation, ColorManagementMode.DoNotColorManage)).DetachPixelData();
    var w = (int)decoder.PixelWidth; var h = (int)decoder.PixelHeight;
    int Red(int row) => data[(row * w + w * 3 / 4) * 4 + 2];
    int Blue(int row) => data[(row * w + w * 3 / 4) * 4];
    Console.WriteLine($"Orientation sample: top R{Red(h / 8)} B{Blue(h / 8)}, bottom R{Red(h * 7 / 8)} B{Blue(h * 7 / 8)}");
    Require(Red(h / 8) > 150 && Blue(h / 8) < 100 && Blue(h * 7 / 8) > 150 && Red(h * 7 / 8) < 100, "MP4 frames are not upside down");
}

// Media Foundation 写入器要在 MTA 线程上用。
static Task OnMta(Action action)
{
    var completion = new TaskCompletionSource();
    var thread = new Thread(() => { try { action(); completion.SetResult(); } catch (Exception error) { completion.SetException(error); } });
    thread.SetApartmentState(ApartmentState.MTA);
    thread.Start();
    return completion.Task;
}
