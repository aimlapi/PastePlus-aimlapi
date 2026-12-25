using System.Text.Json;

namespace PastePlus.Sync;

/// <summary>一次正在进行的配对。只在引擎的队列上使用。</summary>
internal sealed class SyncPairingSession(SyncLink link, bool isHost)
{
    public SyncLink Link { get; } = link;
    public bool IsHost { get; } = isHost;
    public byte[] Nonce { get; } = System.Security.Cryptography.RandomNumberGenerator.GetBytes(32);
    public byte[]? Commitment { get; set; }
    public string PeerName { get; set; } = "";
    public SyncPlatform PeerPlatform { get; set; } = SyncPlatform.Mac;
    public string? Digits { get; set; }
    public bool IsConfirmed { get; set; }
    public SyncDeviceRecord? PeerRecord { get; set; }
    public bool DidSendWelcome { get; set; }
}

public sealed partial class SyncEngine
{
    private const int MaximumFailures = 5;
    private const double FailureWindow = 600;
    private const double VerificationTimeout = 120;

    private readonly List<double> _pairingFailures = [];
    private DateTimeOffset? _pairingUntil;
    private SyncPairingSession? _pairing;
    private SyncLink? _pairingAttempt;

    /// <summary>只在窗口打开、且没有别的设备正在配对时才接受。</summary>
    internal bool AcceptsPairing => _pairing is null && _pairingUntil > DateTimeOffset.UtcNow;

    // MARK: 公开方法

    /// <summary>打开「添加设备」窗口，等另一台设备来连。</summary>
    public void OpenPairingWindow() => Queue.Post(() =>
    {
        if (!_isRunning || !Vault.IsConfigured || _pairing is not null) return;
        var now = SyncClock.Now;
        _pairingFailures.RemoveAll(time => now - time > FailureWindow);
        if (_pairingFailures.Count >= MaximumFailures)
        {
            Fail(SyncPairingFailure.TooManyAttempts);
            return;
        }
        var until = DateTimeOffset.UtcNow.AddSeconds(Configuration.Timing.PairingWindow);
        _pairingUntil = until;
        _transport.RefreshAdvertisement();
        Show(new SyncPairingState.Hosting(until));
        Queue.PostDelayed(Configuration.Timing.PairingWindow, () =>
        {
            if (_pairingUntil != until || _pairing is not null) return;
            ClosePairing();
            Fail(SyncPairingFailure.Expired);
        });
    });

    /// <summary>关闭配对窗口，或取消正在进行的配对。</summary>
    public void CancelPairing() => Queue.Post(() =>
    {
        ClosePairing();
        Show(new SyncPairingState.Idle());
    });

    /// <summary>在局域网里寻找正在等待配对的设备，结果通过 <see cref="SyncEvent.NearbyChanged"/> 给出。</summary>
    public void BrowseForNearbyDevices(bool isEnabled) => Queue.Post(() => _transport.BrowseForPairing(isEnabled));

    /// <summary>加入附近那台设备所在的同步空间。</summary>
    public void PairWithNearby(string id) => Queue.Post(() => BeginJoining(_transport.EndpointsOfNearby(id)));

    /// <summary>按地址加入，用于 Tailscale 等发现不了对方的网络。</summary>
    public void PairAt(SyncEndpoint endpoint) => Queue.Post(() => BeginJoining([endpoint]));

    /// <summary>用户核对 6 位数字的结果。</summary>
    public void ConfirmPairing(bool matches) => Queue.Post(() =>
    {
        if (_pairing is not { Digits: { } digits, IsConfirmed: false } session) return;
        if (!matches)
        {
            Send(new SyncPairingMessage(SyncPairingStep.Cancel), session);
            session.Link.CloseAfterSending();
            EndPairing(countsAsFailure: true);
            Show(new SyncPairingState.Idle());
            return;
        }
        session.IsConfirmed = true;
        Show(new SyncPairingState.Verifying(digits, session.PeerName, session.PeerPlatform, IsConfirmed: true));
        if (session.IsHost) WelcomeIfReady(session);
        else Send(new SyncPairingMessage(SyncPairingStep.Confirm, Device: SelfRecord with { AddedAt = SyncClock.WallMillis }), session);
    });

    // MARK: 流程

    private void Show(SyncPairingState state) => Emit(new SyncEvent.PairingChanged(state));

    private void Fail(SyncPairingFailure reason) => Show(new SyncPairingState.Failed(reason));

    private void ClosePairing()
    {
        if (_pairingUntil is null && _pairing is null && _pairingAttempt is null) return;
        if (_pairing is { } session)
        {
            Send(new SyncPairingMessage(SyncPairingStep.Cancel), session);
            session.Link.CloseAfterSending();
        }
        _pairingAttempt?.Close();
        EndPairing(countsAsFailure: false);
    }

    private void EndPairing(bool countsAsFailure)
    {
        if (countsAsFailure) _pairingFailures.Add(SyncClock.Now);
        (_pairing, _pairingUntil, _pairingAttempt) = (null, null, null);
        _transport.RefreshAdvertisement();
    }

    private void BeginJoining(IReadOnlyList<SyncEndpoint> endpoints)
    {
        if (Vault.IsConfigured || _pairing is not null || _pairingAttempt is not null) return;
        if (endpoints.Count == 0)
        {
            Fail(SyncPairingFailure.CannotConnect);
            return;
        }
        Show(new SyncPairingState.Connecting());
        Join(endpoints);
    }

    /// <summary>同一台设备可能有几个地址，挨个试，直到连上。</summary>
    private void Join(IReadOnlyList<SyncEndpoint> endpoints)
    {
        var link = new SyncLink(MakeLinkNumber(), endpoints[0], SyncLinkMode.Pairing, Vault.Identity, Queue);
        _pairingAttempt = link;
        link.OnOpen = _ =>
        {
            _pairingAttempt = null;
            var session = BeginSession(link, isHost: false);
            Send(new SyncPairingMessage(SyncPairingStep.Offer, Vault.State.Name, SyncPlatform.Windows, SyncPairingCode.Commitment(session.Nonce)), session);
        };
        link.OnClose = (_, _) =>
        {
            if (_pairingAttempt != link) return;
            _pairingAttempt = null;
            if (endpoints.Count > 1) Join([.. endpoints.Skip(1)]); else Fail(SyncPairingFailure.CannotConnect);
        };
        link.Start(Configuration.Timing.Handshake);
    }

    private void HostPairing(SyncLink link)
    {
        if (!AcceptsPairing)
        {
            link.Close();
            return;
        }
        BeginSession(link, isHost: true);
        _transport.RefreshAdvertisement();
    }

    private SyncPairingSession BeginSession(SyncLink link, bool isHost)
    {
        var session = new SyncPairingSession(link, isHost);
        _pairing = session;
        link.OnFrame = (_, frame) =>
        {
            if (_pairing != session) return;
            try
            {
                if (frame is not SyncFrame.Pairing(var data)) throw new SyncException(SyncError.Malformed);
                Receive(SyncJson.Decode(data.Span, SyncJson.Wire.SyncPairingMessage), session);
            }
            catch (SyncException error)
            {
                link.Close(error.Error);
            }
        };
        link.OnClose = (_, _) =>
        {
            if (_pairing != session) return;
            if (session.DidSendWelcome)
            {
                // 对方加入成功后会先断开；主人已经交出钥匙，就按成功处理。
                FinishHosting(session);
                return;
            }
            EndPairing(countsAsFailure: session.Digits is not null);
            Fail(SyncPairingFailure.ConnectionLost);
        };
        Queue.PostDelayed(VerificationTimeout, () =>
        {
            if (_pairing != session) return;
            EndPairing(countsAsFailure: true);
            link.Close(SyncError.TimedOut);
            Fail(SyncPairingFailure.Expired);
        });
        return session;
    }

    private static void Send(SyncPairingMessage message, SyncPairingSession session) =>
        session.Link.SendPairing(JsonSerializer.SerializeToUtf8Bytes(message, SyncJson.Wire.SyncPairingMessage));

    private void Receive(SyncPairingMessage message, SyncPairingSession session)
    {
        switch (message.Step)
        {
            case SyncPairingStep.Offer when session is { IsHost: true, Commitment: null } && message.Value is { Length: 32 }:
                session.Commitment = message.Value;
                Introduce(message, session);
                Send(new SyncPairingMessage(SyncPairingStep.Nonce, Vault.State.Name, SyncPlatform.Windows, session.Nonce), session);
                break;
            case SyncPairingStep.Nonce when session is { IsHost: false, Digits: null } && message.Value is { Length: 32 } theirs:
                Introduce(message, session);
                Send(new SyncPairingMessage(SyncPairingStep.Reveal, Value: session.Nonce), session);
                Verify(session, joiner: session.Nonce, host: theirs);
                break;
            case SyncPairingStep.Reveal when session is { IsHost: true, Digits: null, Commitment: { } commitment } && message.Value is { } theirs:
                // 公开的随机数必须和一开始承诺的一致，否则就是中间人在试探。
                if (!SyncPairingCode.Commitment(theirs).AsSpan().SequenceEqual(commitment)) throw new SyncException(SyncError.AuthenticationFailed);
                Verify(session, joiner: theirs, host: session.Nonce);
                break;
            case SyncPairingStep.Confirm when session is { IsHost: true, Digits: not null }:
                if (message.Device is not { IsValid: true } record || !record.PublicKey.AsSpan().SequenceEqual(session.Link.RemotePublicKey))
                {
                    throw new SyncException(SyncError.AuthenticationFailed);
                }
                session.PeerRecord = record;
                WelcomeIfReady(session);
                break;
            case SyncPairingStep.Welcome when session is { IsHost: false, IsConfirmed: true } && message.Space is { } space:
                Join(session, space);
                break;
            case SyncPairingStep.Done when session.DidSendWelcome:
                session.Link.Close();
                break;
            case SyncPairingStep.Cancel:
                EndPairing(countsAsFailure: session.Digits is not null);
                session.Link.Close();
                Fail(SyncPairingFailure.CancelledByPeer);
                break;
            default:
                throw new SyncException(SyncError.Malformed);
        }
    }

    private static void Introduce(SyncPairingMessage message, SyncPairingSession session)
    {
        var name = CleanName(message.Name ?? "");
        session.PeerName = name.Length == 0 ? UnknownDevice : name;
        session.PeerPlatform = message.Platform ?? SyncPlatform.Mac;
    }

    private void Verify(SyncPairingSession session, byte[] joiner, byte[] host)
    {
        session.Digits = SyncPairingCode.Digits(session.Link.Transcript!, joiner, host);
        Show(new SyncPairingState.Verifying(session.Digits, session.PeerName, session.PeerPlatform, IsConfirmed: false));
    }

    /// <summary>两边的用户都确认了，才交出空间密钥。</summary>
    private void WelcomeIfReady(SyncPairingSession session)
    {
        if (session is not { IsConfirmed: true, PeerRecord: not null, DidSendWelcome: false } || Vault.Space is not { } space) return;
        session.DidSendWelcome = true;
        Send(new SyncPairingMessage(SyncPairingStep.Welcome, Space: new SyncRekey(
            Vault.State.Epoch, space.Seed, [SelfRecord, .. Vault.State.Devices], Vault.State.Removed)), session);
    }

    private void FinishHosting(SyncPairingSession session)
    {
        if (session.PeerRecord is { } record && record.Id != Vault.Identity.Id && Record(record.Id) is null)
        {
            Vault.State.Devices.Add(record);
            SaveSoon();
            BroadcastInfo();
        }
        EndPairing(countsAsFailure: false);
        EmitStatus();
        Show(new SyncPairingState.Finished(session.PeerName));
    }

    private void Join(SyncPairingSession session, SyncRekey space)
    {
        var host = space.Devices.FirstOrDefault(device => device.PublicKey.AsSpan().SequenceEqual(session.Link.RemotePublicKey));
        if (SyncSpaceKey.FromSeed(space.Seed) is not { } key || space.Epoch is < 0 or > SyncProtocol.MaximumEpoch
            || host is null || !space.Devices.All(device => device.IsValid))
        {
            throw new SyncException(SyncError.Malformed);
        }
        Send(new SyncPairingMessage(SyncPairingStep.Done), session);
        EndPairing(countsAsFailure: false);
        session.Link.CloseAfterSending();
        if (session.Link.RemoteEndpoint is { } endpoint) Vault.State.Reachable[host.Id] = endpoint;
        Join(key, space.Epoch, space.Devices, space.Removed);
        Show(new SyncPairingState.Finished(session.PeerName));
    }
}
