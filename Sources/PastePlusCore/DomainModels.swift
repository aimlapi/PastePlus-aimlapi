import Foundation

public enum ClipboardKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case text
    case link
    case image
    /// Files or folders copied in Finder. Only absolute paths are stored (`text`, one per line).
    case file

    public var id: String { rawValue }
}

public enum TodoPriority: String, Codable, CaseIterable, Identifiable, Sendable {
    case low
    case normal
    case high

    public var id: String { rawValue }
}

public enum TodoListFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case today
    case incomplete
    case completed

    public var id: String { rawValue }
}

public enum TodoDueState: Equatable, Sendable {
    case none
    case overdue
    case today
    case future
}

public enum ClipboardPayload: Equatable, Sendable {
    case text(String, hasRichText: Bool = false)
    case image(data: Data, fileExtension: String, pasteboardData: Data? = nil)
    case files([String])
}

/// 一份内容是在哪里复制的。
public struct ClipboardSource: Equatable, Sendable {
    /// 从其他设备同步过来的，是在哪台设备上复制的。
    public struct Device: Codable, Equatable, Sendable {
        public var id: String
        /// 收到内容时那台设备的名字。它以后改了名、或者被移除了，也还认得出来。
        public var name: String

        public init(id: String, name: String) {
            self.id = id
            self.name = name
        }
    }

    public var applicationName: String?
    public var applicationBundleIdentifier: String?
    /// 在本机复制的是 nil。
    public var device: Device?

    public init(applicationName: String? = nil, applicationBundleIdentifier: String? = nil, device: Device? = nil) {
        self.applicationName = applicationName
        self.applicationBundleIdentifier = applicationBundleIdentifier
        self.device = device
    }

    /// 「设备名 · 应用名」，用在说明文字和搜索里。
    public var label: String { [device?.name, applicationName].compactMap(\.self).joined(separator: " · ") }
}

public struct ClipboardRecord: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var kind: ClipboardKind
    public var preview: String
    public var text: String?
    public var urlString: String?
    public var imagePath: String?
    public var sourceApplicationName: String?
    public var sourceApplicationBundleIdentifier: String?
    public var sourceDevice: ClipboardSource.Device?
    public var contentHash: String
    public var createdAt: Date
    public var lastUsedAt: Date?
    /// 收藏时间独立于最近使用时间，空值表示未收藏。
    public var favoritedAt: Date?
    /// 图片记录的后台离线 OCR 文本（独立于 `text`，不计入文本容量预算）。
    public var ocrText: String?
    /// 最近一次尝试图片 OCR 索引的时间（空值表示尚未建立索引；非空且 `ocrText` 为空表示已扫描无文字）。
    public var ocrIndexedAt: Date?
    /// 复制时系统剪贴板是否同时包含富文本格式（HTML / RTF / RTFD / WebArchive）。
    public var hasRichText: Bool

    public var isFavorite: Bool { favoritedAt != nil }

    public var source: ClipboardSource {
        get {
            ClipboardSource(
                applicationName: sourceApplicationName, applicationBundleIdentifier: sourceApplicationBundleIdentifier, device: sourceDevice
            )
        }
        set {
            sourceApplicationName = newValue.applicationName
            sourceApplicationBundleIdentifier = newValue.applicationBundleIdentifier
            sourceDevice = newValue.device
        }
    }

    public init(
        id: UUID = UUID(),
        kind: ClipboardKind,
        preview: String,
        text: String? = nil,
        urlString: String? = nil,
        imagePath: String? = nil,
        sourceApplicationName: String? = nil,
        sourceApplicationBundleIdentifier: String? = nil,
        sourceDevice: ClipboardSource.Device? = nil,
        contentHash: String,
        createdAt: Date,
        lastUsedAt: Date? = nil,
        favoritedAt: Date? = nil,
        ocrText: String? = nil,
        ocrIndexedAt: Date? = nil,
        hasRichText: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.preview = preview
        self.text = text
        self.urlString = urlString
        self.imagePath = imagePath
        self.sourceApplicationName = sourceApplicationName
        self.sourceApplicationBundleIdentifier = sourceApplicationBundleIdentifier
        self.sourceDevice = sourceDevice
        self.contentHash = contentHash
        self.createdAt = createdAt
        self.lastUsedAt = lastUsedAt
        self.favoritedAt = favoritedAt
        self.ocrText = ocrText
        self.ocrIndexedAt = ocrIndexedAt
        self.hasRichText = hasRichText
    }

    public static func fixture(
        id: UUID = UUID(),
        kind: ClipboardKind,
        preview: String,
        text: String? = nil,
        urlString: String? = nil,
        imagePath: String? = nil,
        sourceApplicationName: String? = nil,
        sourceApplicationBundleIdentifier: String? = nil,
        sourceDevice: ClipboardSource.Device? = nil,
        contentHash: String? = nil,
        createdAt: Date,
        lastUsedAt: Date? = nil,
        favoritedAt: Date? = nil,
        ocrText: String? = nil,
        ocrIndexedAt: Date? = nil,
        hasRichText: Bool = false
    ) -> ClipboardRecord {
        ClipboardRecord(
            id: id,
            kind: kind,
            preview: preview,
            text: text,
            urlString: urlString,
            imagePath: imagePath,
            sourceApplicationName: sourceApplicationName,
            sourceApplicationBundleIdentifier: sourceApplicationBundleIdentifier,
            sourceDevice: sourceDevice,
            contentHash: contentHash ?? "\(kind.rawValue):\(preview):\(text ?? ""):\(urlString ?? ""):\(imagePath ?? "")",
            createdAt: createdAt,
            lastUsedAt: lastUsedAt,
            favoritedAt: favoritedAt,
            ocrText: ocrText,
            ocrIndexedAt: ocrIndexedAt,
            hasRichText: hasRichText
        )
    }
}

public struct TodoItem: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var detail: String
    public var isCompleted: Bool
    public var categoryPath: String
    public var externalLinkString: String?
    public var priority: TodoPriority
    public var dueDate: Date?
    public var sourceRecordID: UUID?
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        detail: String = "",
        isCompleted: Bool = false,
        categoryPath: String,
        externalLinkString: String? = nil,
        priority: TodoPriority = .normal,
        dueDate: Date? = nil,
        sourceRecordID: UUID? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.isCompleted = isCompleted
        self.categoryPath = categoryPath
        self.externalLinkString = externalLinkString
        self.priority = priority
        self.dueDate = dueDate
        self.sourceRecordID = sourceRecordID
        self.createdAt = createdAt
    }

    @discardableResult
    public mutating func rename(to title: String) -> Bool {
        let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedTitle.isEmpty else {
            return false
        }
        self.title = normalizedTitle
        return true
    }

    public func dueState(now: Date = Date(), calendar: Calendar = .current) -> TodoDueState {
        guard let dueDate else {
            return .none
        }
        if calendar.isDate(dueDate, inSameDayAs: now) {
            return .today
        }
        return dueDate < calendar.startOfDay(for: now) ? .overdue : .future
    }
}

public enum TodoListPresentation {
    public static func items(
        _ items: [TodoItem],
        filter: TodoListFilter,
        categoryPath: String? = nil,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [TodoItem] {
        items
            .filter { item in
                guard categoryPath == nil || item.categoryPath == categoryPath else {
                    return false
                }
                switch filter {
                case .all:
                    return true
                case .today:
                    return item.dueDate.map { calendar.isDate($0, inSameDayAs: now) } == true
                case .incomplete:
                    return !item.isCompleted
                case .completed:
                    return item.isCompleted
                }
            }
            .stableSorted { lhs, rhs in
                if lhs.isCompleted != rhs.isCompleted {
                    return !lhs.isCompleted
                }
                switch (lhs.dueDate, rhs.dueDate) {
                case let (left?, right?) where left != right:
                    return left < right
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                default:
                    return lhs.createdAt > rhs.createdAt
                }
            }
    }
}

public struct QRCodeRecord: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var content: String
    public var imagePath: String
    public var sourceRecordID: UUID?
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        content: String,
        imagePath: String,
        sourceRecordID: UUID? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.content = content
        self.imagePath = imagePath
        self.sourceRecordID = sourceRecordID
        self.createdAt = createdAt
    }
}

public enum AppAppearance: String, Codable, Equatable, Sendable, CaseIterable {
    case dark
    case light
}

/// 第一层：主题形态（几何、边框、质感、字体、动效与晾衣架结构）。
public enum ThemeStyle: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
    case standard
    case glass
    case cyberpunk
    case pixel
    case brutalism

    public init?(rawValueOrAlias: String) {
        switch rawValueOrAlias {
        case "blueprint":
            self = .cyberpunk
        default:
            self.init(rawValue: rawValueOrAlias)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let value = Self(rawValueOrAlias: raw) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unknown ThemeStyle: \(raw)"
            )
        }
        self = value
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var availablePalettes: [ThemePaletteID] {
        switch self {
        case .standard: [.ink, .paper, .sakura]
        case .glass: [.glassLight, .glassDark]
        case .cyberpunk: [.cyberNight]
        case .pixel: [.pixelNight]
        case .brutalism: [.brutalDark, .brutalLight]
        }
    }

    public var defaultPalette: ThemePaletteID {
        switch self {
        case .standard: .ink
        case .glass: .glassLight
        case .cyberpunk: .cyberNight
        case .pixel: .pixelNight
        case .brutalism: .brutalDark
        }
    }

    public var defaultSelection: ThemeColorSelection {
        .palette(defaultPalette)
    }

    public var systemPalettes: (light: ThemePaletteID, dark: ThemePaletteID)? {
        switch self {
        case .standard: (.paper, .ink)
        case .glass: (.glassLight, .glassDark)
        case .brutalism: (.brutalLight, .brutalDark)
        case .cyberpunk, .pixel: nil
        }
    }

    public var supportsSystemAppearance: Bool {
        systemPalettes != nil
    }

    public var supportsTranslucency: Bool {
        true
    }

    public func normalizedSelection(_ selection: ThemeColorSelection?) -> ThemeColorSelection {
        switch selection {
        case .system:
            supportsSystemAppearance ? .system : defaultSelection
        case .palette(let id):
            availablePalettes.contains(id) ? .palette(id) : defaultSelection
        case nil:
            defaultSelection
        }
    }

    public func resolvedPalette(
        for selection: ThemeColorSelection?,
        systemAppearance: AppAppearance
    ) -> ThemePaletteID {
        switch normalizedSelection(selection) {
        case .system:
            if let pair = systemPalettes {
                return systemAppearance == .dark ? pair.dark : pair.light
            }
            return defaultPalette
        case .palette(let id):
            return id
        }
    }
}

/// 第二层：归属于某个主题形态的配色方案标识。
public enum ThemePaletteID: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
    case ink
    case paper
    case sakura
    case glassLight
    case glassDark
    case cyberNight
    case pixelNight
    case brutalDark
    case brutalLight

    public var style: ThemeStyle {
        switch self {
        case .ink, .paper, .sakura: .standard
        case .glassLight, .glassDark: .glass
        case .cyberNight: .cyberpunk
        case .pixelNight: .pixel
        case .brutalDark, .brutalLight: .brutalism
        }
    }

    public var appearance: AppAppearance {
        switch self {
        case .ink, .glassDark, .cyberNight, .pixelNight, .brutalDark:
            .dark
        case .paper, .sakura, .glassLight, .brutalLight:
            .light
        }
    }
}

/// 单个主题形态下的配色选择：跟随系统或指定配色。
public enum ThemeColorSelection: Codable, Equatable, Hashable, Sendable {
    case system
    case palette(ThemePaletteID)

    public var rawValue: String {
        switch self {
        case .system: "system"
        case .palette(let id): id.rawValue
        }
    }

    public init?(rawValue: String) {
        if rawValue == "system" {
            self = .system
            return
        }
        guard let id = ThemePaletteID(rawValue: rawValue) else {
            return nil
        }
        self = .palette(id)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let value = Self(rawValue: raw) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unknown ThemeColorSelection: \(raw)"
            )
        }
        self = value
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// Legacy flat theme identifier kept for settings compatibility and rollback.
/// New code should prefer `ThemeStyle` + `ThemeColorSelection` / `ThemePaletteID`.
public enum AppTheme: String, Codable, Equatable, Sendable, CaseIterable {
    case ink
    case paper
    case sakura
    case blueprint
    case glass
    case pixel
    case brutalism

    public var appearance: AppAppearance {
        switch self {
        case .ink, .blueprint, .pixel, .brutalism: .dark
        case .paper, .sakura, .glass: .light
        }
    }

    public var themeComponents: (style: ThemeStyle, selection: ThemeColorSelection) {
        switch self {
        case .ink: (.standard, .palette(.ink))
        case .paper: (.standard, .palette(.paper))
        case .sakura: (.standard, .palette(.sakura))
        case .blueprint: (.cyberpunk, .palette(.cyberNight))
        case .glass: (.glass, .palette(.glassLight))
        case .pixel: (.pixel, .palette(.pixelNight))
        case .brutalism: (.brutalism, .palette(.brutalDark))
        }
    }

    public static func legacyApproximation(style: ThemeStyle, palette: ThemePaletteID) -> AppTheme {
        switch style {
        case .standard:
            switch palette {
            case .paper: .paper
            case .sakura: .sakura
            default: .ink
            }
        case .glass: .glass
        case .cyberpunk: .blueprint
        case .pixel: .pixel
        case .brutalism: .brutalism
        }
    }

    public init(legacyAppearance: AppAppearance) {
        switch legacyAppearance {
        case .dark: self = .ink
        case .light: self = .paper
        }
    }
}

public struct AppSettings: Equatable, Sendable {
    public var historyLimits: ClipboardHistoryLimits
    public var isMonitoringPaused: Bool
    public var autoHidePanels: Bool
    /// 在菜单栏（状态栏）显示 PastePlus 图标；设置了「打开设置」快捷键才能关闭，见 `normalizeMenuBarIcon()`。
    public var showMenuBarIcon: Bool = true
    /// Compatibility accessors retained for existing UI integrations.
    public var retentionDays: Int {
        get { historyLimits.retentionDays }
        set { historyLimits.retentionDays = newValue }
    }

    public var maxImageBytes: Int {
        get { Int(min(historyLimits.maximumImageBytes, Int64(Int.max))) }
        set { historyLimits.maximumImageBytes = Int64(max(0, newValue)) }
    }
    public var historyHotKey: HotKey
    /// 全局快速操作的唯一运行配置。
    public var quickActions: [QuickActionBinding]
    /// 历史面板内切换当前记录的收藏状态。
    public var favoriteHotKey: HotKey
    public var todoHotKey: HotKey
    public var collageHotKey: HotKey
    public var screenshotHotKey: HotKey
    /// Global: start region screenshot and open OCR immediately after choosing a region.
    public var ocrScreenshotHotKey: HotKey
    /// Global: start region screenshot and immediately recognize + translate text after choosing a region.
    public var translateScreenshotHotKey: HotKey
    /// Global: start region screenshot and open region recording immediately after choosing a region.
    public var recordScreenshotHotKey: HotKey
    /// Contextual: pin selection (screenshot annotate / history panel). Not a global Carbon hotkey.
    public var pinHotKey: HotKey
    /// Contextual: copy screenshot during annotate. Not a global Carbon hotkey (would steal system copy).
    public var copyHotKey: HotKey
    /// Contextual: save screenshot during annotate (default `⌘S`). Not a global Carbon hotkey.
    public var screenshotSaveHotKey: HotKey
    /// Contextual: start scrolling long capture during annotate (default `S`). Not a global Carbon hotkey.
    public var screenshotLongCaptureHotKey: HotKey
    /// Contextual: toggle OCR panel during annotate (default `O`). Not a global Carbon hotkey.
    public var screenshotOCRHotKey: HotKey
    /// Contextual: recognize and translate selection text during annotate (default `T`). Not a global Carbon hotkey.
    public var screenshotTranslateHotKey: HotKey
    /// Contextual: open region recording popover during annotate (default `R`). Not a global Carbon hotkey.
    public var screenshotRecordHotKey: HotKey
    /// Contextual: toggle color picker during annotate (default `C`). Not a global Carbon hotkey.
    public var screenshotColorPickerHotKey: HotKey
    /// Contextual: restore older remembered crop while selecting (default `,`).
    public var previousScreenshotRegionHotKey: HotKey
    /// Contextual: restore newer remembered crop while selecting (default `.`).
    public var nextScreenshotRegionHotKey: HotKey
    /// Last 5 screenshot regions, with optional frozen-screen snapshots (newest first).
    public var recentScreenshotRegions: ScreenshotRegionMemory
    /// Persist the frozen full-screen image and committed annotations for recent screenshot regions.
    public var rememberScreenshotScreen: Bool
    /// Last eyedropper display format (`#hex` / `rgb(...)` / components).
    public var pickedColorFormat: PickedColorFormat
    /// Favorite collage template IDs; order is display priority (most recent star first).
    public var favoriteCollageTemplateIDs: [String]
    /// Last used collage style (spacing, corners, border, background, …).
    public var collageStyle: CollageStyle
    /// Last used export resolution scale.
    public var collageExportScale: CollageExportScale
    /// Last selected collage template id.
    public var lastCollageTemplateID: String
    /// Corner radius / shadow applied when copying or exporting screenshots.
    public var screenshotStyle: ScreenshotStyle
    /// 快速截图预设列表（绑定独立快捷键，选区后直接复制/贴图/保存/OCR）。
    public var screenshotQuickPresets: [ScreenshotQuickPreset]
    /// 应用启动时自动恢复上次未关闭的屏幕贴图。
    public var restorePinsOnLaunch: Bool
    /// 全局切换全部贴图鼠标穿透状态的快捷键（默认 ⇧⌥⌘P）。
    public var pinClickThroughToggleHotKey: HotKey
    /// Default directory for exported images and downloads (empty = system Downloads).
    public var exportDirectoryPath: String
    /// Preferred file format for saved/downloaded images (does not affect clipboard writes).
    public var imageExportFormat: ImageExportFormat
    /// Default directory for exported Markdown collection folders (empty = system Downloads).
    public var markdownExportDirectoryPath: String
    /// Region recording defaults (duration, fps, overlays).
    public var screenRecordSettings: ScreenRecordSettings
    /// 主题形态（第一层）。
    public var themeStyle: ThemeStyle
    /// 每个形态记住的配色选择（第二层）。
    public var themePalettes: [ThemeStyle: ThemeColorSelection] = [:]
    /// 兼容旧配置：半透明主题形态的表面实度（0 = 主题原样，1 = 完全不透明）。
    public var themeStyleSurfaceSolidity: [ThemeStyle: Double] = [:]
    /// 每个主题形态的表面不透明度（0.50–1.0；未设置时跟随形态默认，流光玻璃默认 0.78，其余默认 1.0）。
    public var themeStyleSurfaceOpacity: [ThemeStyle: Double] = [:]
    /// macOS 26+ 下流光玻璃是否优先使用系统原生 Liquid Glass 材质（默认开启；关闭切回经典自绘流光）。
    public var prefersNativeLiquidGlass: Bool = true
    /// 晾衣架横杆软硬度覆盖值（nil = 跟随当前主题形态默认；0 = 刚性直杆，1 = 最软挂绳）。
    public var clotheslineRailSoftness: Double? = nil
    /// 界面语言（默认跟随系统，可手动切换中英文）。
    public var language: AppLanguage
    /// 历史面板的呈现形态（标准卡片栏 / 晾衣架）。
    public var historyPanelStyle: HistoryPanelStyle
    /// 历史面板贴靠的屏幕边缘（底部 / 顶部）。
    public var historyPanelPlacement: HistoryPanelPlacement
    /// 待办面板贴靠的屏幕边缘（右侧 / 左侧）。
    public var todoPanelPlacement: TodoPanelPlacement
    /// 历史面板自定义背景图配置（晾衣架取景窗 / 标准卡片栏底图）。
    public var panelBackdrop: PanelBackdropSettings = .default
    /// 操作音效反馈配置（默认关闭）。
    public var soundFeedback: SoundFeedbackSettings = .default
    /// 跨设备同步的开关。
    public var sync: SyncSettings = .default
    /// 历史面板自定义标签页顺序与显隐配置。
    public var historyTabs: HistoryTabSettings = .default
    /// 粘贴历史记录后保持列表原位（默认关闭：粘贴后仍把该记录移到首位）。
    public var keepHistoryOrderAfterPaste: Bool = false
    /// 待办快捷键是否在历史面板内直接打开待办标签页（仅当待办标签页可见时生效）。
    public var openTodoInHistoryPanel: Bool = false
    /// 上一次打开历史面板时所在的标签页。
    public var lastHistoryTab: HistoryFilter? = nil
    /// 跨端同步的设置引导状态（新手卡、版本微横幅、角标已读）。
    public var settingsGuidance: SettingsGuidance = SettingsGuidance()
    /// 剪贴板图片后台离线 OCR 索引开关（默认关闭：开启后才在后台识别并保存图中文字）。
    public var indexClipboardImagesWithOCR: Bool = false
    /// 顺序粘贴队列粘贴下一条的全局快捷键（默认未分配）。
    public var pasteQueueNextHotKey: HotKey = .unset
    /// 将当前剪贴板去除格式后直接粘贴为纯文本的全局快捷键（默认未分配）。
    public var pastePlainTextHotKey: HotKey = .unset
    /// 打开设置窗口的全局快捷键（默认未分配）。
    public var openSettingsHotKey: HotKey = .unset
    /// 自定义 AI Agent 注册条目（可扩展桌面端 AI 或 CLI 工具）。
    public var customAgentDescriptors: [AgentDescriptor] = []
    /// 默认外发目标 AI Agent ID（对应 AgentRegistry 条目 ID）。
    public var preferredOutboundAgentID: String = "claude-desktop"
    /// 发送截图/图片给 AI 时长边像素上限（范围 640...4096）。
    public var agentImageMaxPixelEdge: Int = 1600
    /// 是否启用生产级 `pasteplus` CLI / MCP 入站服务。
    public var enableAgentCLI: Bool = false
    /// 用户配置的 AI 模型端点列表（API Key 独立保存在系统凭据库）。
    public var agentEndpoints: [ModelEndpointConfiguration] = []
    /// 当前启用的 AI 模型端点 ID（空字符串表示尚未选定或自动回退本地端/首项）。
    public var activeAgentProviderID: String = ""
    /// 各本机 CLI 的默认模型与思考强度（未配置的 CLI 使用 CLI 自身默认模型与低思考强度）。
    public var localAgentCLIPreferences: [LocalAgentCLIPreference] = []
    /// 向模型发送截图辅助任务时是否附带当前画面图像。
    public var sendImageToAgent: Bool = true
    /// 用户是否已确认过首次使用远程模型端点时的隐私提示。
    public var hasAcceptedRemoteAgentPrivacyNotice: Bool = false
    /// 截图翻译引擎 ID：空字符串表示使用 macOS 系统翻译，否则匹配 `agentEndpoints` 中的端点 ID。
    public var screenshotTranslationProviderID: String = ""

    /// 当前主题形态下的配色选择。
    public var themeColorSelection: ThemeColorSelection {
        get { themeStyle.normalizedSelection(themePalettes[themeStyle]) }
        set { themePalettes[themeStyle] = themeStyle.normalizedSelection(newValue) }
    }

    /// 指定形态下记住的配色选择。
    public func colorSelection(for style: ThemeStyle) -> ThemeColorSelection {
        style.normalizedSelection(themePalettes[style])
    }

    /// 解析当前生效的配色方案 ID。
    public func resolvedThemePalette(systemAppearance: AppAppearance = .dark) -> ThemePaletteID {
        themeStyle.resolvedPalette(for: themePalettes[themeStyle], systemAppearance: systemAppearance)
    }

    /// 兼容旧接口：映射到最接近的一维 `AppTheme`。
    public var theme: AppTheme {
        get {
            AppTheme.legacyApproximation(
                style: themeStyle,
                palette: resolvedThemePalette(systemAppearance: .dark)
            )
        }
        set {
            let components = newValue.themeComponents
            themeStyle = components.style
            themePalettes[components.style] = components.selection
        }
    }

    /// 兼容旧接口：按 `AppTheme` 读写表面不透明度。
    public var themeSurfaceSolidity: [AppTheme: Double] {
        get {
            var mapped: [AppTheme: Double] = [:]
            for (style, value) in themeStyleSurfaceSolidity {
                let palette = style.resolvedPalette(for: themePalettes[style], systemAppearance: .dark)
                mapped[AppTheme.legacyApproximation(style: style, palette: palette)] = ThemeSurfaceOpacity.clamped(value)
            }
            return mapped
        }
        set {
            var updated: [ThemeStyle: Double] = [:]
            for (legacyTheme, value) in newValue {
                updated[legacyTheme.themeComponents.style] = ThemeSurfaceOpacity.clamped(value)
            }
            themeStyleSurfaceSolidity = updated
        }
    }

    /// 兼容旧接口：当前主题形态的表面不透明度增量（0 = 主题原样，1 = 完全不透明）。
    public var surfaceSolidity: Double {
        get { ThemeSurfaceOpacity.clamped(themeStyleSurfaceSolidity[themeStyle] ?? 0) }
        set {
            let clamped = ThemeSurfaceOpacity.clamped(newValue)
            themeStyleSurfaceSolidity[themeStyle] = clamped
            if themeStyle == .glass {
                let mapped = ThemeSurfaceOpacity.opacityFromLegacySolidity(clamped, for: .glass)
                if abs(mapped - ThemeSurfaceOpacity.defaultOpacity(for: .glass)) < 0.001 {
                    themeStyleSurfaceOpacity.removeValue(forKey: .glass)
                } else {
                    themeStyleSurfaceOpacity[.glass] = mapped
                }
            }
        }
    }

    /// 当前主题形态的表面不透明度（原生液态玻璃支持 0%–100%，其余形态 50%–100%）。
    public var surfaceOpacity: Double {
        get {
            let allowsNativeRange = themeStyle == .glass && prefersNativeLiquidGlass
            if let override = themeStyleSurfaceOpacity[themeStyle] {
                return ThemeSurfaceOpacity.clampedOpacity(
                    override,
                    for: themeStyle,
                    allowsNativeLiquidGlass: allowsNativeRange
                )
            }
            return ThemeSurfaceOpacity.defaultOpacity(for: themeStyle)
        }
        set {
            let allowsNativeRange = themeStyle == .glass && prefersNativeLiquidGlass
            let clamped = ThemeSurfaceOpacity.clampedOpacity(
                newValue,
                for: themeStyle,
                allowsNativeLiquidGlass: allowsNativeRange
            )
            if abs(clamped - ThemeSurfaceOpacity.defaultOpacity(for: themeStyle)) < 0.001 {
                themeStyleSurfaceOpacity.removeValue(forKey: themeStyle)
            } else {
                themeStyleSurfaceOpacity[themeStyle] = clamped
            }
            if themeStyle == .glass {
                let legacy = ThemeSurfaceOpacity.legacySolidity(fromOpacity: clamped, for: .glass)
                if legacy > 0.001 {
                    themeStyleSurfaceSolidity[.glass] = legacy
                } else {
                    themeStyleSurfaceSolidity.removeValue(forKey: .glass)
                }
            }
        }
    }

    /// 当前主题形态是否自定义了非默认的表面不透明度。
    public var isCustomSurfaceOpacity: Bool {
        themeStyleSurfaceOpacity[themeStyle] != nil
    }

    /// 按当前运行系统是否支持原生液态玻璃解析实际生效的表面不透明度：
    /// 在 macOS 14/15（`supportsNativeLiquidGlass == false`）下自动把旧/同步的低透明值夹紧回 ≥50%。
    public func effectiveSurfaceOpacity(supportsNativeLiquidGlass: Bool) -> Double {
        let allowsNativeRange = supportsNativeLiquidGlass && themeStyle == .glass && prefersNativeLiquidGlass
        if let override = themeStyleSurfaceOpacity[themeStyle] {
            return ThemeSurfaceOpacity.clampedOpacity(
                override,
                for: themeStyle,
                allowsNativeLiquidGlass: allowsNativeRange
            )
        }
        return ThemeSurfaceOpacity.defaultOpacity(for: themeStyle)
    }

    /// 当前生效的晾衣架横杆软硬度（0 = 刚性，1 = 最软）。
    public var effectiveClotheslineRailSoftness: Double {
        if let override = clotheslineRailSoftness {
            return ClotheslineRailSoftness.clamped(override)
        }
        return ClotheslineRailSoftness.defaultSoftness(for: themeStyle)
    }

    /// Source-compatible bridge for integrations that still set a binary appearance.
    public var appearance: AppAppearance {
        get { resolvedThemePalette(systemAppearance: .dark).appearance }
        set { theme = AppTheme(legacyAppearance: newValue) }
    }

    public init(
        retentionDays: Int = 30,
        isMonitoringPaused: Bool = false,
        autoHidePanels: Bool = true,
        showMenuBarIcon: Bool = true,
        maxImageBytes: Int = 10 * 1024 * 1024,
        historyLimits: ClipboardHistoryLimits? = nil,
        historyHotKey: HotKey = .historyDefault,
        quickActions: [QuickActionBinding] = QuickActionBinding.defaults,
        favoriteHotKey: HotKey = .favoriteDefault,
        todoHotKey: HotKey = .todoDefault,
        collageHotKey: HotKey = .collageDefault,
        screenshotHotKey: HotKey = .screenshotDefault,
        ocrScreenshotHotKey: HotKey = .ocrScreenshotDefault,
        translateScreenshotHotKey: HotKey = .translateScreenshotDefault,
        recordScreenshotHotKey: HotKey = .recordScreenshotDefault,
        pinHotKey: HotKey = .pinDefault,
        copyHotKey: HotKey = .copyDefault,
        screenshotSaveHotKey: HotKey = .screenshotSaveDefault,
        screenshotLongCaptureHotKey: HotKey = .screenshotLongCaptureDefault,
        screenshotOCRHotKey: HotKey = .screenshotOCRDefault,
        screenshotTranslateHotKey: HotKey = .screenshotTranslateDefault,
        screenshotRecordHotKey: HotKey = .screenshotRecordDefault,
        screenshotColorPickerHotKey: HotKey = .screenshotColorPickerDefault,
        previousScreenshotRegionHotKey: HotKey = .previousScreenshotRegionDefault,
        nextScreenshotRegionHotKey: HotKey = .nextScreenshotRegionDefault,
        recentScreenshotRegions: ScreenshotRegionMemory = .empty,
        rememberScreenshotScreen: Bool = false,
        pickedColorFormat: PickedColorFormat = .hex,
        favoriteCollageTemplateIDs: [String] = [],
        collageStyle: CollageStyle = .default,
        collageExportScale: CollageExportScale = .x2,
        lastCollageTemplateID: String = CollageTemplateCatalog.default.id,
        screenshotStyle: ScreenshotStyle = .default,
        screenshotQuickPresets: [ScreenshotQuickPreset] = [],
        restorePinsOnLaunch: Bool = true,
        pinClickThroughToggleHotKey: HotKey = .pinClickThroughToggleDefault,
        exportDirectoryPath: String = "",
        imageExportFormat: ImageExportFormat = .png,
        markdownExportDirectoryPath: String = "",
        screenRecordSettings: ScreenRecordSettings = .default,
        theme: AppTheme = .ink,
        themeStyle: ThemeStyle? = nil,
        themeColorSelection: ThemeColorSelection? = nil,
        themePalettes: [ThemeStyle: ThemeColorSelection] = [:],
        themeStyleSurfaceSolidity: [ThemeStyle: Double] = [:],
        themeStyleSurfaceOpacity: [ThemeStyle: Double] = [:],
        prefersNativeLiquidGlass: Bool = true,
        clotheslineRailSoftness: Double? = nil,
        language: AppLanguage = .system,
        historyPanelStyle: HistoryPanelStyle = .cards,
        historyPanelPlacement: HistoryPanelPlacement = .bottom,
        todoPanelPlacement: TodoPanelPlacement = .right,
        panelBackdrop: PanelBackdropSettings = .default,
        soundFeedback: SoundFeedbackSettings = .default,
        sync: SyncSettings = .default,
        historyTabs: HistoryTabSettings = .default,
        keepHistoryOrderAfterPaste: Bool = false,
        openTodoInHistoryPanel: Bool = false,
        lastHistoryTab: HistoryFilter? = nil,
        settingsGuidance: SettingsGuidance = SettingsGuidance(),
        indexClipboardImagesWithOCR: Bool = false,
        pasteQueueNextHotKey: HotKey = .unset,
        pastePlainTextHotKey: HotKey = .unset,
        openSettingsHotKey: HotKey = .unset,
        customAgentDescriptors: [AgentDescriptor] = [],
        preferredOutboundAgentID: String = "claude-desktop",
        agentImageMaxPixelEdge: Int = 1600,
        enableAgentCLI: Bool = false,
        agentEndpoints: [ModelEndpointConfiguration] = [],
        activeAgentProviderID: String = "",
        localAgentCLIPreferences: [LocalAgentCLIPreference] = [],
        sendImageToAgent: Bool = true,
        hasAcceptedRemoteAgentPrivacyNotice: Bool = false,
        screenshotTranslationProviderID: String = "",
        appearance: AppAppearance? = nil
    ) {
        self.historyLimits = historyLimits ?? ClipboardHistoryLimits(
            retentionDays: min(max(retentionDays, 0), ClipboardHistoryLimits.maximumRetentionDays),
            maximumImageBytes: Int64(maxImageBytes)
        )
        self.isMonitoringPaused = isMonitoringPaused
        self.autoHidePanels = autoHidePanels
        self.showMenuBarIcon = showMenuBarIcon
        self.historyHotKey = historyHotKey
        self.quickActions = quickActions
        self.favoriteHotKey = favoriteHotKey
        self.todoHotKey = todoHotKey
        self.collageHotKey = collageHotKey
        self.screenshotHotKey = screenshotHotKey
        self.ocrScreenshotHotKey = ocrScreenshotHotKey
        self.translateScreenshotHotKey = translateScreenshotHotKey
        self.recordScreenshotHotKey = recordScreenshotHotKey
        self.pinHotKey = pinHotKey
        self.copyHotKey = copyHotKey
        self.screenshotSaveHotKey = screenshotSaveHotKey
        self.screenshotLongCaptureHotKey = screenshotLongCaptureHotKey
        self.screenshotOCRHotKey = screenshotOCRHotKey
        self.screenshotTranslateHotKey = screenshotTranslateHotKey
        self.screenshotRecordHotKey = screenshotRecordHotKey
        self.screenshotColorPickerHotKey = screenshotColorPickerHotKey
        self.previousScreenshotRegionHotKey = previousScreenshotRegionHotKey
        self.nextScreenshotRegionHotKey = nextScreenshotRegionHotKey
        self.recentScreenshotRegions = recentScreenshotRegions
        self.rememberScreenshotScreen = rememberScreenshotScreen
        self.pickedColorFormat = pickedColorFormat
        self.favoriteCollageTemplateIDs = favoriteCollageTemplateIDs
        self.collageStyle = collageStyle
        self.collageExportScale = collageExportScale
        self.lastCollageTemplateID = lastCollageTemplateID
        self.screenshotStyle = screenshotStyle
        self.screenshotQuickPresets = screenshotQuickPresets
        self.restorePinsOnLaunch = restorePinsOnLaunch
        self.pinClickThroughToggleHotKey = pinClickThroughToggleHotKey
        self.exportDirectoryPath = exportDirectoryPath
        self.imageExportFormat = imageExportFormat
        self.markdownExportDirectoryPath = markdownExportDirectoryPath
        self.screenRecordSettings = screenRecordSettings
        var normalizedPalettes: [ThemeStyle: ThemeColorSelection] = [:]
        for (style, selection) in themePalettes {
            normalizedPalettes[style] = style.normalizedSelection(selection)
        }
        if let explicitStyle = themeStyle {
            self.themeStyle = explicitStyle
            if let explicitSelection = themeColorSelection {
                normalizedPalettes[explicitStyle] = explicitStyle.normalizedSelection(explicitSelection)
            } else if normalizedPalettes[explicitStyle] == nil {
                normalizedPalettes[explicitStyle] = explicitStyle.defaultSelection
            }
        } else {
            let legacyTheme = appearance.map { AppTheme(legacyAppearance: $0) } ?? theme
            let components = legacyTheme.themeComponents
            self.themeStyle = components.style
            if let explicitSelection = themeColorSelection {
                normalizedPalettes[components.style] = components.style.normalizedSelection(explicitSelection)
            } else if normalizedPalettes[components.style] == nil {
                normalizedPalettes[components.style] = components.selection
            }
        }
        self.themePalettes = normalizedPalettes
        let clampedSolidity = themeStyleSurfaceSolidity.mapValues { ThemeSurfaceOpacity.clamped($0) }
        self.themeStyleSurfaceSolidity = clampedSolidity
        var normalizedOpacity: [ThemeStyle: Double] = [:]
        for (styleKey, value) in themeStyleSurfaceOpacity {
            let clamped = ThemeSurfaceOpacity.clampedOpacity(
                value,
                for: styleKey,
                allowsNativeLiquidGlass: styleKey == .glass
            )
            if abs(clamped - ThemeSurfaceOpacity.defaultOpacity(for: styleKey)) >= 0.001 {
                normalizedOpacity[styleKey] = clamped
            }
        }
        if normalizedOpacity[.glass] == nil,
           let legacyGlassSolidity = clampedSolidity[.glass],
           legacyGlassSolidity > 0.001
        {
            normalizedOpacity[.glass] = ThemeSurfaceOpacity.opacityFromLegacySolidity(legacyGlassSolidity, for: .glass)
        }
        self.themeStyleSurfaceOpacity = normalizedOpacity
        self.prefersNativeLiquidGlass = prefersNativeLiquidGlass
        self.clotheslineRailSoftness = clotheslineRailSoftness.map { ClotheslineRailSoftness.clamped($0) }
        self.language = language
        self.historyPanelStyle = historyPanelStyle
        self.historyPanelPlacement = historyPanelPlacement
        self.todoPanelPlacement = todoPanelPlacement
        self.panelBackdrop = panelBackdrop.clamped()
        self.soundFeedback = soundFeedback.clamped()
        self.sync = sync
        self.historyTabs = historyTabs
        self.keepHistoryOrderAfterPaste = keepHistoryOrderAfterPaste
        self.openTodoInHistoryPanel = openTodoInHistoryPanel
        self.lastHistoryTab = lastHistoryTab
        self.settingsGuidance = settingsGuidance
        self.indexClipboardImagesWithOCR = indexClipboardImagesWithOCR
        self.pasteQueueNextHotKey = pasteQueueNextHotKey
        self.pastePlainTextHotKey = pastePlainTextHotKey
        self.openSettingsHotKey = openSettingsHotKey
        self.customAgentDescriptors = customAgentDescriptors
        let trimmedAgentID = preferredOutboundAgentID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.preferredOutboundAgentID = trimmedAgentID.isEmpty ? "claude-desktop" : trimmedAgentID
        self.agentImageMaxPixelEdge = min(max(agentImageMaxPixelEdge, 640), 4096)
        self.enableAgentCLI = enableAgentCLI
        self.agentEndpoints = agentEndpoints
        self.activeAgentProviderID = activeAgentProviderID
        self.localAgentCLIPreferences = localAgentCLIPreferences
        self.sendImageToAgent = sendImageToAgent
        self.hasAcceptedRemoteAgentPrivacyNotice = hasAcceptedRemoteAgentPrivacyNotice
        self.screenshotTranslationProviderID = screenshotTranslationProviderID.trimmingCharacters(in: .whitespacesAndNewlines)
        normalizeHistoryTabs()
        normalizeMenuBarIcon()
    }

    /// 图标是进入设置的主要入口：没有「打开设置」快捷键时始终显示，避免隐藏后找不到设置。
    /// 快捷键被清空、恢复默认或被其他功能占用时，图标也随之恢复。
    public mutating func normalizeMenuBarIcon() {
        if !openSettingsHotKey.isAssigned {
            showMenuBarIcon = true
        }
    }

    public mutating func normalizeHistoryTabs() {
        historyTabs = historyTabs.normalized()
        if !historyTabs.containsTodos {
            openTodoInHistoryPanel = false
        }
    }
}

public struct AppSettingsChange: Equatable, Sendable {
    public var hotKeysChanged: Bool
    public var autoHideChanged: Bool
    public var themeChanged: Bool
    /// 历史面板形态变化时需要重建面板内容。
    public var historyPanelStyleChanged: Bool
    /// 历史或待办面板的贴靠边缘变化时需要重新定位面板。
    public var panelPlacementChanged = false
    /// 界面语言变化时需要刷新菜单、窗口标题与全部面板。
    public var languageChanged = false
    /// 历史面板自定义背景图配置变化时需要同步背景缓存。
    public var panelBackdropChanged = false
    /// 操作音效配置变化时需要同步到 SoundFeedbackManager。
    public var soundFeedbackChanged = false
    /// 同步开关或收发偏好变化时需要通知同步引擎。
    public var syncChanged = false
    /// 历史面板标签页顺序、显隐或待办快捷键路由配置变化。
    public var historyTabsChanged = false
    /// 菜单栏图标显隐变化时需要创建或移除状态栏图标。
    public var menuBarIconChanged = false
    public var appearanceChanged: Bool {
        get { themeChanged }
        set { themeChanged = newValue }
    }

    public init(
        hotKeysChanged: Bool,
        autoHideChanged: Bool,
        appearanceChanged: Bool = false,
        historyPanelStyleChanged: Bool = false
    ) {
        self.hotKeysChanged = hotKeysChanged
        self.autoHideChanged = autoHideChanged
        themeChanged = appearanceChanged
        self.historyPanelStyleChanged = historyPanelStyleChanged
    }

    public init(
        hotKeysChanged: Bool,
        autoHideChanged: Bool,
        themeChanged: Bool,
        historyPanelStyleChanged: Bool = false
    ) {
        self.hotKeysChanged = hotKeysChanged
        self.autoHideChanged = autoHideChanged
        self.themeChanged = themeChanged
        self.historyPanelStyleChanged = historyPanelStyleChanged
    }

    public init(previous: AppSettings, next: AppSettings) {
        hotKeysChanged =
            previous.historyHotKey != next.historyHotKey
            || previous.quickActions != next.quickActions
            || previous.favoriteHotKey != next.favoriteHotKey
            || previous.todoHotKey != next.todoHotKey
            || previous.collageHotKey != next.collageHotKey
            || previous.screenshotHotKey != next.screenshotHotKey
            || previous.ocrScreenshotHotKey != next.ocrScreenshotHotKey
            || previous.translateScreenshotHotKey != next.translateScreenshotHotKey
            || previous.recordScreenshotHotKey != next.recordScreenshotHotKey
            || previous.screenshotQuickPresets != next.screenshotQuickPresets
            || previous.pinClickThroughToggleHotKey != next.pinClickThroughToggleHotKey
            || previous.pasteQueueNextHotKey != next.pasteQueueNextHotKey
            || previous.pastePlainTextHotKey != next.pastePlainTextHotKey
            || previous.openSettingsHotKey != next.openSettingsHotKey
            || previous.pinHotKey != next.pinHotKey
            || previous.copyHotKey != next.copyHotKey
            || previous.screenshotSaveHotKey != next.screenshotSaveHotKey
            || previous.screenshotLongCaptureHotKey != next.screenshotLongCaptureHotKey
            || previous.screenshotOCRHotKey != next.screenshotOCRHotKey
            || previous.screenshotTranslateHotKey != next.screenshotTranslateHotKey
            || previous.screenshotRecordHotKey != next.screenshotRecordHotKey
            || previous.screenshotColorPickerHotKey != next.screenshotColorPickerHotKey
            || previous.previousScreenshotRegionHotKey != next.previousScreenshotRegionHotKey
            || previous.nextScreenshotRegionHotKey != next.nextScreenshotRegionHotKey
        autoHideChanged = previous.autoHidePanels != next.autoHidePanels
        menuBarIconChanged = previous.showMenuBarIcon != next.showMenuBarIcon
        themeChanged = previous.themeStyle != next.themeStyle
            || previous.themeColorSelection != next.themeColorSelection
            || previous.surfaceSolidity != next.surfaceSolidity
            || previous.surfaceOpacity != next.surfaceOpacity
            || previous.themeStyleSurfaceOpacity != next.themeStyleSurfaceOpacity
            || previous.prefersNativeLiquidGlass != next.prefersNativeLiquidGlass
            || previous.effectiveClotheslineRailSoftness != next.effectiveClotheslineRailSoftness
        historyPanelStyleChanged = previous.historyPanelStyle != next.historyPanelStyle
        panelPlacementChanged =
            previous.historyPanelPlacement != next.historyPanelPlacement
            || previous.todoPanelPlacement != next.todoPanelPlacement
        languageChanged = previous.language != next.language
        panelBackdropChanged = previous.panelBackdrop != next.panelBackdrop
        soundFeedbackChanged = previous.soundFeedback != next.soundFeedback
        syncChanged = previous.sync != next.sync
        historyTabsChanged =
            previous.historyTabs != next.historyTabs
            || previous.openTodoInHistoryPanel != next.openTodoInHistoryPanel
    }
}

public enum LaunchAtLoginStatus: Equatable, Sendable {
    case enabled
    case notRegistered
    case requiresApproval
    case notFound

    public var isSwitchOn: Bool {
        switch self {
        case .enabled, .requiresApproval:
            return true
        case .notRegistered, .notFound:
            return false
        }
    }

    public var canToggle: Bool {
        true
    }
}

public enum PanelEdge: String, Codable, Equatable, Sendable {
    case bottom
    case top
    case right
    case left
}

/// 历史面板贴靠的屏幕边缘。历史面板是横向长条，只允许贴在上下边缘。
public enum HistoryPanelPlacement: String, Codable, Equatable, Sendable, CaseIterable {
    case bottom
    case top

    public var edge: PanelEdge {
        switch self {
        case .bottom: .bottom
        case .top: .top
        }
    }
}

/// 待办面板贴靠的屏幕边缘。待办面板是纵向长条，只允许贴在左右边缘。
public enum TodoPanelPlacement: String, Codable, Equatable, Sendable, CaseIterable {
    case right
    case left

    public var edge: PanelEdge {
        switch self {
        case .right: .right
        case .left: .left
        }
    }
}

public struct PanelPresentation: Codable, Equatable, Sendable {
    public var edge: PanelEdge
    public var visibleFraction: Double
    public var minimumLength: Double
    public var maximumLength: Double

    public init(edge: PanelEdge, visibleFraction: Double, minimumLength: Double, maximumLength: Double) {
        self.edge = edge
        self.visibleFraction = visibleFraction
        self.minimumLength = minimumLength
        self.maximumLength = maximumLength
    }

    public static let historyDefault = PanelPresentation(
        edge: .bottom,
        visibleFraction: 0.26,
        minimumLength: HistoryPanelLayout.requiredHeight,
        maximumLength: HistoryPanelLayout.requiredHeight
    )
    /// 晾衣架形态：悬浮工具条 + 横杆 + 一排小卡片。
    ///
    /// 最小高度必须容纳 `ClotheslineLayout.requiredHeight`（工具条预算 + 横杆 + 挂点 + 卡片 + 阴影余量），
    /// 上限只比它略高，避免面板过高时卡片悬在半空。
    public static let historyClothesline = PanelPresentation(edge: .bottom, visibleFraction: 0.30, minimumLength: ClotheslineLayout.requiredHeight, maximumLength: 340)
    public static let todoDefault = PanelPresentation(edge: .right, visibleFraction: 0.34, minimumLength: 380, maximumLength: 560)

    /// 尺寸不变，只换贴靠边缘。
    public func placed(at edge: PanelEdge) -> PanelPresentation {
        var copy = self
        copy.edge = edge
        return copy
    }

    /// 面板在屏幕可见区域内的目标位置：沿贴靠边缘铺满，另一个方向按比例取长度并限制在上下限之间。
    public func frame(in screenFrame: PanelScreenFrame) -> PanelScreenFrame {
        switch edge {
        case .bottom, .top:
            let height = max(minimumLength, min(maximumLength, screenFrame.height * visibleFraction))
            let y = edge == .bottom ? screenFrame.y : screenFrame.maxY - height
            return PanelScreenFrame(x: screenFrame.x, y: y, width: screenFrame.width, height: height)
        case .right, .left:
            let width = max(minimumLength, min(maximumLength, screenFrame.width * visibleFraction))
            let x = edge == .right ? screenFrame.maxX - width : screenFrame.x
            return PanelScreenFrame(x: x, y: screenFrame.y, width: width, height: screenFrame.height)
        }
    }
}

public struct PanelShowPolicy: Equatable, Sendable {
    public var minimumInterval: TimeInterval
    private var lastShowAt: Date?

    public init(minimumInterval: TimeInterval = 0.3) {
        self.minimumInterval = minimumInterval
    }

    public mutating func shouldShow(now: Date = Date(), isVisible: Bool) -> Bool {
        defer { lastShowAt = now }
        guard isVisible, let lastShowAt else {
            return true
        }
        return now.timeIntervalSince(lastShowAt) >= minimumInterval
    }
}

public enum PanelPinPolicy {
    public static func effectiveAutoHide(requestedAutoHide: Bool, isPinned: Bool) -> Bool {
        requestedAutoHide && !isPinned
    }

    public static func allowsAutomaticHide(
        autoHideEnabled: Bool,
        isPinned: Bool,
        isAnimatingHide: Bool,
        isSuspended: Bool
    ) -> Bool {
        autoHideEnabled && !isPinned && !isAnimatingHide && !isSuspended
    }

    /// Translucent chrome can deliver a click to the window behind while the
    /// cursor is still inside the panel. That resigns key; it must not hide.
    public static func shouldHideOnResignKey(
        autoHideEnabled: Bool,
        isPinned: Bool,
        isAnimatingHide: Bool,
        isSuspended: Bool,
        mouseLocation: PanelPoint,
        panelFrame: PanelScreenFrame
    ) -> Bool {
        guard allowsAutomaticHide(
            autoHideEnabled: autoHideEnabled,
            isPinned: isPinned,
            isAnimatingHide: isAnimatingHide,
            isSuspended: isSuspended
        ) else {
            return false
        }
        return !panelFrame.contains(mouseLocation)
    }
}

public enum PanelShortcutToggleAction: Equatable, Sendable {
    case show
    case hide
}

public enum PanelShortcutTogglePolicy {
    public static func action(isVisible: Bool) -> PanelShortcutToggleAction {
        isVisible ? .hide : .show
    }

    /// 设置这类普通层级的窗口可能被别的窗口挡住：只有正在使用时才收起，否则带到最前。
    public static func action(isVisible: Bool, isInUse: Bool) -> PanelShortcutToggleAction {
        action(isVisible: isVisible && isInUse)
    }
}

public struct PanelPoint: Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public struct PanelScreenFrame: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }

    public func contains(_ point: PanelPoint) -> Bool {
        point.x >= x && point.x < maxX && point.y >= y && point.y < maxY
    }

    public func offsetBy(dx: Double, dy: Double) -> PanelScreenFrame {
        PanelScreenFrame(x: x + dx, y: y + dy, width: width, height: height)
    }

    public func intersects(_ other: PanelScreenFrame) -> Bool {
        x < other.maxX && maxX > other.x && y < other.maxY && maxY > other.y
    }

    public func intersectionArea(with other: PanelScreenFrame) -> Double {
        let overlapWidth = max(0, min(maxX, other.maxX) - max(x, other.x))
        let overlapHeight = max(0, min(maxY, other.maxY) - max(y, other.y))
        return overlapWidth * overlapHeight
    }
}

public enum DrawerScreenSelection {
    public static func visibleFrame(
        preferredWindowFrame: PanelScreenFrame? = nil,
        mouseLocation: PanelPoint,
        screenFrames: [PanelScreenFrame],
        currentPanelFrame: PanelScreenFrame?,
        fallbackFrame: PanelScreenFrame?
    ) -> PanelScreenFrame? {
        if let preferredWindowFrame,
           let workingScreen = bestMatchingScreen(for: preferredWindowFrame, in: screenFrames) {
            return workingScreen
        }
        if let mouseScreen = screenFrames.first(where: { $0.contains(mouseLocation) }) {
            return mouseScreen
        }
        if let currentPanelFrame,
           let currentScreen = bestMatchingScreen(for: currentPanelFrame, in: screenFrames) {
            return currentScreen
        }
        return fallbackFrame ?? screenFrames.first
    }

    private static func bestMatchingScreen(
        for frame: PanelScreenFrame,
        in screenFrames: [PanelScreenFrame]
    ) -> PanelScreenFrame? {
        screenFrames
            .map { ($0, $0.intersectionArea(with: frame)) }
            .filter { $0.1 > 0 }
            .max { $0.1 < $1.1 }?
            .0
    }
}

public enum DrawerAnimationPolicy {
    public static func canUseOffscreenSlide(
        edge: PanelEdge,
        targetFrame: PanelScreenFrame,
        screenFrames: [PanelScreenFrame]
    ) -> Bool {
        let hiddenFrame = hiddenFrame(edge: edge, targetFrame: targetFrame)
        return !screenFrames.contains { $0.intersects(hiddenFrame) }
    }

    public static func hiddenFrame(edge: PanelEdge, targetFrame: PanelScreenFrame) -> PanelScreenFrame {
        switch edge {
        case .bottom:
            return targetFrame.offsetBy(dx: 0, dy: -targetFrame.height)
        case .top:
            return targetFrame.offsetBy(dx: 0, dy: targetFrame.height)
        case .right:
            return targetFrame.offsetBy(dx: targetFrame.width, dy: 0)
        case .left:
            return targetFrame.offsetBy(dx: -targetFrame.width, dy: 0)
        }
    }
}

public enum CardAnchor: String, Codable, Equatable, Sendable {
    case topLeading
}

public struct ClipboardCardPresentation: Codable, Equatable, Sendable {
    public var width: Double
    public var height: Double
    public var kindBadgeAnchor: CardAnchor

    public init(width: Double, height: Double, kindBadgeAnchor: CardAnchor) {
        self.width = width
        self.height = height
        self.kindBadgeAnchor = kindBadgeAnchor
    }

    public static let `default` = ClipboardCardPresentation(width: 220, height: 112, kindBadgeAnchor: .topLeading)
}

public enum HistoryPanelLayout {
    public static let headerHeight: Double = 44
    public static let dividerHeight: Double = 1
    /// 标准卡片与晾衣架卡片同尺寸。
    public static let cardWidth: Double = ClotheslineLayout.cardWidth
    public static let cardHeight: Double = ClotheslineLayout.cardHeight
    /// 卡片行上下留白，容纳选中阴影。
    public static let railVerticalPadding: Double = 12
    /// 顶栏 + 分隔线 + 一行卡片，抽屉高度正好包住内容，不再随屏幕拉高卡片。
    public static var requiredHeight: Double {
        headerHeight + dividerHeight + cardHeight + railVerticalPadding * 2
    }
    public static let qrInputHeight: Double = 30
    public static let qrComposerShowsPreview = false

    public static func bodyHeight(totalHeight: Double) -> Double {
        max(0, totalHeight - headerHeight - dividerHeight)
    }

    /// 空状态卡片的总高度（扣除上下留白后与普通卡片高度一致，避免卡片与边框/阴影被裁剪）。
    public static func emptyCardHeight(bodyHeight: Double) -> Double {
        max(0, bodyHeight - railVerticalPadding * 2)
    }
}

/// 主题表面不透明度策略（全形态通用，按形态独立保存）。
///
/// 浮窗面板与卡片仅调整表面背景 alpha（0.50–1.0），文字、图标、边框与图片内容始终保持 100% 清晰；
/// 非晾衣架面板在半透明（< 1.0）时自动配合 macOS 原生系统毛玻璃（NSVisualEffectView）。
public enum ThemeSurfaceOpacity {
    /// 表面不透明度安全下限（50%），防止过度透明导致文字难以辨认。
    public static let minimumOpacity: Double = 0.50
    public static let maximumOpacity: Double = 1.0

    /// 兼容旧版 solidity（0…1）的夹紧方法。
    public static func clamped(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }

    /// 新版通用表面不透明度（0.50…1.0）夹紧方法。
    public static func clampedOpacity(_ value: Double) -> Double {
        guard value.isFinite else { return maximumOpacity }
        return min(max(value, minimumOpacity), maximumOpacity)
    }

    /// 按主题形态与是否启用原生液态玻璃返回允许的最低不透明度：
    /// 原生液态玻璃自带系统光学折射与边缘对比度，支持下探到 0% 纯透无染色玻璃；其余形态维持 50% 安全下限。
    public static func minimumOpacity(for style: ThemeStyle, allowsNativeLiquidGlass: Bool) -> Double {
        (style == .glass && allowsNativeLiquidGlass)
            ? NativeLiquidGlassPolicy.minimumOpacity
            : minimumOpacity
    }

    /// 按主题形态与原生液态玻璃能力夹紧不透明度。
    public static func clampedOpacity(
        _ value: Double,
        for style: ThemeStyle,
        allowsNativeLiquidGlass: Bool
    ) -> Double {
        guard value.isFinite else { return maximumOpacity }
        let minValue = minimumOpacity(for: style, allowsNativeLiquidGlass: allowsNativeLiquidGlass)
        return min(max(value, minValue), maximumOpacity)
    }

    /// 各主题形态的默认不透明度：流光玻璃自带 78% 通透感，其余形态默认 100% 实色。
    public static func defaultOpacity(for style: ThemeStyle) -> Double {
        switch style {
        case .glass: 0.78
        case .standard, .cyberpunk, .pixel, .brutalism: 1.0
        }
    }

    /// 兼容旧接口：按 solidity 把原本的透明度往 1 推：`alpha + (1 - alpha) * solidity`。
    public static func alpha(_ alpha: Double, solidity: Double) -> Double {
        let alpha = min(max(alpha, 0), 1)
        return alpha + (1 - alpha) * clamped(solidity)
    }

    /// 旧版 `glass` 的 `solidity`（0 = 默认透，1 = 全实）迁移为新版 `opacity`（0.78…1.0）。
    public static func opacityFromLegacySolidity(_ solidity: Double, for style: ThemeStyle) -> Double {
        let s = clamped(solidity)
        let base = defaultOpacity(for: style)
        return clampedOpacity(base + (1.0 - base) * s)
    }

    /// 反向近似映射为旧版 `solidity`（用于写回兼容字段）。
    public static func legacySolidity(fromOpacity opacity: Double, for style: ThemeStyle) -> Double {
        let base = defaultOpacity(for: style)
        let op = clampedOpacity(opacity)
        guard base < 0.999, op > base else { return 0 }
        return clamped((op - base) / (1.0 - base))
    }

    /// 计算单个表面颜色在目标不透明度下的最终 alpha。
    /// - Parameters:
    ///   - baseAlpha: 配色盘里该颜色原本的 alpha（非玻璃主题为 1.0；玻璃卡片/控件自带分层半透明）。
    ///   - surfaceOpacity: 当前生效的形态不透明度（0.50…1.0）。
    ///   - style: 当前主题形态。
    ///   - isElevatedSurface: 卡片/悬浮表面略高于底板，保证半透明抽屉内的层次与晾衣架可读性。
    public static func effectiveAlpha(
        baseAlpha: Double,
        surfaceOpacity: Double,
        style: ThemeStyle,
        isElevatedSurface: Bool = false
    ) -> Double {
        let alpha = min(max(baseAlpha, 0), 1)
        let target = clampedOpacity(surfaceOpacity)
        if style == .glass {
            if alpha >= 0.999 {
                return target
            }
            let defaultOp = defaultOpacity(for: .glass)
            if target >= defaultOp {
                let t = (target - defaultOp) / max(0.001, 1.0 - defaultOp)
                return alpha + (1.0 - alpha) * t
            } else {
                let ratio = target / max(0.001, defaultOp)
                return max(0.32, alpha * ratio)
            }
        }
        guard target < 0.999 else { return alpha }
        if isElevatedSurface {
            return alpha * min(1.0, target + (1.0 - target) * 0.14)
        }
        return alpha * target
    }
}

/// macOS 26+ 原生 Liquid Glass 渲染层级，用于按不同容器位置映射着色浓度。
public enum NativeLiquidGlassLayer: Equatable, Sendable {
    /// 整窗面板底板（标准卡片栏、待办抽屉、菜单栏下拉、设置与拼图窗口）。
    case panel
    /// 悬浮或晾衣架上的卡片与浮层（晾衣架挂卡、删除确认框、检查器浮层、收藏夹气泡）。
    case card
    /// 悬浮工具条与提示浮层（晾衣架工具条、截图标注条、录屏 HUD、提示横幅）。
    case toolbar
    /// 面板内部的按钮、芯片与输入控件。
    case control
}

/// macOS 26+ 流光玻璃原生液态玻璃的纯策略计算（Apple 分层材质与连续曲线架构）：
/// - 全程统一使用 `.clear` 材质，不中途切换 `.regular`，彻底消除阈值突变断层；
/// - 0%–40% 平滑衰减底层玻璃层自身 alpha（`0.22 → 1.0`），压低系统写死的 10pt 模糊，兼顾原生液态折射边缘与清透感；
/// - 0%–15% 玻璃层保持无染色（`tintColor = nil`），15%–99% 通过单一连续曲线平滑加浓并自然衔接到 100% 实色；
/// - 严格遵循 macOS 26 原生 App 材质层级：侧栏保留清透液态玻璃折射，主内容画布、浮窗底板、分组卡片、凹陷输入槽与液态玻璃按钮各自拥有独立校准的非纯透衬底，杜绝白底白线与悬空透字。
public enum NativeLiquidGlassPolicy {
    public static let minimumOpacity: Double = 0.0
    public static let maximumOpacity: Double = 1.0
    private static let fullGlassAlphaThreshold: Double = 0.40
    private static let untintedThreshold: Double = 0.15

    public static func clampedOpacity(_ value: Double) -> Double {
        guard value.isFinite else { return maximumOpacity }
        return min(max(value, minimumOpacity), maximumOpacity)
    }

    public static func isActive(
        style: ThemeStyle,
        prefersNativeLiquidGlass: Bool,
        surfaceOpacity: Double,
        supportsNativeLiquidGlass: Bool
    ) -> Bool {
        supportsNativeLiquidGlass
            && style == .glass
            && prefersNativeLiquidGlass
            && clampedOpacity(surfaceOpacity) < 0.995
    }

    public static func normalizedOpacity(_ surfaceOpacity: Double) -> Double {
        clampedOpacity(surfaceOpacity)
    }

    /// 底层无命中原生玻璃层自身的不透明度（不影响上层文字、图标与边框清晰度）：
    /// 0% 下探至 0.22 以弱化系统 10pt 磨砂感，0%–40% 连续平滑升至 1.0。
    public static func glassViewAlpha(surfaceOpacity: Double) -> Double {
        let op = clampedOpacity(surfaceOpacity)
        guard op < fullGlassAlphaThreshold else { return 1.0 }
        let t = op / fullGlassAlphaThreshold
        return 0.22 + (1.0 - 0.22) * t
    }

    /// 原生玻璃着色不透明度：0%–15% 无染色，15%–99% 单一连续幂函数曲线平滑递增，全程无断层跳变。
    public static func tintAlpha(
        surfaceOpacity: Double,
        isDark: Bool,
        layer: NativeLiquidGlassLayer
    ) -> Double {
        let op = clampedOpacity(surfaceOpacity)
        guard op > untintedThreshold else {
            return 0.0
        }
        let maxAlpha: Double = switch (layer, isDark) {
        case (.panel, false): 0.86
        case (.panel, true): 0.88
        case (.card, false): 0.90
        case (.card, true): 0.90
        case (.toolbar, false): 0.90
        case (.toolbar, true): 0.90
        case (.control, false): 0.84
        case (.control, true): 0.86
        }
        let s = (op - untintedThreshold) / (maximumOpacity - untintedThreshold)
        return maxAlpha * pow(s, 1.55)
    }

    /// 叠加在原生 `NSGlassEffectView` 浮窗底板之上的柔雾衬底 alpha（标准卡片栏、待办抽屉、菜单栏下拉）：
    /// 0%–15% 保持 0 纯透；15%–99% 平滑注入素白冰瓷/曜石柔雾底色，
    /// 让浮窗内的卡片与液态玻璃胶囊拥有温润衬底而不再悬在纯透明背景上，并在高段自然衔接到 100% 实色。
    public static func backdropVeilAlpha(
        surfaceOpacity: Double,
        isDark: Bool
    ) -> Double {
        let op = clampedOpacity(surfaceOpacity)
        guard op > untintedThreshold else { return 0.0 }
        let s = (op - untintedThreshold) / (maximumOpacity - untintedThreshold)
        return (isDark ? 0.64 : 0.62) * pow(s, 1.75)
    }

    /// 独立工作台窗口（设置右侧详情区、拼图画布与检查器）的沉稳内容衬底 alpha：
    /// 参照 macOS 26 系统设置与原生分栏 App，左侧侧栏保持高通透液态玻璃，主内容区铺设高可读性非纯透素白冰瓷/曜石画布
    /// （默认 78% 时约 0.88，向下拖至 0% 仍可平滑打开至极清透 0.08/0.10，向上平滑收拢至 100% 实色）。
    public static func contentCanvasAlpha(
        surfaceOpacity: Double,
        isDark: Bool
    ) -> Double {
        let op = clampedOpacity(surfaceOpacity)
        let (minAlpha, maxAlpha): (Double, Double) = isDark
            ? (0.10, 0.98)
            : (0.08, 0.98)
        return minAlpha + (maxAlpha - minAlpha) * (1.0 - pow(1.0 - op, 1.45))
    }

    /// 导航侧栏（设置侧栏、待办分类栏、拼图素材栏）的轻透玻璃润色 alpha：
    /// 显著低于主内容画布以呈现分栏材质对比，同时为侧栏文字与图标提供稳定的中性冷调/曜石对比度。
    public static func sidebarVeilAlpha(
        surfaceOpacity: Double,
        isDark: Bool
    ) -> Double {
        let op = clampedOpacity(surfaceOpacity)
        guard op > untintedThreshold else { return 0.0 }
        let s = (op - untintedThreshold) / (maximumOpacity - untintedThreshold)
        return (isDark ? 0.54 : 0.46) * pow(s, 1.65)
    }

    /// 处于原生液态玻璃面板内部的内容卡片与设置分组单层底色 alpha：
    /// 亮色卡片提高纯净白度（66% 即达 ~0.76 纯白、78% 达 ~0.85 纯白），确保卡片本身干净清透绝不泛蓝。
    public static func innerCardFillAlpha(
        surfaceOpacity: Double,
        isDark: Bool
    ) -> Double {
        let op = clampedOpacity(surfaceOpacity)
        let (minAlpha, maxAlpha, exponent): (Double, Double, Double) = isDark
            ? (0.035, 0.90, 1.25)
            : (0.035, 0.97, 0.92)
        return minAlpha + (maxAlpha - minAlpha) * pow(op, exponent)
    }

    /// 原生液态玻璃容器内凹输入槽、搜索框、分段轨道与进度槽底色 alpha：
    /// 亮色以极淡冷银微凹槽区分纯白卡片，暗色以深曜石内凹阴影槽区分抬升按钮。
    public static func recessedWellAlpha(
        surfaceOpacity: Double,
        isDark: Bool
    ) -> Double {
        let op = clampedOpacity(surfaceOpacity)
        let (minAlpha, maxAlpha): (Double, Double) = isDark
            ? (0.16, 0.72)
            : (0.12, 0.78)
        return minAlpha + (maxAlpha - minAlpha) * pow(op, 1.15)
    }

    /// 交互式液态玻璃控件（按钮、图标按钮、配色胶囊、状态芯片）下方的非纯透微着色垫层 alpha：
    /// 为 `.clear` 折射玻璃提供素雅珠光白/曜石微底色，杜绝亮色玻璃按钮在浅色卡片上消失且绝不发蓝。
    public static func controlUnderlayAlpha(
        surfaceOpacity: Double,
        isDark: Bool
    ) -> Double {
        let op = clampedOpacity(surfaceOpacity)
        let (minAlpha, maxAlpha): (Double, Double) = isDark
            ? (0.08, 0.76)
            : (0.08, 0.76)
        return minAlpha + (maxAlpha - minAlpha) * pow(op, 1.18)
    }
}

/// 晾衣架横杆的物理软硬度参数（视口级单根连续悬链 + 夹子切线/卡片重力分离）。
///
/// `0.0` 为完全刚性直杆，`1.0` 为最软挂绳。绳子横跨整个视口左右端帽，
/// 滚动时绳子本身静止不重绘，可见卡片通过 GPU `.visualEffect` 沿悬链弧线滑动。
public enum ClotheslineRailSoftness {
    /// 视口中心在最软（1.0）时的最大垂度（pt）。
    public static let maxSag: Double = 24
    /// 左右端帽挂点距视口边缘的水平内边距（pt）。
    public static let anchorInset: Double = 14
    /// 卡片与夹子整体跟随绳索斜率的比例（保证顶边顺贴绳索且不过度夸张）。
    public static let catenaryCardTiltFactor: Double = 0.90

    public static func clamped(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }

    public static func defaultSoftness(for style: ThemeStyle) -> Double {
        switch style {
        case .standard: 0.25
        case .glass: 0.15
        case .cyberpunk: 0.0
        case .pixel: 0.35
        case .brutalism: 0.0
        }
    }

    /// 计算当前视口下悬链中心垂度；拖起卡片时卸力回弹 18%。
    public static func viewportSag(softness: Double, isAnyCardLifted: Bool = false) -> Double {
        let s = clamped(softness)
        guard s > 0.001 else { return 0 }
        let base = maxSag * s
        return isAnyCardLifted ? base * 0.82 : base
    }

    /// 给定视口横坐标 `x` 的悬链垂度：`4 * sag * u * (1 - u)`。
    public static func catenaryOffsetY(x: Double, viewportWidth: Double, sag: Double) -> Double {
        guard sag > 0.001, viewportWidth > anchorInset * 2 + 1 else { return 0 }
        let span = viewportWidth - anchorInset * 2
        let u = min(max((x - anchorInset) / span, 0), 1)
        return sag * 4 * u * (1 - u)
    }

    /// 给定视口横坐标 `x` 处绳子的切线角度（度），供夹子与卡片顺应绳索倾斜。
    public static func catenarySlopeDegrees(x: Double, viewportWidth: Double, sag: Double) -> Double {
        guard sag > 0.001, viewportWidth > anchorInset * 2 + 1 else { return 0 }
        let span = viewportWidth - anchorInset * 2
        let u = min(max((x - anchorInset) / span, 0), 1)
        let slope = 4 * sag * (1 - 2 * u) / span
        return atan(slope) * 180 / .pi
    }

    public static func sagOffset(softness: Double, weight: Double = 1.0) -> Double {
        let s = clamped(softness)
        guard s > 0.001 else { return 0 }
        let clampedWeight = min(max(weight, 0.75), 1.25)
        return maxSag * s * clampedWeight
    }

    /// 静止随机微偏转角：保持轻度随手感，但不压过整条悬链的大趋势。
    public static func restingAngle(seed: UInt32, softness: Double) -> Double {
        let s = clamped(softness)
        return ClotheslineLayout.restingAngle(seed: seed) * (0.35 + 0.55 * s)
    }

    /// 滚动过程中的持续微倾角（度）。
    /// 正速度（向右滚、内容左移）返回负角度（逆时针，卡片向左微倾）；负速度相反。
    public static func scrollTiltDegrees(
        velocity: Double,
        softness: Double
    ) -> Double {
        guard velocity.isFinite else { return 0 }
        let absSpeed = abs(velocity)
        guard absSpeed >= 90 else { return 0 }
        let direction = velocity >= 0 ? -1.0 : 1.0
        let speedFactor = min(1.0, pow((absSpeed - 90) / 1800.0, 0.70))
        let s = clamped(softness)
        let maxTilt = 2.6 + 2.4 * s
        let magnitude = max(0.6, maxTilt * speedFactor)
        return direction * min(maxTilt, magnitude)
    }

    /// 根据横向滚动峰值速度（pt/s）与位移距离计算停下时的惯性摆动角（度）。
    /// 正速度（内容左移、向右滚）产生正角度（顺时针，卡片底部向左甩出）；负速度相反。
    public static func scrollStopKickDegrees(
        peakVelocity: Double,
        totalTravel: Double,
        softness: Double
    ) -> Double {
        guard peakVelocity.isFinite, totalTravel.isFinite else { return 0 }
        let absTravel = abs(totalTravel)
        let absSpeed = abs(peakVelocity)
        guard absTravel >= 16, absSpeed >= 120 else { return 0 }
        let direction = peakVelocity >= 0 ? 1.0 : -1.0
        let speedFactor = min(1.0, pow((absSpeed - 120) / 2600.0, 0.72))
        let travelFactor = min(1.0, absTravel / 110.0)
        let s = clamped(softness)
        let maxKick = 2.0 + 2.2 * s
        let magnitude = max(0.6, maxKick * speedFactor) * travelFactor
        return direction * min(maxKick, magnitude)
    }
}

/// 历史面板的呈现形态。形态与主题正交：主题管颜色与控件语汇，形态管布局与交互。
/// 晾衣架形态只作用于历史面板，不影响待办、设置、拼图与菜单栏下拉。
public enum HistoryPanelStyle: String, Codable, Equatable, Sendable, CaseIterable {
    /// 现有标准卡片栏：底部抽屉 + 横向滚动卡片。
    case cards
    /// 晾衣架：透明背景 + 绳索悬挂相纸 + 拖出到其他 App 粘贴。
    case clothesline
    /// 跟随光标：在鼠标指针旁弹出菜单栏同款的紧凑面板。
    case cursor
}

/// 历史面板内容筛选。两种形态共用，因此放在 Core 而非视图层。
public enum HistoryFilter: String, Codable, Equatable, Sendable, CaseIterable, Identifiable {
    case all
    case favorites
    case text
    case link
    case image
    case todos
    case qrCodes

    public var id: Self { self }

    /// 对应数据库查询的类型；`.all` / `.favorites` 不额外限制类型。
    /// 待办、二维码不查复制记录，沿用 `.all`。
    public var queryKind: HistoryQuery.Kind {
        switch self {
        case .all, .favorites, .todos, .qrCodes: .all
        case .text: .text
        case .link: .link
        case .image: .image
        }
    }

    /// 收藏筛选走独立的排序与过滤规则。
    public var favoritesOnly: Bool { self == .favorites }
}

/// 拖放落点的判定规则。
///
/// 拖放时 PastePlus 仍是前台 App，不能用 frontmost 判断目标，
/// 必须用落点坐标定位。这部分纯逻辑放在 Core 以便写行为测试。
/// 晾衣架卡片的双击判定。
///
/// 不只依赖系统给的 `clickCount`：系统按「双击速度」设置判定，调到最快时间隔很短，
/// 习惯点得慢一些的用户在晾衣架上永远双击不出来，而经典卡片的 SwiftUI 手势却能识别。
/// 因此自己按「同一张卡片、双击间隔内、位置几乎不动」再判定一次，间隔不短于 macOS 默认值；
/// 系统报 2 时也照样成立。
public enum ClotheslineClickPolicy {
    /// 一次按下。时间用事件时间戳（秒），坐标用屏幕点。
    public struct Press: Equatable, Sendable {
        public var time: Double
        public var x: Double
        public var y: Double
        public var recordID: UUID

        public init(time: Double, x: Double, y: Double, recordID: UUID) {
            self.time = time
            self.x = x
            self.y = y
            self.recordID = recordID
        }
    }

    /// 两次按下之间允许的最大位移，与拖拽阈值一致：再远就是拖拽了。
    public static let maximumDistance: Double = ClotheslineDropPolicy.dragThreshold
    /// 双击间隔下限，取 macOS 默认的双击速度。系统设得更慢时按系统设置。
    public static let minimumInterval: Double = 0.5

    /// 实际使用的双击间隔：系统设置与下限取较长者。
    public static func effectiveInterval(systemInterval: Double) -> Double {
        max(systemInterval, minimumInterval)
    }

    public static func isDoubleClick(
        previous: Press?,
        current: Press,
        systemClickCount: Int,
        interval: Double
    ) -> Bool {
        if systemClickCount >= 2 {
            return true
        }
        guard let previous, previous.recordID == current.recordID else { return false }
        let elapsed = current.time - previous.time
        guard elapsed >= 0, elapsed <= effectiveInterval(systemInterval: interval) else { return false }
        let dx = current.x - previous.x
        let dy = current.y - previous.y
        return (dx * dx + dy * dy).squareRoot() <= maximumDistance
    }
}

public enum ClotheslineDropPolicy {
    /// 落点与起点的距离小于此值时视为「原地松手」，即取消拖拽。
    public static let cancelDistance: Double = 6
    /// 拖拽超过此距离才认为是拖拽，避免与点击选中冲突。
    public static let dragThreshold: Double = 6

    /// 拖放结束后的落地方式。
    public enum Outcome: String, Equatable, Sendable {
        /// 目标 App 已原生接收载荷，不需要再粘贴。
        case acceptedNatively
        /// 目标不接收，需要合成 ⌘V 降级粘贴。
        case needsSynthesizedPaste
        /// 拖拽被取消，没有写入剪贴板也没有粘贴。
        case cancelled
    }

    /// 拖放结束的原因。
    public enum EndReason: String, Equatable, Sendable {
        /// 用户主动取消（按 Esc）。
        case cancelledByUser
        /// 目标 App 拒绝了这次 drop。
        case rejectedByTarget
    }

    /// 拖放期间按键由系统接管，应用多半收不到那一下 Esc。
    /// 松手才会结束的拖放，结束时鼠标键却还按着，只能是被 Esc 取消的。
    public static func endReason(sawEscape: Bool, isButtonDown: Bool) -> EndReason {
        sawEscape || isButtonDown ? .cancelledByUser : .rejectedByTarget
    }

    /// 落点下面的应用能不能粘贴。桌面、程序坞这些地方粘贴不了内容，松在上面等于放弃。
    public static func takesPaste(bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return true }
        return ![
            "com.apple.finder", "com.apple.dock", "com.apple.WindowManager", "com.apple.controlcenter",
            "com.apple.notificationcenterui", "com.apple.systemuiserver", "com.apple.wallpaper.agent"
        ].contains(bundleIdentifier)
    }

    /// 跟踪当前有效拖放会话的标识。
    ///
    /// 源视图可能因收藏夹气泡关闭或列表回收而提前离开窗口，但只要面板本身未隐藏、
    /// 未切换形态、也未开始新的拖放，原会话的结束回调仍必须被接收以复原界面；
    /// 反之，面板已复位或开启新会话后，旧会话迟到的回调必须被忽略。
    public struct SessionTracker: Equatable, Sendable {
        public private(set) var activeSessionID: UUID?

        public init() {}

        public var isActive: Bool {
            activeSessionID != nil
        }

        public mutating func begin(_ sessionID: UUID) {
            activeSessionID = sessionID
        }

        public func matches(_ sessionID: UUID) -> Bool {
            activeSessionID == sessionID
        }

        public mutating func reset() {
            activeSessionID = nil
        }
    }

    /// 根据系统给出的拖放结果、结束原因与落点位移，决定这次拖放该如何落地。
    ///
    /// - Parameters:
    ///   - operationAccepted: 系统给出的操作结果非空，表示目标已原生接收。
    ///   - dropDistance: 落点与拖拽起点的距离。
    ///   - reason: 拖放结束的原因。系统取消与目标拒收必须区分：
    ///     用户按 Esc 明确表示放弃，此时不应该把内容塞进别的应用。
    ///   - isInsidePanel: 在历史面板里松手，下面的应用也没有接收：是放回去，用户没有把内容拖给谁。
    public static func outcome(
        operationAccepted: Bool,
        dropDistance: Double,
        reason: EndReason = .rejectedByTarget,
        isInsidePanel: Bool = false
    ) -> Outcome {
        // 目标已原生接收，不需要也不应该再粘贴一次。
        if operationAccepted {
            return .acceptedNatively
        }
        // 用户主动取消：只提示，不写入剪贴板也不粘贴。
        if reason == .cancelledByUser {
            return .cancelled
        }
        // 落点几乎与起点重合，说明是原地松手，属于取消。
        if dropDistance < cancelDistance || isInsidePanel {
            return .cancelled
        }
        return .needsSynthesizedPaste
    }

    /// 将 AppKit 屏幕纵坐标（主屏左下角为原点、Y 向上）转换为 Quartz / AX 纵坐标（主屏左上角为原点、Y 向下）。
    public static func quartzY(fromAppKitY y: Double, primaryScreenHeight: Double) -> Double {
        primaryScreenHeight - y
    }
}

/// 晾衣架的几何常量。
///
/// 横杆、挂点与卡片共用这一套数值：滚动内容被切成等宽的格子，
/// 每格宽度都是 `cardPitch`，横杆逐格铺设、卡片居中挂在格子正中，
/// 因此无论滚动到哪里挂点都在横杆上，也不需要一块与内容等宽的大画布。
///
/// 纵向坐标分两段：面板顶部是悬浮工具条的预算（`toolbarZoneHeight`），
/// 其下是滚动区（`railHeight`），横杆、挂点与卡片都画在滚动区内部。
public enum ClotheslineLayout {
    /// 卡片宽度。
    public static let cardWidth: Double = 176
    /// 卡片高度。
    public static let cardHeight: Double = 176
    /// 相邻卡片的间距。
    public static let cardSpacing: Double = 14
    /// 一格的宽度（卡片加间距）。卡片居中，左右各留半个间距。
    public static var cardPitch: Double { cardWidth + cardSpacing }
    /// 内容起点留白，容纳横杆的端帽。
    public static let leadingPadding: Double = 40
    /// 内容终点留白，容纳横杆的端帽。
    public static let trailingPadding: Double = 40

    /// 面板顶部给悬浮工具条的高度预算，位于滚动区之上。
    public static let toolbarZoneHeight: Double = 46
    /// 横杆上沿距滚动区顶部的距离，给夹子露出横杆的部分留位置。
    public static let rodInset: Double = 10
    /// 横杆粗细。
    public static let rodThickness: Double = 6
    /// 横杆下沿到卡片顶部的间隙。
    public static let hangGap: Double = 4
    /// 卡片顶部给夹子预留的内边距，避免夹子盖住头部文字。
    public static let pegClearance: Double = 16
    /// 滚动区底部给卡片下垂、阴影与悬停放大预留的高度。滚动区会裁剪溢出内容，
    /// 不留余量时软绳下垂后的卡片与选中阴影会被切掉。
    public static let shadowAllowance: Double = 48
    /// 卡片静止时偏离竖直方向的最大角度，单位度。
    public static let maxRestingAngle: Double = 1.6

    /// 卡片顶部相对滚动区顶部的纵坐标。
    public static var cardTop: Double { rodInset + rodThickness + hangGap }

    /// 滚动区高度：横杆 + 间隙 + 卡片 + 阴影余量。
    public static var railHeight: Double { cardTop + cardHeight + shadowAllowance }

    /// 卡片挂在横杆上时的最大底边纵坐标（相对滚动区顶部），包含额外悬垂偏移、最大绳索垂度与摆角。
    public static func maxCardBottomY(
        hangDropOffset: Double,
        sag: Double,
        angleDegrees: Double
    ) -> Double {
        let cardTopOffset = rodThickness / 2 + hangGap + hangDropOffset
        let cardBottomRelativeToRod = cardTopOffset + cardHeight
        let radians = abs(angleDegrees) * .pi / 180
        let rotatedBottom = (cardWidth / 2) * sin(radians) + cardBottomRelativeToRod * cos(radians)
        return rodInset + rodThickness / 2 + sag + rotatedBottom
    }

    /// 晾衣架形态需要的完整垂直高度（工具条预算 + 滚动区）。
    public static var requiredHeight: Double { toolbarZoneHeight + railHeight }

    /// 滚动内容的总宽度。
    public static func contentWidth(cardCount: Int) -> Double {
        leadingPadding + Double(max(0, cardCount)) * cardPitch + trailingPadding
    }

    /// 第 `index` 张卡片中心的横坐标，相对滚动内容左端。
    public static func clipX(index: Int) -> Double {
        leadingPadding + Double(index) * cardPitch + cardPitch / 2
    }

    /// 由种子得到卡片静止时的偏转角，范围 `-maxRestingAngle...maxRestingAngle`。
    ///
    /// 同一个种子永远得到同一个角度，因此卡片不会在重绘或滚动后抖动；
    /// 不同卡片角度各不相同，一排卡片读起来像随手挂上去的，而不是整齐的印刷品。
    public static func restingAngle(seed: UInt32) -> Double {
        let unit = Double(seed % 1_000) / 999
        return (unit * 2 - 1) * maxRestingAngle
    }
}

public enum QRCodeGridPresentation {
    public static let cardMinimumWidth = 238
    public static let cardMaximumWidth = 260
    public static let imageLength = 188
    public static let columnSpacing = 12
    public static let horizontalPadding = 16

    public static func twoColumnsFit(in panelWidth: Double) -> Bool {
        let contentWidth = panelWidth - Double(horizontalPadding * 2)
        let requiredWidth = Double(cardMinimumWidth * 2 + columnSpacing)
        return contentWidth >= requiredWidth
    }
}

public struct HotKey: Codable, Equatable, Sendable {
    public var keyCode: UInt32
    public var modifierFlags: UInt32

    public init(keyCode: UInt32, modifierFlags: UInt32) {
        self.keyCode = keyCode
        self.modifierFlags = modifierFlags
    }

    /// Cleared slot. `keyCode == 0` is physical `A`, so unset uses `.max`.
    public static let unset = HotKey(keyCode: .max, modifierFlags: 0)

    public var isAssigned: Bool { keyCode != .max }

    public static let historyDefault = HotKey(keyCode: 9, modifierFlags: 0x0000_0800 | 0x0008_0000)
    /// ⌘1…⌘5 — paste the corresponding newest clipboard-history record.
    public static let historyItemDefaults = [18, 19, 20, 21, 23].map {
        HotKey(keyCode: UInt32($0), modifierFlags: 0x0010_0000)
    }
    /// ⌘D：仅在历史面板内收藏或取消收藏。
    public static let favoriteDefault = HotKey(keyCode: 2, modifierFlags: 0x0010_0000)
    /// 收藏直贴默认不占用全局快捷键。
    public static let favoriteItemDefaults = Array(repeating: HotKey.unset, count: 5)
    public static let todoDefault = HotKey(keyCode: 17, modifierFlags: 0x0000_0800 | 0x0008_0000)
    /// ⌥⌘P — open the collage window.
    public static let collageDefault = HotKey(keyCode: 35, modifierFlags: 0x0000_0800 | 0x0008_0000)
    /// ⌥⌘S — start region screenshot.
    public static let screenshotDefault = HotKey(keyCode: 1, modifierFlags: 0x0000_0800 | 0x0008_0000)
    /// ⌥⌘O — start region screenshot and open OCR after choosing a region.
    public static let ocrScreenshotDefault = HotKey(keyCode: 31, modifierFlags: 0x0000_0800 | 0x0008_0000)
    /// Global direct-translate screenshot (unset by default).
    public static let translateScreenshotDefault = HotKey.unset
    /// Global direct-record screenshot (unset by default).
    public static let recordScreenshotDefault = HotKey.unset
    /// ⇧⌥⌘P — toggle click-through on all floating screen pins.
    public static let pinClickThroughToggleDefault = HotKey(keyCode: 35, modifierFlags: 0x0002_0000 | 0x0008_0000 | 0x0010_0000)
    /// ⌘P — pin (screenshot annotate / history). Uses NSEvent.command raw value.
    public static let pinDefault = HotKey(keyCode: 35, modifierFlags: 0x0010_0000)
    /// ⌘C — copy screenshot during annotate.
    public static let copyDefault = HotKey(keyCode: 8, modifierFlags: 0x0010_0000)
    /// ⌘S — save screenshot during annotate.
    public static let screenshotSaveDefault = HotKey(keyCode: 1, modifierFlags: 0x0010_0000)
    /// S — start scrolling long screenshot during annotate.
    public static let screenshotLongCaptureDefault = HotKey(keyCode: 1, modifierFlags: 0)
    /// O — toggle OCR panel during annotate.
    public static let screenshotOCRDefault = HotKey(keyCode: 31, modifierFlags: 0)
    /// T — recognize and translate text during annotate.
    public static let screenshotTranslateDefault = HotKey(keyCode: 17, modifierFlags: 0)
    /// R — open region recording popover during annotate.
    public static let screenshotRecordDefault = HotKey(keyCode: 15, modifierFlags: 0)
    /// C — toggle color picker during annotate.
    public static let screenshotColorPickerDefault = HotKey(keyCode: 8, modifierFlags: 0)
    /// `,` — previous remembered screenshot region while selecting.
    public static let previousScreenshotRegionDefault = HotKey(keyCode: 43, modifierFlags: 0)
    /// `.` — next remembered screenshot region while selecting.
    public static let nextScreenshotRegionDefault = HotKey(keyCode: 47, modifierFlags: 0)

    /// Normalized modifier bits used for matching key events (command/option/control/shift only).
    public var normalizedModifierFlags: UInt32 {
        // NSEvent.ModifierFlags: command 0x100000, option 0x80000, control 0x40000, shift 0x20000
        let mask: UInt32 = 0x0010_0000 | 0x0008_0000 | 0x0004_0000 | 0x0002_0000
        return modifierFlags & mask
    }

    public func matches(keyCode eventKeyCode: UInt16, modifierFlags eventModifiers: UInt) -> Bool {
        guard isAssigned, UInt32(eventKeyCode) == keyCode else { return false }
        let eventBits = UInt32(eventModifiers) & (0x0010_0000 | 0x0008_0000 | 0x0004_0000 | 0x0002_0000)
        return eventBits == normalizedModifierFlags
    }

    /// F1–F20 的虚拟键码，按 F 编号排列。
    public static let functionKeyCodes: [UInt32] = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109,
        103, 111, 105, 107, 113, 106, 64, 79, 80, 90
    ]

    /// 功能键离常用键位远，单独按下不会和正常输入冲突，可以不加修饰键。
    public static func isFunctionKey(_ keyCode: UInt32) -> Bool {
        functionKeyCodes.contains(keyCode)
    }

    public func conflicts(with other: HotKey) -> Bool {
        guard isAssigned, other.isAssigned else { return false }
        return keyCode == other.keyCode && normalizedModifierFlags == other.normalizedModifierFlags
    }

    public static func normalizedHistoryItemHotKeys(_ hotKeys: [HotKey]) -> [HotKey] {
        var result = Array(hotKeys.prefix(historyItemDefaults.count))
        if result.count < historyItemDefaults.count {
            result.append(contentsOf: historyItemDefaults.dropFirst(result.count))
        }
        return result
    }

    /// 收藏快捷键始终保留五个槽位，缺少的槽位补为空。
    public static func normalizedFavoriteItemHotKeys(_ hotKeys: [HotKey]) -> [HotKey] {
        Array((hotKeys + favoriteItemDefaults).prefix(favoriteItemDefaults.count))
    }
}

public enum HotKeyScope: Equatable, Sendable {
    case global
    case inPanel
    case screenshotPanel
}

public enum HotKeySlot: Equatable, Sendable {
    case history
    case todo
    case collage
    case screenshot
    case ocrScreenshot
    case translateScreenshot
    case recordScreenshot
    case pin
    case copy
    case previousScreenshotRegion
    case nextScreenshotRegion
    case quickAction(UUID)
    case screenshotQuickPreset(UUID)
    case favorite
    case screenshotSave
    case screenshotLongCapture
    case screenshotOCR
    case screenshotTranslate
    case screenshotRecord
    case screenshotColorPicker
    case pinClickThroughToggle
    case pasteQueueNext
    case pastePlainText
    case openSettings

    /// Screenshot is never stolen by another slot.
    public var isProtected: Bool { self == .screenshot }

    public var scope: HotKeyScope {
        switch self {
        case .history, .todo, .collage, .screenshot, .ocrScreenshot,
             .translateScreenshot, .recordScreenshot,
             .quickAction, .screenshotQuickPreset, .pinClickThroughToggle, .pasteQueueNext, .pastePlainText,
             .openSettings:
            .global
        case .pin, .favorite:
            .inPanel
        case .copy, .previousScreenshotRegion, .nextScreenshotRegion,
             .screenshotSave, .screenshotLongCapture, .screenshotOCR,
             .screenshotTranslate, .screenshotRecord, .screenshotColorPicker:
            .screenshotPanel
        }
    }

    public var settingsTitle: String {
        switch self {
        case .history: L("历史", "History")
        case .todo: L("待办", "Todos")
        case .collage: L("拼图", "Collage")
        case .screenshot: L("截图", "Screenshot")
        case .ocrScreenshot: L("截图 OCR", "Screenshot OCR")
        case .translateScreenshot: L("截图翻译", "Screenshot Translate")
        case .recordScreenshot: L("区域录屏（全局）", "Screenshot Record")
        case .pin: L("贴图", "Pin")
        case .copy: L("复制", "Copy")
        case .previousScreenshotRegion: L("上一截图区域", "Prev Region")
        case .nextScreenshotRegion: L("下一截图区域", "Next Region")
        case .quickAction: L("快速操作", "Quick Action")
        case .screenshotQuickPreset: L("截图预设", "Screenshot Preset")
        case .favorite: L("收藏／取消收藏", "Favorite")
        case .screenshotSave: L("保存图片", "Save Screenshot")
        case .screenshotLongCapture: L("长截图", "Long Screenshot")
        case .screenshotOCR: L("文字识别（OCR）", "OCR Text")
        case .screenshotTranslate: L("翻译选区文字", "Translate Text")
        case .screenshotRecord: L("区域录屏", "Record Region")
        case .screenshotColorPicker: L("取色器", "Color Picker")
        case .pinClickThroughToggle: L("切换贴图穿透", "Toggle Pin Click-Through")
        case .pasteQueueNext: L("顺序粘贴下一条", "Paste Next in Queue")
        case .pastePlainText: L("粘贴为纯文本", "Paste as Plain Text")
        case .openSettings: L("打开设置", "Open Settings")
        }
    }
}

public struct HotKeyAssignmentSet: Equatable, Sendable {
    public var history: HotKey
    public var todo: HotKey
    public var collage: HotKey
    public var screenshot: HotKey
    public var ocrScreenshot: HotKey
    public var translateScreenshot: HotKey
    public var recordScreenshot: HotKey
    public var pin: HotKey
    public var copy: HotKey
    public var previousScreenshotRegion: HotKey
    public var nextScreenshotRegion: HotKey
    /// 动态快速操作槽位使用规则 ID 定位。
    public var quickActions: [QuickActionBinding]
    /// 快速截图预设槽位使用预设 ID 定位。
    public var screenshotQuickPresets: [ScreenshotQuickPreset]
    public var favorite: HotKey
    public var screenshotSave: HotKey
    public var screenshotLongCapture: HotKey
    public var screenshotOCR: HotKey
    public var screenshotTranslate: HotKey
    public var screenshotRecord: HotKey
    public var screenshotColorPicker: HotKey
    public var pinClickThroughToggle: HotKey
    public var pasteQueueNext: HotKey
    public var pastePlainText: HotKey
    public var openSettings: HotKey

    public init(
        history: HotKey,
        todo: HotKey,
        collage: HotKey,
        screenshot: HotKey,
        ocrScreenshot: HotKey,
        translateScreenshot: HotKey = .translateScreenshotDefault,
        recordScreenshot: HotKey = .recordScreenshotDefault,
        pin: HotKey,
        copy: HotKey,
        previousScreenshotRegion: HotKey,
        nextScreenshotRegion: HotKey,
        quickActions: [QuickActionBinding],
        screenshotQuickPresets: [ScreenshotQuickPreset] = [],
        favorite: HotKey = .favoriteDefault,
        screenshotSave: HotKey = .screenshotSaveDefault,
        screenshotLongCapture: HotKey = .screenshotLongCaptureDefault,
        screenshotOCR: HotKey = .screenshotOCRDefault,
        screenshotTranslate: HotKey = .screenshotTranslateDefault,
        screenshotRecord: HotKey = .screenshotRecordDefault,
        screenshotColorPicker: HotKey = .screenshotColorPickerDefault,
        pinClickThroughToggle: HotKey = .pinClickThroughToggleDefault,
        pasteQueueNext: HotKey = .unset,
        pastePlainText: HotKey = .unset,
        openSettings: HotKey = .unset
    ) {
        self.history = history
        self.todo = todo
        self.collage = collage
        self.screenshot = screenshot
        self.ocrScreenshot = ocrScreenshot
        self.translateScreenshot = translateScreenshot
        self.recordScreenshot = recordScreenshot
        self.pin = pin
        self.copy = copy
        self.previousScreenshotRegion = previousScreenshotRegion
        self.nextScreenshotRegion = nextScreenshotRegion
        self.quickActions = quickActions
        self.screenshotQuickPresets = screenshotQuickPresets
        self.favorite = favorite
        self.screenshotSave = screenshotSave
        self.screenshotLongCapture = screenshotLongCapture
        self.screenshotOCR = screenshotOCR
        self.screenshotTranslate = screenshotTranslate
        self.screenshotRecord = screenshotRecord
        self.screenshotColorPicker = screenshotColorPicker
        self.pinClickThroughToggle = pinClickThroughToggle
        self.pasteQueueNext = pasteQueueNext
        self.pastePlainText = pastePlainText
        self.openSettings = openSettings
    }

    public static func from(settings: AppSettings) -> HotKeyAssignmentSet {
        HotKeyAssignmentSet(
            history: settings.historyHotKey,
            todo: settings.todoHotKey,
            collage: settings.collageHotKey,
            screenshot: settings.screenshotHotKey,
            ocrScreenshot: settings.ocrScreenshotHotKey,
            translateScreenshot: settings.translateScreenshotHotKey,
            recordScreenshot: settings.recordScreenshotHotKey,
            pin: settings.pinHotKey,
            copy: settings.copyHotKey,
            previousScreenshotRegion: settings.previousScreenshotRegionHotKey,
            nextScreenshotRegion: settings.nextScreenshotRegionHotKey,
            quickActions: settings.quickActions,
            screenshotQuickPresets: settings.screenshotQuickPresets,
            favorite: settings.favoriteHotKey,
            screenshotSave: settings.screenshotSaveHotKey,
            screenshotLongCapture: settings.screenshotLongCaptureHotKey,
            screenshotOCR: settings.screenshotOCRHotKey,
            screenshotTranslate: settings.screenshotTranslateHotKey,
            screenshotRecord: settings.screenshotRecordHotKey,
            screenshotColorPicker: settings.screenshotColorPickerHotKey,
            pinClickThroughToggle: settings.pinClickThroughToggleHotKey,
            pasteQueueNext: settings.pasteQueueNextHotKey,
            pastePlainText: settings.pastePlainTextHotKey,
            openSettings: settings.openSettingsHotKey
        )
    }

    public var allSlots: [HotKeySlot] {
        [
            .screenshot, .ocrScreenshot, .translateScreenshot, .recordScreenshot,
            .history, .todo, .collage,
            .pin, .copy, .previousScreenshotRegion, .nextScreenshotRegion
        ] + quickActions.map { .quickAction($0.id) }
            + screenshotQuickPresets.map { .screenshotQuickPreset($0.id) } + [
            .favorite,
            .screenshotSave, .screenshotLongCapture, .screenshotOCR,
            .screenshotRecord, .screenshotColorPicker,
            .pinClickThroughToggle,
            .pasteQueueNext,
            .pastePlainText,
            .openSettings,
            .screenshotTranslate
        ]
    }

    public func hotKey(for slot: HotKeySlot) -> HotKey {
        switch slot {
        case .history: return history
        case .todo: return todo
        case .collage: return collage
        case .screenshot: return screenshot
        case .ocrScreenshot: return ocrScreenshot
        case .translateScreenshot: return translateScreenshot
        case .recordScreenshot: return recordScreenshot
        case .pin: return pin
        case .copy: return copy
        case .previousScreenshotRegion: return previousScreenshotRegion
        case .nextScreenshotRegion: return nextScreenshotRegion
        case .quickAction(let id):
            return quickActions.first { $0.id == id }?.hotKey ?? .unset
        case .screenshotQuickPreset(let id):
            return screenshotQuickPresets.first { $0.id == id }?.assignedHotKey ?? .unset
        case .favorite: return favorite
        case .screenshotSave: return screenshotSave
        case .screenshotLongCapture: return screenshotLongCapture
        case .screenshotOCR: return screenshotOCR
        case .screenshotTranslate: return screenshotTranslate
        case .screenshotRecord: return screenshotRecord
        case .screenshotColorPicker: return screenshotColorPicker
        case .pinClickThroughToggle: return pinClickThroughToggle
        case .pasteQueueNext: return pasteQueueNext
        case .pastePlainText: return pastePlainText
        case .openSettings: return openSettings
        }
    }

    public mutating func set(_ hotKey: HotKey, for slot: HotKeySlot) {
        switch slot {
        case .history: history = hotKey
        case .todo: todo = hotKey
        case .collage: collage = hotKey
        case .screenshot: screenshot = hotKey
        case .ocrScreenshot: ocrScreenshot = hotKey
        case .translateScreenshot: translateScreenshot = hotKey
        case .recordScreenshot: recordScreenshot = hotKey
        case .pin: pin = hotKey
        case .copy: copy = hotKey
        case .previousScreenshotRegion: previousScreenshotRegion = hotKey
        case .nextScreenshotRegion: nextScreenshotRegion = hotKey
        case .quickAction(let id):
            if let index = quickActions.firstIndex(where: { $0.id == id }) {
                quickActions[index].hotKey = hotKey
            }
        case .screenshotQuickPreset(let id):
            if let index = screenshotQuickPresets.firstIndex(where: { $0.id == id }) {
                screenshotQuickPresets[index].hotKey = hotKey.isAssigned ? hotKey : nil
            }
        case .favorite: favorite = hotKey
        case .screenshotSave: screenshotSave = hotKey
        case .screenshotLongCapture: screenshotLongCapture = hotKey
        case .screenshotOCR: screenshotOCR = hotKey
        case .screenshotTranslate: screenshotTranslate = hotKey
        case .screenshotRecord: screenshotRecord = hotKey
        case .screenshotColorPicker: screenshotColorPicker = hotKey
        case .pinClickThroughToggle: pinClickThroughToggle = hotKey
        case .pasteQueueNext: pasteQueueNext = hotKey
        case .pastePlainText: pastePlainText = hotKey
        case .openSettings: openSettings = hotKey
        }
    }

    /// 冲突反馈展示规则含义，不展示内部 ID。
    public func settingsTitle(for slot: HotKeySlot) -> String {
        if case .quickAction(let id) = slot {
            return quickActions.first { $0.id == id }?.title ?? slot.settingsTitle
        }
        if case .screenshotQuickPreset(let id) = slot {
            return screenshotQuickPresets.first { $0.id == id }?.displayTitle ?? slot.settingsTitle
        }
        return slot.settingsTitle
    }

    public func occupiedSlots(matching candidate: HotKey) -> [HotKeySlot] {
        allSlots.filter { self.hotKey(for: $0).conflicts(with: candidate) }
    }
}

public struct HotKeyAssignResult: Equatable, Sendable {
    public var set: HotKeyAssignmentSet
    public var cleared: [HotKeySlot]
    public var rejected: Bool
    public var blockedBy: HotKeySlot?
}

public enum HotKeyAssignmentPolicy {
    /// Last write wins, except screenshot cannot be taken by another slot.
    public static func assign(
        _ hotKey: HotKey,
        to slot: HotKeySlot,
        in set: HotKeyAssignmentSet
    ) -> HotKeyAssignResult {
        var next = set
        if !hotKey.isAssigned {
            next.set(.unset, for: slot)
            return HotKeyAssignResult(set: next, cleared: [], rejected: false, blockedBy: nil)
        }
        let occupants = next.occupiedSlots(matching: hotKey).filter { $0 != slot }
        if !slot.isProtected, let blockedBy = occupants.first(where: \.isProtected) {
            return HotKeyAssignResult(set: set, cleared: [], rejected: true, blockedBy: blockedBy)
        }
        next.set(hotKey, for: slot)
        var cleared: [HotKeySlot] = []
        for occupant in occupants where !occupant.isProtected {
            next.set(.unset, for: occupant)
            cleared.append(occupant)
        }
        return HotKeyAssignResult(set: next, cleared: cleared, rejected: false, blockedBy: nil)
    }

    /// Load/apply safety net: screenshot stays, colliding slots are cleared.
    public static func sanitizeLoaded(_ set: HotKeyAssignmentSet) -> (set: HotKeyAssignmentSet, cleared: [HotKeySlot]) {
        var next = set
        var used: [HotKeyConflictPolicy.Token] = []
        var cleared: [HotKeySlot] = []
        for slot in set.allSlots {
            let current = next.hotKey(for: slot)
            guard current.isAssigned else { continue }
            let token = HotKeyConflictPolicy.token(current)
            if used.contains(token) {
                next.set(.unset, for: slot)
                cleared.append(slot)
            } else {
                used.append(token)
            }
        }
        return (next, cleared)
    }
}

public enum HotKeyConflictPolicy {
    public static func areDistinct(_ hotKeys: [HotKey]) -> Bool {
        let assigned = hotKeys.filter(\.isAssigned)
        return Set(assigned.map(token)).count == assigned.count
    }

    struct Token: Hashable {
        let keyCode: UInt32
        let modifiers: UInt32
    }

    static func token(_ hotKey: HotKey) -> Token {
        Token(keyCode: hotKey.keyCode, modifiers: hotKey.normalizedModifierFlags)
    }
}
