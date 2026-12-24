import Foundation

/// 大模型接口协议类型。
public enum ModelProtocolKind: String, Codable, CaseIterable, Sendable {
    case openAICompatible
    case anthropicMessages
}

/// 常见本地或云端模型服务预设。
public struct ModelEndpointPreset: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var baseURL: String
    public var protocolKind: ModelProtocolKind
    public var defaultModel: String
    public var isLocalLoopback: Bool

    public init(
        id: String,
        name: String,
        baseURL: String,
        protocolKind: ModelProtocolKind = .openAICompatible,
        defaultModel: String = "",
        isLocalLoopback: Bool = false
    ) {
        self.id = id
        self.name = name
        self.baseURL = baseURL
        self.protocolKind = protocolKind
        self.defaultModel = defaultModel
        self.isLocalLoopback = isLocalLoopback
    }

    public static let builtInPresets: [ModelEndpointPreset] = [
        ModelEndpointPreset(
            id: "ollama",
            name: "Ollama",
            baseURL: "http://127.0.0.1:11434/v1",
            protocolKind: .openAICompatible,
            defaultModel: "",
            isLocalLoopback: true
        ),
        ModelEndpointPreset(
            id: "lm-studio",
            name: "LM Studio",
            baseURL: "http://127.0.0.1:1234/v1",
            protocolKind: .openAICompatible,
            defaultModel: "",
            isLocalLoopback: true
        ),
        ModelEndpointPreset(
            id: "openai",
            name: "OpenAI",
            baseURL: "https://api.openai.com/v1",
            protocolKind: .openAICompatible,
            defaultModel: "gpt-6-luna",
            isLocalLoopback: false
        ),
        ModelEndpointPreset(
            id: "anthropic",
            name: "Anthropic",
            baseURL: "https://api.anthropic.com/v1",
            protocolKind: .anthropicMessages,
            defaultModel: "claude-sonnet-5-5",
            isLocalLoopback: false
        ),
        ModelEndpointPreset(
            id: "deepseek",
            name: "DeepSeek",
            baseURL: "https://api.deepseek.com/v1",
            protocolKind: .openAICompatible,
            defaultModel: "deepseek-chat",
            isLocalLoopback: false
        ),
        ModelEndpointPreset(
            id: "openrouter",
            name: "OpenRouter",
            baseURL: "https://openrouter.ai/api/v1",
            protocolKind: .openAICompatible,
            defaultModel: "openai/gpt-6-luna",
            isLocalLoopback: false
        ),
        ModelEndpointPreset(
            id: "aimlapi",
            name: "AI/ML API",
            baseURL: "https://api.aimlapi.com/v1",
            protocolKind: .openAICompatible,
            defaultModel: "openai/gpt-6-luna",
            isLocalLoopback: false
        ),
        ModelEndpointPreset(
            id: "siliconflow",
            name: "SiliconFlow",
            baseURL: "https://api.siliconflow.cn/v1",
            protocolKind: .openAICompatible,
            defaultModel: "Qwen/Qwen2.5-VL-72B-Instruct",
            isLocalLoopback: false
        ),
        ModelEndpointPreset(
            id: "zhipu-glm",
            name: "Zhipu GLM",
            baseURL: "https://open.bigmodel.cn/api/paas/v4",
            protocolKind: .openAICompatible,
            defaultModel: "glm-4v-flash",
            isLocalLoopback: false
        ),
    ]
}

/// 用户保存的单个模型服务配置。
public struct ModelEndpointConfiguration: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var baseURL: String
    public var modelIdentifier: String
    public var protocolKind: ModelProtocolKind
    public var supportsTools: Bool?
    public var supportsVision: Bool?

    public init(
        id: String,
        name: String,
        baseURL: String,
        modelIdentifier: String,
        protocolKind: ModelProtocolKind = .openAICompatible,
        supportsTools: Bool? = nil,
        supportsVision: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.baseURL = baseURL
        self.modelIdentifier = modelIdentifier
        self.protocolKind = protocolKind
        self.supportsTools = supportsTools
        self.supportsVision = supportsVision
    }
}

/// 模型接口地址校验错误。
public enum ModelEndpointValidationError: Error, Equatable, LocalizedError, Sendable {
    case empty
    case invalidURL
    case embeddedCredentials
    case insecureScheme

    public var errorDescription: String? {
        switch self {
        case .empty:
            return L("请填写模型 API 地址。", "Enter a model API endpoint URL.")
        case .invalidURL:
            return L("请输入有效的服务地址（例如 https://api.openai.com/v1）。", "Enter a valid API endpoint URL (for example, https://api.openai.com/v1).")
        case .embeddedCredentials:
            return L("模型地址不能包含用户名或密码。", "Endpoint URL cannot include a username or password.")
        case .insecureScheme:
            return L("模型地址必须使用 HTTPS（本机地址 localhost / 127.0.0.1 除外）。", "Endpoint URL must use HTTPS (except local loopback addresses).")
        }
    }
}

/// 模型服务地址规范化、模型列表推导与错误报文提取（纯逻辑，跨平台可测）。
public enum ModelEndpointPolicy {
    /// 校验并规范化模型请求地址；远程强制 HTTPS，本机回环地址允许 HTTP。
    public static func normalizeEndpoint(
        _ raw: String,
        protocolKind: ModelProtocolKind = .openAICompatible
    ) -> Result<URL, ModelEndpointValidationError> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failure(.empty)
        }

        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let host = components.host,
              !host.isEmpty else {
            return .failure(.invalidURL)
        }

        if components.user != nil || components.password != nil {
            return .failure(.embeddedCredentials)
        }

        let isHttps = scheme == "https"
        let isLocalHttp = scheme == "http" && isLoopbackHost(host)
        guard isHttps || isLocalHttp else {
            return .failure(.insecureScheme)
        }

        if components.query == nil || components.query?.isEmpty == true {
            components.path = normalizePath(components.path, protocolKind: protocolKind)
        }

        guard let url = components.url else {
            return .failure(.invalidURL)
        }
        return .success(url)
    }

    /// 用于凭据存储索引的稳定服务键（按主机与端口区分）。
    public static func credentialKey(for endpointURL: URL) -> String {
        guard let components = URLComponents(url: endpointURL, resolvingAgainstBaseURL: false),
              let host = components.host, !host.isEmpty else {
            return ""
        }
        let formattedHost = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        if let port = components.port {
            return "\(formattedHost):\(port)"
        }
        return formattedHost
    }

    /// 根据模型配置生成凭据存储键（优先绑定配置 ID，再回退到规范化主机键）。
    public static func credentialKey(for configuration: ModelEndpointConfiguration) -> String {
        let trimmedID = configuration.id.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedID.isEmpty {
            return "endpoint.\(trimmedID)"
        }
        if case let .success(url) = normalizeEndpoint(configuration.baseURL, protocolKind: configuration.protocolKind) {
            return credentialKey(for: url)
        }
        return configuration.baseURL
    }

    /// 根据原始模型端点字符串推导模型列表地址（/models）。
    public static func deriveModelsURL(
        from rawEndpoint: String,
        protocolKind: ModelProtocolKind = .openAICompatible
    ) -> URL? {
        guard case let .success(normalized) = normalizeEndpoint(rawEndpoint, protocolKind: protocolKind) else {
            return nil
        }
        return deriveModelsURL(from: normalized)
    }

    /// 根据规范化后的对话接口地址推导模型列表地址（/models）。
    public static func deriveModelsURL(from chatEndpoint: URL) -> URL? {
        guard var components = URLComponents(url: chatEndpoint, resolvingAgainstBaseURL: false),
              let host = components.host, !host.isEmpty else {
            return nil
        }

        components.query = nil
        components.fragment = nil

        let trimmed = trimTrailingSlashes(components.path)
        let lower = trimmed.lowercased()
        if lower.hasSuffix("/chat/completions") {
            let prefix = String(trimmed.dropLast("/chat/completions".count))
            components.path = prefix + "/models"
        } else if lower.hasSuffix("/messages") {
            let prefix = String(trimmed.dropLast("/messages".count))
            components.path = prefix + "/models"
        } else if lower.hasSuffix("/models") {
            components.path = trimmed
        } else if trimmed.isEmpty {
            components.path = "/v1/models"
        } else {
            components.path = trimmed + "/models"
        }

        return components.url
    }

    /// 解析 OpenAI 兼容或 Ollama /models 响应中的可用模型 ID 列表（去重并排序）。
    public static func parseModelIdentifiers(from data: Data) -> [String] {
        guard !data.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }

        let rawList = (json["data"] as? [Any]) ?? (json["models"] as? [Any]) ?? []
        guard !rawList.isEmpty else { return [] }

        var seen = Set<String>()
        var ids: [String] = []
        for item in rawList {
            let rawID: String?
            if let str = item as? String {
                rawID = str
            } else if let obj = item as? [String: Any] {
                rawID = (obj["id"] as? String) ?? (obj["name"] as? String)
            } else {
                rawID = nil
            }
            guard let id = rawID?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else {
                continue
            }
            let key = id.lowercased()
            if seen.insert(key).inserted {
                ids.append(id)
            }
        }

        return ids.stableSorted { lhs, rhs in
            let order = lhs.caseInsensitiveCompare(rhs)
            if order != .orderedSame {
                return order == .orderedAscending
            }
            return lhs < rhs
        }
    }

    /// 从模型接口错误响应体中提取可读错误信息；解析失败返回 nil。
    public static func extractErrorMessage(from data: Data) -> String? {
        guard !data.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let rawMessage = ((json["error"] as? [String: Any])?["message"] as? String)
            ?? (json["message"] as? String)
            ?? (json["detail"] as? String)
        guard let rawMessage else { return nil }

        let compact = rawMessage
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !compact.isEmpty else { return nil }

        if compact.count > 240 {
            return String(compact.prefix(240)) + "…"
        }
        return compact
    }

    public static func isLoopbackHost(_ rawHost: String) -> Bool {
        let host = rawHost
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            .lowercased()
        return host == "localhost" || host == "127.0.0.1" || host == "::1"
    }

    /// OpenAI 新一代推理/默认推理模型（如 o1/o3/o4、gpt-5/gpt-6）在 Chat Completions 中拒绝非默认 `temperature`。
    public static func supportsCustomTemperature(forModel rawModelID: String) -> Bool {
        !isOpenAIReasoningOrNextGenModel(rawModelID)
    }

    /// OpenAI 新一代模型在 Chat Completions 中使用 `max_completion_tokens` 替代旧参数 `max_tokens`。
    public static func usesMaxCompletionTokens(forModel rawModelID: String) -> Bool {
        isOpenAIReasoningOrNextGenModel(rawModelID)
    }

    private static func isOpenAIReasoningOrNextGenModel(_ rawModelID: String) -> Bool {
        let trimmed = rawModelID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return false }
        let normalized: String
        if let slash = trimmed.lastIndex(of: "/") {
            normalized = String(trimmed[trimmed.index(after: slash)...])
        } else {
            normalized = trimmed
        }
        let prefixes = ["o1", "o3", "o4", "gpt-5", "gpt-6", "gpt-7"]
        for prefix in prefixes where normalized.hasPrefix(prefix) {
            if normalized.count == prefix.count {
                return true
            }
            let next = normalized[normalized.index(normalized.startIndex, offsetBy: prefix.count)]
            if next == "-" || next == "." || next == "_" || next == ":" {
                return true
            }
        }
        return false
    }

    private static func normalizePath(_ path: String, protocolKind: ModelProtocolKind) -> String {
        let trimmed = trimTrailingSlashes(path)
        let suffix: String
        switch protocolKind {
        case .openAICompatible:
            suffix = "/chat/completions"
        case .anthropicMessages:
            suffix = "/messages"
        }

        if trimmed.isEmpty {
            return "/v1" + suffix
        }

        if trimmed.lowercased().hasSuffix(suffix) {
            return trimmed
        }

        let lastSegment: String
        if let lastSlash = trimmed.lastIndex(of: "/") {
            lastSegment = String(trimmed[trimmed.index(after: lastSlash)...])
        } else {
            lastSegment = trimmed
        }
        if isVersionSegment(lastSegment) {
            return trimmed + suffix
        }

        return path
    }

    private static func trimTrailingSlashes(_ path: String) -> String {
        var result = path
        while result.hasSuffix("/") {
            result.removeLast()
        }
        return result
    }

    private static func isVersionSegment(_ segment: String) -> Bool {
        guard segment.count >= 2, let first = segment.first, first == "v" || first == "V" else {
            return false
        }
        return segment.dropFirst().allSatisfy { $0 >= "0" && $0 <= "9" }
    }
}
