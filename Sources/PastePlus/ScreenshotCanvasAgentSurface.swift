import AppKit
import PastePlusCore
import SwiftUI

// MARK: - Screenshot Canvas Action Surface

@MainActor
final class ScreenshotCanvasAgentSurface: AgentActionSurface {
    let surfaceID = "screenshot.canvas"

    let surfaceInstructions = """
    You are an AI assistant annotating a captured desktop screenshot inside PastePlus.
    Coordinates in tools use normalized top-left origin [0.0 ... 1.0].
    When the user names visible UI text, emails, keys, or labels, prefer `targetText` so PastePlus anchors directly to local OCR boxes.
    Use `add_mosaic` for sensitive text/avatars, `add_highlight_box` or `add_spotlight` to emphasize UI elements, `add_step_stamp` for numbered steps, `add_arrow` to point between elements, and `add_text_callout` for brief labels.
    Only invoke the tools needed for the user's request, then summarize concisely.
    """

    private weak var controller: ScreenshotCaptureController?
    private let sessionID: UUID
    private let sceneSize: [Double]
    private var cachedTextItems: [AgentSceneTextItem]
    private var aiCreatedAnnotationIDs: Set<UUID> = []

    init(
        controller: ScreenshotCaptureController,
        textItems: [AgentSceneTextItem],
        selection: ScreenshotRect,
        sessionID: UUID? = nil
    ) {
        self.controller = controller
        self.sessionID = sessionID ?? controller.captureSessionID
        self.cachedTextItems = textItems
        self.sceneSize = [max(1, Double(selection.width)), max(1, Double(selection.height))]
    }

    /// 线宽 `lineWidth` 以屏幕点计（1–20，也可用 thin / medium / thick），字号 `fontSize` 以点计（10–72，也可用 small / medium / large / xlarge）；
    /// 省略时沿用用户当前在截图工具栏里的粗细与字号。
    var toolDefinitions: [AgentToolDefinition] {
        let size = #""lineWidth":{"type":["number","string"]},"color":{"type":"string"}"#
        let target = #""targetText":{"type":"string"},"rect":{"type":"array","items":{"type":"number"}}"#
        let style = #""style":{"type":"string","enum":["solid","dashed","wavy"]}"#
        return [
            AgentToolDefinition(
                name: "add_highlight_box",
                summary: "Draw a rectangle around targetText (OCR match) or normalized rect [x,y,width,height]. lineWidth in points.",
                inputJSONSchema: #"{"type":"object","properties":{\#(target),\#(size)}}"#,
                isReadOnly: false
            ),
            AgentToolDefinition(
                name: "add_ellipse",
                summary: "Circle/ellipse around targetText or normalized rect [x,y,width,height]; good for calling out a key spot.",
                inputJSONSchema: #"{"type":"object","properties":{\#(target),\#(size),\#(style)}}"#,
                isReadOnly: false
            ),
            AgentToolDefinition(
                name: "add_spotlight",
                summary: "Add a translucent highlighter emphasis band over targetText or normalized rect [x,y,width,height].",
                inputJSONSchema: #"{"type":"object","properties":{\#(target),"color":{"type":"string"},"opacity":{"type":"number"}}}"#,
                isReadOnly: false
            ),
            AgentToolDefinition(
                name: "add_mosaic",
                summary: "Redact/pixelate sensitive text or UI regions matched by targetText, targets array, or normalized rect.",
                inputJSONSchema: #"{"type":"object","properties":{"targetText":{"type":"string"},"targets":{"type":"array","items":{"type":"string"}},"rect":{"type":"array","items":{"type":"number"}}}}"#,
                isReadOnly: false
            ),
            AgentToolDefinition(
                name: "add_step_stamp",
                summary: "Place a numbered step badge next to targetText or at normalized x,y. Larger lineWidth = larger badge.",
                inputJSONSchema: #"{"type":"object","properties":{"number":{"type":"integer"},"targetText":{"type":"string"},"x":{"type":"number"},"y":{"type":"number"},\#(size)}}"#,
                isReadOnly: false
            ),
            AgentToolDefinition(
                name: "add_arrow",
                summary: "Draw an arrow from normalized [x,y] to [x,y].",
                inputJSONSchema: #"{"type":"object","properties":{"from":{"type":"array","items":{"type":"number"}},"to":{"type":"array","items":{"type":"number"}},\#(size)},"required":["from","to"]}"#,
                isReadOnly: false
            ),
            AgentToolDefinition(
                name: "add_line",
                summary: "Draw a straight line from normalized [x,y] to [x,y], e.g. to underline text.",
                inputJSONSchema: #"{"type":"object","properties":{"from":{"type":"array","items":{"type":"number"}},"to":{"type":"array","items":{"type":"number"}},\#(size),\#(style)},"required":["from","to"]}"#,
                isReadOnly: false
            ),
            AgentToolDefinition(
                name: "add_pen",
                summary: "Freehand stroke through normalized points [[x,y], ...] (2–256 points), e.g. a hand-drawn circle or check mark.",
                inputJSONSchema: #"{"type":"object","properties":{"points":{"type":"array","items":{"type":"array","items":{"type":"number"}}},\#(size),\#(style)},"required":["points"]}"#,
                isReadOnly: false
            ),
            AgentToolDefinition(
                name: "add_text_callout",
                summary: "Add a text label near targetText or at normalized x,y. fontSize in points.",
                inputJSONSchema: #"{"type":"object","properties":{"text":{"type":"string"},"targetText":{"type":"string"},"x":{"type":"number"},"y":{"type":"number"},"fontSize":{"type":["number","string"]},"color":{"type":"string"}},"required":["text"]}"#,
                isReadOnly: false
            ),
            AgentToolDefinition(
                name: "clear_ai_annotations",
                summary: "Remove annotations previously created by AI in this screenshot session.",
                inputJSONSchema: #"{"type":"object","properties":{}}"#,
                isReadOnly: false
            )
        ]
    }

    func currentSceneContext() -> AgentSceneContext {
        let annotationItems = (controller?.annotations ?? []).map { ann in
            AgentSceneAnnotationItem(
                id: ann.id.uuidString,
                kind: ann.kind.rawValue,
                rect: [
                    min(ann.startX, ann.endX),
                    min(ann.startY, ann.endY),
                    abs(ann.endX - ann.startX),
                    abs(ann.endY - ann.startY)
                ],
                text: ann.text.isEmpty ? nil : ann.text
            )
        }
        return AgentSceneContext(
            surfaceID: surfaceID,
            imageSize: sceneSize,
            textItems: cachedTextItems,
            annotations: annotationItems
        )
    }

    func invoke(tool: String, argumentsJSON: String) async throws -> AgentToolOutput {
        guard let controller, controller.isAgentSessionActive(sessionID) else {
            return AgentToolOutput(text: "Screenshot overlay closed.", isError: true)
        }
        let args = parseArgs(argumentsJSON)
        let color = resolveColor(args["color"] as? String)

        switch tool {
        case "add_highlight_box":
            guard let rect = resolveRect(args: args) else {
                return AgentToolOutput(text: "No matching targetText or valid rect found.", isError: true)
            }
            let ann = ScreenshotAnnotation(
                kind: .rectangle,
                startX: rect[0],
                startY: rect[1],
                endX: rect[0] + rect[2],
                endY: rect[1] + rect[3],
                lineWidthNormalized: strokeLineWidth(args["lineWidth"], controller: controller),
                color: color
            )
            appendAnnotation(ann, to: controller)
            return AgentToolOutput(text: "Added highlight box.", didMutate: true)

        case "add_ellipse":
            guard let rect = resolveRect(args: args, ellipsePadding: true) else {
                return AgentToolOutput(text: "No matching targetText or valid rect found.", isError: true)
            }
            let ann = ScreenshotAnnotation(
                kind: .ellipse,
                startX: rect[0],
                startY: rect[1],
                endX: rect[0] + rect[2],
                endY: rect[1] + rect[3],
                lineWidthNormalized: strokeLineWidth(args["lineWidth"], controller: controller),
                color: color,
                lineStyle: lineStyle(args["style"])
            )
            appendAnnotation(ann, to: controller)
            return AgentToolOutput(text: "Added ellipse.", didMutate: true)

        case "add_line":
            guard let fromArr = parseNumericPair(args["from"]),
                  let toArr = parseNumericPair(args["to"]) else {
                return AgentToolOutput(text: "from and to must be finite [x,y] arrays.", isError: true)
            }
            let ann = ScreenshotAnnotation(
                kind: .line,
                startX: clampedUnit(fromArr[0]),
                startY: clampedUnit(fromArr[1]),
                endX: clampedUnit(toArr[0]),
                endY: clampedUnit(toArr[1]),
                lineWidthNormalized: strokeLineWidth(args["lineWidth"], controller: controller),
                color: color,
                lineStyle: lineStyle(args["style"])
            )
            appendAnnotation(ann, to: controller)
            return AgentToolOutput(text: "Added line.", didMutate: true)

        case "add_pen":
            let points = ((args["points"] as? [Any]) ?? []).prefix(256).compactMap { raw -> ScreenshotPoint? in
                guard let pair = parseNumericPair(raw) else { return nil }
                return ScreenshotPoint(x: clampedUnit(pair[0]), y: clampedUnit(pair[1]))
            }
            guard points.count >= 2 else {
                return AgentToolOutput(text: "points must contain at least 2 finite [x,y] pairs.", isError: true)
            }
            let ann = ScreenshotAnnotation(
                kind: .pen,
                startX: 0,
                startY: 0,
                endX: 0,
                endY: 0,
                lineWidthNormalized: strokeLineWidth(args["lineWidth"], controller: controller),
                color: color,
                lineStyle: lineStyle(args["style"]),
                points: Array(points)
            )
            appendAnnotation(ann, to: controller)
            return AgentToolOutput(text: "Added freehand stroke.", didMutate: true)

        case "add_spotlight":
            guard let rect = resolveRect(args: args) else {
                return AgentToolOutput(text: "No matching targetText or valid rect found.", isError: true)
            }
            let rawOpacity = parseFiniteDouble(args["opacity"]) ?? 0.35
            let opacity = min(0.7, max(0.2, rawOpacity))
            let ann = ScreenshotAnnotation(
                kind: .highlighter,
                startX: rect[0],
                startY: rect[1],
                endX: rect[0] + rect[2],
                endY: rect[1] + rect[3],
                lineWidthNormalized: 0.03,
                color: color == .red ? .yellow : color,
                highlighterStyle: .rectangle,
                highlighterOpacity: opacity
            )
            appendAnnotation(ann, to: controller)
            return AgentToolOutput(text: "Added spotlight emphasis.", didMutate: true)

        case "add_mosaic":
            var targets: [String] = []
            if let single = args["targetText"] as? String, !single.isEmpty {
                targets.append(single)
            }
            if let list = args["targets"] as? [String] {
                targets.append(contentsOf: list.filter { !$0.isEmpty })
            }
            var seenMatchIDs = Set<String>()
            var batch: [ScreenshotAnnotation] = []
            let maxMosaicCount = 40
            for target in targets {
                for match in cachedTextItems where match.text.localizedCaseInsensitiveContains(target) {
                    guard batch.count < maxMosaicCount else { break }
                    guard seenMatchIDs.insert(match.id).inserted else { continue }
                    let ann = ScreenshotAnnotation(
                        kind: .mosaic,
                        startX: max(0, match.rect[0] - 0.006),
                        startY: max(0, match.rect[1] - 0.006),
                        endX: min(1, match.rect[0] + match.rect[2] + 0.006),
                        endY: min(1, match.rect[1] + match.rect[3] + 0.006),
                        lineWidthNormalized: 0.02,
                        color: .red
                    )
                    batch.append(ann)
                }
                if batch.count >= maxMosaicCount { break }
            }
            if batch.isEmpty, let rect = parseNumericRect(args["rect"]) {
                let ann = ScreenshotAnnotation(
                    kind: .mosaic,
                    startX: rect[0],
                    startY: rect[1],
                    endX: rect[0] + rect[2],
                    endY: rect[1] + rect[3],
                    lineWidthNormalized: 0.02,
                    color: .red
                )
                batch.append(ann)
            }
            guard !batch.isEmpty else {
                return AgentToolOutput(text: "No matching target found for mosaic.", isError: true)
            }
            appendAnnotations(batch, to: controller)
            return AgentToolOutput(text: "Applied \(batch.count) mosaic redaction(s).", didMutate: true)

        case "add_step_stamp":
            let stepNum = max(1, (args["number"] as? Int) ?? 1)
            let x: Double
            let y: Double
            if let rect = resolveRect(args: args) {
                x = max(0.02, min(0.98, rect[0] - 0.02))
                y = clampedUnit(rect[1] + rect[3] * 0.5)
            } else if let rawX = parseFiniteDouble(args["x"]), let rawY = parseFiniteDouble(args["y"]) {
                x = clampedUnit(rawX)
                y = clampedUnit(rawY)
            } else {
                return AgentToolOutput(text: "Provide targetText or finite x/y coordinates.", isError: true)
            }
            let ann = ScreenshotAnnotation(
                kind: .stepStamp,
                startX: x,
                startY: y,
                endX: x,
                endY: y,
                lineWidthNormalized: strokeLineWidth(args["lineWidth"], controller: controller),
                color: color,
                sequenceNumber: stepNum
            )
            appendAnnotation(ann, to: controller)
            return AgentToolOutput(text: "Added step #\(stepNum).", didMutate: true)

        case "add_arrow":
            guard let fromArr = parseNumericPair(args["from"]),
                  let toArr = parseNumericPair(args["to"]) else {
                return AgentToolOutput(text: "from and to must be finite [x,y] arrays.", isError: true)
            }
            let ann = ScreenshotAnnotation(
                kind: .arrow,
                startX: clampedUnit(fromArr[0]),
                startY: clampedUnit(fromArr[1]),
                endX: clampedUnit(toArr[0]),
                endY: clampedUnit(toArr[1]),
                lineWidthNormalized: strokeLineWidth(args["lineWidth"], controller: controller),
                color: color
            )
            appendAnnotation(ann, to: controller)
            return AgentToolOutput(text: "Added arrow.", didMutate: true)

        case "add_text_callout":
            guard let rawText = (args["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawText.isEmpty else {
                return AgentToolOutput(text: "text must be non-empty.", isError: true)
            }
            let x: Double
            let y: Double
            if let rect = resolveRect(args: args) {
                x = max(0.02, min(0.9, rect[0]))
                y = max(0.02, rect[1] - 0.045)
            } else {
                if args["x"] != nil && parseFiniteDouble(args["x"]) == nil {
                    return AgentToolOutput(text: "x coordinate must be finite.", isError: true)
                }
                if args["y"] != nil && parseFiniteDouble(args["y"]) == nil {
                    return AgentToolOutput(text: "y coordinate must be finite.", isError: true)
                }
                x = min(0.92, clampedUnit(parseFiniteDouble(args["x"]) ?? 0.1))
                y = min(0.96, clampedUnit(parseFiniteDouble(args["y"]) ?? 0.1))
            }
            let fontNormalized = fontSizeNormalized(args["fontSize"], controller: controller)
            let shortOverWidth = min(sceneSize[0], sceneSize[1]) / max(sceneSize[0], 1)
            let shortOverHeight = min(sceneSize[0], sceneSize[1]) / max(sceneSize[1], 1)
            let w = min(0.9, max(0.06, Double(rawText.count) * fontNormalized * shortOverWidth * 0.9))
            let h = min(0.3, fontNormalized * shortOverHeight * 1.4)
            let ann = ScreenshotAnnotation(
                kind: .text,
                startX: x,
                startY: y,
                endX: min(1.0, x + w),
                endY: min(1.0, y + h),
                lineWidthNormalized: fontNormalized,
                text: rawText,
                color: color
            )
            appendAnnotation(ann, to: controller)
            return AgentToolOutput(text: "Added callout.", didMutate: true)

        case "clear_ai_annotations":
            let removed = controller.removeAgentCreatedAnnotations(ids: aiCreatedAnnotationIDs, sessionID: sessionID)
            aiCreatedAnnotationIDs.removeAll()
            return AgentToolOutput(text: "Cleared \(removed) AI annotation(s).", didMutate: removed > 0)

        default:
            return AgentToolOutput(text: "Unknown tool: \(tool)", isError: true)
        }
    }

    private func appendAnnotation(_ annotation: ScreenshotAnnotation, to controller: ScreenshotCaptureController) {
        appendAnnotations([annotation], to: controller)
    }

    private func appendAnnotations(_ annotations: [ScreenshotAnnotation], to controller: ScreenshotCaptureController) {
        guard !annotations.isEmpty, controller.isAgentSessionActive(sessionID) else { return }
        for annotation in annotations {
            aiCreatedAnnotationIDs.insert(annotation.id)
        }
        controller.appendAgentAnnotations(annotations, sessionID: sessionID)
    }

    /// 选区短边（点），标注线宽/字号都相对它归一化保存。
    private var selectionShortSide: Double {
        max(1, min(sceneSize[0], sceneSize[1]))
    }

    private func sizeInPoints(_ raw: Any?, named: [String: Double], range: ClosedRange<Double>) -> Double? {
        if let text = (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            if let preset = named[text] { return preset }
            if let value = Double(text.replacingOccurrences(of: "pt", with: "").replacingOccurrences(of: "px", with: "")), value.isFinite {
                return min(max(value, range.lowerBound), range.upperBound)
            }
            return nil
        }
        guard let value = parseFiniteDouble(raw) else { return nil }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    /// 线宽：AI 给的是屏幕点（1–20），未给时沿用工具栏当前粗细。
    private func strokeLineWidth(_ raw: Any?, controller: ScreenshotCaptureController) -> Double {
        let points = sizeInPoints(
            raw,
            named: ["thin": 2, "medium": 4, "thick": 8, "细": 2, "中": 4, "粗": 8],
            range: 1...20
        )
        let strokeNormalized = points.map { $0 / ScreenshotStyle.strokeReferenceSide } ?? controller.strokeWidthNormalized
        return ScreenshotStyle.annotationLineWidth(strokeWidth: strokeNormalized, selectionShortSide: selectionShortSide)
    }

    /// 字号：AI 给的是点（10–72），未给时沿用工具栏当前字号。
    private func fontSizeNormalized(_ raw: Any?, controller: ScreenshotCaptureController) -> Double {
        guard let points = sizeInPoints(
            raw,
            named: ["small": 14, "medium": 20, "large": 28, "xlarge": 40, "小": 14, "中": 20, "大": 28, "特大": 40],
            range: 10...72
        ) else {
            return controller.textFontNormalized
        }
        return min(points / selectionShortSide, ScreenshotStyle.textFontRange.upperBound)
    }

    private func lineStyle(_ raw: Any?) -> ScreenshotLineStyle {
        guard let text = (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return .solid
        }
        return ScreenshotLineStyle(rawValue: text) ?? .solid
    }

    private func parseArgs(_ raw: String) -> [String: Any] {
        guard let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return dict
    }

    private func resolveRect(args: [String: Any], ellipsePadding: Bool = false) -> [Double]? {
        if let target = (args["targetText"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !target.isEmpty,
           let match = cachedTextItems.first(where: { $0.text.localizedCaseInsensitiveContains(target) }) {
            // 椭圆要外扩更多才能把整段文字圈在里面（内切矩形约为外接矩形的 71%）。
            let padX = ellipsePadding ? max(0.01, match.rect[2] * 0.22) : min(0.012, match.rect[2] * 0.15)
            let padY = ellipsePadding ? max(0.012, match.rect[3] * 0.45) : min(0.012, match.rect[3] * 0.25)
            let minX = max(0, match.rect[0] - padX)
            let minY = max(0, match.rect[1] - padY)
            let maxX = min(1, match.rect[0] + match.rect[2] + padX)
            let maxY = min(1, match.rect[1] + match.rect[3] + padY)
            return [minX, minY, max(0.01, maxX - minX), max(0.01, maxY - minY)]
        }
        return parseNumericRect(args["rect"])
    }

    private func clampedUnit(_ value: Double) -> Double {
        min(1.0, max(0.0, value))
    }

    private func parseFiniteDouble(_ value: Any?) -> Double? {
        if let num = value as? Double, num.isFinite {
            return num
        }
        if let num = value as? NSNumber {
            let d = num.doubleValue
            return d.isFinite ? d : nil
        }
        return nil
    }

    private func parseNumericPair(_ value: Any?) -> [Double]? {
        let vals: [Double]
        if let arr = value as? [Double], arr.count >= 2 {
            vals = [arr[0], arr[1]]
        } else if let arr = value as? [NSNumber], arr.count >= 2 {
            vals = [arr[0].doubleValue, arr[1].doubleValue]
        } else {
            return nil
        }
        guard vals[0].isFinite, vals[1].isFinite else { return nil }
        return vals
    }

    private func parseNumericRect(_ value: Any?) -> [Double]? {
        let vals: [Double]
        if let arr = value as? [Double], arr.count >= 4 {
            vals = Array(arr.prefix(4))
        } else if let arr = value as? [NSNumber], arr.count >= 4 {
            vals = arr.prefix(4).map(\.doubleValue)
        } else {
            return nil
        }
        guard vals.allSatisfy(\.isFinite), vals[2] > 0, vals[3] > 0 else {
            return nil
        }
        let minX = min(0.99, clampedUnit(vals[0]))
        let minY = min(0.99, clampedUnit(vals[1]))
        let maxX = min(1.0, max(minX + 0.01, clampedUnit(vals[0] + vals[2])))
        let maxY = min(1.0, max(minY + 0.01, clampedUnit(vals[1] + vals[3])))
        return [minX, minY, maxX - minX, maxY - minY]
    }

    private func resolveColor(_ raw: String?) -> ScreenshotAnnotationColor {
        guard let raw else { return .red }
        return ScreenshotAnnotationColor(string: raw.lowercased()) ?? .red
    }
}

// MARK: - Screenshot Canvas Chat Message & Quick Actions

struct CanvasAgentChatMessage: Identifiable, Equatable {
    enum Role {
        case user
        case assistant
    }

    let id = UUID()
    let role: Role
    let text: String
    let appliedActionCount: Int
    let isError: Bool
    let engineName: String?
    let timing: LocalAgentTiming?

    init(
        role: Role,
        text: String,
        appliedActionCount: Int,
        isError: Bool,
        engineName: String? = nil,
        timing: LocalAgentTiming? = nil
    ) {
        self.role = role
        self.text = text
        self.appliedActionCount = appliedActionCount
        self.isError = isError
        self.engineName = engineName
        self.timing = timing
    }
}

/// AI 助手里的一键常用操作：按钮上显示短标题，实际发给 Agent 的是更完整的指令。
struct CanvasAgentQuickAction: Identifiable, Equatable {
    let id: String
    let title: String
    let symbol: String
    let prompt: String
    /// 纯问答/翻译类指令默认展开对话浮窗展示文本回复；直接标注类指令可在画布静默执行（边缘光晕 + 左上角状态指示）。
    let prefersDialogOutput: Bool

    static var all: [CanvasAgentQuickAction] {
        [
            CanvasAgentQuickAction(
                id: "explain",
                title: L("解释内容", "Explain"),
                symbol: "text.bubble",
                prompt: L(
                    "请用简洁的语言解释这张截图的内容：它是什么、有哪些关键信息；如果有报错或异常，说明可能的原因和解决办法。只回答，不要添加任何标注。",
                    "Briefly explain what this screenshot shows and its key information. If there is an error or anomaly, explain the likely cause and how to fix it. Answer only; do not add annotations."
                ),
                prefersDialogOutput: true
            ),
            CanvasAgentQuickAction(
                id: "redact",
                title: L("敏感信息打码", "Redact"),
                symbol: "eye.slash",
                prompt: L(
                    "给截图中所有敏感信息打码，包括手机号、邮箱、身份证号、银行卡号、地址、账号、密码、密钥/Token 和人名。文字类内容用一个 add_mosaic 的 targets 全部列出；头像、照片、二维码等没有文字的区域用 rect。最后简要说明打码了哪些内容。",
                    "Redact all sensitive information in the screenshot: phone numbers, emails, ID numbers, bank cards, addresses, accounts, passwords, keys/tokens and personal names. List all text items in the targets of one add_mosaic action; use rect for avatars, photos or QR codes without text. Briefly list what was redacted."
                ),
                prefersDialogOutput: false
            ),
            CanvasAgentQuickAction(
                id: "steps",
                title: L("按序号标注", "Number Steps"),
                symbol: "list.number",
                prompt: L(
                    "按操作顺序或阅读顺序，给截图里的关键步骤或要点依次加上序号（add_step_stamp，从 1 开始；如果画面上已有序号就接着编号），并用矩形框框出对应位置。在 message 里按序号逐条简述每一步。",
                    "In operation or reading order, add numbered badges (add_step_stamp, starting at 1, or continuing existing numbers) to the key steps or points, and draw a rectangle around each. In message, briefly describe each step by number."
                ),
                prefersDialogOutput: false
            ),
            CanvasAgentQuickAction(
                id: "circle",
                title: L("圈出重点", "Circle Key Points"),
                symbol: "circle.dashed",
                prompt: L(
                    "用椭圆圈出截图中最值得注意的 1–3 处（例如报错信息、关键按钮或关键数据），必要时在旁边加一句简短的文字说明。",
                    "Circle the 1–3 most important spots in the screenshot (such as error messages, key buttons or key figures) with ellipses, adding a short text label where helpful."
                ),
                prefersDialogOutput: false
            ),
            CanvasAgentQuickAction(
                id: "translate",
                title: L("翻译文字", "Translate"),
                symbol: "globe",
                prompt: L(
                    "把截图中的文字翻译成中文（如果原文已经是中文，就翻译成英文），保持原有顺序和分段，只输出译文，不要添加标注。",
                    "Translate the text in the screenshot into English (if it is already English, into Chinese), keeping the original order and paragraphs. Output only the translation; do not add annotations."
                ),
                prefersDialogOutput: true
            )
        ]
    }
}

// MARK: - Shared Screenshot AI Session State

/// 截图会话内共享的 AI 运行态与消息历史，由 `ScreenshotCaptureController` 持有：
/// 悬停快捷气泡、选区主题光晕、左上角 AI 处理状态与对话浮窗全部读取同一份状态。
@MainActor
final class ScreenshotAgentSessionState: ObservableObject {
    @Published var isRunning = false
    @Published var activeEngineName = ""
    @Published var activeTargetIsCLI = false
    @Published var activeActionTitle: String?
    @Published var liveStatusText: String?
    @Published var livePreviewText = ""
    @Published var runStartedAt: Date?
    @Published var cliCallStartedAt: Date?
    @Published var modelPhaseStartedAt: Date?
    /// 调用模型前逐行识别截图文字的耗时；识别完成后才有值。
    @Published var recognitionSeconds: Double?
    @Published var messages: [CanvasAgentChatMessage] = []
    @Published var pendingPrivacyEndpoint: ModelEndpointConfiguration?
    @Published var pendingQuickAction: CanvasAgentQuickAction?
    @Published var selectedTargetID = ""
    @Published var cachedInstalledCLIs: [AgentDescriptor] = []
    @Published var cliModelOptions: [LocalAgentModelOption] = []
    /// 仅在本次截图会话内生效的临时模型/思考强度（按引擎 ID 记录），默认值来自设置。
    @Published var sessionModelOverrides: [String: String] = [:]
    @Published var sessionEffortOverrides: [String: String] = [:]

    private var activeTask: Task<Void, Never>?
    private var cliProbeTask: Task<Void, Never>?
    private var modelOptionsTask: Task<Void, Never>?
    private var hasProbedCLIs = false
    private var loadedModelOptionsForTargetID: String?

    func availableTargets(appState: AppState) -> [LocalAgentTarget] {
        LocalAgentRuntime.shared.availableTargets(
            settings: appState.settings,
            installedCLIs: cachedInstalledCLIs
        )
    }

    func activeTarget(appState: AppState) -> LocalAgentTarget? {
        let targets = availableTargets(appState: appState)
        if !selectedTargetID.isEmpty,
           let matched = targets.first(where: { $0.id == selectedTargetID }) {
            return matched
        }
        return LocalAgentRuntime.shared.resolveDefaultTarget(
            settings: appState.settings,
            installedCLIs: cachedInstalledCLIs
        )
    }

    func effectivePreference(for target: LocalAgentTarget, appState: AppState) -> LocalAgentCLIPreference? {
        guard let defaults = target.defaultPreference(in: appState.settings) else { return nil }
        return LocalAgentCLIPreference(
            agentID: defaults.agentID,
            model: sessionModelOverrides[target.id] ?? defaults.model,
            effort: target.supportsEffort ? (sessionEffortOverrides[target.id] ?? defaults.effort) : ""
        )
    }

    func refreshInstalledCLIs(appState: AppState, force: Bool = false) {
        if hasProbedCLIs && !force { return }
        cliProbeTask?.cancel()
        let custom = appState.settings.customAgentDescriptors
        cliProbeTask = Task { @MainActor [weak self] in
            let discovered = await Task.detached(priority: .utility) {
                _ = LoginShellEnvironment.shared.environment()
                return LocalAgentRuntime.shared.installedSupportedCLIs(custom: custom)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.cachedInstalledCLIs = discovered
            self.hasProbedCLIs = true
        }
    }

    func refreshModelOptions(for target: LocalAgentTarget?, appState: AppState) {
        modelOptionsTask?.cancel()
        guard case let .cli(descriptor) = target else {
            cliModelOptions = []
            loadedModelOptionsForTargetID = nil
            return
        }
        let targetID = target?.id
        if loadedModelOptionsForTargetID == targetID && !cliModelOptions.isEmpty {
            return
        }
        cliModelOptions = []
        modelOptionsTask = Task { @MainActor [weak self] in
            let options = await LocalAgentRuntime.shared.modelOptions(for: descriptor)
            guard !Task.isCancelled, let self else { return }
            self.cliModelOptions = options
            self.loadedModelOptionsForTargetID = targetID
            appState.applySuggestedLocalAgentModelIfNeeded(agentID: descriptor.id, options: options)
        }
    }

    func ensureTargetsReady(appState: AppState) async {
        if !hasProbedCLIs {
            let custom = appState.settings.customAgentDescriptors
            let discovered = await Task.detached(priority: .userInitiated) {
                _ = LoginShellEnvironment.shared.environment()
                return LocalAgentRuntime.shared.installedSupportedCLIs(custom: custom)
            }.value
            cachedInstalledCLIs = discovered
            hasProbedCLIs = true
        }
        if case let .cli(descriptor) = activeTarget(appState: appState) {
            let targetID = LocalAgentTarget.cli(descriptor).id
            if loadedModelOptionsForTargetID != targetID {
                let options = await LocalAgentRuntime.shared.modelOptions(for: descriptor)
                cliModelOptions = options
                loadedModelOptionsForTargetID = targetID
                appState.applySuggestedLocalAgentModelIfNeeded(agentID: descriptor.id, options: options)
            }
        }
    }

    func cancel(controller: ScreenshotCaptureController, appendMessage: Bool = false) {
        activeTask?.cancel()
        activeTask = nil
        controller.cancelAgentDockTask()
        isRunning = false
        activeEngineName = ""
        activeTargetIsCLI = false
        activeActionTitle = nil
        runStartedAt = nil
        cliCallStartedAt = nil
        modelPhaseStartedAt = nil
        recognitionSeconds = nil
        liveStatusText = nil
        livePreviewText = ""
        if appendMessage {
            messages.append(
                CanvasAgentChatMessage(
                    role: .assistant,
                    text: L("已取消本次处理。", "Canceled request."),
                    appliedActionCount: 0,
                    isError: false
                )
            )
        }
    }

    func reset() {
        activeTask?.cancel()
        activeTask = nil
        cliProbeTask?.cancel()
        cliProbeTask = nil
        modelOptionsTask?.cancel()
        modelOptionsTask = nil
        isRunning = false
        activeEngineName = ""
        activeTargetIsCLI = false
        activeActionTitle = nil
        liveStatusText = nil
        livePreviewText = ""
        runStartedAt = nil
        cliCallStartedAt = nil
        modelPhaseStartedAt = nil
        recognitionSeconds = nil
        messages.removeAll()
        pendingPrivacyEndpoint = nil
        pendingQuickAction = nil
        sessionModelOverrides.removeAll()
        sessionEffortOverrides.removeAll()
        loadedModelOptionsForTargetID = nil
    }

    func submit(
        typedText: String = "",
        quickAction: CanvasAgentQuickAction? = nil,
        skipPrivacyCheck: Bool = false,
        fromQuickBubble: Bool = false,
        controller: ScreenshotCaptureController,
        appState: AppState
    ) {
        guard !isRunning else { return }
        let typed = typedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayText = quickAction?.title ?? typed
        let trimmed = quickAction?.prompt ?? typed
        guard !trimmed.isEmpty else { return }

        let sessionID = controller.captureSessionID
        guard controller.isAgentSessionActive(sessionID) else { return }

        if fromQuickBubble && quickAction?.prefersDialogOutput == true {
            controller.isAgentDockPresented = true
        }

        let priorHistory = messages
        isRunning = true
        runStartedAt = Date()
        cliCallStartedAt = nil
        modelPhaseStartedAt = nil
        recognitionSeconds = nil
        activeActionTitle = quickAction?.title
        let initialTarget = activeTarget(appState: appState)
        activeEngineName = initialTarget?.displayName ?? L("AI 助手", "AI")
        activeTargetIsCLI = initialTarget?.isCLI ?? false
        liveStatusText = L("正在准备截图与文字上下文…", "Preparing screenshot & OCR context…")
        livePreviewText = ""
        activeTask?.cancel()

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.activeTask = nil
                self.runStartedAt = nil
                self.cliCallStartedAt = nil
                self.modelPhaseStartedAt = nil
                self.recognitionSeconds = nil
                self.isRunning = false
                self.activeEngineName = ""
                self.activeTargetIsCLI = false
                self.activeActionTitle = nil
                self.liveStatusText = nil
                self.livePreviewText = ""
            }

            await self.ensureTargetsReady(appState: appState)
            guard !Task.isCancelled, controller.isAgentSessionActive(sessionID) else { return }

            guard let target = self.activeTarget(appState: appState) else {
                controller.isAgentDockPresented = true
                return
            }

            if case let .endpoint(config) = target,
               !skipPrivacyCheck,
               !appState.settings.hasAcceptedRemoteAgentPrivacyNotice,
               let url = URL(string: config.baseURL),
               let host = url.host,
               !ModelEndpointPolicy.isLoopbackHost(host) {
                self.pendingPrivacyEndpoint = config
                self.pendingQuickAction = quickAction
                controller.isAgentDockPresented = true
                return
            }

            self.activeEngineName = target.displayName
            self.activeTargetIsCLI = target.isCLI
            self.messages.append(
                CanvasAgentChatMessage(role: .user, text: displayText, appliedActionCount: 0, isError: false)
            )

            let needsImage = appState.settings.sendImageToAgent && target.supportsVision
            let maxEdge = appState.settings.agentImageMaxPixelEdge

            guard controller.isAgentSessionActive(sessionID),
                  let prepared = await controller.prepareAgentSurfacePayload(
                      includeImage: needsImage,
                      maxPixelEdge: maxEdge
                  ) else {
                guard !Task.isCancelled else { return }
                self.messages.append(
                    CanvasAgentChatMessage(
                        role: .assistant,
                        text: L("请先框选截图区域。", "Select a screenshot region first."),
                        appliedActionCount: 0,
                        isError: true
                    )
                )
                if !controller.isAgentDockPresented {
                    controller.isAgentDockPresented = true
                }
                return
            }

            guard !Task.isCancelled, controller.isAgentSessionActive(sessionID) else {
                return
            }
            self.recognitionSeconds = prepared.recognitionSeconds

            controller.beginAgentUndoTransaction()
            let surface = ScreenshotCanvasAgentSurface(
                controller: controller,
                textItems: prepared.textItems,
                selection: prepared.selection,
                sessionID: sessionID
            )

            let prompts = Self.buildUnifiedPrompts(surface: surface, userPrompt: trimmed, history: priorHistory)
            let preference = self.effectivePreference(for: target, appState: appState)
            if let preference {
                var detailParts = [LocalAgentPreferenceDisplay.modelName(preference.model, options: self.cliModelOptions)]
                if target.supportsEffort {
                    detailParts.append(L("思考", "effort ") + LocalAgentPreferenceDisplay.effortName(preference.effort))
                }
                let detail = detailParts.joined(separator: " · ")
                self.liveStatusText = L("正在调用 \(target.displayName)（\(detail)）…", "Calling \(target.displayName) (\(detail))…")
            } else {
                self.liveStatusText = L("正在调用 \(target.displayName)…", "Calling \(target.displayName)…")
            }

            let request = LocalAgentTurnRequest(
                systemPrompt: prompts.systemPrompt,
                userPrompt: prompts.userPrompt,
                imagePNGData: needsImage ? prepared.imageData : nil,
                timeoutSeconds: 90
            ).applying(preference)

            let callStartedAt = Date()
            self.cliCallStartedAt = callStartedAt
            self.modelPhaseStartedAt = nil

            do {
                let result = try await LocalAgentRuntime.shared.run(target: target, request: request) { [weak self] event in
                    Task { @MainActor in
                        guard let self, controller.isAgentSessionActive(sessionID) else { return }
                        if event.marksModelPhaseStart, self.modelPhaseStartedAt == nil {
                            self.modelPhaseStartedAt = Date()
                        }
                        switch event {
                        case let .status(code):
                            if code == "reading_image" {
                                self.liveStatusText = L("\(target.displayName) 正在查看截图…", "\(target.displayName) is inspecting the screenshot…")
                            } else if code == "running_tool" {
                                self.liveStatusText = L("\(target.displayName) 正在调用工具…", "\(target.displayName) is running a tool…")
                            } else {
                                self.liveStatusText = L("\(target.displayName) 正在思考…", "\(target.displayName) is thinking…")
                            }
                        case let .textDelta(delta):
                            if !delta.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") {
                                self.livePreviewText += delta
                            }
                        case let .textSnapshot(snapshot):
                            let trimmedSnap = snapshot.trimmingCharacters(in: .whitespacesAndNewlines)
                            if trimmedSnap.hasPrefix("{") || trimmedSnap.hasPrefix("```") {
                                self.liveStatusText = L("\(target.displayName) 正在生成结果…", "\(target.displayName) is composing response…")
                            } else {
                                self.livePreviewText = trimmedSnap
                            }
                        case .finalText, .error, .completed:
                            break
                        }
                    }
                }

                guard !Task.isCancelled, controller.isAgentSessionActive(sessionID) else { return }
                let timing = result.timing.addingRecognition(prepared.recognitionSeconds)
                let plan = LocalAgentActionPlanParser.parse(result.text)

                var appliedCount = 0
                for action in plan.actions.prefix(24) {
                    try Task.checkCancellation()
                    let outcome = try await surface.invoke(tool: action.tool, argumentsJSON: action.argumentsJSON)
                    if outcome.didMutate && !outcome.isError {
                        appliedCount += 1
                    }
                }

                controller.commitAgentUndoTransaction(sessionID: sessionID)
                let replyText: String
                if !plan.message.isEmpty {
                    replyText = plan.message
                } else if appliedCount > 0 {
                    replyText = L("已按要求在画面上添加 \(appliedCount) 处标注。", "Added \(appliedCount) annotation(s) on the canvas.")
                } else {
                    replyText = result.text
                }
                self.messages.append(
                    CanvasAgentChatMessage(
                        role: .assistant,
                        text: replyText,
                        appliedActionCount: appliedCount,
                        isError: false,
                        engineName: target.displayName,
                        timing: timing
                    )
                )

                // 静默从悬停快捷栏触发时，完成后给出轻提示；若未产生任何标注且有文字回复则展开对话浮窗以免丢失内容。
                if !controller.isAgentDockPresented {
                    if appliedCount > 0 {
                        controller.statusMessage = L(
                            "\(target.displayName) 已完成 \(appliedCount) 处标注 · \(timing.detailedSummary)（⌘Z 撤销）",
                            "\(target.displayName) applied \(appliedCount) annotation(s) · \(timing.detailedSummary) (⌘Z to undo)"
                        )
                    } else if !replyText.isEmpty {
                        controller.isAgentDockPresented = true
                    }
                }
            } catch is CancellationError {
                if controller.isAgentSessionActive(sessionID) {
                    controller.commitAgentUndoTransaction(sessionID: sessionID)
                }
            } catch {
                if controller.isAgentSessionActive(sessionID) {
                    controller.rollbackEmptyAgentUndoTransaction(sessionID: sessionID)
                    let failEnd = Date()
                    let failTotal = max(0, failEnd.timeIntervalSince(callStartedAt))
                    let failTiming: LocalAgentTiming
                    if target.isCLI, let modelStart = self.modelPhaseStartedAt {
                        failTiming = LocalAgentTiming(
                            totalSeconds: failTotal,
                            invocationSeconds: max(0, modelStart.timeIntervalSince(callStartedAt)),
                            thinkingSeconds: max(0, failEnd.timeIntervalSince(modelStart))
                        )
                    } else {
                        failTiming = LocalAgentTiming(totalSeconds: failTotal)
                    }
                    let failTimingWithRecognition = failTiming.addingRecognition(prepared.recognitionSeconds)
                    self.messages.append(
                        CanvasAgentChatMessage(
                            role: .assistant,
                            text: error.localizedDescription,
                            appliedActionCount: 0,
                            isError: true,
                            engineName: target.displayName,
                            timing: failTimingWithRecognition
                        )
                    )
                    if !controller.isAgentDockPresented {
                        controller.isAgentDockPresented = true
                    }
                }
            }
        }
        activeTask = task
        controller.registerAgentDockTask(task)
    }

    private static func buildUnifiedPrompts(
        surface: ScreenshotCanvasAgentSurface,
        userPrompt: String,
        history: [CanvasAgentChatMessage]
    ) -> (systemPrompt: String, userPrompt: String) {
        let toolCatalog = surface.toolDefinitions.map { def in
            "- \(def.name): \(def.summary) schema=\(def.inputJSONSchema)"
        }.joined(separator: "\n")

        let systemPrompt = """
        You are PastePlus's built-in screenshot assistant. The user is viewing a desktop screenshot inside PastePlus.
        You handle BOTH:
        1. Questions about the screenshot (explain errors, summarize, translate, extract text/code).
        2. Direct canvas annotations (highlight boxes, spotlight, mosaic redaction, step stamps, arrows, text callouts).

        Coordinates use normalized top-left origin [0.0 ... 1.0]. When annotating text/emails/labels, prefer `targetText` or `targets` so PastePlus anchors directly to local OCR coordinates.

        Available canvas actions:
        \(toolCatalog)

        `lineWidth` is in screen points (1–20 or thin/medium/thick) and `fontSize` in points (10–72 or small/medium/large/xlarge); omit them to keep the user's current toolbar settings. `color` accepts names like red/blue/green/yellow/orange/purple/black/white or #RRGGBB.
        PastePlus draws every action itself after you reply. Do NOT run shell commands, write or edit files, or try to modify the screenshot image; you may only look at it.
        For redaction, put every sensitive OCR string into the `targets` array of a single `add_mosaic` action; use `rect` only for regions without OCR text (e.g. avatars, photos).

        Reply with a single JSON object (no extra text outside the JSON):
        {"message": "concise helpful answer or summary in the user's language", "actions": [{"tool": "tool_name", "arguments": { ... }}]}
        If the user only asks a question and no canvas drawing/redaction is needed, return `"actions": []` and put the full clear answer in `"message"`.
        """

        let sceneJSON = (try? JSONEncoder().encode(surface.currentSceneContext()))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"

        var userParts: [String] = ["Current Screenshot OCR & Annotations Context (JSON):\n\(sceneJSON)"]
        let recentTurns = history.suffix(6)
        if !recentTurns.isEmpty {
            let transcript = recentTurns.map { item in
                let prefix = item.role == .user ? "User" : "Assistant"
                return "\(prefix): \(item.text)"
            }.joined(separator: "\n")
            userParts.append("Recent Conversation:\n\(transcript)")
        }
        userParts.append("Current User Request:\n\(userPrompt)")
        return (systemPrompt, userParts.joined(separator: "\n\n"))
    }
}

// MARK: - Screenshot Canvas AI Prompt Dock

struct ScreenshotAgentPromptDockView: View {
    @ObservedObject var controller: ScreenshotCaptureController
    @ObservedObject var appState: AppState
    @ObservedObject var session: ScreenshotAgentSessionState
    let onOpenAgentSettings: () -> Void
    var width: CGFloat = 560
    /// 浮窗可用的最大高度（由外层按屏幕剩余空间计算），对话区据此收缩为滚动。
    var maxHeight: CGFloat = 520
    var onHeaderDrag: ((CGSize) -> Void)?
    var onHeaderDragEnded: (() -> Void)?

    @State private var promptText = ""
    @State private var copiedMessageID: UUID?
    @State private var conversationContentHeight: CGFloat = 0
    @FocusState private var promptFocused: Bool

    /// 标题栏、选项栏、输入框与内边距大约占用的高度。
    private static let chromeHeight: CGFloat = 182

    private var availableTargets: [LocalAgentTarget] {
        session.availableTargets(appState: appState)
    }

    private var activeTarget: LocalAgentTarget? {
        session.activeTarget(appState: appState)
    }

    private func effectivePreference(for target: LocalAgentTarget) -> LocalAgentCLIPreference? {
        session.effectivePreference(for: target, appState: appState)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            headerBar

            if let pending = session.pendingPrivacyEndpoint {
                privacyNoticeBar(pending)
            }

            if availableTargets.isEmpty {
                emptyTargetsBar
            } else {
                if !session.messages.isEmpty || session.isRunning {
                    conversationArea
                }
                quickActionsBar
                inputBar
                optionsBar
            }
        }
        .padding(12)
        .frame(width: width)
        .background(ScreenshotChromeBackground(shape: PanelChromeShape(role: .panel, corner: 12), nativeCornerRadius: 12))
        .overlay(
            PanelChromeBorder(
                role: .panel,
                color: ScreenshotToolbarChrome.panelStroke,
                calibrationColor: PanelDesign.accent,
                corner: 12
            )
            .allowsHitTesting(false)
        )
        .onAppear {
            promptFocused = true
            session.refreshInstalledCLIs(appState: appState)
            session.refreshModelOptions(for: activeTarget, appState: appState)
        }
        .onChange(of: appState.settings.customAgentDescriptors) { _, _ in
            session.refreshInstalledCLIs(appState: appState, force: true)
        }
        .onChange(of: activeTarget?.id) { _, _ in
            session.refreshModelOptions(for: activeTarget, appState: appState)
        }
    }

    private var headerDragGesture: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { value in onHeaderDrag?(value.translation) }
            .onEnded { _ in onHeaderDragEnded?() }
    }

    private dynamic var headerBar: ViewPart<some View> { ViewPart {
        HStack(spacing: 8) {
            Label(L("AI 助手", "AI Assistant"), appSymbol: "sparkles")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(PanelDesign.textPrimary)

            SettingsBetaBadge(compact: true)

            Text("⌘K")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(PanelDesign.textMuted)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(PanelDesign.bgHover)
                .clipShape(PanelChromeShape(role: .control, corner: 4))

            Spacer()

            if !session.messages.isEmpty && !session.isRunning {
                Button {
                    session.messages.removeAll()
                } label: {
                    Image(appSymbol: "trash", pointSize: 11)
                        .foregroundStyle(PanelDesign.textMuted)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("清空对话记录", "Clear Conversation"))
            }

            Button {
                controller.isAgentDockPresented = false
            } label: {
                Image(appSymbol: "xmark", pointSize: 11)
                    .foregroundStyle(PanelDesign.textSecondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("关闭（Esc）", "Close (Esc)"))
        }
        .contentShape(Rectangle())
        .gesture(headerDragGesture)
        .help(L("拖动标题栏可移动助手位置", "Drag the title bar to move the assistant"))
    } }

    // MARK: Engine / Model / Effort options

    private dynamic var optionsBar: ViewPart<some View> { ViewPart {
        HStack(spacing: 6) {
            engineMenu
            if let target = activeTarget, let preference = effectivePreference(for: target) {
                modelMenu(target: target, preference: preference)
                if target.supportsEffort {
                    effortMenu(target: target, preference: preference)
                }
            }
            Spacer(minLength: 4)
            if activeTarget?.supportsVision == true {
                Toggle(isOn: Binding(
                    get: { appState.settings.sendImageToAgent },
                    set: { newValue in appState.updateSettings { $0.sendImageToAgent = newValue } }
                )) {
                    Text(L("附带画面", "Include Image"))
                        .font(.system(size: 11))
                        .foregroundStyle(PanelDesign.textSecondary)
                }
                .toggleStyle(.checkbox)
                .help(L("把当前选区截图一并发送给 AI", "Send the current selection image to the AI"))
            }
        }
        .disabled(session.isRunning)
    } }

    private dynamic func optionMenuLabel(_ title: String, symbol: String) -> ViewPart<some View> { ViewPart {
        HStack(spacing: 4) {
            Image(appSymbol: symbol, pointSize: 10)
            Text(title)
                .lineLimit(1)
                .truncationMode(.tail)
            Image(appSymbol: "chevron.down", pointSize: 8)
                .foregroundStyle(PanelDesign.textMuted)
        }
        .font(.system(size: 11))
        .foregroundStyle(PanelDesign.textSecondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(PanelDesign.bgHover.opacity(0.7))
        .clipShape(PanelChromeShape(role: .control, corner: 6))
        .contentShape(Rectangle())
    } }

    private var engineMenu: some View {
        Menu {
            ForEach(availableTargets) { target in
                Button {
                    session.selectedTargetID = target.id
                    appState.updateSettings { $0.activeAgentProviderID = target.id }
                } label: {
                    if target.id == activeTarget?.id {
                        Label("\(target.displayName) · \(target.subtitle)", appSymbol: "checkmark")
                    } else {
                        Text("\(target.displayName) · \(target.subtitle)")
                    }
                }
            }
            Divider()
            Button(L("AI 设置…", "AI Settings…")) {
                controller.cancel()
                onOpenAgentSettings()
            }
        } label: {
            optionMenuLabel(activeTarget?.displayName ?? L("选择引擎", "Engine"), symbol: "cpu")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L("切换 AI 引擎（会记为默认）", "Switch AI engine (saved as default)"))
    }

    private dynamic func modelMenu(target: LocalAgentTarget, preference: LocalAgentCLIPreference) -> ViewPart<some View> { ViewPart {
        let choices = LocalAgentPreferenceDisplay.modelChoices(current: preference.model, options: session.cliModelOptions)
        return Menu {
            Button {
                session.sessionModelOverrides[target.id] = ""
            } label: {
                checkedLabel(LocalAgentPreferenceDisplay.followCLIDefault, checked: preference.model.isEmpty)
            }
            if !choices.isEmpty { Divider() }
            ForEach(choices) { option in
                Button {
                    session.sessionModelOverrides[target.id] = option.id
                } label: {
                    checkedLabel(option.displayName, checked: option.id == preference.model)
                }
            }
            saveAsDefaultButton(target: target, preference: preference)
        } label: {
            optionMenuLabel(
                LocalAgentPreferenceDisplay.modelName(preference.model, options: session.cliModelOptions),
                symbol: "sparkles"
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L("本次截图临时使用的模型", "Model for this capture"))
    } }

    private dynamic func effortMenu(target: LocalAgentTarget, preference: LocalAgentCLIPreference) -> ViewPart<some View> { ViewPart {
        Menu {
            Button {
                session.sessionEffortOverrides[target.id] = ""
            } label: {
                checkedLabel(LocalAgentPreferenceDisplay.followCLIDefault, checked: preference.effort.isEmpty)
            }
            Divider()
            ForEach(LocalAgentReasoningEffort.allCases, id: \.rawValue) { effort in
                Button {
                    session.sessionEffortOverrides[target.id] = effort.rawValue
                } label: {
                    checkedLabel(effort.displayName, checked: effort.rawValue == preference.effort)
                }
            }
            saveAsDefaultButton(target: target, preference: preference)
        } label: {
            optionMenuLabel(
                L("思考 ", "Effort ") + LocalAgentPreferenceDisplay.effortName(preference.effort),
                symbol: "brain"
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L("本次截图临时使用的思考强度", "Reasoning effort for this capture"))
    } }

    @ViewBuilder
    private func checkedLabel(_ title: String, checked: Bool) -> some View {
        if checked {
            Label(title, appSymbol: "checkmark")
        } else {
            Text(title)
        }
    }

    @ViewBuilder
    private func saveAsDefaultButton(target: LocalAgentTarget, preference: LocalAgentCLIPreference) -> some View {
        if let defaults = target.defaultPreference(in: appState.settings),
           defaults.model != preference.model || defaults.effort != preference.effort {
            Divider()
            Button(L("设为默认", "Save as Default")) {
                appState.updateLocalAgentCLIPreference(agentID: preference.agentID) {
                    $0.model = preference.model
                    $0.effort = preference.effort
                }
                session.sessionModelOverrides[target.id] = nil
                session.sessionEffortOverrides[target.id] = nil
            }
        }
    }

    private dynamic func privacyNoticeBar(_ pending: ModelEndpointConfiguration) -> ViewPart<some View> { ViewPart {
        HStack(spacing: 8) {
            Text(L(
                "首次使用远程模型「\(pending.name)」：启用「附带画面」会把当前截图发送到远程接口，可在右上角关闭或切换本机 CLI / Ollama。",
                "First remote call to \"\(pending.name)\": with Include Image on, this capture is sent to the configured endpoint."
            ))
            .font(.system(size: 11))
            .foregroundStyle(PanelDesign.textSecondary)
            .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 6)

            Button(L("了解并继续", "Continue")) {
                appState.updateSettings { $0.hasAcceptedRemoteAgentPrivacyNotice = true }
                session.pendingPrivacyEndpoint = nil
                let quickAction = session.pendingQuickAction
                session.pendingQuickAction = nil
                let typed = promptText
                if quickAction == nil {
                    promptText = ""
                }
                session.submit(
                    typedText: typed,
                    quickAction: quickAction,
                    skipPrivacyCheck: true,
                    controller: controller,
                    appState: appState
                )
            }
            .buttonStyle(CapsuleActionButtonStyle(isProminent: true))

            Button(L("取消", "Cancel")) {
                session.pendingPrivacyEndpoint = nil
                session.pendingQuickAction = nil
            }
            .buttonStyle(CapsuleActionButtonStyle(isProminent: false))
        }
        .padding(8)
        .background(PanelDesign.warning.opacity(0.12))
        .clipShape(PanelChromeShape(role: .control, corner: 8))
    } }

    private var emptyTargetsBar: some View {
        HStack(spacing: 8) {
            Text(L(
                "未检测到本机 CLI（Claude / Codex / Antigravity）或已配置模型端点，先在设置中查看即可使用。",
                "No local CLI (Claude / Codex / Antigravity) or model endpoint found. Open Settings to configure."
            ))
            .font(.system(size: 11.5))
            .foregroundStyle(PanelDesign.textMuted)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            Button(L("打开 AI 设置…", "Open AI Settings…")) {
                controller.cancel()
                onOpenAgentSettings()
            }
            .buttonStyle(CapsuleActionButtonStyle(isProminent: true))
        }
        .padding(.vertical, 2)
    }

    private dynamic var conversationArea: ViewPart<some View> { ViewPart {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(session.messages) { message in
                        messageRow(message)
                            .id(message.id)
                    }

                    if session.isRunning {
                        HStack(alignment: .top, spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                                .padding(.top, 1)
                            VStack(alignment: .leading, spacing: 3) {
                                if session.cliCallStartedAt == nil, let preparingSince = session.runStartedAt {
                                    // 调用模型前：截图文字识别阶段。
                                    TimelineView(.periodic(from: preparingSince, by: 1)) { context in
                                        let elapsed = max(0, context.date.timeIntervalSince(preparingSince))
                                        let status = LocalAgentTiming.recognitionStatusText
                                        HStack(spacing: 6) {
                                            Text(status)
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(PanelDesign.textSecondary)
                                                .lineLimit(1)
                                                .truncationMode(.tail)
                                                .help(status)
                                            Text(LocalAgentTiming.liveRecognitionSummary(elapsedSeconds: elapsed))
                                                .font(.system(size: 10.5).monospacedDigit())
                                                .foregroundStyle(PanelDesign.textMuted)
                                                .lineLimit(1)
                                        }
                                    }
                                } else {
                                    HStack(spacing: 6) {
                                        Text(session.liveStatusText ?? L("正在等待本机 Agent 响应…", "Waiting for local agent…"))
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(PanelDesign.textSecondary)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                        if let callOrigin = session.cliCallStartedAt {
                                            TimelineView(.periodic(from: callOrigin, by: 1)) { context in
                                                let callElapsed = max(0, context.date.timeIntervalSince(callOrigin))
                                                let recognition = session.recognitionSeconds ?? 0
                                                let inv = session.modelPhaseStartedAt.map { max(0, $0.timeIntervalSince(callOrigin)) }
                                                Text(LocalAgentTiming.liveSummary(
                                                    totalSeconds: callElapsed + recognition,
                                                    invocationSeconds: inv,
                                                    isCLI: session.activeTargetIsCLI,
                                                    recognitionSeconds: recognition
                                                ))
                                                .font(.system(size: 10.5).monospacedDigit())
                                                .foregroundStyle(PanelDesign.textMuted)
                                                .lineLimit(1)
                                            }
                                        }
                                    }
                                }
                                if !session.livePreviewText.isEmpty {
                                    Text(session.livePreviewText)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(PanelDesign.textPrimary.opacity(0.88))
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(8)
                        .background(PanelDesign.bgHover.opacity(0.6))
                        .clipShape(PanelChromeShape(role: .control, corner: 8))
                        .id("live-streaming-anchor")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { geometry in
                    geometry.size.height
                } action: { height in
                    conversationContentHeight = height
                }
            }
            .frame(height: min(max(conversationContentHeight, 36), conversationMaxHeight))
            .onChange(of: session.messages.count) { _, _ in
                if let lastID = session.messages.last?.id {
                    proxy.scrollTo(lastID, anchor: .bottom)
                }
            }
            .onChange(of: session.livePreviewText) { _, _ in
                proxy.scrollTo("live-streaming-anchor", anchor: .bottom)
            }
        }
    } }

    private var conversationMaxHeight: CGFloat {
        min(460, max(72, maxHeight - Self.chromeHeight))
    }

    private dynamic func messageRow(_ message: CanvasAgentChatMessage) -> ViewPart<some View> { ViewPart {
        Group {
            if message.role == .user {
                HStack {
                    Spacer(minLength: 48)
                    Text(message.text)
                        .font(.system(size: 11.5))
                        .foregroundStyle(PanelDesign.textPrimary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(PanelDesign.accent.opacity(0.16))
                        .clipShape(PanelChromeShape(role: .control, corner: 8))
                }
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    Text(message.text)
                        .font(.system(size: 11.5))
                        .foregroundStyle(message.isError ? PanelDesign.warning : PanelDesign.textPrimary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)

                    if message.appliedActionCount > 0 {
                        Text(L(
                            "已应用 \(message.appliedActionCount) 处标注（⌘Z 撤销）",
                            "Applied \(message.appliedActionCount) annotation(s) (⌘Z to undo)"
                        ))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(PanelDesign.accent)
                    }

                    if message.timing != nil || (!message.isError && !message.text.isEmpty) {
                        HStack(spacing: 8) {
                            if let timing = message.timing {
                                let prefix = message.engineName.map { "\($0) · " } ?? ""
                                let summary = prefix + timing.detailedSummary
                                Text(summary)
                                    .font(.system(size: 10.5).monospacedDigit())
                                    .foregroundStyle(PanelDesign.textMuted)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .help(summary)
                            }
                            Spacer(minLength: 6)
                            if !message.isError && !message.text.isEmpty {
                                Button {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(message.text, forType: .string)
                                    copiedMessageID = message.id
                                    Task { @MainActor in
                                        try? await Task.sleep(nanoseconds: 1_200_000_000)
                                        if copiedMessageID == message.id {
                                            copiedMessageID = nil
                                        }
                                    }
                                } label: {
                                    Label(
                                        copiedMessageID == message.id ? L("已复制", "Copied") : L("复制回复", "Copy"),
                                        appSymbol: copiedMessageID == message.id ? "checkmark" : "doc.on.doc"
                                    )
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(PanelDesign.textSecondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(8)
                .background(
                    message.isError
                        ? PanelDesign.warning.opacity(0.10)
                        : PanelDesign.bgHover.opacity(0.65)
                )
                .clipShape(PanelChromeShape(role: .control, corner: 8))
            }
        }
    } }

    private dynamic var quickActionsBar: ViewPart<some View> { ViewPart {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(CanvasAgentQuickAction.all) { action in
                    Button {
                        session.submit(
                            quickAction: action,
                            controller: controller,
                            appState: appState
                        )
                    } label: {
                        HStack(spacing: 4) {
                            Image(appSymbol: action.symbol, pointSize: 10)
                            Text(action.title)
                                .lineLimit(1)
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(PanelDesign.textPrimary.opacity(0.86))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(PanelDesign.accent.opacity(0.10))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(PanelDesign.accent.opacity(0.22), lineWidth: 0.5))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(action.prompt)
                }
            }
        }
        .disabled(session.isRunning)
        .opacity(session.isRunning ? 0.5 : 1)
    } }

    private dynamic var inputBar: ViewPart<some View> { ViewPart {
        HStack(spacing: 8) {
            TextField(
                L("直接提问或下达标注指令，例如：解释这个报错 / 给敏感信息打码", "Ask about this capture or request annotations, e.g. Explain error / Redact emails"),
                text: $promptText,
                axis: .vertical
            )
            .lineLimit(1...4)
            .textFieldStyle(.roundedBorder)
            .focused($promptFocused)
            .disabled(session.isRunning)
            .onSubmit {
                submitTypedPrompt()
            }

            if session.isRunning {
                Button(L("停止", "Stop")) {
                    session.cancel(controller: controller, appendMessage: true)
                }
                .buttonStyle(CapsuleActionButtonStyle(isProminent: false))
            } else {
                Button(L("发送", "Send")) {
                    submitTypedPrompt()
                }
                .buttonStyle(CapsuleActionButtonStyle(isProminent: true))
                .disabled(promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    } }

    private func submitTypedPrompt() {
        let typed = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return }
        promptText = ""
        session.submit(
            typedText: typed,
            controller: controller,
            appState: appState
        )
    }
}
