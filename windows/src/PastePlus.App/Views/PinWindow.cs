using System.Diagnostics;
using System.Runtime.InteropServices.WindowsRuntime;
using Microsoft.UI;
using Microsoft.UI.Input;
using Microsoft.UI.Text;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using PastePlus.App.Services;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Models;
using PastePlus.Core.Platform;
using PastePlus.Core.Presentation;
using PastePlus.Core.Records;
using PastePlus.Core.Services;
using PastePlus.Core.Settings;
using PastePlus.Native.Capture;
using PastePlus.Native.Clipboard;
using PastePlus.Native.Windowing;
using Windows.Graphics;
using Windows.System;
using Windows.UI;
using Windows.UI.Core;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

/// <summary>钉图窗口依赖的应用服务：历史管理、保存目录设置、未关联 PNG 复制、加入拼图、系统通知及二次编辑/恢复回调。</summary>
internal sealed record PinWindowServices(
    HistoryService History,
    SettingsService Settings,
    Func<byte[], Task> CopyPng,
    Func<byte[], Task> AddToCollage,
    Action<string> Notice,
    Func<PinWindow, Task>? RequestEdit = null,
    Func<bool>? CanReopenClosedPin = null,
    Func<Task>? ReopenClosedPin = null,
    WindowsClipboard? Clipboard = null,
    IPasteTarget? PasteTarget = null);

/// <summary>
/// 独立置顶钉图，支持拖动、滚轮缩放、双击原始尺寸及动态右键菜单（复制、下载、另存、OCR、收藏、收藏夹、删除）。
/// 窗口是一块盖住所在屏幕工作区的透明宿主，图片在里面移动和缩放，窗口区域只留图片及阴影那一块（区域外的点击落到下层窗口）。
/// 以前每一格缩放都要改窗口大小：WinUI 内容和窗口区域都比窗口晚一帧跟上，图片会先被裁、再错位一下，看起来一直在抖。
/// </summary>
internal sealed class PinWindow : Window
{
    private readonly Grid _root = new();
    private readonly Grid _frame = new() { HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top };
    private readonly Grid _contentBox = new() { Margin = new Thickness(PinShadow.ShadowPad), Background = Palette.Brush(Color.FromArgb(0, 0, 0, 0)) };
    private Palette _palette;
    private readonly PinWindowServices _services;
    private readonly bool _isImage;
    private readonly string? _textContent;
    private readonly DateTimeOffset _createdAtUtc;
    private ShadowLayer _normalShadow;
    private ShadowLayer _elevatedShadow;
    private readonly Border _hoverBorder;
    private readonly Microsoft.UI.Xaml.Shapes.Rectangle _clickThroughCue;
    private readonly Border _closeButton;
    private readonly TextBlock _hudText;
    private readonly Border _hudToast;
    private readonly FrameworkElement _view;
    private double _cornerRadius;
    private int _width;
    private int _height;
    private Guid? _recordId;
    private byte[]? _basePng;
    private byte[]? _png;
    private CaptureAnnotation[] _annotations;
    private PinStyleMetadata _style;
    private bool _usesRenderedPngForExport;
    private bool _working;
    private bool _hovering;
    private bool _closed;
    private bool _isClickThrough;
    private bool _isTemporarilyUnlocked;
    private double _zoom = 1;
    private double _opacity = PinLayout.DefaultOpacity;
    private double _targetOpacity = PinLayout.DefaultOpacity;
    private (int X, int Y)? _dragStart;
    private (double X, double Y) _dragCenter;
    /// <summary>钉图中心（屏幕物理像素，浮点）。缩放围绕它进行，与 mac 一样；不从取整后的位置反推，避免逐步漂移。</summary>
    private double _centerX;
    private double _centerY;
    private double _targetZoom = 1;
    private readonly bool _animationsEnabled = new Windows.UI.ViewManagement.UISettings().AnimationsEnabled;
    private readonly PinScrollGestureFilter _scrollFilter = new();
    private bool _isPinchManipulating;
    private (double X, double Y) _pendingZoomAnchor;
    private (double X, double Y) _lastZoomReferencePoint;
    private bool _pendingZoomShowHud;
    private readonly UiTimer _zoomTimer;
    private readonly UiTimer _zoomSettleTimer;
    private readonly UiTimer _zoomAnimTimer;
    private ZoomAnimationState? _zoomAnim;
    private readonly UiTimer _opacityTimer;
    private readonly UiTimer _hudTimer;
    /// <summary>宿主窗口客户区（屏幕物理像素），等于钉图所在屏幕的工作区。</summary>
    private RectInt32 _host;
    /// <summary>图片含主题色阴影外框当前所在的矩形（相对宿主客户区，物理像素）。</summary>
    private RectInt32 _shown;
    private readonly UiTimer _regionTimer;
    private MenuFlyout? _activeMenu;
    private MenuFlyoutItem? _activeDeleteMenuItem;
    private GroupEditorView? _groupEditor;
    private Grid? _groupEditorBackdrop;
    private Guid? _groupEditorRecordId;
    private int _groupEditorInitialColor;
    private readonly PastePlus.App.Services.LiveObjects.Token _live = PastePlus.App.Services.LiveObjects.Track("钉图");
    private nint Hwnd => Win32Interop.GetWindowFromWindowId(AppWindow.Id);

    private sealed record ZoomAnimationState(
        long StartTick,
        double DurationSeconds,
        double StartZoom,
        double TargetZoom,
        double StartCenterX,
        double StartCenterY,
        double TargetCenterX,
        double TargetCenterY,
        bool NotifyOnComplete);

    public Guid PinId { get; }
    public bool IsEditableImage => _isImage && _basePng is { Length: > 0 };
    public bool HasRenderedVariant => _annotations.Length > 0 || _cornerRadius > 0;
    public bool IsClickThrough => _isClickThrough;
    public bool IsTemporarilyUnlocked => _isTemporarilyUnlocked;
    private bool IsPointerBlocked => _closed || _groupEditor is not null || (_isClickThrough && !_isTemporarilyUnlocked);
    public double OpacityLevel => _opacity;
    public byte[]? BasePng => _basePng;
    public IReadOnlyList<CaptureAnnotation> Annotations => _annotations;
    public PinStyleMetadata Style => _style;
    public event EventHandler? StateChanged;
    public event EventHandler? ClickThroughModifierSyncRequested;

    private PinWindow(
        Guid pinId,
        FrameworkElement content,
        int width,
        int height,
        Palette palette,
        PinWindowServices services,
        bool isImage,
        byte[]? basePng = null,
        byte[]? png = null,
        string? textContent = null,
        CaptureAnnotation[]? annotations = null,
        PinStyleMetadata? style = null,
        double cornerRadius = 0,
        Guid? linkedRecordId = null,
        DateTimeOffset? createdAtUtc = null)
    {
        PinId = pinId;
        _width = width;
        _height = height;
        _palette = palette;
        _services = services;
        _isImage = isImage;
        _textContent = textContent;
        _createdAtUtc = createdAtUtc ?? DateTimeOffset.UtcNow;
        var effectiveRadius = double.IsFinite(cornerRadius) && cornerRadius > 0 ? cornerRadius : (style?.CornerRadius is { } sr && double.IsFinite(sr) && sr > 0 ? sr : 0);
        _cornerRadius = effectiveRadius;
        _basePng = basePng;
        _png = png;
        _annotations = annotations ?? [];
        _style = style ?? new PinStyleMetadata(effectiveRadius);
        _recordId = linkedRecordId;
        _root.RequestedTheme = palette.ElementTheme;
        ApplySystemControlTheme(_root, palette);
        _frame.Background = null;
        _view = content is Image ? content : new Viewbox { Child = content, Stretch = Stretch.Fill };

        _hoverBorder = new Border
        {
            BorderBrush = Palette.Brush(palette.Accent),
            BorderThickness = new Thickness(2),
            CornerRadius = new CornerRadius(_cornerRadius > 0 ? _cornerRadius : 3),
            IsHitTestVisible = false,
            Visibility = Visibility.Collapsed,
        };

        _clickThroughCue = new Microsoft.UI.Xaml.Shapes.Rectangle
        {
            Stroke = Palette.Brush(Palette.Alpha(palette.Accent, 0.78)),
            StrokeThickness = 1.5,
            StrokeDashArray = new DoubleCollection { 4, 3 },
            IsHitTestVisible = false,
            Visibility = Visibility.Collapsed,
        };

        _hudText = Label("", 11, Color.FromArgb(255, 255, 255, 255), FontWeights.SemiBold);
        _hudToast = new Border
        {
            Padding = new Thickness(9, 4, 9, 4),
            CornerRadius = new CornerRadius(10),
            Background = Palette.Brush(Color.FromArgb(196, 18, 20, 26)),
            BorderBrush = Palette.Brush(Color.FromArgb(52, 255, 255, 255)),
            BorderThickness = new Thickness(1),
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Bottom,
            Margin = new Thickness(0, 0, 0, 8),
            IsHitTestVisible = false,
            Visibility = Visibility.Collapsed,
            Child = _hudText,
        };

        _closeButton = new Border
        {
            Width = 20,
            Height = 20,
            CornerRadius = new CornerRadius(10),
            HorizontalAlignment = HorizontalAlignment.Right,
            VerticalAlignment = VerticalAlignment.Top,
            Margin = new Thickness(0, 4, 4, 0),
            Background = Palette.Brush(Color.FromArgb(158, 0, 0, 0)),
            BorderBrush = Palette.Brush(Color.FromArgb(64, 255, 255, 255)),
            BorderThickness = new Thickness(1),
            Child = Glyph(Icons.Close, 8, Color.FromArgb(255, 255, 255, 255)),
            Visibility = Visibility.Collapsed,
        };
        ToolTipService.SetToolTip(_closeButton, L("关闭钉图（Esc）", "Close Pin (Esc)"));
        AutomationProperties.SetName(_closeButton, L("关闭", "Close"));
        _closeButton.PointerPressed += (_, args) =>
        {
            args.Handled = true;
            Close();
        };

        Title = L("PastePlus 钉图", "PastePlus Pin");
        var presenter = OverlappedPresenter.Create();
        presenter.SetBorderAndTitleBar(false, false);
        presenter.IsResizable = false;
        presenter.IsAlwaysOnTop = true;
        AppWindow.SetPresenter(presenter);
        WindowChrome.HideFromSwitchers(this);
        // 透明分层窗口 + 裁掉 WinUI 留下的 3px 细框，钉图边缘不再有一圈白边。
        FloatingWindow.Prepare(this);

        // 在 FloatingWindow（TransparentBackdrop）里绝不使用 LayerVisual / DropShadow，改用 8 切片预乘 BGRA8 主题色高斯阴影。
        var tileScale = Math.Clamp(WindowHelper.ScaleFor(Hwnd), 1.0, 2.0);
        var accentRgb = AccentRgb(palette);
        _normalShadow = ShadowLayer.Build(PinShadow.RenderSlices(accentRgb, _cornerRadius, tileScale, elevated: false), tileScale);
        _elevatedShadow = ShadowLayer.Build(PinShadow.RenderSlices(accentRgb, _cornerRadius, tileScale, elevated: true), tileScale);
        _elevatedShadow.Grid.Visibility = Visibility.Collapsed;

        _contentBox.Children.Add(_view);
        _contentBox.Children.Add(_hoverBorder);
        _contentBox.Children.Add(_clickThroughCue);
        _contentBox.Children.Add(_closeButton);
        _contentBox.Children.Add(_hudToast);
        _frame.Children.Add(_normalShadow.Grid);
        _frame.Children.Add(_elevatedShadow.Grid);
        _frame.Children.Add(_contentBox);
        _root.Children.Add(_frame);
        Content = _root;

        // 触控板一次滚动会连发很多滚轮事件：累计到目标倍率/不透明度，每帧最多更新一次视觉树。
        _zoomTimer = new UiTimer(DispatcherQueue, TimeSpan.FromMilliseconds(16), FlushPendingAnchoredZoom);
        _zoomSettleTimer = new UiTimer(DispatcherQueue, TimeSpan.FromMilliseconds(160), () =>
        {
            if (_closed || _dragStart is not null) return;
            SettlePositionIntoVisibleScreen(_lastZoomReferencePoint.X, _lastZoomReferencePoint.Y);
        });
        _zoomAnimTimer = new UiTimer(DispatcherQueue, TimeSpan.FromMilliseconds(16), StepZoomAnimation, repeating: true);
        _opacityTimer = new UiTimer(DispatcherQueue, TimeSpan.FromMilliseconds(16), () => ApplyOpacity(_targetOpacity, showHud: true));
        _hudTimer = new UiTimer(DispatcherQueue, TimeSpan.FromMilliseconds(1200), () => _hudToast.Visibility = Visibility.Collapsed);
        // 内容比窗口区域晚一帧更新：移动 / 缩放时区域先取新旧两块的并集，等内容画好再收回到图片与阴影大小。
        _regionTimer = new UiTimer(DispatcherQueue, TimeSpan.FromMilliseconds(80), () =>
        {
            if (_groupEditor is null && !_closed) SetRegion(_shown);
        });
        Activated += OnWindowActivated;
        // 关掉后立即放掉图片、阴影贴片和 PNG，并退订计时器，窗口才能被回收（见 UiTimer、WindowEvents）。
        // 不订阅 HistoryService.Changed，右键时按需实时查库，确保关闭后零引用泄漏。
        this.WhenClosed(() =>
        {
            _closed = true;
            Activated -= OnWindowActivated;
            _activeMenu?.Hide();
            _activeMenu = null;
            _activeDeleteMenuItem = null;
            CloseGroupEditor(restoreRegion: false);
            CancelZoomAnimations();
            _zoomTimer.Dispose();
            _zoomSettleTimer.Dispose();
            _zoomAnimTimer.Dispose();
            _opacityTimer.Dispose();
            _hudTimer.Dispose();
            _regionTimer.Dispose();
            if (_view is Image image) image.Source = null;
            else if (_view is Viewbox viewbox) viewbox.Child = null;
            _normalShadow.Clear();
            _elevatedShadow.Clear();
            _contentBox.Children.Clear();
            _frame.Children.Clear();
            _root.Children.Clear();
            _basePng = null;
            _png = null;
        });

        _contentBox.PointerEntered += (_, _) => { if (!IsPointerBlocked) { _hovering = true; UpdateInteractionVisuals(); } };
        _contentBox.PointerExited += (_, _) => { _hovering = false; UpdateInteractionVisuals(); };
        _contentBox.PointerPressed += (_, args) =>
        {
            if (IsPointerBlocked) return;
            if (!args.GetCurrentPoint(_contentBox).Properties.IsLeftButtonPressed) return;
            CancelZoomAnimations();
            _zoomTimer.Stop();
            _isPinchManipulating = false;
            _dragStart = WindowHelper.CursorPosition();
            _dragCenter = (_centerX, _centerY);
            _contentBox.CapturePointer(args.Pointer);
            UpdateMouseInteractivity();
            UpdateInteractionVisuals();
        };
        _contentBox.PointerMoved += (_, _) =>
        {
            // 已开始的拖拽即使中途松开 Ctrl+Alt 也允许顺滑完成，松手时由 EndDrag 立即恢复穿透。
            if (_closed || _groupEditor is not null || _dragStart is not { } start) return;
            var cursor = WindowHelper.CursorPosition();
            _centerX = _dragCenter.X + cursor.X - start.X;
            _centerY = _dragCenter.Y + cursor.Y - start.Y;
            Layout();
        };
        _contentBox.PointerReleased += (_, args) => { EndDrag(); _contentBox.ReleasePointerCapture(args.Pointer); };
        _contentBox.PointerCaptureLost += (_, _) => EndDrag();
        // 仅启用 Scale 手势，避免与单指/鼠标拖拽（PointerPressed/PointerMoved）冲突。
        _contentBox.ManipulationMode = ManipulationModes.Scale;
        _contentBox.ManipulationStarted += (_, args) =>
        {
            if (IsPointerBlocked || _dragStart is not null) return;
            _isPinchManipulating = true;
            CancelZoomAnimations();
            _zoomTimer.Stop();
            args.Handled = true;
        };
        _contentBox.ManipulationDelta += (_, args) =>
        {
            if (IsPointerBlocked || _dragStart is not null) return;
            var scaleFactor = args.Delta.Scale;
            if (!double.IsFinite(scaleFactor) || Math.Abs(scaleFactor - 1.0) < 1e-4) return;
            _isPinchManipulating = true;
            var nextScale = PinZoomPolicy.ScaleAfterPinchFactor(_zoom, scaleFactor);
            var (cursorX, cursorY) = WindowHelper.CursorPosition();
            _lastZoomReferencePoint = (cursorX, cursorY);
            ApplyAnchoredZoom(nextScale, cursorX, cursorY, showHud: true, notify: false);
            args.Handled = true;
        };
        _contentBox.ManipulationCompleted += (_, args) =>
        {
            if (!_isPinchManipulating) return;
            _isPinchManipulating = false;
            // 即使捏合收尾瞬间松开 Ctrl+Alt，仍须完成边缘回落与状态落盘。
            if (!_closed && _dragStart is null && _groupEditor is null)
            {
                var (cursorX, cursorY) = WindowHelper.CursorPosition();
                SettlePositionIntoVisibleScreen(cursorX, cursorY);
            }
            args.Handled = true;
        };
        _contentBox.PointerWheelChanged += (_, args) =>
        {
            if (IsPointerBlocked || _dragStart is not null) return;
            var props = args.GetCurrentPoint(_contentBox).Properties;
            var delta = props.MouseWheelDelta;
            var ctrl = args.KeyModifiers.HasFlag(VirtualKeyModifiers.Control) || IsDown(VirtualKey.Control);
            var alt = args.KeyModifiers.HasFlag(VirtualKeyModifiers.Menu) || IsDown(VirtualKey.Menu);
            // 按住 Ctrl+Alt 临时解锁穿透贴图时，滚轮用于直接缩放而非触发透明度或强制捏合。
            var isTempUnlockCombo = _isClickThrough && _isTemporarilyUnlocked && ctrl && alt;

            if (alt && !ctrl)
            {
                if (props.IsHorizontalMouseWheel) return;
                _targetOpacity = PinLayout.StepOpacityByWheel(_targetOpacity, delta);
                if (!_opacityTimer.IsRunning) _opacityTimer.Start();
                args.Handled = true;
                return;
            }

            // 若正在执行缩放动画（例如智能缩放/还原），以当前视觉 _zoom 为基准打断，避免从被取消的目标倍率跳变。
            var baseZoom = _zoomAnim is not null ? _zoom : _targetZoom;

            if (ctrl && !isTempUnlockCombo)
            {
                // 若触控屏/直接操纵捏合正在进行，跳过系统可能同时合成的 Ctrl+Wheel，避免双重缩放。
                if (_isPinchManipulating)
                {
                    args.Handled = true;
                    return;
                }
                if (props.IsHorizontalMouseWheel || delta == 0) return;
                // Windows 精确触控板双指捏合会投递带 MK_CONTROL 的 WM_MOUSEWHEEL。
                var magnification = PinZoomPolicy.MagnificationFromWindowsPinchWheel(delta);
                var nextPinchScale = PinZoomPolicy.ScaleAfterMagnification(baseZoom, magnification);
                QueueAnchoredZoom(nextPinchScale, showHud: true);
                args.Handled = true;
                return;
            }

            var nowMs = Stopwatch.GetTimestamp() * 1000.0 / Stopwatch.Frequency;
            var nextScrollZoom = _scrollFilter.ComputeNextZoom(
                baseZoom,
                delta,
                isHorizontal: props.IsHorizontalMouseWheel,
                timestampMs: nowMs);
            if (nextScrollZoom is null)
            {
                if (props.IsHorizontalMouseWheel) args.Handled = true;
                return;
            }
            QueueAnchoredZoom(nextScrollZoom.Value, showHud: false);
            args.Handled = true;
        };
        _contentBox.DoubleTapped += (_, args) =>
        {
            if (IsPointerBlocked) return;
            // 可编辑图片贴图保留双击进入标注再编辑（对齐 macOS）；
            // 非可编辑贴图在 Windows 上无独立双指轻点 smartMagnify 事件，由双击切换 100% ↔ 150% 智能缩放，
            // 所有贴图仍可通过 Ctrl+0 或右键菜单「恢复原始尺寸 (100%)」还原。
            if (IsEditableImage && _services.RequestEdit is { } requestEdit)
            {
                _ = requestEdit(this);
            }
            else
            {
                var (cursorX, cursorY) = WindowHelper.CursorPosition();
                var nextScale = PinZoomPolicy.ScaleAfterSmartMagnify(_zoom);
                AnimateZoomToScale(nextScale, cursorX, cursorY, showHud: true);
            }
            args.Handled = true;
        };
        // 动态右键菜单：按需查询历史实时状态，并设 ShouldConstrainToRootBounds = false 避免被 SetWindowRgn 裁切。
        _contentBox.ContextRequested += (_, args) => ShowContextMenu(args);
        _root.PreviewKeyDown += OnPreviewKeyDown;
    }

    public static async Task<PinWindow> FromImageAsync(
        byte[] png,
        Palette palette,
        PinWindowServices services,
        double cornerRadius = 0,
        Guid? linkedRecordId = null,
        byte[]? basePng = null,
        IReadOnlyList<CaptureAnnotation>? annotations = null,
        PinStyleMetadata? style = null,
        Guid? pinId = null,
        DateTimeOffset? createdAtUtc = null,
        bool usesRenderedPngForExport = false)
    {
        if (!PngInfo.TryReadSize(png, out var width, out var height)) throw new InvalidDataException(L("无法读取钉图尺寸", "Unable to read pin image size"));
        var image = new Image { Source = await ImageRendering.LoadAsync(png), Stretch = Stretch.Fill };
        var effectiveBase = basePng ?? png;
        var pin = new PinWindow(
            pinId ?? Guid.NewGuid(),
            image,
            width,
            height,
            palette,
            services,
            isImage: true,
            basePng: effectiveBase,
            png: png,
            annotations: annotations?.ToArray(),
            style: style ?? new PinStyleMetadata(cornerRadius),
            cornerRadius: cornerRadius,
            linkedRecordId: linkedRecordId,
            createdAtUtc: createdAtUtc)
        {
            _usesRenderedPngForExport = usesRenderedPngForExport,
        };
        return pin;
    }

    /// <summary>文本与链接按 mac 的 340 内容宽、18/14 内边距渲染为卡片。</summary>
    public static PinWindow FromText(
        string text,
        Palette palette,
        PinWindowServices services,
        Guid? linkedRecordId = null,
        Guid? pinId = null,
        DateTimeOffset? createdAtUtc = null)
    {
        var trimmed = text.Trim();
        var label = new TextBlock
        {
            Text = trimmed, FontSize = 14, FontWeight = FontWeights.Medium,
            Foreground = Palette.Brush(palette.TextPrimary), TextWrapping = TextWrapping.Wrap, Width = 340, MaxHeight = 2000,
        };
        label.Measure(new Windows.Foundation.Size(340, 2000));
        var height = Math.Max(48, (int)Math.Ceiling(label.DesiredSize.Height) + 28);
        var background = TextCardBackground(palette);
        var card = new Border
        {
            Width = 376, Height = height, Padding = new Thickness(18, 14, 18, 14), CornerRadius = new CornerRadius(palette.CardCorner),
            Background = Palette.Brush(background), BorderBrush = Palette.Brush(palette.Border), BorderThickness = new Thickness(1), Child = label,
        };
        return new PinWindow(
            pinId ?? Guid.NewGuid(),
            card,
            752,
            height * 2,
            palette,
            services,
            isImage: false,
            png: null,
            textContent: trimmed,
            cornerRadius: palette.CardCorner,
            linkedRecordId: linkedRecordId,
            createdAtUtc: createdAtUtc);
    }

    /// <summary>
    /// <paramref name="originalSize"/>：截图和图片记录按原始像素（100%）显示，超出工作区仍保留原始尺寸，可拖动或滚轮缩放；
    /// 文本 / 链接卡片与 mac 一样限制在 520×720 以内。
    /// </summary>
    public void Present(bool originalSize = false)
    {
        var (cursorX, cursorY) = WindowHelper.CursorPosition();
        var area = DisplayArea.GetFromPoint(new PointInt32(cursorX, cursorY), DisplayAreaFallback.Nearest).WorkArea;
        Host(area);
        var scale = Math.Max(0.5, WindowHelper.ScaleFor(Hwnd));
        var fit = PinLayout.InitialZoom(_width, _height, area.Width, area.Height, scale, originalSize);
        var width = _width * fit;
        var height = _height * fit;
        _centerX = Math.Clamp(cursorX, area.X + width / 2, Math.Max(area.X + width / 2, area.X + area.Width - width / 2));
        _centerY = Math.Clamp(cursorY, area.Y + height / 2, Math.Max(area.Y + height / 2, area.Y + area.Height - height / 2));
        ApplyZoom(fit, notify: false);
        AppWindow.Show();
        // WinUI 显示时会把细框加回来：再摆一次，让客户区正好是工作区。
        Host(area);
        Layout(exact: true);
        Activate();
        _root.IsTabStop = true;
        _root.Focus(FocusState.Programmatic);
    }

    /// <summary>启动恢复或重开最近关闭的贴图：按持久化的中心、缩放与不透明度还原，并强制夹紧到有效屏幕工作区、关闭穿透。</summary>
    public void PresentRestored(double centerX, double centerY, double zoom, double opacity)
    {
        var probeX = double.IsFinite(centerX) ? (int)Math.Round(centerX) : 0;
        var probeY = double.IsFinite(centerY) ? (int)Math.Round(centerY) : 0;
        var area = DisplayArea.GetFromPoint(new PointInt32(probeX, probeY), DisplayAreaFallback.Nearest).WorkArea;
        Host(area);
        var safeZoom = PinLayout.ClampZoom(zoom);
        var (clampedX, clampedY) = PinLayout.ClampCenterToWorkArea(centerX, centerY, _width, _height, safeZoom, area.X, area.Y, area.Width, area.Height);
        _centerX = clampedX;
        _centerY = clampedY;
        ApplyOpacity(opacity, showHud: false, notify: false);
        ApplyZoom(safeZoom, notify: false);
        SetClickThrough(false, showHud: false, notify: false);
        AppWindow.Show();
        Host(area);
        Layout(exact: true);
        _root.IsTabStop = true;
    }

    /// <summary>
    /// 主题或半透明表面不透明度切换时原地刷新钉图配色与阴影，
    /// 不触发 Layout / SetWindowRgn，完整保持当前位置、缩放、透明度、穿透状态与标注内容。
    /// </summary>
    public void ApplyTheme(Palette palette)
    {
        if (_closed || palette == _palette) return;

        var previousAccentRgb = AccentRgb(_palette);
        var previousCornerRadius = _cornerRadius;

        _palette = palette;
        _root.RequestedTheme = palette.ElementTheme;
        ApplySystemControlTheme(_root, palette);

        if (!_isImage)
        {
            _cornerRadius = palette.CardCorner;
            _style = _style with { CornerRadius = palette.CardCorner };
            if (_view is Viewbox { Child: Border card })
            {
                card.CornerRadius = new CornerRadius(palette.CardCorner);
                card.Background = Palette.Brush(TextCardBackground(palette));
                card.BorderBrush = Palette.Brush(palette.Border);
                if (card.Child is TextBlock label) label.Foreground = Palette.Brush(palette.TextPrimary);
            }
            // 文本钉图缓存的 PNG 快照基于旧主题渲染，换肤后清空以便导出/复制时按新主题重绘。
            _png = null;
        }

        _hoverBorder.BorderBrush = Palette.Brush(palette.Accent);
        _clickThroughCue.Stroke = Palette.Brush(Palette.Alpha(palette.Accent, 0.78));
        UpdateCornerRadii();

        if (AccentRgb(palette) != previousAccentRgb || Math.Abs(_cornerRadius - previousCornerRadius) > 0.1)
        {
            RebuildShadows();
            if (double.IsFinite(_frame.Width) && double.IsFinite(_frame.Height) && _frame.Width > 0 && _frame.Height > 0)
            {
                _normalShadow.UpdateSize(_frame.Width, _frame.Height);
                _elevatedShadow.UpdateSize(_frame.Width, _frame.Height);
            }
            UpdateInteractionVisuals();
        }

        if (_activeDeleteMenuItem is not null)
        {
            _activeDeleteMenuItem.Foreground = Palette.Brush(palette.Danger);
        }

        RebuildOpenGroupEditor();
    }

    private static uint AccentRgb(Palette palette) =>
        (uint)(palette.Accent.R << 16 | palette.Accent.G << 8 | palette.Accent.B);

    private static Color TextCardBackground(Palette palette) =>
        palette.Style == ThemeStyle.Glass && !palette.IsDark
            ? Color.FromArgb((byte)Math.Round(ThemeSurfaceOpacity.Alpha(0.84, palette.SurfaceSolidity) * 255), 255, 255, 255)
            : palette.BgElevated;

    private void UpdateCornerRadii()
    {
        var imgWidthDip = double.IsFinite(_frame.Width) ? Math.Max(0, _frame.Width - PinShadow.ShadowPad * 2) : 0;
        var imgHeightDip = double.IsFinite(_frame.Height) ? Math.Max(0, _frame.Height - PinShadow.ShadowPad * 2) : 0;
        var borderCorner = imgWidthDip > 0 && imgHeightDip > 0
            ? (_cornerRadius > 0
                ? PinShadow.ClampCornerRadius(_cornerRadius, imgWidthDip, imgHeightDip)
                : Math.Min(3.0, Math.Min(imgWidthDip, imgHeightDip) * 0.5))
            : (_cornerRadius > 0 ? _cornerRadius : 3);
        _hoverBorder.CornerRadius = new CornerRadius(borderCorner);
        _clickThroughCue.RadiusX = _clickThroughCue.RadiusY = borderCorner;
    }

    public async Task UpdateEditableImageAsync(PinCreationData updated)
    {
        if (_closed || !_isImage) return;
        if (!PngInfo.TryReadSize(updated.DisplayPng, out var nextWidth, out var nextHeight))
            throw new InvalidDataException(L("无法读取钉图尺寸", "Unable to read pin image size"));

        var loaded = await ImageRendering.LoadAsync(updated.DisplayPng);
        if (_closed) return;

        CancelZoomAnimations();
        _zoomTimer.Stop();
        _isPinchManipulating = false;
        _scrollFilter.Reset();

        _basePng = updated.BasePng;
        _png = updated.DisplayPng;
        _annotations = updated.Annotations.ToArray();
        _style = updated.Style;
        _usesRenderedPngForExport = true;
        _width = nextWidth;
        _height = nextHeight;

        if (_view is Image image) image.Source = loaded;

        var nextRadius = double.IsFinite(updated.Style.CornerRadius) && updated.Style.CornerRadius > 0
            ? updated.Style.CornerRadius
            : 0;
        if (Math.Abs(nextRadius - _cornerRadius) > 0.1)
        {
            _cornerRadius = nextRadius;
            RebuildShadows();
        }

        Layout(exact: true);
        ShowHud(L("标注已更新", "Annotations Updated"));
        StateChanged?.Invoke(this, EventArgs.Empty);
    }

    public void SetClickThrough(bool enabled, bool showHud = true, bool notify = true)
    {
        if (_closed) return;
        if (_isClickThrough == enabled)
        {
            if (!enabled)
            {
                _isTemporarilyUnlocked = false;
                UpdateMouseInteractivity();
            }
            return;
        }
        if (enabled)
        {
            CancelZoomAnimations();
            _zoomTimer.Stop();
            _isPinchManipulating = false;
            _scrollFilter.Reset();
            _activeMenu?.Hide();
            EndDrag();
            _hovering = false;
        }
        _isClickThrough = enabled;
        if (!enabled) _isTemporarilyUnlocked = false;
        UpdateMouseInteractivity();
        UpdateInteractionVisuals();
        _clickThroughCue.Visibility = enabled ? Visibility.Visible : Visibility.Collapsed;
        if (showHud)
        {
            var toggleKey = _services.Settings.Current.PinClickThroughToggleHotKey;
            var enabledText = toggleKey.IsAssigned
                ? L($"已开启穿透（按住 Ctrl+Alt 临时操作，或按 {toggleKey} 恢复）", $"Click-Through On (Hold Ctrl+Alt to interact, or press {toggleKey} to restore)")
                : L("已开启穿透（按住 Ctrl+Alt 临时操作，或从托盘恢复）", "Click-Through On (Hold Ctrl+Alt to interact, or restore from tray)");
            ShowHud(enabled ? enabledText : L("已关闭穿透", "Click-Through Off"));
        }
        if (notify) StateChanged?.Invoke(this, EventArgs.Empty);
    }

    /// <summary>按住 Ctrl+Alt 时临时解除穿透贴图的鼠标拦截，松键或失活时立即恢复。</summary>
    public void SetTemporaryClickThroughUnlock(bool unlocked)
    {
        if (_closed) return;
        var effective = _isClickThrough && unlocked;
        if (_isTemporarilyUnlocked == effective) return;
        _isTemporarilyUnlocked = effective;
        if (!effective)
        {
            _hovering = false;
            _isPinchManipulating = false;
        }
        UpdateMouseInteractivity();
        UpdateInteractionVisuals();
    }

    private void OnWindowActivated(object sender, Microsoft.UI.Xaml.WindowActivatedEventArgs args)
    {
        if (_closed || args.WindowActivationState != WindowActivationState.Deactivated) return;
        // 失活安全兜底：交由 PinBoardManager 统一重读物理键态并同步状态机与监听器，保持单一事实源。
        if (_isClickThrough && _isTemporarilyUnlocked)
        {
            ClickThroughModifierSyncRequested?.Invoke(this, EventArgs.Empty);
        }
    }

    private void UpdateMouseInteractivity()
    {
        if (_closed) return;
        var shouldIgnore = PinClickThroughUnlockState.ShouldIgnoreMouseInput(
            _isClickThrough,
            _isTemporarilyUnlocked,
            isDragging: _dragStart is not null,
            isContextMenuOpen: _activeMenu is not null,
            isModalOpen: _groupEditor is not null);
        TransparentWindow.SetMouseTransparent(Hwnd, shouldIgnore);
    }

    public PersistedPinEntry ToPersistedEntry(string? imageFile, string? renderedImageFile) => new()
    {
        Id = PinId,
        Kind = _isImage ? PinContentKind.Image : PinContentKind.Text,
        ImageFile = _isImage ? imageFile : null,
        RenderedImageFile = _isImage ? renderedImageFile : null,
        Text = _isImage ? null : _textContent,
        RecordId = _recordId,
        CenterX = _centerX,
        CenterY = _centerY,
        Zoom = _zoom,
        Opacity = _opacity,
        IsClickThrough = _isClickThrough,
        Style = _style,
        Annotations = _annotations,
        CreatedAtUtc = _createdAtUtc,
    };

    private void RebuildShadows()
    {
        var tileScale = Math.Clamp(WindowHelper.ScaleFor(Hwnd), 1.0, 2.0);
        var accentRgb = AccentRgb(_palette);

        _frame.Children.Remove(_normalShadow.Grid);
        _frame.Children.Remove(_elevatedShadow.Grid);
        _normalShadow.Clear();
        _elevatedShadow.Clear();

        _normalShadow = ShadowLayer.Build(PinShadow.RenderSlices(accentRgb, _cornerRadius, tileScale, elevated: false), tileScale);
        _elevatedShadow = ShadowLayer.Build(PinShadow.RenderSlices(accentRgb, _cornerRadius, tileScale, elevated: true), tileScale);
        _normalShadow.Grid.Opacity = _opacity;
        _elevatedShadow.Grid.Opacity = _opacity;
        var elevated = (!_isClickThrough || _isTemporarilyUnlocked) && (_hovering || _dragStart is not null);
        _elevatedShadow.Grid.Visibility = elevated ? Visibility.Visible : Visibility.Collapsed;
        _normalShadow.Grid.Visibility = elevated ? Visibility.Collapsed : Visibility.Visible;

        _frame.Children.Insert(0, _normalShadow.Grid);
        _frame.Children.Insert(1, _elevatedShadow.Grid);
    }

    private void ShowHud(string text)
    {
        if (_closed) return;
        _hudText.Text = text;
        _hudToast.Visibility = Visibility.Visible;
        _hudTimer.Restart();
    }

    private void ApplyOpacity(double opacity, bool showHud = true, bool notify = true)
    {
        _opacityTimer.Stop();
        var clamped = PinLayout.ClampOpacity(opacity);
        var changed = Math.Abs(clamped - _opacity) > 1e-4;
        _opacity = _targetOpacity = clamped;
        _view.Opacity = _opacity;
        _normalShadow.Grid.Opacity = _opacity;
        _elevatedShadow.Grid.Opacity = _opacity;
        if (showHud) ShowHud($"{(int)Math.Round(_opacity * 100)}%");
        if (changed && notify) StateChanged?.Invoke(this, EventArgs.Empty);
    }

    private void UpdateInteractionVisuals()
    {
        var dragging = _dragStart is not null;
        var interactive = !_isClickThrough || _isTemporarilyUnlocked;
        var elevated = interactive && (_hovering || dragging);
        _hoverBorder.Visibility = elevated ? Visibility.Visible : Visibility.Collapsed;
        _normalShadow.Grid.Visibility = elevated ? Visibility.Collapsed : Visibility.Visible;
        _elevatedShadow.Grid.Visibility = elevated ? Visibility.Visible : Visibility.Collapsed;
        _closeButton.Visibility = interactive && _hovering && !dragging ? Visibility.Visible : Visibility.Collapsed;
    }

    private PinRect CurrentImageRect()
    {
        var width = Math.Max(16.0, _width * _zoom);
        var height = Math.Max(16.0, _height * _zoom);
        return new PinRect(_centerX - width / 2.0, _centerY - height / 2.0, width, height);
    }

    private RectInt32 WorkAreaForPoint(double x, double y)
    {
        var px = double.IsFinite(x) ? (int)Math.Round(x) : (int)Math.Round(_centerX);
        var py = double.IsFinite(y) ? (int)Math.Round(y) : (int)Math.Round(_centerY);
        return DisplayArea.GetFromPoint(new PointInt32(px, py), DisplayAreaFallback.Nearest).WorkArea;
    }

    private void QueueAnchoredZoom(double nextScale, bool showHud)
    {
        CancelZoomAnimations();
        _targetZoom = PinLayout.ClampZoom(nextScale);
        var (cursorX, cursorY) = WindowHelper.CursorPosition();
        _pendingZoomAnchor = (cursorX, cursorY);
        _lastZoomReferencePoint = (cursorX, cursorY);
        _pendingZoomShowHud |= showHud;
        if (!_zoomTimer.IsRunning) _zoomTimer.Start();
    }

    private void FlushPendingAnchoredZoom()
    {
        if (_closed) return;
        var showHud = _pendingZoomShowHud;
        _pendingZoomShowHud = false;
        ApplyAnchoredZoom(_targetZoom, _pendingZoomAnchor.X, _pendingZoomAnchor.Y, showHud: showHud, notify: false);
        ScheduleZoomSettle(_lastZoomReferencePoint.X, _lastZoomReferencePoint.Y);
    }

    private void ApplyZoom(double zoom, bool notify = true)
    {
        _zoomTimer.Stop();
        CancelZoomAnimations();
        var clamped = PinLayout.ClampZoom(zoom);
        var changed = Math.Abs(clamped - _zoom) > 1e-4;
        _zoom = _targetZoom = clamped;
        Layout();
        if (changed && notify) StateChanged?.Invoke(this, EventArgs.Empty);
    }

    private void ApplyAnchoredZoom(double targetZoom, double anchorX, double anchorY, bool showHud = false, bool notify = true)
    {
        _zoomTimer.Stop();
        CancelZoomAnimations();
        var clamped = PinLayout.ClampZoom(targetZoom);
        var changed = Math.Abs(clamped - _zoom) > 1e-4;
        if (changed)
        {
            var currentRect = CurrentImageRect();
            var newWidth = Math.Max(16.0, _width * clamped);
            var newHeight = Math.Max(16.0, _height * clamped);
            var origin = PinZoomPolicy.ZoomedImageOrigin(currentRect, newWidth, newHeight, anchorX, anchorY);
            var area = WorkAreaForPoint(anchorX, anchorY);
            var visibleRect = new PinRect(area.X, area.Y, area.Width, area.Height);
            var safeOrigin = PinZoomPolicy.ClampOriginDuringZoom(origin.X, origin.Y, newWidth, newHeight, visibleRect);
            _zoom = _targetZoom = clamped;
            _centerX = safeOrigin.X + newWidth / 2.0;
            _centerY = safeOrigin.Y + newHeight / 2.0;
            Layout();
        }
        else
        {
            _targetZoom = _zoom;
        }
        if (showHud) ShowHud(L($"缩放 {(int)Math.Round(_zoom * 100)}%", $"Zoom {(int)Math.Round(_zoom * 100)}%"));
        if (changed && notify) StateChanged?.Invoke(this, EventArgs.Empty);
    }

    private void ResetZoomToActualSize()
    {
        var (cursorX, cursorY) = WindowHelper.CursorPosition();
        var rect = CurrentImageRect();
        var inside = cursorX >= rect.X && cursorX <= rect.Right && cursorY >= rect.Y && cursorY <= rect.Bottom;
        var anchorX = inside ? cursorX : _centerX;
        var anchorY = inside ? cursorY : _centerY;
        AnimateZoomToScale(1.0, anchorX, anchorY, showHud: true);
    }

    private void AnimateZoomToScale(double targetScale, double anchorX, double anchorY, bool showHud)
    {
        _zoomTimer.Stop();
        CancelZoomAnimations();
        var clamped = PinLayout.ClampZoom(targetScale);
        var currentRect = CurrentImageRect();
        var newWidth = Math.Max(16.0, _width * clamped);
        var newHeight = Math.Max(16.0, _height * clamped);
        var anchoredOrigin = PinZoomPolicy.ZoomedImageOrigin(currentRect, newWidth, newHeight, anchorX, anchorY);
        var anchoredRect = new PinRect(anchoredOrigin.X, anchoredOrigin.Y, newWidth, newHeight);

        var area = WorkAreaForPoint(anchorX, anchorY);
        var scale = Math.Max(0.5, WindowHelper.DpiForRect(area.X, area.Y, area.Width, area.Height) / 96.0);
        var visibleRect = new PinRect(area.X, area.Y, area.Width, area.Height);
        var settledOrigin = PinZoomPolicy.SettledImageOrigin(anchoredRect, visibleRect, PinZoomPolicy.DefaultEdgeMarginDip * scale);
        var targetCenterX = settledOrigin.X + newWidth / 2.0;
        var targetCenterY = settledOrigin.Y + newHeight / 2.0;

        if (showHud) ShowHud(L($"缩放 {(int)Math.Round(clamped * 100)}%", $"Zoom {(int)Math.Round(clamped * 100)}%"));
        StartZoomAnimation(clamped, targetCenterX, targetCenterY, durationSeconds: 0.22, notifyOnComplete: true);
    }

    private void ScheduleZoomSettle(double referenceX, double referenceY)
    {
        if (_closed || _dragStart is not null) return;
        _lastZoomReferencePoint = (referenceX, referenceY);
        _zoomSettleTimer.Restart();
    }

    private void SettlePositionIntoVisibleScreen(double referenceX, double referenceY)
    {
        if (_closed || _dragStart is not null) return;
        _zoomSettleTimer.Stop();
        var currentRect = CurrentImageRect();
        var area = WorkAreaForPoint(referenceX, referenceY);
        var scale = Math.Max(0.5, WindowHelper.DpiForRect(area.X, area.Y, area.Width, area.Height) / 96.0);
        var visibleRect = new PinRect(area.X, area.Y, area.Width, area.Height);
        var settledOrigin = PinZoomPolicy.SettledImageOrigin(currentRect, visibleRect, PinZoomPolicy.DefaultEdgeMarginDip * scale);
        var targetCenterX = settledOrigin.X + currentRect.Width / 2.0;
        var targetCenterY = settledOrigin.Y + currentRect.Height / 2.0;

        if (double.Hypot(targetCenterX - _centerX, targetCenterY - _centerY) > 1.0)
        {
            StartZoomAnimation(_zoom, targetCenterX, targetCenterY, durationSeconds: 0.22, notifyOnComplete: true);
        }
        else
        {
            Layout(exact: true);
            StateChanged?.Invoke(this, EventArgs.Empty);
        }
    }

    private void StartZoomAnimation(
        double targetZoom,
        double targetCenterX,
        double targetCenterY,
        double durationSeconds,
        bool notifyOnComplete)
    {
        CancelZoomAnimations();
        var clampedZoom = PinLayout.ClampZoom(targetZoom);
        var zoomChanged = Math.Abs(clampedZoom - _zoom) > 5e-4;
        var centerChanged = double.Hypot(targetCenterX - _centerX, targetCenterY - _centerY) > 0.5;

        if (!_animationsEnabled || durationSeconds <= 0.001 || (!zoomChanged && !centerChanged))
        {
            _zoom = _targetZoom = clampedZoom;
            _centerX = targetCenterX;
            _centerY = targetCenterY;
            Layout(exact: true);
            if (notifyOnComplete) StateChanged?.Invoke(this, EventArgs.Empty);
            return;
        }

        _targetZoom = clampedZoom;
        _zoomAnim = new ZoomAnimationState(
            StartTick: Stopwatch.GetTimestamp(),
            DurationSeconds: durationSeconds,
            StartZoom: _zoom,
            TargetZoom: clampedZoom,
            StartCenterX: _centerX,
            StartCenterY: _centerY,
            TargetCenterX: targetCenterX,
            TargetCenterY: targetCenterY,
            NotifyOnComplete: notifyOnComplete);
        _zoomAnimTimer.Start();
    }

    private void StepZoomAnimation()
    {
        if (_closed || _zoomAnim is not { } anim)
        {
            CancelZoomAnimations();
            return;
        }
        var elapsed = (Stopwatch.GetTimestamp() - anim.StartTick) / (double)Stopwatch.Frequency;
        var t = Math.Clamp(elapsed / anim.DurationSeconds, 0.0, 1.0);
        // 三次缓出（1 - (1 - t)^3），与 macOS 柔和回落曲线一致。
        var eased = 1.0 - Math.Pow(1.0 - t, 3.0);

        if (t >= 1.0)
        {
            _zoomAnimTimer.Stop();
            _zoomAnim = null;
            _zoom = _targetZoom = anim.TargetZoom;
            _centerX = anim.TargetCenterX;
            _centerY = anim.TargetCenterY;
            Layout(exact: true);
            if (anim.NotifyOnComplete) StateChanged?.Invoke(this, EventArgs.Empty);
            return;
        }

        _zoom = anim.StartZoom + (anim.TargetZoom - anim.StartZoom) * eased;
        _centerX = anim.StartCenterX + (anim.TargetCenterX - anim.StartCenterX) * eased;
        _centerY = anim.StartCenterY + (anim.TargetCenterY - anim.StartCenterY) * eased;
        Layout(exact: false);
    }

    private void CancelZoomAnimations()
    {
        _zoomSettleTimer.Stop();
        _zoomAnimTimer.Stop();
        if (_zoomAnim is not null)
        {
            _zoomAnim = null;
            _targetZoom = _zoom;
        }
    }

    /// <summary>
    /// 按中心和倍率摆放图片；过程期仅做 40px 可见兜底，缩放停顿后再由回落动画对齐工作区安全边距。
    /// 中心移到另一块屏幕时，宿主窗口跟着换到那块屏幕的工作区。
    /// </summary>
    private void Layout(bool exact = false)
    {
        var area = DisplayArea.GetFromPoint(new PointInt32((int)Math.Round(_centerX), (int)Math.Round(_centerY)), DisplayAreaFallback.Nearest).WorkArea;
        if (!area.Equals(_host)) { Host(area); exact = true; }
        var width = Math.Max(16, (int)Math.Round(_width * _zoom));
        var height = Math.Max(16, (int)Math.Round(_height * _zoom));
        var clampedOrigin = PinZoomPolicy.ClampOriginDuringZoom(
            _centerX - width / 2.0,
            _centerY - height / 2.0,
            width,
            height,
            new PinRect(area.X, area.Y, area.Width, area.Height));
        var x = (int)Math.Round(clampedOrigin.X);
        var y = (int)Math.Round(clampedOrigin.Y);
        var scale = Math.Max(0.5, WindowHelper.ScaleFor(Hwnd));
        var padPx = (int)Math.Ceiling(PinShadow.ShadowPad * scale);
        var previous = _shown;
        _shown = new RectInt32(x - _host.X - padPx, y - _host.Y - padPx, width + padPx * 2, height + padPx * 2);
        var imgWidthDip = width / scale;
        var imgHeightDip = height / scale;
        var frameWidth = imgWidthDip + PinShadow.ShadowPad * 2;
        var frameHeight = imgHeightDip + PinShadow.ShadowPad * 2;
        _frame.Margin = new Thickness(_shown.X / scale, _shown.Y / scale, 0, 0);
        _frame.Width = frameWidth;
        _frame.Height = frameHeight;
        _normalShadow.UpdateSize(frameWidth, frameHeight);
        _elevatedShadow.UpdateSize(frameWidth, frameHeight);
        var borderCorner = _cornerRadius > 0
            ? PinShadow.ClampCornerRadius(_cornerRadius, imgWidthDip, imgHeightDip)
            : Math.Min(3.0, Math.Min(imgWidthDip, imgHeightDip) * 0.5);
        _hoverBorder.CornerRadius = new CornerRadius(borderCorner);
        _clickThroughCue.RadiusX = _clickThroughCue.RadiusY = borderCorner;
        if (_groupEditor is not null) return;
        if (exact || previous.Width == 0) { _regionTimer.Stop(); SetRegion(_shown); return; }
        var left = Math.Min(previous.X, _shown.X);
        var top = Math.Min(previous.Y, _shown.Y);
        SetRegion(new RectInt32(left, top, Math.Max(previous.X + previous.Width, _shown.X + _shown.Width) - left, Math.Max(previous.Y + previous.Height, _shown.Y + _shown.Height) - top));
        _regionTimer.Stop();
        _regionTimer.Start();
    }

    /// <summary>窗口客户区正好盖住 area（工作区）；WinUI 留下的细框落在外面，被窗口区域裁掉。</summary>
    private void Host(RectInt32 area)
    {
        _host = area;
        var outer = WindowHelper.OuterRectForClient(Hwnd, area.X, area.Y, area.Width, area.Height);
        AppWindow.MoveAndResize(new RectInt32(outer.X, outer.Y, outer.Width, outer.Height));
        // 换到 DPI 不同的屏幕时系统可能按新 DPI 改过窗口大小：客户区不对就再摆一次。
        var (_, _, width, height) = WindowHelper.ClientRectInWindow(Hwnd);
        if (width == area.Width && height == area.Height) return;
        outer = WindowHelper.OuterRectForClient(Hwnd, area.X, area.Y, area.Width, area.Height);
        AppWindow.MoveAndResize(new RectInt32(outer.X, outer.Y, outer.Width, outer.Height));
    }

    /// <summary>只有图片及阴影这块接收鼠标、参与绘制；rect 相对客户区。</summary>
    private void SetRegion(RectInt32 rect)
    {
        var (clientX, clientY, _, _) = WindowHelper.ClientRectInWindow(Hwnd);
        TransparentWindow.SetHitRegion(Hwnd, [(clientX + rect.X, clientY + rect.Y, rect.Width, rect.Height)]);
    }

    private void EndDrag()
    {
        if (_dragStart is null) return;
        _dragStart = null;
        // 拖到边上被夹住时，以图片实际所在位置为新的缩放中心（_shown 四周对称扩了 padPx，中心不变）。
        _centerX = _host.X + _shown.X + _shown.Width / 2.0;
        _centerY = _host.Y + _shown.Y + _shown.Height / 2.0;
        UpdateMouseInteractivity();
        UpdateInteractionVisuals();
        Layout(exact: true);
        StateChanged?.Invoke(this, EventArgs.Empty);
    }

    // ───────────── 右键菜单与键盘 ─────────────

    private void ShowContextMenu(ContextRequestedEventArgs args)
    {
        args.Handled = true;
        if (IsPointerBlocked) return;
        _activeMenu?.Hide();

        // 必须设 ShouldConstrainToRootBounds = false：钉图窗口由 SetWindowRgn 裁切为图片大小，
        // 只有独立弹出窗口才不会被裁切，级联子菜单（收藏到）也能完整显示。
        var menu = new MenuFlyout { ShouldConstrainToRootBounds = false };
        PopulateContextMenu(menu);
        menu.Opening += (_, _) =>
        {
            _activeMenu = menu;
            UpdateMouseInteractivity();
        };
        menu.Closed += (_, _) =>
        {
            if (ReferenceEquals(_activeMenu, menu))
            {
                _activeMenu = null;
                _activeDeleteMenuItem = null;
                UpdateMouseInteractivity();
            }
        };
        _activeMenu = menu;
        UpdateMouseInteractivity();
        try
        {
            menu.ShowAt(_contentBox, args.TryGetPosition(_contentBox, out var pos)
                ? new FlyoutShowOptions { Position = pos }
                : new FlyoutShowOptions());
        }
        catch (Exception error)
        {
            Log.Error("打开钉图右键菜单失败", error);
            if (ReferenceEquals(_activeMenu, menu))
            {
                _activeMenu = null;
                _activeDeleteMenuItem = null;
                UpdateMouseInteractivity();
            }
        }
    }

    private void PopulateContextMenu(MenuFlyout menu)
    {
        var liveRecord = FindLiveRecord();

        // Group 1 — 内容操作
        var formatLabel = ImageExport.DisplayName(_services.Settings.Current.ImageExportFormat);
        menu.Items.Add(MenuItem(L("复制（Ctrl+C）", "Copy (Ctrl+C)"), Icons.Copy, CopyAsync));
        menu.Items.Add(MenuItem(L("下载", "Download"), Icons.Download, DownloadAsync));
        menu.Items.Add(MenuItem(L($"另存为 {formatLabel}…（Ctrl+S）", $"Save As {formatLabel}… (Ctrl+S)"), Icons.Save, SaveAsAsync));
        if (_isImage)
        {
            if (IsEditableImage && _services.RequestEdit is { } requestEdit)
                menu.Items.Add(MenuItem(L("编辑标注（Ctrl+E）", "Edit Annotations (Ctrl+E)"), Icons.Edit, () => requestEdit(this)));
            menu.Items.Add(MenuItem(L("识别文字", "Recognize Text (OCR)"), Icons.Ocr, RecognizeTextAsync));
            menu.Items.Add(MenuItem(L("加入拼图", "Add to Collage"), Icons.Image, AddToCollageAsync));
        }
        if (liveRecord is { Kind: ClipboardKind.Link }
            && Uri.TryCreate(liveRecord.UrlString, UriKind.Absolute, out var link)
            && link.Scheme is "http" or "https")
        {
            menu.Items.Add(MenuItem(L("打开链接", "Open Link"), Icons.Globe, async () => await Launcher.LaunchUriAsync(link)));
        }
        if (_services.Clipboard is not null && _services.PasteTarget is not null)
        {
            var agents = AgentOutboundService.EnabledAgents(_services.Settings.Current);
            if (agents.Count > 0)
            {
                var sendAiSub = new MenuFlyoutSubItem { Text = L("发送到 AI", "Send to AI"), Icon = new FontIcon { Glyph = Icons.Export } };
                foreach (var agent in agents)
                {
                    var capturedAgent = agent;
                    sendAiSub.Items.Add(MenuItem(capturedAgent.DisplayName, Icons.Paste, () => SendPinToAgentAsync(liveRecord, capturedAgent)));
                }
                sendAiSub.Items.Add(new MenuFlyoutSeparator());
                sendAiSub.Items.Add(MenuItem(L("复制 CLI 引用 (@path)", "Copy CLI Reference (@path)"), Icons.Copy, () => CopyPinCliReferenceAsync(liveRecord)));
                menu.Items.Add(sendAiSub);
            }
        }

        // Group 2 — 历史管理（仅在仍关联有效历史记录时显示）
        if (liveRecord is not null)
        {
            var groups = _services.History.Groups();
            var membership = _services.History.GroupMembershipIndex();
            var hadFolders = membership.TryGetValue(liveRecord.Id, out var folders) && folders.Count > 0;
            var groupNames = groups.ToDictionary(g => g.Id, g => g.Group.Name);

            menu.Items.Add(new MenuFlyoutSeparator());
            menu.Items.Add(MenuItem(
                (liveRecord.IsFavorite ? L("取消收藏", "Unstar") : L("收藏", "Star")) + Shortcut(_services.Settings.Current.FavoriteHotKey),
                Icons.Favorite,
                () => ToggleFavoriteAsync(liveRecord, hadFolders)));
            menu.Items.Add(BuildAddToFolderSubMenu(
                groups,
                membership,
                [liveRecord.Id],
                (groupId, isMember) => _ = SetGroupMembershipAsync(liveRecord.Id, groupId, groupNames.GetValueOrDefault(groupId), isMember),
                () => BeginNewGroup(liveRecord)));
        }

        // Group 3 — 视图控制
        menu.Items.Add(new MenuFlyoutSeparator());
        menu.Items.Add(MenuItem(L("恢复原始尺寸 (100%)（Ctrl+0）", "Actual Size (100%) (Ctrl+0)"), Icons.Image, ResetZoomToActualSize));
        var opacitySub = new MenuFlyoutSubItem { Text = L("不透明度", "Opacity"), Icon = new FontIcon { Glyph = Icons.Palette } };
        foreach (var preset in PinLayout.OpacityPresets)
        {
            var targetOpacity = preset;
            var selected = Math.Abs(_opacity - targetOpacity) < 0.025;
            opacitySub.Items.Add(MenuItem($"{(int)Math.Round(targetOpacity * 100)}%", selected ? Icons.Check : "", () => ApplyOpacity(targetOpacity)));
        }
        menu.Items.Add(opacitySub);
        menu.Items.Add(MenuItem(
            _isClickThrough ? L("取消点击穿透（Ctrl+T）", "Disable Click-Through (Ctrl+T)") : L("点击穿透（Ctrl+T）", "Click-Through (Ctrl+T)"),
            _isClickThrough ? Icons.Check : Icons.Select,
            () => SetClickThrough(!_isClickThrough)));
        if (_services.CanReopenClosedPin?.Invoke() == true && _services.ReopenClosedPin is { } reopen)
        {
            menu.Items.Add(MenuItem(L("恢复最近关闭的贴图", "Reopen Closed Pin"), Icons.Refresh, reopen));
        }

        // Group 4 — 删除 / 关闭
        menu.Items.Add(new MenuFlyoutSeparator());
        _activeDeleteMenuItem = null;
        if (liveRecord is not null)
        {
            var delete = MenuItem(L("从历史中删除并关闭", "Delete from History & Close"), Icons.Delete, () => DeleteAndCloseAsync(liveRecord));
            delete.Foreground = Palette.Brush(_palette.Danger);
            _activeDeleteMenuItem = delete;
            menu.Items.Add(delete);
        }
        menu.Items.Add(MenuItem(L("关闭钉图（Esc）", "Close Pin (Esc)"), Icons.Close, Close));
    }

    private async void OnPreviewKeyDown(object sender, KeyRoutedEventArgs args)
    {
        if (_closed) return;
        if (_groupEditor is { } editor)
        {
            if (editor.HandleKey(args.Key)) args.Handled = true;
            return;
        }
        if (_activeMenu is not null)
        {
            if (args.Key == VirtualKey.Escape)
            {
                _activeMenu.Hide();
                args.Handled = true;
            }
            return;
        }

        var ctrl = IsDown(VirtualKey.Control);
        var alt = IsDown(VirtualKey.Menu);
        var shift = IsDown(VirtualKey.Shift);
        var win = IsDown(VirtualKey.LeftWindows) || IsDown(VirtualKey.RightWindows);
        var modifiers = (ctrl ? HotKey.ModControl : 0) | (alt ? HotKey.ModAlt : 0) | (shift ? HotKey.ModShift : 0) | (win ? HotKey.ModWin : 0);

        if (_services.Settings.Current.FavoriteHotKey.Matches((uint)args.Key, modifiers) && FindLiveRecord() is { } live)
        {
            args.Handled = true;
            var membership = _services.History.GroupMembershipIndex();
            var hadFolders = membership.TryGetValue(live.Id, out var folders) && folders.Count > 0;
            await ToggleFavoriteAsync(live, hadFolders);
            return;
        }

        if (args.Key == VirtualKey.Escape)
        {
            args.Handled = true;
            Close();
        }
        else if (ctrl && !alt && !shift && !win && args.Key == VirtualKey.C)
        {
            args.Handled = true;
            await CopyAsync();
        }
        else if (ctrl && !alt && !shift && !win && args.Key == VirtualKey.S)
        {
            args.Handled = true;
            await SaveAsAsync();
        }
        else if (ctrl && !alt && !shift && !win && args.Key == VirtualKey.E && IsEditableImage && _services.RequestEdit is { } requestEdit)
        {
            args.Handled = true;
            await requestEdit(this);
        }
        else if (ctrl && !alt && !shift && !win && args.Key == VirtualKey.T)
        {
            args.Handled = true;
            SetClickThrough(!_isClickThrough);
        }
        else if (ctrl && !alt && !shift && !win && args.Key is VirtualKey.Number0 or VirtualKey.NumberPad0)
        {
            args.Handled = true;
            ResetZoomToActualSize();
        }
        else if (!ctrl && alt && !shift && !win && args.Key is VirtualKey.Up or VirtualKey.Add or (VirtualKey)187)
        {
            args.Handled = true;
            ApplyOpacity(_opacity + 0.1);
        }
        else if (!ctrl && alt && !shift && !win && args.Key is VirtualKey.Down or VirtualKey.Subtract or (VirtualKey)189)
        {
            args.Handled = true;
            ApplyOpacity(_opacity - 0.1);
        }
    }

    private ClipboardRecord? FindLiveRecord()
    {
        if (_recordId is not { } id) return null;
        try { return _services.History.FindRecord(id); }
        catch (Exception error)
        {
            Log.Error("查询钉图关联历史记录失败", error);
            return null;
        }
    }

    private async Task SendPinToAgentAsync(ClipboardRecord? liveRecord, AgentDescriptor agent)
    {
        if (_working || _closed || _services.Clipboard is null || _services.PasteTarget is null) return;
        _working = true;
        try
        {
            var maxEdge = _services.Settings.Current.AgentImageMaxPixelEdge;
            string notice;
            if (liveRecord is not null && !_usesRenderedPngForExport)
            {
                try
                {
                    notice = await AgentOutboundService.SendToAgentAsync(liveRecord, agent, _services.History, _services.Clipboard, _services.PasteTarget, maxEdge);
                }
                catch (FileNotFoundException) when (_isImage)
                {
                    var png = await EnsurePngAsync();
                    notice = await AgentOutboundService.SendPngToAgentAsync(png, agent, _services.Clipboard.WriteImageAsync, _services.Clipboard, _services.PasteTarget, maxEdge);
                }
            }
            else
            {
                var png = await EnsurePngAsync();
                notice = await AgentOutboundService.SendPngToAgentAsync(png, agent, _services.Clipboard.WriteImageAsync, _services.Clipboard, _services.PasteTarget, maxEdge);
            }
            if (_closed) return;
            _services.Notice(notice);
        }
        catch (Exception error)
        {
            Log.Error("钉图发送到 AI 失败", error);
            if (!_closed)
                _services.Notice(L($"发送到 {agent.DisplayName} 失败：{error.Message}", $"Failed to send to {agent.DisplayName}: {error.Message}"));
        }
        finally
        {
            _working = false;
        }
    }

    private async Task CopyPinCliReferenceAsync(ClipboardRecord? liveRecord)
    {
        if (_working || _closed || _services.Clipboard is null) return;
        _working = true;
        try
        {
            var maxEdge = _services.Settings.Current.AgentImageMaxPixelEdge;
            if (liveRecord is not null && !_usesRenderedPngForExport)
            {
                try
                {
                    await AgentOutboundService.CopyCliPathReferenceAsync(liveRecord, _services.History, _services.Clipboard, maxImagePixelEdge: maxEdge);
                }
                catch (FileNotFoundException) when (_isImage)
                {
                    var png = await EnsurePngAsync();
                    await AgentOutboundService.CopyCliPathReferenceFromPngAsync(png, _services.Clipboard, maxImagePixelEdge: maxEdge);
                }
            }
            else
            {
                var png = await EnsurePngAsync();
                await AgentOutboundService.CopyCliPathReferenceFromPngAsync(png, _services.Clipboard, maxImagePixelEdge: maxEdge);
            }
            if (_closed) return;
            _services.Notice(L("已复制 CLI 引用 (@path)", "Copied CLI reference (@path)"));
        }
        catch (Exception error)
        {
            Log.Error("钉图复制 CLI 引用失败", error);
            if (!_closed)
                _services.Notice(L($"复制 CLI 引用失败：{error.Message}", $"Failed to copy CLI reference: {error.Message}"));
        }
        finally
        {
            _working = false;
        }
    }

    private async Task<byte[]> EnsurePngAsync() =>
        _png ??= await ImageRendering.PngAsync(_view, _width, _height);

    private async Task CopyAsync()
    {
        if (_working || _closed) return;
        _working = true;
        try
        {
            var live = _usesRenderedPngForExport ? null : FindLiveRecord();
            if (live is not null)
            {
                try
                {
                    await _services.History.CopyAsync(live);
                }
                catch (FileNotFoundException) when (_isImage)
                {
                    await _services.CopyPng(await EnsurePngAsync());
                }
            }
            else
            {
                await _services.CopyPng(await EnsurePngAsync());
            }
            _services.Notice(L("已复制到剪贴板。", "Copied to clipboard."));
        }
        catch (Exception error)
        {
            Log.Error("复制钉图失败", error);
            _services.Notice(L("无法复制钉图，请检查剪贴板后重试。", "Unable to copy pin. Check the clipboard and try again."));
        }
        finally { _working = false; }
    }

    private async Task DownloadAsync()
    {
        if (_working || _closed) return;
        _working = true;
        try
        {
            var directory = ExportPaths.ResolveExportDirectory(_services.Settings.Current);
            var format = _services.Settings.Current.ImageExportFormat;
            var live = _usesRenderedPngForExport ? null : FindLiveRecord();
            if (live is not null)
            {
                try
                {
                    await ClipboardRecordExport.SaveAsync(
                        live,
                        _services.History.ImageFilePath(live),
                        directory,
                        format,
                        path => ImageCodec.TranscodeFileAsync(path, format));
                }
                catch (FileNotFoundException) when (_isImage)
                {
                    var png = await EnsurePngAsync();
                    var encoded = await ImageCodec.EncodeImageAsync(png, format);
                    await Task.Run(() => ClipboardRecordExport.SaveImage(encoded, directory, format));
                }
            }
            else
            {
                var png = await EnsurePngAsync();
                var encoded = await ImageCodec.EncodeImageAsync(png, format);
                await Task.Run(() => ClipboardRecordExport.SaveImage(encoded, directory, format));
            }
            _services.Notice(ExportPaths.SavedNotice(directory) + L("。", "."));
        }
        catch (Exception error)
        {
            Log.Error("下载钉图失败", error);
            _services.Notice(L("无法保存钉图，请检查保存目录权限。", "Unable to save pin. Check the save folder permissions."));
        }
        finally { _working = false; }
    }

    private async Task SaveAsAsync()
    {
        if (_working || _closed) return;
        _working = true;
        try
        {
            var png = await EnsurePngAsync();
            var initialDirectory = ExportPaths.ResolveExportDirectory(_services.Settings.Current);
            if (await ImageRendering.SaveAsAsync(png, Hwnd, initialDirectory, _services.Settings.Current.ImageExportFormat))
                _services.Notice(L("钉图已保存。", "Pin saved."));
        }
        catch (Exception error)
        {
            Log.Error("另存钉图失败", error);
            _services.Notice(L("无法保存钉图，请检查保存目录后重试。", "Unable to save pin. Check the save folder and try again."));
        }
        finally { _working = false; }
    }

    private async Task RecognizeTextAsync()
    {
        if (_working || _closed || !_isImage) return;
        _working = true;
        try
        {
            var png = await EnsurePngAsync();
            var recognized = (await OcrService.RecognizeAsync(png)).Trim();
            if (recognized.Length == 0)
            {
                _services.Notice(L("未识别到文字。", "No text recognized."));
                return;
            }
            await _services.History.CopyTextAsync(recognized);
            _services.Notice(L("已识别并复制文字。", "Text recognized and copied."));
        }
        catch (Exception error)
        {
            Log.Error("钉图识别文字失败", error);
            _services.Notice(error.Message);
        }
        finally { _working = false; }
    }

    private async Task AddToCollageAsync()
    {
        if (_working || _closed || !_isImage) return;
        _working = true;
        try
        {
            var png = await EnsurePngAsync();
            await _services.AddToCollage(png);
        }
        catch (Exception error)
        {
            Log.Error("钉图加入拼图失败", error);
            _services.Notice(L("无法把图片加入拼图。", "Unable to add image to collage."));
        }
        finally { _working = false; }
    }

    private async Task ToggleFavoriteAsync(ClipboardRecord record, bool hadFolders)
    {
        try
        {
            await Task.Run(() => _services.History.ToggleFavorite(record));
            if (_closed) return;
            _services.Notice(record.IsFavorite
                ? (hadFolders
                    ? L("已取消收藏，并已从所属收藏夹移出。", "Unstarred and removed from folders.")
                    : L("已取消收藏。", "Removed star."))
                : L("已收藏。", "Starred."));
        }
        catch (Exception error)
        {
            Log.Error("钉图修改收藏失败", error);
            _services.Notice(L("无法修改收藏，请检查磁盘空间和文件权限。", "Could not update star. Check disk space and permissions."));
        }
    }

    private async Task SetGroupMembershipAsync(Guid recordId, Guid groupId, string? groupName, bool isMember)
    {
        try
        {
            await Task.Run(() => _services.History.SetGroupMembership([recordId], groupId, isMember));
            if (_closed) return;
            var name = string.IsNullOrWhiteSpace(groupName) ? L("收藏夹", "Folder") : groupName;
            _services.Notice(isMember
                ? L($"已收藏到「{name}」。", $"Added to \"{name}\".")
                : L($"已移出「{name}」。", $"Removed from \"{name}\"."));
        }
        catch (Exception error)
        {
            Log.Error("钉图修改收藏夹成员失败", error);
            _services.Notice(L("无法修改收藏夹，请检查磁盘空间和文件权限。", "Could not update folder. Check disk space and permissions."));
        }
    }

    private void BeginNewGroup(ClipboardRecord record)
    {
        if (_closed) return;
        _activeMenu?.Hide();
        CloseGroupEditor(restoreRegion: false);

        var groups = _services.History.Groups();
        var defaultName = ClipboardGroupPalette.DefaultName(record);
        var nextColor = ClipboardGroupPalette.NextColorIndex(groups.Select(g => g.Group));

        // 钉图是 TransparentBackdrop 分层窗口：严禁使用 withScrim: true（会创建 RoundedShadow / DropShadow 产生深色伪影），
        // 改为外包一层半透明纯色底板，同时把窗口区域暂时扩到整个工作区客户区，避免被 SetWindowRgn 裁切。
        _groupEditorRecordId = record.Id;
        _groupEditorInitialColor = nextColor;
        _groupEditor = CreateGroupEditor(record.Id, defaultName, nextColor, initialCollects: false);

        var backdrop = new Grid { Background = Palette.Brush(Color.FromArgb(71, 0, 0, 0)) };
        backdrop.Tapped += (_, e) =>
        {
            e.Handled = true;
            CloseGroupEditor(restoreRegion: true);
        };
        backdrop.Children.Add(_groupEditor.Element);
        _groupEditorBackdrop = backdrop;

        _regionTimer.Stop();
        UpdateMouseInteractivity();
        FloatingWindow.ClipToClient(this);
        _root.Children.Add(backdrop);
        Activate();
        WindowHelper.BringToForeground(Hwnd);
    }

    private GroupEditorView CreateGroupEditor(Guid recordId, string initialName, int initialColorIndex, bool initialCollects)
    {
        var editor = new GroupEditorView(
            _palette,
            isNew: true,
            initialName,
            initialColorIndex,
            initialCollects,
            recordCount: 1,
            (submittedName, submittedColor, submittedCollects) => _ = SaveNewGroupAsync(recordId, submittedName, submittedColor, submittedCollects),
            () => CloseGroupEditor(restoreRegion: true),
            withScrim: false,
            cardWidth: 340);
        editor.Element.Tapped += (_, e) => e.Handled = true;
        return editor;
    }

    private void RebuildOpenGroupEditor()
    {
        if (_groupEditor is null || _groupEditorBackdrop is null || _groupEditorRecordId is not { } recordId) return;

        var currentName = "";
        var currentColor = _groupEditorInitialColor;
        var currentCollects = false;
        if (_groupEditor.Card.Child is StackPanel layout)
        {
            foreach (var child in layout.Children)
            {
                if (child is TextBox nameBox)
                {
                    currentName = nameBox.Text;
                }
                else if (child is CheckBox collectsBox)
                {
                    currentCollects = collectsBox.IsChecked == true;
                }
                else if (child is StackPanel colorsRow && colorsRow.Orientation == Orientation.Horizontal)
                {
                    for (var i = 0; i < colorsRow.Children.Count; i++)
                    {
                        if (colorsRow.Children[i] is Border { BorderBrush: SolidColorBrush { Color.A: > 0 } })
                        {
                            currentColor = i;
                            break;
                        }
                    }
                }
            }
        }

        _groupEditor = CreateGroupEditor(recordId, currentName, currentColor, currentCollects);
        _groupEditorBackdrop.Children.Clear();
        _groupEditorBackdrop.Children.Add(_groupEditor.Element);
    }

    private void CloseGroupEditor(bool restoreRegion)
    {
        if (_groupEditorBackdrop is not null)
        {
            _root.Children.Remove(_groupEditorBackdrop);
            _groupEditorBackdrop = null;
        }
        _groupEditor = null;
        _groupEditorRecordId = null;
        if (!_closed)
        {
            UpdateMouseInteractivity();
            if (restoreRegion)
            {
                if (_shown.Width > 0) SetRegion(_shown);
                _root.Focus(FocusState.Programmatic);
            }
        }
    }

    private async Task SaveNewGroupAsync(Guid recordId, string name, int colorIndex, bool collects)
    {
        CloseGroupEditor(restoreRegion: true);
        try
        {
            var created = await Task.Run(() => _services.History.CreateGroup(name, colorIndex, [recordId], startCollecting: collects));
            if (_closed) return;
            _services.Notice(collects
                ? L($"已新建收藏夹「{created.Name}」并开始收集。", $"Created folder \"{created.Name}\" and started collecting.")
                : L($"已收藏到「{created.Name}」。", $"Added to \"{created.Name}\"."));
        }
        catch (Exception error)
        {
            Log.Error("钉图新建收藏夹失败", error);
            _services.Notice(L("无法保存收藏夹，请检查磁盘空间和文件权限。", "Could not save folder. Check disk space and permissions."));
        }
    }

    private async Task DeleteAndCloseAsync(ClipboardRecord record)
    {
        if (_working || _closed) return;
        _working = true;
        try
        {
            await Task.Run(() => _services.History.Delete(record));
            _recordId = null;
            _services.Notice(L("已从历史中删除。", "Deleted from history."));
            if (!_closed) Close();
        }
        catch (Exception error)
        {
            Log.Error("钉图删除历史记录失败", error);
            _services.Notice(L("删除失败，请检查磁盘空间和文件权限。", "Delete failed. Check disk space and permissions."));
        }
        finally { _working = false; }
    }

    private static string Shortcut(HotKey hotKey) => hotKey.IsAssigned ? L($"（{hotKey}）", $" ({hotKey})") : "";

    private static MenuFlyoutItem MenuItem(string text, string glyph, Action action)
    {
        var item = new MenuFlyoutItem { Text = text };
        if (!string.IsNullOrEmpty(glyph)) item.Icon = new FontIcon { Glyph = glyph };
        item.Click += (_, _) => action();
        return item;
    }

    private static MenuFlyoutItem MenuItem(string text, string glyph, Func<Task> action)
    {
        var item = new MenuFlyoutItem { Text = text };
        if (!string.IsNullOrEmpty(glyph)) item.Icon = new FontIcon { Glyph = glyph };
        item.Click += async (_, _) =>
        {
            try { await action(); }
            catch (Exception error) { Log.Error($"执行钉图菜单「{text}」失败", error); }
        };
        return item;
    }

    private static bool IsDown(VirtualKey key) =>
        InputKeyboardSource.GetKeyStateForCurrentThread(key).HasFlag(CoreVirtualKeyStates.Down);

    private sealed class ShadowLayer
    {
        public Grid Grid { get; }
        private readonly ColumnDefinition _left;
        private readonly ColumnDefinition _right;
        private readonly RowDefinition _top;
        private readonly RowDefinition _bottom;
        private readonly double _sideDip;
        private readonly double _topDip;
        private readonly double _bottomDip;
        private readonly Image[] _tiles;

        private ShadowLayer(
            Grid grid,
            ColumnDefinition left,
            ColumnDefinition right,
            RowDefinition top,
            RowDefinition bottom,
            double sideDip,
            double topDip,
            double bottomDip,
            Image[] tiles)
        {
            Grid = grid;
            _left = left;
            _right = right;
            _top = top;
            _bottom = bottom;
            _sideDip = sideDip;
            _topDip = topDip;
            _bottomDip = bottomDip;
            _tiles = tiles;
        }

        public static ShadowLayer Build(PinShadowSlices slices, double tileScale)
        {
            var sideDip = slices.SideSlicePx / tileScale;
            var topDip = slices.TopSlicePx / tileScale;
            var bottomDip = slices.BottomSlicePx / tileScale;
            var grid = new Grid { IsHitTestVisible = false };
            var left = new ColumnDefinition { Width = new GridLength(sideDip) };
            var right = new ColumnDefinition { Width = new GridLength(sideDip) };
            var top = new RowDefinition { Height = new GridLength(topDip) };
            var bottom = new RowDefinition { Height = new GridLength(bottomDip) };
            grid.ColumnDefinitions.Add(left);
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            grid.ColumnDefinitions.Add(right);
            grid.RowDefinitions.Add(top);
            grid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
            grid.RowDefinitions.Add(bottom);

            var tiles = new Image[8];
            tiles[0] = Place(grid, slices.TopLeft, 0, 0);
            tiles[1] = Place(grid, slices.Top, 0, 1);
            tiles[2] = Place(grid, slices.TopRight, 0, 2);
            tiles[3] = Place(grid, slices.Left, 1, 0);
            tiles[4] = Place(grid, slices.Right, 1, 2);
            tiles[5] = Place(grid, slices.BottomLeft, 2, 0);
            tiles[6] = Place(grid, slices.Bottom, 2, 1);
            tiles[7] = Place(grid, slices.BottomRight, 2, 2);

            return new ShadowLayer(grid, left, right, top, bottom, sideDip, topDip, bottomDip, tiles);
        }

        public void UpdateSize(double frameWidth, double frameHeight)
        {
            var side = frameWidth < _sideDip * 2 ? Math.Max(0, frameWidth * 0.5) : _sideDip;
            double top, bottom;
            var verticalSum = _topDip + _bottomDip;
            if (frameHeight < verticalSum && verticalSum > 0)
            {
                top = Math.Max(0, frameHeight * (_topDip / verticalSum));
                bottom = Math.Max(0, frameHeight - top);
            }
            else
            {
                top = _topDip;
                bottom = _bottomDip;
            }
            _left.Width = new GridLength(side);
            _right.Width = new GridLength(side);
            _top.Height = new GridLength(top);
            _bottom.Height = new GridLength(bottom);
        }

        public void Clear()
        {
            foreach (var tile in _tiles) tile.Source = null;
            Grid.Children.Clear();
        }

        private static Image Place(Grid grid, PinShadowTile tile, int row, int column)
        {
            var bitmap = new WriteableBitmap(tile.Width, tile.Height);
            using (var stream = bitmap.PixelBuffer.AsStream())
            {
                stream.Write(tile.Pixels, 0, tile.Pixels.Length);
            }
            bitmap.Invalidate();
            var image = new Image { Source = bitmap, Stretch = Stretch.Fill, IsHitTestVisible = false };
            Grid.SetRow(image, row);
            Grid.SetColumn(image, column);
            grid.Children.Add(image);
            return image;
        }
    }
}
