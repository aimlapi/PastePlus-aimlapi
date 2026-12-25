import PastePlusCore
import SwiftUI

struct SettingsSearchEntry: Identifiable {
    let id: String
    let section: SettingsSection
    let groupTitle: String
    let title: String
    let summary: String
    let keywords: String
    var expandAdvanced: Bool = false
    var expandSoundEvents: Bool = false
    var expandHistoryTabs: Bool = false
    var targetID: String? = nil

    /// 预先拼好的小写检索文本，含繁体关键词。
    fileprivate var haystack: String {
        let traditionalKeywords = TraditionalChineseConverter.convert(keywords)
        return "\(section.title) \(groupTitle) \(title) \(summary) \(keywords) \(traditionalKeywords)".lowercased()
    }
}

@MainActor
enum SettingsSearchCatalog {
    private typealias IndexedEntry = (entry: SettingsSearchEntry, haystack: String)
    /// 检索文本含繁简转换，按语言只构建一次，输入时不再重复计算。
    private static var index: (language: ResolvedAppLanguage, entries: [IndexedEntry])?

    /// 设置窗口关闭后释放检索缓存。
    static func releaseIndex() {
        index = nil
    }

    private static func indexedEntries() -> [IndexedEntry] {
        let language = AppLocalization.current
        if let index, index.language == language { return index.entries }
        let built = entries.map { (entry: $0, haystack: $0.haystack) }
        index = (language, built)
        return built
    }

    static var entries: [SettingsSearchEntry] {
        [
            // MARK: - General
            SettingsSearchEntry(
                id: "gen.language",
                section: .general,
                groupTitle: L("基本", "General"),
                title: L("语言", "Language"),
                summary: L(
                    "跟随系统、简体中文、繁體中文或 English 即时切换",
                    "跟隨系統、简体中文、繁體中文或 English 即時切換",
                    "Follow System, Simplified Chinese, Traditional Chinese, or English"
                ),
                keywords: "language 中文 英文 双语 简体 繁体 繁體 traditional zh-hant locale"
            ),
            SettingsSearchEntry(
                id: "gen.launch",
                section: .general,
                groupTitle: L("基本", "General"),
                title: L("开机自启动", "Launch at Login"),
                summary: L("登录 macOS 时在后台自动启动 PastePlus", "Start PastePlus automatically when signing in"),
                keywords: "login startup autostart 自启 开机"
            ),
            SettingsSearchEntry(
                id: "gen.menu_bar_icon",
                section: .general,
                groupTitle: L("基本", "General"),
                title: L("在菜单栏显示图标", "Show Icon in Menu Bar"),
                summary: L("给「打开设置」设好快捷键后，可以隐藏菜单栏图标", "Hide the menu bar icon once Open Settings has a shortcut"),
                keywords: "menu bar icon status tray hide show quit exit 菜单栏 图标 隐藏 显示 状态栏 退出",
                targetID: "show_menu_bar_icon"
            ),
            SettingsSearchEntry(
                id: "gen.sound",
                section: .general,
                groupTitle: L("操作音效", "Sound Feedback"),
                title: L("操作音效与音量", "Sound Feedback & Volume"),
                summary: L("复制、粘贴、截图与录屏完成提示音，录屏时自动静音", "Subtle audio cues for copy, paste, capture, and recording"),
                keywords: "sound audio volume 声音 音效 提示音 音量"
            ),
            SettingsSearchEntry(
                id: "gen.sound_events",
                section: .general,
                groupTitle: L("操作音效", "Sound Feedback"),
                title: L("自定义各事件音色", "Customize Event Sounds"),
                summary: L("分别配置复制、粘贴、截图等音色，支持 ~/Library/Sounds", "Per-event sound picker and custom ~/Library/Sounds audio"),
                keywords: "sound event custom aiff wav mp3 音色 自定义音效",
                expandSoundEvents: true,
                targetID: "sound_events"
            ),
            SettingsSearchEntry(
                id: "gen.export_dir",
                section: .general,
                groupTitle: L("文件保存", "File Saving"),
                title: L("图片与下载保存位置", "Images & Downloads Folder"),
                summary: L("截图、贴图、拼图、二维码与历史下载的默认目录", "Default folder for saved screenshots, pins, collages, and downloads"),
                keywords: "folder download save path 保存 目录 路径 下载"
            ),
            SettingsSearchEntry(
                id: "gen.image_format",
                section: .general,
                groupTitle: L("文件保存", "File Saving"),
                title: L("图片保存格式（PNG / JPEG / HEIC）", "Image Save Format (PNG / JPEG / HEIC)"),
                summary: L("切换导出与下载图片的默认文件格式", "Default format when saving or downloading images"),
                keywords: "png jpg jpeg heic format 图片格式 导出格式",
                targetID: "image_export_format"
            ),
            SettingsSearchEntry(
                id: "gen.markdown_dir",
                section: .general,
                groupTitle: L("文件保存", "File Saving"),
                title: L("Markdown 导出位置", "Markdown Export Folder"),
                summary: L("收藏夹导出 Markdown 时的默认目录", "Default folder for collection Markdown exports"),
                keywords: "markdown export folder 导出目录 收藏夹",
                targetID: "markdown_export_directory"
            ),

            // MARK: - Appearance
            SettingsSearchEntry(
                id: "app.style",
                section: .appearance,
                groupTitle: L("主题形态", "Theme Style"),
                title: L("主题形态（默认现代 / 流光玻璃 / 赛博朋克 / 像素背包 / 粗野主义）", "Theme Style (Standard / Liquid Glass / Cyberpunk / Pixel / Brutalism)"),
                summary: L("切换圆角、边框、阴影与专属晾衣架横杆挂件", "Switch physical chrome, borders, shadows, and clothesline hardware"),
                keywords: "theme style glass cyber pixel brutal 主题 形态 流光玻璃 赛博 像素 粗野"
            ),
            SettingsSearchEntry(
                id: "app.palette",
                section: .appearance,
                groupTitle: L("配色方案", "Color Scheme"),
                title: L("配色方案与跟随系统明暗", "Color Scheme & Follow System"),
                summary: L("切换绯樱和纸、暗夜墨色、曜石流光、报刊白纸或跟随系统", "Sakura Paper, Midnight Ink, Obsidian Glass, Newsprint, or Follow System"),
                keywords: "palette color dark light sakura 配色 深色 浅色 暗黑 绯樱 跟随系统"
            ),
            SettingsSearchEntry(
                id: "app.opacity",
                section: .appearance,
                groupTitle: L("面板质感", "Panel Surface"),
                title: L("表面不透明度与系统毛玻璃", "Surface Opacity & Frosted Glass"),
                summary: L("在 50%–100% 间调节各形态面板通透度与原生磨砂玻璃效果", "Adjust 50%–100% translucency and native macOS frosted glass"),
                keywords: "opacity transparency frosted blur glass 透明度 不透明度 毛玻璃 磨砂 半透明"
            ),
            SettingsSearchEntry(
                id: "app.native_liquid_glass",
                section: .appearance,
                groupTitle: L("面板质感", "Panel Surface"),
                title: L("系统原生液态玻璃（macOS 26+）", "Native Liquid Glass (macOS 26+)"),
                summary: L("流光玻璃形态下启用 macOS 26+ 原生 Liquid Glass 折射材质，或切回经典自绘流光", "Use native macOS 26+ Liquid Glass refraction in Liquid Glass style, or fall back to classic glow"),
                keywords: "liquid glass native macos26 tahoe 液态玻璃 原生 玻璃 流光 折射",
                targetID: "native_liquid_glass"
            ),
            SettingsSearchEntry(
                id: "app.backdrop",
                section: .appearance,
                groupTitle: L("面板背景图", "Panel Backdrop"),
                title: L("自定义面板背景图、显影度与背景模糊", "Custom Panel Backdrop, Intensity & Blur"),
                summary: L("上传长图作为卡片与面板背景，调节显影度、垂直位置与模糊", "Upload a custom backdrop image and tune intensity, position, and blur"),
                keywords: "backdrop wallpaper image blur 背景图 壁纸 长图 显影 模糊",
                targetID: "panel_backdrop"
            ),

            // MARK: - Shortcuts
            SettingsSearchEntry(
                id: "key.global",
                section: .shortcuts,
                groupTitle: L("全局 · 剪贴板", "Global · Clipboard"),
                title: L("历史、截图、OCR、翻译、录屏、待办与拼图全局快捷键", "Global Shortcuts (History, Screenshot, OCR, Translate, Record, Todos, Collage)"),
                summary: L("录制系统级全局唤醒快捷键，按下立即生效", "Configure system-wide hotkeys; changes take effect immediately"),
                keywords: "hotkey shortcut global 快捷键 热键 历史 截图 翻译 录屏 待办 拼图 ocr translate record"
            ),
            SettingsSearchEntry(
                id: "key.pin_through",
                section: .shortcuts,
                groupTitle: L("全局 · 截图与录屏", "Global · Capture & Recording"),
                title: L("切换贴图穿透快捷键", "Toggle Pin Click-Through Shortcut"),
                summary: L("一键切换所有屏幕贴图的鼠标点击穿透状态（默认 ⇧⌥⌘P）", "Toggle mouse click-through across all floating screen pins"),
                keywords: "pin click through 贴图 钉图 鼠标穿透 穿透"
            ),
            SettingsSearchEntry(
                id: "key.paste_queue_next",
                section: .shortcuts,
                groupTitle: L("全局 · 剪贴板", "Global · Clipboard"),
                title: L("顺序粘贴下一条快捷键", "Paste Next in Queue Shortcut"),
                summary: L("顺序粘贴队列激活时，直接粘贴下一条并推进队列", "Paste the next queued item and advance when Paste Queue is active"),
                keywords: "paste queue fifo lifo next 顺序粘贴 队列 下一条"
            ),
            SettingsSearchEntry(
                id: "key.paste_plain_text",
                section: .shortcuts,
                groupTitle: L("全局 · 剪贴板", "Global · Clipboard"),
                title: L("粘贴为纯文本快捷键", "Paste as Plain Text Shortcut"),
                summary: L("将当前系统剪贴板文本去除样式后直接粘贴到前台应用", "Strip styling from the current clipboard text and paste directly"),
                keywords: "plain text unformatted strip paste 纯文本 无格式 去除格式 样式 粘贴"
            ),
            SettingsSearchEntry(
                id: "key.open_settings",
                section: .shortcuts,
                groupTitle: L("全局 · 待办、拼图与设置", "Global · Todos, Collage & Settings"),
                title: L("打开设置快捷键", "Open Settings Shortcut"),
                summary: L("在任何应用里打开设置窗口，再按一次收起", "Open the Settings window from any app; press again to close it"),
                keywords: "open settings preferences window 打开 设置 偏好设置 窗口",
                targetID: "open_settings_shortcut"
            ),
            SettingsSearchEntry(
                id: "key.in_panel",
                section: .shortcuts,
                groupTitle: L("高级设置", "Advanced"),
                title: L("面板内与截图工具栏单键快捷键", "In-Panel & Screenshot Toolbar Shortcuts"),
                summary: L("自定义贴图、收藏、长截图、OCR、翻译、录屏与取色器按键", "Customize Pin, Favorite, Save, Long Capture, OCR, Translate, Record, and Color Picker keys"),
                keywords: "toolbar single key pin favorite translate 单键 收藏 贴图 取色 长截图 翻译",
                expandAdvanced: true
            ),
            SettingsSearchEntry(
                id: "key.quick_actions",
                section: .shortcuts,
                groupTitle: L("高级设置", "Advanced"),
                title: L("快速操作规则（直接粘贴/贴图/下载第 1–5 项）", "Quick Action Rules (#1–#5 Paste / Pin / Download)"),
                summary: L("绑定全局快捷键直接处理指定分类的前 5 条记录", "Bind hotkeys to paste, pin, or download items #1–#5"),
                keywords: "quick action paste第1项 快速操作 直接粘贴 发送到设备 send to device",
                expandAdvanced: true,
                targetID: "quick_actions"
            ),

            // MARK: - Panels
            SettingsSearchEntry(
                id: "pan.style",
                section: .panels,
                groupTitle: L("历史面板", "History Panel"),
                title: L("面板形态与停靠位置", "Panel Style & Screen Edge"),
                summary: L("切换标准卡片栏、透明晾衣架或跟随光标，设置顶部/底部停靠", "Switch between Cards, Clothesline, or Cursor and top/bottom edge"),
                keywords: "general layout clothesline cards cursor 通用 面板布局 历史面板位置 晾衣架 卡片栏 跟随光标 顶部 底部",
                targetID: "history_panel_style"
            ),
            SettingsSearchEntry(
                id: "pan.softness",
                section: .panels,
                groupTitle: L("历史面板", "History Panel"),
                title: L("晾衣杆软硬度", "Clothesline Rail Softness"),
                summary: L("面板形态为晾衣架时，调节横杆下垂弧度与卡片倾斜", "With the Clothesline style, adjust rail sag and hanging card tilt"),
                keywords: "clothesline rail softness sag 外观 晾衣杆 软硬度 下垂 弧度",
                targetID: "history_panel_style"
            ),
            SettingsSearchEntry(
                id: "pan.history_tabs",
                section: .panels,
                groupTitle: L("历史面板标签栏", "History Panel Tabs"),
                title: L("历史面板标签栏排序与显隐", "History Tabs Order & Visibility"),
                summary: L("自定义全部、收藏、文本、链接、图片、待办、二维码 7 个标签顺序", "Reorder or hide the 7 shared tabs across History panels"),
                keywords: "tabs order hide 标签 分类 排序 隐藏 ⌘1",
                expandHistoryTabs: true,
                targetID: "history_tabs"
            ),
            SettingsSearchEntry(
                id: "pan.todo_mode",
                section: .panels,
                groupTitle: L("待办面板", "Todo Panel"),
                title: L("待办打开方式与停靠位置", "Open Todos In & Todo Panel Edge"),
                summary: L("在独立窗口或历史面板的待办标签中打开，独立窗口可停靠左侧或右侧", "Open Todos in a standalone window docked left/right, or as a History tab"),
                keywords: "todo tab window dock 待办 历史面板 打开方式 左侧 右侧",
                targetID: "open_todo_in_history"
            ),
            SettingsSearchEntry(
                id: "pan.autohide",
                section: .panels,
                groupTitle: L("通用行为", "Behavior"),
                title: L("点击外部自动隐藏", "Auto-Hide on Click Outside"),
                summary: L("点击面板以外的区域时自动收起", "Dismiss panels when clicking elsewhere"),
                keywords: "autohide dismiss 自动隐藏 点击外部 收起",
                targetID: "auto_hide_panels"
            ),

            // MARK: - History & Storage
            SettingsSearchEntry(
                id: "his.pause",
                section: .history,
                groupTitle: L("记录", "Capture"),
                title: L("暂停监听剪贴板", "Pause Clipboard Monitoring"),
                summary: L("临时停止记录新复制的文本与图片", "Temporarily stop capturing new clipboard items"),
                keywords: "pause monitor 暂停 监听 隐私",
                targetID: "pause_monitoring"
            ),
            SettingsSearchEntry(
                id: "his.keep_order_after_paste",
                section: .history,
                groupTitle: L("记录", "Capture"),
                title: L("粘贴后保持原位", "Keep Position After Paste"),
                summary: L("粘贴历史记录后不再把它移到首位，保持当前列表顺序", "Pasted history items stay in place instead of moving to the top"),
                keywords: "order position top paste move 顺序 原位 首位 置顶 粘贴 排序",
                targetID: "history_keep_order_on_paste"
            ),
            SettingsSearchEntry(
                id: "his.image_ocr_index",
                section: .history,
                groupTitle: L("记录", "Capture"),
                title: L("图片离线文字索引（OCR 搜索）", "Offline Image OCR Indexing"),
                summary: L("后台离线识别剪贴板图片中的文字，支持按图内文字搜索与复制", "Recognizes text in copied images offline for search and copying"),
                keywords: "ocr image search index 识图 图片搜索 离线 索引",
                targetID: "history_image_ocr_index"
            ),
            SettingsSearchEntry(
                id: "his.retention",
                section: .history,
                groupTitle: L("保留与容量", "Retention & Capacity"),
                title: L("历史保留时间与记录条数上限", "Retention Period & Max History Items"),
                summary: L("设置 7 天 / 30 天 / 90 天 / 永久保留及最大记录条数", "Keep items for 7d, 30d, 90d, Forever, or custom limits"),
                keywords: "retention days limit count 保留 天数 条数 容量 上限"
            ),
            SettingsSearchEntry(
                id: "his.clear",
                section: .history,
                groupTitle: L("清空", "Clear"),
                title: L("清空剪贴板历史记录", "Clear Clipboard History"),
                summary: L("一键清理普通历史记录，默认保留收藏与收藏夹", "Wipe clipboard history while optionally preserving favorites"),
                keywords: "clear wipe delete 清空 删除 清理历史"
            ),
            SettingsSearchEntry(
                id: "his.budgets",
                section: .history,
                groupTitle: L("高级设置", "Advanced"),
                title: L("图片磁盘总量与单条大小配额", "Image Disk Budget & Per-Item Caps"),
                summary: L("调整单条文本、单张图片像素与图片总磁盘空间预算", "Configure per-item text/image size caps and total disk budget"),
                keywords: "disk budget mib gib memory 磁盘 配额 内存 预算 图片大小",
                expandAdvanced: true,
                targetID: "history_disk_budget"
            ),

            // MARK: - Sync
            SettingsSearchEntry(
                id: "sync.enabled",
                section: .sync,
                groupTitle: L("同步", "Sync"),
                title: L("在电脑之间同步剪贴板", "Sync Clipboard Between Computers"),
                summary: L("一台电脑上复制，另一台马上能粘贴，支持 Mac 和 Windows", "Copy on one computer and paste on another, Mac or Windows"),
                keywords: "sync 同步 跨设备 多端 实时 剪贴板 局域网 lan wifi tailscale zerotier 端到端 加密 windows",
                targetID: "sync_enabled"
            ),
            SettingsSearchEntry(
                id: "sync.devices",
                section: .sync,
                groupTitle: L("我的设备", "My Devices"),
                title: L("添加、改名或移除设备，设置颜色", "Add, Rename, Color or Remove Devices"),
                summary: L("查看哪些设备在线，核对数字后添加新电脑", "See which devices are online and add new computers"),
                keywords: "device pair color 设备 配对 添加 移除 改名 颜色 ip 地址 连接",
                targetID: "sync_devices"
            ),
            SettingsSearchEntry(
                id: "sync.send",
                section: .sync,
                groupTitle: L("实时剪贴板", "Realtime Clipboard"),
                title: L("发送与接收剪贴板", "Send & Receive Clipboard"),
                summary: L("分别开关发送和接收", "Turn sending and receiving on or off separately"),
                keywords: "send receive 发送 接收 单向",
                targetID: "sync_send"
            ),
            SettingsSearchEntry(
                id: "sync.limit",
                section: .sync,
                groupTitle: L("实时剪贴板", "Realtime Clipboard"),
                title: L("自动接收的大小上限", "Receive Automatically Up To"),
                summary: L("更大的文件和图片会先询问", "You'll be asked before receiving anything larger"),
                keywords: "size limit 大文件 上限 大小 询问 下载 收到的文件",
                targetID: "sync_limit"
            ),
            SettingsSearchEntry(
                id: "sync.recovery",
                section: .sync,
                groupTitle: L("恢复码", "Recovery Code"),
                title: L("查看恢复码与退出同步", "Recovery Code & Leaving Sync"),
                summary: L("在新电脑上用恢复码直接加入", "Join from a new computer with the recovery code"),
                keywords: "recovery code leave 恢复码 密钥 退出",
                targetID: "sync_recovery"
            ),
            SettingsSearchEntry(
                id: "sync.network",
                section: .sync,
                groupTitle: L("支持的连接方式", "Supported Connections"),
                title: L("可以用哪些网络同步", "Networks You Can Sync Over"),
                summary: L("同一个局域网，或 Tailscale、ZeroTier 等组网工具", "The same local network, or Tailscale, ZeroTier and similar"),
                keywords: "network vpn wireguard 局域网 wifi tailscale zerotier 组网 异地 icloud 网盘 手机",
                targetID: "sync_network"
            ),
            SettingsSearchEntry(
                id: "sync.security",
                section: .sync,
                groupTitle: L("安全与隐私", "Security & Privacy"),
                title: L("同步的内容会经过哪里", "Where Synced Content Goes"),
                summary: L("电脑之间直接传送，端到端加密，不经过我们的服务器", "Directly between your computers, end-to-end encrypted"),
                keywords: "security privacy encryption server 安全 隐私 加密 服务器 中转 账号",
                targetID: "sync_security"
            ),

            // MARK: - Screenshot
            SettingsSearchEntry(
                id: "cap.after",
                section: .screenshot,
                groupTitle: L("截图流程", "Capture Action"),
                title: L("选区后默认动作与快速预设", "Post-Selection Action & Quick Presets"),
                summary: L("框选松手后进入标注，或直接复制、贴图、保存、识别文字", "Annotate, or immediately copy, pin, save, or OCR on release"),
                keywords: "screenshot preset direct copy pin ocr 直出 预设 框选后 截图动作"
            ),
            SettingsSearchEntry(
                id: "cap.style",
                section: .screenshot,
                groupTitle: L("输出样式", "Output Style"),
                title: L("截图圆角、背景框、窗口顶栏与翻译引擎", "Corner Radius, Backdrop, Window Chrome & Translation"),
                summary: L("设置截图圆角边距、美化背景衬底、窗口顶栏及 OCR 自定义翻译模型", "Configure corner rounding, backdrop framing, window chrome, and OCR translation engine"),
                keywords: "corner radius padding shadow backdrop chrome translate 圆角 间距 阴影 背景 渐变 窗口栏 顶栏 翻译 隐私打码"
            ),
            SettingsSearchEntry(
                id: "cap.pins",
                section: .screenshot,
                groupTitle: L("截图记忆", "Capture Memory"),
                title: L("记住最近截图与启动时恢复贴图", "Remember Recent Captures & Restore Pins on Launch"),
                summary: L("保留最近 5 次选区标注，重启应用后自动恢复桌面贴图", "Keep last 5 captures and restore floating pins after restart"),
                keywords: "restore pin launch recent 恢复贴图 重启 记住截图"
            ),
            SettingsSearchEntry(
                id: "cap.selection",
                section: .screenshot,
                groupTitle: L("选区与画面", "Selection & Image"),
                title: L("元素吸附延迟与穿透截取被遮挡窗口", "Element Snap Delay & Occluded Windows"),
                summary: L("调整窗口元素吸附响应，或直接截取被挡住的窗口", "Tune UI element snapping, or capture windows hidden behind others"),
                keywords: "snap occluded overlap xray behind window 吸附 穿透 遮挡 透视 下方窗口 叠放",
                expandAdvanced: true
            ),
            SettingsSearchEntry(
                id: "cap.hdr",
                section: .screenshot,
                groupTitle: L("选区与画面", "Selection & Image"),
                title: L("HDR 显示器色彩校准", "HDR Color Calibration"),
                summary: L("画面含 HDR 内容时压缩高光，避免截图过曝", "Compress highlights so HDR content is not blown out"),
                keywords: "hdr edr tone mapping 过曝 高光 色彩",
                expandAdvanced: true
            ),
            SettingsSearchEntry(
                id: "cap.annotations",
                section: .screenshot,
                groupTitle: L("标注习惯", "Annotations"),
                title: L("默认标注工具、编号重排与荧光笔/橡皮擦模式", "Default Tool, Renumbering & Highlighter/Eraser Modes"),
                summary: L("记住上次工具，设置荧光笔与橡皮擦的默认模式", "Remember the last tool and set highlighter and eraser defaults"),
                keywords: "annotation tool highlighter eraser number 标注 荧光笔 橡皮擦 编号",
                expandAdvanced: true
            ),

            // MARK: - Recording
            SettingsSearchEntry(
                id: "rec.params",
                section: .recording,
                groupTitle: L("录制参数", "Recording Parameters"),
                title: L("录屏格式（MP4 / GIF）、时长、画质与帧率", "Recording Format (MP4 / GIF), Duration, Quality & FPS"),
                summary: L("切换 MP4 或 GIF，支持 MP4 不限时长手动结束与文件体积估算", "Record MP4 or GIF with unlimited MP4 duration and quality presets"),
                keywords: "mp4 gif duration unlimited quality fps 60fps 录屏 时长 不限 画质 帧率"
            ),
            SettingsSearchEntry(
                id: "rec.output",
                section: .recording,
                groupTitle: L("保存", "Saving"),
                title: L("录屏保存位置与每次询问", "Recording Save Location & Ask Every Time"),
                summary: L("设置录屏文件目录，或在每次录完后选择位置", "Choose the recordings folder, or pick a location every time"),
                keywords: "movies folder path save ask 录屏目录 保存 目录 路径 每次询问",
                targetID: "recording_output"
            ),
            SettingsSearchEntry(
                id: "rec.audio",
                section: .recording,
                groupTitle: L("声音", "Audio"),
                title: L("录制系统声音与麦克风混音", "Record System Audio & Microphone"),
                summary: L("同步捕获电脑内部声音与麦克风语音讲解", "Capture computer audio and microphone narration together"),
                keywords: "system audio microphone mic 系统声音 内录 麦克风 录音"
            ),
            SettingsSearchEntry(
                id: "rec.zoom",
                section: .recording,
                groupTitle: L("自动运镜", "Auto Zoom"),
                title: L("MP4 自动运镜、推近幅度与灵敏度", "Auto Zoom, Zoom Depth & Sensitivity"),
                summary: L("根据鼠标点击位置自动平滑推近与拉远镜头", "Automatically zoom and pan smoothly toward mouse clicks"),
                keywords: "auto zoom camera 自动运镜 推近 镜头 灵敏度"
            ),

            SettingsSearchEntry(
                id: "rec.overlays",
                section: .recording,
                groupTitle: L("画面叠加", "Overlays"),
                title: L("倒计时、光标、点击效果与按键显示", "Countdown, Cursor, Click Effects & Keystroke HUD"),
                summary: L("设置录屏画面里的光标、点击特效与安全按键提示", "Configure countdown, cursor visibility, click effects, and key HUD"),
                keywords: "cursor click keystroke hud 倒计时 光标 点击波纹 按键显示"
            ),
            SettingsSearchEntry(
                id: "agents.outbound",
                section: .agents,
                groupTitle: L("AI 与本地大模型", "AI & Model Services"),
                title: L("默认 AI 引擎、外发应用与本地大模型服务", "Default AI Engine, Outbound Apps & Local Model Services"),
                summary: L("配置本机 CLI、发送到 AI 应用、Ollama / LM Studio 本地模型与兼容 API", "Configure local CLIs, Send to AI apps, local Ollama / LM Studio, and compatible APIs"),
                keywords: "ai agent claude chatgpt ollama lm studio openai anthropic mcp cli token 大模型端点 模型端点 本地大模型"
            ),
            SettingsSearchEntry(
                id: "agents.cli",
                section: .agents,
                groupTitle: L("高级设置", "Advanced"),
                title: L("自定义 Agent、本机 pasteplus CLI 与 MCP 服务", "Custom Agents, Local pasteplus CLI & MCP Service"),
                summary: L("添加自定义应用目标、开启 CLI/MCP 接口、安装命令行工具与管理已授权调用方", "Add custom agent targets, enable local CLI/MCP service, install CLI, or revoke authorized callers"),
                keywords: "cli mcp socket skill pasteplus command authorize custom agent 自定义",
                expandAdvanced: true
            ),

            // MARK: - System
            SettingsSearchEntry(
                id: "sys.permissions",
                section: .permissions,
                groupTitle: L("权限", "Permissions"),
                title: L("辅助功能与屏幕录制权限检查", "Accessibility & Screen Recording Permissions"),
                summary: L("查看系统授权状态，一键打开系统设置完成授权", "Verify macOS permissions for auto-paste, screenshots, and recording"),
                keywords: "permission accessibility screen recording 权限 辅助功能 屏幕录制 自动粘贴"
            ),
            SettingsSearchEntry(
                id: "sup.updates",
                section: .support,
                groupTitle: L("版本与更新", "Version & Updates"),
                title: L("软件更新、自动安装与测试版（Beta）", "Software Update, Auto-Install & Beta"),
                summary: L("检查新版本、开启自动检查与自动安装，或接收测试版", "Check now, enable automatic checks and installs, or receive beta builds"),
                keywords: "update sparkle check beta prerelease auto install 通用 检查更新 更新 升级 版本 测试版 抢先体验 自动安装",
                targetID: "software_update"
            ),
            SettingsSearchEntry(
                id: "sup.feedback",
                section: .support,
                groupTitle: L("帮助与反馈", "Help & Feedback"),
                title: L("发送反馈、使用指南与诊断日志", "Feedback, User Guide & Diagnostic Logs"),
                summary: L("联系开发者、查看指南与更新日志，或导出不含剪贴板内容的日志", "Contact the developer, read the guide and changelog, or export privacy-safe logs"),
                keywords: "log debug feedback email help guide changelog 日志 诊断 反馈 报错 帮助 指南 更新日志"
            )
        ]
    }

    static func search(_ rawQuery: String) -> [SettingsSearchEntry] {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return [] }
        let tokens = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return [] }
        return indexedEntries()
            .filter { indexed in tokens.allSatisfy { indexed.haystack.contains($0) } }
            .map(\.entry)
    }
}

struct SettingsSearchResultsView: View {
    let query: String
    let results: [SettingsSearchEntry]
    let onSelect: (SettingsSearchEntry) -> Void
    let onClear: () -> Void

    @ObservedObject private var themeController = PanelThemeController.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let _ = themeController.revision
        VStack(alignment: .leading, spacing: 14) {
            if results.isEmpty {
                VStack(spacing: 10) {
                    AppIcon(
                        systemName: "magnifyingglass",
                        size: .lg,
                        style: .badge(PanelDesign.accent)
                    )
                    Text(L("未找到与「\(query)」匹配的设置项", "No settings matching \"\(query)\""))
                        .font(PanelDesign.sectionTitleFont)
                        .foregroundStyle(PanelDesign.textPrimary)
                    Text(L("试试搜索“毛玻璃”“透明度”“HEIC”“穿透”“自动运镜”或“OCR”", "Try searching for \"opacity\", \"backdrop\", \"HEIC\", \"OCR\", or \"zoom\""))
                        .font(PanelDesign.captionFont)
                        .foregroundStyle(PanelDesign.textMuted)
                        .multilineTextAlignment(.center)
                    Button(L("清除搜索", "Clear Search"), action: onClear)
                        .buttonStyle(CapsuleActionButtonStyle())
                        .padding(.top, 2)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
                .padding(.horizontal, 20)
                .background(
                    NativeLiquidGlass.innerSurfaceFill(
                        for: PanelDesign.settingsGroup,
                        reduceTransparency: reduceTransparency
                    )
                )
                .clipShape(PanelChromeShape(role: .card))
                .overlay(
                    PanelChromeBorder(
                        role: .card,
                        color: PanelDesign.borderSubtle,
                        calibrationColor: PanelDesign.accent
                    )
                )
            } else {
                SettingsGroup {
                    ForEach(Array(results.enumerated()), id: \.element.id) { index, item in
                        if index > 0 {
                            SettingsDivider()
                        }
                        SettingsSearchResultRow(item: item) {
                            onSelect(item)
                        }
                    }
                }
            }
        }
    }
}

private struct SettingsSearchResultRow: View {
    let item: SettingsSearchEntry
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 12) {
                Image(appSymbol: item.section.systemImage, pointSize: 13)
                    .foregroundStyle(PanelDesign.accent)
                    .frame(width: 24, height: 24)
                    .background(PanelDesign.accent.opacity(0.12))
                    .clipShape(PanelChromeShape(role: .control, corner: 6))

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(item.title)
                            .font(PanelDesign.bodyFont.weight(.medium))
                            .foregroundStyle(PanelDesign.textPrimary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(item.section.title) › \(item.groupTitle)")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(PanelDesign.textMuted)
                            .lineLimit(1)
                    }

                    Text(item.summary)
                        .font(PanelDesign.captionFont)
                        .foregroundStyle(PanelDesign.textMuted)
                        .lineLimit(1)
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(isHovering ? PanelDesign.accent : PanelDesign.textDim)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(isHovering ? PanelDesign.bgHover.opacity(0.65) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : PanelDesign.quickAnimation) {
                isHovering = hovering
            }
        }
    }
}
