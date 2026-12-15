using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Records;
using PastePlus.Core.Services;
using PastePlus.Native.Capture;
using PastePlus.Native.Clipboard;
using PastePlus.Native.Windowing;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

internal sealed partial class CollageWindow
{
    private async Task OpenLongPagerDialogAsync()
    {
        if (_closed || _working || _root.XamlRoot is not { } xamlRoot)
            return;

        string? initialPath = ResolveInitialPagerImagePath();
        if (initialPath is null)
        {
            var hwnd = Microsoft.UI.Win32Interop.GetWindowFromWindowId(AppWindow.Id);
            initialPath = FolderDialog.ChooseFile(
                hwnd,
                L("选择需要智能分页的长图", "Choose Long Image for Smart Paging"),
                L("图片文件", "Image Files"),
                "*.png;*.jpg;*.jpeg;*.webp;*.bmp");
            if (string.IsNullOrWhiteSpace(initialPath))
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

        void RefreshSlices()
        {
            if (pixelWidth <= 0 || pixelHeight <= 0)
            {
                plannedSlices = [];
                slicesPreview.Text = "";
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
        }

        async Task AnalyzePathAsync(string path)
        {
            fileLabel.Text = Path.GetFileName(path);
            summaryLabel.Text = L("正在分析长图尺寸与空白行…", "Analyzing image dimensions and whitespace gaps...");
            slicesPreview.Text = "";
            try
            {
                var bytes = await File.ReadAllBytesAsync(path);
                var decoded = await PixelImages.DecodeAsync(bytes);
                var energies = await Task.Run(() =>
                    LongImagePagePlanner.ComputeRowEnergyProfile(decoded.Pixels, decoded.Width, decoded.Height, decoded.Width * 4));
                if (_closed) return;
                currentPath = path;
                decodedPixels = decoded.Pixels;
                pixelWidth = decoded.Width;
                pixelHeight = decoded.Height;
                rowEnergies = energies;
                RefreshSlices();
            }
            catch (Exception error)
            {
                Log.Error("长图分页分析失败", error);
                summaryLabel.Text = L($"无法读取图片：{error.Message}", $"Could not read image: {error.Message}");
            }
        }

        var chooseAnother = new Button
        {
            Content = SingleLineContent(L("换一张图…", "Choose Image…")),
            VerticalAlignment = VerticalAlignment.Center,
        };
        chooseAnother.Click += (_, _) =>
        {
            var hwnd = Microsoft.UI.Win32Interop.GetWindowFromWindowId(AppWindow.Id);
            var picked = FolderDialog.ChooseFile(
                hwnd,
                L("选择需要智能分页的长图", "Choose Long Image for Smart Paging"),
                L("图片文件", "Image Files"),
                "*.png;*.jpg;*.jpeg;*.webp;*.bmp");
            if (!string.IsNullOrWhiteSpace(picked))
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

        var dialog = new ContentDialog
        {
            XamlRoot = xamlRoot,
            Title = L("长图智能分页导出", "Smart Long-Image Pager"),
            Content = content,
            PrimaryButtonText = L("选择文件夹并导出", "Choose Folder & Export"),
            CloseButtonText = L("取消", "Cancel"),
        };

        _ = AnalyzePathAsync(currentPath);
        if (await dialog.ShowAsync() != ContentDialogResult.Primary || plannedSlices.Count == 0 || decodedPixels is null)
            return;

        var ownerHwnd = Microsoft.UI.Win32Interop.GetWindowFromWindowId(AppWindow.Id);
        var targetFolder = FolderDialog.Choose(
            ownerHwnd,
            L("选择长图分页导出文件夹", "Choose Export Folder for Pages"),
            ExportPaths.ResolveExportDirectory(_settings.Current));
        if (string.IsNullOrWhiteSpace(targetFolder))
            return;

        _working = true;
        try
        {
            var format = _settings.Current.ImageExportFormat;
            var ext = ImageExport.FileExtension(format);
            var prefix = $"{L("长图分页", "Paged")}-{DateTime.Now:yyyyMMdd-HHmmss}";
            int stride = pixelWidth * 4;
            int written = 0;

            foreach (var slice in plannedSlices)
            {
                int sliceBytesLen = checked(slice.Height * stride);
                var slicePixels = new byte[sliceBytesLen];
                Buffer.BlockCopy(decodedPixels, checked(slice.StartY * stride), slicePixels, 0, sliceBytesLen);
                var encoded = await ImageCodec.EncodePixelsAsync(slicePixels, pixelWidth, slice.Height, premultipliedAlpha: false, format);
                var filePath = Path.Combine(targetFolder, $"{prefix}-P{slice.PageNumber:00}.{ext}");
                await File.WriteAllBytesAsync(filePath, encoded);
                written++;
            }

            ShowStatus(L($"已导出 {written} 页到「{Path.GetFileName(targetFolder)}」", $"Exported {written} pages to \"{Path.GetFileName(targetFolder)}\""));
        }
        catch (Exception error)
        {
            Log.Error("长图分页导出失败", error);
            ShowStatus(L($"分页导出失败：{error.Message}", $"Page export failed: {error.Message}"));
        }
        finally
        {
            _working = false;
        }
    }

    private string? ResolveInitialPagerImagePath()
    {
        if (_selectedSlot is { } selected && _slots.TryGetValue(selected, out var slotImg) && slotImg.Record is { } rid)
        {
            var match = _records.FirstOrDefault(r => r.Id == rid);
            if (match is not null && _history.ImageFilePath(match) is { } selectedPath && File.Exists(selectedPath))
                return selectedPath;
        }

        string? fallback = null;
        double bestRatio = 0;
        var headerBuf = new byte[24];
        foreach (var record in _records.Take(24))
        {
            var path = _history.ImageFilePath(record);
            if (path is null || !File.Exists(path)) continue;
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
