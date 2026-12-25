using Microsoft.UI;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using PastePlus.Core.Presentation;
using PastePlus.Core.Services;
using PastePlus.Native.Windowing;
using PastePlus.Sync;
using Windows.ApplicationModel.DataTransfer;
using Windows.Foundation;
using Windows.Graphics;
using Windows.Graphics.Imaging;
using Windows.UI;

namespace PastePlus.App.Views;

/// <summary>
/// 设备栏的窗口：盖在历史面板的工具栏上，不抢焦点。它比设备大一圈，发送时卡片也在它里面飞。
/// 晾衣架拖拽时整个面板会变淡、让鼠标穿过去，设备栏不能跟着变淡，也必须真正接住松手，所以单独是一个窗口。
/// </summary>
internal sealed class DeviceBarWindow : Window
{
    /// <summary>设备栏本身，坐标和 <see cref="DeviceBarLayout"/> 一致。</summary>
    private readonly Canvas _bar = new();
    private readonly Canvas _root = new() { Background = Palette.Brush(Color.FromArgb(0, 0, 0, 0)), AllowDrop = true };
    private readonly Image _card = new() { Stretch = Stretch.Fill, Opacity = 0, IsHitTestVisible = false };
    private readonly UiTimer _frames;
    private readonly List<DeviceChip> _chips = [];
    private Border? _backdrop;
    private DeviceBarLayout _layout = DeviceBarLayout.Strip([], 0, 0);
    private RectInt32 _screen;
    private double _scale = 1;
    private bool _isHeld;

    public DeviceBarWindow()
    {
        Title = L("PastePlus 发送到设备", "PastePlus Send to Device");
        _root.Children.Add(_bar);
        AutomationProperties.SetName(_bar, L("可以发送到的设备", "Devices to send to"));
        Content = _root;
        var presenter = OverlappedPresenter.Create();
        presenter.SetBorderAndTitleBar(false, false);
        presenter.IsAlwaysOnTop = true;
        presenter.IsResizable = false;
        AppWindow.SetPresenter(presenter);
        WindowChrome.HideFromSwitchers(this);
        FloatingWindow.Prepare(this);
        WindowHelper.PreventActivation(Hwnd);

        _frames = new UiTimer(DispatcherQueue, TimeSpan.FromMilliseconds(16), Step, repeating: true);
        _root.DragEnter += (_, args) => Track(args, isEntering: true);
        _root.DragOver += (_, args) => Track(args, isEntering: false);
        _root.DragLeave += (_, _) => Hover?.Invoke(-1);
        _root.Drop += (_, args) =>
        {
            args.AcceptedOperation = Drop?.Invoke(ChipAt(args)) == true ? DataPackageOperation.Copy : DataPackageOperation.None;
        };
        this.WhenClosed(() =>
        {
            _frames.Dispose();
            Content = null;
        });
    }

    /// <summary>拎着卡片停在第几台设备上，不在任何一台上时是 -1。返回松手能不能发。</summary>
    public Func<int, bool>? Hover { get; set; }

    /// <summary>在第几台设备上松了手。返回收不收。</summary>
    public Func<int, bool>? Drop { get; set; }

    /// <summary>停到设备上时卡片换成的小图，不挡住设备的名字。</summary>
    public SoftwareBitmap? HeldPicture { get; set; }

    public IReadOnlyList<DeviceChip> Chips => _chips;

    public bool IsShown => AppWindow.IsVisible && _chips.Count > 0;

    private nint Hwnd => Win32Interop.GetWindowFromWindowId(AppWindow.Id);

    /// <summary>屏幕上的这一点（物理像素）落在设备栏上。</summary>
    public bool Contains(int x, int y) => IsShown && x >= _screen.X && x < _screen.X + _screen.Width && y >= _screen.Y && y < _screen.Y + _screen.Height;

    public int ChipAtScreen(int x, int y) => Contains(x, y) ? _layout.ChipAt((x - _screen.X) / _scale, (y - _screen.Y) / _scale) : -1;

    // ───────────── 出现和收起 ─────────────

    /// <param name="toolbar">工具栏在屏幕上的位置（物理像素）。</param>
    /// <param name="isCompact">托盘的小面板，设备平分整个宽度。</param>
    /// <param name="acceptsDrops">要接住拖过来的卡片。</param>
    /// <param name="hasBackdrop">后面不是面板，要有自己的底板才看得清。</param>
    /// <param name="flight">卡片会从这里飞过来（屏幕物理像素），没有时为 null。</param>
    public void Present(
        Palette palette, IReadOnlyList<SyncDeviceStatus> devices, int count, RectInt32 toolbar, bool isCompact, bool acceptsDrops, bool hasBackdrop, RectInt32? flight)
    {
        // 先挪到那块屏幕上，才能按它的缩放换算大小。
        AppWindow.Move(new PointInt32(toolbar.X, toolbar.Y));
        _scale = Math.Max(0.5, WindowHelper.ScaleFor(Hwnd));
        _layout = isCompact
            ? DeviceBarLayout.Shared(devices.Count, toolbar.Width / _scale, toolbar.Height / _scale)
            : DeviceBarLayout.Strip([.. devices.Select(device => DeviceChip.IdealWidth(device, count))], toolbar.Width / _scale, 36);
        _screen = new RectInt32(
            (int)Math.Round(toolbar.X + (toolbar.Width - _layout.Width * _scale) / 2), (int)Math.Round(toolbar.Y + (toolbar.Height - _layout.Height * _scale) / 2),
            (int)Math.Ceiling(_layout.Width * _scale), (int)Math.Ceiling(_layout.Height * _scale));
        // 松手后卡片在光标的右下方，从那里飞进图标，窗口要大到装得下它。
        var margin = (int)(130 * _scale);
        var area = Union(_screen, flight ?? new RectInt32(_screen.X, _screen.Y, _screen.Width + margin, _screen.Height + margin));
        var outer = WindowHelper.OuterRectForClient(Hwnd, area.X, area.Y, area.Width, area.Height);
        AppWindow.MoveAndResize(new RectInt32(outer.X, outer.Y, outer.Width, outer.Height));

        _frames.Stop();
        _root.RequestedTheme = palette.ElementTheme;
        Canvas.SetLeft(_bar, (_screen.X - area.X) / _scale);
        Canvas.SetTop(_bar, (_screen.Y - area.Y) / _scale);
        Build(palette, devices, count, hasBackdrop);

        TransparentWindow.SetMouseTransparent(Hwnd, !acceptsDrops);
        AppWindow.Show(activateWindow: false);
        WindowHelper.RaiseTopmost(Hwnd);
        // 拖着的时候只有设备这一块接收鼠标，旁边留给下面的面板和应用。
        if (acceptsDrops) LimitTo(_screen, area); else FloatingWindow.ClipToClient(this);
    }

    private static RectInt32 Union(RectInt32 a, RectInt32 b)
    {
        var (x, y) = (Math.Min(a.X, b.X), Math.Min(a.Y, b.Y));
        return new RectInt32(x, y, Math.Max(a.X + a.Width, b.X + b.Width) - x, Math.Max(a.Y + a.Height, b.Y + b.Height) - y);
    }

    private void LimitTo(RectInt32 part, RectInt32 area)
    {
        var (left, top, _, _) = WindowHelper.ClientRectInWindow(Hwnd);
        TransparentWindow.SetHitRegion(Hwnd, [(left + part.X - area.X, top + part.Y - area.Y, part.Width, part.Height)]);
    }

    private void Build(Palette palette, IReadOnlyList<SyncDeviceStatus> devices, int count, bool hasBackdrop)
    {
        _bar.Children.Clear();
        _chips.Clear();
        _backdrop = null;
        if (hasBackdrop && _layout.Chips.Count > 0)
        {
            var (first, last) = (_layout.Chips[0], _layout.Chips[^1]);
            _backdrop = new Border
            {
                Width = last.Right - first.X + 12, Height = first.Height + 12, CornerRadius = new CornerRadius(palette.ControlCorner > 0 ? Math.Min(palette.ControlCorner, 11) + 6 : 0),
                Background = Palette.Brush(Palette.OpaqueComposite(palette.BgElevated, palette.BgBase)), BorderBrush = Palette.Brush(palette.Border), BorderThickness = new Thickness(1),
                Opacity = 0,
            };
            Canvas.SetLeft(_backdrop, first.X - 6);
            Canvas.SetTop(_backdrop, first.Y - 6);
            _bar.Children.Add(_backdrop);
            Motion.To(_backdrop, "Opacity", 1, 0.16);
        }
        for (var index = 0; index < _layout.Chips.Count; index++)
        {
            var chip = new DeviceChip(palette, devices[index], _layout, _layout.Chips[index], count);
            _chips.Add(chip);
            _bar.Children.Add(chip.Element);
            chip.Appear(index);
        }
        // 每次用新的，上一次飞行的动画不会留在上面。
        _card.Source = null;
    }

    public void Leave()
    {
        StopReceiving();
        if (_backdrop is not null) Motion.To(_backdrop, "Opacity", 0, 0.16, Motion.In);
        foreach (var chip in _chips) chip.Leave();
    }

    public void HideNow()
    {
        _frames.Stop();
        AppWindow.Hide();
        TransparentWindow.SetMouseTransparent(Hwnd, false);
        _bar.Children.Clear();
        _chips.Clear();
        (HeldPicture, _card.Source) = (null, null);
    }

    /// <summary>已经松手，鼠标和拖放都让给下面的窗口。</summary>
    public void StopReceiving() => TransparentWindow.SetMouseTransparent(Hwnd, true);

    // ───────────── 拖拽 ─────────────

    private int ChipAt(DragEventArgs args)
    {
        var point = args.GetPosition(_bar);
        return _layout.ChipAt(point.X, point.Y);
    }

    private void Track(DragEventArgs args, bool isEntering)
    {
        var chip = ChipAt(args);
        var canDrop = Hover?.Invoke(chip) == true;
        args.AcceptedOperation = canDrop ? DataPackageOperation.Copy : DataPackageOperation.None;
        args.Handled = true;
        if (args.DragUIOverride is not { } ui) return;
        // 设备上已经写着「松手发送」，不用系统再说一遍。
        (ui.IsCaptionVisible, ui.IsGlyphVisible) = (false, false);
        // 托盘列表的第一行离设备很近，一拎起来就在这个窗口里，所以要真的停到设备上才变小。离开窗口后系统会换回原来的样子。
        if (isEntering) _isHeld = false;
        if (_isHeld || chip < 0 || HeldPicture is not { } picture) return;
        _isHeld = true;
        ui.SetContentFromSoftwareBitmap(picture, new Point(0, 0));
    }

    // ───────────── 飞行和进度 ─────────────

    /// <summary>卡片从原处冲进设备的图标。</summary>
    /// <param name="from">图片现在在屏幕上的位置（物理像素）。</param>
    public void Fly(ImageSource picture, RectInt32 from, DeviceChip chip)
    {
        FloatingWindow.ClipToClient(this);
        if (!Motion.IsEnabled) return;
        var icon = _layout.Icon(chip.Frame);
        var move = new CompositeTransform();
        var (width, height) = (from.Width / _scale, from.Height / _scale);
        (_card.Source, _card.Width, _card.Height) = (picture, width, height);
        (_card.RenderTransform, _card.RenderTransformOrigin) = (move, new Point(0.5, 0.5));
        Canvas.SetZIndex(_card, 2);
        if (_card.Parent is null) _bar.Children.Add(_card);
        var (startX, startY) = ((from.X - _screen.X) / _scale, (from.Y - _screen.Y) / _scale);
        Canvas.SetLeft(_card, startX);
        Canvas.SetTop(_card, startY);
        var seconds = DeviceBarTiming.Flight.TotalSeconds;
        // 横着的先走，竖着的后追上来，路线是一条弧线。
        Motion.To(move, "TranslateX", icon.X + icon.Width / 2 - startX - width / 2, seconds, new SineEase { EasingMode = EasingMode.EaseInOut });
        Motion.To(move, "TranslateY", icon.Y + icon.Height / 2 - startY - height / 2, seconds, Motion.In);
        var scale = Math.Max((icon.Width - 10) / Math.Max(width, height), 0.05);
        Motion.To(move, "ScaleX", scale, seconds, Motion.In);
        Motion.To(move, "ScaleY", scale, seconds, Motion.In);
        Motion.Through(_card, "Opacity", (0, 1), (seconds * 0.8, 1), (seconds, 0));
    }

    public void Follow(OutgoingDelivery delivery)
    {
        StopReceiving();
        foreach (var chip in _chips) chip.Follow(delivery);
    }

    /// <summary>进度变了，圈要接着走。</summary>
    public void Animate()
    {
        if (IsShown && !_frames.IsRunning) _frames.Start();
    }

    private void Step()
    {
        var isMoving = false;
        foreach (var chip in _chips) isMoving |= chip.Step();
        if (!isMoving) _frames.Stop();
    }

    /// <summary>旁白用户看不到打勾，读出来。</summary>
    public void Announce(string text) => FrameworkElementAutomationPeer.CreatePeerForElement(_bar)?.RaiseNotificationEvent(
        AutomationNotificationKind.ActionCompleted, AutomationNotificationProcessing.ImportantMostRecent, text, "PastePlus.DeviceBar");
}
