using System.Runtime.InteropServices;
using PastePlus.Core.Diagnostics;
using PastePlus.Native.Windowing;
using Windows.Win32;

namespace PastePlus.Native.Lifecycle;

/// <summary>电脑从睡眠唤醒或解锁屏幕时触发 <see cref="Resumed"/>（在 UI 线程）。两者可能先后各触发一次。</summary>
public sealed class SessionResumeMonitor : IDisposable
{
    private readonly MessageWindow _window;
    private readonly bool _sessionRegistered;
    private bool _disposed;

    public SessionResumeMonitor(MessageWindow window)
    {
        _window = window;
        _window.Message += OnMessage;
        // 唤醒消息由系统直接广播；锁屏 / 解锁消息要先登记。
        _sessionRegistered = PInvoke.WTSRegisterSessionNotification(_window.Hwnd, PInvoke.NOTIFY_FOR_THIS_SESSION);
        if (!_sessionRegistered) Log.Warn($"登记解锁通知失败：{Marshal.GetLastPInvokeError()}");
    }

    public event EventHandler? Resumed;

    private bool OnMessage(uint message, nuint wParam, nint lParam)
    {
        if ((message == PInvoke.WM_POWERBROADCAST && wParam == PInvoke.PBT_APMRESUMEAUTOMATIC)
            || (message == PInvoke.WM_WTSSESSION_CHANGE && wParam == PInvoke.WTS_SESSION_UNLOCK))
        {
            Resumed?.Invoke(this, EventArgs.Empty);
        }
        return false; // 只旁听，仍交给系统默认处理
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        _window.Message -= OnMessage;
        if (_sessionRegistered) PInvoke.WTSUnRegisterSessionNotification(_window.Hwnd);
    }
}
