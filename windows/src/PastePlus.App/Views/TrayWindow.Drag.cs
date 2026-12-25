using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Models;
using PastePlus.Core.Platform;
using PastePlus.Core.Services;
using PastePlus.Native.Windowing;
using Windows.ApplicationModel.DataTransfer;
using Windows.Graphics;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

/// <summary>把一行或一张图拖出去：拖到顶部变成的设备栏上，发给那台设备；拖到其他应用里就放进去。</summary>
internal sealed partial class TrayWindow
{
    private readonly DeviceBar? _deviceBar;
    private readonly RecordDrag _drag;
    /// <summary>变淡了的那一行，它正跟着光标走。</summary>
    private Button? _lifted;
    /// <summary>标签和搜索框，会给设备栏让位。</summary>
    private FrameworkElement? _toolbarContent;
    /// <summary>每一行右下角的发送进度。图片格子的进度由卡片自己显示。</summary>
    private readonly Dictionary<Guid, OutgoingBadge> _outgoing = [];

    // ───────────── 设备栏 ─────────────

    Palette IDeviceBarHost.Palette => _palette;
    bool IDeviceBarHost.IsPanelShown => IsPanelVisible;
    RectInt32 IDeviceBarHost.PanelFrame => new(AppWindow.Position.X, AppWindow.Position.Y, AppWindow.Size.Width, AppWindow.Size.Height);
    RectInt32 IDeviceBarHost.ToolbarFrame => ScreenRectFor(_toolbarContent!);
    bool IDeviceBarHost.IsCompact => true;
    bool IDeviceBarHost.IsTransparent => false;
    RectInt32 IDeviceBarHost.ScreenRectFor(FrameworkElement element) => ScreenRectFor(element);

    void IDeviceBarHost.CoverToolbar(bool isCovered)
    {
        if (_toolbarContent is { } toolbar) ToolbarCover.Set(toolbar, isCovered);
    }

    FrameworkElement? IDeviceBarHost.CardOf(Guid record) => _itemRecords.FindIndex(item => item?.Id == record) is >= 0 and var index ? _items[index] : null;

    /// <summary>发送进度变了，更新那几行。</summary>
    private void OnDeliveryChanged(OutgoingDelivery delivery)
    {
        if (_destroying || !AppWindow.IsVisible) return;
        foreach (var record in delivery.Records)
        {
            if (_outgoing.TryGetValue(record, out var badge)) badge.Refresh();
            _imageCards.FirstOrDefault(card => card.Id == record)?.RefreshOutgoing();
        }
    }

    private Grid WithOutgoingBadge(Guid record, UIElement content)
    {
        var badge = new OutgoingBadge(_palette, _sync!, record, isCompact: true);
        badge.Element.Margin = new Thickness(0, 0, -2, -2);
        badge.Refresh();
        _outgoing[record] = badge;
        return new Grid { Children = { content, badge.Element } };
    }

    // ───────────── 拎起 ─────────────

    private void AttachDrag(Button button, ClipboardRecord record)
    {
        button.OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromSeconds(0.18) };
        RecordDragSource.Attach(
            button,
            (session, args) => PrepareDragAsync(session, record, button, args),
            session => ActivateDrag(session, isFromPopup: false, button),
            (session, result) => EndDragAsync(session, result, closesFolder: false),
            allowsTouch: false); // 手指在列表上是滚动，发送走长按菜单
    }

    private async Task<bool> PrepareDragAsync(Guid session, ClipboardRecord record, FrameworkElement element, DragStartingEventArgs args)
    {
        if (_destroying || _drag.IsActive || _menuOpen || !AppWindow.IsVisible) return false;
        try
        {
            await _drag.PrepareAsync(session, [record], element, args);
        }
        catch (Exception error)
        {
            Log.Error("准备拖拽内容失败", error);
            CancelDrag(session);
            if (!_destroying)
            {
                ShowBanner(L("无法拖放：原始数据不可用，或文件已被移动或删除。请重新复制后再试。", "Cannot drag: original data is unavailable, or the file was moved or deleted. Copy again and retry."), Icons.Warning, _palette.Danger);
            }
            return false;
        }
        if (!_destroying && _drag.Matches(session) && AppWindow.IsVisible) return true;
        CancelDrag(session);
        return false;
    }

    /// <summary>拖起来了：原处留一个淡影，设备出现在顶部。</summary>
    private bool ActivateDrag(Guid session, bool isFromPopup, Button? button = null)
    {
        if (_destroying || !_drag.Matches(session) || !AppWindow.IsVisible)
        {
            CancelDrag(session);
            return false;
        }
        _lifted = button;
        if (button is not null) button.Opacity = 0.35;
        _drag.Activate(isFromPopup);
        return true;
    }

    // ───────────── 复位 ─────────────

    private void CancelDrag(Guid session)
    {
        if (_drag.Matches(session)) ResetDragState();
    }

    private void ResetDragState()
    {
        _drag.Reset();
        PutDown();
        DrainPendingReload();
    }

    private void PutDown()
    {
        if (_lifted is { } button) button.Opacity = 1;
        _lifted = null;
        _folderGrid?.ResetDragVisuals();
    }

    /// <summary>菜单开着或者正在拖动时不重建列表，结束后补上。</summary>
    private void DrainPendingReload()
    {
        if (!_pendingReload || _menuOpen || _drag.IsActive || _destroying) return;
        var keep = _pendingKeepSelection;
        _pendingReload = false;
        _pendingKeepSelection = false;
        DispatcherQueue.TryEnqueue(() => Reload(keep));
    }

    // ───────────── 落地 ─────────────

    private async Task EndDragAsync(Guid session, DataPackageOperation result, bool closesFolder)
    {
        if (_destroying || !_drag.Matches(session)) return;
        var (x, y) = WindowHelper.CursorPosition();
        var folderHwnd = _folderGrid?.Hwnd ?? 0;
        var dropWindow = TransparentWindow.TopLevelWindowAt(x, y);
        var (landing, records) = _drag.End(result, _root.XamlRoot?.RasterizationScale ?? 1);
        PutDown();
        // 取消了就当什么都没发生，收藏夹留着。
        if (closesFolder && landing is not (RecordLanding.Cancelled or RecordLanding.Refused)) _folderGrid?.ClosePopup(refocusParent: false);
        switch (landing)
        {
            case RecordLanding.Accepted:
                ShowBanner(L("已拖放到目标应用", "Dropped into target app"), Icons.Paste, _palette.Accent);
                HideIfLeftBehind();
                break;
            case RecordLanding.Paste:
                // 目标不接收拖放：切到落点所在的窗口模拟粘贴。
                if (dropWindow != 0 && dropWindow != Hwnd && dropWindow != folderHwnd) _target = new WindowHandle(dropWindow);
                await PasteAsync(records[0]);
                return;
        }
        DrainPendingReload();
    }

    /// <summary>拖动期间失去焦点也不收起。对方收下内容后走到了前面，这时再补上。</summary>
    private void HideIfLeftBehind() => SyncHud.RunLater(TimeSpan.FromSeconds(1.2), () =>
    {
        if (!_destroying && AppWindow.IsVisible && !_drag.IsActive && !_menuOpen && !_pasteTarget.CaptureForeground().IsEmpty) Hide();
    });
}
