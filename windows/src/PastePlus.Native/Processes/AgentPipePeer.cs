using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace PastePlus.Native.Processes;

/// <summary>命名管道另一端是哪个程序：外部接口只接受 PastePlus 自己的命令行 / MCP 进程。</summary>
public static partial class AgentPipePeer
{
    public static string? ExecutablePath(SafePipeHandle server) =>
        GetNamedPipeClientProcessId(server, out var process) ? ProcessInfo.PathOf(process) : null;

    [LibraryImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool GetNamedPipeClientProcessId(SafePipeHandle pipe, out uint process);
}
