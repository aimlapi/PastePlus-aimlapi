using System.Buffers.Binary;
using System.Net;
using System.Net.Sockets;
using System.Runtime.ExceptionServices;
using System.Threading.Channels;

namespace PastePlus.Sync;

/// <summary>连接的用途：平时连接用某一把空间密钥，配对时没有。</summary>
/// <param name="Key">null 表示配对。</param>
internal sealed record SyncLinkMode(SyncSpaceKey? Key)
{
    public static readonly SyncLinkMode Pairing = new(Key: null);
}

internal abstract record SyncFrame
{
    public sealed record Envelope(ReadOnlyMemory<byte> Data) : SyncFrame;

    /// <param name="Frame">内容在 <see cref="SyncLink.ReceivedContent"/>，用完要归还。null 表示对方已经没有这份内容了。</param>
    public sealed record Chunk(string Blob, long Index, SyncBuffer? Frame) : SyncFrame;

    public sealed record Pairing(ReadOnlyMemory<byte> Data) : SyncFrame;
}

/// <summary>
/// 两台设备之间的一条直连：分帧、握手、加解密。消息的含义由 <see cref="SyncEngine"/> 处理。
/// 所有成员都只在引擎的队列上使用，收发循环把结果投递回那条队列。
/// <code>
/// 帧：长度 u32 | 内容
/// 握手第一帧的内容前面带 4 个字符，说明是平时连接（PPL1）还是配对（PPP1）
/// 握手之后每一帧都加密，解开后：类型 u8 | 数据
/// </code>
/// </summary>
internal sealed class SyncLink
{
    private enum FrameType : byte
    {
        Envelope = 1,
        Chunk,
        MissingChunk,
        Ping,
        Pong,
        Pairing,
    }

    /// <summary>走组网工具的中转、线路又差时，光是连上就要六七秒。</summary>
    private const double ConnectTimeout = 10;
    /// <summary>传大内容的帧，内容前面有：类型 1、编号 8、序号 4。</summary>
    private const int ChunkHead = 13;
    /// <summary>不超过这个大小的帧，再慢的线路也是一下就收完。</summary>
    private const int SmallFrame = 16 * 1024;
    private static readonly byte[] LinkTag = "PPL1"u8.ToArray();
    private static readonly byte[] PairingTag = "PPP1"u8.ToArray();

    private readonly SyncQueue _queue;
    private readonly SyncDeviceIdentity _identity;
    /// <summary>作为接听方时，用哪些钥匙去试对方的第一条消息。</summary>
    private readonly Func<IReadOnlyList<SyncLinkMode>>? _incomingModes;
    private readonly Channel<SyncBuffer> _outgoing = Channel.CreateUnbounded<SyncBuffer>(new() { SingleReader = true });
    private readonly CancellationTokenSource _closed = new();
    private Socket? _socket;
    private SyncHandshake? _handshake;
    private SyncHandshake.Session? _session;
    private bool _isClosing;
    private double _lastSent;
    private double? _pingSentAt;
    /// <summary>只在接收循环里用：上次说「还在收」的时间。</summary>
    private double _lastPart;

    /// <summary>主动拨号。</summary>
    public SyncLink(int number, SyncEndpoint endpoint, SyncLinkMode mode, SyncDeviceIdentity identity, SyncQueue queue)
    {
        (Number, Endpoint, Mode, _identity, _queue) = (number, endpoint, mode, identity, queue);
    }

    /// <summary>接听。</summary>
    public SyncLink(int number, Socket socket, SyncDeviceIdentity identity, SyncQueue queue, Func<IReadOnlyList<SyncLinkMode>> modes)
    {
        (Number, _socket, _identity, _queue, _incomingModes) = (number, socket, identity, queue, modes);
        DidConnect = true;
    }

    public int Number { get; }

    /// <summary>主动拨号时用的地址。</summary>
    public SyncEndpoint? Endpoint { get; }

    public bool IsInitiator => Endpoint is not null;
    public SyncLinkMode? Mode { get; private set; }
    public byte[]? RemotePublicKey { get; private set; }
    public byte[]? Transcript { get; private set; }
    public bool IsClosed { get; private set; }

    /// <summary>已经连上对方的端口。连上之后才被断开，多半是对方不认这把钥匙。</summary>
    public bool DidConnect { get; private set; }

    /// <summary>最近一次收到数据的时间。一帧还没收完也算：线路慢的时候，一块内容要传好几秒。</summary>
    public double LastReceived { get; private set; } = SyncClock.Now;

    // 由引擎维护的会话信息。
    public SyncLinkPurpose Purpose { get; set; } = SyncLinkPurpose.Main;
    public string? PeerId { get; set; }
    public SyncHello? RemoteHello { get; set; }
    public bool DidSendHello { get; set; }
    public bool IsRegistered { get; set; }

    /// <summary>在这条连接上要过的内容。</summary>
    public SyncFetchQueue Fetches { get; } = new();

    public Action<SyncLink>? OnOpen { get; set; }
    public Action<SyncLink, SyncFrame>? OnFrame { get; set; }
    /// <summary>一帧大数据收到了一部分：已经到的字节数、整帧的字节数。</summary>
    public Action<SyncLink, int, int>? OnPartial { get; set; }
    public Action<SyncLink, SyncError>? OnClose { get; set; }

    /// <summary>对方的 IP，不带网卡后缀。</summary>
    public string? RemoteHost { get; private set; }

    /// <summary>下次还能直接用的 IP。IPv6 的链路本地地址离开网卡名就没有意义，不记。</summary>
    public string? LastingHost => RemoteHost?.StartsWith("fe80", StringComparison.OrdinalIgnoreCase) == true ? null : RemoteHost;

    /// <summary>拨通的地址，下次可以直接用。</summary>
    public SyncEndpoint? RemoteEndpoint { get; private set; }

    // MARK: 生命周期

    /// <param name="timeout">连上之后，最多等多久完成握手。能不能连上另外计时。</param>
    public void Start(double timeout)
    {
        if (_socket is { } accepted) Run(accepted, timeout); else _ = ConnectAsync(Endpoint!.Value, timeout);
    }

    private async Task ConnectAsync(SyncEndpoint endpoint, double timeout)
    {
        Socket? socket = null;
        try
        {
            using var limit = CancellationTokenSource.CreateLinkedTokenSource(_closed.Token);
            limit.CancelAfter(TimeSpan.FromSeconds(ConnectTimeout));
            if (IPAddress.TryParse(endpoint.Host, out var address))
            {
                socket = new Socket(address.AddressFamily, SocketType.Stream, ProtocolType.Tcp);
                await socket.ConnectAsync(new IPEndPoint(address, endpoint.Port), limit.Token).ConfigureAwait(false);
            }
            else
            {
                // 域名可能同时有 IPv4 和 IPv6 地址，系统会挨个试。
                socket = new Socket(SocketType.Stream, ProtocolType.Tcp);
                await socket.ConnectAsync(new DnsEndPoint(endpoint.Host, endpoint.Port), limit.Token).ConfigureAwait(false);
            }
        }
        catch (Exception error) when (IsConnectionError(error))
        {
            socket?.Dispose();
            _queue.Post(() => Close());
            return;
        }
        _queue.Post(() =>
        {
            if (IsClosed)
            {
                socket.Dispose();
                return;
            }
            (_socket, DidConnect) = (socket, true);
            Run(socket, timeout);
            if (!IsClosed) BeginHandshake();
        });
    }

    private void Run(Socket socket, double timeout)
    {
        try
        {
            Configure(socket);
            var remote = (IPEndPoint)socket.RemoteEndPoint!;
            RemoteHost = SyncAddress.Host(remote.Address);
            if (IsInitiator && LastingHost is { } host) RemoteEndpoint = new SyncEndpoint(host, (ushort)remote.Port);
        }
        catch (Exception error) when (IsConnectionError(error))
        {
            Close();
            return;
        }
        _ = ReceiveAsync(socket);
        _ = SendAsync(socket);
        // 从连上开始计时。网络刚恢复或者线路很差时，光是连上就要好几秒，不能刚连上就放弃。
        _queue.PostDelayed(timeout, () =>
        {
            if (_session is null) Close(SyncError.TimedOut);
        });
    }

    private static void Configure(Socket socket)
    {
        socket.NoDelay = true;
        socket.SetSocketOption(SocketOptionLevel.Socket, SocketOptionName.KeepAlive, true);
        socket.SetSocketOption(SocketOptionLevel.Tcp, SocketOptionName.TcpKeepAliveTime, 30);
        socket.SetSocketOption(SocketOptionLevel.Tcp, SocketOptionName.TcpKeepAliveInterval, 10);
        socket.SetSocketOption(SocketOptionLevel.Tcp, SocketOptionName.TcpKeepAliveRetryCount, 3);
    }

    private static bool IsConnectionError(Exception error) => error is SocketException or OperationCanceledException or ObjectDisposedException or IOException;

    public void Close(SyncError reason = SyncError.Closed)
    {
        if (IsClosed) return;
        IsClosed = true;
        _outgoing.Writer.TryComplete();
        _closed.Cancel();
        _socket?.Dispose();
        _session?.Sending.Dispose();
        _session?.Receiving.Dispose();
        var handler = OnClose;
        (OnOpen, OnFrame, OnPartial, OnClose) = (null, null, null, null);
        handler?.Invoke(this, reason);
    }

    /// <summary>把排好的数据发完再断开，用于告别消息。此后收到的内容一概不理。</summary>
    public void CloseAfterSending()
    {
        if (IsClosed || _isClosing) return;
        _isClosing = true;
        // 发送循环发完后只关闭自己这个方向，等对方也关闭才算结束。直接关掉的话，对方可能来不及读到最后一句。
        _outgoing.Writer.TryComplete();
        if (_socket is null) Close(); else _queue.PostDelayed(1, () => Close());
    }

    // MARK: 握手

    private void BeginHandshake()
    {
        _handshake = CreateHandshake(Mode!);
        Transmit([.. Tag(Mode!), .. _handshake.Write()]);
    }

    private static byte[] Tag(SyncLinkMode mode) => mode.Key is null ? PairingTag : LinkTag;

    private SyncHandshake CreateHandshake(SyncLinkMode mode) => new(IsInitiator, mode.Key?.LinkKeys, _identity.PrivateKey);

    private void ReceiveHandshake(ReadOnlySpan<byte> frame)
    {
        if (!IsInitiator && _handshake is null)
        {
            // 陌生设备的第一条消息解不开，直接断开，不回复任何东西。
            _handshake = Accept(frame) ?? throw new SyncException(SyncError.AuthenticationFailed);
        }
        else
        {
            _handshake!.Read(frame);
        }
        if (_handshake.IsMyTurn) Transmit(_handshake.Write());
        if (!_handshake.IsFinished) return;
        _session = _handshake.Finish();
        _handshake = null;
        (RemotePublicKey, Transcript) = (_session.RemotePublicKey, _session.Transcript);
        OnOpen?.Invoke(this);
    }

    private SyncHandshake? Accept(ReadOnlySpan<byte> frame)
    {
        if (frame.Length <= 4) return null;
        foreach (var candidate in _incomingModes!())
        {
            if (!frame[..4].SequenceEqual(Tag(candidate))) continue;
            var handshake = CreateHandshake(candidate);
            try
            {
                handshake.Read(frame[4..]);
            }
            catch (SyncException)
            {
                continue;
            }
            Mode = candidate;
            return handshake;
        }
        return null;
    }

    // MARK: 收发

    private async Task ReceiveAsync(Socket socket)
    {
        var header = new byte[4];
        try
        {
            while (true)
            {
                if (!await FillAsync(socket, header).ConfigureAwait(false)) break;
                var count = BinaryPrimitives.ReadUInt32BigEndian(header);
                // 上一帧处理完才会读下一帧，所以这里看到的一定是最新的状态。
                if (count == 0 || count > (_session is null ? SyncProtocol.MaximumHandshakeFrame : SyncProtocol.MaximumFrame))
                {
                    _queue.Post(() => Close(SyncError.Malformed));
                    return;
                }
                var frame = SyncBuffer.Rent((int)count);
                if (!await FillAsync(socket, frame.Memory).ConfigureAwait(false)) break;
                if (!await _queue.InvokeAsync(() => Receive(frame)).ConfigureAwait(false)) return;
            }
        }
        catch (Exception error) when (IsConnectionError(error))
        {
        }
        catch (Exception error)
        {
            // 程序自己的错误：断开重连，不能让连接就这么挂着；再交给队列记进日志。
            _queue.Post(() =>
            {
                Close(SyncError.Malformed);
                ExceptionDispatchInfo.Throw(error);
            });
        }
        _queue.Post(() => Close());
    }

    private async Task<bool> FillAsync(Socket socket, Memory<byte> buffer)
    {
        var total = buffer.Length;
        while (buffer.Length > 0)
        {
            var got = await socket.ReceiveAsync(buffer, SocketFlags.None, _closed.Token).ConfigureAwait(false);
            if (got == 0) return false;
            buffer = buffer[got..];
            if (buffer.Length < SmallFrame || SyncClock.Now - _lastPart < 0.3) continue;
            _lastPart = SyncClock.Now;
            var received = total - buffer.Length;
            _queue.Post(() =>
            {
                DidReceive(isLarge: true);
                OnPartial?.Invoke(this, received, total);
            });
        }
        return true;
    }

    /// <summary>又收到了数据，说明连接还活着。</summary>
    private void DidReceive(bool isLarge)
    {
        LastReceived = SyncClock.Now;
        _pingSentAt = null;
        // 大块内容收得慢时，隔一秒回一声。对方只管发，一直听不到动静会以为断线了。
        if (isLarge && SyncClock.Now - _lastSent >= 1) Send(FrameType.Pong, []);
    }

    /// <summary>处理一帧。返回还要不要继续收。</summary>
    private bool Receive(SyncBuffer frame)
    {
        if (IsClosed) return false;
        DidReceive(isLarge: frame.Length > SmallFrame);
        if (_isClosing) return true;
        try
        {
            if (_session is null) ReceiveHandshake(frame.Span); else ReceiveSealed(frame);
        }
        catch (SyncException error)
        {
            Close(error.Error);
        }
        return !IsClosed;
    }

    private void ReceiveSealed(SyncBuffer frame)
    {
        var plain = _session!.Receiving.OpenInPlace(frame.Span);
        if (plain.Length == 0) throw new SyncException(SyncError.Malformed);
        var reader = new SyncByteReader(plain[1..]);
        var content = frame.Memory[1..plain.Length];
        switch ((FrameType)plain[0])
        {
            case FrameType.Envelope:
                OnFrame?.Invoke(this, new SyncFrame.Envelope(content));
                break;
            case FrameType.Chunk:
                // 由引擎写完之后归还。
                OnFrame?.Invoke(this, new SyncFrame.Chunk(Convert.ToHexStringLower(reader.Take(8)), reader.U32(), frame));
                return;
            case FrameType.MissingChunk:
                OnFrame?.Invoke(this, new SyncFrame.Chunk(Convert.ToHexStringLower(reader.Take(8)), reader.U32(), Frame: null));
                break;
            case FrameType.Ping:
                Send(FrameType.Pong, []);
                break;
            case FrameType.Pairing:
                OnFrame?.Invoke(this, new SyncFrame.Pairing(content));
                break;
            // 以后新增的帧类型，忽略即可。
        }
        frame.Dispose();
    }

    /// <summary>收到的一块里，仍然加密着的内容。</summary>
    public static Span<byte> ReceivedContent(SyncBuffer frame) => frame.Span[ChunkHead..^SyncCipher.TagSize];

    /// <summary>发送一块要用的整帧，<see cref="ChunkContent"/> 那一段空着：读文件和两层加密都直接在里面做，不再复制。</summary>
    public static SyncBuffer ChunkFrame(string blob, long index, int length)
    {
        var frame = SyncBuffer.Rent(4 + ChunkHead + length + SyncCipher.TagSize);
        WriteChunkHead(frame.Span[4..], FrameType.Chunk, blob, index);
        return frame;
    }

    public static Span<byte> ChunkContent(SyncBuffer frame) => frame.Span[(4 + ChunkHead)..^SyncCipher.TagSize];

    private static void WriteChunkHead(Span<byte> output, FrameType type, string blob, long index)
    {
        output[0] = (byte)type;
        Convert.FromHexString(blob).CopyTo(output[1..]);
        BinaryPrimitives.WriteUInt32BigEndian(output[9..], (uint)index);
    }

    private bool CanSend => !IsClosed && !_isClosing && _session is not null;

    public void SendEnvelope(byte[] envelope) => Send(FrameType.Envelope, envelope);

    public void SendPairing(byte[] message) => Send(FrameType.Pairing, message);

    /// <param name="frame">由 <see cref="ChunkFrame"/> 得到，发完自动归还。</param>
    public void SendChunk(SyncBuffer frame)
    {
        if (CanSend) Seal(frame); else frame.Dispose();
    }

    /// <summary>告诉对方已经没有这份内容了。</summary>
    public void SendMissingChunk(string blob, long index)
    {
        if (!SyncBytes.IsId(blob)) return;
        Span<byte> plain = stackalloc byte[ChunkHead];
        WriteChunkHead(plain, FrameType.MissingChunk, blob, index);
        Send(FrameType.MissingChunk, plain[1..]);
    }

    private void Send(FrameType type, ReadOnlySpan<byte> data)
    {
        if (!CanSend) return;
        var frame = SyncBuffer.Rent(4 + 1 + data.Length + SyncCipher.TagSize);
        frame.Span[4] = (byte)type;
        data.CopyTo(frame.Span[5..]);
        Seal(frame);
    }

    /// <summary>就地加密并排队发送。</summary>
    private void Seal(SyncBuffer frame)
    {
        _session!.Sending.SealInPlace(frame.Span[4..]);
        Enqueue(frame);
    }

    private void Transmit(byte[] data)
    {
        var frame = SyncBuffer.Rent(4 + data.Length);
        data.CopyTo(frame.Span[4..]);
        Enqueue(frame);
    }

    private void Enqueue(SyncBuffer frame)
    {
        BinaryPrimitives.WriteInt32BigEndian(frame.Span, frame.Length - 4);
        _lastSent = SyncClock.Now;
        _outgoing.Writer.TryWrite(frame);
    }

    private async Task SendAsync(Socket socket)
    {
        try
        {
            await foreach (var frame in _outgoing.Reader.ReadAllAsync(_closed.Token).ConfigureAwait(false))
            {
                for (var rest = frame.Memory; rest.Length > 0;)
                {
                    rest = rest[await socket.SendAsync(rest, SocketFlags.None, _closed.Token).ConfigureAwait(false)..];
                }
                frame.Dispose();
            }
            socket.Shutdown(SocketShutdown.Send);
        }
        catch (Exception error) when (IsConnectionError(error))
        {
            _queue.Post(() => Close());
        }
    }

    // MARK: 存活检查

    public bool IsAwaitingPong => _pingSentAt is not null;

    /// <summary>问过对方以后，已经这么久没有任何回音。</summary>
    public bool HasBeenSilent(double seconds) => SyncClock.Now - _pingSentAt >= seconds;

    /// <summary>问对方一声。<paramref name="timeout"/> 秒内没有收到任何数据，就认为连接已经断了。</summary>
    /// <param name="isHeardElsewhere">对方是不是还在别的连接上说话。是的话只是线路太挤，再等一轮，断开重来只会更慢。</param>
    public void Probe(double timeout, Func<bool>? isHeardElsewhere = null)
    {
        if (IsClosed || _session is null || IsAwaitingPong) return;
        var sentAt = SyncClock.Now;
        _pingSentAt = sentAt;
        Send(FrameType.Ping, []);
        Wait();

        void Wait() => _queue.PostDelayed(timeout, () =>
        {
            if (_pingSentAt != sentAt) return;
            if (isHeardElsewhere?.Invoke() == true) Wait(); else Close(SyncError.TimedOut);
        });
    }
}
