using Microsoft.UI.Input;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using PastePlus.Core.Settings;
using Windows.System;
using Windows.UI.Core;

namespace PastePlus.App.Views;

/// <summary>
/// 快捷键录制框：获得焦点后直接按下组合键即可。Backspace / Delete 清除，Esc 放弃修改。
/// 全局快捷键至少要包含 Ctrl / Alt / Shift / Win 中的一个（F1–F24 与 Print Screen 可以单独用），避免抢占普通按键；
/// 截图面板内快捷键（<paramref name="allowsSingleKey"/>）只在截图面板里生效，允许单键（A–Z / 0–9 / 常用标点 / F1–F24）或组合键。
/// </summary>
internal sealed class HotKeyBox
{
    private readonly bool _allowsSingleKey;
    private HotKey _value;

    public HotKeyBox(HotKey value, bool allowsSingleKey = false, bool allowsPrintScreen = true)
    {
        _value = value;
        _allowsSingleKey = allowsSingleKey;
        Element = new TextBox { IsReadOnly = true, Width = 200, Text = value.ToString() };
        Element.GotFocus += (_, _) => Element.Text = _allowsSingleKey
            ? L("请按下单键或组合键…", "Press a key or shortcut…")
            : L("请按下新的组合键…", "Press new shortcut…");
        Element.LostFocus += (_, _) => Element.Text = _value.ToString();
        Element.PreviewKeyDown += OnKeyDown;
        if (allowsPrintScreen) Element.PreviewKeyUp += OnKeyUp;
    }

    public TextBox Element { get; }

    /// <summary>用户录入了新的组合键。</summary>
    public event EventHandler<HotKey>? Changed;

    public void SetValue(HotKey value)
    {
        _value = value;
        Element.Text = value.ToString();
    }

    private void OnKeyDown(object sender, KeyRoutedEventArgs e)
    {
        e.Handled = true;
        var key = e.Key;
        if (key == VirtualKey.Escape)
        {
            Element.Text = _value.ToString();
            return;
        }
        if (key is VirtualKey.Control or VirtualKey.Menu or VirtualKey.Shift or VirtualKey.LeftWindows or VirtualKey.RightWindows)
        {
            return; // 只按了修饰键，继续等待
        }

        // Windows 对 Print Screen 只发送“松开”消息，统一在 OnKeyUp 里录入。
        if (key == VirtualKey.Snapshot) return;

        var modifiers = CurrentModifiers();
        if (modifiers == 0 && key is VirtualKey.Back or VirtualKey.Delete)
        {
            Commit(HotKey.Unset);
            return;
        }
        TryCommit((uint)key, modifiers);
    }

    private void OnKeyUp(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key != VirtualKey.Snapshot) return;
        e.Handled = true;
        TryCommit((uint)e.Key, CurrentModifiers());
    }

    private static uint CurrentModifiers()
    {
        uint modifiers = 0;
        if (IsDown(VirtualKey.Control)) modifiers |= HotKey.ModControl;
        if (IsDown(VirtualKey.Menu)) modifiers |= HotKey.ModAlt;
        if (IsDown(VirtualKey.Shift)) modifiers |= HotKey.ModShift;
        if (IsDown(VirtualKey.LeftWindows) || IsDown(VirtualKey.RightWindows)) modifiers |= HotKey.ModWin;
        return modifiers;
    }

    private void TryCommit(uint key, uint modifiers)
    {
        if (!HotKey.IsValidForRecording(key, modifiers, _allowsSingleKey))
        {
            Element.Text = _allowsSingleKey
                ? L("单键仅支持字母、数字、标点或 F1–F24", "Single key supports letters, digits, punctuation, or F1–F24")
                : L("需要同时按住 Ctrl、Alt 或 Shift", "Include Ctrl, Alt, or Shift");
            return;
        }
        Commit(new HotKey(key, modifiers));
    }

    private void Commit(HotKey value)
    {
        SetValue(value);
        Changed?.Invoke(this, value);
    }

    private static bool IsDown(VirtualKey key) =>
        InputKeyboardSource.GetKeyStateForCurrentThread(key).HasFlag(CoreVirtualKeyStates.Down);
}
