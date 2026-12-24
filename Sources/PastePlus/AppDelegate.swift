import AppKit
import PastePlusCore
import CoreGraphics
import Darwin
import QuartzCore
import SwiftUI

/// 启动时接入的系统能力。正式版全部开启；调试版可以用启动参数关掉，避免和正式版抢快捷键、菜单栏图标或剪贴板。
struct SystemIntegrations {
    var updates = true
    var statusItem = true
    var clipboardMonitor = true
    var hotKeys = true
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var statusItemRightClickMenu: NSMenu?
    private let appState = AppState()
    private let clipboardCoordinator = ClipboardCoordinator.shared
    private var hotKeyManager: HotKeyManager?
    private var historyPanel: FloatingPanelController?
    private var todoPanel: FloatingPanelController?
    private var settingsPanel: FloatingPanelController?
    private var collagePanel: FloatingPanelController?
    private var menuBarDropdown: MenuBarDropdownController?
    private let updateManager = UpdateManager()
    private var pasteTargetApplication: NSRunningApplication?
    private let externalApplicationTracker = ExternalApplicationTracker()
    private let screenRecordController = ScreenRecordController()
    private let screenshotController = ScreenshotCaptureController()
    private var historyPrewarmTask: Task<Void, Never>?
    private var settingsTeardownTask: Task<Void, Never>?
    private var collageTeardownTask: Task<Void, Never>?
    private var todoTeardownTask: Task<Void, Never>?
    private var allocatorReliefTask: Task<Void, Never>?
    private var lastSettingsFrame: NSRect?
    private var lastCollageFrame: NSRect?
    #if PASTEPLUS_DEBUG_TOOLS
    private let debugTools: DebugToolsSession

    init(debugTools: DebugToolsSession) {
        self.debugTools = debugTools
        super.init()
    }
    #endif

    private var systemIntegrations: SystemIntegrations {
        #if PASTEPLUS_DEBUG_TOOLS
        debugTools.systemIntegrations
        #else
        SystemIntegrations()
        #endif
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        DiagnosticLogger.info(.launch, "applicationDidFinishLaunching")
        CrashDiagnosticsMonitor.shared.start(
            version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev",
            build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        )
        NSApplication.shared.setActivationPolicy(.accessory)
        installStandardEditMenu()
        let integrations = systemIntegrations
        appState.load()
        AppNotificationCenter.shared.configure(onOpenUpdate: { [weak self] in
            self?.updateManager.checkForUpdates()
        })
        if integrations.updates {
            if updateManager.isConfigured {
                DiagnosticLogger.info(.launch, "Sparkle updater configured")
            }
            updateManager.isBusy = { [weak self] in self?.isBusyForAutomaticUpdate ?? false }
            updateManager.start()
        }
        DiagnosticLogger.recordSessionStart(appState: appState)
        appState.refreshLaunchAtLoginStatus()
        appState.cleanupExpiredRecords()

        configurePanels()
        PanelThemeController.shared.startObservingSystemAppearance()
        PanelThemeController.shared.onSystemAppearanceThemeChanged = { [weak self] in
            self?.applyThemeSetting()
        }
        applyThemeSetting()
        if integrations.statusItem && appState.settings.showMenuBarIcon {
            configureStatusItem()
        }
        applyLanguageSetting()

        clipboardCoordinator.configure(appState: appState)
        PasteQueueController.shared.configure(appState: appState, externalApplicationTracker: externalApplicationTracker)
        ScreenshotPinBoard.shared.configure(appState: appState)
        InstalledAgentMenuCache.shared.refreshIfNeeded(custom: appState.settings.customAgentDescriptors)
        AgentRuntimeHost.shared.configure(
            appState: appState,
            launchedByCLI: CommandLine.arguments.contains("--launched-by-cli")
        )
        NotificationCenter.default.addObserver(
            forName: Notification.Name("pasteplus.openAgentSettings"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.openAgentSettings()
            }
        }
        ScreenshotPinBoard.shared.onEditPinRequested = { [weak self] pinID, payload, pinFrame, screen in
            self?.screenshotController.startPinEdit(
                pinID: pinID,
                payload: payload,
                pinFrame: pinFrame,
                screen: screen
            )
        }
        ScreenshotPinBoard.shared.onPinBoardStateChanged = { [weak self] in
            self?.statusItemRightClickMenu = self?.buildStatusItemRightClickMenu()
        }
        if appState.settings.restorePinsOnLaunch {
            ScreenshotPinBoard.shared.restorePersistedPinsOnLaunch()
        } else {
            ScreenshotPinBoard.shared.refreshRecentlyClosedState()
        }
        if integrations.clipboardMonitor {
            clipboardCoordinator.start()
        }
        SyncController.shared.configure(appState: appState)
        SyncController.shared.hud.onOpenSettings = { [weak self] in self?.openSettings(at: .sync) }

        screenRecordController.configure(appState: appState)
        screenshotController.configure(
            appState: appState,
            screenRecordController: screenRecordController,
            onPermissionNeeded: { [weak self] in self?.showSettingsPanel() }
        )
        #if PASTEPLUS_DEBUG_TOOLS
        screenshotController.allowSelfSnap = debugTools.options.allowSelfSnap
        #endif

        if integrations.hotKeys {
            hotKeyManager = HotKeyManager(
                assignments: HotKeyAssignmentSet.from(settings: appState.settings),
                onHistory: { [weak self] in self?.showHistoryPanel() },
                onTodo: { [weak self] in self?.handleTodoHotKey() },
                onCollage: { [weak self] in self?.showCollagePanel() },
                onScreenshot: { [weak self] in self?.startScreenshot() },
                onOCRScreenshot: { [weak self] in self?.startScreenshot(postSelectionAction: .ocr) },
                onTranslateScreenshot: { [weak self] in self?.startScreenshot(postSelectionAction: .translate) },
                onRecordScreenshot: { [weak self] in self?.startScreenshot(postSelectionAction: .record) },
                onQuickAction: { [weak self] binding in self?.performQuickAction(binding) },
                onScreenshotPreset: { [weak self] preset in self?.startScreenshot(preset: preset) },
                onPinClickThroughToggle: { ScreenshotPinBoard.shared.toggleAllClickThrough() },
                onPasteQueueNext: { PasteQueueController.shared.pasteNext() },
                onPastePlainText: { [weak self] in self?.performPastePlainTextHotKey() },
                onOpenSettings: { [weak self] in self?.toggleSettingsPanel() }
            )
            hotKeyManager?.onRegistrationFailure = { [weak self] message in
                self?.appState.hotKeyMessage = message
            }
            _ = hotKeyManager?.start()
            ShortcutRecordingState.shared.onRecordingChange = { [weak hotKeyManager] recording in
                hotKeyManager?.setSuspended(recording)
            }
            appState.onHotKeysRequested = { [weak self] assignments in
                self?.hotKeyManager?.update(assignments) ?? false
            }
        }
        appState.onSettingsChanged = { [weak self] change, nextSettings in
            AgentRuntimeHost.shared.refreshSocketState(enableCLI: nextSettings.enableAgentCLI)
            if change.autoHideChanged {
                self?.applyAutoHideSetting()
            }
            if change.syncChanged {
                SyncController.shared.settingsDidChange()
            }
            if change.themeChanged {
                self?.applyThemeSetting()
            }
            self?.historyPanel?.setVibrancySuppressed(nextSettings.panelBackdrop.isActive)
            if change.languageChanged {
                self?.applyLanguageSetting()
            }
            if change.historyPanelStyleChanged {
                self?.configureHistoryPanelContent()
                self?.scheduleHistoryPanelPrewarm()
            }
            if change.panelPlacementChanged {
                self?.applyPanelPlacementSettings()
            }
            if change.menuBarIconChanged {
                self?.applyMenuBarIconSetting()
            }
        }
        appState.onReclaimIdleMemory = { [weak self] in
            self?.reclaimIdleCachesIfAllPanelsHidden()
        }
        #if PASTEPLUS_DEBUG_TOOLS
        debugTools.didFinishLaunching(appDelegate: self, appState: appState)
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) {
        CrashDiagnosticsMonitor.shared.recordTerminationBegan()
        AgentRuntimeHost.shared.stopListening()
        #if PASTEPLUS_DEBUG_TOOLS
        debugTools.stopControlPlane()
        #endif
        screenRecordController.cancelForTermination()
        clipboardCoordinator.stop()
        SyncController.shared.shutDown()
        PinPersistenceStore.shared.flush()
        appState.flushPendingSave()
        appState.cancelActiveExports()
        appState.closePersistence()
        #if PASTEPLUS_DEBUG_TOOLS
        debugTools.releaseInstanceLock()
        #endif
        CrashDiagnosticsMonitor.shared.recordCleanExit()
    }

    private func configurePanels() {
        historyPanel = FloatingPanelController(
            title: L("复制历史", "Clipboard History"),
            size: NSSize(width: 720, height: 520),
            presentation: historyPanelPresentation
        )
        // 待办、设置与拼图窗口改为首次打开时懒创建，避免冷启动即分配数十 MB 离屏窗口缓冲与 SwiftUI 视图树。
        menuBarDropdown = MenuBarDropdownController()
        applyAutoHideSetting()

        RecordDrop.fallbackTarget = { [weak self] in self?.resolvedPasteTarget }
        configureHistoryPanelContent()
        scheduleHistoryPanelPrewarm()
        menuBarDropdown?.setContent(
            MenuBarDropdownView(
                appState: appState,
                session: menuBarDropdown?.session ?? MenuBarDropdownSession(),
                onPaste: { [weak self] record in
                    let target = self?.resolvedPasteTarget
                    self?.menuBarDropdown?.hide()
                    self?.paste(record, targetApplication: target, source: "menu")
                },
                onOpenSettings: { [weak self] in
                    self?.menuBarDropdown?.hide()
                    self?.showSettingsPanel()
                },
                onClose: { [weak self] in
                    self?.menuBarDropdown?.hide()
                }
            )
        )
    }

    /// Accessory apps ship without an Edit menu, so standard text shortcuts never dispatch.
    private func installStandardEditMenu() {
        let mainMenu = NSMenu()
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: L("编辑", "Edit"))
        editItem.submenu = editMenu
        editMenu.addItem(NSMenuItem(title: L("剪切", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: L("复制", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: L("粘贴", "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: L("全选", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        mainMenu.addItem(editItem)
        NSApp.mainMenu = mainMenu
    }

    private func buildStatusItemRightClickMenu() -> NSMenu {
        let menu = NSMenu()
        if ScreenshotPinBoard.shared.hasClickThroughPins {
            let toggleKey = appState.settings.pinClickThroughToggleHotKey
            let title = toggleKey.isAssigned
                ? L("取消全部贴图穿透（\(toggleKey.displayString)）", "Disable All Pin Click-Through (\(toggleKey.displayString))")
                : L("取消全部贴图穿透", "Disable All Pin Click-Through")
            menu.addItem(NSMenuItem(
                title: title,
                action: #selector(disableAllPinClickThroughAction),
                keyEquivalent: ""
            ))
        }
        if ScreenshotPinBoard.shared.hasRecentlyClosedPins {
            menu.addItem(NSMenuItem(
                title: L("恢复最近关闭的贴图", "Reopen Closed Pin"),
                action: #selector(reopenClosedPinAction),
                keyEquivalent: ""
            ))
        }
        if ScreenshotPinBoard.shared.hasClickThroughPins || ScreenshotPinBoard.shared.hasRecentlyClosedPins {
            menu.addItem(.separator())
        }
        let clearFormatTitle = L("清除当前剪贴板格式", "Clear Clipboard Formatting")
        menu.addItem(NSMenuItem(
            title: clearFormatTitle,
            action: #selector(clearCurrentClipboardFormattingAction),
            keyEquivalent: ""
        ))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: L("设置", "Settings"), action: #selector(showSettingsPanelAction), keyEquivalent: ","))
        let updateItem = NSMenuItem(title: L("检查更新…", "Check for Updates…"), action: #selector(checkForUpdatesAction), keyEquivalent: "")
        updateItem.isEnabled = updateManager.isConfigured
        menu.addItem(updateItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: L("退出", "Quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        return menu
    }

    @objc private func disableAllPinClickThroughAction() {
        ScreenshotPinBoard.shared.disableAllClickThrough()
    }

    @objc private func reopenClosedPinAction() {
        ScreenshotPinBoard.shared.reopenMostRecentClosedPin()
    }

    @objc private func clearCurrentClipboardFormattingAction() {
        let targetApplication = externalApplicationTracker.currentExternalApplication() ?? NSWorkspace.shared.frontmostApplication
        switch ClipboardCoordinator.shared.readCurrentPlainTextForPlainPaste() {
        case .sensitive:
            showTransientNotification(
                id: "clipboard-plain-text",
                body: L("当前剪贴板包含敏感内容，已跳过清除格式。", "Clipboard contains sensitive content; skipped stripping formatting.")
            )
        case .nonTextOrEmpty:
            showTransientNotification(
                id: "clipboard-plain-text",
                body: L("当前剪贴板没有可转为纯文本的文字。", "No text in clipboard to convert to plain text.")
            )
        case let .text(text, hadRichFormatting):
            guard hadRichFormatting else {
                showTransientNotification(
                    id: "clipboard-plain-text",
                    body: L("当前剪贴板已经是纯文本。", "Clipboard is already plain text.")
                )
                return
            }
            if ClipboardCoordinator.shared.writePlainTextFromDirectAction(
                text,
                hadRichText: true,
                sourceApplication: targetApplication
            ) {
                showTransientNotification(
                    id: "clipboard-plain-text",
                    body: L("已清除当前剪贴板格式，可直接粘贴纯文本。", "Cleared clipboard formatting. Ready to paste plain text.")
                )
            }
        }
    }

    private func performPastePlainTextHotKey() {
        guard !screenshotController.blocksGlobalPanelActions else {
            appState.permissionMessage = L("录制或导出中，请先结束当前任务。", "Recording or exporting in progress. Finish the current task first.")
            return
        }
        PasteController.pastePlainTextInFrontmostApp(source: "plain-text-hotkey") { [weak self] result in
            guard let self else { return }
            switch result {
            case .pasted:
                SoundFeedbackManager.shared.play(.clipboardPaste)
            case .copiedNoTarget:
                self.showTransientNotification(
                    id: "clipboard-plain-text",
                    body: L("已转为纯文本，请按 ⌘V 粘贴。", "Converted clipboard to plain text. Press ⌘V to paste.")
                )
            case .nonTextOrEmpty:
                self.showTransientNotification(
                    id: "clipboard-plain-text",
                    body: L("当前剪贴板没有可转为纯文本的文字。", "No text in clipboard to paste as plain text.")
                )
            case .sensitive:
                self.showTransientNotification(
                    id: "clipboard-plain-text",
                    body: L("当前剪贴板包含敏感内容，已跳过。", "Clipboard contains sensitive content; skipped.")
                )
            case .writeFailed:
                self.showTransientNotification(
                    id: "clipboard-plain-text",
                    body: L("无法写入剪贴板，请稍后重试。", "Unable to write to the clipboard. Please try again.")
                )
            case .copiedNeedsPermission(let prompted):
                let message = prompted
                    ? L(
                        "已转为纯文本并留在剪贴板。自动粘贴需要开启辅助功能权限。",
                        "Converted to plain text on clipboard. Auto-paste requires Accessibility permission."
                    )
                    : L(
                        "已转为纯文本。请按 ⌘V 粘贴，或在设置中开启辅助功能权限。",
                        "Converted to plain text. Press ⌘V to paste, or grant Accessibility permission in Settings."
                    )
                self.appState.permissionMessage = message
                self.showTransientNotification(id: "clipboard-plain-text", body: message)
            }
        }
    }

    private func showTransientNotification(id: String, body: String) {
        AppNotificationCenter.shared.post(
            id: id,
            title: "PastePlus",
            body: body,
            category: .paste
        ) { [weak self] in
            self?.appState.showClipboardFeedback(body)
        }
    }

    private func applyLanguageSetting() {
        switch appState.settings.language {
        case .system:
            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        case .zhHans:
            UserDefaults.standard.set(["zh-Hans"], forKey: "AppleLanguages")
        case .zhHant:
            UserDefaults.standard.set(["zh-Hant"], forKey: "AppleLanguages")
        case .en:
            UserDefaults.standard.set(["en"], forKey: "AppleLanguages")
        }
        installStandardEditMenu()
        historyPanel?.setTitle(L("复制历史", "Clipboard History"))
        todoPanel?.setTitle(L("待办", "Todos"))
        settingsPanel?.setTitle(L("设置", "Settings"))
        collagePanel?.setTitle(L("拼图", "Collage"))
        let statusDescription = MenuBarPresentation.default.accessibilityDescription
        statusItem?.button?.toolTip = nil
        statusItem?.button?.image?.accessibilityDescription = statusDescription
        statusItem?.button?.setAccessibilityLabel(statusDescription)
        statusItemRightClickMenu = buildStatusItemRightClickMenu()
    }

    private func configureStatusItem() {
        DiagnosticLogger.info(.launch, "configureStatusItem begin")
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let presentation = MenuBarPresentation.default
        if let sourceImage = PastePlusBrandAssets.menuBarTemplateImage,
           let image = sourceImage.copy() as? NSImage {
            // 品牌模板图标由系统着色，自动适应深色与浅色菜单栏。
            image.size = NSSize(width: 18, height: 18)
            image.isTemplate = true
            image.accessibilityDescription = presentation.accessibilityDescription
            item.button?.image = image
            item.button?.imageScaling = .scaleProportionallyDown
            item.button?.imagePosition = .imageOnly
            DiagnosticLogger.info(.launch, "statusItem brand template loaded")
        } else if let image = NSImage(
            systemSymbolName: presentation.symbolName,
            accessibilityDescription: presentation.accessibilityDescription
        ) {
            DiagnosticLogger.warn(.launch, "statusItem app icon missing, using \(presentation.symbolName)")
            image.isTemplate = true
            item.button?.image = image
            item.button?.imagePosition = .imageOnly
        } else {
            DiagnosticLogger.warn(.launch, "statusItem image missing, using CT fallback")
            item.button?.title = L("剪", "PP")
        }
        // 不设置 NSStatusBarButton.toolTip：macOS 睡眠唤醒或菜单栏重排时，
        // 系统原生状态栏 tooltip 容易异常触发并黑底白字驻留在屏幕上；
        // 无障碍朗读由 image.accessibilityDescription 与 button.setAccessibilityLabel 提供。
        item.button?.toolTip = nil
        item.button?.setAccessibilityLabel(presentation.accessibilityDescription)
        DiagnosticLogger.info(.launch, "statusItem button exists: \(item.button != nil)")

        statusItemRightClickMenu = buildStatusItemRightClickMenu()

        item.button?.target = self
        item.button?.action = #selector(statusItemClicked(_:))
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item

        // 菜单栏排布要等几轮事件循环；延迟记录图标实际位置，排查「快捷键可用但看不到图标」。
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.logStatusItemPlacement()
        }
    }

    /// 按设置创建或移除菜单栏图标。调试版禁用状态栏集成时不动真实图标。
    private func applyMenuBarIconSetting() {
        guard systemIntegrations.statusItem else { return }
        if appState.settings.showMenuBarIcon {
            guard statusItem == nil else { return }
            configureStatusItem()
        } else {
            removeStatusItem()
        }
    }

    private func removeStatusItem() {
        menuBarDropdown?.hide()
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
        }
        statusItem = nil
        statusItemRightClickMenu = nil
    }

    private func logStatusItemPlacement() {
        guard let item = statusItem else { return }
        let name = item.autosaveName ?? "nil"
        let defaults = UserDefaults.standard
        let savedVisible = defaults.object(forKey: "NSStatusItem Visible \(name)").map { "\($0)" } ?? "nil"
        let savedPosition = defaults.object(forKey: "NSStatusItem Preferred Position \(name)").map { "\($0)" } ?? "nil"
        let window = item.button?.window
        let windowInfo = window.map {
            "frame=\(NSStringFromRect($0.frame)) occlusionVisible=\($0.occlusionState.contains(.visible)) screen=\($0.screen?.localizedName ?? "nil")"
        } ?? "window=nil"
        let screens = NSScreen.screens.map {
            "\($0.localizedName) frame=\(NSStringFromRect($0.frame)) safeTop=\($0.safeAreaInsets.top) topRight=\($0.auxiliaryTopRightArea.map(NSStringFromRect) ?? "nil")"
        }.joined(separator: "; ")
        DiagnosticLogger.info(
            .launch,
            "statusItem placement: isVisible=\(item.isVisible) autosave=\(name) savedVisible=\(savedVisible) savedPosition=\(savedPosition) image=\(item.button?.image != nil) \(windowInfo) screens=[\(screens)]"
        )
    }

    /// 自动更新会重启应用：用户正在用 PastePlus（截图、录屏、面板或贴图在屏幕上）时先不装。
    private var isBusyForAutomaticUpdate: Bool {
        ScreenRecordConcurrencyPolicy.isBusyForAutomaticUpdate(
            screenshotActive: screenshotController.phase != .idle,
            recordingPhase: screenRecordController.phase
        )
            || historyPanel?.isVisible == true
            || todoPanel?.isVisible == true
            || settingsPanel?.isVisible == true
            || collagePanel?.isVisible == true
            || menuBarDropdown?.isVisible == true
            || ScreenshotPinBoard.shared.hasPins
            || appState.isExportingCollection
    }

    @objc private func checkForUpdatesAction() {
        updateManager.checkForUpdates()
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        guard let event = NSApp.currentEvent else {
            toggleMenuBarDropdown()
            return
        }
        switch event.type {
        case .rightMouseUp:
            showStatusItemContextMenu()
        default:
            toggleMenuBarDropdown()
        }
    }

    private func showStatusItemContextMenu() {
        statusItemRightClickMenu = buildStatusItemRightClickMenu()
        guard let button = statusItem?.button,
              let menu = statusItemRightClickMenu,
              let event = NSApp.currentEvent else {
            return
        }
        NSMenu.popUpContextMenu(menu, with: event, for: button)
    }

    private func toggleMenuBarDropdown() {
        guard !screenshotController.blocksGlobalPanelActions else {
            appState.permissionMessage = L("录制或导出中，请先结束当前任务。", "Recording or exporting in progress. Finish the current task first.")
            return
        }
        if menuBarDropdown?.isVisible == true {
            menuBarDropdown?.hide()
            pasteTargetApplication = nil
            return
        }
        pasteTargetApplication = frontmostExternalApplication()
        if todoPanel?.isPinned != true {
            todoPanel?.hide()
        }
        historyPanel?.hide(reason: "menuBar")
        menuBarDropdown?.show(relativeTo: statusItem?.button)
    }

    @objc private func showSettingsPanelAction() {
        showSettingsPanel()
    }

    private func showHistoryPanel() {
        guard !screenshotController.blocksGlobalPanelActions else {
            appState.permissionMessage = L("录制或导出中，请先结束当前任务。", "Recording or exporting in progress. Finish the current task first.")
            return
        }
        if appState.settings.historyPanelStyle == .cursor {
            showCursorHistoryPanel()
            return
        }
        menuBarDropdown?.hide()
        guard PanelShortcutTogglePolicy.action(isVisible: historyPanel?.isVisible == true) == .show else {
            historyPanel?.hide(reason: "hotkey")
            pasteTargetApplication = nil
            return
        }
        let targetApplication = frontmostExternalApplication()
        pasteTargetApplication = targetApplication
        appState.prepareHistoryPresentation()
        if todoPanel?.isPinned != true {
            todoPanel?.hide()
        }
        // Keep the shortcut path independent of WindowServer window enumeration.
        // The drawer animation moves the already-rendered window on the pointer's screen.
        historyPanel?.show()
    }

    /// 跟随光标形态：历史快捷键在鼠标指针旁打开菜单栏同款面板，再按一次收起。
    private func showCursorHistoryPanel() {
        historyPanel?.hide(reason: "cursor")
        guard PanelShortcutTogglePolicy.action(isVisible: menuBarDropdown?.isVisible == true) == .show else {
            menuBarDropdown?.hide()
            pasteTargetApplication = nil
            return
        }
        pasteTargetApplication = frontmostExternalApplication()
        if todoPanel?.isPinned != true {
            todoPanel?.hide()
        }
        menuBarDropdown?.show(atCursor: NSEvent.mouseLocation)
    }

    /// 全局规则共用查询入口，粘贴前保留原目标应用。
    private func performQuickAction(_ binding: QuickActionBinding) {
        guard !screenshotController.blocksGlobalPanelActions else {
            appState.permissionMessage = L("录制或导出中，请先结束当前任务。", "Recording or exporting in progress. Finish the current task first.")
            return
        }
        let targetApplication = binding.action == .paste ? frontmostExternalApplication() : nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let record = try await self.appState.quickActionRecord(binding)
                guard !self.screenshotController.blocksGlobalPanelActions,
                      !ShortcutRecordingState.shared.suppressesGlobalActions,
                      self.appState.settings.quickActions.contains(binding) else { return }
                guard let record else {
                    self.appState.permissionMessage = L(
                        "\(binding.source.title)历史中没有第 \(binding.position) 项记录。",
                        "No item #\(binding.position) found in \(binding.source.title) history."
                    )
                    NSSound.beep()
                    return
                }
                switch binding.action {
                case .paste:
                    if self.screenshotController.insertQuickPasteIntoTextDraft(record) {
                        return
                    }
                    self.menuBarDropdown?.hide()
                    self.historyPanel?.hide(reason: "quickAction")
                    self.paste(record, targetApplication: targetApplication, source: "quickAction")
                case .pin:
                    guard HistoryPinSupport.pin(record) else {
                        self.appState.permissionMessage = L(
                            "钉图失败：图片不可用，或贴图数量、内存预算已达上限。",
                            "Pin failed: image is unavailable, or the pin count or memory limit has been reached."
                        )
                        NSSound.beep()
                        return
                    }
                    self.menuBarDropdown?.hide()
                    self.historyPanel?.hide(reason: "quickAction")
                case .sendToDevice:
                    // 面板开着就在面板上演示送过去，不收起。
                    DeviceBar.shared.sendFromShortcut(record, to: binding.deviceID)
                case .sendToPreferredAgent:
                    self.menuBarDropdown?.hide()
                    self.historyPanel?.hide(reason: "quickAction")
                    AgentOutboundService.sendRecord(
                        record,
                        to: self.appState.settings.preferredOutboundAgentID,
                        appState: self.appState
                    ) { [weak self] result in
                        switch result {
                        case let .success(message):
                            self?.appState.permissionMessage = message
                        case let .failure(error):
                            self?.appState.permissionMessage = error.localizedDescription
                            NSSound.beep()
                        }
                    }
                case .download:
                    let configuredPath = self.appState.settings.exportDirectoryPath
                    let exportFormat = self.appState.settings.imageExportFormat
                    do {
                        let destination = try await Task.detached(priority: .userInitiated) {
                            try ClipboardRecordExport.save(
                                record,
                                configuredPath: configuredPath,
                                imageFormat: exportFormat
                            )
                        }.value
                        let folderName = destination.deletingLastPathComponent().lastPathComponent
                        self.appState.permissionMessage = L(
                            "已保存到「\(folderName)」：\(destination.lastPathComponent)",
                            "Saved to \(folderName): \(destination.lastPathComponent)"
                        )
                    } catch {
                        self.appState.permissionMessage = L(
                            "下载失败：\(error.localizedDescription)",
                            "Download failed: \(error.localizedDescription)"
                        )
                        NSSound.beep()
                    }
                }
            } catch {
                self.appState.persistenceMessage = L(
                    "读取快速操作记录失败：\(error.localizedDescription)",
                    "Failed to load quick action record: \(error.localizedDescription)"
                )
                NSSound.beep()
            }
        }
    }

    private func handleTodoHotKey() {
        guard !screenshotController.blocksGlobalPanelActions else {
            appState.permissionMessage = L("录制或导出中，请先结束当前任务。", "Recording or exporting in progress. Finish the current task first.")
            return
        }
        let style = appState.settings.historyPanelStyle
        let isHistoryVisible = (style == .cursor ? menuBarDropdown?.isVisible == true : historyPanel?.isVisible == true)
        let action = TodoShortcutRoutingPolicy.action(
            openTodoInHistoryPanel: appState.settings.openTodoInHistoryPanel,
            historyTabs: appState.settings.historyTabs,
            historyPanelVisible: isHistoryVisible,
            currentHistoryTab: appState.currentResolvedHistoryTab
        )
        switch action {
        case .toggleStandaloneTodoPanel:
            showTodoPanel()
        case .showHistoryOnTodos:
            if style == .cursor {
                historyPanel?.hide(reason: "todo")
                pasteTargetApplication = frontmostExternalApplication()
                if todoPanel?.isPinned != true {
                    todoPanel?.hide()
                }
                menuBarDropdown?.show(atCursor: NSEvent.mouseLocation, targetTab: .todos)
            } else {
                menuBarDropdown?.hide()
                pasteTargetApplication = frontmostExternalApplication()
                if todoPanel?.isPinned != true {
                    todoPanel?.hide()
                }
                appState.prepareHistoryPresentation(selecting: .todos)
                historyPanel?.show()
            }
        case .switchVisibleHistoryToTodos:
            if style == .cursor {
                menuBarDropdown?.selectTab(.todos)
            } else {
                appState.requestHistoryTab(.todos)
            }
        case .hideHistoryPanel:
            if style == .cursor {
                menuBarDropdown?.hide()
                pasteTargetApplication = nil
            } else {
                historyPanel?.hide(reason: "todoHotkey")
                pasteTargetApplication = nil
            }
        }
    }

    @discardableResult
    private func ensureTodoPanel() -> FloatingPanelController {
        todoTeardownTask?.cancel()
        todoTeardownTask = nil
        if let existing = todoPanel { return existing }
        let panel = FloatingPanelController(
            title: L("待办", "Todos"),
            size: NSSize(width: 760, height: 540),
            presentation: todoPanelPresentation
        )
        panel.setAutoHide(appState.settings.autoHidePanels)
        panel.setContent(
            TodoPanelView(
                appState: appState,
                onTogglePinned: { [weak self] isPinned in
                    self?.todoPanel?.setPinned(isPinned)
                    if isPinned {
                        self?.todoTeardownTask?.cancel()
                        self?.todoTeardownTask = nil
                    }
                },
                onClose: { [weak self] in self?.todoPanel?.hide() },
                onAutoHideSuspensionChange: { [weak self] suspended in
                    self?.todoPanel?.setAutoHideSuspended(suspended)
                }
            )
        )
        panel.onVisibilityChanged = { [weak self] visible in
            guard let self else { return }
            if visible {
                self.todoTeardownTask?.cancel()
                self.todoTeardownTask = nil
            } else {
                self.scheduleTodoPanelTeardown()
            }
        }
        panel.applyTheme(force: true)
        todoPanel = panel
        return panel
    }

    @discardableResult
    private func ensureSettingsPanel() -> FloatingPanelController {
        settingsTeardownTask?.cancel()
        settingsTeardownTask = nil
        if let existing = settingsPanel { return existing }
        let panel = FloatingPanelController(
            title: L("设置", "Settings"),
            size: NSSize(width: 792, height: 588),
            backgroundStyle: .settings,
            usesSeamlessTitlebar: true
        )
        if let lastSettingsFrame {
            panel.restoreFrame(lastSettingsFrame)
        }
        panel.setContent(
            SettingsPanelView(
                appState: appState,
                updates: updateManager
            )
        )
        panel.onVisibilityChanged = { [weak self] visible in
            guard let self else { return }
            if visible {
                self.settingsTeardownTask?.cancel()
                self.settingsTeardownTask = nil
            } else {
                PanelBackdropImageStore.shared.clearSettingsPreview()
                self.scheduleSettingsPanelTeardown()
            }
        }
        panel.applyTheme(force: true)
        settingsPanel = panel
        return panel
    }

    @discardableResult
    private func ensureCollagePanel() -> FloatingPanelController {
        collageTeardownTask?.cancel()
        collageTeardownTask = nil
        if let existing = collagePanel { return existing }
        let panel = FloatingPanelController(
            title: L("拼图", "Collage"),
            size: NSSize(width: 1100, height: 720),
            backgroundStyle: .settings
        )
        if let lastCollageFrame {
            panel.restoreFrame(lastCollageFrame)
        }
        panel.setContent(
            CollagePanelView(
                appState: appState,
                onClose: { [weak self] in self?.collagePanel?.hide() }
            )
        )
        panel.onVisibilityChanged = { [weak self] visible in
            guard let self else { return }
            if visible {
                self.collageTeardownTask?.cancel()
                self.collageTeardownTask = nil
            } else {
                self.scheduleCollagePanelTeardown()
            }
        }
        panel.applyTheme(force: true)
        collagePanel = panel
        return panel
    }

    /// 设置窗口属于低频界面：关闭后静置 4 秒即销毁窗口与 SwiftUI ViewGraph，释放主题预览与 CoreAnimation 缓冲。
    private func scheduleSettingsPanelTeardown() {
        settingsTeardownTask?.cancel()
        settingsTeardownTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self, !Task.isCancelled,
                  let panel = self.settingsPanel,
                  !panel.isVisible,
                  NSApp.modalWindow == nil else { return }
            self.lastSettingsFrame = panel.currentFrame
            self.settingsPanel = nil
            panel.tearDown()
            PanelBackdropImageStore.shared.clearSettingsPreview()
            CATransaction.flush()
            self.reclaimIdleCachesIfAllPanelsHidden()
        }
    }

    /// 拼图窗口画布缓冲较大（约 24 MB）：关闭后静置 4 秒即销毁释放，下次打开自动按需重建。
    private func scheduleCollagePanelTeardown() {
        collageTeardownTask?.cancel()
        collageTeardownTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self, !Task.isCancelled,
                  let panel = self.collagePanel,
                  !panel.isVisible,
                  NSApp.modalWindow == nil else { return }
            self.lastCollageFrame = panel.currentFrame
            self.collagePanel = nil
            panel.tearDown()
            CATransaction.flush()
            self.reclaimIdleCachesIfAllPanelsHidden()
        }
    }

    /// 未钉住的独立待办窗口关闭后静置 5 秒释放，钉住状态保持常驻。
    private func scheduleTodoPanelTeardown() {
        todoTeardownTask?.cancel()
        todoTeardownTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard let self, !Task.isCancelled,
                  let panel = self.todoPanel,
                  !panel.isVisible,
                  !panel.isPinned,
                  NSApp.modalWindow == nil else { return }
            self.todoPanel = nil
            panel.tearDown()
            CATransaction.flush()
            self.reclaimIdleCachesIfAllPanelsHidden()
        }
    }

    private func showTodoPanel() {
        guard !screenshotController.blocksGlobalPanelActions else {
            appState.permissionMessage = L("录制或导出中，请先结束当前任务。", "Recording or exporting in progress. Finish the current task first.")
            return
        }
        menuBarDropdown?.hide()
        guard PanelShortcutTogglePolicy.action(isVisible: todoPanel?.isVisible == true) == .show else {
            todoPanel?.hide()
            return
        }
        let targetScreen = workingScreen(for: frontmostExternalApplication())
        historyPanel?.hide(reason: "todo")
        ensureTodoPanel().show(on: targetScreen)
    }

    /// 历史面板的尺寸由形态决定，贴靠边缘由用户配置决定。
    private var historyPanelPresentation: PanelPresentation {
        let base: PanelPresentation = appState.settings.historyPanelStyle == .clothesline
            ? .historyClothesline
            : .historyDefault
        return base.placed(at: appState.settings.historyPanelPlacement.edge)
    }

    private var todoPanelPresentation: PanelPresentation {
        PanelPresentation.todoDefault.placed(at: appState.settings.todoPanelPlacement.edge)
    }

    /// 贴靠边缘变化时只重新定位窗口，面板内容保持不动。
    private func applyPanelPlacementSettings() {
        historyPanel?.setPresentation(historyPanelPresentation)
        todoPanel?.setPresentation(todoPanelPresentation)
    }

    /// 历史面板内容装配。标准卡片栏与晾衣架共用同一个窗口，
    /// 形态切换只是换一份 contentView，窗口的层级、动画与自动隐藏逻辑保持不变。
    private func configureHistoryPanelContent() {
        let style = appState.settings.historyPanelStyle
        historyPanel?.setPresentation(historyPanelPresentation)
        historyPanel?.setVibrancySuppressed(appState.settings.panelBackdrop.isActive)

        let onPaste: (ClipboardRecord) -> Void = { [weak self] record in
            let target = self?.resolvedPasteTarget
            self?.historyPanel?.hide(reason: "paste")
            self?.paste(record, targetApplication: target, source: "history-\(style.rawValue)")
        }
        // 待办、二维码不在历史里，粘贴后不当作一次使用写回历史。
        let onPasteDerived: (ClipboardRecord) -> Void = { [weak self] record in
            let target = self?.resolvedPasteTarget
            self?.historyPanel?.hide(reason: "paste")
            self?.paste(record, targetApplication: target, source: "history-\(style.rawValue)-derived", marksUsed: false)
        }
        let onViewTodos: () -> Void = { [weak self] in self?.showTodoPanel() }
        let onOpenCollage: () -> Void = { [weak self] in self?.showCollagePanel() }
        // 历史面板是浮在最上层的抽屉，先收起再打开设置窗口，避免挡住设置。
        let onOpenSettings: () -> Void = { [weak self] in
            self?.historyPanel?.hide(reason: "settings")
            self?.showSettingsPanel()
        }
        let onClose: () -> Void = { [weak self] in self?.historyPanel?.hide(reason: "close") }
        let onAutoHideSuspensionChange: (Bool) -> Void = { [weak self] suspended in
            self?.historyPanel?.setAutoHideSuspended(suspended)
        }

        switch style {
        case .cards, .cursor:
            // 跟随光标形态不显示抽屉面板，这里只保留标准卡片内容作为占位。
            if style == .cursor {
                historyPanel?.hide(reason: "styleChanged")
            }
            historyPanel?.setContent(
                HistoryPanelView(
                    appState: appState,
                    onPaste: onPaste,
                    onPasteDerived: onPasteDerived,
                    onViewTodos: onViewTodos,
                    onOpenCollage: onOpenCollage,
                    onOpenSettings: onOpenSettings,
                    onClose: onClose,
                    onAutoHideSuspensionChange: onAutoHideSuspensionChange
                ),
                scrollsHorizontallyWithWheel: true
            )
        case .clothesline:
            // 透明面板的空白区域必须让点击穿透到下层应用，
            // 因此用带命中区域登记表的宿主视图装配。
            let regionStore = ClotheslineHitRegionStore()
            historyPanel?.setClickThroughContent(
                ClotheslineHistoryPanelView(
                    appState: appState,
                    onPaste: onPaste,
                    onPasteDerived: onPasteDerived,
                    onViewTodos: onViewTodos,
                    onOpenCollage: onOpenCollage,
                    onOpenSettings: onOpenSettings,
                    onClose: onClose,
                    onAutoHideSuspensionChange: onAutoHideSuspensionChange,
                    onDragWindowStateChange: { [weak self] isDragging in
                        self?.historyPanel?.setMouseEventsEnabled(!isDragging)
                    },
                    onRegisterDragRecovery: { [weak self] recovery in
                        self?.historyPanel?.setDragRecovery {
                            recovery()
                            self?.historyPanel?.setMouseEventsEnabled(true)
                        }
                    },
                    hitRegionStore: regionStore
                ),
                regionStore: regionStore
            )
            // 面板隐藏或形态切换时，强制结束进行中的拖拽并复原界面。
            historyPanel?.setDragRecovery { [weak self] in
                self?.historyPanel?.setMouseEventsEnabled(true)
            }
        }
    }

    private func openAgentSettings() {
        if settingsPanel?.isVisible != true {
            SettingsPanelNavigation.pendingSection = .agents
        }
        showSettingsPanel()
    }

    /// 打开设置并切到指定页；设置已经开着时也会切过去。
    private func openSettings(at section: SettingsSection) {
        SettingsPanelNavigation.pendingSection = section
        NotificationCenter.default.post(name: SettingsPanelNavigation.sectionRequested, object: nil)
        showSettingsPanel()
    }

    private func showSettingsPanel() {
        ensureSettingsPanel().show()
    }

    /// 「打开设置」快捷键：没打开时打开，被挡住时带到最前，正在使用时再按一次收起。
    private func toggleSettingsPanel() {
        guard !screenshotController.blocksGlobalPanelActions else {
            appState.permissionMessage = L("录制或导出中，请先结束当前任务。", "Recording or exporting in progress. Finish the current task first.")
            return
        }
        menuBarDropdown?.hide()
        guard PanelShortcutTogglePolicy.action(
            isVisible: settingsPanel?.isVisible == true,
            isInUse: settingsPanel?.isKeyWindow == true
        ) == .show else {
            settingsPanel?.hide()
            return
        }
        historyPanel?.hide(reason: "settings")
        showSettingsPanel()
    }

    /// 启动或切换形态后，等主线程空下来再把历史面板预先布局一遍，第一次打开就不卡。
    private func scheduleHistoryPanelPrewarm() {
        historyPrewarmTask?.cancel()
        historyPrewarmTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.historyPanel?.prewarm()
        }
    }

    private func showCollagePanel() {
        guard !screenshotController.blocksGlobalPanelActions else {
            appState.permissionMessage = L("录制或导出中，请先结束当前任务。", "Recording or exporting in progress. Finish the current task first.")
            return
        }
        menuBarDropdown?.hide()
        guard PanelShortcutTogglePolicy.action(isVisible: collagePanel?.isVisible == true) == .show else {
            collagePanel?.hide()
            return
        }
        historyPanel?.hide(reason: "collage")
        ensureCollagePanel().show()
    }

    private func startScreenshot(
        postSelectionAction: ScreenshotCapturePostSelectionAction = .none,
        preset: ScreenshotQuickPreset? = nil
    ) {
        if screenshotController.blocksScreenshotStart {
            DiagnosticLogger.warn(
                .screenshot,
                "start blocked=recording action=\(postSelectionAction.rawValue) preset=\(preset?.displayTitle ?? "-") phase=\(screenshotController.phase)"
            )
            appState.permissionMessage = L("录制或导出中，请先结束当前任务。", "Recording or exporting in progress. Finish the current task first.")
            return
        }
        DiagnosticLogger.info(.screenshot, "start requested action=\(postSelectionAction.rawValue) preset=\(preset?.displayTitle ?? "-")")
        // Do not hide history / todo / settings / collage — capture includes open PastePlus UI
        // so users can screenshot their own panels.
        screenshotController.start(postSelectionAction: postSelectionAction, preset: preset)
    }

    private func frontmostExternalApplication() -> NSRunningApplication? {
        externalApplicationTracker.currentExternalApplication()
    }

    private func workingScreen(for application: NSRunningApplication?) -> NSScreen? {
        guard let application else {
            return nil
        }
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]],
              let primaryTop = NSScreen.screens.first?.frame.maxY else {
            return nil
        }

        for window in windows {
            guard let ownerPID = window[kCGWindowOwnerPID as String] as? Int,
                  ownerPID == Int(application.processIdentifier),
                  let layer = window[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let boundsDictionary = window[kCGWindowBounds as String] as? NSDictionary,
                  let quartzFrame = CGRect(dictionaryRepresentation: boundsDictionary),
                  !quartzFrame.isEmpty else {
                continue
            }
            let appKitFrame = NSRect(
                x: quartzFrame.minX,
                y: primaryTop - quartzFrame.maxY,
                width: quartzFrame.width,
                height: quartzFrame.height
            )
            return NSScreen.screens
                .map { ($0, $0.frame.intersection(appKitFrame).area) }
                .filter { $0.1 > 0 }
                .max { $0.1 < $1.1 }?
                .0
        }
        return nil
    }

    private func applyAutoHideSetting() {
        historyPanel?.setAutoHide(appState.settings.autoHidePanels)
        todoPanel?.setAutoHide(appState.settings.autoHidePanels)
    }

    private func applyThemeSetting() {
        historyPanel?.setVibrancySuppressed(appState.settings.panelBackdrop.isActive)
        historyPanel?.applyTheme()
        todoPanel?.applyTheme()
        settingsPanel?.applyTheme()
        collagePanel?.applyTheme()
        menuBarDropdown?.applyTheme()
    }

    /// 所有预览型浮窗面板均隐藏后，主动释放缩略图、QuickLook 与悬挂件缓存，并冲刷 CoreAnimation 离屏图层与堆碎片。
    private func reclaimIdleCachesIfAllPanelsHidden() {
        let hasVisiblePreviewPanel = (historyPanel?.isVisible == true)
            || (collagePanel?.isVisible == true)
            || (menuBarDropdown?.isVisible == true)
        guard !hasVisiblePreviewPanel else { return }
        ImagePreviewCache.clear()
        FileRecordSupport.clearThumbnails()
        ClotheslineFastenerImageCache.clear()
        if settingsPanel?.isVisible != true {
            PanelBackdropImageStore.shared.clearSettingsPreview()
        }
        let hasAnyVisiblePanel = (settingsPanel?.isVisible == true)
            || (todoPanel?.isVisible == true)
        if !hasAnyVisiblePanel {
            AppSymbols.clearSizedIconCache()
        }
        Task { @MainActor [weak self] in
            // 等 SwiftUI 将挂起态的空视图提交到 NSHostingView 后，立刻做一次离屏布局以卸载旧子视图和图层。
            await Task.yield()
            guard let self else { return }
            self.historyPanel?.flushHiddenLayoutIfNeeded()
            self.menuBarDropdown?.flushHiddenLayoutIfNeeded()
            CATransaction.flush()
            self.scheduleAllocatorPressureRelief()
        }
    }

    /// 面板与缓存释放后稍等片刻让自动释放池排空，再向 libmalloc 请求归还空闲碎片页给操作系统。
    private func scheduleAllocatorPressureRelief() {
        allocatorReliefTask?.cancel()
        allocatorReliefTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard let self, !Task.isCancelled else { return }
            let hasAnyVisiblePanel = (self.historyPanel?.isVisible == true)
                || (self.collagePanel?.isVisible == true)
                || (self.menuBarDropdown?.isVisible == true)
                || (self.settingsPanel?.isVisible == true)
                || (self.todoPanel?.isVisible == true)
            guard !hasAnyVisiblePanel else { return }
            _ = malloc_zone_pressure_relief(nil, 0)
        }
    }

    /// 粘贴目标：面板打开后用户切到过的外部应用优先。
    ///
    /// 晾衣架面板可以点穿，用户常常先点进下层应用定位光标再双击卡片，
    /// 这时目标应是刚点进的应用，而不是打开面板那一刻的前台应用。
    /// 没有切换过时两者相同。
    private var resolvedPasteTarget: NSRunningApplication? {
        externalApplicationTracker.currentExternalApplication()
            ?? pasteTargetApplication
    }

    private func paste(
        _ record: ClipboardRecord,
        targetApplication: NSRunningApplication? = nil,
        source: String,
        marksUsed: Bool = true
    ) {
        let target = targetApplication ?? resolvedPasteTarget
        PasteController.paste(record: record, targetApplication: target, source: source) { [weak self] result in
            guard let self else { return }
            if marksUsed {
                if case .writeFailed = result { } else { self.appState.markRecordUsed(record) }
            }
            switch result {
            case .pasted:
                SoundFeedbackManager.shared.play(.clipboardPaste)
            case .copiedNeedsPermission(let prompted):
                self.appState.permissionMessage = prompted
                    ? L(
                        "自动粘贴需要开启辅助功能权限。当前记录已复制到剪贴板。若你已经授权，请重新构建后的应用从辅助功能列表中移除再添加一次。",
                        "Auto-paste requires Accessibility permission. The item has been copied to the clipboard. If you already granted access, remove and re-add the app in Accessibility settings."
                    )
                    : L(
                        "当前记录已复制，但自动粘贴仍需要辅助功能权限。",
                        "Item copied, but auto-paste still requires Accessibility permission."
                    )
                if prompted {
                    self.showSettingsPanel()
                }
            case .writeFailed:
                self.appState.permissionMessage = L(
                    "无法粘贴：原始数据不可用，或文件已被移动或删除。",
                    "Cannot paste: original data is unavailable, or the file was moved or deleted."
                )
            case .copiedNoTarget:
                self.appState.permissionMessage = L(
                    "已复制，未找到仍在运行的目标应用，未自动粘贴。",
                    "Copied, but no running target app was found for auto-paste."
                )
            case .activationFailed:
                self.appState.permissionMessage = L(
                    "已复制，但目标应用未能在超时内激活，未发送粘贴快捷键。",
                    "Copied, but the target app did not activate in time to receive the paste shortcut."
                )
            }
        }
        pasteTargetApplication = nil
    }
}

private extension NSRect {
    var area: CGFloat {
        width * height
    }
}

#if PASTEPLUS_DEBUG_TOOLS
// MARK: - Control Plane Debug Entry Points

extension AppDelegate {
    struct DebugWindowSnapshot: Sendable {
        let key: String
        let windowNumber: Int
        let isVisible: Bool
        let level: Int
        let frame: NSRect
    }

    func debugShowHistoryPanel(on screen: NSScreen?, autoHide: Bool) {
        appState.prepareHistoryPresentation()
        historyPanel?.setAutoHideSuspended(!autoHide)
        historyPanel?.show(on: screen, animated: false)
    }

    func debugShowTodoPanel(on screen: NSScreen?, autoHide: Bool) {
        let panel = ensureTodoPanel()
        panel.setAutoHideSuspended(!autoHide)
        panel.show(on: screen, animated: false)
    }

    func debugShowSettingsPanel(on screen: NSScreen?, width: CGFloat? = nil, height: CGFloat? = nil) {
        let panel = ensureSettingsPanel()
        if let width, let height {
            panel.setWindowSize(NSSize(width: width, height: height))
        }
        panel.show(on: screen, animated: false)
    }

    func debugShowCollagePanel(on screen: NSScreen?, width: CGFloat? = nil, height: CGFloat? = nil) {
        let panel = ensureCollagePanel()
        if let width, let height {
            panel.setWindowSize(NSSize(width: width, height: height))
        }
        panel.show(on: screen, animated: false)
    }

    func debugShowDropdown(at point: NSPoint, autoHide: Bool) {
        menuBarDropdown?.setAutoHideSuspended(!autoHide)
        menuBarDropdown?.show(atCursor: point)
    }

    func debugMovePanel(named name: String, origin: NSPoint) {
        switch name.lowercased() {
        case "history": historyPanel?.setFrameOrigin(origin)
        case "todo": ensureTodoPanel().setFrameOrigin(origin)
        case "settings": ensureSettingsPanel().setFrameOrigin(origin)
        case "collage": ensureCollagePanel().setFrameOrigin(origin)
        default: break
        }
    }

    /// 收起面板时一并恢复自动隐藏，避免调试时的暂停状态残留到之后的手动操作。
    func debugHidePanel(named name: String) {
        let target = name.lowercased()
        let hidesAll = !["history", "todo", "settings", "collage", "dropdown"].contains(target)
        if hidesAll || target == "history" {
            historyPanel?.setAutoHideSuspended(false)
            historyPanel?.hide(animated: false, reason: "controlPlane")
        }
        if hidesAll || target == "todo" {
            todoPanel?.setAutoHideSuspended(false)
            todoPanel?.hide(animated: false, reason: "controlPlane")
        }
        if hidesAll || target == "settings" {
            settingsPanel?.hide(animated: false, reason: "controlPlane")
        }
        if hidesAll || target == "collage" {
            collagePanel?.hide(animated: false, reason: "controlPlane")
        }
        if hidesAll || target == "dropdown" {
            menuBarDropdown?.setAutoHideSuspended(false)
            menuBarDropdown?.hide(animated: false)
        }
    }

    func debugStartScreenshotDemo(on screen: NSScreen?, mode: String) async -> Bool {
        guard let targetScreen = screen ?? NSScreen.main ?? NSScreen.screens.first else {
            return false
        }
        return await screenshotController.startDemoSession(on: targetScreen, mode: mode)
    }

    func debugDismissScreenshotDemo() {
        screenshotController.cancel()
    }

    /// 用户正在进行真实截图/录屏（不是控制通道打开的演示会话）。此时遮罩窗口里是整屏画面，不允许自截图。
    var debugIsRealCaptureSessionActive: Bool {
        (screenshotController.phase != .idle && !screenshotController.isDemoSessionActive)
            || screenRecordController.isActive
    }

    func debugWindowSnapshots(backdropWindowNumber: Int?, backdropFrame: NSRect?) -> [DebugWindowSnapshot] {
        var result: [DebugWindowSnapshot] = []
        if let bid = backdropWindowNumber, let frame = backdropFrame {
            result.append(DebugWindowSnapshot(key: "backdrop", windowNumber: bid, isVisible: true, level: NSWindow.Level.normal.rawValue, frame: frame))
        }
        let panels: [(String, FloatingPanelController?)] = [
            ("history", historyPanel),
            ("todo", todoPanel),
            ("settings", settingsPanel),
            ("collage", collagePanel)
        ]
        for (key, panel) in panels {
            guard let panel else { continue }
            result.append(DebugWindowSnapshot(key: key, windowNumber: panel.windowNumber, isVisible: panel.isVisible, level: panel.windowLevel, frame: panel.windowFrame))
        }
        if let p = menuBarDropdown {
            result.append(DebugWindowSnapshot(key: "dropdown", windowNumber: p.windowNumber, isVisible: p.isVisible, level: p.windowLevel, frame: p.windowFrame))
        }
        if let hud = SyncController.shared.hud.debugPanel {
            result.append(DebugWindowSnapshot(key: "syncHUD", windowNumber: hud.windowNumber, isVisible: hud.isVisible, level: hud.level.rawValue, frame: hud.frame))
        }
        for (idx, pin) in ScreenshotPinBoard.shared.windowFrames.enumerated() {
            result.append(DebugWindowSnapshot(key: "pin-\(idx)", windowNumber: pin.windowNumber, isVisible: true, level: pin.level, frame: pin.frame))
        }
        for snap in screenshotController.debugWindowSnapshots() + screenRecordController.debugWindowSnapshots() {
            result.append(DebugWindowSnapshot(key: snap.key, windowNumber: snap.windowNumber, isVisible: true, level: snap.level, frame: snap.frame))
        }
        return result
    }
}
#endif
