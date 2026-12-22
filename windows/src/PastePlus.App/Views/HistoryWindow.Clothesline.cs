using System.Diagnostics;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Shapes;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Models;
using PastePlus.Core.Platform;
using PastePlus.Core.Presentation;
using PastePlus.Core.Settings;
using PastePlus.Native.Windowing;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;
using Windows.Storage.Streams;
using Windows.UI;
using static PastePlus.App.Views.PanelControls;
using L = PastePlus.Core.Presentation.ClotheslineLayout;

namespace PastePlus.App.Views;

/// <summary>
/// 晾衣架形态（mac 版 ClotheslineHistoryPanelView）：背景完全透明，一根视口级悬链横杆贯穿屏幕，
/// 每条记录通过主题定制悬挂件挂在杆上，随滚动沿悬链弧线微倾并带停稳惯性余摆。
/// 顶部悬浮一条工具条，平时收成一个小胶囊，鼠标移上去展开。
/// 只有工具条、横杆区和提示条接收鼠标，其余透明区域的点击直接落到下层应用；
/// 用户点穿进某个应用后，那个应用就是之后的粘贴目标。卡片可以拖到其他应用里。
/// </summary>
public sealed partial class HistoryWindow
{
    private static readonly TimeSpan ToolbarCollapseDelay = TimeSpan.FromSeconds(1.5);
    /// <summary>每次呼出后这段时间内创建的卡片播放入场摆动。</summary>
    private static readonly TimeSpan IntroDuration = TimeSpan.FromSeconds(0.9);
    /// <summary>横向滚动停止检测防抖窗口（75ms，对齐 macOS ScrollInertiaMonitorView）。</summary>
    private static readonly TimeSpan ScrollStopDebounce = TimeSpan.FromMilliseconds(75);
    /// <summary>悬链卸力回弹与软硬度切换的弹簧积分帧间隔。</summary>
    private static readonly TimeSpan RailSagFrameInterval = TimeSpan.FromMilliseconds(16);

    private readonly bool _clothesline;
    private readonly UiTimer _collapseTimer;
    /// <summary>仅在晾衣架可见时跟踪前台，点穿后连续切换应用也能更新粘贴目标。</summary>
    private readonly bool _animations = new Windows.UI.ViewManagement.UISettings().AnimationsEnabled;
    private readonly List<ClotheslineSlot> _slots = [];
    private readonly Dictionary<Guid, ClotheslineSlot> _slotCache = [];
    private ClotheslineRailSoftnessMap _clotheslineRailSoftness = ClotheslineRailSoftnessMap.Empty;
    private Grid? _railHost;
    private ClotheslineViewportRailView? _viewportRail;
    private Grid? _toolbarHost;
    private Border? _toolbarCollapsed;
    private Border? _toolbarExpanded;
    private TextBlock? _collapsedCount;
    private StackPanel? _collapsedFilterHost;
    private bool _pointerOverToolbar;
    private bool _searchFocused;
    private DateTimeOffset _introUntil;
    /// <summary>面板呼出后用户最后点进的外部窗口；为空时用呼出前的前台窗口。</summary>
    private WindowHandle _recentTarget;
    private ClotheslineDropPolicy.SessionTracker _dragSession;
    private bool IsDragging => _dragSession.IsActive;
    private ClotheslineSlot? _liftedSlot;
    private bool _isAnyCardLifted;
    /// <summary>拖拽结束后立即卸载的 Esc 监听，不拦截用户按键。</summary>
    private DragCancellationMonitor? _dragCancellation;
    private (int X, int Y) _dragOrigin;

    // 悬链下垂与卸力回弹状态
    private double _currentRailSag;
    private double _targetRailSag;
    private double _railSagVelocity;
    private long _railSagLastTick;
    private UiTimer? _railSagTimer;
    private bool _catenaryApplied;

    // 横向滚动惯性速度追踪状态（仅在 ViewChanged 回调内更新，滚动期间不触发布局重排）
    private bool _hasScrollBaseline;
    private double _lastScrollOffset;
    private long _lastScrollTimestamp;
    private bool _scrollGestureActive;
    private double _scrollPeakVelocity;
    private double _scrollTravel;
    private UiTimer? _scrollStopTimer;

    private WindowHandle PasteTargetWindow => _clothesline && !_recentTarget.IsEmpty ? _recentTarget : _target;

    private double CurrentRailSoftness => _clotheslineRailSoftness.Get(_palette.Style);

    private double TargetRailSag => ClotheslineRailSoftness.ViewportSag(CurrentRailSoftness, _isAnyCardLifted);

    /// <summary>
    /// 应用新的晾衣杆软硬度配置（由 App / 设置页在设置变更时调用）。
    /// 不依赖未合入的 <c>AppSettings</c> 属性，便于在集成阶段直接接线。
    /// </summary>
    internal void ApplyClotheslineRailSoftness(ClotheslineRailSoftnessMap? softness)
    {
        var next = softness ?? ClotheslineRailSoftnessMap.Empty;
        if (next.Equals(_clotheslineRailSoftness)) return;
        _clotheslineRailSoftness = next;
        if (!_clothesline || _destroying) return;

        var activeSoftness = CurrentRailSoftness;
        foreach (var slot in _slots)
        {
            slot.SetRailSoftness(activeSoftness);
        }
        UpdateRailSagTarget(animate: _animations && AppWindow.IsVisible);
    }

    /// <summary>清理全局共享悬挂件位图缓存（供隐藏 2s 空闲内存回收调用）。</summary>
    internal static void ClearClotheslineHardwareCache() => ClotheslineHardwareRenderer.ClearCache();

    /// <summary>释放晾衣架物理计时器并清空共享悬挂件位图缓存（供隐藏 2s 空闲回收与销毁时调用）。</summary>
    internal void ReclaimClotheslineHardwareCache()
    {
        StopRailSagAnimation();
        ResetScrollInertiaTracking();
        ClotheslineHardwareRenderer.ClearCache();
    }

    // ───────────── 界面 ─────────────

    private void BuildClotheslineChrome()
    {
        _root.Background = Palette.Brush(Color.FromArgb(0, 0, 0, 0)); // 真透明，透出下层应用
        _body = _root; // 空状态和提示条直接放在整个面板上
        _root.Children.Add(BuildRail());
        _root.Children.Add(BuildFloatingToolbar());
    }

    /// <summary>
    /// 横杆区：视口固定层绘制 5 套主题定制悬链横杆与端帽（不随卡片滚动）；
    /// 滚动层仅包含横向卡片列表，滚动每帧仅更新可视区卡片的 <c>CompositeTransform</c>，零布局重排。
    /// </summary>
    private Grid BuildRail()
    {
        _railSagTimer?.Dispose();
        _railSagTimer = null;
        ResetScrollInertiaTracking();
        _scrollStopTimer?.Dispose();
        _scrollStopTimer = new UiTimer(DispatcherQueue, ScrollStopDebounce, () =>
        {
            try { FireScrollStopInertiaKick(); }
            catch (Exception error) { Log.Warn($"触发晾衣架横滚余摆失败：{error.Message}"); }
        });

        _list = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Padding = new Thickness(L.EdgePadding, 0, L.EdgePadding, 0),
            Height = ClotheslineHardware.CatenaryRailHeight,
            VerticalAlignment = VerticalAlignment.Top,
        };

        _scroller = new ScrollViewer
        {
            Content = _list,
            VerticalAlignment = VerticalAlignment.Stretch,
            HorizontalScrollMode = ScrollMode.Enabled,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden,
            VerticalScrollMode = ScrollMode.Disabled,
            VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
            IsTabStop = true,
            UseSystemFocusVisuals = false,
        };
        _scroller.ViewChanged += (_, e) => OnClotheslineScrollViewChanged(e);
        ScrollHorizontallyWithWheel(_scroller);

        _viewportRail = new ClotheslineViewportRailView(_palette);
        _currentRailSag = TargetRailSag;
        _targetRailSag = _currentRailSag;
        _railSagVelocity = 0;
        _catenaryApplied = _currentRailSag > 0.05;

        _railHost = new Grid
        {
            Margin = new Thickness(0, L.ToolbarZoneHeight, 0, 0),
            VerticalAlignment = VerticalAlignment.Stretch,
            MinHeight = L.RailHeight,
        };
        _railHost.Children.Add(_viewportRail.Root);
        _railHost.Children.Add(_scroller);
        _railHost.SizeChanged += (_, e) => OnClotheslineRailViewportResized(e.NewSize.Width);

        var initialWidth = ResolveClotheslineViewportWidth();
        if (initialWidth > ClotheslineRailSoftness.AnchorInset * 2 + 2)
        {
            _viewportRail.Update(initialWidth, _currentRailSag);
        }
        return _railHost;
    }

    private double ResolveClotheslineViewportWidth()
    {
        if (_railHost is { ActualWidth: > 1 }) return _railHost.ActualWidth;
        if (_scroller is { ViewportWidth: > 1 }) return _scroller.ViewportWidth;
        if (_frame.Width > 0 && _scale > 0) return _frame.Width / _scale;
        return 1280.0;
    }

    private void OnClotheslineRailViewportResized(double newWidth)
    {
        if (_destroying || !_clothesline || newWidth <= 1) return;
        _viewportRail?.Update(newWidth, _currentRailSag);
        UpdateVisibleSlotsCatenary();
        UpdateHitRegion();
    }

    /// <summary>
    /// 更新悬链中心目标垂度（软硬度变更或拖拽拎起/落手 18% 卸力回弹）。
    /// 遵循 <see cref="_animations"/>：系统关闭动画时直接跳到终点。
    /// </summary>
    private void UpdateRailSagTarget(bool animate)
    {
        var target = TargetRailSag;
        _targetRailSag = target;
        if (!animate || _destroying || !AppWindow.IsVisible || _hiding || Math.Abs(_currentRailSag - target) < 0.05)
        {
            StopRailSagAnimation();
            _currentRailSag = target;
            _railSagVelocity = 0;
            _viewportRail?.Update(ResolveClotheslineViewportWidth(), _currentRailSag);
            UpdateVisibleSlotsCatenary(forceZeroReset: _currentRailSag <= 0.05);
            return;
        }

        _railSagTimer ??= new UiTimer(DispatcherQueue, RailSagFrameInterval, () =>
        {
            try { StepRailSagSpring(); }
            catch (Exception error)
            {
                Log.Warn($"更新晾衣杆悬链回弹失败：{error.Message}");
                StopRailSagAnimation();
            }
        }, repeating: true);
        _railSagLastTick = Stopwatch.GetTimestamp();
        if (!_railSagTimer.IsRunning)
        {
            _railSagTimer.Start();
        }
    }

    private void StepRailSagSpring()
    {
        if (_destroying || !_clothesline)
        {
            StopRailSagAnimation();
            return;
        }
        if (!AppWindow.IsVisible || _hiding)
        {
            // 面板隐藏后立刻落定并停表，避免后台空转 60fps 弹簧帧。
            StopRailSagAnimation();
            _currentRailSag = _targetRailSag;
            _railSagVelocity = 0;
            _viewportRail?.Update(ResolveClotheslineViewportWidth(), _currentRailSag);
            UpdateVisibleSlotsCatenary(forceZeroReset: _currentRailSag <= 0.05);
            return;
        }
        var now = Stopwatch.GetTimestamp();
        var dt = Math.Clamp((now - _railSagLastTick) / (double)Stopwatch.Frequency, 0.004, 0.033);
        _railSagLastTick = now;

        // 对齐 macOS .spring(response: 0.34, dampingFraction: 0.62)
        const double omega = 2.0 * Math.PI / 0.34;
        const double damping = 0.62;
        var displacement = _currentRailSag - _targetRailSag;
        var acceleration = -omega * omega * displacement - 2.0 * damping * omega * _railSagVelocity;
        _railSagVelocity += acceleration * dt;
        _currentRailSag += _railSagVelocity * dt;

        if (_currentRailSag < 0)
        {
            _currentRailSag = 0;
            if (_railSagVelocity < 0) _railSagVelocity = 0;
        }

        if (Math.Abs(_currentRailSag - _targetRailSag) < 0.05 && Math.Abs(_railSagVelocity) < 0.5)
        {
            _currentRailSag = _targetRailSag;
            _railSagVelocity = 0;
            StopRailSagAnimation();
        }

        _viewportRail?.Update(ResolveClotheslineViewportWidth(), _currentRailSag);
        UpdateVisibleSlotsCatenary(forceZeroReset: _currentRailSag <= 0.05);
    }

    private void StopRailSagAnimation()
    {
        _railSagTimer?.Stop();
    }

    /// <summary>
    /// 仅更新当前可视区（及左右各 2 张缓冲）卡片的悬链下垂位移与 0.90 倾角。
    /// 纯算术坐标 + <c>CompositeTransform</c>，滚动期间零布局重排、零树遍历。
    /// </summary>
    private void UpdateVisibleSlotsCatenary(bool forceZeroReset = false)
    {
        if (!_clothesline || _slots.Count == 0) return;

        var sag = _currentRailSag;
        if (sag <= 0.05)
        {
            if (!_catenaryApplied && !forceZeroReset) return;
            foreach (var slot in _slots)
            {
                slot.UpdateCatenary(0, 0);
            }
            _catenaryApplied = false;
            return;
        }

        var viewportWidth = ResolveClotheslineViewportWidth();
        if (viewportWidth <= ClotheslineRailSoftness.AnchorInset * 2 + 1) return;

        _catenaryApplied = true;
        var scrollOffset = _scroller?.HorizontalOffset ?? 0.0;
        var (first, last) = VisibleSlotRange(scrollOffset, viewportWidth, bufferSlots: 2);
        for (var i = first; i <= last; i++)
        {
            ApplyCatenaryToSlot(i, scrollOffset, viewportWidth, sag);
        }
    }

    private void ApplyCatenaryToSlot(int index, double scrollOffset, double viewportWidth, double sag)
    {
        if (index < 0 || index >= _slots.Count) return;
        if (sag <= 0.05 || viewportWidth <= ClotheslineRailSoftness.AnchorInset * 2 + 1)
        {
            _slots[index].UpdateCatenary(0, 0);
            return;
        }
        var centerX = L.EdgePadding + index * L.CardPitch + L.CardPitch * 0.5 - scrollOffset;
        var sagY = ClotheslineRailSoftness.CatenaryOffsetY(centerX, viewportWidth, sag);
        var tiltDeg = ClotheslineRailSoftness.CardTiltAngleAtX(centerX, viewportWidth, sag);
        _slots[index].UpdateCatenary(sagY, tiltDeg);
    }

    private (int First, int Last) VisibleSlotRange(double scrollOffset, double viewportWidth, int bufferSlots)
    {
        if (_slots.Count == 0) return (0, -1);
        var first = Math.Max(0, (int)Math.Floor((scrollOffset - L.EdgePadding) / L.CardPitch) - bufferSlots);
        var last = Math.Min(_slots.Count - 1, (int)Math.Ceiling((scrollOffset + viewportWidth - L.EdgePadding) / L.CardPitch) + bufferSlots);
        return (first, last);
    }

    // ───────────── 横向滚动速度追踪与停稳惯性余摆 ─────────────

    private void OnClotheslineScrollViewChanged(ScrollViewerViewChangedEventArgs e)
    {
        LoadMoreIfNeeded();
        UpdateVisibleSlotsCatenary();
        if (!_clothesline || _destroying || !AppWindow.IsVisible || _hiding) return;

        var offset = _scroller.HorizontalOffset;
        var now = Stopwatch.GetTimestamp();
        if (!_hasScrollBaseline)
        {
            _hasScrollBaseline = true;
            _lastScrollOffset = offset;
            _lastScrollTimestamp = now;
            return;
        }

        var dx = offset - _lastScrollOffset;
        if (Math.Abs(dx) >= 0.25)
        {
            if (!_scrollGestureActive)
            {
                _scrollGestureActive = true;
                _scrollPeakVelocity = 0;
                _scrollTravel = 0;
                _lastScrollTimestamp = now - (long)(0.016 * Stopwatch.Frequency);
                CancelVisibleScrollSwingKicks();
            }

            var dt = Math.Clamp((now - _lastScrollTimestamp) / (double)Stopwatch.Frequency, 0.008, 0.12);
            var instantVelocity = dx / dt;
            if (_scrollPeakVelocity != 0 && instantVelocity * _scrollPeakVelocity < 0)
            {
                _scrollPeakVelocity = instantVelocity;
                _scrollTravel = dx;
            }
            else
            {
                var decayedPeak = _scrollPeakVelocity * Math.Exp(-dt * 1.4);
                _scrollPeakVelocity = Math.Abs(instantVelocity) > Math.Abs(decayedPeak) ? instantVelocity : decayedPeak;
                _scrollTravel += dx;
            }
            _lastScrollOffset = offset;
            _lastScrollTimestamp = now;
        }

        if (!e.IsIntermediate)
        {
            FireScrollStopInertiaKick();
        }
        else if (_scrollGestureActive)
        {
            _scrollStopTimer?.Restart();
        }
    }

    private void CancelVisibleScrollSwingKicks()
    {
        if (_slots.Count == 0) return;
        var (first, last) = VisibleSlotRange(_scroller?.HorizontalOffset ?? 0.0, ResolveClotheslineViewportWidth(), bufferSlots: 1);
        for (var i = first; i <= last; i++)
        {
            _slots[i].CancelScrollSwingKick();
        }
    }

    private void FireScrollStopInertiaKick()
    {
        _scrollStopTimer?.Stop();
        if (!_scrollGestureActive) return;

        var peakVelocity = _scrollPeakVelocity;
        var totalTravel = _scrollTravel;
        _scrollGestureActive = false;
        _scrollPeakVelocity = 0;
        _scrollTravel = 0;

        if (!_animations || _destroying || !AppWindow.IsVisible || _hiding || _isAnyCardLifted || _slots.Count == 0)
        {
            return;
        }

        var softness = CurrentRailSoftness;
        var (first, last) = VisibleSlotRange(_scroller?.HorizontalOffset ?? 0.0, ResolveClotheslineViewportWidth(), bufferSlots: 1);
        for (var i = first; i <= last; i++)
        {
            var slot = _slots[i];
            var kick = ClotheslineRailSoftness.ScrollSwingKick(
                peakVelocity,
                slot.Seed,
                reduceMotion: !_animations,
                softness: softness,
                totalTravelPx: totalTravel);
            if (Math.Abs(kick) >= 0.4)
            {
                slot.ApplyScrollSwingKick(kick);
            }
        }
    }

    private void ResetScrollInertiaTracking()
    {
        _scrollStopTimer?.Stop();
        _hasScrollBaseline = false;
        _scrollGestureActive = false;
        _scrollPeakVelocity = 0;
        _scrollTravel = 0;
    }

    /// <summary>
    /// 居中悬浮在横杆上方的工具条：收起时是“🔍 N 条”的小胶囊，鼠标移上去展开成完整工具条，
    /// 移开 1.5 秒后自动收起；搜索框里有内容或正在输入时保持展开。
    /// </summary>
    private Grid BuildFloatingToolbar()
    {
        _collapsedCount = Label("", 11, _palette.TextSecondary, FontWeights.SemiBold);
        _collapsedCount.VerticalAlignment = VerticalAlignment.Center;
        _collapsedFilterHost = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center, Visibility = Visibility.Collapsed };
        _collapsedCollectingHost = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center, Visibility = Visibility.Collapsed };
        var handle = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, VerticalAlignment = VerticalAlignment.Center };
        handle.Children.Add(Glyph(Icons.Search, 11, _palette.TextSecondary));
        handle.Children.Add(_collapsedFilterHost);
        handle.Children.Add(_collapsedCount);
        handle.Children.Add(_collapsedCollectingHost);
        UpdateCollapsedFilterChip();
        _toolbarCollapsed = ToolbarSurface(handle, new Thickness(14, 0, 14, 0), 14);
        _toolbarCollapsed.Height = 28;
        _toolbarCollapsed.Tapped += (_, _) => ExpandToolbar();
        ToolTipService.SetToolTip(_toolbarCollapsed, L("展开历史面板工具栏", "Expand History Toolbar"));
        AutomationProperties.SetName(_toolbarCollapsed, L("展开历史面板工具栏", "Expand History Toolbar"));

        _searchPill = BuildSearch(180);
        _collectingHost = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center, Visibility = Visibility.Collapsed };
        var (countChip, count) = StatusChip(_palette, Icons.History);
        _count = count;
        _standardHeader = new Grid { ColumnSpacing = 12 };
        var controls = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10 };
        foreach (var element in new FrameworkElement[]
        {
            IconButton(_palette, Icons.BackToStart, L("回到最新记录", "Back to Latest"), ResetToLatest),
            _searchPill,
            BuildFilters(4),
            _collectingHost,
            countChip,
            BuildToolbarActions(),
        })
        {
            element.VerticalAlignment = VerticalAlignment.Center;
            controls.Children.Add(element);
        }
        _standardHeader.Children.Add(controls);
        _multiSelectHeader = BuildMultiSelectHeader(compact: true);
        _multiSelectHeader.Visibility = Visibility.Collapsed;
        var expandedHost = new Grid();
        expandedHost.Children.Add(_standardHeader);
        expandedHost.Children.Add(_multiSelectHeader);
        _toolbarExpanded = ToolbarSurface(expandedHost, new Thickness(14, 6, 14, 6), 18);
        _toolbarExpanded.Visibility = Visibility.Collapsed;

        _toolbarHost = new Grid
        {
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Top,
            Margin = new Thickness(0, 6, 0, 0),
        };
        _toolbarHost.Children.Add(_toolbarCollapsed);
        _toolbarHost.Children.Add(_toolbarExpanded);
        _toolbarHost.PointerEntered += (_, _) =>
        {
            _pointerOverToolbar = true;
            ExpandToolbar();
        };
        _toolbarHost.PointerExited += (_, _) =>
        {
            _pointerOverToolbar = false;
            ScheduleToolbarCollapse();
        };
        _toolbarHost.SizeChanged += (_, _) => UpdateHitRegion();
        return _toolbarHost;
    }

    /// <summary>工具条的实色底：透明背景下必须保证控件可读。</summary>
    private Border ToolbarSurface(UIElement child, Thickness padding, double radius) => new()
    {
        Padding = padding,
        CornerRadius = new CornerRadius(_palette.CardCorner == 0 ? 0 : Math.Min(radius, _palette.PanelCorner)),
        Background = Palette.CardSurfaceBrush(_palette, selected: false),
        BorderBrush = Palette.CardBorderBrush(_palette, selected: false, hover: false),
        BorderThickness = new Thickness(1),
        Child = child,
    };

    private void ExpandToolbar()
    {
        _collapseTimer.Stop();
        if (_toolbarExpanded is null || _toolbarCollapsed is null) return;
        _toolbarExpanded.Visibility = Visibility.Visible;
        _toolbarCollapsed.Visibility = Visibility.Collapsed;
    }

    private void ScheduleToolbarCollapse()
    {
        if (!_clothesline || _pointerOverToolbar || !CanCollapseToolbar) return;
        _collapseTimer.Start();
    }

    private void CollapseToolbarIfIdle()
    {
        if (_pointerOverToolbar || !CanCollapseToolbar) return;
        CollapseToolbar();
    }

    private void CollapseToolbar()
    {
        _collapseTimer.Stop();
        if (_toolbarExpanded is null || _toolbarCollapsed is null) return;
        _toolbarExpanded.Visibility = Visibility.Collapsed;
        _toolbarCollapsed.Visibility = Visibility.Visible;
    }

    /// <summary>工具条里有正在进行的操作（搜索词、输入焦点、多选或浮层）时不能自动收起，否则会打断输入。</summary>
    private bool CanCollapseToolbar =>
        _search.Text.Length == 0 && !_searchFocused && _deleteDialog is null
        && _groupEditor is null && !_isMultiSelecting && !_toolbarMenuOpen && !_contextMenuOpen && !_savingAs;

    private void UpdateCollapsedFilterChip()
    {
        if (!_clothesline || _collapsedFilterHost is null) return;
        _collapsedFilterHost.Children.Clear();
        if (_selectedTab == _settings.Current.HistoryTabs.DefaultTab)
        {
            _collapsedFilterHost.Visibility = Visibility.Collapsed;
            UpdateHitRegion();
            return;
        }
        var tint = TabTint(_selectedTab);
        var dot = new Ellipse
        {
            Width = 6,
            Height = 6,
            Fill = Palette.Brush(tint),
            VerticalAlignment = VerticalAlignment.Center,
        };
        var text = Label(_selectedTab.Title(), 10.5, tint, FontWeights.SemiBold);
        text.VerticalAlignment = VerticalAlignment.Center;
        var content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4, VerticalAlignment = VerticalAlignment.Center };
        content.Children.Add(dot);
        content.Children.Add(text);
        var chip = new Border
        {
            Padding = new Thickness(7, 2.5, 7, 2.5),
            CornerRadius = new CornerRadius(_palette.CardCorner == 0 ? 0 : Math.Min(10, _palette.PillCorner)),
            Background = Palette.Brush(tint, _palette.IsDark ? 0.2 : 0.12),
            VerticalAlignment = VerticalAlignment.Center,
            Child = content,
        };
        _collapsedFilterHost.Children.Add(chip);
        _collapsedFilterHost.Visibility = Visibility.Visible;
        UpdateHitRegion();
    }

    // ───────────── 卡片与入场 ─────────────

    /// <summary>每次呼出：无搜索词时工具条收起（有搜索词时保持展开，因为收起胶囊里不含搜索框，与 CanCollapseToolbar 一致），接下来一小段时间内挂上的卡片从偏转位置晃回静止角度。</summary>
    private void BeginPresentation()
    {
        _pointerOverToolbar = false;
        ResetScrollInertiaTracking();
        // Windows 收起胶囊不含 _search（与 CanCollapseToolbar 一致，区别于 macOS 始终展示 PanelSearchField），有搜索词时保持展开。
        if (_search.Text.Length > 0) ExpandToolbar();
        else CollapseToolbar();
        UpdateCollapsedFilterChip();
        _trackingTarget = true;
        _introUntil = DateTimeOffset.Now + IntroDuration;
        UpdateRailSagTarget(animate: false);
    }

    /// <summary>用户点了卡片就立即结束入场，整排卡片停止摆动。</summary>
    private void EndIntro()
    {
        if (!_clothesline) return;
        _introUntil = default;
        foreach (var slot in _slots) slot.CutIntro();
    }

    /// <summary>卡片复用时连同它的格子（悬挂件、摆动、拖拽）一起复用；刚呼出时重新播放入场摆动。</summary>
    private ClotheslineSlot SlotFor(IPanelCard card, Color? stackTint = null)
    {
        var intro = DateTimeOffset.Now < _introUntil;
        var softness = CurrentRailSoftness;
        if (_slotCache.TryGetValue(card.Id, out var slot) && ReferenceEquals(slot.Card, card))
        {
            slot.SetRailSoftness(softness);
            if (intro) slot.PlayIntro();
        }
        else
        {
            slot = new ClotheslineSlot(card, _palette, playIntro: intro, _animations, stackTint, softness, _scale);
            if (card is HistoryCard) AttachDrag(slot);
            _slotCache[card.Id] = slot;
        }
        var index = _slots.Count;
        _slots.Add(slot);
        ApplyCatenaryToSlot(index, _scroller?.HorizontalOffset ?? 0.0, ResolveClotheslineViewportWidth(), _currentRailSag);
        return slot;
    }

    // ───────────── 点击穿透与粘贴目标 ─────────────

    /// <summary>
    /// 只有工具条、横杆区和提示条接收鼠标（也只绘制这几块），其余透明区域的点击落到下层应用。
    /// 横杆区整条登记，与 mac 版相同：卡片间隙也算面板，不会误点到下层。
    /// </summary>
    private void UpdateHitRegion()
    {
        if (!_clothesline || _root.XamlRoot is null || _frame.Width == 0) return;
        var scale = Math.Max(0.5, _root.XamlRoot.RasterizationScale);
        int Px(double value) => (int)Math.Round(value * scale);
        var railTopPx = Px(L.ToolbarZoneHeight);
        var railZoneDip = _railHost is { ActualHeight: > 0 }
            ? Math.Max(L.RailHeight, _railHost.ActualHeight)
            : ClotheslineHardware.CatenaryRailHeight;
        var railHeightPx = Math.Min(Math.Max(0, _frame.Height - railTopPx), Px(railZoneDip));
        var rects = new List<(int X, int Y, int Width, int Height)> { (0, railTopPx, _frame.Width, railHeightPx) };
        void Add(FrameworkElement? element, double side, double top, double bottom)
        {
            if (element is null || element.ActualWidth == 0) return;
            var bounds = element.TransformToVisual(_root).TransformBounds(new Windows.Foundation.Rect(0, 0, element.ActualWidth, element.ActualHeight));
            // 外扩一圈，留出描边和抗锯齿边缘。
            rects.Add((Px(bounds.X - side), Px(bounds.Y - top), Px(bounds.Width + 2 * side), Px(bounds.Height + top + bottom)));
        }
        Add(_toolbarHost, 2, 2, 2); // 工具条不画阴影（见 ClotheslineSlot），只留出描边
        Add(_banner, 8, 8, 8);
        Add(_deleteDialog?.Card, 16, 6, 20);
        Add(_groupEditor?.Card, 16, 6, 20);
        // 窗口区域按窗口坐标算，WinUI 在客户区外还留着一圈细框：整体平移到客户区，细框落在区域外被裁掉。
        var (clientX, clientY, clientWidth, _) = WindowHelper.ClientRectInWindow(Hwnd);
        for (var index = 0; index < rects.Count; index++)
        {
            var (x, y, width, height) = rects[index];
            var left = Math.Max(0, x);
            rects[index] = (clientX + left, clientY + y, Math.Min(clientWidth - left, width - (left - x)), height);
        }
        TransparentWindow.SetHitRegion(Hwnd, rects);
    }

    private void RememberExternalTarget()
    {
        var foreground = _pasteTarget.CaptureForeground(); // 自己的窗口会返回空
        if (!foreground.IsEmpty) _recentTarget = foreground;
    }

    private bool CursorInsideFrame()
    {
        var (x, y) = WindowHelper.CursorPosition();
        return x >= _frame.X && x < _frame.X + _frame.Width && y >= _frame.Y && y < _frame.Y + _frame.Height;
    }

    // ───────────── 拖拽到其他应用 ─────────────

    private async Task<bool> PrepareDragAsync(Guid sessionId, ClipboardRecord record, DataPackage data, ClotheslineSlot? slot = null)
    {
        if (_destroying || _isMultiSelecting || IsDragging || !AppWindow.IsVisible || _hiding) return false;
        EndIntro();
        if (slot is not null)
        {
            var idx = _slots.IndexOf(slot);
            if (idx >= 0) Select(idx);
        }
        _dragSession.Begin(sessionId);
        _liftedSlot = slot;
        _dragOrigin = WindowHelper.CursorPosition();
        _dragCancellation?.Dispose();
        _dragCancellation = null;
        try
        {
            _dragCancellation = new DragCancellationMonitor();
            await FillDragDataAsync(data, record);
        }
        catch (Exception error)
        {
            Log.Error("准备拖拽内容失败", error);
            CancelDragSession(sessionId);
            if (!_destroying) ShowDragFailedBanner();
            return false;
        }
        if (_destroying || !_dragSession.Matches(sessionId) || !AppWindow.IsVisible || _hiding)
        {
            CancelDragSession(sessionId);
            return false;
        }
        return true;
    }

    private bool ActivateDragSession(Guid sessionId, ClotheslineSlot? slot = null)
    {
        if (_destroying || !_dragSession.Matches(sessionId) || !AppWindow.IsVisible || _hiding)
        {
            CancelDragSession(sessionId);
            return false;
        }
        slot?.SetLifted(true);
        _isAnyCardLifted = true;
        UpdateRailSagTarget(animate: _animations);
        _root.Opacity = 0.25;
        TransparentWindow.SetMouseTransparent(Hwnd, true);
        return true;
    }

    private void CancelDragSession(Guid sessionId)
    {
        if (_dragSession.Matches(sessionId)) ResetDragState();
    }

    private void ResetDragState()
    {
        var hadState = _dragSession.IsActive || _dragCancellation is not null || _liftedSlot is not null || _isAnyCardLifted || (_clothesline && _root.Opacity < 1);
        _dragSession.Reset();
        _dragCancellation?.Dispose();
        _dragCancellation = null;
        if (_liftedSlot is { } lifted)
        {
            lifted.SetLifted(false);
            lifted.ClearPointerState();
            _liftedSlot = null;
        }
        _isAnyCardLifted = false;
        _folderGrid?.ResetDragVisuals();
        ResetScrollInertiaTracking();
        if (_destroying)
        {
            _railSagTimer?.Dispose();
            _railSagTimer = null;
            _scrollStopTimer?.Dispose();
            _scrollStopTimer = null;
            _viewportRail = null;
        }
        if (_clothesline)
        {
            _root.Opacity = 1;
            TransparentWindow.SetMouseTransparent(Hwnd, false);
            if (!_destroying)
            {
                UpdateRailSagTarget(animate: _animations && AppWindow.IsVisible && !_hiding);
                UpdateHitRegion();
            }
        }
        if (hadState && !_destroying) DrainPendingReload();
    }

    private void ShowDragFailedBanner() => ShowBanner(
        L("无法拖放：原始数据不可用，或文件已被移动或删除。请重新复制后再试。", "Cannot drag: original data is unavailable, or the file was moved or deleted. Copy again and retry."),
        Icons.Warning,
        _palette.Danger);

    /// <summary>
    /// 卡片可以拖到其他应用里：对方接收拖放就直接放进去；不接收时切到落点所在的窗口模拟 Ctrl+V。
    /// 拖拽期间面板变淡，并且整个窗口暂时不接收鼠标，否则落点在面板范围内时下层应用收不到 drop。
    /// </summary>
    private void AttachDrag(ClotheslineSlot slot)
    {
        if (slot.Card is not HistoryCard recordCard) return;
        var element = recordCard.Element;
        element.CanDrag = true;
        Guid? slotDragSessionId = null;
        element.DragStarting += async (_, args) =>
        {
            var sessionId = Guid.NewGuid();
            var prepared = false;
            var deferral = args.GetDeferral();
            try
            {
                args.AllowedOperations = DataPackageOperation.Copy;
                prepared = await PrepareDragAsync(sessionId, recordCard.Record, args.Data, slot);
                if (prepared)
                {
                    slotDragSessionId = sessionId;
                }
                else
                {
                    args.Cancel = true;
                }
            }
            finally
            {
                deferral.Complete();
            }
            if (prepared && !ActivateDragSession(sessionId, slot))
            {
                if (slotDragSessionId == sessionId) slotDragSessionId = null;
            }
        };
        element.DropCompleted += async (_, args) =>
        {
            var sessionId = slotDragSessionId;
            slotDragSessionId = null;
            if (sessionId is { } id)
            {
                await EndDragAsync(id, recordCard.Record, args.DropResult, slot, closesFolder: false);
            }
        };
    }

    private async Task FillDragDataAsync(DataPackage data, ClipboardRecord record)
    {
        data.RequestedOperation = DataPackageOperation.Copy;
        if (record.Kind == ClipboardKind.Image)
        {
            var path = _history.ImageFilePath(record);
            if (path is null || !File.Exists(path)) throw new FileNotFoundException(L("图片文件已不存在", "Image file no longer exists"), record.ImagePath);
            var file = await StorageFile.GetFileFromPathAsync(path);
            data.SetBitmap(RandomAccessStreamReference.CreateFromFile(file));
            return;
        }
        var text = record.Text ?? record.UrlString ?? record.Preview;
        data.SetText(text);
        if (record.Kind == ClipboardKind.Link && Uri.TryCreate(text, UriKind.Absolute, out var uri)) data.SetWebLink(uri);
    }

    private async Task EndDragAsync(Guid sessionId, ClipboardRecord record, DataPackageOperation result, ClotheslineSlot? slot, bool closesFolder)
    {
        if (_destroying || !_dragSession.Matches(sessionId)) return;
        var (x, y) = WindowHelper.CursorPosition();
        var cancelledByUser = _dragCancellation?.Cancelled == true;
        var origin = _dragOrigin;
        var folderHwnd = _folderGrid?.Hwnd ?? 0;
        // 窗口还不接收鼠标时取落点窗口，否则拿到的会是面板自己或收藏夹弹窗。
        var dropWindow = TransparentWindow.TopLevelWindowAt(x, y);

        _dragSession.Reset();
        _dragCancellation?.Dispose();
        _dragCancellation = null;
        if (_liftedSlot is { } lifted)
        {
            lifted.SetLifted(false);
            lifted.ClearPointerState();
        }
        if (slot is not null && !ReferenceEquals(slot, _liftedSlot))
        {
            slot.SetLifted(false);
            slot.ClearPointerState();
        }
        _liftedSlot = null;
        _isAnyCardLifted = false;
        _folderGrid?.ResetDragVisuals();
        if (closesFolder) _folderGrid?.ClosePopup(refocusParent: false);
        TransparentWindow.SetMouseTransparent(Hwnd, false);
        UpdateRailSagTarget(animate: _animations && AppWindow.IsVisible);
        UpdateHitRegion();
        _root.Opacity = 1;

        var scale = Math.Max(0.5, _root.XamlRoot?.RasterizationScale ?? 1);
        var distance = Math.Sqrt(Math.Pow(x - origin.X, 2) + Math.Pow(y - origin.Y, 2)) / scale;
        switch (ClotheslineDropPolicy.Outcome(result != DataPackageOperation.None, distance, cancelledByUser))
        {
            case ClotheslineDropOutcome.AcceptedNatively:
                ShowBanner(L("已拖放到目标应用", "Dropped into target app"), Icons.Paste, _palette.Accent);
                DrainPendingReload();
                return;
            case ClotheslineDropOutcome.Cancelled:
                ShowBanner(L("已取消拖放", "Drag canceled"), Icons.Close, _palette.TextMuted);
                DrainPendingReload();
                return;
        }

        // 目标不接收拖放：切到落点所在的窗口模拟粘贴；落点找不到窗口时用当前的粘贴目标兜底。
        var target = dropWindow != 0 && dropWindow != Hwnd && dropWindow != folderHwnd ? new WindowHandle(dropWindow) : PasteTargetWindow;
        try
        {
            if (target.IsEmpty)
            {
                await _history.CopyAsync(record);
                ShowBanner(L("已复制到剪贴板", "Copied to clipboard"), Icons.Copy, _palette.TextMuted);
                DrainPendingReload();
                return;
            }
            HideNow();
            if (await _history.PasteAsync(record, target) == PasteOutcome.CopiedOnly)
            {
                Notice?.Invoke(this, L("已复制到剪贴板，请在目标窗口手动粘贴。", "Copied to clipboard. Paste manually in the target window."));
            }
            RefreshClotheslineAfterDismiss();
        }
        catch (Exception error)
        {
            Log.Error("拖放粘贴失败", error);
            Notice?.Invoke(this, L($"粘贴失败：{error.Message}", $"Paste failed: {error.Message}"));
        }
    }
}
