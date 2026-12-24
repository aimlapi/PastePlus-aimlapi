import AppKit
import PastePlusCore
import SwiftUI

/// 共享的截图背景渐变色解析，供实时画布预览、弹窗色卡与设置页迷你预览一致使用。
enum ScreenshotBackdropVisuals {
    static func gradientColors(
        for preset: ScreenshotBackdropPreset,
        autoStops: ScreenshotBackdropGradientStops?
    ) -> [Color] {
        let stops: ScreenshotBackdropGradientStops
        if preset == .autoDominant {
            stops = autoStops ?? ScreenshotBackdropGradientStops(
                start: (0.28, 0.44, 0.72),
                end: (0.48, 0.72, 0.86)
            )
        } else if let presetStops = preset.gradientStops {
            stops = presetStops
        } else {
            return [.clear, .clear]
        }
        return [
            Color(.sRGB, red: stops.startR, green: stops.startG, blue: stops.startB, opacity: 1),
            Color(.sRGB, red: stops.endR, green: stops.endG, blue: stops.endB, opacity: 1)
        ]
    }

    static func linearGradient(
        for preset: ScreenshotBackdropPreset,
        autoStops: ScreenshotBackdropGradientStops?
    ) -> LinearGradient {
        LinearGradient(
            colors: gradientColors(for: preset, autoStops: autoStops),
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static func cardBorderColor(for style: ScreenshotStyle) -> Color {
        style.backdropPreset.isLightSurface
            ? Color.black.opacity(0.14)
            : Color.white.opacity(0.24)
    }

    /// 在指定 CGContext / SwiftUI GraphicsContext 内绘制与导出完全一致的窗口装饰顶栏。
    static func drawWindowChrome(
        _ chrome: ScreenshotWindowChrome,
        in rect: CGRect,
        context: inout GraphicsContext
    ) {
        guard chrome != .none, rect.width > 1, rect.height > 1 else { return }

        let topColor: Color
        let bottomColor: Color
        let borderColor: Color
        let isDark: Bool
        switch chrome {
        case .none:
            return
        case .macosLight:
            topColor = Color(.sRGB, red: 0.965, green: 0.968, blue: 0.976, opacity: 1)
            bottomColor = Color(.sRGB, red: 0.915, green: 0.922, blue: 0.935, opacity: 1)
            borderColor = Color.black.opacity(0.10)
            isDark = false
        case .macosDark:
            topColor = Color(.sRGB, red: 0.185, green: 0.192, blue: 0.215, opacity: 1)
            bottomColor = Color(.sRGB, red: 0.140, green: 0.145, blue: 0.165, opacity: 1)
            borderColor = Color.white.opacity(0.10)
            isDark = true
        case .minimalBar:
            topColor = Color(.sRGB, red: 0.16, green: 0.17, blue: 0.20, opacity: 0.92)
            bottomColor = Color(.sRGB, red: 0.13, green: 0.14, blue: 0.17, opacity: 0.92)
            borderColor = Color.white.opacity(0.08)
            isDark = true
        }

        context.fill(
            Path(rect),
            with: .linearGradient(
                Gradient(colors: [topColor, bottomColor]),
                startPoint: CGPoint(x: rect.midX, y: rect.minY),
                endPoint: CGPoint(x: rect.midX, y: rect.maxY)
            )
        )

        let dividerRect = CGRect(x: rect.minX, y: rect.maxY - 0.5, width: rect.width, height: 0.5)
        context.fill(Path(dividerRect), with: .color(borderColor))

        if chrome == .minimalBar {
            let pillWidth = min(rect.width * 0.22, 46)
            let pillHeight: CGFloat = 3.5
            let pillRect = CGRect(
                x: rect.midX - pillWidth / 2,
                y: rect.midY - pillHeight / 2,
                width: pillWidth,
                height: pillHeight
            )
            context.fill(
                Path(roundedRect: pillRect, cornerRadius: pillHeight / 2),
                with: .color(Color.white.opacity(0.28))
            )
            return
        }

        let dotRadius: CGFloat = 5.5
        let dotSpacing: CGFloat = 19
        let startX = rect.minX + 16
        let centerY = rect.midY
        let dotColors: [Color] = [
            Color(.sRGB, red: 1.0, green: 0.373, blue: 0.341, opacity: 1),
            Color(.sRGB, red: 0.996, green: 0.737, blue: 0.180, opacity: 1),
            Color(.sRGB, red: 0.157, green: 0.784, blue: 0.251, opacity: 1)
        ]
        let strokeColor = Color.black.opacity(isDark ? 0.22 : 0.12)
        for (idx, color) in dotColors.enumerated() {
            let cx = startX + CGFloat(idx) * dotSpacing
            let dotRect = CGRect(
                x: cx - dotRadius,
                y: centerY - dotRadius,
                width: dotRadius * 2,
                height: dotRadius * 2
            )
            let ellipse = Path(ellipseIn: dotRect)
            context.fill(ellipse, with: .color(color))
            context.stroke(ellipse, with: .color(strokeColor), lineWidth: 0.5)
        }
    }
}

/// 截图工具栏弹出的可视化「外观与边框」设置面板，调参时实时驱动画布预览。
struct ScreenshotFramingPopoverView: View {
    @ObservedObject var controller: ScreenshotCaptureController
    var onClose: () -> Void

    static let panelWidth: CGFloat = 322

    private var style: ScreenshotStyle { controller.exportStyle }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            headerRow
            backdropSection
            windowChromeSection
            aspectRatioSection
            slidersSection
            footerRow
        }
        .padding(12)
        .frame(width: Self.panelWidth)
        .background(
            ScreenshotChromeBackground(
                shape: PanelChromeShape(role: .panel, corner: 12),
                nativeCornerRadius: 12
            )
            .shadow(
                color: ScreenshotToolbarChrome.shadowColor(regularOpacity: 0.48),
                radius: ScreenshotToolbarChrome.shadowRadius(16),
                x: ScreenshotToolbarChrome.shadowX(),
                y: ScreenshotToolbarChrome.shadowY(8)
            )
        )
        .overlay(
            PanelChromeBorder(
                role: .panel,
                color: ScreenshotToolbarChrome.panelStroke,
                calibrationColor: PanelDesign.accent,
                corner: 12
            )
            .allowsHitTesting(false)
        )
        .compositingGroup()
        .colorScheme(PanelTheme.preferredColorScheme)
    }

    private dynamic var headerRow: ViewPart<some View> { ViewPart {
        HStack(spacing: 6) {
            Image(appSymbol: "paintpalette", pointSize: 12)
                .foregroundStyle(PanelDesign.accent)
            Text(L("外观与边框", "Frame & Style"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(ScreenshotToolbarChrome.label)

            Text(
                controller.sessionFramingMatchesSavedDefault
                    ? L("默认", "Default")
                    : L("仅本次", "Session")
            )
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(
                controller.sessionFramingMatchesSavedDefault
                    ? ScreenshotToolbarChrome.labelMuted
                    : PanelDesign.accent
            )
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule(style: .continuous)
                    .fill(
                        controller.sessionFramingMatchesSavedDefault
                            ? ScreenshotToolbarChrome.chipFill
                            : PanelDesign.accent.opacity(0.16)
                    )
            )

            Spacer(minLength: 4)

            Button(action: onClose) {
                Image(appSymbol: "xmark", pointSize: 10)
                    .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(ScreenshotPlainButtonStyle())
            .help(L("关闭（Esc）", "Close (Esc)"))
        }
    } }

    private var backdropSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("背景衬底", "Backdrop"))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                Spacer()
                Text(controller.liveBackdropPreset.title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(ScreenshotToolbarChrome.label)
            }

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5),
                spacing: 6
            ) {
                ForEach(ScreenshotBackdropPreset.allCases) { preset in
                    backdropSwatchButton(preset)
                }
            }
        }
    }

    private dynamic func backdropSwatchButton(_ preset: ScreenshotBackdropPreset) -> ViewPart<some View> { ViewPart {
        let isSelected = controller.liveBackdropPreset == preset
        return Button {
            controller.updateSessionBackdropPreset(preset)
        } label: {
            ZStack {
                if preset == .none {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(ScreenshotToolbarChrome.chipFill)
                        .overlay {
                            Image(appSymbol: "nosign", pointSize: 11)
                                .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                        }
                } else if preset == .autoDominant {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            ScreenshotBackdropVisuals.linearGradient(
                                for: .autoDominant,
                                autoStops: controller.liveAutoBackdropStops
                            )
                        )
                        .overlay {
                            Image(appSymbol: "sparkles", pointSize: 11)
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.45), radius: 2)
                        }
                } else {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            ScreenshotBackdropVisuals.linearGradient(
                                for: preset,
                                autoStops: nil
                            )
                        )
                }

                if isSelected {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(PanelDesign.accent, lineWidth: 2)
                    if preset != .none && preset != .autoDominant {
                        Image(appSymbol: "checkmark", pointSize: 9)
                            .foregroundStyle(preset.isLightSurface ? Color.black.opacity(0.75) : .white)
                            .shadow(color: preset.isLightSurface ? .clear : .black.opacity(0.4), radius: 2)
                    }
                } else {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(
                            preset.isLightSurface
                                ? Color.black.opacity(0.18)
                                : Color.white.opacity(0.16),
                            lineWidth: 0.75
                        )
                }
            }
            .frame(height: 28)
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(ScreenshotPlainButtonStyle())
        .help(preset.title)
    } }

    private var windowChromeSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("窗口顶栏", "Window Chrome"))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(ScreenshotToolbarChrome.labelMuted)

            HStack(spacing: 6) {
                ForEach(ScreenshotWindowChrome.allCases) { chrome in
                    windowChromeCard(chrome)
                }
            }
        }
    }

    private dynamic func windowChromeCard(_ chrome: ScreenshotWindowChrome) -> ViewPart<some View> { ViewPart {
        let isSelected = controller.liveWindowChrome == chrome
        return Button {
            controller.updateSessionWindowChrome(chrome)
        } label: {
            VStack(spacing: 4) {
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(ScreenshotToolbarChrome.chipFill)
                    switch chrome {
                    case .none:
                        Image(appSymbol: "rectangle.dashed", pointSize: 11)
                            .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    case .macosLight:
                        VStack(spacing: 0) {
                            HStack(spacing: 2.5) {
                                Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 4, height: 4)
                                Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 4, height: 4)
                                Circle().fill(Color(red: 0.16, green: 0.78, blue: 0.25)).frame(width: 4, height: 4)
                                Spacer()
                            }
                            .padding(.horizontal, 5)
                            .frame(height: 10)
                            .background(Color(white: 0.94))
                            Color(white: 0.85).opacity(0.35)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    case .macosDark:
                        VStack(spacing: 0) {
                            HStack(spacing: 2.5) {
                                Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 4, height: 4)
                                Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 4, height: 4)
                                Circle().fill(Color(red: 0.16, green: 0.78, blue: 0.25)).frame(width: 4, height: 4)
                                Spacer()
                            }
                            .padding(.horizontal, 5)
                            .frame(height: 10)
                            .background(Color(red: 0.16, green: 0.17, blue: 0.19))
                            Color(white: 0.12).opacity(0.55)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    case .minimalBar:
                        VStack(spacing: 0) {
                            Capsule()
                                .fill(Color.white.opacity(0.45))
                                .frame(width: 14, height: 2.5)
                                .frame(maxWidth: .infinity)
                                .frame(height: 8)
                                .background(Color(red: 0.15, green: 0.16, blue: 0.19))
                            Color(white: 0.15).opacity(0.40)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                }
                .frame(height: 24)
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(
                            isSelected ? PanelDesign.accent : Color.white.opacity(0.14),
                            lineWidth: isSelected ? 1.6 : 0.75
                        )
                )

                Text(shortChromeLabel(chrome))
                    .font(.system(size: 9, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? PanelDesign.accent : ScreenshotToolbarChrome.labelMuted)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(ScreenshotPlainButtonStyle())
        .help(chrome.title)
    } }

    private func shortChromeLabel(_ chrome: ScreenshotWindowChrome) -> String {
        switch chrome {
        case .none: L("无", "None")
        case .macosLight: L("浅色栏", "Light")
        case .macosDark: L("深色栏", "Dark")
        case .minimalBar: L("极简眉", "Minimal")
        }
    }

    private dynamic var aspectRatioSection: ViewPart<some View> { ViewPart {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("外框比例", "Frame Ratio"))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                Spacer()
                if controller.liveBackdropPreset == .none {
                    Text(L("选比例自动启背景", "Auto-enables backdrop"))
                        .font(.system(size: 9))
                        .foregroundStyle(ScreenshotToolbarChrome.labelMuted.opacity(0.8))
                }
            }

            HStack(spacing: 5) {
                ForEach(ScreenshotBackdropAspectRatio.allCases) { ratio in
                    let isSelected = controller.liveBackdropAspectRatio == ratio
                        && (ratio == .adaptive || controller.liveBackdropPreset != .none)
                    Button {
                        if ratio != .adaptive && controller.liveBackdropPreset == .none {
                            controller.updateSessionBackdropPreset(.autoDominant)
                        }
                        controller.updateSessionBackdropAspectRatio(ratio)
                    } label: {
                        Text(ratio.title)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(
                                isSelected ? PanelDesign.accentForeground : ScreenshotToolbarChrome.label
                            )
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isSelected ? PanelDesign.accent : ScreenshotToolbarChrome.chipFill)
                            )
                    }
                    .buttonStyle(ScreenshotPlainButtonStyle())
                }
            }
        }
    } }

    private dynamic var slidersSection: ViewPart<some View> { ViewPart {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(L("圆角", "Radius"))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                    .frame(width: 34, alignment: .leading)
                Slider(
                    value: Binding(
                        get: { controller.liveCornerRadius },
                        set: { controller.updateSessionCornerRadius($0) }
                    ),
                    in: ScreenshotCaptureController.cornerRadiusRange
                )
                .controlSize(.mini)
                Text("\(Int(controller.liveCornerRadius.rounded())) pt")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(ScreenshotToolbarChrome.label)
                    .frame(width: 36, alignment: .trailing)
            }

            HStack(spacing: 8) {
                Text(L("间距", "Pad"))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                    .frame(width: 34, alignment: .leading)
                Slider(
                    value: Binding(
                        get: { controller.liveContentPadding },
                        set: { controller.updateSessionContentPadding($0) }
                    ),
                    in: ScreenshotCaptureController.contentPaddingRange
                )
                .controlSize(.mini)
                Text("\(Int(controller.liveContentPadding.rounded())) pt")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(ScreenshotToolbarChrome.label)
                    .frame(width: 36, alignment: .trailing)
            }

            HStack(spacing: 8) {
                togglePill(
                    title: L("阴影", "Shadow"),
                    icon: "shadow",
                    isOn: Binding(
                        get: { controller.liveShadowEnabled },
                        set: { controller.updateSessionShadowEnabled($0) }
                    )
                )
                togglePill(
                    title: L("细描边", "Border"),
                    icon: "square",
                    isOn: Binding(
                        get: { controller.liveCardBorderEnabled },
                        set: { controller.updateSessionCardBorderEnabled($0) }
                    )
                )
            }
        }
    } }

    private dynamic func togglePill(title: String, icon: String, isOn: Binding<Bool>) -> ViewPart<some View> { ViewPart {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(appSymbol: icon, pointSize: 10)
                    .foregroundStyle(isOn.wrappedValue ? PanelDesign.accent : ScreenshotToolbarChrome.labelMuted)
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isOn.wrappedValue ? ScreenshotToolbarChrome.label : ScreenshotToolbarChrome.labelMuted)
                Spacer(minLength: 2)
                Circle()
                    .fill(isOn.wrappedValue ? PanelDesign.accent : ScreenshotToolbarChrome.labelMuted.opacity(0.3))
                    .frame(width: 6, height: 6)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isOn.wrappedValue ? PanelDesign.accent.opacity(0.14) : ScreenshotToolbarChrome.chipFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(
                        isOn.wrappedValue ? PanelDesign.accent.opacity(0.45) : Color.clear,
                        lineWidth: 0.75
                    )
            )
        }
        .buttonStyle(ScreenshotPlainButtonStyle())
    } }

    private dynamic var footerRow: ViewPart<some View> { ViewPart {
        HStack(spacing: 8) {
            Button {
                controller.resetSessionFraming()
            } label: {
                HStack(spacing: 4) {
                    Image(appSymbol: "arrow.counterclockwise", pointSize: 10)
                    Text(L("还原直出", "Reset"))
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(
                    style.hasAnyVisualStyle
                        ? ScreenshotToolbarChrome.label
                        : ScreenshotToolbarChrome.labelMuted.opacity(0.5)
                )
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(ScreenshotToolbarChrome.chipFill)
                )
            }
            .buttonStyle(ScreenshotPlainButtonStyle())
            .disabled(!style.hasAnyVisualStyle)

            Spacer(minLength: 4)

            Button {
                controller.saveSessionFramingAsDefault()
            } label: {
                HStack(spacing: 4) {
                    Image(
                        appSymbol: controller.framingDefaultSavedFeedback ? "checkmark" : "pin",
                        pointSize: 10
                    )
                    Text(
                        controller.framingDefaultSavedFeedback
                            ? L("已设为默认", "Saved")
                            : L("设为默认", "Set Default")
                    )
                    .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(
                    controller.framingDefaultSavedFeedback
                        ? Color.green
                        : (controller.sessionFramingMatchesSavedDefault
                            ? ScreenshotToolbarChrome.labelMuted.opacity(0.55)
                            : PanelDesign.accentForeground)
                )
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            controller.framingDefaultSavedFeedback
                                ? Color.green.opacity(0.16)
                                : (controller.sessionFramingMatchesSavedDefault
                                    ? ScreenshotToolbarChrome.chipFill
                                    : PanelDesign.accent)
                        )
                )
            }
            .buttonStyle(ScreenshotPlainButtonStyle())
            .disabled(controller.sessionFramingMatchesSavedDefault && !controller.framingDefaultSavedFeedback)
        }
        .padding(.top, 2)
    } }
}

/// 设置页「输出样式」卡片内的实时迷你预览，与截图画布和导出保持一致。
struct ScreenshotStyleMiniPreview: View {
    let style: ScreenshotStyle

    var body: some View {
        let previewContentW: Double = 148
        let previewContentH: Double = 90
        let layout = ScreenshotExportLayout.framedLayout(
            contentWidth: previewContentW,
            contentHeight: previewContentH,
            style: style,
            scale: 0.45
        )
        let fitScale = min(
            232.0 / max(layout.canvasWidth, 1),
            126.0 / max(layout.canvasHeight, 1),
            1.0
        )
        let canvasW = CGFloat(layout.canvasWidth * fitScale)
        let canvasH = CGFloat(layout.canvasHeight * fitScale)
        let cardW = CGFloat(layout.cardWidth * fitScale)
        let cardH = CGFloat(layout.cardHeight * fitScale)
        let chromeH = CGFloat(layout.chromeHeight * fitScale)
        let radius = CGFloat(layout.cornerRadius * fitScale)
        let blur = CGFloat(layout.shadowBlur * fitScale)

        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(PanelDesign.bgHighlight.opacity(0.65))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(PanelDesign.borderSubtle, lineWidth: 1)
                )

            ZStack {
                if style.backdropPreset != .none {
                    Rectangle()
                        .fill(
                            ScreenshotBackdropVisuals.linearGradient(
                                for: style.backdropPreset,
                                autoStops: nil
                            )
                        )
                } else {
                    Rectangle()
                        .fill(Color.clear)
                        .overlay(
                            Rectangle()
                                .strokeBorder(
                                    PanelDesign.textMuted.opacity(0.22),
                                    style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                                )
                        )
                }

                VStack(spacing: 0) {
                    if chromeH > 0.5 {
                        Canvas { ctx, size in
                            ScreenshotBackdropVisuals.drawWindowChrome(
                                style.windowChrome,
                                in: CGRect(origin: .zero, size: size),
                                context: &ctx
                            )
                        }
                        .frame(width: cardW, height: chromeH)
                    }

                    ZStack(alignment: .topLeading) {
                        LinearGradient(
                            colors: [
                                Color(red: 0.14, green: 0.16, blue: 0.22),
                                Color(red: 0.10, green: 0.12, blue: 0.17)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        VStack(alignment: .leading, spacing: 5) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(PanelDesign.accent.opacity(0.85))
                                .frame(width: cardW * 0.36, height: 5)
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color.white.opacity(0.28))
                                .frame(width: cardW * 0.68, height: 4)
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color.white.opacity(0.16))
                                .frame(width: cardW * 0.52, height: 4)
                        }
                        .padding(10)
                    }
                    .frame(width: cardW, height: max(1, cardH - chromeH))
                }
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay {
                    if style.cardBorderEnabled {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(ScreenshotBackdropVisuals.cardBorderColor(for: style), lineWidth: 1)
                    }
                }
                .shadow(
                    color: blur > 0.2
                        ? Color.black.opacity(style.backdropPreset.isLightSurface ? 0.22 : 0.40)
                        : .clear,
                    radius: blur / 2,
                    y: blur * CGFloat(ScreenshotExportLayout.shadowOffsetPerBlur)
                )
            }
            .frame(width: max(canvasW, 20), height: max(canvasH, 20))
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .frame(height: 142)
    }
}
