import Foundation

/// 工具返回给大模型的多模态图片载荷（PNG 或 JPEG Base64）。
public struct AgentToolImagePayload: Codable, Equatable, Sendable {
    public var base64Data: String
    public var mimeType: String

    public init(base64Data: String, mimeType: String) {
        self.base64Data = base64Data
        self.mimeType = mimeType
    }

    public init(base64PNG: String) {
        self.base64Data = base64PNG
        self.mimeType = "image/png"
    }

    public init(base64JPEG: String) {
        self.base64Data = base64JPEG
        self.mimeType = "image/jpeg"
    }

    public var base64PNG: String? {
        mimeType == "image/png" ? base64Data : nil
    }

    public var base64JPEG: String? {
        mimeType == "image/jpeg" ? base64Data : nil
    }
}

/// 暴露给内置 Agent 循环的工具定义。
public struct AgentToolDefinition: Codable, Equatable, Sendable {
    public var name: String
    public var summary: String
    public var inputJSONSchema: String
    public var isReadOnly: Bool

    public init(
        name: String,
        summary: String,
        inputJSONSchema: String,
        isReadOnly: Bool
    ) {
        self.name = name
        self.summary = summary
        self.inputJSONSchema = inputJSONSchema
        self.isReadOnly = isReadOnly
    }
}

/// 工具执行结果。
public struct AgentToolOutput: Codable, Equatable, Sendable {
    public var text: String
    public var isError: Bool
    public var image: AgentToolImagePayload?
    public var didMutate: Bool

    public init(
        text: String,
        isError: Bool = false,
        image: AgentToolImagePayload? = nil,
        didMutate: Bool = false
    ) {
        self.text = text
        self.isError = isError
        self.image = image
        self.didMutate = didMutate
    }
}

/// 当前操作界面的 OCR / 可读文本节点，坐标格式为 `[x, y, width, height]`。
public struct AgentSceneTextItem: Codable, Equatable, Sendable {
    public var id: String
    public var text: String
    public var rect: [Double]

    public init(id: String, text: String, rect: [Double]) {
        self.id = id
        self.text = text
        self.rect = rect
    }
}

/// 当前操作界面的已有标注元素，坐标格式为 `[x, y, width, height]`。
public struct AgentSceneAnnotationItem: Codable, Equatable, Sendable {
    public var id: String
    public var kind: String
    public var rect: [Double]
    public var text: String?

    public init(id: String, kind: String, rect: [Double], text: String? = nil) {
        self.id = id
        self.kind = kind
        self.rect = rect
        self.text = text
    }
}

/// 当前操作界面的场景快照上下文，供 Agent 在执行工具前理解视图状态。
public struct AgentSceneContext: Codable, Equatable, Sendable {
    public var surfaceID: String
    public var imageSize: [Double]
    public var textItems: [AgentSceneTextItem]
    public var annotations: [AgentSceneAnnotationItem]

    public init(
        surfaceID: String,
        imageSize: [Double],
        textItems: [AgentSceneTextItem] = [],
        annotations: [AgentSceneAnnotationItem] = []
    ) {
        self.surfaceID = surfaceID
        self.imageSize = imageSize
        self.textItems = textItems
        self.annotations = annotations
    }
}

/// 可被内置 Agent 驱动的 UI 动作表面协议。
@MainActor
public protocol AgentActionSurface: AnyObject, Sendable {
    var surfaceID: String { get }
    var surfaceInstructions: String { get }
    var toolDefinitions: [AgentToolDefinition] { get }

    func currentSceneContext() -> AgentSceneContext
    func invoke(tool: String, argumentsJSON: String) async throws -> AgentToolOutput
}
