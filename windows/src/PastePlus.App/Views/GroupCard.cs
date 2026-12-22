using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;
using PastePlus.Core.Models;
using PastePlus.Core.Presentation;
using Windows.UI;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

/// <summary>
/// 收藏夹卡片（对应 mac 版 GroupCardContent）：176×176 正方形，
/// 顶部颜色点 + 名称 + 文件夹图标；中间最多 4 个成员缩略拼贴；底部条数、更新时间和「点击查看 / 已打开」。
/// </summary>
internal sealed class GroupCard : IPanelCard
{
    private readonly Palette _palette;
    private readonly Color _tint;
    private readonly Rectangle _bar;
    private readonly TextBlock _age;
    private readonly TextBlock _status;
    private readonly bool _hanging;
    private readonly double _scale;
    private bool _selected;
    private bool _open;
    private bool _hover;

    public GroupCard(
        ClipboardGroupSummary summary, Func<ClipboardRecord, string?> resolveImagePath,
        DateTimeOffset now, Palette palette, bool hanging = false, double scale = 1)
    {
        Summary = summary;
        _palette = palette;
        _tint = Palette.GroupColor(summary.Group.ColorIndex);
        _hanging = hanging;
        _scale = Math.Max(1, scale);

        var content = new Grid { Padding = new Thickness(12, hanging ? 10 + ClotheslineLayout.PegClearance - 9 : 10, 12, 10) };
        content.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        content.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        content.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

        var header = Header(summary.Group);
        var mosaic = Mosaic(summary.PreviewRecords, resolveImagePath);
        mosaic.Margin = new Thickness(0, 6, 0, 8);
        var (footer, age, status) = Footer(summary, now);
        _age = age;
        _status = status;

        Grid.SetRow(mosaic, 1);
        Grid.SetRow(footer, 2);
        content.Children.Add(header);
        content.Children.Add(mosaic);
        content.Children.Add(footer);

        var barRadius = palette.CardCorner > 0 ? palette.AccentBarWidth / 2.0 : 0;
        _bar = new Rectangle { Width = palette.AccentBarWidth, RadiusX = barRadius, RadiusY = barRadius, Margin = new Thickness(0, 10, 0, 10) };
        var layout = new Grid();
        layout.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        layout.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        Grid.SetColumn(content, 1);
        layout.Children.Add(_bar);
        layout.Children.Add(content);
        if (hanging) _bar.Visibility = Visibility.Collapsed;

        Element = new Border { Width = HistoryCard.Size, Height = HistoryCard.Size, CornerRadius = new CornerRadius(hanging ? palette.HangingCardCorner : palette.CardCorner), Child = layout };
        AutomationProperties.SetName(Element, summary.Group.Name);
        if (!hanging)
        {
            Element.PointerEntered += (_, _) => { _hover = true; Paint(); };
            Element.PointerExited += (_, _) => { _hover = false; Paint(); };
        }
        Paint();
    }

    public Guid Id => Summary.Id;
    public ClipboardGroupSummary Summary { get; }
    public Border Element { get; }
    public long LastUsed { get; set; }
    public Color Tint => _tint;

    public void RefreshTime(DateTimeOffset now)
    {
        var text = TimeLabel.Format(Summary.Group.UpdatedAt, now);
        if (_age.Text != text) _age.Text = text;
    }

    public void SetSelected(bool selected)
    {
        _selected = selected;
        Paint();
    }

    public void SetOpen(bool open)
    {
        if (_open == open) return;
        _open = open;
        _status.Text = open ? L("已打开", "Open") : L("点击查看", "View");
    }

    private void Paint()
    {
        Element.Background = Palette.CardSurfaceBrush(_palette, !_hanging && _selected);
        Element.BorderThickness = new Thickness(_selected ? _palette.SelectionBorderWidth : 1);
        if (_hanging)
        {
            Element.BorderBrush = Palette.Brush(_selected ? _palette.Accent : Palette.Alpha(_tint, 0.55));
            return;
        }
        Element.BorderBrush = Palette.Brush(_selected ? _palette.Accent : Palette.Alpha(_tint, _hover ? 0.8 : 0.5));
        _bar.Fill = _selected ? AccentGradient(_palette) : Palette.Brush(_tint, 0.55 * (_hover ? 1 : 0.64));
        _bar.RenderTransformOrigin = new Windows.Foundation.Point(0.5, 0.5);
        _bar.RenderTransform = new ScaleTransform { ScaleY = _selected ? 1 : 0.78 };
    }

    private Grid Header(ClipboardGroup group)
    {
        var header = new Grid { ColumnSpacing = 6 };
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var dot = new Ellipse { Width = 9, Height = 9, Fill = Palette.Brush(_tint), VerticalAlignment = VerticalAlignment.Center };
        var name = Label(group.Name, 12, _palette.TextPrimary, FontWeights.SemiBold);
        name.VerticalAlignment = VerticalAlignment.Center;
        var icon = Glyph(Icons.Folder, 10, Palette.Alpha(_tint, 0.8));
        icon.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(name, 1);
        Grid.SetColumn(icon, 2);
        header.Children.Add(dot);
        header.Children.Add(name);
        header.Children.Add(icon);
        return header;
    }

    private FrameworkElement Mosaic(IReadOnlyList<ClipboardRecord> previewRecords, Func<ClipboardRecord, string?> resolveImagePath)
    {
        var records = previewRecords.Take(ClipboardGroupSummary.PreviewLimit).ToList();
        if (records.Count == 0)
        {
            var empty = new StackPanel { Spacing = 6, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
            var icon = Glyph(Icons.Folder, 20, _palette.TextDim);
            icon.HorizontalAlignment = HorizontalAlignment.Center;
            var label = Label(L("空收藏夹", "Empty Folder"), 11, _palette.TextMuted, FontWeights.Medium);
            label.HorizontalAlignment = HorizontalAlignment.Center;
            empty.Children.Add(icon);
            empty.Children.Add(label);
            return empty;
        }

        var tileHeight = records.Count <= 2 ? 72.0 : 42.0;
        var grid = new Grid { ColumnSpacing = 4, RowSpacing = 4, VerticalAlignment = VerticalAlignment.Top };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(tileHeight) });
        if (records.Count > 2) grid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(tileHeight) });

        for (var i = 0; i < records.Count; i++)
        {
            var tile = MosaicTile(records[i], resolveImagePath);
            Grid.SetColumn(tile, i % 2);
            Grid.SetRow(tile, i / 2);
            grid.Children.Add(tile);
        }
        return grid;
    }

    private Border MosaicTile(ClipboardRecord record, Func<ClipboardRecord, string?> resolveImagePath)
    {
        UIElement child;
        switch (record.Kind)
        {
            case ClipboardKind.Image:
                var path = resolveImagePath(record);
                if (path is not null && File.Exists(path))
                {
                    var bitmap = ImageRendering.FromFile(path, (int)Math.Ceiling(80 * _scale));
                    child = new Image { Source = bitmap, Stretch = Stretch.UniformToFill };
                }
                else
                {
                    child = Glyph(Icons.Image, 12, _palette.TextDim);
                }
                break;
            case ClipboardKind.Link:
                var linkStack = new StackPanel { Spacing = 2, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Padding = new Thickness(4, 0, 4, 0) };
                var globe = Glyph(Icons.Globe, 10, _palette.AccentSecondary);
                globe.HorizontalAlignment = HorizontalAlignment.Center;
                var host = Label(RecordLabels.LinkHost(record) ?? record.Preview, 10, _palette.TextMuted, FontWeights.Medium);
                host.HorizontalAlignment = HorizontalAlignment.Center;
                linkStack.Children.Add(globe);
                linkStack.Children.Add(host);
                child = linkStack;
                break;
            case ClipboardKind.File:
                var fileStack = new StackPanel { Spacing = 2, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Padding = new Thickness(4, 0, 4, 0) };
                var fileIcon = Glyph(Icons.Folder, 11, _palette.TextDim);
                fileIcon.HorizontalAlignment = HorizontalAlignment.Center;
                var first = record.FilePaths.FirstOrDefault() ?? record.Preview;
                var name = Label(System.IO.Path.GetFileName(first.TrimEnd('\\')), 10, _palette.TextMuted, FontWeights.Medium);
                name.HorizontalAlignment = HorizontalAlignment.Center;
                fileStack.Children.Add(fileIcon);
                fileStack.Children.Add(name);
                child = fileStack;
                break;
            default:
                var text = Label(record.Preview, 10, _palette.TextPrimary);
                text.TextWrapping = TextWrapping.Wrap;
                text.MaxLines = 3;
                text.Padding = new Thickness(4);
                text.VerticalAlignment = VerticalAlignment.Top;
                child = text;
                break;
        }
        return new Border
        {
            CornerRadius = new CornerRadius(Math.Min(5, _palette.ControlCorner)),
            Background = Palette.Brush(_palette.BgHighlight),
            Child = child,
        };
    }

    private (Grid Footer, TextBlock Age, TextBlock Status) Footer(ClipboardGroupSummary summary, DateTimeOffset now)
    {
        var footer = new Grid { ColumnSpacing = 6 };
        footer.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        footer.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        footer.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var count = Label(L($"{summary.MemberCount} 条", summary.MemberCount == 1 ? "1 item" : $"{summary.MemberCount} items"), 10, _palette.TextMuted, FontWeights.Medium);
        var age = Label(TimeLabel.Format(summary.Group.UpdatedAt, now), 10, _palette.TextDim, FontWeights.Medium);
        var action = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 3, VerticalAlignment = VerticalAlignment.Center };
        var gridIcon = Glyph(Icons.Grid, 10, _tint);
        gridIcon.VerticalAlignment = VerticalAlignment.Center;
        var status = Label(L("点击查看", "View"), 10, _tint, FontWeights.Medium);
        status.VerticalAlignment = VerticalAlignment.Center;
        action.Children.Add(gridIcon);
        action.Children.Add(status);

        Grid.SetColumn(age, 1);
        Grid.SetColumn(action, 2);
        footer.Children.Add(count);
        footer.Children.Add(age);
        footer.Children.Add(action);
        return (footer, age, status);
    }
}
