using System.Net;
using System.Runtime.CompilerServices;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Win32;
using PastePlus.Core.Platform;
using PastePlus.Core.Services;
using PastePlus.Core.Settings;
using PastePlus.Native.Clipboard;
using PastePlus.Native.Processes;
using PastePlus.Native.Windowing;
using PastePlus.Sync;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.UI.Input.KeyboardAndMouse;
using Windows.Win32.UI.WindowsAndMessaging;

namespace PastePlus.Native.Sync;

/// <summary>跨设备同步要靠系统做的事：看是谁写的剪贴板、处理图片、保存密钥、发现局域网里的设备。</summary>
/// <remarks>在界面线程上创建。</remarks>
public sealed class WindowsSyncPlatform : ISyncPlatform
{
    private readonly Dictionary<uint, long> _leftAt = [];
    private uint _foreground;

    public WindowsSyncPlatform(ForegroundWatcher foreground)
    {
        _foreground = ProcessOf(PInvoke.GetForegroundWindow());
        foreground.Changed += (_, _) => DidChangeForeground();
    }

    /// <summary>给同步引擎的配置。要读注册表和主机名，在后台线程上调用。</summary>
    /// <param name="directory">状态、密钥和收到的文件放在这里。</param>
    public static SyncConfiguration Configure(string directory) => new()
    {
        Directory = directory,
        Secrets = new ProtectedSecretStore(Path.Combine(directory, "sync-secrets.bin")),
        Discovery = new DnsServiceDiscovery(),
        DeviceName = Dns.GetHostName(),
        Host = Host(),
    };

    /// <summary>这套系统的编号，重装系统才会变。只保存哈希，不会发给别人。</summary>
    private static string Host()
    {
        var machine = Registry.GetValue(@"HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Cryptography", "MachineGuid", null) as string ?? Environment.MachineName;
        return Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes("pasteplus-host|" + machine)).AsSpan(0, 8));
    }

    // ───────────── 谁写的剪贴板 ─────────────

    private void DidChangeForeground()
    {
        var next = ProcessOf(PInvoke.GetForegroundWindow());
        if (next == 0 || next == _foreground) return;
        var now = Environment.TickCount64;
        foreach (var old in _leftAt.Where(item => now - item.Value > ClipboardActivity.RecentlyInUse * 1000).Select(item => item.Key).ToList()) _leftAt.Remove(old);
        _leftAt[_foreground] = now;
        _foreground = next;
    }

    public ClipboardActivity Activity()
    {
        var writer = ProcessOf(PInvoke.GetClipboardOwner());
        return new ClipboardActivity(
            SecondsSinceInput(), writer == 0 ? null : Path.GetFileName(ProcessInfo.PathOf(writer)), writer != 0 && IsInUse(writer), IsPressing());
    }

    private bool IsInUse(uint process)
    {
        if (process == _foreground || process == ProcessOf(PInvoke.GetForegroundWindow())) return true;
        // 应用商店应用和网页套壳应用的外框与内容不在同一个进程里，写剪贴板的是有键盘焦点的那个。
        var info = new GUITHREADINFO { cbSize = (uint)Unsafe.SizeOf<GUITHREADINFO>() };
        if (PInvoke.GetGUIThreadInfo(0, ref info) && process == ProcessOf(info.hwndFocus)) return true;
        return _leftAt.TryGetValue(process, out var left) && Environment.TickCount64 - left <= ClipboardActivity.RecentlyInUse * 1000;
    }

    private static uint ProcessOf(HWND window)
    {
        if (window.IsNull) return 0;
        PInvoke.GetWindowThreadProcessId(window, out var process);
        return process;
    }

    private static double SecondsSinceInput()
    {
        var info = new LASTINPUTINFO { cbSize = (uint)Unsafe.SizeOf<LASTINPUTINFO>() };
        // 两个数都是开机以来的毫秒数，约 49 天归零一次，按无符号数相减不受影响。
        return PInvoke.GetLastInputInfo(ref info) ? unchecked((uint)Environment.TickCount - info.dwTime) / 1000.0 : 0;
    }

    private static bool IsPressing() => IsDown(VIRTUAL_KEY.VK_CONTROL) || IsDown(VIRTUAL_KEY.VK_LBUTTON) || IsDown(VIRTUAL_KEY.VK_RBUTTON);

    private static bool IsDown(VIRTUAL_KEY key) => PInvoke.GetAsyncKeyState((int)key) < 0;

    // ───────────── 图片 ─────────────

    public string? Fingerprint(SyncImage image) =>
        ImageCodec.ToPixelsAsync(image.Data).GetAwaiter().GetResult() is var (width, height, pixels) ? SyncFingerprint.Pixels(width, height, pixels) : null;

    public async Task<byte[]?> ToPngAsync(byte[] image)
    {
        try
        {
            return await ImageCodec.EncodeImageAsync(image, ImageExportFormat.Png).ConfigureAwait(false);
        }
        catch (Exception) // 系统解码器对无法识别的文件抛出普通 Exception
        {
            return null;
        }
    }
}
