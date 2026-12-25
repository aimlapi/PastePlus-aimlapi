using System.ComponentModel;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.UI.WindowsAndMessaging;

namespace PastePlus.Native.Windowing;

/// <summary>仅在拖拽期间记录 Esc；系统拖放循环会消耗 GetAsyncKeyState 的“曾按下”标志。</summary>
/// <remarks>回调在安装钩子的线程上，要立刻返回，否则会拖慢整台电脑的键盘。</remarks>
public sealed unsafe class DragCancellationMonitor : IDisposable
{
    private static volatile DragCancellationMonitor? _current;
    private HHOOK _hook;
    private readonly Action? _pressed;
    private volatile bool _cancelled;

    /// <param name="pressed">第一次按下 Esc 时调用，只能做马上就完的事。</param>
    public DragCancellationMonitor(Action? pressed = null)
    {
        _pressed = pressed;
        _current = this;
        _hook = PInvoke.SetWindowsHookEx(WINDOWS_HOOK_ID.WH_KEYBOARD_LL, &OnKeyboard, default(HINSTANCE), 0);
        if (_hook.IsNull)
        {
            if (ReferenceEquals(_current, this)) _current = null;
            throw new Win32Exception(Marshal.GetLastWin32Error());
        }
    }

    public bool Cancelled => _cancelled;

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
    private static LRESULT OnKeyboard(int code, WPARAM message, LPARAM data)
    {
        try
        {
            if (code >= 0 && data.Value != 0
                && (message.Value == PInvoke.WM_KEYDOWN || message.Value == PInvoke.WM_SYSKEYDOWN)
                && ((KBDLLHOOKSTRUCT*)data.Value)->vkCode == 0x1B
                && _current is { } current)
            {
                var isFirst = !current._cancelled;
                current._cancelled = true;
                if (isFirst) current._pressed?.Invoke();
            }
        }
        catch
        {
            // 异常不能穿过原生回调边界。
        }
        return PInvoke.CallNextHookEx(default, code, message, data);
    }

    public void Dispose()
    {
        if (_hook.IsNull) return;
        PInvoke.UnhookWindowsHookEx(_hook);
        _hook = default;
        if (ReferenceEquals(_current, this)) _current = null;
    }
}
