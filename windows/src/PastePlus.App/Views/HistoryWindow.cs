using Microsoft.UI;
using Microsoft.UI.Input;
using Microsoft.UI.Text;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using PastePlus.App.Services;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Models;
using PastePlus.Core.Platform;
using PastePlus.Core.Presentation;
using PastePlus.Core.Search;
using PastePlus.Core.Services;
using PastePlus.Core.Settings;
using PastePlus.Core.Storage;
using PastePlus.Native.Clipboard;
using PastePlus.Native.Shell;
using PastePlus.Native.Windowing;
using Windows.Foundation;
using Windows.Graphics;
using Windows.System;
using Windows.UI;
using Windows.UI.Core;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

/// <summary>
/// 历史面板，贴在鼠标所在屏幕的底边、铺满宽度，从底部滑入。有两种形态（与 mac 版相同）：
/// 标准卡片栏——上方工具栏（回到最新、搜索、筛选、条数、设置、关闭），下方横向滚动的卡片；
/// 晾衣架——透明背景，卡片夹在横杆上，工具条收成胶囊悬浮在上方（见 HistoryWindow.Clothesline.cs）。
/// 查询、选择、键盘和粘贴两种形态共用。窗口创建后一直保留，只切换显示和隐藏，让呼出尽可能快；
/// 切换形态时由 App 重新创建窗口。
/// </summary>
public sealed partial class HistoryWindow : Window
{
    /// <summary>单页条数对齐 macOS（60 条覆盖数屏且支持向右滚动无缝翻页）。</summary>
    private const int PageSize = 60;
    /// <summary>
    /// 复用卡片的上限（对齐 macOS 80 张缩略图上限）：换筛选、清空搜索时已有卡片直接拿来用；
    /// 超过上限时丢掉最久没显示过的，隐藏超过 2 秒后统一卸载释放。
    /// </summary>
    private const int CardCacheLimit = 80;
    private const double HeaderHeight = 44;
    private const double CardStripPadding = 12;
    private static readonly TimeSpan SlideIn = TimeSpan.FromMilliseconds(160);
    private static readonly TimeSpan SlideOut = TimeSpan.FromMilliseconds(125);
    private static readonly TimeSpan BannerDuration = TimeSpan.FromSeconds(4);
    private static readonly TimeSpan ActionBannerDuration = TimeSpan.FromSeconds(6);
    private static readonly TimeSpan IdleReclaimDelay = TimeSpan.FromSeconds(2);

    private readonly HistoryService _history;
    private readonly SettingsService _settings;
    private readonly IPasteTarget _pasteTarget;
    private readonly ForegroundWatcher _foreground;
    private readonly HistoryStore _store;
    private readonly Func<byte[], Task> _copyImage;
    private readonly Func<string, Task> _writeText;
    private readonly Func<HistoryTab?>? _lastHistoryTab;
    private readonly CollectionExportService? _collectionExport;
    private readonly WindowsClipboard? _clipboard;
    private readonly Action<IReadOnlyList<ClipboardRecord>, PasteQueueOrder>? _enqueuePasteQueue;
    private readonly Func<Task>? _pasteNextFromQueue;
    private readonly Func<bool>? _hasActivePasteQueue;
    private readonly SyncController? _sync;
    private readonly EventHandler _foregroundChanged;
    private bool _trackingTarget;
    private readonly Grid _root = new();
    private readonly WindowSlide _slide;
    private readonly Debouncer _searchDelay;
    private readonly UiTimer _bannerTimer;
    private readonly UiTimer _idleReclaimTimer;
    private readonly List<IPanelCard> _items = [];
    private readonly Dictionary<Guid, HistoryCard> _cardCache = [];
    private int _loadedRecordCount;
    private long _cardStamp;
    /// <summary>当前卡片对应的查询和数据版本；两者都没变时重开面板不必重新查询、重建卡片。</summary>
    private HistoryQuery? _renderedQuery;
    private (long History, long Incoming)? _renderedVersion;
    /// <summary>把正在接收的内容插进一页页读出来的记录里。</summary>
    private HistoryTimeline _timeline = null!;
    private MenuFlyout? _activeContextMenu;
    private bool _contextMenuOpen;
    private bool _pendingReload;
    private bool _pendingKeepSelection;
    private bool _pendingPreserveScroll;
    private bool _suppressSearchChanged;
    private double? _pendingScrollOffset;
    private int _reloadGeneration;
    private TypedEventHandler<AppWindow, AppWindowClosingEventArgs>? _closing;
    private TypedEventHandler<object, Microsoft.UI.Xaml.WindowActivatedEventArgs>? _activated;
    private double _scale = 1;
    private readonly List<(HistoryTab Tab, FilterPill Pill)> _filterPills = [];
    private StackPanel _filtersHost = null!;
    private Border _deleteToolbarButton = null!;
    private Palette _palette = Palette.Paper;
    private TextBox _search = null!;
    private Border _searchPill = null!;
    private TextBlock _count = null!;
    private ScrollViewer _scroller = null!;
    private StackPanel _list = null!;
    private Grid _body = null!;
    private Border? _empty;
    private Border? _banner;
    private HistoryTab _selectedTab;
    private int _selected = -1;
    private bool _hasMore;
    private bool _loadingMore;
    private WindowHandle _target;
    private CancellationTokenSource? _query;
    private RectInt32 _frame;
    private bool _hiding;
    private bool _idleReclaimed;
    private bool _destroying;
    private readonly EventHandler _historyChanged;
    private readonly EventHandler _incomingProgressed;
    private readonly EventHandler _devicesChanged;

    internal HistoryWindow(
        HistoryService history,
        SettingsService settings,
        IPasteTarget pasteTarget,
        ForegroundWatcher foreground,
        HistoryStore store,
        Func<byte[], Task> copyImage,
        Func<string, Task> writeText,
        HistoryPanelStyle style,
        Func<HistoryTab?>? lastHistoryTab = null,
        CollectionExportService? collectionExport = null,
        WindowsClipboard? clipboard = null,
        Action<IReadOnlyList<ClipboardRecord>, PasteQueueOrder>? enqueuePasteQueue = null,
        Func<Task>? pasteNextFromQueue = null,
        Func<bool>? hasActivePasteQueue = null,
        SyncController? sync = null,
        DeviceBar? deviceBar = null)
    {
        _history = history;
        _settings = settings;
        _pasteTarget = pasteTarget;
        _foreground = foreground;
        _store = store;
        _copyImage = copyImage;
        _writeText = writeText;
        _lastHistoryTab = lastHistoryTab;
        _collectionExport = collectionExport;
        _clipboard = clipboard;
        _enqueuePasteQueue = enqueuePasteQueue;
        _pasteNextFromQueue = pasteNextFromQueue;
        _hasActivePasteQueue = hasActivePasteQueue;
        _sync = sync;
        _deviceBar = deviceBar;
        _drag = new RecordDrag(history, deviceBar, this);
        Style = style;
        _clothesline = style == HistoryPanelStyle.Clothesline;
        _selectedTab = _settings.Current.HistoryTabs.ResolveTab(_lastHistoryTab?.Invoke());
        _slide = new WindowSlide(AppWindow, DispatcherQueue);
        _searchDelay = new Debouncer(DispatcherQueue, TimeSpan.FromMilliseconds(120), () => Reload());
        _bannerTimer = new UiTimer(DispatcherQueue, BannerDuration, HideBanner);
        _idleReclaimTimer = new UiTimer(DispatcherQueue, IdleReclaimDelay, ReclaimIdleMemoryIfHidden);
        _collapseTimer = new UiTimer(DispatcherQueue, ToolbarCollapseDelay, CollapseToolbarIfIdle);
        // 晾衣架显示期间，用户点穿面板进入的应用就是粘贴目标：跟随系统的前台切换通知，不再定时轮询。
        _foregroundChanged = (_, _) => { if (_trackingTarget) RememberExternalTarget(); };
        _foreground.Changed += _foregroundChanged;

        // PreviewKeyDown 先于输入框处理按键，这样焦点在搜索框里时方向键、回车也能操作卡片。
        _root.PreviewKeyDown += OnPreviewKeyDown;
        RecordDragSource.Calm(_root, () => _drag.IsActive);
        Content = _root;
        BuildChrome();

        _historyChanged = (_, _) => DispatcherQueue.TryEnqueue(() =>
        {
            if (!_destroying && AppWindow.IsVisible && !_hiding) Reload(keepSelection: true, preserveScroll: _clothesline);
        });
        _history.Changed += _historyChanged;
        _incomingProgressed = (_, _) =>
        {
            if (!IsPanelVisible) return;
            foreach (var card in _items.OfType<IncomingCard>()) card.Refresh();
        };
        _devicesChanged = (_, _) =>
        {
            if (!IsPanelVisible) return;
            foreach (var item in _items) item.RefreshTime(DateTimeOffset.Now);
        };
        if (_sync is not null)
        {
            _sync.IncomingChanged += _historyChanged;
            _sync.IncomingProgressed += _incomingProgressed;
            _sync.DevicesChanged += _devicesChanged;
            _sync.Outgoing.Changed += OnDeliveryChanged;
        }

        ConfigureWindow();
    }

    /// <summary>面板隐藏后才需要提示的消息（例如只复制未粘贴），由 App 转成系统通知。</summary>
    public event EventHandler<string>? Notice;

    /// <summary>点击了工具栏上的“设置”。</summary>
    public event EventHandler? SettingsRequested;

    /// <summary>由 App 统一持有钉图窗口，切换历史面板形态不会关闭钉图。</summary>
    public event EventHandler<ClipboardRecord>? PinRequested;
    public event EventHandler<ClipboardRecord>? TodoRequested;
    public event EventHandler<ClipboardRecord>? QrRequested;
    public event EventHandler<ClipboardRecord>? CollageRequested;
    public event EventHandler<HistoryTab>? TabChanged;
    public event EventHandler<bool>? UtilitiesRequested;

    public HistoryPanelStyle Style { get; }

    public HistoryTab CurrentTab => _selectedTab;

    public bool IsPanelVisible => AppWindow.IsVisible && !_hiding;

    public void ApplyTabSettings()
    {
        var tabs = _settings.Current.HistoryTabs;
        var resolved = tabs.ResolveTab(_selectedTab);
        var changed = resolved != _selectedTab;
        _selectedTab = resolved;
        if (_filtersHost is not null) PopulateFilterPills();
        if (!_selectedTab.ShowsHistoryRecords())
        {
            CloseDeleteConfirmation(refocus: false);
            ExitMultiSelect(refreshCards: true);
        }
        _renderedQuery = null;
        UpdateCollapsedFilterChip();
        UpdateToolbarActionStates();
        if (changed) TabChanged?.Invoke(this, _selectedTab);
        if (AppWindow.IsVisible && !_hiding) Reload(keepSelection: true, preserveScroll: _clothesline);
    }

    /// <summary>快速操作在面板打开时沿用面板的外部粘贴目标。</summary>
    public WindowHandle QuickActionTarget => AppWindow.IsVisible ? PasteTargetWindow : _pasteTarget.CaptureForeground();

    public void ApplyPreferences()
    {
        if (AppWindow.IsVisible) PlaceOnCursorDisplay();
    }

    public void HideForQuickAction() => HideNow();

    /// <summary>真正关闭窗口（切换形态时由 App 调用）；平时的关闭操作只隐藏。</summary>
    public void Destroy()
    {
        _destroying = true;
        _history.Changed -= _historyChanged;
        if (_sync is not null)
        {
            _sync.IncomingChanged -= _historyChanged;
            _sync.IncomingProgressed -= _incomingProgressed;
            _sync.DevicesChanged -= _devicesChanged;
            _sync.Outgoing.Changed -= OnDeliveryChanged;
        }
        if (_closing is not null) AppWindow.Closing -= _closing;
        if (_activated is not null) Activated -= _activated;
        CloseActiveMenus();
        _pendingReload = false;
        _pendingKeepSelection = false;
        _pendingPreserveScroll = false;
        _query?.Cancel();
        _query?.Dispose();
        _query = null;
        _bannerTimer.Dispose();
        _idleReclaimTimer.Dispose();
        _collapseTimer.Dispose();
        _searchDelay.Dispose();
        _trackingTarget = false;
        _foreground.Changed -= _foregroundChanged;
        ResetDragState();
        _slide.Dispose();
        _folderGrid?.Destroy();
        _folderGrid = null;
        ClearPanelBackdrop(_palette, clearStoreCache: true, releaseStoreReference: true);
        ReclaimClotheslineHardwareCache();
        ClearCardCache();
        Close();
    }

    private nint Hwnd => Win32Interop.GetWindowFromWindowId(AppWindow.Id);

    private IPanelCard? SelectedItem => _selected >= 0 && _selected < _items.Count ? _items[_selected] : null;

    private ClipboardRecord? Selected => SelectedItem is HistoryCard card ? card.Record : null;

    private void ConfigureWindow()
    {
        Title = "PastePlus";
        var presenter = OverlappedPresenter.Create();
        presenter.IsResizable = false;
        presenter.IsMaximizable = false;
        presenter.IsMinimizable = false;
        presenter.IsAlwaysOnTop = true;
        // 晾衣架没有边框，背景完全透明，只让有内容的区域接收鼠标。
        presenter.SetBorderAndTitleBar(hasBorder: !_clothesline, hasTitleBar: false);
        AppWindow.SetPresenter(presenter);
        WindowChrome.HideFromSwitchers(this); // 不出现在任务栏和 Alt+Tab 里
        // 晾衣架改成纯弹出窗口：OverlappedPresenter 去边框后仍留着细边框，Windows 11 会沿整个窗口画描边和阴影。
        if (_clothesline)
        {
            FloatingWindow.Prepare(this);
        }
        else WindowHelper.SetRoundedCorners(Hwnd, _palette.PanelCorner > 0);

        // Alt+F4 等关闭操作只隐藏，不销毁窗口。
        _closing = (_, args) =>
        {
            if (_destroying) return;
            args.Cancel = true;
            Hide();
        };
        AppWindow.Closing += _closing;
        _activated = (_, args) =>
        {
            if (args.WindowActivationState == WindowActivationState.Deactivated) OnDeactivated();
        };
        Activated += _activated;
    }

    private void OnDeactivated()
    {
        if (_folderGrid?.IsOpen == true || _groupEditor is not null || _deleteDialog is not null || _toolbarMenuOpen || _contextMenuOpen || _savingAs) return;
        if (_clothesline)
        {
            // 用户点穿面板进了下层应用：它就是之后的粘贴目标。焦点切换完成后再读前台窗口。
            DispatcherQueue.TryEnqueue(RememberExternalTarget);
            // 点在面板范围内（透明区域点穿）不收起，与 mac 版一致。
            if (CursorInsideFrame()) return;
        }
        if (IsDragging || Environment.TickCount64 < _holdOpenUntil) return;
        if (_settings.Current.AutoHidePanels) Hide();
    }

    internal void ApplyTheme(Palette palette)
    {
        if (palette == _palette) return;
        var onlyOpacityChanged = palette.Style == _palette.Style
            && palette.PaletteId == _palette.PaletteId
            && palette.IsDark == _palette.IsDark;
        _palette = palette;
        _idleReclaimTimer.Stop();
        if (AppWindow.IsVisible) _idleReclaimed = false;
        _folderGrid?.ClosePopup(refocusParent: false);
        BuildChrome();
        if (AppWindow.IsVisible)
        {
            Reload(keepSelection: true);
            // 仅调表面不透明度时不抢夺设置窗口的键盘焦点。
            if (!onlyOpacityChanged) FocusInput();
        }
    }

    public void ApplyTheme(AppTheme _) => ApplyTheme(Palette.For(_settings.Current));

    public void ApplyLanguage()
    {
        _idleReclaimTimer.Stop();
        if (AppWindow.IsVisible) _idleReclaimed = false;
        _folderGrid?.ClosePopup(refocusParent: false);
        ClearCardCache();
        _renderedVersion = null;
        BuildChrome();
        if (AppWindow.IsVisible)
        {
            Reload(keepSelection: true);
            FocusInput();
        }
    }

    public void Toggle()
    {
        // 正在滑出时再按快捷键，视为重新呼出。
        if (AppWindow.IsVisible && !_hiding) Hide();
        else Show();
    }

    public void Show(HistoryTab? targetTab = null)
    {
        var started = System.Diagnostics.Stopwatch.StartNew();
        _idleReclaimTimer.Stop();
        var wasIdleReclaimed = _idleReclaimed;
        _idleReclaimed = false;
        // 先记下当前前台窗口，粘贴时要切回去。
        _target = _pasteTarget.CaptureForeground();
        _recentTarget = default;
        _searchDelay.Stop();
        ResetDragState();
        _folderGrid?.ClosePopup(refocusParent: false);
        CloseGroupEditor(refocus: false);
        CloseDeleteConfirmation(refocus: false);
        ExitMultiSelect(refreshCards: true);
        var tabs = _settings.Current.HistoryTabs;
        var previousTab = _selectedTab;
        var switchedTab = false;
        if (targetTab is { } requested && tabs.IsVisible(requested))
        {
            _selectedTab = requested;
            SetSearchTextSilently("");
            switchedTab = _selectedTab != previousTab;
        }
        else
        {
            _selectedTab = tabs.ResolveTab(_lastHistoryTab?.Invoke() ?? _selectedTab);
            switchedTab = _selectedTab != previousTab;
            if (!_clothesline || switchedTab) SetSearchTextSilently("");
        }
        SyncFilterPills();
        UpdateCollapsedFilterChip();
        UpdateToolbarActionStates();
        if (_selectedTab != previousTab) TabChanged?.Invoke(this, _selectedTab);
        HideBanner();
        _slide.Stop(); // 正在滑出时再次呼出：停下来，直接回到展开位置
        _hiding = false;
        var wasVisible = AppWindow.IsVisible;
        PlaceOnCursorDisplay();
        if (wasIdleReclaimed && _backdropStore is { } reclaimedBackdropStore && _settings.Current.PanelBackdrop.IsActive)
        {
            ApplyPanelBackdrop(_settings.Current.PanelBackdrop, reclaimedBackdropStore, _palette);
        }
        AppWindow.Show();
        Activate();
        WindowHelper.BringToForeground(Hwnd);
        if (_clothesline)
        {
            BeginPresentation();
            Log.Info($"晾衣架显示：{WindowHelper.DescribeStyle(Hwnd)}");
        }
        FocusInput();
        var keepView = _clothesline && !switchedTab && !wasIdleReclaimed;
        Reload(keepSelection: keepView, preserveScroll: keepView);
        if (!wasVisible)
        {
            _slide.Run(HiddenPosition, new PointInt32(_frame.X, _frame.Y), SlideIn);
            if (_deviceBar is not null) DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, _deviceBar.Prepare);
        }
        if (started.ElapsedMilliseconds > 100) Log.Info($"历史面板呼出耗时 {started.ElapsedMilliseconds} ms");
    }

    /// <summary>复制记录和正在接收的内容，任何一样变了都要重新列。</summary>
    private (long History, long Incoming) DataVersion => (_history.Version, _sync?.IncomingVersion ?? 0);

    /// <summary>显示的卡片正是这个查询在当前数据版本下的结果（加载更多的页也算在内）。</summary>
    private bool IsRendered(HistoryQuery query) =>
        _renderedQuery is { } rendered && _renderedVersion == DataVersion
        && _renderedCollectingGroupId == _history.CollectingGroupId
        && rendered.Text == query.Text && rendered.Filter == query.Filter
        && rendered.FavoritesOnly == query.FavoritesOnly && rendered.ExcludingFolderMembers == query.ExcludingFolderMembers;

    /// <summary>复用已显示的卡片：刷新相对时间，晾衣架重新播放入场摆动；保留视图时维持当前选中与滚动位置。</summary>
    private void ReuseRenderedCards(bool preserveView)
    {
        var gen = ++_reloadGeneration;
        var now = DateTimeOffset.Now;
        foreach (var item in _items) item.RefreshTime(now);
        if (_clothesline)
        {
            foreach (var slot in _slots)
            {
                slot.RefreshScale(_scale);
                if (now < _introUntil) slot.PlayIntro();
            }
        }
        if (preserveView)
        {
            if (_items.Count == 0)
            {
                _selected = -1;
            }
            else if (_selected < 0 || _selected >= _items.Count)
            {
                Select(0, animate: false, bringIntoView: false);
            }
            else
            {
                SetCardSelected(_selected, true);
            }
            if (_pendingScrollOffset is { } saved)
            {
                _pendingScrollOffset = null;
                ScheduleRestoreScrollOffset(saved, gen);
            }
            UpdateToolbarActionStates();
            UpdateCollapsedFilterChip();
        }
        else
        {
            _pendingScrollOffset = null;
            Select(0, animate: false);
            if (_clothesline) ResetScrollInertiaTracking();
            _scroller.ChangeView(0, null, null, disableAnimation: true);
        }
    }

    private void ScheduleRestoreScrollOffset(double offset, int generation)
    {
        if (!AppWindow.IsVisible)
        {
            _pendingScrollOffset = offset;
            return;
        }
        DispatcherQueue.TryEnqueue(() =>
        {
            if (_destroying || generation != _reloadGeneration || !AppWindow.IsVisible) return;
            if (_clothesline) ResetScrollInertiaTracking();
            _scroller.ChangeView(Math.Min(offset, _scroller.ScrollableWidth), null, null, disableAnimation: true);
        });
    }

    private void RefreshClotheslineAfterDismiss()
    {
        if (!_clothesline || _destroying || AppWindow.IsVisible || _idleReclaimed) return;
        Reload(keepSelection: true, preserveScroll: true);
    }

    /// <summary>面板隐藏满 2 秒后卸载卡片视觉子树与缓存并触发空闲内存回收；期间若重新呼出会取消。</summary>
    private void ReclaimIdleMemoryIfHidden()
    {
        if (_destroying || AppWindow.IsVisible || _hiding || _savingAs
            || _contextMenuOpen || _toolbarMenuOpen || IsDragging || _folderGrid?.IsOpen == true)
        {
            return;
        }

        _idleReclaimed = true;
        _pendingReload = false;
        _pendingKeepSelection = false;
        _pendingPreserveScroll = false;
        _pendingScrollOffset = null;
        _loadingMore = false;
        _hasMore = false;
        ++_reloadGeneration;

        _query?.Cancel();
        _query?.Dispose();
        _query = null;

        HideBanner();
        if (_empty is not null)
        {
            _body.Children.Remove(_empty);
            _empty = null;
        }
        if (_selected >= 0 && _selected < _items.Count) SetCardSelected(_selected, false);
        _items.Clear();
        _loadedRecordCount = 0;
        _slots.Clear();
        _list.Children.Clear();
        _selected = -1;
        _groups.Clear();
        _groupColorById.Clear();
        _membership = [];
        ClearCardCache();
        _renderedVersion = null;
        _renderedCollectingGroupId = null;
        _scroller.ChangeView(0, null, null, disableAnimation: true);

        FileThumbnails.Clear();
        ClearPanelBackdrop(_palette, clearStoreCache: true);
        ReclaimClotheslineHardwareCache();
        MemoryTrim.Schedule();
    }

    /// <summary>滑出后隐藏。</summary>
    public void Hide()
    {
        if (!AppWindow.IsVisible || _hiding) return;
        _pendingReload = false;
        _pendingKeepSelection = false;
        _pendingPreserveScroll = false;
        _deviceBar?.HostDidHide(this);
        ResetDragState();
        EndIntro();
        _searchDelay.Stop();
        CloseActiveMenus();
        _folderGrid?.ClosePopup(refocusParent: false);
        CloseGroupEditor(refocus: false);
        ExitMultiSelect(refreshCards: true);
        _hiding = true;
        _slide.Run(new PointInt32(_frame.X, _frame.Y), HiddenPosition, SlideOut, () =>
        {
            _hiding = false;
            _trackingTarget = false;
            AppWindow.Hide();
            if (!_destroying && !AppWindow.IsVisible)
            {
                if (_clothesline && _renderedVersion != DataVersion)
                {
                    RefreshClotheslineAfterDismiss();
                }
                _idleReclaimTimer.Restart();
            }
        });
    }

    /// <summary>粘贴前立刻隐藏，不等动画，让焦点尽快回到目标窗口。</summary>
    private void HideNow()
    {
        _pendingReload = false;
        _pendingKeepSelection = false;
        _pendingPreserveScroll = false;
        _deviceBar?.HostDidHide(this);
        ResetDragState();
        EndIntro();
        _searchDelay.Stop();
        CloseActiveMenus();
        _folderGrid?.ClosePopup(refocusParent: false);
        CloseGroupEditor(refocus: false);
        ExitMultiSelect(refreshCards: true);
        _slide.Stop();
        _hiding = false;
        _trackingTarget = false;
        var wasVisible = AppWindow.IsVisible;
        AppWindow.Hide();
        if (!_destroying && !AppWindow.IsVisible && (wasVisible || !_idleReclaimed)) _idleReclaimTimer.Restart();
    }

    private PointInt32 HiddenPosition => new(_frame.X, _settings.Current.HistoryPanelPlacement == HistoryPanelPlacement.Top
        ? _frame.Y - _frame.Height : _frame.Y + _frame.Height);

    /// <summary>
    /// 贴在鼠标所在显示器工作区的底边，宽度铺满（按缩放换算）。卡片栏的高度刚好放下顶栏和一排正方形卡片；
    /// 晾衣架取工作区高度的 30%（280–340）。
    /// </summary>
    private void PlaceOnCursorDisplay()
    {
        var (x, y) = WindowHelper.CursorPosition();
        var area = DisplayArea.GetFromPoint(new PointInt32(x, y), DisplayAreaFallback.Nearest).WorkArea;
        // 先移动到目标显示器，才能读到那块屏幕的缩放比例。
        AppWindow.Move(new PointInt32(area.X, area.Y));
        var scale = _scale = Math.Max(0.5, WindowHelper.ScaleFor(Hwnd));
        var height = (int)((_clothesline
            ? Math.Max(
                ClotheslineLayout.PanelHeight(area.Height / scale),
                ClotheslineLayout.ToolbarZoneHeight + ClotheslineHardware.CatenaryRailHeight)
            : HeaderHeight + 1 + HistoryCard.Size + 2 * CardStripPadding) * scale);
        // 系统边框会占掉一部分客户区，按实际客户区补足高度，否则卡片底边会被裁掉。
        AppWindow.Resize(new SizeInt32(area.Width, height));
        height += AppWindow.Size.Height - AppWindow.ClientSize.Height;
        _frame = new RectInt32(area.X, _settings.Current.HistoryPanelPlacement == HistoryPanelPlacement.Top
            ? area.Y : area.Y + area.Height - height, area.Width, height);
        AppWindow.MoveAndResize(_frame);
        UpdateHitRegion();
        if (_backdropStore is { } backdropStore && _settings.Current.PanelBackdrop.IsActive)
        {
            RefreshPanelBackdropViewport(_settings.Current.PanelBackdrop, backdropStore);
        }
    }

    /// <summary>卡片栏聚焦搜索框；晾衣架的工具条收着，聚焦卡片区，方向键和回车照样可用。</summary>
    private void FocusInput()
    {
        if (_clothesline) _scroller.Focus(FocusState.Programmatic);
        else _search.Focus(FocusState.Programmatic);
    }

    // ───────────── 界面 ─────────────

    /// <summary>按当前配色重建整个面板。只在创建和切换主题时调用，搜索词和筛选会保留。</summary>
    private void BuildChrome()
    {
        var text = _root.Children.Count > 0 ? _search.Text : ""; // 第一次构建时还没有搜索框
        _deviceBar?.HostDidHide(this);
        ResetDragState();
        ++_reloadGeneration;
        _pendingScrollOffset = null;
        CloseActiveMenus();
        ClearCardCache();
        _root.Children.Clear();
        _root.RowDefinitions.Clear();
        _root.RequestedTheme = _palette.ElementTheme;
        ApplySystemControlTheme(_root, _palette);
        if (_clothesline)
        {
            BuildClotheslineChrome();
            ApplyClotheslineRailSoftness(_settings.Current.ClotheslineRailSoftness);
        }
        else
        {
            BuildCardsChrome();
        }

        SetSearchTextSilently(text);
        SyncFilterPills();
        UpdateCollapsedFilterChip();
        UpdateToolbarActionStates();
        _searchFocused = false;
        _items.Clear();
        _loadedRecordCount = 0;
        _slots.Clear();
        _empty = null;
        _banner = null;
        _deleteDialog = null; // 重建时已从界面移除
        _groupEditor = null;
    }

    private void BuildCardsChrome()
    {
        ApplyWindowBackdrop(this, _root, _palette, useElevatedRoot: false, manageWindowCorners: true);
        _root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(HeaderHeight) });
        _root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1) });
        _root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        var header = BuildHeader();
        var divider = new Border { Background = Palette.Brush(_palette.Border) };
        Grid.SetRow(divider, 1);
        _body = BuildBody();
        Grid.SetRow(_body, 2);
        _root.Children.Add(header);
        _root.Children.Add(divider);
        _root.Children.Add(_body);
        if (_backdropStore is { } backdropStore && _settings.Current.PanelBackdrop.IsActive)
        {
            ApplyPanelBackdrop(_settings.Current.PanelBackdrop, backdropStore, _palette);
        }
    }

    private Grid BuildHeader()
    {
        var host = new Grid
        {
            Background = Palette.Brush(_palette.BgElevated),
            Padding = new Thickness(18, 0, 18, 0),
        };
        _standardHeader = new Grid { ColumnSpacing = 8 };
        foreach (var width in new[]
        {
            GridLength.Auto, GridLength.Auto, GridLength.Auto, new GridLength(1, GridUnitType.Star),
            GridLength.Auto, GridLength.Auto, GridLength.Auto
        })
        {
            _standardHeader.ColumnDefinitions.Add(new ColumnDefinition { Width = width });
        }

        var refresh = IconButton(_palette, Icons.BackToStart, L("回到最新记录", "Back to Latest"), ResetToLatest);
        _searchPill = BuildSearch(180);
        var filters = BuildFilters(4);
        _collectingHost = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center, Visibility = Visibility.Collapsed };
        var (countChip, count) = StatusChip(_palette, Icons.History);
        _count = count;
        var actions = BuildToolbarActions();

        var column = 0;
        foreach (var element in new FrameworkElement[] { refresh, _searchPill, filters })
        {
            element.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(element, column++);
            _standardHeader.Children.Add(element);
        }
        column = 4;
        foreach (var element in new FrameworkElement[] { _collectingHost, countChip, actions })
        {
            element.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(element, column++);
            _standardHeader.Children.Add(element);
        }

        _multiSelectHeader = BuildMultiSelectHeader(compact: false);
        _multiSelectHeader.Visibility = Visibility.Collapsed;
        _toolbarContent = new Grid { Children = { _standardHeader, _multiSelectHeader } };
        host.Children.Add(_toolbarContent);
        return host;
    }

    /// <summary>工具栏右侧按钮（卡片栏与晾衣架共用）：竖线左边作用于当前卡片，右边作用于整个面板。</summary>
    private StackPanel BuildToolbarActions()
    {
        _folderToolbarButton = IconButton(_palette, Icons.Folder, L("收藏到收藏夹（Ctrl+G 新建收藏夹）", "Add to Folder (Ctrl+G for New Folder)"), () => ShowToolbarFolderMenu(_folderToolbarButton));
        AutomationProperties.SetName(_folderToolbarButton, L("收藏到收藏夹", "Add to Folder"));
        _multiSelectToolbarButton = IconButton(_palette, Icons.MultiSelect, L("多选（Ctrl 或 Shift 点击卡片也可以）", "Multi-Select (or Ctrl/Shift-click cards)"), EnterMultiSelect);
        AutomationProperties.SetName(_multiSelectToolbarButton, L("多选", "Multi-Select"));
        _deleteToolbarButton = IconButton(_palette, Icons.Delete, L("删除当前分类的记录", "Delete Items in Current Filter"), ShowDeleteConfirmation);
        return new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 4,
            Children =
            {
                _folderToolbarButton,
                ToolbarDivider(_palette),
                _multiSelectToolbarButton,
                _deleteToolbarButton,
                IconButton(_palette, Icons.Settings, L("打开设置", "Open Settings"), OpenSettings),
                IconButton(_palette, Icons.Close, L("关闭复制面板（Esc）", "Close History Panel (Esc)"), Hide),
            },
        };
    }

    private Color TabTint(HistoryTab tab) => tab switch
    {
        HistoryTab.All => _palette.Accent,
        HistoryTab.Favorites => _palette.Warning,
        HistoryTab.Text => _palette.KindText,
        HistoryTab.Link => _palette.KindLink,
        HistoryTab.Image => _palette.KindImage,
        HistoryTab.Todos => _palette.Success,
        HistoryTab.QrCodes => _palette.QrTint,
        _ => _palette.Accent,
    };

    /// <summary>筛选胶囊：按设置的标签顺序与显隐动态生成。</summary>
    private StackPanel BuildFilters(double spacing)
    {
        _filtersHost = new StackPanel { Orientation = Orientation.Horizontal, Spacing = spacing, VerticalAlignment = VerticalAlignment.Center };
        PopulateFilterPills();
        return _filtersHost;
    }

    private void PopulateFilterPills()
    {
        _filtersHost.Children.Clear();
        _filterPills.Clear();
        var visible = _settings.Current.HistoryTabs.VisibleTabs;
        for (var i = 0; i < visible.Count; i++)
        {
            var tab = visible[i];
            var pill = new FilterPill(_palette, tab.Title(), TabTint(tab), () => SelectTab(tab, reload: true));
            ToolTipService.SetToolTip(pill.Element, L($"{tab.Title()}（Ctrl+{i + 1}）", $"{tab.Title()} (Ctrl+{i + 1})"));
            pill.SetSelected(tab == _selectedTab);
            _filterPills.Add((tab, pill));
            _filtersHost.Children.Add(pill.Element);
        }
    }

    private void SyncFilterPills()
    {
        foreach (var (tab, pill) in _filterPills)
        {
            pill.SetSelected(tab == _selectedTab);
        }
    }

    /// <summary>历史面板浮在最上层，先收起再打开设置窗口，避免挡住设置（与 mac 版一致）。</summary>
    private void OpenSettings()
    {
        Hide();
        SettingsRequested?.Invoke(this, EventArgs.Empty);
    }

    /// <summary>高 32 的胶囊搜索框：放大镜 + 无边框输入框，聚焦时描边变成强调色。</summary>
    private Border BuildSearch(double width)
    {
        var transparent = Palette.Brush(Color.FromArgb(0, 0, 0, 0));
        _search = new TextBox
        {
            PlaceholderText = L("搜索全部复制记录", "Search clipboard history"),
            AllowDrop = false, // 拖着自己的卡片经过时不要当成输入
            FontSize = 13,
            BorderThickness = new Thickness(0),
            Padding = new Thickness(0, 4, 0, 4),
            MinHeight = 0,
            VerticalAlignment = VerticalAlignment.Center,
            VerticalContentAlignment = VerticalAlignment.Center,
            SelectionHighlightColor = Palette.Brush(_palette.Accent),
        };
        // 轻量样式：去掉 WinUI 输入框自带的背景、边框和聚焦下划线，由外层胶囊负责外观。
        foreach (var state in new[] { "", "PointerOver", "Focused", "Disabled" })
        {
            _search.Resources["TextControlBackground" + state] = transparent;
            _search.Resources["TextControlBorderBrush" + state] = transparent;
            _search.Resources["TextControlForeground" + state] = Palette.Brush(_palette.TextPrimary);
            _search.Resources["TextControlPlaceholderForeground" + state] = Palette.Brush(_palette.TextMuted);
        }
        _search.Resources["TextControlButtonForeground"] = Palette.Brush(_palette.TextMuted);
        _search.TextChanged += (_, _) =>
        {
            if (!_suppressSearchChanged) _searchDelay.Restart();
        };

        var icon = Glyph(Icons.Search, 10, _palette.TextMuted);
        icon.VerticalAlignment = VerticalAlignment.Center;
        var content = new Grid { ColumnSpacing = 8 };
        content.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        content.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        Grid.SetColumn(_search, 1);
        content.Children.Add(icon);
        content.Children.Add(_search);

        var pill = new Border
        {
            Width = width,
            Height = 32,
            Padding = new Thickness(12, 0, 4, 0),
            CornerRadius = new CornerRadius(_palette.PillCorner),
            Background = Palette.Brush(_palette.BgHighlight),
            BorderBrush = Palette.Brush(_palette.Border),
            BorderThickness = new Thickness(1),
            Child = content,
        };
        _search.GotFocus += (_, _) =>
        {
            _searchFocused = true;
            pill.BorderBrush = Palette.Brush(_palette.Accent, 0.75);
            icon.Foreground = Palette.Brush(_palette.Accent);
        };
        _search.LostFocus += (_, _) =>
        {
            _searchFocused = false;
            pill.BorderBrush = Palette.Brush(_palette.Border);
            icon.Foreground = Palette.Brush(_palette.TextMuted);
            ScheduleToolbarCollapse();
        };
        pill.Tapped += (_, _) => _search.Focus(FocusState.Pointer);
        return pill;
    }

    private Grid BuildBody()
    {
        _list = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 12, Padding = new Thickness(20, CardStripPadding, 20, CardStripPadding) };
        _scroller = new ScrollViewer
        {
            Content = _list,
            HorizontalScrollMode = ScrollMode.Enabled,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden,
            VerticalScrollMode = ScrollMode.Disabled,
            VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
        };
        _scroller.ViewChanged += (_, _) => LoadMoreIfNeeded();
        ScrollHorizontallyWithWheel(_scroller);
        var body = new Grid();
        body.Children.Add(_scroller);
        return body;
    }

    /// <summary>竖向滚轮也用来横向翻卡片。</summary>
    private static void ScrollHorizontallyWithWheel(ScrollViewer scroller)
    {
        scroller.PointerWheelChanged += (_, e) =>
        {
            var delta = e.GetCurrentPoint(scroller).Properties.MouseWheelDelta;
            scroller.ChangeView(scroller.HorizontalOffset - delta, null, null, disableAnimation: false);
            e.Handled = true;
        };
    }

    /// <summary>当前筛选没有记录时的提示卡片，样式与普通卡片一致。</summary>
    private Border BuildEmptyState(bool searching)
    {
        var glyph = searching
            ? Icons.Search
            : _selectedTab switch
            {
                HistoryTab.Todos => Icons.Check,
                HistoryTab.QrCodes => Icons.Link,
                HistoryTab.Favorites => Icons.Favorite,
                _ => Icons.History,
            };
        var badge = new Border
        {
            Width = 44,
            Height = 44,
            CornerRadius = new CornerRadius(_palette.CardCorner),
            Background = Palette.Brush(_palette.SelectedFill),
            BorderBrush = Palette.Brush(_palette.Accent, 0.28),
            BorderThickness = new Thickness(0.8),
            HorizontalAlignment = HorizontalAlignment.Left,
            Child = Glyph(glyph, 20, _palette.Accent),
        };
        var titleText = searching
            ? _selectedTab switch
            {
                HistoryTab.Todos => L("没有匹配的待办", "No matching todos"),
                HistoryTab.QrCodes => L("没有匹配的二维码", "No matching QR codes"),
                _ => L("没有匹配记录", "No matching items"),
            }
            : _selectedTab switch
            {
                HistoryTab.Todos => L("还没有待办", "No todos yet"),
                HistoryTab.QrCodes => L("还没有二维码", "No QR codes yet"),
                HistoryTab.Favorites => L("还没有收藏", "No starred items yet"),
                _ => L("当前筛选没有记录", "No items in this filter"),
            };
        var detailText = searching
            ? L("清空搜索或切换内容类型再试。", "Clear your search or switch filter.")
            : _selectedTab switch
            {
                HistoryTab.Todos => L("按 Ctrl+N 或在右键菜单将文本转为待办，也可以在待办面板中新建。", "Press Ctrl+N or right-click text to convert to a todo, or create one in the Todos panel."),
                HistoryTab.QrCodes => L("在右键菜单将文本或链接生成二维码，也可以在二维码面板中创建。", "Right-click text or links to generate a QR code, or create one in the QR panel."),
                HistoryTab.Favorites => L("按 Ctrl+D 或在右键菜单收藏；「收藏到」可以放进收藏夹。", "Press Ctrl+D or right-click to star; use Add to Folder to organize."),
                _ => _clothesline
                    ? L("复制新的内容后会挂到这里。", "Newly copied items will hang here.")
                    : L("复制新的内容后会显示在这里。", "Newly copied items will appear here."),
            };
        var title = Label(titleText, 14, _palette.TextPrimary, FontWeights.SemiBold);
        var detail = Label(detailText, 11, _palette.TextMuted, FontWeights.Medium);
        var content = new StackPanel { Spacing = 10, VerticalAlignment = VerticalAlignment.Center };
        content.Children.Add(badge);
        content.Children.Add(title);
        content.Children.Add(detail);
        return new Border
        {
            Width = 360,
            // 晾衣架里挂在横杆下方卡片的位置。
            Margin = _clothesline
                ? new Thickness(ClotheslineLayout.EdgePadding, ClotheslineLayout.ToolbarZoneHeight + ClotheslineLayout.CardTop, 0, 0)
                : new Thickness(20, 12, 20, 12),
            VerticalAlignment = _clothesline ? VerticalAlignment.Top : VerticalAlignment.Stretch,
            Padding = new Thickness(14),
            HorizontalAlignment = HorizontalAlignment.Left,
            CornerRadius = new CornerRadius(_palette.CardCorner),
            Background = Palette.Brush(_palette.BgElevated),
            BorderBrush = Palette.Brush(_palette.Border),
            BorderThickness = new Thickness(1),
            Child = content,
        };
    }

    /// <summary>面板底部的提示条，4 秒后自动消失（带操作按钮时为 6 秒）。</summary>
    private void ShowBanner(string message, string glyph, Color tint, string? actionLabel = null, Action? action = null)
    {
        HideBanner();
        var badge = new Border
        {
            Width = 20,
            Height = 20,
            CornerRadius = new CornerRadius(Math.Min(6, _palette.ControlCorner)),
            Background = Palette.Brush(tint, 0.14),
            Child = Glyph(glyph, 11, tint),
        };
        var text = Label(message, 12, _palette.TextPrimary, FontWeights.SemiBold);
        text.VerticalAlignment = VerticalAlignment.Center;
        var close = new Border { Width = 20, Height = 20, Background = Palette.Brush(Color.FromArgb(0, 0, 0, 0)), Child = Glyph(Icons.Close, 9, _palette.TextMuted) };
        close.Tapped += (_, e) =>
        {
            e.Handled = true;
            HideBanner();
        };
        var content = new Grid { ColumnSpacing = 8, VerticalAlignment = VerticalAlignment.Center };
        content.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        content.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var hasAction = !string.IsNullOrWhiteSpace(actionLabel) && action is not null;
        if (hasAction) content.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        content.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        Grid.SetColumn(badge, 0);
        Grid.SetColumn(text, 1);
        content.Children.Add(badge);
        content.Children.Add(text);
        if (hasAction)
        {
            var actionButton = BuildBannerActionButton(_palette, actionLabel!, () =>
            {
                HideBanner();
                action!();
            });
            Grid.SetColumn(actionButton, 2);
            content.Children.Add(actionButton);
        }
        Grid.SetColumn(close, hasAction ? 3 : 2);
        content.Children.Add(close);
        _banner = new Border
        {
            Height = 34,
            MaxWidth = 560,
            Padding = new Thickness(8, 0, 8, 0),
            Margin = new Thickness(12, 0, 12, 12),
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Bottom,
            CornerRadius = new CornerRadius(_palette.CardCorner),
            Background = Palette.Brush(_palette.BgElevated),
            BorderBrush = Palette.Brush(_palette.Border),
            BorderThickness = new Thickness(1),
            Child = content,
        };
        _banner.SizeChanged += (_, _) => UpdateHitRegion();
        _body.Children.Add(_banner);
        _bannerTimer.Interval = hasAction ? ActionBannerDuration : BannerDuration;
        _bannerTimer.Restart();
    }

    internal static Border BuildBannerActionButton(Palette palette, string label, Action onInvoke)
    {
        var text = Label(label, 12, palette.Accent, FontWeights.SemiBold);
        text.VerticalAlignment = VerticalAlignment.Center;
        var button = new Border
        {
            Padding = new Thickness(8, 3, 8, 3),
            CornerRadius = new CornerRadius(Math.Min(6, palette.ControlCorner)),
            Background = Palette.Brush(Color.FromArgb(0, 0, 0, 0)),
            VerticalAlignment = VerticalAlignment.Center,
            Child = text,
        };
        AutomationProperties.SetName(button, label);
        var hover = false;
        var pressed = false;
        void Paint() => button.Background = pressed
            ? Palette.Brush(palette.PressedFill)
            : hover
                ? Palette.Brush(palette.SelectedFill)
                : Palette.Brush(Color.FromArgb(0, 0, 0, 0));
        button.PointerEntered += (_, _) => { hover = true; Paint(); };
        button.PointerExited += (_, _) => { hover = false; pressed = false; Paint(); };
        button.PointerPressed += (_, _) => { pressed = true; Paint(); };
        button.PointerReleased += (_, _) => { pressed = false; Paint(); };
        button.PointerCaptureLost += (_, _) => { pressed = false; Paint(); };
        button.Tapped += (_, e) =>
        {
            e.Handled = true;
            onInvoke();
        };
        return button;
    }

    private void HideBanner()
    {
        _bannerTimer.Stop();
        if (_banner is null) return;
        _body.Children.Remove(_banner);
        _banner = null;
        UpdateHitRegion();
    }

    // ───────────── 数据 ─────────────

    private HistoryQuery CurrentQuery(int offset = 0, int limit = PageSize) =>
        new(_search.Text, _selectedTab.QueryFilter(), FavoritesOnly: IsFavoritesFilter, Offset: offset, Limit: limit,
            ExcludingFolderMembers: IsFavoritesFilter && string.IsNullOrWhiteSpace(_search.Text));

    private void SetSearchTextSilently(string text)
    {
        _searchDelay.Stop();
        _suppressSearchChanged = true;
        try
        {
            _search.Text = text;
        }
        finally
        {
            _suppressSearchChanged = false;
        }
    }

    public void SelectTab(HistoryTab tab, bool reload = true, bool clearSearch = false)
    {
        if (!_settings.Current.HistoryTabs.IsVisible(tab)) return;
        _folderGrid?.ClosePopup(refocusParent: false);
        if (clearSearch) SetSearchTextSilently("");
        if (!tab.ShowsHistoryRecords())
        {
            CloseDeleteConfirmation(refocus: false);
            ExitMultiSelect(refreshCards: true);
        }
        var changed = _selectedTab != tab;
        _selectedTab = tab;
        SyncFilterPills();
        UpdateCollapsedFilterChip();
        UpdateToolbarActionStates();
        if (changed) TabChanged?.Invoke(this, _selectedTab);
        if (reload) Reload();
    }

    private void ResetToLatest()
    {
        SetSearchTextSilently("");
        SelectTab(_settings.Current.HistoryTabs.DefaultReturnTab, reload: true);
    }

    /// <summary>重新查询。搜索在后台线程执行，新的查询会取消上一次。</summary>
    private async void Reload(bool keepSelection = false, bool preserveScroll = false)
    {
        if (_destroying) return;
        if (_contextMenuOpen || _toolbarMenuOpen || IsDragging)
        {
            _pendingReload = true;
            _pendingKeepSelection |= keepSelection;
            _pendingPreserveScroll |= preserveScroll;
            return;
        }
        _pendingReload = false;
        _pendingKeepSelection = false;
        _pendingPreserveScroll = false;
        _query?.Cancel();
        if (!_selectedTab.ShowsHistoryRecords())
        {
            await ReloadUtilityTabAsync(keepSelection, preserveScroll);
            return;
        }
        var query = CurrentQuery(limit: keepSelection ? Math.Max(PageSize, _loadedRecordCount) : PageSize);
        if (IsRendered(query))
        {
            ReuseRenderedCards(preserveView: preserveScroll);
            return;
        }
        var cancellation = _query = new CancellationTokenSource();
        var token = cancellation.Token;
        // 先读版本再查询：查询期间又有变化时，版本对不上，下次还会重新查。
        var version = DataVersion;
        try
        {
            var data = await Task.Run(() => (
                Page: _history.Query(query, token),
                Groups: _history.Groups(),
                Membership: _history.GroupMembershipIndex()), token);
            if (_destroying || token.IsCancellationRequested || _idleReclaimed) return;
            if (_contextMenuOpen || _toolbarMenuOpen || IsDragging)
            {
                _pendingReload = true;
                _pendingKeepSelection |= keepSelection;
                _pendingPreserveScroll |= preserveScroll;
                return;
            }

            var page = data.Page;
            _groups.Clear();
            _groups.AddRange(data.Groups);
            _groupColorById.Clear();
            foreach (var g in _groups) _groupColorById[g.Id] = g.Group.ColorIndex;
            _membership = data.Membership;
            UpdateCollectingIndicator();
            _folderGrid?.Reload();

            var currentOffset = _pendingScrollOffset ?? _scroller.HorizontalOffset;
            var savedOffset = preserveScroll ? currentOffset : 0;
            var effectiveKeepSelection = keepSelection
                && (!_clothesline || ClotheslineReopenPolicy.ShouldKeepSelection(SelectedRank, currentOffset));
            var previous = effectiveKeepSelection ? SelectedItem?.Id : null;
            var gen = ++_reloadGeneration;
            if (_selected >= 0 && _selected < _items.Count) SetCardSelected(_selected, false);
            // 筛选刷新不重挂带合成动画的晾衣架节点；原查询重开仍走整排复用。
            if (_clothesline) ClearCardCache();
            _items.Clear();
            _loadedRecordCount = 0;
            _slots.Clear();
            _list.Children.Clear();
            _selected = -1;

            if (IsFavoritesFilter)
            {
                AppendGroups(FavoriteFolderPresentation.FilterGroups(_groups, query.Text));
            }
            _timeline = new HistoryTimeline(query, _sync?.Incoming.Select(transfer => transfer.Item) ?? []);
            AppendCards(_timeline.Append(page));
            TrimCardCache();
            _renderedQuery = query;
            _renderedVersion = version;
            _renderedCollectingGroupId = _history.CollectingGroupId;
            _hasMore = page.HasMore;
            _count.Text = IsFavoritesFilter && _groups.Count > 0
            ? L($"{_groups.Count} 个收藏夹 · {page.TotalCount} 条", $"{_groups.Count} folders · {page.TotalCount} items")
            : L($"{page.TotalCount} 条", page.TotalCount == 1 ? "1 item" : $"{page.TotalCount} items");
            if (_collapsedCount is not null) _collapsedCount.Text = _count.Text;

            if (_empty is not null) _body.Children.Remove(_empty);
            _empty = null;
            if (_items.Count == 0)
            {
                _empty = BuildEmptyState(searching: !string.IsNullOrWhiteSpace(query.Text));
                _body.Children.Insert(1, _empty);
            }
            var index = previous is null ? 0 : _items.FindIndex(c => c.Id == previous);
            Select(Math.Max(0, index), animate: false, bringIntoView: !preserveScroll || index < 0);
            if (!preserveScroll)
            {
                _pendingScrollOffset = null;
                if (_clothesline) ResetScrollInertiaTracking();
                _scroller.ChangeView(0, null, null, disableAnimation: true);
            }
            else if (_items.Count > 0 && savedOffset > 0)
            {
                ScheduleRestoreScrollOffset(savedOffset, gen);
            }
            else
            {
                _pendingScrollOffset = null;
            }
            UpdateOpenFolderCardIndicator();
            if (_isMultiSelecting) SyncMultiSelectUI();
            UpdateToolbarActionStates();
            UpdateCollapsedFilterChip();
        }
        catch (OperationCanceledException)
        {
            // 被新的查询取代
        }
        catch (Exception error)
        {
            Log.Error("查询历史失败", error);
        }
        finally
        {
            if (ReferenceEquals(_query, cancellation)) _query = null;
            cancellation.Dispose();
        }
    }

    private async Task ReloadUtilityTabAsync(bool keepSelection, bool preserveScroll)
    {
        var tab = _selectedTab;
        var searchText = _search.Text;
        var needle = SearchText.Normalize(searchText);
        var cancellation = _query = new CancellationTokenSource();
        var token = cancellation.Token;
        try
        {
            IReadOnlyList<TodoRecord>? todos = null;
            IReadOnlyList<(QrRecord Qr, string ImageFilePath, bool HasImage)>? qrCodes = null;
            if (tab == HistoryTab.Todos)
            {
                todos = await Task.Run(() => _store.Todos(), token);
            }
            else
            {
                qrCodes = await Task.Run(() =>
                {
                    var items = _store.QrCodes();
                    var result = new List<(QrRecord Qr, string ImageFilePath, bool HasImage)>(items.Count);
                    foreach (var qr in items)
                    {
                        if (needle.Length > 0 && !SearchText.Matches(needle, SearchText.Normalize(qr.Content)))
                            continue;
                        var imagePath = QrCard.ResolveImageFilePath(qr);
                        result.Add((qr, imagePath, File.Exists(imagePath)));
                    }
                    return (IReadOnlyList<(QrRecord Qr, string ImageFilePath, bool HasImage)>)result;
                }, token);
            }
            if (_destroying || token.IsCancellationRequested || _idleReclaimed || tab != _selectedTab) return;
            if (_contextMenuOpen || _toolbarMenuOpen || IsDragging)
            {
                _pendingReload = true;
                _pendingKeepSelection |= keepSelection;
                _pendingPreserveScroll |= preserveScroll;
                return;
            }

            var currentOffset = _pendingScrollOffset ?? _scroller.HorizontalOffset;
            var savedOffset = preserveScroll ? currentOffset : 0;
            var effectiveKeepSelection = keepSelection
                && (!_clothesline || ClotheslineReopenPolicy.ShouldKeepSelection(SelectedRank, currentOffset));
            var previous = effectiveKeepSelection ? SelectedItem?.Id : null;
            var gen = ++_reloadGeneration;
            if (_selected >= 0 && _selected < _items.Count) SetCardSelected(_selected, false);
            if (_clothesline) ClearCardCache();
            _renderedQuery = null;
            _items.Clear();
            _loadedRecordCount = 0;
            _slots.Clear();
            _list.Children.Clear();
            _selected = -1;
            _hasMore = false;

            var now = DateTimeOffset.Now;
            if (tab == HistoryTab.Todos)
            {
                var filtered = todos!
                    .Where(t => needle.Length == 0 || SearchText.Matches(needle, SearchText.Normalize($"{t.Title} {t.Detail}")))
                    .OrderBy(t => t.Completed)
                    .ThenBy(t => t.Due ?? DateTimeOffset.MaxValue)
                    .ThenByDescending(t => t.Created)
                    .ToList();
                foreach (var todo in filtered)
                {
                    var card = new TodoCard(todo, now, _palette, hanging: _clothesline);
                    var created = card;
                    card.Element.Tapped += (_, e) =>
                    {
                        e.Handled = true;
                        EndIntro();
                        Select(_items.IndexOf(created));
                    };
                    card.Element.DoubleTapped += async (_, e) =>
                    {
                        e.Handled = true;
                        await ActivateTodoAsync(created.Todo);
                    };
                    card.Element.ContextRequested += (_, args) => ShowCardContextMenu(created.Element, created, args);
                    _items.Add(card);
                    _list.Children.Add(_clothesline ? SlotFor(card).Element : card.Element);
                }
                var openCount = filtered.Count(t => !t.Completed);
                _count.Text = L($"{openCount} 项未完成", $"{openCount} open");
            }
            else
            {
                foreach (var (qr, imagePath, hasImage) in qrCodes!)
                {
                    var card = new QrCard(qr, imagePath, hasImage, now, _palette, hanging: _clothesline, scale: _scale);
                    var created = card;
                    card.Element.Tapped += (_, e) =>
                    {
                        e.Handled = true;
                        EndIntro();
                        Select(_items.IndexOf(created));
                    };
                    card.Element.DoubleTapped += async (_, e) =>
                    {
                        e.Handled = true;
                        await CopyQrAsync(created);
                    };
                    card.Element.ContextRequested += (_, args) => ShowCardContextMenu(created.Element, created, args);
                    _items.Add(card);
                    _list.Children.Add(_clothesline ? SlotFor(card).Element : card.Element);
                }
                _count.Text = L($"{qrCodes.Count} 个", $"{qrCodes.Count}");
            }
            if (_collapsedCount is not null) _collapsedCount.Text = _count.Text;

            if (_empty is not null) _body.Children.Remove(_empty);
            _empty = null;
            if (_items.Count == 0)
            {
                _empty = BuildEmptyState(searching: !string.IsNullOrWhiteSpace(searchText));
                _body.Children.Insert(1, _empty);
            }
            var index = previous is null ? 0 : _items.FindIndex(c => c.Id == previous);
            Select(Math.Max(0, index), animate: false, bringIntoView: !preserveScroll || index < 0);
            if (!preserveScroll)
            {
                _pendingScrollOffset = null;
                if (_clothesline) ResetScrollInertiaTracking();
                _scroller.ChangeView(0, null, null, disableAnimation: true);
            }
            else if (_items.Count > 0 && savedOffset > 0)
            {
                ScheduleRestoreScrollOffset(savedOffset, gen);
            }
            else
            {
                _pendingScrollOffset = null;
            }
            UpdateToolbarActionStates();
            UpdateCollapsedFilterChip();
        }
        catch (OperationCanceledException)
        {
            // 被新的查询取代
        }
        catch (Exception error)
        {
            Log.Error("查询待办或二维码失败", error);
        }
        finally
        {
            if (ReferenceEquals(_query, cancellation)) _query = null;
            cancellation.Dispose();
        }
    }

    private async void LoadMoreIfNeeded()
    {
        if (_destroying || _idleReclaimed || !AppWindow.IsVisible || _hiding
            || !_selectedTab.ShowsHistoryRecords() || !_hasMore || _loadingMore
            || _scroller.HorizontalOffset < _scroller.ScrollableWidth - 2 * HistoryCard.Size)
        {
            return;
        }
        _loadingMore = true;
        try
        {
            var query = CurrentQuery(offset: _loadedRecordCount);
            var page = await Task.Run(() => _history.Query(query));
            if (_destroying || _idleReclaimed || !AppWindow.IsVisible || _hiding || query != CurrentQuery(offset: _loadedRecordCount)) return;
            AppendCards(_timeline.Append(page));
            _hasMore = page.HasMore;
            UpdateToolbarActionStates();
        }
        catch (Exception error)
        {
            Log.Error("加载更多历史失败", error);
        }
        finally
        {
            _loadingMore = false;
        }
    }

    private void AppendGroups(IReadOnlyList<ClipboardGroupSummary> groups)
    {
        var now = DateTimeOffset.Now;
        foreach (var summary in groups)
        {
            var card = new GroupCard(summary, _history.ImageFilePath, now, _palette, hanging: _clothesline, scale: _scale);
            var created = card;
            card.Element.Tapped += (_, e) =>
            {
                e.Handled = true;
                EndIntro();
                if (_isMultiSelecting) return;
                Select(_items.IndexOf(created));
                if (EnsureFolderGrid().ShouldIgnoreClick(created.Id)) return;
                OpenFolder(created.Summary, created.Element);
            };
            card.Element.DoubleTapped += (_, e) =>
            {
                e.Handled = true;
                if (_isMultiSelecting) return;
                OpenFolder(created.Summary, created.Element);
            };
            card.Element.ContextRequested += (_, args) => ShowCardContextMenu(created.Element, created, args);
            _items.Add(card);
            _list.Children.Add(_clothesline ? SlotFor(card, card.Tint).Element : card.Element);
        }
    }

    private void AppendCards(IEnumerable<HistoryEntry> entries)
    {
        var now = DateTimeOffset.Now;
        foreach (var entry in entries)
        {
            if (entry.Record is not { } record)
            {
                // 找不到时是刚好传完，马上会再列一遍。
                if (_sync?.Incoming.FirstOrDefault(transfer => transfer.Item == entry.Incoming) is { } transfer) AppendIncoming(transfer, now);
                continue;
            }
            _loadedRecordCount++;
            var card = CardFor(record, now);
            card.SetGroupColors(ColorIndexesFor(record.Id));
            card.SetCheckState(_isMultiSelecting ? _multiSelectedRecords.ContainsKey(record.Id) : null);
            _items.Add(card);
            if (_clothesline)
            {
                var slot = SlotFor(card);
                slot.SetChecked(_isMultiSelecting && _multiSelectedRecords.ContainsKey(record.Id));
                _list.Children.Add(slot.Element);
            }
            else
            {
                _list.Children.Add(card.Element);
            }
        }
    }

    private void AppendIncoming(IncomingTransfer transfer, DateTimeOffset now)
    {
        var card = new IncomingCard(transfer, now, _palette, _sync, hanging: _clothesline);
        card.Element.Tapped += (_, e) =>
        {
            e.Handled = true;
            EndIntro();
            var title = transfer.Item.Title;
            ShowBanner(L($"「{title}」还没传完，传完后就能粘贴", $"\"{title}\" is still arriving. You can paste it once it's done."), Icons.Lock, _palette.TextMuted);
        };
        card.Element.ContextRequested += (_, args) => ShowCardContextMenu(card.Element, card, args);
        _items.Add(card);
        _list.Children.Add(_clothesline ? SlotFor(card).Element : card.Element);
    }

    /// <summary>同一条记录（内容、收藏、时间都没变）复用已有卡片，只刷新相对时间；否则新建。</summary>
    private HistoryCard CardFor(ClipboardRecord record, DateTimeOffset now)
    {
        if (_cardCache.TryGetValue(record.Id, out var card) && card.Record == record)
        {
            card.RefreshTime(now);
        }
        else
        {
            if (card is not null && _slotCache.Remove(record.Id, out var oldSlot)) oldSlot.Dispose();
            card = new HistoryCard(record, _history.ImageFilePath(record), now, _palette, _sync, hanging: _clothesline, scale: _scale);
            var created = card;
            card.Element.Tapped += (_, e) =>
            {
                e.Handled = true;
                EndIntro();
                HandleRecordCardClick(created, _items.IndexOf(created), IsDown(VirtualKey.Control), IsDown(VirtualKey.Shift));
            };
            card.Element.DoubleTapped += async (_, _) =>
            {
                var shift = IsDown(VirtualKey.Shift);
                if (shift) ConsumeTransientShiftMultiSelectIfMatching(created.Record.Id);
                if (!_isMultiSelecting) await PasteSelectedAsync(stripFormatting: shift);
            };
            card.Element.ContextRequested += (_, args) => ShowCardContextMenu(created.Element, created, args);
            AttachDrag(card);
            _cardCache[record.Id] = card;
        }
        card.LastUsed = ++_cardStamp;
        return card;
    }

    /// <summary>缓存超过上限时，丢掉最久没显示的卡片（当前显示的不动）。</summary>
    private void TrimCardCache()
    {
        if (_cardCache.Count <= CardCacheLimit) return;
        var shown = _items.OfType<HistoryCard>().Select(card => card.Record.Id).ToHashSet();
        foreach (var (id, _) in _cardCache.OrderBy(pair => pair.Value.LastUsed).ToList())
        {
            if (_cardCache.Count <= CardCacheLimit) break;
            if (shown.Contains(id)) continue;
            _cardCache.Remove(id);
            if (_slotCache.Remove(id, out var slot)) slot.Dispose();
        }
    }

    /// <summary>重建卡片前先释放旧格子的动画和计时器。</summary>
    private void ClearCardCache()
    {
        CloseActiveMenus();
        foreach (var slot in _slotCache.Values) slot.Dispose();
        _cardCache.Clear();
        _slotCache.Clear();
        _renderedQuery = null;
    }

    private void CloseActiveMenus()
    {
        _activeContextMenu?.Hide();
        _activeContextMenu = null;
        _contextMenuOpen = false;
        _activeToolbarMenu?.Hide();
        _activeToolbarMenu = null;
        _toolbarMenuOpen = false;
    }

    private void DrainPendingReload()
    {
        if (!_pendingReload || _contextMenuOpen || _toolbarMenuOpen || IsDragging || _destroying) return;
        var keepSelection = _pendingKeepSelection;
        var preserveScroll = _pendingPreserveScroll;
        _pendingReload = false;
        _pendingKeepSelection = false;
        _pendingPreserveScroll = false;
        DispatcherQueue.TryEnqueue(() => Reload(keepSelection, preserveScroll));
    }

    private void ShowCardContextMenu(FrameworkElement element, IPanelCard card, ContextRequestedEventArgs args)
    {
        args.Handled = true;
        if (_destroying) return;
        var index = _items.IndexOf(card);
        if (index < 0) return;
        // 多选时，在勾选的卡片上点右键可以把它们一起发走。
        var sending = _isMultiSelecting && card is HistoryCard && _multiSelectedRecords.ContainsKey(card.Id) ? DeviceMenu.Entries(_deviceBar, MultiSelectedInOrder, this, () => ExitMultiSelect()) : [];
        if (_isMultiSelecting && sending.Count == 0) return;
        if (!_isMultiSelecting && card is not IncomingCard) Select(index);

        _activeContextMenu?.Hide();
        // 晾衣架窗口只有横杆区接收鼠标、也只绘制这一块，菜单要用独立的弹出窗口，才不会被裁掉。
        var menu = new MenuFlyout { ShouldConstrainToRootBounds = false };
        if (card is HistoryCard hc)
        {
            foreach (var item in _isMultiSelecting ? sending : ContextMenuItems(hc)) menu.Items.Add(item);
        }
        else if (card is GroupCard gc)
        {
            var group = gc.Summary.Group;
            foreach (var item in BuildFolderContextMenuItems(
                group,
                _history.CollectingGroupId == group.Id,
                gc.Summary.MemberCount == 0,
                _collectionExport?.IsExporting(group.Id) == true,
                _palette,
                () => OpenFolder(gc.Summary, gc.Element),
                () => BeginEditGroup(group),
                () => ToggleCollecting(group),
                () => ExportGroup(group),
                () => _ = DeleteGroupAsync(group)))
            {
                menu.Items.Add(item);
            }
        }
        else if (card is TodoCard tc)
        {
            var todo = tc.Todo;
            menu.Items.Add(MenuItem(L("粘贴", "Paste"), Icons.Paste, () => ActivateTodoAsync(todo)));
            menu.Items.Add(MenuItem(
                todo.Completed ? L("标记为未完成", "Mark as Incomplete") : L("标记为完成", "Mark as Completed"),
                Icons.Check,
                () => ToggleTodoCompletedAsync(todo)));
            menu.Items.Add(MenuItem(L("在待办面板中查看", "Open in Todos Panel"), Icons.Grid, () =>
            {
                Hide();
                UtilitiesRequested?.Invoke(this, false);
            }));
            menu.Items.Add(new MenuFlyoutSeparator());
            var delete = MenuItem(L("删除", "Delete"), Icons.Delete, () => DeleteTodoAsync(todo));
            delete.Foreground = Palette.Brush(_palette.Danger);
            menu.Items.Add(delete);
        }
        else if (card is QrCard qc)
        {
            menu.Items.Add(MenuItem(L("复制二维码图片", "Copy QR Code Image"), Icons.Copy, () => CopyQrAsync(qc)));
            menu.Items.Add(MenuItem(L("在二维码面板中查看", "Open in QR Panel"), Icons.Grid, () =>
            {
                Hide();
                UtilitiesRequested?.Invoke(this, true);
            }));
            menu.Items.Add(new MenuFlyoutSeparator());
            var delete = MenuItem(L("删除", "Delete"), Icons.Delete, () => DeleteQrAsync(qc));
            delete.Foreground = Palette.Brush(_palette.Danger);
            menu.Items.Add(delete);
        }
        else if (card is IncomingCard incoming)
        {
            menu.Items.Add(MenuItem(L("取消接收", "Stop Receiving"), Icons.Close, () => _sync?.CancelTransfer(incoming.Transfer)));
        }
        menu.Opening += (_, _) =>
        {
            _contextMenuOpen = true;
            _activeContextMenu = menu;
        };
        menu.Closed += (_, _) =>
        {
            if (ReferenceEquals(_activeContextMenu, menu))
            {
                _contextMenuOpen = false;
                _activeContextMenu = null;
            }
            ScheduleToolbarCollapse();
            DrainPendingReload();
            DispatcherQueue.TryEnqueue(() =>
            {
                if (!_destroying && AppWindow.IsVisible && !_contextMenuOpen && !_toolbarMenuOpen
                    && _groupEditor is null && _deleteDialog is null && _folderGrid?.IsOpen != true)
                {
                    FocusInput();
                }
            });
        };
        _contextMenuOpen = true;
        _activeContextMenu = menu;
        try
        {
            menu.ShowAt(element, args.TryGetPosition(element, out var pos)
                ? new FlyoutShowOptions { Position = pos }
                : new FlyoutShowOptions());
        }
        catch (Exception error)
        {
            Log.Error("打开卡片右键菜单失败", error);
            if (ReferenceEquals(_activeContextMenu, menu))
            {
                _contextMenuOpen = false;
                _activeContextMenu = null;
            }
        }
    }

    private List<MenuFlyoutItemBase> ContextMenuItems(HistoryCard card)
    {
        var record = card.Record;
        var transforms = record.Kind is ClipboardKind.Text or ClipboardKind.Link
            ? ClipboardTextTransforms.AvailableTransforms(record)
            : [];
        List<MenuFlyoutItemBase> items =
        [
            MenuItem(L("粘贴", "Paste"), Icons.Paste, () => PasteSelectedAsync()),
        ];
        if (transforms.Contains(ClipboardTextTransformKind.StripFormatting))
        {
            items.Add(MenuItem(L("去除格式并粘贴（Shift+Enter）", "Strip Formatting & Paste (Shift+Enter)"), Icons.Edit, () => ApplyTextTransformAsync(record, ClipboardTextTransformKind.StripFormatting, pasteAfter: true)));
        }
        items.AddRange(
        [
            MenuItem(L("复制", "Copy"), Icons.Copy, () => CopySelectedAsync()),
            MenuItem((record.IsFavorite ? L("取消收藏", "Unstar") : L("收藏", "Star")) + Shortcut(_settings.Current.FavoriteHotKey), Icons.Favorite, () => ToggleSelectedFavoriteAsync()),
            BuildAddToFolderSubMenu(
                _groups, _membership, [record.Id],
                (groupId, isMember) => _ = SetMembershipForRecordsAsync([record.Id], groupId, isMember),
                () => BeginNewGroup([record.Id])),
        ]);
        if (_membership.TryGetValue(record.Id, out var memberGroups) && memberGroups.Count > 0)
        {
            var folders = memberGroups.Select(gid => _groups.FirstOrDefault(g => g.Id == gid)).OfType<ClipboardGroupSummary>().ToList();
            if (folders.Count == 1)
            {
                var target = folders[0];
                items.Add(MenuItem(L($"打开收藏夹「{target.Group.Name}」", $"Open Folder \"{target.Group.Name}\""), Icons.Grid, () => OpenFolder(target, card.Element)));
            }
            else if (folders.Count > 1)
            {
                var openSub = new MenuFlyoutSubItem { Text = L("打开收藏夹", "Open Folder"), Icon = new FontIcon { Glyph = Icons.Grid } };
                foreach (var folder in folders)
                {
                    var captured = folder;
                    openSub.Items.Add(MenuItem(captured.Group.Name, Icons.Folder, () => OpenFolder(captured, card.Element)));
                }
                items.Add(openSub);
            }
        }
        items.Add(MenuItem(L("下载", "Download"), Icons.Download, () => DownloadRecordAsync(record)));
        items.Add(MenuItem(L("另存为…", "Save As…"), Icons.Save, () => SaveRecordAsAsync(record)));
        items.Add(MenuItem(L("钉到屏幕", "Pin to Screen") + Shortcut(_settings.Current.PinHotKey), Icons.Pin, () => PinRecord(record)));
        if (record.Kind is ClipboardKind.Text or ClipboardKind.Link)
        {
            if (transforms.Count > 0)
            {
                var transformSub = new MenuFlyoutSubItem { Text = L("文本处理", "Text Actions"), Icon = new FontIcon { Glyph = Icons.Edit } };
                foreach (var kind in transforms)
                {
                    var capturedKind = kind;
                    var actionSub = new MenuFlyoutSubItem { Text = ClipboardTextTransforms.Title(capturedKind), Icon = new FontIcon { Glyph = Icons.Text } };
                    actionSub.Items.Add(MenuItem(L("复制结果", "Copy Result"), Icons.Copy, () => ApplyTextTransformAsync(record, capturedKind, pasteAfter: false)));
                    actionSub.Items.Add(MenuItem(L("直接粘贴", "Paste Result"), Icons.Paste, () => ApplyTextTransformAsync(record, capturedKind, pasteAfter: true)));
                    transformSub.Items.Add(actionSub);
                }
                items.Add(transformSub);
            }
            items.Add(MenuItem(L("转为待办", "Convert to Todo"), Icons.Check, () => TodoRequested?.Invoke(this, record)));
            items.Add(MenuItem(L("生成二维码", "Generate QR Code"), Icons.Link, () => QrRequested?.Invoke(this, record)));
        }
        if (record.Kind == ClipboardKind.Image)
        {
            items.Add(MenuItem(L("复制图中文字", "Copy Text from Image"), Icons.Ocr, () => CopyImageOcrTextAsync(record)));
            items.Add(MenuItem(L("加入拼图", "Add to Collage"), Icons.Image, () => CollageRequested?.Invoke(this, record)));
        }
        if (_clipboard is not null && record.Kind is ClipboardKind.Text or ClipboardKind.Link or ClipboardKind.Image or ClipboardKind.File)
        {
            var agents = AgentOutboundService.EnabledAgents(_settings.Current);
            if (agents.Count > 0)
            {
                var sendAiSub = new MenuFlyoutSubItem { Text = L("发送到 AI", "Send to AI"), Icon = new FontIcon { Glyph = Icons.Export } };
                foreach (var agent in agents)
                {
                    var capturedAgent = agent;
                    sendAiSub.Items.Add(MenuItem(capturedAgent.DisplayName, Icons.Paste, () => SendRecordToAgentAsync(record, capturedAgent)));
                }
                sendAiSub.Items.Add(new MenuFlyoutSeparator());
                sendAiSub.Items.Add(MenuItem(L("复制 CLI 引用 (@path)", "Copy CLI Reference (@path)"), Icons.Copy, () => CopyRecordCliReferenceAsync(record)));
                items.Add(sendAiSub);
            }
        }
        foreach (var item in DeviceMenu.Entries(_deviceBar, [record], this)) items.Add(item);
        if (record.Kind == ClipboardKind.Link && Uri.TryCreate(record.UrlString, UriKind.Absolute, out var link) && link.Scheme is "http" or "https")
            items.Add(MenuItem(L("打开链接", "Open Link"), Icons.Globe, async () => await Windows.System.Launcher.LaunchUriAsync(link)));
        items.Add(new MenuFlyoutSeparator());
        var delete = MenuItem(L("删除", "Delete"), Icons.Delete, () => DeleteSelectedAsync());
        delete.Foreground = Palette.Brush(_palette.Danger);
        items.Add(delete);
        return items;
    }

    /// <summary>菜单项后面的快捷键提示，例如“（Ctrl+D）”；没设置时不写。</summary>
    private static string Shortcut(HotKey hotKey) => hotKey.IsAssigned ? L($"（{hotKey}）", $" ({hotKey})") : "";

    private static MenuFlyoutItem MenuItem(string text, string glyph, Action action)
    {
        var item = new MenuFlyoutItem { Text = text, Icon = new FontIcon { Glyph = glyph } };
        item.Click += (_, _) => action();
        return item;
    }

    private static MenuFlyoutItem MenuItem(string text, string glyph, Func<Task> action)
    {
        var item = new MenuFlyoutItem { Text = text, Icon = new FontIcon { Glyph = glyph } };
        item.Click += async (_, _) =>
        {
            try { await action(); }
            catch (Exception error) { Log.Error($"执行菜单操作「{text}」失败", error); }
        };
        return item;
    }

    /// <summary>选中的是第几张能用的卡片。还没传完的选不中，不算在内。</summary>
    private int SelectedRank => _selected - _items.Take(_selected).Count(card => card is IncomingCard);

    /// <summary>离 <paramref name="index"/> 最近的一张能用的卡片，先顺着移动的方向找；一张也没有时返回 -1。</summary>
    private int Selectable(int index)
    {
        if (_items.Count == 0) return -1;
        index = Math.Clamp(index, 0, _items.Count - 1);
        var step = index < _selected ? -1 : 1;
        for (var next = index; next >= 0 && next < _items.Count; next += step) if (_items[next] is not IncomingCard) return next;
        for (var next = index; next >= 0 && next < _items.Count; next -= step) if (_items[next] is not IncomingCard) return next;
        return -1;
    }

    private void Select(int index, bool animate = true, bool bringIntoView = true)
    {
        index = Selectable(index);
        if (_selected >= 0 && _selected < _items.Count) SetCardSelected(_selected, false);
        _selected = index;
        if (index < 0)
        {
            UpdateToolbarActionStates();
            return;
        }
        SetCardSelected(_selected, true);
        if (bringIntoView)
        {
            FrameworkElement element = _clothesline ? _slots[_selected].Element : _items[_selected].Element;
            element.StartBringIntoView(new BringIntoViewOptions { AnimationDesired = animate, HorizontalAlignmentRatio = 0.5 });
        }
        UpdateToolbarActionStates();
    }

    private void SetCardSelected(int index, bool selected)
    {
        if (_clothesline) _slots[index].SetSelected(selected);
        else _items[index].SetSelected(selected);
    }

    // ───────────── 键盘 ─────────────

    private async void OnPreviewKeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (_deleteDialog is { } dialog)
        {
            if (dialog.HandleKey(e.Key)) e.Handled = true;
            return;
        }
        if (_groupEditor is { } editor)
        {
            if (editor.HandleKey(e.Key)) e.Handled = true;
            return;
        }
        if (_contextMenuOpen || _toolbarMenuOpen)
        {
            if (e.Key == VirtualKey.Escape)
            {
                _activeContextMenu?.Hide();
                _activeToolbarMenu?.Hide();
                e.Handled = true;
            }
            return;
        }
        var ctrl = IsDown(VirtualKey.Control);
        var shift = IsDown(VirtualKey.Shift);
        var noSelectionInSearch = _search.SelectionLength == 0;
        // 面板内快捷键按设置里的组合键（mac pin / copy / favorite）；单独的按键在搜索框里打字时不触发。
        var code = (uint)e.Key;
        var modifiers = (ctrl ? HotKey.ModControl : 0) | (IsDown(VirtualKey.Menu) ? HotKey.ModAlt : 0) | (shift ? HotKey.ModShift : 0)
            | (IsDown(VirtualKey.LeftWindows) || IsDown(VirtualKey.RightWindows) ? HotKey.ModWin : 0);
        var typing = modifiers == 0 && _search.FocusState != FocusState.Unfocused;
        var settings = _settings.Current;
        if (!typing && settings.FavoriteHotKey.Matches(code, modifiers)) { e.Handled = true; await ToggleSelectedFavoriteAsync(); return; }
        if (!typing && settings.PinHotKey.Matches(code, modifiers)) { e.Handled = true; PinSelected(); return; }
        if (!typing && noSelectionInSearch && settings.CopyHotKey.Matches(code, modifiers)) { e.Handled = true; await CopySelectedAsync(); return; }
        switch (e.Key)
        {
            case VirtualKey.Right or VirtualKey.Down:
                Select(_selected + 1);
                break;
            case VirtualKey.Left or VirtualKey.Up:
                Select(_selected - 1);
                break;
            case VirtualKey.Enter:
                e.Handled = true;
                if (_isMultiSelecting) return;
                if (SelectedItem is GroupCard gc) OpenFolder(gc.Summary, gc.Element);
                else if (SelectedItem is TodoCard tc) await ActivateTodoAsync(tc.Todo);
                else if (SelectedItem is QrCard qc) await CopyQrAsync(qc);
                else await PasteSelectedAsync(stripFormatting: shift);
                return;
            case VirtualKey.Space when !typing:
                if (_isMultiSelecting && SelectedItem is HistoryCard hc)
                {
                    ToggleChecked(hc.Record);
                    SyncMultiSelectUI();
                    e.Handled = true;
                }
                else if (SelectedItem is GroupCard)
                {
                    ToggleSelectedFolder();
                    e.Handled = true;
                }
                return;
            case VirtualKey.Escape:
                if (IsDragging || DragStarter.TakesEscape) break;
                if (_folderGrid?.IsOpen == true) _folderGrid.ClosePopup();
                else if (_isMultiSelecting) ExitMultiSelect();
                else if (_search.Text.Length > 0)
                {
                    SetSearchTextSilently("");
                    Reload();
                    ScheduleToolbarCollapse();
                }
                else Hide();
                break;
            case VirtualKey.Tab:
                SelectTab(_settings.Current.HistoryTabs.AdvanceTab(_selectedTab, shift ? -1 : 1), reload: true);
                break;
            case VirtualKey.F when ctrl:
                ExpandToolbar();
                _search.Focus(FocusState.Keyboard);
                _search.SelectAll();
                break;
            case VirtualKey.G when ctrl:
                BeginNewGroupFromSelection();
                break;
            case >= VirtualKey.Number1 and <= VirtualKey.Number7 when ctrl:
                if (_settings.Current.HistoryTabs.TabAtShortcutNumber((int)(e.Key - VirtualKey.Number1) + 1) is { } shortcutTab)
                {
                    SelectTab(shortcutTab, reload: true);
                }
                break;
            case VirtualKey.N when ctrl:
                if (Selected is { Kind: ClipboardKind.Text or ClipboardKind.Link } todoRecord) TodoRequested?.Invoke(this, todoRecord);
                break;
            case VirtualKey.Delete when shift && noSelectionInSearch:
            case VirtualKey.Back when ctrl && _search.Text.Length == 0:
                if (_isMultiSelecting) await DeleteMultiSelectionAsync();
                else await DeleteSelectedAsync();
                break;
            default:
                return;
        }
        e.Handled = true;
    }

    // ───────────── 操作 ─────────────

    private async Task PasteSelectedAsync(bool stripFormatting = false)
    {
        if (Selected is not { } record) return;
        await PasteRecordOrStripAsync(record, stripFormatting);
    }

    private async Task PasteRecordOrStripAsync(ClipboardRecord record, bool stripFormatting)
    {
        if (stripFormatting && ClipboardTextTransforms.HasStrippableFormatting(record))
        {
            await ApplyTextTransformAsync(record, ClipboardTextTransformKind.StripFormatting, pasteAfter: true);
            return;
        }
        HideNow();
        try
        {
            if (await _history.PasteAsync(record, PasteTargetWindow) == PasteOutcome.CopiedOnly)
            {
                Notice?.Invoke(this, L("已复制到剪贴板，请在目标窗口手动粘贴。", "Copied to clipboard. Paste manually in the target window."));
            }
            RefreshClotheslineAfterDismiss();
        }
        catch (Exception error)
        {
            Log.Error("粘贴失败", error);
            Notice?.Invoke(this, L($"粘贴失败：{error.Message}", $"Paste failed: {error.Message}"));
        }
    }

    private async Task CopySelectedAsync()
    {
        if (Selected is not { } record) return;
        try
        {
            await _history.CopyAsync(record);
            Hide();
        }
        catch (Exception error)
        {
            Log.Error("复制失败", error);
            if (!_destroying) ShowBanner(L($"复制失败：{error.Message}", $"Copy failed: {error.Message}"), Icons.Warning, _palette.Danger);
        }
    }

    private async Task ActivateTodoAsync(TodoRecord todo)
    {
        var text = string.IsNullOrWhiteSpace(todo.Detail) ? todo.Title : $"{todo.Title}\n{todo.Detail.Trim()}";
        HideNow();
        try
        {
            await _writeText(text);
            var target = PasteTargetWindow;
            var outcome = target.IsEmpty ? PasteOutcome.CopiedOnly : await _pasteTarget.PasteIntoAsync(target);
            if (outcome == PasteOutcome.CopiedOnly)
            {
                Notice?.Invoke(this, L("已复制到剪贴板，请在目标窗口手动粘贴。", "Copied to clipboard. Paste manually in the target window."));
            }
        }
        catch (Exception error)
        {
            Log.Error("粘贴待办失败", error);
            Notice?.Invoke(this, L($"粘贴失败：{error.Message}", $"Paste failed: {error.Message}"));
        }
    }

    private async Task ToggleTodoCompletedAsync(TodoRecord todo)
    {
        try
        {
            await Task.Run(() => _store.SaveTodo(todo with { Completed = !todo.Completed }));
            if (_destroying) return;
            ShowBanner(
                todo.Completed ? L("已标记为未完成", "Marked as incomplete") : L("已标记为完成", "Marked as completed"),
                Icons.Check,
                _palette.Success);
            Reload(keepSelection: true, preserveScroll: _clothesline);
        }
        catch (Exception error)
        {
            Log.Error("更新待办状态失败", error);
            if (!_destroying) ShowBanner(L("无法保存待办，请检查磁盘空间和文件权限。", "Could not save todo. Check disk space and permissions."), Icons.Warning, _palette.Danger);
        }
    }

    private async Task DeleteTodoAsync(TodoRecord todo)
    {
        try
        {
            await Task.Run(() => _store.DeleteUtility(todo.Id, qr: false));
            if (_destroying) return;
            ShowBanner(L("待办已删除", "Todo deleted"), Icons.Delete, _palette.Danger);
            Reload(keepSelection: true, preserveScroll: _clothesline);
        }
        catch (Exception error)
        {
            Log.Error("删除待办失败", error);
            if (!_destroying) ShowBanner(L("无法删除待办，请检查磁盘空间和文件权限。", "Could not delete todo. Check disk space and permissions."), Icons.Warning, _palette.Danger);
        }
    }

    private async Task CopyQrAsync(QrCard card)
    {
        try
        {
            if (!File.Exists(card.ImageFilePath)) throw new FileNotFoundException(L("二维码图片不存在", "QR code image not found"), card.ImageFilePath);
            var bytes = await File.ReadAllBytesAsync(card.ImageFilePath);
            await _copyImage(bytes);
            Hide();
        }
        catch (Exception error)
        {
            Log.Error("复制二维码失败", error);
            if (!_destroying) ShowBanner(L("无法读取二维码图片", "Unable to read QR code image"), Icons.Warning, _palette.Danger);
        }
    }

    private async Task DeleteQrAsync(QrCard card)
    {
        try
        {
            await Task.Run(() =>
            {
                _store.DeleteUtility(card.Qr.Id, qr: true);
                try { if (File.Exists(card.ImageFilePath)) File.Delete(card.ImageFilePath); }
                catch { /* 忽略图片文件清理失败 */ }
            });
            if (_destroying) return;
            ShowBanner(L("二维码已删除", "QR code deleted"), Icons.Delete, _palette.Danger);
            Reload(keepSelection: true, preserveScroll: _clothesline);
        }
        catch (Exception error)
        {
            Log.Error("删除二维码失败", error);
            if (!_destroying) ShowBanner(L("无法删除二维码，请检查磁盘空间和文件权限。", "Could not delete QR code. Check disk space and permissions."), Icons.Warning, _palette.Danger);
        }
    }

    private async Task DeleteSelectedAsync()
    {
        if (SelectedItem is TodoCard tc)
        {
            await DeleteTodoAsync(tc.Todo);
            return;
        }
        if (SelectedItem is QrCard qc)
        {
            await DeleteQrAsync(qc);
            return;
        }
        if (Selected is not { } record) return;
        try
        {
            await Task.Run(() => _history.Delete(record));
            if (_destroying) return;
            ShowBanner(L("复制记录已删除", "Item deleted"), Icons.Delete, _palette.Danger);
        }
        catch (Exception error)
        {
            Log.Error("删除记录失败", error);
            if (!_destroying) ShowBanner(L("删除失败，请检查磁盘空间和文件权限。", "Delete failed. Check disk space and permissions."), Icons.Warning, _palette.Danger);
        }
    }

    private static bool IsDown(VirtualKey key) =>
        InputKeyboardSource.GetKeyStateForCurrentThread(key).HasFlag(CoreVirtualKeyStates.Down);
}
