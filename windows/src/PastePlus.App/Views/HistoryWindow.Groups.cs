using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using PastePlus.App.Services;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Models;
using PastePlus.Core.Presentation;
using PastePlus.Core.Settings;
using PastePlus.Native.Windowing;
using Windows.Graphics;
using Windows.UI;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

/// <summary>
/// 历史面板的收藏夹（网格气泡、新建/编辑浮层、收集模式）与多选模式（对齐 mac HistoryPanelViewModel+Groups）。
/// </summary>
public sealed partial class HistoryWindow
{
    private readonly List<ClipboardGroupSummary> _groups = [];
    private readonly Dictionary<Guid, int> _groupColorById = [];
    private Dictionary<Guid, List<Guid>> _membership = [];
    private readonly List<Guid> _multiSelection = [];
    private readonly Dictionary<Guid, ClipboardRecord> _multiSelectedRecords = [];
    private Guid? _selectionAnchorId;
    private bool _isMultiSelecting;
    private bool _confirmingMultiDelete;
    private bool _toolbarMenuOpen;
    private MenuFlyout? _activeToolbarMenu;

    private FolderGridWindow? _folderGrid;
    private GroupEditorView? _groupEditor;
    private Guid? _editingGroupId;
    private IReadOnlyList<Guid> _groupDraftRecordIds = [];

    private Grid _standardHeader = null!;
    private Grid _multiSelectHeader = null!;
    private StackPanel _collectingHost = null!;
    private StackPanel? _collapsedCollectingHost;
    private TextBlock _multiCountLabel = null!;
    private StackPanel _multiActionsHost = null!;
    private Border _folderToolbarButton = null!;
    private Border _multiSelectToolbarButton = null!;
    private Guid? _renderedCollectingGroupId;
    private (Guid RecordId, long TickMs)? _transientShiftMultiSelect;

    private bool IsFavoritesFilter => _selectedTab == HistoryTab.Favorites;

    private FolderGridWindow EnsureFolderGrid()
    {
        if (_folderGrid is not null) return _folderGrid;
        _folderGrid = new FolderGridWindow(_history, _settings, Hwnd, _collectionExport)
        {
            PasteRequested = (record, stripFormatting) => PasteRecordOrStripAsync(record, stripFormatting),
            CopyRequested = async record =>
            {
                try { await _history.CopyAsync(record); Hide(); }
                catch (Exception error) { Log.Error("复制失败", error); ShowBanner(L($"复制失败：{error.Message}", $"Copy failed: {error.Message}"), Icons.Warning, _palette.Danger); }
            },
            PinRequested = record => PinRequested?.Invoke(this, record),
            TodoRequested = record => TodoRequested?.Invoke(this, record),
            QrRequested = record => QrRequested?.Invoke(this, record),
            CollageRequested = record => CollageRequested?.Invoke(this, record),
            EditRequested = group => BeginEditGroup(group),
            NewFolderRequested = ids => BeginNewGroup(ids),
            BannerRequested = (msg, glyph, tint, actionLabel, action) => ShowBanner(msg, glyph, tint, actionLabel, action),
            NoticeRequested = msg => Notice?.Invoke(this, msg),
            OpenChanged = _ => UpdateOpenFolderCardIndicator(),
            OutsideDeactivated = () =>
            {
                if (IsDragging) return;
                if (_settings.Current.AutoHidePanels) Hide();
            },
        };
        _folderGrid.DragPreparing = (session, record, tile, args) => PrepareDragAsync(session, [record], tile, args);
        _folderGrid.DragActivated = session => ActivateDragSession(session, isFromPopup: true);
        _folderGrid.DragCancelled = CancelDragSession;
        _folderGrid.DragEnded = (session, result) => EndDragAsync(session, result, closesFolder: true);
        _folderGrid.DeviceEntries = record => DeviceMenu.Entries(_deviceBar, [record], this, () => _folderGrid?.ClosePopup(refocusParent: false));
        return _folderGrid;
    }

    private RectInt32 ScreenRectFor(FrameworkElement element)
    {
        var scale = Math.Max(0.5, _root.XamlRoot?.RasterizationScale ?? _scale);
        var (originX, originY) = WindowHelper.ClientOriginOnScreen(Hwnd);
        var bounds = element.TransformToVisual(_root).TransformBounds(
            new Windows.Foundation.Rect(0, 0, element.ActualWidth, element.ActualHeight));
        return new RectInt32(
            originX + (int)Math.Round(bounds.X * scale),
            originY + (int)Math.Round(bounds.Y * scale),
            Math.Max(1, (int)Math.Round(bounds.Width * scale)),
            Math.Max(1, (int)Math.Round(bounds.Height * scale)));
    }

    private void OpenFolder(ClipboardGroupSummary summary, FrameworkElement anchor)
    {
        var grid = EnsureFolderGrid();
        var placement = _settings.Current.HistoryPanelPlacement == Core.Settings.HistoryPanelPlacement.Top
            ? FavoriteFolderPresentation.FolderGridPlacement.Below
            : FavoriteFolderPresentation.FolderGridPlacement.Above;
        grid.Open(summary, ScreenRectFor(anchor), placement, _palette, _groups, _membership);
        UpdateOpenFolderCardIndicator();
    }

    private void ToggleSelectedFolder()
    {
        if (SelectedItem is not GroupCard groupCard) return;
        var grid = EnsureFolderGrid();
        if (grid.OpenFolderId == groupCard.Id && grid.IsOpen) grid.ClosePopup();
        else OpenFolder(groupCard.Summary, groupCard.Element);
    }

    private void UpdateOpenFolderCardIndicator()
    {
        var openId = _folderGrid?.IsOpen == true ? _folderGrid.OpenFolderId : null;
        foreach (var item in _items)
        {
            if (item is GroupCard gc) gc.SetOpen(gc.Id == openId);
        }
    }

    private int[] ColorIndexesFor(Guid recordId)
    {
        if (!_membership.TryGetValue(recordId, out var groupIds) || groupIds.Count == 0) return [];
        var list = new List<int>(groupIds.Count);
        foreach (var gid in groupIds)
        {
            if (_groupColorById.TryGetValue(gid, out var colorIndex)) list.Add(colorIndex);
        }
        return [.. list];
    }

    private void UpdateCollectingIndicator()
    {
        var collecting = _history.CollectingGroupId is { } id
            ? _groups.FirstOrDefault(g => g.Id == id)?.Group
            : null;
        void Fill(StackPanel? host)
        {
            if (host is null) return;
            host.Children.Clear();
            if (collecting is null)
            {
                host.Visibility = Visibility.Collapsed;
                return;
            }
            host.Children.Add(GroupCollectingChip(collecting, _palette, () =>
            {
                _history.StopCollecting();
                ShowBanner(L($"已停止收集到「{collecting.Name}」", $"Stopped collecting into \"{collecting.Name}\""), Icons.Download, _palette.TextMuted);
            }));
            host.Visibility = Visibility.Visible;
        }
        Fill(_collectingHost);
        Fill(_collapsedCollectingHost);
        UpdateHitRegion();
    }

    // ───────────── 新建 / 编辑收藏夹 ─────────────

    private void BeginNewGroupFromSelection()
    {
        if (_isMultiSelecting)
        {
            if (_multiSelection.Count == 0) return;
            BeginNewGroup([.. _multiSelection]);
        }
        else if (Selected is { } record)
        {
            BeginNewGroup([record.Id]);
        }
    }

    private void BeginNewGroup(IReadOnlyList<Guid> recordIds)
    {
        _folderGrid?.ClosePopup(refocusParent: false);
        _groupDraftRecordIds = recordIds;
        _editingGroupId = null;
        var first = recordIds.Count > 0 ? FindRecord(recordIds[0]) : null;
        var name = ClipboardGroupPalette.DefaultName(first);
        var color = ClipboardGroupPalette.NextColorIndex(_groups.Select(g => g.Group));
        ShowGroupEditor(isNew: true, name, color, collects: false, recordCount: recordIds.Count);
    }

    private void BeginEditGroup(ClipboardGroup group)
    {
        _folderGrid?.ClosePopup(refocusParent: false);
        _editingGroupId = group.Id;
        _groupDraftRecordIds = [];
        ShowGroupEditor(isNew: false, group.Name, group.ColorIndex, _history.CollectingGroupId == group.Id, recordCount: 0);
    }

    private void ShowGroupEditor(bool isNew, string name, int colorIndex, bool collects, int recordCount)
    {
        CloseGroupEditor(refocus: false);
        _groupEditor = new GroupEditorView(
            _palette, isNew, name, colorIndex, collects, recordCount,
            (submittedName, submittedColor, submittedCollects) => _ = SaveGroupEditorAsync(submittedName, submittedColor, submittedCollects),
            () => CloseGroupEditor(),
            withScrim: !_clothesline,
            cardWidth: _clothesline ? 380 : 340);
        var element = _groupEditor.Element;
        if (_clothesline)
        {
            ExpandToolbar();
            element.VerticalAlignment = VerticalAlignment.Top;
            element.Margin = new Thickness(0, 6, 0, 0);
            element.SizeChanged += (_, _) => UpdateHitRegion();
        }
        else
        {
            Grid.SetRowSpan(element, 3);
        }
        _root.Children.Add(element);
        UpdateHitRegion();
    }

    private void CloseGroupEditor(bool refocus = true)
    {
        if (_groupEditor is null) return;
        _root.Children.Remove(_groupEditor.Element);
        _groupEditor = null;
        _editingGroupId = null;
        UpdateHitRegion();
        ScheduleToolbarCollapse();
        if (refocus && AppWindow.IsVisible) FocusInput();
    }

    private async Task SaveGroupEditorAsync(string name, int colorIndex, bool collects)
    {
        var editingId = _editingGroupId;
        var recordIds = _groupDraftRecordIds;
        CloseGroupEditor();
        try
        {
            if (editingId is { } id)
            {
                await Task.Run(() => _history.UpdateGroup(id, name, colorIndex, collecting: collects));
            }
            else
            {
                var created = await Task.Run(() => _history.CreateGroup(name, colorIndex, recordIds, startCollecting: collects));
                if (_destroying) return;
                ExitMultiSelect(refreshCards: false);
                ShowBanner(
                    collects
                        ? L($"正在收集到「{created.Name}」，之后复制的内容会自动放进去", $"Collecting into \"{created.Name}\" — new copies will be added automatically")
                        : recordIds.Count > 0
                            ? L($"已新建收藏夹，放入 {recordIds.Count} 条记录", $"Created folder with {recordIds.Count} items")
                            : L("已新建收藏夹", "Folder created"),
                    collects ? Icons.Download : Icons.Folder,
                    _palette.Accent);
            }
        }
        catch (Exception error)
        {
            Log.Error("保存收藏夹失败", error);
            if (!_destroying) ShowBanner(L("无法保存收藏夹，请检查磁盘空间和文件权限。", "Could not save folder. Check disk space and permissions."), Icons.Warning, _palette.Danger);
        }
    }

    private async Task SetMembershipForRecordsAsync(IReadOnlyList<Guid> recordIds, Guid groupId, bool isMember)
    {
        if (recordIds.Count == 0) return;
        try
        {
            await Task.Run(() => _history.SetGroupMembership(recordIds, groupId, isMember));
            if (_destroying) return;
            var name = _groups.FirstOrDefault(g => g.Id == groupId)?.Group.Name ?? L("收藏夹", "Folder");
            ShowBanner(
                isMember
                    ? (recordIds.Count > 1
                        ? L($"已把 {recordIds.Count} 条记录收藏到「{name}」", $"Added {recordIds.Count} items to \"{name}\"")
                        : L($"已收藏到「{name}」", $"Added to \"{name}\""))
                    : L($"已移出「{name}」", $"Removed from \"{name}\""),
                Icons.Folder,
                isMember ? _palette.Accent : _palette.TextMuted);
            if (_isMultiSelecting && isMember) ExitMultiSelect();
        }
        catch (Exception error)
        {
            Log.Error("修改收藏夹成员失败", error);
            if (!_destroying) ShowBanner(L("无法修改收藏夹，请检查磁盘空间和文件权限。", "Could not update folder. Check disk space and permissions."), Icons.Warning, _palette.Danger);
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
    }

    private void ExportGroup(ClipboardGroup group)
    {
        if (_collectionExport is null) return;
        _collectionExport.ExportCollectionAsMarkdown(group, status =>
        {
            if (_destroying) return;
            if (status is CollectionExportStatus.Started or CollectionExportStatus.AlreadyExporting || AppWindow.IsVisible)
            {
                var banner = CollectionExportService.FormatBanner(status, _palette);
                ShowBanner(banner.Message, banner.Glyph, banner.Tint, banner.ActionLabel, banner.Action);
            }
        });
    }

    private async Task DeleteGroupAsync(ClipboardGroup group)
    {
        try
        {
            if (_folderGrid?.OpenFolderId == group.Id) _folderGrid.ClosePopup(refocusParent: false);
            await Task.Run(() => _history.DeleteGroup(group.Id));
            if (_destroying) return;
            ShowBanner(L($"已删除收藏夹「{group.Name}」，里面的记录仍是收藏", $"Deleted folder \"{group.Name}\". Its items remain starred."), Icons.Delete, _palette.TextMuted);
        }
        catch (Exception error)
        {
            Log.Error("删除收藏夹失败", error);
            if (!_destroying) ShowBanner(L("无法删除收藏夹，请检查磁盘空间和文件权限。", "Could not delete folder. Check disk space and permissions."), Icons.Warning, _palette.Danger);
        }
    }

    private void ShowToolbarFolderMenu(FrameworkElement target)
    {
        if (Selected is not { } record) return;
        ShowAddToFolderFlyout(target, [record.Id]);
    }

    private void ShowAddToFolderFlyout(FrameworkElement target, IReadOnlyList<Guid> recordIds)
    {
        if (recordIds.Count == 0 || _destroying) return;
        _activeToolbarMenu?.Hide();
        var menu = new MenuFlyout { ShouldConstrainToRootBounds = false };
        foreach (var item in BuildAddToFolderItems(
            _groups, _membership, recordIds,
            (groupId, isMember) => _ = SetMembershipForRecordsAsync(recordIds, groupId, isMember),
            () => BeginNewGroup(recordIds)))
        {
            menu.Items.Add(item);
        }
        menu.Opening += (_, _) =>
        {
            _toolbarMenuOpen = true;
            _activeToolbarMenu = menu;
        };
        menu.Closed += (_, _) =>
        {
            if (ReferenceEquals(_activeToolbarMenu, menu))
            {
                _toolbarMenuOpen = false;
                _activeToolbarMenu = null;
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
        _toolbarMenuOpen = true;
        _activeToolbarMenu = menu;
        try
        {
            menu.ShowAt(target);
        }
        catch (Exception error)
        {
            Log.Error("打开收藏夹菜单失败", error);
            if (ReferenceEquals(_activeToolbarMenu, menu))
            {
                _toolbarMenuOpen = false;
                _activeToolbarMenu = null;
            }
        }
    }

    private void ShowPasteQueueFlyout(FrameworkElement target)
    {
        if (_enqueuePasteQueue is null || _multiSelection.Count < 2 || _destroying) return;
        _activeToolbarMenu?.Hide();
        var selectedRecords = _multiSelection
            .Select(FindRecord)
            .OfType<ClipboardRecord>()
            .ToList();
        if (selectedRecords.Count < 2) return;

        var menu = new MenuFlyout { ShouldConstrainToRootBounds = false };
        var fifoItem = new MenuFlyoutItem
        {
            Text = L("正序队列（依次粘贴）", "Queue in Order (FIFO)"),
            Icon = new FontIcon { Glyph = Icons.Paste },
        };
        fifoItem.Click += (_, _) =>
        {
            _enqueuePasteQueue(selectedRecords, PasteQueueOrder.Fifo);
            ExitMultiSelect();
        };
        menu.Items.Add(fifoItem);

        var lifoItem = new MenuFlyoutItem
        {
            Text = L("倒序队列（反向粘贴）", "Queue in Reverse (LIFO)"),
            Icon = new FontIcon { Glyph = Icons.Paste },
        };
        lifoItem.Click += (_, _) =>
        {
            _enqueuePasteQueue(selectedRecords, PasteQueueOrder.Lifo);
            ExitMultiSelect();
        };
        menu.Items.Add(lifoItem);

        if (_hasActivePasteQueue?.Invoke() == true && _pasteNextFromQueue is not null)
        {
            menu.Items.Add(new MenuFlyoutSeparator());
            var nextItem = new MenuFlyoutItem
            {
                Text = L("粘贴队列下一项", "Paste Next in Queue"),
                Icon = new FontIcon { Glyph = Icons.Arrow },
            };
            nextItem.Click += async (_, _) =>
            {
                try
                {
                    ExitMultiSelect();
                    HideForQuickAction();
                    await _pasteNextFromQueue();
                }
                catch (Exception error)
                {
                    Log.Error("粘贴队列下一项失败", error);
                }
            };
            menu.Items.Add(nextItem);
        }

        menu.Opening += (_, _) =>
        {
            _toolbarMenuOpen = true;
            _activeToolbarMenu = menu;
        };
        menu.Closed += (_, _) =>
        {
            if (ReferenceEquals(_activeToolbarMenu, menu))
            {
                _toolbarMenuOpen = false;
                _activeToolbarMenu = null;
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
        _toolbarMenuOpen = true;
        _activeToolbarMenu = menu;
        try
        {
            menu.ShowAt(target);
        }
        catch (Exception error)
        {
            Log.Error("打开顺序粘贴菜单失败", error);
            if (ReferenceEquals(_activeToolbarMenu, menu))
            {
                _toolbarMenuOpen = false;
                _activeToolbarMenu = null;
            }
        }
    }

    // ───────────── 多选模式 ─────────────

    private Grid BuildMultiSelectHeader(bool compact)
    {
        var bar = new Grid { ColumnSpacing = 10 };
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var checkIcon = Glyph(Icons.Check, 12, _palette.Accent);
        checkIcon.VerticalAlignment = VerticalAlignment.Center;
        _multiCountLabel = Label(L("已选 0 条", "0 selected"), compact ? 12 : 13, _palette.TextPrimary, FontWeights.SemiBold);
        _multiCountLabel.VerticalAlignment = VerticalAlignment.Center;
        var left = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        left.Children.Add(checkIcon);
        left.Children.Add(_multiCountLabel);
        if (!compact)
        {
            var hint = Label(L("单击勾选，Shift 点击连选", "Click to select, Shift-click for range"), 11, _palette.TextMuted);
            hint.VerticalAlignment = VerticalAlignment.Center;
            left.Children.Add(hint);
        }

        _multiActionsHost = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        Grid.SetColumn(_multiActionsHost, 2);
        bar.Children.Add(left);
        bar.Children.Add(_multiActionsHost);
        return bar;
    }

    private void EnterMultiSelect()
    {
        if (_isMultiSelecting || _items.All(i => i is not HistoryCard)) return;
        _folderGrid?.ClosePopup(refocusParent: false);
        _isMultiSelecting = true;
        _confirmingMultiDelete = false;
        if (_multiSelection.Count == 0 && Selected is { } record)
        {
            CheckRecord(record, record.Id);
        }
        if (_clothesline) ExpandToolbar();
        SyncMultiSelectUI();
    }

    private void ExitMultiSelect(bool refreshCards = true)
    {
        if (!_isMultiSelecting && _multiSelection.Count == 0) return;
        _isMultiSelecting = false;
        _confirmingMultiDelete = false;
        _multiSelection.Clear();
        _multiSelectedRecords.Clear();
        _selectionAnchorId = null;
        _transientShiftMultiSelect = null;
        if (refreshCards) SyncMultiSelectUI();
        ScheduleToolbarCollapse();
    }

    private void ConsumeTransientShiftMultiSelectIfMatching(Guid recordId)
    {
        if (!_isMultiSelecting || _transientShiftMultiSelect is not { } transient) return;
        if (transient.RecordId != recordId || Environment.TickCount64 - transient.TickMs > 600) return;
        ExitMultiSelect();
    }

    private void HandleRecordCardClick(HistoryCard card, int index, bool ctrl, bool shift)
    {
        var wasMultiSelecting = _isMultiSelecting;
        if (!_isMultiSelecting && (ctrl || shift))
        {
            EnterMultiSelect();
        }
        if (!_isMultiSelecting)
        {
            _transientShiftMultiSelect = null;
            Select(index);
            return;
        }
        if (!wasMultiSelecting && shift && !ctrl)
        {
            _transientShiftMultiSelect = (card.Record.Id, Environment.TickCount64);
        }
        else if (_transientShiftMultiSelect?.RecordId != card.Record.Id || ctrl)
        {
            _transientShiftMultiSelect = null;
        }
        if (shift && _selectionAnchorId is { } anchor)
        {
            CheckRange(anchor, card.Id);
        }
        else
        {
            ToggleChecked(card.Record);
        }
        Select(index);
        SyncMultiSelectUI();
    }

    private void ToggleChecked(ClipboardRecord record)
    {
        _confirmingMultiDelete = false;
        if (_multiSelectedRecords.ContainsKey(record.Id))
        {
            _multiSelection.Remove(record.Id);
            _multiSelectedRecords.Remove(record.Id);
        }
        else
        {
            CheckRecord(record, record.Id);
        }
        _selectionAnchorId = record.Id;
    }

    private void CheckRecord(ClipboardRecord record, Guid anchorId)
    {
        if (_multiSelectedRecords.TryAdd(record.Id, record))
        {
            _multiSelection.Add(record.Id);
        }
        _selectionAnchorId = anchorId;
    }

    private void CheckRange(Guid anchorId, Guid targetId)
    {
        var start = _items.FindIndex(i => i.Id == anchorId);
        var end = _items.FindIndex(i => i.Id == targetId);
        if (start < 0 || end < 0)
        {
            if (FindRecord(targetId) is { } r) CheckRecord(r, targetId);
            return;
        }
        _confirmingMultiDelete = false;
        var min = Math.Min(start, end);
        var max = Math.Max(start, end);
        for (var i = min; i <= max; i++)
        {
            if (_items[i] is HistoryCard hc && _multiSelectedRecords.ContainsKey(hc.Id))
            {
                _multiSelection.Remove(hc.Id);
            }
        }
        for (var i = min; i <= max; i++)
        {
            if (_items[i] is HistoryCard hc)
            {
                _multiSelectedRecords[hc.Id] = hc.Record;
                _multiSelection.Add(hc.Id);
            }
        }
        _selectionAnchorId = targetId;
    }

    private bool MultiSelectionFavoritesAll => _multiSelection.Any(id => _multiSelectedRecords.TryGetValue(id, out var r) && !r.IsFavorite);

    private async Task FavoriteMultiSelectionAsync()
    {
        var records = _multiSelection.Select(id => _multiSelectedRecords.GetValueOrDefault(id)).OfType<ClipboardRecord>().ToList();
        if (records.Count == 0) return;
        var favorite = MultiSelectionFavoritesAll;
        try
        {
            await Task.Run(() => _history.SetFavoriteBatch(records, favorite));
            if (_destroying) return;
            ShowBanner(favorite
                ? L($"已收藏 {records.Count} 条记录", $"Starred {records.Count} items")
                : L($"已取消收藏 {records.Count} 条记录", $"Unstarred {records.Count} items"), Icons.Favorite, _palette.Warning);
            ExitMultiSelect();
        }
        catch (Exception error)
        {
            Log.Error("批量收藏失败", error);
            if (!_destroying) ShowBanner(L("无法修改收藏，请检查磁盘空间和文件权限。", "Could not update stars. Check disk space and permissions."), Icons.Warning, _palette.Danger);
        }
    }

    private async Task DeleteMultiSelectionAsync()
    {
        if (_multiSelection.Count == 0) return;
        if (!_confirmingMultiDelete)
        {
            _confirmingMultiDelete = true;
            SyncMultiSelectUI();
            return;
        }
        var records = _multiSelection.Select(id => _multiSelectedRecords.GetValueOrDefault(id)).OfType<ClipboardRecord>().ToList();
        try
        {
            var removed = await Task.Run(() => _history.DeleteBatch(records));
            if (_destroying) return;
            ExitMultiSelect();
            ShowBanner(removed > 0
                ? L($"已删除 {removed} 条记录", removed == 1 ? "Deleted 1 item" : $"Deleted {removed} items")
                : L("没有可删除的记录", "No items to delete"), Icons.Delete, _palette.Danger);
        }
        catch (Exception error)
        {
            Log.Error("批量删除选中记录失败", error);
            if (!_destroying) ShowBanner(L("删除失败，请检查磁盘空间和文件权限。", "Delete failed. Check disk space and permissions."), Icons.Warning, _palette.Danger);
        }
    }

    private void SyncMultiSelectUI()
    {
        if (_standardHeader is null || _multiSelectHeader is null) return;
        _standardHeader.Visibility = _isMultiSelecting ? Visibility.Collapsed : Visibility.Visible;
        _multiSelectHeader.Visibility = _isMultiSelecting ? Visibility.Visible : Visibility.Collapsed;

        foreach (var item in _items)
        {
            if (item is HistoryCard hc)
            {
                var isChecked = _isMultiSelecting ? _multiSelectedRecords.ContainsKey(hc.Id) : (bool?)null;
                hc.SetCheckState(isChecked);
                if (_clothesline && _slotCache.TryGetValue(hc.Id, out var slot))
                {
                    slot.SetChecked(isChecked == true);
                }
            }
        }

        if (_isMultiSelecting)
        {
            var count = _multiSelection.Count;
            _multiCountLabel.Text = L($"已选 {count} 条", $"{count} selected");
            _multiActionsHost.Children.Clear();
            Border addBtn = null!;
            addBtn = ActionPillButton(_palette, L("收藏到", "To Folder"), Icons.Folder, () => ShowAddToFolderFlyout(addBtn, [.. _multiSelection]), enabled: count > 0);
            _multiActionsHost.Children.Add(addBtn);
            _multiActionsHost.Children.Add(ActionPillButton(_palette, L("新建收藏夹", "New Folder"), Icons.FolderAdd, BeginNewGroupFromSelection, enabled: count > 0));
            if (_enqueuePasteQueue is not null && count >= 2)
            {
                Border queueBtn = null!;
                queueBtn = ActionPillButton(_palette, L("顺序粘贴", "Paste Queue"), Icons.Paste, () => ShowPasteQueueFlyout(queueBtn), enabled: count >= 2);
                _multiActionsHost.Children.Add(queueBtn);
            }
            if (DeviceMenu.Button(_deviceBar, _palette, MultiSelectedInOrder, this, () => ExitMultiSelect()) is { } sendButton) _multiActionsHost.Children.Add(sendButton);
            _multiActionsHost.Children.Add(ActionPillButton(_palette, MultiSelectionFavoritesAll ? L("收藏", "Star") : L("取消收藏", "Unstar"), Icons.Favorite, () => _ = FavoriteMultiSelectionAsync(), enabled: count > 0));
            _multiActionsHost.Children.Add(ActionPillButton(_palette, _confirmingMultiDelete ? L($"确认删除 {count} 条", $"Delete {count}") : L("删除", "Delete"), Icons.Delete, () => _ = DeleteMultiSelectionAsync(), danger: true, enabled: count > 0));
            var done = ActionPillButton(_palette, L("完成", "Done"), null, () => ExitMultiSelect(), prominent: true);
            ToolTipService.SetToolTip(done, L("退出多选（Esc）", "Exit Multi-Select (Esc)"));
            _multiActionsHost.Children.Add(done);
        }
        UpdateHitRegion();
    }

    private void UpdateToolbarActionStates()
    {
        var showsHistory = _selectedTab.ShowsHistoryRecords();
        var hasRecord = showsHistory && Selected is not null;
        if (_folderToolbarButton is not null)
        {
            _folderToolbarButton.Opacity = hasRecord ? 1 : 0.42;
            _folderToolbarButton.IsHitTestVisible = hasRecord;
        }
        var canMulti = showsHistory && _items.Any(i => i is HistoryCard);
        if (_multiSelectToolbarButton is not null)
        {
            _multiSelectToolbarButton.Opacity = canMulti ? 1 : 0.42;
            _multiSelectToolbarButton.IsHitTestVisible = canMulti;
        }
        if (_deleteToolbarButton is not null)
        {
            _deleteToolbarButton.Visibility = showsHistory ? Visibility.Visible : Visibility.Collapsed;
            _deleteToolbarButton.IsHitTestVisible = showsHistory;
        }
    }

    private ClipboardRecord? FindRecord(Guid id)
    {
        if (_multiSelectedRecords.TryGetValue(id, out var cached)) return cached;
        return _items.OfType<HistoryCard>().FirstOrDefault(c => c.Id == id)?.Record;
    }
}
