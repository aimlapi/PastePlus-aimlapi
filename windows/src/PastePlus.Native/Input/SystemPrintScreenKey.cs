using System.Diagnostics;
using Microsoft.Win32;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Settings;

namespace PastePlus.Native.Input;

/// <summary>Windows 自带截图工具对 Print Screen 键的占用情况。只读取系统设置，不修改。</summary>
public static class SystemPrintScreenKey
{
    public static bool IsTakenBySystem
    {
        get
        {
            try
            {
                using var key = Registry.CurrentUser.OpenSubKey(@"Control Panel\Keyboard");
                return HotKey.IsPrintScreenTakenBySystem(key?.GetValue("PrintScreenKeyForSnippingEnabled") as int?, Environment.OSVersion.Version.Build);
            }
            catch (Exception error)
            {
                Log.Error("读取 Print Screen 系统设置失败", error);
                return false;
            }
        }
    }

    /// <summary>打开 Windows 设置的键盘页，由用户自己关闭占用。</summary>
    public static void OpenSystemSettings()
    {
        try
        {
            Process.Start(new ProcessStartInfo("ms-settings:easeofaccess-keyboard") { UseShellExecute = true });
        }
        catch (Exception error)
        {
            Log.Error("打开 Windows 键盘设置失败", error);
        }
    }
}
