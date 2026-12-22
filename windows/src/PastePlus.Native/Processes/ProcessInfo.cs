using System.Collections.Concurrent;
using System.Diagnostics;
using PastePlus.Core.Platform;
using PastePlus.Core.Records;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.Security;
using Windows.Win32.System.Threading;

namespace PastePlus.Native.Processes;

/// <summary>根据窗口查进程信息：来源应用名称、exe 路径、是否以管理员身份运行。</summary>
public sealed class ProcessInfo : IForegroundApp
{
    private readonly ConcurrentDictionary<string, string> _descriptions = new(StringComparer.OrdinalIgnoreCase);

    public SourceApp? Current()
    {
        var window = PInvoke.GetForegroundWindow();
        if (window.IsNull || IsOwnWindow(window)) return null;
        var path = ExecutablePath(window);
        if (path is null) return null;
        return new SourceApp(Describe(path), path);
    }

    internal static bool IsOwnWindow(HWND window) => ProcessId(window) == Environment.ProcessId;

    /// <summary>目标进程已提权而本进程没有时返回 true，此时模拟按键会被系统拦截。</summary>
    internal static bool IsElevatedAboveUs(HWND window)
    {
        var self = IsElevated(Environment.ProcessId);
        var target = IsElevated(ProcessId(window));
        // 连目标进程都打不开，通常就是因为它权限更高。
        return target is null or true && self is false;
    }

    private static uint ProcessId(HWND window)
    {
        PInvoke.GetWindowThreadProcessId(window, out var processId);
        return processId;
    }

    private static string? ExecutablePath(HWND window) => PathOf(ProcessId(window));

    /// <summary>进程的 exe 完整路径；已退出或权限不足时返回 null。</summary>
    public static unsafe string? PathOf(uint processId)
    {
        var process = PInvoke.OpenProcess(PROCESS_ACCESS_RIGHTS.PROCESS_QUERY_LIMITED_INFORMATION, false, processId);
        if (process.IsNull) return null;
        try
        {
            var buffer = stackalloc char[1024];
            uint length = 1024;
            return PInvoke.QueryFullProcessImageName(process, PROCESS_NAME_FORMAT.PROCESS_NAME_WIN32, buffer, &length)
                ? new string(buffer, 0, (int)length)
                : null;
        }
        finally
        {
            PInvoke.CloseHandle(process);
        }
    }

    private static unsafe bool? IsElevated(long processId)
    {
        var process = PInvoke.OpenProcess(PROCESS_ACCESS_RIGHTS.PROCESS_QUERY_LIMITED_INFORMATION, false, (uint)processId);
        if (process.IsNull) return null;
        try
        {
            HANDLE token;
            if (!PInvoke.OpenProcessToken(process, TOKEN_ACCESS_MASK.TOKEN_QUERY, &token)) return null;
            try
            {
                TOKEN_ELEVATION elevation;
                uint size;
                return PInvoke.GetTokenInformation(token, TOKEN_INFORMATION_CLASS.TokenElevation, &elevation, (uint)sizeof(TOKEN_ELEVATION), &size)
                    ? elevation.TokenIsElevated != 0
                    : null;
            }
            finally
            {
                PInvoke.CloseHandle(token);
            }
        }
        finally
        {
            PInvoke.CloseHandle(process);
        }
    }

    /// <summary>产品描述（如“记事本”）比 exe 文件名更友好；读版本信息较慢，按路径缓存。</summary>
    public string Describe(string path)
    {
        if (_descriptions.TryGetValue(path, out var cached)) return cached;
        string description;
        try
        {
            description = FileVersionInfo.GetVersionInfo(path).FileDescription is { Length: > 0 } text
                ? text
                : Path.GetFileNameWithoutExtension(path);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or ArgumentException or NotSupportedException)
        {
            description = Path.GetFileNameWithoutExtension(path);
        }
        _descriptions.TryAdd(path, description);
        return description;
    }
}
