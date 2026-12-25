using System.Net;
using System.Net.Sockets;
using PastePlus.Sync;

namespace PastePlus.Tests;

/// <summary>夹在两台设备中间的线路，可以剪断、冻住，用来模拟断网和「连着但不通」。</summary>
internal sealed class SyncTestCable : IDisposable
{
    private readonly Lock _lock = new();
    private readonly Socket _listener = new(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp);
    private readonly SyncEndpoint _target;
    private readonly List<Socket> _sockets = [];
    private readonly Queue<long> _snapPoints = [];
    private bool _isCut;
    private bool _isFrozen;
    private List<Socket> _frozen = [];
    private int? _bytesPerSecond;
    private long _carried;

    public SyncTestCable(SyncEndpoint target)
    {
        _target = target;
        _listener.Bind(new IPEndPoint(IPAddress.Loopback, 0));
        _listener.Listen();
        Endpoint = new SyncEndpoint("127.0.0.1", (ushort)((IPEndPoint)_listener.LocalEndPoint!).Port);
        _ = AcceptAsync();
    }

    public SyncEndpoint Endpoint { get; }
    public long Carried => Interlocked.Read(ref _carried);

    public int SnapsLeft
    {
        get { lock (_lock) return _snapPoints.Count; }
    }

    /// <summary>断开现有连接，也不接受新的。</summary>
    public void Cut()
    {
        lock (_lock)
        {
            _isCut = true;
            CloseAll();
        }
    }

    /// <summary>只断开现有连接，马上可以重连。</summary>
    public void Snap()
    {
        lock (_lock) CloseAll();
    }

    /// <summary>只断开最后拨通的那一条。</summary>
    /// <param name="redials">断开以后还能不能再拨。</param>
    public void SnapNewest(bool redials = true)
    {
        lock (_lock)
        {
            _isCut = !redials;
            foreach (var socket in _sockets.TakeLast(2)) Abort(socket);
            _sockets.RemoveRange(_sockets.Count - 2, 2);
        }
    }

    /// <summary>从现在起，每传到其中一个字节数就断开一次。不受电脑快慢影响，一定断在传输途中。</summary>
    public void SnapAfter(params long[] points)
    {
        lock (_lock)
        {
            foreach (var point in points) _snapPoints.Enqueue(_carried + point);
        }
    }

    /// <summary>每条连接每个方向限速，像走组网工具的中转那样。</summary>
    /// <param name="bytesPerSecond">null 表示不再限速。</param>
    /// <param name="redials">还能不能再开新的连接。</param>
    public void SlowDown(int? bytesPerSecond, bool redials = true)
    {
        lock (_lock) (_bytesPerSecond, _isCut) = (bytesPerSecond, !redials);
    }

    /// <summary>连接都还在，但什么也传不过去。</summary>
    public void Freeze()
    {
        lock (_lock) _isFrozen = true;
    }

    /// <summary>只有最早拨通的那一条（传消息的）什么也传不过去，像被大内容挤住了。</summary>
    public void FreezeOldest()
    {
        lock (_lock) _frozen = [.. _sockets.Take(2)];
    }

    public void Restore()
    {
        lock (_lock) (_isCut, _isFrozen) = (false, false);
    }

    private void CloseAll()
    {
        foreach (var socket in _sockets) Abort(socket);
        _sockets.Clear();
    }

    /// <summary>不打招呼直接断开。</summary>
    private static void Abort(Socket socket)
    {
        try
        {
            socket.LingerState = new LingerOption(true, 0);
        }
        catch (Exception error) when (error is SocketException or ObjectDisposedException)
        {
        }
        socket.Dispose();
    }

    private async Task AcceptAsync()
    {
        try
        {
            while (true)
            {
                var incoming = await _listener.AcceptAsync();
                var outgoing = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp);
                lock (_lock)
                {
                    if (_isCut || _isFrozen)
                    {
                        Abort(incoming);
                        continue;
                    }
                    _sockets.AddRange([incoming, outgoing]);
                }
                _ = ConnectAsync(incoming, outgoing);
            }
        }
        catch (Exception error) when (error is SocketException or ObjectDisposedException)
        {
        }
    }

    private async Task ConnectAsync(Socket incoming, Socket outgoing)
    {
        try
        {
            await outgoing.ConnectAsync(IPAddress.Parse(_target.Host), _target.Port);
        }
        catch (Exception error) when (error is SocketException or ObjectDisposedException)
        {
            incoming.Dispose();
            return;
        }
        await Task.WhenAll(PumpAsync(incoming, outgoing), PumpAsync(outgoing, incoming));
    }

    private async Task PumpAsync(Socket from, Socket to)
    {
        var buffer = new byte[256 << 10];
        try
        {
            while (true)
            {
                // 等待短于一毫秒会被当成不等，所以线路越快，一次搬得越多。
                var step = _bytesPerSecond is { } limit ? Math.Clamp(limit / 100, 4 << 10, buffer.Length) : buffer.Length;
                var count = await from.ReceiveAsync(buffer.AsMemory(0, step));
                lock (_lock)
                {
                    // 冻住的连接即使后来恢复，也不会再通。
                    if (_isFrozen || _frozen.Contains(from)) return;
                    _carried += count;
                    if (_snapPoints.TryPeek(out var point) && _carried >= point)
                    {
                        _snapPoints.Dequeue();
                        CloseAll();
                        return;
                    }
                }
                if (count == 0)
                {
                    to.Shutdown(SocketShutdown.Send);
                    return;
                }
                for (var sent = 0; sent < count;) sent += await to.SendAsync(buffer.AsMemory(sent, count - sent));
                if (_bytesPerSecond is { } speed) await Task.Delay(TimeSpan.FromSeconds((double)count / speed));
            }
        }
        catch (Exception error) when (error is SocketException or ObjectDisposedException)
        {
            from.Dispose();
            to.Dispose();
        }
    }

    public void Dispose()
    {
        Cut();
        _listener.Dispose();
    }
}
