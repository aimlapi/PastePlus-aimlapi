namespace PastePlus.Sync;

/// <summary>剪贴板变化的那一刻，这台电脑上的人在做什么。</summary>
public enum SyncPresence
{
    /// <summary>没有动静，或者内容带有「来自其他设备」的标记。</summary>
    Away,
    /// <summary>有人在用，但看不出是在复制，例如一直在打字。</summary>
    Present,
    /// <summary>刚点过鼠标或用过快捷键，多半就是在复制。</summary>
    Acting,
}

internal enum SyncSkipReason
{
    Unchanged,
    /// <summary>看样子是别的工具搬来的。</summary>
    CarriedByAnotherTool,
    /// <summary>刚触发了第 6 条。</summary>
    StartedPause,
    Paused,
}

internal enum SyncRemoteDecision
{
    /// <summary>写入剪贴板。写入方要先看一眼现在的内容：已经是同一份就不要重写，免得被别的工具再搬一圈。</summary>
    Write,
    /// <summary>和当前内容是同一份，那台设备宣布得更晚：多半是别的工具搬过去的，也可能是用户又复制了一次。</summary>
    Again,
    /// <summary>和当前内容是同一份，那台设备宣布得更早：其实是它复制的。</summary>
    Original,
    /// <summary>比当前内容旧，只记进历史。</summary>
    HistoryOnly,
    Duplicate,
}

/// <summary>
/// 决定「这次剪贴板变化要不要发出去」「收到的内容要不要写进剪贴板」，不让内容在几台电脑之间来回弹。
///
/// 难点是通用剪贴板、远程桌面、虚拟机之类的工具也在搬运剪贴板，而系统不告诉我们内容是谁写的。
/// 规则（编号与设计文档一致）：
/// 0. 只有最初复制的那台设备发送，收到的内容永不转发。由 <see cref="SyncEngine"/> 保证：它只发送本机的复制。
/// 1. 自己写进剪贴板的内容不当成新复制。由剪贴板监听按序号判断，不会走到这里。
/// 2. 和当前共享内容一致就不发。例外：共享剪贴板已 10 秒没动，又有人在操作，按重新复制处理。
/// 3. 看不出有人在复制时，刚见过的内容不发：那些工具搬来的，都是在别的电脑上见过的内容。
/// 4. 看不出有人在复制时，没见过的内容限量发送。有的工具每搬一次都会改写内容，靠这一条断掉循环。
/// 5. 编号去重，先后按混合时钟比较。
/// 6. 一分钟内发送超过 40 次，暂停 60 秒。
/// 7. 几台设备先后宣布了同一份内容，算最早的那台复制的。那些工具搬得比我们快时，内容会先被当成本机的复制。
///
/// 所有时间参数都用同一个单调时钟的秒数，睡眠期间也要继续走。
/// </summary>
internal sealed class SyncRelayPolicy
{
    private const double Settle = 10;
    private const double EchoWindow = 15;
    /// <summary>同一批文件反复出现、只是修改时间不同，几乎只会是工具搬的，可以记久一点。</summary>
    private const double FileEchoWindow = 600;
    private const int AwayLimit = 8;
    private const double BurstWindow = 60;
    private const int BurstLimit = 40;
    private const double PauseDuration = 60;
    private const int RememberedEvents = 512;
    private const int RememberedCopies = 16;

    /// <summary>规则 4 的额度。</summary>
    private static readonly (int Count, double Window)[] UncertainLimits = [(5, 30), (10, 600)];

    private readonly Dictionary<string, double> _lastSeen = new(StringComparer.Ordinal);
    private readonly List<double> _recentSends = [];
    private readonly List<double> _uncertainSends = [];
    private readonly HashSet<SyncTimestamp> _seenEvents = [];
    private readonly Queue<SyncTimestamp> _seenOrder = [];
    /// <summary>当前内容的编号，从早到晚。几台设备先后宣布了同一份内容时有好几个。</summary>
    private readonly List<SyncTimestamp> _current = [];
    private string? _currentFingerprint;
    private double? _lastShared;
    private int _awayStreak;
    private double? _pausedUntil;

    public SyncRelayPolicy(string device, SyncTimestamp? latest = null, IEnumerable<SyncTimestamp>? seen = null)
    {
        Device = device;
        Latest = latest;
        foreach (var id in seen ?? []) Remember(id);
    }

    public string Device { get; }

    /// <summary>见过的最大时刻，存盘后重启仍然有效。</summary>
    public SyncTimestamp? Latest { get; private set; }

    /// <summary>需要存盘的去重记录。</summary>
    public IReadOnlyCollection<SyncTimestamp> Remembered => _seenOrder;

    /// <summary>
    /// 本机剪贴板出现了不是 PastePlus 写入的新内容。
    /// 返回新事件的编号；返回 null 表示不发，原因见 <paramref name="reason"/>。
    /// </summary>
    public SyncTimestamp? DecideLocal(string fingerprint, SyncPresence presence, double now, long wallMillis, out SyncSkipReason reason)
    {
        reason = default;
        var isSame = fingerprint == _currentFingerprint;
        if (isSame || (_currentFingerprint is { } current && AreSameFiles(fingerprint, current)))
        {
            // 文件改过内容、大小却没变，也会走到这里，所以要有明确的复制动作才放行。
            var isSettled = _lastShared is not { } shared || now - shared >= Settle;
            if (!isSettled || !(presence == SyncPresence.Acting || (presence == SyncPresence.Present && isSame)))
            {
                reason = SyncSkipReason.Unchanged;
                return null;
            }
        }
        else if (presence != SyncPresence.Acting && IsKnown(fingerprint, now))
        {
            reason = SyncSkipReason.CarriedByAnotherTool;
            return null;
        }
        if (!SpendQuota(presence, now))
        {
            reason = SyncSkipReason.CarriedByAnotherTool;
            return null;
        }
        if (now < _pausedUntil)
        {
            reason = SyncSkipReason.Paused;
            return null;
        }
        _recentSends.RemoveAll(time => now - time > BurstWindow);
        _recentSends.Add(now);
        if (_recentSends.Count > BurstLimit)
        {
            _recentSends.Clear();
            _pausedUntil = now + PauseDuration;
            reason = SyncSkipReason.StartedPause;
            return null;
        }

        var id = SyncTimestamp.Next(Latest, wallMillis, Device);
        Latest = id;
        Remember(id);
        Share(id, fingerprint, now);
        return id;
    }

    public SyncRemoteDecision DecideRemote(SyncTimestamp id, string fingerprint, double now)
    {
        if (_seenEvents.Contains(id)) return SyncRemoteDecision.Duplicate;
        Remember(id);
        Observe(id);
        Note(fingerprint, now);
        if (fingerprint == _currentFingerprint)
        {
            var isOriginal = _current.Count > 0 && id < _current[0];
            Share(id, fingerprint, now);
            return isOriginal ? SyncRemoteDecision.Original : SyncRemoteDecision.Again;
        }
        if (_current.Count > 0 && id < _current[^1]) return SyncRemoteDecision.HistoryOnly;
        Share(id, fingerprint, now);
        return SyncRemoteDecision.Write;
    }

    /// <summary>当前内容刚刚真的到了某台设备的剪贴板上。大内容要传很久，别的工具从这时起才会把它再搬回来，规则 2 重新计时。</summary>
    public void DidArrive(string fingerprint, double now)
    {
        if (fingerprint != _currentFingerprint) return;
        _lastShared = now;
        Note(fingerprint, now);
    }

    /// <summary>指定发给一台设备。不算本机的新复制，但要记着见过：别的工具把它从那台设备搬回来时，不能再发给所有设备。</summary>
    public SyncTimestamp StartDelivery(string fingerprint, double now, long wallMillis)
    {
        var id = SyncTimestamp.Next(Latest, wallMillis, Device);
        Latest = id;
        Remember(id);
        Note(fingerprint, now);
        return id;
    }

    /// <summary>对方收全了，搬运工具从这时起才看得到它。</summary>
    public void DidDeliver(string fingerprint, double now) => Note(fingerprint, now);

    /// <summary>另一台设备指定发来的：不比较先后，一律算最新的。</summary>
    public void AcceptDelivery(SyncTimestamp id, string fingerprint, double now)
    {
        Remember(id);
        Observe(id);
        Share(id, fingerprint, now);
    }

    /// <summary>得知其他设备见过的时刻。即使不接收它的内容也要跟上，否则时钟较慢的一方后复制的会被当成旧的。</summary>
    public void Observe(SyncTimestamp id)
    {
        if (Latest is not { } latest || latest < id) Latest = id;
    }

    /// <summary>这个事件现在还是最新的吗？取大内容要花时间，取完后可能已经有了新的复制。</summary>
    public bool IsCurrent(SyncTimestamp id) => _current.Contains(id);

    /// <summary>连接刚建立时用：对方的内容是否比见过的都新。</summary>
    public bool IsNews(SyncTimestamp id) => !_seenEvents.Contains(id) && (_current.Count == 0 || id > _current[^1]);

    private static bool AreSameFiles(string a, string b) =>
        a.StartsWith('f') && SyncFingerprint.Family(a) is { } family && family == SyncFingerprint.Family(b);

    /// <summary>刚见过这份内容。搬运图片的工具可能重新编码，尺寸一样就算同一张。</summary>
    private bool IsKnown(string fingerprint, double now)
    {
        var family = SyncFingerprint.Family(fingerprint);
        return _lastSeen.Any(seen =>
            (now - seen.Value < EchoWindow && (seen.Key == fingerprint || (family is not null && SyncFingerprint.Family(seen.Key) == family)))
            || (now - seen.Value < FileEchoWindow && AreSameFiles(seen.Key, fingerprint)));
    }

    /// <summary>规则 4。</summary>
    private bool SpendQuota(SyncPresence presence, double now)
    {
        if (presence != SyncPresence.Away) _awayStreak = 0;
        if (presence == SyncPresence.Acting) return true;
        _uncertainSends.RemoveAll(time => now - time >= FileEchoWindow);
        if (UncertainLimits.Any(limit => _uncertainSends.Count(time => now - time < limit.Window) >= limit.Count)) return false;
        if (presence == SyncPresence.Away)
        {
            // 没人操作时，每连续发几次就停一次：真是循环的话，停这一次就断了。
            if (_awayStreak >= AwayLimit)
            {
                _awayStreak = 0;
                return false;
            }
            _awayStreak++;
        }
        _uncertainSends.Add(now);
        return true;
    }

    private void Share(SyncTimestamp id, string fingerprint, double now)
    {
        if (fingerprint != _currentFingerprint) _current.Clear();
        _current.Add(id);
        _current.Sort();
        // 同一份内容可能被宣布很多次，记最近几次就够了，但最早的那次要一直留着。
        if (_current.Count > RememberedCopies) _current.RemoveAt(1);
        _currentFingerprint = fingerprint;
        _lastShared = now;
        Note(fingerprint, now);
    }

    private void Note(string fingerprint, double now)
    {
        foreach (var (seen, time) in _lastSeen)
        {
            if (now - time >= FileEchoWindow) _lastSeen.Remove(seen);
        }
        _lastSeen[fingerprint] = now;
    }

    private void Remember(SyncTimestamp id)
    {
        if (!_seenEvents.Add(id)) return;
        _seenOrder.Enqueue(id);
        if (_seenOrder.Count > RememberedEvents) _seenEvents.Remove(_seenOrder.Dequeue());
    }
}
