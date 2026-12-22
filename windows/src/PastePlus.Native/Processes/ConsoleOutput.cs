using System.Runtime.InteropServices;
using System.Text;

namespace PastePlus.Native.Processes;

/// <summary>
/// 图形程序向终端输出文字。被重定向（管道、文件，AI 客户端都是这样调用）时写 UTF-8；
/// 直接在终端里运行时附加到父进程的控制台，用宽字符接口输出，中文不受代码页影响。
/// </summary>
public static unsafe partial class ConsoleOutput
{
    private const int StandardOutput = -11;
    private const int StandardError = -12;
    private const uint FileTypeDisk = 1;
    private const uint FileTypePipe = 3;
    private const uint AttachParent = 0xFFFFFFFF;

    private static nint _console;

    public static void WriteLine(string text, bool error = false)
    {
        var handle = GetStdHandle(error ? StandardError : StandardOutput);
        if (handle != 0 && handle != -1 && GetFileType(handle) is FileTypeDisk or FileTypePipe)
        {
            using var stream = error ? Console.OpenStandardError() : Console.OpenStandardOutput();
            stream.Write(Encoding.UTF8.GetBytes(text + "\n"));
            stream.Flush();
            return;
        }
        if (_console == 0)
        {
            // 父进程已经附加过时会失败，不影响打开 CONOUT$。
            _ = AttachConsole(AttachParent);
            _console = CreateFileW("CONOUT$", 0xC0000000, 3, 0, 3, 0, 0);
        }
        if (_console is 0 or -1) return;
        var line = text.ReplaceLineEndings("\r\n") + "\r\n";
        // 单次写入过长会失败，分段输出。
        for (var offset = 0; offset < line.Length; offset += 8000)
        {
            var length = Math.Min(8000, line.Length - offset);
            fixed (char* pointer = line) WriteConsoleW(_console, pointer + offset, (uint)length, out _, 0);
        }
    }

    [LibraryImport("kernel32.dll")] private static partial nint GetStdHandle(int handle);
    [LibraryImport("kernel32.dll")] private static partial uint GetFileType(nint handle);
    [LibraryImport("kernel32.dll")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool AttachConsole(uint process);
    [LibraryImport("kernel32.dll", StringMarshalling = StringMarshalling.Utf16)] private static partial nint CreateFileW(string name, uint access, uint share, nint security, uint disposition, uint flags, nint template);
    [LibraryImport("kernel32.dll")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool WriteConsoleW(nint console, char* text, uint length, out uint written, nint reserved);
}
