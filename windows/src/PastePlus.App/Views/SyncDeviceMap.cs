using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.UI.Xaml.Shapes;
using PastePlus.Core.Presentation;
using PastePlus.Core.Services;
using PastePlus.Sync;
using Windows.Foundation;
using Windows.UI;
using Windows.UI.ViewManagement;
using static PastePlus.App.Views.PanelControls;
using Path = Microsoft.UI.Xaml.Shapes.Path;

namespace PastePlus.App.Views;

/// <summary>
/// 「我的设备」：左边是这台电脑，右边是其他设备，中间的线就是它们之间的连接（mac SyncDeviceMap.swift）。
/// 状态一直在变，所以只在设备有增减时重建，其他时候原地更新，动画才不会断。
/// </summary>
internal sealed class SyncDeviceMap
{
    private const double OwnWidth = 118;
    private const double Gap = 60;

    private readonly Palette _palette;
    private readonly Action<string, string> _edit;
    private readonly Action<SyncDeviceStatus> _remove;
    private readonly bool _animates = new UISettings().AnimationsEnabled;
    private readonly Canvas _lines = new() { IsHitTestVisible = false };
    private readonly StackPanel _others = new() { Spacing = 16, VerticalAlignment = VerticalAlignment.Center };
    private readonly SyncDeviceTile _own;
    private readonly TextBlock _ownName;
    private readonly Dictionary<string, Row> _rows = new(StringComparer.Ordinal);
    private readonly Border _vacantTile;
    private readonly TextBlock _vacantTitle;
    private readonly TextBlock _vacantHint;
    private readonly Grid _vacancy;
    private readonly SyncLinkLine _vacantLine;
    private SyncStatus _status = SyncStatus.Empty;
    private bool _isOn;

    /// <summary>右边的一台设备。</summary>
    private sealed record Row(SyncDeviceTile Tile, TextBlock Name, TextBlock Detail, Button Remove, SyncLinkLine Line, Grid Element)
    {
        public required SyncDeviceStatus Device { get; set; }
    }

    public SyncDeviceMap(Palette palette, Action<string, string> edit, Action<SyncDeviceStatus> remove)
    {
        _palette = palette;
        _edit = edit;
        _remove = remove;
        _own = new SyncDeviceTile(palette, SyncPlatform.Windows, 44, _animates);
        _ownName = Name("");
        _ownName.HorizontalAlignment = HorizontalAlignment.Center;
        var caption = Label(L("这台电脑", "This computer"), 11, palette.TextMuted, FontWeights.Medium);
        caption.HorizontalAlignment = HorizontalAlignment.Center;
        var rename = EditButton(() => (_status.DeviceId, _status.DeviceName));
        rename.HorizontalAlignment = HorizontalAlignment.Center;
        var own = new StackPanel
        {
            Width = OwnWidth, Spacing = 7, VerticalAlignment = VerticalAlignment.Center,
            Children = { _own.Element, new StackPanel { Spacing = 1, Children = { _ownName, caption } }, rename },
        };

        // 还没有其他设备时，右边留一个空位。
        _vacantTile = new Border
        {
            Width = 38, Height = 38, VerticalAlignment = VerticalAlignment.Center,
            Child = new Grid
            {
                Children =
                {
                    new Rectangle
                    {
                        RadiusX = Corner(38), RadiusY = Corner(38), Stroke = Palette.Brush(palette.TextDim, 0.6), StrokeThickness = 1.2, StrokeDashArray = [3.3, 3.3],
                    },
                    Centered(Glyph(Icons.Laptop, 16, palette.TextDim)),
                },
            },
        };
        _vacantTitle = Name("");
        _vacantHint = Detail(L("点「添加设备」，再到另一台电脑上加入", "Click Add Device, then join from the other computer"));
        _vacancy = Line(_vacantTile, new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center, Children = { _vacantTitle, _vacantHint } });
        _vacantLine = new SyncLinkLine(palette, _lines, _animates, () => { });

        var layout = new Grid { ColumnSpacing = Gap, Padding = new Thickness(12, 18, 16, 18) };
        layout.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        layout.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        Grid.SetColumn(_others, 1);
        layout.Children.Add(own);
        layout.Children.Add(_others);
        Element = new Grid { Children = { _lines, layout } };
        // 一行里的说明换行、设备增减都会让位置变，线要跟着走。
        layout.SizeChanged += (_, _) => PlaceLines();
        _others.SizeChanged += (_, _) => PlaceLines();
        // 离开这一页后不留着还在跑的动画。
        Element.Unloaded += (_, _) =>
        {
            foreach (var row in _rows.Values) row.Line.Stop();
            _vacantLine.Stop();
        };
    }

    public Grid Element { get; }

    /// <param name="isOn">这台电脑开着同步。</param>
    /// <param name="isWaiting">正等着另一台电脑来连，或者用恢复码加入后还在找。</param>
    public void Update(SyncStatus status, bool isOn, bool isWaiting)
    {
        (_status, _isOn) = (status, isOn);
        var ownColor = Palette.GroupColor(status.DeviceColor);
        _own.Update(ownColor, isOn ? SyncDeviceLight.On : SyncDeviceLight.Off);
        _ownName.Text = status.DeviceName;
        ToolTipService.SetToolTip(_ownName, status.DeviceName);

        if (!_rows.Keys.SequenceEqual(status.Devices.Select(device => device.Id)) || _others.Children.Count == 0) Rebuild(status.Devices);
        foreach (var device in status.Devices)
        {
            var row = _rows[device.Id];
            var color = Palette.GroupColor(device.Color);
            row.Device = device;
            row.Tile.Update(color, device.IsConnected ? SyncDeviceLight.On : device.Connection == SyncConnection.Connecting ? SyncDeviceLight.Waiting : SyncDeviceLight.Off);
            row.Name.Text = device.Name;
            ToolTipService.SetToolTip(row.Name, device.Name);
            row.Remove.IsEnabled = isOn;
            row.Line.Update(device.IsConnected, device.Connection == SyncConnection.Connecting, ownColor, color);
        }
        _vacantTitle.Text = isWaiting ? L("正在等另一台电脑", "Waiting for another computer") : L("还没有其他设备", "No other devices yet");
        _vacantHint.Visibility = isWaiting ? Visibility.Collapsed : Visibility.Visible;
        _vacantLine.Update(isConnected: false, isConnecting: isWaiting, ownColor, ownColor);
        RefreshTimes();
    }

    /// <summary>「刚刚还连着」「5 分钟前」会随时间变化。</summary>
    public void RefreshTimes()
    {
        foreach (var row in _rows.Values) row.Detail.Text = _isOn ? Describe(row.Device) : L("没有连接", "Not connected");
    }

    /// <summary>有一份内容正在走：一个点沿着连线移动，到了那头荡开一圈。</summary>
    public void Show(SyncPulse pulse)
    {
        if (!_animates || !_rows.TryGetValue(pulse.DeviceId, out var row)) return;
        var target = pulse.IsOutgoing ? row.Tile : _own;
        row.Line.Carry(pulse.IsOutgoing, Palette.GroupColor(pulse.IsOutgoing ? _status.DeviceColor : row.Device.Color), target.Ripple);
    }

    private void Rebuild(IReadOnlyList<SyncDeviceStatus> devices)
    {
        // 还在的设备沿用原来的一行，新来的那台才有连上的动画。
        var kept = new Dictionary<string, Row>(_rows, StringComparer.Ordinal);
        _rows.Clear();
        _others.Children.Clear();
        foreach (var device in devices)
        {
            if (!kept.Remove(device.Id, out var row)) row = Build(device);
            _rows[device.Id] = row;
            _others.Children.Add(row.Element);
        }
        foreach (var row in kept.Values) row.Line.Remove();
        if (devices.Count == 0) _others.Children.Add(_vacancy);
        _vacantLine.IsVisible = devices.Count == 0;
    }

    private Row Build(SyncDeviceStatus device)
    {
        var tile = new SyncDeviceTile(_palette, device.Platform, 38, _animates);
        var (name, detail) = (Name(device.Name), Detail(""));
        var texts = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center, Children = { name, detail } };
        var remove = ToolButton(_palette, Icons.Delete, L("移除", "Remove"), () => _remove(_rows[device.Id].Device));
        var buttons = new StackPanel
        {
            Orientation = Orientation.Horizontal, Spacing = 6, VerticalAlignment = VerticalAlignment.Center,
            Children = { EditButton(() => (device.Id, _rows[device.Id].Device.Name)), remove },
        };
        return new Row(tile, name, detail, remove, new SyncLinkLine(_palette, _lines, _animates, tile.Ripple), Line(tile.Element, texts, buttons)) { Device = device };
    }

    private Button EditButton(Func<(string Id, string Name)> device) => ToolButton(_palette, Icons.Edit, L("改名、换颜色", "Rename or Change Color"), () =>
    {
        var (id, name) = device();
        _edit(id, name);
    });

    private void PlaceLines()
    {
        if (_own.Element.ActualWidth == 0) return;
        var own = Bounds(_own.Element);
        foreach (var row in _rows.Values)
        {
            if (row.Tile.Element.ActualWidth > 0) row.Line.Place(own, Bounds(row.Tile.Element));
        }
        if (_rows.Count == 0 && _vacantTile.ActualWidth > 0) _vacantLine.Place(own, Bounds(_vacantTile));
    }

    private Rect Bounds(FrameworkElement tile) => tile.TransformToVisual(_lines).TransformBounds(new Rect(0, 0, tile.ActualWidth, tile.ActualHeight));

    private TextBlock Name(string text) => Label(text, 13, _palette.TextPrimary, FontWeights.Medium);

    private TextBlock Detail(string text)
    {
        var label = Label(text, 11, _palette.TextMuted, FontWeights.Medium);
        label.TextWrapping = TextWrapping.Wrap;
        return label;
    }

    private static Grid Line(FrameworkElement tile, FrameworkElement texts, FrameworkElement? trailing = null)
    {
        var line = new Grid { ColumnSpacing = 12, MinHeight = 44 };
        line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        line.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        line.Children.Add(tile);
        Grid.SetColumn(texts, 1);
        line.Children.Add(texts);
        if (trailing is not null)
        {
            Grid.SetColumn(trailing, 2);
            line.Children.Add(trailing);
        }
        return line;
    }

    private double Corner(double side) => SyncDeviceTile.Corner(_palette, side);

    private static FrameworkElement Centered(FrameworkElement element)
    {
        (element.HorizontalAlignment, element.VerticalAlignment) = (HorizontalAlignment.Center, VerticalAlignment.Center);
        return element;
    }

    private static string Describe(SyncDeviceStatus device)
    {
        switch (device.Connection)
        {
            case SyncConnection.Lan: return L("已连接 · 局域网", "Connected · Local network");
            case SyncConnection.Tailscale: return L("已连接 · 通过 Tailscale", "Connected · Through Tailscale");
            case SyncConnection.Other: return L("已连接", "Connected");
            case SyncConnection.Connecting: return L("正在连接…", "Connecting…");
            case SyncConnection.Stopped: return L("那边关了同步，或者退出了 PastePlus", "Sync is off there, or PastePlus isn't running");
            default:
                if (device.LastSeen is not { } lastSeen) return L("还没有连上过", "Not connected yet");
                var now = DateTimeOffset.UtcNow;
                if (now - lastSeen < TimeSpan.FromMinutes(1)) return L("离线 · 刚刚还连着", "Offline · Connected moments ago");
                var ago = TimeLabel.Format(lastSeen, now);
                return L($"离线 · 上次连接：{ago}", $"Offline · Last connected {ago}");
        }
    }
}

internal enum SyncDeviceLight { On, Waiting, Off }

/// <summary>一台设备的图标：底色是它的颜色，右下角的灯表示有没有连着。</summary>
internal sealed class SyncDeviceTile
{
    private readonly Palette _palette;
    private readonly bool _animates;
    private readonly Border _surface;
    private readonly FontIcon _glyph;
    private readonly Ellipse _lamp;
    private readonly Border _ripple;
    private readonly ScaleTransform _scale = new();
    private SyncDeviceLight? _light;

    /// <param name="lamp">右下角的灯有多大。</param>
    public SyncDeviceTile(Palette palette, SyncPlatform platform, double side, bool animates, double lamp = 11)
    {
        _palette = palette;
        _animates = animates;
        var corner = new CornerRadius(Corner(palette, side));
        _glyph = Glyph(platform == SyncPlatform.Mac ? Icons.Laptop : Icons.Desktop, side * 0.45, palette.TextPrimary);
        (_glyph.HorizontalAlignment, _glyph.VerticalAlignment) = (HorizontalAlignment.Center, VerticalAlignment.Center);
        _surface = new Border { CornerRadius = corner, BorderThickness = new Thickness(1), Child = _glyph };
        _ripple = new Border
        {
            CornerRadius = corner, BorderThickness = new Thickness(1.5), Opacity = 0, IsHitTestVisible = false,
            RenderTransform = _scale, RenderTransformOrigin = new Point(0.5, 0.5),
        };
        _lamp = new Ellipse
        {
            Width = lamp, Height = lamp, Margin = new Thickness(0, 0, -lamp * 0.27, -lamp * 0.27), HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom,
            Stroke = Palette.Brush(palette.BgElevated), StrokeThickness = 1.5,
        };
        if (animates) _surface.OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromSeconds(0.25) };
        Element = new Grid
        {
            Width = side, Height = side, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
            Children = { _surface, _ripple, _lamp },
        };
        // 旁边的文字已经说了同样的事。
        AutomationProperties.SetAccessibilityView(Element, AccessibilityView.Raw);
    }

    public Grid Element { get; }

    public bool ShowsLamp { set => _lamp.Visibility = value ? Visibility.Visible : Visibility.Collapsed; }

    public static double Corner(Palette palette, double side) => Math.Min(side * 0.29, palette.ControlCorner);

    public void Update(Color color, SyncDeviceLight light)
    {
        var shown = light == SyncDeviceLight.Off ? Fade(color) : color;
        _glyph.Foreground = Palette.Brush(shown);
        _surface.Background = Palette.Brush(shown, 0.14);
        _surface.BorderBrush = Palette.Brush(shown, 0.28);
        _surface.Opacity = light == SyncDeviceLight.Off ? 0.7 : 1;
        _ripple.BorderBrush = Palette.Brush(color);
        _lamp.Fill = Palette.Brush(light switch { SyncDeviceLight.On => _palette.Success, SyncDeviceLight.Waiting => _palette.Warning, _ => _palette.TextDim });
        _light = light;
    }

    /// <summary>连线画到了，或者有内容送到，荡开一圈。</summary>
    public void Ripple()
    {
        if (!_animates || _light != SyncDeviceLight.On) return;
        var story = new Storyboard();
        Add(_scale, "ScaleX", 1, 1.42);
        Add(_scale, "ScaleY", 1, 1.42);
        Add(_ripple, "Opacity", 0.65, 0);
        story.Begin();

        void Add(DependencyObject target, string property, double from, double to)
        {
            var animation = new DoubleAnimation
            {
                From = from, To = to, Duration = new Duration(TimeSpan.FromSeconds(0.6)), EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut },
            };
            Storyboard.SetTarget(animation, target);
            Storyboard.SetTargetProperty(animation, property);
            story.Children.Add(animation);
        }
    }

    /// <summary>没连上时颜色淡到接近灰色，仍然认得出是哪种。</summary>
    private static Color Fade(Color color)
    {
        var gray = 0.299 * color.R + 0.587 * color.G + 0.114 * color.B;
        byte Mix(byte channel) => (byte)(gray + (channel - gray) * 0.25);
        return Color.FromArgb(color.A, Mix(color.R), Mix(color.G), Mix(color.B));
    }
}

/// <summary>两台设备之间的连线：没连上时是虚线，正在连接时虚线往前走，连上后从这台电脑画过去变成实线。</summary>
internal sealed class SyncLinkLine
{
    private const double Thickness = 2;

    private readonly Canvas _canvas;
    private readonly bool _animates;
    private readonly Action _drawn;
    private readonly Path _dashes;
    private readonly Path _solid;
    private readonly Brush _idle;
    private readonly Brush _busy;
    private Storyboard? _marching;
    private Storyboard? _drawing;
    private Point _start;
    private Point _end;
    private (Color Own, Color Other) _colors;
    private bool? _isConnected;
    private bool _isConnecting;
    private bool _isPlaced;
    /// <summary>连上时线还没有摆好位置，摆好后再画过去。</summary>
    private bool _isDrawingDue;

    /// <param name="drawn">画到了另一台。</param>
    public SyncLinkLine(Palette palette, Canvas canvas, bool animates, Action drawn)
    {
        _drawn = drawn;
        _canvas = canvas;
        _animates = animates;
        _idle = Palette.Brush(palette.TextDim, 0.7);
        _busy = Palette.Brush(palette.Warning);
        _dashes = new Path { StrokeThickness = 1.5, StrokeDashArray = [1, 4], StrokeDashCap = PenLineCap.Round, Stroke = _idle };
        _solid = new Path { StrokeThickness = Thickness, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round, StrokeDashCap = PenLineCap.Round, Opacity = 0 };
        foreach (var path in new[] { _dashes, _solid })
        {
            if (animates) path.OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromSeconds(0.3) };
            canvas.Children.Add(path);
        }
    }

    public bool IsVisible
    {
        set => _dashes.Visibility = _solid.Visibility = value ? Visibility.Visible : Visibility.Collapsed;
    }

    public void Update(bool isConnected, bool isConnecting, Color own, Color other)
    {
        if (_colors != (own, other))
        {
            _colors = (own, other);
            PaintSolid();
        }
        if (_isConnecting != isConnecting)
        {
            _isConnecting = isConnecting;
            _dashes.Stroke = isConnecting ? _busy : _idle;
            _marching?.Stop();
            _marching = isConnecting && _animates ? Animate(_dashes, 5, 0, 0.5, null, forever: true) : null;
        }
        if (_isConnected == isConnected) return;
        // 打开页面时就连着的，也从头画一遍，一眼看得出连线。
        _isConnected = isConnected;
        _dashes.Opacity = isConnected ? 0 : 1;
        _solid.Opacity = isConnected ? 1 : 0;
        _isDrawingDue = isConnected && _animates;
        DrawIfDue();
    }

    public void Place(Rect own, Rect other)
    {
        var (start, end) = (new Point(own.Right + 9, own.Top + own.Height / 2), new Point(other.Left - 9, other.Top + other.Height / 2));
        if (_isPlaced && start == _start && end == _end) return;
        (_start, _end, _isPlaced) = (start, end, true);
        // 一份几何只能给一条线用。
        _dashes.Data = Curve();
        _solid.Data = Curve();
        PaintSolid();
        DrawIfDue();
    }

    /// <summary>一个点沿着线走一趟。</summary>
    public void Carry(bool isOutgoing, Color color, Action arrived)
    {
        if (!_isPlaced) return;
        var position = new TranslateTransform();
        var dot = new Grid
        {
            Width = 16, Height = 16, RenderTransform = position,
            Children = { new Ellipse { Fill = Palette.Brush(color, 0.25) }, new Ellipse { Width = 8, Height = 8, Fill = Palette.Brush(color) } },
        };
        DoubleAnimationUsingKeyFrames x = new(), y = new();
        const int steps = 24;
        for (var step = 0; step <= steps; step++)
        {
            var time = (double)step / steps;
            var eased = time * time * (3 - 2 * time);
            var point = PointAt(isOutgoing ? eased : 1 - eased);
            var at = KeyTime.FromTimeSpan(TimeSpan.FromSeconds(time * 0.7));
            x.KeyFrames.Add(new LinearDoubleKeyFrame { KeyTime = at, Value = point.X - 8 });
            y.KeyFrames.Add(new LinearDoubleKeyFrame { KeyTime = at, Value = point.Y - 8 });
        }
        Storyboard.SetTarget(x, position);
        Storyboard.SetTargetProperty(x, "X");
        Storyboard.SetTarget(y, position);
        Storyboard.SetTargetProperty(y, "Y");
        var story = new Storyboard { Children = { x, y } };
        story.Completed += (_, _) =>
        {
            _canvas.Children.Remove(dot);
            arrived();
        };
        _canvas.Children.Add(dot);
        story.Begin();
    }

    public void Stop()
    {
        _marching?.Stop();
        _drawing?.Stop();
    }

    public void Remove()
    {
        Stop();
        _canvas.Children.Remove(_dashes);
        _canvas.Children.Remove(_solid);
    }

    private void DrawIfDue()
    {
        if (!_isDrawingDue || !_isPlaced) return;
        _isDrawingDue = false;
        // 虚线的一段和整条线一样长，让它从头往前挪，看起来就是画过去的。长度以线宽为单位。
        var length = Length() / Thickness + 1;
        _solid.StrokeDashArray = [length, length];
        _drawing = Animate(_solid, length, 0, 0.6, new CubicEase { EasingMode = EasingMode.EaseInOut }, forever: false);
        _drawing.Completed += (_, _) =>
        {
            _solid.StrokeDashArray = [];
            _drawn();
        };
    }

    private static Storyboard Animate(Path path, double from, double to, double seconds, EasingFunctionBase? easing, bool forever)
    {
        var animation = new DoubleAnimation
        {
            From = from, To = to, Duration = new Duration(TimeSpan.FromSeconds(seconds)), EasingFunction = easing, EnableDependentAnimation = true,
            RepeatBehavior = forever ? RepeatBehavior.Forever : new RepeatBehavior(1),
        };
        Storyboard.SetTarget(animation, path);
        Storyboard.SetTargetProperty(animation, "StrokeDashOffset");
        var story = new Storyboard { Children = { animation } };
        story.Begin();
        return story;
    }

    private void PaintSolid()
    {
        // 两台一样高时线是平的，按外框定位的渐变会失效，所以用绝对坐标。形状上的绝对坐标从它自己的左上角算起，不是画布的。
        _solid.Stroke = new LinearGradientBrush
        {
            MappingMode = BrushMappingMode.Absolute, StartPoint = new Point(0, 0), EndPoint = new Point(_end.X - _start.X, 0),
            GradientStops = { new GradientStop { Color = _colors.Own, Offset = 0 }, new GradientStop { Color = _colors.Other, Offset = 1 } },
        };
    }

    private double Middle => (_start.X + _end.X) / 2;

    private PathGeometry Curve() => new()
    {
        Figures =
        {
            new PathFigure
            {
                StartPoint = _start, IsClosed = false, IsFilled = false,
                Segments = { new BezierSegment { Point1 = new Point(Middle, _start.Y), Point2 = new Point(Middle, _end.Y), Point3 = _end } },
            },
        },
    };

    private Point PointAt(double progress)
    {
        var (t, u) = (progress, 1 - progress);
        var (a, b, c, d) = (u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t);
        return new Point(a * _start.X + (b + c) * Middle + d * _end.X, (a + b) * _start.Y + (c + d) * _end.Y);
    }

    private double Length()
    {
        var (length, last) = (0.0, _start);
        for (var step = 1; step <= 32; step++)
        {
            var next = PointAt(step / 32.0);
            length += Math.Sqrt((next.X - last.X) * (next.X - last.X) + (next.Y - last.Y) * (next.Y - last.Y));
            last = next;
        }
        return length;
    }
}
