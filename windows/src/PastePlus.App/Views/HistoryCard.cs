using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;
using PastePlus.Core.Models;
using PastePlus.Core.Presentation;
using PastePlus.Core.Services;
using Windows.UI;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

internal interface IPanelCard
{
    Guid Id { get; }
    Border Element { get; }
    long LastUsed { get; set; }
    void SetSelected(bool selected);
    void RefreshTime(DateTimeOffset now);
}

/// <summary>
/// 历史面板里的一张卡片，对应 mac 版 HistoryCard + HistoryCardContent：
/// 左侧强调竖条；上方类型、时间、类型图标；中间预览；下方来源和字符数。
/// 文本只是一个颜色值（如 #FF8644）时，整张卡片用这个颜色填充。
/// 晾衣架形态用“悬挂”外观（mac 版 ClotheslineHangingCard）：没有强调竖条，圆角 10，
/// 顶部留出夹子的位置，选中只改描边，悬停不改颜色（由外层摆正、放大）。
/// </summary>
internal sealed class HistoryCard : IPanelCard
{
    /// <summary>与 mac 晾衣架卡片相同的 176×176 正方形。</summary>
    public const double Size = 176;

    /// <summary>预览区宽度：卡片宽减去左侧竖条和左右内边距。</summary>
    private const double PreviewWidth = Size - 24;

    /// <summary>文件缩略图的边长（逻辑像素），按屏幕缩放取实际像素。</summary>
    private const double ThumbnailSide = 96;

    private readonly Palette _palette;
    private readonly ColorValue? _color;
    private readonly Rectangle _bar;
    private readonly Color _ink;
    private readonly bool _hanging;
    private readonly double _scale;
    private TextBlock _age = null!;
    private TextBlock _title = null!;
    private readonly SourceBadge _source;
    private readonly SyncController? _sync;
    private readonly Grid _surface;
    private OutgoingBadge? _outgoing;
    private TextBlock? _fileSize;
    private Image? _fileImage;
    private FileRecordSummary? _fileSummary;
    private readonly Border _stripeHost;
    private readonly Border _checkHost;
    private int[] _groupColors = [];
    private bool? _checked;
    private bool _selected;
    private bool _hover;

    /// <param name="scale">面板所在屏幕的缩放比例，图片按卡片实际像素解码。</param>
    public HistoryCard(ClipboardRecord record, string? imagePath, DateTimeOffset now, Palette palette, SyncController? sync, bool hanging = false, double scale = 1)
    {
        Record = record;
        _palette = palette;
        _sync = sync;
        _hanging = hanging;
        _scale = Math.Max(1, scale);
        _color = RecordLabels.ColorOf(record);
        // 颜色卡片上的文字按底色深浅选黑或白，其他卡片用主题文字色。
        _ink = _color is { } c ? (c.PrefersDarkForeground ? Color.FromArgb(224, 0, 0, 0) : Color.FromArgb(242, 255, 255, 255)) : palette.TextPrimary;
        var muted = _color is null ? palette.TextMuted : Palette.Alpha(_ink, 0.72);
        var tint = _color is null ? palette.KindTint(record.Kind) : Palette.Alpha(_ink, 0.75);

        // 悬挂时夹子压在卡片顶部，内容从夹子下沿开始。
        var content = new Grid { Padding = new Thickness(12, hanging ? 10 + ClotheslineLayout.PegClearance - 9 : 10, 12, 10) };
        content.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        content.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        content.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var header = Header(record, now, tint, muted);
        var preview = Preview(record, imagePath);
        preview.Margin = new Thickness(0, 6, 0, 8);
        _source = new SourceBadge(record.Source, sync, muted, FontWeights.Medium);
        var footer = Footer(record, muted);
        Grid.SetRow(preview, 1);
        Grid.SetRow(footer, 2);
        content.Children.Add(header);
        content.Children.Add(preview);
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
        _stripeHost = new Border
        {
            VerticalAlignment = VerticalAlignment.Top,
            Margin = new Thickness(hanging ? 10 : 12, 3, hanging ? 10 : 12, 0),
            IsHitTestVisible = false,
            Visibility = Visibility.Collapsed,
        };
        _checkHost = new Border
        {
            HorizontalAlignment = HorizontalAlignment.Right,
            VerticalAlignment = VerticalAlignment.Top,
            Margin = new Thickness(0, 8, 8, 0),
            IsHitTestVisible = false,
            Visibility = Visibility.Collapsed,
        };
        var surface = _surface = new Grid();
        surface.Children.Add(layout);
        surface.Children.Add(_stripeHost);
        surface.Children.Add(_checkHost);
        Element = new Border { Width = Size, Height = Size, CornerRadius = new CornerRadius(hanging ? palette.HangingCardCorner : palette.CardCorner), Child = surface };
        var previewName = string.IsNullOrWhiteSpace(record.Preview)
            ? RecordLabels.KindTitle(record)
            : (record.Preview.Length > 120 ? record.Preview[..120] : record.Preview);
        AutomationProperties.SetName(Element, previewName);
        if (!hanging)
        {
            Element.PointerEntered += (_, _) => { _hover = true; Paint(); };
            Element.PointerExited += (_, _) => { _hover = false; Paint(); };
        }
        Paint();
        RefreshOutgoing();
    }

    public Guid Id => Record.Id;

    public ClipboardRecord Record { get; }

    public Border Element { get; }

    /// <summary>面板复用卡片时的最近使用序号，超出缓存上限时先丢最久没用的。</summary>
    public long LastUsed { get; set; }

    /// <summary>卡片被复用时刷新“3 分钟前”这类相对时间，以及来源设备的名字和颜色，不必重建整张卡片。</summary>
    public void RefreshTime(DateTimeOffset now)
    {
        var text = TimeLabel.Format(Record.CreatedAt, now);
        if (_age.Text != text) _age.Text = text;
        _source.Refresh();
        RefreshOutgoing();
    }

    /// <summary>这条内容还在发往别的设备时，右下角显示进度。</summary>
    public void RefreshOutgoing()
    {
        if (_outgoing is null)
        {
            if (!OutgoingBadge.IsNeeded(_sync, Id)) return;
            _outgoing = new OutgoingBadge(_palette, _sync!, Id, isCompact: false);
            _outgoing.Element.Margin = new Thickness(6);
            _surface.Children.Add(_outgoing.Element);
        }
        _outgoing.Refresh();
    }

    /// <summary>更新卡片顶部的收藏夹色带（缓存复用时直接刷新，不必重建卡片）。</summary>
    public void SetGroupColors(IReadOnlyList<int> colorIndexes)
    {
        if (_groupColors.AsSpan().SequenceEqual(colorIndexes as int[] ?? [.. colorIndexes])) return;
        _groupColors = [.. colorIndexes];
        if (_groupColors.Length == 0)
        {
            _stripeHost.Child = null;
            _stripeHost.Visibility = Visibility.Collapsed;
            return;
        }
        _stripeHost.Child = BuildGroupStripe(_groupColors, _palette);
        _stripeHost.Visibility = Visibility.Visible;
    }

    /// <summary>多选模式下显示右上角勾选圆圈；非多选传 null 隐藏。</summary>
    public void SetCheckState(bool? isChecked)
    {
        if (_checked == isChecked) return;
        _checked = isChecked;
        if (isChecked is { } value)
        {
            _checkHost.Child = BuildMultiSelectBadge(value, _palette);
            _checkHost.Visibility = Visibility.Visible;
        }
        else
        {
            _checkHost.Child = null;
            _checkHost.Visibility = Visibility.Collapsed;
        }
        Paint();
    }

    /// <summary>卡片底色，晾衣架的阴影底板用同一个颜色。</summary>
    public Color Fill => _color is { } c ? Color.FromArgb(0xFF, c.R, c.G, c.B) : _palette.BgElevated;

    public void SetSelected(bool selected)
    {
        _selected = selected;
        Paint();
    }

    private void Paint()
    {
        var highlighted = _selected || _checked == true;
        Element.BorderThickness = new Thickness(highlighted ? _palette.SelectionBorderWidth : 1);
        if (_hanging)
        {
            if (_color is null)
            {
                Element.Background = Palette.CardSurfaceBrush(_palette, selected: false);
                Element.BorderBrush = highlighted ? Palette.Brush(_palette.Accent) : Palette.CardBorderBrush(_palette, selected: false, hover: false);
            }
            else
            {
                Element.Background = Palette.Brush(Fill);
                Element.BorderBrush = Palette.Brush(highlighted ? _palette.Accent : Palette.Alpha(_ink, 0.28));
            }
            return;
        }
        if (_color is { } c)
        {
            var fill = Color.FromArgb(0xFF, c.R, c.G, c.B);
            Element.Background = Palette.Brush(highlighted ? Blend(fill, _palette.Accent, 0.12) : fill);
            Element.BorderBrush = Palette.Brush(highlighted ? _palette.Accent : Palette.Alpha(_ink, _hover ? 0.55 : 0.28));
        }
        else
        {
            Element.Background = Palette.CardSurfaceBrush(_palette, highlighted);
            Element.BorderBrush = Palette.CardBorderBrush(_palette, highlighted, _hover);
        }

        _bar.Fill = highlighted
            ? AccentGradient(_palette)
            : Palette.Brush(_color is not null ? Palette.Alpha(_ink, 0.75 * 0.55) : Palette.Alpha(_palette.KindTint(Record.Kind), 0.55 * (_hover ? 1 : 0.64)));
        // 未选中时竖条缩短到 78%，选中后撑满。
        _bar.RenderTransformOrigin = new Windows.Foundation.Point(0.5, 0.5);
        _bar.RenderTransform = new ScaleTransform { ScaleY = highlighted ? 1 : 0.78 };
    }

    private Grid Header(ClipboardRecord record, DateTimeOffset now, Color tint, Color muted)
    {
        var header = new Grid { ColumnSpacing = 8 };
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var title = _title = Label(RecordLabels.KindTitle(record), 12, _color is null ? tint : _ink, FontWeights.SemiBold);
        var age = _age = Label(TimeLabel.Format(record.CreatedAt, now), 10, muted, FontWeights.Medium);
        age.VerticalAlignment = VerticalAlignment.Center;
        FrameworkElement middle = age;
        if (record.Kind == ClipboardKind.File)
        {
            // mac 文件卡片：头部是具体类型（PDF、文件夹）+ 大小 + 时间，后台读完文件信息后填上。
            _fileSize = Label("", 10, muted, FontWeights.Medium);
            _fileSize.VerticalAlignment = VerticalAlignment.Center;
            _fileSize.Visibility = Visibility.Collapsed;
            var line = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5, VerticalAlignment = VerticalAlignment.Center };
            line.Children.Add(_fileSize);
            line.Children.Add(age);
            middle = line;
        }
        else if (_color is null)
        {
            var formatting = ClipboardTextFormattingInfo.For(record);
            if (formatting.BadgeTitle is { } badgeTitle)
            {
                var line = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5, VerticalAlignment = VerticalAlignment.Center };
                line.Children.Add(BuildFormattingBadge(formatting, badgeTitle, _palette));
                line.Children.Add(age);
                middle = line;
            }
        }
        Grid.SetColumn(middle, 1);
        FrameworkElement badge = record.IsFavorite
            ? new Border { Width = 16, Height = 16, Child = Glyph(Icons.Favorite, 12, _color is null ? _palette.Warning : _ink) }
            : _color is null
            ? new Border { Width = 16, Height = 16, Child = Glyph(KindGlyph(record.Kind), 10, _palette.TextDim) }
            : new Border
            {
                Width = 14,
                Height = 14,
                CornerRadius = new CornerRadius(3),
                Background = Palette.Brush(Color.FromArgb(64, 255, 255, 255)),
                BorderBrush = Palette.Brush(_ink, 0.45),
                BorderThickness = new Thickness(1),
            };
        badge.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(badge, 2);
        header.Children.Add(title);
        header.Children.Add(middle);
        header.Children.Add(badge);
        return header;
    }

    /// <summary>
    /// 文件可能在网络共享或已断开的映射盘上，读信息会阻塞数秒：在后台读完再回到界面线程，
    /// 填上具体类型和大小；有文件已不存在时类型名用警示色（mac 同样）。缩略图随后单独加载。
    /// </summary>
    private async Task LoadFileDetailsAsync(string[] files)
    {
        try
        {
            var summary = _fileSummary = await Task.Run(() => FileRecordSummary.For(files, FileRecordSummary.Read));
            _title.Text = summary.TypeTitle;
            if (summary.IsMissing) _title.Foreground = Palette.Brush(_palette.Warning);
            if (summary.SizeText is { } size && _fileSize is not null)
            {
                _fileSize.Text = size;
                _fileSize.Visibility = Visibility.Visible;
            }
            if (!summary.FirstExists || _fileImage is null) return;
            var thumbnail = await PastePlus.Native.Shell.FileThumbnails.GetAsync(files[0], (int)Math.Ceiling(ThumbnailSide * _scale));
            if (thumbnail is null) return;
            _fileImage.Source = await ImageRendering.FromPixelsAsync(thumbnail.Pixels, thumbnail.Width, thumbnail.Height, premultipliedAlpha: true);
            _fileImage.Visibility = Visibility.Visible;
            if (_fileImage.Tag is FrameworkElement placeholder) placeholder.Visibility = Visibility.Collapsed;
        }
        catch (Exception error)
        {
            Core.Diagnostics.Log.Error("读取文件信息失败", error);
        }
    }

    private FrameworkElement Preview(ClipboardRecord record, string? imagePath)
    {
        switch (record.Kind)
        {
            case ClipboardKind.File:
            {
                // 主体是第一个文件的缩略图（图片、视频、PDF 有内容预览，其他是程序图标），下面一行文件名。
                // mac 只放缩略图；Windows 很多文件类型的缩略图只是程序图标，不写名字分不清是哪个文件，所以多一行名字。
                var files = record.FilePaths;
                var placeholder = Glyph(Icons.Folder, 24, _palette.Accent);
                placeholder.HorizontalAlignment = HorizontalAlignment.Left;
                placeholder.VerticalAlignment = VerticalAlignment.Center;
                _fileImage = new Image { Stretch = Stretch.Uniform, HorizontalAlignment = HorizontalAlignment.Left, Visibility = Visibility.Collapsed, Tag = placeholder };
                var picture = new Grid { Children = { placeholder, _fileImage } };
                var name = PreviewText(files.Length switch
                {
                    0 => "",
                    1 => System.IO.Path.GetFileName(files[0].TrimEnd('\\')),
                    _ => L($"{System.IO.Path.GetFileName(files[0].TrimEnd('\\'))} 等 {files.Length} 项", $"{System.IO.Path.GetFileName(files[0].TrimEnd('\\'))} +{files.Length - 1} more"),
                }, 2);
                name.FontSize = 12;
                name.Margin = new Thickness(0, 6, 0, 0);
                var body = new Grid();
                body.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
                body.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
                Grid.SetRow(name, 1);
                body.Children.Add(picture);
                body.Children.Add(name);
                if (files.Length > 0) _ = LoadFileDetailsAsync(files);
                return body;
            }
            case ClipboardKind.Image:
                if (imagePath is null || !File.Exists(imagePath))
                {
                    return Label(L("图片文件不可用", "Image unavailable"), 12, _palette.TextMuted, FontWeights.Medium);
                }
                // 按预览区的实际像素宽度解码（176 宽的卡片去掉竖条和内边距约 152），
                // 大图不会按原尺寸占内存；面板常驻复用卡片，解码一次之后重开不再解码。
                var imageFrame = new Border
                {
                    CornerRadius = new CornerRadius(Math.Min(6, _palette.ControlCorner)),
                    Background = Palette.Brush(_palette.BgHighlight),
                };
                imageFrame.Child = new Image
                {
                    Source = ImageRendering.FromFile(imagePath, (int)Math.Ceiling(PreviewWidth * _scale), onFailed: () =>
                    {
                        var unavailable = Label(L("图片无法显示", "Preview unavailable"), 12, _palette.TextMuted, FontWeights.Medium);
                        unavailable.HorizontalAlignment = HorizontalAlignment.Center;
                        unavailable.VerticalAlignment = VerticalAlignment.Center;
                        imageFrame.Child = unavailable;
                    }),
                    Stretch = Stretch.Uniform,
                };
                return imageFrame;

            case ClipboardKind.Link:
                var link = new StackPanel { Spacing = 6 };
                if (RecordLabels.LinkHost(record) is { } host)
                {
                    var hostRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5 };
                    hostRow.Children.Add(Glyph(Icons.Globe, 10, _palette.AccentSecondary));
                    hostRow.Children.Add(Label(host, 11, _palette.AccentSecondary, FontWeights.SemiBold));
                    link.Children.Add(hostRow);
                }
                link.Children.Add(PreviewText(record.Preview, 4));
                return link;

            default:
                var text = PreviewText(record.Preview, 5);
                if (_color is not null)
                {
                    text.FontFamily = new FontFamily("Cascadia Mono, Consolas");
                    text.FontWeight = FontWeights.SemiBold;
                }
                return text;
        }
    }

    private TextBlock PreviewText(string text, int maxLines) => new()
    {
        Text = text,
        FontSize = 13,
        Foreground = Palette.Brush(_ink),
        TextWrapping = TextWrapping.Wrap,
        TextTrimming = TextTrimming.CharacterEllipsis,
        MaxLines = maxLines,
    };

    private Grid Footer(ClipboardRecord record, Color muted)
    {
        var footer = new Grid { ColumnSpacing = 6 };
        footer.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        footer.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var size = Label(RecordLabels.Size(record), 10, muted, FontWeights.Medium);
        Grid.SetColumn(size, 1);
        footer.Children.Add(_source.Element);
        footer.Children.Add(size);
        return footer;
    }

    internal static Border BuildFormattingBadge(ClipboardTextFormattingInfo formatting, string title, Palette palette)
    {
        var tint = formatting.Kind == ClipboardTextFormattingKind.Markup
            ? palette.Accent
            : palette.KindTint(ClipboardKind.Text);
        var pill = new Border
        {
            CornerRadius = new CornerRadius(999),
            Padding = new Thickness(5, 1, 5, 1),
            Background = Palette.Brush(Palette.Alpha(tint, 0.14)),
            VerticalAlignment = VerticalAlignment.Center,
            Child = Label(title, 9, tint, FontWeights.Medium),
        };
        ToolTipService.SetToolTip(pill, formatting.Tooltip);
        return pill;
    }

    private static string KindGlyph(ClipboardKind kind) => kind switch
    {
        ClipboardKind.File => Icons.Folder,
        ClipboardKind.Link => Icons.Link,
        ClipboardKind.Image => Icons.Image,
        _ => Icons.Text,
    };

    private static Color Blend(Color baseColor, Color overlay, double amount) => Color.FromArgb(
        0xFF,
        (byte)(baseColor.R + (overlay.R - baseColor.R) * amount),
        (byte)(baseColor.G + (overlay.G - baseColor.G) * amount),
        (byte)(baseColor.B + (overlay.B - baseColor.B) * amount));
}
