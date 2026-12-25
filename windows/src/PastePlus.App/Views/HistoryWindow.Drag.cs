using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Models;
using PastePlus.Core.Platform;
using PastePlus.Core.Presentation;
using PastePlus.Core.Services;
using PastePlus.Core.Settings;
using PastePlus.Native.Windowing;
using Windows.ApplicationModel.DataTransfer;
using Windows.Graphics;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

/// <summary>
/// 把卡片拖出去：拖到工具栏变成的设备栏上，发给那台设备；拖到其他应用里，对方接收拖放就直接放进去，
/// 不接收时切到落点所在的窗口模拟 Ctrl+V。两种形态共用。
/// </summary>
public sealed partial class HistoryWindow : IDeviceBarHost
{
    private readonly DeviceBar? _deviceBar;
    private readonly RecordDrag _drag;
    /// <summary>变淡了的卡片：它们正跟着光标走。</summary>
    private readonly List<HistoryCard> _liftedCards = [];
    private bool _isAnyCardLifted;
    /// <summary>工具栏里会给设备栏让位的部分。</summary>
    private FrameworkElement? _toolbarContent;

    private bool IsDragging => _drag.IsActive;

    // ───────────── 设备栏 ─────────────

    Palette IDeviceBarHost.Palette => _palette;
    bool IDeviceBarHost.IsPanelShown => IsPanelVisible;
    RectInt32 IDeviceBarHost.PanelFrame => _frame;
    bool IDeviceBarHost.IsCompact => false;
    bool IDeviceBarHost.IsTransparent => _clothesline;
    RectInt32 IDeviceBarHost.ScreenRectFor(FrameworkElement element) => ScreenRectFor(element);

    RectInt32 IDeviceBarHost.ToolbarFrame
    {
        get
        {
            var toolbar = _toolbarContent is { ActualHeight: > 0 } content ? ScreenRectFor(content) : _frame;
            // 晾衣架的工具条只有中间一小条，设备可以用整个宽度。
            return _clothesline ? new RectInt32(_frame.X, toolbar.Y, _frame.Width, toolbar.Height) : toolbar;
        }
    }

    void IDeviceBarHost.CoverToolbar(bool isCovered)
    {
        if (_toolbarContent is { } toolbar) ToolbarCover.Set(toolbar, isCovered);
    }

    FrameworkElement? IDeviceBarHost.CardOf(Guid record) => _items.OfType<HistoryCard>().FirstOrDefault(card => card.Id == record)?.Element;

    /// <summary>发送进度变了，更新那几张卡片上的角标。</summary>
    private void OnDeliveryChanged(OutgoingDelivery delivery)
    {
        if (!IsPanelVisible) return;
        foreach (var record in delivery.Records)
        {
            if (_cardCache.TryGetValue(record, out var card)) card.RefreshOutgoing();
        }
    }

    private List<ClipboardRecord> MultiSelectedInOrder =>
        [.. _multiSelection.Select(id => _multiSelectedRecords.GetValueOrDefault(id)).OfType<ClipboardRecord>()];

    // ───────────── 拎起 ─────────────

    private void AttachDrag(HistoryCard card)
    {
        var element = card.Element;
        element.CanDrag = true;
        if (!_clothesline) element.OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromSeconds(0.18) };
        RecordDragSource.Attach(
            element,
            (id, args) =>
            {
                // 拎起一张已经勾上的卡片时，勾上的都跟着走。
                var isChecked = _isMultiSelecting && _multiSelectedRecords.ContainsKey(card.Id);
                return PrepareDragAsync(id, isChecked ? MultiSelectedInOrder : [card.Record], element, args, card);
            },
            id => ActivateDragSession(id, isFromPopup: false),
            (id, result) => EndDragAsync(id, result, closesFolder: false));
    }

    private async Task<bool> PrepareDragAsync(Guid session, IReadOnlyList<ClipboardRecord> records, FrameworkElement element, DragStartingEventArgs args, HistoryCard? card = null)
    {
        if (_destroying || IsDragging || !IsPanelVisible) return false;
        EndIntro();
        if (card is not null && !_isMultiSelecting && _items.IndexOf(card) is >= 0 and var index) Select(index);
        try
        {
            await _drag.PrepareAsync(session, records, element, args);
        }
        catch (Exception error)
        {
            Log.Error("准备拖拽内容失败", error);
            CancelDragSession(session);
            if (!_destroying) ShowDragFailedBanner();
            return false;
        }
        if (_destroying || !_drag.Matches(session) || !IsPanelVisible)
        {
            CancelDragSession(session);
            return false;
        }
        return true;
    }

    /// <summary>
    /// 拖起来了：原处留一个淡影，设备出现在工具栏上。晾衣架整个变淡，并且暂时不接收鼠标，
    /// 否则落点在面板范围内时下层应用收不到 drop。
    /// </summary>
    private bool ActivateDragSession(Guid session, bool isFromPopup)
    {
        if (_destroying || !_drag.Matches(session) || !IsPanelVisible)
        {
            CancelDragSession(session);
            return false;
        }
        if (!isFromPopup)
        {
            foreach (var record in _drag.Records)
            {
                if (_cardCache.TryGetValue(record.Id, out var card)) SetLifted(card, true);
            }
        }
        if (_clothesline)
        {
            _isAnyCardLifted = true;
            UpdateRailSagTarget(animate: _animations);
            _root.Opacity = 0.25;
            TransparentWindow.SetMouseTransparent(Hwnd, true);
        }
        _drag.Activate(isFromPopup);
        return true;
    }

    private void SetLifted(HistoryCard card, bool isLifted)
    {
        if (_clothesline)
        {
            if (!_slotCache.TryGetValue(card.Id, out var slot)) return;
            slot.SetLifted(isLifted);
            if (!isLifted) slot.ClearPointerState();
        }
        else
        {
            card.Element.Opacity = isLifted ? 0.35 : 1;
        }
        if (isLifted) _liftedCards.Add(card);
    }

    // ───────────── 复位 ─────────────

    private void CancelDragSession(Guid session)
    {
        if (_drag.Matches(session)) ResetDragState();
    }

    private void ResetDragState()
    {
        var hadState = _drag.IsActive || _liftedCards.Count > 0 || _isAnyCardLifted || (_clothesline && _root.Opacity < 1);
        _drag.Reset();
        RestoreLifted(animate: _animations && AppWindow.IsVisible && !_hiding);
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
        if (hadState && !_destroying) DrainPendingReload();
    }

    private void RestoreLifted(bool animate)
    {
        foreach (var card in _liftedCards) SetLifted(card, false);
        _liftedCards.Clear();
        _isAnyCardLifted = false;
        if (!_clothesline) return;
        _root.Opacity = 1;
        TransparentWindow.SetMouseTransparent(Hwnd, false);
        if (_destroying) return;
        UpdateRailSagTarget(animate);
        UpdateHitRegion();
    }

    // ───────────── 落地 ─────────────

    private void ShowDragFailedBanner() => ShowBanner(
        L("无法拖放：原始数据不可用，或文件已被移动或删除。请重新复制后再试。", "Cannot drag: original data is unavailable, or the file was moved or deleted. Copy again and retry."),
        Icons.Warning,
        _palette.Danger);

    private async Task EndDragAsync(Guid session, DataPackageOperation result, bool closesFolder)
    {
        if (_destroying || !_drag.Matches(session)) return;
        var (x, y) = WindowHelper.CursorPosition();
        var folderHwnd = _folderGrid?.Hwnd ?? 0;
        // 晾衣架还不接收鼠标时取落点窗口，否则拿到的会是面板自己或收藏夹弹窗。
        var dropWindow = TransparentWindow.TopLevelWindowAt(x, y);
        var (landing, records) = _drag.End(result, _root.XamlRoot?.RasterizationScale ?? 1);
        RestoreLifted(animate: _animations && AppWindow.IsVisible);
        _folderGrid?.ResetDragVisuals();
        // 取消了就当什么都没发生，收藏夹留着。
        if (closesFolder && landing is not (RecordLanding.Cancelled or RecordLanding.Refused)) _folderGrid?.ClosePopup(refocusParent: false);

        switch (landing)
        {
            case RecordLanding.Sent:
                ExitMultiSelect();
                break;
            case RecordLanding.Refused:
                break;
            case RecordLanding.Accepted:
                ExitMultiSelect();
                ShowBanner(L("已拖放到目标应用", "Dropped into target app"), Icons.Paste, _palette.Accent);
                HideIfLeftBehind();
                break;
            case RecordLanding.Cancelled:
                // 卡片回到原位、工具栏回来，已经看得出是取消了。晾衣架透明，卡片松在下面的应用上，要说一声。
                if (_clothesline) ShowBanner(L("已取消拖放", "Drag canceled"), Icons.Close, _palette.TextMuted);
                break;
            case RecordLanding.Paste when records is not [_]:
                ShowBanner(L("这个应用不能一次接收几条内容，请逐条拖过去", "This app can't take several items at once. Drag them one by one."), Icons.Info, _palette.TextMuted);
                break;
            default:
                // 目标不接收拖放：切到落点所在的窗口模拟粘贴；落点找不到窗口时用当前的粘贴目标兜底。
                await PasteDroppedAsync(records[0], dropWindow != 0 && dropWindow != Hwnd && dropWindow != folderHwnd ? new WindowHandle(dropWindow) : PasteTargetWindow);
                return;
        }
        DrainPendingReload();
    }

    /// <summary>拖动期间面板失去焦点也不收起。对方收下内容后走到了前面，这时再补上。</summary>
    private void HideIfLeftBehind() => SyncHud.RunLater(TimeSpan.FromSeconds(1.2), () =>
    {
        if (!_clothesline && !_destroying && IsPanelVisible && !IsDragging && _settings.Current.AutoHidePanels && !_pasteTarget.CaptureForeground().IsEmpty) Hide();
    });

    private async Task PasteDroppedAsync(ClipboardRecord record, WindowHandle target)
    {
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
            if (_clothesline) RefreshClotheslineAfterDismiss();
        }
        catch (Exception error)
        {
            Log.Error("拖放粘贴失败", error);
            Notice?.Invoke(this, L($"粘贴失败：{error.Message}", $"Paste failed: {error.Message}"));
        }
    }
}
