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
    private let sceneSize: [Double]
    private var cachedTextItems: [AgentSceneTextItem]
    private var aiCreatedAnnotationIDs: Set<UUID> = []

    init(
        controller: ScreenshotCaptureController,
        croppedImage: CGImage?,
        selection: ScreenshotRect
    ) {
        self.controller = controller
        self.sceneSize = [max(1, Double(selection.width)), max(1, Double(selection.height))]
        if let croppedImage {
            let boxes = AgentRuntimeHost.recognizeTextBoxes(in: croppedImage)
            self.cachedTextItems = boxes.enumerated().map { idx, entry in
                AgentSceneTextItem(
                    id: "t\(idx)",
                    text: entry.text,
                    rect: [
                        Double(entry.box.minX),
                        Double(entry.box.minY),
                        Double(entry.box.width),
                        Double(entry.box.height)
                    ]
                )
            }
        } else {
            self.cachedTextItems = []
        }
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
        guard let controller else {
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
            let opacity = (args["opacity"] as? Double) ?? 0.35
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
            var added = 0
            for target in targets {
                for match in cachedTextItems where match.text.localizedCaseInsensitiveContains(target) {
                    let ann = ScreenshotAnnotation(
                        kind: .mosaic,
                        startX: max(0, match.rect[0] - 0.006),
                        startY: max(0, match.rect[1] - 0.006),
                        endX: min(1, match.rect[0] + match.rect[2] + 0.006),
                        endY: min(1, match.rect[1] + match.rect[3] + 0.006),
                        lineWidthNormalized: 0.02,
                        color: .red
                    )
                    appendAnnotation(ann, to: controller)
                    added += 1
                }
            }
            if added == 0, let rect = parseNumericRect(args["rect"]) {
                let ann = ScreenshotAnnotation(
                    kind: .mosaic,
                    startX: rect[0],
                    startY: rect[1],
                    endX: rect[0] + rect[2],
                    endY: rect[1] + rect[3],
                    lineWidthNormalized: 0.02,
                    color: .red
                )
                appendAnnotation(ann, to: controller)
                added = 1
            }
            guard added > 0 else {
                return AgentToolOutput(text: "No matching target found for mosaic.", isError: true)
            }
            return AgentToolOutput(text: "Applied \(added) mosaic redaction(s).", didMutate: true)

        case "add_step_stamp":
            let stepNum = (args["number"] as? Int) ?? 1
            let x: Double
            let y: Double
            if let rect = resolveRect(args: args) {
                x = max(0.02, min(0.98, rect[0] - 0.02))
                y = rect[1] + rect[3] * 0.5
            } else if let rawX = args["x"] as? Double, let rawY = args["y"] as? Double {
                x = rawX
                y = rawY
            } else {
                return AgentToolOutput(text: "Provide targetText or x/y coordinates.", isError: true)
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
            guard let fromArr = args["from"] as? [Double], fromArr.count >= 2,
                  let toArr = args["to"] as? [Double], toArr.count >= 2 else {
                return AgentToolOutput(text: "from and to must be [x,y] arrays.", isError: true)
            }
            let ann = ScreenshotAnnotation(
                kind: .arrow,
                startX: fromArr[0],
                startY: fromArr[1],
                endX: toArr[0],
                endY: toArr[1],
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
                x = (args["x"] as? Double) ?? 0.1
                y = (args["y"] as? Double) ?? 0.1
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
            let removed = controller.removeAgentCreatedAnnotations(ids: aiCreatedAnnotationIDs)
            aiCreatedAnnotationIDs.removeAll()
            return AgentToolOutput(text: "Cleared \(removed) AI annotation(s).", didMutate: removed > 0)

        default:
            return AgentToolOutput(text: "Unknown tool: \(tool)", isError: true)
        }
    }

    private func appendAnnotation(_ annotation: ScreenshotAnnotation, to controller: ScreenshotCaptureController) {
        aiCreatedAnnotationIDs.insert(annotation.id)
        controller.appendAgentAnnotation(annotation)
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

    private func parseNumericRect(_ value: Any?) -> [Double]? {
        if let arr = value as? [Double], arr.count >= 4 {
            return [arr[0], arr[1], max(0.01, arr[2]), max(0.01, arr[3])]
        }
        if let arr = value as? [NSNumber], arr.count >= 4 {
            let vals = arr.map(\.doubleValue)
            return [vals[0], vals[1], max(0.01, vals[2]), max(0.01, vals[3])]
        }
        return nil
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
    @FocusState private var promptFocused: Bool

    private var availableChoices: [CanvasAgentRunnerChoice] {
        var list = appState.settings.agentEndpoints.map { CanvasAgentRunnerChoice.endpoint($0) }
        let headless = HeadlessCLIAgentRunner.availableHeadlessAgents(custom: appState.settings.customAgentDescriptors)
        list.append(contentsOf: headless.map { CanvasAgentRunnerChoice.headlessCLI($0.descriptor) })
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
                Label(L("AI 画面助手", "AI Canvas Assistant"), systemImage: "sparkles")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(PanelDesign.textPrimary)

                Text("⌘K")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(PanelDesign.textMuted)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(PanelDesign.bgHover)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))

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
                    .frame(maxWidth: 190)
                }

                Toggle(isOn: Binding(
                    get: { appState.settings.sendImageToAgent },
                    set: { newValue in appState.updateSettings { $0.sendImageToAgent = newValue } }
                )) {
                    Text(L("附带画面", "Include Image"))
                        .font(.system(size: 11))
                }
                .toggleStyle(.checkbox)

                Button {
                    controller.isAgentDockPresented = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(PanelDesign.textSecondary)
                }
                .buttonStyle(.plain)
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
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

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
                } else {
                    Button(L("执行", "Run")) {
                        submitPrompt(skipPrivacyCheck: false)
                    }
                    .buttonStyle(CapsuleActionButtonStyle(isProminent: true))
                    .disabled(promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            if availableChoices.isEmpty {
                HStack(spacing: 6) {
                    Text(L("尚未配置模型端点或无头 CLI 工具。", "No model endpoint or CLI agent detected yet."))
                        .font(.system(size: 11))
                        .foregroundStyle(PanelDesign.textMuted)
                    Button(L("去设置配置…", "Open AI Settings…")) {
                        controller.cancel()
                        onOpenAgentSettings()
                    }
                    .font(.system(size: 11, weight: .medium))
                    .buttonStyle(.link)
                }
            } else if let feedbackMessage {
                Text(feedbackMessage)
                    .font(.system(size: 11))
                    .foregroundStyle(feedbackIsError ? PanelDesign.warning : PanelDesign.textSecondary)
                    .lineLimit(2)
            }
        }
        .padding(12)
        .frame(width: 520)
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

        isRunning = true
        feedbackMessage = nil
        feedbackIsError = false

        Task { @MainActor in
            defer { isRunning = false }
            guard let context = controller.makeAgentSurfaceContext() else {
                feedbackIsError = true
                feedbackMessage = L("请先框选截图区域。", "Select a screenshot region first.")
                return
            }

            controller.beginAgentUndoTransaction()
            let surface = ScreenshotCanvasAgentSurface(
                controller: controller,
                croppedImage: context.croppedImage,
                selection: context.selection
            )

            do {
                switch choice {
                case let .endpoint(config):
                    let imageData: Data? = appState.settings.sendImageToAgent
                        ? context.croppedPNGData.map {
                            AgentOutboundService.downscalePNGIfNeeded(
                                $0,
                                maxPixelEdge: appState.settings.agentImageMaxPixelEdge
                            )
                        }
                        : nil
                    let summary = try await ModelChatClient.shared.runSurfaceTask(
                        surface: surface,
                        userPrompt: trimmed,
                        endpoint: config,
                        sendImage: appState.settings.sendImageToAgent,
                        imageData: imageData
                    )
                    controller.commitAgentUndoTransaction()
                    feedbackIsError = false
                    feedbackMessage = summary.assistantMessage

                case let .headlessCLI(descriptor):
                    let reply = try await HeadlessCLIAgentRunner.run(
                        agentID: descriptor.id,
                        prompt: trimmed,
                        surface: surface,
                        customAgents: appState.settings.customAgentDescriptors
                    )
                    controller.commitAgentUndoTransaction()
                    feedbackIsError = false
                    feedbackMessage = reply
                }
            } catch {
                controller.rollbackEmptyAgentUndoTransaction()
                feedbackIsError = true
                feedbackMessage = error.localizedDescription
            }
        }
    }
}
