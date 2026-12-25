using System.Globalization;
using System.Text;

namespace PastePlus.Sync;

/// <summary>收到的事件拆开、检查过之后的样子。</summary>
/// <param name="TransferSize">需要另外去取的字节数。</param>
internal sealed record SyncClipDraft(IReadOnlyList<SyncClipDraft.Part> Parts, SyncClipKind Kind, SyncClipSummary Summary, long TransferSize)
{
    /// <param name="Inline">随事件一起到的内容；没有就要按 <paramref name="Blob"/> 去取。</param>
    /// <param name="Files">只有文件才有。</param>
    public sealed record Part(string Type, byte[]? Inline, SyncBlobReference? Blob, IReadOnlyList<SyncFileItem>? Files = null);

    /// <summary>
    /// 事件来自自己的设备，但仍然逐项检查：长度要对得上，清单不能超限，不认识的类型直接跳过。
    /// 内容有问题时抛 <see cref="SyncError.Malformed"/>，没有能用的内容时返回 null。
    /// </summary>
    public static SyncClipDraft? Read(SyncClipEvent clip, byte[] body)
    {
        var reader = new SyncByteReader(body);
        List<Part> parts = [];
        SyncClipKind? kind = null;
        IReadOnlyList<SyncFileItem> files = [];
        foreach (var item in clip.Representations.Take(16))
        {
            var inline = item.Length is { } length ? reader.Take(length).ToArray() : null;
            Require(item.Blob is null or { IsValid: true });
            if (item.Type == SyncFormat.FileList)
            {
                Require(item.Files is { Count: > 0 and <= SyncProtocol.MaximumFileItems } && files.Count == 0
                    && item.Files.All(file => file.Size is >= 0 and < 1L << 50));
                files = item.Files!;
                Require((item.Blob?.Size ?? inline?.Length ?? 0) == files.Sum(file => file.StreamSize));
                parts.Add(new Part(item.Type, item.Blob is null ? inline ?? [] : null, item.Blob, files));
                kind ??= SyncClipKind.Files;
            }
            else if (IsUsable(item.Type))
            {
                // 要整份放进内存的内容，不接受离谱的大小。
                Require(inline is not null || item.Blob is { Size: <= 1 << 30 });
                parts.Add(new Part(item.Type, inline, inline is null ? item.Blob : null));
                kind ??= item.Type.StartsWith("image/", StringComparison.Ordinal) ? SyncClipKind.Image : SyncClipKind.Text;
            }
        }
        if (kind is not { } first) return null;
        var size = parts.Sum(part => part.Blob?.Size ?? 0);
        var tops = files.Where(file => file.IsTopLevel).Select(file => file.Path).ToList();
        return new SyncClipDraft(parts, first, new SyncClipSummary(first, size > 0 ? size : body.Length, [.. tops.Take(3)], tops.Count), size);

        static void Require(bool condition)
        {
            if (!condition) throw new SyncException(SyncError.Malformed);
        }
    }

    /// <summary>需要另外去取的部分，本机手里的这份是不是都有。</summary>
    public bool IsCoveredBy(SyncClipContent content) => Parts.All(part => part.Files is null && (part.Blob is not { } blob || part.Type switch
    {
        // 指纹不计较换行和首尾空白，所以还要看长度。
        SyncFormat.Text => content.Text is { } text && Encoding.UTF8.GetByteCount(text) == blob.Size,
        SyncFormat.Html => content.Html is not null,
        SyncFormat.Rtf => content.Rtf is not null,
        _ => part.Type.StartsWith("image/", StringComparison.Ordinal) && content.Image is not null,
    }));

    private static bool IsUsable(string type) =>
        type is SyncFormat.Text or SyncFormat.Html or SyncFormat.Rtf or SyncFormat.Url or SyncFormat.Native
        || type.StartsWith("image/", StringComparison.Ordinal);
}

/// <summary>一份正在取的内容落在哪里。只在引擎的文件队列上使用。</summary>
internal sealed class SyncTransferSink(SyncFileReceiver? receiver, long size = 0)
{
    private byte[] _data = receiver is null ? new byte[size] : [];
    private int _filled;

    public void Write(ReadOnlySpan<byte> chunk)
    {
        if (receiver is not null)
        {
            receiver.Write(chunk);
            return;
        }
        chunk.CopyTo(_data.AsSpan(_filled));
        _filled += chunk.Length;
    }

    public byte[] Data => _data;

    public IReadOnlyList<string> Finish() => receiver?.Finish() ?? [];

    public void Discard()
    {
        receiver?.Discard();
        _data = [];
    }
}

/// <summary>正在从另一台设备取的一次复制。</summary>
internal sealed class SyncTransfer(SyncClipEvent clip, SyncClipDraft draft, string peerId, SyncClipOrigin origin, bool isRequested)
{
    public sealed record PendingBlob(SyncBlobReference Blob, SyncClipDraft.Part Part, SyncTransferSink Sink);

    public SyncClipEvent Event { get; } = clip;
    public SyncClipDraft Draft { get; } = draft;
    public string PeerId { get; } = peerId;

    /// <summary>由用户点了「接收」。</summary>
    public bool IsRequested { get; } = isRequested;

    /// <summary>对方指定发来的编号，每一个都要回报结果。平时的同步是空的。</summary>
    public List<SyncTimestamp> Directs { get; } = [];

    public SyncTransferStatus Status { get; set; } = new(
        clip.Id, origin, draft.Summary, Completed: 0, BytesPerSecond: null, SyncTransferPhase.Running, Failure: null, isRequested);

    /// <summary>不大，不值得为它另开一条连接。</summary>
    public bool IsSmall => Draft.TransferSize <= 64 << 10;

    public double StartedAt { get; } = SyncClock.Now;

    /// <summary>开始等待对方上线的时间。</summary>
    public double? WaitingSince { get; set; }

    /// <summary>收到的文件放在这个名字的文件夹里。</summary>
    public string Folder { get; } = DateTime.Now.ToString("yyyyMMdd-HHmmss", CultureInfo.InvariantCulture) + "-" + SyncBytes.RandomId()[..6];

    /// <summary>要另外去取的内容，一份取完再取下一份。准备好之前是空的。</summary>
    public IReadOnlyList<PendingBlob> Jobs { get; set; } = [];
    public int Current { get; set; }

    /// <summary>正在取的那一份。</summary>
    public PendingBlob? Job => Current < Jobs.Count ? Jobs[Current] : null;

    public long NextRequest { get; set; }
    public long NextArrival { get; set; }

    /// <summary>已经收到、还没写进磁盘的块数。</summary>
    public int Unwritten { get; set; }

    /// <summary>收齐了的那些块一共多少字节。</summary>
    public long Arrived { get; set; }

    public SyncTransferPace Pace { get; } = new();
    public SyncLink? Link { get; set; }
    public SyncDelayedAction? Fallback { get; set; }
    public bool IsOver { get; set; }
    public double ReportedAt { get; set; }
    public double ToldAt { get; set; }
}

public sealed partial class SyncEngine
{
    private readonly SyncOutgoingStore _outgoing = new();
    private readonly Dictionary<SyncTimestamp, SyncTransfer> _transfers = [];
    private readonly Dictionary<SyncTimestamp, (SyncClipEvent Event, SyncClipDraft Draft, string PeerId, double OfferedAt)> _offers = [];
    /// <summary>当前内容如果是其他设备复制的，这里记着是哪一次。</summary>
    private SyncClipEvent? _currentArrival;
    /// <summary>本机剪贴板上最近一次出现的内容。文件不记：别的工具搬来的可能只是个空壳。</summary>
    private SyncLocalClip? _lastLocal;
    /// <summary>收到的复制一份一份来，不打乱先后。</summary>
    private Task _checking = Task.CompletedTask;

    // MARK: 发送

    /// <summary>本机剪贴板上有了新的内容。是否真的发送由防循环规则决定，返回时已经决定好了。</summary>
    public Task<SyncPublication> PublishAsync(SyncLocalClip clip) => Queue.InvokeAsync(() => Send(clip));

    /// <summary>写入剪贴板之前问一声：这次复制还是最新的吗？取大内容要花时间，这期间可能又有了新的复制。</summary>
    public Task<bool> IsCurrentAsync(SyncTimestamp id) => Queue.InvokeAsync(() => _policy.IsCurrent(id));

    private SyncClipOrigin OriginOf(SyncClipEvent clip) => new(clip.Id.Device, NameOf(clip.Id.Device), clip.Source.App, clip.Source.Id);

    private SyncPublication Send(SyncLocalClip clip)
    {
        if (!_isRunning) return new SyncPublication();
        _lastLocal = clip.Content.Kind == SyncClipKind.Files ? null : clip;
        var decision = _policy.DecideLocal(clip.Fingerprint, clip.Presence, clip.CapturedAt, SyncClock.WallMillis, out var reason);
        var origin = _currentArrival is { } arrival && arrival.Fingerprint == clip.Fingerprint ? OriginOf(arrival) : null;
        FinishTransfers(clip.Fingerprint, clip.Content);
        if (decision is not { } id)
        {
            Log($"kept a local copy: {reason}");
            if (_preferences.Sends && reason == SyncSkipReason.CarriedByAnotherTool) NoticeCarrier();
            if (_preferences.Sends && reason == SyncSkipReason.StartedPause) Emit(new SyncEvent.Notice(SyncNoticeKind.SendingPaused));
            return new SyncPublication(Origin: origin);
        }
        if (origin is null) _currentArrival = null;
        // 就算关闭了发送，本机的复制也算最新内容。正在传的旧内容照常传完，只进历史，不会把它盖掉。
        if (clip.Content.Kind == SyncClipKind.Files) WithdrawOffers(id);
        SaveSoon();
        if (!_preferences.Sends || Vault.State.Devices.Count == 0) return new SyncPublication(Origin: origin);
        var entry = Pack(clip, id);
        _outgoing.Add(entry);
        foreach (var link in MainLinks()) Send(new SyncClipMessage(entry.Event, entry.Body), link);
        return new SyncPublication(IsSent: true, origin);
    }

    /// <summary>走组网工具时一秒可能只有几 KB，随事件一起发的话，对方要等全部收完才知道有东西来了，所以只放一个来回就能送到的。</summary>
    private int InlineBudget => Configuration.InlineBudget
        ?? (MainLinks().Exists(link => SyncAddress.Kind(link.RemoteHost ?? "") == SyncNetworkKind.Overlay) ? 12 << 10 : SyncProtocol.InlineBudget);

    private SyncOutgoingStore.Entry Pack(SyncLocalClip clip, SyncTimestamp id, bool isDirect = false)
    {
        var budget = InlineBudget;
        List<SyncRepresentation> representations = [];
        List<SyncOutgoingBlob> blobs = [];
        using var body = new MemoryStream();
        // 主要内容排在最前面，对方据此决定记成哪一类。
        var content = clip.Content;
        if (content.Kind == SyncClipKind.Image) Add(content.Image?.Type, content.Image?.Data);
        if (clip.Manifest is { } manifest)
        {
            if (clip.InlineFiles is { } small && small.Length <= budget)
            {
                body.Write(small);
                representations.Add(new SyncRepresentation(SyncFormat.FileList, small.Length, Files: manifest.Items));
            }
            else
            {
                var blob = SyncBlobReference.Create(manifest.TotalSize);
                blobs.Add(new SyncOutgoingBlob(blob, Data: null, manifest));
                representations.Add(new SyncRepresentation(SyncFormat.FileList, Blob: blob, Files: manifest.Items));
            }
        }
        Add(SyncFormat.Text, Utf8(content.Text));
        Add(SyncFormat.Html, content.Html);
        Add(SyncFormat.Rtf, content.Rtf);
        Add(SyncFormat.Url, Utf8(content.Url));
        if (content.Kind != SyncClipKind.Image) Add(content.Image?.Type, content.Image?.Data);
        Add(SyncFormat.Native, content.Native);
        return new SyncOutgoingStore.Entry(
            new SyncClipEvent(id, clip.Fingerprint, representations, new SyncClipSource(clip.Application), isDirect ? true : null), body.ToArray(), SyncClock.Now, blobs,
            takers: _peers.Values.Where(peer => peer.Main is not null).Select(peer => peer.Id));

        static byte[]? Utf8(string? text) => text is null ? null : Encoding.UTF8.GetBytes(text);

        void Add(string? type, byte[]? data)
        {
            if (type is null || data is not { Length: > 0 }) return;
            if (body.Length + data.Length <= budget)
            {
                body.Write(data);
                representations.Add(new SyncRepresentation(type, data.Length));
                return;
            }
            var blob = SyncBlobReference.Create(data.Length);
            blobs.Add(new SyncOutgoingBlob(blob, data, Manifest: null));
            representations.Add(new SyncRepresentation(type, Blob: blob));
        }
    }

    /// <summary>刚连上的设备来要最近的一次复制。只有最初复制的那台设备会回应，收到的内容从不转发。</summary>
    private void Resend(SyncTimestamp id, SyncLink link)
    {
        if (!_preferences.Sends || _outgoing.Find(id) is not { } entry) return;
        if (link.PeerId is { } device) _outgoing.Resent(entry, device, SyncClock.Now);
        Send(new SyncClipMessage(entry.Event, entry.Body), link);
    }

    private void Serve(SyncFetch fetch, SyncLink link)
    {
        if ((_outgoing.Blob(fetch.Blob) ?? DeliveredBlob(fetch.Blob)) is not { } blob || fetch.Index < 0 || fetch.Index >= blob.Reference.ChunkCount)
        {
            link.SendMissingChunk(fetch.Blob, fetch.Index);
            return;
        }
        var now = SyncClock.Now;
        if (link.PeerId is { } device && _outgoing.Served(blob.Reference, fetch.Index, device, now) is { } completed) _policy.DidArrive(completed, now);
        _files.Post(() =>
        {
            try
            {
                var frame = blob.ChunkFrame(fetch.Index);
                Queue.Post(() => link.SendChunk(frame));
            }
            catch (SyncException)
            {
                // 文件在发送途中被改动或删除了，告诉对方已经没有这份内容。
                Queue.Post(() => link.SendMissingChunk(fetch.Blob, fetch.Index));
            }
        });
    }

    private void ExpireOutgoing(double now)
    {
        _outgoing.Expire(now);
        ExpireDeliveries(now);
        foreach (var id in _offers.Where(offer => now - offer.Value.OfferedAt > CatchUpWindow).Select(offer => offer.Key).ToList()) WithdrawOffer(id);
        foreach (var transfer in _transfers.Values.Where(transfer => now - transfer.WaitingSince > Configuration.Timing.TransferPatience).ToList())
        {
            End(transfer, SyncTransferPhase.Failed, SyncError.TimedOut);
        }
    }

    // MARK: 接收

    private void Receive(SyncClipMessage message, string id, SyncLink link)
    {
        // 只接受最初复制的那台设备自己发来的。
        var clip = message.Event;
        if (clip.Id.Device != id) return;
        Send(new SyncAck(clip.Id), link);
        if (clip.Direct == true)
        {
            ReceiveDirect(message, id, link);
            return;
        }
        if (!_preferences.Receives)
        {
            Log($"ignored a copy from {id}: receiving is off");
            _policy.Observe(clip.Id);
            return;
        }
        var decision = _policy.DecideRemote(clip.Id, clip.Fingerprint, SyncClock.Now);
        if (decision == SyncRemoteDecision.Duplicate) return;
        SaveSoon();
        if (SyncClipDraft.Read(clip, message.Body) is not { } draft) return;
        switch (decision)
        {
            case SyncRemoteDecision.Write:
                _currentArrival = clip;
                break;
            case SyncRemoteDecision.Original:
                // 别的工具抢先把它搬到了本机，刚才被当成了本机的复制。接着往下走，把来源改过来。
                if (_lastLocal?.Fingerprint != clip.Fingerprint && draft.Kind != SyncClipKind.Files) return;
                _currentArrival = clip;
                Accept(clip, draft, id, isNewest: false);
                return;
            case SyncRemoteDecision.Again:
                if (_transfers.Values.Any(transfer => transfer.Event.Fingerprint == clip.Fingerprint && transfer.WaitingSince is null)) return;
                var (key, offer) = _offers.FirstOrDefault(offer => offer.Value.Event.Fingerprint == clip.Fingerprint);
                if (offer.Event is null) break;
                _offers[key] = offer with { OfferedAt = SyncClock.Now };
                return;
            case SyncRemoteDecision.HistoryOnly:
                // 本机的复制在外面转了一圈又回来，历史里已经有了。
                if (!_outgoing.Entries.Any(entry => entry.Event.Fingerprint == clip.Fingerprint)) Accept(clip, draft, id, isNewest: false);
                return;
        }
        _checking = AcceptUnlessHereAsync(_checking, clip, draft, id);
    }

    /// <summary>剪贴板上可能已经是这份内容：本机的复制被别的工具搬到那台设备，又当成那边的新复制发了回来。不用再收，也不提示。</summary>
    private async Task AcceptUnlessHereAsync(Task previous, SyncClipEvent clip, SyncClipDraft draft, string id)
    {
        // 前一份没问成，不影响后面的。
        await previous.ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);
        var isHere = await Configuration.IsOnClipboard(clip.Fingerprint).ConfigureAwait(false);
        Queue.Post(() =>
        {
            if (!_isRunning || Record(id) is null) return;
            if (isHere) Log($"already on the clipboard, copied again on {id}"); else Accept(clip, draft, id, isNewest: true);
        });
    }

    /// <param name="isNewest">是不是最近的一次复制。不是的话只进历史。</param>
    private void Accept(SyncClipEvent clip, SyncClipDraft draft, string id, bool isNewest)
    {
        if (isNewest && draft.Kind == SyncClipKind.Files) WithdrawOffers(clip.Id);
        var transfer = new SyncTransfer(clip, draft, id, OriginOf(clip), isRequested: false);
        if (draft.TransferSize > 0 && _lastLocal is { } local && local.Fingerprint == clip.Fingerprint && draft.IsCoveredBy(local.Content))
        {
            Deliver(local.Content, transfer);
        }
        else if (draft.TransferSize <= _preferences.AutomaticLimit)
        {
            // 已经有更新的复制也照样接收，传完只进历史。
            Begin(transfer);
        }
        else if (isNewest)
        {
            _offers[clip.Id] = (clip, draft, id, SyncClock.Now);
            Emit(new SyncEvent.Offered(clip.Id, OriginOf(clip), draft.Summary));
        }
    }

    /// <summary>又复制了别的文件，之前等用户决定的就不用再问了。</summary>
    private void WithdrawOffers(SyncTimestamp before)
    {
        foreach (var old in _offers.Keys.Where(old => old < before).ToList()) WithdrawOffer(old);
    }

    private void WithdrawOffer(SyncTimestamp id)
    {
        if (_offers.Remove(id)) Emit(new SyncEvent.OfferWithdrawn(id));
    }

    /// <summary>用户点了「接收」。</summary>
    public void AcceptOffer(SyncTimestamp id) => Queue.Post(() =>
    {
        if (!_offers.TryGetValue(id, out var offer)) return;
        WithdrawOffer(id);
        Begin(new SyncTransfer(offer.Event, offer.Draft, offer.PeerId, OriginOf(offer.Event), isRequested: true));
    });

    public void DismissOffer(SyncTimestamp id) => Queue.Post(() => WithdrawOffer(id));

    public void CancelTransfer(SyncTimestamp id) => Queue.Post(() =>
    {
        if (_transfers.TryGetValue(id, out var transfer)) Cancel(transfer);
    });

    // MARK: 取大内容

    private string IncomingDirectory => Path.Combine(Configuration.Directory, "Incoming");

    /// <summary>收到的文件放在这里，剪贴板和历史引用的就是它们。</summary>
    public string ReceivedDirectory => Path.Combine(Configuration.Directory, "Received");

    private void OnFiles(SyncTransfer transfer, Action work, Action then) => OnFiles(transfer, () => { work(); return true; }, _ => then());

    /// <summary>在文件队列上做一件事，再回到引擎队列。出错就结束这次传输。</summary>
    private void OnFiles<T>(SyncTransfer transfer, Func<T> work, Action<T> then) => _files.Post(() =>
    {
        try
        {
            var result = work();
            Queue.Post(() => then(result));
        }
        catch (Exception error) when (error is SyncException or IOException or UnauthorizedAccessException)
        {
            Queue.Post(() => End(transfer, SyncTransferPhase.Failed, SyncFolders.Classify(error)));
        }
    });

    private void Begin(SyncTransfer transfer)
    {
        _transfers[transfer.Event.Id] = transfer;
        if (transfer.Draft.TransferSize > 0) Log($"receiving {transfer.Draft.TransferSize} bytes from {transfer.PeerId}");
        OnFiles(transfer, () => Prepare(transfer), jobs =>
        {
            if (transfer.IsOver)
            {
                Discard(jobs);
                return;
            }
            transfer.Jobs = jobs;
            if (jobs.Count == 0) Assemble(transfer); else FindLink(transfer);
        });
    }

    /// <summary>给每份要另外去取的内容准备好落脚的地方。</summary>
    private List<SyncTransfer.PendingBlob> Prepare(SyncTransfer transfer)
    {
        List<SyncTransfer.PendingBlob> jobs = [];
        foreach (var part in transfer.Draft.Parts)
        {
            if (part.Blob is not { } blob) continue;
            if (part.Files is not null) CheckFreeSpace(blob.Size);
            jobs.Add(new SyncTransfer.PendingBlob(blob, part, part.Files is { } items
                ? new SyncTransferSink(Receiver(items, transfer.Folder))
                : new SyncTransferSink(receiver: null, blob.Size)));
        }
        return jobs;
    }

    private SyncFileReceiver Receiver(IReadOnlyList<SyncFileItem> items, string folder) =>
        new(items, Path.Combine(IncomingDirectory, folder), Path.Combine(ReceivedDirectory, folder));

    private void CheckFreeSpace(long size)
    {
        try
        {
            var free = new DriveInfo(Path.GetFullPath(Configuration.Directory)).AvailableFreeSpace;
            if (free < size + (200L << 20)) throw new SyncException(SyncError.DiskFull);
        }
        catch (Exception error) when (error is ArgumentException or IOException or UnauthorizedAccessException)
        {
            // 网络位置之类的问不出来。真写不下时，写文件那一步会报错。
        }
    }

    private void Discard(IReadOnlyList<SyncTransfer.PendingBlob> jobs) => _files.Post(() =>
    {
        foreach (var job in jobs) job.Sink.Discard();
    });

    /// <summary>
    /// 大内容走单独的连接。实在等不到才用传消息的那条，一次只要一块，免得堵住小消息。
    /// 走组网工具的中转时，开一条连接要两秒左右，不能等得太短。
    /// </summary>
    private void FindLink(SyncTransfer transfer)
    {
        if (transfer.IsOver || transfer.Link is not null) return;
        var peer = _peers.GetValueOrDefault(transfer.PeerId);
        var bulk = peer?.Bulk.Find(link => !link.IsClosed);
        if ((peer?.Main ?? bulk) is not { } main)
        {
            transfer.WaitingSince ??= SyncClock.Now;
            Report(transfer, SyncTransferPhase.Waiting);
            return;
        }
        transfer.WaitingSince = null;
        Report(transfer, SyncTransferPhase.Running);
        // 不大的直接走传消息的连接，不用等另一条连上，也不用排在大文件后面。
        if (transfer.IsSmall && (bulk is null || IsBusy(bulk)))
        {
            Use(main, transfer);
            return;
        }
        if (bulk is not null)
        {
            Use(bulk, transfer);
            return;
        }
        if (main.IsInitiator) OpenBulk(transfer.PeerId); else Send(new SyncDial(), main);
        transfer.Fallback?.Cancel();
        transfer.Fallback = Queue.PostDelayed(Configuration.Timing.BulkPatience, () =>
        {
            if (transfer is { Link: null, IsOver: false } && _peers.GetValueOrDefault(transfer.PeerId)?.Main is { } current) Use(current, transfer);
        });
    }

    private void OpenBulk(string id)
    {
        if (_peers.GetValueOrDefault(id) is not { Main.Endpoint: { } endpoint } peer || Record(id) is not { } record
            || peer.Bulk.Exists(link => !link.IsClosed)) return;
        Open([endpoint], record.PublicKey, SyncLinkPurpose.Bulk, link =>
        {
            if (link is not null) Begin(link);
        });
    }

    private void AttachBulk(SyncLink link, string id)
    {
        if (_peers.GetValueOrDefault(id) is not { Main: not null, Bulk.Count: < 4 } peer)
        {
            link.Close();
            return;
        }
        link.IsRegistered = true;
        peer.Bulk.Add(link);
        if (!link.DidSendHello) SendHello(link);
        // 已经退回主连接的也换过来，把主连接让给小消息。还在准备的不用管，准备好了会自己来找。
        foreach (var transfer in _transfers.Values.Where(item => item.PeerId == id && item is { Jobs.Count: > 0, IsSmall: false }
            && (item.Link is null || item.Link == peer.Main)).ToList())
        {
            Use(link, transfer);
        }
    }

    private bool IsBusy(SyncLink link) => _transfers.Values.Any(transfer => transfer.Link == link);

    private void ResumeTransfers(string id)
    {
        foreach (var transfer in _transfers.Values.Where(item => item.PeerId == id && item is { Link: null, Jobs.Count: > 0 }).ToList()) FindLink(transfer);
    }

    /// <summary>断开的连接上正在传的内容改走别的连接。对方已经离线的话，正等着连接的也一起转为等待，太久就取消。</summary>
    private void TransferLinkClosed(SyncLink link, string id)
    {
        foreach (var transfer in _transfers.Values.Where(transfer => transfer.Link == link)) transfer.Link = null;
        ResumeTransfers(id);
    }

    private void Use(SyncLink link, SyncTransfer transfer)
    {
        if (transfer.IsOver) return;
        transfer.Fallback?.Cancel();
        transfer.Link = link;
        // 从已经收到的地方接着要；还在路上的旧数据按序号丢弃。
        transfer.NextRequest = transfer.NextArrival;
        transfer.Pace.Note(transfer.Status.Completed, SyncClock.Now);
        Pump(link);
    }

    /// <summary>在一条连接上接着要内容。最近的复制先传，更早的等它要完了再接着。</summary>
    private void Pump(SyncLink link)
    {
        if (link.IsClosed) return;
        var window = link.Purpose == SyncLinkPurpose.Bulk ? link.Fetches.Window : 1;
        foreach (var transfer in _transfers.Values.Where(item => item.Link == link).OrderByDescending(item => item.Event.Id).ToList())
        {
            if (transfer.Job is not { Blob: var blob }) continue;
            for (; transfer.NextRequest < blob.ChunkCount; transfer.NextRequest++)
            {
                if (link.Fetches.Count + transfer.Unwritten >= window) return;
                Send(new SyncFetch(blob.Id, transfer.NextRequest), link);
                link.Fetches.Ask(blob.Id, transfer.NextRequest, SyncClock.Now);
            }
        }
    }

    private SyncTransfer? TransferTaking(string blob, SyncLink link) =>
        _transfers.Values.FirstOrDefault(item => item.Link == link && item.Job?.Blob.Id == blob);

    private void ReceiveChunk(SyncFrame.Chunk chunk, SyncLink link)
    {
        link.Fetches.Arrived(chunk.Blob, chunk.Index, SyncClock.Now);
        var transfer = TransferTaking(chunk.Blob, link);
        if (transfer?.Job is not { } job || chunk.Index != transfer.NextArrival)
        {
            chunk.Frame?.Dispose();
            Pump(link);
            return;
        }
        if (chunk.Frame is not { } frame)
        {
            End(transfer, SyncTransferPhase.Failed, SyncError.SourceUnavailable);
            return;
        }
        transfer.NextArrival++;
        transfer.Unwritten++;
        transfer.Arrived += job.Blob.ChunkRange(chunk.Index).Length;
        Advance(transfer);
        OnFiles(transfer, () =>
        {
            using (frame) job.Sink.Write(SyncBlobCipher.OpenInPlace(SyncLink.ReceivedContent(frame), chunk.Index, job.Blob));
        }, () => DidWrite(chunk.Index, job.Blob, transfer));
    }

    /// <summary>一块内容收到了一部分。慢线路上一块要收很久，等整块到了才动，看起来就像卡住了。</summary>
    /// <param name="total">这一帧总共多少字节。传消息的连接上正在收的也可能是别的消息，长度对得上才算。</param>
    private void ReceivePartial(SyncLink link, int received, int total)
    {
        if (link.Fetches.Next is not { } next || TransferTaking(next.Blob, link) is not { Job.Blob: var blob } transfer) return;
        var size = blob.ChunkRange(next.Index).Length;
        if (next.Index == transfer.NextArrival && total >= size && total <= size + 64) Advance(transfer, Math.Min(received, size));
    }

    private void DidWrite(long index, SyncBlobReference blob, SyncTransfer transfer)
    {
        if (transfer.IsOver) return;
        transfer.Unwritten--;
        if (index + 1 == blob.ChunkCount)
        {
            transfer.Current++;
            (transfer.NextRequest, transfer.NextArrival) = (0, 0);
            if (transfer.Job is null) Assemble(transfer);
        }
        if (transfer.Link is { } link) Pump(link);
    }

    /// <summary>全部到齐，拼成一次复制交给界面层。</summary>
    private void Assemble(SyncTransfer transfer) => OnFiles(transfer, () => Collect(transfer), content => Deliver(content, transfer));

    /// <summary>同一份内容已经从别的渠道到了本机，正在传的就不用等了。</summary>
    private void FinishTransfers(string fingerprint, SyncClipContent content)
    {
        foreach (var transfer in _transfers.Values.Where(item => item.Event.Fingerprint == fingerprint && item.Draft.IsCoveredBy(content)).ToList())
        {
            Deliver(content, transfer);
        }
    }

    private void Deliver(SyncClipContent content, SyncTransfer transfer)
    {
        if (transfer.IsOver) return;
        transfer.IsOver = true;
        transfer.Fallback?.Cancel();
        _transfers.Remove(transfer.Event.Id);
        _policy.DidArrive(transfer.Event.Fingerprint, SyncClock.Now);
        Emit(new SyncEvent.ClipReceived(new SyncIncomingClip(
            transfer.Event.Id, transfer.Event.Fingerprint, content, OriginOf(transfer.Event), transfer.IsRequested, transfer.Directs.Count > 0)));
        Conclude(transfer.Directs, transfer.PeerId, SyncDirectState.Done);
        if (transfer.Jobs.Count == 0) return;
        var isEarly = transfer.Job is not null;
        Report(transfer, SyncTransferPhase.Finished);
        Log($"received {transfer.Draft.TransferSize} bytes from {transfer.PeerId} in {SyncClock.Now - transfer.StartedAt:F0} s"
            + (isEarly ? ", brought by another tool" : ""));
        if (isEarly)
        {
            Discard(transfer.Jobs);
            Release(transfer.Link);
        }
        FinishTransfers(transfer.Event.Fingerprint, content);
    }

    private SyncClipContent Collect(SyncTransfer transfer)
    {
        var content = new SyncClipContent { Kind = transfer.Draft.Kind };
        foreach (var part in transfer.Draft.Parts)
        {
            var sink = transfer.Jobs.FirstOrDefault(job => job.Part == part)?.Sink;
            if (part.Files is { } items)
            {
                if (sink is null)
                {
                    sink = new SyncTransferSink(Receiver(items, transfer.Folder));
                    sink.Write(part.Inline);
                }
                content = content with { Files = sink.Finish() };
                continue;
            }
            var data = part.Inline ?? sink!.Data;
            content = part.Type switch
            {
                SyncFormat.Text => content with { Text = Encoding.UTF8.GetString(data) },
                SyncFormat.Html => content with { Html = data },
                SyncFormat.Rtf => content with { Rtf = data },
                SyncFormat.Url => content with { Url = Encoding.UTF8.GetString(data) },
                SyncFormat.Native => content with { Native = data },
                _ => content with { Image = new SyncImage(part.Type, data) },
            };
        }
        return content;
    }

    private void Cancel(SyncTransfer transfer) => End(transfer, SyncTransferPhase.Cancelled);

    private void End(SyncTransfer transfer, SyncTransferPhase phase, SyncError? failure = null)
    {
        if (transfer.IsOver) return;
        transfer.IsOver = true;
        transfer.Fallback?.Cancel();
        _transfers.Remove(transfer.Event.Id);
        Discard(transfer.Jobs);
        Report(transfer, phase, failure);
        Conclude(transfer.Directs, transfer.PeerId, phase == SyncTransferPhase.Failed ? SyncDirectState.Failed : SyncDirectState.Cancelled, failure);
        if (transfer.Draft.TransferSize > 0)
        {
            Log($"stopped receiving from {transfer.PeerId} at {transfer.Status.Completed} of {transfer.Draft.TransferSize} bytes: {phase} {failure}");
        }
        Release(transfer.Link);
    }

    /// <summary>没传完就不要了。已经要了的几块还在路上，线路慢时会占很久：没有别人在用就断开，下次再开一条。</summary>
    private void Release(SyncLink? link)
    {
        if (link is null) return;
        if (link is { Purpose: SyncLinkPurpose.Bulk, Fetches.Count: > 0 } && !IsBusy(link)) link.Close(); else Pump(link);
    }

    /// <summary>又收到了一些。断线后重新收的那一块不让进度往回走。</summary>
    private void Advance(SyncTransfer transfer, int partial = 0)
    {
        transfer.Status = transfer.Status with { Completed = Math.Max(transfer.Status.Completed, transfer.Arrived + partial) };
        transfer.Pace.Note(transfer.Status.Completed, SyncClock.Now);
        Report(transfer, transfer.Status.Phase);
    }

    /// <summary>进度每秒最多报 10 次，状态变化立即报。</summary>
    private void Report(SyncTransfer transfer, SyncTransferPhase phase, SyncError? failure = null, bool isForced = false)
    {
        var now = SyncClock.Now;
        if (!isForced && phase == transfer.Status.Phase && now - transfer.ReportedAt < 0.1) return;
        var speed = phase == SyncTransferPhase.Running ? transfer.Pace.BytesPerSecond(now) : null;
        transfer.Status = transfer.Status with { Phase = phase, Failure = failure, BytesPerSecond = speed };
        transfer.ReportedAt = now;
        Emit(new SyncEvent.TransferChanged(transfer.Status));
        if (phase != SyncTransferPhase.Running || (!isForced && now - transfer.ToldAt < 0.25)) return;
        transfer.ToldAt = now;
        TellSender(transfer);
    }

    // MARK: 清理

    /// <summary>上次没传完就退出时留下的临时文件。</summary>
    private void DiscardUnfinishedFiles() => _files.Post(() => SyncFolders.TryDelete(IncomingDirectory));

    private async void CleanReceivedFiles()
    {
        _lastCleaning = SyncClock.Now;
        // 说不准哪些还要用的时候，这次先不清理。
        if (await Configuration.FilesToKeep().ConfigureAwait(false) is { } wanted) _files.Post(() => Clean(wanted));
    }

    /// <summary>清掉 7 天前或超出 2 GB 的旧文件。最近一小时收到的一定保留。</summary>
    private void Clean(IReadOnlyList<string> wanted)
    {
        var root = Path.GetFullPath(ReceivedDirectory) + Path.DirectorySeparatorChar;
        if (!Directory.Exists(root)) return;
        // 每次收到的文件各有一个文件夹，要留就整个留下。
        var kept = wanted.Select(Path.GetFullPath).Where(file => file.StartsWith(root, StringComparison.OrdinalIgnoreCase))
            .Select(file => file[root.Length..].Split(Path.DirectorySeparatorChar)[0]).ToHashSet(StringComparer.OrdinalIgnoreCase);
        var total = 0L;
        foreach (var folder in new DirectoryInfo(root).EnumerateDirectories().OrderByDescending(folder => folder.CreationTimeUtc))
        {
            if (kept.Contains(folder.Name)) continue;
            var age = (DateTime.UtcNow - folder.CreationTimeUtc).TotalSeconds;
            total += SyncFolders.Size(folder.FullName);
            if (age > Configuration.Timing.ReceivedFiles || (total > 2L << 30 && age > 3600)) SyncFolders.TryDelete(folder.FullName);
        }
    }
}
