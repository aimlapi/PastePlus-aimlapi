using System.Globalization;
using System.Text;

namespace PastePlus.Sync;

/// <summary>等着其他设备来取的内容：内存里的一段数据，或者磁盘上的一组文件。</summary>
internal sealed record SyncOutgoingBlob(SyncBlobReference Reference, byte[]? Data, SyncFileManifest? Manifest)
{
    /// <summary>读出并加密一块，做成可以直接发送的一帧。</summary>
    public SyncBuffer ChunkFrame(long index)
    {
        var (start, length) = Reference.ChunkRange(index);
        var frame = SyncLink.ChunkFrame(Reference.Id, index, length + SyncCipher.Overhead);
        var data = SyncLink.ChunkContent(frame);
        var plain = data[SyncCipher.NonceSize..^SyncCipher.TagSize];
        if (Data is null) Manifest!.Read(start, plain); else Data.AsSpan((int)start, length).CopyTo(plain);
        SyncBlobCipher.SealInPlace(data, index, Reference);
        return frame;
    }
}

/// <summary>本机最近发出的几次复制。</summary>
internal sealed class SyncOutgoingStore
{
    public sealed record Entry(SyncClipEvent Event, byte[] Body, double SentAt, IReadOnlyList<SyncOutgoingBlob> Blobs)
    {
        public bool IsInMemory => Blobs.Any(blob => blob.Data is not null);
    }

    private readonly List<Entry> _entries = [];

    public void Add(Entry entry)
    {
        _entries.Add(entry);
        // 内存里的大图只留最近两份；文件只记了路径，多留几份给还在慢慢传的设备。
        foreach (var old in _entries.Where(item => item.IsInMemory).SkipLast(2).ToList()) _entries.Remove(old);
        if (_entries.Count > 8) _entries.RemoveAt(0);
    }

    public void Expire(double now)
    {
        var latest = _entries.LastOrDefault();
        _entries.RemoveAll(entry => now - entry.SentAt > (!entry.IsInMemory ? 24 * 3600 : entry == latest ? SyncEngine.CatchUpWindow : 60));
    }

    public void Clear() => _entries.Clear();

    public Entry? Find(SyncTimestamp id) => _entries.FindLast(entry => entry.Event.Id == id);

    public SyncOutgoingBlob? Blob(string id) => _entries.SelectMany(entry => entry.Blobs).FirstOrDefault(blob => blob.Reference.Id == id);

    /// <summary>只有仍是当前共享内容时，才告诉刚连上的设备。</summary>
    public SyncLatest? LatestInfo(SyncRelayPolicy policy)
    {
        if (_entries.LastOrDefault() is not { } last || !policy.IsCurrent(last.Event.Id)) return null;
        var age = SyncClock.Now - last.SentAt;
        return age <= SyncEngine.CatchUpWindow ? new SyncLatest(last.Event.Id, (long)(age * 1000)) : null;
    }
}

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
internal sealed class SyncTransfer(SyncClipEvent clip, SyncClipDraft draft, string peerId, string deviceName, bool isRequested)
{
    public sealed record PendingBlob(SyncBlobReference Blob, SyncClipDraft.Part Part, SyncTransferSink Sink);

    public SyncClipEvent Event { get; } = clip;
    public SyncClipDraft Draft { get; } = draft;
    public string PeerId { get; } = peerId;

    /// <summary>由用户点了「接收」。</summary>
    public bool IsRequested { get; } = isRequested;

    public SyncTransferStatus Status { get; set; } =
        new(clip.Id, deviceName, draft.Summary, Completed: 0, SyncTransferPhase.Running, Failure: null, isRequested);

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
    public int InFlight { get; set; }
    public SyncLink? Link { get; set; }
    public SyncDelayedAction? Fallback { get; set; }
    public bool IsOver { get; set; }
    public double ReportedAt { get; set; }
}

public sealed partial class SyncEngine
{
    private readonly SyncOutgoingStore _outgoing = new();
    private readonly Dictionary<SyncTimestamp, SyncTransfer> _transfers = [];
    private readonly Dictionary<SyncTimestamp, (SyncClipEvent Event, SyncClipDraft Draft, string PeerId, double OfferedAt)> _offers = [];

    // MARK: 发送

    /// <summary>
    /// 本机有了新的复制。是否真的发送由防循环规则决定，返回时已经决定好了。
    /// 返回是否作为新的复制发给了其他设备。
    /// </summary>
    public Task<bool> PublishAsync(SyncLocalClip clip) => Queue.InvokeAsync(() => Send(clip));

    /// <summary>写入剪贴板之前问一声：这次复制还是最新的吗？取大内容要花时间，这期间可能又有了新的复制。</summary>
    public Task<bool> IsCurrentAsync(SyncTimestamp id) => Queue.InvokeAsync(() => _policy.IsCurrent(id));

    private bool Send(SyncLocalClip clip)
    {
        if (!_isRunning) return false;
        if (_policy.DecideLocal(clip.Fingerprint, clip.Presence, clip.CapturedAt, SyncClock.WallMillis, out var reason) is not { } id)
        {
            if (!_preferences.Sends) return false;
            if (reason == SyncSkipReason.CarriedByAnotherTool) NoticeCarrier();
            if (reason == SyncSkipReason.StartedPause) Emit(new SyncEvent.Notice(SyncNoticeKind.SendingPaused));
            return false;
        }
        // 就算关闭了发送，本机的复制也算最新内容，正在传的旧内容不能把它盖掉。
        Supersede(id, byFiles: clip.Content.Kind == SyncClipKind.Files);
        SaveSoon();
        if (!_preferences.Sends || Vault.State.Devices.Count == 0) return false;
        var entry = Pack(clip, id);
        _outgoing.Add(entry);
        foreach (var link in MainLinks()) Send(new SyncClipMessage(entry.Event, entry.Body), link);
        return true;
    }

    private static SyncOutgoingStore.Entry Pack(SyncLocalClip clip, SyncTimestamp id)
    {
        List<SyncRepresentation> representations = [];
        List<SyncOutgoingBlob> blobs = [];
        using var body = new MemoryStream();
        // 主要内容排在最前面，对方据此决定记成哪一类。
        var content = clip.Content;
        if (content.Kind == SyncClipKind.Image) Add(content.Image?.Type, content.Image?.Data);
        if (clip.Manifest is { } manifest)
        {
            if (clip.InlineFiles is { } small)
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
            new SyncClipEvent(id, clip.Fingerprint, representations, new SyncClipSource(clip.Application)), body.ToArray(), SyncClock.Now, blobs);

        static byte[]? Utf8(string? text) => text is null ? null : Encoding.UTF8.GetBytes(text);

        void Add(string? type, byte[]? data)
        {
            if (type is null || data is not { Length: > 0 }) return;
            if (body.Length + data.Length <= SyncProtocol.InlineBudget)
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
        if (_preferences.Sends && _outgoing.Find(id) is { } entry) Send(new SyncClipMessage(entry.Event, entry.Body), link);
    }

    private void Serve(SyncFetch fetch, SyncLink link)
    {
        if (_outgoing.Blob(fetch.Blob) is not { } blob || fetch.Index < 0 || fetch.Index >= blob.Reference.ChunkCount)
        {
            link.SendMissingChunk(fetch.Blob, fetch.Index);
            return;
        }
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
        foreach (var id in _offers.Where(offer => now - offer.Value.OfferedAt > CatchUpWindow).Select(offer => offer.Key).ToList()) WithdrawOffer(id);
        foreach (var transfer in _transfers.Values.Where(transfer => now - transfer.WaitingSince > (transfer.IsRequested ? 24 * 3600 : 60)).ToList())
        {
            Cancel(transfer);
        }
    }

    // MARK: 接收

    private void Receive(SyncClipMessage message, string id, SyncLink link)
    {
        // 只接受最初复制的那台设备自己发来的。
        var clip = message.Event;
        if (clip.Id.Device != id) return;
        Send(new SyncAck(clip.Id), link);
        if (!_preferences.Receives)
        {
            _policy.Observe(clip.Id);
            return;
        }
        var decision = _policy.DecideRemote(clip.Id, clip.Fingerprint, SyncClock.Now);
        if (decision == SyncRemoteDecision.Duplicate) return;
        SaveSoon();
        if (SyncClipDraft.Read(clip, message.Body) is not { } draft) return;
        var isNewest = decision == SyncRemoteDecision.Write;
        if (isNewest) Supersede(clip.Id, byFiles: draft.Kind == SyncClipKind.Files);
        if (draft.TransferSize == 0 || (isNewest && draft.TransferSize <= _preferences.AutomaticLimit))
        {
            Begin(new SyncTransfer(clip, draft, id, NameOf(id), isRequested: false));
        }
        else if (isNewest)
        {
            _offers[clip.Id] = (clip, draft, id, SyncClock.Now);
            Emit(new SyncEvent.Offered(clip.Id, NameOf(id), clip.Source.App, draft.Summary));
        }
        // 剩下的是已经过时的大内容，不值得专门去取。
    }

    /// <summary>有了更新的复制：没传完的自动传输取消，用户点过的继续传。已经随事件收到的小内容仍然要记进历史。</summary>
    private void Supersede(SyncTimestamp id, bool byFiles)
    {
        foreach (var transfer in _transfers.Values.Where(old => !old.IsRequested && old.Draft.TransferSize > 0 && old.Event.Id < id).ToList()) Cancel(transfer);
        if (!byFiles) return;
        foreach (var old in _offers.Keys.Where(old => old < id).ToList()) WithdrawOffer(old);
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
        Begin(new SyncTransfer(offer.Event, offer.Draft, offer.PeerId, NameOf(offer.PeerId), isRequested: true));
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
        if (_peers.GetValueOrDefault(transfer.PeerId) is not { Main: { } main } peer)
        {
            transfer.WaitingSince ??= SyncClock.Now;
            Report(transfer, SyncTransferPhase.Waiting);
            return;
        }
        transfer.WaitingSince = null;
        Report(transfer, SyncTransferPhase.Running);
        if (peer.Bulk.Find(link => !link.IsClosed) is { } bulk)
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
        foreach (var transfer in WaitingTransfers(id).Concat(_transfers.Values.Where(item => item.Link == peer.Main)).ToList()) Use(link, transfer);
    }

    private bool IsBusy(SyncLink link) => _transfers.Values.Any(transfer => transfer.Link == link);

    private IEnumerable<SyncTransfer> WaitingTransfers(string id) =>
        _transfers.Values.Where(transfer => transfer.PeerId == id && transfer is { Link: null, Jobs.Count: > 0 });

    private void ResumeTransfers(string id)
    {
        foreach (var transfer in WaitingTransfers(id).ToList()) FindLink(transfer);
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
        // 从已经收到的地方接着要；还在路上的旧数据按序号丢弃。
        (transfer.Link, transfer.NextRequest, transfer.InFlight) = (link, transfer.NextArrival, 0);
        Pump(transfer);
    }

    private void Pump(SyncTransfer transfer)
    {
        if (transfer is not { IsOver: false, Link: { } link, Job: { } job }) return;
        var window = link.Purpose == SyncLinkPurpose.Bulk ? 16 : 1;
        for (; transfer.InFlight < window && transfer.NextRequest < job.Blob.ChunkCount; transfer.InFlight++)
        {
            Send(new SyncFetch(job.Blob.Id, transfer.NextRequest++), link);
        }
    }

    private void ReceiveChunk(SyncFrame.Chunk chunk, SyncLink link)
    {
        var transfer = _transfers.Values.FirstOrDefault(item => item.Link == link && item.Job?.Blob.Id == chunk.Blob);
        if (transfer?.Job is not { } job || chunk.Index != transfer.NextArrival) return;
        if (chunk.Frame is not { } frame)
        {
            End(transfer, SyncTransferPhase.Failed, SyncError.SourceUnavailable);
            return;
        }
        transfer.NextArrival++;
        OnFiles(transfer, () =>
        {
            using (frame) job.Sink.Write(SyncBlobCipher.OpenInPlace(SyncLink.ReceivedContent(frame), chunk.Index, job.Blob));
        }, () => DidWrite(chunk.Index, job.Blob, transfer, link));
    }

    private void DidWrite(long index, SyncBlobReference blob, SyncTransfer transfer, SyncLink link)
    {
        if (transfer.IsOver) return;
        transfer.Status = transfer.Status with { Completed = transfer.Status.Completed + blob.ChunkRange(index).Length };
        if (transfer.Link == link) transfer.InFlight = Math.Max(0, transfer.InFlight - 1);
        if (index + 1 < blob.ChunkCount)
        {
            Report(transfer, transfer.Status.Phase);
            Pump(transfer);
            return;
        }
        transfer.Current++;
        (transfer.NextRequest, transfer.NextArrival, transfer.InFlight) = (0, 0, 0);
        if (transfer.Job is null) Assemble(transfer); else Pump(transfer);
    }

    /// <summary>全部到齐，拼成一次复制交给界面层。</summary>
    private void Assemble(SyncTransfer transfer) => OnFiles(transfer, () => Collect(transfer), content =>
    {
        if (transfer.IsOver) return;
        transfer.IsOver = true;
        _transfers.Remove(transfer.Event.Id);
        Emit(new SyncEvent.ClipReceived(new SyncIncomingClip(
            transfer.Event.Id, transfer.Event.Fingerprint, content, transfer.PeerId, NameOf(transfer.PeerId), transfer.Event.Source.App, transfer.IsRequested)));
        if (transfer.Jobs.Count > 0) Report(transfer, SyncTransferPhase.Finished);
    });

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
        // 已经要了的几块还在路上，线路慢时会占很久。没有别人在用就断开，下次再开一条。
        if (transfer is { Link: { Purpose: SyncLinkPurpose.Bulk } link, InFlight: > 0 } && !IsBusy(link)) link.Close();
    }

    /// <summary>进度每秒最多报 10 次，状态变化立即报。</summary>
    private void Report(SyncTransfer transfer, SyncTransferPhase phase, SyncError? failure = null)
    {
        var now = SyncClock.Now;
        if (phase == transfer.Status.Phase && now - transfer.ReportedAt < 0.1) return;
        transfer.Status = transfer.Status with { Phase = phase, Failure = failure };
        transfer.ReportedAt = now;
        Emit(new SyncEvent.TransferChanged(transfer.Status));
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
