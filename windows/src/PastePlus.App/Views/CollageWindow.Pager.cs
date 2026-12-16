using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Records;
using PastePlus.Core.Services;
using PastePlus.Native.Clipboard;
using PastePlus.Native.Windowing;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

internal sealed partial class CollageWindow
{
    private bool _pagerDialogOpen;

    private async Task OpenLongPagerDialogAsync()
    {
        if (_closed || _working || _pagerDialogOpen || _root.XamlRoot is not { } xamlRoot)
            return;

        _pagerDialogOpen = true;
        CancellationTokenSource? analyzeCts = null;
        try
        {
            string? initialPath = await ResolveInitialPagerImagePathAsync();
            if (_closed)
                return;

            if (initialPath is null)
            {
                var hwnd = Microsoft.UI.Win32Interop.GetWindowFromWindowId(AppWindow.Id);
                initialPath = FolderDialog.ChooseFile(
                    hwnd,
                    L("选择需要智能分页的长图", "Choose Long Image for Smart Paging"),
                    L("图片文件", "Image Files"),
                    "*.png;*.jpg;*.jpeg;*.webp;*.bmp");
                if (_closed || string.IsNullOrWhiteSpace(initialPath))
                    return;
            }

            string currentPath = initialPath;
            var selectedAspect = LongImagePageAspectRatio.ThreeByFour;
            LongImagePageAspectRatio[] aspects =
            [
                LongImagePageAspectRatio.ThreeByFour,
                LongImagePageAspectRatio.FourByFive,
                LongImagePageAspectRatio.NineBySixteen,
                LongImagePageAspectRatio.A4Portrait,
                LongImagePageAspectRatio.OneByOne,
            ];

            var fileLabel = Label(Path.GetFileName(currentPath), 12, _palette.TextSecondary, FontWeights.SemiBold);
            var summaryLabel = Label(L("正在分析长图尺寸与空白行…", "Analyzing image dimensions and whitespace gaps..."), 12, _palette.TextPrimary);
            summaryLabel.TextWrapping = TextWrapping.Wrap;
            var slicesPreview = Label("", 11, _palette.TextMuted);
            slicesPreview.TextWrapping = TextWrapping.Wrap;

            byte[]? decodedPixels = null;
            int pixelWidth = 0;
            int pixelHeight = 0;
            double[] rowEnergies = [];
            IReadOnlyList<LongImagePageSlice> plannedSlices = [];
            int analyzeGeneration = 0;
            bool dialogClosed = false;

            var dialog = new ContentDialog
            {
                XamlRoot = xamlRoot,
                Title = L("长图智能分页导出", "Smart Long-Image Pager"),
                PrimaryButtonText = L("选择文件夹并导出", "Choose Folder & Export"),
                CloseButtonText = L("取消", "Cancel"),
                IsPrimaryButtonEnabled = false,
            };

            void RefreshSlices()
            {
                if (decodedPixels is null || pixelWidth <= 0 || pixelHeight <= 0)
                {
                    plannedSlices = [];
                    slicesPreview.Text = "";
                    dialog.IsPrimaryButtonEnabled = false;
                    return;
                }
                plannedSlices = LongImagePagePlanner.PlanPages(pixelWidth, pixelHeight, rowEnergies, selectedAspect);
                summaryLabel.Text = L(
                    $"原图 {pixelWidth}×{pixelHeight} · 按 {selectedAspect.ShortLabel()} 智能切分为 {plannedSlices.Count} 页（自动避开文字行）",
                    $"Source {pixelWidth}×{pixelHeight} · Planned {plannedSlices.Count} {selectedAspect.ShortLabel()} pages (whitespace-snapped)");
                slicesPreview.Text = string.Join(
                    "\n",
                    plannedSlices.Take(10).Select(s => $"P{s.PageNumber}: {pixelWidth}×{s.Height}  (y: {s.StartY}–{s.EndY})")
                    .Concat(plannedSlices.Count > 10 ? [$"… (+{plannedSlices.Count - 10})"] : []));
                dialog.IsPrimaryButtonEnabled = plannedSlices.Count > 0;
            }

            async Task AnalyzePathAsync(string path)
            {
                int generation = ++analyzeGeneration;
                var previousCts = analyzeCts;
                var runCts = new CancellationTokenSource();
                analyzeCts = runCts;
                if (previousCts is not null)
                {
                    try { previousCts.Cancel(); } catch (ObjectDisposedException) { }
                    previousCts.Dispose();
                }
                var token = runCts.Token;

                decodedPixels = null;
                pixelWidth = 0;
                pixelHeight = 0;
                rowEnergies = [];
                plannedSlices = [];
                dialog.IsPrimaryButtonEnabled = false;
                fileLabel.Text = Path.GetFileName(path);
                summaryLabel.Text = L("正在分析长图尺寸与空白行…", "Analyzing image dimensions and whitespace gaps...");
                slicesPreview.Text = "";

                try
                {
                    var (pixels, width, height, energies) = await Task.Run(async () =>
                    {
                        token.ThrowIfCancellationRequested();
                        var info = new FileInfo(path);
                        if (!info.Exists)
                            throw new FileNotFoundException(L("图片文件已不存在", "Image file no longer exists"), path);
                        if (info.Length > MaxImageFileBytes)
                            throw new InvalidDataException(L("图片文件不能超过 50 MB", "Image files cannot exceed 50 MB"));

                        var bytes = await File.ReadAllBytesAsync(path, token).ConfigureAwait(false);
                        token.ThrowIfCancellationRequested();
                        var decoded = await DecodeRespectingExifAsync(bytes, token).ConfigureAwait(false);
                        token.ThrowIfCancellationRequested();
                        int stride = checked(decoded.Width * 4);
                        var rowProfile = LongImagePagePlanner.ComputeRowEnergyProfile(decoded.Pixels, decoded.Width, decoded.Height, stride);
                        return (decoded.Pixels, decoded.Width, decoded.Height, rowProfile);
                    }, token);

                    if (_closed || dialogClosed || token.IsCancellationRequested || generation != analyzeGeneration)
                        return;

                    currentPath = path;
                    decodedPixels = pixels;
                    pixelWidth = width;
                    pixelHeight = height;
                    rowEnergies = energies;
                    RefreshSlices();
                }
                catch (OperationCanceledException) when (token.IsCancellationRequested || dialogClosed || _closed || generation != analyzeGeneration)
                {
                }
                catch (Exception error)
                {
                    if (_closed || dialogClosed || generation != analyzeGeneration)
                        return;
                    decodedPixels = null;
                    pixelWidth = 0;
                    pixelHeight = 0;
                    rowEnergies = [];
                    plannedSlices = [];
                    dialog.IsPrimaryButtonEnabled = false;
                    Log.Error("长图分页分析失败", error);
                    summaryLabel.Text = L($"无法读取图片：{error.Message}", $"Could not read image: {error.Message}");
                    slicesPreview.Text = "";
                }
            }

            var chooseAnother = new Button
            {
                Content = SingleLineContent(L("换一张图…", "Choose Image…")),
                VerticalAlignment = VerticalAlignment.Center,
            };
            chooseAnother.Click += (_, _) =>
            {
                if (_closed || dialogClosed)
                    return;
                var hwnd = Microsoft.UI.Win32Interop.GetWindowFromWindowId(AppWindow.Id);
                var picked = FolderDialog.ChooseFile(
                    hwnd,
                    L("选择需要智能分页的长图", "Choose Long Image for Smart Paging"),
                    L("图片文件", "Image Files"),
                    "*.png;*.jpg;*.jpeg;*.webp;*.bmp");
                if (!_closed && !dialogClosed && !string.IsNullOrWhiteSpace(picked))
                    _ = AnalyzePathAsync(picked);
            };

            var aspectSegment = CreateSegmented(
                _palette,
                aspects.Select(a => a.ShortLabel()).ToArray(),
                0,
                index =>
                {
                    selectedAspect = aspects[index];
                    RefreshSlices();
                },
                minItemWidth: 46);

            var headerRow = new Grid { ColumnSpacing = 8 };
            headerRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            headerRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            fileLabel.VerticalAlignment = VerticalAlignment.Center;
            headerRow.Children.Add(fileLabel);
            Grid.SetColumn(chooseAnother, 1);
            headerRow.Children.Add(chooseAnother);

            var content = new StackPanel { Spacing = 12, MinWidth = 380 };
            content.Children.Add(headerRow);
            content.Children.Add(aspectSegment.Root);
            content.Children.Add(summaryLabel);
            content.Children.Add(slicesPreview);
            dialog.Content = content;

            dialog.Closed += (_, _) =>
            {
                dialogClosed = true;
                analyzeGeneration++;
                try { analyzeCts?.Cancel(); } catch (ObjectDisposedException) { }
            };

            _ = AnalyzePathAsync(currentPath);
            var dialogResult = await dialog.ShowAsync();
            if (_closed || dialogResult != ContentDialogResult.Primary || plannedSlices.Count == 0 || decodedPixels is null)
                return;

            var ownerHwnd = Microsoft.UI.Win32Interop.GetWindowFromWindowId(AppWindow.Id);
            var targetFolder = FolderDialog.Choose(
                ownerHwnd,
                L("选择长图分页导出文件夹", "Choose Export Folder for Pages"),
                ExportPaths.ResolveExportDirectory(_settings.Current));
            if (_closed || string.IsNullOrWhiteSpace(targetFolder))
                return;

            _working = true;
            try
            {
                var format = _settings.Current.ImageExportFormat;
                var ext = ImageExport.FileExtension(format);
                var basePrefix = $"{L("长图分页", "Paged")}-{DateTime.Now:yyyyMMdd-HHmmss}";
                var exportPixels = decodedPixels;
                int exportWidth = pixelWidth;
                var exportSlices = plannedSlices;

                int written = await Task.Run(async () =>
                {
                    int stride = checked(exportWidth * 4);
                    string prefix = ResolveUniquePagePrefix(targetFolder, basePrefix, ext, exportSlices);
                    int count = 0;

                    foreach (var slice in exportSlices)
                    {
                        if (_closed)
                            break;
                        int sliceBytesLen = checked(slice.Height * stride);
                        var slicePixels = new byte[sliceBytesLen];
                        System.Buffer.BlockCopy(exportPixels, checked(slice.StartY * stride), slicePixels, 0, sliceBytesLen);
                        var encoded = await ImageCodec.EncodePixelsAsync(slicePixels, exportWidth, slice.Height, premultipliedAlpha: false, format).ConfigureAwait(false);
                        var filePath = Path.Combine(targetFolder, $"{prefix}-P{slice.PageNumber:00}.{ext}");
                        await File.WriteAllBytesAsync(filePath, encoded).ConfigureAwait(false);
                        count++;
                    }

                    return count;
                });

                if (_closed)
                    return;
                ShowStatus(L($"已导出 {written} 页到「{Path.GetFileName(targetFolder)}」", $"Exported {written} pages to \"{Path.GetFileName(targetFolder)}\""));
            }
            catch (Exception error)
            {
                Log.Error("长图分页导出失败", error);
                if (!_closed)
                    ShowStatus(L($"分页导出失败：{error.Message}", $"Page export failed: {error.Message}"));
            }
            finally
            {
                _working = false;
            }
        }
        finally
        {
            if (analyzeCts is not null)
            {
                try { analyzeCts.Cancel(); } catch (ObjectDisposedException) { }
                analyzeCts.Dispose();
            }
            _pagerDialogOpen = false;
        }
    }

    private static async Task<(byte[] Pixels, int Width, int Height)> DecodeRespectingExifAsync(
        byte[] imageBytes,
        CancellationToken cancellationToken)
    {
        using var stream = new InMemoryRandomAccessStream();
        using (var writer = new DataWriter(stream.GetOutputStreamAt(0)))
        {
            writer.WriteBytes(imageBytes);
            await writer.StoreAsync().AsTask(cancellationToken).ConfigureAwait(false);
            writer.DetachStream();
        }
        stream.Seek(0);

        var decoder = await BitmapDecoder.CreateAsync(stream).AsTask(cancellationToken).ConfigureAwait(false);
        uint width = decoder.OrientedPixelWidth;
        uint height = decoder.OrientedPixelHeight;
        if (width == 0 || height == 0)
            throw new InvalidDataException(L("无法识别图片尺寸", "Could not read image dimensions"));
        if ((long)width * height > 80_000_000)
            throw new InvalidDataException(L("图片超过 8000 万像素，请缩小后重试", "Image exceeds 80 megapixels. Resize and try again."));

        var provider = await decoder.GetPixelDataAsync(
            BitmapPixelFormat.Bgra8,
            BitmapAlphaMode.Straight,
            new BitmapTransform(),
            ExifOrientationMode.RespectExifOrientation,
            ColorManagementMode.ColorManageToSRgb).AsTask(cancellationToken).ConfigureAwait(false);

        return (provider.DetachPixelData(), (int)width, (int)height);
    }

    private static string ResolveUniquePagePrefix(
        string targetFolder,
        string basePrefix,
        string ext,
        IReadOnlyList<LongImagePageSlice> slices)
    {
        string candidate = basePrefix;
        int suffix = 2;
        while (true)
        {
            bool collision = false;
            foreach (var slice in slices)
            {
                var path = Path.Combine(targetFolder, $"{candidate}-P{slice.PageNumber:00}.{ext}");
                if (File.Exists(path))
                {
                    collision = true;
                    break;
                }
            }
            if (!collision)
                return candidate;
            candidate = $"{basePrefix}-{suffix}";
            suffix++;
        }
    }

    private Task<string?> ResolveInitialPagerImagePathAsync()
    {
        string? selectedCandidate = null;
        if (_selectedSlot is { } selected && _slots.TryGetValue(selected, out var slotImg) && slotImg.Record is { } rid)
        {
            var match = _records.FirstOrDefault(r => r.Id == rid);
            if (match is not null)
                selectedCandidate = _history.ImageFilePath(match);
        }

        var candidates = new List<string>(24);
        foreach (var record in _records.Take(24))
        {
            if (_history.ImageFilePath(record) is { } path)
                candidates.Add(path);
        }

        return Task.Run(() => ResolveInitialPagerImagePathFromCandidates(selectedCandidate, candidates));
    }

    private static string? ResolveInitialPagerImagePathFromCandidates(
        string? selectedCandidate,
        IReadOnlyList<string> candidates)
    {
        if (!string.IsNullOrWhiteSpace(selectedCandidate) && File.Exists(selectedCandidate))
            return selectedCandidate;

        string? fallback = null;
        double bestRatio = 0;
        var headerBuf = new byte[24];
        foreach (var path in candidates)
        {
            if (!File.Exists(path)) continue;
            if (TryReadPngDimensions(path, headerBuf, out int w, out int h) && w > 0)
            {
                double ratio = h / (double)w;
                if (fallback is null || ratio > bestRatio)
                {
                    bestRatio = ratio;
                    fallback = path;
                }
            }
            else if (fallback is null)
            {
                fallback = path;
            }
        }
        return fallback;
    }

    private static bool TryReadPngDimensions(string path, byte[] buffer, out int width, out int height)
    {
        width = 0;
        height = 0;
        try
        {
            using var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
            int read = fs.Read(buffer, 0, 24);
            return read == 24 && PngInfo.TryReadSize(buffer.AsSpan(0, 24), out width, out height);
        }
        catch
        {
            return false;
        }
    }
}
