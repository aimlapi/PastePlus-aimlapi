using Microsoft.UI;
using Microsoft.UI.Input;
using Microsoft.UI.Text;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;
using PastePlus.App.Services;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Models;
using PastePlus.Core.Presentation;
using PastePlus.Core.Services;
using PastePlus.Core.Settings;
using PastePlus.Native.Shell;
using PastePlus.Native.Windowing;
using Windows.ApplicationModel.DataTransfer;
using Windows.Foundation;
using Windows.Graphics;
using Windows.System;
using Windows.UI;
using Windows.UI.Core;
using static PastePlus.App.Views.PanelControls;
using M = PastePlus.Core.Presentation.FavoriteFolderPresentation.FolderGridMetrics;

namespace PastePlus.App.Views;

/// <summary>
/// 收藏夹网格弹出窗口（对应 mac 版 FolderGridPopover + FolderGridState）。
/// 用无边框置顶独立窗口而非 WinUI Flyout：WinUI Flyout 会被固定高度面板或晾衣架区域裁掉，
/// 且内部打开右键 MenuFlyout 容易关闭外层 Flyout。窗口创建后复用，隐藏不销毁。
/// </summary>
internal sealed class FolderGridWindow : Window
{
    private readonly HistoryService _history;
    private readonly SettingsService _settings;
    private readonly nint _parentHwnd;
    private readonly CollectionExportService? _collectionExport;
    private readonly Grid _root = new();
    private readonly List<Border> _tiles = [];
    private readonly List<ClipboardRecord> _members = [];

    private Palette _palette = Palette.Paper;
    private ClipboardGroupSummary? _summary;
    private IReadOnlyList<ClipboardGroupSummary> _groups = [];
    private IReadOnlyDictionary<Guid, List<Guid>> _membership = new Dictionary<Guid, List<Guid>>();
    private RectInt32 _anchorRect;
    private FavoriteFolderPresentation.FolderGridPlacement _placement;
    private double _scale = 1;
    private Guid? _openFolderId;
    private Guid? _dismissedFolderId;
    private DateTimeOffset _dismissedAt;
    private int _selectedIndex;
    private int _loadGeneration;
    private bool _isLoaded;
    private MenuFlyout? _activeMenu;
    private bool _menuOpen;
    private bool _pendingReload;
    private bool _pendingRender;
    private bool _savingAs;
    private bool _destroying;
    private Guid? _activeDragSessionId;
    private Border? _liftedTile;
    private readonly TypedEventHandler<AppWindow, AppWindowClosingEventArgs> _closing;
    private readonly TypedEventHandler<object, Microsoft.UI.Xaml.WindowActivatedEventArgs> _activated;

    private ScrollViewer? _scroller;

    public FolderGridWindow(
        HistoryService history,
        SettingsService settings,
        nint parentHwnd,
        CollectionExportService? collectionExport = null)
    {
        _history = history;
        _settings = settings;
        _parentHwnd = parentHwnd;
        _collectionExport = collectionExport;
        if (_collectionExport is not null)
        {
            _collectionExport.ExportingStateChanged += OnExportingStateChanged;
        }
        Title = L("PastePlus 收藏夹", "PastePlus Folder");
        Content = _root;
        _root.PreviewKeyDown += OnPreviewKeyDown;

        var presenter = OverlappedPresenter.Create();
        presenter.SetBorderAndTitleBar(false, false);
        presenter.IsResizable = false;
        presenter.IsMaximizable = false;
        presenter.IsMinimizable = false;
        presenter.IsAlwaysOnTop = true;
        AppWindow.SetPresenter(presenter);
        WindowChrome.HideFromSwitchers(this);
        WindowHelper.UseRoundedCorners(Hwnd);

        _closing = (_, args) =>
        {
            if (_destroying) return;
            args.Cancel = true;
            ClosePopup(refocusParent: false);
        };
        AppWindow.Closing += _closing;
        _activated = (_, args) =>
        {
            if (args.WindowActivationState == WindowActivationState.Deactivated)
            {
                OnDeactivated();
            }
        };
        Activated += _activated;
    }

    public bool IsOpen => _openFolderId is not null && AppWindow.IsVisible;
    public Guid? OpenFolderId => _openFolderId;
    public bool IsDragging => _activeDragSessionId.HasValue;

    public Func<ClipboardRecord, bool, Task>? PasteRequested;
    public Func<ClipboardRecord, Task>? CopyRequested;
    public Func<Guid, ClipboardRecord, FrameworkElement, DragStartingEventArgs, Task<bool>>? DragPreparing;
    public Func<Guid, bool>? DragActivated;
    public Action<Guid>? DragCancelled;
    public Func<Guid, DataPackageOperation, Task>? DragEnded;
    /// <summary>右键菜单里的「发送到设备」。</summary>
    public Func<ClipboardRecord, IReadOnlyList<MenuFlyoutItemBase>>? DeviceEntries;
    public Action<ClipboardRecord>? PinRequested;
    public Action<ClipboardRecord>? TodoRequested;
    public Action<ClipboardRecord>? QrRequested;
    public Action<ClipboardRecord>? CollageRequested;
    public Action<ClipboardGroup>? EditRequested;
    public Action<IReadOnlyList<Guid>>? NewFolderRequested;
    public Action<string, string, Color, string?, Action?>? BannerRequested;
    public Action<string>? NoticeRequested;
    public Action<bool>? OpenChanged;
    public Action? OutsideDeactivated;

    internal nint Hwnd => Win32Interop.GetWindowFromWindowId(AppWindow.Id);

    /// <summary>点卡片关闭气泡时，外部失焦会先关闭气泡，0.4 秒内同卡片点击不再重新打开。</summary>
    public bool ShouldIgnoreClick(Guid folderId) =>
        _openFolderId == folderId ||
        (_dismissedFolderId == folderId && DateTimeOffset.UtcNow - _dismissedAt < TimeSpan.FromMilliseconds(400));

    public void Open(
        ClipboardGroupSummary summary,
        RectInt32 anchorRect,
        FavoriteFolderPresentation.FolderGridPlacement placement,
        Palette palette,
        IReadOnlyList<ClipboardGroupSummary> groups,
        IReadOnlyDictionary<Guid, List<Guid>> membership)
    {
        _pendingReload = false;
        _pendingRender = false;
        ResetDragVisuals();
        _summary = summary;
        _openFolderId = summary.Id;
        _dismissedFolderId = null;
        _anchorRect = anchorRect;
        _placement = placement;
        _palette = palette;
        _groups = groups;
        _membership = membership;
        _selectedIndex = 0;
        _isLoaded = false;
        _members.Clear();

        PositionForCount(summary.MemberCount);
        Render();
        AppWindow.Show();
        Activate();
        WindowHelper.BringToForeground(Hwnd);
        OpenChanged?.Invoke(true);
        LoadMembersAsync(summary.Id);
    }

    public void Reload()
    {
        if (_destroying || _openFolderId is not { } id || !AppWindow.IsVisible) return;
        if (_menuOpen || _activeDragSessionId.HasValue)
        {
            _pendingReload = true;
            return;
        }
        _pendingReload = false;
        LoadMembersAsync(id);
    }

    public void ClosePopup(bool refocusParent = true)
    {
        CloseActiveMenu();
        _pendingReload = false;
        _pendingRender = false;
        if (_openFolderId is null && !AppWindow.IsVisible)
        {
            ResetDragVisuals();
            return;
        }
        _dismissedFolderId = _openFolderId;
        _dismissedAt = DateTimeOffset.UtcNow;
        _openFolderId = null;
        _summary = null;
        _members.Clear();
        _tiles.Clear();
        _root.Children.Clear();
        _scroller = null;
        ResetDragVisuals();
        AppWindow.Hide();
        OpenChanged?.Invoke(false);
        if (refocusParent && _parentHwnd != 0)
        {
            WindowHelper.BringToForeground(_parentHwnd);
        }
    }

    public void Destroy()
    {
        _destroying = true;
        if (_collectionExport is not null)
        {
            _collectionExport.ExportingStateChanged -= OnExportingStateChanged;
        }
        AppWindow.Closing -= _closing;
        Activated -= _activated;
        CloseActiveMenu();
        _pendingReload = false;
        _pendingRender = false;
        _openFolderId = null;
        ResetDragVisuals();
        Close();
    }

    public void ResetDragVisuals()
    {
        _activeDragSessionId = null;
        if (_liftedTile is not null)
        {
            _liftedTile.Opacity = 1;
            _liftedTile = null;
        }
        TransparentWindow.SetMouseTransparent(Hwnd, false);
        DrainPendingUpdates();
    }

    private void DrainPendingUpdates()
    {
        if (_menuOpen || _activeDragSessionId.HasValue || _destroying || !IsOpen) return;
        if (_pendingReload)
        {
            _pendingReload = false;
            _pendingRender = false;
            DispatcherQueue.TryEnqueue(Reload);
        }
        else if (_pendingRender)
        {
            _pendingRender = false;
            DispatcherQueue.TryEnqueue(Render);
        }
    }

    private void CloseActiveMenu()
    {
        _activeMenu?.Hide();
        _activeMenu = null;
        _menuOpen = false;
    }

    private void OnDeactivated()
    {
        if (_destroying || !IsOpen || _menuOpen || _savingAs || _activeDragSessionId.HasValue) return;
        DispatcherQueue.TryEnqueue(() =>
        {
            if (_destroying || !IsOpen || _menuOpen || _savingAs || _activeDragSessionId.HasValue) return;
            var fg = WindowHelper.ForegroundWindow();
            if (fg == Hwnd) return;
            if (fg == _parentHwnd)
            {
                ClosePopup(refocusParent: false);
                return;
            }
            ClosePopup(refocusParent: false);
            OutsideDeactivated?.Invoke();
        });
    }

    private async void LoadMembersAsync(Guid folderId)
    {
        var gen = ++_loadGeneration;
        try
        {
            var result = await Task.Run(() => (
                Groups: _history.Groups(),
                Membership: _history.GroupMembershipIndex(),
                Members: _history.GroupMembers(folderId)));
            if (_destroying || gen != _loadGeneration || _openFolderId != folderId) return;
            if (_menuOpen || _activeDragSessionId.HasValue)
            {
                _pendingReload = true;
                return;
            }

            _groups = result.Groups;
            _membership = result.Membership;
            var updated = _groups.FirstOrDefault(g => g.Id == folderId);
            if (updated is null)
            {
                ClosePopup(refocusParent: true);
                return;
            }
            _summary = updated;
            _members.Clear();
            _members.AddRange(result.Members);
            _isLoaded = true;
            _selectedIndex = _members.Count == 0 ? 0 : Math.Clamp(_selectedIndex, 0, _members.Count - 1);

            PositionForCount(_members.Count);
            Render();
        }
        catch (Exception error)
        {
            Log.Error("加载收藏夹成员失败", error);
        }
    }

    private void PositionForCount(int memberCount)
    {
        var (dipW, dipH) = M.ContentSize(memberCount);
        var center = new PointInt32(_anchorRect.X + _anchorRect.Width / 2, _anchorRect.Y + _anchorRect.Height / 2);
        var area = DisplayArea.GetFromPoint(center, DisplayAreaFallback.Nearest).WorkArea;
        if (!AppWindow.IsVisible) AppWindow.Move(new PointInt32(area.X, area.Y));
        _scale = Math.Max(0.5, WindowHelper.ScaleFor(Hwnd));
        var popupW = (int)Math.Ceiling(dipW * _scale);
        var popupH = (int)Math.Ceiling(dipH * _scale);
        var (x, y, w, h) = FavoriteFolderPresentation.GridAnchorFrame(
            _placement, _anchorRect.X, _anchorRect.Y, _anchorRect.Width, _anchorRect.Height,
            popupW, popupH, area.X, area.Y, area.Width, area.Height, _scale);
        AppWindow.MoveAndResize(new RectInt32(x, y, w, h));
    }

    private void Render()
    {
        if (_summary is null || _destroying) return;
        if (_menuOpen || _activeDragSessionId.HasValue)
        {
            _pendingRender = true;
            return;
        }
        _pendingRender = false;
        _root.Children.Clear();
        _root.RowDefinitions.Clear();
        _root.RequestedTheme = _palette.ElementTheme;
        ApplyWindowBackdrop(this, _root, _palette, useElevatedRoot: true, manageWindowCorners: true);
        ApplySystemControlTheme(_root, _palette);

        var group = _summary.Group;
        var tint = Palette.GroupColor(group.ColorIndex);
        var count = _isLoaded ? _members.Count : _summary.MemberCount;
        var cols = M.Columns(count);

        var container = new Border
        {
            Background = _palette.UsesWindowAcrylic ? Palette.Brush(Color.FromArgb(0, 0, 0, 0)) : Palette.Brush(_palette.BgElevated),
            BorderBrush = Palette.CardBorderBrush(_palette, selected: false, hover: false),
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(_palette.CardCorner),
            Padding = new Thickness(M.Padding),
        };

        var stack = new Grid { RowSpacing = M.HeaderSpacing };
        stack.RowDefinitions.Add(new RowDefinition { Height = new GridLength(M.HeaderHeight) });
        stack.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        // 顶部标题栏
        var header = new Grid { ColumnSpacing = 8, Padding = new Thickness(M.GridInset, 0, M.GridInset, 0) };
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var dot = new Ellipse { Width = 10, Height = 10, Fill = Palette.Brush(tint), VerticalAlignment = VerticalAlignment.Center };
        var title = Label(group.Name, 13, _palette.TextPrimary, FontWeights.SemiBold);
        title.MaxWidth = 180;
        title.VerticalAlignment = VerticalAlignment.Center;
        var countLabel = Label(L($"{count} 条", count == 1 ? "1 item" : $"{count} items"), 11, _palette.TextMuted, FontWeights.Medium);
        countLabel.VerticalAlignment = VerticalAlignment.Center;

        var isCollecting = _history.CollectingGroupId == group.id_safe();
        var collectBtn = SmallHeaderIcon(
            isCollecting ? Icons.Stop : Icons.Download,
            isCollecting ? L("停止收集", "Stop Collecting") : L("开始收集：之后复制的内容自动放进来", "Start Collecting: auto-add newly copied items"),
            isCollecting ? tint : _palette.TextMuted,
            () => ToggleCollecting(group));
        var isExporting = _collectionExport?.IsExporting(group.Id) == true;
        FrameworkElement exportBtn;
        if (isExporting)
        {
            exportBtn = new Border
            {
                Width = 24,
                Height = 24,
                Child = new ProgressRing
                {
                    IsActive = true,
                    Width = 12,
                    Height = 12,
                    HorizontalAlignment = HorizontalAlignment.Center,
                    VerticalAlignment = VerticalAlignment.Center,
                },
            };
            ToolTipService.SetToolTip(exportBtn, L("正在后台导出…", "Exporting in background…"));
        }
        else
        {
            var canExport = count > 0 && _collectionExport is not null;
            var iconBtn = SmallHeaderIcon(
                Icons.Export,
                L("导出为 Markdown", "Export as Markdown"),
                canExport ? _palette.TextMuted : _palette.TextDim,
                () => ExportGroup(group));
            if (!canExport)
            {
                iconBtn.IsHitTestVisible = false;
                iconBtn.Opacity = 0.5;
            }
            exportBtn = iconBtn;
        }
        var editBtn = SmallHeaderIcon(Icons.Edit, L("重命名和颜色", "Rename & Color"), _palette.TextMuted, () =>
        {
            ClosePopup(refocusParent: false);
            EditRequested?.Invoke(group);
        });
        var closeBtn = SmallHeaderIcon(Icons.Close, L("关闭（Esc）", "Close (Esc)"), _palette.TextMuted, () => ClosePopup());

        var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, VerticalAlignment = VerticalAlignment.Center };
        actions.Children.Add(collectBtn);
        actions.Children.Add(exportBtn);
        actions.Children.Add(editBtn);
        actions.Children.Add(closeBtn);

        Grid.SetColumn(title, 1);
        Grid.SetColumn(countLabel, 2);
        Grid.SetColumn(actions, 3);
        header.Children.Add(dot);
        header.Children.Add(title);
        header.Children.Add(countLabel);
        header.Children.Add(actions);

        stack.Children.Add(header);

        // 内容区
        FrameworkElement content;
        _tiles.Clear();
        if (!_isLoaded)
        {
            content = new ProgressRing { IsActive = true, Width = 24, Height = 24, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        }
        else if (_members.Count == 0)
        {
            var empty = new StackPanel { Spacing = 6, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
            var icon = Glyph(Icons.Folder, 22, _palette.TextDim);
            icon.HorizontalAlignment = HorizontalAlignment.Center;
            var emptyTitle = Label(L("收藏夹是空的", "Folder is empty"), 12, _palette.TextPrimary, FontWeights.SemiBold);
            emptyTitle.HorizontalAlignment = HorizontalAlignment.Center;
            var emptyDetail = Label(L("右键记录选「收藏到」，就能放进来。", "Right-click any item and choose Add to Folder."), 11, _palette.TextMuted);
            emptyDetail.HorizontalAlignment = HorizontalAlignment.Center;
            empty.Children.Add(icon);
            empty.Children.Add(emptyTitle);
            empty.Children.Add(emptyDetail);
            content = empty;
        }
        else
        {
            var gridPanel = new StackPanel { Spacing = M.Spacing, Padding = new Thickness(M.GridInset) };
            var now = DateTimeOffset.Now;
            for (var rowStart = 0; rowStart < _members.Count; rowStart += cols)
            {
                var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = M.Spacing };
                for (var c = 0; c < cols && rowStart + c < _members.Count; c++)
                {
                    var index = rowStart + c;
                    var tile = BuildTile(_members[index], index, now);
                    _tiles.Add(tile);
                    row.Children.Add(tile);
                }
                gridPanel.Children.Add(row);
            }
            _scroller = new ScrollViewer
            {
                Content = gridPanel,
                HorizontalScrollMode = ScrollMode.Disabled,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
                VerticalScrollMode = ScrollMode.Enabled,
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            };
            content = _scroller;
            UpdateTileSelection(scroll: false);
        }

        Grid.SetRow(content, 1);
        stack.Children.Add(content);
        container.Child = stack;
        _root.Children.Add(container);
    }

    private Border SmallHeaderIcon(string glyph, string tooltip, Color color, Action action)
    {
        var icon = Glyph(glyph, 12, color);
        var btn = new Border
        {
            Width = 24,
            Height = 24,
            CornerRadius = new CornerRadius(Math.Min(6, _palette.ControlCorner)),
            Background = Palette.Brush(Color.FromArgb(0, 0, 0, 0)),
            Child = icon,
        };
        btn.PointerEntered += (_, _) => btn.Background = Palette.Brush(_palette.BgHighlight);
        btn.PointerExited += (_, _) => btn.Background = Palette.Brush(Color.FromArgb(0, 0, 0, 0));
        btn.Tapped += (_, e) => { e.Handled = true; action(); };
        ToolTipService.SetToolTip(btn, tooltip);
        return btn;
    }

    private Border BuildTile(ClipboardRecord record, int index, DateTimeOffset now)
    {
        var color = RecordLabels.ColorOf(record);
        var ink = color is { } c
            ? (c.PrefersDarkForeground ? Color.FromArgb(224, 0, 0, 0) : Color.FromArgb(242, 255, 255, 255))
            : _palette.TextPrimary;
        var mutedInk = color is null ? _palette.TextMuted : Palette.Alpha(ink, 0.72);
        var fill = color is { } col ? Color.FromArgb(0xFF, col.R, col.G, col.B) : _palette.BgElevated;

        var layout = new Grid();
        layout.RowDefinitions.Add(new RowDefinition { Height = new GridLength(80) });
        layout.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        var previewHost = new Border { Child = TilePreview(record, color, ink) };
        var footer = new Grid { ColumnSpacing = 4, Padding = new Thickness(7, 0, 7, 0) };
        footer.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        footer.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        footer.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var kindIcon = Glyph(KindGlyph(record.Kind), 10, color is null ? _palette.KindTint(record.Kind) : mutedInk);
        kindIcon.VerticalAlignment = VerticalAlignment.Center;
        var age = Label(TimeLabel.Format(record.CreatedAt, now), 10, mutedInk, FontWeights.Medium);
        age.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(age, 1);
        footer.Children.Add(kindIcon);
        footer.Children.Add(age);

        if (record.IsFavorite)
        {
            var star = Glyph(Icons.Favorite, 9, color is null ? _palette.Warning : mutedInk);
            star.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(star, 2);
            footer.Children.Add(star);
        }

        Grid.SetRow(footer, 1);
        layout.Children.Add(previewHost);
        layout.Children.Add(footer);

        var tile = new Border
        {
            Width = M.TileWidth,
            Height = M.TileHeight,
            CornerRadius = new CornerRadius(_palette.ControlCorner),
            Background = color is { } ? Palette.Brush(fill) : Palette.CardSurfaceBrush(_palette, selected: false),
            BorderThickness = new Thickness(1),
            BorderBrush = Palette.CardBorderBrush(_palette, selected: false, hover: false),
            Child = layout,
        };
        tile.Tapped += (_, e) =>
        {
            e.Handled = true;
            _selectedIndex = index;
            UpdateTileSelection(scroll: false);
        };
        tile.DoubleTapped += async (_, e) =>
        {
            e.Handled = true;
            await PasteRecordAsync(record, stripFormatting: IsDown(VirtualKey.Shift));
        };
        tile.ContextRequested += (_, args) => ShowTileContextMenu(tile, record, index, args);
        if (DragPreparing is { } dragPreparing && DragActivated is { } dragActivated && DragEnded is { } dragEnded)
        {
            Guid? tileDragSessionId = null;
            tile.DragStarting += async (_, args) =>
            {
                if (_destroying || !IsOpen || _menuOpen || _activeDragSessionId.HasValue)
                {
                    args.Cancel = true;
                    return;
                }
                var sessionId = Guid.NewGuid();
                _activeDragSessionId = sessionId;
                _selectedIndex = index;
                UpdateTileSelection(scroll: false);

                var deferral = args.GetDeferral();
                var prepared = false;
                try
                {
                    prepared = await dragPreparing(sessionId, record, tile, args);
                    if (!prepared || _destroying || _activeDragSessionId != sessionId || !IsOpen)
                    {
                        args.Cancel = true;
                        if (_activeDragSessionId == sessionId) ResetDragVisuals();
                        if (prepared && !_destroying) DragCancelled?.Invoke(sessionId);
                        return;
                    }
                    tileDragSessionId = sessionId;
                }
                catch (Exception error)
                {
                    Log.Error("收藏夹准备拖拽数据失败", error);
                    args.Cancel = true;
                    tileDragSessionId = null;
                    if (_activeDragSessionId == sessionId) ResetDragVisuals();
                    if (prepared && !_destroying) DragCancelled?.Invoke(sessionId);
                    return;
                }
                finally
                {
                    deferral.Complete();
                }

                if (!prepared || _destroying || _activeDragSessionId != sessionId || !IsOpen || !dragActivated(sessionId))
                {
                    var stillActive = _activeDragSessionId == sessionId;
                    if (stillActive)
                    {
                        tileDragSessionId = null;
                        ResetDragVisuals();
                    }
                    if (prepared && !_destroying && stillActive)
                    {
                        DragCancelled?.Invoke(sessionId);
                    }
                    return;
                }

                _liftedTile = tile;
                tile.Opacity = 0.35;
                TransparentWindow.SetMouseTransparent(Hwnd, true, alpha: 64);
            };
            tile.DropCompleted += (_, args) => FinishDrag(args.DropResult);
            DragStarter.Attach(tile, allowsTouch: true, cancelled: () => FinishDrag(DataPackageOperation.None));

            async void FinishDrag(DataPackageOperation result)
            {
                tile.Opacity = 1;
                if (ReferenceEquals(_liftedTile, tile)) _liftedTile = null;

                var sessionId = tileDragSessionId;
                tileDragSessionId = null;
                if (sessionId is not { } id) return;

                try
                {
                    if (!_destroying)
                    {
                        await dragEnded(id, result);
                    }
                }
                catch (Exception error)
                {
                    Log.Error("收藏夹结束拖拽失败", error);
                }
                finally
                {
                    if (_activeDragSessionId == id)
                    {
                        ResetDragVisuals();
                    }
                    else if (!_destroying && IsOpen && !_menuOpen && !_activeDragSessionId.HasValue)
                    {
                        DrainPendingUpdates();
                    }
                }
            }
        }
        return tile;
    }

    private UIElement TilePreview(ClipboardRecord record, ColorValue? color, Color ink)
    {
        switch (record.Kind)
        {
            case ClipboardKind.Image:
                var path = _history.ImageFilePath(record);
                if (path is not null && File.Exists(path))
                {
                    var bitmap = ImageRendering.FromFile(path, (int)Math.Ceiling(M.TileWidth * _scale));
                    return new Image { Source = bitmap, Stretch = Stretch.UniformToFill };
                }
                return new Border { Background = Palette.Brush(_palette.BgHighlight), Child = Glyph(Icons.Image, 16, _palette.TextDim) };
            case ClipboardKind.Link:
                var linkStack = new StackPanel { Spacing = 3, Padding = new Thickness(7) };
                if (RecordLabels.LinkHost(record) is { } host)
                {
                    var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };
                    row.Children.Add(Glyph(Icons.Globe, 10, _palette.AccentSecondary));
                    row.Children.Add(Label(host, 10, _palette.AccentSecondary, FontWeights.SemiBold));
                    linkStack.Children.Add(row);
                }
                var linkPreview = Label(record.Preview, 10, _palette.TextPrimary);
                linkPreview.TextWrapping = TextWrapping.Wrap;
                linkPreview.MaxLines = 3;
                linkStack.Children.Add(linkPreview);
                return linkStack;
            case ClipboardKind.File:
                var fileStack = new StackPanel { Spacing = 4, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Padding = new Thickness(6) };
                var fIcon = Glyph(Icons.Folder, 18, _palette.TextDim);
                fIcon.HorizontalAlignment = HorizontalAlignment.Center;
                var first = record.FilePaths.FirstOrDefault() ?? record.Preview;
                var fName = Label(System.IO.Path.GetFileName(first.TrimEnd('\\')), 10, _palette.TextMuted, FontWeights.Medium);
                fName.TextWrapping = TextWrapping.Wrap;
                fName.MaxLines = 2;
                fName.HorizontalAlignment = HorizontalAlignment.Center;
                fileStack.Children.Add(fIcon);
                fileStack.Children.Add(fName);
                return fileStack;
            default:
                var text = Label(record.Preview, 10, ink, color is null ? FontWeights.Normal : FontWeights.SemiBold);
                text.TextWrapping = TextWrapping.Wrap;
                text.MaxLines = 5;
                text.Padding = new Thickness(7);
                if (color is not null) text.FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Cascadia Mono, Consolas");
                return text;
        }
    }

    private void ShowTileContextMenu(FrameworkElement tile, ClipboardRecord record, int index, ContextRequestedEventArgs args)
    {
        args.Handled = true;
        if (_destroying || !IsOpen || _activeDragSessionId.HasValue) return;
        _selectedIndex = index;
        UpdateTileSelection(scroll: false);

        _activeMenu?.Hide();
        var menu = CreateTileMenu(record);
        menu.Opening += (_, _) =>
        {
            _menuOpen = true;
            _activeMenu = menu;
        };
        menu.Closed += (_, _) =>
        {
            if (ReferenceEquals(_activeMenu, menu))
            {
                _menuOpen = false;
                _activeMenu = null;
            }
            DrainPendingUpdates();
        };
        _menuOpen = true;
        _activeMenu = menu;
        try
        {
            menu.ShowAt(tile, args.TryGetPosition(tile, out var pos)
                ? new FlyoutShowOptions { Position = pos }
                : new FlyoutShowOptions());
        }
        catch (Exception error)
        {
            Log.Error("打开收藏夹卡片菜单失败", error);
            if (ReferenceEquals(_activeMenu, menu))
            {
                _menuOpen = false;
                _activeMenu = null;
            }
        }
    }

    private static MenuFlyoutItem TileMenuItem(string text, string glyph, Action action)
    {
        var item = new MenuFlyoutItem { Text = text, Icon = new FontIcon { Glyph = glyph } };
        item.Click += (_, _) => action();
        return item;
    }

    private static MenuFlyoutItem TileMenuItem(string text, string glyph, Func<Task> action)
    {
        var item = new MenuFlyoutItem { Text = text, Icon = new FontIcon { Glyph = glyph } };
        item.Click += async (_, _) =>
        {
            try { await action(); }
            catch (Exception error) { Log.Error($"收藏夹菜单操作「{text}」失败", error); }
        };
        return item;
    }

    private MenuFlyout CreateTileMenu(ClipboardRecord record)
    {
        var menu = new MenuFlyout { ShouldConstrainToRootBounds = false };

        menu.Items.Add(TileMenuItem(L("粘贴", "Paste"), Icons.Paste, () => PasteRecordAsync(record)));
        if (record.Kind is ClipboardKind.Text or ClipboardKind.Link
            && PastePlus.Core.Services.ClipboardTextTransforms.AvailableTransforms(record).Contains(PastePlus.Core.Services.ClipboardTextTransformKind.StripFormatting))
        {
            menu.Items.Add(TileMenuItem(
                L("去除格式并粘贴（Shift+Enter）", "Strip Formatting & Paste (Shift+Enter)"),
                Icons.Edit,
                () => PasteRecordAsync(record, stripFormatting: true)));
        }
        menu.Items.Add(TileMenuItem(L("复制", "Copy"), Icons.Copy, async () =>
        {
            try
            {
                if (CopyRequested is not null) await CopyRequested(record);
                else await _history.CopyAsync(record);
                ClosePopup();
            }
            catch (Exception error)
            {
                Log.Error("收藏夹复制记录失败", error);
                if (!_destroying) NoticeRequested?.Invoke(L($"复制失败：{error.Message}", $"Copy failed: {error.Message}"));
            }
        }));
        menu.Items.Add(TileMenuItem(record.IsFavorite ? L("取消收藏", "Unstar") : L("收藏", "Star"), Icons.Favorite, () => ToggleFavoriteAsync(record)));
        menu.Items.Add(BuildAddToFolderSubMenu(
            _groups, _membership, [record.Id],
            (groupId, isMember) => _ = SetMembershipAsync(record.Id, groupId, isMember),
            () =>
            {
                ClosePopup(refocusParent: false);
                NewFolderRequested?.Invoke([record.Id]);
            }));
        foreach (var item in DeviceEntries?.Invoke(record) ?? []) menu.Items.Add(item);
        menu.Items.Add(TileMenuItem(L("下载", "Download"), Icons.Download, () => DownloadRecordAsync(record)));
        menu.Items.Add(TileMenuItem(L("另存为…", "Save As…"), Icons.Save, () => SaveRecordAsAsync(record)));
        menu.Items.Add(TileMenuItem(L("钉到屏幕", "Pin to Screen"), Icons.Pin, () =>
        {
            ClosePopup(refocusParent: false);
            PinRequested?.Invoke(record);
        }));
        if (record.Kind is ClipboardKind.Text or ClipboardKind.Link)
        {
            menu.Items.Add(TileMenuItem(L("转为待办", "Convert to Todo"), Icons.Check, () =>
            {
                ClosePopup(refocusParent: false);
                TodoRequested?.Invoke(record);
            }));
            menu.Items.Add(TileMenuItem(L("生成二维码", "Generate QR Code"), Icons.Link, () =>
            {
                ClosePopup(refocusParent: false);
                QrRequested?.Invoke(record);
            }));
        }
        if (record.Kind == ClipboardKind.Image)
        {
            menu.Items.Add(TileMenuItem(L("加入拼图", "Add to Collage"), Icons.Image, () =>
            {
                ClosePopup(refocusParent: false);
                CollageRequested?.Invoke(record);
            }));
        }
        if (record.Kind == ClipboardKind.Link && Uri.TryCreate(record.UrlString, UriKind.Absolute, out var link) && link.Scheme is "http" or "https")
        {
            menu.Items.Add(TileMenuItem(L("打开链接", "Open Link"), Icons.Globe, async () =>
            {
                ClosePopup(refocusParent: false);
                await Windows.System.Launcher.LaunchUriAsync(link);
            }));
        }
        menu.Items.Add(new MenuFlyoutSeparator());
        if (_summary is { } summary)
        {
            menu.Items.Add(TileMenuItem(L($"移出「{summary.Group.Name}」", $"Remove from \"{summary.Group.Name}\""), Icons.RemoveFromFolder, () =>
                SetMembershipAsync(record.Id, summary.Id, isMember: false)));
        }
        var delete = TileMenuItem(L("删除", "Delete"), Icons.Delete, async () =>
        {
            try
            {
                await Task.Run(() => _history.Delete(record));
                if (!_destroying) ShowBanner(L("复制记录已删除", "Item deleted"), Icons.Delete, _palette.Danger);
            }
            catch (Exception error)
            {
                Log.Error("删除记录失败", error);
            }
        });
        delete.Foreground = Palette.Brush(_palette.Danger);
        menu.Items.Add(delete);
        return menu;
    }

    private void ShowBanner(string message, string glyph, Color tint, string? actionLabel = null, Action? action = null)
    {
        if (BannerRequested is not null) BannerRequested(message, glyph, tint, actionLabel, action);
        else NoticeRequested?.Invoke(message);
    }

    private async Task DownloadRecordAsync(ClipboardRecord record)
    {
        try
        {
            var (savedPath, notice) = await RecordExportActions.DownloadAsync(record, _history, _settings);
            if (_destroying) return;
            ShowBanner(notice, Icons.Download, _palette.Success, RecordExportActions.RevealLabel, () => FileExplorer.Reveal(savedPath));
        }
        catch (Exception error)
        {
            Log.Error("收藏夹下载记录失败", error);
            if (!_destroying) ShowBanner(RecordExportActions.DownloadFailedMessage, Icons.Warning, _palette.Danger);
        }
    }

    private async Task SaveRecordAsAsync(ClipboardRecord record)
    {
        if (_destroying || _savingAs) return;
        try
        {
            var saved = await RecordExportActions.SaveAsAsync(
                record,
                Hwnd,
                _history,
                _settings,
                open =>
                {
                    _savingAs = open;
                    if (!open && !_destroying && IsOpen) WindowHelper.BringToForeground(Hwnd);
                },
                () => _destroying);
            if (_destroying || saved is not { } result) return;
            ShowBanner(result.Notice, Icons.Save, _palette.Success, RecordExportActions.RevealLabel, () => FileExplorer.Reveal(result.Path));
        }
        catch (Exception error)
        {
            Log.Error("收藏夹另存记录失败", error);
            if (!_destroying) ShowBanner(RecordExportActions.DownloadFailedMessage, Icons.Warning, _palette.Danger);
        }
    }

    private void ToggleCollecting(ClipboardGroup group)
    {
        if (_history.CollectingGroupId == group.Id)
        {
            _history.StopCollecting();
            ShowBanner(L($"已停止收集到「{group.Name}」", $"Stopped collecting into \"{group.Name}\""), Icons.Download, _palette.TextMuted);
        }
        else
        {
            _history.StartCollecting(group.Id);
            ShowBanner(L($"正在收集到「{group.Name}」，之后复制的内容会自动放进去", $"Collecting into \"{group.Name}\" — new copies will be added automatically"), Icons.Download, _palette.Accent);
        }
        DispatcherQueue.TryEnqueue(Render);
    }

    private void OnExportingStateChanged(object? sender, EventArgs e)
    {
        if (!_destroying && IsOpen)
        {
            DispatcherQueue.TryEnqueue(Render);
        }
    }

    private void ExportGroup(ClipboardGroup group)
    {
        if (_collectionExport is null) return;
        _collectionExport.ExportCollectionAsMarkdown(group, status =>
        {
            if (_destroying) return;
            var banner = CollectionExportService.FormatBanner(status, _palette);
            ShowBanner(banner.Message, banner.Glyph, banner.Tint, banner.ActionLabel, banner.Action);
        });
    }

    private async Task ToggleFavoriteAsync(ClipboardRecord record)
    {
        try
        {
            await Task.Run(() => _history.ToggleFavorite(record));
            if (!_destroying) ShowBanner(record.IsFavorite ? L("已取消收藏", "Removed star") : L("已收藏", "Starred"), Icons.Favorite, _palette.Warning);
        }
        catch (Exception error)
        {
            Log.Error("修改收藏失败", error);
        }
    }

    private async Task SetMembershipAsync(Guid recordId, Guid groupId, bool isMember)
    {
        try
        {
            await Task.Run(() => _history.SetGroupMembership([recordId], groupId, isMember));
            if (_destroying) return;
            var name = _groups.FirstOrDefault(g => g.Id == groupId)?.Group.Name ?? L("收藏夹", "Folder");
            ShowBanner(
                isMember ? L($"已收藏到「{name}」", $"Added to \"{name}\"") : L($"已移出「{name}」", $"Removed from \"{name}\""),
                Icons.Folder,
                isMember ? _palette.Accent : _palette.TextMuted);
        }
        catch (Exception error)
        {
            Log.Error("更新收藏夹成员失败", error);
        }
    }

    private async Task PasteRecordAsync(ClipboardRecord record, bool stripFormatting = false)
    {
        ClosePopup(refocusParent: false);
        if (PasteRequested is null) return;
        try
        {
            await PasteRequested(record, stripFormatting);
        }
        catch (Exception error)
        {
            Log.Error("收藏夹粘贴记录失败", error);
            if (!_destroying) NoticeRequested?.Invoke(L($"粘贴失败：{error.Message}", $"Paste failed: {error.Message}"));
        }
    }

    private void UpdateTileSelection(bool scroll = true)
    {
        if (_tiles.Count == 0) return;
        _selectedIndex = Math.Clamp(_selectedIndex, 0, _tiles.Count - 1);
        for (var i = 0; i < _tiles.Count; i++)
        {
            var selected = i == _selectedIndex;
            _tiles[i].BorderThickness = new Thickness(selected ? _palette.SelectionBorderWidth : 1);
            _tiles[i].BorderBrush = Palette.CardBorderBrush(_palette, selected, hover: false);
        }
        if (scroll)
        {
            _tiles[_selectedIndex].StartBringIntoView(new BringIntoViewOptions { AnimationDesired = false });
        }
    }

    private async void OnPreviewKeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (_menuOpen)
        {
            if (e.Key == VirtualKey.Escape)
            {
                _activeMenu?.Hide();
                e.Handled = true;
            }
            return;
        }
        if ((_activeDragSessionId.HasValue || DragStarter.TakesEscape) && e.Key == VirtualKey.Escape)
        {
            e.Handled = true;
            return;
        }
        var cols = M.Columns(_members.Count);
        var modifiers =
            (IsDown(VirtualKey.Control) ? HotKey.ModControl : 0) |
            (IsDown(VirtualKey.Menu) ? HotKey.ModAlt : 0) |
            (IsDown(VirtualKey.Shift) ? HotKey.ModShift : 0) |
            (IsDown(VirtualKey.LeftWindows) || IsDown(VirtualKey.RightWindows) ? HotKey.ModWin : 0);

        if (_settings.Current.FavoriteHotKey.Matches((uint)e.Key, modifiers) && _selectedIndex >= 0 && _selectedIndex < _members.Count)
        {
            e.Handled = true;
            await ToggleFavoriteAsync(_members[_selectedIndex]);
            return;
        }

        switch (e.Key)
        {
            case VirtualKey.Escape:
                ClosePopup();
                e.Handled = true;
                break;
            case VirtualKey.Left:
                if (_tiles.Count > 0) { _selectedIndex = Math.Max(0, _selectedIndex - 1); UpdateTileSelection(); }
                e.Handled = true;
                break;
            case VirtualKey.Right:
                if (_tiles.Count > 0) { _selectedIndex = Math.Min(_tiles.Count - 1, _selectedIndex + 1); UpdateTileSelection(); }
                e.Handled = true;
                break;
            case VirtualKey.Up:
                if (_tiles.Count > 0) { _selectedIndex = Math.Max(0, _selectedIndex - cols); UpdateTileSelection(); }
                e.Handled = true;
                break;
            case VirtualKey.Down:
                if (_tiles.Count > 0) { _selectedIndex = Math.Min(_tiles.Count - 1, _selectedIndex + cols); UpdateTileSelection(); }
                e.Handled = true;
                break;
            case VirtualKey.Enter:
                if (_selectedIndex >= 0 && _selectedIndex < _members.Count)
                {
                    e.Handled = true;
                    await PasteRecordAsync(_members[_selectedIndex], stripFormatting: IsDown(VirtualKey.Shift));
                }
                break;
        }
    }

    private static bool IsDown(VirtualKey key) =>
        InputKeyboardSource.GetKeyStateForCurrentThread(key).HasFlag(CoreVirtualKeyStates.Down);

    private static string KindGlyph(ClipboardKind kind) => kind switch
    {
        ClipboardKind.File => Icons.Folder,
        ClipboardKind.Link => Icons.Link,
        ClipboardKind.Image => Icons.Image,
        _ => Icons.Text,
    };
}

internal static class ClipboardGroupIdHelper
{
    public static Guid id_safe(this ClipboardGroup group) => group.Id;
}
