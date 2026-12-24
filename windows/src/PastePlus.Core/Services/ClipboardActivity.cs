using PastePlus.Sync;

namespace PastePlus.Core.Services;

/// <summary>
/// 剪贴板变化的那一刻，系统能告诉我们的几件事，用来判断是不是有人在复制（设计文档「防死循环规则」）。
/// mac 能查到上次点鼠标、按修饰键的时刻；Windows 只有笼统的“上次输入”，所以改看是哪个程序写的剪贴板。
/// </summary>
/// <param name="SecondsSinceInput">距离上一次键盘或鼠标输入多久。</param>
/// <param name="Writer">写入剪贴板的程序，例如 <c>notepad.exe</c>；查不到时为 null。</param>
/// <param name="IsWriterInUse">这个程序就在前台，或者几秒前还在：截图工具写入之前会先关掉自己的窗口。</param>
/// <param name="IsPressing">此刻按着 Ctrl 或鼠标键。</param>
public readonly record struct ClipboardActivity(double SecondsSinceInput, string? Writer, bool IsWriterInUse, bool IsPressing)
{
    /// <summary>离开前台多久以内，仍然算用户刚在用它。</summary>
    public const double RecentlyInUse = 5;

    private const double Idle = 2;

    /// <summary>
    /// 在几台电脑之间搬运剪贴板的程序：远程桌面、虚拟机、共用键鼠、手机互联。
    /// 它们在后台写入的内容都是在别处复制的。没列进来的工具由后面几条规则兜底，不会引起循环。
    /// </summary>
    private static readonly HashSet<string> Carriers = new(StringComparer.OrdinalIgnoreCase)
    {
        // 远程桌面和远程控制
        "rdpclip.exe", "mstsc.exe", "msrdc.exe", "vmconnect.exe", "wfica32.exe", "wfcrun32.exe", "CDViewer.exe",
        "remoting_host.exe", "remoting_desktop.exe", "parsecd.exe", "TeamViewer.exe", "TeamViewer_Desktop.exe",
        "AnyDesk.exe", "RustDesk.exe", "ToDesk.exe", "ToDesk_Session.exe", "SunloginClient.exe", "AweSun.exe",
        "GameViewer.exe", "GameViewerServer.exe", "GameViewerService.exe", "nxplayer.bin", "nxnode.bin",
        // 虚拟机
        "vmtoolsd.exe", "vmware.exe", "vmware-vmx.exe", "vmware-view.exe", "vmplayer.exe", "VBoxTray.exe", "VirtualBoxVM.exe",
        "prl_cc.exe", "prl_tools.exe", "vdagent.exe", "remote-viewer.exe",
        // 共用键鼠
        "MouseWithoutBorders.exe", "MouseWithoutBordersHelper.exe", "PowerToys.MouseWithoutBorders.exe", "PowerToys.MouseWithoutBordersHelper.exe",
        "synergy.exe", "synergyc.exe", "synergys.exe", "synergy-core.exe", "barrier.exe", "barrierc.exe", "barriers.exe",
        "input-leap.exe", "input-leapc.exe", "input-leaps.exe", "deskflow.exe", "deskflow-client.exe", "deskflow-server.exe", "deskflow-core.exe",
        // 手机互联
        "PhoneExperienceHost.exe", "YourPhone.exe", "CrossDeviceService.exe", "kdeconnectd.exe", "kdeconnect-app.exe", "scrcpy.exe",
    };

    public SyncPresence Presence()
    {
        if (SecondsSinceInput > Idle) return SyncPresence.Away;
        if (IsWriterInUse) return SyncPresence.Acting;
        if (Writer is not null && Carriers.Contains(Writer)) return SyncPresence.Away;
        return IsPressing ? SyncPresence.Acting : SyncPresence.Present;
    }
}
