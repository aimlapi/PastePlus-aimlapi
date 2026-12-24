using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Shapes;
using PastePlus.Core.Records;
using PastePlus.Core.Services;
using Windows.UI;
using Windows.UI.Text;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

/// <summary>
/// 内容是在哪里复制的（mac SourceApplicationBadge）：应用的名字；从其他设备同步过来的，前面加一个那台设备颜色的圆点。
/// </summary>
internal sealed class SourceBadge
{
    private readonly SourceApp _source;
    private readonly SyncController? _sync;
    private readonly Ellipse? _dot;
    private readonly TextBlock _text;
    private SyncDevices? _shown;
    private string? _time;

    public SourceBadge(SourceApp source, SyncController? sync, Color ink, FontWeight? weight = null, string? time = null)
    {
        _source = source;
        _sync = sync;
        _text = Label("", 10, ink, weight);
        Element = new Grid { ColumnSpacing = 5 };
        Element.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Element.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        if (source.Device is null)
        {
            Grid.SetColumnSpan(_text, 2);
        }
        else
        {
            _dot = DeviceDot(7);
            Element.Children.Add(_dot);
            Grid.SetColumn(_text, 1);
        }
        Element.Children.Add(_text);
        Refresh(time);
    }

    public Grid Element { get; }

    /// <summary>设备改了名字或颜色，或者时间过去了。没有变化时什么也不做。</summary>
    /// <param name="time">跟在名字后面的相对时间，不给就不写。</param>
    public void Refresh(string? time = null)
    {
        var devices = _sync?.Devices ?? SyncDevices.None;
        if (ReferenceEquals(devices, _shown) && time == _time) return;
        (_shown, _time) = (devices, time);
        var label = devices.Label(_source);
        _text.Text = time is null ? devices.Title(_source) : $"{devices.Title(_source)} · {time}";
        if (_dot is not null) _dot.Fill = Palette.Brush(Palette.GroupColor(devices.ColorOf(_source.Device!)));
        ToolTipService.SetToolTip(Element, label.Length == 0 ? L("未记录来源应用", "Source app not recorded") : label);
        AutomationProperties.SetName(_text, time is null ? label : $"{label} · {time}");
    }

    /// <summary>代表一台设备的小圆点。</summary>
    private static Ellipse DeviceDot(double side) => new()
    {
        Width = side, Height = side, VerticalAlignment = VerticalAlignment.Center,
        // 卡片本身可能就是这种颜色（复制的是颜色值时），描一圈才看得见。
        Stroke = Palette.Brush(Color.FromArgb(255, 255, 255, 255), 0.55), StrokeThickness = 0.75,
    };
}
