import AppKit
import Darwin
import PastePlusCore
import SwiftUI

extension SettingsPanelView {
    var agentsSettings: some View {
        AgentSettingsSectionView(appState: appState)
    }
}

private struct AgentSettingsSectionView: View {
    @ObservedObject var appState: AppState

    @State private var localDiscoveryResults: [DiscoveredLocalModelService] = []
    @State private var isScanningLocal = false
    @State private var cliInstallMessage: String?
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
    @State private var isRuntimeListening = false
    @State private var authorizedCallerCount = 0
    @State private var installedProbeTask: Task<Void, Never>?
    @State private var localScanTask: Task<Void, Never>?
    @State private var endpointTestTask: Task<Void, Never>?

    private var mergedAgents: [AgentDescriptor] {
        AgentRegistry.mergedDescriptors(custom: appState.settings.customAgentDescriptors)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            outboundGroup
            endpointsGroup
            cliMCPGroup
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
        }
    }

    // MARK: - 1. Outbound Delivery Group

    private var outboundGroup: some View {
        SettingsGroup(
            title: L("外发到桌面 AI 与终端", "Outbound AI Delivery"),
            help: L("从历史卡片、悬浮贴图或截图一键发送文本与图片到常用 AI 应用或命令行。", "Send history items, pinned cards, or captures directly to AI desktop apps or CLI agents.")
        ) {
            SettingsRow(
                title: L("默认外发目标", "Preferred Target Agent"),
                detail: L("右键「发送到 AI」与快捷规则优先使用的目标应用或 CLI。", "Default app or CLI used by \"Send to AI\" and quick action bindings.")
            ) {
                Picker("", selection: Binding(
                    get: { appState.settings.preferredOutboundAgentID },
                    set: { newValue in appState.updateSettings { $0.preferredOutboundAgentID = newValue } }
                )) {
                    ForEach(mergedAgents) { descriptor in
                        let installed = installedAgentIDs.contains(descriptor.id)
                        Text(installed ? "\(descriptor.displayName) · \(L("已安装", "Installed"))" : descriptor.displayName)
                            .tag(descriptor.id)
                    }
                }
                .labelsHidden()
                .frame(width: 220)
            }

            SettingsDivider()

            SettingsRow(
                title: L("外发图片长边上限", "Max Image Pixel Edge"),
                detail: L("向 AI 发送或导出 `@path` 引用前自动等比缩放到此上限，节省上下文 Token。", "Downscale exported images before sending to AI to save tokens.")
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
                .labelsHidden()
                .frame(width: 130)
            }

            SettingsDivider()

            SettingsRow(
                title: L("画布 AI 助手附带截图画面", "Include Screenshot Image in ⌘K Canvas AI"),
                detail: L("关闭后仅发送本地 OCR 文字节点，不上传像素图像。", "When off, only local OCR text layout is shared with the model.")
            ) {
                SettingsToggle(isOn: Binding(
                    get: { appState.settings.sendImageToAgent },
                    set: { val in appState.updateSettings { $0.sendImageToAgent = val } }
                ))
            }

            SettingsDivider()

            SettingsRow(
                title: L("自定义 Agent 扩展", "Custom Agent Definitions"),
                detail: L("已注册 \(appState.settings.customAgentDescriptors.count) 个自定义目标，可随时增删。", "\(appState.settings.customAgentDescriptors.count) custom agent entry configured.")
            ) {
                Button(showAddCustomAgent ? L("收起", "Hide") : L("添加自定义…", "Add Custom…")) {
                    showAddCustomAgent.toggle()
                }
                .buttonStyle(CapsuleActionButtonStyle(isProminent: false))
            }

            if showAddCustomAgent {
                SettingsDivider()
                VStack(alignment: .leading, spacing: 8) {
                    TextField(L("显示名称（如 Cursor）", "Display Name (e.g. My AI)"), text: $customAgentName)
                        .textFieldStyle(.roundedBorder)
                    HStack(spacing: 8) {
                        TextField(L("macOS Bundle ID（可选）", "Bundle ID (optional)"), text: $customAgentBundleID)
                            .textFieldStyle(.roundedBorder)
                        TextField(L("CLI 命令名（可选）", "CLI Command (optional)"), text: $customAgentCLICommand)
                            .textFieldStyle(.roundedBorder)
                    }
                    HStack {
                        Picker(L("路径引用格式", "Path Reference"), selection: $customAgentRefStyle) {
                            Text("@path").tag(AgentPathReferenceStyle.atPrefix)
                            Text(L("带引号路径", "Quoted path")).tag(AgentPathReferenceStyle.plainQuotedPath)
                            Text("Markdown ![](path)").tag(AgentPathReferenceStyle.markdownImage)
                        }
                        .frame(maxWidth: 260)
                        Spacer()
                        Button(L("保存", "Save")) {
                            saveCustomAgent()
                        }
                        .buttonStyle(CapsuleActionButtonStyle(isProminent: true))
                        .disabled(customAgentName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(.vertical, 6)
            }

            if !appState.settings.customAgentDescriptors.isEmpty {
                SettingsDivider()
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(appState.settings.customAgentDescriptors) { custom in
                        HStack {
                            Text(custom.displayName)
                                .font(.system(size: 12, weight: .medium))
                            Spacer()
                            Button(L("移除", "Remove")) {
                                appState.updateSettings { settings in
                                    settings.customAgentDescriptors.removeAll { $0.id == custom.id }
                                    if settings.preferredOutboundAgentID == custom.id {
                                        settings.preferredOutboundAgentID = "claude-desktop"
                                    }
                                }
                            }
                            .buttonStyle(CapsuleActionButtonStyle(isProminent: false))
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    // MARK: - 2. Model Endpoints Group

    private var endpointsGroup: some View {
        SettingsGroup(
            title: L("大模型端点（截图 ⌘K 助手与自定义翻译共用）", "Model Endpoints (⌘K Canvas Assistant & Translation)"),
            help: L("API Key 保存在系统钥匙串，绝不写入配置文件或日志；远程服务强制 HTTPS，本机 Ollama / LM Studio 允许 HTTP。", "API keys are stored securely in macOS Keychain. Remote endpoints require HTTPS; local Ollama and LM Studio allow HTTP.")
        ) {
            SettingsRow(
                title: L("快速添加预设与本机探测", "Presets & Local Discovery"),
                detail: L("一键扫描本机 Ollama (:11434) 与 LM Studio (:1234)，或从常用预设创建。", "Scan localhost ports or start from a built-in provider template.")
            ) {
                HStack(spacing: 8) {
                    Menu(L("添加预设", "Add Preset")) {
                        ForEach(ModelEndpointPreset.builtInPresets) { preset in
                            Button(preset.name) {
                                addOrEditPreset(preset)
                            }
                        }
                    }
                    Button(isScanningLocal ? L("扫描中…", "Scanning…") : L("扫描本机模型", "Scan Local")) {
                        scanLocalModels()
                    }
                    .buttonStyle(CapsuleActionButtonStyle(isProminent: false))
                    .disabled(isScanningLocal)
                }
            }

            if !localDiscoveryResults.isEmpty {
                SettingsDivider()
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(localDiscoveryResults) { service in
                        HStack {
                            Text("\(service.displayName) (\(service.models.count) \(L("个模型", "models")))")
                                .font(.system(size: 12, weight: .medium))
                            Spacer()
                            Button(L("接入", "Use")) {
                                let chosenModel = service.models.first ?? ""
                                let newID = "local-\(service.presetID)"
                                let config = ModelEndpointConfiguration(
                                    id: newID,
                                    name: service.displayName,
                                    baseURL: service.baseURL,
                                    modelIdentifier: chosenModel,
                                    protocolKind: .openAICompatible
                                )
                                upsertEndpoint(config, apiKey: "")
                            }
                            .buttonStyle(CapsuleActionButtonStyle(isProminent: true))
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            if !appState.settings.agentEndpoints.isEmpty {
                SettingsDivider()
                ForEach(Array(appState.settings.agentEndpoints.enumerated()), id: \.element.id) { idx, ep in
                    if idx > 0 { SettingsDivider() }
                    HStack(spacing: 8) {
                        Button {
                            appState.updateSettings { $0.activeAgentProviderID = ep.id }
                        } label: {
                            Image(systemName: appState.settings.activeAgentProviderID == ep.id ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(appState.settings.activeAgentProviderID == ep.id ? PanelDesign.accent : PanelDesign.textMuted)
                        }
                        .buttonStyle(.plain)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(ep.name)
                                .font(.system(size: 12, weight: .semibold))
                            Text("\(ep.modelIdentifier.isEmpty ? L("未填模型名", "No model") : ep.modelIdentifier) · \(ep.baseURL)")
                                .font(.system(size: 11))
                                .foregroundStyle(PanelDesign.textMuted)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button(L("编辑", "Edit")) {
                            beginEditing(ep)
                        }
                        .buttonStyle(CapsuleActionButtonStyle(isProminent: false))
                        Button(L("删除", "Delete")) {
                            deleteEndpoint(ep)
                        }
                        .buttonStyle(CapsuleActionButtonStyle(isProminent: false))
                    }
                    .padding(.vertical, 4)
                }
            }

            if editingEndpointID != nil {
                SettingsDivider()
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("编辑模型端点", "Configure Model Endpoint"))
                        .font(.system(size: 12, weight: .semibold))

                    HStack(spacing: 8) {
                        TextField(L("名称", "Name"), text: $draftEndpointName)
                            .textFieldStyle(.roundedBorder)
                        Picker("", selection: $draftEndpointProtocol) {
                            Text(L("OpenAI 兼容", "OpenAI-Compatible")).tag(ModelProtocolKind.openAICompatible)
                            Text("Anthropic").tag(ModelProtocolKind.anthropicMessages)
                        }
                        .labelsHidden()
                        .frame(width: 145)
                    }

                    TextField(L("API 地址（如 https://api.openai.com/v1）", "API Base URL (e.g. https://api.openai.com/v1)"), text: $draftEndpointURL)
                        .textFieldStyle(.roundedBorder)

                    HStack(spacing: 8) {
                        TextField(L("模型名称（如 gpt-4.1-mini）", "Model ID (e.g. gpt-4.1-mini)"), text: $draftEndpointModel)
                            .textFieldStyle(.roundedBorder)
                        if !fetchedModels.isEmpty {
                            Menu(L("选模型", "Pick")) {
                                ForEach(fetchedModels, id: \.self) { m in
                                    Button(m) { draftEndpointModel = m }
                                }
                            }
                        }
                    }

                    SecureField(L("API Key（本地回环可留空）", "API Key (optional for localhost)"), text: $draftEndpointAPIKey)
                        .textFieldStyle(.roundedBorder)

                    if let endpointTestStatus {
                        Text(endpointTestStatus)
                            .font(.system(size: 11))
                            .foregroundStyle(endpointTestIsError ? PanelDesign.warning : PanelDesign.textSecondary)
                    }

                    HStack {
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
                .padding(.vertical, 6)
            }
        }
    }

    // MARK: - 3. CLI & MCP Group

    private var cliMCPGroup: some View {
        SettingsGroup(
            title: L("命令行 CLI 与 MCP Server（外部 Agent 接入）", "CLI & MCP Server (External Agents)"),
            help: L("默认关闭。开启后本机同 UID 的命令行工具（如 Claude Code、Codex、Gemini CLI、OpenCode、Antigravity）可按你的授权读取剪贴板、抓取遮挡窗口或执行标注。", "Disabled by default. When enabled, same-user CLI agents can request permission to search clipboard history, capture windows, and run annotation tools.")
        ) {
            SettingsRow(
                title: L("启用本机 CLI / MCP 服务", "Enable Local CLI & MCP Service"),
                detail: isRuntimeListening
                    ? L("状态：运行中（0600 本机 Socket）", "Status: Listening (0600 local socket)")
                    : L("状态：已关闭", "Status: Stopped")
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
                title: L("安装 `pasteplus` 命令到 PATH", "Install `pasteplus` CLI to ~/.local/bin"),
                detail: cliInstallMessage ?? L("建立软链接到 App 内置 `pasteplus` 助手（不污染历史）。", "Create a symlink to the bundled `pasteplus` executable.")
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
                detail: L("一键复制 PastePlus Skill 指引到剪贴板，贴给任意 coding agent 即可上手。", "Copy PastePlus Agent Skill instructions to clipboard.")
            ) {
                Button(L("复制 Skill 内容", "Copy Skill")) {
                    copyAgentSkillGuide()
                }
                .buttonStyle(CapsuleActionButtonStyle(isProminent: false))
            }

            if authorizedCallerCount > 0 {
                SettingsDivider()
                SettingsRow(
                    title: L("已授权外部调用方", "Authorized External Callers"),
                    detail: L("当前已记住 \(authorizedCallerCount) 个始终允许的调用方校验签名。", "\(authorizedCallerCount) caller signature(s) permanently allowed.")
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
        let name = draftEndpointName.trimmingCharacters(in: .whitespacesAndNewlines)
        let config = ModelEndpointConfiguration(
            id: editingEndpointID,
            name: name.isEmpty ? L("自定义 AI", "Custom AI") : name,
            baseURL: draftEndpointURL.trimmingCharacters(in: .whitespacesAndNewlines),
            modelIdentifier: draftEndpointModel.trimmingCharacters(in: .whitespacesAndNewlines),
            protocolKind: draftEndpointProtocol
        )
        upsertEndpoint(config, apiKey: draftEndpointAPIKey)
        self.editingEndpointID = nil
    }

    private func upsertEndpoint(_ config: ModelEndpointConfiguration, apiKey: String) {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = AgentKeychainStore.saveAPIKey(trimmedKey, account: ModelEndpointPolicy.credentialKey(for: config))
        appState.updateSettings { settings in
            if let existingIdx = settings.agentEndpoints.firstIndex(where: { $0.id == config.id }) {
                settings.agentEndpoints[existingIdx] = config
            } else {
                settings.agentEndpoints.append(config)
            }
            if settings.activeAgentProviderID.isEmpty {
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
            let cliIDs = await Task.detached(priority: .utility) {
                Set(AgentOutboundService.installedCLIAgents(custom: custom).map(\.descriptor.id))
            }.value
            guard !Task.isCancelled else { return }
            installedAgentIDs = desktopIDs.union(cliIDs)
        }
    }

    private func scanLocalModels() {
        localScanTask?.cancel()
        isScanningLocal = true
        localScanTask = Task { @MainActor in
            defer { isScanningLocal = false }
            let discovered = await ModelChatClient.shared.probeLocalLoopbackServices()
            guard !Task.isCancelled else { return }
            localDiscoveryResults = discovered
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
            cliInstallMessage = L("未在包内找到 `pasteplus` 可执行文件，请先打包运行。", "Bundled `pasteplus` helper was not found inside the app bundle.")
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
            cliInstallMessage = L("已安装到 ~/.local/bin/pasteplus", "Installed symlink at ~/.local/bin/pasteplus")
        } catch {
            cliInstallMessage = L("安装失败：\(error.localizedDescription)", "Install failed: \(error.localizedDescription)")
        }
    }

    private func copyMCPConfigSnippet() {
        let binPath = bundledHelperExecutableURL()?.path ?? HeadlessCLIAgentRunner.resolveMCPHelperURL()?.path ?? "pasteplus"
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
        cliInstallMessage = L("已复制标准 MCP JSON 配置（可直接贴入 Claude / Cursor / Codex）。", "Copied standard MCP JSON snippet to clipboard.")
    }

    private func copyAgentSkillGuide() {
        let binPath = HeadlessCLIAgentRunner.resolveMCPHelperURL()?.path ?? "pasteplus"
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
        cliInstallMessage = L("已复制 PastePlus Agent Skill 说明。", "Copied PastePlus Agent Skill guide.")
    }
}
