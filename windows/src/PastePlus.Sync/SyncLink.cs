using System.Buffers.Binary;
using System.Net;
using System.Net.Sockets;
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

    /// <param name="Sealed">null 表示对方已经没有这份内容了。</param>
    public sealed record Chunk(string Blob, long Index, ReadOnlyMemory<byte>? Sealed) : SyncFrame;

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

    private const double ConnectTimeout = 5;
    private static readonly byte[] LinkTag = "PPL1"u8.ToArray();
    private static readonly byte[] PairingTag = "PPP1"u8.ToArray();

    private readonly SyncQueue _queue;
    private readonly SyncDeviceIdentity _identity;
    /// <summary>作为接听方时，用哪些钥匙去试对方的第一条消息。</summary>
    private readonly Func<IReadOnlyList<SyncLinkMode>>? _incomingModes;
    private readonly Channel<byte[]> _outgoing = Channel.CreateUnbounded<byte[]>(new() { SingleReader = true });
    private readonly CancellationTokenSource _closed = new();
    private Socket? _socket;
    private SyncHandshake? _handshake;
    private SyncHandshake.Session? _session;
    private bool _isClosing;
    private int _probe;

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

    public double LastReceived { get; private set; } = SyncClock.Now;

    // 由引擎维护的会话信息。
    public SyncLinkPurpose Purpose { get; set; } = SyncLinkPurpose.Main;
    public string? PeerId { get; set; }
    public SyncHello? RemoteHello { get; set; }
    public bool DidSendHello { get; set; }
    public bool IsRegistered { get; set; }

    public Action<SyncLink>? OnOpen { get; set; }
    public Action<SyncLink, SyncFrame>? OnFrame { get; set; }
    public Action<SyncLink, SyncError>? OnClose { get; set; }

    /// <summary>对方的 IP，不带网卡后缀。</summary>
    public string? RemoteHost { get; private set; }

    /// <summary>拨通的地址，下次可以直接用。IPv6 的链路本地地址离开网卡名就没有意义，不记。</summary>
    public SyncEndpoint? RemoteEndpoint { get; private set; }

    // MARK: 生命周期

    public void Start(double timeout)
    {
        if (_socket is { } accepted) Run(accepted); else _ = ConnectAsync(Endpoint!.Value);
        _queue.PostDelayed(timeout, () =>
        {
            if (_session is null) Close(SyncError.TimedOut);
        });
    }

    private async Task ConnectAsync(SyncEndpoint endpoint)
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
            Run(socket);
            if (!IsClosed) BeginHandshake();
        });
    }

    private void Run(Socket socket)
    {
        try
        {
            Configure(socket);
            var remote = (IPEndPoint)socket.RemoteEndPoint!;
            RemoteHost = SyncAddress.Host(remote.Address);
            if (IsInitiator && !remote.Address.IsIPv6LinkLocal) RemoteEndpoint = new SyncEndpoint(RemoteHost, (ushort)remote.Port);
        }
        catch (Exception error) when (IsConnectionError(error))
        {
            Close();
            return;
        }
        _ = ReceiveAsync(socket);
        _ = SendAsync(socket);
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
        (OnOpen, OnFrame, OnClose) = (null, null, null);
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

    private void ReceiveHandshake(byte[] frame)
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

    private SyncHandshake? Accept(byte[] frame)
    {
        if (frame.Length <= 4) return null;
        foreach (var candidate in _incomingModes!())
        {
            if (!frame.AsSpan(0, 4).SequenceEqual(Tag(candidate))) continue;
            var handshake = CreateHandshake(candidate);
            try
            {
                handshake.Read(frame.AsSpan(4));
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
                var body = new byte[count];
                if (!await FillAsync(socket, body).ConfigureAwait(false)) break;
                if (!await _queue.InvokeAsync(() => Receive(body)).ConfigureAwait(false)) return;
            }
        }
        catch (Exception error) when (IsConnectionError(error))
        {
        }
        _queue.Post(() => Close());
    }

    private async Task<bool> FillAsync(Socket socket, Memory<byte> buffer)
    {
        while (buffer.Length > 0)
        {
            var got = await socket.ReceiveAsync(buffer, SocketFlags.None, _closed.Token).ConfigureAwait(false);
            if (got == 0) return false;
            buffer = buffer[got..];
        }
        return true;
    }

    /// <summary>处理一帧。返回还要不要继续收。</summary>
    private bool Receive(byte[] body)
    {
        if (IsClosed) return false;
        LastReceived = SyncClock.Now;
        IsAwaitingPong = false;
        if (_isClosing) return true;
        try
        {
            if (_session is null) ReceiveHandshake(body); else ReceiveSealed(body);
        }
        catch (SyncException error)
        {
            Close(error.Error);
        }
        return !IsClosed;
    }

    private void ReceiveSealed(byte[] frame)
    {
        var plain = _session!.Receiving.Open(frame);
        if (plain.Length == 0) throw new SyncException(SyncError.Malformed);
        var reader = new SyncByteReader(plain.AsSpan(1));
        switch ((FrameType)plain[0])
        {
            case FrameType.Envelope:
                OnFrame?.Invoke(this, new SyncFrame.Envelope(plain.AsMemory(1)));
                break;
            case FrameType.Chunk:
                OnFrame?.Invoke(this, new SyncFrame.Chunk(Convert.ToHexStringLower(reader.Take(8)), reader.U32(), plain.AsMemory(13)));
                break;
            case FrameType.MissingChunk:
                OnFrame?.Invoke(this, new SyncFrame.Chunk(Convert.ToHexStringLower(reader.Take(8)), reader.U32(), Sealed: null));
                break;
            case FrameType.Ping:
                Send(FrameType.Pong, [], []);
                break;
            case FrameType.Pairing:
                OnFrame?.Invoke(this, new SyncFrame.Pairing(plain.AsMemory(1)));
                break;
            // 以后新增的帧类型，忽略即可。
        }
    }

    public void SendEnvelope(byte[] envelope) => Send(FrameType.Envelope, [], envelope);

    public void SendPairing(byte[] message) => Send(FrameType.Pairing, [], message);

    /// <param name="data">加密好的一块；null 表示已经没有这份内容了。</param>
    public void SendChunk(string blob, long index, byte[]? data)
    {
        if (!SyncBytes.IsId(blob)) return;
        Span<byte> head = stackalloc byte[12];
        Convert.FromHexString(blob).CopyTo(head);
        BinaryPrimitives.WriteUInt32BigEndian(head[8..], (uint)index);
        Send(data is null ? FrameType.MissingChunk : FrameType.Chunk, head, data ?? []);
    }

    private void Send(FrameType type, ReadOnlySpan<byte> head, ReadOnlySpan<byte> data)
    {
        if (IsClosed || _isClosing || _session is null) return;
        // 长度、明文、校验放在同一块内存里，就地加密：大内容每块 1 MB，少复制一次是一次。
        var plain = 1 + head.Length + data.Length;
        var frame = new byte[4 + plain + SyncCipher.TagSize];
        BinaryPrimitives.WriteInt32BigEndian(frame, frame.Length - 4);
        frame[4] = (byte)type;
        head.CopyTo(frame.AsSpan(5));
        data.CopyTo(frame.AsSpan(5 + head.Length));
        _session.Sending.SealInPlace(frame.AsSpan(4));
        _outgoing.Writer.TryWrite(frame);
    }

    private void Transmit(byte[] data)
    {
        var frame = new byte[4 + data.Length];
        BinaryPrimitives.WriteInt32BigEndian(frame, data.Length);
        data.CopyTo(frame, 4);
        _outgoing.Writer.TryWrite(frame);
    }

    private async Task SendAsync(Socket socket)
    {
        try
        {
            await foreach (var frame in _outgoing.Reader.ReadAllAsync(_closed.Token).ConfigureAwait(false))
            {
                for (var rest = frame.AsMemory(); rest.Length > 0;)
                {
                    rest = rest[await socket.SendAsync(rest, SocketFlags.None, _closed.Token).ConfigureAwait(false)..];
                }
            }
            socket.Shutdown(SocketShutdown.Send);
        }
        catch (Exception error) when (IsConnectionError(error))
        {
            _queue.Post(() => Close());
        }
    }

    // MARK: 存活检查

    public bool IsAwaitingPong { get; private set; }

    /// <summary>问对方一声。<paramref name="timeout"/> 秒内没有收到任何数据，就认为连接已经断了。</summary>
    public void Probe(double timeout)
    {
        if (IsClosed || _session is null || IsAwaitingPong) return;
        IsAwaitingPong = true;
        var probe = ++_probe;
        Send(FrameType.Ping, [], []);
        _queue.PostDelayed(timeout, () =>
        {
            if (IsAwaitingPong && _probe == probe) Close(SyncError.TimedOut);
        });
    }
}
