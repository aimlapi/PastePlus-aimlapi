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

    private enum CLIInstallStatus: Equatable, Sendable {
        case checking
        case installed(path: String, inPath: Bool)
        case outdated(path: String)
        case broken(path: String)
        case notInstalled
    }

    @State private var cliInstallStatus: CLIInstallStatus = .checking
    @State private var cliStatusTask: Task<Void, Never>?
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
    @State private var unifiedEngineTestStartedAt: Date?
    @State private var unifiedEngineTestModelPhaseAt: Date?
    @State private var unifiedEngineTestIsCLI = false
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
        mergedAgents.stableSorted { lhs, rhs in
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
                subtitle: L("自定义目标、本机 CLI 与 MCP", "Custom targets, local CLI & MCP"),
                customizedCount: advancedCustomizedCount
            ) {
                customAgentsGroup
                cliMCPGroup
            }
        }
        .onAppear {
            refreshRuntimeStatus()
            refreshInstalledAgents()
            refreshCLIInstallStatus()
        }
        .onChange(of: isAdvancedExpanded) { _, expanded in
            if expanded {
                refreshRuntimeStatus()
                refreshCLIInstallStatus()
            }
        }
        .onChange(of: appState.settings.customAgentDescriptors) { _, _ in
            refreshInstalledAgents()
        }
        .onDisappear {
            installedProbeTask?.cancel()
            cliStatusTask?.cancel()
            localScanTask?.cancel()
            endpointTestTask?.cancel()
            unifiedEngineTestTask?.cancel()
        }
    }

    // MARK: - Beta Notice

    private dynamic var betaNoticeBanner: ViewPart<some View> { ViewPart {
        HStack(alignment: .top, spacing: 10) {
            Image(appSymbol: "sparkles", pointSize: 13)
                .foregroundStyle(PanelDesign.accent)
                .padding(.top, 1)

            Text(L(
                "Beta 功能，未主动调用时不会在后台运行。",
                "Beta feature. Nothing runs in the background until invoked."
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
    } }

    // MARK: - 0. Unified Local AI Engine

    private dynamic var unifiedEngineGroup: ViewPart<some View> { ViewPart {
        SettingsGroup(
            title: L("AI 引擎", "AI Engine"),
            help: L(
                "供截图 AI 助手与 OCR 翻译共用，支持本机 CLI 或下方配置的模型服务。",
                "Shared by the screenshot AI Assistant and OCR translation via local CLIs or model services below."
            )
        ) {
            SettingsRow(
                title: L("默认引擎", "Default Engine"),
                detail: unifiedTargets.isEmpty
                    ? L("未检测到本机 CLI，可在下方添加模型服务。", "No local CLI detected. Add a model service below.")
                    : L("用于截图 AI 助手与 OCR 翻译。", "Used by screenshot AI Assistant and OCR translation.")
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
                    if isTestingUnifiedEngine {
                        ProgressView()
                            .controlSize(.mini)
                            .frame(width: 12, height: 12)
                    } else {
                        Image(appSymbol: unifiedEngineTestIsError ? "exclamationmark.triangle" : "checkmark.circle", pointSize: 12)
                            .foregroundStyle(unifiedEngineTestIsError ? PanelDesign.warning : PanelDesign.accent)
                    }
                    Text(message)
                        .font(PanelDesign.captionFont)
                        .foregroundStyle(unifiedEngineTestIsError ? PanelDesign.warning : PanelDesign.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if isTestingUnifiedEngine, let testStartedAt = unifiedEngineTestStartedAt {
                        Spacer(minLength: 4)
                        TimelineView(.periodic(from: testStartedAt, by: 1)) { context in
                            let total = max(0, context.date.timeIntervalSince(testStartedAt))
                            let inv = unifiedEngineTestModelPhaseAt.map { max(0, $0.timeIntervalSince(testStartedAt)) }
                            Text(LocalAgentTiming.liveSummary(
                                totalSeconds: total,
                                invocationSeconds: inv,
                                isCLI: unifiedEngineTestIsCLI
                            ))
                            .font(PanelDesign.captionFont.monospacedDigit())
                            .foregroundStyle(PanelDesign.textMuted)
                            .lineLimit(1)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            }

            SettingsDivider()

            SettingsRow(
                title: L("默认附带截图画面", "Include Screenshot Image"),
                detail: L("关闭后仅发送 OCR 文字与坐标。", "When off, sends OCR text and coordinates only.")
            ) {
                SettingsToggle(isOn: Binding(
                    get: { appState.settings.sendImageToAgent },
                    set: { newValue in appState.updateSettings { $0.sendImageToAgent = newValue } }
                ))
            }
        }
    } }

    private func cliModelRow(descriptor: AgentDescriptor, preference: LocalAgentCLIPreference) -> some View {
        SettingsRow(
            title: L("默认模型", "Default Model"),
            detail: L("可在 AI 助手中临时切换。", "Can be switched per session in AI Assistant.")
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
            detail: L("默认「低」，可在 AI 助手中临时调高。", "Defaults to Low; raise in AI Assistant when needed.")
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

    private dynamic var outboundGroup: ViewPart<some View> { ViewPart {
        SettingsGroup(
            title: L("外发到 AI 应用", "Send to AI Apps"),
            help: L("从历史卡片、贴图或快捷规则一键发送到桌面 AI 应用或 CLI。", "Send items from history, pins, or quick actions to desktop AI apps or CLIs.")
        ) {
            SettingsRow(
                title: L("默认目标", "Default Target"),
                detail: L("右键「发送到 AI」默认项，已安装优先。", "Default for \"Send to AI\". Installed apps listed first.")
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
                title: L("图片长边上限", "Max Image Edge"),
                detail: L("发送前等比缩放以节省 Token。", "Downscales images before sending to save tokens.")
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
        }
    } }

    // MARK: - 2. Local Model Services Group

    private dynamic var endpointsGroup: ViewPart<some View> { ViewPart {
        SettingsGroup(
            title: L("本地大模型服务", "Local Model Services"),
            help: L("连接本机 Ollama / LM Studio 或兼容 API，供截图 AI 与翻译使用。API Key 保存在钥匙串。", "Connect local Ollama / LM Studio or compatible APIs for AI Assistant and translation. API keys stay in Keychain.")
        ) {
            SettingsRow(
                title: L("模型服务", "Model Services"),
                detail: L("扫描本机 Ollama / LM Studio，或添加兼容 API。", "Scan local Ollama / LM Studio or add a compatible API.")
            ) {
                HStack(spacing: 8) {
                    Menu {
                        ForEach(ModelEndpointPreset.builtInPresets) { preset in
                            Button(preset.name) {
                                addOrEditPreset(preset)
                            }
                        }
                        Divider()
                        Button(L("自定义服务…", "Custom Service…")) {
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
                                        ? L("已检测到服务，暂未拉取到模型", "Service detected, no models listed")
                                        : L("发现 \(service.models.count) 个模型（\(service.models[0])）", "Found \(service.models.count) model(s) (\(service.models[0]))")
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
                    message: L("尚未配置模型服务；未配置时优先使用本机已登录 CLI。", "No model service configured; signed-in local CLIs are used first.")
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
                        .help(isActive ? L("当前默认模型服务", "Active default service") : L("设为默认模型服务", "Set as default service"))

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
                        .help(L("删除模型服务", "Delete service"))
                        .accessibilityLabel(L("删除模型服务：\(ep.name)", "Delete service: \(ep.name)"))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                }
            }

            if editingEndpointID != nil {
                SettingsDivider()
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("配置模型服务", "Configure Model Service"))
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
                        TextField(L("模型名称（必填，如 gpt-6-luna）", "Model Name (required, e.g. gpt-6-luna)"), text: $draftEndpointModel)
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
    } }

    // MARK: - 3. Advanced: Custom Agents Group

    private dynamic var customAgentsGroup: ViewPart<some View> { ViewPart {
        SettingsGroup(
            title: L("自定义目标", "Custom Targets"),
            help: L("添加内置列表以外的桌面 AI 应用或 CLI。", "Add desktop AI apps or CLIs not in the built-in list.")
        ) {
            SettingsRow(
                title: L("自定义目标", "Custom Targets"),
                detail: appState.settings.customAgentDescriptors.isEmpty
                    ? L("选择本机 .app 或填写 CLI 命令名。", "Pick a local .app or enter a CLI command.")
                    : L("已添加 \(appState.settings.customAgentDescriptors.count) 项。", "\(appState.settings.customAgentDescriptors.count) added.")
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
    } }

    // MARK: - 4. Advanced: CLI & MCP Group

    private dynamic var cliMCPGroup: ViewPart<some View> { ViewPart {
        SettingsGroup(
            title: L("本机 CLI 与 MCP", "Local CLI & MCP"),
            help: L("默认关闭。开启后本机编码 Agent 可经授权搜索历史或调用截图。", "Off by default. Lets local coding agents search history or capture screenshots with approval.")
        ) {
            SettingsRow(
                title: L("启用本机接口", "Enable Local Service"),
                detail: isRuntimeListening
                    ? L("运行中（仅本机当前用户）", "Running (current user only)")
                    : L("已关闭", "Stopped")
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

            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(L("pasteplus 命令", "`pasteplus` CLI"))
                            .font(PanelDesign.bodyFont.weight(.medium))
                            .foregroundStyle(PanelDesign.textPrimary)
                        cliInstallStatusBadge
                    }
                    Text(cliInstallStatusDetail)
                        .font(PanelDesign.captionFont)
                        .foregroundStyle(PanelDesign.textMuted)
                        .lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                HStack(spacing: 8) {
                    Button(cliInstallButtonTitle) {
                        installCLISymlink()
                    }
                    .buttonStyle(CapsuleActionButtonStyle(isProminent: cliInstallButtonProminent))

                    Button(L("复制 MCP 配置", "Copy MCP")) {
                        copyMCPConfigSnippet()
                    }
                    .buttonStyle(CapsuleActionButtonStyle(isProminent: false))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            SettingsDivider()

            SettingsRow(
                title: L("Agent Skill 指南", "Agent Skill Guide"),
                detail: L("复制 SKILL.md 说明给外部 Agent。", "Copy SKILL.md guide for external agents.")
            ) {
                Button(L("复制 Skill", "Copy Skill")) {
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
                    title: L("已授权外部调用方", "Authorized Callers"),
                    detail: L("已记住 \(authorizedCallerCount) 个始终允许的工具。", "\(authorizedCallerCount) permanently allowed caller(s).")
                ) {
                    Button(L("全部撤销", "Reset All")) {
                        AgentRuntimeHost.shared.resetAuthorizedCallers()
                        refreshRuntimeStatus()
                    }
                    .buttonStyle(CapsuleActionButtonStyle(isProminent: false))
                }
            }
        }
    } }

    @ViewBuilder
    private var cliInstallStatusBadge: some View {
        switch cliInstallStatus {
        case .checking:
            EmptyView()
        case .installed:
            statusPill(L("已安装", "Installed"), tint: PanelDesign.success)
        case .outdated:
            statusPill(L("需更新", "Outdated"), tint: PanelDesign.warning)
        case .broken:
            statusPill(L("已失效", "Broken"), tint: PanelDesign.warning)
        case .notInstalled:
            statusPill(L("未安装", "Not Installed"), tint: PanelDesign.textMuted)
        }
    }

    private func statusPill(_ title: String, tint: Color) -> some View {
        Text(title)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 1.5)
            .background(tint.opacity(0.14))
            .clipShape(PanelChromeShape(role: .capsule))
    }

    private var cliInstallStatusDetail: String {
        switch cliInstallStatus {
        case .checking:
            return L("正在检测安装状态…", "Checking installation status…")
        case let .installed(path, inPath):
            return inPath
                ? L("已安装于 \(path)", "Installed at \(path)")
                : L("已安装于 \(path)（需将目录加入 PATH）", "Installed at \(path) (add folder to PATH)")
        case let .outdated(path):
            return L("\(path) 指向其他应用路径，建议更新。", "\(path) points to another app path. Update recommended.")
        case let .broken(path):
            return L("\(path) 软链接已失效，请修复。", "\(path) symlink is broken. Repair needed.")
        case .notInstalled:
            return L("将链接至 ~/.local/bin/pasteplus。", "Links to ~/.local/bin/pasteplus.")
        }
    }

    private var cliInstallButtonTitle: String {
        switch cliInstallStatus {
        case .installed: L("重新安装", "Reinstall")
        case .outdated: L("更新链接", "Update")
        case .broken: L("修复安装", "Repair")
        case .checking, .notInstalled: L("安装命令", "Install CLI")
        }
    }

    private var cliInstallButtonProminent: Bool {
        switch cliInstallStatus {
        case .installed, .checking: false
        case .outdated, .broken, .notInstalled: true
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
        unifiedEngineTestStartedAt = Date()
        unifiedEngineTestModelPhaseAt = nil
        unifiedEngineTestIsCLI = target.isCLI
        unifiedEngineTestMessage = L("正在测试 \(target.displayName)…", "Testing \(target.displayName)…")
        let startedAt = CFAbsoluteTimeGetCurrent()
        unifiedEngineTestTask = Task { @MainActor in
            defer {
                isTestingUnifiedEngine = false
                unifiedEngineTestStartedAt = nil
                unifiedEngineTestModelPhaseAt = nil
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
                    ).applying(target.defaultPreference(in: appState.settings)),
                    onEvent: { event in
                        guard event.marksModelPhaseStart else { return }
                        Task { @MainActor in
                            if unifiedEngineTestModelPhaseAt == nil {
                                unifiedEngineTestModelPhaseAt = Date()
                            }
                        }
                    }
                )
                guard !Task.isCancelled else { return }
                let preview = result.text.replacingOccurrences(of: "\n", with: " ").prefix(40)
                unifiedEngineTestIsError = false
                unifiedEngineTestMessage = L(
                    "\(target.displayName) 连接正常 · \(result.timing.detailedSummary)：\(preview)",
                    "\(target.displayName) responded · \(result.timing.detailedSummary): \(preview)"
                )
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                let elapsed = LocalAgentTiming(totalSeconds: max(0, CFAbsoluteTimeGetCurrent() - startedAt)).shortSummary
                unifiedEngineTestIsError = true
                unifiedEngineTestMessage = L(
                    "\(target.displayName) 测试失败（\(elapsed)）：\(error.localizedDescription)",
                    "\(target.displayName) test failed (\(elapsed)): \(error.localizedDescription)"
                )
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
        let startedAt = CFAbsoluteTimeGetCurrent()
        endpointTestTask = Task { @MainActor in
            defer { isTestingEndpoint = false }
            do {
                let models = try await ModelChatClient.shared.fetchModels(
                    for: tempConfig,
                    apiKeyOverride: keySnapshot
                )
                guard !Task.isCancelled else { return }
                let elapsed = LocalAgentTiming(totalSeconds: max(0, CFAbsoluteTimeGetCurrent() - startedAt)).shortSummary
                fetchedModels = models
                if draftEndpointModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   let first = models.first {
                    draftEndpointModel = first
                }
                endpointTestIsError = false
                endpointTestStatus = L(
                    "连接成功 · \(elapsed)，发现 \(models.count) 个可用模型。",
                    "Connected · \(elapsed), found \(models.count) model(s)."
                )
            } catch {
                let elapsed = LocalAgentTiming(totalSeconds: max(0, CFAbsoluteTimeGetCurrent() - startedAt)).shortSummary
                endpointTestIsError = true
                endpointTestStatus = L(
                    "连接失败（\(elapsed)）：\(error.localizedDescription)",
                    "Connection failed (\(elapsed)): \(error.localizedDescription)"
                )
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

    private func refreshCLIInstallStatus() {
        cliStatusTask?.cancel()
        let bundledHelper = bundledHelperExecutableURL()
        cliStatusTask = Task {
            let status = await Task.detached(priority: .utility) { () -> CLIInstallStatus in
                let env = LoginShellEnvironment.shared.environment()
                return Self.probeCLIInstallStatus(
                    bundledHelperURL: bundledHelper,
                    pathEnv: env["PATH"] ?? ProcessInfo.processInfo.environment["PATH"] ?? ""
                )
            }.value
            guard !Task.isCancelled else { return }
            cliInstallStatus = status
        }
    }

    private nonisolated static func probeCLIInstallStatus(
        bundledHelperURL: URL?,
        pathEnv: String
    ) -> CLIInstallStatus {
        let fm = FileManager.default
        let homeURL = fm.homeDirectoryForCurrentUser
        let homePath = homeURL.path
        func compactPath(_ raw: String) -> String {
            if raw == homePath { return "~" }
            if raw.hasPrefix(homePath + "/") {
                return "~" + String(raw.dropFirst(homePath.count))
            }
            return raw
        }

        let normalizedPathDirs: [String] = pathEnv
            .split(separator: ":")
            .map { raw -> String in
                let s = String(raw)
                if s == "~" { return homePath }
                if s.hasPrefix("~/") { return homePath + String(s.dropFirst()) }
                return s
            }
            .map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        let pathDirSet = Set(normalizedPathDirs)

        let managedDir = homeURL.appendingPathComponent(".local/bin", isDirectory: true)
        let managedTarget = managedDir.appendingPathComponent("pasteplus")
        var st = stat()
        if Darwin.lstat(managedTarget.path, &st) == 0 {
            let display = compactPath(managedTarget.path)
            guard fm.isExecutableFile(atPath: managedTarget.path) else {
                return .broken(path: display)
            }
            if let bundled = bundledHelperURL {
                let resolvedManaged = managedTarget.resolvingSymlinksInPath().standardizedFileURL.path
                let resolvedBundled = bundled.resolvingSymlinksInPath().standardizedFileURL.path
                if resolvedManaged != resolvedBundled {
                    return .outdated(path: display)
                }
            }
            let inPath = pathDirSet.contains(managedDir.standardizedFileURL.path)
            return .installed(path: display, inPath: inPath)
        }

        var searchDirs = normalizedPathDirs
        for fallback in ["/usr/local/bin", "/opt/homebrew/bin"] where !pathDirSet.contains(fallback) {
            searchDirs.append(fallback)
        }
        for dir in searchDirs where !dir.isEmpty {
            let candidate = URL(fileURLWithPath: dir, isDirectory: true)
                .appendingPathComponent("pasteplus").path
            if fm.isExecutableFile(atPath: candidate) {
                let inPath = pathDirSet.contains(URL(fileURLWithPath: dir).standardizedFileURL.path)
                return .installed(path: compactPath(candidate), inPath: inPath)
            }
        }
        return .notInstalled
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
            let pathEnv = LoginShellEnvironment.shared.environment()["PATH"]
                ?? ProcessInfo.processInfo.environment["PATH"]
                ?? ""
            let status = Self.probeCLIInstallStatus(bundledHelperURL: helperURL, pathEnv: pathEnv)
            cliInstallStatus = status
            cliFeedbackIsError = false
            if case let .installed(_, inPath) = status, inPath {
                cliFeedbackMessage = L("已安装到 ~/.local/bin/pasteplus，可直接在终端执行。", "Installed at ~/.local/bin/pasteplus and ready to use.")
            } else {
                cliFeedbackMessage = L("已安装到 ~/.local/bin/pasteplus（若终端提示找不到命令，请将 ~/.local/bin 加入 PATH）。", "Installed at ~/.local/bin/pasteplus (add ~/.local/bin to your shell PATH if needed).")
            }
        } catch {
            cliFeedbackIsError = true
            cliFeedbackMessage = L("安装失败：\(error.localizedDescription)", "Install failed: \(error.localizedDescription)")
            refreshCLIInstallStatus()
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
