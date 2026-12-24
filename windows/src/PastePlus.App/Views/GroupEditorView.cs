using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Shapes;
using PastePlus.Core.Models;
using Windows.System;
using Windows.UI;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

/// <summary>
/// 新建 / 编辑收藏夹浮层（对应 mac 版 GroupEditorForm）。
/// 卡片栏与托盘窗口居中加遮罩显示；晾衣架不加遮罩，悬浮在顶部工具条位置（登记鼠标命中区）。
/// </summary>
internal sealed class GroupEditorView
{
    private readonly Palette _palette;
    private readonly Action<string, int, bool> _confirm;
    private readonly Action _cancel;
    private readonly TextBox _nameBox;
    private readonly CheckBox _collectsBox;
    private readonly PaletteSwatches _swatches;
    private Border _confirmButton = null!;
    private Grid _confirmHost = null!;
    private readonly bool _isNew;

    public GroupEditorView(
        Palette palette,
        bool isNew,
        string initialName,
        int initialColorIndex,
        bool initialCollects,
        int recordCount,
        Action<string, int, bool> confirm,
        Action cancel,
        bool withScrim,
        double cardWidth = 340)
    {
        _palette = palette;
        _isNew = isNew;
        _confirm = confirm;
        _cancel = cancel;

        var title = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, VerticalAlignment = VerticalAlignment.Center };
        var folderIcon = Glyph(Icons.Folder, 13, palette.TextPrimary);
        folderIcon.VerticalAlignment = VerticalAlignment.Center;
        var titleLabel = Label(isNew ? L("新建收藏夹", "New Folder") : L("编辑收藏夹", "Edit Folder"), 13, palette.TextPrimary, FontWeights.SemiBold);
        titleLabel.VerticalAlignment = VerticalAlignment.Center;
        title.Children.Add(folderIcon);
        title.Children.Add(titleLabel);
        if (isNew && recordCount > 0)
        {
            var countLabel = Label(L($"放入 {recordCount} 条", recordCount == 1 ? "Add 1 item" : $"Add {recordCount} items"), 11, palette.TextMuted, FontWeights.Medium);
            countLabel.VerticalAlignment = VerticalAlignment.Center;
            title.Children.Add(countLabel);
        }

        _confirmHost = new Grid { VerticalAlignment = VerticalAlignment.Center };
        var closeBtn = IconButton(palette, Icons.Close, L("关闭（Esc）", "Close (Esc)"), _cancel);
        var headerRight = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, VerticalAlignment = VerticalAlignment.Center };
        headerRight.Children.Add(_confirmHost);
        headerRight.Children.Add(closeBtn);

        var header = new Grid { ColumnSpacing = 8 };
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Grid.SetColumn(headerRight, 1);
        header.Children.Add(title);
        header.Children.Add(headerRight);

        _nameBox = new TextBox
        {
            Text = initialName,
            PlaceholderText = L("收藏夹名称", "Folder name"),
            FontSize = 13,
            SelectionHighlightColor = Palette.Brush(palette.Accent),
        };
        _nameBox.TextChanged += (_, _) => UpdateConfirmButton();
        _nameBox.KeyDown += (_, args) =>
        {
            if (args.Key == VirtualKey.Enter)
            {
                args.Handled = true;
                TryConfirm();
            }
            else if (args.Key == VirtualKey.Escape)
            {
                args.Handled = true;
                _cancel();
            }
        };

        _swatches = new PaletteSwatches(palette, ClipboardGroupPalette.Count, ClipboardGroupPalette.Normalize(initialColorIndex));

        _collectsBox = new CheckBox
        {
            Content = L("收集之后复制的内容", "Collect new copies automatically"),
            FontSize = 12,
            MinHeight = 28,
            IsChecked = initialCollects,
            Foreground = Palette.Brush(palette.TextPrimary),
        };
        ToolTipService.SetToolTip(_collectsBox, L("打开后，接下来复制的内容会自动加入这个收藏夹，直到停止收集或退出 PastePlus", "When enabled, newly copied items are added to this folder automatically until you stop collecting or quit PastePlus."));

        var layout = new StackPanel { Spacing = 10, Padding = new Thickness(12) };
        layout.Children.Add(header);
        layout.Children.Add(_nameBox);
        layout.Children.Add(_swatches.Element);
        layout.Children.Add(_collectsBox);

        Card = new Border
        {
            Width = cardWidth,
            CornerRadius = new CornerRadius(palette.CardCorner),
            Background = Palette.Brush(palette.BgElevated),
            BorderBrush = Palette.Brush(palette.Border),
            BorderThickness = new Thickness(1),
            Child = layout,
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(Card, isNew ? L("新建收藏夹", "New Folder") : L("编辑收藏夹", "Edit Folder"));
        UpdateConfirmButton();

        var host = new Grid
        {
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
        };
        if (withScrim)
        {
            var shadowHost = new Border();
            Palette.ApplyShadow(new RoundedShadow(shadowHost, (float)palette.CardCorner), palette, palette.BgElevated, radius: 12, opacity: palette.ElevatedShadowOpacity, offsetY: 4);
            host.Children.Add(shadowHost);
        }
        host.Children.Add(Card);

        if (withScrim)
        {
            var scrim = new Grid { Background = Palette.Brush(Color.FromArgb(71, 0, 0, 0)) };
            scrim.Tapped += (_, e) => e.Handled = true;
            scrim.Children.Add(host);
            Element = scrim;
        }
        else
        {
            Element = host;
        }

        Element.Loaded += (_, _) =>
        {
            _nameBox.Focus(FocusState.Programmatic);
            _nameBox.SelectAll();
        };
    }

    public FrameworkElement Element { get; }
    public Border Card { get; }

    public bool HandleKey(VirtualKey key)
    {
        if (key == VirtualKey.Escape)
        {
            _cancel();
            return true;
        }
        if (key == VirtualKey.Enter && _nameBox.FocusState == FocusState.Unfocused)
        {
            TryConfirm();
            return true;
        }
        return false;
    }

    private bool CanConfirm => !string.IsNullOrWhiteSpace(_nameBox.Text);

    private void UpdateConfirmButton()
    {
        _confirmHost.Children.Clear();
        _confirmButton = ActionPillButton(_palette, _isNew ? L("新建", "Create") : L("保存", "Save"), Icons.Check, TryConfirm, prominent: true, enabled: CanConfirm);
        _confirmHost.Children.Add(_confirmButton);
    }

    private void TryConfirm()
    {
        if (!CanConfirm) return;
        _confirm(_nameBox.Text.Trim(), _swatches.Selected, _collectsBox.IsChecked == true);
    }
}
