using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using PastePlus.Core.Presentation;
using PastePlus.Core.Services;
using PastePlus.Sync;
using Windows.Foundation;
using Windows.UI;
using Windows.UI.Text;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

/// <summary>设备栏上的一台设备。拖过来、停住、松手、送到，每一步都有自己的样子。对应 mac 的 DeviceBarChip。</summary>
internal sealed class DeviceChip
{
    private const double NameSize = 12;
    private const double HintSize = 10;

    private readonly Palette _palette;
    private readonly DeviceBarStyle _style;
    private readonly int _count;
    /// <summary>出现和摇晃。</summary>
    private readonly CompositeTransform _move = new();
    private readonly ScaleTransform _zoom = new();
    private readonly ScaleTransform _bump = new();
    private readonly ScaleTransform _resultZoom = new();
    private readonly Grid _body;
    private readonly Border _tintFill;
    private readonly Border _mutedFill;
    private readonly Rectangle _line;
    private readonly Rectangle _tintLine;
    private readonly SyncDeviceTile _tile;
    private readonly DeviceRing _ring;
    private readonly Border _result;
    private readonly FontIcon _resultGlyph;
    private readonly TextBlock _name;
    private readonly TextBlock _hint;

    private Color _color;
    private bool _isHovered;
    private bool _isRefused;
    private bool _hasLanded;
    private OutgoingDelivery? _delivery;
    private OutgoingPhase? _outcome;

    public DeviceChip(Palette palette, SyncDeviceStatus device, DeviceBarLayout layout, DeviceChipFrame frame, int count)
    {
        (_palette, _style, _count, Frame, DeviceId) = (palette, layout.Style, count, frame, device.Id);
        var corner = Math.Min(palette.ControlCorner, 11);
        var radius = new CornerRadius(corner);
        var side = layout.IconSize;
        _tintFill = new Border { CornerRadius = radius, Opacity = 0, OpacityTransition = Fade(0.16) };
        _mutedFill = new Border { CornerRadius = radius, Opacity = 0, OpacityTransition = Fade(0.2), Background = Palette.Brush(palette.BgHover, 0.6) };
        _line = new Rectangle { RadiusX = corner, RadiusY = corner, StrokeThickness = 1 };
        _tintLine = new Rectangle { RadiusX = corner, RadiusY = corner, StrokeThickness = 1.5, Opacity = 0, OpacityTransition = Fade(0.16) };

        _tile = new SyncDeviceTile(palette, device.Platform, side, Motion.IsEnabled, lamp: 8);
        _tile.Element.RenderTransform = _bump;
        _tile.Element.RenderTransformOrigin = new Point(0.5, 0.5);
        _ring = new DeviceRing(palette, side);
        _resultGlyph = Glyph(Icons.Check, side * 0.5, palette.AccentForeground);
        (_resultGlyph.HorizontalAlignment, _resultGlyph.VerticalAlignment) = (HorizontalAlignment.Center, VerticalAlignment.Center);
        _result = new Border
        {
            Width = side, Height = side, CornerRadius = new CornerRadius(SyncDeviceTile.Corner(palette, side)), Child = _resultGlyph, Opacity = 0,
            RenderTransform = _resultZoom, RenderTransformOrigin = new Point(0.5, 0.5),
        };
        var icon = new Grid { Width = side, Height = side, Children = { _tile.Element, _ring.Element, _result } };

        var isTile = _style == DeviceBarStyle.Tiles;
        _name = Label("", isTile ? 11 : NameSize, palette.TextPrimary, FontWeights.SemiBold);
        _hint = Label("", isTile ? 9.5 : HintSize, palette.TextMuted, FontWeights.Medium);
        foreach (var label in new[] { _name, _hint })
        {
            label.TextTrimming = TextTrimming.CharacterEllipsis;
            if (isTile) label.TextAlignment = TextAlignment.Center;
        }

        FrameworkElement content;
        if (isTile)
        {
            content = new StackPanel { Spacing = 2, Padding = new Thickness(4, 6, 4, 0), Children = { icon, new StackPanel { Children = { _name, _hint } } } };
        }
        else
        {
            var texts = new StackPanel { Spacing = 1, VerticalAlignment = VerticalAlignment.Center, Children = { _name, _hint } };
            var row = new Grid { ColumnSpacing = 9, Padding = new Thickness(_style == DeviceBarStyle.Strip ? 7 : 9, 0, 8, 0) };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            Grid.SetColumn(texts, 1);
            row.Children.Add(icon);
            row.Children.Add(texts);
            content = row;
        }

        // 透明窗口里画不了阴影，靠底色和描边分出层次。
        var surface = new Border { CornerRadius = radius, Background = Palette.Brush(Palette.OpaqueComposite(palette.BgElevated, palette.BgBase)) };
        _body = new Grid
        {
            RenderTransform = _zoom, RenderTransformOrigin = new Point(0.5, 0.5),
            Children = { surface, _mutedFill, _tintFill, _line, _tintLine, content },
        };
        Element = new Grid { Width = frame.Width, Height = frame.Height, RenderTransform = _move, Opacity = 0, Children = { _body } };
        Canvas.SetLeft(Element, frame.X);
        Canvas.SetTop(Element, frame.Y);
        Refresh(device);
    }

    private static ScalarTransition Fade(double seconds) => new() { Duration = TimeSpan.FromSeconds(seconds) };

    public Grid Element { get; }
    public DeviceChipFrame Frame { get; }
    public string DeviceId { get; }
    public string Name { get; private set; } = "";
    /// <summary>不能发过去的原因。能发时为 null。</summary>
    public string? Obstacle { get; private set; }

    public static string DropHint => L("拖到这里发送", "Drop here to send");
    public static string ReleaseHint(int count) => count > 1 ? L($"松手发送 {count} 条", $"Release to send {count}") : L("松手发送", "Release to send");

    /// <summary>完整写出名字和每一步的提示需要的宽度。拖拽途中宽度不变，设备不会挪位置。</summary>
    public static double IdealWidth(SyncDeviceStatus device, int count)
    {
        string[] hints = OutgoingDeliveries.Obstacle(device) is { } reason ? [reason] : [DropHint, ReleaseHint(count), L("正在发送 100%", "Sending 100%")];
        var widest = Math.Max(Measure(device.Name, NameSize, FontWeights.SemiBold), hints.Max(hint => Measure(hint, HintSize, FontWeights.Medium)));
        return Math.Ceiling(widest) + 7 + 26 + 9 + 14;

        static double Measure(string text, double size, FontWeight weight)
        {
            var label = Label(text, size, default, weight);
            label.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            return label.DesiredSize.Width;
        }
    }

    // ───────────── 每一步 ─────────────

    /// <summary>一个接一个出现。</summary>
    public void Appear(int index)
    {
        if (!Motion.IsEnabled)
        {
            Motion.To(Element, "Opacity", 1, 0.15);
            return;
        }
        var delay = index * 0.05;
        Motion.To(_move, "TranslateY", 0, 0.32, Motion.Spring(0.6), from: 8, delay);
        Motion.To(Element, "Opacity", 1, 0.18, delay: delay);
    }

    /// <summary>一起离开。</summary>
    public void Leave()
    {
        if (Motion.IsEnabled) Motion.To(_move, "TranslateY", 8, 0.16, Motion.In);
        Motion.To(Element, "Opacity", 0, 0.16, Motion.In);
    }

    /// <summary>拖着的时候设备上线或离线。只更新能不能发，位置不变：正要松手时设备不能跑开。</summary>
    public void Refresh(SyncDeviceStatus device)
    {
        Name = device.Name;
        Obstacle = OutgoingDeliveries.Obstacle(device);
        _color = Palette.GroupColor(device.Color);
        _tile.Update(_color, Obstacle is null ? SyncDeviceLight.On : device.Connection == SyncConnection.Connecting ? SyncDeviceLight.Waiting : SyncDeviceLight.Off);
        Paint();
    }

    public void SetHovered(bool isHovered)
    {
        if (_isHovered == isHovered) return;
        _isHovered = isHovered;
        Canvas.SetZIndex(Element, isHovered ? 1 : 0);
        if (Motion.IsEnabled)
        {
            var scale = isHovered && Obstacle is null ? 1.07 : 1;
            Motion.To(_zoom, "ScaleX", scale, 0.24, Motion.Spring());
            Motion.To(_zoom, "ScaleY", scale, 0.24, Motion.Spring());
        }
        Paint();
    }

    /// <summary>在收不到的设备上松了手：摇一摇，原因写在它上面。</summary>
    public void Refuse()
    {
        _isRefused = true;
        Shake();
        Paint();
    }

    /// <summary>松手以后，只剩收到的那台是亮的。</summary>
    public void Follow(OutgoingDelivery delivery)
    {
        if (delivery.DeviceId != DeviceId)
        {
            // 有变形的元素不能再设 OpacityTransition，系统会报「拒绝访问」。
            Motion.To(_body, "Opacity", 0.35, 0.18);
            return;
        }
        _delivery = delivery;
        _tile.ShowsLamp = false;
        Paint();
    }

    /// <summary>卡片进了图标：图标被顶一下，荡开一圈，开始走进度。</summary>
    public void Land()
    {
        if (_delivery is not { } delivery || _hasLanded) return;
        _hasLanded = true;
        _ring.Appear(_color, delivery);
        _tile.Ripple();
        if (!Motion.IsEnabled) return;
        Motion.Through(_bump, "ScaleX", (0, 1), (0.1, 1.16), (0.34, 1));
        Motion.Through(_bump, "ScaleY", (0, 1), (0.1, 1.16), (0.34, 1));
    }

    public void Progress()
    {
        if (_delivery is not { } delivery || _outcome is not null) return;
        _ring.Update(delivery);
        SetHint(Hint(), HintColor(), isFading: false);
    }

    /// <summary>有了结果，图标换成勾或者叹号。</summary>
    public void Finish(OutgoingPhase outcome)
    {
        _outcome = outcome;
        var (tint, glyph) = outcome switch
        {
            OutgoingPhase.Delivered => (_palette.Success, Icons.Check),
            OutgoingPhase.Failed => (_palette.Danger, Icons.Warning),
            _ => (default(Color), ""),
        };
        if (glyph.Length > 0)
        {
            _resultGlyph.Glyph = glyph;
            _result.Background = Palette.Brush(tint);
            if (outcome == OutgoingPhase.Delivered) _ring.Complete(tint); else _ring.SetColor(tint);
            Motion.To(_tile.Element, "Opacity", 0, 0.12);
            Motion.To(_result, "Opacity", 1, 0.14);
            if (Motion.IsEnabled)
            {
                Motion.To(_resultZoom, "ScaleX", 1, 0.3, Motion.Spring(0.9), from: 0.5);
                Motion.To(_resultZoom, "ScaleY", 1, 0.3, Motion.Spring(0.9), from: 0.5);
            }
        }
        if (outcome == OutgoingPhase.Failed) Shake();
        Paint();
    }

    /// <summary>进度平滑地走，每一帧调用一次。</summary>
    /// <returns>还没走到。</returns>
    public bool Step() => _ring.Step();

    private void Shake()
    {
        if (Motion.IsEnabled) Motion.Through(_move, "TranslateX", (0.06, -6), (0.14, 6), (0.21, -4), (0.28, 3), (0.34, 0));
    }

    // ───────────── 样子 ─────────────

    private void Paint()
    {
        var isReady = Obstacle is null || _delivery is not null;
        var isLit = isReady && (_isHovered || _delivery is not null);
        var tint = _outcome switch { OutgoingPhase.Failed => _palette.Danger, OutgoingPhase.Delivered => _palette.Success, _ => _color };
        _tintFill.Background = Palette.Brush(tint, 0.14);
        _tintFill.Opacity = isLit ? 1 : 0;
        _mutedFill.Opacity = isReady ? 0 : 1;
        _line.Stroke = Palette.Brush(_palette.Border);
        _line.StrokeDashArray = isReady ? null : [4, 3];
        _tintLine.Stroke = Palette.Brush(_isRefused ? _palette.Warning : tint);
        _tintLine.Opacity = isLit || _isRefused ? 1 : 0;
        _name.Text = Name;
        _name.Foreground = Palette.Brush(isReady ? _palette.TextPrimary : _palette.TextMuted);
        SetHint(Hint(), HintColor(), isFading: true);
        AutomationProperties.SetName(Element, $"{Name}{L("，", ", ")}{_hint.Text}");
    }

    private void SetHint(string text, Color color, bool isFading)
    {
        _hint.Foreground = Palette.Brush(color);
        if (_hint.Text == text) return;
        var isFirst = _hint.Text.Length == 0;
        _hint.Text = text;
        ToolTipService.SetToolTip(_hint, null);
        if (isFading && !isFirst) Motion.To(_hint, "Opacity", 1, 0.16, from: 0.1);
    }

    private string Hint()
    {
        var isTile = _style == DeviceBarStyle.Tiles;
        switch (_outcome)
        {
            case OutgoingPhase.Delivered: return L("已送到", "Delivered");
            case OutgoingPhase.Cancelled: return L("已取消", "Cancelled");
            case OutgoingPhase.Failed: return isTile ? L("没有送到", "Not delivered") : L($"没有送到，{_delivery?.Failure}", $"Not delivered. {_delivery?.Failure}");
        }
        if (_delivery is { } delivery)
        {
            if (delivery.Phase == OutgoingPhase.Waiting) return L("等它连上…", "Waiting…");
            if (isTile) return delivery.Percent ?? L("发送中", "Sending");
            return delivery.Percent is { } percent ? L($"正在发送 {percent}", $"Sending {percent}") : L("正在发送", "Sending");
        }
        if (Obstacle is { } obstacle) return obstacle;
        if (isTile) return _isHovered ? L("松手发送", "Release") : L("拖到这里", "Drop here");
        return _isHovered ? ReleaseHint(_count) : DropHint;
    }

    private Color HintColor()
    {
        if (_outcome == OutgoingPhase.Failed) return _palette.Danger;
        if (_outcome == OutgoingPhase.Delivered) return _palette.Success;
        if (_isRefused) return _palette.Warning;
        return _isHovered && Obstacle is null && _delivery is null ? _color : _palette.TextMuted;
    }
}

/// <summary>图标外面的一圈进度。</summary>
internal sealed class DeviceRing
{
    private const double Gap = 3.5;

    private readonly double _side;
    private readonly double _corner;
    private readonly Border _track;
    private readonly Polyline _done;
    private double _target;
    private double _shown;

    public DeviceRing(Palette palette, double icon)
    {
        _side = icon + Gap * 2;
        _corner = SyncDeviceTile.Corner(palette, icon) + (palette.ControlCorner > 0 ? Gap : 0);
        // 描边以路径为中心，底圈往外让出半条线，两圈才重合。
        _track = new Border { Margin = new Thickness(-1), BorderThickness = new Thickness(2), CornerRadius = new CornerRadius(_corner + (_corner > 0 ? 1 : 0)), Opacity = 0.2 };
        _done = new Polyline { StrokeThickness = 2, StrokeLineJoin = PenLineJoin.Round, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round };
        Element = new Grid { Width = _side, Height = _side, Margin = new Thickness(-Gap), Opacity = 0, IsHitTestVisible = false, Children = { _track, _done } };
    }

    public Grid Element { get; }

    public void Appear(Color color, OutgoingDelivery delivery)
    {
        SetColor(color);
        Update(delivery);
        Draw();
        Motion.To(Element, "Opacity", 1, 0.14);
    }

    public void SetColor(Color color)
    {
        _track.BorderBrush = Palette.Brush(color);
        _done.Stroke = Palette.Brush(color);
    }

    public void Update(OutgoingDelivery delivery)
    {
        // 一开始就有一小段，看得出已经在走。
        _target = Math.Max(_target, delivery.Phase == OutgoingPhase.Delivered ? 1 : Math.Max(0.07, delivery.Fraction));
        _done.Opacity = delivery.Phase == OutgoingPhase.Waiting ? 0.4 : 1;
    }

    public void Complete(Color color)
    {
        SetColor(color);
        _done.Opacity = 1;
        (_target, _shown) = (1, 1);
        Draw();
    }

    public bool Step()
    {
        if (_shown >= _target) return false;
        _shown = Motion.IsEnabled && _target - _shown > 0.004 ? _shown + (_target - _shown) * 0.22 : _target;
        Draw();
        return _shown < _target;
    }

    private void Draw()
    {
        var points = new PointCollection();
        foreach (var (x, y) in DeviceBarRing.Points(_side, _corner, _shown)) points.Add(new Point(x, y));
        _done.Points = points;
    }
}
