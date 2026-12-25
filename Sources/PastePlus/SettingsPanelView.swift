import AppKit
import ApplicationServices
import PastePlusCore
import CoreGraphics
import SwiftUI

struct SettingsPanelView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var updates: UpdateManager
    @ObservedObject var theme = PanelThemeController.shared
    @ObservedObject var backdropStore = PanelBackdropImageStore.shared
    @ObservedObject var soundManager = SoundFeedbackManager.shared
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.accessibilityReduceTransparency) var reduceTransparency
    @Environment(\.isPanelVisible) var isPanelVisible

    @State var historyHotKey: HotKey = .historyDefault
    /// 快速操作草稿，选择项与快捷键整体保存。
    @State var quickActions = QuickActionBinding.defaults
    /// 快速截图预设草稿，增删与快捷键整体保存。
    @State var screenshotQuickPresets: [ScreenshotQuickPreset] = []
    /// 历史面板内的收藏快捷键草稿。
    @State var favoriteHotKey: HotKey = .favoriteDefault
    @State var todoHotKey: HotKey = .todoDefault
    @State var collageHotKey: HotKey = .collageDefault
    @State var screenshotHotKey: HotKey = .screenshotDefault
    @State var ocrScreenshotHotKey: HotKey = .ocrScreenshotDefault
    @State var translateScreenshotHotKey: HotKey = .translateScreenshotDefault
    @State var recordScreenshotHotKey: HotKey = .recordScreenshotDefault
    @State var pinHotKey: HotKey = .pinDefault
    @State var copyHotKey: HotKey = .copyDefault
    @State var screenshotSaveHotKey: HotKey = .screenshotSaveDefault
    @State var screenshotLongCaptureHotKey: HotKey = .screenshotLongCaptureDefault
    @State var screenshotOCRHotKey: HotKey = .screenshotOCRDefault
    @State var screenshotTranslateHotKey: HotKey = .screenshotTranslateDefault
    @State var screenshotRecordHotKey: HotKey = .screenshotRecordDefault
    @State var screenshotColorPickerHotKey: HotKey = .screenshotColorPickerDefault
    @State var previousScreenshotRegionHotKey: HotKey = .previousScreenshotRegionDefault
    @State var nextScreenshotRegionHotKey: HotKey = .nextScreenshotRegionDefault
    @State var pinClickThroughToggleHotKey: HotKey = .pinClickThroughToggleDefault
    @State var pasteQueueNextHotKey: HotKey = .unset
    @State var pastePlainTextHotKey: HotKey = .unset
    @State var openSettingsHotKey: HotKey = .unset

    @State var selectedSection: SettingsSection = .general
    @State var accessibilityGranted = AXIsProcessTrusted()
    @State var screenCaptureGranted = CGPreflightScreenCaptureAccess()

    @State var historyDraft = ClipboardHistoryLimits.default
    @State var historyDraftError: String?
    @State var historyRiskMessage: String?
    @State var pendingHistoryLimits: ClipboardHistoryLimits?
    @State var pendingHistoryPreview: HistoryCleanupPreview?
    @State var historyApplyTask: Task<Void, Never>?
    @State var historyCountText = ""
    @State var historyTextItemText = ""
    @State var historyTotalText = ""
    @State var historyImageText = ""
    @State var historyPixelsText = ""
    @State var historyDiskText = ""
    @State var historyRetentionText = ""
    @State var isCustomRetentionSelected = false
    @State var clearHistoryMessage: String?
    @State var clearHistorySucceeded = false
    @State var isClearingHistory = false

    @State var diagnosticsMessage: String?
    @State var diagnosticsSucceeded = false
    @State var isApplyingHotKeyAssignment = false
    @State var microphoneDenied = false
    @State var soundVolumeDraft: Double = SoundFeedbackSettings.defaultVolume
    @State var isEditingSoundVolume = false
    @State var isSoundEventsExpanded = false

    @State var expandedAdvancedSections: Set<SettingsSection> = []
    @State var visitedAdvancedSections: Set<SettingsSection> = []
    @State var isHistoryTabsExpanded = false
    @State var highlightedTargetID: String?
    @State var pendingScrollTargetID: String?
    @State var highlightResetTask: Task<Void, Never>?
    @State private var didReloadSoundCatalogForSession = false

    @State private var searchQuery = ""
    @FocusState private var isSearchFocused: Bool

    private var trimmedSearchQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isSearching: Bool {
        !trimmedSearchQuery.isEmpty
    }

    private var searchMatches: [SettingsSearchEntry] {
        SettingsSearchCatalog.search(trimmedSearchQuery)
    }

    var body: some View {
        let _ = theme.revision
        HStack(spacing: 0) {
            sidebar
                .frame(width: 206)
                .overlay(alignment: .trailing) {
                    Rectangle()
                        .fill(PanelDesign.hairline)
                        .frame(width: 1)
                        .ignoresSafeArea(.container, edges: .top)
                }
            detail
        }
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 688, minHeight: 460)
        .background(
            ZStack {
                if !(PanelTheme.usesNativeLiquidGlass && !reduceTransparency) {
                    PanelBackdrop(level: .base)
                        .ignoresSafeArea(.container, edges: .top)
                }
                Button("") {
                    isSearchFocused = true
                }
                .keyboardShortcut("f", modifiers: .command)
                .frame(width: 0, height: 0)
                .opacity(0)
                .accessibilityHidden(true)
            }
        )
        .foregroundStyle(PanelDesign.textPrimary)
        .appColorScheme()
        .onAppear {
            syncWindowOpenState()
        }
        .onDisappear {
            handleWindowClosed()
        }
        .onChange(of: isPanelVisible) { _, visible in
            if visible {
                syncWindowOpenState()
            } else {
                handleWindowClosed()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("pasteplus.openAgentSettings"))) { _ in
            SettingsPanelNavigation.pendingSection = nil
            searchQuery = ""
            selectedSection = .agents
        }
        .onReceive(NotificationCenter.default.publisher(for: SettingsPanelNavigation.sectionRequested)) { _ in
            showPendingSection()
        }
        .onChange(of: selectedSection) { oldSection, newSection in
            if oldSection != newSection {
                markBadgesSeen(
                    for: oldSection,
                    includeAdvanced: visitedAdvancedSections.contains(oldSection)
                )
                visitedAdvancedSections.remove(oldSection)
            }
            if oldSection == .general && newSection != .general {
                SoundFeedbackManager.shared.stopAudition()
                commitSoundVolumeIfNeeded()
            }
            if newSection == .general {
                if !didReloadSoundCatalogForSession {
                    didReloadSoundCatalogForSession = true
                    soundManager.reloadCatalog()
                }
                if !isEditingSoundVolume {
                    soundVolumeDraft = appState.settings.soundFeedback.volume
                }
            }
            if newSection == .permissions || newSection == .support || newSection == .recording {
                refreshAccessibilityStatus()
                refreshScreenCaptureStatus()
            }
            if newSection == .support {
                DiagnosticLogger.info(
                    .permission,
                    "status ax=\(accessibilityGranted) screen=\(screenCaptureGranted)"
                )
            }
        }
        .onChange(of: appState.settings.soundFeedback.volume) { _, newValue in
            if !isEditingSoundVolume {
                soundVolumeDraft = newValue
            }
        }
        .onChange(of: soundVolumeDraft) { _, newValue in
            if !isEditingSoundVolume, abs(appState.settings.soundFeedback.volume - newValue) > 0.0001 {
                appState.updateSettings {
                    $0.soundFeedback.volume = newValue
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            appState.refreshLaunchAtLoginStatus()
            refreshAccessibilityStatus()
            refreshScreenCaptureStatus()
        }
        #if PASTEPLUS_DEBUG_TOOLS
        .onReceive(appState.debugUIControl.$settingsSection) { command in
            guard let command else { return }
            appState.debugUIControl.consumeSettingsSection(command)
            searchQuery = ""
            // 「shortcuts:quick_actions」同时展开那一页的高级设置，并滚到这一项
            let key = command.key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().split(separator: ":")
            switch key.first {
            case "general", "通用": selectedSection = .general
            case "appearance", "theme", "外观", "主题", "外觀", "主題": selectedSection = .appearance
            case "screenshot", "截图", "截圖": selectedSection = .screenshot
            case "history", "storage", "历史", "历史与存储", "歷史", "歷史與儲存": selectedSection = .history
            case "sync", "同步": selectedSection = .sync
            case "recording", "录屏", "錄屏", "錄影": selectedSection = .recording
            case "agents", "agent", "ai", "ai 与 agent", "ai & agents": selectedSection = .agents
            case "shortcuts", "hotkeys", "快捷键", "快速鍵": selectedSection = .shortcuts
            case "permissions", "权限", "權限": selectedSection = .permissions
            case "panels", "panel", "面板": selectedSection = .panels
            case "support", "about", "updates", "diagnostics", "关于与支持", "關於與支援", "诊断", "診斷": selectedSection = .support
            default: break
            }
            if key.count > 1 { navigateTo(section: selectedSection, expandAdvanced: true, highlightID: String(key[1])) }
        }
        .debugAutomationIdentifier(AccessibilityIdentifiers.settingsPanel)
        #endif
    }

    // MARK: - Sidebar

    private dynamic var sidebar: ViewPart<some View> { ViewPart {
        VStack(alignment: .leading, spacing: 12) {
            sidebarSearchField
                .padding(.horizontal, 12)
                .padding(.top, 44)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(SettingsSidebarGroup.allCases) { group in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.title)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(PanelDesign.textDim)
                                .padding(.horizontal, 10)
                                .padding(.bottom, 2)

                            ForEach(group.sections) { section in
                                sidebarRow(section)
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 2)
            }

            Spacer(minLength: 4)

            sidebarFooter
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
        }
        .background(
            Group {
                if PanelTheme.usesNativeLiquidGlass && !reduceTransparency {
                    NativeLiquidGlass.contentCanvasFill(
                        for: PanelDesign.bgSidebar,
                        reduceTransparency: reduceTransparency
                    )
                } else {
                    PanelBackdrop(level: .sidebar)
                }
            }
            .ignoresSafeArea(.container, edges: .top)
        )
    } }

    private dynamic var sidebarSearchField: ViewPart<some View> { ViewPart {
        HStack(spacing: 6) {
            Image(appSymbol: "magnifyingglass", pointSize: 11.5)
                .foregroundStyle(isSearchFocused ? PanelDesign.accent : PanelDesign.textMuted)

            TextField(L("搜索设置…", "Search…"), text: $searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(PanelDesign.textPrimary)
                .focused($isSearchFocused)
                .onSubmit {
                    if let first = searchMatches.first {
                        jumpToSearchResult(first)
                    }
                }
                .onExitCommand {
                    if !searchQuery.isEmpty {
                        searchQuery = ""
                    } else {
                        isSearchFocused = false
                    }
                }

            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(appSymbol: "xmark.circle.fill", pointSize: 11)
                        .foregroundStyle(PanelDesign.textMuted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("清除搜索", "Clear Search"))
            } else if !isSearchFocused {
                Text("⌘F")
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(PanelDesign.textMuted)
                    .padding(.horizontal, 4.5)
                    .padding(.vertical, 1.5)
                    .background(PanelDesign.bgHover.opacity(PanelDesign.isDark ? 0.55 : 0.72))
                    .clipShape(PanelChromeShape(role: .control, corner: 4))
                    .overlay(
                        PanelChromeShape(role: .control, corner: 4)
                            .stroke(PanelDesign.borderSubtle, lineWidth: 0.75)
                    )
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 29)
        .background(
            NativeLiquidGlass.recessedWellFill(
                for: PanelDesign.fieldFill,
                reduceTransparency: reduceTransparency
            )
        )
        .clipShape(PanelChromeShape(role: .control, corner: 7))
        .overlay(
            PanelChromeBorder(
                role: .control,
                color: isSearchFocused ? PanelDesign.accent.opacity(0.55) : PanelDesign.borderSubtle,
                calibrationColor: PanelDesign.accentSecondary,
                corner: 7
            )
        )
    } }

    private dynamic func sidebarRow(_ section: SettingsSection) -> ViewPart<some View> { ViewPart {
        let isSelected = !isSearching && selectedSection == section
        return Button {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.11)) {
                searchQuery = ""
                isSearchFocused = false
                selectedSection = section
            }
        } label: {
            HStack(spacing: 9) {
                Image(appSymbol: section.systemImage, pointSize: 13.5)
                    .foregroundStyle(isSelected ? PanelDesign.accent : PanelDesign.textMuted)
                    .frame(width: 18, height: 18)

                Text(section.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? PanelDesign.textPrimary : PanelDesign.textSecondary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if section.isBeta {
                    SettingsBetaBadge(compact: true)
                }

                sidebarIndicatorDot(for: section)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .background(isSelected ? PanelDesign.selectedFill : Color.clear)
            .clipShape(PanelChromeShape(role: .control, corner: 7))
            .overlay {
                if isSelected && PanelTheme.current.style == .glass {
                    PanelChromeBorder(
                        role: .control,
                        color: PanelDesign.accent.opacity(PanelDesign.isDark ? 0.28 : 0.22),
                        calibrationColor: PanelDesign.accentSecondary,
                        corner: 7
                    )
                }
            }
            .overlay(alignment: .leading) {
                if (PanelDesign.isBrutal || PanelTheme.current.style == .cyberpunk) && isSelected {
                    PanelChromeShape(role: .capsule)
                        .fill(PanelDesign.selectionAccentStyle)
                        .frame(width: PanelDesign.accentBarWidth, height: 15)
                        .offset(x: 3)
                }
            }
            .panelHoverSurface(cornerRadius: 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
    } }

    @ViewBuilder
    private func sidebarIndicatorDot(for section: SettingsSection) -> some View {
        if section == .permissions && (!accessibilityGranted || !screenCaptureGranted) {
            Circle()
                .fill(Color.orange)
                .frame(width: 6, height: 6)
                .accessibilityLabel(L("存在未开启的权限", "Missing required permissions"))
        } else if section == .support && (updates.availableVersion != nil || updates.pendingInstallVersion != nil) {
            Circle()
                .fill(PanelDesign.accent)
                .frame(width: 6, height: 6)
                .accessibilityLabel(L("有可用更新", "Update available"))
        } else if appState.settings.settingsGuidance.hasUnseenFeatures(in: section.guidanceSection) {
            Circle()
                .fill(PanelDesign.accent)
                .frame(width: 6, height: 6)
                .accessibilityLabel(L("包含新功能", "Contains new features"))
        }
    }

    private var sidebarFooter: some View {
        SettingsCopyableVersionPill(
            versionText: Self.packagedVersionLabel,
            isBeta: Self.isCurrentVersionBeta
        )
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 当前运行的 Marketing Version 是否属于 Beta 预发布版。
    static var isCurrentVersionBeta: Bool {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return UpdateChannelPolicy.isBetaVersion(short)
    }

    /// 从当前 App Bundle 的 Info.plist 读取 Marketing Version 和 Build Number。
    static var packagedVersionLabel: String {
        let bundle = Bundle.main
        let short = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        switch (short?.trimmingCharacters(in: .whitespacesAndNewlines),
                build?.trimmingCharacters(in: .whitespacesAndNewlines)) {
        case let (version?, build?) where !version.isEmpty && !build.isEmpty:
            return "v\(version) (\(build))"
        case let (version?, _) where !version.isEmpty:
            return "v\(version)"
        case let (_, build?) where !build.isEmpty:
            return "build \(build)"
        default:
            return L("开发构建", "Dev Build")
        }
    }

    // MARK: - Detail

    private dynamic var detail: ViewPart<some View> { ViewPart {
        let matches = isSearching ? searchMatches : []
        return ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if isSearching {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(L("搜索结果", "Search Results"))
                                .font(PanelDesign.pageTitleFont)
                                .foregroundStyle(PanelDesign.textPrimary)
                            Text(L("\(matches.count) 项", "\(matches.count) matches"))
                                .font(PanelDesign.captionFont.weight(.medium))
                                .foregroundStyle(PanelDesign.textMuted)
                        }
                        .padding(.top, 26)
                        .padding(.bottom, 2)

                        SettingsSearchResultsView(
                            query: trimmedSearchQuery,
                            results: matches,
                            onSelect: { jumpToSearchResult($0) },
                            onClear: { searchQuery = "" }
                        )
                    } else {
                        HStack(alignment: .center, spacing: 8) {
                            Text(selectedSection.title)
                                .font(PanelDesign.pageTitleFont)
                                .foregroundStyle(PanelDesign.textPrimary)
                            if selectedSection.isBeta {
                                SettingsBetaBadge()
                            }
                        }
                        .padding(.top, 26)
                        .padding(.bottom, 2)

                        if let persistenceMessage = appState.persistenceMessage {
                            Label(persistenceMessage, appSymbol: "exclamationmark.triangle.fill")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(PanelDesign.warning)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(PanelDesign.warning.opacity(0.12))
                                .clipShape(PanelChromeShape(role: .control, corner: 8))
                        }

                        Group {
                            switch selectedSection {
                            case .general:
                                generalSettings
                            case .appearance:
                                appearanceSettings
                            case .screenshot:
                                screenshotSettings
                            case .panels:
                                panelsSettings
                            case .history:
                                historyStorageSettings
                            case .sync:
                                SyncSettingsView(appState: appState, highlightedTargetID: highlightedTargetID)
                            case .recording:
                                recordingSettings
                            case .agents:
                                agentsSettings
                            case .shortcuts:
                                shortcutSettings
                            case .permissions:
                                permissionSettings
                            case .support:
                                supportSettings
                            }
                        }
                        .id(selectedSection)
                        .transition(.opacity)
                    }
                }
                .frame(maxWidth: 596, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .background(
                NativeLiquidGlass.contentCanvasFill(
                    for: PanelDesign.settingsBackground,
                    reduceTransparency: reduceTransparency
                )
                .ignoresSafeArea(.container, edges: .top)
            )
            .onChange(of: pendingScrollTargetID) { _, targetID in
                guard let targetID else { return }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(90))
                    withAnimation(reduceMotion ? nil : PanelDesign.quickAnimation) {
                        scrollProxy.scrollTo(targetID, anchor: .center)
                    }
                    if pendingScrollTargetID == targetID {
                        pendingScrollTargetID = nil
                    }
                }
            }
        }
    } }

    // MARK: - Lifecycle & Guidance Helpers

    private func jumpToSearchResult(_ entry: SettingsSearchEntry) {
        searchQuery = ""
        isSearchFocused = false
        if entry.expandSoundEvents {
            // 不自动替用户打开音效开关；已开启时直接展开各事件音色。
            isSoundEventsExpanded = true
        }
        if entry.expandHistoryTabs {
            isHistoryTabsExpanded = true
        }
        navigateTo(
            section: entry.section,
            expandAdvanced: entry.expandAdvanced,
            highlightID: entry.targetID
        )
    }

    private func showPendingSection() {
        guard let pending = SettingsPanelNavigation.pendingSection else { return }
        SettingsPanelNavigation.pendingSection = nil
        searchQuery = ""
        selectedSection = pending
    }

    private func syncWindowOpenState() {
        showPendingSection()
        syncShortcutDraftsFromSettings()
        historyDraft = appState.settings.historyLimits
        loadHistoryDraftFields()
        if selectedSection == .general {
            didReloadSoundCatalogForSession = true
            soundManager.reloadCatalog()
        }
        soundVolumeDraft = appState.settings.soundFeedback.volume
        appState.refreshLaunchAtLoginStatus()
        refreshAccessibilityStatus()
        refreshScreenCaptureStatus()
    }

    private func handleWindowClosed() {
        SoundFeedbackManager.shared.stopAudition()
        commitSoundVolumeIfNeeded()
        historyApplyTask?.cancel()
        historyApplyTask = nil
        pendingHistoryLimits = nil
        pendingHistoryPreview = nil
        markBadgesSeen(
            for: selectedSection,
            includeAdvanced: visitedAdvancedSections.contains(selectedSection)
        )
        visitedAdvancedSections.removeAll()
        expandedAdvancedSections.removeAll()
        isHistoryTabsExpanded = false
        isSoundEventsExpanded = false
        searchQuery = ""
        isSearchFocused = false
        highlightedTargetID = nil
        pendingScrollTargetID = nil
        highlightResetTask?.cancel()
        highlightResetTask = nil
        didReloadSoundCatalogForSession = false
        SettingsSearchCatalog.releaseIndex()
    }

    func markBadgesSeen(for section: SettingsSection, includeAdvanced: Bool) {
        let guidanceSection = section.guidanceSection
        guard appState.settings.settingsGuidance.hasUnseenFeatures(
            in: guidanceSection,
            isAdvanced: includeAdvanced ? nil : false
        ) else {
            return
        }
        appState.updateSettings {
            _ = $0.settingsGuidance.markSectionSeen(
                guidanceSection,
                includeBasic: true,
                includeAdvanced: includeAdvanced
            )
        }
    }

    func advancedBinding(for section: SettingsSection) -> Binding<Bool> {
        Binding(
            get: { expandedAdvancedSections.contains(section) },
            set: { expanded in
                if expanded {
                    expandedAdvancedSections.insert(section)
                    visitedAdvancedSections.insert(section)
                } else {
                    expandedAdvancedSections.remove(section)
                }
            }
        )
    }

    func navigateTo(
        section: SettingsSection,
        expandAdvanced: Bool = false,
        highlightID: String? = nil
    ) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.11)) {
            selectedSection = section
            if expandAdvanced {
                expandedAdvancedSections.insert(section)
                visitedAdvancedSections.insert(section)
            }
        }
        guard let highlightID else { return }
        highlightedTargetID = highlightID
        pendingScrollTargetID = highlightID
        highlightResetTask?.cancel()
        highlightResetTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.3))
            guard !Task.isCancelled, highlightedTargetID == highlightID else { return }
            withAnimation(reduceMotion ? nil : PanelDesign.quickAnimation) {
                highlightedTargetID = nil
            }
        }
    }

    func chooseDirectory(
        message: String,
        initialDirectory: URL?,
        onSelected: @escaping (String) -> Void
    ) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = L("选择", "Choose")
        panel.message = message
        panel.directoryURL = initialDirectory
        guard panel.runModal() == .OK, let url = panel.url else { return }
        onSelected(url.path)
    }

    func isFeatureNew(_ featureID: String) -> Bool {
        appState.settings.settingsGuidance.isFeatureUnseen(featureID)
    }
}

enum SettingsSidebarGroup: CaseIterable, Identifiable {
    case preferences
    case features
    case system

    var id: Self { self }

    var title: String {
        switch self {
        case .preferences: L("偏好", "Preferences")
        case .features: L("功能", "Features")
        case .system: L("系统", "System")
        }
    }

    var sections: [SettingsSection] {
        switch self {
        case .preferences: [.general, .appearance, .shortcuts]
        case .features: [.panels, .history, .sync, .screenshot, .recording, .agents]
        case .system: [.permissions, .support]
        }
    }
}

@MainActor
enum SettingsPanelNavigation {
    static var pendingSection: SettingsSection?
    /// 设置窗口已经打开时，用它通知窗口切到 `pendingSection`。
    static let sectionRequested = Notification.Name("pasteplus.settingsSectionRequested")
}

enum SettingsSection: CaseIterable, Identifiable {
    case general
    case appearance
    case shortcuts
    case panels
    case history
    case sync
    case screenshot
    case recording
    case agents
    case permissions
    case support

    var id: Self { self }

    var guidanceSection: SettingsGuidanceSection {
        switch self {
        case .general: .general
        case .appearance: .appearance
        case .shortcuts: .shortcuts
        case .panels: .panels
        case .history: .history
        case .sync: .sync
        case .screenshot: .screenshot
        case .recording: .recording
        case .agents: .agents
        case .permissions: .permissions
        case .support: .support
        }
    }

    var title: String {
        switch self {
        case .general: L("通用", "General")
        case .appearance: L("外观", "Appearance")
        case .shortcuts: L("快捷键", "Shortcuts")
        case .panels: L("面板", "Panels")
        case .history: L("历史与存储", "History & Storage")
        case .sync: L("同步", "Sync")
        case .screenshot: L("截图", "Screenshot")
        case .recording: L("录屏", "Recording")
        case .agents: L("AI 与 Agent", "AI & Agents")
        case .permissions: L("权限", "Permissions")
        case .support: L("关于与支持", "About & Support")
        }
    }

    var isBeta: Bool {
        self == .agents || self == .sync
    }

    var systemImage: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintpalette"
        case .shortcuts: "keyboard"
        case .panels: "rectangle.grid.2x2"
        case .history: "externaldrive"
        case .sync: "arrow.triangle.2.circlepath"
        case .screenshot: "camera.viewfinder"
        case .recording: "record.circle"
        case .agents: "sparkles"
        case .permissions: "hand.raised"
        case .support: "questionmark.circle"
        }
    }
}

/// 侧栏底部极简版本号胶囊：单击复制版本号（不污染剪贴板历史）。
private struct SettingsCopyableVersionPill: View {
    let versionText: String
    let isBeta: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false
    @State private var didCopy = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        Button(action: copy) {
            HStack(spacing: 3) {
                Text(didCopy ? L("已复制版本号", "Copied Version") : versionText)
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(didCopy ? PanelDesign.accent : (isHovering ? PanelDesign.textPrimary : PanelDesign.textMuted))
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .allowsTightening(true)

                if isBeta && !didCopy {
                    Text("BETA")
                        .font(.system(size: 7.5, weight: .bold))
                        .tracking(0.2)
                        .foregroundStyle(PanelDesign.accent)
                        .padding(.horizontal, 3.5)
                        .padding(.vertical, 0.75)
                        .background(PanelDesign.accent.opacity(0.14))
                        .clipShape(PanelChromeShape(role: .capsule))
                        .fixedSize()
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 3)
            .panelHoverSurface(cornerRadius: 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .onDisappear { resetTask?.cancel() }
        .animation(reduceMotion ? nil : PanelDesign.quickAnimation, value: isHovering)
        .animation(reduceMotion ? nil : PanelDesign.quickAnimation, value: didCopy)
        .help(L("点击复制版本号", "Click to copy version"))
        .accessibilityLabel("\(L("版本", "Version")) \(versionText)")
    }

    private func copy() {
        guard ClipboardCoordinator.shared.writeString(versionText, policy: .ignore) else { return }
        didCopy = true
        resetTask?.cancel()
        resetTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.3))
            guard !Task.isCancelled else { return }
            didCopy = false
        }
    }
}
