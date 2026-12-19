import AppKit
import Darwin
import PastePlusCore
import SwiftUI
import UniformTypeIdentifiers

extension SettingsPanelView {
    var agentsSettings: some View {
        AgentSettingsSectionView(
            appState: appState,
            isAdvancedExpanded: advancedBinding(for: .agents)
        )
    }
}

private struct AgentSettingsSectionView: View {
    @ObservedObject var appState: AppState
    @Binding var isAdvancedExpanded: Bool
    @ObservedObject private var themeController = PanelThemeController.shared

    @State private var localDiscoveryResults: [DiscoveredLocalModelService] = []
    @State private var localScanStatusMessage: String?
    @State private var isScanningLocal = false

    @State private var cliFeedbackMessage: String?
    @State private var cliFeedbackIsError = false

    @State private var editingEndpointID: String?
    @State private var draftEndpointName = ""
    @State private var draftEndpointURL = ""
    @State private var draftEndpointModel = ""
    @State private var draftEndpointProtocol: ModelProtocolKind = .openAICompatible
    @State private var draftEndpointAPIKey = ""
    @State private var endpointTestStatus: String?
    @State private var endpointTestIsError = false
    @State private var fetchedModels: [String] = []
    @State private var isTestingEndpoint = false

    @State private var showAddCustomAgent = false
    @State private var customAgentName = ""
    @State private var customAgentBundleID = ""
    @State private var customAgentCLICommand = ""
    @State private var customAgentRefStyle: AgentPathReferenceStyle = .atPrefix

    @State private var installedAgentIDs: Set<String> = []
    @State private var installedSupportedCLIs: [AgentDescriptor] = []
    @State private var isTestingUnifiedEngine = false
    @State private var unifiedEngineTestMessage: String?
    @State private var unifiedEngineTestIsError = false
    @State private var unifiedEngineTestTask: Task<Void, Never>?
    @State private var activeCLIModelOptions: [LocalAgentModelOption] = []
    @State private var isLoadingCLIModels = false
    @State private var isRuntimeListening = false
    @State private var authorizedCallerCount = 0
    @State private var installedProbeTask: Task<Void, Never>?
    @State private var localScanTask: Task<Void, Never>?
    @State private var endpointTestTask: Task<Void, Never>?

    private var unifiedTargets: [LocalAgentTarget] {
        LocalAgentRuntime.shared.availableTargets(
            settings: appState.settings,
            installedCLIs: installedSupportedCLIs
        )
    }

    private var activeUnifiedTarget: LocalAgentTarget? {
        LocalAgentRuntime.shared.resolveDefaultTarget(
            settings: appState.settings,
            installedCLIs: installedSupportedCLIs
        )
    }

    private var activeCLIDescriptor: AgentDescriptor? {
        if case let .cli(descriptor) = activeUnifiedTarget { return descriptor }
        return nil
    }

    private var activeCLIPreference: LocalAgentCLIPreference? {
        activeUnifiedTarget?.defaultPreference(in: appState.settings)
    }

    private var mergedAgents: [AgentDescriptor] {
        AgentRegistry.mergedDescriptors(custom: appState.settings.customAgentDescriptors)
    }

    /// 将本机已安装的 AI 目标排在前面，方便用户直接选择。
    private var orderedAgents: [AgentDescriptor] {
        mergedAgents.sorted { lhs, rhs in
            let lInstalled = installedAgentIDs.contains(lhs.id)
            let rInstalled = installedAgentIDs.contains(rhs.id)
            if lInstalled != rInstalled {
                return lInstalled
            }
            return false
        }
    }

    private var advancedCustomizedCount: Int {
        var count = appState.settings.customAgentDescriptors.count
        if appState.settings.enableAgentCLI { count += 1 }
        if authorizedCallerCount > 0 { count += 1 }
        return count
    }

    var body: some View {
        let _ = themeController.revision
        VStack(alignment: .leading, spacing: 20) {
            betaNoticeBanner
            unifiedEngineGroup
            outboundGroup
            endpointsGroup

            SettingsAdvancedSection(
                isExpanded: $isAdvancedExpanded,
                title: L("高级设置", "Advanced"),
                subtitle: L("自定义 Agent 目标、本机 CLI 与 MCP 服务", "Custom agent targets, local CLI & MCP server"),
                customizedCount: advancedCustomizedCount
            ) {
                customAgentsGroup
                cliMCPGroup
            }
        }
        .onAppear {
            refreshRuntimeStatus()
            refreshInstalledAgents()
        }
        .onChange(of: appState.settings.customAgentDescriptors) { _, _ in
            refreshInstalledAgents()
        }
        .onDisappear {
            installedProbeTask?.cancel()
            localScanTask?.cancel()
            endpointTestTask?.cancel()
            unifiedEngineTestTask?.cancel()
        }
    }

    // MARK: - Beta Notice

    private var betaNoticeBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(appSymbol: "sparkles", pointSize: 13)
                .foregroundStyle(PanelDesign.accent)
                .padding(.top, 1)

            Text(L(
                "AI 与 Agent 板块处于 Beta 迭代阶段，交互方式与配置项可能会随版本频繁调整；未主动使用时不会在后台常驻额外服务。",
                "AI & Agents is in Beta and evolving rapidly. Layout and options may change across releases; nothing runs in the background unless you enable or invoke it."
            ))
            .font(PanelDesign.captionFont)
            .foregroundStyle(PanelDesign.textSecondary)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PanelDesign.accent.opacity(PanelDesign.isDark ? 0.12 : 0.08))
        .clipShape(PanelChromeShape(role: .card))
        .overlay(
            PanelChromeBorder(
                role: .card,
                color: PanelDesign.accent.opacity(0.28),
                calibrationColor: PanelDesign.accentSecondary
            )
        )
    }

    // MARK: - 0. Unified Local AI Engine

    private var unifiedEngineGroup: some View {
        SettingsGroup(
            title: L("统一本机 AI 引擎", "Unified Local AI Engine"),
            help: L(
                "截图 AI 助手与 OCR 翻译共用同一套本机 Agent 运行时，直接复用已登录的 Claude / Codex / Antigravity CLI 或下方配置的模型端点，App 仅展示结果并执行标注。",
                "Both the screenshot AI Assistant and OCR Translation share one local runtime—reusing your signed-in Claude / Codex / Antigravity CLI or any configured model endpoint."
            )
        ) {
            SettingsRow(
                title: L("默认 AI 引擎", "Default AI Engine"),
                detail: unifiedTargets.isEmpty
                    ? L("未检测到已安装的本机 CLI（claude / codex / agy），可在下方添加模型服务。", "No local CLI (claude / codex / agy) detected. Configure a model endpoint below.")
                    : L("已自动识别本机 CLI 与已配置模型端点，优先用于截图 AI 助手。", "Automatically detects local CLIs and configured endpoints for the AI Assistant.")
            ) {
                HStack(spacing: 8) {
                    if !unifiedTargets.isEmpty {
                        Picker("", selection: Binding(
                            get: { activeUnifiedTarget?.id ?? "" },
                            set: { newID in
                                unifiedEngineTestMessage = nil
                                appState.updateSettings { $0.activeAgentProviderID = newID }
                            }
                        )) {
                            ForEach(unifiedTargets) { target in
                                Text("\(target.displayName) · \(target.subtitle)")
                                    .tag(target.id)
                            }
                        }
                        .settingsMenuPicker(width: 215)

                        Button {
                            testActiveUnifiedEngine()
                        } label: {
                            if isTestingUnifiedEngine {
                                ProgressView()
                                    .controlSize(.small)
                                    .frame(width: 36)
                            } else {
                                Text(L("测试", "Test"))
                            }
                        }
                        .buttonStyle(CapsuleActionButtonStyle(isProminent: false))
                        .disabled(isTestingUnifiedEngine || activeUnifiedTarget == nil)
                    } else {
                        Button(L("重新检测", "Rescan")) {
                            refreshInstalledAgents()
                        }
                        .buttonStyle(CapsuleActionButtonStyle(isProminent: false))
                    }
                }
            }

            if let descriptor = activeCLIDescriptor, let preference = activeCLIPreference {
                SettingsDivider()
                cliModelRow(descriptor: descriptor, preference: preference)
                if activeUnifiedTarget?.supportsEffort == true {
                    SettingsDivider()
                    cliEffortRow(descriptor: descriptor, preference: preference)
                }
            }

            if let message = unifiedEngineTestMessage {
                SettingsDivider()
                HStack(spacing: 8) {
                    Image(appSymbol: unifiedEngineTestIsError ? "exclamationmark.triangle" : "checkmark.circle", pointSize: 12)
                        .foregroundStyle(unifiedEngineTestIsError ? PanelDesign.warning : PanelDesign.accent)
                    Text(message)
                        .font(PanelDesign.captionFont)
                        .foregroundStyle(unifiedEngineTestIsError ? PanelDesign.warning : PanelDesign.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            }

            SettingsDivider()

            SettingsRow(
                title: L("默认附带截图画面", "Include Screenshot Image"),
                detail: L("开启后调用支持视觉的引擎（Claude / Codex / Antigravity 及视觉模型）时自动附带压缩后的截图。", "Attaches the downscaled capture when using vision-capable CLIs or endpoints.")
            ) {
                SettingsToggle(isOn: Binding(
                    get: { appState.settings.sendImageToAgent },
                    set: { newValue in appState.updateSettings { $0.sendImageToAgent = newValue } }
                ))
            }
        }
    }

    private func cliModelRow(descriptor: AgentDescriptor, preference: LocalAgentCLIPreference) -> some View {
        SettingsRow(
            title: L("默认模型", "Default Model"),
            detail: L(
                "截图问答、翻译这类轻量场景用更快更省的模型就够了；可在 AI 助手里临时切换。",
                "Light tasks like screenshot Q&A and translation run fine on faster, cheaper models. You can switch temporarily in the AI Assistant."
            )
        ) {
            Group {
                if activeCLIModelOptions.isEmpty && !isLoadingCLIModels {
                    TextField(LocalAgentPreferenceDisplay.followCLIDefault, text: Binding(
                        get: { preference.model },
                        set: { newValue in
                            appState.updateLocalAgentCLIPreference(agentID: descriptor.id) { $0.model = newValue }
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 215)
                } else {
                    Picker("", selection: Binding(
                        get: { preference.model },
                        set: { newValue in
                            unifiedEngineTestMessage = nil
                            appState.updateLocalAgentCLIPreference(agentID: descriptor.id) { $0.model = newValue }
                        }
                    )) {
                        Text(LocalAgentPreferenceDisplay.followCLIDefault).tag("")
                        ForEach(LocalAgentPreferenceDisplay.modelChoices(current: preference.model, options: activeCLIModelOptions)) { option in
                            Text(option.displayName).tag(option.id)
                        }
                    }
                    .settingsMenuPicker(width: 215)
                    .disabled(isLoadingCLIModels)
                }
            }
            .task(id: descriptor.id) {
                isLoadingCLIModels = true
                activeCLIModelOptions = []
                let options = await LocalAgentRuntime.shared.modelOptions(for: descriptor)
                guard !Task.isCancelled else { return }
                activeCLIModelOptions = options
                appState.applySuggestedLocalAgentModelIfNeeded(agentID: descriptor.id, options: options)
                isLoadingCLIModels = false
            }
        }
    }

    private func cliEffortRow(descriptor: AgentDescriptor, preference: LocalAgentCLIPreference) -> some View {
        SettingsRow(
            title: L("思考强度", "Reasoning Effort"),
            detail: L(
                "强度越高回答越慢、消耗越多；默认「低」，复杂问题可在 AI 助手里临时调高。",
                "Higher effort is slower and costs more. Defaults to Low; raise it temporarily in the AI Assistant for harder questions."
            )
        ) {
            Picker("", selection: Binding(
                get: { preference.effort },
                set: { newValue in
                    unifiedEngineTestMessage = nil
                    appState.updateLocalAgentCLIPreference(agentID: descriptor.id) { $0.effort = newValue }
                }
            )) {
                Text(LocalAgentPreferenceDisplay.followCLIDefault).tag("")
                ForEach(LocalAgentReasoningEffort.allCases, id: \.rawValue) { effort in
                    Text(effort.displayName).tag(effort.rawValue)
                }
            }
            .settingsMenuPicker(width: 215)
        }
    }

    // MARK: - 1. Outbound Delivery Group

    private var outboundGroup: some View {
        SettingsGroup(
            title: L("外发到桌面 AI 与终端", "Outbound AI Delivery"),
            help: L("从历史卡片、悬浮贴图或快捷规则一键将文本与图片发送到常用 AI 应用或命令行。", "Send history items, pinned cards, or quick action targets directly to AI desktop apps or CLI agents.")
        ) {
            SettingsRow(
                title: L("默认外发目标", "Preferred Target Agent"),
                detail: L("右键「发送到 AI」与快捷规则优先使用的目标；已安装项自动靠前。", "Default app or CLI for \"Send to AI\" and quick actions. Installed targets appear first.")
            ) {
                Picker("", selection: Binding(
                    get: { appState.settings.preferredOutboundAgentID },
                    set: { newValue in appState.updateSettings { $0.preferredOutboundAgentID = newValue } }
                )) {
                    ForEach(orderedAgents) { descriptor in
                        let installed = installedAgentIDs.contains(descriptor.id)
                        Text(installed ? "\(descriptor.displayName) · \(L("已安装", "Installed"))" : descriptor.displayName)
                            .tag(descriptor.id)
                    }
                }
                .settingsMenuPicker(width: 210)
            }

            SettingsDivider()

            SettingsRow(
                title: L("外发图片长边上限", "Max Image Pixel Edge"),
                detail: L("发送图片给 AI 前自动等比缩放到此上限，节省上下文 Token。", "Downscale images before sending to AI to save context tokens.")
            ) {
                Picker("", selection: Binding(
                    get: { appState.settings.agentImageMaxPixelEdge },
                    set: { val in appState.updateSettings { $0.agentImageMaxPixelEdge = val } }
                )) {
                    Text("1200 px").tag(1200)
                    Text("1600 px").tag(1600)
                    Text("2400 px").tag(2400)
                    Text("4096 px").tag(4096)
                }
                .settingsMenuPicker(width: 120)
            }

            SettingsDivider()

            SettingsRow(
                title: L("截图 AI 助手附带画面", "Include Image in AI Assistant"),
                detail: L("关闭后仅发送本地识别的文字与坐标，不上传截图画面。", "When off, only local OCR text and layout are sent to the model.")
            ) {
                SettingsToggle(isOn: Binding(
                    get: { appState.settings.sendImageToAgent },
                    set: { val in appState.updateSettings { $0.sendImageToAgent = val } }
                ))
            }
        }
    }

    // MARK: - 2. Model Endpoints Group

    private var endpointsGroup: some View {
        SettingsGroup(
            title: L("大模型端点", "Model Endpoints"),
            help: L("供截图 AI 助手与自定义 OCR 翻译共用。API Key 仅保存在系统钥匙串；远程服务强制 HTTPS，本机 Ollama / LM Studio 允许 HTTP。", "Shared by the screenshot AI Assistant and custom OCR translation. API keys stay in macOS Keychain; remote endpoints require HTTPS while localhost allows HTTP.")
        ) {
            SettingsRow(
                title: L("添加模型服务", "Add Model Service"),
                detail: L("可一键扫描本机 Ollama / LM Studio，或从预设与自定义地址创建。", "Scan local Ollama / LM Studio ports, pick a preset, or add a custom endpoint.")
            ) {
                HStack(spacing: 8) {
                    Menu {
                        ForEach(ModelEndpointPreset.builtInPresets) { preset in
                            Button(preset.name) {
                                addOrEditPreset(preset)
                            }
                        }
                        Divider()
                        Button(L("自定义端点…", "Custom Endpoint…")) {
                            beginNewCustomEndpoint()
                        }
                    } label: {
                        Label(L("添加预设", "Add Preset"), appSymbol: "plus")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(PanelDesign.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(PanelDesign.bgHover)
                            .clipShape(PanelChromeShape(role: .capsule))
                            .overlay(
                                PanelChromeBorder(
                                    role: .capsule,
                                    color: PanelDesign.borderSubtle,
                                    calibrationColor: PanelDesign.accent
                                )
                            )
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()

                    Button(isScanningLocal ? L("扫描中…", "Scanning…") : L("扫描本机", "Scan Local")) {
                        scanLocalModels()
                    }
                    .buttonStyle(CapsuleActionButtonStyle(isProminent: false))
                    .disabled(isScanningLocal)
                }
            }

            if let localScanStatusMessage, localDiscoveryResults.isEmpty {
                SettingsDivider()
                SettingsInlineHintRow(message: localScanStatusMessage)
            }

            if !localDiscoveryResults.isEmpty {
                SettingsDivider()
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(localDiscoveryResults) { service in
                        HStack(spacing: 10) {
                            Image(appSymbol: "desktopcomputer", pointSize: 12)
                                .foregroundStyle(PanelDesign.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(service.displayName)
                                    .font(PanelDesign.bodyFont.weight(.medium))
                                    .foregroundStyle(PanelDesign.textPrimary)
                                Text(
                                    service.models.isEmpty
                                        ? L("已检测到服务，暂未拉取到模型列表", "Service detected, no models listed yet")
                                        : L("发现 \(service.models.count) 个可用模型（首选 \(service.models[0])）", "Found \(service.models.count) model(s) (default: \(service.models[0]))")
                                )
                                .font(PanelDesign.captionFont)
                                .foregroundStyle(PanelDesign.textMuted)
                                .lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            Button(L("接入并使用", "Use")) {
                                let chosenModel = service.models.first ?? ""
                                let newID = "local-\(service.presetID)"
                                let config = ModelEndpointConfiguration(
                                    id: newID,
                                    name: service.displayName,
                                    baseURL: service.baseURL,
                                    modelIdentifier: chosenModel,
                                    protocolKind: .openAICompatible
                                )
                                upsertEndpoint(config, apiKey: "", makeActive: true)
                                localScanStatusMessage = nil
                            }
                            .buttonStyle(CapsuleActionButtonStyle(isProminent: true))
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }

            if appState.settings.agentEndpoints.isEmpty && editingEndpointID == nil && localDiscoveryResults.isEmpty {
                SettingsDivider()
                SettingsInlineHintRow(
                    message: L("尚未配置模型端点。配置后即可在截图界面按 ⌘K 调用 AI 标注，或在「设置 → 截图」作为翻译引擎使用。", "No model endpoint configured yet. Add one to use ⌘K AI canvas annotations or custom OCR translation.")
                )
            }

            if !appState.settings.agentEndpoints.isEmpty {
                SettingsDivider()
                ForEach(Array(appState.settings.agentEndpoints.enumerated()), id: \.element.id) { idx, ep in
                    if idx > 0 { SettingsDivider() }
                    let isActive = appState.settings.activeAgentProviderID == ep.id
                    HStack(spacing: 10) {
                        Button {
                            appState.updateSettings { $0.activeAgentProviderID = ep.id }
                        } label: {
                            Image(appSymbol: isActive ? "checkmark.circle.fill" : "circle", pointSize: 14)
                                .foregroundStyle(isActive ? PanelDesign.accent : PanelDesign.textMuted)
                        }
                        .buttonStyle(.plain)
                        .help(isActive ? L("当前默认模型端点", "Active default endpoint") : L("设为默认模型端点", "Set as default endpoint"))

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(ep.name)
                                    .font(PanelDesign.bodyFont.weight(.medium))
                                    .foregroundStyle(PanelDesign.textPrimary)
                                if isActive {
                                    Text(L("默认", "Default"))
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(PanelDesign.accent)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(PanelDesign.accent.opacity(0.14))
                                        .clipShape(PanelChromeShape(role: .capsule))
                                }
                            }
                            Text("\(ep.modelIdentifier.isEmpty ? L("未填模型名称", "Missing model name") : ep.modelIdentifier) · \(ep.baseURL)")
                                .font(PanelDesign.captionFont)
                                .foregroundStyle(ep.modelIdentifier.isEmpty ? PanelDesign.warning : PanelDesign.textMuted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        Spacer(minLength: 8)

                        Button(L("编辑", "Edit")) {
                            beginEditing(ep)
                        }
                        .buttonStyle(CapsuleActionButtonStyle(isProminent: false))

                        Button {
                            deleteEndpoint(ep)
                        } label: {
                            Image(appSymbol: "trash")
                        }
                        .buttonStyle(IconOnlyButtonStyle())
                        .help(L("删除模型端点", "Delete endpoint"))
                        .accessibilityLabel(L("删除模型端点：\(ep.name)", "Delete endpoint: \(ep.name)"))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                }
            }

            if editingEndpointID != nil {
                SettingsDivider()
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("配置模型端点", "Configure Model Endpoint"))
                        .font(PanelDesign.labelFont)
                        .foregroundStyle(PanelDesign.textPrimary)

                    HStack(spacing: 8) {
                        TextField(L("名称（如 OpenAI）", "Name (e.g. OpenAI)"), text: $draftEndpointName)
                            .textFieldStyle(.roundedBorder)
                        Picker("", selection: $draftEndpointProtocol) {
                            Text(L("OpenAI 兼容", "OpenAI-Compatible")).tag(ModelProtocolKind.openAICompatible)
                            Text("Anthropic").tag(ModelProtocolKind.anthropicMessages)
                        }
                        .settingsMenuPicker(width: 145)
                    }

                    TextField(L("API 地址（如 https://api.openai.com/v1）", "API Base URL (e.g. https://api.openai.com/v1)"), text: $draftEndpointURL)
                        .textFieldStyle(.roundedBorder)

                    HStack(spacing: 8) {
                        TextField(L("模型名称（必填，如 gpt-4.1-mini）", "Model Name (required, e.g. gpt-4.1-mini)"), text: $draftEndpointModel)
                            .textFieldStyle(.roundedBorder)
                        if !fetchedModels.isEmpty {
                            Menu {
                                ForEach(fetchedModels, id: \.self) { m in
                                    Button(m) { draftEndpointModel = m }
                                }
                            } label: {
                                Text(L("选模型", "Pick"))
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(PanelDesign.textPrimary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(PanelDesign.bgHover)
                                    .clipShape(PanelChromeShape(role: .capsule))
                                    .overlay(
                                        PanelChromeBorder(
                                            role: .capsule,
                                            color: PanelDesign.borderSubtle,
                                            calibrationColor: PanelDesign.accent
                                        )
                                    )
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        }
                    }

                    SecureField(L("API Key（本机 Ollama / LM Studio 可留空）", "API Key (optional for local Ollama / LM Studio)"), text: $draftEndpointAPIKey)
                        .textFieldStyle(.roundedBorder)

                    if let endpointTestStatus {
                        Label(
                            endpointTestStatus,
                            appSymbol: endpointTestIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                        )
                        .font(PanelDesign.captionFont)
                        .foregroundStyle(endpointTestIsError ? PanelDesign.warning : PanelDesign.success)
                        .fixedSize(horizontal: false, vertical: true)
                    }

                    HStack(spacing: 8) {
                        Button(isTestingEndpoint ? L("检测中…", "Testing…") : L("拉取模型并测试", "Fetch Models")) {
                            testCurrentDraftEndpoint()
                        }
                        .buttonStyle(CapsuleActionButtonStyle(isProminent: false))
                        .disabled(isTestingEndpoint)

                        Spacer()

                        Button(L("取消", "Cancel")) {
                            editingEndpointID = nil
                        }
                        .buttonStyle(CapsuleActionButtonStyle(isProminent: false))

                        Button(L("保存", "Save")) {
                            saveDraftEndpoint()
                        }
                        .buttonStyle(CapsuleActionButtonStyle(isProminent: true))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
    }

    // MARK: - 3. Advanced: Custom Agents Group

    private var customAgentsGroup: some View {
        SettingsGroup(
            title: L("自定义 Agent 扩展", "Custom Agent Targets"),
            help: L("将未内置的桌面 AI 应用或命令行工具加入「发送到 AI」目标列表。", "Add desktop AI apps or CLI tools not included in the built-in registry.")
        ) {
            SettingsRow(
                title: L("已注册自定义目标", "Registered Custom Targets"),
                detail: appState.settings.customAgentDescriptors.isEmpty
                    ? L("支持选择本机 .app 应用自动识别，或填写命令行工具名。", "Pick a local .app bundle or enter a CLI command name.")
                    : L("已添加 \(appState.settings.customAgentDescriptors.count) 个自定义目标。", "\(appState.settings.customAgentDescriptors.count) custom target(s) added.")
            ) {
                Button(showAddCustomAgent ? L("收起", "Hide") : L("添加自定义…", "Add Custom…")) {
                    showAddCustomAgent.toggle()
                }
                .buttonStyle(CapsuleActionButtonStyle(isProminent: false))
            }

            if showAddCustomAgent {
                SettingsDivider()
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        TextField(L("显示名称（如 Perplexity）", "Display Name (e.g. Perplexity)"), text: $customAgentName)
                            .textFieldStyle(.roundedBorder)
                        Button {
                            chooseCustomAgentApplication()
                        } label: {
                            Label(L("选择 App…", "Choose App…"), appSymbol: "folder")
                        }
                        .buttonStyle(CapsuleActionButtonStyle(isProminent: false))
                    }

                    HStack(spacing: 8) {
                        TextField(L("Bundle ID（选 App 自动填充）", "Bundle ID (auto-filled from .app)"), text: $customAgentBundleID)
                            .textFieldStyle(.roundedBorder)
                        TextField(L("CLI 命令名（可选）", "CLI Command (optional)"), text: $customAgentCLICommand)
                            .textFieldStyle(.roundedBorder)
                    }

                    HStack(spacing: 8) {
                        Text(L("CLI 路径格式", "CLI Path Format"))
                            .font(PanelDesign.captionFont)
                            .foregroundStyle(PanelDesign.textMuted)
                        Picker("", selection: $customAgentRefStyle) {
                            Text("@path").tag(AgentPathReferenceStyle.atPrefix)
                            Text(L("带引号路径", "Quoted path")).tag(AgentPathReferenceStyle.plainQuotedPath)
                            Text("Markdown ![](path)").tag(AgentPathReferenceStyle.markdownImage)
                        }
                        .settingsMenuPicker(width: 155)
                        Spacer()
                        Button(L("保存", "Save")) {
                            saveCustomAgent()
                        }
                        .buttonStyle(CapsuleActionButtonStyle(isProminent: true))
                        .disabled(customAgentName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }

            if !appState.settings.customAgentDescriptors.isEmpty {
                SettingsDivider()
                ForEach(Array(appState.settings.customAgentDescriptors.enumerated()), id: \.element.id) { idx, custom in
                    if idx > 0 { SettingsDivider() }
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(custom.displayName)
                                .font(PanelDesign.bodyFont.weight(.medium))
                                .foregroundStyle(PanelDesign.textPrimary)
                            let summary = [
                                custom.macosBundleIdentifiers.first,
                                custom.cliCommandNames.first.map { "CLI: \($0)" }
                            ].compactMap { $0 }.joined(separator: " · ")
                            if !summary.isEmpty {
                                Text(summary)
                                    .font(PanelDesign.captionFont)
                                    .foregroundStyle(PanelDesign.textMuted)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 8)
                        Button {
                            appState.updateSettings { settings in
                                settings.customAgentDescriptors.removeAll { $0.id == custom.id }
                                if settings.preferredOutboundAgentID == custom.id {
                                    settings.preferredOutboundAgentID = "claude-desktop"
                                }
                            }
                        } label: {
                            Image(appSymbol: "trash")
                        }
                        .buttonStyle(IconOnlyButtonStyle())
                        .help(L("移除自定义目标", "Remove custom target"))
                        .accessibilityLabel(L("移除自定义目标：\(custom.displayName)", "Remove custom target: \(custom.displayName)"))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                }
            }
        }
    }

    // MARK: - 4. Advanced: CLI & MCP Group

    private var cliMCPGroup: some View {
        SettingsGroup(
            title: L("命令行 CLI 与 MCP Server（外部 Agent 接入）", "CLI & MCP Server (External Agents)"),
            help: L("默认关闭。开启后本机当前用户的命令行工具（如 Claude Code、Codex、Gemini CLI、OpenCode、Antigravity）可经授权访问剪贴板搜索、窗口截图与标注能力。", "Disabled by default. When enabled, same-user CLI agents can request approval to search clipboard history, capture windows, and run annotation tools.")
        ) {
            SettingsRow(
                title: L("启用本机 CLI / MCP 服务", "Enable Local CLI & MCP Service"),
                detail: isRuntimeListening
                    ? L("运行中（仅限本机当前用户访问）", "Running (local current user only)")
                    : L("已关闭（不监听任何本机接口）", "Stopped (not listening)")
            ) {
                SettingsToggle(isOn: Binding(
                    get: { appState.settings.enableAgentCLI },
                    set: { enabled in
                        appState.updateSettings { $0.enableAgentCLI = enabled }
                        AgentRuntimeHost.shared.refreshSocketState(enableCLI: enabled)
                        refreshRuntimeStatus()
                    }
                ))
            }

            SettingsDivider()

            SettingsRow(
                title: L("安装 `pasteplus` 命令", "Install `pasteplus` CLI"),
                detail: L("创建软链接至 ~/.local/bin/pasteplus，或复制标准 MCP 配置。", "Creates a symlink in ~/.local/bin/pasteplus, or copies standard MCP JSON.")
            ) {
                HStack(spacing: 8) {
                    Button(L("安装命令", "Install CLI")) {
                        installCLISymlink()
                    }
                    .buttonStyle(CapsuleActionButtonStyle(isProminent: true))

                    Button(L("复制 MCP 配置", "Copy MCP Config")) {
                        copyMCPConfigSnippet()
                    }
                    .buttonStyle(CapsuleActionButtonStyle(isProminent: false))
                }
            }

            SettingsDivider()

            SettingsRow(
                title: L("Agent Skill 指南（SKILL.md）", "Agent Skill Guide (SKILL.md)"),
                detail: L("一键复制使用指引到剪贴板，发给任意 coding agent 即可调用。", "Copy usage instructions to paste directly into any coding agent.")
            ) {
                Button(L("复制 Skill 内容", "Copy Skill")) {
                    copyAgentSkillGuide()
                }
                .buttonStyle(CapsuleActionButtonStyle(isProminent: false))
            }

            if let cliFeedbackMessage {
                SettingsDivider()
                HStack(spacing: 8) {
                    Image(
                        appSymbol: cliFeedbackIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
                        pointSize: 12
                    )
                    .foregroundStyle(cliFeedbackIsError ? PanelDesign.warning : PanelDesign.success)
                    Text(cliFeedbackMessage)
                        .font(PanelDesign.captionFont)
                        .foregroundStyle(cliFeedbackIsError ? PanelDesign.warning : PanelDesign.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if authorizedCallerCount > 0 {
                SettingsDivider()
                SettingsRow(
                    title: L("已授权外部调用方", "Authorized External Callers"),
                    detail: L("已记住 \(authorizedCallerCount) 个「始终允许」的外部工具签名。", "\(authorizedCallerCount) caller signature(s) permanently allowed.")
                ) {
                    Button(L("全部撤销", "Reset All")) {
                        AgentRuntimeHost.shared.resetAuthorizedCallers()
                        refreshRuntimeStatus()
                    }
                    .buttonStyle(CapsuleActionButtonStyle(isProminent: false))
                }
            }
        }
    }

    // MARK: - Actions

    private func chooseCustomAgentApplication() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.title = L("选择目标 AI 应用", "Choose AI Application")
        panel.prompt = L("选择", "Choose")
        guard panel.runModal() == .OK, let appURL = panel.url else { return }

        let bundle = Bundle(url: appURL)
        let displayName = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? appURL.deletingPathExtension().lastPathComponent
        if customAgentName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            customAgentName = displayName
        }
        if let bundleID = bundle?.bundleIdentifier, !bundleID.isEmpty {
            customAgentBundleID = bundleID
        }
    }

    private func saveCustomAgent() {
        let name = customAgentName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let bundleID = customAgentBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let cliCmd = customAgentCLICommand.trimmingCharacters(in: .whitespacesAndNewlines)
        var caps: AgentCapabilities = []
        if !bundleID.isEmpty { caps.insert([.acceptsImagePaste, .acceptsTextPaste]) }
        if !cliCmd.isEmpty { caps.insert(.acceptsCLIPathReference) }
        if caps.isEmpty { caps = [.acceptsTextPaste] }

        let id = "custom-" + UUID().uuidString.prefix(8).lowercased()
        let descriptor = AgentDescriptor(
            id: id,
            displayName: name,
            macosBundleIdentifiers: bundleID.isEmpty ? [] : [bundleID],
            cliCommandNames: cliCmd.isEmpty ? [] : [cliCmd],
            capabilities: caps,
            pathReferenceStyle: customAgentRefStyle,
            isBuiltIn: false,
            isEnabled: true
        )
        appState.updateSettings { settings in
            settings.customAgentDescriptors.append(descriptor)
            settings.preferredOutboundAgentID = id
        }
        customAgentName = ""
        customAgentBundleID = ""
        customAgentCLICommand = ""
        showAddCustomAgent = false
    }

    private func addOrEditPreset(_ preset: ModelEndpointPreset) {
        let id = "\(preset.id)-\(UUID().uuidString.prefix(6).lowercased())"
        editingEndpointID = id
        draftEndpointName = preset.name
        draftEndpointURL = preset.baseURL
        draftEndpointModel = preset.defaultModel
        draftEndpointProtocol = preset.protocolKind
        draftEndpointAPIKey = ""
        endpointTestStatus = nil
        endpointTestIsError = false
        fetchedModels = []
    }

    private func beginNewCustomEndpoint() {
        let id = "custom-\(UUID().uuidString.prefix(6).lowercased())"
        editingEndpointID = id
        draftEndpointName = ""
        draftEndpointURL = "https://"
        draftEndpointModel = ""
        draftEndpointProtocol = .openAICompatible
        draftEndpointAPIKey = ""
        endpointTestStatus = nil
        endpointTestIsError = false
        fetchedModels = []
    }

    private func beginEditing(_ config: ModelEndpointConfiguration) {
        editingEndpointID = config.id
        draftEndpointName = config.name
        draftEndpointURL = config.baseURL
        draftEndpointModel = config.modelIdentifier
        draftEndpointProtocol = config.protocolKind
        draftEndpointAPIKey = AgentKeychainStore.loadAPIKey(account: ModelEndpointPolicy.credentialKey(for: config)) ?? ""
        endpointTestStatus = nil
        endpointTestIsError = false
        fetchedModels = []
    }

    private func deleteEndpoint(_ config: ModelEndpointConfiguration) {
        _ = AgentKeychainStore.deleteAPIKey(account: ModelEndpointPolicy.credentialKey(for: config))
        appState.updateSettings { settings in
            settings.agentEndpoints.removeAll { $0.id == config.id }
            if settings.activeAgentProviderID == config.id {
                settings.activeAgentProviderID = settings.agentEndpoints.first?.id ?? ""
            }
        }
        if editingEndpointID == config.id {
            editingEndpointID = nil
        }
    }

    private func saveDraftEndpoint() {
        guard let editingEndpointID else { return }
        switch ModelEndpointPolicy.normalizeEndpoint(draftEndpointURL, protocolKind: draftEndpointProtocol) {
        case .failure(let err):
            endpointTestIsError = true
            endpointTestStatus = err.localizedDescription
            return
        case .success:
            break
        }
        let trimmedModel = draftEndpointModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else {
            endpointTestIsError = true
            endpointTestStatus = L("请填写模型名称，或先点击「拉取模型并测试」自动选择。", "Enter a model name or click \"Fetch Models\" first.")
            return
        }
        let name = draftEndpointName.trimmingCharacters(in: .whitespacesAndNewlines)
        let config = ModelEndpointConfiguration(
            id: editingEndpointID,
            name: name.isEmpty ? L("自定义 AI", "Custom AI") : name,
            baseURL: draftEndpointURL.trimmingCharacters(in: .whitespacesAndNewlines),
            modelIdentifier: trimmedModel,
            protocolKind: draftEndpointProtocol
        )
        let isNew = !appState.settings.agentEndpoints.contains(where: { $0.id == editingEndpointID })
        upsertEndpoint(config, apiKey: draftEndpointAPIKey, makeActive: isNew)
        self.editingEndpointID = nil
    }

    private func upsertEndpoint(_ config: ModelEndpointConfiguration, apiKey: String, makeActive: Bool = false) {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = AgentKeychainStore.saveAPIKey(trimmedKey, account: ModelEndpointPolicy.credentialKey(for: config))
        appState.updateSettings { settings in
            if let existingIdx = settings.agentEndpoints.firstIndex(where: { $0.id == config.id }) {
                settings.agentEndpoints[existingIdx] = config
            } else {
                settings.agentEndpoints.append(config)
            }
            if makeActive || settings.activeAgentProviderID.isEmpty {
                settings.activeAgentProviderID = config.id
            }
        }
    }

    private func refreshRuntimeStatus() {
        isRuntimeListening = AgentRuntimeHost.shared.isListening
        authorizedCallerCount = AgentRuntimeHost.shared.authorizedCallerPaths.count
    }

    private func refreshInstalledAgents() {
        installedProbeTask?.cancel()
        let descriptors = mergedAgents
        let custom = appState.settings.customAgentDescriptors
        var desktopIDs = Set<String>()
        for descriptor in descriptors where AgentOutboundService.applicationURL(for: descriptor) != nil {
            desktopIDs.insert(descriptor.id)
        }
        installedAgentIDs = desktopIDs
        installedProbeTask = Task {
            let result = await Task.detached(priority: .utility) { () -> (Set<String>, [AgentDescriptor]) in
                _ = LoginShellEnvironment.shared.environment()
                let installedCLIs = AgentOutboundService.installedCLIAgents(custom: custom).map(\.descriptor)
                let supported = LocalAgentRuntime.shared.supportedCLIIDs
                let supportedCLIs = installedCLIs.filter { supported.contains($0.id) }
                return (Set(installedCLIs.map(\.id)), supportedCLIs)
            }.value
            guard !Task.isCancelled else { return }
            installedAgentIDs = desktopIDs.union(result.0)
            installedSupportedCLIs = result.1
        }
    }

    private func testActiveUnifiedEngine() {
        guard let target = activeUnifiedTarget else { return }
        unifiedEngineTestTask?.cancel()
        isTestingUnifiedEngine = true
        unifiedEngineTestIsError = false
        unifiedEngineTestMessage = L("正在测试 \(target.displayName)…", "Testing \(target.displayName)…")
        let startedAt = Date()
        unifiedEngineTestTask = Task { @MainActor in
            defer {
                isTestingUnifiedEngine = false
                unifiedEngineTestTask = nil
            }
            do {
                let result = try await LocalAgentRuntime.shared.run(
                    target: target,
                    request: LocalAgentTurnRequest(
                        systemPrompt: "Reply with exactly: OK",
                        userPrompt: "Ping",
                        imagePNGData: nil,
                        timeoutSeconds: 35
                    ).applying(target.defaultPreference(in: appState.settings))
                )
                guard !Task.isCancelled else { return }
                let elapsed = String(format: "%.1fs", Date().timeIntervalSince(startedAt))
                let preview = result.text.replacingOccurrences(of: "\n", with: " ").prefix(40)
                unifiedEngineTestIsError = false
                unifiedEngineTestMessage = L(
                    "\(target.displayName) 连接正常（\(elapsed)）：\(preview)",
                    "\(target.displayName) responded (\(elapsed)): \(preview)"
                )
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                unifiedEngineTestIsError = true
                unifiedEngineTestMessage = error.localizedDescription
            }
        }
    }

    private func scanLocalModels() {
        localScanTask?.cancel()
        isScanningLocal = true
        localScanStatusMessage = nil
        localScanTask = Task { @MainActor in
            defer { isScanningLocal = false }
            let discovered = await ModelChatClient.shared.probeLocalLoopbackServices()
            guard !Task.isCancelled else { return }
            localDiscoveryResults = discovered
            if discovered.isEmpty {
                localScanStatusMessage = L(
                    "未检测到运行中的 Ollama（:11434）或 LM Studio（:1234），请先启动本机服务后再试。",
                    "No running Ollama (:11434) or LM Studio (:1234) service detected. Start it locally and scan again."
                )
            }
        }
    }

    private func testCurrentDraftEndpoint() {
        guard let id = editingEndpointID else { return }
        let tempConfig = ModelEndpointConfiguration(
            id: id,
            name: draftEndpointName,
            baseURL: draftEndpointURL,
            modelIdentifier: draftEndpointModel,
            protocolKind: draftEndpointProtocol
        )
        switch ModelEndpointPolicy.normalizeEndpoint(tempConfig.baseURL, protocolKind: tempConfig.protocolKind) {
        case .failure(let err):
            endpointTestIsError = true
            endpointTestStatus = err.localizedDescription
            return
        case .success:
            break
        }

        endpointTestTask?.cancel()
        isTestingEndpoint = true
        endpointTestStatus = nil
        let keySnapshot = draftEndpointAPIKey
        endpointTestTask = Task { @MainActor in
            defer { isTestingEndpoint = false }
            do {
                let models = try await ModelChatClient.shared.fetchModels(
                    for: tempConfig,
                    apiKeyOverride: keySnapshot
                )
                guard !Task.isCancelled else { return }
                fetchedModels = models
                if draftEndpointModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   let first = models.first {
                    draftEndpointModel = first
                }
                endpointTestIsError = false
                endpointTestStatus = L("连接成功，发现 \(models.count) 个可用模型。", "Connected! Found \(models.count) model(s).")
            } catch {
                endpointTestIsError = true
                endpointTestStatus = error.localizedDescription
            }
        }
    }

    private func bundledHelperExecutableURL() -> URL? {
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/pasteplus")
        if FileManager.default.isExecutableFile(atPath: bundled.path) {
            return bundled
        }
        if let sibling = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("pasteplus"),
           FileManager.default.isExecutableFile(atPath: sibling.path) {
            return sibling
        }
        return nil
    }

    private func installCLISymlink() {
        guard let helperURL = bundledHelperExecutableURL() else {
            cliFeedbackIsError = true
            cliFeedbackMessage = L("未在包内找到 `pasteplus` 可执行文件，请先打包运行。", "Bundled `pasteplus` helper was not found inside the app bundle.")
            return
        }
        let binDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin", isDirectory: true)
        let target = binDir.appendingPathComponent("pasteplus")
        do {
            try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
            var st = stat()
            if Darwin.lstat(target.path, &st) == 0 {
                try FileManager.default.removeItem(at: target)
            }
            try FileManager.default.createSymbolicLink(at: target, withDestinationURL: helperURL)
            let pathEnv = ProcessInfo.processInfo.environment["PATH"] ?? ""
            let inPath = pathEnv.split(separator: ":").contains { String($0) == binDir.path }
            cliFeedbackIsError = false
            cliFeedbackMessage = inPath
                ? L("已安装到 ~/.local/bin/pasteplus，可直接在终端执行。", "Installed at ~/.local/bin/pasteplus and ready to use.")
                : L("已安装到 ~/.local/bin/pasteplus（若终端提示找不到命令，请将 ~/.local/bin 加入 PATH）。", "Installed at ~/.local/bin/pasteplus (add ~/.local/bin to your shell PATH if needed).")
        } catch {
            cliFeedbackIsError = true
            cliFeedbackMessage = L("安装失败：\(error.localizedDescription)", "Install failed: \(error.localizedDescription)")
        }
    }

    private func copyMCPConfigSnippet() {
        let binPath = bundledHelperExecutableURL()?.path ?? AgentRuntimeHost.resolveMCPHelperURL()?.path ?? "pasteplus"
        let payload: [String: Any] = [
            "mcpServers": [
                "pasteplus": [
                    "command": binPath,
                    "args": ["mcp"]
                ]
            ]
        ]
        guard let data = try? JSONSerialization.data(
            withJSONObject: payload,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        ),
              let json = String(data: data, encoding: .utf8) else {
            return
        }
        _ = ClipboardCoordinator.shared.writeString(json, policy: .ignore)
        cliFeedbackIsError = false
        cliFeedbackMessage = L("已复制标准 MCP JSON 配置（可直接贴入 Claude / Cursor / Codex）。", "Copied standard MCP JSON snippet to clipboard.")
    }

    private func copyAgentSkillGuide() {
        let binPath = AgentRuntimeHost.resolveMCPHelperURL()?.path ?? "pasteplus"
        let skill = """
        # PastePlus CLI & MCP Skill
        - CLI binary: `\(binPath)`
        - Start stdio MCP server: `\(binPath) mcp`
        - Search clipboard & image OCR: `\(binPath) clipboard search "<query>" --json`
        - List desktop windows: `\(binPath) windows list --json`
        - Capture occluded lower window: `\(binPath) capture window --app "<AppName>" --occluded --styled --json`
        - Annotate via OCR anchor: `\(binPath) annotate <png> --step "1@Save" --box "Error" --redact "Token" -o out.png`
        """
        _ = ClipboardCoordinator.shared.writeString(skill, policy: .ignore)
        cliFeedbackIsError = false
        cliFeedbackMessage = L("已复制 PastePlus Agent Skill 使用说明。", "Copied PastePlus Agent Skill guide.")
    }
}
