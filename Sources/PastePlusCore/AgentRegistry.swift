import Foundation

/// Agent 能力位掩码，用于描述桌面端 AI 应用或 CLI Agent 支持的交互与集成方式。
public struct AgentCapabilities: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let acceptsImagePaste = AgentCapabilities(rawValue: 1 << 0)
    public static let acceptsTextPaste = AgentCapabilities(rawValue: 1 << 1)
    public static let acceptsCLIPathReference = AgentCapabilities(rawValue: 1 << 2)
    public static let supportsHeadlessExecution = AgentCapabilities(rawValue: 1 << 3)
    public static let supportsMCPClient = AgentCapabilities(rawValue: 1 << 4)
}

/// 将本地文件路径格式化为目标 Agent 可直接识别的引用文本格式。
public enum AgentPathReferenceStyle: String, Codable, CaseIterable, Sendable {
    case atPrefix
    case plainQuotedPath
    case markdownImage

    public func format(path: String) -> String {
        switch self {
        case .atPrefix:
            if path.contains(where: \.isWhitespace) {
                return "@\"\(path)\" "
            }
            return "@\(path) "
        case .plainQuotedPath:
            if path.contains(where: \.isWhitespace) {
                return "\"\(path)\""
            }
            return path
        case .markdownImage:
            return "![image](\(path))"
        }
    }
}

/// 单个 AI Agent（桌面端应用或命令行工具）的注册描述信息。
public struct AgentDescriptor: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var displayName: String
    public var macosBundleIdentifiers: [String]
    public var macosAppNames: [String]
    public var windowsExecutableHints: [String]
    public var cliCommandNames: [String]
    public var capabilities: AgentCapabilities
    public var pathReferenceStyle: AgentPathReferenceStyle
    public var isBuiltIn: Bool
    public var isEnabled: Bool

    public init(
        id: String,
        displayName: String,
        macosBundleIdentifiers: [String] = [],
        macosAppNames: [String] = [],
        windowsExecutableHints: [String] = [],
        cliCommandNames: [String] = [],
        capabilities: AgentCapabilities = [],
        pathReferenceStyle: AgentPathReferenceStyle = .plainQuotedPath,
        isBuiltIn: Bool = false,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.displayName = displayName
        self.macosBundleIdentifiers = macosBundleIdentifiers
        self.macosAppNames = macosAppNames
        self.windowsExecutableHints = windowsExecutableHints
        self.cliCommandNames = cliCommandNames
        self.capabilities = capabilities
        self.pathReferenceStyle = pathReferenceStyle
        self.isBuiltIn = isBuiltIn
        self.isEnabled = isEnabled
    }
}

/// 内置及自定义 Agent 注册表。
public enum AgentRegistry {
    public static let builtInDescriptors: [AgentDescriptor] = [
        // Desktop apps
        AgentDescriptor(
            id: "claude-desktop",
            displayName: "Claude",
            macosBundleIdentifiers: ["com.anthropic.claudefordesktop"],
            macosAppNames: ["Claude.app"],
            windowsExecutableHints: ["Claude.exe"],
            capabilities: [.acceptsImagePaste, .acceptsTextPaste],
            pathReferenceStyle: .plainQuotedPath,
            isBuiltIn: true,
            isEnabled: true
        ),
        AgentDescriptor(
            id: "chatgpt-desktop",
            displayName: "ChatGPT",
            macosBundleIdentifiers: ["com.openai.chat", "com.openai.codex"],
            macosAppNames: ["ChatGPT.app"],
            windowsExecutableHints: ["ChatGPT.exe"],
            capabilities: [.acceptsImagePaste, .acceptsTextPaste],
            pathReferenceStyle: .plainQuotedPath,
            isBuiltIn: true,
            isEnabled: true
        ),
        AgentDescriptor(
            id: "antigravity-desktop",
            displayName: "Antigravity",
            macosBundleIdentifiers: ["com.google.antigravity"],
            macosAppNames: ["Antigravity.app"],
            windowsExecutableHints: ["Antigravity.exe"],
            capabilities: [.acceptsImagePaste, .acceptsTextPaste],
            pathReferenceStyle: .plainQuotedPath,
            isBuiltIn: true,
            isEnabled: true
        ),
        AgentDescriptor(
            id: "cursor-desktop",
            displayName: "Cursor",
            macosBundleIdentifiers: ["com.todesktop.230313mzl4w4u92"],
            macosAppNames: ["Cursor.app"],
            windowsExecutableHints: ["Cursor.exe"],
            capabilities: [.acceptsImagePaste, .acceptsTextPaste],
            pathReferenceStyle: .plainQuotedPath,
            isBuiltIn: true,
            isEnabled: true
        ),
        AgentDescriptor(
            id: "windsurf-desktop",
            displayName: "Windsurf",
            macosBundleIdentifiers: ["com.exafunction.windsurf"],
            macosAppNames: ["Windsurf.app"],
            windowsExecutableHints: ["Windsurf.exe"],
            capabilities: [.acceptsImagePaste, .acceptsTextPaste],
            pathReferenceStyle: .plainQuotedPath,
            isBuiltIn: true,
            isEnabled: true
        ),
        AgentDescriptor(
            id: "cherry-studio",
            displayName: "Cherry Studio",
            macosBundleIdentifiers: ["com.kangfenmao.CherryStudio"],
            macosAppNames: ["Cherry Studio.app"],
            windowsExecutableHints: ["Cherry Studio.exe"],
            capabilities: [.acceptsImagePaste, .acceptsTextPaste],
            pathReferenceStyle: .plainQuotedPath,
            isBuiltIn: true,
            isEnabled: true
        ),
        AgentDescriptor(
            id: "doubao-desktop",
            displayName: "豆包 / Doubao",
            macosBundleIdentifiers: ["com.bytedance.doubao.desktop", "com.larus.nova.desktop"],
            macosAppNames: ["Doubao.app", "豆包.app"],
            windowsExecutableHints: ["Doubao.exe"],
            capabilities: [.acceptsImagePaste, .acceptsTextPaste],
            pathReferenceStyle: .plainQuotedPath,
            isBuiltIn: true,
            isEnabled: true
        ),
        // CLI agents
        AgentDescriptor(
            id: "claude-code-cli",
            displayName: "Claude Code",
            cliCommandNames: ["claude"],
            capabilities: [.acceptsCLIPathReference, .supportsHeadlessExecution, .supportsMCPClient],
            pathReferenceStyle: .atPrefix,
            isBuiltIn: true,
            isEnabled: true
        ),
        AgentDescriptor(
            id: "codex-cli",
            displayName: "Codex CLI",
            cliCommandNames: ["codex"],
            capabilities: [.acceptsCLIPathReference, .supportsHeadlessExecution, .supportsMCPClient],
            pathReferenceStyle: .atPrefix,
            isBuiltIn: true,
            isEnabled: true
        ),
        AgentDescriptor(
            id: "antigravity-cli",
            displayName: "Antigravity CLI",
            cliCommandNames: ["agy"],
            capabilities: [.acceptsCLIPathReference, .supportsHeadlessExecution, .supportsMCPClient],
            pathReferenceStyle: .atPrefix,
            isBuiltIn: true,
            isEnabled: true
        ),
        AgentDescriptor(
            id: "gemini-cli",
            displayName: "Gemini CLI",
            cliCommandNames: ["gemini"],
            capabilities: [.acceptsCLIPathReference, .supportsHeadlessExecution, .supportsMCPClient],
            pathReferenceStyle: .atPrefix,
            isBuiltIn: true,
            isEnabled: true
        ),
        AgentDescriptor(
            id: "opencode-cli",
            displayName: "OpenCode",
            cliCommandNames: ["opencode"],
            capabilities: [.acceptsCLIPathReference, .supportsHeadlessExecution, .supportsMCPClient],
            pathReferenceStyle: .atPrefix,
            isBuiltIn: true,
            isEnabled: true
        ),
        AgentDescriptor(
            id: "qwen-cli",
            displayName: "Qwen Code",
            cliCommandNames: ["qwen"],
            capabilities: [.acceptsCLIPathReference, .supportsHeadlessExecution, .supportsMCPClient],
            pathReferenceStyle: .atPrefix,
            isBuiltIn: true,
            isEnabled: true
        ),
        AgentDescriptor(
            id: "kimi-cli",
            displayName: "Kimi CLI",
            cliCommandNames: ["kimi"],
            capabilities: [.acceptsCLIPathReference, .supportsHeadlessExecution, .supportsMCPClient],
            pathReferenceStyle: .atPrefix,
            isBuiltIn: true,
            isEnabled: true
        ),
    ]

    /// 合并内置注册表与已启用的自定义 Agent 描述（按 `id` 去重，已启用的自定义项可覆盖同 `id` 内置项）。
    public static func mergedDescriptors(custom: [AgentDescriptor]) -> [AgentDescriptor] {
        var result: [AgentDescriptor] = []
        var indexByID: [String: Int] = [:]

        for descriptor in builtInDescriptors {
            guard !descriptor.id.isEmpty, indexByID[descriptor.id] == nil else { continue }
            indexByID[descriptor.id] = result.count
            result.append(descriptor)
        }

        for descriptor in custom where descriptor.isEnabled && !descriptor.id.isEmpty {
            if let existingIndex = indexByID[descriptor.id] {
                result[existingIndex] = descriptor
            } else {
                indexByID[descriptor.id] = result.count
                result.append(descriptor)
            }
        }

        return result
    }

    /// 按 `id` 查询合并后的 Agent 描述。
    public static func descriptor(id: String, custom: [AgentDescriptor] = []) -> AgentDescriptor? {
        mergedDescriptors(custom: custom).first { $0.id == id }
    }
}
