import PastePlusCore
import SwiftUI

enum ScreenshotToolbarTooltipID: Hashable {
    case line
    case pen
    case rectangle
    case ellipse
    case arrow
    case highlighter
    case mosaic
    case privacyRedact
    case text
    case stepStamp
    case eraser
    case colorPicker
    case undo
    case redo
    case save
    case record
    case longScreenshot
    case ocr
    case translate
    case aiAssistant
    case pin
    case copy
    case cancel
}

struct ScreenshotToolbarHotKeys: Equatable {
    let pin: String?
    let copy: String?
    let save: String?
    let longScreenshot: String?
    let ocr: String?
    let translate: String?
    let record: String?
    let colorPicker: String?
}

struct ScreenshotToolbarTooltipContent: Equatable {
    let title: String
    let detail: String
    let shortcut: String?

    static func content(
        for id: ScreenshotToolbarTooltipID,
        isPickingColor: Bool,
        isOCRPresented: Bool,
        isTranslationAvailable: Bool = true,
        hotKeys: ScreenshotToolbarHotKeys
    ) -> ScreenshotToolbarTooltipContent {
        switch id {
        case .line:
            return ScreenshotToolbarTooltipContent(
                title: L("直线标注", "Line"),
                detail: L("绘制直线，支持线型与序号", "Draw straight lines; hold ⇧ to snap"),
                shortcut: L("⇧ 水平/竖直", "⇧ Snap")
            )
        case .pen:
            return ScreenshotToolbarTooltipContent(
                title: L("画笔", "Pen"),
                detail: L("自由手绘标注，支持多种线型", "Freehand drawing with custom stroke styles"),
                shortcut: nil
            )
        case .rectangle:
            return ScreenshotToolbarTooltipContent(
                title: L("矩形标注", "Rectangle"),
                detail: L("框选高亮区域，支持圆角与序号", "Highlight areas with corner radius and numbers"),
                shortcut: nil
            )
        case .ellipse:
            return ScreenshotToolbarTooltipContent(
                title: L("椭圆标注", "Ellipse"),
                detail: L("绘制椭圆或正圆框选，支持线型与序号", "Draw ellipses or circles; hold ⇧ for circle"),
                shortcut: L("⇧ 正圆", "⇧ Circle")
            )
        case .arrow:
            return ScreenshotToolbarTooltipContent(
                title: L("箭头标注", "Arrow"),
                detail: L("绘制指向箭头，支持直线或弧形", "Point out details with straight or curved arrows"),
                shortcut: nil
            )
        case .highlighter:
            return ScreenshotToolbarTooltipContent(
                title: L("荧光笔", "Highlighter"),
                detail: L("半透明高亮涂抹或框选，保持文字清晰", "Translucent highlight stroke or box behind ink"),
                shortcut: L("⇧ 直线", "⇧ Straight")
            )
        case .mosaic:
            return ScreenshotToolbarTooltipContent(
                title: L("马赛克", "Mosaic"),
                detail: L("涂抹遮挡敏感信息，可调颗粒大小", "Pixelate sensitive areas with adjustable block size"),
                shortcut: nil
            )
        case .privacyRedact:
            return ScreenshotToolbarTooltipContent(
                title: L("聊天隐私一键打码", "Chat Privacy Redact"),
                detail: L("本地离线识别并一键遮盖聊天头像、昵称与顶栏名称", "Offline detection to redact chat avatars, nicknames, and titles"),
                shortcut: nil
            )
        case .text:
            return ScreenshotToolbarTooltipContent(
                title: L("文字标注", "Text"),
                detail: L("在选区添加多行文字说明，支持序号", "Add multi-line text notes with optional numbering"),
                shortcut: nil
            )
        case .stepStamp:
            return ScreenshotToolbarTooltipContent(
                title: L("步骤序号", "Step Stamp"),
                detail: L("单击放置高对比度序号圆章，删除自动重排", "Click to place numbered step badges; auto-renumbers"),
                shortcut: nil
            )
        case .eraser:
            return ScreenshotToolbarTooltipContent(
                title: L("橡皮擦", "Eraser"),
                detail: L("整条擦除标注，或涂抹还原选区原始画面", "Erase annotations or restore original crop pixels"),
                shortcut: nil
            )
        case .colorPicker:
            if isPickingColor {
                return ScreenshotToolbarTooltipContent(
                    title: L("退出取色", "Exit Color Picker"),
                    detail: L("关闭取色放大镜并返回标注模式", "Close color loupe and return to annotations"),
                    shortcut: "Esc"
                )
            }
            let formatHint = L("⇧ 切换格式", "⇧ Format")
            let shortcutText = hotKeys.colorPicker.map { "\($0) · \(formatHint)" } ?? formatHint
            return ScreenshotToolbarTooltipContent(
                title: L("取色器", "Color Picker"),
                detail: L("吸取屏幕像素颜色，单击即可复制", "Sample any pixel color; click to copy"),
                shortcut: shortcutText
            )
        case .undo:
            return ScreenshotToolbarTooltipContent(
                title: L("撤销", "Undo"),
                detail: L("撤销上一步标注或样式修改", "Undo the last annotation or style change"),
                shortcut: "⌘Z"
            )
        case .redo:
            return ScreenshotToolbarTooltipContent(
                title: L("重做", "Redo"),
                detail: L("恢复已撤销的标注操作", "Restore the previously undone change"),
                shortcut: "⇧⌘Z"
            )
        case .save:
            return ScreenshotToolbarTooltipContent(
                title: L("保存图片", "Save"),
                detail: L("将当前截图导出为 PNG 文件", "Export the screenshot as a PNG file"),
                shortcut: hotKeys.save
            )
        case .record:
            return ScreenshotToolbarTooltipContent(
                title: L("区域录屏", "Record"),
                detail: L("录制选区画面并导出为 MP4 或 GIF", "Record the selected region as MP4 or GIF"),
                shortcut: hotKeys.record
            )
        case .longScreenshot:
            return ScreenshotToolbarTooltipContent(
                title: L("长截图", "Long Screenshot"),
                detail: L("滚动选区内容并自动拼接长图", "Scroll inside the region to stitch a long image"),
                shortcut: hotKeys.longScreenshot
            )
        case .ocr:
            if isOCRPresented {
                return ScreenshotToolbarTooltipContent(
                    title: L("退出文字识别", "Exit OCR"),
                    detail: L("关闭 OCR 面板并返回标注模式", "Close the OCR panel and return to annotations"),
                    shortcut: "Esc"
                )
            }
            return ScreenshotToolbarTooltipContent(
                title: L("文字识别（OCR）", "OCR Text"),
                detail: L("识别截图中的文字，支持复制与翻译", "Recognize text in the capture to copy or translate"),
                shortcut: hotKeys.ocr
            )
        case .translate:
            return ScreenshotToolbarTooltipContent(
                title: L("翻译文字", "Translate Text"),
                detail: isTranslationAvailable
                    ? L("识别并翻译选区内的文字", "Recognize and translate text in selection")
                    : L("系统翻译需要 macOS 15+，或在「设置 → 截图」选择模型端点", "Requires macOS 15+ or a model endpoint in Settings → Screenshot"),
                shortcut: isTranslationAvailable ? hotKeys.translate : nil
            )
        case .aiAssistant:
            return ScreenshotToolbarTooltipContent(
                title: L("AI 画面助手 (Beta)", "AI Assistant (Beta)"),
                detail: L("用自然语言框选、标注步骤、箭头或隐私打码", "Highlight, label steps, draw arrows, or redact with AI"),
                shortcut: "⌘K"
            )
        case .pin:
            return ScreenshotToolbarTooltipContent(
                title: L("贴图到屏幕", "Pin to Screen"),
                detail: L("将当前截图置顶悬浮在桌面上", "Float the screenshot above other windows"),
                shortcut: hotKeys.pin
            )
        case .copy:
            let copyShortcut = hotKeys.copy.map { "\($0) / ↵" } ?? "↵"
            return ScreenshotToolbarTooltipContent(
                title: L("复制到剪贴板", "Copy to Clipboard"),
                detail: L("复制截图并关闭（也可双击选区）", "Copy capture and close (or double-click selection)"),
                shortcut: copyShortcut
            )
        case .cancel:
            return ScreenshotToolbarTooltipContent(
                title: L("取消截图", "Cancel"),
                detail: L("放弃本次截图并关闭浮层", "Discard this capture and close the overlay"),
                shortcut: L("Esc / 右键", "Esc / Right-click")
            )
        }
    }
}

@MainActor
final class ScreenshotToolbarTooltipState: ObservableObject {
    @Published private(set) var presentedID: ScreenshotToolbarTooltipID?
    var buttonFrames: [ScreenshotToolbarTooltipID: CGRect] = [:]
    var toolbarFrame: CGRect = .zero

    private var hoveredID: ScreenshotToolbarTooltipID?
    private var lastDismissedAt: TimeInterval?
    private var showTask: Task<Void, Never>?

    /// Continuous dwell before showing a tooltip from idle.
    static let dwellDelayNanoseconds: UInt64 = 550_000_000
    /// Brief beat when sliding directly between adjacent Row 1 buttons.
    static let switchDelayNanoseconds: UInt64 = 120_000_000
    /// Grace interval to bridge the narrow gap/divider when sliding horizontally across Row 1.
    static let slideGraceInterval: TimeInterval = 0.20

    func hoverChanged(id: ScreenshotToolbarTooltipID, hovering: Bool) {
        if hovering {
            hoverEnter(id)
        } else {
            hoverExit(id)
        }
    }

    func updateButtonFrame(_ frame: CGRect, for id: ScreenshotToolbarTooltipID) {
        if buttonFrames[id] != frame {
            buttonFrames[id] = frame
        }
    }

    func updateToolbarFrame(_ frame: CGRect) {
        if toolbarFrame != frame {
            toolbarFrame = frame
        }
    }

    func dismissImmediately() {
        showTask?.cancel()
        showTask = nil
        hoveredID = nil
        lastDismissedAt = nil
        if presentedID != nil {
            presentedID = nil
        }
    }

    private func hoverEnter(_ id: ScreenshotToolbarTooltipID) {
        showTask?.cancel()
        showTask = nil
        hoveredID = id

        let now = ProcessInfo.processInfo.systemUptime
        let isSliding: Bool = {
            if presentedID != nil {
                return true
            }
            if let dismissedAt = lastDismissedAt, now - dismissedAt <= Self.slideGraceInterval {
                return true
            }
            return false
        }()

        let delay = isSliding ? Self.switchDelayNanoseconds : Self.dwellDelayNanoseconds
        showTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: delay)
            } catch {
                return
            }
            guard !Task.isCancelled, let self, self.hoveredID == id else { return }
            self.presentedID = id
            self.lastDismissedAt = nil
        }
    }

    private func hoverExit(_ id: ScreenshotToolbarTooltipID) {
        if hoveredID == id {
            showTask?.cancel()
            showTask = nil
            hoveredID = nil
        }
        if presentedID == id {
            presentedID = nil
            lastDismissedAt = ProcessInfo.processInfo.systemUptime
        }
    }
}

/// Custom in-overlay tooltip rendered above the `.screenSaver`-level capture panel
/// where AppKit's native `NSToolTipWindow` is occluded.
struct ScreenshotToolbarTooltipView: View {
    let content: ScreenshotToolbarTooltipContent
    let buttonFrame: CGRect
    let toolbarFrame: CGRect
    let canvasSize: CGSize

    @ObservedObject private var themeController = PanelThemeController.shared
    @State private var measuredSize: CGSize = .zero

    private let screenMargin: CGFloat = 12
    private let verticalGap: CGFloat = 8

    var body: some View {
        let _ = themeController.revision
        let position = resolvedCenter

        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .center, spacing: 6) {
                Text(content.title)
                    .font(
                        .system(
                            size: 11,
                            weight: .semibold,
                            design: ScreenshotToolbarChrome.usesMonospacedTypography ? .monospaced : .default
                        )
                    )
                    .foregroundStyle(ScreenshotToolbarChrome.label)
                    .lineLimit(1)

                if let shortcut = content.shortcut, !shortcut.isEmpty {
                    Text(shortcut)
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(
                            PanelChromeShape(role: .capsule, corner: 4)
                                .fill(ScreenshotToolbarChrome.chipFill)
                        )
                        .overlay(
                            PanelChromeBorder(
                                role: .capsule,
                                color: ScreenshotToolbarChrome.usesStructuredChrome
                                    ? ScreenshotToolbarChrome.panelStroke
                                    : Color.clear,
                                calibrationColor: PanelDesign.accent,
                                corner: 4
                            )
                        )
                }
            }

            Text(content.detail)
                .font(.system(size: 10, weight: .regular))
                .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                .lineLimit(1)
        }
        .fixedSize()
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            ScreenshotChromeBackground(shape: PanelChromeShape(role: .control, corner: 8), nativeCornerRadius: 8)
                .shadow(
                    color: ScreenshotToolbarChrome.shadowColor(regularOpacity: 0.38),
                    radius: ScreenshotToolbarChrome.shadowRadius(10),
                    x: ScreenshotToolbarChrome.shadowX(),
                    y: ScreenshotToolbarChrome.shadowY(4)
                )
        )
        .overlay(
            PanelChromeBorder(
                role: .control,
                color: ScreenshotToolbarChrome.panelStroke,
                calibrationColor: PanelDesign.accent,
                corner: 8
            )
        )
        .compositingGroup()
        .colorScheme(PanelTheme.preferredColorScheme)
        .onGeometryChange(for: CGSize.self) { geometry in
            geometry.size
        } action: { size in
            if measuredSize != size {
                measuredSize = size
            }
        }
        .opacity(measuredSize.width > 0 ? 1 : 0)
        .position(position)
        .allowsHitTesting(false)
        .zIndex(150)
    }

    private var resolvedCenter: CGPoint {
        let width = measuredSize.width
        let height = measuredSize.height
        let halfWidth = width / 2
        let halfHeight = height / 2

        let minX = screenMargin + halfWidth
        let maxX = canvasSize.width - screenMargin - halfWidth
        let centerX: CGFloat = minX <= maxX
            ? min(max(buttonFrame.midX, minX), maxX)
            : canvasSize.width / 2

        let anchorTop = toolbarFrame.height > 0 ? toolbarFrame.minY : buttonFrame.minY
        let anchorBottom = toolbarFrame.height > 0 ? toolbarFrame.maxY : buttonFrame.maxY

        let aboveTop = anchorTop - verticalGap - height
        let centerY: CGFloat
        if aboveTop >= screenMargin {
            centerY = anchorTop - verticalGap - halfHeight
        } else {
            let belowCenter = anchorBottom + verticalGap + halfHeight
            centerY = min(belowCenter, canvasSize.height - screenMargin - halfHeight)
        }

        return CGPoint(x: centerX, y: centerY)
    }
}

extension View {
    func screenshotToolbarTooltip(
        _ id: ScreenshotToolbarTooltipID,
        state: ScreenshotToolbarTooltipState
    ) -> some View {
        self
            .onGeometryChange(for: CGRect.self) { geometry in
                geometry.frame(in: .named("screenshotOverlay"))
            } action: { frame in
                state.updateButtonFrame(frame, for: id)
            }
            .onHover { hovering in
                state.hoverChanged(id: id, hovering: hovering)
            }
    }
}
