import Foundation
import PastePlusCore
import Security

// MARK: - Keychain Credential Store

enum AgentKeychainStore {
    private static let serviceName = "local.pasteplus.agent-endpoints"

    static func saveAPIKey(_ apiKey: String, account: String) -> Bool {
        let trimmedAccount = account.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAccount.isEmpty else { return false }
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedKey.isEmpty {
            return deleteAPIKey(account: trimmedAccount)
        }
        guard let encoded = trimmedKey.data(using: .utf8) else { return false }

        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: serviceName,
            kSecAttrAccount: trimmedAccount
        ]

        let attributes: [CFString: Any] = [
            kSecValueData: encoded,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock
        ]

        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess {
            return true
        }
        if status == errSecItemNotFound {
            var newItem = query
            newItem[kSecValueData] = encoded
            newItem[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
            return SecItemAdd(newItem as CFDictionary, nil) == errSecSuccess
        }
        return false
    }

    static func loadAPIKey(account: String) -> String? {
        let trimmedAccount = account.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAccount.isEmpty else { return nil }
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: serviceName,
            kSecAttrAccount: trimmedAccount,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let key = String(data: data, encoding: .utf8) else {
            return nil
        }
        return key
    }

    @discardableResult
    static func deleteAPIKey(account: String) -> Bool {
        let trimmedAccount = account.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAccount.isEmpty else { return false }
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: serviceName,
            kSecAttrAccount: trimmedAccount
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

// MARK: - Model Execution Errors & Results

enum ModelChatClientError: LocalizedError {
    case noConfiguredEndpoint
    case missingModelIdentifier
    case missingAPIKey(String)
    case httpError(Int, String)
    case malformedResponse
    case responseTooLarge
    case emptyTranslationResult
    case translationCountMismatch(Int, Int)

    var errorDescription: String? {
        switch self {
        case .noConfiguredEndpoint:
            return L("尚未配置可用 AI 模型服务。请在「设置 → AI 与 Agent」添加，或先扫描本机 Ollama / LM Studio。", "No AI model endpoint configured yet. Add one or scan local Ollama / LM Studio in Settings → AI & Agents.")
        case .missingModelIdentifier:
            return L("当前模型配置缺少模型名称，请在「设置 → AI 与 Agent」中填写。", "The selected endpoint is missing a model name. Please set one in Settings → AI & Agents.")
        case let .missingAPIKey(name):
            return L("「\(name)」需要填写 API Key 后才能使用。", "\"\(name)\" requires an API Key before calling.")
        case let .httpError(code, detail):
            return detail.isEmpty
                ? L("模型服务返回错误 HTTP \(code)。", "Model endpoint returned HTTP \(code).")
                : L("模型服务返回 HTTP \(code)：\(detail)", "Model endpoint returned HTTP \(code): \(detail)")
        case .malformedResponse:
            return L("无法解析模型返回的结果格式。", "Could not parse the response returned by the model endpoint.")
        case .responseTooLarge:
            return L("模型返回内容超出大小限制。", "Model response exceeded the maximum allowed size.")
        case .emptyTranslationResult:
            return L("模型未返回有效翻译文本。", "The model returned an empty translation result.")
        case let .translationCountMismatch(expected, actual):
            return L("模型返回的译文行数（\(actual)）与原文（\(expected)）不一致。", "Model returned \(actual) translated lines, expected \(expected).")
        }
    }
}

struct AgentSurfaceExecutionSummary: Equatable, Sendable {
    let assistantMessage: String
    let appliedToolCount: Int
    let usedFallbackJSONPlan: Bool
}

struct DiscoveredLocalModelService: Identifiable, Equatable, Sendable {
    var id: String { presetID }
    let presetID: String
    let displayName: String
    let baseURL: String
    let models: [String]
}

private final class RedirectBlockingSessionDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // Reject all HTTP redirects to prevent SSRF, TLS downgrade, or credential forwarding.
        completionHandler(nil)
    }
}

// MARK: - Unified HTTP Model Client

final class ModelChatClient: Sendable {
    static let shared = ModelChatClient()
    private static let maxResponseBytes = 16 * 1024 * 1024

    private let session: URLSession
    private let redirectDelegate: RedirectBlockingSessionDelegate?
    private let ownsSession: Bool

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
            self.redirectDelegate = nil
            self.ownsSession = false
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 35
            config.timeoutIntervalForResource = 60
            let delegate = RedirectBlockingSessionDelegate()
            self.redirectDelegate = delegate
            self.session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
            self.ownsSession = true
        }
    }

    deinit {
        if ownsSession {
            session.finishTasksAndInvalidate()
        }
    }

    // MARK: - Endpoint Discovery & Validation

    static func resolveActiveEndpoint(from settings: AppSettings) -> ModelEndpointConfiguration? {
        if !settings.activeAgentProviderID.isEmpty,
           let match = settings.agentEndpoints.first(where: { $0.id == settings.activeAgentProviderID }) {
            return match
        }
        return settings.agentEndpoints.first
    }

    func probeLocalLoopbackServices() async -> [DiscoveredLocalModelService] {
        let localPresets = ModelEndpointPreset.builtInPresets.filter(\.isLocalLoopback)
        return await withTaskGroup(of: DiscoveredLocalModelService?.self) { group in
            for preset in localPresets {
                group.addTask {
                    guard let modelsURL = ModelEndpointPolicy.deriveModelsURL(from: preset.baseURL) else {
                        return nil
                    }
                    var request = URLRequest(url: modelsURL)
                    request.timeoutInterval = 1.0
                    guard let (data, http) = try? await self.performRequest(request, maxBytes: 4 * 1024 * 1024),
                          (200..<300).contains(http.statusCode) else {
                        return nil
                    }
                    let models = ModelEndpointPolicy.parseModelIdentifiers(from: data)
                    return DiscoveredLocalModelService(
                        presetID: preset.id,
                        displayName: preset.name,
                        baseURL: preset.baseURL,
                        models: models
                    )
                }
            }
            var discovered: [DiscoveredLocalModelService] = []
            for await item in group {
                if let item {
                    discovered.append(item)
                }
            }
            return discovered.sorted { $0.displayName < $1.displayName }
        }
    }

    func fetchModels(
        for configuration: ModelEndpointConfiguration,
        apiKeyOverride: String? = nil
    ) async throws -> [String] {
        guard let modelsURL = ModelEndpointPolicy.deriveModelsURL(
            from: configuration.baseURL,
            protocolKind: configuration.protocolKind
        ) else {
            throw ModelEndpointValidationError.invalidURL
        }
        var request = URLRequest(url: modelsURL)
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let key = resolvedAPIKey(for: configuration, override: apiKeyOverride)
        if !key.isEmpty {
            applyAuthHeaders(to: &request, protocolKind: configuration.protocolKind, apiKey: key)
        }

        let (data, http) = try await performRequest(request)
        guard (200..<300).contains(http.statusCode) else {
            let detail = ModelEndpointPolicy.extractErrorMessage(from: data) ?? ""
            throw ModelChatClientError.httpError(http.statusCode, detail)
        }
        return ModelEndpointPolicy.parseModelIdentifiers(from: data)
    }

    // MARK: - Unified Single-Turn Text/Vision Completion

    func completeText(
        systemPrompt: String,
        userPrompt: String,
        endpoint: ModelEndpointConfiguration,
        apiKeyOverride: String? = nil,
        imageData: Data? = nil
    ) async throws -> String {
        let modelID = endpoint.modelIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !modelID.isEmpty else {
            throw ModelChatClientError.missingModelIdentifier
        }
        let endpointURL: URL
        switch ModelEndpointPolicy.normalizeEndpoint(endpoint.baseURL, protocolKind: endpoint.protocolKind) {
        case let .success(url):
            endpointURL = url
        case let .failure(validationError):
            throw validationError
        }
        let apiKey = resolvedAPIKey(for: endpoint, override: apiKeyOverride)
        if !ModelEndpointPolicy.isLoopbackHost(endpointURL.host ?? "") && apiKey.isEmpty {
            throw ModelChatClientError.missingAPIKey(endpoint.name)
        }
        let imageBase64: String?
        if endpoint.supportsVision != false, let imageData, !imageData.isEmpty {
            imageBase64 = await Task.detached(priority: .userInitiated) {
                imageData.base64EncodedString()
            }.value
        } else {
            imageBase64 = nil
        }
        return try await singleTextCompletion(
            endpointURL: endpointURL,
            protocolKind: endpoint.protocolKind,
            modelID: modelID,
            apiKey: apiKey,
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            imageBase64: imageBase64
        )
    }

    // MARK: - Interactive Tool Loop for Action Surfaces

    @MainActor
    func runSurfaceTask(
        surface: AgentActionSurface,
        userPrompt: String,
        endpoint: ModelEndpointConfiguration,
        apiKeyOverride: String? = nil,
        sendImage: Bool,
        imageData: Data?
    ) async throws -> AgentSurfaceExecutionSummary {
        let modelID = endpoint.modelIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !modelID.isEmpty else {
            throw ModelChatClientError.missingModelIdentifier
        }
        let endpointURL: URL
        switch ModelEndpointPolicy.normalizeEndpoint(endpoint.baseURL, protocolKind: endpoint.protocolKind) {
        case let .success(url):
            endpointURL = url
        case let .failure(validationError):
            throw validationError
        }

        let apiKey = resolvedAPIKey(for: endpoint, override: apiKeyOverride)
        if !ModelEndpointPolicy.isLoopbackHost(endpointURL.host ?? "") && apiKey.isEmpty {
            throw ModelChatClientError.missingAPIKey(endpoint.name)
        }

        let sceneContext = surface.currentSceneContext()
        let includeImage = sendImage && (endpoint.supportsVision != false) && imageData != nil
        let toolDefs = surface.toolDefinitions
        let sceneSummaryJSON = encodeJSONString(sceneContext) ?? "{}"

        let imageBase64: String?
        if includeImage, let imageData {
            imageBase64 = await Task.detached(priority: .userInitiated) {
                imageData.base64EncodedString()
            }.value
            try Task.checkCancellation()
        } else {
            imageBase64 = nil
        }

        let systemPrompt = """
        \(surface.surfaceInstructions)

        Current Scene Context JSON:
        \(sceneSummaryJSON)
        """

        // Prefer native tool-calling unless explicitly disabled, with automatic JSON-plan fallback on HTTP 400/422
        // only when no canvas mutations have occurred yet.
        let mutationTracker = ToolMutationTracker()
        if endpoint.supportsTools != false && !toolDefs.isEmpty {
            do {
                return try await runWithNativeTools(
                    endpointURL: endpointURL,
                    protocolKind: endpoint.protocolKind,
                    modelID: modelID,
                    apiKey: apiKey,
                    systemPrompt: systemPrompt,
                    userPrompt: userPrompt,
                    toolDefinitions: toolDefs,
                    imageBase64: imageBase64,
                    surface: surface,
                    mutationTracker: mutationTracker
                )
            } catch let ModelChatClientError.httpError(code, detail) where code == 400 || code == 422 {
                if mutationTracker.didMutate {
                    throw ModelChatClientError.httpError(code, detail)
                }
                // Fall back cleanly to JSON-plan mode when an OpenAI-compatible gateway rejects `tools`.
            }
        }

        return try await runWithJSONPlanFallback(
            endpointURL: endpointURL,
            protocolKind: endpoint.protocolKind,
            modelID: modelID,
            apiKey: apiKey,
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            toolDefinitions: toolDefs,
            imageBase64: imageBase64,
            surface: surface
        )
    }

    // MARK: - Structured Line Translation for Screenshot Translation

    func translateTexts(
        _ texts: [String],
        sourceLanguage: String,
        targetLanguage: String,
        endpoint: ModelEndpointConfiguration,
        apiKeyOverride: String? = nil
    ) async throws -> [String] {
        guard !texts.isEmpty else { return [] }
        let modelID = endpoint.modelIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !modelID.isEmpty else {
            throw ModelChatClientError.missingModelIdentifier
        }
        let endpointURL: URL
        switch ModelEndpointPolicy.normalizeEndpoint(endpoint.baseURL, protocolKind: endpoint.protocolKind) {
        case let .success(url):
            endpointURL = url
        case let .failure(error):
            throw error
        }
        let apiKey = resolvedAPIKey(for: endpoint, override: apiKeyOverride)
        if !ModelEndpointPolicy.isLoopbackHost(endpointURL.host ?? "") && apiKey.isEmpty {
            throw ModelChatClientError.missingAPIKey(endpoint.name)
        }

        let batchSize = 25
        let system = "You are a precise UI/document translator. Translate each string in `items` into \(targetLanguage) while preserving exact array length and order. Return strict JSON object: {\"translations\": [\"...\"]}. Do not wrap in markdown fences."
        var allTranslations: [String] = []
        allTranslations.reserveCapacity(texts.count)

        var start = 0
        while start < texts.count {
            let end = min(start + batchSize, texts.count)
            let batch = Array(texts[start..<end])
            let inputPayload: [String: Any] = [
                "sourceLanguage": sourceLanguage,
                "targetLanguage": targetLanguage,
                "items": batch
            ]
            let inputJSON = String(data: try JSONSerialization.data(withJSONObject: inputPayload), encoding: .utf8) ?? "{}"
            let contentText = try await singleTextCompletion(
                endpointURL: endpointURL,
                protocolKind: endpoint.protocolKind,
                modelID: modelID,
                apiKey: apiKey,
                systemPrompt: system,
                userPrompt: inputJSON,
                imageBase64: nil
            )
            guard let parsed = parseJSONObject(from: contentText),
                  let translations = parsed["translations"] as? [String],
                  !translations.isEmpty else {
                throw ModelChatClientError.emptyTranslationResult
            }
            guard translations.count == batch.count else {
                throw ModelChatClientError.translationCountMismatch(batch.count, translations.count)
            }
            allTranslations.append(contentsOf: translations)
            start = end
        }
        return allTranslations
    }

    // MARK: - Native Tool-Calling Loop

    @MainActor
    private final class ToolMutationTracker {
        var didMutate = false
    }

    @MainActor
    private func runWithNativeTools(
        endpointURL: URL,
        protocolKind: ModelProtocolKind,
        modelID: String,
        apiKey: String,
        systemPrompt: String,
        userPrompt: String,
        toolDefinitions: [AgentToolDefinition],
        imageBase64: String?,
        surface: AgentActionSurface,
        mutationTracker: ToolMutationTracker
    ) async throws -> AgentSurfaceExecutionSummary {
        switch protocolKind {
        case .openAICompatible:
            return try await runOpenAINativeToolLoop(
                endpointURL: endpointURL,
                modelID: modelID,
                apiKey: apiKey,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                toolDefinitions: toolDefinitions,
                imageBase64: imageBase64,
                surface: surface,
                mutationTracker: mutationTracker
            )
        case .anthropicMessages:
            return try await runAnthropicNativeToolLoop(
                endpointURL: endpointURL,
                modelID: modelID,
                apiKey: apiKey,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                toolDefinitions: toolDefinitions,
                imageBase64: imageBase64,
                surface: surface,
                mutationTracker: mutationTracker
            )
        }
    }

    @MainActor
    private func runOpenAINativeToolLoop(
        endpointURL: URL,
        modelID: String,
        apiKey: String,
        systemPrompt: String,
        userPrompt: String,
        toolDefinitions: [AgentToolDefinition],
        imageBase64: String?,
        surface: AgentActionSurface,
        mutationTracker: ToolMutationTracker
    ) async throws -> AgentSurfaceExecutionSummary {
        var userContent: Any = userPrompt
        if let imageBase64 {
            userContent = [
                ["type": "text", "text": userPrompt],
                ["type": "image_url", "image_url": ["url": "data:image/png;base64,\(imageBase64)"]]
            ]
        }

        var messages: [[String: Any]] = [
            ["role": "system", "content": systemPrompt],
            ["role": "user", "content": userContent]
        ]

        let toolsJSON: [[String: Any]] = toolDefinitions.map { def in
            [
                "type": "function",
                "function": [
                    "name": def.name,
                    "description": def.summary,
                    "parameters": parseJSONDictionary(def.inputJSONSchema) ?? ["type": "object", "properties": [:]]
                ]
            ]
        }

        var appliedToolCount = 0
        var attemptedCalls = 0
        let maxTurns = 6
        let maxCalls = 24

        for _ in 0..<maxTurns {
            try Task.checkCancellation()
            var body: [String: Any] = [
                "model": modelID,
                "messages": messages,
                "tools": toolsJSON,
                "tool_choice": "auto"
            ]
            if ModelEndpointPolicy.supportsCustomTemperature(forModel: modelID) {
                body["temperature"] = 0.2
            }
            let json = try await postJSON(url: endpointURL, protocolKind: .openAICompatible, apiKey: apiKey, body: body)
            try Task.checkCancellation()
            guard let choices = json["choices"] as? [[String: Any]],
                  let first = choices.first,
                  let message = first["message"] as? [String: Any] else {
                throw ModelChatClientError.malformedResponse
            }

            let textReply = extractOpenAIMessageText(from: message)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard let toolCalls = message["tool_calls"] as? [[String: Any]], !toolCalls.isEmpty else {
                return AgentSurfaceExecutionSummary(
                    assistantMessage: textReply.isEmpty ? L("已完成画面标注处理。", "Completed screenshot updates.") : textReply,
                    appliedToolCount: appliedToolCount,
                    usedFallbackJSONPlan: false
                )
            }

            var assistantTurn = message
            if assistantTurn["role"] == nil {
                assistantTurn["role"] = "assistant"
            }
            messages.append(assistantTurn)

            for call in toolCalls {
                try Task.checkCancellation()
                let callID = (call["id"] as? String) ?? UUID().uuidString
                if attemptedCalls >= maxCalls {
                    messages.append([
                        "role": "tool",
                        "tool_call_id": callID,
                        "content": "Tool call limit (\(maxCalls)) reached."
                    ])
                    continue
                }
                attemptedCalls += 1
                let fn = call["function"] as? [String: Any]
                let toolName = (fn?["name"] as? String) ?? ""
                let argsJSON = encodeArgumentsJSON(fn?["arguments"])

                let output = try await surface.invoke(tool: toolName, argumentsJSON: argsJSON)
                if output.didMutate && !output.isError {
                    appliedToolCount += 1
                    mutationTracker.didMutate = true
                }
                messages.append([
                    "role": "tool",
                    "tool_call_id": callID,
                    "content": output.text
                ])
            }
            if attemptedCalls >= maxCalls {
                break
            }
        }

        return AgentSurfaceExecutionSummary(
            assistantMessage: L("已完成画面工具调用。", "Finished executing screenshot actions."),
            appliedToolCount: appliedToolCount,
            usedFallbackJSONPlan: false
        )
    }

    @MainActor
    private func runAnthropicNativeToolLoop(
        endpointURL: URL,
        modelID: String,
        apiKey: String,
        systemPrompt: String,
        userPrompt: String,
        toolDefinitions: [AgentToolDefinition],
        imageBase64: String?,
        surface: AgentActionSurface,
        mutationTracker: ToolMutationTracker
    ) async throws -> AgentSurfaceExecutionSummary {
        var userBlocks: [[String: Any]] = []
        if let imageBase64 {
            userBlocks.append([
                "type": "image",
                "source": [
                    "type": "base64",
                    "media_type": "image/png",
                    "data": imageBase64
                ]
            ])
        }
        userBlocks.append(["type": "text", "text": userPrompt])

        var messages: [[String: Any]] = [
            ["role": "user", "content": userBlocks]
        ]

        let toolsJSON: [[String: Any]] = toolDefinitions.map { def in
            [
                "name": def.name,
                "description": def.summary,
                "input_schema": parseJSONDictionary(def.inputJSONSchema) ?? ["type": "object", "properties": [:]]
            ]
        }

        var appliedToolCount = 0
        var attemptedCalls = 0
        let maxTurns = 6
        let maxCalls = 24

        for _ in 0..<maxTurns {
            try Task.checkCancellation()
            let body: [String: Any] = [
                "model": modelID,
                "max_tokens": 4096,
                "system": systemPrompt,
                "messages": messages,
                "tools": toolsJSON
            ]
            let json = try await postJSON(url: endpointURL, protocolKind: .anthropicMessages, apiKey: apiKey, body: body)
            try Task.checkCancellation()
            guard let contentBlocks = json["content"] as? [[String: Any]] else {
                throw ModelChatClientError.malformedResponse
            }

            messages.append(["role": "assistant", "content": contentBlocks])

            var textParts: [String] = []
            var toolUseBlocks: [[String: Any]] = []
            for block in contentBlocks {
                let blockType = block["type"] as? String
                if blockType == "text", let text = block["text"] as? String {
                    textParts.append(text)
                } else if blockType == "tool_use" {
                    toolUseBlocks.append(block)
                }
            }

            if toolUseBlocks.isEmpty {
                let reply = textParts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                return AgentSurfaceExecutionSummary(
                    assistantMessage: reply.isEmpty ? L("已完成画面标注处理。", "Completed screenshot updates.") : reply,
                    appliedToolCount: appliedToolCount,
                    usedFallbackJSONPlan: false
                )
            }

            var toolResults: [[String: Any]] = []
            for block in toolUseBlocks {
                try Task.checkCancellation()
                let toolUseID = (block["id"] as? String) ?? UUID().uuidString
                if attemptedCalls >= maxCalls {
                    toolResults.append([
                        "type": "tool_result",
                        "tool_use_id": toolUseID,
                        "content": "Tool call limit (\(maxCalls)) reached.",
                        "is_error": true
                    ])
                    continue
                }
                attemptedCalls += 1
                let name = (block["name"] as? String) ?? ""
                let inputObj = block["input"] as? [String: Any] ?? [:]
                let argsData = (try? JSONSerialization.data(withJSONObject: inputObj)) ?? Data("{}".utf8)
                let argsString = String(data: argsData, encoding: .utf8) ?? "{}"

                let output = try await surface.invoke(tool: name, argumentsJSON: argsString)
                if output.didMutate && !output.isError {
                    appliedToolCount += 1
                    mutationTracker.didMutate = true
                }
                toolResults.append([
                    "type": "tool_result",
                    "tool_use_id": toolUseID,
                    "content": output.text,
                    "is_error": output.isError
                ])
            }
            messages.append(["role": "user", "content": toolResults])
            if attemptedCalls >= maxCalls {
                break
            }
        }

        return AgentSurfaceExecutionSummary(
            assistantMessage: L("已完成画面工具调用。", "Finished executing screenshot actions."),
            appliedToolCount: appliedToolCount,
            usedFallbackJSONPlan: false
        )
    }

    // MARK: - JSON-Plan Fallback Loop

    @MainActor
    private func runWithJSONPlanFallback(
        endpointURL: URL,
        protocolKind: ModelProtocolKind,
        modelID: String,
        apiKey: String,
        systemPrompt: String,
        userPrompt: String,
        toolDefinitions: [AgentToolDefinition],
        imageBase64: String?,
        surface: AgentActionSurface
    ) async throws -> AgentSurfaceExecutionSummary {
        let toolCatalog = toolDefinitions.map { def in
            "- \(def.name): \(def.summary) schema=\(def.inputJSONSchema)"
        }.joined(separator: "\n")

        let fallbackSystem = """
        \(systemPrompt)

        Available tools:
        \(toolCatalog)

        Respond ONLY with strict JSON in this shape (no markdown fences):
        {"message": "short summary", "toolCalls": [{"name": "tool_name", "arguments": { ... }}]}
        """

        let rawText = try await singleTextCompletion(
            endpointURL: endpointURL,
            protocolKind: protocolKind,
            modelID: modelID,
            apiKey: apiKey,
            systemPrompt: fallbackSystem,
            userPrompt: userPrompt,
            imageBase64: imageBase64
        )

        guard let plan = parseJSONObject(from: rawText) else {
            return AgentSurfaceExecutionSummary(
                assistantMessage: rawText,
                appliedToolCount: 0,
                usedFallbackJSONPlan: true
            )
        }

        var applied = 0
        if let calls = plan["toolCalls"] as? [[String: Any]] {
            for call in calls.prefix(24) {
                try Task.checkCancellation()
                guard let name = call["name"] as? String, !name.isEmpty else { continue }
                let argsObj = call["arguments"] as? [String: Any] ?? [:]
                let argsData = (try? JSONSerialization.data(withJSONObject: argsObj)) ?? Data("{}".utf8)
                let argsJSON = String(data: argsData, encoding: .utf8) ?? "{}"
                let result = try await surface.invoke(tool: name, argumentsJSON: argsJSON)
                if result.didMutate && !result.isError {
                    applied += 1
                }
            }
        }
        let message = (plan["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return AgentSurfaceExecutionSummary(
            assistantMessage: (message?.isEmpty == false ? message! : L("已通过规划模式完成标注。", "Completed via JSON plan fallback.")),
            appliedToolCount: applied,
            usedFallbackJSONPlan: true
        )
    }

    // MARK: - HTTP Helpers

    private func singleTextCompletion(
        endpointURL: URL,
        protocolKind: ModelProtocolKind,
        modelID: String,
        apiKey: String,
        systemPrompt: String,
        userPrompt: String,
        imageBase64: String?
    ) async throws -> String {
        switch protocolKind {
        case .openAICompatible:
            var userContent: Any = userPrompt
            if let imageBase64 {
                userContent = [
                    ["type": "text", "text": userPrompt],
                    ["type": "image_url", "image_url": ["url": "data:image/png;base64,\(imageBase64)"]]
                ]
            }
            var body: [String: Any] = [
                "model": modelID,
                "messages": [
                    ["role": "system", "content": systemPrompt],
                    ["role": "user", "content": userContent]
                ]
            ]
            if ModelEndpointPolicy.supportsCustomTemperature(forModel: modelID) {
                body["temperature"] = 0.2
            }
            let json = try await postJSON(url: endpointURL, protocolKind: .openAICompatible, apiKey: apiKey, body: body)
            guard let choices = json["choices"] as? [[String: Any]],
                  let message = choices.first?["message"] as? [String: Any],
                  let text = extractOpenAIMessageText(from: message) else {
                throw ModelChatClientError.malformedResponse
            }
            return text

        case .anthropicMessages:
            var userBlocks: [[String: Any]] = []
            if let imageBase64 {
                userBlocks.append([
                    "type": "image",
                    "source": [
                        "type": "base64",
                        "media_type": "image/png",
                        "data": imageBase64
                    ]
                ])
            }
            userBlocks.append(["type": "text", "text": userPrompt])
            let body: [String: Any] = [
                "model": modelID,
                "max_tokens": 4096,
                "system": systemPrompt,
                "messages": [["role": "user", "content": userBlocks]]
            ]
            let json = try await postJSON(url: endpointURL, protocolKind: .anthropicMessages, apiKey: apiKey, body: body)
            guard let contentBlocks = json["content"] as? [[String: Any]] else {
                throw ModelChatClientError.malformedResponse
            }
            return contentBlocks.compactMap { block -> String? in
                guard (block["type"] as? String) == "text" else { return nil }
                return block["text"] as? String
            }.joined(separator: "\n")
        }
    }

    private func postJSON(
        url: URL,
        protocolKind: ModelProtocolKind,
        apiKey: String,
        body: [String: Any]
    ) async throws -> [String: Any] {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !apiKey.isEmpty {
            applyAuthHeaders(to: &request, protocolKind: protocolKind, apiKey: apiKey)
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, http) = try await performRequest(request)
        guard (200..<300).contains(http.statusCode) else {
            let detail = ModelEndpointPolicy.extractErrorMessage(from: data) ?? ""
            throw ModelChatClientError.httpError(http.statusCode, detail)
        }
        guard let jsonObject = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ModelChatClientError.malformedResponse
        }
        return jsonObject
    }

    private func applyAuthHeaders(
        to request: inout URLRequest,
        protocolKind: ModelProtocolKind,
        apiKey: String
    ) {
        switch protocolKind {
        case .openAICompatible:
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        case .anthropicMessages:
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        }
    }

    private func resolvedAPIKey(for configuration: ModelEndpointConfiguration, override: String?) -> String {
        if let override {
            let trimmed = override.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        let account = ModelEndpointPolicy.credentialKey(for: configuration)
        return AgentKeychainStore.loadAPIKey(account: account) ?? ""
    }

    private func encodeJSONString<T: Encodable>(_ value: T) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func parseJSONDictionary(_ text: String) -> [String: Any]? {
        guard let data = text.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private func performRequest(_ request: URLRequest, maxBytes: Int = maxResponseBytes) async throws -> (Data, HTTPURLResponse) {
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ModelChatClientError.malformedResponse
        }
        if http.expectedContentLength > Int64(maxBytes) {
            throw ModelChatClientError.responseTooLarge
        }
        var data = Data()
        if http.expectedContentLength > 0 {
            data.reserveCapacity(min(Int(http.expectedContentLength), maxBytes))
        }
        for try await byte in bytes {
            if data.count >= maxBytes {
                throw ModelChatClientError.responseTooLarge
            }
            data.append(byte)
        }
        return (data, http)
    }

    private func extractOpenAIMessageText(from message: [String: Any]) -> String? {
        if let text = message["content"] as? String {
            return text
        }
        if let parts = message["content"] as? [[String: Any]] {
            let chunks = parts.compactMap { part -> String? in
                if let text = part["text"] as? String, !text.isEmpty {
                    return text
                }
                if let textObj = part["text"] as? [String: Any],
                   let value = textObj["value"] as? String,
                   !value.isEmpty {
                    return value
                }
                return nil
            }
            if !chunks.isEmpty {
                return chunks.joined(separator: "\n")
            }
        }
        return nil
    }

    private func encodeArgumentsJSON(_ rawArguments: Any?) -> String {
        if let str = rawArguments as? String {
            return str
        }
        if let dict = rawArguments as? [String: Any],
           let data = try? JSONSerialization.data(withJSONObject: dict),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return "{}"
    }

    private func parseJSONObject(from raw: String) -> [String: Any]? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let direct = parseJSONDictionary(trimmed) {
            return direct
        }

        // Strip markdown fences if present (e.g. ```json ... ```).
        if let fenceStart = trimmed.range(of: "```") {
            let afterOpening = trimmed[fenceStart.upperBound...]
            let contentStart = afterOpening.firstIndex(of: "\n").map { afterOpening.index(after: $0) } ?? afterOpening.startIndex
            if let fenceEnd = trimmed[contentStart...].range(of: "```") {
                let inner = String(trimmed[contentStart..<fenceEnd.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                if let parsed = parseJSONDictionary(inner) {
                    return parsed
                }
            }
        }

        // Scan balanced top-level `{ ... }` objects, respecting JSON strings and escapes.
        var depth = 0
        var inString = false
        var escaped = false
        var objectStart: String.Index?

        var idx = trimmed.startIndex
        while idx < trimmed.endIndex {
            let ch = trimmed[idx]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
            } else {
                if ch == "\"" {
                    inString = true
                } else if ch == "{" {
                    if depth == 0 {
                        objectStart = idx
                    }
                    depth += 1
                } else if ch == "}" && depth > 0 {
                    depth -= 1
                    if depth == 0, let start = objectStart {
                        let candidate = String(trimmed[start...idx])
                        if let parsed = parseJSONDictionary(candidate) {
                            return parsed
                        }
                        objectStart = nil
                    }
                }
            }
            idx = trimmed.index(after: idx)
        }
        return nil
    }
}
