using Microsoft.UI.Input;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using PastePlus.Core.Settings;
using Windows.Foundation;
using Windows.UI;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

/// <summary>
/// 截图工具条、录屏设置和录屏浮条共用的外观，对应 mac 版 ScreenshotToolbarChrome 及同文件里的按钮样式：
/// 按 6 套主题分别映射底板、描边、芯片、按钮与阴影。
/// </summary>
internal sealed class CaptureChrome
{
    public CaptureChrome(Palette palette) => Palette = palette;

    public Palette Palette { get; }

    private bool Light => !Palette.IsDark;

    private static Color Opaque(Color color) => Color.FromArgb(0xFF, color.R, color.G, color.B);

    /// <summary>mac ScreenshotToolbarChrome.panelFill（覆盖亮/暗流光玻璃、报刊白纸、绯樱和纸等全部 9 套配色）。</summary>
    public Color PanelFill => Palette.Style switch
    {
        ThemeStyle.Brutalism => Opaque(Palette.BgBase),
        ThemeStyle.Pixel => Opaque(Palette.BgSidebar),
        ThemeStyle.Cyberpunk => Palette.Alpha(Opaque(Palette.BgSidebar), 0.98),
        ThemeStyle.Glass => Palette.Alpha(
            Light
                ? Palette.OpaqueComposite(Palette.BgElevated, Palette.BgBase)
                : Color.FromArgb(0xFF, 0x1A, 0x24, 0x38),
            ThemeSurfaceOpacity.EffectiveAlpha(0.78, Palette.SurfaceOpacity, ThemeStyle.Glass)),
        _ => Light ? Palette.Alpha(Opaque(Palette.BgElevated), 0.96) : Color.FromArgb(245, 31, 33, 41),
    };

    /// <summary>录屏设置面板底色。</summary>
    public Color SettingsFill => Palette.Style switch
    {
        ThemeStyle.Brutalism => Opaque(Palette.BgBase),
        ThemeStyle.Pixel or ThemeStyle.Cyberpunk => Opaque(Palette.BgElevated),
        ThemeStyle.Glass => Light
            ? Palette.OpaqueComposite(Palette.BgElevated, Palette.BgBase)
            : Color.FromArgb(0xFF, 0x18, 0x23, 0x36),
        _ => Light ? Opaque(Palette.BgElevated) : Color.FromArgb(255, 36, 38, 46),
    };

    public Color PanelStroke => Palette.Style switch
    {
        ThemeStyle.Brutalism => Palette.TextPrimary,
        ThemeStyle.Pixel => Palette.Border,
        ThemeStyle.Cyberpunk => Palette.Alpha(Palette.AccentSecondary, 0.64),
        ThemeStyle.Glass => Light ? Color.FromArgb(20, 0, 0, 0) : Color.FromArgb(36, 255, 255, 255),
        _ => Light ? Palette.Alpha(Palette.Border, 0.85) : Color.FromArgb(36, 255, 255, 255),
    };

    public Color ChipFill => Palette.Style switch
    {
        ThemeStyle.Brutalism or ThemeStyle.Pixel => Opaque(Palette.BgHighlight),
        ThemeStyle.Cyberpunk => Palette.Alpha(Opaque(Palette.BgHighlight), 0.90),
        ThemeStyle.Glass => Light
            ? Palette.Alpha(
                Palette.OpaqueComposite(Palette.BgHighlight, Palette.BgBase),
                ThemeSurfaceOpacity.EffectiveAlpha(0.50, Palette.SurfaceOpacity, ThemeStyle.Glass))
            : Color.FromArgb(26, 255, 255, 255),
        _ => Light ? Opaque(Palette.BgHighlight) : Color.FromArgb(26, 255, 255, 255),
    };

    public Color LabelColor => Palette.Style switch
    {
        ThemeStyle.Brutalism or ThemeStyle.Pixel or ThemeStyle.Cyberpunk or ThemeStyle.Glass => Palette.TextPrimary,
        _ => Light ? Palette.TextPrimary : Color.FromArgb(235, 255, 255, 255),
    };

    public Color LabelMuted => Palette.Style switch
    {
        ThemeStyle.Brutalism or ThemeStyle.Pixel or ThemeStyle.Cyberpunk or ThemeStyle.Glass => Palette.TextMuted,
        _ => Light ? Palette.TextMuted : Color.FromArgb(184, 255, 255, 255),
    };

    public Color ButtonFill => Palette.Style switch
    {
        ThemeStyle.Brutalism or ThemeStyle.Pixel or ThemeStyle.Cyberpunk => Opaque(Palette.BgHighlight),
        ThemeStyle.Glass => Light
            ? Palette.Alpha(Palette.OpaqueComposite(Palette.BgHighlight, Palette.BgBase), 0.62)
            : Color.FromArgb(31, 255, 255, 255),
        _ => Light ? Opaque(Palette.BgHighlight) : Color.FromArgb(31, 255, 255, 255),
    };

    public Color ButtonPressed => Palette.Style switch
    {
        ThemeStyle.Brutalism or ThemeStyle.Pixel or ThemeStyle.Cyberpunk => Opaque(Palette.BgHover),
        ThemeStyle.Glass => Light
            ? Palette.Alpha(Palette.OpaqueComposite(Palette.BgHover, Palette.BgBase), 0.82)
            : Color.FromArgb(51, 255, 255, 255),
        _ => Light ? Opaque(Palette.BgHover) : Color.FromArgb(51, 255, 255, 255),
    };

    public Color TrackIdle => Light ? Color.FromArgb(31, 0, 0, 0) : Color.FromArgb(41, 255, 255, 255);
    public Color SwatchRing => Light ? Color.FromArgb(46, 0, 0, 0) : Color.FromArgb(71, 255, 255, 255);
    public Color SwatchRingSelected => Light ? Color.FromArgb(140, 0, 0, 0) : Color.FromArgb(255, 255, 255, 255);
    /// <summary>浅色主题阴影要轻：mac 取 min(0.16, 常规 × 0.35)。</summary>
    public double ShadowOpacity(double regular) => Light ? Math.Min(0.16, regular * 0.35) : regular;

    /// <summary>浮层底板：按主题圆角，描边 panelStroke，带主题阴影。</summary>
    public Grid Panel(UIElement content, Thickness padding, double radius = 12, Color? fill = null)
    {
        var effectiveRadius = Palette.Style == ThemeStyle.Cyberpunk
            ? Math.Min(radius, Palette.CardCorner)
            : (Palette.CardCorner == 0 ? 0 : radius);
        var panelFill = fill ?? PanelFill;
        var surface = new Border
        {
            Padding = padding,
            CornerRadius = new CornerRadius(effectiveRadius),
            Background = Palette.Brush(panelFill),
            BorderBrush = Palette.Brush(PanelStroke),
            BorderThickness = new Thickness(1),
            Child = content,
        };
        var shadowHost = new Border();
        Palette.ApplyShadow(
            new RoundedShadow(shadowHost, (float)effectiveRadius),
            Palette,
            panelFill,
            radius: 14,
            opacity: Palette.ElevatedShadowOpacity <= 0 ? 0 : ShadowOpacity(0.45),
            offsetY: 6);
        var host = new Grid();
        host.Children.Add(shadowHost);
        host.Children.Add(surface);
        return host;
    }

    public TextBlock Text(string text, double size, Color color, bool semibold = true)
    {
        var label = Label(text, size, color, semibold ? FontWeights.SemiBold : FontWeights.Medium);
        label.VerticalAlignment = VerticalAlignment.Center;
        return label;
    }

    public Rectangle Divider() => new() { Width = 1, Height = 16, Fill = Palette.Brush(PanelStroke), VerticalAlignment = VerticalAlignment.Center };

    /// <summary>工具按钮：28×28 圆形，图标 15；选中时填强调色。</summary>
    public CaptureButton ToolButton(string glyph, string title, Action action) =>
        new(this, Glyph(glyph, 15, LabelColor), title, action, square: true);

    /// <summary>文字/符号工具按钮：28×28，支持主题/选中反色。</summary>
    public CaptureButton TextToolButton(string text, string title, Action action, double size = 14) =>
        new(this, Text(text, size, LabelColor), title, action, square: true);

    /// <summary>带文字的胶囊按钮（“取消”“开始录制”“停止”）。</summary>
    public CaptureButton TextButton(string text, string title, Action action, string? glyph = null)
    {
        var content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5, VerticalAlignment = VerticalAlignment.Center };
        if (glyph is not null) content.Children.Add(Glyph(glyph, 12, LabelColor));
        content.Children.Add(Text(text, 12, LabelColor));
        return new CaptureButton(this, content, title, action, square: false);
    }

    /// <summary>小胶囊底（mac screenshotChipSurface）：左右 6、上下 3。</summary>
    public Border Chip(params UIElement[] children)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4, VerticalAlignment = VerticalAlignment.Center };
        foreach (var child in children) row.Children.Add(child);
        return new Border
        {
            Padding = new Thickness(7, 3, 7, 3),
            CornerRadius = new CornerRadius(Palette.CardCorner == 0 ? 0 : Math.Min(11, Palette.PillCorner)),
            Background = Palette.Brush(ChipFill),
            Child = row,
            VerticalAlignment = VerticalAlignment.Center,
        };
    }

    /// <summary>
    /// 带图标和标题的滑块胶囊。mac 的标签是 8pt，Windows 最小字号 10（DESIGN 第 1 节），这里取 10。
    /// </summary>
    public Border SliderChip(string glyph, string title, double minimum, double maximum, double value, double width, Action<double> changed, Func<double, string>? format = null)
    {
        var slider = new CompactSlider(this, minimum, maximum, value, width);
        var parts = new List<UIElement> { Glyph(glyph, 10, LabelColor), Text(title, 10, LabelColor) };
        if (format is not null)
        {
            var number = Text(format(value), 10, Palette.Accent);
            number.Width = 18;
            number.TextAlignment = TextAlignment.Right;
            parts.Add(number);
            slider.Changed += next => number.Text = format(next);
        }
        slider.Changed += changed;
        parts.Add(slider.Element);
        var chip = Chip([.. parts]);
        ToolTipService.SetToolTip(chip, title);
        return chip;
    }

    public Border ToggleChip(UIElement lead, string title, bool value, Action<bool> changed, string tooltip)
    {
        var toggle = new CompactToggle(this, value, title);
        toggle.Changed += changed;
        var chip = Chip(lead, Text(title, 10, LabelColor), toggle.Element);
        ToolTipService.SetToolTip(chip, tooltip);
        return chip;
    }

    /// <summary>录屏设置里的单选胶囊（mac ScreenshotChoiceButtonStyle）。</summary>
    public ChoiceGroup Choices(string[] titles, int selected, Action<int> changed, double horizontalPadding = 10) =>
        new(this, titles, selected, changed, horizontalPadding);
}

/// <summary>截图浮层里的按钮：Border 拼的，悬停、按下、选中、禁用由代码切换颜色。</summary>
internal sealed class CaptureButton
{
    private readonly CaptureChrome _chrome;
    private readonly FrameworkElement _content;
    private bool _selected;
    private bool _enabled = true;
    private bool _pressed;

    public CaptureButton(CaptureChrome chrome, FrameworkElement content, string title, Action action, bool square)
    {
        _chrome = chrome;
        _content = content;
        content.HorizontalAlignment = HorizontalAlignment.Center;
        content.VerticalAlignment = VerticalAlignment.Center;
        Element = new Border
        {
            Height = 28,
            MinWidth = 28,
            Width = square ? 28 : double.NaN,
            Padding = new Thickness(square ? 0 : 10, 0, square ? 0 : 10, 0),
            CornerRadius = new CornerRadius(chrome.Palette.CardCorner == 0 ? 0 : Math.Min(14, chrome.Palette.PillCorner)),
            Child = content,
        };
        Element.PointerPressed += (_, args) => { _pressed = true; Paint(); args.Handled = true; };
        Element.PointerReleased += (_, args) => { _pressed = false; Paint(); args.Handled = true; };
        Element.PointerExited += (_, _) => { _pressed = false; Paint(); };
        Element.PointerCaptureLost += (_, _) => { _pressed = false; Paint(); };
        Element.Tapped += (_, args) =>
        {
            args.Handled = true;
            if (_enabled) action();
        };
        Element.DoubleTapped += (_, args) => args.Handled = true;
        ToolTipService.SetToolTip(Element, title);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(Element, title);
        Paint();
    }

    public Border Element { get; }

    public bool Selected
    {
        get => _selected;
        set { _selected = value; Paint(); }
    }

    public bool Enabled
    {
        get => _enabled;
        set { _enabled = value; Paint(); }
    }

    public void SetTooltip(string title)
    {
        ToolTipService.SetToolTip(Element, title);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(Element, title);
    }

    private void Paint()
    {
        var palette = _chrome.Palette;
        Element.Background = Palette.Brush(_selected ? palette.Accent : _pressed ? _chrome.ButtonPressed : _chrome.ButtonFill);
        Element.Opacity = _enabled ? 1 : 0.45;
        var foreground = Palette.Brush(_selected ? palette.AccentForeground : _chrome.LabelColor);
        Recolor(_content, foreground);
    }

    private static void Recolor(UIElement element, Brush brush)
    {
        switch (element)
        {
            case FontIcon icon: icon.Foreground = brush; break;
            case TextBlock text: text.Foreground = brush; break;
            case Panel panel: foreach (var child in panel.Children) Recolor(child, brush); break;
        }
    }
}

/// <summary>mac ScreenshotCompactSlider：2 像素轨道 + 强调色进度 + 8 像素白色圆点，点按或拖动设值。</summary>
internal sealed class CompactSlider
{
    private readonly double _minimum;
    private readonly double _maximum;
    private readonly double _width;
    private readonly Rectangle _fill;
    private readonly Ellipse _knob;
    private double _value;
    private bool _dragging;

    public CompactSlider(CaptureChrome chrome, double minimum, double maximum, double value, double width)
    {
        _minimum = minimum;
        _maximum = maximum;
        _width = width;
        var track = new Rectangle { Width = width, Height = 2, RadiusX = 1, RadiusY = 1, Fill = Palette.Brush(chrome.TrackIdle) };
        _fill = new Rectangle { Height = 2, RadiusX = 1, RadiusY = 1, Fill = Palette.Brush(chrome.Palette.Accent) };
        _knob = new Ellipse { Width = 8, Height = 8, Fill = Palette.Brush(Color.FromArgb(255, 255, 255, 255)), Stroke = Palette.Brush(Color.FromArgb(56, 0, 0, 0)), StrokeThickness = 0.5 };
        Canvas.SetTop(track, 6); Canvas.SetTop(_fill, 6); Canvas.SetTop(_knob, 3);
        Element = new Canvas { Width = width, Height = 14, Background = Palette.Brush(Color.FromArgb(0, 0, 0, 0)), VerticalAlignment = VerticalAlignment.Center };
        Element.Children.Add(track);
        Element.Children.Add(_fill);
        Element.Children.Add(_knob);
        Element.PointerPressed += (_, args) =>
        {
            _dragging = true;
            Element.CapturePointer(args.Pointer);
            Set(args.GetCurrentPoint(Element).Position.X);
            args.Handled = true;
        };
        Element.PointerMoved += (_, args) => { if (_dragging) { Set(args.GetCurrentPoint(Element).Position.X); args.Handled = true; } };
        Element.PointerReleased += (_, args) => { _dragging = false; Element.ReleasePointerCapture(args.Pointer); args.Handled = true; };
        Element.PointerCaptureLost += (_, _) => _dragging = false;
        Element.DoubleTapped += (_, args) => args.Handled = true;
        Element.Tapped += (_, args) => args.Handled = true;
        _value = Math.Clamp(value, minimum, maximum);
        Layout();
    }

    public Canvas Element { get; }

    public event Action<double>? Changed;

    private void Set(double x)
    {
        var next = _minimum + (_maximum - _minimum) * Math.Clamp(x / _width, 0, 1);
        if (Math.Abs(next - _value) < 1e-9) return;
        _value = next;
        Layout();
        Changed?.Invoke(next);
    }

    private void Layout()
    {
        var fraction = _maximum == _minimum ? 0 : (_value - _minimum) / (_maximum - _minimum);
        _fill.Width = Math.Max(2, _width * fraction);
        Canvas.SetLeft(_knob, _width * fraction - 4);
    }
}

/// <summary>mac ScreenshotCompactToggle：20×12 胶囊开关，白色 8 像素圆钮。</summary>
internal sealed class CompactToggle
{
    private readonly CaptureChrome _chrome;
    private readonly Border _track;
    private readonly Ellipse _knob;
    private bool _value;

    public CompactToggle(CaptureChrome chrome, bool value, string title)
    {
        _chrome = chrome;
        _value = value;
        _knob = new Ellipse { Width = 8, Height = 8, Fill = Palette.Brush(Color.FromArgb(255, 255, 255, 255)), Margin = new Thickness(2, 0, 2, 0), VerticalAlignment = VerticalAlignment.Center };
        _track = new Border { Width = 20, Height = 12, CornerRadius = new CornerRadius(6), Child = _knob, VerticalAlignment = VerticalAlignment.Center };
        _track.Tapped += (_, args) =>
        {
            args.Handled = true;
            _value = !_value;
            Paint();
            Changed?.Invoke(_value);
        };
        _track.DoubleTapped += (_, args) => args.Handled = true;
        _track.PointerPressed += (_, args) => args.Handled = true;
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(_track, title);
        Paint();
    }

    public Border Element => _track;

    public event Action<bool>? Changed;

    public bool Value
    {
        get => _value;
        set { _value = value; Paint(); }
    }

    private void Paint()
    {
        _track.Background = Palette.Brush(_value ? _chrome.Palette.Accent : _chrome.TrackIdle);
        _knob.HorizontalAlignment = _value ? HorizontalAlignment.Right : HorizontalAlignment.Left;
    }
}

/// <summary>一组互斥的胶囊选项，选中项填强调色。</summary>
internal sealed class ChoiceGroup
{
    private readonly CaptureChrome _chrome;
    private readonly List<(Border Chip, TextBlock Text)> _items = [];
    private readonly bool[] _itemEnabled;
    private int _selected;
    private bool _enabled = true;

    public ChoiceGroup(CaptureChrome chrome, string[] titles, int selected, Action<int> changed, double horizontalPadding)
    {
        _chrome = chrome;
        _selected = selected;
        _itemEnabled = new bool[titles.Length];
        Array.Fill(_itemEnabled, true);
        Element = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, VerticalAlignment = VerticalAlignment.Center };
        for (var index = 0; index < titles.Length; index++)
        {
            var itemIndex = index;
            var text = chrome.Text(titles[index], 11, chrome.LabelMuted);
            var chip = new Border { Padding = new Thickness(horizontalPadding, 4, horizontalPadding, 4), CornerRadius = new CornerRadius(chrome.Palette.CardCorner == 0 ? 0 : Math.Min(11, chrome.Palette.PillCorner)), Child = text };
            chip.Tapped += (_, args) =>
            {
                args.Handled = true;
                if (!_enabled || !_itemEnabled[itemIndex]) return;
                Selected = itemIndex;
                changed(itemIndex);
            };
            chip.PointerPressed += (_, args) => args.Handled = true;
            chip.DoubleTapped += (_, args) => args.Handled = true;
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(chip, titles[index]);
            _items.Add((chip, text));
            Element.Children.Add(chip);
        }
        Paint();
    }

    public StackPanel Element { get; }

    public int Selected
    {
        get => _selected;
        set { _selected = value; Paint(); }
    }

    public bool Enabled
    {
        get => _enabled;
        set { _enabled = value; Element.Opacity = value ? 1 : 0.45; Paint(); }
    }

    public void SetItemEnabled(int index, bool enabled)
    {
        if ((uint)index >= (uint)_itemEnabled.Length) return;
        _itemEnabled[index] = enabled;
        Paint();
    }

    public void SetItemTooltip(int index, string? tooltip)
    {
        if ((uint)index >= (uint)_items.Count) return;
        ToolTipService.SetToolTip(_items[index].Chip, tooltip);
    }

    private void Paint()
    {
        for (var index = 0; index < _items.Count; index++)
        {
            var itemEnabled = _enabled && _itemEnabled[index];
            var selected = index == _selected && _itemEnabled[index];
            _items[index].Chip.Background = Palette.Brush(selected ? _chrome.Palette.Accent : _chrome.ButtonFill);
            _items[index].Text.Foreground = Palette.Brush(selected ? _chrome.Palette.AccentForeground : _chrome.LabelMuted);
            _items[index].Chip.Opacity = _itemEnabled[index] ? 1 : 0.42;
            _items[index].Chip.IsHitTestVisible = itemEnabled;
        }
    }
}

/// <summary>圆角矩形几何。WinUI 的 RectangleGeometry 没有圆角，遮罩挖洞要自己拼路径。</summary>
internal static class RoundedGeometry
{
    public static PathFigure Figure(Rect rect, double radius)
    {
        var r = Math.Max(0, Math.Min(radius, Math.Min(rect.Width, rect.Height) / 2));
        var figure = new PathFigure { StartPoint = new Point(rect.Left + r, rect.Top), IsClosed = true, IsFilled = true };
        void Line(double x, double y) => figure.Segments.Add(new LineSegment { Point = new Point(x, y) });
        void Arc(double x, double y)
        {
            if (r > 0) figure.Segments.Add(new ArcSegment { Point = new Point(x, y), Size = new Size(r, r), SweepDirection = SweepDirection.Clockwise });
        }
        Line(rect.Right - r, rect.Top); Arc(rect.Right, rect.Top + r);
        Line(rect.Right, rect.Bottom - r); Arc(rect.Right - r, rect.Bottom);
        Line(rect.Left + r, rect.Bottom); Arc(rect.Left, rect.Bottom - r);
        Line(rect.Left, rect.Top + r); Arc(rect.Left + r, rect.Top);
        return figure;
    }

    /// <summary>外框减去内框（奇偶填充），用来画选区外的遮罩和边距那一圈。</summary>
    public static PathGeometry Ring(Rect outer, double outerRadius, Rect inner, double innerRadius)
    {
        var geometry = new PathGeometry { FillRule = FillRule.EvenOdd };
        geometry.Figures.Add(Figure(outer, outerRadius));
        if (inner.Width > 0 && inner.Height > 0) geometry.Figures.Add(Figure(inner, innerRadius));
        return geometry;
    }
}

/// <summary>
/// 双缓冲的圆角环形几何（外框减内框，奇偶填充）。悬停吸附框每帧都在动，以前每帧新建一整套
/// PathGeometry / PathFigure / 线段（二十来个 WinRT 对象）再换掉遮罩，UI 线程分配和 GC 跟着涨。
/// 这里固定两份几何轮流用：改的永远是当前没挂在 Path 上的那份，改完再赋给 Path.Data，
/// 属性一换 WinUI 必定重绘（不依赖已挂上的几何在原地改顶点后能否触发失效）；几何没变时什么都不做。
/// 内框为空时把内框图形整个拿掉，不留 0×0 的退化闭合图形。
/// </summary>
internal sealed class MutableRingGeometry
{
    private readonly Buffer[] _buffers = [new(), new()];
    private int _front = -1;
    private (Rect Outer, double OuterRadius, Rect Inner, double InnerRadius, bool HasInner) _last;

    /// <summary>最近一次更新后应该挂在 Path.Data 上的几何。</summary>
    public PathGeometry? Current => _front >= 0 ? _buffers[_front].Geometry : null;

    /// <summary>几何有变化时更新后台那份并返回 true，调用方随后把 <see cref="Current"/> 赋给 Path.Data。</summary>
    public bool Update(Rect outer, double outerRadius, Rect inner, double innerRadius)
    {
        var hasInner = inner.Width > 0 && inner.Height > 0;
        var key = (outer, Clamp(outerRadius, outer), hasInner ? inner : new Rect(0, 0, 0, 0), hasInner ? Clamp(innerRadius, inner) : 0, hasInner);
        if (_front >= 0 && key == _last) return false;
        _last = key;
        var back = _front == 0 ? 1 : 0;
        _buffers[back].Set(key.Item1, key.Item2, key.Item3, key.Item4, hasInner);
        _front = back;
        return true;
    }

    private static double Clamp(double radius, Rect rect) => Math.Max(0, Math.Min(radius, Math.Min(rect.Width, rect.Height) / 2));

    private sealed class Buffer
    {
        private readonly RoundedFigure _outer = new();
        private readonly RoundedFigure _inner = new();
        private bool _innerAttached;

        public Buffer()
        {
            Geometry = new PathGeometry { FillRule = FillRule.EvenOdd };
            Geometry.Figures.Add(_outer.Figure);
        }

        public PathGeometry Geometry { get; }

        public void Set(Rect outer, double outerRadius, Rect inner, double innerRadius, bool hasInner)
        {
            _outer.Set(outer, outerRadius);
            if (hasInner)
            {
                _inner.Set(inner, innerRadius);
                if (!_innerAttached) { Geometry.Figures.Add(_inner.Figure); _innerAttached = true; }
            }
            else if (_innerAttached)
            {
                Geometry.Figures.Remove(_inner.Figure);
                _innerAttached = false;
            }
        }
    }

    /// <summary>四条边 + 四段圆角；圆角为 0 时圆弧两端重合，按规范不绘制。</summary>
    private sealed class RoundedFigure
    {
        private readonly LineSegment[] _lines = [new(), new(), new(), new()];
        private readonly ArcSegment[] _arcs = [new(), new(), new(), new()];

        public RoundedFigure()
        {
            Figure = new PathFigure { IsClosed = true, IsFilled = true };
            for (var index = 0; index < 4; index++)
            {
                _arcs[index].SweepDirection = SweepDirection.Clockwise;
                Figure.Segments.Add(_lines[index]);
                Figure.Segments.Add(_arcs[index]);
            }
        }

        public PathFigure Figure { get; }

        public void Set(Rect rect, double r)
        {
            var size = new Size(r, r);
            Figure.StartPoint = new Point(rect.Left + r, rect.Top);
            _lines[0].Point = new Point(rect.Right - r, rect.Top); _arcs[0].Point = new Point(rect.Right, rect.Top + r);
            _lines[1].Point = new Point(rect.Right, rect.Bottom - r); _arcs[1].Point = new Point(rect.Right - r, rect.Bottom);
            _lines[2].Point = new Point(rect.Left + r, rect.Bottom); _arcs[2].Point = new Point(rect.Left, rect.Bottom - r);
            _lines[3].Point = new Point(rect.Left, rect.Top + r); _arcs[3].Point = new Point(rect.Left + r, rect.Top);
            for (var index = 0; index < 4; index++) _arcs[index].Size = size;
        }
    }
}

/// <summary>支持按交互状态动态切换光标的 Canvas（仅形状变化时更新 ProtectedCursor）。</summary>
internal sealed partial class CursorCanvas : Canvas
{
    private readonly Dictionary<InputSystemCursorShape, InputSystemCursor> _cursors = [];
    private InputSystemCursorShape? _currentShape;

    public void SetCursor(InputSystemCursorShape shape)
    {
        if (_currentShape == shape) return;
        _currentShape = shape;
        if (!_cursors.TryGetValue(shape, out var cursor))
        {
            cursor = InputSystemCursor.Create(shape);
            _cursors[shape] = cursor;
        }
        ProtectedCursor = cursor;
    }
}

/// <summary>支持按交互状态动态切换光标的 Grid（Border 为 sealed，无法继承）。</summary>
internal sealed partial class CursorGrid : Grid
{
    private readonly Dictionary<InputSystemCursorShape, InputSystemCursor> _cursors = [];
    private InputSystemCursorShape? _currentShape;

    public void SetCursor(InputSystemCursorShape shape)
    {
        if (_currentShape == shape) return;
        _currentShape = shape;
        if (!_cursors.TryGetValue(shape, out var cursor))
        {
            cursor = InputSystemCursor.Create(shape);
            _cursors[shape] = cursor;
        }
        ProtectedCursor = cursor;
    }
}
