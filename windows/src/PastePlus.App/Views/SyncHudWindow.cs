using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using PastePlus.Core.Services;
using PastePlus.Native.Windowing;
using PastePlus.Sync;
using Windows.Foundation;
using Windows.Graphics;
using Windows.UI;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

/// <summary>
/// 屏幕右上角的小卡片（mac SyncHUDController 的窗口部分）：等用户决定的大文件、比较慢的传输和提示。
/// 不抢焦点，也不出声；没有内容时隐藏。显示什么由 <see cref="SyncHud"/> 决定。
/// </summary>
internal sealed class SyncHudWindow : Window
{
    private const double CardWidth = 348;
    private const double ScreenMargin = 12;
    private const double ProgressWidth = CardWidth - 2 - 12 * 2;
    /// <summary>最多同时显示几份正在传的内容，再多只写个数。</summary>
    private const int MaximumTransfers = 3;

    private sealed record Card(string Key, Border Element, Action<SyncTransferStatus>? Update = null, Action? Refresh = null);

    private readonly SyncHud _hud;
    private readonly Func<string, Color> _colorOf;
    private readonly StackPanel _cards = new()
    {
        Width = CardWidth, Spacing = 8, HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top,
    };
    private readonly List<Card> _shown = [];
    private Palette _palette;
    private RectInt32 _frame;

    /// <param name="colorOf">设备的颜色。</param>
    public SyncHudWindow(SyncHud hud, Palette palette, Func<string, Color> colorOf)
    {
        _hud = hud;
        _colorOf = colorOf;
        _palette = palette;
        Title = L("PastePlus 同步", "PastePlus Sync");
        _cards.RequestedTheme = palette.ElementTheme;
        Content = new Grid { Background = Palette.Brush(Color.FromArgb(0, 0, 0, 0)), Children = { _cards } };

        var presenter = OverlappedPresenter.Create();
        presenter.SetBorderAndTitleBar(false, false);
        presenter.IsAlwaysOnTop = true;
        presenter.IsResizable = false;
        AppWindow.SetPresenter(presenter);
        WindowChrome.HideFromSwitchers(this);
        FloatingWindow.Prepare(this);
        WindowHelper.PreventActivation(Hwnd);
        this.WhenClosed(() => Content = null);
    }

    private nint Hwnd => Win32Interop.GetWindowFromWindowId(AppWindow.Id);

    public void ApplyTheme(Palette palette)
    {
        if (palette == _palette) return;
        _palette = palette;
        _cards.RequestedTheme = palette.ElementTheme;
        Rebuild();
    }

    public void ApplyLanguage() => Rebuild();

    private void Rebuild()
    {
        _shown.Clear();
        _cards.Children.Clear();
        Refresh();
    }

    /// <summary>让卡片和 <see cref="SyncHud"/> 里的一致。还在的卡片原样留着，否则按钮按下去还没松开就被换掉，点不中。</summary>
    public void Refresh()
    {
        var count = 0;
        foreach (var offer in _hud.Offers) Place(count++, $"offer {offer.Id}", key => OfferCard(key, offer));
        foreach (var transfer in _hud.Transfers.TakeLast(MaximumTransfers)) Place(count++, $"transfer {transfer.Id}", key => TransferCard(key, transfer)).Update?.Invoke(transfer);
        if (_hud.Transfers.Count - MaximumTransfers is > 0 and var more) Place(count++, $"more {more}", key => MoreCard(key, more));
        foreach (var delivery in _hud.Outgoing) Place(count++, $"outgoing {delivery.Id}", key => OutgoingCard(key, delivery)).Refresh?.Invoke();
        foreach (var message in _hud.Messages) Place(count++, $"message {message.Id}", key => MessageCard(key, message));
        while (_shown.Count > count) RemoveAt(count);
        if (count == 0) AppWindow.Hide(); else Fit();
    }

    private Card Place(int index, string key, Func<string, Card> create)
    {
        var current = _shown.FindIndex(index, card => card.Key == key);
        if (current < 0)
        {
            var card = create(key);
            _shown.Insert(index, card);
            _cards.Children.Insert(index, card.Element);
        }
        for (; current > index; current--) RemoveAt(index);
        return _shown[index];
    }

    private void RemoveAt(int index)
    {
        _shown.RemoveAt(index);
        _cards.Children.RemoveAt(index);
    }

    /// <summary>按内容的高度调整窗口，右上角不动。</summary>
    private void Fit()
    {
        _cards.Measure(new Size(CardWidth, double.PositiveInfinity));
        var isVisible = AppWindow.IsVisible;
        RectInt32 area;
        if (isVisible)
        {
            area = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Nearest).WorkArea;
        }
        else
        {
            var (x, y) = WindowHelper.CursorPosition();
            area = DisplayArea.GetFromPoint(new PointInt32(x, y), DisplayAreaFallback.Nearest).WorkArea;
            // 先挪到那块屏幕上，才能按它的缩放换算大小。
            AppWindow.Move(new PointInt32(area.X, area.Y));
        }
        var scale = WindowHelper.ScaleFor(Hwnd);
        var width = (int)Math.Ceiling(CardWidth * scale);
        var height = Math.Min((int)Math.Ceiling(_cards.DesiredSize.Height * scale), area.Height);
        var margin = (int)(ScreenMargin * scale);
        // 客户区外有一圈细框，显示后会裁掉。窗口要大出这一圈，否则卡片缺右边和底边。
        var (left, top, clientWidth, clientHeight) = WindowHelper.ClientRectInWindow(Hwnd);
        var frame = new RectInt32(
            area.X + area.Width - margin - width - left, area.Y + margin - top,
            width + AppWindow.Size.Width - clientWidth, height + AppWindow.Size.Height - clientHeight);
        if (isVisible && frame == _frame) return;
        _frame = frame;
        AppWindow.MoveAndResize(frame);
        if (!isVisible) AppWindow.Show(activateWindow: false);
        FloatingWindow.ClipToClient(this);
    }

    // ───────────── 卡片 ─────────────

    private Card OfferCard(string key, SyncEvent.Offered offer) => new(key, Surface(Row(
        SyncHud.Icon(offer.Summary), TitleText(L($"来自「{offer.Origin.DeviceName}」", $"From “{offer.Origin.DeviceName}”")), DetailText(SyncHud.Line(offer.Summary)),
        ActionPillButton(_palette, L("接收", "Receive"), null, () => _hud.Accept(offer.Id), prominent: true),
        CloseButton(L("忽略", "Ignore"), () => _hud.Dismiss(offer.Id)))));

    private Card TransferCard(string key, SyncTransferStatus first)
    {
        var id = first.Id;
        var title = TitleText("");
        var detail = DetailText("");
        var (track, fill) = ProgressBar(_palette.Accent);
        var row = Row(
            SyncHud.Icon(first.Summary), title, detail,
            ActionPillButton(_palette, L("取消", "Cancel"), null, () => _hud.Cancel(id)),
            CloseButton(L("收起，继续在后台接收", "Hide and keep receiving"), () => _hud.Hide(id)));
        var content = new StackPanel { Children = { row, track } };
        return new Card(key, Surface(content), transfer =>
        {
            title.Text = transfer.Phase == SyncTransferPhase.Waiting
                ? L($"「{transfer.Origin.DeviceName}」不在线", $"“{transfer.Origin.DeviceName}” is offline")
                : L($"正在接收 · {transfer.Origin.DeviceName}", $"Receiving · {transfer.Origin.DeviceName}");
            detail.Text = SyncHud.Progress(transfer);
            fill.Width = Math.Max(4, ProgressWidth * SyncHud.Fraction(transfer));
        });
    }

    /// <summary>用快捷键发出去的内容，从开始到有结果都是同一张卡片。</summary>
    private Card OutgoingCard(string key, OutgoingDelivery delivery)
    {
        var (title, detail, color) = (TitleText(""), DetailText(""), _colorOf(delivery.DeviceId));
        var (track, fill) = ProgressBar(color);
        var icon = Mark(SyncHud.Icon(delivery));
        var cancel = ActionPillButton(_palette, L("取消", "Cancel"), null, () => _hud.CancelDelivery(delivery));
        var content = new StackPanel { Children = { Row(icon, title, detail, cancel), track } };
        return new Card(key, Surface(content), Refresh: () =>
        {
            var isMoving = !delivery.Phase.IsFinished();
            (title.Text, detail.Text) = (SyncHud.Title(delivery), SyncHud.Detail(delivery));
            icon.Glyph = GlyphOf(SyncHud.Icon(delivery));
            icon.Foreground = Palette.Brush(delivery.Phase switch
            {
                OutgoingPhase.Delivered => _palette.Success,
                OutgoingPhase.Failed => _palette.Warning,
                OutgoingPhase.Cancelled => _palette.TextMuted,
                _ => color,
            });
            cancel.Visibility = track.Visibility = isMoving ? Visibility.Visible : Visibility.Collapsed;
            fill.Width = Math.Max(4, ProgressWidth * delivery.Fraction);
        });
    }

    private (Border Track, Border Fill) ProgressBar(Color color)
    {
        var corner = new CornerRadius(Math.Min(2, _palette.ControlCorner));
        var fill = new Border { Height = 4, CornerRadius = corner, HorizontalAlignment = HorizontalAlignment.Left, Background = Palette.Brush(color) };
        return (new Border
        {
            Width = ProgressWidth, Height = 4, CornerRadius = corner, Margin = new Thickness(0, 0, 0, 12), Background = Palette.Brush(_palette.TextMuted, 0.2), Child = fill,
        }, fill);
    }

    private Card MoreCard(string key, int count)
    {
        var label = Label(L($"另外还有 {count} 份在接收", $"Receiving {count} more"), 11.5, _palette.TextMuted, FontWeights.Medium);
        label.Margin = new Thickness(12, 6, 12, 6);
        return new Card(key, Surface(label));
    }

    private Card MessageCard(string key, SyncHud.Message message)
    {
        var close = CloseButton(L("关闭", "Close"), () => _hud.Dismiss(message));
        FrameworkElement[] actions = message.Action is null
            ? [close]
            : [ActionPillButton(_palette, message.Action is SyncHudAction.OpenSettings ? L("查看", "View") : L("查看文件", "Show File"), null, () => _hud.Perform(message)), close];
        return new Card(key, Surface(Row(message.Icon, TitleText(message.Title), message.Detail is null ? null : DetailText(message.Detail), actions)));
    }

    private TextBlock TitleText(string text)
    {
        var label = Label(text, 12.5, _palette.TextPrimary, FontWeights.SemiBold);
        label.TextWrapping = TextWrapping.Wrap;
        return label;
    }

    private TextBlock DetailText(string text)
    {
        var label = Label(text, 11.5, _palette.TextMuted);
        label.TextWrapping = TextWrapping.Wrap;
        label.MaxLines = 4;
        return label;
    }

    private Border CloseButton(string label, Action action)
    {
        var button = IconButton(_palette, Icons.Close, label, action);
        AutomationProperties.SetName(button, label);
        return button;
    }

    private FontIcon Mark(SyncHudIcon icon)
    {
        var glyph = Glyph(GlyphOf(icon), 14, icon == SyncHudIcon.Warning ? _palette.Warning : _palette.Accent);
        glyph.VerticalAlignment = VerticalAlignment.Center;
        return glyph;
    }

    private Grid Row(SyncHudIcon icon, TextBlock title, TextBlock? detail, params FrameworkElement[] actions) => Row(Mark(icon), title, detail, actions);

    private static Grid Row(FontIcon glyph, TextBlock title, TextBlock? detail, params FrameworkElement[] actions)
    {
        var texts = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center, Children = { title } };
        if (detail is not null) texts.Children.Add(detail);
        var row = new Grid { ColumnSpacing = 10, Padding = new Thickness(12, 10, 8, 10) };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.Children.Add(glyph);
        Grid.SetColumn(texts, 1);
        row.Children.Add(texts);
        foreach (var action in actions)
        {
            action.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(action, row.ColumnDefinitions.Count);
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.Children.Add(action);
        }
        return row;
    }

    /// <summary>不加阴影：透明分层窗口里合成阴影会画成深色块。流光玻璃的卡片底色是半透明的，这里合成不透明，免得和桌面混在一起。</summary>
    private Border Surface(UIElement content) => new()
    {
        CornerRadius = new CornerRadius(_palette.CardCorner),
        Background = Palette.Brush(Palette.OpaqueComposite(_palette.BgElevated, _palette.BgBase)),
        BorderBrush = Palette.Brush(_palette.Border),
        BorderThickness = new Thickness(1),
        Child = content,
    };

    private static string GlyphOf(SyncHudIcon icon) => icon switch
    {
        SyncHudIcon.Text => Icons.Text,
        SyncHudIcon.Image => Icons.Image,
        SyncHudIcon.File => Icons.Document,
        SyncHudIcon.Device => Icons.Desktop,
        SyncHudIcon.Done => Icons.Completed,
        SyncHudIcon.Update => Icons.Download,
        SyncHudIcon.Paused => Icons.Pause,
        SyncHudIcon.Send => Icons.Send,
        SyncHudIcon.Cancelled => Icons.Close,
        _ => Icons.Warning,
    };
}
