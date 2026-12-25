namespace PastePlus.Core.Presentation;

/// <summary>
/// 晾衣架的几何常量，与 mac 版 ClotheslineLayout 相同（单位：DIP）。
/// 纵向分两段：顶部是悬浮工具条的预算（<see cref="ToolbarZoneHeight"/>），其下是横杆区（<see cref="RailHeight"/>），
/// 横杆、夹子和卡片都画在横杆区里。横向每张卡片占一格（<see cref="CardPitch"/>），卡片挂在格子正中。
/// </summary>
public static class ClotheslineLayout
{
    public const double CardWidth = 176;
    public const double CardHeight = 176;
    public const double CardSpacing = 14;
    public const double CardPitch = CardWidth + CardSpacing;
    /// <summary>内容两端的留白，放横杆的端帽。</summary>
    public const double EdgePadding = 40;

    public const double ToolbarZoneHeight = 46;
    /// <summary>横杆上沿距横杆区顶部的距离，给夹子露出横杆的部分留位置。</summary>
    public const double RodInset = 10;
    public const double RodThickness = 6;
    /// <summary>横杆下沿到卡片顶部的间隙。</summary>
    public const double HangGap = 4;
    /// <summary>卡片顶部被夹子盖住的高度，内容从这之下开始。</summary>
    public const double PegClearance = 16;
    /// <summary>横杆区底部给卡片阴影和悬停放大留的余量。</summary>
    public const double ShadowAllowance = 28;
    /// <summary>卡片静止时偏离竖直方向的最大角度（度）。</summary>
    public const double MaxRestingAngle = 1.6;

    public const double CardTop = RodInset + RodThickness + HangGap;
    public const double RailHeight = CardTop + CardHeight + ShadowAllowance;
    public const double RequiredHeight = ToolbarZoneHeight + RailHeight;

    /// <summary>面板高度：工作区高度的 30%，限制在 280–340 之间（与 mac 的 historyClothesline 呈现一致）。</summary>
    public static double PanelHeight(double workAreaHeight) => Math.Clamp(workAreaHeight * 0.30, 280, 340);

    /// <summary>由记录 ID 派生的稳定种子：取 UUID 的前 4 个字节（大端），与 mac 版相同，同一条记录在两端姿态一致。</summary>
    public static uint Seed(Guid id)
    {
        Span<byte> bytes = stackalloc byte[16];
        id.TryWriteBytes(bytes, bigEndian: true, out _);
        return (uint)bytes[0] << 24 | (uint)bytes[1] << 16 | (uint)bytes[2] << 8 | bytes[3];
    }

    /// <summary>静止偏转角，范围 ±<see cref="MaxRestingAngle"/>。同一个种子永远得到同一个角度，一排卡片看起来像随手挂上去的。</summary>
    public static double RestingAngle(uint seed) => (seed % 1000 / 999.0 * 2 - 1) * MaxRestingAngle;

    /// <summary>入场时的额外偏转，左右交替。</summary>
    public static double IntroKick(uint seed) => seed % 2 == 0 ? 8 : -8;

    /// <summary>入场摆动的错开延时，整排卡片先后落下而不是同时抖一下。</summary>
    public static TimeSpan IntroDelay(uint seed) => TimeSpan.FromSeconds(seed % 7 * 0.03);
}

/// <summary>拖放结束后的落地方式，与 mac 版 ClotheslineDropPolicy 相同。</summary>
public enum ClotheslineDropOutcome
{
    /// <summary>目标应用已经原生接收，不需要再粘贴。</summary>
    AcceptedNatively,
    /// <summary>目标不接收，需要切到落点所在的应用模拟粘贴。</summary>
    NeedsSynthesizedPaste,
    /// <summary>拖拽被取消，不写剪贴板也不粘贴。</summary>
    Cancelled,
}

public static class ClotheslineDropPolicy
{
    /// <summary>落点与起点距离小于此值视为原地松手，属于取消。</summary>
    public const double CancelDistance = 6;

    /// <summary>
    /// 这个窗口能不能粘贴进内容。桌面、任务栏和资源管理器只收文件，它们自己没收下，再粘贴也没有用，松在上面等于放弃。
    /// </summary>
    /// <param name="windowClass">顶层窗口的类名。</param>
    public static bool TakesPaste(string windowClass) => !IsShell(windowClass) && windowClass is not ("CabinetWClass" or "ExploreWClass");

    /// <summary>桌面、任务栏和托盘弹出层，不是用户正在用的应用。</summary>
    public static bool IsShell(string windowClass) => windowClass is "Shell_TrayWnd" or "Shell_SecondaryTrayWnd" or "NotifyIconOverflowWindow"
        or "TopLevelWindowForOverflowXamlIsland" or "Progman" or "WorkerW";

    /// <param name="accepted">系统给出的拖放结果非空，表示目标已原生接收。</param>
    /// <param name="dropDistance">落点与拖拽起点的距离。</param>
    /// <param name="cancelledByUser">用户按 Esc 取消：明确放弃，不应把内容塞进别的应用。</param>
    public static ClotheslineDropOutcome Outcome(bool accepted, double dropDistance, bool cancelledByUser)
    {
        if (accepted) return ClotheslineDropOutcome.AcceptedNatively;
        if (cancelledByUser || dropDistance < CancelDistance) return ClotheslineDropOutcome.Cancelled;
        return ClotheslineDropOutcome.NeedsSynthesizedPaste;
    }

    /// <summary>
    /// 跨拖拽生命周期追踪当前活跃拖放会话，与 mac 版 ClotheslineDropPolicy.SessionTracker 相同：
    /// 即使拖拽源（如收藏夹气泡）中途关闭，只要未复位，原会话仍有效；新拖拽或面板复位会使旧会话失效。
    /// </summary>
    public struct SessionTracker : IEquatable<SessionTracker>
    {
        public Guid? ActiveSessionId { get; private set; }
        public readonly bool IsActive => ActiveSessionId.HasValue;
        public void Begin(Guid sessionId) => ActiveSessionId = sessionId;
        public readonly bool Matches(Guid sessionId) => ActiveSessionId == sessionId;
        public void Reset() => ActiveSessionId = null;
        public readonly bool Equals(SessionTracker other) => ActiveSessionId == other.ActiveSessionId;
        public override readonly bool Equals(object? obj) => obj is SessionTracker other && Equals(other);
        public override readonly int GetHashCode() => ActiveSessionId.GetHashCode();
        public static bool operator ==(SessionTracker left, SessionTracker right) => left.Equals(right);
        public static bool operator !=(SessionTracker left, SessionTracker right) => !left.Equals(right);
    }
}

/// <summary>晾衣架列表刷新或重开时的选中保留策略。</summary>
public static class ClotheslineReopenPolicy
{
    /// <summary>允许的亚像素滚动误差（DIP）。</summary>
    public const double LeadingScrollTolerance = 1;

    /// <summary>
    /// 用户仍停留在列表首位且未向右滚动时，返回 <c>false</c> 以跟随最新入库记录（index 0）；
    /// 一旦用户选中了其他卡片或向右滚动过列表，返回 <c>true</c> 以保留原选中记录 ID。
    /// </summary>
    public static bool ShouldKeepSelection(int selectedIndex, double scrollOffset) =>
        selectedIndex > 0 || (selectedIndex == 0 && scrollOffset > LeadingScrollTolerance);
}
