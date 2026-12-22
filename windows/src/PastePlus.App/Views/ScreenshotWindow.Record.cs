using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Settings;
using PastePlus.Native.Windowing;
using Windows.System;

namespace PastePlus.App.Views;

/// <summary>
/// 录屏设置（mac RecordSettingsPanelView）：点工具条上的录屏按钮后贴在选区旁边，宽 300。
/// 选好后“开始录制”关闭截图遮罩，换成录制区域细框和顶部的录制浮条（RecordingWindow），用户可以正常操作桌面。
/// </summary>
internal sealed partial class ScreenshotWindow
{
    private static readonly int[] DurationPresets = Core.Recording.RecordingQuality.Mp4DurationPresets;
    private static readonly int[] FrameRates = Core.Recording.RecordingQuality.FrameRates;
    private static double RecordPanelWidth => IsEnglish ? 360 : 316;

    private Grid? _recordPanel;
    private RecordingPreferences _recordDraft = new();

    private void ShowRecordSettings()
    {
        if (_imageMode || !_locked || !CommitText()) return;
        if (_recordPanel is not null) { CloseRecordSettings(); return; }
        var saved = _settings.Current.Recording;
        _recordDraft = saved with { Duration = Core.Recording.RecordingQuality.NormalizeDuration(saved.Duration, saved.Gif) };
        _recordPanel = _chrome.Panel(BuildRecordSettings(), new Microsoft.UI.Xaml.Thickness(12), fill: _chrome.SettingsFill);
        _recordPanel.Width = RecordPanelWidth;
        // 高缩放的小屏幕放不下全部选项时，中间滚动，「开始录制」始终可见。
        if (_overlay.ActualHeight > 0) _recordPanel.MaxHeight = Math.Max(200, _overlay.ActualHeight - 24);
        _recordPanel.PointerPressed += (_, args) => args.Handled = true;
        _recordPanel.PointerMoved += (_, args) => args.Handled = true;
        _recordPanel.DoubleTapped += (_, args) => args.Handled = true;
        _recordPanel.SizeChanged += (_, _) => PlaceRecordPanel();
        _overlay.Children.Add(_recordPanel);
        RefreshToolButtons();
    }

    private void CloseRecordSettings()
    {
        if (_recordPanel is null) return;
        _overlay.Children.Remove(_recordPanel);
        _recordPanel = null;
        RefreshToolButtons();
        _overlay.Focus(FocusState.Programmatic);
    }

    /// <summary>mac recordSettingsPanelFrame：优先放在选区上方，放不下放下方，再放不下贴在选区左右。</summary>
    private void PlaceRecordPanel()
    {
        if (_recordPanel is null || _overlay.ActualWidth == 0) return;
        const double margin = 12, gap = 12;
        var width = RecordPanelWidth;
        var height = _recordPanel.ActualHeight;
        var left = _region.X / Scale; var top = _region.Y / Scale;
        var right = (_region.X + _region.Width) / Scale; var bottom = (_region.Y + _region.Height) / Scale;
        var screenWidth = _overlay.ActualWidth; var screenHeight = _overlay.ActualHeight;
        var x = (left + right) / 2 - width / 2;
        var y = top - gap - height;
        if (y < margin) y = bottom + gap;
        if (y + height > screenHeight - margin)
        {
            y = Math.Min(Math.Max(margin, (top + bottom) / 2 - height / 2), screenHeight - margin - height);
            x = right + gap + width <= screenWidth - margin ? right + gap : left - gap - width;
        }
        Canvas.SetLeft(_recordPanel, Math.Clamp(x, margin, Math.Max(margin, screenWidth - margin - width)));
        Canvas.SetTop(_recordPanel, Math.Max(margin, y));
    }

    private Grid BuildRecordSettings()
    {
        var c = _chrome;
        var panel = new StackPanel { Spacing = 8 };
        var header = new Grid();
        header.Children.Add(c.Text(L("区域录屏", "Region Recording"), 13, c.LabelColor));
        var size = c.Text($"{_region.Width} × {_region.Height}", 10, c.LabelMuted, semibold: false);
        size.FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Cascadia Mono, Consolas");
        size.HorizontalAlignment = HorizontalAlignment.Right;
        header.Children.Add(size);
        panel.Children.Add(header);

        // 时长：输入秒数，或点预设（MP4 支持 0 / 不限时长）。
        var syncingDurationText = false;
        var duration = new TextBox
        {
            Width = 72, MinWidth = 0, MinHeight = 0, Height = 28, Padding = new Microsoft.UI.Xaml.Thickness(8, 4, 8, 4), FontSize = 13,
            PlaceholderText = L("不限", "Unlimited"),
            Text = _recordDraft.Duration == 0 ? "" : _recordDraft.Duration.ToString(System.Globalization.CultureInfo.InvariantCulture),
            TextAlignment = TextAlignment.Right,
            Background = Palette.Brush(c.ButtonFill), Foreground = Palette.Brush(c.LabelColor), BorderBrush = Palette.Brush(c.PanelStroke),
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(duration, L("录制时长（秒）", "Recording duration (seconds)"));
        var durationUnit = c.Text("s", 12, c.LabelMuted);
        durationUnit.Visibility = _recordDraft.Duration == 0 ? Visibility.Collapsed : Visibility.Visible;
        ChoiceGroup? presets = null;
        // mac 录屏面板在时长下面写“约占用 …”，超过 1 GB 用警示色。
        var estimate = c.Text("", 10, c.LabelMuted, semibold: false);
        estimate.TextWrapping = TextWrapping.Wrap;
        void RefreshEstimate()
        {
            if (!_recordDraft.Gif && _recordDraft.Duration == 0)
            {
                var (bytesPerMin, _) = Core.Recording.RecordingQuality.EstimatePerMinute(_recordDraft.Fps, _recordDraft.HighQuality, _region.Width, _region.Height);
                estimate.Text = L(
                    $"约 {Core.Recording.RecordingQuality.FormatBytes(bytesPerMin)} / 分钟（手动停止）",
                    $"~{Core.Recording.RecordingQuality.FormatBytes(bytesPerMin)} / min (stop manually)");
                estimate.Foreground = Palette.Brush(c.LabelMuted);
                return;
            }
            var effectiveDuration = Core.Recording.RecordingQuality.NormalizeDuration(_recordDraft.Duration, _recordDraft.Gif);
            var (bytes, _) = Core.Recording.RecordingQuality.Estimate(effectiveDuration, _recordDraft.Fps, _recordDraft.Gif, _recordDraft.HighQuality, _region.Width, _region.Height);
            estimate.Text = L($"约占用 {Core.Recording.RecordingQuality.FormatBytes(bytes)}", $"~{Core.Recording.RecordingQuality.FormatBytes(bytes)}");
            estimate.Foreground = Palette.Brush(bytes >= Core.Recording.RecordingQuality.LargeEstimateBytes ? _palette.Warning : c.LabelMuted);
        }
        void SyncDurationText()
        {
            syncingDurationText = true;
            duration.Text = _recordDraft.Duration == 0 ? "" : _recordDraft.Duration.ToString(System.Globalization.CultureInfo.InvariantCulture);
            syncingDurationText = false;
        }
        void SetDuration(int seconds, bool syncText)
        {
            seconds = Core.Recording.RecordingQuality.NormalizeDuration(seconds, _recordDraft.Gif);
            _recordDraft = _recordDraft with { Duration = seconds };
            presets!.Selected = Array.IndexOf(DurationPresets, seconds);
            durationUnit.Visibility = seconds == 0 ? Visibility.Collapsed : Visibility.Visible;
            if (syncText) SyncDurationText();
            RefreshEstimate();
        }
        string[] presetTitles = [L("不限", "Unlimited"), .. DurationPresets.Skip(1).Select(seconds => $"{seconds}s")];
        presets = c.Choices(presetTitles, Array.IndexOf(DurationPresets, _recordDraft.Duration), index =>
        {
            SetDuration(DurationPresets[index], syncText: true);
        }, horizontalPadding: 6);
        duration.TextChanged += (_, _) =>
        {
            if (syncingDurationText) return;
            if (int.TryParse(duration.Text.Trim(), out var seconds)) SetDuration(seconds, syncText: false);
        };
        duration.LostFocus += (_, _) => SyncDurationText();
        var durationRow = Row(c, L("时长", "Duration"), duration, durationUnit);
        panel.Children.Add(durationRow);
        panel.Children.Add(presets.Element);
        panel.Children.Add(estimate);

        var fps = c.Choices([.. FrameRates.Select(value => value.ToString(System.Globalization.CultureInfo.InvariantCulture))], Array.IndexOf(FrameRates, _recordDraft.Fps),
            index => { _recordDraft = _recordDraft with { Fps = FrameRates[index] }; RefreshEstimate(); }, horizontalPadding: 8);
        panel.Children.Add(Row(c, L("帧率", "FPS"), fps.Element));

        var microphone = new CompactToggle(c, _recordDraft.Microphone, L("麦克风", "Microphone"));
        var systemAudio = new CompactToggle(c, _recordDraft.SystemAudio, L("系统声音", "System Audio"));
        var autoZoom = new CompactToggle(c, _recordDraft.AutoZoom, L("自动运镜", "Auto Zoom"));
        ChoiceGroup? intensity = null, sensitivity = null;
        StackPanel? soundRow = null, zoomRow = null;
        void RefreshAvailability()
        {
            var mp4 = !_recordDraft.Gif;
            presets.SetItemEnabled(0, mp4);
            presets.SetItemTooltip(0, mp4 ? L("手动停止前不限时长", "Record until stopped manually") : L("GIF 不支持不限时长", "Unlimited duration is not available for GIF"));
            soundRow!.Opacity = mp4 ? 1 : 0.45; soundRow.IsHitTestVisible = mp4;
            zoomRow!.Opacity = mp4 ? 1 : 0.45; zoomRow.IsHitTestVisible = mp4;
            var zoom = mp4 && _recordDraft.AutoZoom;
            intensity!.Enabled = zoom; intensity.Element.IsHitTestVisible = zoom;
            sensitivity!.Enabled = zoom; sensitivity.Element.IsHitTestVisible = zoom;
        }
        var format = c.Choices(["MP4", "GIF"], _recordDraft.Gif ? 1 : 0, index =>
        {
            var gif = index == 1;
            var nextDuration = Core.Recording.RecordingQuality.NormalizeDuration(_recordDraft.Duration, gif);
            _recordDraft = _recordDraft with { Gif = gif, Duration = nextDuration };
            presets.Selected = Array.IndexOf(DurationPresets, nextDuration);
            durationUnit.Visibility = nextDuration == 0 ? Visibility.Collapsed : Visibility.Visible;
            SyncDurationText();
            RefreshAvailability();
            RefreshEstimate();
        });
        var quality = c.Choices([L("高", "High"), L("低", "Low")], _recordDraft.HighQuality ? 0 : 1, index => { _recordDraft = _recordDraft with { HighQuality = index == 0 }; RefreshEstimate(); });
        var formatRow = Row(c, L("格式", "Format"), format.Element);
        var qualityPart = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, HorizontalAlignment = HorizontalAlignment.Right };
        qualityPart.Children.Add(c.Text(L("画质", "Quality"), 11, c.LabelMuted, semibold: false));
        qualityPart.Children.Add(quality.Element);
        var formatLine = new Grid();
        formatLine.Children.Add(formatRow);
        formatLine.Children.Add(qualityPart);
        panel.Children.Add(formatLine);

        panel.Children.Add(TogglePair(c,
            (L("显示光标", "Show Cursor"), _recordDraft.Cursor, value => _recordDraft = _recordDraft with { Cursor = value }),
            (L("点击效果", "Click Effects"), _recordDraft.Clicks, value => _recordDraft = _recordDraft with { Clicks = value })));
        panel.Children.Add(TogglePair(c,
            (L("按键显示", "Show Keys"), _recordDraft.Keys, value => _recordDraft = _recordDraft with { Keys = value }),
            (L("倒计时 3-2-1", "Countdown 3-2-1"), _recordDraft.Countdown, value => _recordDraft = _recordDraft with { Countdown = value })));

        // 与 mac 相同：系统声音和麦克风两个开关，同时打开时混成一条音轨，只录进 MP4。
        microphone.Changed += value => _recordDraft = _recordDraft with { Microphone = value };
        systemAudio.Changed += value => _recordDraft = _recordDraft with { SystemAudio = value };
        soundRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 14 };
        soundRow.Children.Add(ToggleRow(c, L("系统声音", "System Audio"), systemAudio));
        soundRow.Children.Add(ToggleRow(c, L("麦克风（仅 MP4）", "Mic (MP4)"), microphone));
        panel.Children.Add(soundRow);

        autoZoom.Changed += value => { _recordDraft = _recordDraft with { AutoZoom = value }; SaveRecordDraft(); RefreshAvailability(); };
        zoomRow = ToggleRow(c, L("自动运镜（仅 MP4）", "Auto-Zoom (MP4)"), autoZoom);
        panel.Children.Add(zoomRow);
        intensity = c.Choices([L("远", "Subtle"), L("标准", "Normal"), L("近", "Close")], _recordDraft.Intensity, index => { _recordDraft = _recordDraft with { Intensity = index }; SaveRecordDraft(); });
        sensitivity = c.Choices([L("低", "Low"), L("标准", "Normal"), L("高", "High")], _recordDraft.Sensitivity, index => { _recordDraft = _recordDraft with { Sensitivity = index }; SaveRecordDraft(); });
        panel.Children.Add(Row(c, L("镜头", "Zoom"), intensity.Element));
        panel.Children.Add(Row(c, L("灵敏度", "Sens."), sensitivity.Element));

        // 保存位置：与「设置 › 录屏 › 保存」共享同一份 RecordingPreferences.Directory。
        var directory = c.Text(DisplayDirectory(), 10, c.LabelMuted, semibold: false);
        directory.TextTrimming = TextTrimming.CharacterEllipsis;
        directory.MaxWidth = 150;
        var change = c.TextButton(L("更改…", "Change…"), L("选择自动保存的文件夹", "Choose auto-save folder"), () =>
        {
            try
            {
                var hwnd = Win32Interop.GetWindowFromWindowId(AppWindow.Id);
                if (FolderDialog.Choose(hwnd, L("选择录屏保存位置", "Choose Recording Save Location"), DirectoryOrDownloads(), L("保存到这里", "Save Here")) is { } picked)
                {
                    _recordDraft = _recordDraft with { Directory = picked };
                    directory.Text = DisplayDirectory();
                }
            }
            catch (Exception error)
            {
                Log.Error("选择录屏保存位置失败", error);
                if (!_closing) _hint.Text = L("无法打开文件夹选择器", "Could not open folder picker");
            }
        });
        var folderLine = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        folderLine.Children.Add(directory);
        folderLine.Children.Add(change.Element);
        void RefreshFolder() => folderLine.Visibility = _recordDraft.AskOutputPath ? Visibility.Collapsed : Visibility.Visible;
        var save = c.Choices([L("每次询问", "Ask"), L("自动保存", "Auto-Save")], _recordDraft.AskOutputPath ? 0 : 1, index => { _recordDraft = _recordDraft with { AskOutputPath = index == 0 }; RefreshFolder(); });
        panel.Children.Add(Row(c, L("保存", "Save"), save.Element));
        panel.Children.Add(folderLine);
        RefreshFolder();
        RefreshAvailability();
        RefreshEstimate();

        var actions = new Grid { Margin = new Microsoft.UI.Xaml.Thickness(0, 12, 0, 0) };
        var cancel = c.TextButton(L("取消", "Cancel"), L("取消录屏（Esc）", "Cancel Recording (Esc)"), CloseRecordSettings);
        var start = c.TextButton(L("开始录制", "Record"), L("开始录制（回车）", "Start Recording (Enter)"), SafeAsync("开始录屏失败", StartRecordingAsync), CaptureIcons.Record);
        start.Selected = true;
        cancel.Element.HorizontalAlignment = HorizontalAlignment.Left;
        start.Element.HorizontalAlignment = HorizontalAlignment.Right;
        actions.Children.Add(cancel.Element);
        actions.Children.Add(start.Element);
        var content = new Grid();
        content.RowDefinitions.Add(new RowDefinition());
        content.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        content.Children.Add(new ScrollViewer
        {
            Content = panel, IsTabStop = false, HorizontalScrollMode = ScrollMode.Disabled,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
        });
        Grid.SetRow(actions, 1);
        content.Children.Add(actions);
        content.KeyDown += async (_, args) =>
        {
            try
            {
                if (args.Key == VirtualKey.Escape) { args.Handled = true; CloseRecordSettings(); }
                else if (args.Key == VirtualKey.Enter && args.OriginalSource is not TextBox) { args.Handled = true; await StartRecordingAsync(); }
            }
            catch (Exception error) { Log.Error("录屏设置按键处理失败", error); }
        };
        return content;
    }

    private string DirectoryOrDownloads() =>
        _recordDraft.Directory.Length > 0 ? _recordDraft.Directory : ExportPaths.SystemDownloads();

    private string DisplayDirectory() => L("保存到 ", "Save to ") + DirectoryOrDownloads();

    private static StackPanel Row(CaptureChrome c, string title, params UIElement[] content)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        var label = c.Text(title, 11, c.LabelMuted, semibold: false);
        label.Width = IsEnglish ? 58 : 40;
        row.Children.Add(label);
        foreach (var element in content) row.Children.Add(element);
        return row;
    }

    private static StackPanel ToggleRow(CaptureChrome c, string title, CompactToggle toggle)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        row.Children.Add(toggle.Element);
        row.Children.Add(c.Text(title, 11, c.LabelColor, semibold: false));
        return row;
    }

    private static Grid TogglePair(CaptureChrome c, params (string Title, bool Value, Action<bool> Changed)[] items)
    {
        var grid = new Grid { ColumnSpacing = 14 };
        for (var index = 0; index < items.Length; index++)
        {
            grid.ColumnDefinitions.Add(new ColumnDefinition());
            var toggle = new CompactToggle(c, items[index].Value, items[index].Title);
            toggle.Changed += items[index].Changed;
            var row = ToggleRow(c, items[index].Title, toggle);
            Grid.SetColumn(row, index);
            grid.Children.Add(row);
        }
        return grid;
    }

    /// <summary>自动运镜的选择立即保存，和 mac 一样取消录屏也记得住。</summary>
    private void SaveRecordDraft()
    {
        try { _settings.Update(settings => settings with { Recording = settings.Recording with { AutoZoom = _recordDraft.AutoZoom, Intensity = _recordDraft.Intensity, Sensitivity = _recordDraft.Sensitivity } }); }
        catch (Exception error) { Log.Error("保存录屏设置失败", error); }
    }

    private async Task StartRecordingAsync()
    {
        if (_recordPanel is null || _saving || _modalDialogOpen || _closing) return;
        _recordDraft = _recordDraft with { Duration = Core.Recording.RecordingQuality.NormalizeDuration(_recordDraft.Duration, _recordDraft.Gif) };
        try { _settings.Update(settings => settings with { Recording = _recordDraft }); }
        catch (Exception error) { Log.Error("保存录屏设置失败", error); }
        RecordingWindow? window = null;
        try
        {
            var region = new Core.Presentation.CaptureRegion(_frame.X + _region.X, _frame.Y + _region.Y, _region.Width, _region.Height);
            window = new RecordingWindow(region, _palette, _settings, _notice);
            MediaWindowOpened?.Invoke(this, window);
            _finish(); // 关掉冻结画面，用户在真实桌面上操作
            await window.StartAsync();
        }
        catch (Exception error)
        {
            Log.Error("开始录屏失败", error);
            if (!_closing) _hint.Text = L("无法开始录屏，请重试", "Could not start recording. Please try again");
            else _notice(L("无法开始录屏，请重试。", "Could not start recording. Please try again."));
            window?.Close();
        }
    }
}
