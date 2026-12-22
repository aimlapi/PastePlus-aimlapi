namespace PastePlus.Core.Presentation;

public enum WinVKeyDecision
{
    /// <summary>与 Win+V 无关，原样交给系统。</summary>
    Pass,
    /// <summary>属于已接管的那次 Win+V（长按重复或松开），拦下但不再触发。</summary>
    Swallow,
    /// <summary>刚按下 Win+V：拦下并打开历史面板。</summary>
    Trigger,
}

/// <summary>判断一次按键是否属于要接管的 Win+V。只看 V 键，不记录任何按键。</summary>
public sealed class WinVKeyFilter
{
    public const uint KeyV = 0x56;

    private bool _swallowing;

    /// <param name="win">按键发生时 Win 键是否按住；其余修饰键同理。Win+Shift+V 等组合不接管。</param>
    public WinVKeyDecision Handle(uint keyCode, bool down, bool win, bool control, bool alt, bool shift)
    {
        if (keyCode != KeyV) return WinVKeyDecision.Pass;
        if (!down)
        {
            if (!_swallowing) return WinVKeyDecision.Pass;
            _swallowing = false;
            return WinVKeyDecision.Swallow;
        }
        if (!win)
        {
            // 松开 V 的消息可能丢失（例如期间切到锁屏或管理员窗口）；没按 Win 就一律放行，保证 V 键不会失灵。
            _swallowing = false;
            return WinVKeyDecision.Pass;
        }
        if (_swallowing) return WinVKeyDecision.Swallow;
        if (control || alt || shift) return WinVKeyDecision.Pass;
        _swallowing = true;
        return WinVKeyDecision.Trigger;
    }
}
