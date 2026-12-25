using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Shapes;
using PastePlus.Core.Models;
using Windows.UI;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

/// <summary>一排可以选的预设色，收藏夹和同步设备共用（mac PaletteSwatch）。</summary>
internal sealed class PaletteSwatches
{
    private readonly Palette _palette;
    private readonly List<Border> _rings = [];
    private int _selected = -1;

    /// <param name="count">只列出预设色里的前几种。</param>
    public PaletteSwatches(Palette palette, int count, int selected, Action<int>? picked = null)
    {
        _palette = palette;
        for (var i = 0; i < count; i++)
        {
            var index = i;
            var ring = new Border
            {
                Width = 24, Height = 24, CornerRadius = new CornerRadius(12), BorderThickness = new Thickness(2),
                Child = new Ellipse { Width = 18, Height = 18, Fill = Palette.Brush(Palette.GroupColor(index)) },
            };
            var button = PlainButton(palette, ring);
            button.CornerRadius = new CornerRadius(12);
            button.Click += (_, _) =>
            {
                Selected = index;
                picked?.Invoke(index);
            };
            var name = IsEnglish ? ClipboardGroupPalette.Names[index] : $"{ClipboardGroupPalette.Names[index]}色";
            ToolTipService.SetToolTip(button, name);
            AutomationProperties.SetName(button, name);
            _rings.Add(ring);
            Element.Children.Add(button);
        }
        Selected = selected;
    }

    public StackPanel Element { get; } = new() { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };

    public int Selected
    {
        get => _selected;
        set
        {
            if (value == _selected) return;
            _selected = value;
            for (var i = 0; i < _rings.Count; i++)
            {
                _rings[i].BorderBrush = Palette.Brush(i == value ? Palette.Alpha(_palette.TextPrimary, 0.9) : Color.FromArgb(0, 0, 0, 0));
            }
        }
    }
}
