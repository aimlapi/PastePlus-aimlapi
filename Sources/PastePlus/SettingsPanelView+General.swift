import AppKit
import PastePlusCore
import SwiftUI

extension SettingsPanelView {
    dynamic var generalSettings: ViewPart<some View> { ViewPart {
        let currentVersion = SettingsGuidance.currentAppVersion()
        let guidance = appState.settings.settingsGuidance

        return VStack(alignment: .leading, spacing: 20) {
            if !guidance.quickStartDismissed {
                SettingsQuickStartCard(
                    historyShortcut: appState.settings.historyHotKey.displayString,
                    screenshotShortcut: appState.settings.screenshotHotKey.displayString,
                    accessibilityGranted: accessibilityGranted,
                    screenCaptureGranted: screenCaptureGranted,
                    onOpenAccessibility: { openAccessibilitySettings() },
                    onOpenScreenCapture: { openScreenCaptureSettings() },
                    onDismiss: {
                        appState.updateSettings {
                            $0.settingsGuidance.dismissQuickStart()
                        }
                    }
                )
            } else if guidance.shouldShowUpdateBanner(currentVersion: currentVersion) {
                SettingsUpdateMicroBanner(
                    version: currentVersion,
                    onOpenChangelog: {
                        NSWorkspace.shared.open(AppLinks.changelogURL)
                    },
                    onDismiss: {
                        appState.updateSettings {
                            $0.settingsGuidance.dismissUpdateBanner(version: currentVersion)
                        }
                    }
                )
            }

            SettingsGroup(title: L("基本", "General")) {
                SettingsRow(title: L("语言", "Language")) {
                    SettingsSegmentedPicker(
                        selection: languageBinding,
                        options: AppLanguage.allCases.map {
                            .init(value: $0, title: $0.compactDisplayName)
                        }
                    )
                }

                SettingsDivider()

                SettingsRow(
                    title: L("开机自启动", "Launch at Login"),
                    detail: launchAtLoginDetail,
                    isEnabled: appState.launchAtLoginStatus.canToggle
                ) {
                    SettingsToggle(isOn: launchAtLoginBinding)
                        .disabled(!appState.launchAtLoginStatus.canToggle)
                }

                SettingsDivider()

                menuBarIconRows
            }

            basicSoundFeedbackGroup

            SettingsGroup(
                title: L("文件保存", "File Saving"),
                help: L(
                    "应用于截图保存、贴图保存、历史图片下载、拼图与二维码导出；不影响剪贴板复制粘贴。",
                    "Applies to saved screenshots, pins, history downloads, collages, and QR exports; clipboard copy & paste are unaffected."
                )
            ) {
                SettingsRow(
                    title: L("图片与下载位置", "Images & Downloads"),
                    detail: exportDirectoryDetail
                ) {
                    HStack(spacing: 8) {
                        if !appState.settings.exportDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button(L("恢复默认", "Reset")) {
                                appState.updateSettings {
                                    $0.exportDirectoryPath = ""
                                }
                            }
                            .buttonStyle(CapsuleActionButtonStyle())
                        }
                        Button {
                            chooseExportDirectory()
                        } label: {
                            Label(L("选择…", "Choose…"), appSymbol: "folder")
                        }
                        .buttonStyle(CapsuleActionButtonStyle())
                    }
                }

                SettingsDivider()

                SettingsRow(
                    title: L("图片保存格式", "Image Save Format"),
                    isNew: isFeatureNew(FeatureBadgeCatalog.imageExportFormat),
                    isHighlighted: highlightedTargetID == "image_export_format"
                ) {
                    SettingsSegmentedPicker(
                        selection: imageExportFormatBinding,
                        options: ImageExportFormat.allCases.map {
                            .init(value: $0, title: $0.displayName)
                        }
                    )
                }
                .id("image_export_format")

                SettingsDivider()

                SettingsRow(
                    title: L("Markdown 导出位置", "Markdown Export Location"),
                    detail: markdownExportDirectoryDetail,
                    isHighlighted: highlightedTargetID == "markdown_export_directory"
                ) {
                    HStack(spacing: 8) {
                        if !appState.settings.markdownExportDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button(L("恢复默认", "Reset")) {
                                appState.updateSettings {
                                    $0.markdownExportDirectoryPath = ""
                                }
                            }
                            .buttonStyle(CapsuleActionButtonStyle())
                        }
                        Button {
                            chooseMarkdownExportDirectory()
                        } label: {
                            Label(L("选择…", "Choose…"), appSymbol: "folder")
                        }
                        .buttonStyle(CapsuleActionButtonStyle())
                    }
                }
                .id("markdown_export_directory")
            }
        }
    } }

    private var basicSoundFeedbackGroup: some View {
        let isEnabled = appState.settings.soundFeedback.isEnabled
        let hasCustomEventSounds = appState.settings.soundFeedback.eventSounds != SoundFeedbackSettings.defaultEventSounds()
        return SettingsGroup(title: L("操作音效", "Sound Feedback")) {
            SettingsRow(
                title: L("启用操作音效", "Enable Sound Feedback"),
                detail: L("录屏时自动静音", "Muted while recording"),
                isNew: isFeatureNew(FeatureBadgeCatalog.soundFeedback)
            ) {
                SettingsToggle(isOn: soundFeedbackEnabledBinding)
            }

            if isEnabled {
                SettingsDivider()

                SettingsRow(title: L("音量", "Volume")) {
                    SettingsSliderControl(
                        value: $soundVolumeDraft,
                        range: 0...1,
                        valueText: "\(Int((soundVolumeDraft * 100).rounded()))%",
                        accessibilityLabel: L("音量", "Volume"),
                        onEditingChanged: { editing in
                            isEditingSoundVolume = editing
                            if !editing {
                                commitSoundVolumeIfNeeded()
                            }
                        },
                        canReset: abs(soundVolumeDraft - SoundFeedbackSettings.defaultVolume) > 0.005,
                        resetHelp: L("恢复默认音量", "Reset volume")
                    ) {
                        soundVolumeDraft = SoundFeedbackSettings.defaultVolume
                        commitSoundVolumeIfNeeded()
                    }
                }

                SettingsDivider()

                Button {
                    withAnimation(reduceMotion ? nil : PanelDesign.quickAnimation) {
                        isSoundEventsExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: isSoundEventsExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(PanelDesign.textSecondary)
                            .frame(width: 12, height: 12)
                        Text(L("自定义各事件音色", "Customize Event Sounds"))
                            .font(PanelDesign.captionFont.weight(.semibold))
                            .foregroundStyle(PanelDesign.textPrimary)
                        if hasCustomEventSounds {
                            Text(L("已自定义", "Customized"))
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(PanelDesign.accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(PanelDesign.accent.opacity(0.12))
                                .clipShape(PanelChromeShape(role: .capsule))
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .id("sound_events")

                if isSoundEventsExpanded {
                    inlineSoundEventRows
                }
            }
        }
    }

    @ViewBuilder
    private dynamic var inlineSoundEventRows: ViewPart<some View> { ViewPart {
        let soundSettings = appState.settings.soundFeedback
        let catalog = soundManager.catalog
        let isHighlighted = highlightedTargetID == "sound_events"

        ForEach(Array(SoundFeedbackEvent.allCases.enumerated()), id: \.element) { index, event in
            let currentChoice = soundSettings.choice(for: event)
            SettingsDivider()
            SettingsRow(title: event.title, isHighlighted: isHighlighted && index == 0) {
                HStack(spacing: 8) {
                    Picker("", selection: soundChoiceBinding(for: event)) {
                        Text(L("无（静音）", "None (Silent)"))
                            .tag(SoundChoice.none)

                        if !catalog.contains(currentChoice) {
                            Divider()
                            Text(fallbackSoundChoiceTitle(currentChoice, catalog: catalog))
                                .tag(currentChoice)
                        }

                        if !catalog.coreAudioSounds.isEmpty || !catalog.systemSounds.isEmpty {
                            Section(L("系统内置", "Built-in System")) {
                                ForEach(catalog.coreAudioSounds, id: \.fileName) { entry in
                                    Text(entry.displayName)
                                        .tag(entry.choice)
                                }
                                ForEach(catalog.systemSounds, id: \.self) { name in
                                    Text(name)
                                        .tag(SoundChoice.system(name: name))
                                }
                            }
                        }

                        if !catalog.userSounds.isEmpty {
                            Section(L("用户音效", "User Sounds")) {
                                ForEach(catalog.userSounds, id: \.self) { fileName in
                                    Text(catalog.displayName(forUserSound: fileName))
                                        .tag(SoundChoice.userSound(fileName: fileName))
                                }
                            }
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 184)

                    Button {
                        SoundFeedbackManager.shared.audition(
                            currentChoice,
                            volume: soundVolumeDraft,
                            fallbackEvent: event
                        )
                    } label: {
                        Image(appSymbol: "speaker.wave.2", pointSize: 12)
                    }
                    .buttonStyle(IconOnlyButtonStyle())
                    .disabled(currentChoice == .none || soundVolumeDraft <= 0.001)
                    .help(L("试听当前音效", "Preview Sound"))
                    .accessibilityLabel(L("试听 \(event.title)", "Preview \(event.title)"))
                }
            }
        }

        SettingsDivider()

        HStack(alignment: .center, spacing: 12) {
            Text(L("支持 ~/Library/Sounds/ 自定义音频", "Custom audio: ~/Library/Sounds/"))
            .font(PanelDesign.captionFont)
            .foregroundStyle(PanelDesign.textMuted)
            .lineSpacing(1.5)
            .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 8)

            Button(L("恢复默认音色", "Reset Defaults")) {
                appState.updateSettings {
                    $0.soundFeedback.eventSounds = SoundFeedbackSettings.defaultEventSounds()
                }
            }
            .buttonStyle(CapsuleActionButtonStyle())
            .disabled(soundSettings.eventSounds == SoundFeedbackSettings.defaultEventSounds())
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    } }

    // MARK: - Helpers & Bindings

    /// 仅在需要用户处理或更新失败时解释开机自启动状态。
    private var launchAtLoginDetail: String? {
        if let message = appState.launchAtLoginMessage {
            return message
        }
        guard appState.launchAtLoginStatus == .requiresApproval else { return nil }
        return appState.launchAtLoginStatus.settingsDetail
    }

    func commitSoundVolumeIfNeeded() {
        isEditingSoundVolume = false
        let committed = soundVolumeDraft
        guard abs(appState.settings.soundFeedback.volume - committed) > 0.0001 else { return }
        appState.updateSettings {
            $0.soundFeedback.volume = committed
        }
    }

    private var soundFeedbackEnabledBinding: Binding<Bool> {
        Binding(
            get: { appState.settings.soundFeedback.isEnabled },
            set: { enabled in
                appState.updateSettings { $0.soundFeedback.isEnabled = enabled }
            }
        )
    }

    private func soundChoiceBinding(for event: SoundFeedbackEvent) -> Binding<SoundChoice> {
        Binding(
            get: { appState.settings.soundFeedback.choice(for: event) },
            set: { newChoice in
                appState.updateSettings {
                    $0.soundFeedback.setChoice(newChoice, for: event)
                }
            }
        )
    }

    private func fallbackSoundChoiceTitle(_ choice: SoundChoice, catalog: SoundFeedbackCatalog) -> String {
        switch choice {
        case .none:
            return L("无（静音）", "None (Silent)")
        case let .system(name):
            return L("\(name)（不可用）", "\(name) (Unavailable)")
        case let .coreAudioSystem(fileName):
            let base = SoundFeedbackCatalogSpec.coreAudioEntry(for: fileName)?.displayName ?? fileName
            return L("\(base)（不可用）", "\(base) (Unavailable)")
        case let .userSound(fileName):
            let base = catalog.displayName(forUserSound: fileName)
            return L("\(base)（不可用）", "\(base) (Unavailable)")
        }
    }

    private var languageBinding: Binding<AppLanguage> {
        Binding {
            appState.settings.language
        } set: { value in
            appState.updateSettings { $0.language = value }
        }
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding {
            appState.launchAtLoginStatus.isSwitchOn
        } set: { value in
            appState.setLaunchAtLoginEnabled(value)
        }
    }

    /// 设置了「打开设置」快捷键才能隐藏图标；隐藏后右键菜单也没有了，在这里补上退出。
    private dynamic var menuBarIconRows: ViewPart<some View> { ViewPart {
        let shortcut = appState.settings.openSettingsHotKey

        SettingsRow(
            title: L("在菜单栏显示图标", "Show Icon in Menu Bar"),
            detail: shortcut.isAssigned
                ? L(
                    "关闭后按 \(shortcut.displayString) 打开设置，也可以从历史面板进入",
                    "When off, press \(shortcut.displayString) to open Settings, or open it from the history panel"
                )
                : L(
                    "要隐藏图标，先给「打开设置」设一个快捷键",
                    "To hide the icon, set a shortcut for Open Settings first"
                ),
            isHighlighted: highlightedTargetID == "show_menu_bar_icon"
        ) {
            HStack(spacing: 12) {
                if !shortcut.isAssigned {
                    Button {
                        navigateTo(section: .shortcuts, highlightID: "open_settings_shortcut")
                    } label: {
                        Text(L("设置快捷键 →", "Set Shortcut →"))
                            .font(PanelDesign.captionFont.weight(.semibold))
                            .foregroundStyle(PanelDesign.accent)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                }
                SettingsToggle(isOn: showMenuBarIconBinding)
                    .disabled(!shortcut.isAssigned)
            }
        }
        .id("show_menu_bar_icon")

        if !appState.settings.showMenuBarIcon {
            SettingsDivider()

            SettingsRow(
                title: L("退出 PastePlus", "Quit PastePlus"),
                detail: L("图标隐藏后，从这里退出应用", "With the icon hidden, quit the app from here")
            ) {
                Button(L("退出", "Quit")) { NSApp.terminate(nil) }
                    .buttonStyle(CapsuleActionButtonStyle())
            }
        }
    } }

    private var showMenuBarIconBinding: Binding<Bool> {
        Binding {
            appState.settings.showMenuBarIcon
        } set: { value in
            appState.updateSettings { $0.showMenuBarIcon = value }
        }
    }

    private var imageExportFormatBinding: Binding<ImageExportFormat> {
        Binding {
            appState.settings.imageExportFormat
        } set: { value in
            appState.updateSettings {
                $0.imageExportFormat = value
            }
        }
    }

    private var exportDirectoryDetail: String {
        let path = appState.settings.exportDirectoryPath
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if path.isEmpty {
            return L("默认（下载）", "Default (Downloads)")
        }
        return path
    }

    private func chooseExportDirectory() {
        chooseDirectory(
            message: L("选择图片与下载默认保存目录", "Choose the default folder for images and downloads"),
            initialDirectory: ClipboardRecordExport.resolvedDirectory(
                configuredPath: appState.settings.exportDirectoryPath
            )
        ) { path in
            appState.updateSettings { $0.exportDirectoryPath = path }
        }
    }

    private var markdownExportDirectoryDetail: String {
        let path = appState.settings.markdownExportDirectoryPath
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if path.isEmpty {
            return L("默认（下载）", "Default (Downloads)")
        }
        return path
    }

    private func chooseMarkdownExportDirectory() {
        chooseDirectory(
            message: L("选择收藏夹 Markdown 导出默认保存目录", "Choose the default folder for Markdown collection exports"),
            initialDirectory: ClipboardRecordExport.resolvedDirectory(
                configuredPath: appState.settings.markdownExportDirectoryPath
            )
        ) { path in
            appState.updateSettings { $0.markdownExportDirectoryPath = path }
        }
    }
}
