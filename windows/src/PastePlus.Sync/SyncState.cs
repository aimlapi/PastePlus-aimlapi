namespace PastePlus.Sync;

/// <summary>保存密钥的地方。Windows 上用系统的数据保护加密，只有当前用户能解开。密钥不进数据库，也不进设置导出。</summary>
public interface ISyncSecretStore
{
    /// <summary>没有保存过，或者解不开时返回 null。</summary>
    byte[]? Read();

    void Write(byte[] data);
}

/// <summary>不能写进普通文件的内容，见 <see cref="ISyncSecretStore"/>。</summary>
/// <param name="Retired">换掉的旧钥匙，只用来认出还没换新钥匙的设备，30 天后删除。</param>
internal sealed record SyncSecrets(string DeviceId, byte[] PrivateKey, byte[]? Seed, IReadOnlyList<SyncRetiredKey> Retired);

internal sealed record SyncRetiredKey(byte[] Seed, long RetiredAt);

/// <summary>不含密钥的本机状态：名单、去重记录和上次可用的地址。</summary>
internal sealed class SyncState
{
    public int Version { get; set; } = 1;
    public string Name { get; set; } = "";
    public long RenamedAt { get; set; }
    public long? Color { get; set; }
    public long? ColoredAt { get; set; }
    /// <summary>这份状态属于哪台电脑。整个用户目录被搬到新电脑时，靠它发现并换一个新身份。</summary>
    public string Host { get; set; } = "";
    /// <summary>第几代空间密钥；用恢复码加入、还没连上任何设备时为 0。</summary>
    public int Epoch { get; set; }
    /// <summary>本机加入同步的时间。比它更晚加入的设备才提示「某某加入了同步」。</summary>
    public long JoinedAt { get; set; }
    public List<SyncDeviceRecord> Devices { get; set; } = [];
    public List<string> Removed { get; set; } = [];
    public SyncTimestamp? Latest { get; set; }
    public List<SyncTimestamp> Seen { get; set; } = [];
    /// <summary>每台设备上次连通的地址，下次先试它。</summary>
    public Dictionary<string, SyncEndpoint> Reachable { get; set; } = [];
    public Dictionary<string, long> LastSeen { get; set; } = [];

    /// <summary>本机的名字和颜色改了。</summary>
    public void DescribeItselfAs(SyncDeviceRecord own) =>
        (Name, RenamedAt, Color, ColoredAt) = (own.Name, own.RenamedAt, own.Color, own.ColoredAt);
}

/// <summary>读写本机状态。只在引擎的队列上使用。</summary>
internal sealed class SyncVault
{
    private const long RetiredKeyLifetime = 30L * 24 * 3600 * 1000;
    /// <summary>每次握手都要逐把试，不能无限攒下去。</summary>
    private const int MaximumRetiredKeys = 16;

    private readonly string _file;
    private readonly ISyncSecretStore _secrets;
    private readonly List<(SyncSpaceKey Key, long RetiredAt)> _retired = [];
    /// <summary>身份或钥匙变了，还没有存进密钥文件。</summary>
    private bool _hasUnsavedSecrets;

    public SyncVault(string directory, ISyncSecretStore secrets, string name, string host, long now)
    {
        _file = Path.Combine(directory, SyncEngine.StateFileName);
        _secrets = secrets;
        Directory.CreateDirectory(directory);
        State = Load(_file) ?? new SyncState { Name = name, RenamedAt = now, Host = host };
        var stored = Decode(secrets.Read());
        Space = stored?.Seed is { } seed ? SyncSpaceKey.FromSeed(seed) : null;
        foreach (var item in stored?.Retired ?? [])
        {
            if (now - item.RetiredAt < RetiredKeyLifetime && SyncSpaceKey.FromSeed(item.Seed) is { } key) _retired.Add((key, item.RetiredAt));
        }
        if (stored is not null && State.Host == host && SyncDeviceIdentity.Restore(stored.DeviceId, stored.PrivateKey) is { } known)
        {
            Identity = known;
            return;
        }
        // 第一次使用，或者这份数据是从另一台电脑迁移过来的：两台电脑不能共用一个身份。
        Identity = SyncDeviceIdentity.Create();
        if (State.Host != host) (State.Host, State.Name, State.RenamedAt) = (host, name, now);
        _hasUnsavedSecrets = true;
        Save();
    }

    public SyncState State { get; private set; }
    public SyncDeviceIdentity Identity { get; private set; }
    public SyncSpaceKey? Space { get; private set; }

    /// <summary>已经建立或加入了同步空间。</summary>
    public bool IsConfigured => Space is not null;

    /// <summary>当前钥匙在前，后面是还没过期的旧钥匙。</summary>
    public IReadOnlyList<SyncSpaceKey> UsableKeys => Space is null ? [.. _retired.Select(item => item.Key)] : [Space, .. _retired.Select(item => item.Key)];

    public SyncSpaceKey? Key(string id) => UsableKeys.FirstOrDefault(key => key.KeyId == id);

    // 下面几个只改内存，改完要调用 Save。

    public void Adopt(SyncSpaceKey key, int epoch, long now)
    {
        if (Space is { } old && !old.Equals(key)) _retired.Insert(0, (old, now));
        _retired.RemoveAll(item => item.Key.Equals(key) || now - item.RetiredAt >= RetiredKeyLifetime);
        if (_retired.Count > MaximumRetiredKeys) _retired.RemoveRange(MaximumRetiredKeys, _retired.Count - MaximumRetiredKeys);
        Space = key;
        State.Epoch = epoch;
        _hasUnsavedSecrets = true;
    }

    /// <summary>退出同步：忘掉钥匙和名单，换一个新身份，以后重新加入时就是一台新设备。</summary>
    public void Forget()
    {
        Space = null;
        _retired.Clear();
        Identity = SyncDeviceIdentity.Create();
        // 颜色也忘掉：下次加入的可能是另一组设备，要重新分一种没人用的。
        State = new SyncState { Name = State.Name, RenamedAt = State.RenamedAt, Host = State.Host, Latest = State.Latest };
        _hasUnsavedSecrets = true;
    }

    public void RenewIdentity()
    {
        Identity = SyncDeviceIdentity.Create();
        _hasUnsavedSecrets = true;
    }

    /// <summary>先存钥匙，再存名单。钥匙存不进去时名单也不动，重启后读到的两份才对得上。</summary>
    public void Save()
    {
        if (_hasUnsavedSecrets)
        {
            var secrets = new SyncSecrets(
                Identity.Id, Identity.PrivateKey.GetEncoded(), Space?.Seed, [.. _retired.Select(item => new SyncRetiredKey(item.Key.Seed, item.RetiredAt))]);
            _secrets.Write(SyncJson.Encode(secrets, SyncJson.Wire.SyncSecrets));
            _hasUnsavedSecrets = false;
        }
        // 先写到旁边再替换，写到一半断电也不会留下残缺的文件。
        var temporary = _file + ".new";
        File.WriteAllBytes(temporary, SyncJson.Encode(State, SyncJson.Wire.SyncState));
        File.Move(temporary, _file, overwrite: true);
    }

    private static SyncState? Load(string file)
    {
        try
        {
            return File.Exists(file) ? SyncJson.Decode(File.ReadAllBytes(file), SyncJson.Wire.SyncState) : null;
        }
        catch (Exception error) when (error is SyncException or IOException or UnauthorizedAccessException)
        {
            return null;
        }
    }

    private static SyncSecrets? Decode(byte[]? data)
    {
        try
        {
            return data is null ? null : SyncJson.Decode(data, SyncJson.Wire.SyncSecrets);
        }
        catch (SyncException)
        {
            return null;
        }
    }
}
