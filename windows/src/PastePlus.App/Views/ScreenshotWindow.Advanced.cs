using System.Runtime.InteropServices;
using System.Runtime.InteropServices.WindowsRuntime;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;
using PastePlus.App.Services;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Presentation;
using PastePlus.Core.Records;
using PastePlus.Core.Services;
using PastePlus.Core.Settings;
using PastePlus.Core.Storage;
using PastePlus.Native.Capture;
using PastePlus.Native.Clipboard;
using PastePlus.Native.Windowing;
using Windows.Foundation;
using static PastePlus.App.Views.PanelControls;
using Path = System.IO.Path;

namespace PastePlus.App.Views;

internal sealed record PinEditOptions(
    IReadOnlyList<CaptureAnnotation> Annotations,
    PinStyleMetadata Style,
    Func<PinCreationData, Task> OnSave,
    string? CustomTitle = null);

internal sealed partial class ScreenshotWindow
{
    private bool _picking;
    private int _colorFormat;
    private int _memoryIndex = -1;
    private readonly Canvas _loupe = new() { Width = 100, Height = 100, IsHitTestVisible = false, Visibility = Visibility.Collapsed };
    private Rectangle[]? _loupeCells;
    private string DisplayKey => $"{_frame.X},{_frame.Y},{_frame.Width},{_frame.Height}";
    public ScreenshotCapturePostSelectionAction PostSelectionIntent { get; init; } = ScreenshotCapturePostSelectionAction.None;
    public bool OcrOnSelection
    {
        get => PostSelectionIntent == ScreenshotCapturePostSelectionAction.Ocr;
        init
        {
            if (value) PostSelectionIntent = ScreenshotCapturePostSelectionAction.Ocr;
        }
    }
    public ScreenshotQuickPreset? ActivePreset { get; init; }
    public event EventHandler<Window>? MediaWindowOpened;

    public void ClearHoverFromSession()
    {
        if (!_imageMode && !_closing && !_locked && _start is null && !_picking)
            ClearHover();
    }

    public void ApplySharedSelection(CaptureRegion? virtualSelection, bool isSizeOwner)
    {
        if (_closing || _imageMode || _locked) return;
        if (virtualSelection is null)
        {
            if (_sharedSelection is null) return;
            _sharedSelection = null;
            _sharedSelectionIsSizeOwner = false;
            _region = default;
            _selection.Visibility = Visibility.Collapsed;
            UpdateSelectionChrome();
            return;
        }
        CancelElementDetection();
        _settleTimer?.Stop();
        StopSnapMorph();
        _snapMorph.Reset();
        _hoverTarget = null;
        _hoverTargetWindow = 0;
        _hoverCandidatePoint = null;
        HideXrayPreview();
        _sharedSelection = virtualSelection;
        _sharedSelectionIsSizeOwner = isSizeOwner;
        UpdateSelectionChrome();
    }

    private async Task BeginScrollingCaptureAsync()
    {
        if (_closing || _imageMode || _saving || _modalDialogOpen || !CommitText() || !_locked) return;
        CloseRecordSettings();
        if (_region.Width < 8 || _region.Height < 16)
        {
            _hint.Text = L("长截图选区过小，至少需要 8 × 16 像素", "Selection is too small for scrolling capture (minimum 8 × 16 px).");
            return;
        }
        ScrollingCaptureWindow? window = null;
        try
        {
            var palette = _palette;
            var settings = _settings;
            var copy = _copy;
            var copyText = _copyText;
            var pin = _pin;
            var notice = _notice;
            var onScreenshotSaved = _onScreenshotSaved;
            var mediaOpened = MediaWindowOpened;
            window = new ScrollingCaptureWindow(
                new(_frame.X + _region.X, _frame.Y + _region.Y, _region.Width, _region.Height),
                palette,
                copy,
                frame => OpenLongImageAsync(frame, palette, settings, copy, copyText, pin, notice, mediaOpened, onScreenshotSaved));
            mediaOpened?.Invoke(this, window);
            _finish();
            await window.StartAsync();
        }
        catch (Exception error)
        {
            Log.Error("启动长截图失败", error);
            if (!_closing) _hint.Text = L("无法启动长截图，请重试", "Unable to start scrolling capture. Please try again.");
            else _notice(L("无法启动长截图，请重试。", "Unable to start scrolling capture. Please try again."));
            window?.Close();
        }
    }

    private (byte Red, byte Green, byte Blue) Sample(Point point)
    {
        if (_closing || _frame.Pixels.Length == 0 || _frame.Width <= 0 || _frame.Height <= 0) return (0, 0, 0);
        var column = Math.Clamp((int)(point.X * Scale), 0, _frame.Width - 1);
        var row = Math.Clamp((int)(point.Y * Scale), 0, _frame.Height - 1);
        var offset = (row * _frame.Width + column) * 4;
        if (offset < 0 || offset + 2 >= _frame.Pixels.Length) return (0, 0, 0);
        return (_frame.Pixels[offset + 2], _frame.Pixels[offset + 1], _frame.Pixels[offset]);
    }

    private void EnsureLoupeCells()
    {
        if (_loupeCells is not null && _loupe.Children.Count == 81) return;
        _loupe.Children.Clear();
        var cells = new Rectangle[81];
        var accent = Palette.Brush(_palette.Accent);
        for (var row = 0; row < 9; row++)
        for (var column = 0; column < 9; column++)
        {
            var cell = new Rectangle
            {
                Width = 10,
                Height = 10,
                Fill = new SolidColorBrush(Windows.UI.Color.FromArgb(255, 0, 0, 0)),
            };
            if (row == 4 && column == 4)
            {
                cell.Stroke = accent;
                cell.StrokeThickness = 2;
            }
            Canvas.SetLeft(cell, column * 10);
            Canvas.SetTop(cell, row * 10);
            _loupe.Children.Add(cell);
            cells[row * 9 + column] = cell;
        }
        _loupeCells = cells;
    }

    private void PreviewColor(Point point)
    {
        if (_closing || _frame.Pixels.Length == 0) return;
        EnsureLoupeCells();
        var color = Sample(point);
        _hint.Text = PickedColor.Format(color.Red, color.Green, color.Blue, _colorFormat) + L(" · 单击复制 · Shift 切换格式 · Esc 退出", " · Click to copy · Shift to switch format · Esc to exit");
        var cells = _loupeCells!;
        for (var row = -4; row <= 4; row++)
        for (var column = -4; column <= 4; column++)
        {
            var pixel = Sample(new Point(point.X + column / Scale, point.Y + row / Scale));
            var brush = (SolidColorBrush)cells[(row + 4) * 9 + (column + 4)].Fill;
            brush.Color = Windows.UI.Color.FromArgb(255, pixel.Red, pixel.Green, pixel.Blue);
        }
        Canvas.SetLeft(_loupe, Math.Clamp(point.X + 18, 0, Math.Max(0, _overlay.ActualWidth - 100)));
        Canvas.SetTop(_loupe, Math.Clamp(point.Y + 18, 0, Math.Max(0, _overlay.ActualHeight - 100)));
        _loupe.Visibility = Visibility.Visible;
    }

    private async Task PickAsync(Point point)
    {
        if (_closing || _frame.Pixels.Length == 0) return;
        var color = Sample(point);
        // 与 mac 一样，取色值写入剪贴板并记入历史（来源 PastePlus）。
        try
        {
            await _copyText(PickedColor.Format(color.Red, color.Green, color.Blue, _colorFormat));
            if (_closing) return;
            _picking = false;
            _loupe.Visibility = Visibility.Collapsed;
            RefreshToolButtons();
            _hint.Text = L("颜色值已复制", "Color copied");
        }
        catch (Exception error)
        {
            Log.Error("复制颜色失败", error);
            if (!_closing) _hint.Text = L("无法复制颜色，请重试", "Unable to copy color. Please try again.");
        }
    }

    private async Task RestoreMemoryAsync(int direction)
    {
        if (_closing || _imageMode || _saving || _modalDialogOpen || !_settings.Current.ScreenshotMemory || !CommitText()) return;
        var loaded = await Task.Run(Services.CaptureMemory.Load);
        if (_closing || _frame.Pixels.Length == 0) return;
        var entries = loaded.Where(entry => entry.Display == DisplayKey).ToArray();
        if (entries.Length == 0) { _hint.Text = L("本屏还没有截图记忆", "No recent capture regions on this display"); return; }
        _memoryIndex = _memoryIndex < 0 ? 0 : (_memoryIndex + direction + entries.Length) % entries.Length;
        var entry = entries[_memoryIndex];
        if (!entry.Region.IsValid || entry.Region.X < 0 || entry.Region.Y < 0 || entry.Region.X + entry.Region.Width > _frame.Width || entry.Region.Y + entry.Region.Height > _frame.Height)
        { _hint.Text = L("保存的选区不适用于当前屏幕", "Saved region does not fit this display"); return; }
        try
        {
            var imagePath = Path.Combine(AppPaths.Default.Root, "ScreenshotSnapshots", Path.GetFileName(entry.Image));
            var bytes = await Task.Run(() => File.Exists(imagePath) ? File.ReadAllBytes(imagePath) : null);
            if (_closing) return;
            if (bytes is not null)
            {
                var decoded = await PixelImages.DecodeAsync(bytes);
                if (_closing) return;
                if (decoded.Width == _frame.Width && decoded.Height == _frame.Height)
                {
                    var nextBackground = await ImageRendering.FromPixelsAsync(decoded.Pixels, decoded.Width, decoded.Height);
                    if (_closing)
                    {
                        (nextBackground as IDisposable)?.Dispose();
                        return;
                    }
                    _frame = _frame with { Pixels = decoded.Pixels };
                    var previous = _background;
                    _background = nextBackground;
                    if (_root.Children.Count > 0 && _root.Children[0] is Image background) background.Source = _background;
                    (previous as IDisposable)?.Dispose();
                }
            }
        }
        catch (Exception error)
        {
            Log.Error("恢复截图快照失败", error);
            if (!_closing) _hint.Text = L("快照不可用，已恢复选区与标注", "Snapshot unavailable; restored selection and annotations");
        }
        if (_closing) return;
        HideXrayPreview();
        _pristinePixels = null;
        _lockedOccludedWindow = 0;
        _backgroundRefreshEpoch++;
        _region = entry.Region;
        ResetAgent();
        _document.Clear();
        foreach (var annotation in entry.Annotations) _document.Add(annotation);
        _locked = true;
        _toolbarManualCenter = null;
        _toolbarBounds = null;
        _hoverResizeEdges = 0;
        UpdateHandleHoverVisuals();
        SetToolbarDimmed(false);
        BuildScene(); ShowSelection();
        _toolbar.Visibility = Visibility.Visible; PlaceToolbar(); SetTool(StartingAnnotationTool());
    }

    private async Task ExecuteDirectActionAsync(ScreenshotPostSelectionAction action, bool applyStyle, string? saveDirectoryPath)
    {
        if (_closing || _saving || _modalDialogOpen || !_region.IsValid || _frame.Pixels.Length == 0) return;
        _saving = true;
        _locked = true;
        CancelElementDetection(global: true);
        StopSnapMorph();
        _snapMorph.Reset();
        ResetScrollSnapState();

        var frame = _frame;
        var region = _region;
        var scale = Scale;
        var displayKey = DisplayKey;
        var settingsSnapshot = _settings.Current;
        var outputRadius = _outputRadius;
        var outputPadding = _outputPadding;
        var outputShadow = _outputShadow;
        var defaultExportDir = ExportPaths.ResolveExportDirectory(settingsSnapshot);
        var memoryFrame = settingsSnapshot.ScreenshotMemory && frame.Pixels.Length > 0 ? frame : null;
        var copy = _copy;
        var copyText = _copyText;
        var pin = _pin;
        var notice = _notice;
        var onScreenshotSaved = _onScreenshotSaved;
        var copyGeneration = action == ScreenshotPostSelectionAction.Copy ? CopyOrderGate.BeginCopy() : 0;

        // 跳过工具条与背景解锁，立即隐藏遮罩并释放宿主池；所有裁剪、圆角阴影与编解码放后台执行。
        _finish();

        await RunDetachedDirectActionAsync(
            frame,
            region,
            scale,
            displayKey,
            settingsSnapshot,
            action,
            applyStyle,
            saveDirectoryPath,
            outputRadius,
            outputPadding,
            outputShadow,
            defaultExportDir,
            memoryFrame,
            copyGeneration,
            copy,
            copyText,
            pin,
            notice,
            onScreenshotSaved);
    }

    private static async Task RunDetachedDirectActionAsync(
        ScreenFrame frame,
        CaptureRegion region,
        double scale,
        string displayKey,
        AppSettings settingsSnapshot,
        ScreenshotPostSelectionAction action,
        bool applyStyle,
        string? saveDirectoryPath,
        double outputRadius,
        int outputPadding,
        bool outputShadow,
        string defaultExportDir,
        ScreenFrame? memoryFrame,
        long copyGeneration,
        Func<byte[], Task> copy,
        Func<string, Task> copyText,
        Func<PinCreationData, Task> pin,
        Action<string> notice,
        Action? onScreenshotSaved)
    {
        try
        {
            if (action == ScreenshotPostSelectionAction.Ocr)
            {
                var basePng = await Task.Run(() => frame.PngAsync(region));
                var recognized = (await Task.Run(() => OcrService.RecognizeAsync(basePng))).Trim();
                QueueMemorySave(memoryFrame, displayKey, region, Array.Empty<CaptureAnnotation>());
                if (recognized.Length == 0)
                {
                    notice(L("未识别到文字。", "No text recognized."));
                    return;
                }
                await copyText(recognized);
                onScreenshotSaved?.Invoke();
                notice(L("已识别并复制文字。", "Text recognized and copied."));
                return;
            }

            if (action == ScreenshotPostSelectionAction.Pin)
            {
                var effectiveRadius = applyStyle ? outputRadius : 0;
                var pinStyle = CaptureExportLayout.ResolveOutputStyle(forPin: true, effectiveRadius, outputPadding, outputShadow, settingsSnapshot.ScreenshotBackground);
                var pinSnapshot = new CaptureExportSnapshot(
                    SourceFrame: frame,
                    CroppedPixels: null,
                    AnnotatedPremultipliedPixels: null,
                    Region: region,
                    Annotations: Array.Empty<CaptureAnnotation>(),
                    Scale: scale,
                    DisplayKey: displayKey,
                    OutputStyle: pinStyle,
                    ExportFormat: ImageExportFormat.Png,
                    MemoryFrame: memoryFrame);
                var (basePng, displayPng) = await Task.Run(() => RenderPinBytesAsync(pinSnapshot));
                var style = new PinStyleMetadata(effectiveRadius, outputPadding, outputShadow, settingsSnapshot.ScreenshotBackground, scale);
                await pin(new PinCreationData(basePng, displayPng, Array.Empty<CaptureAnnotation>(), style));
                QueueMemorySave(memoryFrame, displayKey, region, Array.Empty<CaptureAnnotation>());
                return;
            }

            var outputStyle = applyStyle
                ? CaptureExportLayout.ResolveOutputStyle(forPin: false, outputRadius, outputPadding, outputShadow, settingsSnapshot.ScreenshotBackground)
                : new ScreenshotOutput(Radius: 0, Padding: 0, Shadow: false, Background: 0);

            if (action == ScreenshotPostSelectionAction.Save)
            {
                var format = settingsSnapshot.ImageExportFormat;
                var targetDir = string.IsNullOrWhiteSpace(saveDirectoryPath)
                    ? defaultExportDir
                    : ExportDirectory.Resolve(saveDirectoryPath, defaultExportDir);
                var saveSnapshot = new CaptureExportSnapshot(
                    SourceFrame: frame,
                    CroppedPixels: null,
                    AnnotatedPremultipliedPixels: null,
                    Region: region,
                    Annotations: Array.Empty<CaptureAnnotation>(),
                    Scale: scale,
                    DisplayKey: displayKey,
                    OutputStyle: outputStyle,
                    ExportFormat: format,
                    MemoryFrame: memoryFrame);
                await Task.Run(async () =>
                {
                    var encoded = await RenderExportBytesAsync(saveSnapshot, CancellationToken.None).ConfigureAwait(false);
                    ClipboardRecordExport.SaveImage(encoded, targetDir, format);
                });
                onScreenshotSaved?.Invoke();
                QueueMemorySave(memoryFrame, displayKey, region, Array.Empty<CaptureAnnotation>());
                notice(ExportPaths.SavedNotice(targetDir) + L("。", "."));
                return;
            }

            var copySnapshot = new CaptureExportSnapshot(
                SourceFrame: frame,
                CroppedPixels: null,
                AnnotatedPremultipliedPixels: null,
                Region: region,
                Annotations: Array.Empty<CaptureAnnotation>(),
                Scale: scale,
                DisplayKey: displayKey,
                OutputStyle: outputStyle,
                ExportFormat: ImageExportFormat.Png,
                MemoryFrame: memoryFrame);
            var png = await Task.Run(() => RenderExportBytesAsync(copySnapshot, CancellationToken.None));
            var copied = await CopyOrderGate.RunOrderedAsync(copyGeneration, () => copy(png));
            QueueMemorySave(memoryFrame, displayKey, region, Array.Empty<CaptureAnnotation>());
            if (copied)
                notice(L("截图已复制到剪贴板。", "Screenshot copied to clipboard."));
        }
        catch (Exception error)
        {
            Log.Error("直接输出截图失败", error);
            notice(error is InvalidOperationException ? error.Message : L("无法完成截图操作，请重试。", "Unable to complete screenshot action. Please try again."));
        }
    }

    private void DispatchPostSelectionIntent()
    {
        switch (PostSelectionIntent)
        {
            case ScreenshotCapturePostSelectionAction.Ocr:
                _ = RecognizeAsync();
                break;
            case ScreenshotCapturePostSelectionAction.Translate:
                _ = TranslateAsync();
                break;
            case ScreenshotCapturePostSelectionAction.Record:
                if (!_imageMode) ShowRecordSettings();
                break;
        }
    }

    private Task RecognizeAsync() => OpenTextResultAsync(autoTranslate: false);

    private Task TranslateAsync() => OpenTextResultAsync(autoTranslate: true);

    private async Task OpenTextResultAsync(bool autoTranslate)
    {
        if (_closing || _saving || _modalDialogOpen || !_locked || _frame.Pixels.Length == 0 || !CommitText()) return;
        CloseRecordSettings();
        if (_root.XamlRoot is not { } xamlRoot) return;
        var frame = _frame;
        var region = _region;
        _modalDialogOpen = true;
        try
        {
            var hwnd = Win32Interop.GetWindowFromWindowId(Host.AppWindow.Id);
            Activate();
            WindowHelper.BringToForeground(hwnd);
            // 立即弹出结果窗口显示识别中状态，避免离线模型冷加载或大图裁剪期间 1-2 秒无反馈导致用户重复点击。
            await TextResultDialog.ShowAsync(
                xamlRoot,
                hwnd,
                Activate,
                async cancel =>
                {
                    var png = await frame.PngAsync(region);
                    cancel.ThrowIfCancellationRequested();
                    if (_closing) return ("", []);
                    var detailed = await OcrService.RecognizeDetailedAsync(png);
                    cancel.ThrowIfCancellationRequested();
                    // 排查用：截图区域与识别结果的行数不对时，一眼能看出是裁小了还是 OCR 只出了一行。
                    Log.Info($"识别文字：裁剪 {region.Width}×{region.Height}，得到 {detailed.Text.Length} 字符 / {detailed.Text.Split('\n').Length} 行（{detailed.Blocks.Count} 词块）");
                    return detailed;
                },
                _settings,
                _copyText,
                autoTranslate: autoTranslate);
        }
        catch (Exception error)
        {
            Log.Error(autoTranslate ? "打开翻译文字窗口失败" : "打开识别文字窗口失败", error);
            if (!_closing) _hint.Text = error.Message;
        }
        finally { _modalDialogOpen = false; }
    }

    private void DrawMosaic(CaptureAnnotation annotation, Canvas layer)
    {
        if (_closing || _frame.Pixels.Length == 0 || _frame.Width <= 0 || _frame.Height <= 0 || _region.Width <= 0 || _region.Height <= 0) return;
        var block = Math.Max(6, annotation.Size * 4);
        var left = Math.Min(annotation.Start.X, annotation.End.X) * _region.Width;
        var top = Math.Min(annotation.Start.Y, annotation.End.Y) * _region.Height;
        var right = Math.Max(annotation.Start.X, annotation.End.X) * _region.Width;
        var bottom = Math.Max(annotation.Start.Y, annotation.End.Y) * _region.Height;
        var x0 = Math.Clamp((int)Math.Floor(left), 0, _region.Width);
        var y0 = Math.Clamp((int)Math.Floor(top), 0, _region.Height);
        var x1 = Math.Clamp((int)Math.Ceiling(right), x0, _region.Width);
        var y1 = Math.Clamp((int)Math.Ceiling(bottom), y0, _region.Height);
        var pixelWidth = x1 - x0;
        var pixelHeight = y1 - y0;
        if (pixelWidth <= 0 || pixelHeight <= 0) return;

        var buffer = new byte[checked(pixelWidth * pixelHeight * 4)];
        var bgraPixels = MemoryMarshal.Cast<byte, uint>(buffer.AsSpan());
        var source = _frame.Pixels;
        for (var row = top; row < bottom; row += block)
        for (var column = left; column < right; column += block)
        {
            var sampleRow = Math.Clamp(_region.Y + (int)(row + block / 2), 0, _frame.Height - 1);
            var sampleColumn = Math.Clamp(_region.X + (int)(column + block / 2), 0, _frame.Width - 1);
            var offset = (sampleRow * _frame.Width + sampleColumn) * 4;
            if (offset < 0 || offset + 2 >= source.Length) continue;
            var bgra = (uint)(source[offset] | (source[offset + 1] << 8) | (source[offset + 2] << 16) | (255u << 24));
            var by0 = Math.Clamp((int)Math.Floor(row) - y0, 0, pixelHeight);
            var by1 = Math.Clamp((int)Math.Ceiling(Math.Min(bottom, row + block)) - y0, by0, pixelHeight);
            var bx0 = Math.Clamp((int)Math.Floor(column) - x0, 0, pixelWidth);
            var bx1 = Math.Clamp((int)Math.Ceiling(Math.Min(right, column + block)) - x0, bx0, pixelWidth);
            var spanWidth = bx1 - bx0;
            if (spanWidth <= 0) continue;
            for (var py = by0; py < by1; py++)
                bgraPixels.Slice(py * pixelWidth + bx0, spanWidth).Fill(bgra);
        }

        var bitmap = new WriteableBitmap(pixelWidth, pixelHeight);
        using (var stream = bitmap.PixelBuffer.AsStream())
        {
            stream.Write(buffer, 0, buffer.Length);
        }
        bitmap.Invalidate();
        var image = new Image
        {
            Source = bitmap,
            Width = pixelWidth / Scale,
            Height = pixelHeight / Scale,
            Stretch = Stretch.Fill,
            IsHitTestVisible = false,
        };
        Canvas.SetLeft(image, x0 / Scale);
        Canvas.SetTop(image, y0 / Scale);
        layer.Children.Add(image);
    }

    private void DrawRestoreMask(CaptureAnnotation annotation, Canvas layer)
    {
        if (_closing || _frame.Pixels.Length == 0 || _frame.Width <= 0 || _frame.Height <= 0 || _region.Width <= 0 || _region.Height <= 0 || annotation.Points.Length == 0)
            return;
        var radius = Math.Max(2.0, annotation.Size / 2.0);
        var expand = radius + 1.5;
        double minX = double.PositiveInfinity, minY = double.PositiveInfinity, maxX = double.NegativeInfinity, maxY = double.NegativeInfinity;
        foreach (var point in annotation.Points)
        {
            var px = point.X * _region.Width;
            var py = point.Y * _region.Height;
            if (px < minX) minX = px;
            if (py < minY) minY = py;
            if (px > maxX) maxX = px;
            if (py > maxY) maxY = py;
        }
        var x0 = Math.Clamp((int)Math.Floor(minX - expand), 0, _region.Width);
        var y0 = Math.Clamp((int)Math.Floor(minY - expand), 0, _region.Height);
        var x1 = Math.Clamp((int)Math.Ceiling(maxX + expand), x0, _region.Width);
        var y1 = Math.Clamp((int)Math.Ceiling(maxY + expand), y0, _region.Height);
        var pixelWidth = x1 - x0;
        var pixelHeight = y1 - y0;
        if (pixelWidth <= 0 || pixelHeight <= 0) return;

        var alphaMask = new byte[checked(pixelWidth * pixelHeight)];
        void StampSegment(double ax, double ay, double bx, double by)
        {
            var sx0 = Math.Clamp((int)Math.Floor(Math.Min(ax, bx) - expand) - x0, 0, pixelWidth - 1);
            var sx1 = Math.Clamp((int)Math.Ceiling(Math.Max(ax, bx) + expand) - x0, 0, pixelWidth - 1);
            var sy0 = Math.Clamp((int)Math.Floor(Math.Min(ay, by) - expand) - y0, 0, pixelHeight - 1);
            var sy1 = Math.Clamp((int)Math.Ceiling(Math.Max(ay, by) + expand) - y0, 0, pixelHeight - 1);
            var dx = bx - ax;
            var dy = by - ay;
            var lenSq = dx * dx + dy * dy;
            var limit = radius + 0.5;
            var limitSq = limit * limit;
            for (var py = sy0; py <= sy1; py++)
            {
                var cy = y0 + py + 0.5;
                var rowBase = py * pixelWidth;
                for (var px = sx0; px <= sx1; px++)
                {
                    var cx = x0 + px + 0.5;
                    var t = lenSq == 0 ? 0 : Math.Clamp(((cx - ax) * dx + (cy - ay) * dy) / lenSq, 0, 1);
                    var distX = cx - ax - t * dx;
                    var distY = cy - ay - t * dy;
                    var distSq = distX * distX + distY * distY;
                    if (distSq > limitSq) continue;
                    var coverage = (byte)Math.Clamp((int)Math.Round((limit - Math.Sqrt(distSq)) * 255.0), 0, 255);
                    if (coverage > alphaMask[rowBase + px]) alphaMask[rowBase + px] = coverage;
                }
            }
        }

        if (annotation.Points.Length == 1)
        {
            var p = annotation.Points[0];
            StampSegment(p.X * _region.Width, p.Y * _region.Height, p.X * _region.Width, p.Y * _region.Height);
        }
        else
        {
            for (var index = 1; index < annotation.Points.Length; index++)
            {
                var prev = annotation.Points[index - 1];
                var next = annotation.Points[index];
                StampSegment(prev.X * _region.Width, prev.Y * _region.Height, next.X * _region.Width, next.Y * _region.Height);
            }
        }

        var buffer = new byte[checked(pixelWidth * pixelHeight * 4)];
        var source = _frame.Pixels;
        for (var py = 0; py < pixelHeight; py++)
        {
            var srcY = Math.Clamp(_region.Y + y0 + py, 0, _frame.Height - 1);
            var srcRowBase = srcY * _frame.Width;
            var maskRowBase = py * pixelWidth;
            for (var px = 0; px < pixelWidth; px++)
            {
                var alpha = alphaMask[maskRowBase + px];
                if (alpha == 0) continue;
                var srcX = Math.Clamp(_region.X + x0 + px, 0, _frame.Width - 1);
                var srcOff = (srcRowBase + srcX) * 4;
                var dstOff = (maskRowBase + px) * 4;
                if (alpha == 255)
                {
                    buffer[dstOff] = source[srcOff];
                    buffer[dstOff + 1] = source[srcOff + 1];
                    buffer[dstOff + 2] = source[srcOff + 2];
                    buffer[dstOff + 3] = 255;
                }
                else
                {
                    buffer[dstOff] = (byte)(source[srcOff] * alpha / 255);
                    buffer[dstOff + 1] = (byte)(source[srcOff + 1] * alpha / 255);
                    buffer[dstOff + 2] = (byte)(source[srcOff + 2] * alpha / 255);
                    buffer[dstOff + 3] = alpha;
                }
            }
        }

        var bitmap = new WriteableBitmap(pixelWidth, pixelHeight);
        using (var stream = bitmap.PixelBuffer.AsStream())
        {
            stream.Write(buffer, 0, buffer.Length);
        }
        bitmap.Invalidate();
        var image = new Image
        {
            Source = bitmap,
            Width = pixelWidth / Scale,
            Height = pixelHeight / Scale,
            Stretch = Stretch.Fill,
            IsHitTestVisible = false,
        };
        Canvas.SetLeft(image, x0 / Scale);
        Canvas.SetTop(image, y0 / Scale);
        layer.Children.Add(image);
    }

    /// <summary>拼接结果原像素进入现有标注器，长画面用滚动区域显示，不缩小导出内容。</summary>
    private static async Task OpenLongImageAsync(
        ScreenFrame frame,
        Palette palette,
        SettingsService settings,
        Func<byte[], Task> copy,
        Func<string, Task> copyText,
        Func<PinCreationData, Task> pin,
        Action<string> notice,
        EventHandler<Window>? mediaOpened,
        Action? onScreenshotSaved)
    {
        ScreenshotWindow? editor = null;
        try
        {
            editor = new ScreenshotWindow(new CaptureHost(reusable: false), frame, palette, [], settings, copy, copyText, pin, () => editor?.Dismiss(), notice, imageMode: true, onScreenshotSaved: onScreenshotSaved);
            mediaOpened?.Invoke(null, editor.Host);
            await editor.PrepareAsync();
            editor.Present(focus: true);
        }
        catch { editor?.Dismiss(); throw; }
    }
}
