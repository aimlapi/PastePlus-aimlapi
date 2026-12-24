import AppKit
import PastePlusCore
import SwiftUI

// MARK: - AI Icon Hover Quick-Action Bubble State

/// 管理工具栏 AI 图标悬停快捷气泡的显示、优雅移入延迟与消失动画生命周期。
@MainActor
final class ScreenshotAgentQuickBubbleState: ObservableObject {
    @Published private(set) var isMounted = false
    @Published private(set) var isVisible = false
    @Published var buttonFrame: CGRect = .zero

    private var isHoveringIcon = false
    private var isHoveringBubble = false
    private var dismissTask: Task<Void, Never>?
    private var unmountTask: Task<Void, Never>?

    private static let iconExitGraceNanoseconds: UInt64 = 190_000_000
    private static let bubbleExitGraceNanoseconds: UInt64 = 130_000_000
    private static let exitAnimationDurationNanoseconds: UInt64 = 170_000_000

    func updateButtonFrame(_ frame: CGRect) {
        if buttonFrame != frame {
            buttonFrame = frame
        }
    }

    func iconHoverChanged(_ hovering: Bool, canPresent: Bool) {
        isHoveringIcon = hovering
        if hovering {
            guard canPresent else { return }
            presentNow()
        } else {
            scheduleDismiss(after: Self.iconExitGraceNanoseconds)
        }
    }

    func bubbleHoverChanged(_ hovering: Bool) {
        isHoveringBubble = hovering
        if hovering {
            dismissTask?.cancel()
            dismissTask = nil
            unmountTask?.cancel()
            unmountTask = nil
            if isMounted && !isVisible {
                isVisible = true
            }
        } else {
            scheduleDismiss(after: Self.bubbleExitGraceNanoseconds)
        }
    }

    func dismissImmediately() {
        dismissTask?.cancel()
        dismissTask = nil
        unmountTask?.cancel()
        unmountTask = nil
        isHoveringIcon = false
        isHoveringBubble = false
        isVisible = false
        isMounted = false
    }

    private func presentNow() {
        dismissTask?.cancel()
        dismissTask = nil
        unmountTask?.cancel()
        unmountTask = nil
        if !isMounted {
            isMounted = true
            // 下一帧再把 isVisible 切到 true，确保首次挂载也能完整播放进入动画。
            Task { @MainActor [weak self] in
                guard let self, self.isMounted, self.isHoveringIcon || self.isHoveringBubble else { return }
                self.isVisible = true
            }
        } else if !isVisible {
            isVisible = true
        }
    }

    private func scheduleDismiss(after delayNanoseconds: UInt64) {
        dismissTask?.cancel()
        dismissTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: delayNanoseconds)
            } catch {
                return
            }
            guard let self, !self.isHoveringIcon, !self.isHoveringBubble else { return }
            self.beginAnimatedHide()
        }
    }

    private func beginAnimatedHide() {
        isVisible = false
        unmountTask?.cancel()
        unmountTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: Self.exitAnimationDurationNanoseconds)
            } catch {
                return
            }
            guard let self, !self.isVisible else { return }
            self.isMounted = false
        }
    }
}

// MARK: - AI Icon Hover Quick-Action Bubble View

struct ScreenshotAgentQuickBubbleView: View {
    @ObservedObject var state: ScreenshotAgentQuickBubbleState
    @ObservedObject var session: ScreenshotAgentSessionState
    let toolbarFrame: CGRect
    let selectionLocalRect: CGRect
    let canvasSize: CGSize
    let onOpenChat: () -> Void
    let onRunQuickAction: (CanvasAgentQuickAction) -> Void
    let onLocalFrameChanged: (CGRect) -> Void

    @ObservedObject private var themeController = PanelThemeController.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var measuredSize: CGSize = CGSize(width: 470, height: 38)
    @State private var hoveredItemID: String?

    private var placement: ScreenshotAgentQuickBubblePlacement.Result {
        ScreenshotAgentQuickBubblePlacement.resolve(
            buttonFrame: ScreenshotRect(
                x: Double(state.buttonFrame.minX),
                y: Double(state.buttonFrame.minY),
                width: Double(state.buttonFrame.width),
                height: Double(state.buttonFrame.height)
            ),
            toolbarFrame: ScreenshotRect(
                x: Double(toolbarFrame.minX),
                y: Double(toolbarFrame.minY),
                width: Double(toolbarFrame.width),
                height: Double(toolbarFrame.height)
            ),
            selection: ScreenshotRect(
                x: Double(selectionLocalRect.minX),
                y: Double(selectionLocalRect.minY),
                width: Double(selectionLocalRect.width),
                height: Double(selectionLocalRect.height)
            ),
            bubbleWidth: Double(measuredSize.width),
            bubbleHeight: Double(measuredSize.height),
            canvasWidth: Double(canvasSize.width),
            canvasHeight: Double(canvasSize.height)
        )
    }

    var body: some View {
        let _ = themeController.revision
        let resolved = placement
        let localRect = CGRect(
            x: CGFloat(resolved.frame.x),
            y: CGFloat(resolved.frame.y),
            width: CGFloat(resolved.frame.width),
            height: CGFloat(resolved.frame.height)
        )
        let slideOffset: CGFloat = {
            if reduceMotion || state.isVisible { return 0 }
            return resolved.edge == .below ? -6 : 6
        }()
        let scaleAnchor: UnitPoint = resolved.edge == .below ? .top : .bottom
        let transitionAnimation: Animation = state.isVisible
            ? (reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.22, dampingFraction: 0.88))
            : .easeOut(duration: 0.14)

        HStack(spacing: 4) {
            // 第一个默认按钮：对话
            bubbleActionButton(
                id: "__chat__",
                title: L("对话", "Chat"),
                symbol: "sparkles",
                isPrimary: true,
                helpText: L("打开 AI 助手对话窗口（⌘K）", "Open AI Assistant dialog (⌘K)")
            ) {
                state.dismissImmediately()
                onOpenChat()
            }

            Rectangle()
                .fill(ScreenshotToolbarChrome.panelStroke)
                .frame(width: 1, height: 15)
                .padding(.horizontal, 2)

            ForEach(CanvasAgentQuickAction.all) { action in
                bubbleActionButton(
                    id: action.id,
                    title: action.title,
                    symbol: action.symbol,
                    isPrimary: false,
                    helpText: action.prompt
                ) {
                    state.dismissImmediately()
                    onRunQuickAction(action)
                }
                .disabled(session.isRunning)
                .opacity(session.isRunning ? 0.5 : 1)
            }
        }
        .fixedSize()
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(
            ScreenshotChromeBackground(shape: PanelChromeShape(role: .panel, corner: 10), nativeCornerRadius: 10)
                .shadow(
                    color: ScreenshotToolbarChrome.shadowColor(regularOpacity: 0.34),
                    radius: ScreenshotToolbarChrome.shadowRadius(12),
                    x: ScreenshotToolbarChrome.shadowX(),
                    y: ScreenshotToolbarChrome.shadowY(resolved.edge == .below ? 5 : -3)
                )
        )
        .overlay(
            PanelChromeBorder(
                role: .panel,
                color: ScreenshotToolbarChrome.panelStroke,
                calibrationColor: PanelDesign.accent,
                corner: 10
            )
            .allowsHitTesting(false)
        )
        .compositingGroup()
        .colorScheme(PanelTheme.preferredColorScheme)
        .scaleEffect(reduceMotion ? 1 : (state.isVisible ? 1 : 0.94), anchor: scaleAnchor)
        .offset(y: slideOffset)
        .opacity(state.isVisible ? 1 : 0)
        .transaction { tx in
            tx.disablesAnimations = false
            tx.animation = transitionAnimation
        }
        .onGeometryChange(for: CGSize.self) { geometry in
            geometry.size
        } action: { newSize in
            if abs(measuredSize.width - newSize.width) > 0.5 || abs(measuredSize.height - newSize.height) > 0.5 {
                measuredSize = newSize
            }
        }
        .onHover { hovering in
            state.bubbleHoverChanged(hovering)
        }
        .offset(x: localRect.minX, y: localRect.minY)
        .onChange(of: localRect) { _, newRect in
            onLocalFrameChanged(state.isVisible ? newRect : .zero)
        }
        .onChange(of: state.isVisible) { _, visible in
            onLocalFrameChanged(visible ? localRect : .zero)
        }
        .onAppear {
            onLocalFrameChanged(localRect)
        }
        .onDisappear {
            onLocalFrameChanged(.zero)
        }
        .allowsHitTesting(state.isVisible)
        .zIndex(145)
    }

    private dynamic func bubbleActionButton(
        id: String,
        title: String,
        symbol: String,
        isPrimary: Bool,
        helpText: String,
        action: @escaping () -> Void
    ) -> ViewPart<some View> { ViewPart {
        let isHovered = hoveredItemID == id
        let fill: Color = {
            if isPrimary {
                return PanelDesign.accent.opacity(isHovered ? 0.24 : 0.16)
            }
            return isHovered ? ScreenshotToolbarChrome.chipFill : Color.clear
        }()
        let border: Color = {
            if isPrimary {
                return PanelDesign.accent.opacity(isHovered ? 0.52 : 0.34)
            }
            return isHovered ? ScreenshotToolbarChrome.panelStroke.opacity(0.6) : Color.clear
        }()
        let foreground: Color = isPrimary
            ? PanelDesign.accent
            : (isHovered ? ScreenshotToolbarChrome.label : ScreenshotToolbarChrome.label.opacity(0.88))

        return Button(action: action) {
            HStack(spacing: 4) {
                Image(appSymbol: symbol, pointSize: 10.5)
                Text(title)
                    .font(.system(size: 11, weight: isPrimary ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, 8)
            .padding(.vertical, 4.5)
            .background(fill)
            .clipShape(PanelChromeShape(role: .control, corner: 7))
            .overlay(
                PanelChromeBorder(
                    role: .control,
                    color: border,
                    calibrationColor: PanelDesign.accent,
                    corner: 7
                )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(helpText)
        .onHover { hovering in
            if hovering {
                hoveredItemID = id
            } else if hoveredItemID == id {
                hoveredItemID = nil
            }
        }
    } }
}

// MARK: - AI Working Selection Frame Glow

/// AI 工作时在截图框边缘绘制淡淡的主题色流光光晕；空闲时不挂载 `TimelineView`，零额外消耗。
struct ScreenshotAgentWorkingGlowView: View {
    let isRunning: Bool
    let localRect: CGRect
    let cornerRadius: CGFloat

    @ObservedObject private var themeController = PanelThemeController.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var glowOpacity: Double = 0

    var body: some View {
        let _ = themeController.revision
        Group {
            if isRunning || glowOpacity > 0.01 {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion || !isRunning)) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    let angle = reduceMotion ? 35.0 : (t * 95.0).truncatingRemainder(dividingBy: 360.0)
                    let breath = reduceMotion ? 0.5 : (0.5 + 0.5 * sin(t * 2.4))
                    let accent = PanelDesign.accent
                    let secondary = PanelDesign.accentSecondary
                    let highlight = Color.white.opacity(PanelDesign.isDark ? 0.55 : 0.72)

                    let gradient = AngularGradient(
                        gradient: Gradient(stops: [
                            .init(color: accent.opacity(0.28), location: 0.0),
                            .init(color: accent.opacity(0.92), location: 0.22),
                            .init(color: highlight, location: 0.36),
                            .init(color: secondary.opacity(0.88), location: 0.52),
                            .init(color: accent.opacity(0.32), location: 0.78),
                            .init(color: accent.opacity(0.28), location: 1.0)
                        ]),
                        center: .center,
                        angle: .degrees(angle)
                    )

                    ZStack {
                        // 外圈柔和主题光晕
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(gradient, lineWidth: 4.5)
                            .blur(radius: 9)
                            .opacity(0.38 + 0.16 * breath)

                        // 贴边细腻亮线
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(gradient, lineWidth: 2.0)
                            .blur(radius: 1.0)
                            .opacity(0.82)
                    }
                    .frame(width: max(localRect.width, 1), height: max(localRect.height, 1))
                    .position(x: localRect.midX, y: localRect.midY)
                }
                .opacity(glowOpacity)
                .transaction { tx in
                    tx.disablesAnimations = false
                    tx.animation = .easeInOut(duration: isRunning ? 0.26 : 0.30)
                }
            }
        }
        .allowsHitTesting(false)
        .onAppear {
            glowOpacity = isRunning ? 1 : 0
        }
        .onChange(of: isRunning) { _, running in
            glowOpacity = running ? 1 : 0
        }
    }
}

// MARK: - Top-Left AI Working Indicator Badge

/// AI 工作时在截图框左上方显示的紧凑状态胶囊，明确提示当前处理的 AI 名称，支持点击展开或停止。
struct ScreenshotAgentWorkingBadgeView: View {
    @ObservedObject var session: ScreenshotAgentSessionState
    let selectionLocalRect: CGRect
    let previewPadding: CGFloat
    let toolbarFrame: CGRect?
    let canvasSize: CGSize
    let onOpenDialog: () -> Void
    let onStop: () -> Void
    let onLocalFrameChanged: (CGRect) -> Void

    @ObservedObject private var themeController = PanelThemeController.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var measuredSize: CGSize = CGSize(width: 170, height: 24)
    @State private var isAppeared = false

    private var resolvedRect: CGRect {
        var obstacles: [ScreenshotRect] = []
        if let toolbarFrame, toolbarFrame.width > 0, toolbarFrame.height > 0 {
            obstacles.append(
                ScreenshotRect(
                    x: Double(toolbarFrame.minX),
                    y: Double(toolbarFrame.minY),
                    width: Double(toolbarFrame.width),
                    height: Double(toolbarFrame.height)
                )
            )
        }
        // 避开居中显示的尺寸胶囊（约 96×22pt）。
        let approxSizeBadgeCenter = ScreenshotToolbarPlacement.sizeBadgeCenter(
            selection: ScreenshotRect(
                x: Double(selectionLocalRect.minX),
                y: Double(selectionLocalRect.minY),
                width: Double(selectionLocalRect.width),
                height: Double(selectionLocalRect.height)
            ),
            previewPadding: Double(previewPadding),
            badgeWidth: 96,
            badgeHeight: 22,
            toolbarFrame: obstacles.first,
            canvasWidth: Double(canvasSize.width),
            canvasHeight: Double(canvasSize.height)
        )
        obstacles.append(
            ScreenshotRect(
                x: approxSizeBadgeCenter.x - 52,
                y: approxSizeBadgeCenter.y - 13,
                width: 104,
                height: 26
            )
        )

        let placed = ScreenshotAgentWorkingBadgePlacement.resolve(
            selection: ScreenshotRect(
                x: Double(selectionLocalRect.minX),
                y: Double(selectionLocalRect.minY),
                width: Double(selectionLocalRect.width),
                height: Double(selectionLocalRect.height)
            ),
            previewPadding: Double(previewPadding),
            badgeWidth: Double(measuredSize.width),
            badgeHeight: Double(measuredSize.height),
            obstacles: obstacles,
            canvasWidth: Double(canvasSize.width),
            canvasHeight: Double(canvasSize.height)
        )
        return CGRect(x: placed.x, y: placed.y, width: placed.width, height: placed.height)
    }

    var body: some View {
        let _ = themeController.revision
        let rect = resolvedRect
        let engineName = session.activeEngineName.isEmpty
            ? L("AI 助手", "AI")
            : session.activeEngineName

        HStack(spacing: 5) {
            Button(action: onOpenDialog) {
                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.75)
                        .frame(width: 11, height: 11)

                    Image(appSymbol: "sparkles", pointSize: 10)
                        .foregroundStyle(PanelDesign.accent)

                    let phaseLabel: String = {
                        if session.runStartedAt != nil, session.cliCallStartedAt == nil {
                            return L("正在识别文字", "Reading text")
                        }
                        if session.activeTargetIsCLI {
                            if session.modelPhaseStartedAt != nil {
                                return L("\(engineName) 思考中", "\(engineName) thinking")
                            }
                            if session.cliCallStartedAt != nil {
                                return L("\(engineName) 调用中", "\(engineName) launching")
                            }
                        }
                        return L("\(engineName) 处理中", "\(engineName) working")
                    }()

                    Text(phaseLabel)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(ScreenshotToolbarChrome.label)
                        .lineLimit(1)

                    if let timerOrigin = session.cliCallStartedAt ?? session.runStartedAt {
                        TimelineView(.periodic(from: timerOrigin, by: 1)) { context in
                            let elapsed = max(0, context.date.timeIntervalSince(timerOrigin))
                            if session.activeTargetIsCLI, let modelStart = session.modelPhaseStartedAt {
                                let inv = max(0, modelStart.timeIntervalSince(timerOrigin))
                                let thinkInt = Int(max(0, context.date.timeIntervalSince(modelStart)))
                                Text(L(
                                    "调用 \(LocalAgentTiming.formatSeconds(inv)) · 思考 \(thinkInt)s",
                                    "CLI \(LocalAgentTiming.formatSeconds(inv)) · Model \(thinkInt)s"
                                ))
                                .font(.system(size: 10, weight: .medium).monospacedDigit())
                                .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                            } else if Int(elapsed) >= 1 {
                                Text("\(Int(elapsed))s")
                                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                                    .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                            }
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("点击查看 AI 助手详情", "Click to open AI Assistant"))

            Button(action: onStop) {
                Image(appSymbol: "xmark", pointSize: 8.5)
                    .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                    .frame(width: 15, height: 15)
                    .background(ScreenshotToolbarChrome.chipFill.opacity(0.8))
                    .clipShape(Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(L("停止 AI 处理（Esc）", "Stop AI processing (Esc)"))
        }
        .fixedSize()
        .padding(.leading, 8)
        .padding(.trailing, 5)
        .padding(.vertical, 3.5)
        .background(
            ScreenshotChromeBackground(
                shape: PanelChromeShape(role: .capsule, corner: 12),
                isNativeCapsule: true,
                opacityMultiplier: 0.94
            )
            .shadow(
                color: PanelDesign.accent.opacity(PanelDesign.isDark ? 0.25 : 0.16),
                radius: 8,
                x: 0,
                y: 2
            )
        )
        .overlay(
            PanelChromeBorder(
                role: .capsule,
                color: PanelDesign.accent.opacity(0.45),
                calibrationColor: PanelDesign.accent,
                corner: 12
            )
            .allowsHitTesting(false)
        )
        .compositingGroup()
        .colorScheme(PanelTheme.preferredColorScheme)
        .opacity(isAppeared ? 1 : 0)
        .scaleEffect(reduceMotion ? 1 : (isAppeared ? 1 : 0.94), anchor: .leading)
        .transaction { tx in
            tx.disablesAnimations = false
            tx.animation = reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.24, dampingFraction: 0.88)
        }
        .onGeometryChange(for: CGSize.self) { geometry in
            geometry.size
        } action: { newSize in
            if abs(measuredSize.width - newSize.width) > 0.5 || abs(measuredSize.height - newSize.height) > 0.5 {
                measuredSize = newSize
            }
        }
        .offset(x: rect.minX, y: rect.minY)
        .onAppear {
            isAppeared = true
            onLocalFrameChanged(rect)
        }
        .onChange(of: rect) { _, newRect in
            onLocalFrameChanged(newRect)
        }
        .onDisappear {
            isAppeared = false
            onLocalFrameChanged(.zero)
        }
        .zIndex(115)
    }
}

/// 隔离观察 `ScreenshotAgentSessionState`，仅在 AI 运行态变化时重绘选区边缘光晕与左上角处理徽章。
struct ScreenshotAgentWorkingOverlayHost: View {
    @ObservedObject var session: ScreenshotAgentSessionState
    let selectionLocalRect: CGRect
    let cornerRadius: CGFloat
    let previewPadding: CGFloat
    let toolbarFrame: CGRect?
    let canvasSize: CGSize
    let showsTopLeftBadge: Bool
    let onOpenDialog: () -> Void
    let onStop: () -> Void
    let onBadgeLocalFrameChanged: (CGRect) -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            ScreenshotAgentWorkingGlowView(
                isRunning: session.isRunning,
                localRect: selectionLocalRect,
                cornerRadius: cornerRadius
            )

            if session.isRunning && showsTopLeftBadge {
                ScreenshotAgentWorkingBadgeView(
                    session: session,
                    selectionLocalRect: selectionLocalRect,
                    previewPadding: previewPadding,
                    toolbarFrame: toolbarFrame,
                    canvasSize: canvasSize,
                    onOpenDialog: onOpenDialog,
                    onStop: onStop,
                    onLocalFrameChanged: onBadgeLocalFrameChanged
                )
            }
        }
    }
}
