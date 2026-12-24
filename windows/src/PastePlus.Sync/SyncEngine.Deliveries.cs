namespace PastePlus.Sync;

/// <summary>用户指定发给某一台设备的一份内容。</summary>
internal sealed class SyncDelivery(SyncOutgoingStore.Entry entry, SyncDeliveryStatus status)
{
    public SyncOutgoingStore.Entry Entry { get; } = entry;
    public SyncDeliveryStatus Status { get; set; } = status;

    /// <summary>对方上一次有消息的时间。</summary>
    public double TouchedAt { get; set; } = SyncClock.Now;
    public SyncTransferPace Pace { get; } = new();

    /// <summary>对方断开以后等多久。文件只记了路径，可以等久一点；其他内容占着内存。</summary>
    public double Patience => Entry.Blobs.Count == 0 || Entry.BytesInMemory > 0 ? SyncEngine.CatchUpWindow : SyncEngine.ContentLifetime;
}

/// <summary>
/// 指定发给一台设备。
///
/// 和平时的同步分开：不算本机的新复制，别的设备收不到，连上以后也不会补给别人。
/// 收到的一方当作最新的内容，不受大小限制，并且一直回报收到了多少、最后有没有收全。
/// </summary>
public sealed partial class SyncEngine
{
    private const int RememberedOutcomes = 64;

    /// <summary>指定发给某一台设备、还没有结果的内容。</summary>
    private readonly SortedDictionary<SyncTimestamp, SyncDelivery> _deliveries = [];

    /// <summary>别的设备指定发来的内容最后怎么样了。对方没听到时会再问。</summary>
    private readonly Queue<SyncDirectReport> _directOutcomes = [];

    // MARK: 发送

    /// <summary>
    /// 把一份内容发给一台设备，不管「发送」开关是不是开着。之后的情况都通过 <see cref="SyncEvent.DeliveryChanged"/> 报告。
    /// </summary>
    /// <param name="token">由调用方决定，用来认出这次发送。</param>
    public void Deliver(SyncLocalClip clip, string device, Guid token) => Queue.Post(() =>
    {
        var status = new SyncDeliveryStatus(token, device);
        if (!_isRunning || _peers.GetValueOrDefault(device) is not { Main: { } link } peer)
        {
            Emit(new SyncEvent.DeliveryChanged(status with { Phase = SyncDeliveryPhase.Failed, Failure = SyncError.Closed }));
            return;
        }
        var id = _policy.StartDelivery(clip.Fingerprint, SyncClock.Now, SyncClock.WallMillis);
        var entry = Pack(clip, id, isDirect: true);
        status = status with { Total = entry.Blobs.Sum(blob => blob.Reference.Size) };
        _deliveries[id] = new SyncDelivery(entry, status);
        Log($"delivering {status.Total} bytes to {device}");
        SaveSoon();
        Emit(new SyncEvent.DeliveryChanged(status));
        Send(new SyncClipMessage(entry.Event, entry.Body), link);
        // 对方可能刚睡着，这时看起来还连着。马上问一声，免得用户干等。
        Probe(link, peer);
    });

    public void CancelDelivery(Guid token) => Queue.Post(() =>
    {
        foreach (var id in _deliveries.Where(item => item.Value.Status.Id == token).Select(item => item.Key).ToList()) CancelDelivery(id);
    });

    private void CancelDelivery(SyncTimestamp id)
    {
        if (!_deliveries.TryGetValue(id, out var delivery)) return;
        FinishDelivery(id, SyncDeliveryPhase.Cancelled);
        if (_peers.GetValueOrDefault(delivery.Status.DeviceId) is not { } peer) return;
        if (peer.Main is { } link) Send(SyncDirectReport.Create(id, SyncDirectState.Cancelled), link); else peer.Cancelled.Add(id);
    }

    private void CancelDeliveries()
    {
        foreach (var id in _deliveries.Keys.ToList()) CancelDelivery(id);
    }

    private void FailDeliveries(string device)
    {
        foreach (var id in DeliveriesTo(device).Select(item => item.Key).ToList()) FinishDelivery(id, SyncDeliveryPhase.Failed, SyncError.Closed);
    }

    private void ExpireDeliveries(double now)
    {
        foreach (var id in _deliveries.Where(item => now - item.Value.TouchedAt > item.Value.Patience).Select(item => item.Key).ToList())
        {
            FinishDelivery(id, SyncDeliveryPhase.Failed, SyncError.TimedOut);
        }
    }

    private IEnumerable<KeyValuePair<SyncTimestamp, SyncDelivery>> DeliveriesTo(string device) =>
        _deliveries.Where(item => item.Value.Status.DeviceId == device);

    private void FinishDelivery(SyncTimestamp id, SyncDeliveryPhase phase, SyncError? failure = null)
    {
        if (!_deliveries.Remove(id, out var delivery)) return;
        if (phase == SyncDeliveryPhase.Delivered) delivery.Status = delivery.Status with { Completed = delivery.Status.Total };
        Update(delivery, phase, failure);
        Log($"delivery to {delivery.Status.DeviceId} ended: {phase} {failure}");
    }

    private void Update(SyncDelivery delivery, SyncDeliveryPhase phase, SyncError? failure = null)
    {
        var speed = phase == SyncDeliveryPhase.Running ? delivery.Pace.BytesPerSecond(SyncClock.Now) : null;
        delivery.Status = delivery.Status with { Phase = phase, Failure = failure, BytesPerSecond = speed };
        Emit(new SyncEvent.DeliveryChanged(delivery.Status));
    }

    private void PauseDeliveries(string device)
    {
        foreach (var (_, delivery) in DeliveriesTo(device).Where(item => item.Value.Status.Phase == SyncDeliveryPhase.Running)) Update(delivery, SyncDeliveryPhase.Waiting);
    }

    /// <summary>重新连上了：没有结果的再说一遍。对方已经在收的话，会接着收，不会从头来。</summary>
    private void ResumeDeliveries(SyncPeer peer, SyncLink link)
    {
        foreach (var id in peer.Cancelled) Send(SyncDirectReport.Create(id, SyncDirectState.Cancelled), link);
        peer.Cancelled.Clear();
        foreach (var (_, delivery) in DeliveriesTo(peer.Id).ToList())
        {
            delivery.TouchedAt = SyncClock.Now;
            Send(new SyncClipMessage(delivery.Entry.Event, delivery.Entry.Body), link);
            Update(delivery, SyncDeliveryPhase.Running);
        }
    }

    private SyncOutgoingBlob? DeliveredBlob(string id) =>
        _deliveries.Values.SelectMany(delivery => delivery.Entry.Blobs).FirstOrDefault(blob => blob.Reference.Id == id);

    // MARK: 两边互相告诉进展

    private void Receive(SyncDirectReport report, string device)
    {
        if (!_deliveries.TryGetValue(report.Id, out var delivery) || delivery.Status.DeviceId != device)
        {
            if (report.Id.Device == device && report.State == SyncDirectState.Cancelled) WithdrawArrival(report.Id);
            return;
        }
        var now = SyncClock.Now;
        switch (report.State)
        {
            case SyncDirectState.Running:
                delivery.TouchedAt = now;
                var completed = Math.Min(Math.Max(delivery.Status.Completed, report.Received ?? 0), delivery.Status.Total);
                delivery.Status = delivery.Status with { Completed = completed };
                delivery.Pace.Note(completed, now);
                Update(delivery, SyncDeliveryPhase.Running);
                break;
            case SyncDirectState.Done:
                _policy.DidDeliver(delivery.Entry.Event.Fingerprint, now);
                FinishDelivery(report.Id, SyncDeliveryPhase.Delivered);
                break;
            case SyncDirectState.Declined:
                FinishDelivery(report.Id, SyncDeliveryPhase.Declined);
                break;
            case SyncDirectState.Cancelled:
                FinishDelivery(report.Id, SyncDeliveryPhase.CancelledByPeer);
                break;
            case SyncDirectState.Failed:
                FinishDelivery(report.Id, SyncDeliveryPhase.Failed, report.Error);
                break;
        }
    }

    // MARK: 接收

    private void ReceiveDirect(SyncClipMessage message, string device, SyncLink link)
    {
        var clip = message.Event;
        // 断开后重新连上，对方会把没有结果的再说一遍。
        if (_transfers.Values.FirstOrDefault(item => item.Directs.Contains(clip.Id)) is { } known)
        {
            TellSender(known);
            return;
        }
        if (_directOutcomes.FirstOrDefault(outcome => outcome.Id == clip.Id) is { } told)
        {
            Send(told, link);
            return;
        }
        if (!_preferences.Receives)
        {
            _policy.Observe(clip.Id);
            Conclude([clip.Id], device, SyncDirectState.Declined);
            return;
        }
        if (SyncClipDraft.Read(clip, message.Body) is not { } draft)
        {
            Conclude([clip.Id], device, SyncDirectState.Failed, SyncError.Malformed);
            return;
        }
        _policy.AcceptDelivery(clip.Id, clip.Fingerprint, SyncClock.Now);
        _currentArrival = clip;
        SaveSoon();
        // 同一份内容正在自动同步过来：并到一起，不传两遍。
        if (_transfers.Values.FirstOrDefault(item => item.PeerId == device && item.Event.Fingerprint == clip.Fingerprint) is { } running)
        {
            _policy.AcceptDelivery(running.Event.Id, clip.Fingerprint, SyncClock.Now);
            running.Directs.Add(clip.Id);
            running.Status = running.Status with { IsDirect = true };
            Report(running, running.Status.Phase, isForced: true);
            return;
        }
        foreach (var id in _offers.Where(offer => offer.Value.Event.Fingerprint == clip.Fingerprint).Select(offer => offer.Key).ToList()) WithdrawOffer(id);
        var transfer = new SyncTransfer(clip, draft, device, OriginOf(clip), isRequested: false);
        transfer.Directs.Add(clip.Id);
        transfer.Status = transfer.Status with { IsDirect = true };
        if (draft.TransferSize > 0 && _lastLocal is { } local && local.Fingerprint == clip.Fingerprint && draft.IsCoveredBy(local.Content))
        {
            Deliver(local.Content, transfer);
        }
        else
        {
            Begin(transfer);
        }
    }

    /// <summary>发送的一方不发了。</summary>
    private void WithdrawArrival(SyncTimestamp id)
    {
        if (_transfers.Values.FirstOrDefault(item => item.Directs.Contains(id)) is not { } transfer) return;
        transfer.Directs.Remove(id);
        // 自动同步也在传同一份的话，那边照常传完。
        if (transfer.Event.Id == id) Cancel(transfer);
    }

    /// <summary>告诉发送的一方收到了多少。</summary>
    private void TellSender(SyncTransfer transfer)
    {
        if (_peers.GetValueOrDefault(transfer.PeerId)?.Main is not { } link) return;
        foreach (var id in transfer.Directs) Send(SyncDirectReport.Create(id, SyncDirectState.Running, transfer.Status.Completed), link);
    }

    /// <summary>告诉发送的一方结果，并且记着：它没听到的话还会再问。</summary>
    private void Conclude(IReadOnlyList<SyncTimestamp> ids, string device, SyncDirectState state, SyncError? error = null)
    {
        foreach (var id in ids)
        {
            var report = SyncDirectReport.Create(id, state, error: error);
            _directOutcomes.Enqueue(report);
            if (_directOutcomes.Count > RememberedOutcomes) _directOutcomes.Dequeue();
            if (_peers.GetValueOrDefault(device)?.Main is { } link) Send(report, link);
        }
    }
}
