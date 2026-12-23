namespace PastePlus.Sync;

/// <summary>
/// 收发一帧用的内存。大内容每块 1 MB，都新分配的话，几乎每一块都会触发一次完整的内存回收，界面跟着停顿，所以反复使用同一批。
/// 用完归还（<see cref="Dispose"/>），之后不能再碰。忘了归还只是少复用一块，不会出错。
/// </summary>
internal sealed class SyncBuffer : IDisposable
{
    /// <summary>一整块内容，加上分帧和两层加密占的位置。</summary>
    private const int Capacity = SyncProtocol.ChunkSize + 64;

    private static readonly Lock Gate = new();
    private static readonly Stack<byte[]> Idle = new();
    private static double _lastRent;

    private byte[]? _array;

    private SyncBuffer(byte[] array, int length) => (_array, Length) = (array, length);

    public int Length { get; }
    public Memory<byte> Memory => _array.AsMemory(0, Length);
    public Span<byte> Span => _array.AsSpan(0, Length);

    public static SyncBuffer Rent(int length)
    {
        // 小消息直接新分配就好。
        if (length is < Capacity / 4 or > Capacity) return new SyncBuffer(new byte[length], length);
        lock (Gate)
        {
            _lastRent = SyncClock.Now;
            if (Idle.TryPop(out var array)) return new SyncBuffer(array, length);
        }
        return new SyncBuffer(GC.AllocateUninitializedArray<byte>(Capacity), length);
    }

    public void Dispose()
    {
        if (Interlocked.Exchange(ref _array, null) is not { Length: Capacity } array) return;
        lock (Gate)
        {
            if (Idle.Count < 16) Idle.Push(array);
        }
    }

    /// <summary>有一会儿没传大内容了，就不再留着备用。</summary>
    public static void Trim()
    {
        lock (Gate)
        {
            if (SyncClock.Now - _lastRent > 5) Idle.Clear();
        }
    }
}
