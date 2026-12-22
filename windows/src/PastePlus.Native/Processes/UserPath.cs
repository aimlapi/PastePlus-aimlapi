using System.Runtime.InteropServices;
using Microsoft.Win32;
using PastePlus.Core.Agents;

namespace PastePlus.Native.Processes;

/// <summary>
/// 修改当前用户的 PATH。不用 Environment.SetEnvironmentVariable：它会把 %USERPROFILE% 这类引用展开写死，
/// 还会把注册表类型从 REG_EXPAND_SZ 改成 REG_SZ，破坏用户原有的配置。
/// </summary>
public static partial class UserPath
{
    private const string EnvironmentKey = "Environment";

    public static bool Contains(string directory)
    {
        using var key = Registry.CurrentUser.OpenSubKey(EnvironmentKey);
        return AgentShim.AppendPath(Read(key), directory) is null;
    }

    public static void Add(string directory)
    {
        using var key = Registry.CurrentUser.CreateSubKey(EnvironmentKey);
        if (AgentShim.AppendPath(Read(key), directory) is { } updated) Write(key, updated);
    }

    public static void Remove(string directory)
    {
        using var key = Registry.CurrentUser.OpenSubKey(EnvironmentKey, writable: true);
        if (key is null || Read(key) is not { } current) return;
        var kept = current.Split(';').Where(entry => !entry.Trim().TrimEnd('\\').Equals(directory.TrimEnd('\\'), StringComparison.OrdinalIgnoreCase)).ToArray();
        var updated = string.Join(';', kept);
        if (updated != current) Write(key, updated);
    }

    private static string? Read(RegistryKey? key) => key?.GetValue("Path", null, RegistryValueOptions.DoNotExpandEnvironmentNames) as string;

    private static void Write(RegistryKey key, string value)
    {
        var kind = key.GetValueNames().Contains("Path", StringComparer.OrdinalIgnoreCase) ? key.GetValueKind("Path") : RegistryValueKind.ExpandString;
        key.SetValue("Path", value, kind is RegistryValueKind.String or RegistryValueKind.ExpandString ? kind : RegistryValueKind.ExpandString);
        // 通知资源管理器刷新环境变量，之后新开的终端才能用上；某个窗口没响应时不等它。
        SendMessageTimeoutW(0xFFFF, 0x001A, 0, "Environment", 0x0002, 1000, out _);
    }

    [LibraryImport("user32.dll", StringMarshalling = StringMarshalling.Utf16)]
    private static partial nint SendMessageTimeoutW(nint window, uint message, nint wParam, string lParam, uint flags, uint timeout, out nint result);
}
