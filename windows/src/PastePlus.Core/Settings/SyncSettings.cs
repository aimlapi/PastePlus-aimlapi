namespace PastePlus.Core.Settings;

/// <summary>跨设备同步的开关（JSON 键 sync，与 macOS 版一致）。空间密钥和设备名单由同步引擎单独保存，不在这里。</summary>
public sealed record SyncSettings
{
    public static readonly SyncSettings Default = new();

    /// <summary>自动接收上限的可选值，单位 MB。更大的内容先问用户。</summary>
    public static readonly IReadOnlyList<int> AutomaticLimitOptions = [10, 50, 200, 1000];

    /// <summary>总开关。关闭后不监听端口、不连接任何设备，名单和密钥都保留。</summary>
    public bool IsEnabled { get; init; } = true;
    public bool SendsClipboard { get; init; } = true;
    public bool ReceivesClipboard { get; init; } = true;
    public int AutomaticLimitMB { get; init; } = 50;

    public static int ClampLimit(int megabytes) => Math.Clamp(megabytes, 1, 10_000);
}
