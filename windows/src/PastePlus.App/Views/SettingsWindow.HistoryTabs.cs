using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using PastePlus.Core.Settings;
using Windows.ApplicationModel.DataTransfer;
using Windows.UI;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

/// <summary>
/// 设置 › 面板 › 历史面板标签栏：实时预览胶囊、7 项拖拽/按钮排序与显隐开关以及恢复默认；
/// 「待办」标签的显隐会联动同页「待办面板」的打开方式。
/// </summary>
public sealed partial class SettingsWindow
{
    private const string DragGripGlyph = "\uE76F";
    private const string ChevronUpGlyph = "\uE70E";
    private const string QrCodeGlyph = "\uED14";

    private HistoryTab? _draggingTab;
    private bool _showAutoDisabledTodoNotice;

    private StackPanel BuildHistoryTabsGroup(Action? onTabsChanged = null)
    {
        _draggingTab = null;
        _showAutoDisabledTodoNotice = false;

        var contentHost = new StackPanel();

        void Render()
        {
            contentHost.Children.Clear();

            var current = _settings.Current;
            var tabs = current.HistoryTabs;
            var visible = tabs.VisibleTabs;
            var isDefault = tabs == HistoryTabSettings.Default;

            void AddSection(FrameworkElement element)
            {
                if (contentHost.Children.Count > 0)
                {
                    contentHost.Children.Add(SettingsDivider());
                }
                contentHost.Children.Add(element);
            }

            void ApplyTabs(Func<HistoryTabSettings, HistoryTabSettings> mutate, HistoryTab? toggledTab = null, bool? toggledVisible = null)
            {
                var wasOpenTodo = _settings.Current.OpenTodoInHistoryPanel;
                _settings.Update(s => s with { HistoryTabs = mutate(s.HistoryTabs) });
                var nowContainsTodos = _settings.Current.HistoryTabs.ContainsTodos;

                if (toggledTab == HistoryTab.Todos && toggledVisible == false && wasOpenTodo && !nowContainsTodos)
                {
                    _showAutoDisabledTodoNotice = true;
                }
                else if (nowContainsTodos)
                {
                    _showAutoDisabledTodoNotice = false;
                }

                DispatcherQueue.TryEnqueue(() =>
                {
                    if (_closed) return;
                    Render();
                    onTabsChanged?.Invoke();
                });
            }

            // 1. Collapsible Summary Row
            var summaryRow = RowWithBadge(
                L("自定义历史标签", "Customize History Tabs"),
                L($"已显示 {visible.Count}/{HistoryTabs.AllTabs.Count} 项", $"Showing {visible.Count}/{HistoryTabs.AllTabs.Count} tabs"),
                ActionButton(
                    _expandHistoryTabsEditor ? L("收起", "Collapse") : L("展开自定义", "Customize"),
                    accent: false,
                    () =>
                    {
                        _expandHistoryTabsEditor = !_expandHistoryTabsEditor;
                        Render();
                    }),
                showNewBadge: IsFeatureUnseen(FeatureBadgeCatalog.HistoryTabsId));
            AddSection(summaryRow);

            if (_expandHistoryTabsEditor)
            {
                // 2. Live Pill Bar Preview
                AddSection(BuildHistoryTabsPreview(visible));

                // 3. 7-Row Ordered List
                var rowsPanel = new StackPanel();
                for (var i = 0; i < tabs.Order.Count; i++)
                {
                    if (i > 0)
                    {
                        rowsPanel.Children.Add(SettingsDivider());
                    }

                    var orderIndex = i;
                    var tab = tabs.Order[orderIndex];
                    var isVisible = tabs.IsVisible(tab);
                    var canHide = tabs.CanHide(tab);
                    var visibleIndex = isVisible ? IndexOfTab(visible, tab) : -1;

                    rowsPanel.Children.Add(BuildHistoryTabRow(
                        tab,
                        orderIndex,
                        tabs.Order.Count,
                        isVisible,
                        canHide,
                        visibleIndex,
                        onMove: targetIndex => ApplyTabs(t => t.Move(tab, targetIndex)),
                        onDropTab: (dragged, targetIndex) => ApplyTabs(t => t.Move(dragged, targetIndex)),
                        onToggle: on => ApplyTabs(t => t.SetVisible(tab, on), tab, on)));
                }
                AddSection(rowsPanel);
            }

            // 4. Inline auto-disable notice when Todos was hidden while OpenTodoInHistoryPanel was on
            if (_showAutoDisabledTodoNotice && !tabs.ContainsTodos)
            {
                var noticeContent = new StackPanel
                {
                    Orientation = Orientation.Horizontal,
                    Spacing = 8,
                    VerticalAlignment = VerticalAlignment.Center,
                };
                var noticeIcon = Glyph(Icons.Warning, 12, _palette.Warning);
                noticeIcon.VerticalAlignment = VerticalAlignment.Center;
                var noticeText = Label(
                    L("「待办」标签已隐藏，待办改为在独立窗口中打开", "Todos tab is hidden, so Todos now opens in its own window"),
                    11,
                    _palette.TextPrimary,
                    FontWeights.Medium);
                noticeText.TextWrapping = TextWrapping.Wrap;
                noticeText.VerticalAlignment = VerticalAlignment.Center;
                noticeContent.Children.Add(noticeIcon);
                noticeContent.Children.Add(noticeText);

                var noticeBanner = new Border
                {
                    Margin = new Thickness(16, 10, 16, 10),
                    Padding = new Thickness(10, 8, 10, 8),
                    CornerRadius = new CornerRadius(_palette.ControlCorner),
                    Background = Palette.Brush(_palette.Warning, 0.14),
                    BorderBrush = Palette.Brush(_palette.Warning, 0.42),
                    BorderThickness = new Thickness(1),
                    Child = noticeContent,
                };
                AddSection(noticeBanner);
            }

            if (_expandHistoryTabsEditor)
            {
                // 5. Footer row
                var resetButton = ActionButton(L("恢复默认", "Reset"), accent: false, () =>
                {
                    _showAutoDisabledTodoNotice = false;
                    ApplyTabs(_ => HistoryTabSettings.Default);
                });
                resetButton.IsEnabled = !isDefault;
                resetButton.HorizontalAlignment = HorizontalAlignment.Right;
                resetButton.VerticalAlignment = VerticalAlignment.Center;

                var footerRow = new Border
                {
                    Padding = new Thickness(16, 9, 16, 9),
                    Child = resetButton,
                };
                AddSection(footerRow);
            }
        }

        Render();
        var group = GroupWithHelp(
            L("历史面板标签栏", "History Panel Tabs"),
            L("卡片栏、晾衣架与跟随光标面板共用此配置；重开会保留上次标签。", "Shared by Card Bar, Clothesline, and Cursor panels; last tab is remembered on reopen."),
            null,
            contentHost);
        RegisterSearchTarget("history_tabs", group);
        return group;
    }

    private FrameworkElement BuildHistoryTabsPreview(IReadOnlyList<HistoryTab> visible)
    {
        var caption = Label(
            L($"实时预览 · 共 {visible.Count}/{HistoryTabs.AllTabs.Count} 项", $"Live preview · {visible.Count}/{HistoryTabs.AllTabs.Count} shown"),
            11,
            _palette.TextMuted,
            FontWeights.SemiBold);

        var pills = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 6,
            Padding = new Thickness(0, 2, 0, 2),
        };
        for (var i = 0; i < visible.Count; i++)
        {
            var tab = visible[i];
            var isDefault = i == 0;
            var shortcut = $"Ctrl+{i + 1}";
            var tint = TabTint(tab);

            var pillContent = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                Spacing = 6,
                VerticalAlignment = VerticalAlignment.Center,
            };
            pillContent.Children.Add(new Ellipse
            {
                Width = 7,
                Height = 7,
                Fill = Palette.Brush(tint),
                Opacity = isDefault ? 1 : 0.72,
                VerticalAlignment = VerticalAlignment.Center,
            });
            var titleLabel = Label(tab.Title(), 12, isDefault ? _palette.TextPrimary : _palette.TextSecondary, FontWeights.SemiBold);
            titleLabel.VerticalAlignment = VerticalAlignment.Center;
            pillContent.Children.Add(titleLabel);

            var hintLabel = Label(shortcut, 10, isDefault ? _palette.Accent : _palette.TextDim, FontWeights.Medium);
            hintLabel.FontFamily = new FontFamily("Cascadia Mono, Consolas");
            hintLabel.VerticalAlignment = VerticalAlignment.Center;
            pillContent.Children.Add(hintLabel);

            var pill = new Border
            {
                Height = 28,
                Padding = new Thickness(10, 0, 10, 0),
                CornerRadius = new CornerRadius(_palette.PillCorner),
                Background = Palette.Brush(isDefault ? _palette.SelectedFill : _palette.BgElevated),
                BorderBrush = Palette.Brush(isDefault ? Palette.Alpha(_palette.Accent, 0.54) : _palette.BorderSubtle),
                BorderThickness = new Thickness(1),
                Child = pillContent,
            };
            ToolTipService.SetToolTip(
                pill,
                isDefault
                    ? L($"{tab.Title()}（{shortcut} · 默认标签）", $"{tab.Title()} ({shortcut} · Default tab)")
                    : L($"{tab.Title()}（{shortcut}）", $"{tab.Title()} ({shortcut})"));
            pills.Children.Add(pill);
        }

        var scroller = new ScrollViewer
        {
            HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
            VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
            HorizontalScrollMode = ScrollMode.Auto,
            VerticalScrollMode = ScrollMode.Disabled,
            Content = pills,
        };

        var surfaceStack = new StackPanel { Spacing = 8 };
        surfaceStack.Children.Add(caption);
        surfaceStack.Children.Add(scroller);

        var surface = new Border
        {
            Padding = new Thickness(12, 10, 12, 10),
            CornerRadius = new CornerRadius(_palette.ControlCorner),
            Background = Palette.Brush(_palette.BgHighlight),
            BorderBrush = Palette.Brush(_palette.Border),
            BorderThickness = new Thickness(1),
            Child = surfaceStack,
        };

        return new Border
        {
            Padding = new Thickness(16, 12, 16, 12),
            Child = surface,
        };
    }

    private Border BuildHistoryTabRow(
        HistoryTab tab,
        int orderIndex,
        int totalCount,
        bool isVisible,
        bool canHide,
        int visibleIndex,
        Action<int> onMove,
        Action<HistoryTab, int> onDropTab,
        Action<bool> onToggle)
    {
        var tint = TabTint(tab);

        var grip = Glyph(DragGripGlyph, 12, _palette.TextDim);
        grip.VerticalAlignment = VerticalAlignment.Center;
        ToolTipService.SetToolTip(grip, L("拖动调整顺序", "Drag to reorder"));

        var iconGroup = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 7,
            VerticalAlignment = VerticalAlignment.Center,
        };
        iconGroup.Children.Add(new Ellipse
        {
            Width = 8,
            Height = 8,
            Fill = Palette.Brush(tint),
            VerticalAlignment = VerticalAlignment.Center,
        });
        var tabGlyph = Glyph(TabGlyph(tab), 13, tint);
        tabGlyph.VerticalAlignment = VerticalAlignment.Center;
        iconGroup.Children.Add(tabGlyph);

        var titleLine = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 6,
            VerticalAlignment = VerticalAlignment.Center,
        };
        var titleText = Label(tab.Title(), 13, _palette.TextPrimary, FontWeights.Medium);
        titleText.VerticalAlignment = VerticalAlignment.Center;
        titleLine.Children.Add(titleText);
        titleLine.Children.Add(BuildTabStatusBadge(isVisible, visibleIndex));

        var subtitleText = Label(tab.Subtitle(), 11, _palette.TextMuted, FontWeights.Medium);
        subtitleText.TextWrapping = TextWrapping.Wrap;

        var infoStack = new StackPanel
        {
            Spacing = 2,
            VerticalAlignment = VerticalAlignment.Center,
        };
        infoStack.Children.Add(titleLine);
        infoStack.Children.Add(subtitleText);

        var moveUp = BuildMoveButton(
            ChevronUpGlyph,
            L("上移", "Move Up"),
            enabled: orderIndex > 0,
            () => onMove(orderIndex - 1));
        var moveDown = BuildMoveButton(
            Icons.ChevronDown,
            L("下移", "Move Down"),
            enabled: orderIndex < totalCount - 1,
            () => onMove(orderIndex + 1));

        var toggle = Toggle(isVisible, on =>
        {
            if (on == isVisible) return;
            onToggle(on);
        });
        toggle.VerticalAlignment = VerticalAlignment.Center;
        AutomationProperties.SetName(toggle, tab.Title());
        if (!canHide && isVisible)
        {
            toggle.IsEnabled = false;
            ToolTipService.SetToolTip(toggle, L("至少保留一个标签", "Keep at least one tab visible"));
        }

        var controls = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 6,
            VerticalAlignment = VerticalAlignment.Center,
        };
        controls.Children.Add(moveUp);
        controls.Children.Add(moveDown);
        controls.Children.Add(toggle);

        var rowGrid = new Grid
        {
            ColumnSpacing = 10,
            MinHeight = 42,
            Padding = new Thickness(16, 8, 16, 8),
            Opacity = isVisible ? 1 : 0.56,
        };
        rowGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        rowGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        rowGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        rowGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        Grid.SetColumn(grip, 0);
        Grid.SetColumn(iconGroup, 1);
        Grid.SetColumn(infoStack, 2);
        Grid.SetColumn(controls, 3);
        rowGrid.Children.Add(grip);
        rowGrid.Children.Add(iconGroup);
        rowGrid.Children.Add(infoStack);
        rowGrid.Children.Add(controls);

        var transparent = Palette.Brush(Color.FromArgb(0, 0, 0, 0));
        var rowBorder = new Border
        {
            Background = transparent,
            CanDrag = true,
            AllowDrop = true,
            Child = rowGrid,
        };

        rowBorder.DragStarting += (_, args) =>
        {
            _draggingTab = tab;
            args.Data.RequestedOperation = DataPackageOperation.Move;
        };
        rowBorder.DropCompleted += (_, _) =>
        {
            _draggingTab = null;
            rowBorder.Background = transparent;
        };
        rowBorder.DragOver += (_, args) =>
        {
            if (_draggingTab is { } dragged && dragged != tab)
            {
                args.AcceptedOperation = DataPackageOperation.Move;
                if (args.DragUIOverride is { } ui)
                {
                    ui.IsCaptionVisible = false;
                    ui.IsGlyphVisible = false;
                }
                rowBorder.Background = Palette.Brush(_palette.SelectedFill);
            }
            else
            {
                args.AcceptedOperation = DataPackageOperation.None;
            }
        };
        rowBorder.DragLeave += (_, _) => rowBorder.Background = transparent;
        rowBorder.Drop += (_, _) =>
        {
            rowBorder.Background = transparent;
            if (_draggingTab is { } dragged && dragged != tab)
            {
                _draggingTab = null;
                onDropTab(dragged, orderIndex);
            }
        };

        return rowBorder;
    }

    private Border BuildTabStatusBadge(bool isVisible, int visibleIndex)
    {
        var isDefault = isVisible && visibleIndex == 0;
        var text = isVisible
            ? (isDefault ? L("Ctrl+1 · 默认", "Ctrl+1 · Default") : $"Ctrl+{visibleIndex + 1}")
            : L("已隐藏", "Hidden");

        var label = Label(
            text,
            10,
            isDefault ? _palette.Accent : isVisible ? _palette.TextSecondary : _palette.TextDim,
            FontWeights.SemiBold);
        label.VerticalAlignment = VerticalAlignment.Center;

        return new Border
        {
            Padding = new Thickness(6, 1, 6, 1),
            CornerRadius = new CornerRadius(Math.Min(6, _palette.PillCorner)),
            Background = Palette.Brush(isDefault ? _palette.SelectedFill : _palette.BgHighlight),
            BorderBrush = Palette.Brush(isDefault ? Palette.Alpha(_palette.Accent, 0.45) : _palette.BorderSubtle),
            BorderThickness = new Thickness(1),
            VerticalAlignment = VerticalAlignment.Center,
            Child = label,
        };
    }

    private Button BuildMoveButton(string glyph, string tooltip, bool enabled, Action action)
    {
        var button = new Button
        {
            Width = 26,
            Height = 26,
            Padding = new Thickness(0),
            CornerRadius = new CornerRadius(Math.Min(6, _palette.ControlCorner)),
            BorderThickness = new Thickness(1),
            IsEnabled = enabled,
            HorizontalContentAlignment = HorizontalAlignment.Center,
            VerticalContentAlignment = VerticalAlignment.Center,
            Content = Glyph(glyph, 10, enabled ? _palette.TextSecondary : _palette.TextDim),
        };
        button.Resources["ButtonBackground"] = Palette.Brush(_palette.BgHighlight);
        button.Resources["ButtonBackgroundPointerOver"] = Palette.Brush(_palette.BgHover);
        button.Resources["ButtonBackgroundPressed"] = Palette.Brush(_palette.PressedFill);
        button.Resources["ButtonBackgroundDisabled"] = Palette.Brush(_palette.BgHighlight, 0.42);
        button.Resources["ButtonBorderBrush"] = Palette.Brush(_palette.Border);
        button.Resources["ButtonBorderBrushPointerOver"] = Palette.Brush(_palette.Accent, 0.48);
        button.Resources["ButtonBorderBrushPressed"] = Palette.Brush(_palette.Border);
        button.Resources["ButtonBorderBrushDisabled"] = Palette.Brush(_palette.BorderSubtle);
        ToolTipService.SetToolTip(button, tooltip);
        AutomationProperties.SetName(button, tooltip);
        button.Click += (_, _) => action();
        return button;
    }

    private Color TabTint(HistoryTab tab) => tab switch
    {
        HistoryTab.All => _palette.Accent,
        HistoryTab.Favorites => _palette.Warning,
        HistoryTab.Text => _palette.KindText,
        HistoryTab.Link => _palette.KindLink,
        HistoryTab.Image => _palette.KindImage,
        HistoryTab.Todos => _palette.Success,
        HistoryTab.QrCodes => _palette.QrTint,
        _ => _palette.Accent,
    };

    private static string TabGlyph(HistoryTab tab) => tab switch
    {
        HistoryTab.All => Icons.History,
        HistoryTab.Favorites => Icons.Favorite,
        HistoryTab.Text => Icons.Text,
        HistoryTab.Link => Icons.Link,
        HistoryTab.Image => Icons.Image,
        HistoryTab.Todos => Icons.Check,
        HistoryTab.QrCodes => QrCodeGlyph,
        _ => Icons.History,
    };

    private static int IndexOfTab(IReadOnlyList<HistoryTab> tabs, HistoryTab target)
    {
        for (var i = 0; i < tabs.Count; i++)
        {
            if (tabs[i] == target) return i;
        }
        return -1;
    }
}
