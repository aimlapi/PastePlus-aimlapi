import AppKit
import PastePlusCore
import SwiftUI

extension SettingsPanelView {
    var screenshotSettings: some View {
        let elementSnapDelayMs = ScreenshotStyle.clampedElementSnapDelayMilliseconds(
            appState.settings.screenshotStyle.elementSnapDelayMilliseconds
        )
        return VStack(alignment: .leading, spacing: 20) {
            SettingsGroup(
                title: L("截图流程", "Capture Action"),
                footer: L(
                    "直出模式下松手前按住 ⌥ 可临时进入标注。",
                    "Hold ⌥ before releasing to annotate instead."
                )
            ) {
                SettingsRow(title: L("选区后默认动作", "After Selection")) {
                    Picker(L("选区后动作", "After Selection"), selection: postSelectionActionBinding) {
                        ForEach(ScreenshotPostSelectionAction.allCases) { action in
                            Text(action.title).tag(action)
                        }
                    }
                    .settingsMenuPicker()
                }
            }

            screenshotQuickPresetsSection

            if let hotKeyMessage = appState.hotKeyMessage {
                shortcutFeedbackBanner(hotKeyMessage)
            }

            SettingsGroup(
                title: L("输出样式", "Output Style"),
                help: L("应用于复制与导出截图的默认外观；截图过程中可在工具栏「外观」面板里临时调整并实时预览。", "Default appearance for copied and exported screenshots; you can also live-preview temporary changes from the Style popover during capture.")
            ) {
                ScreenshotStyleMiniPreview(style: appState.settings.screenshotStyle)
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
                    .padding(.bottom, 6)

                SettingsDivider()

                SettingsRow(title: L("截图圆角", "Corner Radius")) {
                    SettingsNumericControl(value: screenshotCornerBinding, range: 0...200, unit: "pt")
                }

                SettingsDivider()

                SettingsRow(title: L("截图间距", "Padding")) {
                    SettingsNumericControl(value: screenshotPaddingBinding, range: 0...120, unit: "pt")
                }

                SettingsDivider()

                SettingsRow(
                    title: L("截图阴影", "Shadow"),
                    help: L("随间距缩放，间距为 0 时自动隐藏。", "Scales with padding; hidden at 0 pt.")
                ) {
                    SettingsToggle(isOn: screenshotShadowBinding)
                }

                SettingsDivider()

                SettingsRow(
                    title: L("卡片细描边", "Card Border"),
                    help: L("为截图边缘增加 1 pt 半透明描边，深浅背景下轮廓更清晰。", "Adds a subtle 1 pt hairline border so card edges stay crisp against any backdrop.")
                ) {
                    SettingsToggle(isOn: screenshotCardBorderBinding)
                }

                SettingsDivider()

                SettingsRow(
                    title: L("默认背景框", "Default Backdrop"),
                    detail: L("导出与复制截图时可叠加纯色、渐变或自动取色衬底。", "Optional solid, gradient, or auto-tinted framing behind exports.")
                ) {
                    Picker(L("默认背景框", "Default Backdrop"), selection: screenshotBackdropBinding) {
                        ForEach(ScreenshotBackdropPreset.allCases) { preset in
                            Text(preset.title).tag(preset)
                        }
                    }
                    .settingsMenuPicker()
                }

                if appState.settings.screenshotStyle.backdropPreset != .none {
                    SettingsDivider()

                    SettingsRow(
                        title: L("默认外框比例", "Default Frame Ratio"),
                        detail: L("仅扩张背景衬底以贴合目标比例，不会裁切截图内容。", "Expands backdrop padding to match the aspect ratio without cropping content.")
                    ) {
                        Picker(L("默认外框比例", "Default Frame Ratio"), selection: screenshotBackdropAspectRatioBinding) {
                            ForEach(ScreenshotBackdropAspectRatio.allCases) { ratio in
                                Text(ratio.title).tag(ratio)
                            }
                        }
                        .settingsMenuPicker()
                    }
                }

                SettingsDivider()

                SettingsRow(
                    title: L("默认窗口顶栏", "Default Window Chrome"),
                    detail: L("在截图上方附加浅色/深色窗口栏或极简眉栏。", "Optionally prepend a window header chrome bar on export.")
                ) {
                    Picker(L("默认窗口顶栏", "Default Window Chrome"), selection: screenshotWindowChromeBinding) {
                        ForEach(ScreenshotWindowChrome.allCases) { chrome in
                            Text(chrome.title).tag(chrome)
                        }
                    }
                    .settingsMenuPicker()
                }
            }

            SettingsGroup(
                title: L("文字识别与翻译", "OCR & Translation"),
                help: L("截图提字后可直接触发翻译与原位译文图；支持系统离线翻译、本机 CLI Agent（Claude / Codex / Antigravity）及自定义大模型。", "Translate recognized screenshot text via Apple system translation, local CLI agents (Claude / Codex / Antigravity), or configured model endpoints.")
            ) {
                ScreenshotTranslationEngineSettingsRow(
                    appState: appState,
                    selection: screenshotTranslationProviderBinding,
                    onConfigureModels: { navigateTo(section: .agents) }
                )
            }

            SettingsGroup(title: L("截图记忆", "Capture Memory")) {
                SettingsRow(
                    title: L("记住最近截图", "Remember Recent Captures"),
                    detail: L("保留最近 5 次截图与标注", "Keeps last 5 captures and annotations")
                ) {
                    SettingsToggle(isOn: rememberScreenshotScreenBinding)
                }

                SettingsDivider()

                SettingsRow(title: L("启动时恢复贴图", "Restore Pins on Launch")) {
                    SettingsToggle(isOn: restorePinsOnLaunchBinding)
                }
            }

            SettingsAdvancedSection(
                isExpanded: advancedBinding(for: .screenshot),
                hasUnseenBadge: appState.settings.settingsGuidance.hasUnseenFeatures(in: .screenshot, isAdvanced: true),
                customizedCount: screenshotAdvancedCustomizedCount(elementSnapDelayMs: elementSnapDelayMs)
            ) {
                SettingsGroup(title: L("选区与吸附", "Selection & Snapping")) {
                    SettingsRow(
                        title: L("元素吸附延迟", "Element Snap Delay"),
                        help: L("0 ms 为即时吸附界面元素，调大需悬停更久。", "0 ms snaps immediately to UI elements; higher waits longer.")
                    ) {
                        SettingsSliderControl(
                            value: screenshotElementSnapDelayBinding,
                            range: Double(ScreenshotStyle.elementSnapDelayRange.lowerBound)...Double(ScreenshotStyle.elementSnapDelayRange.upperBound),
                            step: Double(ScreenshotStyle.elementSnapDelayStep),
                            valueText: "\(elementSnapDelayMs) ms",
                            accessibilityLabel: L("元素吸附延迟", "Element Snap Delay"),
                            canReset: elementSnapDelayMs != ScreenshotStyle.defaultElementSnapDelayMilliseconds,
                            resetHelp: L("恢复默认延迟", "Reset delay")
                        ) {
                            appState.updateSettings {
                                $0.screenshotStyle.elementSnapDelayMilliseconds = ScreenshotStyle.defaultElementSnapDelayMilliseconds
                            }
                        }
                    }

                    SettingsDivider()

                    SettingsRow(
                        title: L("穿透截取被遮挡窗口", "Capture Occluded Windows"),
                        help: L(
                            "自动吸附到下方窗口或其元素时，悬停透视预览并截取该窗口无遮挡的实际画面（不改变系统窗口顺序，手动框选仍截视觉合成画面）。",
                            "When snapping to a lower window or its elements, preview and capture the window's unoccluded content without reordering system windows (manual marquee drag still captures the visual composite)."
                        )
                    ) {
                        SettingsToggle(isOn: captureOccludedWindowsBinding)
                    }
                }

                SettingsGroup(title: L("标注习惯", "Annotations")) {
                    SettingsRow(title: L("记住上次工具", "Remember Last Tool")) {
                        SettingsToggle(isOn: screenshotRememberToolBinding)
                    }

                    if !appState.settings.screenshotStyle.rememberLastAnnotationTool {
                        SettingsDivider()

                        SettingsRow(title: L("默认标注工具", "Default Tool")) {
                            Picker(L("默认标注工具", "Default Tool"), selection: screenshotDefaultToolBinding) {
                                ForEach(ScreenshotAnnotationKind.allCases, id: \.self) { kind in
                                    Text(kind.displayName).tag(kind)
                                }
                            }
                            .settingsMenuPicker()
                        }
                    }

                    SettingsDivider()

                    SettingsRow(
                        title: L("编号自动重排", "Auto-Renumber"),
                        help: L("删除带编号标注后自动顺延补齐序号。", "Closes numbering gaps after deleting a numbered item.")
                    ) {
                        SettingsToggle(isOn: screenshotRenumberBinding)
                    }

                    SettingsDivider()

                    SettingsRow(title: L("荧光笔默认模式", "Highlighter Mode")) {
                        Picker(L("荧光笔默认模式", "Highlighter Mode"), selection: screenshotHighlighterStyleBinding) {
                            ForEach(ScreenshotHighlighterStyle.allCases) { style in
                                Text(style.title).tag(style)
                            }
                        }
                        .settingsMenuPicker()
                    }

                    SettingsDivider()

                    SettingsRow(title: L("橡皮擦默认模式", "Eraser Mode")) {
                        Picker(L("橡皮擦默认模式", "Eraser Mode"), selection: screenshotEraserModeBinding) {
                            ForEach(ScreenshotEraserMode.allCases) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .settingsMenuPicker()
                    }

                    SettingsDivider()

                    SettingsRow(
                        title: L("HDR 显示器色彩校准", "HDR Color Calibration"),
                        help: L("画面里有 HDR 视频或照片时平滑压缩高光，避免过曝，整张图会略暗；其他画面按原始像素截取。", "Compresses highlights when HDR video or photos are on screen, slightly darkening the shot; other screens are captured pixel-exact.")
                    ) {
                        SettingsToggle(isOn: hdrToneMappingEnabledBinding)
                    }
                }
            }
        }
    }

    private var screenshotQuickPresetsSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            SettingsGroupHeader(
                title: L("快速截图预设", "Quick Capture Presets"),
                help: L(
                    "为常用动作绑定独立全局快捷键，框选后跳过标注直接输出；按住 ⌥ 松开可回退标注。",
                    "Bind global shortcuts to skip annotation and run actions directly; hold ⌥ on release to annotate."
                )
            ) {
                Button {
                    var next = draftAssignmentSet
                    let nextNumber = next.screenshotQuickPresets.count + 1
                    next.screenshotQuickPresets.append(
                        ScreenshotQuickPreset(
                            name: L("快速预设 \(nextNumber)", "Preset \(nextNumber)"),
                            action: .copy,
                            applyStyle: true
                        )
                    )
                    applyDraftHotKeys(next)
                } label: {
                    Label(L("添加预设", "Add Preset"), appSymbol: "plus")
                }
                .buttonStyle(CapsuleActionButtonStyle())
            }

            SettingsGroup {
                if screenshotQuickPresets.isEmpty {
                    Text(L("暂无预设", "No presets yet"))
                        .font(PanelDesign.captionFont)
                        .foregroundStyle(PanelDesign.textMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                } else {
                    ForEach(Array(screenshotQuickPresets.enumerated()), id: \.element.id) { index, preset in
                        if index > 0 {
                            SettingsDivider()
                        }
                        screenshotQuickPresetRow(preset)
                    }
                }
            }
        }
    }

    private func screenshotQuickPresetRow(_ preset: ScreenshotQuickPreset) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField(
                    L("预设名称", "Preset Name"),
                    text: presetNameBinding(for: preset.id)
                )
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 100, maxWidth: 160)

                Picker("", selection: presetActionBinding(for: preset.id)) {
                    ForEach(ScreenshotQuickPresetAction.allCases) { action in
                        Text(action.title).tag(action)
                    }
                }
                .labelsHidden()
                .settingsMenuPicker()

                Toggle(isOn: presetApplyStyleBinding(for: preset.id)) {
                    Text(L("样式", "Style"))
                        .font(PanelDesign.captionFont)
                        .foregroundStyle(PanelDesign.textSecondary)
                }
                .toggleStyle(.checkbox)
                .help(L("应用圆角、间距和阴影样式（贴图仅圆角）", "Apply corner radius, padding, and shadow style"))

                Spacer(minLength: 4)

                ShortcutRecorderView(hotKey: assignmentBinding(for: .screenshotQuickPreset(preset.id)))
                    .frame(width: 140, height: 28)

                Button {
                    var next = draftAssignmentSet
                    next.screenshotQuickPresets.removeAll { $0.id == preset.id }
                    applyDraftHotKeys(next)
                } label: {
                    Image(appSymbol: "trash")
                }
                .buttonStyle(IconOnlyButtonStyle())
                .help(L("删除预设", "Delete Preset"))
                .accessibilityLabel(L("删除预设：\(preset.displayTitle)", "Delete Preset: \(preset.displayTitle)"))
            }

            if preset.action == .save {
                HStack(spacing: 8) {
                    Text(L("保存目录：", "Folder:"))
                        .font(PanelDesign.captionFont)
                        .foregroundStyle(PanelDesign.textMuted)
                    Text(
                        preset.saveDirectoryPath?.isEmpty == false
                            ? preset.saveDirectoryPath!
                            : L("跟随默认导出目录", "Default export directory")
                    )
                    .font(PanelDesign.captionFont)
                    .foregroundStyle(PanelDesign.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    Spacer(minLength: 4)
                    if preset.saveDirectoryPath?.isEmpty == false {
                        Button(L("恢复默认", "Reset")) {
                            updatePreset(id: preset.id) { $0.saveDirectoryPath = nil }
                        }
                        .buttonStyle(CapsuleActionButtonStyle())
                    }
                    Button {
                        choosePresetSaveDirectory(for: preset.id, currentPath: preset.saveDirectoryPath)
                    } label: {
                        Label(L("选择…", "Choose…"), appSymbol: "folder")
                    }
                    .buttonStyle(CapsuleActionButtonStyle())
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private func presetNameBinding(for id: UUID) -> Binding<String> {
        Binding {
            screenshotQuickPresets.first { $0.id == id }?.name ?? ""
        } set: { value in
            updatePreset(id: id) { $0.name = value }
        }
    }

    private func presetActionBinding(for id: UUID) -> Binding<ScreenshotQuickPresetAction> {
        Binding {
            screenshotQuickPresets.first { $0.id == id }?.action ?? .copy
        } set: { value in
            updatePreset(id: id) { $0.action = value }
        }
    }

    private func presetApplyStyleBinding(for id: UUID) -> Binding<Bool> {
        Binding {
            screenshotQuickPresets.first { $0.id == id }?.applyStyle ?? true
        } set: { value in
            updatePreset(id: id) { $0.applyStyle = value }
        }
    }

    private func updatePreset(id: UUID, _ mutate: (inout ScreenshotQuickPreset) -> Void) {
        var next = draftAssignmentSet
        guard let index = next.screenshotQuickPresets.firstIndex(where: { $0.id == id }) else { return }
        mutate(&next.screenshotQuickPresets[index])
        applyDraftHotKeys(next)
    }

    private func choosePresetSaveDirectory(for id: UUID, currentPath: String?) {
        chooseDirectory(
            message: L("选择该预设截图的默认保存目录", "Choose save directory for this screenshot preset"),
            initialDirectory: ClipboardRecordExport.resolvedDirectory(
                configuredPath: currentPath ?? appState.settings.exportDirectoryPath
            )
        ) { path in
            updatePreset(id: id) { $0.saveDirectoryPath = path }
        }
    }

    private func screenshotAdvancedCustomizedCount(elementSnapDelayMs: Int) -> Int {
        let style = appState.settings.screenshotStyle
        var count = 0
        if elementSnapDelayMs != ScreenshotStyle.defaultElementSnapDelayMilliseconds { count += 1 }
        if !style.rememberLastAnnotationTool { count += 1 }
        if !style.renumberNumberedTextOnDelete { count += 1 }
        if style.highlighterStyle != .freehand { count += 1 }
        if style.eraserMode != .vector { count += 1 }
        if !style.hdrToneMappingEnabled { count += 1 }
        if style.captureOccludedWindows { count += 1 }
        return count
    }

    private var postSelectionActionBinding: Binding<ScreenshotPostSelectionAction> {
        Binding {
            appState.settings.screenshotStyle.postSelectionAction
        } set: { value in
            appState.updateSettings {
                $0.screenshotStyle.postSelectionAction = value
            }
        }
    }

    private var screenshotHighlighterStyleBinding: Binding<ScreenshotHighlighterStyle> {
        Binding {
            appState.settings.screenshotStyle.highlighterStyle
        } set: { value in
            appState.updateSettings {
                $0.screenshotStyle.highlighterStyle = value
            }
        }
    }

    private var screenshotEraserModeBinding: Binding<ScreenshotEraserMode> {
        Binding {
            appState.settings.screenshotStyle.eraserMode
        } set: { value in
            appState.updateSettings {
                $0.screenshotStyle.eraserMode = value
            }
        }
    }

    private var screenshotCornerBinding: Binding<Int> {
        Binding {
            Int(appState.settings.screenshotStyle.cornerRadius.rounded())
        } set: { value in
            appState.updateSettings {
                $0.screenshotStyle.cornerRadius = Double(value)
            }
        }
    }

    private var screenshotPaddingBinding: Binding<Int> {
        Binding {
            Int(appState.settings.screenshotStyle.contentPadding.rounded())
        } set: { value in
            appState.updateSettings {
                $0.screenshotStyle.contentPadding = Double(value)
            }
        }
    }

    private var screenshotShadowBinding: Binding<Bool> {
        Binding {
            appState.settings.screenshotStyle.shadowEnabled
        } set: { value in
            appState.updateSettings {
                $0.screenshotStyle.shadowEnabled = value
            }
        }
    }

    private var screenshotElementSnapDelayBinding: Binding<Double> {
        Binding {
            Double(ScreenshotStyle.clampedElementSnapDelayMilliseconds(
                appState.settings.screenshotStyle.elementSnapDelayMilliseconds
            ))
        } set: { value in
            let snapped = ScreenshotStyle.clampedElementSnapDelayMilliseconds(Int(value.rounded()))
            appState.updateSettings {
                $0.screenshotStyle.elementSnapDelayMilliseconds = snapped
            }
        }
    }

    private var screenshotRememberToolBinding: Binding<Bool> {
        Binding {
            appState.settings.screenshotStyle.rememberLastAnnotationTool
        } set: { value in
            appState.updateSettings {
                $0.screenshotStyle.rememberLastAnnotationTool = value
            }
        }
    }

    private var screenshotDefaultToolBinding: Binding<ScreenshotAnnotationKind> {
        Binding {
            appState.settings.screenshotStyle.defaultAnnotationTool
        } set: { value in
            appState.updateSettings {
                $0.screenshotStyle.defaultAnnotationTool = value
            }
        }
    }

    private var screenshotRenumberBinding: Binding<Bool> {
        Binding {
            appState.settings.screenshotStyle.renumberNumberedTextOnDelete
        } set: { value in
            appState.updateSettings {
                $0.screenshotStyle.renumberNumberedTextOnDelete = value
            }
        }
    }

    private var rememberScreenshotScreenBinding: Binding<Bool> {
        Binding {
            appState.settings.rememberScreenshotScreen
        } set: { value in
            appState.setRememberScreenshotScreen(value)
        }
    }

    private var restorePinsOnLaunchBinding: Binding<Bool> {
        Binding {
            appState.settings.restorePinsOnLaunch
        } set: { value in
            appState.updateSettings {
                $0.restorePinsOnLaunch = value
            }
        }
    }

    private var hdrToneMappingEnabledBinding: Binding<Bool> {
        Binding {
            appState.settings.screenshotStyle.hdrToneMappingEnabled
        } set: { value in
            appState.updateSettings {
                $0.screenshotStyle.hdrToneMappingEnabled = value
            }
        }
    }

    private var captureOccludedWindowsBinding: Binding<Bool> {
        Binding {
            appState.settings.screenshotStyle.captureOccludedWindows
        } set: { value in
            appState.updateSettings {
                $0.screenshotStyle.captureOccludedWindows = value
            }
        }
    }

    private var screenshotBackdropBinding: Binding<ScreenshotBackdropPreset> {
        Binding {
            appState.settings.screenshotStyle.backdropPreset
        } set: { value in
            appState.updateSettings {
                $0.screenshotStyle.backdropPreset = value
            }
        }
    }

    private var screenshotWindowChromeBinding: Binding<ScreenshotWindowChrome> {
        Binding {
            appState.settings.screenshotStyle.windowChrome
        } set: { value in
            appState.updateSettings {
                $0.screenshotStyle.windowChrome = value
            }
        }
    }

    private var screenshotCardBorderBinding: Binding<Bool> {
        Binding {
            appState.settings.screenshotStyle.cardBorderEnabled
        } set: { value in
            appState.updateSettings {
                $0.screenshotStyle.cardBorderEnabled = value
            }
        }
    }

    private var screenshotBackdropAspectRatioBinding: Binding<ScreenshotBackdropAspectRatio> {
        Binding {
            appState.settings.screenshotStyle.backdropAspectRatio
        } set: { value in
            appState.updateSettings {
                $0.screenshotStyle.backdropAspectRatio = value
            }
        }
    }

    private var screenshotTranslationProviderBinding: Binding<String> {
        Binding {
            appState.settings.screenshotTranslationProviderID
        } set: { value in
            appState.updateSettings {
                $0.screenshotTranslationProviderID = value
            }
        }
    }
}

private struct ScreenshotTranslationEngineSettingsRow: View {
    @ObservedObject var appState: AppState
    let selection: Binding<String>
    let onConfigureModels: () -> Void

    @State private var installedCLIs: [AgentDescriptor] = []

    var body: some View {
        SettingsRow(
            title: L("OCR 翻译引擎", "OCR Translation Engine"),
            detail: L("默认使用 macOS 离线系统翻译；也可直接选用本机 CLI（Claude / Codex / Antigravity）或大模型端点。", "Uses Apple system translation by default, or any local CLI (Claude / Codex / Antigravity) or model endpoint.")
        ) {
            HStack(spacing: 8) {
                Picker(L("OCR 翻译引擎", "OCR Translation Engine"), selection: selection) {
                    Text(
                        ScreenshotTranslationProviderResolver.isAppleSystemAvailable
                            ? L("系统离线翻译（macOS 15+）", "Apple System Translation")
                            : L("系统离线翻译（需 macOS 15+）", "System Translation (macOS 15+)")
                    )
                    .tag("")

                    ForEach(installedCLIs) { cli in
                        Text("\(cli.displayName) · \(L("本机 CLI", "Local CLI"))")
                            .tag(LocalAgentProviderID.cliID(for: cli.id))
                    }

                    ForEach(appState.settings.agentEndpoints) { ep in
                        Text("\(ep.name) · \(ep.modelIdentifier.isEmpty ? L("未设模型", "No model") : ep.modelIdentifier)")
                            .tag(ep.id)
                    }
                }
                .settingsMenuPicker(width: 200)

                if installedCLIs.isEmpty && appState.settings.agentEndpoints.isEmpty {
                    Button(L("配置引擎…", "Configure…")) {
                        onConfigureModels()
                    }
                    .buttonStyle(CapsuleActionButtonStyle(isProminent: false))
                }
            }
        }
        .task(id: appState.settings.customAgentDescriptors) {
            let custom = appState.settings.customAgentDescriptors
            let detected = await Task.detached(priority: .utility) {
                _ = LoginShellEnvironment.shared.environment()
                return LocalAgentRuntime.shared.installedSupportedCLIs(custom: custom)
            }.value
            guard !Task.isCancelled else { return }
            installedCLIs = detected
        }
    }
}
