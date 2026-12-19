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

    var toolDefinitions: [AgentToolDefinition] {
        [
            AgentToolDefinition(
                name: "add_highlight_box",
                summary: "Draw a highlight rectangle around targetText (OCR match) or normalized rect [x,y,width,height].",
                inputJSONSchema: """
                {"type":"object","properties":{"targetText":{"type":"string"},"rect":{"type":"array","items":{"type":"number"}},"color":{"type":"string"}}}
                """,
                isReadOnly: false
            ),
            AgentToolDefinition(
                name: "add_spotlight",
                summary: "Add a translucent highlighter emphasis band over targetText or normalized rect [x,y,width,height].",
                inputJSONSchema: """
                {"type":"object","properties":{"targetText":{"type":"string"},"rect":{"type":"array","items":{"type":"number"}},"color":{"type":"string"},"opacity":{"type":"number"}}}
                """,
                isReadOnly: false
            ),
            AgentToolDefinition(
                name: "add_mosaic",
                summary: "Redact/pixelate sensitive text or UI regions matched by targetText, targets array, or normalized rect.",
                inputJSONSchema: """
                {"type":"object","properties":{"targetText":{"type":"string"},"targets":{"type":"array","items":{"type":"string"}},"rect":{"type":"array","items":{"type":"number"}}}}
                """,
                isReadOnly: false
            ),
            AgentToolDefinition(
                name: "add_step_stamp",
                summary: "Place a numbered step badge anchored next to targetText or at normalized coordinates x,y.",
                inputJSONSchema: """
                {"type":"object","properties":{"number":{"type":"integer"},"targetText":{"type":"string"},"x":{"type":"number"},"y":{"type":"number"},"color":{"type":"string"}}}
                """,
                isReadOnly: false
            ),
            AgentToolDefinition(
                name: "add_arrow",
                summary: "Draw an arrow from normalized [x,y] to [x,y].",
                inputJSONSchema: """
                {"type":"object","properties":{"from":{"type":"array","items":{"type":"number"}},"to":{"type":"array","items":{"type":"number"}},"color":{"type":"string"}},"required":["from","to"]}
                """,
                isReadOnly: false
            ),
            AgentToolDefinition(
                name: "add_text_callout",
                summary: "Add a text annotation near targetText or at normalized x,y.",
                inputJSONSchema: """
                {"type":"object","properties":{"text":{"type":"string"},"targetText":{"type":"string"},"x":{"type":"number"},"y":{"type":"number"},"color":{"type":"string"}},"required":["text"]}
                """,
                isReadOnly: false
            ),
            AgentToolDefinition(
                name: "clear_ai_annotations",
                summary: "Remove annotations previously created by AI in this screenshot session.",
                inputJSONSchema: """
                {"type":"object","properties":{}}
                """,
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
                lineWidthNormalized: 0.008,
                color: color
            )
            appendAnnotation(ann, to: controller)
            return AgentToolOutput(text: "Added highlight box.", didMutate: true)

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
                lineWidthNormalized: 0.018,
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
                lineWidthNormalized: 0.008,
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
            let w = min(0.45, max(0.08, Double(rawText.count) * 0.012))
            let ann = ScreenshotAnnotation(
                kind: .text,
                startX: x,
                startY: y,
                endX: min(1.0, x + w),
                endY: min(1.0, y + 0.04),
                lineWidthNormalized: 0.022,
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

    private func parseArgs(_ raw: String) -> [String: Any] {
        guard let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return dict
    }

    private func resolveRect(args: [String: Any]) -> [Double]? {
        if let target = (args["targetText"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !target.isEmpty,
           let match = cachedTextItems.first(where: { $0.text.localizedCaseInsensitiveContains(target) }) {
            let padX = min(0.012, match.rect[2] * 0.15)
            let padY = min(0.012, match.rect[3] * 0.25)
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

// MARK: - Prompt Runner Selection

enum CanvasAgentRunnerChoice: Identifiable, Equatable {
    case endpoint(ModelEndpointConfiguration)
    case headlessCLI(AgentDescriptor)

    var id: String {
        switch self {
        case let .endpoint(config): return "endpoint:\(config.id)"
        case let .headlessCLI(agent): return "cli:\(agent.id)"
        }
    }

    var title: String {
        switch self {
        case let .endpoint(config):
            let model = config.modelIdentifier.isEmpty ? config.name : config.modelIdentifier
            return "\(config.name) · \(model)"
        case let .headlessCLI(agent):
            return "\(agent.displayName) (CLI)"
        }
    }
}

// MARK: - Screenshot Canvas AI Prompt Dock

struct ScreenshotAgentPromptDockView: View {
    @ObservedObject var controller: ScreenshotCaptureController
    @ObservedObject var appState: AppState
    let onOpenAgentSettings: () -> Void

    @State private var promptText = ""
    @State private var isRunning = false
    @State private var feedbackMessage: String?
    @State private var feedbackIsError = false
    @State private var selectedChoiceID: String = ""
    @State private var pendingPrivacyEndpoint: ModelEndpointConfiguration?
    @State private var cachedHeadlessAgents: [AgentDescriptor] = []
    @State private var activeTask: Task<Void, Never>?
    @FocusState private var promptFocused: Bool

    private var availableChoices: [CanvasAgentRunnerChoice] {
        var list = appState.settings.agentEndpoints.map { CanvasAgentRunnerChoice.endpoint($0) }
        list.append(contentsOf: cachedHeadlessAgents.map { CanvasAgentRunnerChoice.headlessCLI($0) })
        return list
    }

    private var activeChoice: CanvasAgentRunnerChoice? {
        let choices = availableChoices
        if !selectedChoiceID.isEmpty,
           let matched = choices.first(where: { $0.id == selectedChoiceID }) {
            return matched
        }
        if !appState.settings.activeAgentProviderID.isEmpty,
           let activeEP = choices.first(where: { $0.id == "endpoint:\(appState.settings.activeAgentProviderID)" }) {
            return activeEP
        }
        return choices.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label(L("AI 画面助手", "AI Canvas Assistant"), appSymbol: "sparkles")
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

                if !availableChoices.isEmpty {
                    Picker("", selection: Binding(
                        get: { activeChoice?.id ?? "" },
                        set: { selectedChoiceID = $0 }
                    )) {
                        ForEach(availableChoices) { choice in
                            Text(choice.title).tag(choice.id)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 185)
                }

                if case .endpoint = activeChoice {
                    Toggle(isOn: Binding(
                        get: { appState.settings.sendImageToAgent },
                        set: { newValue in appState.updateSettings { $0.sendImageToAgent = newValue } }
                    )) {
                        Text(L("附带画面", "Include Image"))
                            .font(.system(size: 11))
                    }
                    .toggleStyle(.checkbox)
                }

                Button {
                    cancelActiveTask()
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

            if let pending = pendingPrivacyEndpoint {
                HStack(spacing: 8) {
                    Text(L(
                        "首次使用远程模型「\(pending.name)」：启用「附带画面」会把当前截图发送到远程接口，可在右上角关闭或改用本机 Ollama。",
                        "First remote call to \"\(pending.name)\": with Include Image on, this capture is sent to the configured endpoint."
                    ))
                    .font(.system(size: 11))
                    .foregroundStyle(PanelDesign.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 6)

                    Button(L("了解并继续", "Continue")) {
                        appState.updateSettings { $0.hasAcceptedRemoteAgentPrivacyNotice = true }
                        pendingPrivacyEndpoint = nil
                        submitPrompt(skipPrivacyCheck: true)
                    }
                    .buttonStyle(CapsuleActionButtonStyle(isProminent: true))

                    Button(L("取消", "Cancel")) {
                        pendingPrivacyEndpoint = nil
                    }
                    .buttonStyle(CapsuleActionButtonStyle(isProminent: false))
                }
                .padding(8)
                .background(PanelDesign.warning.opacity(0.12))
                .clipShape(PanelChromeShape(role: .control, corner: 8))
            }

            if availableChoices.isEmpty {
                HStack(spacing: 8) {
                    Text(L("尚未配置模型端点或检测到本机 CLI Agent，先在设置中配置即可使用。", "Configure a model endpoint or local CLI agent in Settings to get started."))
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
            } else {
                HStack(spacing: 8) {
                    TextField(
                        L("例如：给报错位置加红框标步骤，把账号邮箱打码", "e.g. Highlight error, add steps, redact emails"),
                        text: $promptText
                    )
                    .textFieldStyle(.roundedBorder)
                    .focused($promptFocused)
                    .disabled(isRunning)
                    .onSubmit {
                        submitPrompt(skipPrivacyCheck: false)
                    }

                    if isRunning {
                        ProgressView()
                            .controlSize(.small)
                        Button(L("停止", "Stop")) {
                            cancelActiveTask()
                            feedbackIsError = false
                            feedbackMessage = L("已取消本次 AI 处理。", "Canceled AI request.")
                        }
                        .buttonStyle(CapsuleActionButtonStyle(isProminent: false))
                    } else {
                        Button(L("执行", "Run")) {
                            submitPrompt(skipPrivacyCheck: false)
                        }
                        .buttonStyle(CapsuleActionButtonStyle(isProminent: true))
                        .disabled(promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                if let feedbackMessage {
                    Text(feedbackMessage)
                        .font(.system(size: 11))
                        .foregroundStyle(feedbackIsError ? PanelDesign.warning : PanelDesign.textSecondary)
                        .lineLimit(2)
                }
            }
        }
        .padding(12)
        .frame(width: 540)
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
            refreshHeadlessChoices()
        }
        .onChange(of: appState.settings.customAgentDescriptors) { _, _ in
            refreshHeadlessChoices()
        }
        .onDisappear {
            cancelActiveTask()
        }
    }

    private func cancelActiveTask() {
        activeTask?.cancel()
        activeTask = nil
        controller.cancelAgentDockTask()
        isRunning = false
    }

    private func refreshHeadlessChoices() {
        let custom = appState.settings.customAgentDescriptors
        Task {
            let discovered = await Task.detached(priority: .utility) {
                HeadlessCLIAgentRunner.availableHeadlessAgents(custom: custom).map(\.descriptor)
            }.value
            guard !Task.isCancelled else { return }
            cachedHeadlessAgents = discovered
        }
    }

    private func submitPrompt(skipPrivacyCheck: Bool) {
        let trimmed = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isRunning, let choice = activeChoice else { return }

        if case let .endpoint(config) = choice,
           !skipPrivacyCheck,
           !appState.settings.hasAcceptedRemoteAgentPrivacyNotice,
           let url = URL(string: config.baseURL),
           let host = url.host,
           !ModelEndpointPolicy.isLoopbackHost(host) {
            pendingPrivacyEndpoint = config
            return
        }

        let sessionID = controller.captureSessionID
        guard controller.isAgentSessionActive(sessionID) else { return }

        isRunning = true
        feedbackMessage = nil
        feedbackIsError = false
        activeTask?.cancel()

        let needsImage: Bool
        switch choice {
        case let .endpoint(config):
            needsImage = appState.settings.sendImageToAgent && (config.supportsVision != false)
        case .headlessCLI:
            needsImage = false
        }
        let maxEdge = appState.settings.agentImageMaxPixelEdge

        let task = Task { @MainActor in
            defer {
                activeTask = nil
                isRunning = false
            }
            guard controller.isAgentSessionActive(sessionID),
                  let prepared = await controller.prepareAgentSurfacePayload(
                      includeImage: needsImage,
                      maxPixelEdge: maxEdge
                  ) else {
                guard !Task.isCancelled else { return }
                feedbackIsError = true
                feedbackMessage = L("请先框选截图区域。", "Select a screenshot region first.")
                return
            }

            guard !Task.isCancelled, controller.isAgentSessionActive(sessionID) else {
                return
            }

            controller.beginAgentUndoTransaction()
            let surface = ScreenshotCanvasAgentSurface(
                controller: controller,
                textItems: prepared.textItems,
                selection: prepared.selection,
                sessionID: sessionID
            )

            do {
                switch choice {
                case let .endpoint(config):
                    let summary = try await ModelChatClient.shared.runSurfaceTask(
                        surface: surface,
                        userPrompt: trimmed,
                        endpoint: config,
                        sendImage: needsImage,
                        imageData: prepared.imageData
                    )
                    guard controller.isAgentSessionActive(sessionID) else { return }
                    controller.commitAgentUndoTransaction(sessionID: sessionID)
                    promptText = ""
                    feedbackIsError = false
                    feedbackMessage = summary.appliedToolCount > 0
                        ? "\(summary.assistantMessage) \(L("（可按 ⌘Z 撤销）", "(⌘Z to undo)"))"
                        : summary.assistantMessage

                case let .headlessCLI(descriptor):
                    let reply = try await HeadlessCLIAgentRunner.run(
                        agentID: descriptor.id,
                        prompt: trimmed,
                        surface: surface,
                        customAgents: appState.settings.customAgentDescriptors
                    )
                    guard controller.isAgentSessionActive(sessionID) else { return }
                    controller.commitAgentUndoTransaction(sessionID: sessionID)
                    promptText = ""
                    feedbackIsError = false
                    feedbackMessage = reply
                }
            } catch is CancellationError {
                if controller.isAgentSessionActive(sessionID) {
                    controller.commitAgentUndoTransaction(sessionID: sessionID)
                }
            } catch {
                if controller.isAgentSessionActive(sessionID) {
                    controller.rollbackEmptyAgentUndoTransaction(sessionID: sessionID)
                    feedbackIsError = true
                    feedbackMessage = error.localizedDescription
                }
            }
        }
        activeTask = task
        controller.registerAgentDockTask(task)
    }
}
