using PastePlus.Core.Models;
using PastePlus.Sync;

namespace PastePlus.Core.Services;

/// <summary>正在从其他设备接收、先在历史里占着位置的一份内容。只在界面线程上使用。</summary>
public sealed class IncomingTransfer
{
    internal IncomingTransfer(SyncTransferStatus status)
    {
        var kind = status.Summary.Kind switch
        {
            SyncClipKind.Text => ClipboardKind.Text,
            SyncClipKind.Image => ClipboardKind.Image,
            _ => ClipboardKind.File,
        };
        Item = new IncomingHistoryItem(kind, SyncHud.Label(status.Summary), SyncController.Source(status.Origin), DateTimeOffset.UtcNow);
        Status = status;
    }

    public IncomingHistoryItem Item { get; }
    public SyncTransferStatus Status { get; internal set; }

    /// <summary>已经到齐，正在写进历史。</summary>
    internal bool HasArrived { get; set; }

    public bool IsWaiting => Status.Phase == SyncTransferPhase.Waiting;
    public string Title => IsWaiting ? L("等待继续", "Waiting") : L("正在接收", "Receiving");
    public string Percent => $"{(int)(SyncHud.Fraction(Status) * 100)}%";
}
