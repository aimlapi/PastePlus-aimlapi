using System.Diagnostics;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Platform;
using PastePlus.Core.Presentation;
using PastePlus.Native.Processes;
using PastePlus.Native.Windowing;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.UI.Input.KeyboardAndMouse;

namespace PastePlus.Native.Input;

/// <summary>
/// 切回目标窗口并模拟 Ctrl+V。
/// </summary>
/// <remarks>
/// 流程：呼出面板前记下前台窗口 → 用户选中条目 → 写剪贴板、隐藏面板 → SetForegroundWindow 切回 →
/// 确认前台确实已切换 → SendInput 发送 Ctrl+V。
/// 目标进程权限更高（以管理员身份运行）时，系统会静默拦截模拟按键（UIPI），这时只复制不粘贴。
/// </remarks>
public sealed class PasteTarget : IPasteTarget
{
    private static readonly TimeSpan SwitchTimeout = TimeSpan.FromMilliseconds(150);

    public WindowHandle CaptureForeground()
    {
        var window = PInvoke.GetForegroundWindow();
        if (window.IsNull || ProcessInfo.IsOwnWindow(window)) return default;
        return ClotheslineDropPolicy.IsShell(ClassName(window)) ? default : new WindowHandle(ToNint(window));
    }

    /// <summary>屏幕上这个位置的应用窗口，用来接住拖过去的内容。桌面、任务栏、本应用自己的窗口都不算。</summary>
    public static WindowHandle DropTargetAt(int x, int y)
    {
        var window = TransparentWindow.TopLevelWindowAt(x, y);
        if (window == 0 || ProcessInfo.IsOwnWindow(ToHwnd(window)) || !ClotheslineDropPolicy.TakesPaste(ClassName(ToHwnd(window)))) return default;
        return new WindowHandle(window);
    }

    private static string ClassName(HWND window)
    {
        Span<char> name = stackalloc char[256];
        return new string(name[..PInvoke.GetClassName(window, name)]);
    }

    public async Task<PasteOutcome> PasteIntoAsync(WindowHandle target)
    {
        var window = ToHwnd(target.Value);
        if (!PInvoke.IsWindow(window)) return PasteOutcome.CopiedOnly;
        if (ProcessInfo.IsElevatedAboveUs(window))
        {
            Log.Info("目标窗口权限更高，只复制不粘贴");
            return PasteOutcome.CopiedOnly;
        }

        PInvoke.SetForegroundWindow(window);
        var started = Stopwatch.GetTimestamp();
        while (PInvoke.GetForegroundWindow() != window)
        {
            if (Stopwatch.GetElapsedTime(started) > SwitchTimeout)
            {
                Log.Warn("切回目标窗口超时，只复制不粘贴");
                return PasteOutcome.CopiedOnly;
            }
            await Task.Delay(10);
        }

        SendCtrlV();
        return PasteOutcome.Pasted;
    }

    private static void SendCtrlV()
    {
        var inputs = new List<INPUT>();
        // 用户可能还按着 Shift / Alt / Win（例如刚用快捷键操作过），先松开，避免变成 Ctrl+Shift+V 等组合。
        foreach (var key in new[] { VIRTUAL_KEY.VK_SHIFT, VIRTUAL_KEY.VK_MENU, VIRTUAL_KEY.VK_LWIN, VIRTUAL_KEY.VK_RWIN })
        {
            if ((PInvoke.GetAsyncKeyState((int)key) & 0x8000) != 0) inputs.Add(Key(key, up: true));
        }
        inputs.Add(Key(VIRTUAL_KEY.VK_CONTROL, up: false));
        inputs.Add(Key(VIRTUAL_KEY.VK_V, up: false));
        inputs.Add(Key(VIRTUAL_KEY.VK_V, up: true));
        inputs.Add(Key(VIRTUAL_KEY.VK_CONTROL, up: true));
        unsafe
        {
            PInvoke.SendInput([.. inputs], sizeof(INPUT));
        }
    }

    private static INPUT Key(VIRTUAL_KEY key, bool up) => new()
    {
        type = INPUT_TYPE.INPUT_KEYBOARD,
        Anonymous = new INPUT._Anonymous_e__Union
        {
            ki = new KEYBDINPUT { wVk = key, dwFlags = up ? KEYBD_EVENT_FLAGS.KEYEVENTF_KEYUP : 0 },
        },
    };

    private static unsafe nint ToNint(HWND window) => (nint)window.Value;

    private static unsafe HWND ToHwnd(nint value) => (HWND)(void*)value;
}
