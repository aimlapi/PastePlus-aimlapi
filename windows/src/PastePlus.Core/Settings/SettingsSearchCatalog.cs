using PastePlus.Core.Localization;

namespace PastePlus.Core.Settings;

public sealed record SettingsSearchEntry(
    string Id,
    string SectionId,
    string SectionTitle,
    string GroupTitle,
    string Title,
    string Summary,
    string Keywords,
    bool ExpandAdvanced = false,
    bool ExpandSoundEvents = false,
    bool ExpandHistoryTabs = false,
    string? TargetId = null)
{
    public bool Matches(IReadOnlyList<string> tokens)
    {
        if (tokens.Count == 0) return false;
        var haystack = $"{SectionTitle} {GroupTitle} {Title} {Summary} {Keywords} {TraditionalChineseConverter.Convert(Keywords)}".ToLowerInvariant();
        foreach (var token in tokens)
        {
            if (!haystack.Contains(token, StringComparison.Ordinal)) return false;
        }
        return true;
    }
}

/// <summary>
/// 设置窗口跨语言搜索目录（对齐 macOS SettingsSearchCatalog.swift，覆盖 Windows 全部 10 个分区）。
/// 每次访问 <see cref="Entries"/> 按当前语言实时生成，支持中英文多词不区分大小写匹配。
/// </summary>
public static class SettingsSearchCatalog
{
    public static string SectionTitle(string sectionId) => sectionId switch
    {
        "general" => L("通用", "General"),
        "theme" => L("外观", "Appearance"),
        "hotkeys" => L("快捷键", "Shortcuts"),
        "panels" => L("面板", "Panels"),
        "storage" => L("历史与存储", "History & Storage"),
        "sync" => L("同步", "Sync"),
        "screenshot" => L("截图", "Screenshot"),
        "recording" => L("录屏", "Recording"),
        "agents" => L("AI 与 Agent", "AI & Agents"),
        "support" => L("关于与支持", "About & Support"),
        _ => sectionId,
    };

    public static IReadOnlyList<SettingsSearchEntry> Entries =>
    [
        // ───────────── 通用 (general) ─────────────
        new(
            Id: "gen.language",
            SectionId: "general",
            SectionTitle: SectionTitle("general"),
            GroupTitle: L("基本", "Basic"),
            Title: L("语言", "Language"),
            Summary: L("跟随系统、简体中文、繁體中文或 English 即时切换", "跟隨系統、简体中文、繁體中文或 English 即時切換", "Follow System, Simplified Chinese, Traditional Chinese, or English"),
            Keywords: "general 通用 language 语言 中文 简体 繁體 繁体 英文 双语 locale traditional zh-hant",
            TargetId: "general_basic"),
        new(
            Id: "gen.launch",
            SectionId: "general",
            SectionTitle: SectionTitle("general"),
            GroupTitle: L("基本", "Basic"),
            Title: L("开机自动启动", "Launch at Startup"),
            Summary: L("登录 Windows 后在托盘中静默启动 PastePlus", "Start silently in the system tray when signing in to Windows"),
            Keywords: "general 通用 login startup autostart windows tray 自启 开机 托盘",
            TargetId: "general_basic"),
        new(
            Id: "gen.sound",
            SectionId: "general",
            SectionTitle: SectionTitle("general"),
            GroupTitle: L("操作音效", "Sound Feedback"),
            Title: L("操作音效与音量", "Sound Feedback & Volume"),
            Summary: L("复制、粘贴、截图与录屏完成提示音，录屏时自动静音", "Subtle audio cues for key actions; muted while recording"),
            Keywords: "general 通用 sound audio volume 声音 音效 提示音 音量",
            TargetId: "sound_feedback"),
        new(
            Id: "gen.sound_events",
            SectionId: "general",
            SectionTitle: SectionTitle("general"),
            GroupTitle: L("操作音效", "Sound Feedback"),
            Title: L("自定义各事件音色", "Customize Event Sounds"),
            Summary: L("分别配置复制、粘贴、截图等音色，支持 Windows 提示音与 .wav 文件", "Per-event sound picker with Windows cues and custom .wav files"),
            Keywords: "general 通用 sound event custom wav audio 音色 自定义音效 试听",
            ExpandSoundEvents: true,
            TargetId: "sound_events"),
        new(
            Id: "gen.export_dir",
            SectionId: "general",
            SectionTitle: SectionTitle("general"),
            GroupTitle: L("文件保存", "File Saving"),
            Title: L("图片与下载位置", "Images & Downloads Folder"),
            Summary: L("截图、钉图、拼图、二维码与历史下载的默认保存目录", "Default folder for saved screenshots, pins, downloads, collages, and QR exports"),
            Keywords: "general 通用 folder download save path export 保存 目录 路径 下载",
            TargetId: "general_file_saving"),
        new(
            Id: "gen.markdown_export_dir",
            SectionId: "general",
            SectionTitle: SectionTitle("general"),
            GroupTitle: L("文件保存", "File Saving"),
            Title: L("Markdown 导出位置", "Markdown Export Location"),
            Summary: L("导出收藏夹为 Markdown 与本地图片目录的默认保存位置", "Default folder when exporting collections as Markdown with local images"),
            Keywords: "general 通用 markdown export folder collection 收藏夹 导出 目录 路径",
            TargetId: "general_file_saving"),
        new(
            Id: "gen.image_format",
            SectionId: "general",
            SectionTitle: SectionTitle("general"),
            GroupTitle: L("文件保存", "File Saving"),
            Title: L("图片导出格式（PNG / JPEG）", "Image Export Format (PNG / JPEG)"),
            Summary: L("切换保存或下载图片时的默认文件格式", "Default format when saving or downloading images"),
            Keywords: "general 通用 png jpg jpeg format 图片格式 导出格式",
            TargetId: "image_export_format"),

        // ───────────── 外观 (theme) ─────────────
        new(
            Id: "app.style",
            SectionId: "theme",
            SectionTitle: SectionTitle("theme"),
            GroupTitle: L("主题形态", "Theme Style"),
            Title: L("主题形态（默认现代 / 流光玻璃 / 赛博朋克 / 像素背包 / 粗野主义）", "Theme Style (Standard / Liquid Glass / Cyberpunk / Pixel Pack / Brutalism)"),
            Summary: L("切换圆角、边框、阴影与专属晾衣架横杆挂件", "Switch geometry, borders, shadows, and clothesline hardware"),
            Keywords: "appearance 外观 theme style glass cyber pixel brutal 主题 形态 流光玻璃 赛博 像素 粗野",
            TargetId: "theme_style"),
        new(
            Id: "app.palette",
            SectionId: "theme",
            SectionTitle: SectionTitle("theme"),
            GroupTitle: L("配色方案", "Color Scheme"),
            Title: L("配色方案与跟随系统明暗", "Color Scheme & Follow System"),
            Summary: L("切换暗夜墨色、晨雾微光、绯樱和纸、曜石流光、报刊白纸或跟随系统", "Ink, Morning Paper, Sakura Paper, Obsidian Glass, Newsprint, or System"),
            Keywords: "appearance 外观 palette color dark light sakura obsidian newsprint 配色 深色 浅色 暗黑 绯樱 跟随系统",
            TargetId: "theme_palette"),
        new(
            Id: "app.opacity",
            SectionId: "theme",
            SectionTitle: SectionTitle("theme"),
            GroupTitle: L("质感与物理", "Surface & Physics"),
            Title: L("表面不透明度与系统毛玻璃", "Surface Opacity & Frosted Glass"),
            Summary: L("在 50%–100% 间调节各形态面板通透度与 Windows 亚克力毛玻璃效果", "Adjust 50%–100% translucency and Windows Desktop Acrylic frosted glass"),
            Keywords: "appearance 外观 opacity transparency frosted acrylic blur glass 透明度 不透明度 毛玻璃 亚克力 磨砂 半透明",
            TargetId: "theme_opacity"),
        new(
            Id: "app.backdrop",
            SectionId: "theme",
            SectionTitle: SectionTitle("theme"),
            GroupTitle: L("面板背景图", "Panel Backdrop"),
            Title: L("自定义面板背景图、显影度与模糊", "Custom Panel Backdrop, Intensity & Blur"),
            Summary: L("上传图片作为卡片与面板背景，调节显影度、垂直位置与背景模糊", "Upload a custom backdrop image and tune intensity, vertical position, and blur"),
            Keywords: "appearance 外观 backdrop wallpaper image blur intensity 面板背景图 背景图 壁纸 长图 显影 模糊",
            TargetId: "panel_backdrop"),

        // ───────────── 快捷键 (hotkeys) ─────────────
        new(
            Id: "key.global",
            SectionId: "hotkeys",
            SectionTitle: SectionTitle("hotkeys"),
            GroupTitle: L("全局快捷键", "Global Shortcuts"),
            Title: L("历史、截图、OCR、翻译、录屏、待办、拼图、贴图穿透与纯文本粘贴快捷键", "Global Shortcuts (History, Screenshot, OCR, Translate, Record, Todos, Collage, Click-Through, Plain Text)"),
            Summary: L("录制系统级全局唤醒快捷键，支持 F1–F24 单键，按下立即生效", "Configure system-wide hotkeys including F1–F24; takes effect immediately"),
            Keywords: "shortcuts hotkeys 快捷键 热键 全局 历史 截图 待办 拼图 ocr 翻译 translate 录屏 record 直接 穿透 click through pin plain text unformatted strip paste 纯文本 无格式 去除格式 样式 粘贴",
            TargetId: "global_shortcuts"),
        new(
            Id: "key.win_v",
            SectionId: "hotkeys",
            SectionTitle: SectionTitle("hotkeys"),
            GroupTitle: L("全局 · 剪贴板", "Global · Clipboard"),
            Title: L("用 Win+V 打开历史面板", "Open History with Win+V"),
            Summary: L("代替系统剪贴板历史，关闭后立即恢复", "Replaces Windows clipboard history; turning it off restores it right away"),
            Keywords: "shortcuts 快捷键 win+v win v windows clipboard history replace 接管 替换 系统剪贴板",
            TargetId: "win_v_takeover"),
        new(
            Id: "key.in_panel",
            SectionId: "hotkeys",
            SectionTitle: SectionTitle("hotkeys"),
            GroupTitle: L("高级设置", "Advanced"),
            Title: L("面板内与截图面板快捷键", "In-Panel & Screenshot Panel Shortcuts"),
            Summary: L("自定义钉到屏幕、收藏、保存、长截图、OCR、翻译、录屏、取色与记忆选区按键", "Customize Pin, Star, Save, Long Screenshot, OCR, Translate, Record, Color Picker, and Region keys"),
            Keywords: "shortcuts hotkeys 快捷键 toolbar single key pin favorite ocr translate save color picker ctrl+t 单键 收藏 贴图 翻译 取色 长截图",
            ExpandAdvanced: true,
            TargetId: "in_panel_shortcuts"),
        new(
            Id: "key.quick_actions",
            SectionId: "hotkeys",
            SectionTitle: SectionTitle("hotkeys"),
            GroupTitle: L("高级设置", "Advanced"),
            Title: L("快速操作规则（直接粘贴 / 下载 / 钉图第 1–5 项）", "Quick Action Rules (#1–#5 Paste / Download / Pin)"),
            Summary: L("绑定全局快捷键直接处理指定分类的前 5 条记录", "Bind hotkeys to paste, download, or pin items #1–#5 from full history"),
            Keywords: "shortcuts hotkeys 快捷键 quick action paste download pin 快速操作 直接粘贴 第1项",
            ExpandAdvanced: true,
            TargetId: "quick_actions"),
        new(
            Id: "key.builtin",
            SectionId: "hotkeys",
            SectionTitle: SectionTitle("hotkeys"),
            GroupTitle: L("高级设置", "Advanced"),
            Title: L("历史面板内的固定按键说明", "Built-in History Controls"),
            Summary: L("查看粘贴、方向键选择、Ctrl+F 搜索、Tab 切换筛选与删除按键", "View built-in keys for paste, navigation, Ctrl+F search, Tab filter, and delete"),
            Keywords: "shortcuts hotkeys 快捷键 builtin ctrl+f tab esc enter 内置按键",
            ExpandAdvanced: true,
            TargetId: "builtin_shortcuts"),

        // ───────────── 面板 (panels) ─────────────
        new(
            Id: "pan.style",
            SectionId: "panels",
            SectionTitle: SectionTitle("panels"),
            GroupTitle: L("历史面板", "History Panel"),
            Title: L("面板形态与停靠位置", "Panel Style & Screen Edge"),
            Summary: L("切换卡片栏、透明晾衣架或跟随光标，设置底部/顶部停靠", "Switch between Card Bar, Clothesline, or At Cursor and bottom/top edge"),
            Keywords: "panel 面板 general 通用 layout clothesline cards cursor 历史面板位置 晾衣架 卡片栏 跟随光标 顶部 底部",
            TargetId: "history_panel_style"),
        new(
            Id: "pan.softness",
            SectionId: "panels",
            SectionTitle: SectionTitle("panels"),
            GroupTitle: L("历史面板", "History Panel"),
            Title: L("晾衣杆软硬度", "Clothesline Rail Softness"),
            Summary: L("面板形态为晾衣架时，调节横杆下垂弧度与卡片倾斜", "With the Clothesline style, adjust rail sag and hanging card tilt"),
            Keywords: "panel 面板 appearance 外观 clothesline rail softness sag 晾衣杆 软硬度 下垂 弧度",
            TargetId: "history_panel_style"),
        new(
            Id: "pan.history_tabs",
            SectionId: "panels",
            SectionTitle: SectionTitle("panels"),
            GroupTitle: L("历史面板标签栏", "History Panel Tabs"),
            Title: L("历史面板标签栏排序与显隐", "History Panel Tabs Order & Visibility"),
            Summary: L("自定义全部、收藏、文本、链接、图片、待办、二维码 7 个标签顺序与快捷键", "Reorder or hide the 7 shared tabs across History panels"),
            Keywords: "panel 面板 tabs order hide todos 历史标签 标签 分类 排序 隐藏 ctrl+1",
            ExpandHistoryTabs: true,
            TargetId: "history_tabs"),
        new(
            Id: "pan.todo_mode",
            SectionId: "panels",
            SectionTitle: SectionTitle("panels"),
            GroupTitle: L("待办面板", "Todo Panel"),
            Title: L("待办打开方式与停靠位置", "Open Todos In & Todo Panel Edge"),
            Summary: L("在独立窗口或历史面板的待办标签中打开，独立窗口可停靠左侧或右侧", "Open Todos in a standalone window docked left/right, or as a History tab"),
            Keywords: "panel 面板 todo tab window dock 待办 历史面板 打开方式 左侧 右侧",
            TargetId: "open_todo_in_history"),
        new(
            Id: "pan.autohide",
            SectionId: "panels",
            SectionTitle: SectionTitle("panels"),
            GroupTitle: L("通用行为", "Behavior"),
            Title: L("点击外部自动隐藏", "Auto-Hide on Click Outside"),
            Summary: L("点击面板以外的区域时自动收起", "Dismiss panels when clicking elsewhere"),
            Keywords: "panel 面板 autohide dismiss 自动隐藏 点击外部 收起",
            TargetId: "auto_hide_panels"),

        // ───────────── 历史与存储 (storage) ─────────────
        new(
            Id: "his.pause",
            SectionId: "storage",
            SectionTitle: SectionTitle("storage"),
            GroupTitle: L("记录", "Capture"),
            Title: L("暂停监听剪贴板", "Pause Clipboard Monitoring"),
            Summary: L("临时停止记录新复制的文本与图片", "Temporarily stop saving newly copied items to history"),
            Keywords: "history storage 历史 存储 pause monitor clipboard 暂停 监听 隐私",
            TargetId: "history_capture"),
        new(
            Id: "his.image_ocr_index",
            SectionId: "storage",
            SectionTitle: SectionTitle("storage"),
            GroupTitle: L("记录", "Capture"),
            Title: L("图片离线文字索引（OCR 搜索）", "Offline Image OCR Indexing"),
            Summary: L("在后台离线识别复制图片中的文字，便于在历史里搜索", "Recognize text in copied images offline so History search can find them"),
            Keywords: "history storage 历史 存储 ocr index image text search 图片文字 索引 识别 搜索",
            TargetId: "history_capture"),
        new(
            Id: "his.usage",
            SectionId: "storage",
            SectionTitle: SectionTitle("storage"),
            GroupTitle: L("当前用量", "Current Usage"),
            Title: L("存储占用分布与记录数量", "Storage Usage Breakdown & Item Counts"),
            Summary: L("查看图片与文本分段磁盘占用条、记录总数与收藏条数", "Inspect segmented image vs. text storage usage bar, total items, and starred counts"),
            Keywords: "history storage 历史 存储 usage disk space bar image text favorite 用量 占用 磁盘 图片 文本 收藏",
            TargetId: "history_usage"),
        new(
            Id: "his.retention",
            SectionId: "storage",
            SectionTitle: SectionTitle("storage"),
            GroupTitle: L("保留与容量", "Retention & Capacity"),
            Title: L("历史保留时间与记录条数上限", "Retention Period & Max History Items"),
            Summary: L("设置 7 天 / 30 天 / 90 天 / 永久保留、自定义天数及最大记录条数（自动生效）", "Keep items for 7d, 30d, 90d, Forever, or custom days with auto-apply"),
            Keywords: "history storage 历史 存储 retention days limit count 保留时间 天数 条数 容量 上限 自动应用",
            TargetId: "history_retention"),
        new(
            Id: "his.data_dir",
            SectionId: "storage",
            SectionTitle: SectionTitle("storage"),
            GroupTitle: L("数据位置", "Data Location"),
            Title: L("数据目录位置与迁移", "Data Location & Folder Migration"),
            Summary: L("查看或更改数据库、图片、待办与日志的保存文件夹", "Open or move the folder storing history, images, todos, QR codes, and logs"),
            Keywords: "history storage 历史 存储 data location folder move path 数据目录 位置 迁移 c盘",
            TargetId: "history_data_location"),
        new(
            Id: "his.clear",
            SectionId: "storage",
            SectionTitle: SectionTitle("storage"),
            GroupTitle: L("清空", "Clear Data"),
            Title: L("清空剪贴板历史记录", "Clear Clipboard History"),
            Summary: L("一键清理历史记录与图片，可选择保留收藏、待办与二维码", "Wipe clipboard history and images while optionally preserving starred items"),
            Keywords: "history storage 历史 存储 clear wipe delete 清空 删除 清理历史",
            TargetId: "history_clear"),
        new(
            Id: "his.budgets",
            SectionId: "storage",
            SectionTitle: SectionTitle("storage"),
            GroupTitle: L("高级设置", "Advanced"),
            Title: L("图片磁盘总量、像素与文本大小配额", "Image Disk Budget, Pixels & Text Caps"),
            Summary: L("调整单条文本、文本总量、单张图片、图片像素与图片磁盘总量预算", "Configure per-item text/image caps, pixel cap, and total image disk budget"),
            Keywords: "history storage 历史 存储 disk budget mb gb memory pixels 磁盘 配额 内存 预算 图片大小 像素",
            ExpandAdvanced: true,
            TargetId: "history_disk_budget"),

        // ───────────── 同步 (sync) ─────────────
        new(
            Id: "sync.enabled",
            SectionId: "sync",
            SectionTitle: SectionTitle("sync"),
            GroupTitle: L("同步", "Sync"),
            Title: L("在电脑之间同步剪贴板", "Sync Clipboard Between Computers"),
            Summary: L("一台电脑上复制，另一台马上能粘贴，支持 Mac 和 Windows", "Copy on one computer and paste on another, Mac or Windows"),
            Keywords: "sync 同步 跨设备 多端 实时 剪贴板 局域网 lan wifi tailscale zerotier 端到端 加密 mac",
            TargetId: "sync_enabled"),
        new(
            Id: "sync.devices",
            SectionId: "sync",
            SectionTitle: SectionTitle("sync"),
            GroupTitle: L("我的设备", "My Devices"),
            Title: L("添加、改名或移除设备，设置颜色", "Add, Rename, Color or Remove Devices"),
            Summary: L("查看哪些设备在线，核对数字后添加新电脑", "See which devices are online and add new computers"),
            Keywords: "device pair color 设备 配对 添加 移除 改名 颜色 ip 地址 连接 防火墙 firewall",
            TargetId: "sync_devices"),
        new(
            Id: "sync.send",
            SectionId: "sync",
            SectionTitle: SectionTitle("sync"),
            GroupTitle: L("实时剪贴板", "Realtime Clipboard"),
            Title: L("发送与接收剪贴板", "Send & Receive Clipboard"),
            Summary: L("分别开关发送和接收", "Turn sending and receiving on or off separately"),
            Keywords: "send receive 发送 接收 单向",
            TargetId: "sync_send"),
        new(
            Id: "sync.limit",
            SectionId: "sync",
            SectionTitle: SectionTitle("sync"),
            GroupTitle: L("实时剪贴板", "Realtime Clipboard"),
            Title: L("自动接收的大小上限", "Receive Automatically Up To"),
            Summary: L("更大的文件和图片会先询问", "You'll be asked before receiving anything larger"),
            Keywords: "size limit 大文件 上限 大小 询问 下载 收到的文件",
            TargetId: "sync_limit"),
        new(
            Id: "sync.recovery",
            SectionId: "sync",
            SectionTitle: SectionTitle("sync"),
            GroupTitle: L("恢复码", "Recovery Code"),
            Title: L("查看恢复码与退出同步", "Recovery Code & Leaving Sync"),
            Summary: L("在新电脑上用恢复码直接加入", "Join from a new computer with the recovery code"),
            Keywords: "recovery code leave 恢复码 密钥 退出",
            TargetId: "sync_recovery"),
        new(
            Id: "sync.network",
            SectionId: "sync",
            SectionTitle: SectionTitle("sync"),
            GroupTitle: L("支持的连接方式", "Supported Connections"),
            Title: L("可以用哪些网络同步", "Networks You Can Sync Over"),
            Summary: L("同一个局域网，或 Tailscale、ZeroTier 等组网工具", "The same local network, or Tailscale, ZeroTier and similar"),
            Keywords: "network vpn wireguard 局域网 wifi tailscale zerotier 组网 异地 icloud 网盘 手机",
            TargetId: "sync_network"),
        new(
            Id: "sync.security",
            SectionId: "sync",
            SectionTitle: SectionTitle("sync"),
            GroupTitle: L("安全与隐私", "Security & Privacy"),
            Title: L("同步的内容会经过哪里", "Where Synced Content Goes"),
            Summary: L("电脑之间直接传送，端到端加密，不经过我们的服务器", "Directly between your computers, end-to-end encrypted"),
            Keywords: "security privacy encryption server 安全 隐私 加密 服务器 中转 账号",
            TargetId: "sync_security"),

        // ───────────── 截图 (screenshot) ─────────────
        new(
            Id: "cap.after",
            SectionId: "screenshot",
            SectionTitle: SectionTitle("screenshot"),
            GroupTitle: L("选区后动作", "After Selection"),
            Title: L("选区后默认动作", "Post-Selection Default Action"),
            Summary: L("框选松手后进入标注，或直接复制、钉图、保存、OCR 识别文字", "Annotate, or immediately copy, pin, save, or OCR on mouse-up"),
            Keywords: "screenshot 截图 after selection copy pin save ocr 框选后 动作 直出",
            TargetId: "screenshot_after"),
        new(
            Id: "cap.style",
            SectionId: "screenshot",
            SectionTitle: SectionTitle("screenshot"),
            GroupTitle: L("输出样式", "Output Style"),
            Title: L("截图圆角、外边距、阴影与边距背景", "Corner Radius, Padding, Shadow & Background"),
            Summary: L("设置复制与保存截图的圆角、留白边距、立体阴影和透明/白/深色背景", "Configure corner radius, padding, drop shadow, and padding background"),
            Keywords: "screenshot 截图 corner radius padding shadow background 圆角 边距 阴影 背景",
            TargetId: "screenshot_style"),
        new(
            Id: "cap.pins",
            SectionId: "screenshot",
            SectionTitle: SectionTitle("screenshot"),
            GroupTitle: L("选区记忆与贴图", "Memory & Pins"),
            Title: L("记住屏幕选区与启动时恢复贴图", "Remember Screen & Restore Pins on Launch"),
            Summary: L("保留最近 5 次选区标注，重启 PastePlus 后自动恢复桌面贴图", "Keep last 5 captures and restore floating pins after relaunch"),
            Keywords: "screenshot 截图 restore pin launch memory 恢复贴图 重启 记住屏幕 选区记忆",
            TargetId: "screenshot_pins"),
        new(
            Id: "cap.ocr",
            SectionId: "screenshot",
            SectionTitle: SectionTitle("screenshot"),
            GroupTitle: L("文字识别", "Text Recognition"),
            Title: L("文字识别引擎（Windows 自带 / 离线 PP-OCRv6）", "OCR Engine (Windows OCR / Offline PP-OCRv6)"),
            Summary: L("选择 Windows 自带或下载轻量/标准/高精度离线 PP-OCRv6 模型与内存释放窗口", "Choose built-in Windows OCR or offline PP-OCRv6 Tiny/Small/Medium models & memory release"),
            Keywords: "screenshot 截图 ocr pp-ocrv6 offline tiny small medium release 文字识别 离线 模型 内存释放",
            TargetId: "screenshot_ocr"),
        new(
            Id: "cap.translation",
            SectionId: "screenshot",
            SectionTitle: SectionTitle("screenshot"),
            GroupTitle: L("OCR 翻译服务", "OCR Translation Service"),
            Title: L("OCR 翻译 API 地址、模型与凭据密钥", "OCR Translation Endpoint, Model & API Key"),
            Summary: L("配置 OpenAI 兼容翻译接口、获取模型列表、测试连接并安全保存 API Key", "Configure OpenAI-compatible translation endpoint, fetch models, test connection, and store key"),
            Keywords: "screenshot 截图 ocr translation translate openai endpoint model api key engine ai 翻译 接口 模型 密钥 引擎",
            TargetId: "screenshot_translation"),
        new(
            Id: "cap.quick_presets",
            SectionId: "screenshot",
            SectionTitle: SectionTitle("screenshot"),
            GroupTitle: L("快速截图预设", "Quick Capture Presets"),
            Title: L("快速截图预设与独立快捷键", "Quick Capture Presets & Shortcuts"),
            Summary: L("添加复制、钉图、保存或识字预设并绑定独立全局快捷键", "Create direct copy, pin, save, or OCR capture presets with dedicated hotkeys"),
            Keywords: "screenshot 截图 preset quick copy pin save ocr 预设 快速截图",
            TargetId: "screenshot_quick_presets"),
        new(
            Id: "cap.occluded_snap",
            SectionId: "screenshot",
            SectionTitle: SectionTitle("screenshot"),
            GroupTitle: L("选区与画面", "Selection & Image"),
            Title: L("元素吸附延迟、穿透截取被遮挡窗口与 HDR 色调映射", "Element Snap Delay, Occluded Windows & HDR Tone Mapping"),
            Summary: L("调整 UI 元素吸附延迟，悬停透视并截取下方被遮挡窗口画面", "Tune UI element snap delay and preview/capture unoccluded lower windows"),
            Keywords: "screenshot 截图 snap delay occluded overlap xray window 元素吸附 延迟 穿透 遮挡 透视 hdr tone mapping 色调映射 过曝",
            ExpandAdvanced: true,
            TargetId: "screenshot_snap"),
        new(
            Id: "cap.annotations",
            SectionId: "screenshot",
            SectionTitle: SectionTitle("screenshot"),
            GroupTitle: L("标注习惯", "Annotations"),
            Title: L("默认标注工具与编号重排", "Default Annotation Tool & Renumbering"),
            Summary: L("记住上次工具、默认标注工具、编号重排与标注序号", "Remember last tool, default annotation tool, and sequence numbering"),
            Keywords: "screenshot 截图 annotation tool renumber sequence 标注 工具 序号",
            ExpandAdvanced: true,
            TargetId: "screenshot_annotations"),

        // ───────────── 录屏 (recording) ─────────────
        new(
            Id: "rec.params",
            SectionId: "recording",
            SectionTitle: SectionTitle("recording"),
            GroupTitle: L("录制参数", "Recording"),
            Title: L("录屏格式（MP4 / GIF）、时长、画质与帧率", "Recording Format (MP4 / GIF), Duration, Quality & FPS"),
            Summary: L("切换 MP4 或 GIF，支持 MP4 不限时长手动结束与磁盘占用估算", "Record MP4 or GIF with unlimited MP4 duration, quality, and size estimate"),
            Keywords: "recording 录屏 mp4 gif duration unlimited quality estimate fps 时长 不限 画质 估算 帧率",
            TargetId: "recording_params"),
        new(
            Id: "rec.output",
            SectionId: "recording",
            SectionTitle: SectionTitle("recording"),
            GroupTitle: L("保存", "Saving"),
            Title: L("录屏保存位置与每次询问", "Recording Save Location & Ask Every Time"),
            Summary: L("自定义录屏输出目录及录完是否询问保存位置", "Custom output folder for recordings and Save As prompt preference"),
            Keywords: "recording 录屏 folder path ask save 录屏目录 保存位置",
            TargetId: "recording_output"),
        new(
            Id: "rec.audio",
            SectionId: "recording",
            SectionTitle: SectionTitle("recording"),
            GroupTitle: L("声音", "Audio"),
            Title: L("录制系统声音与麦克风", "Record System Audio & Microphone"),
            Summary: L("同步捕获电脑内部播放的声音与麦克风语音讲解（仅 MP4）", "Capture system audio and microphone narration into MP4 recordings"),
            Keywords: "recording 录屏 system audio microphone mic 系统声音 内录 麦克风 录音",
            TargetId: "recording_audio"),
        new(
            Id: "rec.zoom",
            SectionId: "recording",
            SectionTitle: SectionTitle("recording"),
            GroupTitle: L("自动运镜", "Auto-Zoom"),
            Title: L("MP4 自动运镜、镜头推近与灵敏度", "Auto-Zoom, Zoom Depth & Sensitivity"),
            Summary: L("根据鼠标点击位置自动平滑推近与拉远镜头", "Automatically zoom and pan smoothly around mouse clicks"),
            Keywords: "recording 录屏 auto zoom camera intensity sensitivity 自动运镜 推近 镜头 灵敏度",
            TargetId: "recording_zoom"),
        new(
            Id: "rec.overlays",
            SectionId: "recording",
            SectionTitle: SectionTitle("recording"),
            GroupTitle: L("画面叠加", "Overlays"),
            Title: L("倒计时、光标、点击效果与按键显示", "Countdown, Cursor, Click Effects & Keystroke Overlay"),
            Summary: L("配置录制倒计时、光标、点击波纹与快捷键提示", "Configure countdown, cursor visibility, click ripples, and keystroke overlay"),
            Keywords: "recording 录屏 countdown cursor click keystroke overlay 倒计时 光标 点击波纹 按键显示",
            TargetId: "recording_overlays"),

        // ───────────── AI 与 Agent (agents) ─────────────
        new(
            Id: "ai.engine",
            SectionId: "agents",
            SectionTitle: SectionTitle("agents"),
            GroupTitle: L("AI 引擎", "AI Engine"),
            Title: L("默认引擎、模型与思考强度", "Default Engine, Model & Reasoning Effort"),
            Summary: L("选择截图 AI 助手使用的命令行工具或模型服务，并测试是否可用", "Choose the CLI or model service used by the screenshot AI Assistant, and test it"),
            Keywords: "ai agent assistant engine model effort claude codex antigravity gemini opencode ctrl+k beta 助手 引擎 模型 思考 强度 截图 附带 画面 测试",
            TargetId: "agents_engine"),
        new(
            Id: "ai.outbound",
            SectionId: "agents",
            SectionTitle: SectionTitle("agents"),
            GroupTitle: L("外发到 AI 应用", "Send to AI Apps"),
            Title: L("发送到 AI 的默认目标与图片尺寸", "Send to AI Target & Image Size"),
            Summary: L("设置「发送到 AI」的首选应用和图片长边上限", "Set the preferred app for Send to AI and the max image edge"),
            Keywords: "ai agent send claude chatgpt cursor doubao 豆包 发送 外发 目标 图片 长边 缩放 token",
            TargetId: "agents_outbound"),
        new(
            Id: "ai.services",
            SectionId: "agents",
            SectionTitle: SectionTitle("agents"),
            GroupTitle: L("模型服务", "Model Services"),
            Title: L("Ollama、LM Studio 与兼容接口", "Ollama, LM Studio & Compatible APIs"),
            Summary: L("扫描本机模型服务，或添加 OpenAI 兼容、Anthropic 接口", "Scan local model services, or add OpenAI-compatible and Anthropic APIs"),
            Keywords: "ai model service ollama lm studio openai anthropic deepseek openrouter api key endpoint local 模型 服务 接口 本地 大模型 密钥",
            TargetId: "agents_services"),
        new(
            Id: "ai.custom",
            SectionId: "agents",
            SectionTitle: SectionTitle("agents"),
            GroupTitle: L("自定义目标", "Custom Targets"),
            Title: L("添加其他 AI 应用或命令行工具", "Add Other AI Apps or CLIs"),
            Summary: L("把内置列表以外的程序加入「发送到 AI」", "Add programs outside the built-in list to Send to AI"),
            Keywords: "ai agent custom target app cli exe 自定义 目标 应用 命令行 程序",
            ExpandAdvanced: true,
            TargetId: "agents_custom"),
        new(
            Id: "ai.inbound",
            SectionId: "agents",
            SectionTitle: SectionTitle("agents"),
            GroupTitle: L("命令行与 MCP", "CLI & MCP"),
            Title: L("允许外部 Agent 调用 PastePlus", "Allow External Agents to Use PastePlus"),
            Summary: L("开启本机接口、复制 MCP 配置、安装 pasteplus 命令", "Turn on the local service, copy the MCP configuration, and install the pasteplus command"),
            Keywords: "ai agent mcp cli command terminal pasteplus skill path 命令行 终端 接口 外部 调用 配置",
            ExpandAdvanced: true,
            TargetId: "agents_inbound"),

        // ───────────── 关于与支持 (support) ─────────────
        new(
            Id: "sup.updates",
            SectionId: "support",
            SectionTitle: SectionTitle("support"),
            GroupTitle: L("版本与更新", "Version & Updates"),
            Title: L("软件更新、自动安装与测试版", "Software Updates, Auto-Install & Beta"),
            Summary: L("检查新版本，设置后台检查、空闲时自动安装与测试版通道", "Check for updates, and set background checks, idle install, and the Beta channel"),
            Keywords: "about support 关于 支持 update velopack check release notes beta prerelease auto install 检查更新 更新 升级 版本 测试版 抢先体验 自动安装",
            TargetId: "software_update"),
        new(
            Id: "sup.feedback",
            SectionId: "support",
            SectionTitle: SectionTitle("support"),
            GroupTitle: L("帮助与反馈", "Help & Feedback"),
            Title: L("使用指南、更新日志与反馈", "User Guide, Changelog & Feedback"),
            Summary: L("打开指南与更新日志，或发送邮件反馈问题", "Open the guide and changelog, or email feedback"),
            Keywords: "about support 关于 支持 help guide changelog feedback email 帮助 指南 教程 问题反馈 反馈 邮箱 报错",
            TargetId: "support_feedback"),
        new(
            Id: "sup.diagnostics",
            SectionId: "support",
            SectionTitle: SectionTitle("support"),
            GroupTitle: L("诊断日志", "Diagnostic Logs"),
            Title: L("诊断日志文件夹", "Diagnostic Logs Folder"),
            Summary: L("打开诊断日志所在文件夹，不含剪贴板或截图内容", "Open the diagnostic logs folder; never includes clipboard or screenshots"),
            Keywords: "about support 关于 支持 diagnostics 诊断 log debug 诊断日志 日志",
            TargetId: "diagnostics_logs"),
    ];

    public static IReadOnlyList<SettingsSearchEntry> Search(string? rawQuery)
    {
        if (string.IsNullOrWhiteSpace(rawQuery)) return [];
        var trimmed = rawQuery.Trim().ToLowerInvariant();
        var tokens = trimmed.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        if (tokens.Length == 0) return [];
        var entries = Entries;
        var results = new List<SettingsSearchEntry>();
        foreach (var entry in entries)
        {
            if (entry.Matches(tokens)) results.Add(entry);
        }
        return results;
    }
}
