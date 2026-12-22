using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Models;
using PastePlus.Core.Presentation;
using PastePlus.Core.Records;
using PastePlus.Core.Settings;
using PastePlus.Core.Storage;
using Windows.UI;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

public sealed partial class SettingsWindow
{
    private const int LimitsAutoApplyDebounceMs = 400;

    private TextBlock? _usage;
    private Border? _usageCardBorder;
    private TextBlock? _usageTotalValueLabel;
    private TextBlock? _usageTotalBudgetLabel;
    private Border? _usagePercentPill;
    private TextBlock? _usagePercentLabel;
    private Button? _usageExpandBudgetPill;
    private Border? _usageTrack;
    private Border? _usageImageSegment;
    private Border? _usageTextSegment;
    private Ellipse? _usageImageDot;
    private TextBlock? _usageImageValueLabel;
    private TextBlock? _usageImageBudgetLabel;
    private TextBlock? _usageTextValueLabel;
    private TextBlock? _usageTextBudgetLabel;
    private TextBlock? _usageItemsValueLabel;
    private TextBlock? _usageItemsBudgetLabel;
    private TextBlock? _usageStarredValueLabel;
    private HistoryUsage? _lastUsage;
    private int _lastFavoriteCount;
    private int _usageRequestGeneration;

    private Debouncer? _limitsAutoApplyDebouncer;
    private int _limitsApplyGeneration;
    private bool _suppressLimitsSync;
    private ClipboardHistoryLimits? _pendingCleanupLimits;
    private DeleteConfirmationView? _clearDialog;

    private void BuildStorage(StackPanel page)
    {
        DetachStorageSection();
        _detachPage += DetachStorageSection;

        var limits = _settings.Current.HistoryLimits;
        Action expandStorageAdvanced = null!;

        // 1. 分段存储占用卡片（图片 vs 文本 + 记录数 + 收藏数 + >=80% 警告着色）
        var usageCard = BuildStorageUsageCard(() => expandStorageAdvanced?.Invoke());
        var usageGroup = new StackPanel { Spacing = 8 };
        usageGroup.Children.Add(GroupTitle(L("当前用量", "Current Usage")));
        usageGroup.Children.Add(usageCard);
        RegisterSearchTarget("history_usage", usageGroup);
        page.Children.Add(usageGroup);
        UpdateUsage();

        // 记录：暂停监听与图片文字索引
        var capture = _settings.Current;
        var captureGroup = Group(L("记录", "Capture"), null,
            Row(L("暂停监听剪贴板", "Pause Clipboard Monitoring"), null,
                Toggle(capture.IsMonitoringPaused, on => _settings.Update(s => s with { IsMonitoringPaused = on })),
                help: L("开启后，新复制的内容不会保存到历史。", "When enabled, newly copied items will not be saved to history.")),
            Row(L("图片离线文字索引", "Offline Image OCR Index"),
                L("在后台离线识别复制图片中的文字，便于在历史里搜索", "Recognizes text in copied images offline so History search can find them"),
                Toggle(capture.IndexClipboardImagesWithOcr, on => _settings.Update(s => s with { IndexClipboardImagesWithOcr = on }))));
        RegisterSearchTarget("history_capture", captureGroup);
        page.Children.Add(captureGroup);

        // 2. 保留与容量（自动防抖 400ms 应用，预设与重置立即评估；会清理记录时先弹出内联确认横幅）
        int[] retentionPresets = [7, 30, 90, 0];
        var initialPresetIndex = Array.IndexOf(retentionPresets, limits.RetentionDays);
        var isCustomRetention = initialPresetIndex < 0;
        var selectedRetentionSegment = isCustomRetention ? 4 : initialPresetIndex;

        var retention = Number(isCustomRetention ? limits.RetentionDays : Math.Max(1, limits.RetentionDays), 0, 3_650);
        var count = Number(limits.MaximumRecordCount, 1, 100_000);
        var textItem = Number(limits.MaximumTextItemBytes / MB, 1, 64);
        var textTotal = Number(limits.MaximumTotalTextBytes / MB, 16, 16_384);
        var imageItem = Number(limits.MaximumImageBytes / MB, 1, 512);
        var imagePixels = Number(limits.MaximumImagePixels / 1_000_000, 1, 250);
        var imageTotal = Number(limits.MaximumImageDiskBytes / (1024 * MB), 1, 1_024);

        StackPanel retentionGroup = null!;
        Grid customRetentionRow = null!;
        SegmentedControl retentionSegmented = null!;

        var limitsErrorLabel = Label("", 12, _palette.Danger, FontWeights.Medium);
        limitsErrorLabel.TextWrapping = TextWrapping.Wrap;
        limitsErrorLabel.Margin = new Thickness(4, 0, 4, 0);
        limitsErrorLabel.Visibility = Visibility.Collapsed;

        var limitsRiskLabel = Label("", 12, _palette.Warning, FontWeights.Medium);
        limitsRiskLabel.TextWrapping = TextWrapping.Wrap;
        limitsRiskLabel.Margin = new Thickness(4, 0, 4, 0);
        limitsRiskLabel.Visibility = Visibility.Collapsed;

        var confirmTitle = Label("", 12, _palette.TextPrimary, FontWeights.SemiBold);
        confirmTitle.TextWrapping = TextWrapping.Wrap;
        var confirmDetail = Label("", 11, _palette.TextMuted, FontWeights.Medium);
        confirmDetail.TextWrapping = TextWrapping.Wrap;
        Border confirmBanner = null!;

        Button resetDefaultsButton = null!;

        void SyncResetButtonVisibility()
        {
            if (resetDefaultsButton is null) return;
            var hasNonDefault = _settings.Current.HistoryLimits != ClipboardHistoryLimits.Default;
            resetDefaultsButton.Visibility = hasNonDefault ? Visibility.Visible : Visibility.Collapsed;
        }

        void SyncFieldsFromLimits(ClipboardHistoryLimits source)
        {
            _suppressLimitsSync = true;
            try
            {
                var presetIndex = Array.IndexOf(retentionPresets, source.RetentionDays);
                var custom = presetIndex < 0;
                selectedRetentionSegment = custom ? 4 : presetIndex;
                retentionSegmented.SetSelected(selectedRetentionSegment, animate: false);
                retention.Value = source.RetentionDays;
                SetGroupRowVisibility(retentionGroup, customRetentionRow, custom);

                count.Value = source.MaximumRecordCount;
                textItem.Value = Math.Max(1, source.MaximumTextItemBytes / MB);
                textTotal.Value = Math.Max(16, source.MaximumTotalTextBytes / MB);
                imageItem.Value = Math.Max(1, source.MaximumImageBytes / MB);
                imagePixels.Value = Math.Max(1, source.MaximumImagePixels / 1_000_000);
                imageTotal.Value = Math.Max(1, source.MaximumImageDiskBytes / (1024 * MB));
            }
            finally
            {
                _suppressLimitsSync = false;
            }
        }

        void HideConfirmBanner()
        {
            _pendingCleanupLimits = null;
            confirmBanner.Visibility = Visibility.Collapsed;
        }

        void ShowRiskIfNeeded(ClipboardHistoryLimits next)
        {
            var d = ClipboardHistoryLimits.Default;
            var over4x = next.MaximumRecordCount > d.MaximumRecordCount * 4
                || next.MaximumTotalTextBytes > d.MaximumTotalTextBytes * 4
                || next.MaximumImageDiskBytes > d.MaximumImageDiskBytes * 4;
            if (over4x)
            {
                limitsRiskLabel.Text = L(
                    "当前预算高于默认值 4 倍，请确认磁盘和内存空间充足。",
                    "Current budget is over 4x the default. Ensure sufficient disk space and memory.");
                limitsRiskLabel.Visibility = Visibility.Visible;
            }
            else
            {
                limitsRiskLabel.Visibility = Visibility.Collapsed;
            }
        }

        bool TryBuildLimitsFromDraft(out ClipboardHistoryLimits next, out string? error)
        {
            var effectiveRetention = selectedRetentionSegment < retentionPresets.Length
                ? retentionPresets[selectedRetentionSegment]
                : retention.Value;
            if (!double.IsFinite(effectiveRetention) || !double.IsFinite(count.Value) ||
                !double.IsFinite(textItem.Value) || !double.IsFinite(textTotal.Value) ||
                !double.IsFinite(imageItem.Value) || !double.IsFinite(imagePixels.Value) ||
                !double.IsFinite(imageTotal.Value))
            {
                next = ClipboardHistoryLimits.Default;
                error = L("请输入有效的数字。", "Please enter valid numbers.");
                return false;
            }

            next = new ClipboardHistoryLimits
            {
                RetentionDays = (int)effectiveRetention,
                MaximumRecordCount = (int)count.Value,
                MaximumTextItemBytes = (int)(textItem.Value * MB),
                MaximumTotalTextBytes = (long)textTotal.Value * MB,
                MaximumImageBytes = (long)imageItem.Value * MB,
                MaximumImageDiskBytes = (long)imageTotal.Value * 1024 * MB,
                MaximumImagePixels = (long)imagePixels.Value * 1_000_000,
            };
            error = next.ValidationError();
            return error is null;
        }

        async Task EvaluateAndApplyLimitsAsync()
        {
            if (_closed) return;
            var generation = ++_limitsApplyGeneration;

            if (!TryBuildLimitsFromDraft(out var next, out var validationError))
            {
                limitsErrorLabel.Text = validationError ?? "";
                limitsErrorLabel.Visibility = Visibility.Visible;
                limitsRiskLabel.Visibility = Visibility.Collapsed;
                HideConfirmBanner();
                return;
            }

            limitsErrorLabel.Visibility = Visibility.Collapsed;
            ShowRiskIfNeeded(next);

            if (next == _settings.Current.HistoryLimits)
            {
                HideConfirmBanner();
                SyncResetButtonVisibility();
                return;
            }

            CleanupResult preview;
            try
            {
                preview = await Task.Run(() => _history.PreviewCleanup(next));
            }
            catch (Exception error)
            {
                if (_closed || generation != _limitsApplyGeneration) return;
                limitsErrorLabel.Text = L($"预算校验失败：{error.Message}", $"Budget validation failed: {error.Message}");
                limitsErrorLabel.Visibility = Visibility.Visible;
                return;
            }

            if (_closed || generation != _limitsApplyGeneration) return;

            if (preview.RecordCount > 0)
            {
                _pendingCleanupLimits = next;
                var textSize = ClipboardRecordFactory.FormatBytes(preview.TextBytes);
                var imageSize = ClipboardRecordFactory.FormatBytes(preview.ImageBytes);
                confirmTitle.Text = L(
                    $"新配额将清理 {preview.RecordCount} 条旧记录",
                    $"New limits will remove {preview.RecordCount} old items");
                confirmDetail.Text = L(
                    $"预计释放文本 {textSize}、图片 {imageSize}（收藏项不受影响）",
                    $"Frees {textSize} text and {imageSize} images (favorites preserved)");
                confirmBanner.Visibility = Visibility.Visible;
                ScheduleBringIntoView(confirmBanner);
            }
            else
            {
                HideConfirmBanner();
                _settings.Update(s => s with { HistoryLimits = next });
                SyncResetButtonVisibility();
                UpdateUsage();
            }
        }

        _limitsAutoApplyDebouncer = new Debouncer(
            DispatcherQueue,
            TimeSpan.FromMilliseconds(LimitsAutoApplyDebounceMs),
            () => _ = EvaluateAndApplyLimitsAsync());

        void ScheduleAutoApplyLimits(bool immediate = false)
        {
            if (_closed || _suppressLimitsSync) return;
            _limitsAutoApplyDebouncer?.Stop();
            if (immediate)
            {
                _ = EvaluateAndApplyLimitsAsync();
            }
            else
            {
                _limitsAutoApplyDebouncer?.Restart();
            }
        }

        retentionSegmented = CreateSegmented(
            _palette,
            [L("7天", "7d"), L("30天", "30d"), L("90天", "90d"), L("永久", "Forever"), L("自定义", "Custom")],
            selectedRetentionSegment,
            index =>
            {
                if (_suppressLimitsSync || _closed) return;
                selectedRetentionSegment = index;
                _suppressLimitsSync = true;
                try
                {
                    if (index < retentionPresets.Length)
                    {
                        retention.Value = retentionPresets[index];
                        SetGroupRowVisibility(retentionGroup, customRetentionRow, false);
                    }
                    else
                    {
                        if (!double.IsFinite(retention.Value) || Array.IndexOf(retentionPresets, (int)retention.Value) >= 0)
                        {
                            retention.Value = 14;
                        }
                        SetGroupRowVisibility(retentionGroup, customRetentionRow, true);
                    }
                }
                finally
                {
                    _suppressLimitsSync = false;
                }
                ScheduleAutoApplyLimits(immediate: true);
            },
            minItemWidth: 44);

        foreach (var box in new[] { retention, count, textItem, textTotal, imageItem, imagePixels, imageTotal })
        {
            box.ValueChanged += (_, _) => ScheduleAutoApplyLimits(immediate: false);
        }

        customRetentionRow = Row(
            L("自定义保留时间（天）", "Custom Retention (Days)"),
            null,
            retention,
            help: L("超过天数的记录会被清理；填 0 表示永久保留。", "Older items are pruned automatically; set 0 to keep forever."));

        resetDefaultsButton = ActionButton(L("恢复默认配额", "Reset Defaults"), accent: false, () =>
        {
            _limitsAutoApplyDebouncer?.Stop();
            SyncFieldsFromLimits(ClipboardHistoryLimits.Default);
            limitsErrorLabel.Visibility = Visibility.Collapsed;
            limitsRiskLabel.Visibility = Visibility.Collapsed;
            ScheduleAutoApplyLimits(immediate: true);
        });
        resetDefaultsButton.MinHeight = 26;
        resetDefaultsButton.Padding = new Thickness(10, 0, 10, 0);
        resetDefaultsButton.FontSize = 11;
        AutomationProperties.SetName(resetDefaultsButton, L("恢复默认配额", "Reset Defaults"));
        SyncResetButtonVisibility();

        var retentionHeader = new Grid();
        retentionHeader.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        retentionHeader.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var retentionTitle = GroupTitle(L("保留与容量", "Retention & Capacity"));
        retentionTitle.VerticalAlignment = VerticalAlignment.Center;
        retentionHeader.Children.Add(retentionTitle);
        Grid.SetColumn(resetDefaultsButton, 1);
        retentionHeader.Children.Add(resetDefaultsButton);

        retentionGroup = Group(
            L("保留与容量", "Retention & Capacity"),
            L("收藏项长期保留，不计入上限。", "Favorites are kept indefinitely and excluded from limits."),
            Row(L("历史保留时间", "Retention Period"), null, retentionSegmented.Root,
                help: L("选「永久」时仍受总条数与磁盘配额保护。", "\"Forever\" remains bounded by item count and storage caps.")),
            customRetentionRow,
            Row(L("历史记录上限（条）", "Max History Items"), null, count));
        retentionGroup.Children[0] = retentionHeader;
        SetGroupRowVisibility(retentionGroup, customRetentionRow, isCustomRetention);
        RegisterSearchTarget("history_retention", retentionGroup);
        page.Children.Add(retentionGroup);

        // 内联确认横幅（对应 macOS inlineHistoryCleanupConfirmationBanner）
        var confirmCancelBtn = ActionButton(L("取消", "Cancel"), accent: false, () =>
        {
            _limitsAutoApplyDebouncer?.Stop();
            _limitsApplyGeneration++;
            HideConfirmBanner();
            limitsErrorLabel.Visibility = Visibility.Collapsed;
            SyncFieldsFromLimits(_settings.Current.HistoryLimits);
            ShowRiskIfNeeded(_settings.Current.HistoryLimits);
            SyncResetButtonVisibility();
        });
        AutomationProperties.SetName(confirmCancelBtn, L("取消", "Cancel"));

        var confirmApplyBtn = ActionButton(L("确认应用", "Confirm"), accent: true, () =>
        {
            if (_pendingCleanupLimits is not { } targetLimits) return;
            _limitsAutoApplyDebouncer?.Stop();
            _limitsApplyGeneration++;
            _settings.Update(s => s with { HistoryLimits = targetLimits });
            HideConfirmBanner();
            limitsErrorLabel.Visibility = Visibility.Collapsed;
            ShowRiskIfNeeded(targetLimits);
            SyncResetButtonVisibility();
            UpdateUsage();
        });
        AutomationProperties.SetName(confirmApplyBtn, L("确认应用", "Confirm"));

        var confirmTextStack = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
        confirmTextStack.Children.Add(confirmTitle);
        confirmTextStack.Children.Add(confirmDetail);

        var confirmIcon = Glyph(Icons.Warning, 13, _palette.Warning);
        confirmIcon.VerticalAlignment = VerticalAlignment.Center;

        var confirmButtons = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 8,
            VerticalAlignment = VerticalAlignment.Center,
        };
        confirmButtons.Children.Add(confirmCancelBtn);
        confirmButtons.Children.Add(confirmApplyBtn);

        var confirmGrid = new Grid { ColumnSpacing = 12 };
        confirmGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        confirmGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        confirmGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        confirmGrid.Children.Add(confirmIcon);
        Grid.SetColumn(confirmTextStack, 1);
        confirmGrid.Children.Add(confirmTextStack);
        Grid.SetColumn(confirmButtons, 2);
        confirmGrid.Children.Add(confirmButtons);

        confirmBanner = new Border
        {
            Padding = new Thickness(16, 11, 16, 11),
            CornerRadius = new CornerRadius(_palette.CardCorner),
            Background = Palette.Brush(_palette.Warning, 0.11),
            BorderBrush = Palette.Brush(_palette.Warning, 0.38),
            BorderThickness = new Thickness(1),
            Visibility = Visibility.Collapsed,
            Child = confirmGrid,
        };
        page.Children.Add(confirmBanner);
        page.Children.Add(limitsErrorLabel);
        page.Children.Add(limitsRiskLabel);

        // 3. 数据位置
        var openData = OpenFolderButton(_paths.Root);
        var changeData = ActionButton(L("更改…", "Change…"), accent: false, ChangeDataLocation);
        var dataButtons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        dataButtons.Children.Add(openData);
        dataButtons.Children.Add(changeData);
        var dataLocationGroup = GroupWithHelp(
            L("数据位置", "Data Location"),
            L("历史记录、图片、待办、二维码、设置和日志都保存在这个文件夹。更改后 PastePlus 会重启并把现有数据移过去。", "History, images, todos, QR codes, settings, and logs are stored here. PastePlus will restart to move existing data."),
            null,
            Row(L("当前位置", "Current Folder"), _paths.Root, dataButtons));
        RegisterSearchTarget("history_data_location", dataLocationGroup);
        page.Children.Add(dataLocationGroup);

        // 4. 清空历史
        var clearStatus = Label("", 12, _palette.TextMuted, FontWeights.SemiBold);
        clearStatus.TextWrapping = TextWrapping.Wrap;
        clearStatus.Margin = new Thickness(4, 0, 4, 0);
        clearStatus.Visibility = Visibility.Collapsed;
        var clearGroup = Group(
            L("清空", "Clear Data"),
            null,
            Row(
                L("清空历史记录", "Clear History"),
                L("默认保留收藏、待办与二维码", "Keeps favorites, todos, and QR codes"),
                ActionButton(L("清空历史…", "Clear…"), accent: false, () => ShowClearHistoryConfirmation(clearStatus))));
        RegisterSearchTarget("history_clear", clearGroup);
        page.Children.Add(clearGroup);
        page.Children.Add(clearStatus);

        // 5. 高级存储配额
        var defaultLimits = ClipboardHistoryLimits.Default;
        var storageCustomizedCount =
            (limits.MaximumTextItemBytes != defaultLimits.MaximumTextItemBytes ? 1 : 0)
            + (limits.MaximumTotalTextBytes != defaultLimits.MaximumTotalTextBytes ? 1 : 0)
            + (limits.MaximumImageBytes != defaultLimits.MaximumImageBytes ? 1 : 0)
            + (limits.MaximumImagePixels != defaultLimits.MaximumImagePixels ? 1 : 0)
            + (limits.MaximumImageDiskBytes != defaultLimits.MaximumImageDiskBytes ? 1 : 0);

        page.Children.Add(BuildAdvancedDrawer(
            "storage",
            null,
            storageCustomizedCount,
            () =>
            {
                var advanced = new StackPanel { Spacing = 16 };
                var diskBudgetRow = Row(L("图片磁盘总量（GB）", "Max Image Disk Usage (GB)"), null, imageTotal);
                var budgetsGroup = GroupWithHelp(
                    L("高级存储与内存保护预算", "Advanced Storage & Memory Budgets"),
                    L("这些阈值用于保护内存与磁盘不被超大文本或超长截图占满，一般保持默认即可。", "These caps protect memory and disk from oversized text or very long screenshots. Defaults work well for most users."),
                    null,
                    Row(L("单条文本上限（MB）", "Max Single Text Size (MB)"), null, textItem),
                    Row(L("文本总量上限（MB）", "Max Total Text Size (MB)"), null, textTotal),
                    Row(L("单张图片上限（MB）", "Max Single Image Size (MB)"), null, imageItem),
                    Row(L("单张图片像素上限（百万像素）", "Max Image Pixels (MP)"), null, imagePixels,
                        help: L("超过的图片（例如超长截图）不保存到历史，避免占用大量内存。", "Larger images (e.g., very long screenshots) are skipped to avoid high memory usage.")),
                    diskBudgetRow);
                RegisterSearchTarget("history_disk_budget", budgetsGroup);
                advanced.Children.Add(budgetsGroup);
                return advanced;
            },
            out expandStorageAdvanced,
            titleText: L("高级存储配额", "Advanced Storage Budgets")));

        if (_lastUsage is not null)
        {
            RenderStorageUsageCard(_lastUsage, _lastFavoriteCount);
        }
    }

    private Border BuildStorageUsageCard(Action onExpandBudget)
    {
        _usageTotalValueLabel = Label("0 B", 24, _palette.TextPrimary, FontWeights.SemiBold);
        _usageTotalBudgetLabel = Label("/ 1 GB", 11, _palette.TextMuted, FontWeights.Medium);
        _usageTotalBudgetLabel.VerticalAlignment = VerticalAlignment.Bottom;
        _usageTotalBudgetLabel.Margin = new Thickness(0, 0, 0, 4);

        var totalHeader = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 6,
            VerticalAlignment = VerticalAlignment.Center,
        };
        totalHeader.Children.Add(_usageTotalValueLabel);
        totalHeader.Children.Add(_usageTotalBudgetLabel);

        _usagePercentLabel = Label("0%", 11, _palette.TextSecondary, FontWeights.SemiBold);
        _usagePercentLabel.FontFamily = new FontFamily("Cascadia Mono, Consolas");
        _usagePercentLabel.VerticalAlignment = VerticalAlignment.Center;
        _usagePercentPill = new Border
        {
            Padding = new Thickness(8, 3, 8, 3),
            CornerRadius = new CornerRadius(Math.Min(10, _palette.PillCorner)),
            Background = Palette.Brush(_palette.BgHighlight),
            VerticalAlignment = VerticalAlignment.Center,
            Child = _usagePercentLabel,
        };

        _usageExpandBudgetPill = ActionButton(L("扩容预算 →", "Expand Budget →"), accent: false, onExpandBudget);
        _usageExpandBudgetPill.MinHeight = 24;
        _usageExpandBudgetPill.Padding = new Thickness(9, 2, 9, 2);
        _usageExpandBudgetPill.FontSize = 11;
        _usageExpandBudgetPill.CornerRadius = new CornerRadius(Math.Min(12, _palette.PillCorner));
        _usageExpandBudgetPill.Resources["ButtonBackground"] = Palette.Brush(_palette.Warning, 0.14);
        _usageExpandBudgetPill.Resources["ButtonBackgroundPointerOver"] = Palette.Brush(_palette.Warning, 0.22);
        _usageExpandBudgetPill.Resources["ButtonBackgroundPressed"] = Palette.Brush(_palette.Warning, 0.28);
        _usageExpandBudgetPill.Resources["ButtonBorderBrush"] = Palette.Brush(_palette.Warning, 0.42);
        _usageExpandBudgetPill.Resources["ButtonBorderBrushPointerOver"] = Palette.Brush(_palette.Warning, 0.65);
        _usageExpandBudgetPill.Resources["ButtonBorderBrushPressed"] = Palette.Brush(_palette.Warning, 0.75);
        foreach (var state in new[] { "", "PointerOver", "Pressed" })
        {
            _usageExpandBudgetPill.Resources["ButtonForeground" + state] = Palette.Brush(_palette.Warning);
        }
        _usageExpandBudgetPill.Visibility = Visibility.Collapsed;

        var rightBadge = new Grid { VerticalAlignment = VerticalAlignment.Center };
        rightBadge.Children.Add(_usagePercentPill);
        rightBadge.Children.Add(_usageExpandBudgetPill);

        var topRow = new Grid();
        topRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        topRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        topRow.Children.Add(totalHeader);
        Grid.SetColumn(rightBadge, 1);
        topRow.Children.Add(rightBadge);

        // 分段进度条：图片 + 2px 间隙 + 文本
        var barCorner = Math.Min(5, _palette.PillCorner);
        _usageImageSegment = new Border
        {
            Height = 10,
            Width = 0,
            HorizontalAlignment = HorizontalAlignment.Left,
            Background = Palette.Brush(_palette.Accent),
        };
        _usageTextSegment = new Border
        {
            Height = 10,
            Width = 0,
            HorizontalAlignment = HorizontalAlignment.Left,
            Background = Palette.Brush(_palette.AccentSecondary),
        };
        var segmentsStack = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 2,
            Height = 10,
            HorizontalAlignment = HorizontalAlignment.Left,
        };
        segmentsStack.Children.Add(_usageImageSegment);
        segmentsStack.Children.Add(_usageTextSegment);

        var fillClip = new Border
        {
            Height = 10,
            HorizontalAlignment = HorizontalAlignment.Left,
            CornerRadius = new CornerRadius(barCorner),
            Child = segmentsStack,
        };
        _usageTrack = new Border
        {
            Height = 10,
            CornerRadius = new CornerRadius(barCorner),
            Background = Palette.Brush(_palette.BgHighlight),
            Child = fillClip,
        };
        _usageTrack.SizeChanged += (_, _) => UpdateStorageBarGeometry();

        var hairlineThickness = _palette.Style == ThemeStyle.Brutalism || _palette.UsesHardShadow ? 1.0 : 0.5;
        var horizontalDivider = new Border
        {
            Height = hairlineThickness,
            Background = Palette.Brush(_palette.Border, 0.75),
        };

        var imageCol = BuildStorageMetricColumn(_palette.Accent, L("图片", "Images"), out _usageImageDot, out _usageImageValueLabel, out _usageImageBudgetLabel);
        var textCol = BuildStorageMetricColumn(_palette.AccentSecondary, L("文本", "Text"), out _, out _usageTextValueLabel, out _usageTextBudgetLabel);
        var itemsCol = BuildStorageMetricColumn(_palette.TextDim, L("记录", "Items"), out _, out _usageItemsValueLabel, out _usageItemsBudgetLabel);
        var starredCol = BuildStorageMetricColumn(_palette.Warning, L("收藏", "Starred"), out _, out _usageStarredValueLabel, out var starredSubLabel);
        starredSubLabel.Text = L("条（永久）", "kept");

        var metricsGrid = new Grid { ColumnSpacing = 12 };
        metricsGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        metricsGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        metricsGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        metricsGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        metricsGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        metricsGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        metricsGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        Border VerticalDivider() => new()
        {
            Width = hairlineThickness,
            Height = 24,
            VerticalAlignment = VerticalAlignment.Center,
            Background = Palette.Brush(_palette.Border, 0.65),
        };

        metricsGrid.Children.Add(imageCol);
        var div1 = VerticalDivider();
        Grid.SetColumn(div1, 1);
        metricsGrid.Children.Add(div1);
        Grid.SetColumn(textCol, 2);
        metricsGrid.Children.Add(textCol);
        var div2 = VerticalDivider();
        Grid.SetColumn(div2, 3);
        metricsGrid.Children.Add(div2);
        Grid.SetColumn(itemsCol, 4);
        metricsGrid.Children.Add(itemsCol);
        var div3 = VerticalDivider();
        Grid.SetColumn(div3, 5);
        metricsGrid.Children.Add(div3);
        Grid.SetColumn(starredCol, 6);
        metricsGrid.Children.Add(starredCol);

        // 保留隐藏辅助文本以兼容测试或辅助阅读摘要
        _usage = Label("", 11, _palette.TextMuted, FontWeights.Medium);
        _usage.Visibility = Visibility.Collapsed;

        var content = new StackPanel { Spacing = 14 };
        content.Children.Add(topRow);
        content.Children.Add(_usageTrack);
        content.Children.Add(horizontalDivider);
        content.Children.Add(metricsGrid);
        content.Children.Add(_usage);

        _usageCardBorder = new Border
        {
            Padding = new Thickness(16),
            CornerRadius = new CornerRadius(_palette.CardCorner),
            Background = Palette.Brush(_palette.BgElevated),
            BorderBrush = Palette.Brush(_palette.Border),
            BorderThickness = new Thickness(1),
            Child = content,
        };
        return _usageCardBorder;
    }

    private StackPanel BuildStorageMetricColumn(
        Color dotColor,
        string label,
        out Ellipse dot,
        out TextBlock valueLabel,
        out TextBlock budgetLabel)
    {
        dot = new Ellipse { Width = 6, Height = 6, Fill = Palette.Brush(dotColor), VerticalAlignment = VerticalAlignment.Center };
        var title = Label(label, 11, _palette.TextMuted, FontWeights.Medium);
        title.VerticalAlignment = VerticalAlignment.Center;
        var header = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5 };
        header.Children.Add(dot);
        header.Children.Add(title);

        valueLabel = Label("0", 12.5, _palette.TextPrimary, FontWeights.SemiBold);
        budgetLabel = Label("", 10.5, _palette.TextMuted, FontWeights.Medium);
        budgetLabel.VerticalAlignment = VerticalAlignment.Bottom;
        budgetLabel.Margin = new Thickness(0, 0, 0, 1);

        var values = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 3 };
        values.Children.Add(valueLabel);
        values.Children.Add(budgetLabel);

        var col = new StackPanel { Spacing = 3 };
        col.Children.Add(header);
        col.Children.Add(values);
        return col;
    }

    private void RenderStorageUsageCard(HistoryUsage usage, int favoriteCount)
    {
        if (_closed || _usageCardBorder is null) return;
        _lastUsage = usage;
        _lastFavoriteCount = favoriteCount;

        var limits = _settings.Current.HistoryLimits;
        var totalBytes = usage.TextBytes + usage.imageBytesSumSafe();
        var totalBudgetBytes = Math.Max(1L, limits.MaximumTotalTextBytes + limits.MaximumImageDiskBytes);
        var diskRatio = limits.MaximumImageDiskBytes > 0
            ? Math.Clamp((double)usage.ImageBytes / limits.MaximumImageDiskBytes, 0.0, 1.0)
            : 0.0;
        var totalRatio = Math.Clamp((double)totalBytes / totalBudgetBytes, 0.0, 1.0);
        var usagePercent = (int)Math.Round(totalRatio * 100.0);
        var isNearDiskBudget = diskRatio >= 0.8;
        var imageColor = isNearDiskBudget ? _palette.Warning : _palette.Accent;

        if (_usageTotalValueLabel is not null) _usageTotalValueLabel.Text = ClipboardRecordFactory.FormatBytes(totalBytes);
        if (_usageTotalBudgetLabel is not null) _usageTotalBudgetLabel.Text = $"/ {ClipboardRecordFactory.FormatBytes(totalBudgetBytes)}";
        if (_usagePercentLabel is not null) _usagePercentLabel.Text = $"{usagePercent}%";
        if (_usagePercentPill is not null) _usagePercentPill.Visibility = isNearDiskBudget ? Visibility.Collapsed : Visibility.Visible;
        if (_usageExpandBudgetPill is not null) _usageExpandBudgetPill.Visibility = isNearDiskBudget ? Visibility.Visible : Visibility.Collapsed;

        if (_usageImageDot is not null) _usageImageDot.Fill = Palette.Brush(imageColor);
        if (_usageImageSegment is not null) _usageImageSegment.Background = Palette.Brush(imageColor);
        _usageCardBorder.BorderBrush = Palette.Brush(isNearDiskBudget ? Palette.Alpha(_palette.Warning, 0.45) : _palette.Border);

        if (_usageImageValueLabel is not null) _usageImageValueLabel.Text = ClipboardRecordFactory.FormatBytes(usage.ImageBytes);
        if (_usageImageBudgetLabel is not null) _usageImageBudgetLabel.Text = $"/ {ClipboardRecordFactory.FormatBytes(limits.MaximumImageDiskBytes)}";
        if (_usageTextValueLabel is not null) _usageTextValueLabel.Text = ClipboardRecordFactory.FormatBytes(usage.TextBytes);
        if (_usageTextBudgetLabel is not null) _usageTextBudgetLabel.Text = $"/ {ClipboardRecordFactory.FormatBytes(limits.MaximumTotalTextBytes)}";
        if (_usageItemsValueLabel is not null) _usageItemsValueLabel.Text = $"{usage.RecordCount}";
        if (_usageItemsBudgetLabel is not null) _usageItemsBudgetLabel.Text = $"/ {limits.MaximumRecordCount}";
        if (_usageStarredValueLabel is not null) _usageStarredValueLabel.Text = $"{favoriteCount}";

        if (_usage is not null)
        {
            _usage.Text = L(
                $"当前共 {usage.RecordCount} 条记录（收藏 {favoriteCount} 条），文本 {ClipboardRecordFactory.FormatBytes(usage.TextBytes)}，图片 {usage.ImageRecordCount} 张、{ClipboardRecordFactory.FormatBytes(usage.ImageBytes)}。",
                $"{usage.RecordCount} items total ({favoriteCount} starred) · Text {ClipboardRecordFactory.FormatBytes(usage.TextBytes)} · {usage.ImageRecordCount} images ({ClipboardRecordFactory.FormatBytes(usage.ImageBytes)}).");
        }

        UpdateStorageBarGeometry();
    }

    private void UpdateStorageBarGeometry()
    {
        if (_closed || _usageTrack is null || _usageImageSegment is null || _usageTextSegment is null) return;
        var trackWidth = _usageTrack.ActualWidth;
        if (trackWidth <= 0) return;

        var usage = _lastUsage;
        if (usage is null || (usage.TextBytes <= 0 && usage.ImageBytes <= 0))
        {
            _usageImageSegment.Width = 0;
            _usageTextSegment.Width = 0;
            _usageImageSegment.Visibility = Visibility.Collapsed;
            _usageTextSegment.Visibility = Visibility.Collapsed;
            return;
        }

        var limits = _settings.Current.HistoryLimits;
        var totalBytes = usage.TextBytes + usage.ImageBytes;
        var totalBudgetBytes = Math.Max(1L, limits.MaximumTotalTextBytes + limits.MaximumImageDiskBytes);
        var totalRatio = Math.Clamp((double)totalBytes / totalBudgetBytes, 0.0, 1.0);
        var fillWidth = Math.Min(trackWidth, Math.Max(12.0, trackWidth * totalRatio));

        var hasImages = usage.ImageBytes > 0;
        var hasText = usage.TextBytes > 0;
        var spacing = (hasImages && hasText) ? 2.0 : 0.0;
        var usableWidth = Math.Max(0.0, fillWidth - spacing);

        double imageWidth;
        double textWidth;
        if (hasImages && hasText)
        {
            var imageShare = (double)usage.ImageBytes / totalBytes;
            var minSeg = Math.Min(5.0, usableWidth * 0.5);
            imageWidth = Math.Clamp(usableWidth * imageShare, minSeg, usableWidth - minSeg);
            textWidth = Math.Max(0.0, usableWidth - imageWidth);
        }
        else if (hasImages)
        {
            imageWidth = fillWidth;
            textWidth = 0;
        }
        else
        {
            imageWidth = 0;
            textWidth = fillWidth;
        }

        _usageImageSegment.Visibility = hasImages ? Visibility.Visible : Visibility.Collapsed;
        _usageTextSegment.Visibility = hasText ? Visibility.Visible : Visibility.Collapsed;
        _usageImageSegment.Width = imageWidth;
        _usageTextSegment.Width = textWidth;
    }

    private void DetachStorageSection()
    {
        _usageRequestGeneration++;
        _limitsApplyGeneration++;
        _limitsAutoApplyDebouncer?.Dispose();
        _limitsAutoApplyDebouncer = null;
        _pendingCleanupLimits = null;

        _usage = null;
        _usageCardBorder = null;
        _usageTotalValueLabel = null;
        _usageTotalBudgetLabel = null;
        _usagePercentPill = null;
        _usagePercentLabel = null;
        _usageExpandBudgetPill = null;
        _usageTrack = null;
        _usageImageSegment = null;
        _usageTextSegment = null;
        _usageImageDot = null;
        _usageImageValueLabel = null;
        _usageImageBudgetLabel = null;
        _usageTextValueLabel = null;
        _usageTextBudgetLabel = null;
        _usageItemsValueLabel = null;
        _usageItemsBudgetLabel = null;
        _usageStarredValueLabel = null;
    }

    private void ShowClearHistoryConfirmation(TextBlock status)
    {
        if (_clearDialog is not null) return;
        var state = new HistoryDeleteConfirmation(HistoryFilter.All, favorites: false, L("全部", "All"));
        _clearDialog = new DeleteConfirmationView(_palette, state, _history.CountRecords, async deletion =>
        {
            CloseClearHistoryConfirmation();
            status.Visibility = Visibility.Visible;
            try
            {
                var removed = await Task.Run(() => _history.DeleteRecords(deletion));
                status.Text = removed > 0
                    ? L($"已清空 {removed} 条记录。", $"Cleared {removed} items.")
                    : L("没有可清空的记录。", "No items to clear.");
                status.Foreground = Palette.Brush(_palette.Success);
                UpdateUsage();
            }
            catch (Exception error)
            {
                Log.Error("清空历史失败", error);
                status.Text = L("清空失败，请检查磁盘空间和文件权限。", "Failed to clear history. Check disk space and file permissions.");
                status.Foreground = Palette.Brush(_palette.Danger);
            }
        }, CloseClearHistoryConfirmation, withScrim: true);
        Grid.SetColumnSpan(_clearDialog.Element, 3);
        _root.Children.Add(_clearDialog.Element);
    }

    private void CloseClearHistoryConfirmation()
    {
        if (_clearDialog is null) return;
        _root.Children.Remove(_clearDialog.Element);
        _clearDialog = null;
    }

    private async void UpdateUsage()
    {
        if (_closed || _usageCardBorder is not { } target) return; // 当前不在“历史与存储”页
        var generation = ++_usageRequestGeneration;
        try
        {
            var (usage, favoriteCount) = await Task.Run(() =>
            {
                var u = _history.Usage();
                var favs = _history.CountRecords(new HistoryDeletion(HistoryFilter.All, favoritesOnly: true, includingFavorites: true));
                return (u, favs);
            });
            if (_closed || generation != _usageRequestGeneration || !ReferenceEquals(_usageCardBorder, target)) return;
            RenderStorageUsageCard(usage, favoriteCount);
        }
        catch (Exception error)
        {
            Log.Error("读取历史用量失败", error);
        }
    }
}

file static class HistoryUsageExtensions
{
    public static long imageBytesSumSafe(this HistoryUsage usage) => Math.Max(0, usage.ImageBytes);
}
