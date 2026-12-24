using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using PastePlus.Core.Models;
using PastePlus.Core.Presentation;
using PastePlus.Core.Services;
using Windows.Foundation;
using static PastePlus.App.Views.PanelControls;
using Path = Microsoft.UI.Xaml.Shapes.Path;

namespace PastePlus.App.Views;

/// <summary>
/// 还没传完的内容在历史面板里的样子（mac IncomingCardContent）：一把锁、一圈进度，不能选中、粘贴或拖走。
/// 传完后原地换成真正的卡片。
/// </summary>
internal sealed class IncomingCard : IPanelCard
{
    private readonly TransferRing _ring;
    private readonly TextBlock _title;
    private readonly TextBlock _age;
    private readonly TextBlock _amount;
    private readonly TextBlock _outlook;

    public IncomingCard(IncomingTransfer transfer, DateTimeOffset now, Palette palette, bool hanging)
    {
        Transfer = transfer;
        var item = transfer.Item;

        _title = Label("", 12, palette.TextMuted, FontWeights.SemiBold);
        _age = Label("", 10, palette.TextDim, FontWeights.Medium);
        _age.VerticalAlignment = VerticalAlignment.Center;
        var badge = new Border { Width = 16, Height = 16, VerticalAlignment = VerticalAlignment.Center, Child = Glyph(Icons.Lock, 10, palette.TextMuted) };
        var header = new Grid { ColumnSpacing = 8 };
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Grid.SetColumn(_age, 1);
        Grid.SetColumn(badge, 2);
        header.Children.Add(_title);
        header.Children.Add(_age);
        header.Children.Add(badge);

        _ring = new TransferRing(palette, 40);
        var name = Centered(item.Title, 11, palette.TextPrimary);
        _amount = Centered("", 10, palette.TextMuted);
        _outlook = Centered("", 10, palette.TextMuted);
        var body = new StackPanel
        {
            Spacing = 4, VerticalAlignment = VerticalAlignment.Center,
            Children = { _ring.Element, name, new StackPanel { Children = { _amount, _outlook } } },
        };

        var device = Glyph(Icons.Desktop, 10, palette.TextDim);
        var source = Label(item.Source, 10, palette.TextDim, FontWeights.Medium);
        var footer = new Grid { ColumnSpacing = 4 };
        footer.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        footer.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        Grid.SetColumn(source, 1);
        footer.Children.Add(device);
        footer.Children.Add(source);

        // 悬挂时夹子压在卡片顶部，内容从夹子下沿开始。
        var content = new Grid { Padding = new Thickness(12, hanging ? 10 + ClotheslineLayout.PegClearance - 9 : 10, 12, 10) };
        content.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        content.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        content.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        Grid.SetRow(body, 1);
        Grid.SetRow(footer, 2);
        content.Children.Add(header);
        content.Children.Add(body);
        content.Children.Add(footer);

        // 左侧竖条和普通卡片的未选中状态一样，只是没有类型色。
        var barRadius = palette.CardCorner > 0 ? palette.AccentBarWidth / 2.0 : 0;
        var bar = new Rectangle
        {
            Width = palette.AccentBarWidth, RadiusX = barRadius, RadiusY = barRadius, Margin = new Thickness(0, 10, 0, 10),
            Fill = Palette.Brush(palette.TextDim, 0.55 * 0.64), Visibility = hanging ? Visibility.Collapsed : Visibility.Visible,
            RenderTransformOrigin = new Point(0.5, 0.5), RenderTransform = new ScaleTransform { ScaleY = 0.78 },
        };
        var layout = new Grid();
        layout.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        layout.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        Grid.SetColumn(content, 1);
        layout.Children.Add(bar);
        layout.Children.Add(content);

        Element = new Border
        {
            Width = HistoryCard.Size,
            Height = HistoryCard.Size,
            CornerRadius = new CornerRadius(hanging ? palette.HangingCardCorner : palette.CardCorner),
            Background = Palette.CardSurfaceBrush(palette, selected: false),
            BorderBrush = Palette.CardBorderBrush(palette, selected: false, hover: false),
            BorderThickness = new Thickness(1),
            Child = layout,
        };
        AutomationProperties.SetName(Element, L($"正在接收，{item.Title}，来自 {item.Source}", $"Receiving {item.Title} from {item.Source}"));
        RefreshTime(now);

        static TextBlock Centered(string text, double size, Windows.UI.Color color)
        {
            var label = Label(text, size, color, FontWeights.Medium);
            label.HorizontalAlignment = HorizontalAlignment.Center;
            return label;
        }
    }

    public IncomingTransfer Transfer { get; }
    public Guid Id => Transfer.Item.Id;
    public Border Element { get; }
    public long LastUsed { get; set; }

    /// <summary>选择会跳过没传完的卡片。</summary>
    public void SetSelected(bool selected) { }

    /// <summary>面板收起时进度不更新，重新打开后一起补上。</summary>
    public void RefreshTime(DateTimeOffset now)
    {
        _age.Text = TimeLabel.Format(Transfer.Item.StartedAt, now);
        Refresh();
    }

    /// <summary>更新进度。一秒可能有好几次，只改数字，不重建卡片。</summary>
    public void Refresh()
    {
        var outlook = SyncHud.Outlook(Transfer.Status);
        _title.Text = Transfer.Title;
        _ring.Show(Transfer);
        _amount.Text = SyncHud.Amount(Transfer.Status);
        _outlook.Text = outlook ?? "";
        _outlook.Visibility = outlook is null ? Visibility.Collapsed : Visibility.Visible;
    }
}

/// <summary>托盘窗口里还没传完的内容：列表里是一行（mac IncomingHistoryRow），图片分类里是一格（mac IncomingHistoryTile）。</summary>
internal sealed class IncomingTrayItem
{
    private readonly IncomingTransfer _transfer;
    private readonly Action _refresh;
    private readonly ToolTip _tip = new();

    private IncomingTrayItem(IncomingTransfer transfer, Border element, Action refresh)
    {
        _transfer = transfer;
        _refresh = refresh;
        Element = element;
        ToolTipService.SetToolTip(element, _tip);
        Refresh();
    }

    public Border Element { get; }

    public void Refresh()
    {
        _refresh();
        var text = string.Join('\n', new[]
        {
            $"{_transfer.Title} {_transfer.Item.Title}", _transfer.Item.Source, SyncHud.Amount(_transfer.Status), SyncHud.Outlook(_transfer.Status),
        }.OfType<string>());
        _tip.Content = text;
        AutomationProperties.SetName(Element, text);
    }

    public static IncomingTrayItem Row(IncomingTransfer transfer, Palette palette)
    {
        var item = transfer.Item;
        var kind = Glyph(item.Kind switch
        {
            ClipboardKind.Image => Icons.Image,
            ClipboardKind.File => Icons.Document,
            _ => Icons.Text,
        }, 13, palette.TextDim);
        var texts = new StackPanel
        {
            Spacing = 4, VerticalAlignment = VerticalAlignment.Center,
            Children = { Label(item.Title, 13, palette.TextMuted), Label(item.Source, 10, palette.TextMuted) },
        };
        var state = Label("", 10, palette.TextMuted, FontWeights.Medium);
        var row = new Grid { ColumnSpacing = 8, Padding = new Thickness(10) };
        FrameworkElement[] cells = [kind, texts, state, Glyph(Icons.Lock, 10, palette.TextDim)];
        for (var column = 0; column < cells.Length; column++)
        {
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = cells[column] == texts ? new GridLength(1, GridUnitType.Star) : GridLength.Auto });
            cells[column].VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(cells[column], column);
            row.Children.Add(cells[column]);
        }

        // 贴着底边的一条进度：两列按比例分宽度。
        var done = new ColumnDefinition();
        var left = new ColumnDefinition();
        var progress = new Grid
        {
            Height = 2, VerticalAlignment = VerticalAlignment.Bottom, Background = Palette.Brush(palette.TextMuted, 0.2), ColumnDefinitions = { done, left },
            Children = { new Border { Background = Palette.Brush(palette.Accent) } },
        };
        return new IncomingTrayItem(transfer, Surface(new Grid { Children = { row, progress } }, palette, palette.ControlCorner), () =>
        {
            var fraction = SyncHud.Fraction(transfer.Status);
            done.Width = new GridLength(fraction, GridUnitType.Star);
            left.Width = new GridLength(1 - fraction, GridUnitType.Star);
            state.Text = $"{transfer.Title} {transfer.Percent}";
        });
    }

    /// <param name="side">不含描边的边长，和旁边的图片卡片一样大。</param>
    public static IncomingTrayItem Tile(IncomingTransfer transfer, Palette palette, double side)
    {
        var ring = new TransferRing(palette, 44);
        ring.Element.VerticalAlignment = VerticalAlignment.Center;
        var badge = Glyph(Icons.Lock, 10, palette.TextDim);
        badge.HorizontalAlignment = HorizontalAlignment.Right;
        badge.VerticalAlignment = VerticalAlignment.Top;
        badge.Margin = new Thickness(0, 8, 8, 0);
        var content = new Grid { Width = side, Height = side, Children = { ring.Element, badge } };
        return new IncomingTrayItem(transfer, Surface(content, palette, palette.CardCorner), () => ring.Show(transfer));
    }

    /// <summary>和托盘里其他条目同样的底色和描边。</summary>
    private static Border Surface(UIElement content, Palette palette, double corner) => new()
    {
        CornerRadius = new CornerRadius(corner),
        Background = Palette.Brush(palette.BgHighlight),
        BorderBrush = Palette.CardBorderBrush(palette, selected: false, hover: false),
        BorderThickness = new Thickness(1),
        Child = content,
    };
}

/// <summary>中间写着百分比的一圈进度。</summary>
internal sealed class TransferRing
{
    private const double Thickness = 3;

    private readonly double _center;
    private readonly double _radius;
    private readonly ArcSegment _arc;
    private readonly Path _done;
    private readonly TextBlock _percent;

    public TransferRing(Palette palette, double side)
    {
        _center = side / 2;
        _radius = (side - Thickness) / 2;
        _arc = new ArcSegment { Size = new Size(_radius, _radius), SweepDirection = SweepDirection.Clockwise };
        var figure = new PathFigure { StartPoint = new Point(_center, _center - _radius), IsClosed = false };
        figure.Segments.Add(_arc);
        var geometry = new PathGeometry();
        geometry.Figures.Add(figure);
        _done = new Path
        {
            Data = geometry, Stroke = Palette.Brush(palette.Accent), StrokeThickness = Thickness,
            StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round,
        };
        _percent = Label("", side * 0.26, palette.TextPrimary, FontWeights.SemiBold);
        _percent.HorizontalAlignment = HorizontalAlignment.Center;
        _percent.VerticalAlignment = VerticalAlignment.Center;
        Element = new Grid
        {
            Width = side, Height = side, HorizontalAlignment = HorizontalAlignment.Center,
            Children = { new Ellipse { Stroke = Palette.Brush(palette.TextMuted, 0.2), StrokeThickness = Thickness }, _done, _percent },
        };
    }

    public Grid Element { get; }

    public void Show(IncomingTransfer transfer)
    {
        // 首尾重合的弧线画不出来，所以最多画到差一点点满。
        var fraction = Math.Min(SyncHud.Fraction(transfer.Status), 0.9999);
        var angle = fraction * 2 * Math.PI;
        _arc.IsLargeArc = fraction > 0.5;
        _arc.Point = new Point(_center + _radius * Math.Sin(angle), _center - _radius * Math.Cos(angle));
        _done.Visibility = fraction > 0 ? Visibility.Visible : Visibility.Collapsed;
        _done.Opacity = transfer.IsWaiting ? 0.4 : 1;
        _percent.Text = transfer.Percent;
    }
}
