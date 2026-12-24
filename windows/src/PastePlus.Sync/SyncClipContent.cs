using System.Diagnostics;
using System.Runtime.InteropServices;

namespace PastePlus.Sync;

public enum SyncClipKind
{
    Text,
    Image,
    Files,
}

/// <param name="Type">例如 <c>image/png</c>。</param>
public sealed record SyncImage(string Type, byte[] Data);

/// <summary>一次复制的内容。界面层负责和系统剪贴板互相转换。</summary>
public sealed record SyncClipContent
{
    /// <summary>历史里记成哪一类，也决定用什么算指纹。</summary>
    public required SyncClipKind Kind { get; init; }
    public string? Text { get; init; }
    /// <summary>UTF-8 编码的 HTML 片段，不带 Windows 剪贴板要的那段文件头。</summary>
    public byte[]? Html { get; init; }
    public byte[]? Rtf { get; init; }
    public string? Url { get; init; }
    public SyncImage? Image { get; init; }
    /// <summary>设计软件等的私有格式快照，只在相同系统之间发送。</summary>
    public byte[]? Native { get; init; }
    /// <summary>发送时是原文件，接收时是已经落到本机的副本。</summary>
    public IReadOnlyList<string> Files { get; init; } = [];
}

/// <summary>本机的一次复制，准备交给其他设备。</summary>
public sealed class SyncLocalClip
{
    public required SyncClipContent Content { get; init; }
    public required string Fingerprint { get; init; }
    public required SyncPresence Presence { get; init; }
    /// <summary>发现这次复制时的单调时钟，见 <see cref="SyncClock.Now"/>。</summary>
    public required double CapturedAt { get; init; }
    public string? Application { get; init; }
    internal SyncFileManifest? Manifest { get; init; }
    /// <summary>很小的文件直接随事件发送，省掉一次来回。</summary>
    internal byte[]? InlineFiles { get; init; }

    /// <summary>
    /// 计算指纹、列出文件夹里的内容，可能要几十毫秒，在后台调用。
    /// 返回 null 表示没有能同步的内容；文件太多时抛出 <see cref="SyncError.TooLarge"/>。
    /// </summary>
    /// <param name="imageFingerprint">把图片解码后交给 <see cref="SyncFingerprint.Pixels"/>；解不开时返回 null。</param>
    public static SyncLocalClip? Prepare(
        SyncClipContent content, SyncPresence presence, double capturedAt, string? application, Func<SyncImage, string?> imageFingerprint)
    {
        SyncFileManifest? manifest = null;
        byte[]? inlineFiles = null;
        string? fingerprint = null;
        switch (content.Kind)
        {
            case SyncClipKind.Files:
                manifest = new SyncFileManifest(content.Files);
                if (manifest.TotalSize <= SyncProtocol.InlineBudget) manifest.Read(0, inlineFiles = new byte[manifest.TotalSize]);
                if (manifest.Items.Count > 0) fingerprint = SyncFingerprint.Files(manifest.Items);
                break;
            case SyncClipKind.Image when content.Image is { } image:
                fingerprint = imageFingerprint(image);
                break;
            case SyncClipKind.Text when content.Text is { } text && SyncFingerprint.CanonicalText(text).Length > 0:
                fingerprint = SyncFingerprint.Text(text);
                break;
        }
        return fingerprint is null ? null : new SyncLocalClip
        {
            Content = content, Fingerprint = fingerprint, Presence = presence,
            CapturedAt = capturedAt, Application = application, Manifest = manifest, InlineFiles = inlineFiles,
        };
    }
}

/// <summary>把本机的一次复制交给引擎之后的结果。</summary>
/// <param name="IsSent">是否作为新的复制发给了其他设备。</param>
/// <param name="Origin">其实是其他设备复制的，被别的工具搬到了本机，或者用户在本机又复制了一次。历史里应该写那台设备。</param>
public sealed record SyncPublication(bool IsSent = false, SyncClipOrigin? Origin = null);

/// <summary>一份内容最初是在哪台设备、哪个应用里复制的。</summary>
/// <param name="ApplicationId">应用的 Bundle ID，只有在 Mac 上复制的才有。</param>
public sealed record SyncClipOrigin(string DeviceId, string DeviceName, string? Application, string? ApplicationId = null);

/// <summary>从其他设备收到、已经完整的一次复制。</summary>
/// <param name="WasRequested">由用户点了「接收」才传的大内容。</param>
/// <param name="IsDirect">另一台设备上的人指定发到这里来的。</param>
public sealed record SyncIncomingClip(
    SyncTimestamp Id, string Fingerprint, SyncClipContent Content, SyncClipOrigin Origin, bool WasRequested, bool IsDirect = false);

public static class SyncClock
{
    /// <summary>单调时钟的秒数，睡眠期间也在走。</summary>
    public static double Now => OperatingSystem.IsWindows() ? GetTickCount64() / 1000d : (double)Stopwatch.GetTimestamp() / Stopwatch.Frequency;

    internal static long WallMillis => DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();

    // 直接问系统：Stopwatch 和 Environment.TickCount64 在睡眠期间是否计时，各个 .NET 版本不一样。
    [DllImport("kernel32.dll", ExactSpelling = true)]
    private static extern ulong GetTickCount64();
}
