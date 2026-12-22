using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Presentation;
using PastePlus.Core.Settings;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.UI.Input.KeyboardAndMouse;
using Windows.Win32.UI.WindowsAndMessaging;

namespace PastePlus.Native.Input;

/// <summary>
/// 接管 Win+V：系统把它留给自带的剪贴板历史，RegisterHotKey 注册不了，只能用低级键盘钩子拦下。
/// 只在用户打开开关时安装，不改注册表；关闭开关、退出或进程意外结束后系统行为立即恢复。
/// </summary>
/// <remarks>
/// <para>钩子装在专用线程上，除 V 以外的按键立刻放行，界面线程再忙也不会拖慢输入；不记录任何按键。</para>
/// <para>拦下 V 之后要补发一个无意义的按键 <see cref="MarkerHotKey"/>，否则系统会以为只按了 Win 键而弹出开始菜单。
/// 同时把“Win+这个键”注册成普通全局热键，由系统送来热键消息，面板才能像其他快捷键一样正常拿到前台焦点。</para>
/// <para>前台是以管理员身份运行的窗口时，系统不会把按键交给普通权限的钩子，此时 Win+V 仍打开系统剪贴板。</para>
/// </remarks>
public sealed unsafe class WinVTakeover : IDisposable
{
    /// <summary>补发按键对应的热键：0xE8 是系统未分配的虚拟键码，不会和真实按键冲突。</summary>
    public static readonly HotKey MarkerHotKey = new(0xE8, HotKey.ModWin);

    private const int ErrorInvalidThreadId = 1444;
    private static volatile WinVTakeover? _current;

    private readonly WinVKeyFilter _filter = new();
    private readonly bool _markerRegistered;
    private readonly Action _fallback;
    private readonly Thread _thread;
    private readonly ManualResetEventSlim _ready = new();
    private uint _threadId;
    private volatile bool _stopping;
    private volatile bool _installed;
    private int _disposed;
    private int _errorLogged;

    /// <param name="markerRegistered"><see cref="MarkerHotKey"/> 是否已注册成功；成功时由热键消息触发。</param>
    /// <param name="fallback">没有注册成功或补发按键失败时直接调用（在后台线程）。</param>
    public WinVTakeover(bool markerRegistered, Action fallback)
    {
        _markerRegistered = markerRegistered;
        _fallback = fallback;
        _thread = new Thread(Run) { IsBackground = true, Name = "PastePlus Win+V", Priority = ThreadPriority.AboveNormal };
        _thread.Start();
        _ready.Wait(TimeSpan.FromSeconds(2));
    }

    public bool IsInstalled => _installed;

    private void Run()
    {
        Volatile.Write(ref _threadId, PInvoke.GetCurrentThreadId());
        // 强制系统为本线程建立消息队列，避免随后的 PostThreadMessage 碰到 ERROR_INVALID_THREAD_ID。
        MSG queueInit;
        PInvoke.PeekMessage(&queueInit, HWND.Null, 0, 0, PEEK_MESSAGE_REMOVE_TYPE.PM_NOREMOVE);
        _current = this;
        var hook = PInvoke.SetWindowsHookEx(WINDOWS_HOOK_ID.WH_KEYBOARD_LL, &OnKeyboard, default(HINSTANCE), 0);
        _installed = !hook.IsNull;
        if (hook.IsNull) Log.Warn($"Win+V 接管安装失败：{Marshal.GetLastPInvokeError()}");
        _ready.Set();
        try
        {
            MSG message;
            while (_installed && !_stopping && PInvoke.GetMessage(&message, HWND.Null, 0, 0).Value > 0) { }
        }
        finally
        {
            if (!hook.IsNull) PInvoke.UnhookWindowsHookEx(hook);
            if (ReferenceEquals(_current, this)) _current = null;
            Volatile.Write(ref _threadId, 0);
        }
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
    private static LRESULT OnKeyboard(int code, WPARAM message, LPARAM data)
    {
        if (code >= 0 && data.Value != 0 && _current is { } current)
        {
            var key = ((KBDLLHOOKSTRUCT*)data.Value)->vkCode;
            if (key == WinVKeyFilter.KeyV)
            {
                try
                {
                    if (current.Handle(key, (uint)message.Value)) return (LRESULT)1;
                }
                catch (Exception error)
                {
                    // 异常不能穿过原生回调边界；只记一次，避免刷日志。
                    if (Interlocked.Exchange(ref current._errorLogged, 1) == 0)
                        ThreadPool.QueueUserWorkItem(static state => Log.Error("Win+V 接管处理失败", state), error, preferLocal: false);
                }
            }
        }
        return PInvoke.CallNextHookEx(default, code, message, data);
    }

    /// <summary>返回 true 表示拦下这次按键。</summary>
    private bool Handle(uint key, uint message)
    {
        var down = message is 0x0100 or 0x0104; // WM_KEYDOWN / WM_SYSKEYDOWN
        var decision = _filter.Handle(key, down, win: Down(0x5B) || Down(0x5C), control: Down(0x11), alt: Down(0x12), shift: Down(0x10));
        if (decision == WinVKeyDecision.Trigger)
        {
            var sent = SendMarker();
            if (!_markerRegistered || !sent) ThreadPool.QueueUserWorkItem(static fallback => fallback(), _fallback, preferLocal: false);
        }
        return decision != WinVKeyDecision.Pass;
    }

    private static bool SendMarker()
    {
        ReadOnlySpan<INPUT> inputs = [Marker(up: false), Marker(up: true)];
        return PInvoke.SendInput(inputs, sizeof(INPUT)) == inputs.Length;
    }

    private static INPUT Marker(bool up) => new()
    {
        type = INPUT_TYPE.INPUT_KEYBOARD,
        Anonymous = new INPUT._Anonymous_e__Union
        {
            ki = new KEYBDINPUT { wVk = (VIRTUAL_KEY)MarkerHotKey.KeyCode, dwFlags = up ? KEYBD_EVENT_FLAGS.KEYEVENTF_KEYUP : 0 },
        },
    };

    private static bool Down(int key) => (PInvoke.GetAsyncKeyState(key) & 0x8000) != 0;

    public void Dispose()
    {
        if (Interlocked.Exchange(ref _disposed, 1) != 0) return;
        _stopping = true;
        var threadId = Volatile.Read(ref _threadId);
        if (threadId != 0)
        {
            for (var attempt = 0; attempt < 5; attempt++)
            {
                if (PInvoke.PostThreadMessage(threadId, PInvoke.WM_QUIT, 0, 0)) break;
                if (Marshal.GetLastPInvokeError() != ErrorInvalidThreadId) break;
                Thread.Sleep(5);
            }
        }
        if (_thread.IsAlive && Thread.CurrentThread != _thread) _thread.Join(TimeSpan.FromSeconds(2));
        // _ready 不释放：钩子线程启动得慢时可能晚于这里才去 Set 它。
    }
}
