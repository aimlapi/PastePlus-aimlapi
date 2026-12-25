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

/// <summary>本机最近发出的几次复制，留着给其他设备来取。</summary>
internal sealed class SyncOutgoingStore
{
    /// <param name="takers">已经连着、还没有取完的设备。</param>
    public sealed class Entry(SyncClipEvent clip, byte[] body, double sentAt, IReadOnlyList<SyncOutgoingBlob> blobs, IEnumerable<string> takers)
    {
        public SyncClipEvent Event { get; } = clip;
        public byte[] Body { get; } = body;
        public double SentAt { get; } = sentAt;
        public IReadOnlyList<SyncOutgoingBlob> Blobs { get; } = blobs;

        /// <summary>还没有取完的设备。</summary>
        public HashSet<string> Takers { get; } = new(takers, StringComparer.Ordinal);

        /// <summary>上一次用到它的时间。</summary>
        public double UsedAt { get; set; } = sentAt;

        /// <summary>占着内存的字节数。文件只记了路径，不占。</summary>
        public long BytesInMemory { get; } = blobs.Sum(blob => blob.Data?.LongLength ?? 0);
    }

    private const long MemoryLimit = 64L << 20;

    private readonly List<Entry> _entries = [];

    public IReadOnlyList<Entry> Entries => _entries;

    /// <summary>慢线路上，一个视频传完之前用户可能又复制了几十次，不能只看新旧。</summary>
    public void Add(Entry entry)
    {
        _entries.Add(entry);
        var (small, files, memory) = (0, 0, 0L);
        var kept = _entries.AsEnumerable().Reverse().Where((old, index) =>
        {
            if (old.Blobs.Count == 0) return ++small <= 8;
            if (old.BytesInMemory == 0) return ++files <= 32;
            memory += old.BytesInMemory;
            return index == 0 || memory <= MemoryLimit;
        }).Reverse().ToList();
        _entries.Clear();
        _entries.AddRange(kept);
    }

    /// <summary>占内存的内容，所有设备都取完一分钟后放掉；有设备一直不来取，最多留 10 分钟。</summary>
    public void Expire(double now)
    {
        var latest = _entries.LastOrDefault();
        _entries.RemoveAll(entry => now - entry.UsedAt > (entry.BytesInMemory == 0 ? SyncEngine.ContentLifetime
            : entry.Takers.Count == 0 && entry != latest ? 60 : SyncEngine.CatchUpWindow));
    }

    public void Clear() => _entries.Clear();

    public Entry? Find(SyncTimestamp id) => _entries.FindLast(entry => entry.Event.Id == id);

    public void Resent(Entry entry, string device, double now)
    {
        entry.Takers.Add(device);
        entry.UsedAt = now;
    }

    /// <summary>
    /// 有设备取走了一块。它没取完的其他几份多半在排队，一起留着。
    /// 如果这是最后一块，返回取完的那份内容的指纹。
    /// </summary>
    public string? Served(SyncBlobReference blob, long index, string device, double now)
    {
        string? completed = null;
        foreach (var entry in _entries.Where(entry => entry.Takers.Contains(device)))
        {
            entry.UsedAt = now;
            if (index + 1 != blob.ChunkCount || entry.Blobs.Count == 0 || entry.Blobs[^1].Reference.Id != blob.Id) continue;
            entry.Takers.Remove(device);
            completed = entry.Event.Fingerprint;
        }
        return completed;
    }

    public SyncOutgoingBlob? Blob(string id) => _entries.SelectMany(entry => entry.Blobs).FirstOrDefault(blob => blob.Reference.Id == id);

    /// <summary>只有仍是当前共享内容时，才告诉刚连上的设备。</summary>
    public SyncLatest? LatestInfo(SyncRelayPolicy policy)
    {
        if (_entries.LastOrDefault() is not { } last || !policy.IsCurrent(last.Event.Id)) return null;
        var age = SyncClock.Now - last.SentAt;
        return age <= SyncEngine.CatchUpWindow ? new SyncLatest(last.Event.Id, (long)(age * 1000)) : null;
    }
}
