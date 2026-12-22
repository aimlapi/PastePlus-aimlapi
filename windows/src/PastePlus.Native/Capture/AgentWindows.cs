using System.Runtime.InteropServices;
using PastePlus.Core.Agents;
using PastePlus.Core.Presentation;
using PastePlus.Native.Processes;

namespace PastePlus.Native.Capture;

/// <summary>列出外部 Agent 可以截取的窗口，按从上到下排列；最小化和其他桌面的窗口截不到，不列出。</summary>
public static unsafe partial class AgentWindows
{
    public static IReadOnlyList<AgentWindow> List(ProcessInfo processes)
    {
        var result = new List<AgentWindow>();
        var above = new List<CaptureRegion>();
        Span<char> buffer = stackalloc char[512];
        foreach (var window in CaptureWindows.Snapshot())
        {
            int length;
            // 读取其他进程窗口的标题不发消息，目标程序卡住也不会拖住这里。
            fixed (char* pointer = buffer) length = GetWindowTextW(window.Handle, pointer, buffer.Length);
            var path = ProcessInfo.PathOf(window.ProcessId);
            var executable = path is null ? "" : Path.GetFileNameWithoutExtension(path);
            var item = new AgentWindow(window.Handle, window.ProcessId, path is null ? "" : processes.Describe(path), executable, new string(buffer[..Math.Max(0, length)]), window.Bounds, AgentWindow.IsOccluded(window.Bounds, above));
            result.Add(item);
            if (!item.IsMinor) above.Add(window.Bounds);
        }
        return result;
    }

    /// <summary>所有显示器合起来的范围（物理像素）。</summary>
    public static CaptureRegion VirtualScreen() => new(GetSystemMetrics(76), GetSystemMetrics(77), GetSystemMetrics(78), GetSystemMetrics(79));

    [LibraryImport("user32.dll")] private static partial int GetWindowTextW(nint window, char* text, int capacity);
    [LibraryImport("user32.dll")] private static partial int GetSystemMetrics(int index);
}
