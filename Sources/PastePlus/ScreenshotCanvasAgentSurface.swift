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

// MARK: - Screenshot Canvas Chat Message

private struct CanvasAgentChatMessage: Identifiable, Equatable {
    enum Role {
        case user
        case assistant
    }

    let id = UUID()
    let role: Role
    let text: String
    let appliedActionCount: Int
    let isError: Bool
}

// MARK: - Screenshot Canvas AI Prompt Dock

struct ScreenshotAgentPromptDockView: View {
    @ObservedObject var controller: ScreenshotCaptureController
    @ObservedObject var appState: AppState
    let onOpenAgentSettings: () -> Void
    var width: CGFloat = 560
    /// 浮窗可用的最大高度（由外层按屏幕剩余空间计算），对话区据此收缩为滚动。
    var maxHeight: CGFloat = 520
    var onHeaderDrag: ((CGSize) -> Void)?
    var onHeaderDragEnded: (() -> Void)?

    @State private var promptText = ""
    @State private var isRunning = false
    @State private var liveStatusText: String?
    @State private var livePreviewText: String = ""
    @State private var messages: [CanvasAgentChatMessage] = []
    @State private var copiedMessageID: UUID?
    @State private var selectedTargetID: String = ""
    @State private var pendingPrivacyEndpoint: ModelEndpointConfiguration?
    @State private var cachedInstalledCLIs: [AgentDescriptor] = []
    @State private var activeTask: Task<Void, Never>?
    @State private var conversationContentHeight: CGFloat = 0
    @State private var runStartedAt: Date?
    @State private var cliModelOptions: [LocalAgentModelOption] = []
    /// 仅在本次截图会话内生效的临时模型/思考强度（按引擎 ID 记录），默认值来自设置。
    @State private var sessionModelOverrides: [String: String] = [:]
    @State private var sessionEffortOverrides: [String: String] = [:]
    @FocusState private var promptFocused: Bool

    /// 标题栏、选项栏、输入框与内边距大约占用的高度。
    private static let chromeHeight: CGFloat = 150

    private func effectivePreference(for target: LocalAgentTarget) -> LocalAgentCLIPreference? {
        guard let defaults = target.defaultPreference(in: appState.settings) else { return nil }
        return LocalAgentCLIPreference(
            agentID: defaults.agentID,
            model: sessionModelOverrides[target.id] ?? defaults.model,
            effort: target.supportsEffort ? (sessionEffortOverrides[target.id] ?? defaults.effort) : ""
        )
    }

    private var availableTargets: [LocalAgentTarget] {
        LocalAgentRuntime.shared.availableTargets(
            settings: appState.settings,
            installedCLIs: cachedInstalledCLIs
        )
    }

    private var activeTarget: LocalAgentTarget? {
        let targets = availableTargets
        if !selectedTargetID.isEmpty,
           let matched = targets.first(where: { $0.id == selectedTargetID }) {
            return matched
        }
        return LocalAgentRuntime.shared.resolveDefaultTarget(
            settings: appState.settings,
            installedCLIs: cachedInstalledCLIs
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            headerBar

            if let pending = pendingPrivacyEndpoint {
                privacyNoticeBar(pending)
            }

            if availableTargets.isEmpty {
                emptyTargetsBar
            } else {
                if !messages.isEmpty || isRunning {
                    conversationArea
                }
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
            refreshInstalledCLIs()
        }
        .onChange(of: appState.settings.customAgentDescriptors) { _, _ in
            refreshInstalledCLIs()
        }
        .onChange(of: controller.captureSessionID) { _, _ in
            messages.removeAll()
            liveStatusText = nil
            livePreviewText = ""
        }
        .onDisappear {
            cancelActiveTask()
        }
        .task(id: activeTarget?.id) {
            cliModelOptions = []
            guard case let .cli(descriptor) = activeTarget else { return }
            let options = await LocalAgentRuntime.shared.modelOptions(for: descriptor)
            guard !Task.isCancelled else { return }
            cliModelOptions = options
            appState.applySuggestedLocalAgentModelIfNeeded(agentID: descriptor.id, options: options)
        }
    }

    private var headerDragGesture: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { value in onHeaderDrag?(value.translation) }
            .onEnded { _ in onHeaderDragEnded?() }
    }

    private var headerBar: some View {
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

            if !messages.isEmpty && !isRunning {
                Button {
                    messages.removeAll()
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
        .contentShape(Rectangle())
        .gesture(headerDragGesture)
        .help(L("拖动标题栏可移动助手位置", "Drag the title bar to move the assistant"))
    }

    // MARK: Engine / Model / Effort options

    private var optionsBar: some View {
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
        .disabled(isRunning)
    }

    private func optionMenuLabel(_ title: String, symbol: String) -> some View {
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
    }

    private var engineMenu: some View {
        Menu {
            ForEach(availableTargets) { target in
                Button {
                    selectedTargetID = target.id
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

    private func modelMenu(target: LocalAgentTarget, preference: LocalAgentCLIPreference) -> some View {
        let choices = LocalAgentPreferenceDisplay.modelChoices(current: preference.model, options: cliModelOptions)
        return Menu {
            Button {
                sessionModelOverrides[target.id] = ""
            } label: {
                checkedLabel(LocalAgentPreferenceDisplay.followCLIDefault, checked: preference.model.isEmpty)
            }
            if !choices.isEmpty { Divider() }
            ForEach(choices) { option in
                Button {
                    sessionModelOverrides[target.id] = option.id
                } label: {
                    checkedLabel(option.displayName, checked: option.id == preference.model)
                }
            }
            saveAsDefaultButton(target: target, preference: preference)
        } label: {
            optionMenuLabel(
                LocalAgentPreferenceDisplay.modelName(preference.model, options: cliModelOptions),
                symbol: "sparkles"
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L("本次截图临时使用的模型", "Model for this capture"))
    }

    private func effortMenu(target: LocalAgentTarget, preference: LocalAgentCLIPreference) -> some View {
        Menu {
            Button {
                sessionEffortOverrides[target.id] = ""
            } label: {
                checkedLabel(LocalAgentPreferenceDisplay.followCLIDefault, checked: preference.effort.isEmpty)
            }
            Divider()
            ForEach(LocalAgentReasoningEffort.allCases, id: \.rawValue) { effort in
                Button {
                    sessionEffortOverrides[target.id] = effort.rawValue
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
    }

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
                sessionModelOverrides[target.id] = nil
                sessionEffortOverrides[target.id] = nil
            }
        }
    }

    private func privacyNoticeBar(_ pending: ModelEndpointConfiguration) -> some View {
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

    private var conversationArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(messages) { message in
                        messageRow(message)
                            .id(message.id)
                    }

                    if isRunning {
                        HStack(alignment: .top, spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                                .padding(.top, 1)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(liveStatusText ?? L("正在等待本机 Agent 响应…", "Waiting for local agent…"))
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(PanelDesign.textSecondary)
                                    if let runStartedAt {
                                        TimelineView(.periodic(from: runStartedAt, by: 1)) { context in
                                            Text("\(Int(context.date.timeIntervalSince(runStartedAt)))s")
                                                .font(.system(size: 10.5, design: .monospaced))
                                                .foregroundStyle(PanelDesign.textMuted)
                                        }
                                    }
                                }
                                if !livePreviewText.isEmpty {
                                    Text(livePreviewText)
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
            .onChange(of: messages.count) { _, _ in
                if let lastID = messages.last?.id {
                    proxy.scrollTo(lastID, anchor: .bottom)
                }
            }
            .onChange(of: livePreviewText) { _, _ in
                proxy.scrollTo("live-streaming-anchor", anchor: .bottom)
            }
        }
    }

    private var conversationMaxHeight: CGFloat {
        min(460, max(72, maxHeight - Self.chromeHeight))
    }

    private func messageRow(_ message: CanvasAgentChatMessage) -> some View {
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

                    HStack(spacing: 8) {
                        if message.appliedActionCount > 0 {
                            Text(L(
                                "已应用 \(message.appliedActionCount) 处标注（⌘Z 撤销）",
                                "Applied \(message.appliedActionCount) annotation(s) (⌘Z to undo)"
                            ))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(PanelDesign.accent)
                        }
                        Spacer()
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
                .padding(8)
                .background(
                    message.isError
                        ? PanelDesign.warning.opacity(0.10)
                        : PanelDesign.bgHover.opacity(0.65)
                )
                .clipShape(PanelChromeShape(role: .control, corner: 8))
            }
        }
    }

    private var inputBar: some View {
        HStack(spacing: 8) {
            TextField(
                L("直接提问或下达标注指令，例如：解释这个报错 / 给敏感信息打码", "Ask about this capture or request annotations, e.g. Explain error / Redact emails"),
                text: $promptText,
                axis: .vertical
            )
            .lineLimit(1...4)
            .textFieldStyle(.roundedBorder)
            .focused($promptFocused)
            .disabled(isRunning)
            .onSubmit {
                submitPrompt(skipPrivacyCheck: false)
            }

            if isRunning {
                Button(L("停止", "Stop")) {
                    cancelActiveTask()
                    messages.append(
                        CanvasAgentChatMessage(
                            role: .assistant,
                            text: L("已取消本次处理。", "Canceled request."),
                            appliedActionCount: 0,
                            isError: false
                        )
                    )
                }
                .buttonStyle(CapsuleActionButtonStyle(isProminent: false))
            } else {
                Button(L("发送", "Send")) {
                    submitPrompt(skipPrivacyCheck: false)
                }
                .buttonStyle(CapsuleActionButtonStyle(isProminent: true))
                .disabled(promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func cancelActiveTask() {
        activeTask?.cancel()
        activeTask = nil
        controller.cancelAgentDockTask()
        isRunning = false
        liveStatusText = nil
        livePreviewText = ""
    }

    private func refreshInstalledCLIs() {
        let custom = appState.settings.customAgentDescriptors
        Task {
            let discovered = await Task.detached(priority: .utility) {
                _ = LoginShellEnvironment.shared.environment()
                return LocalAgentRuntime.shared.installedSupportedCLIs(custom: custom)
            }.value
            guard !Task.isCancelled else { return }
            cachedInstalledCLIs = discovered
        }
    }

    private func buildUnifiedPrompts(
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

    private func submitPrompt(skipPrivacyCheck: Bool) {
        let trimmed = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isRunning, let target = activeTarget else { return }

        if case let .endpoint(config) = target,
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

        let priorHistory = messages
        messages.append(
            CanvasAgentChatMessage(role: .user, text: trimmed, appliedActionCount: 0, isError: false)
        )
        promptText = ""
        isRunning = true
        runStartedAt = Date()
        liveStatusText = L("正在准备截图与文字上下文…", "Preparing screenshot & OCR context…")
        livePreviewText = ""
        activeTask?.cancel()

        let needsImage = appState.settings.sendImageToAgent && target.supportsVision
        let maxEdge = appState.settings.agentImageMaxPixelEdge

        let task = Task { @MainActor in
            defer {
                activeTask = nil
                runStartedAt = nil
                isRunning = false
                liveStatusText = nil
                livePreviewText = ""
            }
            guard controller.isAgentSessionActive(sessionID),
                  let prepared = await controller.prepareAgentSurfacePayload(
                      includeImage: needsImage,
                      maxPixelEdge: maxEdge
                  ) else {
                guard !Task.isCancelled else { return }
                messages.append(
                    CanvasAgentChatMessage(
                        role: .assistant,
                        text: L("请先框选截图区域。", "Select a screenshot region first."),
                        appliedActionCount: 0,
                        isError: true
                    )
                )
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

            let prompts = buildUnifiedPrompts(surface: surface, userPrompt: trimmed, history: priorHistory)
            let preference = effectivePreference(for: target)
            if let preference {
                var detailParts = [LocalAgentPreferenceDisplay.modelName(preference.model, options: cliModelOptions)]
                if target.supportsEffort {
                    detailParts.append(L("思考", "effort ") + LocalAgentPreferenceDisplay.effortName(preference.effort))
                }
                let detail = detailParts.joined(separator: " · ")
                liveStatusText = L("正在调用 \(target.displayName)（\(detail)）…", "Calling \(target.displayName) (\(detail))…")
            } else {
                liveStatusText = L("正在调用 \(target.displayName)…", "Calling \(target.displayName)…")
            }

            let request = LocalAgentTurnRequest(
                systemPrompt: prompts.systemPrompt,
                userPrompt: prompts.userPrompt,
                imagePNGData: needsImage ? prepared.imageData : nil,
                timeoutSeconds: 90
            ).applying(preference)

            do {
                let result = try await LocalAgentRuntime.shared.run(target: target, request: request) { event in
                    Task { @MainActor in
                        guard controller.isAgentSessionActive(sessionID) else { return }
                        switch event {
                        case let .status(code):
                            if code == "reading_image" {
                                liveStatusText = L("\(target.displayName) 正在查看截图…", "\(target.displayName) is inspecting the screenshot…")
                            } else if code == "running_tool" {
                                liveStatusText = L("\(target.displayName) 正在调用工具…", "\(target.displayName) is running a tool…")
                            } else {
                                liveStatusText = L("\(target.displayName) 正在思考…", "\(target.displayName) is thinking…")
                            }
                        case let .textDelta(delta):
                            if !delta.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") {
                                livePreviewText += delta
                            }
                        case let .textSnapshot(snapshot):
                            let trimmedSnap = snapshot.trimmingCharacters(in: .whitespacesAndNewlines)
                            if trimmedSnap.hasPrefix("{") || trimmedSnap.hasPrefix("```") {
                                liveStatusText = L("\(target.displayName) 正在生成结果…", "\(target.displayName) is composing response…")
                            } else {
                                livePreviewText = trimmedSnap
                            }
                        case .finalText, .error, .completed:
                            break
                        }
                    }
                }

                guard !Task.isCancelled, controller.isAgentSessionActive(sessionID) else { return }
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
                messages.append(
                    CanvasAgentChatMessage(
                        role: .assistant,
                        text: replyText,
                        appliedActionCount: appliedCount,
                        isError: false
                    )
                )
            } catch is CancellationError {
                if controller.isAgentSessionActive(sessionID) {
                    controller.commitAgentUndoTransaction(sessionID: sessionID)
                }
            } catch {
                if controller.isAgentSessionActive(sessionID) {
                    controller.rollbackEmptyAgentUndoTransaction(sessionID: sessionID)
                    messages.append(
                        CanvasAgentChatMessage(
                            role: .assistant,
                            text: error.localizedDescription,
                            appliedActionCount: 0,
                            isError: true
                        )
                    )
                }
            }
        }
        activeTask = task
        controller.registerAgentDockTask(task)
    }
}
