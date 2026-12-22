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
using Windows.UI.Text;
using static PastePlus.App.Views.PanelControls;
using Path = System.IO.Path;

namespace PastePlus.App.Views;

/// <summary>
/// 历史面板里的待办卡片（176×176 正方形），兼容标准卡片栏与晾衣架悬挂外观。
/// </summary>
internal sealed class TodoCard : IPanelCard
{
    private const string IncompleteGlyph = "\uEA3A";

    private readonly Palette _palette;
    private readonly Rectangle _bar;
    private readonly TextBlock _age;
    private readonly bool _hanging;
    private bool _selected;
    private bool _hover;

    public TodoCard(TodoRecord todo, DateTimeOffset now, Palette palette, bool hanging = false)
    {
        Todo = todo;
        _palette = palette;
        _hanging = hanging;

        var tint = palette.Success;
        var content = new Grid { Padding = new Thickness(12, hanging ? 10 + ClotheslineLayout.PegClearance - 9 : 10, 12, 10) };
        content.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        content.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        content.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

        var header = new Grid { ColumnSpacing = 6 };
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var category = Label(TodoRecord.DisplayCategory(todo.Category), 11, tint, FontWeights.SemiBold);
        category.VerticalAlignment = VerticalAlignment.Center;
        _age = Label(TimeLabel.Format(todo.Created, now), 10, palette.TextMuted, FontWeights.Medium);
        _age.VerticalAlignment = VerticalAlignment.Center;
        var check = new Border
        {
            Width = 16,
            Height = 16,
            VerticalAlignment = VerticalAlignment.Center,
            Child = Glyph(todo.Completed ? Icons.Check : IncompleteGlyph, 12, todo.Completed ? tint : palette.TextMuted),
        };
        Grid.SetColumn(_age, 1);
        Grid.SetColumn(check, 2);
        header.Children.Add(category);
        header.Children.Add(_age);
        header.Children.Add(check);

        var body = new StackPanel { Spacing = 4, Margin = new Thickness(0, 6, 0, 6) };
        var title = new TextBlock
        {
            Text = todo.Title,
            FontSize = 13,
            FontWeight = FontWeights.SemiBold,
            Foreground = Palette.Brush(todo.Completed ? palette.TextDim : palette.TextPrimary),
            TextWrapping = TextWrapping.Wrap,
            TextTrimming = TextTrimming.CharacterEllipsis,
            MaxLines = string.IsNullOrWhiteSpace(todo.Detail) ? 4 : 2,
        };
        if (todo.Completed) title.TextDecorations = TextDecorations.Strikethrough;
        body.Children.Add(title);

        if (!string.IsNullOrWhiteSpace(todo.Detail))
        {
            body.Children.Add(new TextBlock
            {
                Text = todo.Detail.Trim(),
                FontSize = 11.5,
                Foreground = Palette.Brush(todo.Completed ? palette.TextDim : palette.TextMuted),
                TextWrapping = TextWrapping.Wrap,
                TextTrimming = TextTrimming.CharacterEllipsis,
                MaxLines = 3,
            });
        }

        var footer = new Grid { ColumnSpacing = 6 };
        footer.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        footer.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var footerLabel = Label(L("待办", "Todo"), 10, palette.TextMuted, FontWeights.Medium);
        footer.Children.Add(footerLabel);

        if (todo.Due is { } due)
        {
            var (dueText, dueColor) = FormatDueStatus(due, todo.Completed, now, palette);
            var dueLabel = Label(dueText, 10, dueColor, FontWeights.SemiBold);
            Grid.SetColumn(dueLabel, 1);
            footer.Children.Add(dueLabel);
        }

        Grid.SetRow(body, 1);
        Grid.SetRow(footer, 2);
        content.Children.Add(header);
        content.Children.Add(body);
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

        Element = new Border
        {
            Width = HistoryCard.Size,
            Height = HistoryCard.Size,
            CornerRadius = new CornerRadius(hanging ? palette.HangingCardCorner : palette.CardCorner),
            Child = layout,
        };
        AutomationProperties.SetName(Element, todo.Title);
        if (!hanging)
        {
            Element.PointerEntered += (_, _) => { _hover = true; Paint(); };
            Element.PointerExited += (_, _) => { _hover = false; Paint(); };
        }
        Paint();
    }

    public Guid Id => Todo.Id;
    public TodoRecord Todo { get; }
    public Border Element { get; }
    public long LastUsed { get; set; }
    public Color Tint => _palette.Success;

    public void RefreshTime(DateTimeOffset now)
    {
        var text = TimeLabel.Format(Todo.Created, now);
        if (_age.Text != text) _age.Text = text;
    }

    public void SetSelected(bool selected)
    {
        _selected = selected;
        Paint();
    }

    private void Paint()
    {
        Element.BorderThickness = new Thickness(_selected ? _palette.SelectionBorderWidth : 1);
        if (_hanging)
        {
            Element.Background = Palette.CardSurfaceBrush(_palette, selected: false);
            Element.BorderBrush = _selected
                ? Palette.Brush(_palette.Accent)
                : Palette.CardBorderBrush(_palette, selected: false, hover: false);
            return;
        }
        Element.Background = Palette.CardSurfaceBrush(_palette, _selected);
        Element.BorderBrush = Palette.CardBorderBrush(_palette, _selected, _hover);
        _bar.Fill = _selected
            ? AccentGradient(_palette)
            : Palette.Brush(Tint, 0.55 * (_hover ? 1 : 0.64));
        _bar.RenderTransformOrigin = new Windows.Foundation.Point(0.5, 0.5);
        _bar.RenderTransform = new ScaleTransform { ScaleY = _selected ? 1 : 0.78 };
    }

    private static (string Text, Color Color) FormatDueStatus(DateTimeOffset due, bool completed, DateTimeOffset now, Palette palette)
    {
        var dueDate = due.LocalDateTime.Date;
        var today = now.LocalDateTime.Date;
        if (completed) return (dueDate.ToString("MM/dd"), palette.TextDim);
        if (dueDate < today) return (L("已逾期", "Overdue"), palette.Danger);
        if (dueDate == today) return (L("今天", "Today"), palette.Warning);
        return (dueDate.ToString("MM/dd"), palette.TextMuted);
    }
}

/// <summary>
/// 历史面板里的二维码卡片（176×176 正方形），兼容标准卡片栏与晾衣架悬挂外观。
/// </summary>
internal sealed class QrCard : IPanelCard
{
    private const double ThumbnailSize = 72;

    private readonly Palette _palette;
    private readonly Rectangle _bar;
    private readonly TextBlock _age;
    private readonly bool _hanging;
    private bool _selected;
    private bool _hover;

    public static string ResolveImageFilePath(QrRecord qr) =>
        Path.Combine(AppPaths.Default.Root, "QRCodes", Path.GetFileName(qr.ImagePath));

    public QrCard(
        QrRecord qr,
        string imageFilePath,
        bool hasImage,
        DateTimeOffset now,
        Palette palette,
        bool hanging = false,
        double scale = 1)
    {
        Qr = qr;
        _palette = palette;
        _hanging = hanging;
        var effectiveScale = Math.Max(1, scale);
        ImageFilePath = imageFilePath;

        var tint = palette.QrTint;
        var content = new Grid { Padding = new Thickness(12, hanging ? 10 + ClotheslineLayout.PegClearance - 9 : 10, 12, 10) };
        content.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        content.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        content.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

        var header = new Grid { ColumnSpacing = 6 };
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var kind = Label(L("二维码", "QR"), 11, tint, FontWeights.SemiBold);
        kind.VerticalAlignment = VerticalAlignment.Center;
        _age = Label(TimeLabel.Format(qr.Created, now), 10, palette.TextMuted, FontWeights.Medium);
        _age.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(_age, 1);
        header.Children.Add(kind);
        header.Children.Add(_age);

        var body = new StackPanel { Spacing = 6, Margin = new Thickness(0, 4, 0, 4), VerticalAlignment = VerticalAlignment.Center };
        UIElement qrVisual;
        if (hasImage)
        {
            var bitmap = ImageRendering.FromFile(ImageFilePath, (int)Math.Ceiling(ThumbnailSize * effectiveScale));
            qrVisual = new Image { Source = bitmap, Width = ThumbnailSize, Height = ThumbnailSize, Stretch = Stretch.Uniform };
        }
        else
        {
            qrVisual = new Border
            {
                Width = ThumbnailSize,
                Height = ThumbnailSize,
                Child = Glyph(Icons.Image, 20, palette.TextDim),
            };
        }
        var qrFrame = new Border
        {
            Padding = new Thickness(4),
            HorizontalAlignment = HorizontalAlignment.Center,
            CornerRadius = new CornerRadius(Math.Min(6, palette.ControlCorner)),
            Background = Palette.Brush(Color.FromArgb(0xFF, 0xFF, 0xFF, 0xFF)),
            Child = qrVisual,
        };
        body.Children.Add(qrFrame);

        body.Children.Add(new TextBlock
        {
            Text = qr.Content,
            FontSize = 11.5,
            Foreground = Palette.Brush(palette.TextPrimary),
            TextWrapping = TextWrapping.Wrap,
            TextTrimming = TextTrimming.CharacterEllipsis,
            MaxLines = 2,
        });

        var footer = Label(L("二维码", "QR"), 10, palette.TextMuted, FontWeights.Medium);

        Grid.SetRow(body, 1);
        Grid.SetRow(footer, 2);
        content.Children.Add(header);
        content.Children.Add(body);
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

        Element = new Border
        {
            Width = HistoryCard.Size,
            Height = HistoryCard.Size,
            CornerRadius = new CornerRadius(hanging ? palette.HangingCardCorner : palette.CardCorner),
            Child = layout,
        };
        AutomationProperties.SetName(Element, qr.Content);
        if (!hanging)
        {
            Element.PointerEntered += (_, _) => { _hover = true; Paint(); };
            Element.PointerExited += (_, _) => { _hover = false; Paint(); };
        }
        Paint();
    }

    public Guid Id => Qr.Id;
    public QrRecord Qr { get; }
    public string ImageFilePath { get; }
    public Border Element { get; }
    public long LastUsed { get; set; }
    public Color Tint => _palette.QrTint;

    public void RefreshTime(DateTimeOffset now)
    {
        var text = TimeLabel.Format(Qr.Created, now);
        if (_age.Text != text) _age.Text = text;
    }

    public void SetSelected(bool selected)
    {
        _selected = selected;
        Paint();
    }

    private void Paint()
    {
        Element.BorderThickness = new Thickness(_selected ? _palette.SelectionBorderWidth : 1);
        if (_hanging)
        {
            Element.Background = Palette.CardSurfaceBrush(_palette, selected: false);
            Element.BorderBrush = _selected
                ? Palette.Brush(_palette.Accent)
                : Palette.CardBorderBrush(_palette, selected: false, hover: false);
            return;
        }
        Element.Background = Palette.CardSurfaceBrush(_palette, _selected);
        Element.BorderBrush = Palette.CardBorderBrush(_palette, _selected, _hover);
        _bar.Fill = _selected
            ? AccentGradient(_palette)
            : Palette.Brush(Tint, 0.55 * (_hover ? 1 : 0.64));
        _bar.RenderTransformOrigin = new Windows.Foundation.Point(0.5, 0.5);
        _bar.RenderTransform = new ScaleTransform { ScaleY = _selected ? 1 : 0.78 };
    }
}
