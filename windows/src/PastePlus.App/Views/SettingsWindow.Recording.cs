using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using PastePlus.Core.Recording;
using PastePlus.Core.Settings;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

/// <summary>
/// 设置 › 录屏（mac SettingsPanelView 的 recording 分区）：录制参数、保存、声音、自动运镜、画面叠加。
/// 录屏面板（截图工具条上的录屏按钮）读写同一份设置，两边改了都会记住。
/// </summary>
public sealed partial class SettingsWindow
{
    private void BuildRecording(StackPanel page)
    {
        var current = _settings.Current.Recording;
        void Save(Func<RecordingPreferences, RecordingPreferences> change) => _settings.Update(s => s with { Recording = change(s.Recording) });

        var initialDuration = RecordingQuality.NormalizeDuration(current.Duration, current.Gif);
        var lastFiniteDuration = initialDuration > 0 ? initialDuration : RecordingQuality.DefaultDurationSeconds;
        var syncing = false;
        var duration = Number(lastFiniteDuration, 1, RecordingQuality.MaxDurationSeconds);
        var estimate = Label("", 11, _palette.TextMuted, FontWeights.Medium);
        estimate.TextWrapping = TextWrapping.Wrap;
        void RefreshEstimate()
        {
            // 按主屏全屏录制估算（mac ScreenRecordStorageEstimate）：MP4 是成品大小，GIF 是录制时的临时帧。
            var screen = Microsoft.UI.Windowing.DisplayArea.Primary.OuterBounds;
            var r = _settings.Current.Recording;
            if (!r.Gif && r.Duration == 0)
            {
                var (bytesPerMin, _) = RecordingQuality.EstimatePerMinute(r.Fps, r.HighQuality, screen.Width, screen.Height);
                estimate.Text = L(
                    $"全屏录制约 {RecordingQuality.FormatBytes(bytesPerMin)} / 分钟（手动停止）。",
                    $"Full-screen recording uses ~{RecordingQuality.FormatBytes(bytesPerMin)} / min (stop manually).");
                estimate.Foreground = Palette.Brush(_palette.TextMuted);
                return;
            }
            var effectiveDuration = RecordingQuality.NormalizeDuration(r.Duration, r.Gif);
            var (bytes, gif) = RecordingQuality.Estimate(effectiveDuration, r.Fps, r.Gif, r.HighQuality, screen.Width, screen.Height);
            estimate.Text = L(
                $"全屏录制约占用 {RecordingQuality.FormatBytes(bytes)}{(gif ? "（录制时的临时文件，导出的 GIF 会小得多）" : "")}。"
                    + (bytes >= RecordingQuality.LargeEstimateBytes ? "文件较大，可以缩短时长、降低帧率或改用低画质。" : ""),
                $"Full-screen recording uses ~{RecordingQuality.FormatBytes(bytes)}{(gif ? " (temporary frames while recording; exported GIF is much smaller)" : "")}."
                    + (bytes >= RecordingQuality.LargeEstimateBytes ? " Large file — consider a shorter duration, lower FPS, or Low quality." : ""));
            estimate.Foreground = Palette.Brush(bytes >= RecordingQuality.LargeEstimateBytes ? _palette.Warning : _palette.TextMuted);
        }

        Grid unlimitedRow = null!;
        Grid durationRow = null!;
        void SyncDurationState(bool gif, int durationSeconds)
        {
            var unlimited = !gif && durationSeconds == 0;
            unlimitedRow.Opacity = gif ? 0.56 : 1;
            unlimitedRow.IsHitTestVisible = !gif;
            durationRow.Opacity = unlimited ? 0.56 : 1;
            durationRow.IsHitTestVisible = !unlimited;
        }

        ToggleSwitch unlimitedToggle = null!;
        unlimitedToggle = Toggle(!current.Gif && initialDuration == 0, on =>
        {
            if (syncing) return;
            if (on)
            {
                if (_settings.Current.Recording.Gif)
                {
                    syncing = true;
                    unlimitedToggle.IsOn = false;
                    syncing = false;
                    return;
                }
                Save(r => r with { Duration = 0 });
                SyncDurationState(gif: false, 0);
            }
            else
            {
                var restored = Math.Clamp(lastFiniteDuration, 1, RecordingQuality.MaxDurationSeconds);
                syncing = true;
                duration.Value = restored;
                syncing = false;
                Save(r => r with { Duration = restored });
                SyncDurationState(_settings.Current.Recording.Gif, restored);
            }
            RefreshEstimate();
        });

        duration.ValueChanged += (_, _) =>
        {
            if (syncing || !double.IsFinite(duration.Value)) return;
            var clamped = (int)Math.Clamp(duration.Value, 1, RecordingQuality.MaxDurationSeconds);
            lastFiniteDuration = clamped;
            if (!_settings.Current.Recording.Gif && _settings.Current.Recording.Duration == 0) return;
            Save(r => r with { Duration = clamped });
            RefreshEstimate();
        };

        var fps = Dropdown([.. RecordingQuality.FrameRates.Select(rate => $"{rate} fps")], Array.IndexOf(RecordingQuality.FrameRates, RecordingQuality.ClampFps(current.Fps)),
            index => { Save(r => r with { Fps = RecordingQuality.FrameRates[index] }); RefreshEstimate(); });
        var format = Segmented(["MP4", "GIF"], current.Gif ? 1 : 0, index =>
        {
            var gif = index == 1;
            var currentRecording = _settings.Current.Recording;
            var nextDuration = RecordingQuality.NormalizeDuration(currentRecording.Duration, gif);
            if (gif && currentRecording.Duration == 0)
            {
                lastFiniteDuration = nextDuration;
                syncing = true;
                unlimitedToggle.IsOn = false;
                duration.Value = nextDuration;
                syncing = false;
            }
            Save(r => r with { Gif = gif, Duration = nextDuration });
            SyncDurationState(gif, nextDuration);
            RefreshEstimate();
        });
        var quality = Segmented([L("高", "High"), L("低", "Low")], current.HighQuality ? 0 : 1, index => { Save(r => r with { HighQuality = index == 0 }); RefreshEstimate(); });

        unlimitedRow = RowWithBadge(
            L("不限时长（仅 MP4）", "Unlimited Duration (MP4 Only)"),
            null,
            unlimitedToggle,
            showNewBadge: IsFeatureUnseen(FeatureBadgeCatalog.RecordingUnlimitedMp4Id),
            help: L("开启后持续录制，直到手动停止或按空格结束；GIF 为避免临时文件过大保留时长上限。", "Records continuously until stopped manually or with Space; GIF keeps a duration limit to avoid huge temporary files."));
        durationRow = Row(
            L("默认时长（秒）", "Default Duration (s)"),
            null,
            duration,
            help: L("录到这个时长自动停止，也可以随时按停止或空格提前结束。", "Stops automatically at this limit, or press Stop / Space anytime to finish early."));
        SyncDurationState(current.Gif, initialDuration);
        RefreshEstimate();
        var parameters = Group(L("录制参数", "Recording"), null,
            Row(L("默认格式", "Default Format"), null, format),
            unlimitedRow,
            durationRow,
            Row(L("画质", "Quality"), null, quality,
                help: L("高：最长边 3840，码率更高；低：最长边 1920，文件更小。", "High: up to 3840px, higher bitrate; Low: up to 1920px, smaller file.")),
            Row(L("默认帧率", "Default Frame Rate"), null, fps,
                help: L("GIF 最多 15 帧。", "GIF is capped at 15 fps.")));
        parameters.Children.Add(estimate);
        estimate.Margin = new Thickness(4, 0, 4, 0);
        RegisterSearchTarget("recording_params", parameters);
        page.Children.Add(parameters);

        var outputGroup = Group(L("保存", "Saving"), null,
            Row(L("录屏保存位置", "Save Location"), null,
                FolderPickerControl(
                    current.Directory,
                    L("选择录屏保存位置", "Choose Recording Save Folder"),
                    () => _settings.Current.Recording.Directory,
                    path => Save(r => r with { Directory = path })),
                help: L("不询问时录完直接保存到这里；询问时也会默认打开此目录。", "Recordings save here when prompt is off, and Save As opens here.")),
            Row(L("每次询问保存位置", "Ask Every Time"), null, Toggle(current.AskOutputPath, on => Save(r => r with { AskOutputPath = on }))));
        RegisterSearchTarget("recording_output", outputGroup);
        page.Children.Add(outputGroup);

        var audioGroup = GroupWithHelp(
            L("声音", "Audio"),
            L("声音只录进 MP4，GIF 没有声音。同时打开时会混成一条音轨。", "Audio is recorded to MP4 only (not GIF). Both sources mix into a single track."),
            null,
            Row(L("录制系统声音", "System Audio"), null, Toggle(current.SystemAudio, on => Save(r => r with { SystemAudio = on }))),
            Row(L("录制麦克风", "Microphone"), null, Toggle(current.Microphone, on => Save(r => r with { Microphone = on })),
                help: L("需要在 Windows 设置 › 隐私和安全性 › 麦克风 中允许桌面应用访问。", "Allow desktop apps in Windows Settings › Privacy & security › Microphone.")));
        RegisterSearchTarget("recording_audio", audioGroup);
        page.Children.Add(audioGroup);

        var intensity = Segmented([L("远", "Subtle"), L("标准", "Normal"), L("近", "Close")], Math.Clamp(current.Intensity, 0, 2), index => Save(r => r with { Intensity = index }));
        var sensitivity = Segmented([L("低", "Low"), L("标准", "Normal"), L("高", "High")], Math.Clamp(current.Sensitivity, 0, 2), index => Save(r => r with { Sensitivity = index }));
        var intensityRow = Row(L("镜头", "Zoom"), null, intensity,
            help: L("远：最多放大 1.5 倍；近：最多放大 2.2 倍。", "Subtle: up to 1.5×; Close: up to 2.2×."));
        var sensitivityRow = Row(L("灵敏度", "Sensitivity"), null, sensitivity,
            help: L("高：停止操作后更快拉远镜头；低：镜头停留更久。", "High: zooms out faster when idle; Low: holds focus longer."));
        StackPanel autoZoomGroup = null!;
        void SyncZoom(bool on)
        {
            SetGroupRowVisibility(autoZoomGroup, intensityRow, on);
            SetGroupRowVisibility(autoZoomGroup, sensitivityRow, on);
        }
        autoZoomGroup = GroupWithHelp(
            L("自动运镜", "Auto-Zoom"),
            L("录制完成后按鼠标点击位置平滑推拉镜头，仅 MP4 生效。", "Smoothly zooms toward mouse clicks after recording (MP4 only)."),
            null,
            Row(L("启用自动运镜", "Enable Auto-Zoom"), null, Toggle(current.AutoZoom, on => { Save(r => r with { AutoZoom = on }); SyncZoom(on); })),
            intensityRow,
            sensitivityRow);
        SyncZoom(current.AutoZoom);
        RegisterSearchTarget("recording_zoom", autoZoomGroup);
        page.Children.Add(autoZoomGroup);

        var overlaysGroup = Group(L("画面叠加", "Overlays"), null,
            Row(L("开始前倒计时", "Countdown Before Recording"), null, Toggle(current.Countdown, on => Save(r => r with { Countdown = on })),
                help: L("3、2、1 之后开始录制，倒计时不会录进视频。", "Counts 3-2-1 before capture starts; not included in the video.")),
            Row(L("显示光标", "Show Cursor"), null, Toggle(current.Cursor, on => Save(r => r with { Cursor = on }))),
            Row(L("点击效果", "Click Effects"), null, Toggle(current.Clicks, on => Save(r => r with { Clicks = on })),
                help: L("点击处显示一圈波纹：左键实线、右键虚线。", "Shows a ripple on click: solid for left-click, dashed for right-click.")),
            Row(L("按键显示", "Keystroke Overlay"), null, Toggle(current.Keys, on => Save(r => r with { Keys = on })),
                help: L("左下角显示快捷键和回车、方向键等编辑键，不显示输入的文字。", "Shows shortcuts and editing keys at bottom-left; hides typed text.")));
        RegisterSearchTarget("recording_overlays", overlaysGroup);
        page.Children.Add(overlaysGroup);
    }

    /// <summary>下拉选择（mac 设置里的 Picker）：超过 4 个选项时代替分段选择；按钮上显示当前值。</summary>
    private Button Dropdown(string[] titles, int selected, Action<int> changed)
    {
        selected = Math.Clamp(selected, 0, titles.Length - 1);
        var text = Label(titles[selected], 12, _palette.TextPrimary, FontWeights.SemiBold);
        var content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        content.Children.Add(text);
        content.Children.Add(Glyph(Icons.ChevronDown, 9, _palette.TextMuted));
        var button = ActionButton("", accent: false, () => { });
        button.Content = content;
        var menu = new MenuFlyout();
        for (var index = 0; index < titles.Length; index++)
        {
            var option = index;
            var item = new ToggleMenuFlyoutItem { Text = titles[index], IsChecked = index == selected };
            item.Click += (_, _) =>
            {
                selected = option;
                text.Text = titles[option];
                for (var other = 0; other < menu.Items.Count; other++)
                    if (menu.Items[other] is ToggleMenuFlyoutItem toggle) toggle.IsChecked = other == option;
                changed(option);
            };
            menu.Items.Add(item);
        }
        button.Flyout = menu;
        return button;
    }
}
