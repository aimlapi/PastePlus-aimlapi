using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using PastePlus.Core.Presentation;
using PastePlus.Core.Services;
using Windows.Foundation;
using Windows.UI;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

/// <summary>
/// 内容还在发送、工具栏却已经回来了：进度显示在原来那张卡片或那一行的右下角。送到后打勾，停一下再消失。
/// 对应 mac 的 OutgoingBadge。
/// </summary>
internal sealed class OutgoingBadge
{
    /// <summary>进度圈的直径，算到描边的中线。</summary>
    private const double RingSide = 11;
    private const double MarkSide = 14;

    private readonly Palette _palette;
    private readonly SyncController _sync;
    private readonly Guid _record;
    private readonly bool _isCompact;
    private readonly Ellipse _track = new() { Width = RingSide + 2, Height = RingSide + 2, StrokeThickness = 2, Opacity = 0.24 };
    private readonly Polyline _done = new()
    {
        Width = RingSide, Height = RingSide, StrokeThickness = 2, StrokeLineJoin = PenLineJoin.Round, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round,
    };
    private readonly Grid _ring;
    private readonly FontIcon _mark;
    private readonly ScaleTransform _markZoom = new();
    private readonly TextBlock _name;
    private readonly TextBlock _text;
    private readonly ScaleTransform _zoom = new();
    private OutgoingPhase? _phase;

    /// <param name="isCompact">列表里的一行位置小，只写百分比。</param>
    public OutgoingBadge(Palette palette, SyncController sync, Guid record, bool isCompact)
    {
        (_palette, _sync, _record, _isCompact) = (palette, sync, record, isCompact);
        _ring = new Grid { Children = { _track, _done } };
        foreach (var part in new FrameworkElement[] { _track, _done }) (part.HorizontalAlignment, part.VerticalAlignment) = (HorizontalAlignment.Center, VerticalAlignment.Center);
        _mark = Glyph(Icons.Completed, 13, palette.Success);
        (_mark.HorizontalAlignment, _mark.VerticalAlignment) = (HorizontalAlignment.Center, VerticalAlignment.Center);
        (_mark.RenderTransform, _mark.RenderTransformOrigin) = (_markZoom, new Point(0.5, 0.5));
        _name = Label("", 10.5, palette.TextPrimary, FontWeights.SemiBold);
        _name.MaxWidth = 84;
        _text = Label("", 10.5, palette.TextPrimary, FontWeights.SemiBold);
        Typography.SetNumeralAlignment(_text, FontNumeralAlignment.Tabular);
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4, VerticalAlignment = VerticalAlignment.Center };
        row.Children.Add(new Grid { Width = MarkSide, Height = MarkSide, Children = { _ring, _mark } });
        foreach (var label in new[] { _name, _text })
        {
            label.VerticalAlignment = VerticalAlignment.Center;
            row.Children.Add(label);
        }
        Element = new Border
        {
            Height = 22, Padding = new Thickness(5, 0, isCompact ? 6 : 8, 0), CornerRadius = new CornerRadius(palette.ControlCorner > 0 ? 11 : 0),
            Background = Palette.Brush(Palette.OpaqueComposite(palette.BgElevated, palette.BgBase)), BorderThickness = new Thickness(1),
            HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom,
            RenderTransform = _zoom, RenderTransformOrigin = new Point(1, 1), IsHitTestVisible = false, Opacity = 0, Child = row,
        };
    }

    public Border Element { get; }

    /// <summary>这条记录的进度该不该显示在卡片上。</summary>
    public static bool IsNeeded(SyncController? sync, Guid record) => sync?.Outgoing.ForRecord(record) is { ShowsOnCards: true };

    public void Refresh()
    {
        var delivery = _sync.Outgoing.ForRecord(_record) is { ShowsOnCards: true } found ? found : null;
        var phase = delivery?.PhaseOf(_record);
        if (delivery is null || phase is null or OutgoingPhase.Cancelled)
        {
            if (_phase is null) return;
            _phase = null;
            Motion.To(Element, "Opacity", 0, 0.16);
            return;
        }
        var name = _sync.Devices.NameOf(delivery.DeviceId) ?? delivery.DeviceName;
        var isMoving = !phase.Value.IsFinished();
        if (_phase != phase)
        {
            if (_phase is null) Appear();
            Show(phase.Value, Palette.GroupColor(_sync.Devices.ColorOf(delivery.DeviceId)));
            _phase = phase;
        }
        var text = phase switch
        {
            OutgoingPhase.Sending => $"{(int)(delivery.FractionOf(_record) * 100)}%",
            OutgoingPhase.Waiting => L($"等「{name}」连上", $"Waiting for {name}"),
            OutgoingPhase.Delivered => L("已送到", "Delivered"),
            _ => L("没有送到", "Not delivered"),
        };
        _name.Text = name;
        _name.Visibility = phase == OutgoingPhase.Sending && !_isCompact ? Visibility.Visible : Visibility.Collapsed;
        _text.Text = text;
        _text.Visibility = !_isCompact || phase == OutgoingPhase.Sending ? Visibility.Visible : Visibility.Collapsed;
        _text.MaxWidth = 130;
        AutomationProperties.SetName(Element, $"{name} {text}");
        if (!isMoving) return;
        var points = new PointCollection();
        foreach (var (x, y) in DeviceBarRing.Points(RingSide, RingSide / 2, Math.Max(0.03, delivery.FractionOf(_record)))) points.Add(new Point(x, y));
        _done.Points = points;
    }

    private void Appear()
    {
        Motion.To(Element, "Opacity", 1, 0.16);
        if (!Motion.IsEnabled) return;
        foreach (var axis in new[] { "ScaleX", "ScaleY" }) Motion.To(_zoom, axis, 1, 0.3, Motion.Spring(), from: 0.85);
    }

    private void Show(OutgoingPhase phase, Color color)
    {
        var (glyph, ink) = phase switch
        {
            OutgoingPhase.Delivered => (Icons.Completed, _palette.Success),
            OutgoingPhase.Failed => (Icons.Warning, _palette.Danger),
            _ => ("", color),
        };
        Element.BorderBrush = Palette.Brush(ink, 0.55);
        _track.Stroke = _done.Stroke = Palette.Brush(color);
        _done.Opacity = phase == OutgoingPhase.Waiting ? 0.4 : 1;
        _ring.Visibility = glyph.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        _mark.Visibility = glyph.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
        if (glyph.Length == 0) return;
        (_mark.Glyph, _mark.Foreground) = (glyph, Palette.Brush(ink));
        if (!Motion.IsEnabled) return;
        foreach (var axis in new[] { "ScaleX", "ScaleY" }) Motion.To(_markZoom, axis, 1, 0.32, Motion.Spring(), from: 0.4);
    }
}
