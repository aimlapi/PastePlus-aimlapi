using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.Graphics.Dwm;
using Windows.Win32.UI.WindowsAndMessaging;

namespace PastePlus.Native.Windowing;

/// <summary>WinUI 没有直接提供的几个窗口能力。</summary>
public static unsafe partial class WindowHelper
{
    /// <summary>鼠标当前位置（物理像素）。</summary>
    public static (int X, int Y) CursorPosition()
    {
        PInvoke.GetCursorPos(out var point);
        return (point.X, point.Y);
    }

    /// <summary>窗口所在显示器的缩放比例，例如 150% 返回 1.5。</summary>
    public static double ScaleFor(nint window)
    {
        var dpi = PInvoke.GetDpiForWindow((HWND)(void*)window);
        return (dpi == 0 ? 96u : dpi) / 96.0;
    }

    /// <summary>矩形中心所在显示器当前的 DPI（随系统缩放设置变化）；取不到时按 96。</summary>
    public static uint DpiForRect(int x, int y, int width, int height)
    {
        var monitor = PInvoke.MonitorFromPoint(new System.Drawing.Point(x + width / 2, y + height / 2),
            Windows.Win32.Graphics.Gdi.MONITOR_FROM_FLAGS.MONITOR_DEFAULTTONEAREST);
        return PInvoke.GetDpiForMonitor(monitor, Windows.Win32.UI.HiDpi.MONITOR_DPI_TYPE.MDT_EFFECTIVE_DPI, out var dpi, out _).Succeeded ? dpi : 96;
    }

    /// <summary>
    /// 把窗口切到前台，让它接收键盘输入。系统的前台锁有时会拒绝直接切换（例如面板从没被激活过，
    /// 或设置窗口开着时），这时临时把输入队列挂到当前前台窗口的线程上再切。
    /// </summary>
    public static void BringToForeground(nint window)
    {
        var target = (HWND)(void*)window;
        if (PInvoke.SetForegroundWindow(target) && PInvoke.GetForegroundWindow() == target) return;

        var foreground = PInvoke.GetForegroundWindow();
        var foregroundThread = !foreground.IsNull && !PInvoke.IsHungAppWindow(foreground)
            ? PInvoke.GetWindowThreadProcessId(foreground, out _)
            : 0;
        var currentThread = PInvoke.GetCurrentThreadId();
        var attached = foregroundThread != 0 && foregroundThread != currentThread && PInvoke.AttachThreadInput(currentThread, foregroundThread, true);
        try
        {
            PInvoke.BringWindowToTop(target);
            PInvoke.SetForegroundWindow(target);
        }
        finally
        {
            if (attached) PInvoke.AttachThreadInput(currentThread, foregroundThread, false);
        }
    }

    /// <summary>系统标题栏跟随窗口内容使用深色或浅色。</summary>
    public static void UseDarkTitleBar(nint window, bool dark)
    {
        var value = dark ? 1 : 0;
        PInvoke.DwmSetWindowAttribute((HWND)(void*)window, DWMWINDOWATTRIBUTE.DWMWA_USE_IMMERSIVE_DARK_MODE, &value, sizeof(int));
    }

    /// <summary>
    /// DWM 隐藏窗口（cloak）：窗口照常显示、激活和渲染，只是不上屏。
    /// 用来盖住 WinUI 窗口显示后的头几帧（还没画出内容、细框还没挪走），画好了再露出来。
    /// </summary>
    public static void SetCloaked(nint window, bool cloaked)
    {
        var value = cloaked ? 1 : 0;
        PInvoke.DwmSetWindowAttribute((HWND)(void*)window, DWMWINDOWATTRIBUTE.DWMWA_CLOAK, &value, sizeof(int));
    }

    /// <summary>Windows 11 上切换无边框窗口的系统圆角；Windows 10 上调用无效果，也不会出错。</summary>
    public static void SetRoundedCorners(nint window, bool rounded)
    {
        var preference = (int)(rounded ? DWM_WINDOW_CORNER_PREFERENCE.DWMWCP_ROUND : DWM_WINDOW_CORNER_PREFERENCE.DWMWCP_DONOTROUND);
        PInvoke.DwmSetWindowAttribute((HWND)(void*)window, DWMWINDOWATTRIBUTE.DWMWA_WINDOW_CORNER_PREFERENCE, &preference, sizeof(int));
    }

    /// <summary>Windows 11 上让无边框窗口也显示系统圆角；Windows 10 上调用无效果，也不会出错。</summary>
    public static void UseRoundedCorners(nint window) => SetRoundedCorners(window, true);

    /// <summary>
    /// Win32 降级隐藏任务栏与 Alt+Tab 入口：加上 WS_EX_TOOLWINDOW 并移除 WS_EX_APPWINDOW。
    /// 用于 AppWindow.IsShownInSwitchers 在旧版 Windows（如 Windows 11 23H2 / 22631）上返回 E_NOTIMPL 时回退。
    /// </summary>
    public static void HideFromSwitchers(nint window)
    {
        if (window == 0) return;
        var hwnd = (HWND)(void*)window;
        var style = (WINDOW_EX_STYLE)(uint)PInvoke.GetWindowLongPtr(hwnd, WINDOW_LONG_PTR_INDEX.GWL_EXSTYLE);
        var next = (style | WINDOW_EX_STYLE.WS_EX_TOOLWINDOW) & ~WINDOW_EX_STYLE.WS_EX_APPWINDOW;
        if (next != style)
        {
            PInvoke.SetWindowLongPtr(hwnd, WINDOW_LONG_PTR_INDEX.GWL_EXSTYLE, (nint)(uint)next);
            PInvoke.SetWindowPos(
                hwnd,
                HWND.Null,
                0,
                0,
                0,
                0,
                SET_WINDOW_POS_FLAGS.SWP_NOMOVE
                | SET_WINDOW_POS_FLAGS.SWP_NOSIZE
                | SET_WINDOW_POS_FLAGS.SWP_NOZORDER
                | SET_WINDOW_POS_FLAGS.SWP_NOACTIVATE
                | SET_WINDOW_POS_FLAGS.SWP_FRAMECHANGED);
        }
    }

    /// <summary>点窗口里的按钮时不激活它，键盘焦点留在用户正在用的应用里。要在窗口第一次显示前调用。</summary>
    public static void PreventActivation(nint window)
    {
        var hwnd = (HWND)(void*)window;
        var style = (WINDOW_EX_STYLE)(uint)PInvoke.GetWindowLongPtr(hwnd, WINDOW_LONG_PTR_INDEX.GWL_EXSTYLE);
        PInvoke.SetWindowLongPtr(hwnd, WINDOW_LONG_PTR_INDEX.GWL_EXSTYLE, (nint)(uint)(style | WINDOW_EX_STYLE.WS_EX_NOACTIVATE));
    }

    /// <summary>移到所有置顶窗口的最上面，不激活它。</summary>
    public static void RaiseTopmost(nint window) => PInvoke.SetWindowPos(
        (HWND)(void*)window, (HWND)(void*)(nint)(-1), 0, 0, 0, 0,
        SET_WINDOW_POS_FLAGS.SWP_NOMOVE | SET_WINDOW_POS_FLAGS.SWP_NOSIZE | SET_WINDOW_POS_FLAGS.SWP_NOACTIVATE);

    /// <summary>
    /// 让窗口的客户区正好盖住 target（屏幕物理像素）：WinUI 去掉边框和标题栏后仍保留一圈细框（WS_DLGFRAME），
    /// 改样式会被它改回来，所以把窗口外扩这一圈，让细框落在 target 外面。返回应传给 AppWindow.MoveAndResize 的矩形。
    /// </summary>
    public static (int X, int Y, int Width, int Height) OuterRectForClient(nint window, int x, int y, int width, int height)
    {
        var hwnd = (HWND)(void*)window;
        PInvoke.GetWindowRect(hwnd, out var outer);
        PInvoke.GetClientRect(hwnd, out var client);
        var origin = new System.Drawing.Point(0, 0);
        PInvoke.ClientToScreen(hwnd, ref origin);
        var left = origin.X - outer.left;
        var top = origin.Y - outer.top;
        var right = outer.right - outer.left - client.right - left;
        var bottom = outer.bottom - outer.top - client.bottom - top;
        return (x - left, y - top, width + left + right, height + top + bottom);
    }

    /// <summary>客户区左上角在屏幕上的物理像素坐标。</summary>
    public static (int X, int Y) ClientOriginOnScreen(nint window)
    {
        var origin = new System.Drawing.Point(0, 0);
        PInvoke.ClientToScreen((HWND)(void*)window, ref origin);
        return (origin.X, origin.Y);
    }

    /// <summary>当前系统前台顶层窗口句柄。</summary>
    public static nint ForegroundWindow() => (nint)PInvoke.GetForegroundWindow().Value;

    /// <summary>客户区在窗口里的位置和大小（物理像素，相对窗口左上角），用来把 WinUI 留下的细框裁掉。</summary>
    public static (int X, int Y, int Width, int Height) ClientRectInWindow(nint window)
    {
        var hwnd = (HWND)(void*)window;
        PInvoke.GetWindowRect(hwnd, out var outer);
        PInvoke.GetClientRect(hwnd, out var client);
        var origin = new System.Drawing.Point(0, 0);
        PInvoke.ClientToScreen(hwnd, ref origin);
        return (origin.X - outer.left, origin.Y - outer.top, client.right, client.bottom);
    }

    /// <summary>诊断日志用：窗口样式、扩展样式和窗口 / 客户区大小。</summary>
    public static string DescribeStyle(nint window)
    {
        PInvoke.GetWindowRect((HWND)(void*)window, out var outer);
        PInvoke.GetClientRect((HWND)(void*)window, out var client);
        return $"style=0x{(uint)(nint)GetWindowLongPtrW(window, -16):X8} ex=0x{(uint)(nint)GetWindowLongPtrW(window, -20):X8} window={outer.right - outer.left}x{outer.bottom - outer.top} client={client.right}x{client.bottom}";
    }

    [System.Runtime.InteropServices.LibraryImport("user32.dll")] private static partial nint GetWindowLongPtrW(nint window, int index);
}
