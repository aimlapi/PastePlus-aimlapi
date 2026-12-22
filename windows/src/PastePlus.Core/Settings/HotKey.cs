namespace PastePlus.Core.Settings;

/// <summary>
/// 全局快捷键。字段名与 mac 版相同，但取值是 Win32 语义：
/// <see cref="KeyCode"/> 为虚拟键码（VK_*），<see cref="Modifiers"/> 为 MOD_* 组合。
/// </summary>
/// <remarks>readonly record struct：不可变的小值类型，按值比较，适合频繁传递的小对象。</remarks>
public readonly record struct HotKey(uint KeyCode, uint Modifiers)
{
    public const uint ModAlt = 0x0001;
    public const uint ModControl = 0x0002;
    public const uint ModShift = 0x0004;
    public const uint ModWin = 0x0008;

    /// <summary>未分配，与 mac 版 HotKey.unset 一样用 UInt32.MaxValue 表示。</summary>
    public static readonly HotKey Unset = new(uint.MaxValue, 0);

    /// <summary>Ctrl+Alt+V（0x56 是 V 的虚拟键码）。</summary>
    public static readonly HotKey HistoryDefault = new(0x56, ModControl | ModAlt);
    /// <summary>Ctrl+Alt+S，框选屏幕并复制或保存 PNG。</summary>
    public static readonly HotKey ScreenshotDefault = new(0x53, ModControl | ModAlt);
    /// <summary>Ctrl+Alt+Shift+P，切换全部屏幕贴图的鼠标点击穿透。</summary>
    public static readonly HotKey PinClickThroughToggleDefault = new(0x50, ModControl | ModAlt | ModShift);

    // 面板内快捷键（mac pinHotKey / copyHotKey / favoriteHotKey / previous·nextScreenshotRegionHotKey），只在历史面板或截图标注里生效。
    public static readonly HotKey PinDefault = new(0x50, ModControl);
    public static readonly HotKey CopyDefault = new(0x43, ModControl);
    public static readonly HotKey FavoriteDefault = new(0x44, ModControl);
    // 截图面板内快捷键：Windows 默认避开硬编码标注单键（L/B/R/O/A/H/M/T/N/E），其中 OCR 用 Ctrl+O、翻译用 Ctrl+T、录屏用 Ctrl+R。
    public static readonly HotKey ScreenshotSaveDefault = new(0x53, ModControl);       // Ctrl+S
    public static readonly HotKey ScreenshotLongCaptureDefault = new(0x53, 0);         // S
    public static readonly HotKey ScreenshotOcrDefault = new(0x4F, ModControl);        // Ctrl+O
    public static readonly HotKey ScreenshotTranslateDefault = new(0x54, ModControl);  // Ctrl+T
    public static readonly HotKey ScreenshotRecordDefault = new(0x52, ModControl);     // Ctrl+R
    public static readonly HotKey ScreenshotColorPickerDefault = new(0x43, 0);         // C
    public static readonly HotKey PreviousRegionDefault = new(0xBC, 0); // ,
    public static readonly HotKey NextRegionDefault = new(0xBE, 0);     // .

    /// <summary>Print Screen（VK_SNAPSHOT）。</summary>
    public const uint PrintScreenKey = 0x2C;

    public bool IsAssigned => KeyCode != uint.MaxValue;

    public static bool IsFunctionKey(uint keyCode) => keyCode is >= 0x70 and <= 0x87; // F1–F24

    public static bool IsLetterOrDigitKey(uint keyCode) =>
        keyCode is (>= 0x30 and <= 0x39) or (>= 0x41 and <= 0x5A); // 0–9, A–Z

    public static bool IsPunctuationKey(uint keyCode) =>
        keyCode is 0xBA or 0xBB or 0xBC or 0xBD or 0xBE or 0xBF or 0xC0 or 0xDB or 0xDC or 0xDD or 0xDE;

    /// <summary>截图面板内允许单独使用的按键：字母、数字、常用标点与功能键 F1–F24。</summary>
    public static bool IsSingleKeyAllowed(uint keyCode) =>
        IsLetterOrDigitKey(keyCode) || IsPunctuationKey(keyCode) || IsFunctionKey(keyCode);

    /// <summary>
    /// 校验录制的按键是否合法：全局热键必须带修饰键（F1–F24 与 Print Screen 除外）；
    /// 仅截图面板内槽位在 <paramref name="allowsSingleKey"/> 为 true 时允许无修饰单键。
    /// </summary>
    public static bool IsValidForRecording(uint keyCode, uint modifiers, bool allowsSingleKey = false)
    {
        if (keyCode == uint.MaxValue) return false;
        if (modifiers != 0 || IsFunctionKey(keyCode)) return true;
        // Print Screen 只会发出“松开”消息，截图面板靠“按下”响应，所以只用于全局快捷键。
        if (keyCode == PrintScreenKey) return !allowsSingleKey;
        return allowsSingleKey && IsSingleKeyAllowed(keyCode);
    }

    public bool IsValid(bool allowsSingleKey = false) =>
        !IsAssigned || IsValidForRecording(KeyCode, Modifiers, allowsSingleKey);

    /// <summary>单独的 Print Screen 键（没有搭配修饰键）。</summary>
    public bool IsBarePrintScreen => KeyCode == PrintScreenKey && Modifiers == 0;

    /// <summary>
    /// Windows 是否把单独的 Print Screen 键留给了自带截图工具。
    /// <paramref name="snippingSetting"/> 是「使用 Print Screen 键打开屏幕捕获」的开关值；没有记录时按系统默认：Windows 11 22H2 起为开启。
    /// </summary>
    public static bool IsPrintScreenTakenBySystem(int? snippingSetting, int osBuild) =>
        snippingSetting is { } value ? value != 0 : osBuild >= 22621;

    /// <summary>按下的键和修饰键是否就是这个快捷键（面板内快捷键用）。</summary>
    public bool Matches(uint keyCode, uint modifiers) => IsAssigned && KeyCode == keyCode && Modifiers == modifiers;

    public override string ToString()
    {
        if (!IsAssigned) return L("未设置", "Not Set");
        var parts = new List<string>();
        if ((Modifiers & ModControl) != 0) parts.Add("Ctrl");
        if ((Modifiers & ModAlt) != 0) parts.Add("Alt");
        if ((Modifiers & ModShift) != 0) parts.Add("Shift");
        if ((Modifiers & ModWin) != 0) parts.Add("Win");
        parts.Add(KeyName(KeyCode));
        return string.Join("+", parts);
    }

    private static string KeyName(uint vk) => vk switch
    {
        >= 0x30 and <= 0x39 or >= 0x41 and <= 0x5A => ((char)vk).ToString(),
        >= 0x70 and <= 0x87 => $"F{vk - 0x6F}",
        >= 0x60 and <= 0x69 => $"Num{vk - 0x60}",
        0x20 => "Space",
        0x0D => "Enter",
        0x09 => "Tab",
        0x08 => "Backspace",
        0x2E => "Delete",
        PrintScreenKey => "PrtSc",
        0x2D => "Insert",
        0x24 => "Home",
        0x23 => "End",
        0x21 => "PgUp",
        0x22 => "PgDn",
        0x25 => "←",
        0x26 => "↑",
        0x27 => "→",
        0x28 => "↓",
        0xBA => ";",
        0xBB => "=",
        0xBC => ",",
        0xBD => "-",
        0xBE => ".",
        0xBF => "/",
        0xC0 => "`",
        0xDB => "[",
        0xDC => "\\",
        0xDD => "]",
        0xDE => "'",
        _ => $"0x{vk:X2}",
    };
}
