import Foundation

public enum PersistentDatabaseError: Error, Equatable {
    case unsupportedSchemaVersion(Int)
}

public struct PersistentClipboardRecord: Codable, Equatable, Sendable {
    public var id: UUID
    public var kindRawValue: String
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
    /// 旧数据缺少此字段时默认未收藏。
    public var favoritedAt: Date?
    public var ocrText: String?
    public var ocrIndexedAt: Date?
    public var hasRichText: Bool?

    public init(record: ClipboardRecord) {
        id = record.id
        kindRawValue = record.kind.rawValue
        preview = record.preview
        text = record.text
        urlString = record.urlString
        imagePath = record.imagePath
        sourceApplicationName = record.sourceApplicationName
        sourceApplicationBundleIdentifier = record.sourceApplicationBundleIdentifier
        sourceDevice = record.sourceDevice
        contentHash = record.contentHash
        createdAt = record.createdAt
        lastUsedAt = record.lastUsedAt
        favoritedAt = record.favoritedAt
        ocrText = record.ocrText
        ocrIndexedAt = record.ocrIndexedAt
        hasRichText = record.hasRichText ? true : nil
    }

    public var domainRecord: ClipboardRecord {
        ClipboardRecord(
            id: id,
            kind: ClipboardKind(rawValue: kindRawValue) ?? .text,
            preview: preview,
            text: text,
            urlString: urlString,
            imagePath: imagePath,
            sourceApplicationName: sourceApplicationName,
            sourceApplicationBundleIdentifier: sourceApplicationBundleIdentifier,
            sourceDevice: sourceDevice,
            contentHash: contentHash,
            createdAt: createdAt,
            lastUsedAt: lastUsedAt,
            favoritedAt: favoritedAt,
            ocrText: ocrText,
            ocrIndexedAt: ocrIndexedAt,
            hasRichText: hasRichText ?? false
        )
    }
}

public struct PersistentTodoItem: Codable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var detail: String
    public var isCompleted: Bool
    public var categoryPath: String
    public var externalLinkString: String?
    public var priorityRawValue: String
    public var dueDate: Date?
    public var sourceRecordID: UUID?
    public var createdAt: Date

    public init(todo: TodoItem) {
        id = todo.id
        title = todo.title
        detail = todo.detail
        isCompleted = todo.isCompleted
        categoryPath = todo.categoryPath
        externalLinkString = todo.externalLinkString
        priorityRawValue = todo.priority.rawValue
        dueDate = todo.dueDate
        sourceRecordID = todo.sourceRecordID
        createdAt = todo.createdAt
    }

    public var domainTodo: TodoItem {
        TodoItem(
            id: id,
            title: title,
            detail: detail,
            isCompleted: isCompleted,
            categoryPath: categoryPath,
            externalLinkString: externalLinkString,
            priority: TodoPriority(rawValue: priorityRawValue) ?? .normal,
            dueDate: dueDate,
            sourceRecordID: sourceRecordID,
            createdAt: createdAt
        )
    }
}

public struct PersistentQRCodeRecord: Codable, Equatable, Sendable {
    public var id: UUID
    public var content: String
    public var imagePath: String
    public var sourceRecordID: UUID?
    public var createdAt: Date

    public init(record: QRCodeRecord) {
        id = record.id
        content = record.content
        imagePath = record.imagePath
        sourceRecordID = record.sourceRecordID
        createdAt = record.createdAt
    }

    public var domainRecord: QRCodeRecord {
        QRCodeRecord(
            id: id,
            content: content,
            imagePath: imagePath,
            sourceRecordID: sourceRecordID,
            createdAt: createdAt
        )
    }
}

public struct PersistentSettings: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var historyLimits: ClipboardHistoryLimits
    /// Legacy fields remain encoded for one release so older PastePlus builds can still read
    /// settings if a user rolls back.  New builds prefer `historyLimits`.
    public var retentionDays: Int
    public var isMonitoringPaused: Bool
    public var autoHidePanels: Bool
    /// 在菜单栏显示 PastePlus 图标；旧版本配置缺失时默认开启。
    public var showMenuBarIcon: Bool
    public var maxImageBytes: Int
    public var historyHotKey: HotKey
    /// 新版统一规则；旧直贴字段仅供回退版本读取。
    public var quickActions: [QuickActionBinding]
    public var historyItemHotKeys: [HotKey]
    public var favoriteHotKey: HotKey
    public var favoriteItemHotKeys: [HotKey]
    public var todoHotKey: HotKey
    public var collageHotKey: HotKey
    public var screenshotHotKey: HotKey
    public var ocrScreenshotHotKey: HotKey
    public var translateScreenshotHotKey: HotKey
    public var recordScreenshotHotKey: HotKey
    public var pinHotKey: HotKey
    public var copyHotKey: HotKey
    public var screenshotSaveHotKey: HotKey
    public var screenshotLongCaptureHotKey: HotKey
    public var screenshotOCRHotKey: HotKey
    public var screenshotTranslateHotKey: HotKey
    public var screenshotRecordHotKey: HotKey
    public var screenshotColorPickerHotKey: HotKey
    public var previousScreenshotRegionHotKey: HotKey
    public var nextScreenshotRegionHotKey: HotKey
    public var recentScreenshotRegions: ScreenshotRegionMemory
    public var rememberScreenshotScreen: Bool
    public var pickedColorFormat: PickedColorFormat
    public var favoriteCollageTemplateIDs: [String]
    public var collageStyle: CollageStyle
    public var collageExportScale: CollageExportScale
    public var lastCollageTemplateID: String
    public var screenshotStyle: ScreenshotStyle
    /// 快速截图预设列表；旧版本配置缺失时为空数组。
    public var screenshotQuickPresets: [ScreenshotQuickPreset]
    /// 启动时恢复上次未关闭的屏幕贴图；旧版本配置缺失时默认为 true。
    public var restorePinsOnLaunch: Bool
    /// 全局切换贴图鼠标穿透快捷键（默认 ⇧⌥⌘P）。
    public var pinClickThroughToggleHotKey: HotKey
    /// Default directory for exported images and downloads; empty falls back to system Downloads.
    public var exportDirectoryPath: String
    /// Preferred file format when saving or downloading images; missing or unknown falls back to `.png`.
    public var imageExportFormat: ImageExportFormat
    /// Default directory for exported Markdown collection folders; empty falls back to system Downloads.
    public var markdownExportDirectoryPath: String
    public var screenRecordSettings: ScreenRecordSettings
    public var theme: AppTheme
    /// 主题形态（第一层）；旧版本配置缺失时从 `theme` 迁移。
    public var themeStyle: ThemeStyle
    /// 每个主题形态对应的配色选择（第二层），键为 `ThemeStyle.rawValue`，值为 `ThemeColorSelection.rawValue`。
    public var themePalettes: [String: String]
    /// 界面语言；旧版本配置缺失该字段时回落到跟随系统。
    public var language: AppLanguage
    /// 历史面板形态；旧版本配置缺失该字段时回落到标准卡片栏。
    public var historyPanelStyle: HistoryPanelStyle
    /// 面板贴靠边缘；旧版本配置缺失时回落到历史在底部、待办在右侧。
    public var historyPanelPlacement: HistoryPanelPlacement
    public var todoPanelPlacement: TodoPanelPlacement
    /// 每个半透明主题的表面不透明度，键是主题的 rawValue；旧版本没有这个字段。
    public var themeSurfaceSolidity: [String: Double]
    /// 每个半透明主题形态的表面不透明度，键是 `ThemeStyle.rawValue`；旧版本缺失时从 `themeSurfaceSolidity` 迁移。
    public var themeStyleSurfaceSolidity: [String: Double]
    /// 每个主题形态的通用表面不透明度（0.50–1.0），键是 `ThemeStyle.rawValue`。
    public var themeStyleSurfaceOpacity: [String: Double]
    /// macOS 26+ 流光玻璃是否优先使用系统原生液态玻璃材质；旧版本配置缺失时默认开启。
    public var prefersNativeLiquidGlass: Bool
    /// 晾衣架横杆软硬度覆盖值（nil = 跟随形态默认）。
    public var clotheslineRailSoftness: Double?
    /// 历史面板自定义背景图配置；旧版本缺失时默认关闭。
    public var panelBackdrop: PanelBackdropSettings
    /// 操作音效反馈配置；旧版本缺失时默认关闭。
    public var soundFeedback: SoundFeedbackSettings
    /// 跨设备同步的开关；旧版本缺失时用默认值（没有加入同步空间时不起作用）。
    public var sync: SyncSettings
    /// 历史面板自定义标签页配置；旧版本缺失时回落到默认全部显示。
    public var historyTabs: HistoryTabSettings
    /// 粘贴历史记录后保持列表原位；旧版本缺失时默认关闭（粘贴后移到首位）。
    public var keepHistoryOrderAfterPaste: Bool
    /// 待办快捷键在历史面板内打开待办标签页；旧版本缺失时默认关闭。
    public var openTodoInHistoryPanel: Bool
    /// 上次历史面板停留的标签页；旧版本缺失或未知值时为 nil。
    public var lastHistoryTab: HistoryFilter?
    /// 跨端设置引导状态；旧版本配置缺失时由启动对账填充。
    public var settingsGuidance: SettingsGuidance
    /// 非持久化标记：记录本次解码的 JSON 是否实际包含 `settingsGuidance` 字段。
    public var hasPersistedSettingsGuidance: Bool
    /// 剪贴板图片后台离线 OCR 索引开关；旧版本缺失时默认开启。
    public var indexClipboardImagesWithOCR: Bool
    /// 顺序粘贴队列粘贴下一条的全局快捷键；旧版本缺失时默认未分配。
    public var pasteQueueNextHotKey: HotKey
    /// 将当前剪贴板去除格式后直接粘贴为纯文本的全局快捷键；旧版本缺失时默认未分配。
    public var pastePlainTextHotKey: HotKey
    /// 打开设置窗口的全局快捷键；旧版本缺失时默认未分配。
    public var openSettingsHotKey: HotKey
    /// 自定义 AI Agent 列表；旧版本缺失时为空。
    public var customAgentDescriptors: [AgentDescriptor]
    /// 默认外发目标 Agent ID；旧版本缺失时默认为 `claude-desktop`。
    public var preferredOutboundAgentID: String
    /// 发送图片给 AI 的长边像素上限；旧版本缺失时默认为 1600。
    public var agentImageMaxPixelEdge: Int
    /// 是否启用生产级 `pasteplus` CLI / MCP 入站服务；旧版本缺失时默认关闭。
    public var enableAgentCLI: Bool
    /// AI 模型端点配置列表；旧版本缺失时为空。
    public var agentEndpoints: [ModelEndpointConfiguration]
    /// 当前激活的模型端点 ID；旧版本缺失时为空。
    public var activeAgentProviderID: String
    /// 各本机 CLI 的默认模型与思考强度；旧版本缺失时为空。
    public var localAgentCLIPreferences: [LocalAgentCLIPreference]
    /// 向模型执行画面辅助任务时是否附带图像；旧版本缺失时默认开启。
    public var sendImageToAgent: Bool
    /// 是否已确认首次远程模型隐私提示；旧版本缺失时默认未确认。
    public var hasAcceptedRemoteAgentPrivacyNotice: Bool
    /// 截图翻译使用的模型端点 ID；空字符串或缺失表示系统离线翻译。
    public var screenshotTranslationProviderID: String
    /// Retained for rollback compatibility with builds that predate named themes.
    public var appearance: AppAppearance

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case historyLimits
        case retentionDays
        case isMonitoringPaused
        case autoHidePanels
        case showMenuBarIcon
        case maxImageBytes
        case historyHotKey
        case quickActions
        case historyItemHotKeys
        case favoriteHotKey
        case favoriteItemHotKeys
        case todoHotKey
        case collageHotKey
        case screenshotHotKey
        case ocrScreenshotHotKey
        case translateScreenshotHotKey
        case recordScreenshotHotKey
        case pinHotKey
        case copyHotKey
        case screenshotSaveHotKey
        case screenshotLongCaptureHotKey
        case screenshotOCRHotKey
        case screenshotTranslateHotKey
        case screenshotRecordHotKey
        case screenshotColorPickerHotKey
        case previousScreenshotRegionHotKey
        case nextScreenshotRegionHotKey
        case recentScreenshotRegions
        case rememberScreenshotScreen
        case pickedColorFormat
        case favoriteCollageTemplateIDs
        case collageStyle
        case collageExportScale
        case lastCollageTemplateID
        case screenshotStyle
        case screenshotQuickPresets
        case restorePinsOnLaunch
        case pinClickThroughToggleHotKey
        case exportDirectoryPath
        case imageExportFormat
        case markdownExportDirectoryPath
        case screenRecordSettings
        case theme
        case themeStyle
        case themePalettes
        case language
        case historyPanelStyle
        case historyPanelPlacement
        case todoPanelPlacement
        case themeSurfaceSolidity
        case themeStyleSurfaceSolidity
        case themeStyleSurfaceOpacity
        case prefersNativeLiquidGlass
        case clotheslineRailSoftness
        case panelBackdrop
        case soundFeedback
        case sync
        case historyTabs
        case keepHistoryOrderAfterPaste
        case openTodoInHistoryPanel
        case lastHistoryTab
        case settingsGuidance
        case indexClipboardImagesWithOCR
        case pasteQueueNextHotKey
        case pastePlainTextHotKey
        case openSettingsHotKey
        case customAgentDescriptors
        case preferredOutboundAgentID
        case agentImageMaxPixelEdge
        case enableAgentCLI
        case agentEndpoints
        case activeAgentProviderID
        case localAgentCLIPreferences
        case sendImageToAgent
        case hasAcceptedRemoteAgentPrivacyNotice
        case screenshotTranslationProviderID
        case appearance
    }

    public init(settings: AppSettings = AppSettings()) {
        schemaVersion = Self.currentSchemaVersion
        historyLimits = settings.historyLimits
        retentionDays = settings.retentionDays
        isMonitoringPaused = settings.isMonitoringPaused
        autoHidePanels = settings.autoHidePanels
        showMenuBarIcon = settings.showMenuBarIcon
        maxImageBytes = settings.maxImageBytes
        historyHotKey = settings.historyHotKey
        quickActions = settings.quickActions
        historyItemHotKeys = (1...5).map {
            QuickActionBinding.pasteHotKey(source: .all, position: $0, in: settings.quickActions)
        }
        favoriteHotKey = settings.favoriteHotKey
        favoriteItemHotKeys = (1...5).map {
            QuickActionBinding.pasteHotKey(source: .favorites, position: $0, in: settings.quickActions)
        }
        todoHotKey = settings.todoHotKey
        collageHotKey = settings.collageHotKey
        screenshotHotKey = settings.screenshotHotKey
        ocrScreenshotHotKey = settings.ocrScreenshotHotKey
        translateScreenshotHotKey = settings.translateScreenshotHotKey
        recordScreenshotHotKey = settings.recordScreenshotHotKey
        pinHotKey = settings.pinHotKey
        copyHotKey = settings.copyHotKey
        screenshotSaveHotKey = settings.screenshotSaveHotKey
        screenshotLongCaptureHotKey = settings.screenshotLongCaptureHotKey
        screenshotOCRHotKey = settings.screenshotOCRHotKey
        screenshotTranslateHotKey = settings.screenshotTranslateHotKey
        screenshotRecordHotKey = settings.screenshotRecordHotKey
        screenshotColorPickerHotKey = settings.screenshotColorPickerHotKey
        previousScreenshotRegionHotKey = settings.previousScreenshotRegionHotKey
        nextScreenshotRegionHotKey = settings.nextScreenshotRegionHotKey
        recentScreenshotRegions = settings.recentScreenshotRegions
        rememberScreenshotScreen = settings.rememberScreenshotScreen
        pickedColorFormat = settings.pickedColorFormat
        favoriteCollageTemplateIDs = settings.favoriteCollageTemplateIDs
        collageStyle = settings.collageStyle
        collageExportScale = settings.collageExportScale
        lastCollageTemplateID = settings.lastCollageTemplateID
        screenshotStyle = settings.screenshotStyle
        screenshotQuickPresets = settings.screenshotQuickPresets
        restorePinsOnLaunch = settings.restorePinsOnLaunch
        pinClickThroughToggleHotKey = settings.pinClickThroughToggleHotKey
        exportDirectoryPath = settings.exportDirectoryPath
        imageExportFormat = settings.imageExportFormat
        markdownExportDirectoryPath = settings.markdownExportDirectoryPath
        screenRecordSettings = settings.screenRecordSettings
        theme = settings.theme
        themeStyle = settings.themeStyle
        var encodedPalettes: [String: String] = [:]
        for (style, selection) in settings.themePalettes {
            encodedPalettes[style.rawValue] = style.normalizedSelection(selection).rawValue
        }
        encodedPalettes[settings.themeStyle.rawValue] = settings.themeColorSelection.rawValue
        themePalettes = encodedPalettes
        language = settings.language
        historyPanelStyle = settings.historyPanelStyle
        historyPanelPlacement = settings.historyPanelPlacement
        todoPanelPlacement = settings.todoPanelPlacement
        themeSurfaceSolidity = Dictionary(
            uniqueKeysWithValues: settings.themeSurfaceSolidity.map { ($0.key.rawValue, ThemeSurfaceOpacity.clamped($0.value)) }
        )
        themeStyleSurfaceSolidity = Dictionary(
            uniqueKeysWithValues: settings.themeStyleSurfaceSolidity.map { ($0.key.rawValue, ThemeSurfaceOpacity.clamped($0.value)) }
        )
        themeStyleSurfaceOpacity = Dictionary(
            uniqueKeysWithValues: settings.themeStyleSurfaceOpacity.map {
                (
                    $0.key.rawValue,
                    ThemeSurfaceOpacity.clampedOpacity(
                        $0.value,
                        for: $0.key,
                        allowsNativeLiquidGlass: $0.key == .glass
                    )
                )
            }
        )
        prefersNativeLiquidGlass = settings.prefersNativeLiquidGlass
        clotheslineRailSoftness = settings.clotheslineRailSoftness.map { ClotheslineRailSoftness.clamped($0) }
        panelBackdrop = settings.panelBackdrop.clamped()
        soundFeedback = settings.soundFeedback.clamped()
        sync = settings.sync
        let normalizedHistoryTabs = settings.historyTabs.normalized()
        historyTabs = normalizedHistoryTabs
        keepHistoryOrderAfterPaste = settings.keepHistoryOrderAfterPaste
        openTodoInHistoryPanel = normalizedHistoryTabs.containsTodos ? settings.openTodoInHistoryPanel : false
        lastHistoryTab = settings.lastHistoryTab
        settingsGuidance = settings.settingsGuidance
        hasPersistedSettingsGuidance = true
        indexClipboardImagesWithOCR = settings.indexClipboardImagesWithOCR
        pasteQueueNextHotKey = settings.pasteQueueNextHotKey
        pastePlainTextHotKey = settings.pastePlainTextHotKey
        openSettingsHotKey = settings.openSettingsHotKey
        customAgentDescriptors = settings.customAgentDescriptors
        preferredOutboundAgentID = settings.preferredOutboundAgentID
        agentImageMaxPixelEdge = settings.agentImageMaxPixelEdge
        enableAgentCLI = settings.enableAgentCLI
        agentEndpoints = settings.agentEndpoints
        activeAgentProviderID = settings.activeAgentProviderID
        localAgentCLIPreferences = settings.localAgentCLIPreferences
        sendImageToAgent = settings.sendImageToAgent
        hasAcceptedRemoteAgentPrivacyNotice = settings.hasAcceptedRemoteAgentPrivacyNotice
        screenshotTranslationProviderID = settings.screenshotTranslationProviderID
        appearance = settings.theme.appearance
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        guard schemaVersion <= Self.currentSchemaVersion else {
            throw PersistentDatabaseError.unsupportedSchemaVersion(schemaVersion)
        }
        let legacyRetentionDays = try container.decodeIfPresent(Int.self, forKey: .retentionDays) ?? 30
        isMonitoringPaused = try container.decodeIfPresent(Bool.self, forKey: .isMonitoringPaused) ?? false
        autoHidePanels = try container.decodeIfPresent(Bool.self, forKey: .autoHidePanels) ?? true
        showMenuBarIcon = (try? container.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon)) ?? true
        let legacyMaxImageBytes = try container.decodeIfPresent(Int.self, forKey: .maxImageBytes) ?? 10 * 1024 * 1024
        let legacyLimits = ClipboardHistoryLimits.legacy(
            retentionDays: legacyRetentionDays,
            maxImageBytes: legacyMaxImageBytes
        )
        let decodedLimits = (try? container.decodeIfPresent(ClipboardHistoryLimits.self, forKey: .historyLimits)) ?? legacyLimits
        historyLimits = (try? decodedLimits.validated()) ?? ClipboardHistoryLimits.legacy(
            retentionDays: legacyRetentionDays,
            maxImageBytes: legacyMaxImageBytes
        )
        retentionDays = historyLimits.retentionDays
        maxImageBytes = Int(min(historyLimits.maximumImageBytes, Int64(Int.max)))
        historyHotKey = try container.decodeIfPresent(HotKey.self, forKey: .historyHotKey) ?? .historyDefault
        historyItemHotKeys = HotKey.normalizedHistoryItemHotKeys(
            try container.decodeIfPresent([HotKey].self, forKey: .historyItemHotKeys)
                ?? HotKey.historyItemDefaults
        )
        favoriteHotKey = try container.decodeIfPresent(HotKey.self, forKey: .favoriteHotKey) ?? .favoriteDefault
        favoriteItemHotKeys = HotKey.normalizedFavoriteItemHotKeys(
            try container.decodeIfPresent([HotKey].self, forKey: .favoriteItemHotKeys) ?? HotKey.favoriteItemDefaults
        )
        quickActions = container.decodeLossyArrayIfPresent(QuickActionBinding.self, forKey: .quickActions)
            ?? QuickActionBinding.migrating(history: historyItemHotKeys, favorites: favoriteItemHotKeys)
        guard Set(quickActions.map(\.id)).count == quickActions.count else {
            throw DecodingError.dataCorruptedError(
                forKey: .quickActions, in: container, debugDescription: L("快速操作 ID 重复", "Duplicate quick action ID")
            )
        }
        todoHotKey = try container.decodeIfPresent(HotKey.self, forKey: .todoHotKey) ?? .todoDefault
        collageHotKey = try container.decodeIfPresent(HotKey.self, forKey: .collageHotKey) ?? .collageDefault
        screenshotHotKey = try container.decodeIfPresent(HotKey.self, forKey: .screenshotHotKey) ?? .screenshotDefault
        ocrScreenshotHotKey = try container.decodeIfPresent(HotKey.self, forKey: .ocrScreenshotHotKey)
            ?? .ocrScreenshotDefault
        translateScreenshotHotKey = try container.decodeIfPresent(HotKey.self, forKey: .translateScreenshotHotKey)
            ?? .translateScreenshotDefault
        recordScreenshotHotKey = try container.decodeIfPresent(HotKey.self, forKey: .recordScreenshotHotKey)
            ?? .recordScreenshotDefault
        pinHotKey = try container.decodeIfPresent(HotKey.self, forKey: .pinHotKey) ?? .pinDefault
        copyHotKey = try container.decodeIfPresent(HotKey.self, forKey: .copyHotKey) ?? .copyDefault
        screenshotSaveHotKey = try container.decodeIfPresent(HotKey.self, forKey: .screenshotSaveHotKey)
            ?? .screenshotSaveDefault
        screenshotLongCaptureHotKey = try container.decodeIfPresent(HotKey.self, forKey: .screenshotLongCaptureHotKey)
            ?? .screenshotLongCaptureDefault
        screenshotOCRHotKey = try container.decodeIfPresent(HotKey.self, forKey: .screenshotOCRHotKey)
            ?? .screenshotOCRDefault
        screenshotTranslateHotKey = try container.decodeIfPresent(HotKey.self, forKey: .screenshotTranslateHotKey)
            ?? .screenshotTranslateDefault
        screenshotRecordHotKey = try container.decodeIfPresent(HotKey.self, forKey: .screenshotRecordHotKey)
            ?? .screenshotRecordDefault
        screenshotColorPickerHotKey = try container.decodeIfPresent(HotKey.self, forKey: .screenshotColorPickerHotKey)
            ?? .screenshotColorPickerDefault
        previousScreenshotRegionHotKey = try container.decodeIfPresent(HotKey.self, forKey: .previousScreenshotRegionHotKey)
            ?? .previousScreenshotRegionDefault
        nextScreenshotRegionHotKey = try container.decodeIfPresent(HotKey.self, forKey: .nextScreenshotRegionHotKey)
            ?? .nextScreenshotRegionDefault
        recentScreenshotRegions = try container.decodeIfPresent(ScreenshotRegionMemory.self, forKey: .recentScreenshotRegions)
            ?? .empty
        rememberScreenshotScreen = try container.decodeIfPresent(Bool.self, forKey: .rememberScreenshotScreen) ?? false
        pickedColorFormat = try container.decodeIfPresent(PickedColorFormat.self, forKey: .pickedColorFormat) ?? .hex
        favoriteCollageTemplateIDs = try container.decodeIfPresent([String].self, forKey: .favoriteCollageTemplateIDs) ?? []
        collageStyle = try container.decodeIfPresent(CollageStyle.self, forKey: .collageStyle) ?? .default
        collageExportScale = try container.decodeIfPresent(CollageExportScale.self, forKey: .collageExportScale) ?? .x2
        lastCollageTemplateID = try container.decodeIfPresent(String.self, forKey: .lastCollageTemplateID)
            ?? CollageTemplateCatalog.default.id
        screenshotStyle = try container.decodeIfPresent(ScreenshotStyle.self, forKey: .screenshotStyle) ?? .default
        let decodedPresets = (try? container.decodeIfPresent([ScreenshotQuickPreset].self, forKey: .screenshotQuickPresets)) ?? []
        var seenPresetIDs: Set<UUID> = []
        screenshotQuickPresets = decodedPresets.filter { seenPresetIDs.insert($0.id).inserted }
        restorePinsOnLaunch = try container.decodeIfPresent(Bool.self, forKey: .restorePinsOnLaunch) ?? true
        pinClickThroughToggleHotKey = try container.decodeIfPresent(HotKey.self, forKey: .pinClickThroughToggleHotKey)
            ?? .pinClickThroughToggleDefault
        exportDirectoryPath = try container.decodeIfPresent(String.self, forKey: .exportDirectoryPath) ?? ""
        imageExportFormat = (try? container.decodeIfPresent(ImageExportFormat.self, forKey: .imageExportFormat)) ?? .png
        markdownExportDirectoryPath = try container.decodeIfPresent(String.self, forKey: .markdownExportDirectoryPath) ?? ""
        screenRecordSettings = try container.decodeIfPresent(ScreenRecordSettings.self, forKey: .screenRecordSettings) ?? .default
        let legacyAppearance = try container.decodeIfPresent(AppAppearance.self, forKey: .appearance) ?? .dark
        let decodedLegacyTheme = try? container.decodeIfPresent(AppTheme.self, forKey: .theme)
        let rawThemeStyle = try? container.decodeIfPresent(String.self, forKey: .themeStyle)
        if let decodedStyle = rawThemeStyle.flatMap(ThemeStyle.init(rawValueOrAlias:)) {
            themeStyle = decodedStyle
            let decodedPalettes = (try? container.decodeIfPresent([String: String].self, forKey: .themePalettes)) ?? [:]
            var normalizedPalettes: [String: String] = [:]
            for (rawKey, rawValue) in decodedPalettes {
                guard let style = ThemeStyle(rawValueOrAlias: rawKey),
                      let selection = ThemeColorSelection(rawValue: rawValue)
                else { continue }
                normalizedPalettes[style.rawValue] = style.normalizedSelection(selection).rawValue
            }
            if normalizedPalettes[decodedStyle.rawValue] == nil {
                normalizedPalettes[decodedStyle.rawValue] = decodedStyle.defaultSelection.rawValue
            }
            themePalettes = normalizedPalettes
            let activeSelection = ThemeColorSelection(rawValue: normalizedPalettes[decodedStyle.rawValue] ?? "")
            let resolvedPalette = decodedStyle.resolvedPalette(for: activeSelection, systemAppearance: .dark)
            theme = AppTheme.legacyApproximation(style: decodedStyle, palette: resolvedPalette)
            appearance = resolvedPalette.appearance
        } else {
            let migratedTheme = decodedLegacyTheme ?? AppTheme(legacyAppearance: legacyAppearance)
            let components = migratedTheme.themeComponents
            theme = migratedTheme
            themeStyle = components.style
            themePalettes = [components.style.rawValue: components.selection.rawValue]
            appearance = migratedTheme.appearance
        }
        language = (try? container.decodeIfPresent(AppLanguage.self, forKey: .language))
            ?? .system
        historyPanelStyle = (try? container.decodeIfPresent(HistoryPanelStyle.self, forKey: .historyPanelStyle))
            ?? .cards
        historyPanelPlacement = (try? container.decodeIfPresent(HistoryPanelPlacement.self, forKey: .historyPanelPlacement))
            ?? .bottom
        todoPanelPlacement = (try? container.decodeIfPresent(TodoPanelPlacement.self, forKey: .todoPanelPlacement))
            ?? .right
        themeSurfaceSolidity = (try? container.decodeIfPresent([String: Double].self, forKey: .themeSurfaceSolidity)) ?? [:]
        if let decodedStyleSolidity = try? container.decodeIfPresent([String: Double].self, forKey: .themeStyleSurfaceSolidity) {
            var migrated: [String: Double] = [:]
            for (rawKey, value) in decodedStyleSolidity {
                guard let style = ThemeStyle(rawValueOrAlias: rawKey) else { continue }
                migrated[style.rawValue] = ThemeSurfaceOpacity.clamped(value)
            }
            themeStyleSurfaceSolidity = migrated
        } else {
            var migrated: [String: Double] = [:]
            for (rawKey, value) in themeSurfaceSolidity {
                guard let legacyTheme = AppTheme(rawValue: rawKey) else { continue }
                migrated[legacyTheme.themeComponents.style.rawValue] = ThemeSurfaceOpacity.clamped(value)
            }
            themeStyleSurfaceSolidity = migrated
        }
        if let decodedStyleOpacity = try? container.decodeIfPresent([String: Double].self, forKey: .themeStyleSurfaceOpacity) {
            var normalized: [String: Double] = [:]
            for (rawKey, value) in decodedStyleOpacity {
                guard let style = ThemeStyle(rawValueOrAlias: rawKey) else { continue }
                normalized[style.rawValue] = ThemeSurfaceOpacity.clampedOpacity(
                    value,
                    for: style,
                    allowsNativeLiquidGlass: style == .glass
                )
            }
            themeStyleSurfaceOpacity = normalized
        } else {
            var migratedOpacity: [String: Double] = [:]
            if let legacyGlassSolidity = themeStyleSurfaceSolidity[ThemeStyle.glass.rawValue],
               legacyGlassSolidity > 0.001
            {
                migratedOpacity[ThemeStyle.glass.rawValue] = ThemeSurfaceOpacity.opacityFromLegacySolidity(
                    legacyGlassSolidity,
                    for: .glass
                )
            }
            themeStyleSurfaceOpacity = migratedOpacity
        }
        prefersNativeLiquidGlass = (try? container.decodeIfPresent(Bool.self, forKey: .prefersNativeLiquidGlass)) ?? true
        clotheslineRailSoftness = (try? container.decodeIfPresent(Double.self, forKey: .clotheslineRailSoftness))
            .map { ClotheslineRailSoftness.clamped($0) }
        panelBackdrop = (try? container.decodeIfPresent(PanelBackdropSettings.self, forKey: .panelBackdrop))?.clamped() ?? .default
        soundFeedback = (try? container.decodeIfPresent(SoundFeedbackSettings.self, forKey: .soundFeedback))?.clamped() ?? .default
        sync = (try? container.decodeIfPresent(SyncSettings.self, forKey: .sync)) ?? .default
        historyTabs = (try? container.decodeIfPresent(HistoryTabSettings.self, forKey: .historyTabs))?.normalized() ?? .default
        keepHistoryOrderAfterPaste = (try? container.decodeIfPresent(Bool.self, forKey: .keepHistoryOrderAfterPaste)) ?? false
        let decodedOpenTodoInHistoryPanel = (try? container.decodeIfPresent(Bool.self, forKey: .openTodoInHistoryPanel)) ?? false
        openTodoInHistoryPanel = historyTabs.containsTodos ? decodedOpenTodoInHistoryPanel : false
        let rawLastHistoryTab = try? container.decodeIfPresent(String.self, forKey: .lastHistoryTab)
        lastHistoryTab = rawLastHistoryTab.flatMap(HistoryFilter.init(rawValue:))
        if let decodedGuidance = try? container.decodeIfPresent(SettingsGuidance.self, forKey: .settingsGuidance) {
            settingsGuidance = decodedGuidance
            hasPersistedSettingsGuidance = true
        } else {
            settingsGuidance = SettingsGuidance()
            hasPersistedSettingsGuidance = false
        }
        indexClipboardImagesWithOCR = (try? container.decodeIfPresent(Bool.self, forKey: .indexClipboardImagesWithOCR)) ?? false
        pasteQueueNextHotKey = (try? container.decodeIfPresent(HotKey.self, forKey: .pasteQueueNextHotKey)) ?? .unset
        pastePlainTextHotKey = (try? container.decodeIfPresent(HotKey.self, forKey: .pastePlainTextHotKey)) ?? .unset
        openSettingsHotKey = (try? container.decodeIfPresent(HotKey.self, forKey: .openSettingsHotKey)) ?? .unset
        customAgentDescriptors = container.decodeLossyArrayIfPresent(
            AgentDescriptor.self,
            forKey: .customAgentDescriptors
        ) ?? []
        preferredOutboundAgentID = (try? container.decodeIfPresent(String.self, forKey: .preferredOutboundAgentID)) ?? "claude-desktop"
        let decodedEdge = (try? container.decodeIfPresent(Int.self, forKey: .agentImageMaxPixelEdge)) ?? 1600
        agentImageMaxPixelEdge = min(max(decodedEdge, 640), 4096)
        enableAgentCLI = (try? container.decodeIfPresent(Bool.self, forKey: .enableAgentCLI)) ?? false
        agentEndpoints = container.decodeLossyArrayIfPresent(
            ModelEndpointConfiguration.self,
            forKey: .agentEndpoints
        ) ?? []
        activeAgentProviderID = (try? container.decodeIfPresent(String.self, forKey: .activeAgentProviderID)) ?? ""
        localAgentCLIPreferences = container.decodeLossyArrayIfPresent(
            LocalAgentCLIPreference.self,
            forKey: .localAgentCLIPreferences
        ) ?? []
        sendImageToAgent = (try? container.decodeIfPresent(Bool.self, forKey: .sendImageToAgent)) ?? true
        hasAcceptedRemoteAgentPrivacyNotice = (try? container.decodeIfPresent(Bool.self, forKey: .hasAcceptedRemoteAgentPrivacyNotice)) ?? false
        screenshotTranslationProviderID = (try? container.decodeIfPresent(String.self, forKey: .screenshotTranslationProviderID)) ?? ""
        appearance = theme.appearance
    }

    public var domainSettings: AppSettings {
        var decodedPalettes: [ThemeStyle: ThemeColorSelection] = [:]
        for (rawKey, rawValue) in themePalettes {
            guard let style = ThemeStyle(rawValueOrAlias: rawKey),
                  let selection = ThemeColorSelection(rawValue: rawValue)
            else { continue }
            decodedPalettes[style] = style.normalizedSelection(selection)
        }
        var decodedStyleSolidity: [ThemeStyle: Double] = [:]
        for (rawKey, value) in themeStyleSurfaceSolidity {
            guard let style = ThemeStyle(rawValueOrAlias: rawKey) else { continue }
            decodedStyleSolidity[style] = ThemeSurfaceOpacity.clamped(value)
        }
        if decodedStyleSolidity.isEmpty && !themeSurfaceSolidity.isEmpty {
            for (rawKey, value) in themeSurfaceSolidity {
                guard let legacyTheme = AppTheme(rawValue: rawKey) else { continue }
                decodedStyleSolidity[legacyTheme.themeComponents.style] = ThemeSurfaceOpacity.clamped(value)
            }
        }
        var decodedStyleOpacity: [ThemeStyle: Double] = [:]
        for (rawKey, value) in themeStyleSurfaceOpacity {
            guard let style = ThemeStyle(rawValueOrAlias: rawKey) else { continue }
            decodedStyleOpacity[style] = ThemeSurfaceOpacity.clampedOpacity(
                value,
                for: style,
                allowsNativeLiquidGlass: style == .glass
            )
        }
        return AppSettings(
            retentionDays: historyLimits.retentionDays,
            isMonitoringPaused: isMonitoringPaused,
            autoHidePanels: autoHidePanels,
            showMenuBarIcon: showMenuBarIcon,
            maxImageBytes: Int(min(historyLimits.maximumImageBytes, Int64(Int.max))),
            historyLimits: historyLimits,
            historyHotKey: historyHotKey,
            quickActions: quickActions,
            favoriteHotKey: favoriteHotKey,
            todoHotKey: todoHotKey,
            collageHotKey: collageHotKey,
            screenshotHotKey: screenshotHotKey,
            ocrScreenshotHotKey: ocrScreenshotHotKey,
            translateScreenshotHotKey: translateScreenshotHotKey,
            recordScreenshotHotKey: recordScreenshotHotKey,
            pinHotKey: pinHotKey,
            copyHotKey: copyHotKey,
            screenshotSaveHotKey: screenshotSaveHotKey,
            screenshotLongCaptureHotKey: screenshotLongCaptureHotKey,
            screenshotOCRHotKey: screenshotOCRHotKey,
            screenshotTranslateHotKey: screenshotTranslateHotKey,
            screenshotRecordHotKey: screenshotRecordHotKey,
            screenshotColorPickerHotKey: screenshotColorPickerHotKey,
            previousScreenshotRegionHotKey: previousScreenshotRegionHotKey,
            nextScreenshotRegionHotKey: nextScreenshotRegionHotKey,
            recentScreenshotRegions: recentScreenshotRegions,
            rememberScreenshotScreen: rememberScreenshotScreen,
            pickedColorFormat: pickedColorFormat,
            favoriteCollageTemplateIDs: favoriteCollageTemplateIDs,
            collageStyle: collageStyle,
            collageExportScale: collageExportScale,
            lastCollageTemplateID: lastCollageTemplateID,
            screenshotStyle: screenshotStyle,
            screenshotQuickPresets: screenshotQuickPresets,
            restorePinsOnLaunch: restorePinsOnLaunch,
            pinClickThroughToggleHotKey: pinClickThroughToggleHotKey,
            exportDirectoryPath: exportDirectoryPath,
            imageExportFormat: imageExportFormat,
            markdownExportDirectoryPath: markdownExportDirectoryPath,
            screenRecordSettings: screenRecordSettings,
            theme: theme,
            themeStyle: themeStyle,
            themeColorSelection: decodedPalettes[themeStyle],
            themePalettes: decodedPalettes,
            themeStyleSurfaceSolidity: decodedStyleSolidity,
            themeStyleSurfaceOpacity: decodedStyleOpacity,
            prefersNativeLiquidGlass: prefersNativeLiquidGlass,
            clotheslineRailSoftness: clotheslineRailSoftness,
            language: language,
            historyPanelStyle: historyPanelStyle,
            historyPanelPlacement: historyPanelPlacement,
            todoPanelPlacement: todoPanelPlacement,
            panelBackdrop: panelBackdrop,
            soundFeedback: soundFeedback.clamped(),
            sync: sync,
            historyTabs: historyTabs,
            keepHistoryOrderAfterPaste: keepHistoryOrderAfterPaste,
            openTodoInHistoryPanel: openTodoInHistoryPanel,
            lastHistoryTab: lastHistoryTab,
            settingsGuidance: settingsGuidance,
            indexClipboardImagesWithOCR: indexClipboardImagesWithOCR,
            pasteQueueNextHotKey: pasteQueueNextHotKey,
            pastePlainTextHotKey: pastePlainTextHotKey,
            openSettingsHotKey: openSettingsHotKey,
            customAgentDescriptors: customAgentDescriptors,
            preferredOutboundAgentID: preferredOutboundAgentID,
            agentImageMaxPixelEdge: agentImageMaxPixelEdge,
            enableAgentCLI: enableAgentCLI,
            agentEndpoints: agentEndpoints,
            activeAgentProviderID: activeAgentProviderID,
            localAgentCLIPreferences: localAgentCLIPreferences,
            sendImageToAgent: sendImageToAgent,
            hasAcceptedRemoteAgentPrivacyNotice: hasAcceptedRemoteAgentPrivacyNotice,
            screenshotTranslationProviderID: screenshotTranslationProviderID
        )
    }
}

public struct PersistentDatabase: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 2

    public var schemaVersion: Int
    public var records: [PersistentClipboardRecord]
    public var todos: [PersistentTodoItem]
    public var qrCodes: [PersistentQRCodeRecord]
    public var settings: PersistentSettings

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case records
        case todos
        case qrCodes
        case settings
    }

    public init(
        schemaVersion: Int = PersistentDatabase.currentSchemaVersion,
        records: [PersistentClipboardRecord] = [],
        todos: [PersistentTodoItem] = [],
        qrCodes: [PersistentQRCodeRecord] = [],
        settings: PersistentSettings = PersistentSettings()
    ) {
        self.schemaVersion = schemaVersion
        self.records = records
        self.todos = todos
        self.qrCodes = qrCodes
        self.settings = settings
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        guard schemaVersion <= Self.currentSchemaVersion else {
            throw PersistentDatabaseError.unsupportedSchemaVersion(schemaVersion)
        }
        records = try container.decodeIfPresent([PersistentClipboardRecord].self, forKey: .records) ?? []
        todos = try container.decodeIfPresent([PersistentTodoItem].self, forKey: .todos) ?? []
        qrCodes = try container.decodeIfPresent([PersistentQRCodeRecord].self, forKey: .qrCodes) ?? []
        settings = try container.decodeIfPresent(PersistentSettings.self, forKey: .settings) ?? PersistentSettings()
    }
}

/// 图片保存/下载导出格式（仅影响保存到文件，不改变剪贴板写入或历史内部存储）。
public enum ImageExportFormat: String, Codable, Sendable, CaseIterable, Equatable, Identifiable {
    case png
    case jpeg
    case heic

    public var id: String { rawValue }

    public var pathExtension: String { rawValue }

    public var displayName: String {
        switch self {
        case .png: return "PNG"
        case .jpeg: return "JPEG"
        case .heic: return "HEIC"
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch raw {
        case "png": self = .png
        case "jpeg", "jpg": self = .jpeg
        case "heic": self = .heic
        default: self = .png
        }
    }

    public func matches(fileExtension: String) -> Bool {
        let normalized = fileExtension
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch self {
        case .png: return normalized == "png"
        case .jpeg: return normalized == "jpeg" || normalized == "jpg"
        case .heic: return normalized == "heic"
        }
    }
}

private struct DiscardedDecodableElement: Decodable {
    init(from decoder: Decoder) throws {}
}

private extension KeyedDecodingContainer {
    func decodeLossyArrayIfPresent<Element: Decodable>(
        _ type: Element.Type,
        forKey key: Key
    ) -> [Element]? {
        guard contains(key) else { return nil }
        if (try? decodeNil(forKey: key)) == true {
            return nil
        }
        guard var unkeyed = try? nestedUnkeyedContainer(forKey: key) else {
            return nil
        }
        var items: [Element] = []
        while !unkeyed.isAtEnd {
            let previousIndex = unkeyed.currentIndex
            if (try? unkeyed.decodeNil()) == true {
                if unkeyed.currentIndex == previousIndex { break }
                continue
            }
            if let item = try? unkeyed.decode(Element.self) {
                items.append(item)
            } else {
                _ = try? unkeyed.decode(DiscardedDecodableElement.self)
            }
            if unkeyed.currentIndex == previousIndex {
                break
            }
        }
        return items
    }
}
