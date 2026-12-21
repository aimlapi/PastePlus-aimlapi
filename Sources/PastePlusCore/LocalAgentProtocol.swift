import Foundation

/// 统一编码本机 CLI Agent 与直连 HTTP 模型端点的提供方标识，
/// 向后兼容现有 `AppSettings.activeAgentProviderID` 与 `screenshotTranslationProviderID` 字符串字段。
public enum LocalAgentProviderID {
    public static let cliPrefix = "cli:"

    public static func cliID(for agentID: String) -> String {
        "\(cliPrefix)\(agentID)"
    }

    public static func parseCLIID(from providerID: String) -> String? {
        guard providerID.hasPrefix(cliPrefix) else { return nil }
        let suffix = String(providerID.dropFirst(cliPrefix.count))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return suffix.isEmpty ? nil : suffix
    }

    public static func isCLI(_ providerID: String) -> Bool {
        parseCLIID(from: providerID) != nil
    }
}

public enum LocalAgentStreamFormat: String, Equatable, Sendable {
    case claudeStreamJSON
    case codexJSONL
    case agyStreamJSON
    case opencodeJSON
    case plainText
}

public enum LocalAgentStreamEvent: Equatable, Sendable {
    case status(String)
    case textDelta(String)
    case textSnapshot(String)
    case finalText(String)
    case error(String)
    /// CLI 已明确结束本轮（Claude/Antigravity `result`、Codex `turn.completed`），
    /// 运行时据此立即返回，不再等待可能滞留的进程退出。
    case completed

    /// 是否标志着本机 CLI 已完成启动/初始化，进入模型思考或流式输出阶段。
    /// 排除 `finalText` / `error` / `completed`，避免把无中间事件、仅在末尾一次性输出的 CLI 误拆为「99% 调用 / 0% 思考」。
    public var marksModelPhaseStart: Bool {
        switch self {
        case .status, .textDelta, .textSnapshot:
            return true
        case .finalText, .error, .completed:
            return false
        }
    }
}

/// 单次 AI 或翻译调用的耗时统计（单位：秒）。
/// - `totalSeconds`：完整调用总耗时。
/// - `invocationSeconds`：本机 CLI 启动与调用准备耗时（收到首条模型阶段事件之前）；HTTP 端点或系统翻译为 `nil`。
/// - `thinkingSeconds`：模型思考与生成耗时（收到首条模型阶段事件至完成）；HTTP 端点或系统翻译为 `nil`。
public struct LocalAgentTiming: Equatable, Sendable {
    public let totalSeconds: Double
    public let invocationSeconds: Double?
    public let thinkingSeconds: Double?
    /// 调用模型前的逐行文字识别耗时（截图 AI 助手、全文翻译、表格复制）。已计入 `totalSeconds`。
    public let recognitionSeconds: Double?

    /// 识别耗时低于这个值时不单独列出，避免「识别 0.2s」之类的噪音。
    public static let recognitionDisplayThreshold: Double = 0.5
    /// 识别超过这个秒数仍未完成时，提示用户首次使用需要准备识别模型。
    public static let recognitionSlowHintDelay: Double = 3

    public init(
        totalSeconds: Double,
        invocationSeconds: Double? = nil,
        thinkingSeconds: Double? = nil,
        recognitionSeconds: Double? = nil
    ) {
        let clampedTotal = max(0, totalSeconds)
        self.totalSeconds = clampedTotal
        let clampedRecognition = recognitionSeconds.map { min(max(0, $0), clampedTotal) }
        self.recognitionSeconds = clampedRecognition
        let callTotal = max(0, clampedTotal - (clampedRecognition ?? 0))
        if let inv = invocationSeconds, let think = thinkingSeconds, inv >= 0, think >= 0 {
            let clampedInv = min(inv, callTotal)
            self.invocationSeconds = clampedInv
            self.thinkingSeconds = max(0, callTotal - clampedInv)
        } else {
            self.invocationSeconds = nil
            self.thinkingSeconds = nil
        }
    }

    /// 把调用前的文字识别耗时并入总用时，保留原有的「调用 / 思考」拆分。
    public func addingRecognition(_ seconds: Double?) -> LocalAgentTiming {
        guard let seconds, seconds > 0 else { return self }
        return LocalAgentTiming(
            totalSeconds: totalSeconds + seconds,
            invocationSeconds: invocationSeconds,
            thinkingSeconds: thinkingSeconds,
            recognitionSeconds: (recognitionSeconds ?? 0) + seconds
        )
    }

    public static func formatSeconds(_ seconds: Double) -> String {
        let clamped = max(0, seconds)
        if clamped < 0.05 {
            return "<0.1s"
        }
        return String(format: "%.1fs", clamped)
    }

    /// 是否有有意义的「调用 / 思考」分段（均 ≥ 0.05s，避免无流式事件的 CLI 或瞬时响应产生噪音分段）。
    public var hasBreakdown: Bool {
        guard let inv = invocationSeconds, let think = thinkingSeconds else { return false }
        return inv >= 0.05 && think >= 0.05
    }

    /// 文字识别耗时是否值得单独列出。
    public var hasRecognitionDetail: Bool {
        (recognitionSeconds ?? 0) >= Self.recognitionDisplayThreshold
    }

    /// 精简总耗时：`用时 4.2s` / `4.2s`
    public var shortSummary: String {
        let total = Self.formatSeconds(totalSeconds)
        return L("用时 \(total)", "\(total)")
    }

    /// 括号里的分段说明；没有值得列出的分段时为空。
    /// - 识别 + CLI 分段：`（识别 45.0s · 调用 1.8s · 思考 5.2s）`
    /// - 只有 CLI 分段：`（调用 1.8s · 思考 3.6s）`
    /// - 只有识别（HTTP / 系统翻译）：`（含识别 45.0s）`
    private var breakdownSuffix: String {
        let recognition = hasRecognitionDetail ? recognitionSeconds.map(Self.formatSeconds) : nil
        if hasBreakdown, let inv = invocationSeconds, let think = thinkingSeconds {
            let invStr = Self.formatSeconds(inv)
            let thinkStr = Self.formatSeconds(think)
            var zhParts: [String] = []
            var enParts: [String] = []
            if let recognition {
                zhParts.append("识别 \(recognition)")
                enParts.append("OCR \(recognition)")
            }
            zhParts += ["调用 \(invStr)", "思考 \(thinkStr)"]
            enParts += ["CLI \(invStr)", "Model \(thinkStr)"]
            return L(
                "（\(zhParts.joined(separator: " · "))）",
                " (\(enParts.joined(separator: " · ")))"
            )
        }
        if let recognition {
            return L("（含识别 \(recognition)）", " (incl. OCR \(recognition))")
        }
        return ""
    }

    /// 带分段的精简说明：`用时 52.0s（识别 45.0s · 调用 1.8s · 思考 5.2s）` / `52.0s (OCR 45.0s · CLI 1.8s · Model 5.2s)`
    public var detailedSummary: String {
        let total = Self.formatSeconds(totalSeconds)
        return L("用时 \(total)", "\(total)") + breakdownSuffix
    }

    /// 去掉「用时」前缀的紧凑形式，用于窄空间或嵌套上下文。
    public var compactSummary: String {
        Self.formatSeconds(totalSeconds) + breakdownSuffix
    }

    /// 运行中每秒跳动的精简实时计时文本。
    /// - `totalSeconds`：从开始（含文字识别）到现在的总时长
    /// - `invocationSeconds`：从开始调用 CLI 到模型首个响应的时长（相对 CLI 调用开始）
    /// - `recognitionSeconds`：已完成的文字识别耗时
    public static func liveSummary(
        totalSeconds: Double,
        invocationSeconds: Double?,
        isCLI: Bool,
        recognitionSeconds: Double? = nil
    ) -> String {
        let clampedTotal = max(0, totalSeconds)
        let totalInt = Int(clampedTotal)
        let clampedRecognition = min(max(0, recognitionSeconds ?? 0), clampedTotal)
        let callElapsed = max(0, clampedTotal - clampedRecognition)
        let recognitionStr = clampedRecognition >= recognitionDisplayThreshold
            ? formatSeconds(clampedRecognition)
            : nil
        guard isCLI else {
            if let recognitionStr {
                return L("\(totalInt)s（含识别 \(recognitionStr)）", "\(totalInt)s (incl. OCR \(recognitionStr))")
            }
            return "\(totalInt)s"
        }
        var zhParts: [String] = []
        var enParts: [String] = []
        if let recognitionStr {
            zhParts.append("识别 \(recognitionStr)")
            enParts.append("OCR \(recognitionStr)")
        }
        if let inv = invocationSeconds, inv >= 0 {
            let clampedInv = min(inv, callElapsed)
            let thinkInt = Int(max(0, callElapsed - clampedInv))
            let invStr = formatSeconds(clampedInv)
            zhParts += ["调用 \(invStr)", "思考 \(thinkInt)s"]
            enParts += ["CLI \(invStr)", "Model \(thinkInt)s"]
        } else {
            let callInt = Int(callElapsed)
            if zhParts.isEmpty {
                return L("调用 \(callInt)s", "CLI \(callInt)s")
            }
            zhParts.append("调用 \(callInt)s")
            enParts.append("CLI \(callInt)s")
        }
        return L(
            "\(totalInt)s（\(zhParts.joined(separator: " · "))）",
            "\(totalInt)s (\(enParts.joined(separator: " · ")))"
        )
    }

    /// 文字识别进行中的实时计时：`识别 12s` / `OCR 12s`
    public static func liveRecognitionSummary(elapsedSeconds: Double) -> String {
        let seconds = Int(max(0, elapsedSeconds))
        return L("识别 \(seconds)s", "OCR \(seconds)s")
    }

    /// 文字识别进行中的状态文案；超过 `recognitionSlowHintDelay` 秒说明为什么慢。
    public static func recognitionStatusText(elapsedSeconds: Double) -> String {
        if elapsedSeconds >= recognitionSlowHintDelay {
            return L(
                "首次识别需准备模型，可能要 30 秒以上…",
                "First-time OCR setup, may take 30s+…"
            )
        }
        return L("正在识别文字…", "Recognizing text…")
    }
}

/// 纯函数 NDJSON 流解析器，将不同 CLI 的结构化输出归一化为统一事件流。
public enum LocalAgentStreamParser {
    public static func parseLine(_ line: String, format: LocalAgentStreamFormat) -> [LocalAgentStreamEvent] {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        switch format {
        case .plainText:
            return [.textDelta(line)]
        case .claudeStreamJSON:
            return parseClaudeLine(trimmed)
        case .codexJSONL:
            return parseCodexLine(trimmed)
        case .agyStreamJSON:
            return parseAgyLine(trimmed)
        case .opencodeJSON:
            return parseOpenCodeLine(trimmed)
        }
    }

    private static func parseClaudeLine(_ line: String) -> [LocalAgentStreamEvent] {
        guard let obj = decodeJSONObject(line),
              let type = obj["type"] as? String else {
            return []
        }
        switch type {
        case "system":
            return [.status("init")]
        case "assistant":
            if let message = obj["message"] as? [String: Any],
               let content = message["content"] as? [[String: Any]] {
                let text = extractTextBlocks(from: content)
                if !text.isEmpty {
                    return [.textSnapshot(text)]
                }
                if content.contains(where: { ($0["type"] as? String) == "tool_use" }) {
                    return [.status("reading_image")]
                }
            }
            return []
        case "content_block_delta":
            if let delta = obj["delta"] as? [String: Any],
               let text = delta["text"] as? String, !text.isEmpty {
                return [.textDelta(text)]
            }
            return []
        case "result":
            let isError = (obj["is_error"] as? Bool) ?? false
            let text = (obj["result"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if isError {
                return [.error(text.isEmpty ? "Claude CLI returned an error." : text), .completed]
            }
            return text.isEmpty ? [.completed] : [.finalText(text), .completed]
        case "error":
            let detail = extractErrorMessage(from: obj)
            return detail.isEmpty ? [] : [.error(detail)]
        default:
            return []
        }
    }

    private static func parseCodexLine(_ line: String) -> [LocalAgentStreamEvent] {
        guard let obj = decodeJSONObject(line),
              let type = obj["type"] as? String else {
            return []
        }
        switch type {
        case "thread.started", "turn.started":
            return [.status("thinking")]
        case "turn.completed":
            return [.completed]
        case "item.started":
            if let item = obj["item"] as? [String: Any],
               let itemType = item["type"] as? String,
               itemType == "command_execution" || itemType == "mcp_tool_call" || itemType == "web_search" {
                return [.status("running_tool")]
            }
            return []
        case "item.completed", "item.updated":
            guard let item = obj["item"] as? [String: Any],
                  let itemType = item["type"] as? String else {
                return []
            }
            if itemType == "agent_message" || itemType == "message" {
                if let text = item["text"] as? String, !text.isEmpty {
                    return type == "item.completed" ? [.finalText(text)] : [.textSnapshot(text)]
                }
                if let content = item["content"] as? [[String: Any]] {
                    let text = extractTextBlocks(from: content)
                    if !text.isEmpty {
                        return type == "item.completed" ? [.finalText(text)] : [.textSnapshot(text)]
                    }
                }
            } else if itemType == "reasoning" {
                return [.status("thinking")]
            }
            return []
        case "turn.failed":
            let detail = extractErrorMessage(from: obj)
            return detail.isEmpty ? [.completed] : [.error(detail), .completed]
        case "error":
            let detail = extractErrorMessage(from: obj)
            return detail.isEmpty ? [] : [.error(detail)]
        default:
            return []
        }
    }

    private static func parseAgyLine(_ line: String) -> [LocalAgentStreamEvent] {
        guard let obj = decodeJSONObject(line) else {
            return []
        }

        // Native Antigravity CLI stream-json schema:
        // {"event":"init", ...}
        // {"event":"step_update","step_update":{"step_type":"agent_response","text_delta":"..."}}
        // {"event":"result","result":{"status":"SUCCESS","response":"..."}}
        if let event = obj["event"] as? String {
            switch event {
            case "init":
                return [.status("init")]
            case "step_update":
                if let update = obj["step_update"] as? [String: Any] {
                    if let delta = update["text_delta"] as? String, !delta.isEmpty {
                        return [.textDelta(delta)]
                    }
                    if let stepType = update["step_type"] as? String {
                        if stepType.contains("tool") || stepType.contains("view_file") {
                            return [.status("reading_image")]
                        }
                        if stepType != "user_input" {
                            return [.status("thinking")]
                        }
                    }
                }
                return []
            case "result":
                if let resultObj = obj["result"] as? [String: Any] {
                    let status = (resultObj["status"] as? String)?.uppercased() ?? "SUCCESS"
                    if status != "SUCCESS" {
                        let detail = (resultObj["error"] as? String)
                            ?? (resultObj["message"] as? String)
                            ?? (resultObj["response"] as? String)
                            ?? "Antigravity CLI failed (\(status))."
                        return [.error(detail), .completed]
                    }
                    let text = (resultObj["response"] as? String ?? resultObj["text"] as? String ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    return text.isEmpty ? [.completed] : [.finalText(text), .completed]
                }
                if let text = obj["result"] as? String, !text.isEmpty {
                    return [.finalText(text)]
                }
                return []
            case "error":
                let detail = extractErrorMessage(from: obj)
                return detail.isEmpty ? [] : [.error(detail)]
            default:
                break
            }
        }

        if let type = obj["type"] as? String {
            switch type {
            case "assistant":
                if let message = obj["message"] as? [String: Any],
                   let content = message["content"] as? [[String: Any]] {
                    let text = extractTextBlocks(from: content)
                    if !text.isEmpty {
                        return [.textSnapshot(text)]
                    }
                }
                if let text = obj["text"] as? String, !text.isEmpty {
                    return [.textSnapshot(text)]
                }
                if let content = obj["content"] as? String, !content.isEmpty {
                    return [.textSnapshot(content)]
                }
                return []
            case "result":
                let isError = (obj["is_error"] as? Bool) ?? false
                let text = (obj["result"] as? String ?? obj["text"] as? String ?? obj["content"] as? String ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if isError {
                    return [.error(text.isEmpty ? "Antigravity CLI returned an error." : text)]
                }
                return text.isEmpty ? [] : [.finalText(text)]
            case "text", "text_delta", "delta", "message_delta":
                if let text = obj["text"] as? String ?? obj["delta"] as? String ?? obj["content"] as? String,
                   !text.isEmpty {
                    return [.textDelta(text)]
                }
                return []
            case "content_block_delta":
                if let delta = obj["delta"] as? [String: Any],
                   let text = delta["text"] as? String, !text.isEmpty {
                    return [.textDelta(text)]
                }
                return []
            case "thinking", "reasoning", "status", "tool_use", "tool_call":
                return [.status("thinking")]
            case "error":
                let detail = extractErrorMessage(from: obj)
                return detail.isEmpty ? [] : [.error(detail)]
            default:
                break
            }
        }
        // Fallback for generic JSON objects carrying `result`, `text`, or `content`.
        if let result = obj["result"] as? String, !result.isEmpty {
            return [.finalText(result)]
        }
        if let text = obj["text"] as? String, !text.isEmpty {
            return [.textDelta(text)]
        }
        return []
    }

    /// OpenCode `run --format json`：`text` 事件携带完整文本片段，`error` 事件的详情位于 `error.data.message`。
    private static func parseOpenCodeLine(_ line: String) -> [LocalAgentStreamEvent] {
        guard let obj = decodeJSONObject(line),
              let type = obj["type"] as? String else {
            return []
        }
        switch type {
        case "text":
            if let part = obj["part"] as? [String: Any],
               let text = part["text"] as? String, !text.isEmpty {
                return [.textDelta(text)]
            }
            return []
        case "step_start", "tool_use", "reasoning":
            return [.status("thinking")]
        case "error":
            if let errObj = obj["error"] as? [String: Any],
               let data = errObj["data"] as? [String: Any],
               let message = data["message"] as? String, !message.isEmpty {
                return [.error(message)]
            }
            let detail = extractErrorMessage(from: obj)
            return [.error(detail.isEmpty ? "OpenCode CLI returned an error." : detail)]
        default:
            return []
        }
    }

    private static func extractTextBlocks(from blocks: [[String: Any]]) -> String {
        blocks.compactMap { block -> String? in
            if let type = block["type"] as? String,
               type != "text" && type != "output_text" {
                return nil
            }
            return block["text"] as? String
        }.joined(separator: "\n")
    }

    private static func extractErrorMessage(from obj: [String: Any]) -> String {
        if let msg = obj["message"] as? String, !msg.isEmpty { return msg }
        if let err = obj["error"] as? String, !err.isEmpty { return err }
        if let errObj = obj["error"] as? [String: Any],
           let msg = errObj["message"] as? String, !msg.isEmpty {
            return msg
        }
        return ""
    }

    private static func decodeJSONObject(_ text: String) -> [String: Any]? {
        guard let data = text.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

// MARK: - Structured Action Plan & Translation Parsers

public struct LocalAgentCanvasAction: Equatable, Sendable {
    public let tool: String
    public let argumentsJSON: String

    public init(tool: String, argumentsJSON: String) {
        self.tool = tool
        self.argumentsJSON = argumentsJSON
    }
}

public struct LocalAgentActionPlan: Equatable, Sendable {
    public let message: String
    public let actions: [LocalAgentCanvasAction]
    public let usedStructuredJSON: Bool

    public init(message: String, actions: [LocalAgentCanvasAction], usedStructuredJSON: Bool) {
        self.message = message
        self.actions = actions
        self.usedStructuredJSON = usedStructuredJSON
    }
}

public enum LocalAgentActionPlanParser {
    public static func parse(_ raw: String) -> LocalAgentActionPlan {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return LocalAgentActionPlan(message: "", actions: [], usedStructuredJSON: false)
        }

        guard let obj = extractJSONObject(from: trimmed) else {
            return LocalAgentActionPlan(message: trimmed, actions: [], usedStructuredJSON: false)
        }

        let rawMessage = (obj["message"] as? String ?? obj["reply"] as? String ?? obj["answer"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawCalls = (obj["actions"] as? [[String: Any]]) ?? (obj["toolCalls"] as? [[String: Any]])

        // If JSON object has neither a message/reply/answer key nor an actions/toolCalls array,
        // treat the raw text as a plain Q&A response instead of swallowing it.
        guard rawCalls != nil || obj["message"] != nil || obj["reply"] != nil || obj["answer"] != nil else {
            return LocalAgentActionPlan(message: trimmed, actions: [], usedStructuredJSON: false)
        }

        var actions: [LocalAgentCanvasAction] = []
        if let rawCalls {
            for call in rawCalls.prefix(24) {
                guard let name = (call["tool"] as? String ?? call["name"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                      !name.isEmpty else {
                    continue
                }
                let argsObj: [String: Any]
                if let explicit = call["arguments"] as? [String: Any] {
                    argsObj = explicit
                } else if let explicit = call["args"] as? [String: Any] {
                    argsObj = explicit
                } else {
                    var inline = call
                    inline.removeValue(forKey: "tool")
                    inline.removeValue(forKey: "name")
                    argsObj = inline
                }
                let argsData = (try? JSONSerialization.data(withJSONObject: argsObj, options: [.sortedKeys])) ?? Data("{}".utf8)
                let argsJSON = String(data: argsData, encoding: .utf8) ?? "{}"
                actions.append(LocalAgentCanvasAction(tool: name, argumentsJSON: argsJSON))
            }
        }

        return LocalAgentActionPlan(
            message: rawMessage,
            actions: actions,
            usedStructuredJSON: true
        )
    }

    public static func extractJSONObject(from raw: String) -> [String: Any]? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let direct = decodeDictionary(trimmed) {
            return direct
        }

        // Try fenced ```json ... ``` blocks first (prefer the last valid fenced block).
        if let fenced = extractFromCodeFences(trimmed), let parsed = decodeDictionary(fenced) {
            return parsed
        }

        // Scan balanced top-level `{ ... }` candidates, respecting string literals and escapes.
        var depth = 0
        var inString = false
        var escaped = false
        var start: String.Index?
        var lastValid: [String: Any]?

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
                        start = idx
                    }
                    depth += 1
                } else if ch == "}" && depth > 0 {
                    depth -= 1
                    if depth == 0, let open = start {
                        let candidate = String(trimmed[open...idx])
                        if let parsed = decodeDictionary(candidate) {
                            lastValid = parsed
                        }
                        start = nil
                    }
                }
            }
            idx = trimmed.index(after: idx)
        }
        return lastValid
    }

    private static func extractFromCodeFences(_ text: String) -> String? {
        var searchStart = text.startIndex
        var lastInner: String?
        while let fenceStart = text[searchStart...].range(of: "```") {
            let afterOpen = text[fenceStart.upperBound...]
            let contentStart = afterOpen.firstIndex(of: "\n").map { afterOpen.index(after: $0) } ?? afterOpen.startIndex
            guard let fenceEnd = text[contentStart...].range(of: "```") else { break }
            let inner = String(text[contentStart..<fenceEnd.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !inner.isEmpty {
                lastInner = inner
            }
            searchStart = fenceEnd.upperBound
        }
        return lastInner
    }

    private static func decodeDictionary(_ text: String) -> [String: Any]? {
        guard let data = text.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

public enum LocalAgentTranslationParser {
    public static func parse(_ raw: String, expectedCount: Int) -> [String]? {
        guard expectedCount > 0 else { return [] }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let obj = LocalAgentActionPlanParser.extractJSONObject(from: trimmed),
           let items = obj["translations"] as? [String],
           items.count == expectedCount {
            return items
        }

        // Bare JSON array fallback: ["line1", "line2"]
        if let data = trimmed.data(using: .utf8),
           let array = (try? JSONSerialization.jsonObject(with: data)) as? [String],
           array.count == expectedCount {
            return array
        }

        // Single-line plain text fallback when model skips the JSON wrapper.
        if expectedCount == 1 {
            let stripped = stripOuterCodeFence(trimmed)
            if !stripped.isEmpty {
                return [stripped]
            }
        }

        return nil
    }

    private static func stripOuterCodeFence(_ text: String) -> String {
        guard text.hasPrefix("```"), text.hasSuffix("```") else { return text }
        let afterOpen = text.dropFirst(3)
        guard let nl = afterOpen.firstIndex(of: "\n") else { return text }
        let body = afterOpen[afterOpen.index(after: nl)...].dropLast(3)
        return body.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - CLI Model & Reasoning Effort Preferences

/// 本机 CLI 通用的思考强度档位（Claude `--effort`、Codex `model_reasoning_effort`、Antigravity `--effort`）。
public enum LocalAgentReasoningEffort: String, Codable, CaseIterable, Sendable {
    case low
    case medium
    case high
    case xhigh
    case max
}

/// 单个本机 CLI 的默认模型与思考强度；空字符串表示跟随 CLI 自身默认配置。
public struct LocalAgentCLIPreference: Codable, Equatable, Sendable {
    public var agentID: String
    public var model: String
    public var effort: String

    public init(agentID: String, model: String = "", effort: String = LocalAgentCLIPreference.defaultEffort) {
        self.agentID = agentID
        self.model = LocalAgentCLIPreference.sanitizedModel(model)
        self.effort = LocalAgentCLIPreference.normalizedEffort(effort)
    }

    /// 截图问答属于轻量场景，未配置时默认低思考强度以换取速度与成本。
    public static let defaultEffort = LocalAgentReasoningEffort.low.rawValue

    public static func normalizedEffort(_ raw: String) -> String {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return LocalAgentReasoningEffort(rawValue: value) == nil ? "" : value
    }

    /// 模型名仅允许常见标识字符，并拒绝以 `-` 开头的值，避免被 CLI 误当成参数。
    public static func sanitizedModel(_ raw: String) -> String {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.hasPrefix("-"), value.count <= 160 else { return "" }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-/:@[]"))
        return value.unicodeScalars.allSatisfy { allowed.contains($0) } ? value : ""
    }

    public static func preference(for agentID: String, in list: [LocalAgentCLIPreference]) -> LocalAgentCLIPreference {
        list.first(where: { $0.agentID == agentID }) ?? LocalAgentCLIPreference(agentID: agentID)
    }

    /// 未配置过模型时的推荐默认值：Antigravity 把思考强度写在模型名里，默认选列表中第一个 `-low` 档，
    /// 避免默认的高强度模型在截图问答这类轻量任务上长时间推理。其他 CLI 跟随自身默认模型。
    public static func suggestedDefaultModel(agentID: String, options: [LocalAgentModelOption]) -> String? {
        guard agentID == "antigravity-cli" else { return nil }
        return options.first(where: { $0.id.lowercased().hasSuffix("-low") })?.id
    }

    public static func upserting(_ preference: LocalAgentCLIPreference, into list: [LocalAgentCLIPreference]) -> [LocalAgentCLIPreference] {
        var updated = list.filter { $0.agentID != preference.agentID }
        updated.append(preference)
        return updated.sorted { $0.agentID < $1.agentID }
    }
}

public struct LocalAgentModelOption: Equatable, Identifiable, Sendable {
    public let id: String
    public let displayName: String

    public init(id: String, displayName: String) {
        self.id = id
        self.displayName = displayName
    }
}

/// 解析各 CLI 自带的模型列表命令输出（`codex debug models` JSON、`agy models` 制表符文本）。
public enum LocalAgentModelCatalogParser {
    public static func parseCodexModels(_ raw: String) -> [LocalAgentModelOption] {
        guard let obj = LocalAgentActionPlanParser.extractJSONObject(from: raw),
              let models = obj["models"] as? [[String: Any]] else {
            return []
        }
        var seen = Set<String>()
        return models.compactMap { model in
            guard let slug = (model["slug"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !slug.isEmpty,
                  (model["visibility"] as? String ?? "list") != "hide",
                  seen.insert(slug).inserted else {
                return nil
            }
            let name = (model["display_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return LocalAgentModelOption(id: slug, displayName: name.isEmpty ? slug : name)
        }
    }

    public static func parseAgyModels(_ raw: String) -> [LocalAgentModelOption] {
        var seen = Set<String>()
        return raw.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            guard let id = parts.first, !id.isEmpty, !id.contains(" "),
                  LocalAgentCLIPreference.sanitizedModel(id) == id,
                  seen.insert(id).inserted else {
                return nil
            }
            let name = parts.count > 1 && !parts[1].isEmpty ? parts[1] : id
            return LocalAgentModelOption(id: id, displayName: name)
        }
    }
}
