using System.Diagnostics;
using Microsoft.UI;
using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Presentation;
using PastePlus.Core.Records;
using PastePlus.Core.Services;
using PastePlus.Core.Settings;
using PastePlus.Native.Capture;
using PastePlus.Native.Clipboard;
using PastePlus.Native.Windowing;
using Windows.Foundation;
using Windows.Graphics;
using Windows.System;
using Windows.UI.Core;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

/// <summary>
/// 每屏冻结选区与标注；坐标统一存为原始像素，导出只渲染选区内容。
/// 显示在复用的 <see cref="CaptureHost"/> 里：截图状态每次新建，宿主窗口截完隐藏、下次再用。
/// </summary>
internal sealed partial class ScreenshotWindow
{
    private readonly CaptureHost _host;
    private ScreenFrame _frame;
    private readonly Palette _palette;
    private readonly IReadOnlyList<CaptureWindowInfo> _windows;
    /// <summary>本次截图会话的界面元素空间缓存（多块屏共享，会话结束由 App 清空）。</summary>
    private readonly CaptureSpatialIndex _spatialIndex;
    /// <summary>悬停时识别到的界面元素（屏幕物理像素）及它所在的顶层窗口；单击时优先选它。</summary>
    private CaptureRegion? _element;
    private nint _elementWindow;
    /// <summary>最新的悬停位置（DIP）和它下面的顶层窗口 / 最深子窗口：窗口或子窗口一变就立即切换吸附框。</summary>
    private Point? _hoverPoint;
    private nint _hoverWindow;
    private nint _hoverChild;
    /// <summary>待派发的识别请求（只留最新一个）、派发节流与显式取消的代数。</summary>
    private (CaptureWindowInfo Window, nint Child, int X, int Y)? _detectRequest;
    private long _lastDispatchTicks = long.MinValue / 2;
    private int _detectEpoch;
    /// <summary>最近一次识别结果：同一像素点上缓存仍没覆盖时直接用它，不再重复派发。</summary>
    private (nint Window, int X, int Y, CaptureElementDetection Detection)? _lastDetection;
    private nint _lazyRetryWindow;
    private int _lazyRetryStage;
    private UiTimer? _detectTimer;
    private UiTimer? _retryTimer;
    /// <summary>延迟大于 0 时的停留计时：指针停够这么久才出更细的元素。</summary>
    private UiTimer? _settleTimer;
    private readonly bool _animationsEnabled = new Windows.UI.ViewManagement.UISettings().AnimationsEnabled;
    private readonly CaptureSnapMorph _snapMorph = new();
    private bool _morphSubscribed;
    private CaptureSnapTarget? _hoverTarget;
    private nint _hoverTargetWindow;
    private nint _lockedOccludedWindow;
    private nint _xrayShownWindow;
    private byte[]? _pristinePixels;
    private int _backgroundRefreshEpoch;
    private readonly record struct CachedOccludedWindow(CaptureRegion Bounds, byte[] Pixels, ImageSource? PreviewSource);
    private readonly Dictionary<nint, CachedOccludedWindow> _occludedWindows = [];
    private readonly Dictionary<nint, Task<CapturedWindowFrame?>> _occludedWindowTasks = [];
    private Point? _hoverCandidatePoint;
    private CaptureSnapMorph.Sample? _morphSample;
    private CaptureSnapHierarchy _hoverHierarchy = CaptureSnapHierarchy.Empty;
    private bool _scrollLevelLocked;
    private bool _hasDetectedElementsForPoint;
    private int _pendingScrollSteps;
    private readonly CaptureSnapScrollAccumulator _scrollAccumulator = new();
    private bool _scrollHintVisible;
    private UiTimer? _scrollHintTimer;
    private readonly CaptureDocument _document = new();
    private readonly SettingsService _settings;
    private readonly Grid _root = new();
    private readonly CursorCanvas _overlay = new();
    private ScrollViewer? _imageScroller;
    private readonly Canvas _scene = new() { IsHitTestVisible = false, Visibility = Visibility.Collapsed };
    private readonly Canvas _annotations = new();
    private readonly Rectangle _selection;
    private readonly CursorGrid _toolbar;
    private readonly TextBlock _hint;
    private Border? _instructions;
    private UiTimer? _statusTimer;
    /// <summary>这次截图建的计时器，关闭时全部退订（见 <see cref="UiTimer"/>）。</summary>
    private readonly List<UiTimer> _timers = [];
    private readonly PastePlus.App.Services.LiveObjects.Token _live = PastePlus.App.Services.LiveObjects.Track("截图");
    private readonly TextBox _text;
    private readonly Func<byte[], Task> _copy;
    /// <summary>复制识别出的文字、取色值：写入剪贴板并记入历史（App 传入 HistoryService.CopyTextAsync）。</summary>
    private readonly Func<string, Task> _copyText;
    private readonly Func<PinCreationData, Task> _pin;
    private readonly Action _finish;
    private readonly Action<string> _notice;
    private readonly Action? _onScreenshotSaved;
    /// <summary>打开「设置 › AI 与 Agent」；助手里先关掉截图再调用。</summary>
    private readonly Action? _openAgentSettings;
    private readonly MultiMonitorCaptureSession? _session;
    private readonly int _monitorIndex;
    private readonly PinEditOptions? _pinEdit;
    private CaptureRegion? _sharedSelection;
    private bool _sharedSelectionIsSizeOwner;
    private (int X, int Y)? _dragStartScreen;
    private ImageSource? _background;
    private Point? _start;
    private CapturePoint? _strokeStart;
    private CapturePoint _textStart;
    private CaptureAnnotation? _draft;
    private CaptureRegion _region;
    private CaptureTool _tool;
    private Guid? _selectedId;
    private CaptureAnnotation? _moving;
    private CapturePoint _moveStart;
    private CaptureAnnotation? _movePreview;
    private double _cornerRadius;
    private bool _numbered;
    private readonly List<CapturePoint> _penPoints = [];
    private string _lineStyle = "solid";
    private uint _color = AnnotationColors.Default;
    /// <summary>最近一次在色盘里选的颜色，色板最后一格。</summary>
    private uint? _customColor;
    private double _size = 3;
    private double _textSize = 18;
    private bool _curved;
    private HighlighterStyle _highlighterStyle;
    private double _highlighterOpacity;
    private double _highlighterSize = 18;
    private EraserMode _eraserMode;
    private double _eraserSize = 20;
    private bool _erasingVector;
    private readonly HashSet<Guid> _erasedIds = [];
    private CapturePoint _eraserLastPoint;
    private int _resizeEdges;
    private int _hoverResizeEdges;
    private CaptureRegion _resizeOrigin;
    private Point? _selectionMoveStart;
    private CaptureRegion _selectionMoveOrigin;
    private Point? _toolbarManualCenter;
    private CaptureToolbarRect? _toolbarBounds;
    private bool _toolbarPointerDown;
    private bool _toolbarDragging;
    private Point _toolbarDragStartPointer;
    private Point _toolbarDragStartCenter;
    private bool _toolbarDimmedForInteraction;
    private readonly bool _imageMode;
    private double _imageScale;
    private double _outputRadius;
    private int _outputPadding;
    private bool _outputShadow;
    private readonly Debouncer _toolSizesDebouncer;
    private readonly Debouncer _annotationPrefsDebouncer;
    private readonly Debouncer _outputStyleDebouncer;
    private bool _toolSizesDirty;
    private bool _annotationPrefsDirty;
    private bool _outputStyleDirty;
    private Action? _cancelReveal;
    private static readonly CaptureCopyOrderGate CopyOrderGate = new();
    private readonly CaptureSavePrerenderSlot _savePrerender = new();
    private bool _locked;
    private bool _saving;
    private bool _awaitingWindowCapture;
    private bool _modalDialogOpen;
    private bool _closing;
    private double Scale => _imageMode ? _imageScale : _root.XamlRoot?.RasterizationScale ?? WindowHelper.ScaleFor(Win32Interop.GetWindowFromWindowId(AppWindow.Id));

    // 原来直接继承 Window 时用到的成员，转给宿主窗口。
    public CaptureHost Host => _host;
    private AppWindow AppWindow => _host.AppWindow;
    private Microsoft.UI.Dispatching.DispatcherQueue DispatcherQueue => _host.DispatcherQueue;
    private UIElement? Content { get => _host.Content; set => _host.Content = value; }
    private string Title { get => _host.Title; set => _host.Title = value; }
    private void Activate() => _host.Activate();
    private void Close() => _host.Release();

    private Action SafeAsync(string context, Func<Task> action) => async () =>
    {
        try { await action(); }
        catch (Exception error)
        {
            Log.Error(context, error);
            if (!_closing) _hint.Text = L("操作失败，请重试", "Action failed. Please try again.");
        }
    };

    private UiTimer Timer(TimeSpan interval, Action tick)
    {
        var timer = new UiTimer(DispatcherQueue, interval, tick);
        _timers.Add(timer);
        return timer;
    }

    public ScreenshotWindow(CaptureHost host, ScreenFrame frame, Palette palette, IReadOnlyList<CaptureWindowInfo> windows, SettingsService settings,
        Func<byte[], Task> copy, Func<string, Task> copyText, Func<PinCreationData, Task> pin, Action finish, Action<string> notice, bool imageMode = false,
        CaptureSpatialIndex? spatialIndex = null, MultiMonitorCaptureSession? session = null, int monitorIndex = 0, PinEditOptions? pinEdit = null, string? customTitle = null, Action? onScreenshotSaved = null, Action? openAgentSettings = null)
    {
        _host = host;
        _frame = frame;
        _imageMode = imageMode;
        _palette = palette;
        _windows = windows;
        _spatialIndex = spatialIndex ?? new CaptureSpatialIndex();
        _session = session;
        _monitorIndex = monitorIndex;
        _pinEdit = pinEdit;
        _settings = settings;
        _numbered = settings.Current.ScreenshotNumberedAnnotations;
        _color = settings.Current.ScreenshotAnnotationColor & 0xFFFFFF; // 记住上次的颜色
        _customColor = settings.Current.ScreenshotCustomColor;
        _cornerRadius = settings.Current.ScreenshotRectangleCornerRadius;
        _size = settings.Current.ScreenshotStrokeSize; _textSize = settings.Current.ScreenshotTextSize;
        _highlighterStyle = settings.Current.ScreenshotHighlighterStyle;
        _highlighterOpacity = CaptureAnnotation.ClampHighlighterOpacity(settings.Current.ScreenshotHighlighterOpacity);
        _eraserMode = settings.Current.ScreenshotEraserMode;
        _outputRadius = pinEdit?.Style.CornerRadius ?? settings.Current.ScreenshotOutputRadius;
        _outputPadding = pinEdit?.Style.Padding ?? settings.Current.ScreenshotPadding;
        _outputShadow = pinEdit?.Style.Shadow ?? settings.Current.ScreenshotShadow;
        _toolSizesDebouncer = new Debouncer(DispatcherQueue, TimeSpan.FromMilliseconds(300), () => { if (!_closing && _toolSizesDirty) SaveToolSizes(); });
        _annotationPrefsDebouncer = new Debouncer(DispatcherQueue, TimeSpan.FromMilliseconds(300), () => { if (!_closing && _annotationPrefsDirty) SaveAnnotationPreferences(); });
        _outputStyleDebouncer = new Debouncer(DispatcherQueue, TimeSpan.FromMilliseconds(300), () => { if (!_closing && _outputStyleDirty) SaveOutputStyle(); });
        try
        {
            if (System.Text.Json.Nodes.JsonNode.Parse(settings.Current.ScreenshotSizesByDisplay)?[DisplayKey] is System.Text.Json.Nodes.JsonObject displaySizes)
            {
                if (displaySizes["stroke"] is System.Text.Json.Nodes.JsonValue stroke && stroke.TryGetValue(out double strokeSize) && double.IsFinite(strokeSize)) _size = Math.Clamp(strokeSize, 1, 20);
                if (displaySizes["text"] is System.Text.Json.Nodes.JsonValue text && text.TryGetValue(out double savedTextSize) && double.IsFinite(savedTextSize)) _textSize = Math.Clamp(savedTextSize, 10, 72);
            }
        }
        catch (System.Text.Json.JsonException error) { Log.Error("读取屏幕标注尺寸失败", error); }
        _copy = copy;
        _copyText = copyText;
        _pin = pin;
        _finish = finish;
        _notice = notice;
        _onScreenshotSaved = onScreenshotSaved;
        _openAgentSettings = openAgentSettings;
        _selection = new Rectangle { Stroke = Palette.Brush(palette.Accent), StrokeThickness = 2, IsHitTestVisible = false };
        _hint = Label("", 13, palette.TextPrimary);
        _text = new TextBox
        {
            Visibility = Visibility.Collapsed, AcceptsReturn = true, TextWrapping = TextWrapping.Wrap,
            PlaceholderText = L("输入或粘贴文字，Enter 完成，Shift+Enter 换行", "Type or paste text, Enter to finish, Shift+Enter for new line"), MinWidth = 0, MinHeight = 0,
            Padding = new Thickness(CaptureTextBounds.HorizontalPadding, CaptureTextBounds.VerticalPadding, CaptureTextBounds.HorizontalPadding, CaptureTextBounds.VerticalPadding),
            FontSize = 18, Background = Palette.Brush(palette.BgElevated), Foreground = Palette.Brush(palette.TextPrimary),
            BorderBrush = Palette.Brush(palette.Accent), CornerRadius = new CornerRadius(6),
        };
        _text.PointerPressed += (_, args) => args.Handled = true;
        _text.DoubleTapped += (_, args) => args.Handled = true;
        _text.TextCompositionStarted += (_, _) => _composing = true;
        _text.TextCompositionEnded += (_, _) => { _composing = false; DispatcherQueue.TryEnqueue(UpdateTextLayout); };
        _text.TextChanged += (_, _) => { if (!_composing) UpdateTextLayout(); };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(_text, L("截图文字标注", "Screenshot Text Annotation"));
        _toolbar = BuildToolbar();
        BuildSelectionChrome();
        _root.RequestedTheme = palette.ElementTheme;
        ApplySystemControlTheme(_root, palette);
        _root.Background = Palette.Brush(palette.BgBase);
        _overlay.Background = Palette.Brush(Windows.UI.Color.FromArgb(0, 0, 0, 0));
        _overlay.Children.Insert(0, _scene); // 遮罩盖在选区内容上，圆角预览才看得出来
        _overlay.Children.Add(_selection);
        AddSelectionDecorations();
        _overlay.Children.Add(_toolbar);
        // 与 mac 的 statusMessage 一样：平时不显示（用户反馈常驻的快捷键提示会挡住工具条），
        // 只有出错、取色等状态消息时在底部居中出现，2.5 秒后自动消失。
        _hint.Foreground = Palette.Brush(Windows.UI.Color.FromArgb(255, 255, 255, 255));
        _hint.FontSize = 12;
        _hint.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
        _instructions = new Border { Padding = new Thickness(12, 7, 12, 7), CornerRadius = new CornerRadius(15), Background = Palette.Brush(Windows.UI.Color.FromArgb(184, 0, 0, 0)), Child = _hint, IsHitTestVisible = false, Visibility = Visibility.Collapsed };
        _statusTimer = Timer(TimeSpan.FromSeconds(2.5), () => _instructions.Visibility = Visibility.Collapsed);
        _hint.RegisterPropertyChangedCallback(TextBlock.TextProperty, (_, _) =>
        {
            _instructions.Visibility = _hint.Text.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
            _statusTimer.Stop();
            if (_hint.Text.Length > 0) _statusTimer.Start();
        });
        _instructions.SizeChanged += (_, _) => PlaceInstructions();
        _overlay.SizeChanged += (_, _) => { PlaceInstructions(); UpdateSelectionChrome(); PlaceToolbar(); };
        _overlay.Children.Add(_instructions);
        _overlay.Children.Add(_text);
        _root.Children.Add(_overlay);
        Content = _root;
        Title = L("PastePlus 截图", "PastePlus Screenshot");
        if (!_imageMode) AppWindow.MoveAndResize(new RectInt32(frame.X, frame.Y, frame.Width, frame.Height));
        if (_imageMode)
        {
            var cursor = WindowHelper.CursorPosition();
            var area = DisplayArea.GetFromPoint(new PointInt32(cursor.X, cursor.Y), DisplayAreaFallback.Nearest).WorkArea;
            AppWindow.MoveAndResize(area);
            var dpi = WindowHelper.ScaleFor(Win32Interop.GetWindowFromWindowId(AppWindow.Id));
            _imageScale = Math.Max(dpi, frame.Width / Math.Max(1, area.Width / dpi - 32));
            _root.Width = frame.Width / _imageScale;
            _root.Height = frame.Height / _imageScale;
            _overlay.Children.Remove(_toolbar);
            _toolbar.Visibility = Visibility.Visible;
            Content = null;
            var editor = new Grid { RequestedTheme = palette.ElementTheme, Background = Palette.Brush(palette.BgBase) };
            ApplySystemControlTheme(editor, palette);
            editor.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            editor.RowDefinitions.Add(new RowDefinition());
            editor.Children.Add(_toolbar);
            var scroller = new ScrollViewer { Content = _root, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
            _imageScroller = scroller;
            Grid.SetRow(scroller, 1); editor.Children.Add(scroller); Content = editor;
            editor.PreviewKeyDown += OnKeyDown;
            _toolbar.MaxWidth = area.Width / dpi;
            _selection.Visibility = Visibility.Collapsed;
            _toolbar.HorizontalAlignment = HorizontalAlignment.Center;
            Title = pinEdit?.CustomTitle ?? customTitle ?? (pinEdit is not null ? L("PastePlus 钉图标注", "PastePlus Pin Annotations") : L("PastePlus 长截图标注", "PastePlus Long Screenshot"));
        }
        else if (customTitle is not null)
        {
            Title = customTitle;
        }
        _host.CloseRequested = () => { if (!_closing) _finish(); };
        _overlay.PointerPressed += BeginSelection;
        _overlay.PointerMoved += MoveSelection;
        _overlay.PointerReleased += EndSelection;
        _overlay.PointerWheelChanged += OnOverlayPointerWheelChanged;
        // 多屏：指针移到另一块屏时，这块屏上的悬停框收起，不留在旧位置。
        _overlay.PointerExited += (_, _) =>
        {
            if (_hoverResizeEdges != 0)
            {
                _hoverResizeEdges = 0;
                UpdateHandleHoverVisuals();
            }
            _overlay.SetCursor(InputSystemCursorShape.Arrow);
            if (_imageMode || _closing || _locked || _start is not null || _picking) return;
            ClearHover();
        };
        _scrollHintTimer = Timer(TimeSpan.FromMilliseconds(1500), () =>
        {
            _scrollHintVisible = false;
            UpdateSelectionChrome();
        });
        _overlay.PointerCaptureLost += (_, _) =>
        {
            SetToolbarDimmed(false);
            if (_hoverResizeEdges != 0)
            {
                _hoverResizeEdges = 0;
                UpdateHandleHoverVisuals();
            }
            _overlay.SetCursor(InputSystemCursorShape.Arrow);
            if (_start is null && _strokeStart is null && _moving is null && _resizeEdges == 0 && _selectionMoveStart is null && !_erasingVector) return;
            _session?.CancelDrag();
            _sharedSelection = null;
            _dragStartScreen = null;
            _resizeEdges = 0;
            _selectionMoveStart = null;
            _start = null;
            _strokeStart = null;
            _draft = null;
            _moving = null;
            _movePreview = null;
            _erasingVector = false;
            _erasedIds.Clear();
            Redraw();
        };
        _overlay.Children.Add(_loupe);
        _overlay.DoubleTapped += (_, args) =>
        {
            if (_saving || _modalDialogOpen || !_locked || !CommitText()) return;
            var position = args.GetPosition(_overlay);
            if (Hit(position) is { Tool: CaptureTool.Text } annotation) BeginText(annotation.Start, annotation);
            else if (_pinEdit is not null && Contains(position) && _tool != CaptureTool.Text && _tool != CaptureTool.Eraser) _ = CompleteAsync("pin");
            else if (!_imageMode && Contains(position) && _tool != CaptureTool.Text && _tool != CaptureTool.Eraser) _ = CompleteAsync("copy"); // mac：双击选区复制
            args.Handled = true;
        };
        if (!_imageMode) _root.PreviewKeyDown += OnKeyDown;
        SetTool(CaptureTool.Select);
        if (_imageMode)
        {
            if (pinEdit is not null) _document.Load(pinEdit.Annotations);
            _region = new CaptureRegion(0, 0, frame.Width, frame.Height);
            _locked = true;
            SetTool(StartingAnnotationTool());
        }
        Redraw();
    }

    public async Task PrepareAsync()
    {
        if (_closing || _frame.Pixels.Length == 0) return;
        var nextBackground = await ImageRendering.FromPixelsAsync(_frame.Pixels, _frame.Width, _frame.Height);
        if (_closing)
        {
            (nextBackground as IDisposable)?.Dispose();
            return;
        }
        _background = nextBackground;
        // 像素已经交给了界面，不必再等解码（SoftwareBitmapSource 不一定触发 ImageOpened）。
        _backgroundOpened = true;
        // 按冻结画面的原始尺寸摆放，不随窗口客户区拉伸，与选区里的画面像素对齐。
        var background = new Image
        {
            Source = _background, Stretch = Stretch.Fill, Width = _frame.Width / Scale, Height = _frame.Height / Scale,
            HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top,
        };
        background.ImageOpened += (_, _) => _backgroundOpened = true;
        _root.Children.Insert(0, background);
        if (_imageMode) { BuildScene(); ShowSelection(); }
    }

    public void Present(bool focus)
    {
        if (_closing) return;
        var hwnd = Win32Interop.GetWindowFromWindowId(AppWindow.Id);
        // 先隐藏着显示：头几帧还没画出冻结画面（只有底色）、细框也还没挪走，露出来就是一闪（用户反馈）。
        if (!_imageMode) WindowHelper.SetCloaked(hwnd, true);
        AppWindow.Show();
        // WinUI 在显示时会恢复 OverlappedPresenter 的细边框：显示后再去一次，并把窗口摆回冻结画面的位置。
        if (!_imageMode)
        {
            var (x, y, width, height) = WindowHelper.OuterRectForClient(hwnd, _frame.X, _frame.Y, _frame.Width, _frame.Height);
            AppWindow.MoveAndResize(new RectInt32(x, y, width, height));
        }
        Log.Info($"截图遮罩：{WindowHelper.DescribeStyle(hwnd)}，冻结画面 {_frame.Width}x{_frame.Height}");
        if (focus) { Activate(); WindowHelper.BringToForeground(Win32Interop.GetWindowFromWindowId(AppWindow.Id)); }
        _overlay.IsTabStop = true;
        if (focus) _overlay.Focus(FocusState.Programmatic);
        if (!_imageMode && focus)
        {
            var (cursorX, cursorY) = WindowHelper.CursorPosition();
            var localPoint = new Point((cursorX - _frame.X) / Scale, (cursorY - _frame.Y) / Scale);
            _hasDetectedElementsForPoint = false;
            _scrollLevelLocked = false;
            _pendingScrollSteps = 0;
            // 先用快照里的窗口 / 子窗口和预热好的元素缓存同步出框，缓存没覆盖到再立即（延迟为 0 时）派发识别。
            UpdateHover(localPoint, animate: false, force: true);
        }
        if (!_imageMode) RevealWhenRendered(hwnd, focus);
        else if (PostSelectionIntent is ScreenshotCapturePostSelectionAction.Ocr or ScreenshotCapturePostSelectionAction.Translate)
        {
            void DispatchOnLoaded(object sender, RoutedEventArgs e)
            {
                _root.Loaded -= DispatchOnLoaded;
                if (!_closing && _locked) DispatchPostSelectionIntent();
            }
            if (_root.IsLoaded) DispatchPostSelectionIntent();
            else _root.Loaded += DispatchOnLoaded;
        }
    }

    private bool _backgroundOpened;

    /// <summary>
    /// 冻结画面解码完成并画过两帧后再露出窗口；没收到 ImageOpened 时最多等 6 帧，再兜底 300ms，绝不让遮罩一直隐藏。
    /// </summary>
    private void RevealWhenRendered(nint hwnd, bool focus)
    {
        _cancelReveal?.Invoke();
        var frames = 0;
        var revealed = false;
        UiTimer? fallback = null;
        void OnRendering(object? sender, object args)
        {
            frames++;
            if (frames >= 6 || _backgroundOpened && frames >= 2) Reveal();
        }
        void Cancel()
        {
            if (revealed) return;
            revealed = true;
            _cancelReveal = null;
            CompositionTarget.Rendering -= OnRendering;
            fallback?.Dispose();
            WindowHelper.SetCloaked(hwnd, false);
        }
        void Reveal()
        {
            if (revealed) return;
            revealed = true;
            _cancelReveal = null;
            CompositionTarget.Rendering -= OnRendering;
            fallback?.Dispose();
            WindowHelper.SetCloaked(hwnd, false);
            if (_closing) return;
            // 隐藏期间激活可能没拿到前台，露出来后再确认一次焦点。
            if (focus) { WindowHelper.BringToForeground(hwnd); _overlay.Focus(FocusState.Programmatic); }
        }
        _cancelReveal = Cancel;
        fallback = Timer(TimeSpan.FromMilliseconds(300), Reveal);
        CompositionTarget.Rendering += OnRendering;
        fallback.Start();
    }

    /// <summary>
    /// 关闭并立即放掉整屏冻结画面（像素数组 + 解码后的位图，4K 屏一张约 33MB）。
    /// WinUI 关掉的窗口不一定马上被回收，只要还引用着画面，多截几次内存就一路涨（用户反馈 400MB）。
    /// </summary>
    public void Dismiss()
    {
        if (_closing) return;
        _closing = true;
        _savePrerender.Cancel();
        DisposeAgent();
        _cancelReveal?.Invoke();
        _cancelReveal = null;
        _toolSizesDebouncer.Dispose();
        _annotationPrefsDebouncer.Dispose();
        _outputStyleDebouncer.Dispose();
        FlushPendingSettings();
        foreach (var timer in _timers) timer.Dispose();
        _timers.Clear();
        CancelElementDetection(global: true);
        _lastDetection = null;
        StopSnapMorph();
        _snapMorph.Reset();
        ResetScrollSnapState();
        CompositionTarget.Rendering -= RedrawOnRendering;
        foreach (var layer in _annotations.Children.OfType<Canvas>())
        foreach (var image in layer.Children.OfType<Image>())
            image.Source = null;
        foreach (var layer in _layers.Values)
        foreach (var image in layer.Children.OfType<Image>())
            image.Source = null;
        _layers.Clear();
        _penLayer = null;
        _erasedIds.Clear();
        _erasingVector = false;
        foreach (var image in _root.Children.OfType<Image>()) image.Source = null;
        foreach (var image in _scene.Children.OfType<Image>()) image.Source = null;
        if (_xrayImage is not null) _xrayImage.Source = null;
        if (_xrayHost is not null)
        {
            _xrayHost.Visibility = Visibility.Collapsed;
            _xrayHost.Children.Clear();
        }
        foreach (var cached in _occludedWindows.Values)
            (cached.PreviewSource as IDisposable)?.Dispose();
        _occludedWindows.Clear();
        _occludedWindowTasks.Clear();
        _pristinePixels = null;
        _xrayShownWindow = 0;
        _hoverTargetWindow = 0;
        _lockedOccludedWindow = 0;
        _backgroundRefreshEpoch++;
        _scene.Children.Clear();
        _annotations.Children.Clear();
        _loupe.Children.Clear();
        _loupeCells = null;
        _root.Children.Clear();
        _imageScroller = null;
        // SoftwareBitmapSource 持有一份显存 / 内存里的整屏画面，关窗时立即释放。
        (_background as IDisposable)?.Dispose();
        _background = null;
        _document.Clear();
        _frame = _frame with { Pixels = [] };
        Content = null;
        Close();
    }

    private CaptureTool StartingAnnotationTool()
    {
        var current = _settings.Current;
        var tool = current.ScreenshotRememberLastAnnotationTool ? current.ScreenshotLastAnnotationTool : current.ScreenshotDefaultAnnotationTool;
        return tool == CaptureTool.Select ? CaptureTool.Rectangle : tool;
    }

    private void SetTool(CaptureTool tool, bool fromUser = false)
    {
        if (!CommitText()) return;
        var changed = _tool != tool;
        _tool = tool;
        _picking = false;
        _loupe.Visibility = Visibility.Collapsed;
        RefreshToolButtons();
        if (changed || _options.Children.Count == 0) BuildOptions();
        if (fromUser && _locked && tool != CaptureTool.Select && _settings.Current.ScreenshotLastAnnotationTool != tool)
        {
            _annotationPrefsDirty = true;
            _annotationPrefsDebouncer.Restart();
        }
        _overlay.Focus(FocusState.Programmatic);
    }

    private void ExitColorPicker()
    {
        _picking = false;
        _loupe.Visibility = Visibility.Collapsed;
        RefreshToolButtons();
        ShowSelection();
    }

    /// <summary>框选后保持选区；只有明确切回选区工具才重新框选。</summary>
    private void BeginSelection(object sender, PointerRoutedEventArgs args)
    {
        if (_closing || _saving || _awaitingWindowCapture || _modalDialogOpen) return;
        var currentPoint = args.GetCurrentPoint(_overlay);
        if (currentPoint.Properties.IsRightButtonPressed)
        {
            if (_picking)
            {
                ExitColorPicker();
                args.Handled = true;
                return;
            }
            if (!_locked && !_imageMode)
            {
                args.Handled = true;
                _finish();
                return;
            }
            if (_locked && !_imageMode && _pinEdit is null && _text.Visibility != Visibility.Visible && _document.Annotations.Count == 0)
            {
                args.Handled = true;
                _finish();
                return;
            }
            return;
        }
        if (_picking) { _ = PickAsync(currentPoint.Position); return; }
        if (!currentPoint.Properties.IsLeftButtonPressed) return;
        if (!CommitText()) return;
        var point = currentPoint.Position;
        _agentFocusPending = false; // 主动点了画布，后面的按键就归截图
        Activate();
        _overlay.Focus(FocusState.Pointer);
        if (!_imageMode && _locked && Contains(point) && Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Space).HasFlag(CoreVirtualKeyStates.Down))
        {
            _selectionMoveStart = point;
            _selectionMoveOrigin = _region;
            SetToolbarDimmed(true);
            UpdateOverlayCursor(point);
            _overlay.CapturePointer(args.Pointer);
            return;
        }
        if (_locked && _tool != CaptureTool.Select)
        {
            if (!_imageMode)
            {
                var screenWidth = _overlay.ActualWidth > 0 ? _overlay.ActualWidth : _frame.Width / Scale;
                var screenHeight = _overlay.ActualHeight > 0 ? _overlay.ActualHeight : _frame.Height / Scale;
                _resizeEdges = CaptureResizeHitTest.HitTest(
                    point.X,
                    point.Y,
                    _region.X / Scale,
                    _region.Y / Scale,
                    (_region.X + _region.Width) / Scale,
                    (_region.Y + _region.Height) / Scale,
                    screenWidth,
                    screenHeight);
                if (_resizeEdges != 0)
                {
                    _resizeOrigin = _region;
                    _hoverResizeEdges = _resizeEdges;
                    UpdateHandleHoverVisuals();
                    SetToolbarDimmed(true);
                    UpdateOverlayCursor(point);
                    _overlay.CapturePointer(args.Pointer);
                    return;
                }
            }
            _resizeEdges = 0;
            if (!Contains(point)) return;
            var local = LocalPoint(point);
            if (_tool == CaptureTool.Eraser)
            {
                _selectedId = null;
                if (_eraserMode == EraserMode.Vector)
                {
                    _erasingVector = true;
                    _erasedIds.Clear();
                    _eraserLastPoint = local;
                    SweepVectorEraser(local, local);
                    _overlay.CapturePointer(args.Pointer);
                    Redraw();
                    return;
                }
                _strokeStart = local;
                _penPoints.Clear(); _penPoints.Add(local);
                _penLayer = null;
                _draft = NewAnnotation(local, local);
                _overlay.CapturePointer(args.Pointer);
                Redraw();
                return;
            }
            if (Hit(point) is { } hit)
            {
                _selectedId = hit.Id;
                _moving = hit;
                _moveStart = local;
                Redraw();
                _overlay.CapturePointer(args.Pointer);
                return;
            }
            _selectedId = null;
            if (_tool == CaptureTool.Text) { BeginText(local); return; }
            _strokeStart = local;
            _penPoints.Clear(); _penPoints.Add(local);
            _penLayer = null;
            if (_tool == CaptureTool.StepStamp)
            {
                _draft = NewAnnotation(local, local);
                Redraw();
            }
            _overlay.CapturePointer(args.Pointer);
            return;
        }
        var wasLocked = _locked;
        ResetAgent();
        _document.Clear();
        _selectedId = null;
        _locked = false;
        _toolbarManualCenter = null;
        _toolbarBounds = null;
        _hoverResizeEdges = 0;
        UpdateHandleHoverVisuals();
        SetToolbarDimmed(false);
        if (wasLocked)
        {
            HideXrayPreview();
            RestorePristineFrameIfNeeded();
        }
        CancelElementDetection(global: true);
        StopSnapMorph();
        _snapMorph.Reset();
        _scene.Visibility = Visibility.Collapsed;
        _sharedSelection = null;
        _sharedSelectionIsSizeOwner = false;
        _start = point;
        _dragStartScreen = WindowHelper.CursorPosition();
        if (!_imageMode && _session is { HasMultipleMonitors: true } session)
            session.BeginDrag(_monitorIndex, _dragStartScreen.Value.X, _dragStartScreen.Value.Y);
        _toolbar.Visibility = Visibility.Collapsed;
        _overlay.CapturePointer(args.Pointer);
    }

    private void MoveSelection(object sender, PointerRoutedEventArgs args)
    {
        if (_saving || _awaitingWindowCapture || _modalDialogOpen) return;
        var point = args.GetCurrentPoint(_overlay).Position;
        if (_picking) { PreviewColor(point); UpdateOverlayCursor(point); return; }
        if (_selectionMoveStart is { } moveStart)
        {
            _region = _selectionMoveOrigin.Moved((point.X - moveStart.X) * Scale, (point.Y - moveStart.Y) * Scale, _frame.Width, _frame.Height);
            BuildScene(); ShowSelection(); PlaceToolbar();
            SetToolbarDimmed(true);
            UpdateOverlayCursor(point);
        }
        else if (_resizeEdges != 0)
        {
            var left = (_resizeEdges & 1) != 0 ? point.X * Scale : _resizeOrigin.X;
            var right = (_resizeEdges & 2) != 0 ? point.X * Scale : _resizeOrigin.X + _resizeOrigin.Width;
            var top = (_resizeEdges & 4) != 0 ? point.Y * Scale : _resizeOrigin.Y;
            var bottom = (_resizeEdges & 8) != 0 ? point.Y * Scale : _resizeOrigin.Y + _resizeOrigin.Height;
            var next = CaptureRegion.FromDrag(left, top, right, bottom, _frame.Width, _frame.Height);
            if (next.IsValid) { var previous = _region; _region = next; _document.Rebase(previous, next); BuildScene(); ShowSelection(); PlaceToolbar(); }
            SetToolbarDimmed(true);
            UpdateOverlayCursor(point);
        }
        else if (_erasingVector)
        {
            SetToolbarDimmed(true);
            var local = LocalPoint(point);
            SweepVectorEraser(_eraserLastPoint, local);
            _eraserLastPoint = local;
            RequestRedraw();
        }
        else if (_moving is { } moving)
        {
            SetToolbarDimmed(true);
            var local = LocalPoint(point);
            _movePreview = moving.Moved(local.X - _moveStart.X, local.Y - _moveStart.Y);
            RequestRedraw();
            UpdateOverlayCursor(point);
        }
        else if (_strokeStart is { } start)
        {
            var local = LocalPoint(point);
            if (_tool == CaptureTool.StepStamp)
            {
                _draft = NewAnnotation(local, local);
            }
            else if (_tool == CaptureTool.Highlighter && _highlighterStyle == HighlighterStyle.Freehand)
            {
                SetToolbarDimmed(true);
                var shift = Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Shift).HasFlag(CoreVirtualKeyStates.Down);
                if (shift)
                {
                    var snapped = CaptureAnnotation.SnapHighlighterLineEnd(start, local, _region.Width, _region.Height);
                    _penPoints.Clear();
                    _penPoints.Add(start);
                    _penPoints.Add(snapped);
                }
                else
                {
                    CaptureAnnotation.AppendCoalescedPoint(_penPoints, local, _region.Width, _region.Height, 2.0);
                }
                _draft = NewAnnotation(start, local);
            }
            else if (_tool == CaptureTool.Pen || (_tool == CaptureTool.Eraser && _eraserMode == EraserMode.RestoreMask))
            {
                SetToolbarDimmed(true);
                CaptureAnnotation.AppendCoalescedPoint(_penPoints, local, _region.Width, _region.Height, 2.0);
                _draft = NewAnnotation(start, local);
            }
            else
            {
                SetToolbarDimmed(true);
                _draft = NewAnnotation(start, local);
            }
            RequestRedraw();
        }
        else if (_start is { } origin)
        {
            UpdateOverlayCursor(point);
            if (_session is { HasMultipleMonitors: true } session && _dragStartScreen is { } dragOrigin)
            {
                var cursor = WindowHelper.CursorPosition();
                if (Math.Abs(cursor.X - dragOrigin.X) >= 3 || Math.Abs(cursor.Y - dragOrigin.Y) >= 3)
                {
                    ResetScrollSnapState();
                    HideXrayPreview();
                    session.UpdateDrag(cursor.X, cursor.Y);
                }
            }
            else if (Math.Abs(point.X - origin.X) >= 3 || Math.Abs(point.Y - origin.Y) >= 3)
            {
                ResetScrollSnapState();
                HideXrayPreview();
                UpdateSelection(point);
            }
        }
        else if (_locked)
        {
            if (!_imageMode)
            {
                var screenWidth = _overlay.ActualWidth > 0 ? _overlay.ActualWidth : _frame.Width / Scale;
                var screenHeight = _overlay.ActualHeight > 0 ? _overlay.ActualHeight : _frame.Height / Scale;
                _hoverResizeEdges = CaptureResizeHitTest.HitTest(
                    point.X,
                    point.Y,
                    _region.X / Scale,
                    _region.Y / Scale,
                    (_region.X + _region.Width) / Scale,
                    (_region.Y + _region.Height) / Scale,
                    screenWidth,
                    screenHeight);
                UpdateHandleHoverVisuals();
            }
            UpdateOverlayCursor(point);
        }
        else
        {
            UpdateOverlayCursor(point);
            // 滚轮锁定层级后，小幅手抖（10 DIP 内、仍在框里）不打断；其余每次移动都同步按缓存出框。
            if (_scrollLevelLocked)
            {
                if (IsHoverTargetStable(point, 10.0)) return;
                ResetScrollSnapState();
            }
            UpdateHover(point, animate: true);
        }
    }

    private void EndSelection(object sender, PointerRoutedEventArgs args)
    {
        if (_saving || _awaitingWindowCapture || _modalDialogOpen) return;
        var pointerPos = args.GetCurrentPoint(_overlay).Position;
        if (_selectionMoveStart is not null)
        {
            _selectionMoveStart = null;
            _overlay.ReleasePointerCapture(args.Pointer);
            SetToolbarDimmed(false);
            UpdateOverlayCursor(pointerPos);
            return;
        }
        if (_resizeEdges != 0)
        {
            _resizeEdges = 0;
            _overlay.ReleasePointerCapture(args.Pointer);
            SetToolbarDimmed(false);
            UpdateOverlayCursor(pointerPos);
            return;
        }
        if (_erasingVector)
        {
            var local = LocalPoint(pointerPos);
            SweepVectorEraser(_eraserLastPoint, local);
            _erasingVector = false;
            _overlay.ReleasePointerCapture(args.Pointer);
            SetToolbarDimmed(false);
            UpdateOverlayCursor(pointerPos);
            if (_erasedIds.Count > 0)
            {
                _document.DeleteBatch(_erasedIds, _settings.Current.ScreenshotRenumber);
                _erasedIds.Clear();
            }
            Redraw();
            return;
        }
        if (_moving is { } moving)
        {
            var local = LocalPoint(pointerPos);
            var moved = moving.Moved(local.X - _moveStart.X, local.Y - _moveStart.Y);
            _document.Replace(moved);
            _moving = null;
            _movePreview = null;
            _overlay.ReleasePointerCapture(args.Pointer);
            SetToolbarDimmed(false);
            UpdateOverlayCursor(pointerPos);
            if (moved == moving) PulseSelected();
            else Redraw();
            return;
        }
        if (_strokeStart is { } start)
        {
            var local = LocalPoint(pointerPos);
            CaptureAnnotation annotation;
            if (_tool == CaptureTool.StepStamp)
            {
                annotation = NewAnnotation(local, local);
            }
            else
            {
                if (_tool == CaptureTool.Highlighter && _highlighterStyle == HighlighterStyle.Freehand)
                {
                    var shift = Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Shift).HasFlag(CoreVirtualKeyStates.Down);
                    if (shift)
                    {
                        var snapped = CaptureAnnotation.SnapHighlighterLineEnd(start, local, _region.Width, _region.Height);
                        _penPoints.Clear();
                        _penPoints.Add(start);
                        if (Math.Abs(snapped.X - start.X) * _region.Width > 1 || Math.Abs(snapped.Y - start.Y) * _region.Height > 1)
                            _penPoints.Add(snapped);
                    }
                    else
                    {
                        CaptureAnnotation.AppendCoalescedPoint(_penPoints, local, _region.Width, _region.Height, 0.5);
                    }
                }
                else if (_tool == CaptureTool.Pen || (_tool == CaptureTool.Eraser && _eraserMode == EraserMode.RestoreMask))
                {
                    CaptureAnnotation.AppendCoalescedPoint(_penPoints, local, _region.Width, _region.Height, 0.5);
                }
                annotation = NewAnnotation(start, local);
            }
            _document.Add(annotation);
            if (annotation.IsValid && annotation.Tool != CaptureTool.Eraser) _selectedId = annotation.Id;
            _strokeStart = null;
            _draft = null;
            _overlay.ReleasePointerCapture(args.Pointer);
            SetToolbarDimmed(false);
            UpdateOverlayCursor(pointerPos);
            Redraw();
            return;
        }
        if (_start is not { } origin) return;
        var point = args.GetCurrentPoint(_overlay).Position;
        var cursorPos = WindowHelper.CursorPosition();
        var isClick = _session is { HasMultipleMonitors: true } && _dragStartScreen is { } dragOriginForClick
            ? Math.Abs(cursorPos.X - dragOriginForClick.X) < 3 && Math.Abs(cursorPos.Y - dragOriginForClick.Y) < 3
            : Math.Abs(point.X - origin.X) < 3 && Math.Abs(point.Y - origin.Y) < 3;
        var altHeld = args.KeyModifiers.HasFlag(VirtualKeyModifiers.Menu)
            || Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Menu).HasFlag(CoreVirtualKeyStates.Down);
        var effectiveAction = ActivePreset?.Action
            ?? (PostSelectionIntent != ScreenshotCapturePostSelectionAction.None
                ? ScreenshotPostSelectionAction.Annotate
                : _settings.Current.ScreenshotPostSelectionAction);

        nint snappedWindow = 0;
        if (isClick)
        {
            _session?.CancelDrag();
            _sharedSelection = null;
            _sharedSelectionIsSizeOwner = false;
            // 所见即所得：悬停框还罩着指针就用它，否则按当前位置同步算一次。
            var (screenX, screenY) = ScreenPoint(point);
            if (_hoverTarget is { } shown && CaptureElementPolicy.Contains(shown.Region, screenX, screenY))
            {
                _region = LocalRegion(shown.Region);
                if (shown.Kind != CaptureSnapTargetKind.FullScreen)
                    snappedWindow = _hoverTargetWindow != 0 ? _hoverTargetWindow : (CaptureElementPolicy.WindowAt(_windows, screenX, screenY)?.Handle ?? 0);
            }
            else
            {
                (_region, snappedWindow) = SnapWithWindow(point);
            }
        }
        else if (_session is { HasMultipleMonitors: true } session
            && session.TryCompleteCrossMonitorDrag(
                cursorPos.X,
                cursorPos.Y,
                altHeld,
                effectiveAction,
                ActivePreset?.ApplyStyle ?? true,
                ActivePreset?.SaveDirectoryPath,
                PostSelectionIntent,
                _outputRadius,
                _outputPadding,
                _outputShadow))
        {
            _start = null;
            _dragStartScreen = null;
            _overlay.ReleasePointerCapture(args.Pointer);
            return;
        }
        else
        {
            _sharedSelection = null;
            _sharedSelectionIsSizeOwner = false;
            if (_session is { HasMultipleMonitors: true } && _dragStartScreen is { } dragOrigin)
                _region = CaptureRegion.FromDrag(dragOrigin.X - _frame.X, dragOrigin.Y - _frame.Y, cursorPos.X - _frame.X, cursorPos.Y - _frame.Y, _frame.Width, _frame.Height);
            else
                UpdateSelection(point);
        }
        _start = null;
        _dragStartScreen = null;
        _overlay.ReleasePointerCapture(args.Pointer);
        if (!_region.IsValid) return;

        var directOutput = !altHeld && effectiveAction != ScreenshotPostSelectionAction.Annotate;
        var pendingWindowTask = PrepareLockedOccludedWindow(snappedWindow, refreshBackground: !directOutput);
        if (directOutput)
        {
            if (pendingWindowTask is not null)
                _ = ExecuteDirectActionAfterWindowCaptureAsync(pendingWindowTask, snappedWindow, effectiveAction, ActivePreset?.ApplyStyle ?? true, ActivePreset?.SaveDirectoryPath);
            else
                _ = ExecuteDirectActionAsync(effectiveAction, ActivePreset?.ApplyStyle ?? true, ActivePreset?.SaveDirectoryPath);
            return;
        }
        LockSelection(snappedWindow, pendingWindowTask);
    }

    private void LockSelection(nint occludedWindow = 0, Task<CapturedWindowFrame?>? pendingWindowTask = null)
    {
        _locked = true;
        _toolbarManualCenter = null;
        _toolbarBounds = null;
        _hoverResizeEdges = 0;
        UpdateHandleHoverVisuals();
        SetToolbarDimmed(false);
        _lockedOccludedWindow = occludedWindow;
        CancelElementDetection(global: true);
        StopSnapMorph();
        _snapMorph.Reset();
        ResetScrollSnapState();
        _element = null;
        _hoverTarget = null;
        _hoverTargetWindow = 0;
        _hoverCandidatePoint = null;
        if (occludedWindow == 0) HideXrayPreview();
        BuildScene();
        ShowSelection();
        _toolbar.Visibility = Visibility.Visible;
        PlaceToolbar();
        SetTool(StartingAnnotationTool());
        if (pendingWindowTask is not null && occludedWindow != 0)
        {
            _ = CompleteLockedOccludedWindowAsync(occludedWindow, pendingWindowTask);
            return;
        }
        DispatchPostSelectionIntent();
    }

    private void UpdateSelection(Point point)
    {
        if (_start is not { } start) return;
        _region = CaptureRegion.FromDrag(start.X * Scale, start.Y * Scale, point.X * Scale, point.Y * Scale, _frame.Width, _frame.Height);
        ShowSelection();
    }

    private static double NowSeconds() => Stopwatch.GetTimestamp() / (double)Stopwatch.Frequency;
    private CaptureRegion ScreenBounds => new(_frame.X, _frame.Y, _frame.Width, _frame.Height);
    private CaptureRegion LocalFullScreen => new(0, 0, _frame.Width, _frame.Height);

    /// <summary>DIP → 屏幕物理像素；向下取整，左侧 / 上方副屏的负坐标也落在正确的像素上。</summary>
    private (int X, int Y) ScreenPoint(Point point) =>
        ((int)Math.Floor(point.X * Scale + _frame.X), (int)Math.Floor(point.Y * Scale + _frame.Y));

    private bool IsHoverTargetStable(Point point, double thresholdDip)
    {
        if (_hoverCandidatePoint is not { } candidate || _hoverTarget is not { } target) return false;
        if (Math.Abs(point.X - candidate.X) > thresholdDip || Math.Abs(point.Y - candidate.Y) > thresholdDip) return false;
        var (screenX, screenY) = ScreenPoint(point);
        return CaptureElementPolicy.Contains(target.Region, screenX, screenY);
    }

    private void ResetScrollSnapState()
    {
        _scrollLevelLocked = false;
        _pendingScrollSteps = 0;
        _hoverHierarchy = CaptureSnapHierarchy.Empty;
        _scrollAccumulator.Reset();
        _scrollHintTimer?.Stop();
        if (_scrollHintVisible)
        {
            _scrollHintVisible = false;
            UpdateSelectionChrome();
        }
    }

    private void StopSnapMorph()
    {
        if (_morphSubscribed)
        {
            CompositionTarget.Rendering -= OnSnapMorphRendering;
            _morphSubscribed = false;
        }
        _morphSample = null;
    }

    private CaptureSnapMorph.Target ToMorphTarget(CaptureSnapTarget target)
    {
        var local = LocalRegion(target.Region);
        var scale = Scale;
        return new CaptureSnapMorph.Target(
            local.X / scale,
            local.Y / scale,
            local.Width / scale,
            local.Height / scale,
            CaptureElementPolicy.CornerRadius(target.Kind));
    }

    private void CommitHoverTarget(CaptureSnapTarget target, Point? candidatePoint, bool animate, nint targetWindow = 0)
    {
        var effectiveWindow = target.Kind == CaptureSnapTargetKind.FullScreen ? 0 : targetWindow;
        // 目标没变（缓存命中同一个元素）就只记下位置，不重算弹簧、不重建遮罩。
        if (_hoverTarget is { } existing && existing == target && _hoverTargetWindow == effectiveWindow && _morphSample is not null)
        {
            _hoverCandidatePoint = candidatePoint;
            return;
        }
        _hoverTarget = target;
        _hoverTargetWindow = effectiveWindow;
        _hoverCandidatePoint = candidatePoint;
        _region = LocalRegion(target.Region);
        var sample = _snapMorph.SetTarget(ToMorphTarget(target), NowSeconds(), animate && _animationsEnabled);
        _morphSample = sample;
        if (!sample.Settled && !_closing)
        {
            if (!_morphSubscribed)
            {
                _morphSubscribed = true;
                CompositionTarget.Rendering += OnSnapMorphRendering;
            }
        }
        else if (_morphSubscribed)
        {
            CompositionTarget.Rendering -= OnSnapMorphRendering;
            _morphSubscribed = false;
        }
        SyncOccludedHoverPreview();
        ShowSelection();
    }

    private void OnSnapMorphRendering(object? sender, object args)
    {
        if (_closing || _locked || _start is not null || _imageMode) { StopSnapMorph(); return; }
        if (_snapMorph.Evaluate(NowSeconds()) is not { } sample) { StopSnapMorph(); return; }
        _morphSample = sample;
        ShowSelection();
        if (sample.Settled)
        {
            CompositionTarget.Rendering -= OnSnapMorphRendering;
            _morphSubscribed = false;
        }
    }

    private void OnOverlayPointerWheelChanged(object sender, PointerRoutedEventArgs args)
    {
        if (_imageMode || _closing || _saving || _modalDialogOpen || _locked || _start is not null || _picking) return;
        var pointerPoint = args.GetCurrentPoint(_overlay);
        var delta = pointerPoint.Properties.MouseWheelDelta;
        args.Handled = true;
        var steps = _scrollAccumulator.Consume(delta, NowSeconds());
        if (steps == 0) return;

        CancelElementDetection();
        _settleTimer?.Stop();
        var point = pointerPoint.Position;
        _hoverPoint = point;
        var (x, y) = ScreenPoint(point);
        var window = CaptureElementPolicy.WindowAt(_windows, x, y);

        if (_hoverHierarchy.Count == 0)
        {
            var children = window is not null ? CaptureElementPolicy.HitChildren(window, x, y, Scale) : default;
            var cached = window is not null ? _spatialIndex.LookupWindow(window.Handle, window.Bounds, x, y, Scale) : CaptureSpatialLookupResult.Miss;
            _hoverHierarchy = CaptureSnapHierarchy.Build(cached.Candidates, cached.Preferred ?? _element, children.Regions ?? [], window?.Bounds, ScreenBounds, Scale);
        }

        var stepped = _hoverHierarchy.Step(steps);
        // 与 mac 一致：往小缩（滚轮向下）已经到现有层级的最小一级、元素又还没识别时才立即识别，
        // 识别回来后在新层级上补上这几步；能走就先走，不让识别结果把“全屏 → 窗口”这类切换覆盖掉。
        if (steps < 0 && !stepped && !_hasDetectedElementsForPoint && window is not null)
        {
            _pendingScrollSteps += steps;
            RequestDetection(window, CaptureElementPolicy.HitChildren(window, x, y, Scale).DeepestHandle, x, y, immediate: true);
        }

        _scrollLevelLocked = true;
        _scrollHintVisible = true;
        _scrollHintTimer?.Restart();
        if (_hoverHierarchy.Current is { } current)
            CommitHoverTarget(current, point, animate: true, targetWindow: window?.Handle ?? 0);
        _hoverCandidatePoint = point;
        UpdateSelectionChrome();
    }

    /// <summary>
    /// 悬停 / 单击的吸附结果：已识别到且仍在指针下的界面元素，其次是最深的子窗口，再次是整个窗口，都没有就是整屏。
    /// 子窗口和窗口来自截图前的快照，元素来自会话缓存，都能同步算出来（见 <see cref="UpdateHover"/>）。
    /// </summary>
    private (CaptureRegion Region, nint WindowHandle) SnapWithWindow(Point point)
    {
        var (x, y) = ScreenPoint(point);
        var window = CaptureElementPolicy.WindowAt(_windows, x, y);
        CaptureRegion? element = null;
        CaptureRegion? childRegion = null;
        if (window is not null)
        {
            element = _spatialIndex.LookupWindow(window.Handle, window.Bounds, x, y, Scale).Preferred;
            if (element is null && _element is { } detected && window.Handle == _elementWindow && CaptureElementPolicy.Contains(detected, x, y)) element = detected;
            childRegion = CaptureElementPolicy.HitChildren(window, x, y, Scale).DeepestRegion;
        }
        var resolved = CaptureElementPolicy.ResolveTarget(element, childRegion, window?.Bounds, ScreenBounds);
        var handle = resolved.Kind == CaptureSnapTargetKind.FullScreen ? 0 : (window?.Handle ?? 0);
        return (LocalRegion(resolved.Region), handle);
    }

    private CaptureRegion LocalRegion(CaptureRegion region) =>
        CaptureRegion.FromDrag(region.X - _frame.X, region.Y - _frame.Y, region.X + region.Width - _frame.X, region.Y + region.Height - _frame.Y, _frame.Width, _frame.Height);

    private int SnapDelayMs => CaptureElementPolicy.ClampSnapDelayMs(_settings.Current.ScreenshotElementSnapDelayMs);

    /// <summary>
    /// 悬停的同步部分（每次指针移动都走，开销是几千个矩形的内存比较）：
    /// 按 Z 序找最上层窗口 → 单遍扫子窗口链 → 查会话缓存 → 建层级栈并出框。
    /// 延迟为 0：窗口 / 子窗口一变、或旧框已经罩不住指针就立即换框，缓存没覆盖时按 20ms 合并派发识别。
    /// 延迟大于 0：窗口 / 子窗口边界照样立即切换，同一个框里保持不动，更细的元素要指针停留满延迟后
    /// （<paramref name="settled"/>）才出，此时缓存命中不到 0.1ms，没命中再立即识别。
    /// 识别结果写进缓存后回到这里重算，所以结果永远对应指针当前所在的位置，不会把旧结果套到新位置上。
    /// </summary>
    private void UpdateHover(Point point, bool animate, bool force = false, bool settled = false)
    {
        if (_imageMode || _closing || _locked || _start is not null) return;
        _session?.NotifyHoverEntered(_monitorIndex);
        _hoverPoint = point;
        var scale = Scale;
        var (x, y) = ScreenPoint(point);
        var window = CaptureElementPolicy.WindowAt(_windows, x, y);
        if (window is null)
        {
            _element = null;
            _elementWindow = 0;
            _hoverWindow = 0;
            _hoverChild = 0;
            _hasDetectedElementsForPoint = true;
            _pendingScrollSteps = 0;
            _detectRequest = null;
            _detectTimer?.Stop();
            _settleTimer?.Stop();
            _hoverHierarchy = CaptureSnapHierarchy.Build([], null, [], null, ScreenBounds, scale);
            CommitHoverTarget(_hoverHierarchy.Current ?? CaptureElementPolicy.ResolveTarget(null, null, null, ScreenBounds), point, animate);
            return;
        }

        var children = CaptureElementPolicy.HitChildren(window, x, y, scale);
        var boundaryChanged = window.Handle != _hoverWindow || children.DeepestHandle != _hoverChild;
        _hoverWindow = window.Handle;
        _hoverChild = children.DeepestHandle;
        // 滚轮锁定了层级、又没有要补的步数：保持用户选的层级，只更新识别状态。
        var keepScrollLevel = _scrollLevelLocked && _pendingScrollSteps == 0 && !force;

        var delay = SnapDelayMs;
        if (delay > 0 && !settled && !force)
        {
            var inside = _hoverTarget is { } shown && shown.Kind != CaptureSnapTargetKind.FullScreen && CaptureElementPolicy.Contains(shown.Region, x, y);
            if (!keepScrollLevel && (boundaryChanged || !inside))
            {
                var coarse = CaptureSnapHierarchy.Build([], null, children.Regions, window.Bounds, ScreenBounds, scale);
                _hoverHierarchy = coarse;
                _element = null;
                _elementWindow = window.Handle;
                CommitHoverTarget(coarse.Current ?? CaptureElementPolicy.ResolveTarget(null, children.DeepestRegion, window.Bounds, ScreenBounds), point, animate, window.Handle);
            }
            _hasDetectedElementsForPoint = false;
            _detectRequest = null;
            _detectTimer?.Stop();
            _settleTimer ??= Timer(TimeSpan.FromMilliseconds(delay), () =>
            {
                if (_hoverPoint is { } settledPoint) UpdateHover(settledPoint, animate: true, settled: true);
            });
            _settleTimer.Stop();
            _settleTimer.Interval = TimeSpan.FromMilliseconds(delay);
            _settleTimer.Start();
            return;
        }
        _settleTimer?.Stop();

        var cached = _spatialIndex.LookupWindow(window.Handle, window.Bounds, x, y, scale);
        var candidates = cached.Candidates;
        var preferred = cached.Preferred;
        var covered = cached.IsCovered;
        if (!covered && _lastDetection is { } last && last.Window == window.Handle && last.X == x && last.Y == y)
        {
            // 同一像素点已经识别过（例如 MSAA 兜底的结果不能判定覆盖），直接用，不再重复派发。
            if (last.Detection.Candidates.Count > 0) { candidates = last.Detection.Candidates; preferred = last.Detection.Preferred; }
            covered = true;
        }
        _element = preferred;
        _elementWindow = window.Handle;

        // 缓存还没覆盖、仍在同一个窗口 / 子窗口里、旧框还罩着指针：先不换框，等识别回来，避免框在元素和窗口之间来回闪。
        var keepCurrent = !covered && !boundaryChanged && !force
            && _hoverTarget is { } current && current.Kind != CaptureSnapTargetKind.FullScreen
            && CaptureElementPolicy.Contains(current.Region, x, y);
        if (!keepScrollLevel && !keepCurrent)
        {
            var hierarchy = CaptureSnapHierarchy.Build(candidates, preferred, children.Regions, window.Bounds, ScreenBounds, scale);
            var showHint = false;
            if (_pendingScrollSteps != 0 && covered)
            {
                // 与 mac 一致：新层级默认已经落在首选元素上，相当于先走了一步。
                if (hierarchy.Current?.Kind == CaptureSnapTargetKind.Element)
                {
                    if (_pendingScrollSteps < -1) hierarchy.Step(_pendingScrollSteps + 1);
                }
                else hierarchy.Step(_pendingScrollSteps);
                _pendingScrollSteps = 0;
                _scrollLevelLocked = true;
                showHint = true;
            }
            _hoverHierarchy = hierarchy;
            var target = hierarchy.Current ?? CaptureElementPolicy.ResolveTarget(preferred, children.DeepestRegion, window.Bounds, ScreenBounds);
            CommitHoverTarget(target, point, animate, window.Handle);
            if (showHint)
            {
                _scrollHintVisible = true;
                _scrollHintTimer?.Restart();
                UpdateSelectionChrome();
            }
        }

        _hasDetectedElementsForPoint = covered;
        if (covered)
        {
            _detectRequest = null;
            _detectTimer?.Stop();
            return;
        }
        // 延迟大于 0 时走到这里说明已经停留满了，缓存没命中就立即识别。
        RequestDetection(window, children.DeepestHandle, x, y, immediate: delay > 0);
    }

    /// <summary>
    /// 安排一次跨进程识别（只留最新的位置）。延迟为 0：前沿触发，之后按 <see cref="CaptureElementPolicy.CoalesceIntervalMs"/>
    /// 合并，移动中最多每 20ms 派发一次、停下不再额外等待；<paramref name="immediate"/>：马上派发。
    /// </summary>
    private void RequestDetection(CaptureWindowInfo window, nint child, int x, int y, bool immediate)
    {
        if (_imageMode || _closing) return;
        _detectRequest = (window, child, x, y);
        var waitMs = immediate ? 0 : Math.Max(0, CaptureElementPolicy.CoalesceIntervalMs - (Environment.TickCount64 - _lastDispatchTicks));
        if (waitMs == 0)
        {
            _detectTimer?.Stop();
            DispatchDetection();
            return;
        }
        // 计时器已经在跑就让它按原定时间触发（合并），不要一直往后推。
        if (_detectTimer is { IsRunning: true }) return;
        _detectTimer ??= Timer(TimeSpan.FromMilliseconds(waitMs), DispatchDetection);
        _detectTimer.Interval = TimeSpan.FromMilliseconds(waitMs);
        _detectTimer.Start();
    }

    /// <summary>
    /// 停止这块屏上的识别：排队的请求丢掉，在路上的结果回来也不用（缓存照样写入）。
    /// <paramref name="global"/> 为 true（锁定选区、开始拖动、关闭）时连后台线程上正在查的也一起取消。
    /// </summary>
    private void CancelElementDetection(bool global = false)
    {
        _detectEpoch++;
        _detectRequest = null;
        _detectTimer?.Stop();
        _retryTimer?.Stop();
        if (global)
        {
            _settleTimer?.Stop();
            CaptureElementDetector.Shared.CancelAll();
        }
    }

    private void ClearHover()
    {
        CancelElementDetection();
        _settleTimer?.Stop();
        StopSnapMorph();
        _snapMorph.Reset();
        ResetScrollSnapState();
        _hoverTarget = null;
        _hoverTargetWindow = 0;
        _hoverCandidatePoint = null;
        _hoverPoint = null;
        _hoverWindow = 0;
        _hoverChild = 0;
        _element = null;
        _elementWindow = 0;
        _region = default;
        HideXrayPreview();
        ShowSelection();
    }

    private void HideXrayPreview()
    {
        if (_xrayHost is not null) _xrayHost.Visibility = Visibility.Collapsed;
    }

    private void SyncOccludedHoverPreview()
    {
        if (_closing || _imageMode || _locked || _start is not null
            || !_settings.Current.ScreenshotCaptureOccludedWindows
            || _hoverTarget is not { Kind: not CaptureSnapTargetKind.FullScreen } target
            || _hoverTargetWindow == 0
            || !CaptureElementPolicy.IsWindowOccluded(_windows, _hoverTargetWindow))
        {
            HideXrayPreview();
            return;
        }

        if (_occludedWindows.TryGetValue(_hoverTargetWindow, out var cached))
        {
            if (cached.PreviewSource is not null
                && _xrayHost is not null
                && _xrayImage is not null
                && CaptureElementPolicy.IsWindowOccluded(_windows, _hoverTargetWindow, target.Region))
            {
                if (_xrayShownWindow != _hoverTargetWindow)
                {
                    _xrayImage.Source = cached.PreviewSource;
                    _xrayShownWindow = _hoverTargetWindow;
                }
                _xrayImage.Width = cached.Bounds.Width / Scale;
                _xrayImage.Height = cached.Bounds.Height / Scale;
                Canvas.SetLeft(_xrayImage, (cached.Bounds.X - _frame.X) / Scale);
                Canvas.SetTop(_xrayImage, (cached.Bounds.Y - _frame.Y) / Scale);
                _xrayHost.Visibility = Visibility.Visible;
            }
            else
            {
                HideXrayPreview();
            }
            return;
        }

        HideXrayPreview();
        _ = EnsureOccludedWindowTask(_hoverTargetWindow);
    }

    private Task<CapturedWindowFrame?>? EnsureOccludedWindowTask(nint windowHandle)
    {
        if (windowHandle == 0 || _closing) return null;
        if (_occludedWindowTasks.TryGetValue(windowHandle, out var existing)) return existing;
        CaptureWindowInfo? targetInfo = null;
        foreach (var item in _windows)
        {
            if (item.Handle == windowHandle) { targetInfo = item; break; }
        }
        if (targetInfo is null) return null;

        var task = WindowCapture.CaptureAsync(targetInfo.Handle, targetInfo.Bounds);
        _occludedWindowTasks[windowHandle] = task;
        _ = CacheOccludedWindowOnUiAsync(windowHandle, task);
        return task;
    }

    private async Task CacheOccludedWindowOnUiAsync(nint windowHandle, Task<CapturedWindowFrame?> task)
    {
        var captured = await task;
        if (_closing) return;
        _occludedWindowTasks.Remove(windowHandle);
        if (captured is null) return;
        if (_occludedWindows.ContainsKey(windowHandle)) return;

        ImageSource? previewSource = null;
        try
        {
            previewSource = await ImageRendering.FromPixelsAsync(captured.Pixels, captured.Bounds.Width, captured.Bounds.Height);
        }
        catch (Exception error)
        {
            Log.Warn($"解码独立窗口预览图失败：{error.Message}");
        }
        if (_closing)
        {
            (previewSource as IDisposable)?.Dispose();
            return;
        }
        if (_occludedWindows.ContainsKey(windowHandle))
        {
            (previewSource as IDisposable)?.Dispose();
            return;
        }
        _occludedWindows[windowHandle] = new CachedOccludedWindow(captured.Bounds, captured.Pixels, previewSource);
        if (!_locked && _hoverTargetWindow == windowHandle)
        {
            SyncOccludedHoverPreview();
            UpdateSelectionChrome();
        }
    }

    private Task<CapturedWindowFrame?>? PrepareLockedOccludedWindow(nint snappedWindow, bool refreshBackground)
    {
        if (snappedWindow == 0
            || !_settings.Current.ScreenshotCaptureOccludedWindows
            || !CaptureElementPolicy.IsWindowOccluded(_windows, snappedWindow))
        {
            return null;
        }

        if (_occludedWindows.TryGetValue(snappedWindow, out var cached))
        {
            ApplyOccludedWindowToFrame(snappedWindow, cached.Bounds, cached.Pixels, refreshBackground);
            return null;
        }

        return EnsureOccludedWindowTask(snappedWindow);
    }

    private void ApplyOccludedWindowToFrame(nint windowHandle, CaptureRegion bounds, byte[] pixels, bool refreshBackground)
    {
        if (_closing || _frame.Pixels.Length == 0) return;
        _pristinePixels ??= _frame.Pixels;
        var composited = CaptureElementPolicy.CompositeWindowOntoScreen(
            _pristinePixels,
            _frame.X,
            _frame.Y,
            _frame.Width,
            _frame.Height,
            pixels,
            bounds);
        _frame = _frame with { Pixels = composited };
        _lockedOccludedWindow = windowHandle;
        if (refreshBackground)
            _ = RefreshBackgroundPixelsAsync(composited, hideXrayAfterSwap: true);
    }

    private void RestorePristineFrameIfNeeded()
    {
        if (_pristinePixels is not { } pristine) return;
        _pristinePixels = null;
        _lockedOccludedWindow = 0;
        _frame = _frame with { Pixels = pristine };
        _ = RefreshBackgroundPixelsAsync(pristine, hideXrayAfterSwap: true);
    }

    private async Task RefreshBackgroundPixelsAsync(byte[] pixels, bool hideXrayAfterSwap)
    {
        var epoch = ++_backgroundRefreshEpoch;
        ImageSource? nextBackground = null;
        try
        {
            nextBackground = await ImageRendering.FromPixelsAsync(pixels, _frame.Width, _frame.Height);
            if (_closing || epoch != _backgroundRefreshEpoch)
            {
                (nextBackground as IDisposable)?.Dispose();
                return;
            }
            var previous = _background;
            _background = nextBackground;
            nextBackground = null;
            if (_root.Children.Count > 0 && _root.Children[0] is Image background)
                background.Source = _background;
            if (hideXrayAfterSwap)
                HideXrayPreview();
            (previous as IDisposable)?.Dispose();
            if (_locked) Redraw();
        }
        catch (Exception error)
        {
            (nextBackground as IDisposable)?.Dispose();
            if (hideXrayAfterSwap) HideXrayPreview();
            Log.Warn($"刷新截图背景失败：{error.Message}");
        }
    }

    private async Task CompleteLockedOccludedWindowAsync(nint windowHandle, Task<CapturedWindowFrame?> pendingTask)
    {
        var captured = await pendingTask;
        if (_closing || !_locked || _lockedOccludedWindow != windowHandle) return;
        if (captured is not null)
            ApplyOccludedWindowToFrame(windowHandle, captured.Bounds, captured.Pixels, refreshBackground: true);
        else
            HideXrayPreview();
        if (!_closing && _locked)
            DispatchPostSelectionIntent();
    }

    private async Task ExecuteDirectActionAfterWindowCaptureAsync(
        Task<CapturedWindowFrame?> pendingTask,
        nint windowHandle,
        ScreenshotPostSelectionAction action,
        bool applyStyle,
        string? saveDirectoryPath)
    {
        if (_closing || _saving || _awaitingWindowCapture) return;
        _awaitingWindowCapture = true;
        CapturedWindowFrame? captured;
        try
        {
            captured = await pendingTask;
        }
        finally
        {
            _awaitingWindowCapture = false;
        }
        if (_closing || _saving) return;
        if (captured is not null)
            ApplyOccludedWindowToFrame(windowHandle, captured.Bounds, captured.Pixels, refreshBackground: false);
        await ExecuteDirectActionAsync(action, applyStyle, saveDirectoryPath);
    }

    /// <summary>识别在后台线程做，这里只等结果；结果先进缓存，再按指针当前位置重算一次。识别失败只是退回子窗口 / 窗口 / 全屏吸附。</summary>
    private async void DispatchDetection()
    {
        try
        {
            if (_detectRequest is not { } request || _closing || _locked || _start is not null) return;
            _detectRequest = null;
            _lastDispatchTicks = Environment.TickCount64;
            var epoch = _detectEpoch;
            var window = request.Window;
            var detection = await CaptureElementDetector.Shared.DetectCandidatesAsync(new CaptureElementRequest(
                window.Handle, request.Child != 0 ? request.Child : window.Handle, window.ProcessId, window.Bounds, request.X, request.Y)
            {
                TopWindowClass = window.ClassName,
                Index = _spatialIndex,
                Scale = Scale,
            });
            if (_closing || _locked || _start is not null || epoch != _detectEpoch) return;
            // 只记下仍对应指针当前位置的结果：指针已经移走时，这次请求可能是被新请求取消的空结果，不能当成“这里没有元素”。
            if (_hoverPoint is { } current && ScreenPoint(current) == (request.X, request.Y))
            {
                _lastDetection = (window.Handle, request.X, request.Y, detection);
                ScheduleLazyRetry(window, detection);
            }
            // 延迟大于 0 且指针在这之后又动过（停留计时在跑）：交给停留计时，不提前出框，也不把计时往后推。
            if (_settleTimer is { IsRunning: true }) return;
            if (_hoverPoint is { } point) UpdateHover(point, animate: true, settled: true);
        }
        catch (Exception error) { Log.Error("截图元素吸附失败", error); }
    }

    /// <summary>
    /// Chromium / Electron 第一次被查时才开始建无障碍树，头一次常常是空的：只对这类窗口、指针没动时，
    /// 分别在 250ms、650ms 后各重试一次（不再盲等 1.5 秒）。
    /// </summary>
    private void ScheduleLazyRetry(CaptureWindowInfo window, CaptureElementDetection detection)
    {
        if (window.Handle != _lazyRetryWindow) { _lazyRetryWindow = window.Handle; _lazyRetryStage = 0; }
        if (detection.Candidates.Count > 0 || _scrollLevelLocked || !CaptureElementPolicy.IsLazyAccessibilityWindowClass(window.ClassName)) return;
        if (_lazyRetryStage >= 2) return;
        var delay = _lazyRetryStage == 0 ? 250 : 650;
        _lazyRetryStage++;
        _retryTimer ??= Timer(TimeSpan.FromMilliseconds(delay), () =>
        {
            if (_closing || _locked || _start is not null || _hoverPoint is not { } point || _settleTimer is { IsRunning: true }) return;
            if (_lastDetection is { } previous && ScreenPoint(point) == (previous.X, previous.Y)) _lastDetection = null;
            UpdateHover(point, animate: true, settled: true);
        });
        _retryTimer.Stop();
        _retryTimer.Interval = TimeSpan.FromMilliseconds(delay);
        _retryTimer.Start();
    }

    private bool Contains(Point point) => point.X * Scale >= _region.X && point.X * Scale <= _region.X + _region.Width && point.Y * Scale >= _region.Y && point.Y * Scale <= _region.Y + _region.Height;
    private CapturePoint LocalPoint(Point point) => CapturePoint.Inside(point.X * Scale - _region.X, point.Y * Scale - _region.Y, _region.Width, _region.Height);

    private void ShowSelection()
    {
        if (!_locked && !_imageMode && _morphSample is { } morph)
        {
            Canvas.SetLeft(_selection, morph.X);
            Canvas.SetTop(_selection, morph.Y);
            _selection.Width = morph.Width;
            _selection.Height = morph.Height;
            _selection.Visibility = Visibility.Visible;
            UpdateSelectionChrome();
            return;
        }
        Canvas.SetLeft(_selection, _region.X / Scale);
        Canvas.SetTop(_selection, _region.Y / Scale);
        _selection.Width = _region.Width / Scale;
        _selection.Height = _region.Height / Scale;
        _selection.Visibility = _region.IsValid && !_imageMode ? Visibility.Visible : Visibility.Collapsed;
        UpdateSelectionChrome();
    }

    private void BuildScene()
    {
        var width = _region.Width / Scale;
        var height = _region.Height / Scale;
        _scene.Children.Clear();
        _scene.Width = width;
        _scene.Height = height;
        _scene.Clip = new RectangleGeometry { Rect = new Rect(0, 0, width, height) };
        _annotations.Width = width;
        _annotations.Height = height;
        Canvas.SetLeft(_annotations, 0);
        Canvas.SetTop(_annotations, 0);
        _scene.Children.Add(_annotations);
        Canvas.SetLeft(_scene, _region.X / Scale);
        Canvas.SetTop(_scene, _region.Y / Scale);
        _scene.Visibility = Visibility.Visible;
        Redraw();
    }

    /// <summary>
    /// 与 mac 端 ScreenshotToolbarLayout 同步：按内容自适应宽度，按下方 → 上方 → 内部底侧（保留 26 DIP 底部安全通道）三段式定位，支持手动拖拽与双击复位。
    /// </summary>
    private void PlaceToolbar()
    {
        if (!_locked || _imageMode || _overlay.ActualWidth == 0) return;
        var screenWidth = _overlay.ActualWidth;
        var screenHeight = _overlay.ActualHeight;
        var maxToolbarWidth = Math.Max(1, screenWidth - ScreenMargin * 2);
        _toolbar.MinWidth = 0;
        _toolbar.MaxWidth = maxToolbarWidth;
        var toolbarWidth = _toolbar.ActualWidth > 0
            ? Math.Min(_toolbar.ActualWidth, maxToolbarWidth)
            : CaptureToolbarPlacement.FitWidth(ToolbarMinimumWidth, ToolbarMinimumWidth, screenWidth, ScreenMargin);
        var toolbarHeight = _toolbar.ActualHeight > 0 ? _toolbar.ActualHeight : 88;
        var left = _region.X / Scale;
        var top = _region.Y / Scale;
        var right = (_region.X + _region.Width) / Scale;
        var bottom = (_region.Y + _region.Height) / Scale;
        var result = CaptureToolbarPlacement.Resolve(
            left,
            top,
            right,
            bottom,
            PreviewPadding,
            toolbarWidth,
            toolbarHeight,
            screenWidth,
            screenHeight,
            _toolbarManualCenter is { } manual ? (manual.X, manual.Y) : null);
        ApplyToolbarPlacement(result.CenterX, result.CenterY, toolbarWidth, toolbarHeight);
    }

    private void ApplyToolbarPlacement(double centerX, double centerY, double width, double height)
    {
        var left = Math.Max(0, centerX - width / 2);
        var top = Math.Max(0, centerY - height / 2);
        Canvas.SetLeft(_toolbar, left);
        Canvas.SetTop(_toolbar, top);
        _toolbarBounds = new CaptureToolbarRect(left, top, width, height);
        PlaceSizeLabel();
        if (_recordPanel is not null) PlaceRecordPanel();
        PlaceAgentChrome();
    }

    private void SetToolbarDimmed(bool active)
    {
        var dimmed = active && !_imageMode && _region.IsValid && CaptureToolbarPlacement.ShouldDimDuringInteraction(
            _toolbarBounds,
            new CaptureToolbarRect(_region.X / Scale, _region.Y / Scale, _region.Width / Scale, _region.Height / Scale),
            isInteracting: true);
        if (_toolbarDimmedForInteraction == dimmed) return;
        _toolbarDimmedForInteraction = dimmed;
        _toolbar.Opacity = dimmed ? 0.15 : 1.0;
        SyncToolbarHitTest();
    }

    private void SyncToolbarHitTest()
    {
        _toolbar.IsHitTestVisible = !_toolbarDimmedForInteraction && !_saving;
    }

    private void UpdateOverlayCursor(Point point)
    {
        if (_picking || !_locked)
        {
            _overlay.SetCursor(InputSystemCursorShape.Cross);
            return;
        }
        if (_selectionMoveStart is not null)
        {
            _overlay.SetCursor(InputSystemCursorShape.SizeAll);
            return;
        }
        var edges = _resizeEdges != 0 ? _resizeEdges : _hoverResizeEdges;
        if (!_imageMode && edges != 0)
        {
            var shape = edges switch
            {
                CaptureResizeHitTest.Left or CaptureResizeHitTest.Right => InputSystemCursorShape.SizeWestEast,
                CaptureResizeHitTest.Top or CaptureResizeHitTest.Bottom => InputSystemCursorShape.SizeNorthSouth,
                CaptureResizeHitTest.TopLeft or CaptureResizeHitTest.BottomRight => InputSystemCursorShape.SizeNorthwestSoutheast,
                CaptureResizeHitTest.TopRight or CaptureResizeHitTest.BottomLeft => InputSystemCursorShape.SizeNortheastSouthwest,
                _ => InputSystemCursorShape.Arrow,
            };
            _overlay.SetCursor(shape);
            return;
        }
        if (_moving is not null || (_tool != CaptureTool.Eraser && Hit(point) is not null))
        {
            _overlay.SetCursor(InputSystemCursorShape.SizeAll);
            return;
        }
        if (!_imageMode && Contains(point)
            && Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Space).HasFlag(CoreVirtualKeyStates.Down))
        {
            _overlay.SetCursor(InputSystemCursorShape.SizeAll);
            return;
        }
        if (Contains(point) && _tool is CaptureTool.Eraser or CaptureTool.StepStamp)
        {
            _overlay.SetCursor(InputSystemCursorShape.Cross);
            return;
        }
        _overlay.SetCursor(InputSystemCursorShape.Arrow);
    }

    private void PlaceInstructions()
    {
        if (_instructions is null) return;
        Canvas.SetLeft(_instructions, Math.Max(12, (_overlay.ActualWidth - _instructions.ActualWidth) / 2));
        Canvas.SetTop(_instructions, _imageMode
            ? 12
            : _overlay.ActualHeight - 40 - _instructions.ActualHeight / 2);
    }

    /// <summary>
    /// 标注图层按标注缓存，拖动或画新标注时只重建变化的那一层。以前每次指针移动都把全部标注（含上千个马赛克方块）
    /// 删掉重建，标注一多就跟不上手（用户反馈连续标注卡顿）。图层的坐标依赖选区和缩放，这两者一变就整体重建。
    /// </summary>
    private readonly Dictionary<CaptureAnnotation, Canvas> _layers = new(ReferenceEqualityComparer.Instance);
    private (CaptureRegion Region, double Scale) _layerContext;
    /// <summary>正在画的画笔：每帧只追加新点，不重建整条折线。</summary>
    private Canvas? _penLayer;
    private Polyline? _penLine;
    private int _penCount;
    private bool _redrawPending;

    /// <summary>拖动中的重绘合并到下一帧做一次；高回报率鼠标一帧会来好几次移动事件。</summary>
    private void RequestRedraw()
    {
        if (_redrawPending) return;
        _redrawPending = true;
        CompositionTarget.Rendering += RedrawOnRendering;
    }

    private void RedrawOnRendering(object? sender, object args)
    {
        CompositionTarget.Rendering -= RedrawOnRendering;
        if (_redrawPending && !_closing) Redraw();
    }

    private void SweepVectorEraser(CapturePoint from, CapturePoint to)
    {
        if (_region.Width <= 0 || _region.Height <= 0 || _document.Annotations.Count == 0) return;
        var dx = (to.X - from.X) * _region.Width;
        var dy = (to.Y - from.Y) * _region.Height;
        var distance = Math.Sqrt(dx * dx + dy * dy);
        var steps = Math.Max(1, (int)Math.Ceiling(distance / 4.0));
        var tolerance = 6 * Scale;
        for (var step = 0; step <= steps; step++)
        {
            var t = step / (double)steps;
            var sample = new CapturePoint(from.X + (to.X - from.X) * t, from.Y + (to.Y - from.Y) * t);
            for (var index = _document.Annotations.Count - 1; index >= 0; index--)
            {
                var annotation = _document.Annotations[index];
                if (_erasedIds.Contains(annotation.Id)) continue;
                if (annotation.Hits(sample, _region.Width, _region.Height, tolerance))
                    _erasedIds.Add(annotation.Id);
            }
        }
    }

    private List<CaptureAnnotation> OrderedForRender(IReadOnlyList<CaptureAnnotation> source, CaptureAnnotation? draft) =>
        CaptureExportLayout.OrderAnnotationsForRender(
            source,
            annotation => _editing?.Id == annotation.Id || _erasedIds.Contains(annotation.Id)
                ? null
                : (_movePreview is { } preview && preview.Id == annotation.Id ? preview : annotation),
            draft);

    /// <summary>所有图形共用这一层，复制、保存和钉图不会漏掉标注；荧光笔位于前景标注下层，涂抹还原按真实图层顺序遮罩。</summary>
    private void Redraw()
    {
        _redrawPending = false;
        var context = (_region, Scale);
        if (context != _layerContext) { _layers.Clear(); _penLayer = null; _layerContext = context; }
        _selectedLayer = null;
        if (_selectedId is { } selected && !_document.Annotations.Any(annotation => annotation.Id == selected)) _selectedId = null;
        var ordered = OrderedForRender(_document.Annotations, _draft);
        var wanted = new List<Canvas>(ordered.Count);
        var used = new HashSet<CaptureAnnotation>(ReferenceEqualityComparer.Instance);
        foreach (var annotation in ordered)
        {
            if (_draft is not null && ReferenceEquals(annotation, _draft))
            {
                wanted.Add(Select(annotation, DraftLayer(annotation)));
                continue;
            }
            if (_movePreview is { } preview && ReferenceEquals(annotation, preview))
            {
                wanted.Add(Select(preview, Draw(preview)));
                continue;
            }
            used.Add(annotation);
            if (!_layers.TryGetValue(annotation, out var layer)) _layers[annotation] = layer = Draw(annotation);
            wanted.Add(Select(annotation, layer));
        }
        if (_draft is null) _penLayer = null;
        foreach (var stale in _layers.Keys.Where(annotation => !used.Contains(annotation)).ToList()) _layers.Remove(stale);
        // 只换掉从第一处不同开始的那一段；画新标注时只有最后一层在变。
        var children = _annotations.Children;
        var same = 0;
        while (same < wanted.Count && same < children.Count && ReferenceEquals(children[same], wanted[same])) same++;
        while (children.Count > same) children.RemoveAt(children.Count - 1);
        for (var index = same; index < wanted.Count; index++) children.Add(wanted[index]);
        _undoButton.Enabled = _document.CanUndo;
        _redoButton.Enabled = _document.CanRedo;
    }

    private Canvas Select(CaptureAnnotation annotation, Canvas layer)
    {
        if (annotation.Id == _selectedId) _selectedLayer = layer;
        return layer;
    }

    private Canvas DraftLayer(CaptureAnnotation draft)
    {
        var shift = Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Shift).HasFlag(CoreVirtualKeyStates.Down);
        var incremental = (draft.Tool == CaptureTool.Pen && draft.LineStyle != "wavy")
            || (draft.Tool == CaptureTool.Highlighter && draft.HighlighterStyle == HighlighterStyle.Freehand && !shift);
        if (incremental && _penLayer is not null && _penLine is not null && _penCount <= draft.Points.Length)
        {
            var width = _region.Width / Scale;
            var height = _region.Height / Scale;
            for (var index = _penCount; index < draft.Points.Length; index++)
                _penLine.Points.Add(new Point(draft.Points[index].X * width, draft.Points[index].Y * height));
            _penCount = draft.Points.Length;
            return _penLayer;
        }
        var layer = Draw(draft);
        _penLayer = incremental ? layer : null;
        _penLine = incremental ? layer.Children.OfType<Polyline>().FirstOrDefault() : null;
        _penCount = draft.Points.Length;
        return layer;
    }

    private Canvas Draw(CaptureAnnotation annotation)
    {
        var width = _region.Width / Scale;
        var height = _region.Height / Scale;
        var startX = annotation.Start.X * width;
        var startY = annotation.Start.Y * height;
        var endX = annotation.End.X * width;
        var endY = annotation.End.Y * height;
        var brush = Palette.Brush(Palette.AnnotationColor(annotation.Color));
        var size = annotation.Size / Scale;
        var layer = new Canvas { Width = width, Height = height, UseLayoutRounding = false };
        if (annotation.Tool == CaptureTool.Text)
        {
            var text = CaptureTextLayout.Visual(annotation, Math.Max(1, endX - startX), size, brush);
            Canvas.SetLeft(text, startX);
            Canvas.SetTop(text, startY);
            layer.Children.Add(text);
        }
        else if (annotation.Tool == CaptureTool.StepStamp)
        {
            var radius = annotation.StepStampRadius() / Scale;
            var badge = BuildStepStampElement(annotation, Scale);
            Canvas.SetLeft(badge, startX - radius);
            Canvas.SetTop(badge, startY - radius);
            layer.Children.Add(badge);
        }
        else if (annotation.Tool == CaptureTool.Mosaic)
        {
            DrawMosaic(annotation, layer);
        }
        else if (annotation.Tool == CaptureTool.Eraser && annotation.EraserMode == EraserMode.RestoreMask)
        {
            DrawRestoreMask(annotation, layer);
        }
        else if (annotation.Tool == CaptureTool.Highlighter)
        {
            var opacity = CaptureAnnotation.ClampHighlighterOpacity(annotation.Opacity);
            if (annotation.HighlighterStyle == HighlighterStyle.Rectangle)
            {
                var rectangle = new Rectangle
                {
                    Width = Math.Abs(endX - startX),
                    Height = Math.Abs(endY - startY),
                    Fill = brush,
                    Opacity = opacity,
                };
                Canvas.SetLeft(rectangle, Math.Min(startX, endX));
                Canvas.SetTop(rectangle, Math.Min(startY, endY));
                layer.Children.Add(rectangle);
            }
            else
            {
                var stroke = new Polyline
                {
                    Stroke = brush,
                    StrokeThickness = size,
                    StrokeLineJoin = PenLineJoin.Round,
                    StrokeStartLineCap = PenLineCap.Round,
                    StrokeEndLineCap = PenLineCap.Round,
                    Opacity = opacity,
                };
                foreach (var point in annotation.Points) stroke.Points.Add(new Point(point.X * width, point.Y * height));
                layer.Children.Add(stroke);
            }
        }
        else if (annotation.Tool == CaptureTool.Pen || annotation.Tool == CaptureTool.Line && annotation.LineStyle == "wavy")
        {
            var stroke = new Polyline { Stroke = brush, StrokeThickness = size, StrokeLineJoin = PenLineJoin.Round };
            if (annotation.LineStyle == "dashed") stroke.StrokeDashArray = new DoubleCollection { 4, 3 };
            var points = annotation.Tool == CaptureTool.Pen ? annotation.Points : Enumerable.Range(0, 65).Select(index => new CapturePoint(annotation.Start.X + (annotation.End.X - annotation.Start.X) * index / 64, annotation.Start.Y + (annotation.End.Y - annotation.Start.Y) * index / 64)).ToArray();
            for (var index = 0; index < points.Length; index++)
            {
                var wave = annotation.LineStyle == "wavy" ? Math.Sin(index * Math.PI / 2) * size * 1.2 : 0;
                var deltaX = endX - startX; var deltaY = endY - startY; var length = Math.Max(1, Math.Sqrt(deltaX * deltaX + deltaY * deltaY));
                stroke.Points.Add(new Point(points[index].X * width - deltaY / length * wave, points[index].Y * height + deltaX / length * wave));
            }
            layer.Children.Add(stroke);
        }
        else if (annotation.Tool == CaptureTool.Rectangle)
        {
            var radius = annotation.RectangleRadius(_region.Width, _region.Height) / Scale;
            var rectangle = new Rectangle { Width = Math.Abs(endX - startX), Height = Math.Abs(endY - startY), RadiusX = radius, RadiusY = radius, Stroke = brush, StrokeThickness = size };
            Canvas.SetLeft(rectangle, Math.Min(startX, endX));
            Canvas.SetTop(rectangle, Math.Min(startY, endY));
            layer.Children.Add(rectangle);
        }
        else if (annotation.Tool == CaptureTool.Ellipse)
        {
            var ellipse = new Ellipse { Width = Math.Abs(endX - startX), Height = Math.Abs(endY - startY), Stroke = brush, StrokeThickness = size };
            if (annotation.LineStyle == "dashed") ellipse.StrokeDashArray = new DoubleCollection { 4, 3 };
            Canvas.SetLeft(ellipse, Math.Min(startX, endX));
            Canvas.SetTop(ellipse, Math.Min(startY, endY));
            layer.Children.Add(ellipse);
        }
        else
        {
            var shaftX = endX;
            var shaftY = endY;
            var arrow = annotation;
            if (annotation.Tool == CaptureTool.Arrow && annotation.Curvature != 0)
            {
                var tangent = annotation.CurvePoints()[^2];
                var deltaX = (annotation.End.X - tangent.X) * _region.Width;
                var deltaY = (annotation.End.Y - tangent.Y) * _region.Height;
                var tangentLength = Math.Max(0.001, Math.Sqrt(deltaX * deltaX + deltaY * deltaY));
                var chord = Math.Sqrt(Math.Pow(endX - startX, 2) + Math.Pow(endY - startY, 2)) * Scale;
                arrow = annotation with { Start = new(annotation.End.X - deltaX / tangentLength * chord / _region.Width, annotation.End.Y - deltaY / tangentLength * chord / _region.Height) };
            }
            if (annotation.Tool == CaptureTool.Arrow && arrow.ArrowHead(_region.Width, _region.Height) is { } head)
            {
                var triangle = new Polygon { Fill = brush };
                triangle.Points.Add(new Point(endX, endY));
                triangle.Points.Add(new Point(head.Left.X / Scale, head.Left.Y / Scale));
                triangle.Points.Add(new Point(head.Right.X / Scale, head.Right.Y / Scale));
                layer.Children.Add(triangle);
                shaftX = head.Shaft.X / Scale;
                shaftY = head.Shaft.Y / Scale;
            }
            if (annotation.Tool == CaptureTool.Arrow && annotation.Curvature != 0)
            {
                var curve = new Polyline
                {
                    Stroke = brush,
                    StrokeThickness = size,
                    StrokeLineJoin = PenLineJoin.Round,
                    StrokeStartLineCap = PenLineCap.Round,
                    StrokeEndLineCap = PenLineCap.Round,
                };
                foreach (var point in annotation.CurvePoints()) curve.Points.Add(new(point.X * width, point.Y * height));
                layer.Children.Add(curve);
            }
            else
            {
                var line = new Line { X1 = startX, Y1 = startY, X2 = shaftX, Y2 = shaftY, Stroke = brush, StrokeThickness = size };
                if (annotation.LineStyle == "dashed") line.StrokeDashArray = new DoubleCollection { 4, 3 }; layer.Children.Add(line);
            }
        }
        if (annotation.Tool is not (CaptureTool.Text or CaptureTool.StepStamp) && annotation.SequenceNumber is not null) DrawBadge(annotation, layer);
        return layer;
    }

    private async void OnKeyDown(object sender, KeyRoutedEventArgs args)
    {
        try
        {
            if (_closing || _modalDialogOpen) return;
            if (_saving || _awaitingWindowCapture) { args.Handled = true; return; }
            var ctrl = Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Control).HasFlag(CoreVirtualKeyStates.Down);
            var alt = Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Menu).HasFlag(CoreVirtualKeyStates.Down);
            var shift = Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Shift).HasFlag(CoreVirtualKeyStates.Down);
            var windows = Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.LeftWindows).HasFlag(CoreVirtualKeyStates.Down)
                || Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.RightWindows).HasFlag(CoreVirtualKeyStates.Down);
            var code = (uint)args.Key;
            var modifiers = (ctrl ? Core.Settings.HotKey.ModControl : 0) | (alt ? Core.Settings.HotKey.ModAlt : 0) | (shift ? Core.Settings.HotKey.ModShift : 0) | (windows ? Core.Settings.HotKey.ModWin : 0);
            var hotKeys = _settings.Current;
            if (_picking)
            {
                if (args.Key == VirtualKey.Escape)
                {
                    if (!args.KeyStatus.WasKeyDown)
                        ExitColorPicker();
                }
                else if (hotKeys.ScreenshotColorPickerHotKey.Matches(code, modifiers))
                {
                    if (!args.KeyStatus.WasKeyDown) TogglePicker();
                }
                else if (args.Key == VirtualKey.Shift && !args.KeyStatus.WasKeyDown)
                {
                    _colorFormat = (_colorFormat + 1) % 3;
                }
                args.Handled = true;
                return;
            }
            if (HandleAgentKey(args, ctrl, alt, shift, windows)) return;
            var focused = _root.XamlRoot is { } xamlRoot ? FocusManager.GetFocusedElement(xamlRoot) : null;
            if (focused is TextBox focusedText && focusedText != _text || focused is PasswordBox or ComboBox or NumberBox) return;
            if (_text.Visibility == Visibility.Visible)
            {
                if (_composing) return;
                if (args.KeyStatus.WasKeyDown && args.Key is VirtualKey.Enter or VirtualKey.Escape) { args.Handled = true; return; }
                if (args.Key == VirtualKey.Escape) { CancelText(); args.Handled = true; }
                else if (args.Key == VirtualKey.Enter && !shift) { if (CommitText()) _overlay.Focus(FocusState.Programmatic); args.Handled = true; }
                return;
            }
            if (args.KeyStatus.WasKeyDown && args.Key is VirtualKey.Enter or VirtualKey.Escape) { args.Handled = true; return; }
            if (_recordPanel is not null && args.Key is VirtualKey.Escape or VirtualKey.Enter)
            {
                args.Handled = true;
                if (args.Key == VirtualKey.Escape) CloseRecordSettings();
                else await StartRecordingAsync();
                return;
            }
            // 设置里的截图面板快捷键（优先于硬编码标注工具单键），长按重复事件直接忽略防抖。
            if (hotKeys.PreviousRegionHotKey.Matches(code, modifiers))
            {
                args.Handled = true;
                if (!args.KeyStatus.WasKeyDown) await RestoreMemoryAsync(-1);
                return;
            }
            if (hotKeys.NextRegionHotKey.Matches(code, modifiers))
            {
                args.Handled = true;
                if (!args.KeyStatus.WasKeyDown) await RestoreMemoryAsync(1);
                return;
            }
            if (_locked)
            {
                if (hotKeys.CopyHotKey.Matches(code, modifiers))
                {
                    args.Handled = true;
                    if (!args.KeyStatus.WasKeyDown) await CompleteAsync("copy");
                    return;
                }
                if (hotKeys.PinHotKey.Matches(code, modifiers))
                {
                    args.Handled = true;
                    if (!args.KeyStatus.WasKeyDown) await CompleteAsync("pin");
                    return;
                }
                if (hotKeys.ScreenshotSaveHotKey.Matches(code, modifiers))
                {
                    args.Handled = true;
                    if (!args.KeyStatus.WasKeyDown) await CompleteAsync("save");
                    return;
                }
                if (hotKeys.ScreenshotLongCaptureHotKey.Matches(code, modifiers))
                {
                    args.Handled = true;
                    if (!args.KeyStatus.WasKeyDown)
                    {
                        if (_imageMode)
                        {
                            _hint.Text = _pinEdit is not null
                                ? L("贴图再编辑模式暂不支持长截图。", "Long screenshot is unavailable while editing a pin.")
                                : L("当前已是长图，无需再次启动长截图。", "Already editing a long screenshot.");
                        }
                        else
                        {
                            await BeginScrollingCaptureAsync();
                        }
                    }
                    return;
                }
                if (hotKeys.ScreenshotOcrHotKey.Matches(code, modifiers))
                {
                    args.Handled = true;
                    if (!args.KeyStatus.WasKeyDown) await RecognizeAsync();
                    return;
                }
                if (hotKeys.ScreenshotTranslateHotKey.Matches(code, modifiers))
                {
                    args.Handled = true;
                    if (!args.KeyStatus.WasKeyDown) await TranslateAsync();
                    return;
                }
                if (hotKeys.ScreenshotRecordHotKey.Matches(code, modifiers))
                {
                    args.Handled = true;
                    if (!args.KeyStatus.WasKeyDown)
                    {
                        if (_imageMode)
                        {
                            _hint.Text = _pinEdit is not null
                                ? L("贴图再编辑模式暂不支持区域录屏。", "Region recording is unavailable while editing a pin.")
                                : L("当前已是长图，暂不支持区域录屏。", "Region recording is unavailable for long screenshots.");
                        }
                        else
                        {
                            ShowRecordSettings();
                        }
                    }
                    return;
                }
                if (hotKeys.ScreenshotColorPickerHotKey.Matches(code, modifiers))
                {
                    args.Handled = true;
                    if (!args.KeyStatus.WasKeyDown) TogglePicker();
                    return;
                }
            }
            switch (args.Key)
            {
                case VirtualKey.Escape: args.Handled = true; _finish(); break;
                case VirtualKey.Enter:
                    args.Handled = true;
                    if (!_locked && !_imageMode)
                    {
                        var enterWindow = _region.IsValid ? _hoverTargetWindow : 0;
                        if (!_region.IsValid) _region = LocalFullScreen;
                        var pendingEnterTask = PrepareLockedOccludedWindow(enterWindow, refreshBackground: true);
                        LockSelection(enterWindow, pendingEnterTask);
                    }
                    else if (_pinEdit is not null)
                    {
                        await CompleteAsync("pin");
                    }
                    else
                    {
                        await CompleteAsync("copy");
                    }
                    break;
                case VirtualKey.Z when ctrl && !shift: args.Handled = true; _document.Undo(); Redraw(); break;
                case VirtualKey.Y when ctrl:
                case VirtualKey.Z when ctrl && shift: args.Handled = true; _document.Redo(); Redraw(); break;
                case VirtualKey.Delete:
                case VirtualKey.Back: args.Handled = true; DeleteSelected(); break;
                case VirtualKey.L when _locked && !ctrl && !alt && !windows: args.Handled = true; SetTool(CaptureTool.Line, fromUser: true); break;
                case VirtualKey.R when _locked && !ctrl && !alt && !windows: args.Handled = true; SetTool(CaptureTool.Rectangle, fromUser: true); break;
                case VirtualKey.O when _locked && !ctrl && !alt && !windows: args.Handled = true; SetTool(CaptureTool.Ellipse, fromUser: true); break;
                case VirtualKey.A when _locked && !ctrl && !alt && !windows: args.Handled = true; SetTool(CaptureTool.Arrow, fromUser: true); break;
                case VirtualKey.H when _locked && !ctrl && !alt && !windows: args.Handled = true; SetTool(CaptureTool.Highlighter, fromUser: true); break;
                case VirtualKey.T when _locked && !ctrl && !alt && !windows: args.Handled = true; SetTool(CaptureTool.Text, fromUser: true); break;
                case VirtualKey.B when _locked && !ctrl && !alt && !windows: args.Handled = true; SetTool(CaptureTool.Pen, fromUser: true); break;
                case VirtualKey.M when _locked && !ctrl && !alt && !windows: args.Handled = true; SetTool(CaptureTool.Mosaic, fromUser: true); break;
                case VirtualKey.N when _locked && !ctrl && !alt && !windows: args.Handled = true; SetTool(CaptureTool.StepStamp, fromUser: true); break;
                case VirtualKey.E when _locked && !ctrl && !alt && !windows: args.Handled = true; SetTool(CaptureTool.Eraser, fromUser: true); break;
                default: return;
            }
        }
        catch (Exception error)
        {
            Log.Error("截图快捷键处理失败", error);
            if (!_closing) _hint.Text = L("操作失败，请重试", "Action failed. Please try again.");
        }
    }

    private sealed record CaptureExportSnapshot(
        ScreenFrame? SourceFrame,
        byte[]? CroppedPixels,
        byte[]? AnnotatedPremultipliedPixels,
        CaptureRegion Region,
        CaptureAnnotation[] Annotations,
        double Scale,
        string DisplayKey,
        ScreenshotOutput OutputStyle,
        ImageExportFormat ExportFormat,
        ScreenFrame? MemoryFrame);

    private async Task CompleteAsync(string action)
    {
        if (_closing || _saving || _modalDialogOpen || !_locked || !_region.IsValid || _frame.Pixels.Length == 0) return;
        if (!CommitText() || AgentBlocksExport()) return;
        CloseRecordSettings();
        _saving = true;
        SyncToolbarHitTest();
        var handedOff = false;
        var notice = _notice;
        try
        {
            FlushPendingSettings();
            if (_selectedLayer is not null)
            {
                var visual = ElementCompositionPreview.GetElementVisual(_selectedLayer);
                visual.StopAnimation("Opacity");
                visual.Opacity = 1;
            }

            var frame = _frame;
            var region = _region;
            var annotations = _document.Annotations.ToArray();
            var scale = _imageMode ? (_root.XamlRoot?.RasterizationScale ?? Scale) : Scale;
            var displayKey = DisplayKey;
            var settingsSnapshot = _settings.Current;
            var outputRadius = _outputRadius;
            var outputPadding = _outputPadding;
            var outputShadow = _outputShadow;
            var forPin = action == "pin";
            var outputStyle = CaptureExportLayout.ResolveOutputStyle(
                forPin,
                outputRadius,
                outputPadding,
                outputShadow,
                settingsSnapshot.ScreenshotBackground);
            var exportFormat = action == "save" ? settingsSnapshot.ImageExportFormat : ImageExportFormat.Png;
            var memoryFrame = !_imageMode && settingsSnapshot.ScreenshotMemory && frame.Pixels.Length > 0 ? frame : null;
            var copy = _copy;
            var pin = _pin;
            var pinEdit = _pinEdit;

            // 纯几何/像素标注直接走 CPU 精确光栅化，零 GPU 纹理上限与 RenderTargetBitmap 尺寸偏差；
            // 仅当存在文字或序号徽标时，按紧凑包围盒分块调用 RenderTargetBitmap 叠加字体。
            byte[]? croppedPixels = null;
            byte[]? annotatedPixels = null;
            if (annotations.Length > 0)
            {
                croppedPixels = await Task.Run(() => frame.CropPixels(region));
                if (_closing) return;
                annotatedPixels = await RenderAnnotatedPixelsAsync(croppedPixels, region, annotations);
                if (_closing || annotatedPixels is null) return;
            }

            var snapshot = new CaptureExportSnapshot(
                SourceFrame: annotations.Length == 0 ? frame : null,
                CroppedPixels: forPin ? croppedPixels : null,
                AnnotatedPremultipliedPixels: annotatedPixels,
                Region: region,
                Annotations: annotations,
                Scale: scale,
                DisplayKey: displayKey,
                OutputStyle: outputStyle,
                ExportFormat: exportFormat,
                MemoryFrame: memoryFrame);

            if (action == "save")
            {
                var extension = ImageExport.FileExtension(exportFormat);
                var initialDirectory = ExportPaths.ResolveExportDirectory(settingsSnapshot);
                var ownerHwnd = Win32Interop.GetWindowFromWindowId(AppWindow.Id);

                // 弹出系统保存框的同时启动后台预渲染（BGRA -> 样式 -> 目标格式单遍编码），
                // 用户挑选目录与文件名期间后台即可完成渲染与编码。
                _savePrerender.Start(token => Task.Run(() => RenderExportBytesAsync(snapshot, token), token));
                _modalDialogOpen = true;
                string? path;
                try
                {
                    path = SaveFileDialog.Choose(ownerHwnd, extension, L("保存图片", "Save Image"), initialDirectory);
                }
                finally
                {
                    _modalDialogOpen = false;
                }

                if (_closing || path is null)
                {
                    _savePrerender.Cancel();
                    if (!_closing) _overlay.Focus(FocusState.Programmatic);
                    return;
                }

                var detachedPrerender = _savePrerender.Detach();
                if (detachedPrerender is null) return;

                // 确认路径后立即收起遮罩并归还复用宿主，后台落盘与截图记忆不再依赖本会话实例。
                try { _finish(); }
                catch { detachedPrerender.Abort(); throw; }
                handedOff = true;
                _ = CompleteDetachedSaveAsync(detachedPrerender, path, snapshot, notice, _onScreenshotSaved);
                return;
            }

            if (forPin)
            {
                var style = new PinStyleMetadata(outputRadius, outputPadding, outputShadow, settingsSnapshot.ScreenshotBackground, scale);
                _finish();
                handedOff = true;
                _ = CompleteDetachedPinAsync(snapshot, style, pin, pinEdit, notice);
                return;
            }

            // 复制：先登记单调代号再立即收起遮罩，后台单遍渲染并按最新顺序写入剪贴板。
            var copyGeneration = CopyOrderGate.BeginCopy();
            _finish();
            handedOff = true;
            _ = CompleteDetachedCopyAsync(snapshot, copyGeneration, copy, notice);
        }
        catch (Exception error)
        {
            _savePrerender.Cancel();
            Log.Error("完成截图失败", error);
            if (!_closing) _hint.Text = error is InvalidOperationException ? error.Message : L("无法完成截图，请重试或按 Esc 取消", "Unable to finish screenshot. Retry or press Esc to cancel.");
            else if (handedOff) notice(error is InvalidOperationException ? error.Message : L("无法完成截图，请重试。", "Unable to finish screenshot. Please try again."));
        }
        finally
        {
            _saving = false;
            _modalDialogOpen = false;
            if (!_closing && !handedOff) SyncToolbarHitTest();
        }
    }

    private static async Task<byte[]> RenderExportBytesAsync(CaptureExportSnapshot snapshot, CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        byte[] contentPixels;
        bool sourceOpaque;
        if (snapshot.AnnotatedPremultipliedPixels is { } annotated)
        {
            contentPixels = annotated;
            sourceOpaque = CaptureExportLayout.UnpremultiplyBgraInPlace(contentPixels);
        }
        else
        {
            contentPixels = snapshot.CroppedPixels ?? snapshot.SourceFrame!.CropPixels(snapshot.Region);
            CaptureExportLayout.SetOpaqueAlphaInPlace(contentPixels);
            sourceOpaque = true;
        }

        cancellationToken.ThrowIfCancellationRequested();
        var styled = CaptureExportLayout.ApplyOutputDirect(
            contentPixels,
            snapshot.Region.Width,
            snapshot.Region.Height,
            snapshot.OutputStyle,
            snapshot.Scale,
            sourceOpaque);
        cancellationToken.ThrowIfCancellationRequested();
        return await ImageCodec.EncodePixelsAsync(
            styled.Pixels,
            styled.Width,
            styled.Height,
            premultipliedAlpha: false,
            snapshot.ExportFormat).ConfigureAwait(false);
    }

    private static async Task<(byte[] BasePng, byte[] DisplayPng)> RenderPinBytesAsync(CaptureExportSnapshot snapshot)
    {
        var cropped = snapshot.CroppedPixels ?? snapshot.SourceFrame!.CropPixels(snapshot.Region);
        CaptureExportLayout.SetOpaqueAlphaInPlace(cropped);
        var basePng = await ImageCodec.EncodePixelsAsync(
            cropped,
            snapshot.Region.Width,
            snapshot.Region.Height,
            premultipliedAlpha: false,
            ImageExportFormat.Png).ConfigureAwait(false);

        byte[] displayPng;
        if (snapshot.AnnotatedPremultipliedPixels is { } annotated)
        {
            var allOpaque = CaptureExportLayout.UnpremultiplyBgraInPlace(annotated);
            var styled = CaptureExportLayout.ApplyOutputDirect(
                annotated,
                snapshot.Region.Width,
                snapshot.Region.Height,
                snapshot.OutputStyle,
                snapshot.Scale,
                sourceOpaque: allOpaque);
            displayPng = await ImageCodec.EncodePixelsAsync(
                styled.Pixels,
                styled.Width,
                styled.Height,
                premultipliedAlpha: false,
                ImageExportFormat.Png).ConfigureAwait(false);
        }
        else if (snapshot.OutputStyle.IsIdentity)
        {
            displayPng = basePng;
        }
        else
        {
            var styled = CaptureExportLayout.ApplyOutputDirect(
                cropped,
                snapshot.Region.Width,
                snapshot.Region.Height,
                snapshot.OutputStyle,
                snapshot.Scale,
                sourceOpaque: true);
            displayPng = await ImageCodec.EncodePixelsAsync(
                styled.Pixels,
                styled.Width,
                styled.Height,
                premultipliedAlpha: false,
                ImageExportFormat.Png).ConfigureAwait(false);
        }

        return (basePng, displayPng);
    }

    private static async Task CompleteDetachedCopyAsync(
        CaptureExportSnapshot snapshot,
        long copyGeneration,
        Func<byte[], Task> copy,
        Action<string> notice)
    {
        try
        {
            var png = await Task.Run(() => RenderExportBytesAsync(snapshot, CancellationToken.None));
            await CopyOrderGate.RunOrderedAsync(copyGeneration, () => copy(png));
            QueueMemorySave(snapshot.MemoryFrame, snapshot.DisplayKey, snapshot.Region, snapshot.Annotations);
        }
        catch (Exception error)
        {
            Log.Error("后台复制截图失败", error);
            notice(error is InvalidOperationException
                ? error.Message
                : L("无法复制截图，请重试。", "Unable to copy screenshot. Please try again."));
        }
    }

    private static async Task CompleteDetachedSaveAsync(
        DetachedSavePrerender prerender,
        string path,
        CaptureExportSnapshot snapshot,
        Action<string> notice,
        Action? onScreenshotSaved)
    {
        try
        {
            var data = await prerender.Task;
            await Task.Run(() => ImageRendering.WriteFileAtomicAsync(path, data));
            QueueMemorySave(snapshot.MemoryFrame, snapshot.DisplayKey, snapshot.Region, snapshot.Annotations);
            onScreenshotSaved?.Invoke();
            notice(L("截图已保存。", "Screenshot saved."));
        }
        catch (Exception error)
        {
            Log.Error("后台保存截图失败", error);
            notice(error is InvalidOperationException
                ? error.Message
                : L("无法保存截图，请检查保存位置与权限后重试。", "Unable to save screenshot. Check the save location and permissions, then try again."));
        }
        finally
        {
            prerender.Dispose();
        }
    }

    private static async Task CompleteDetachedPinAsync(
        CaptureExportSnapshot snapshot,
        PinStyleMetadata style,
        Func<PinCreationData, Task> pin,
        PinEditOptions? pinEdit,
        Action<string> notice)
    {
        try
        {
            var (basePng, displayPng) = await Task.Run(() => RenderPinBytesAsync(snapshot));
            var payload = new PinCreationData(basePng, displayPng, snapshot.Annotations, style);
            if (pinEdit is not null) await pinEdit.OnSave(payload);
            else await pin(payload);
            QueueMemorySave(snapshot.MemoryFrame, snapshot.DisplayKey, snapshot.Region, snapshot.Annotations);
        }
        catch (Exception error)
        {
            Log.Error("后台创建贴图失败", error);
            notice(error is InvalidOperationException
                ? error.Message
                : L("无法创建贴图，请重试。", "Unable to create pin. Please try again."));
        }
    }

    private static void QueueMemorySave(ScreenFrame? memoryFrame, string displayKey, CaptureRegion region, CaptureAnnotation[] annotations)
    {
        if (memoryFrame is null || memoryFrame.Pixels.Length == 0) return;
        _ = Task.Run(async () =>
        {
            try
            {
                var fullPng = await ScreenFrame.EncodeOpaquePngAsync(memoryFrame.Pixels, memoryFrame.Width, memoryFrame.Height).ConfigureAwait(false);
                var snapshot = new Services.CaptureSnapshot(displayKey, region, annotations, "");
                Services.CaptureMemory.Save(snapshot, fullPng);
            }
            catch (Exception error)
            {
                Log.Error("保存截图记忆失败", error);
            }
        });
    }

    private async Task<byte[]?> RenderAnnotatedPixelsAsync(byte[] croppedPixels, CaptureRegion region, CaptureAnnotation[] annotations)
    {
        if (!annotations.Any(CaptureAnnotationRenderer.RequiresTextRasterization))
            return await Task.Run(() => CaptureAnnotationRenderer.Render(croppedPixels, region.Width, region.Height, annotations));

        var scale = Scale;
        var working = new byte[croppedPixels.Length];
        Buffer.BlockCopy(croppedPixels, 0, working, 0, croppedPixels.Length);
        CaptureExportLayout.SetOpaqueAlphaInPlace(working);

        var ordered = CaptureExportLayout.OrderAnnotationsForRender(annotations);
        var widthDip = region.Width / scale;

        foreach (var annotation in ordered)
        {
            if (_closing) return null;
            CaptureAnnotationRenderer.RenderAnnotation(working, croppedPixels, region.Width, region.Height, annotation);

            if (annotation.Tool == CaptureTool.Text)
            {
                var startX = annotation.Start.X * region.Width;
                var startY = annotation.Start.Y * region.Height;
                var textWidthDip = Math.Max(1.0, (annotation.End.X - annotation.Start.X) * widthDip);
                var brush = Palette.Brush(Palette.AnnotationColor(annotation.Color));
                var visual = CaptureTextLayout.Visual(annotation, textWidthDip, annotation.Size / scale, brush);
                if (!await RenderTightOverlayElementAsync(working, region, scale, visual, startX, startY, textWidthDip))
                    return null;
            }
            else if (annotation.Tool == CaptureTool.StepStamp)
            {
                var radiusPx = annotation.StepStampRadius();
                var originX = annotation.Start.X * region.Width - radiusPx;
                var originY = annotation.Start.Y * region.Height - radiusPx;
                var visual = BuildStepStampElement(annotation, scale);
                if (!await RenderTightOverlayElementAsync(working, region, scale, visual, originX, originY, visual.Width))
                    return null;
            }
            else if (CaptureAnnotationRenderer.HasSequenceBadge(annotation))
            {
                var badge = CaptureSequenceBadge.For(annotation, region.Width, region.Height);
                var originX = badge.CenterX - badge.Radius;
                var originY = badge.CenterY - badge.Radius;
                var visual = BuildSequenceBadgeElement(annotation, badge, scale);
                if (!await RenderTightOverlayElementAsync(working, region, scale, visual, originX, originY, visual.Width))
                    return null;
            }
        }

        return working;
    }

    private async Task<bool> RenderTightOverlayElementAsync(
        byte[] workingPixels,
        CaptureRegion region,
        double scale,
        FrameworkElement element,
        double originX,
        double originY,
        double constrainedWidthDip)
    {
        if (!double.IsFinite(originX) || !double.IsFinite(originY) || !double.IsFinite(scale) || scale <= 0)
            return true;

        element.UseLayoutRounding = false;
        var measureWidth = double.IsFinite(constrainedWidthDip) && constrainedWidthDip > 0
            ? constrainedWidthDip
            : double.PositiveInfinity;
        element.Measure(new Size(measureWidth, double.PositiveInfinity));

        var nominalW = !double.IsNaN(element.Width) && element.Width > 0 ? element.Width : element.DesiredSize.Width;
        var nominalH = !double.IsNaN(element.Height) && element.Height > 0 ? element.Height : element.DesiredSize.Height;
        var desiredW = Math.Max(nominalW, element.DesiredSize.Width);
        var desiredH = Math.Max(nominalH, element.DesiredSize.Height);
        if (desiredW <= 0 || desiredH <= 0)
            return true;

        var extraX = Math.Max(0.0, desiredW - nominalW) * 0.5 * scale;
        var extraY = Math.Max(0.0, desiredH - nominalH) * 0.5 * scale;
        var marginX = Math.Max(8, (int)Math.Ceiling(8 * scale + extraX));
        var marginY = Math.Max(8, (int)Math.Ceiling(8 * scale + extraY));

        var boxX = (int)Math.Floor(originX) - marginX;
        var boxY = (int)Math.Floor(originY) - marginY;
        var boxW = Math.Max(1, (int)Math.Ceiling(originX + nominalW * scale) - boxX + marginX);
        var boxH = Math.Max(1, (int)Math.Ceiling(originY + nominalH * scale) - boxY + marginY);

        var interX0 = Math.Max(0, boxX);
        var interY0 = Math.Max(0, boxY);
        var interX1 = Math.Min(region.Width, boxX + boxW);
        var interY1 = Math.Min(region.Height, boxY + boxH);
        var interW = interX1 - interX0;
        var interH = interY1 - interY0;
        if (interW <= 0 || interH <= 0)
            return true;

        var bgPixels = CaptureExportLayout.CropBgraPixels(workingPixels, region.Width, region.Height, interX0, interY0, interW, interH);
        var bgSource = await ImageRendering.FromPixelsAsync(bgPixels, interW, interH, premultipliedAlpha: false);
        if (_closing)
        {
            (bgSource as IDisposable)?.Dispose();
            return false;
        }

        var bgImage = new Image
        {
            Source = bgSource,
            Width = interW / scale,
            Height = interH / scale,
            Stretch = Stretch.Fill,
            IsHitTestVisible = false,
            UseLayoutRounding = false,
        };
        Canvas.SetLeft(bgImage, (interX0 - boxX) / scale);
        Canvas.SetTop(bgImage, (interY0 - boxY) / scale);

        var boxCanvas = new Canvas
        {
            Width = boxW / scale,
            Height = boxH / scale,
            Background = Palette.Brush(Windows.UI.Color.FromArgb(255, 0, 0, 0)),
            IsHitTestVisible = false,
            UseLayoutRounding = false,
        };
        Canvas.SetLeft(element, (originX - boxX) / scale);
        Canvas.SetTop(element, (originY - boxY) / scale);
        boxCanvas.Children.Add(bgImage);
        boxCanvas.Children.Add(element);

        var boxHost = new Border
        {
            Width = boxW / scale,
            Height = boxH / scale,
            Child = boxCanvas,
            IsHitTestVisible = false,
            UseLayoutRounding = false,
        };
        var hostLeft = _imageMode
            ? Math.Clamp(_imageScroller?.HorizontalOffset ?? 0, 0, Math.Max(0, _root.Width - boxW / scale))
            : Math.Clamp((region.X + interX0) / scale, 0, Math.Max(0, _overlay.ActualWidth - boxW / scale));
        var hostTop = _imageMode
            ? Math.Clamp(_imageScroller?.VerticalOffset ?? 0, 0, Math.Max(0, _root.Height - boxH / scale))
            : Math.Clamp((region.Y + interY0) / scale, 0, Math.Max(0, _overlay.ActualHeight - boxH / scale));
        Canvas.SetLeft(boxHost, hostLeft);
        Canvas.SetTop(boxHost, hostTop);

        try
        {
            _overlay.Children.Insert(0, boxHost);
            boxHost.UpdateLayout();
            await WaitForNextFrameAsync();
            if (_closing) return false;

            var rendered = await ImageRendering.RenderOverlayPixelsAsync(boxCanvas, boxW, boxH);
            if (_closing) return false;

            var srcStartX = interX0 - boxX;
            var srcStartY = interY0 - boxY;
            for (var py = 0; py < interH; py++)
            {
                var srcRowBase = ((srcStartY + py) * rendered.Width + srcStartX) * 4;
                var dstRowBase = ((interY0 + py) * region.Width + interX0) * 4;
                for (var px = 0; px < interW; px++)
                {
                    var s = srcRowBase + px * 4;
                    var d = dstRowBase + px * 4;
                    workingPixels[d] = rendered.Pixels[s];
                    workingPixels[d + 1] = rendered.Pixels[s + 1];
                    workingPixels[d + 2] = rendered.Pixels[s + 2];
                    workingPixels[d + 3] = 255;
                }
            }
            return true;
        }
        finally
        {
            _overlay.Children.Remove(boxHost);
            boxCanvas.Children.Clear();
            boxHost.Child = null;
            bgImage.Source = null;
            (bgSource as IDisposable)?.Dispose();
        }
    }

    private Task WaitForNextFrameAsync()
    {
        var completion = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var fallback = DispatcherQueue.CreateTimer();
        fallback.Interval = TimeSpan.FromMilliseconds(120);
        fallback.IsRepeating = false;
        void Finish()
        {
            CompositionTarget.Rendering -= OnRendering;
            fallback.Stop();
            fallback.Tick -= OnTick;
            completion.TrySetResult();
        }
        void OnRendering(object? sender, object args) => Finish();
        void OnTick(Microsoft.UI.Dispatching.DispatcherQueueTimer sender, object args) => Finish();
        CompositionTarget.Rendering += OnRendering;
        fallback.Tick += OnTick;
        fallback.Start();
        return completion.Task;
    }

    private CaptureAnnotation NewAnnotation(CapturePoint start, CapturePoint end)
    {
        var hasPolyline = _tool == CaptureTool.Pen
            || (_tool == CaptureTool.Highlighter && _highlighterStyle == HighlighterStyle.Freehand)
            || (_tool == CaptureTool.Eraser && _eraserMode == EraserMode.RestoreMask);
        if (hasPolyline && _penPoints.Count > 0)
        {
            start = new(_penPoints.Min(point => point.X), _penPoints.Min(point => point.Y));
            end = new(_penPoints.Max(point => point.X), _penPoints.Max(point => point.Y));
        }
        var size = _tool switch
        {
            CaptureTool.Mosaic => _mosaicBlock / 4, // DrawMosaic 的格子边长是线宽的 4 倍
            CaptureTool.Highlighter => _highlighterSize,
            CaptureTool.Eraser => _eraserSize,
            _ => _size,
        };
        int? sequenceNumber = _tool == CaptureTool.StepStamp
            ? _document.NextNumber
            : (_numbered && _tool is CaptureTool.Line or CaptureTool.Rectangle or CaptureTool.Ellipse or CaptureTool.Arrow ? _document.NextNumber : null);
        return new(_tool, start, end, _color, size * Scale, SequenceNumber: sequenceNumber, CornerRadius: _cornerRadius * Scale)
        {
            Points = hasPolyline ? _penPoints.ToArray() : [],
            LineStyle = _tool is CaptureTool.Line or CaptureTool.Pen ? _lineStyle : (_tool == CaptureTool.Ellipse ? (_lineStyle == "dashed" ? "dashed" : "solid") : "solid"),
            Curvature = _tool == CaptureTool.Arrow && _curved ? 0.3 : 0,
            HighlighterStyle = _highlighterStyle,
            Opacity = _highlighterOpacity,
            EraserMode = _eraserMode,
        };
    }

    private CaptureAnnotation? Hit(Point point)
    {
        var local = new CapturePoint((point.X * Scale - _region.X) / _region.Width, (point.Y * Scale - _region.Y) / _region.Height);
        return _document.Annotations.LastOrDefault(annotation => annotation.Hits(local, _region.Width, _region.Height, 4 * Scale));
    }

    private void DeleteSelected()
    {
        if (!CommitText() || _selectedId is not { } selected) return;
        _document.Delete(selected, _settings.Current.ScreenshotRenumber);
        _selectedId = null;
        Redraw();
    }

    private void FlushPendingSettings()
    {
        if (_toolSizesDirty) SaveToolSizes();
        if (_annotationPrefsDirty) SaveAnnotationPreferences();
        if (_outputStyleDirty) SaveOutputStyle();
    }

    private void SaveAnnotationPreferences()
    {
        _annotationPrefsDirty = false;
        try
        {
            _settings.Update(settings => settings with
            {
                ScreenshotNumberedAnnotations = _numbered,
                ScreenshotRectangleCornerRadius = _cornerRadius,
                ScreenshotLastAnnotationTool = _tool != CaptureTool.Select ? _tool : settings.ScreenshotLastAnnotationTool,
                ScreenshotHighlighterStyle = _highlighterStyle,
                ScreenshotHighlighterOpacity = CaptureAnnotation.ClampHighlighterOpacity(_highlighterOpacity),
                ScreenshotEraserMode = _eraserMode,
            });
        }
        catch (Exception error)
        {
            Log.Error("保存截图标注偏好失败", error);
            if (!_closing) _hint.Text = L("无法保存截图偏好，本次截图仍可继续", "Could not save screenshot preferences; you can continue.");
        }
    }

    private void SaveToolSizes()
    {
        _toolSizesDirty = false;
        try
        {
            var sizes = System.Text.Json.Nodes.JsonNode.Parse(_settings.Current.ScreenshotSizesByDisplay) as System.Text.Json.Nodes.JsonObject ?? new();
            sizes[DisplayKey] = new System.Text.Json.Nodes.JsonObject { ["stroke"] = _size, ["text"] = _textSize };
            var json = System.Text.Json.JsonSerializer.Serialize(sizes, Services.CaptureMemoryJson.Default.JsonObject);
            _settings.Update(settings => settings with { ScreenshotStrokeSize = _size, ScreenshotTextSize = _textSize, ScreenshotSizesByDisplay = json });
        }
        catch (Exception error) { Log.Error("保存标注尺寸失败", error); }
    }

    private void SaveOutputStyle()
    {
        _outputStyleDirty = false;
        try { _settings.Update(settings => settings with { ScreenshotOutputRadius = _outputRadius, ScreenshotPadding = _outputPadding, ScreenshotShadow = _outputShadow }); }
        catch (Exception error)
        {
            Log.Error("保存截图样式失败", error);
            if (!_closing) _hint.Text = L("无法保存截图样式，本次截图仍可继续", "Could not save screenshot style; you can continue.");
        }
    }
}
