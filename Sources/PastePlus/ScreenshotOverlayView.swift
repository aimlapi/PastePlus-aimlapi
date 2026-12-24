import AppKit
import PastePlusCore
import SwiftUI
import VisionKit

private enum ScreenshotOverlayGeometry {
    static func localRect(_ rect: ScreenshotRect, origin: CGPoint, screenHeight: Double) -> CGRect {
        let x = rect.minX - Double(origin.x)
        let yFromBottom = rect.minY - Double(origin.y)
        let y = screenHeight - yFromBottom - rect.height
        return CGRect(x: x, y: y, width: rect.width, height: rect.height)
    }

    static func previewCornerRadius(style: ScreenshotStyle, content: CGRect) -> CGFloat {
        let maxR = min(content.width, content.height) / 2
        return CGFloat(min(max(style.cornerRadius, 0), Double(maxR)))
    }

    static func previewPadding(style: ScreenshotStyle) -> CGFloat {
        CGFloat(max(0, style.contentPadding))
    }
}

/// Isolated `.selecting` hover layer observing only `ScreenshotHoverState`,
/// keeping the full-screen frozen screenshot `Image` out of 60–120 Hz hover diffs.
private struct ScreenshotSelectingHoverOverlay: View {
    @ObservedObject var hoverState: ScreenshotHoverState
    let displayID: CGDirectDisplayID
    let showsHintOnDisplay: (ScreenshotRect) -> Bool
    let size: CGSize
    let origin: CGPoint
    let screenHeight: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: !hoverState.isAnimating)) { _ in
            let sample = hoverState.sample() ?? hoverState.snapTarget.map {
                ScreenshotSnapMorph.Sample(
                    rect: $0.rect,
                    cornerRadius: ScreenshotHoverPolicy.cornerRadius(for: $0.kind),
                    settled: true
                )
            }
            let _ = {
                if hoverState.isAnimating, sample?.settled ?? true {
                    hoverState.notifySettledIfNeeded()
                }
            }()
            ZStack(alignment: .topLeading) {
                Canvas { context, canvasSize in
                    if let sample, let slice = hoverState.occludedPreview?.slice(for: displayID) {
                        let local = ScreenshotOverlayGeometry.localRect(sample.rect, origin: origin, screenHeight: screenHeight)
                        let windowLocal = ScreenshotOverlayGeometry.localRect(
                            slice.appKitRect,
                            origin: origin,
                            screenHeight: screenHeight
                        )
                        if windowLocal.intersects(CGRect(origin: .zero, size: canvasSize)) {
                            let radius = CGFloat(max(0, sample.cornerRadius))
                            let clipPath = radius > 0.01
                                ? Path(roundedRect: local, cornerRadius: radius, style: .continuous)
                                : Path(local)
                            context.drawLayer { layer in
                                layer.clip(to: clipPath)
                                layer.draw(Image(nsImage: slice.previewImage), in: windowLocal)
                            }
                        }
                    }

                    var maskPath = Path(CGRect(origin: .zero, size: canvasSize))
                    if let sample {
                        let local = ScreenshotOverlayGeometry.localRect(sample.rect, origin: origin, screenHeight: screenHeight)
                        let radius = CGFloat(max(0, sample.cornerRadius))
                        if radius > 0.01 {
                            maskPath.addRoundedRect(
                                in: local,
                                cornerSize: CGSize(width: radius, height: radius),
                                style: .continuous
                            )
                        } else {
                            maskPath.addRect(local)
                        }
                    }
                    context.fill(
                        maskPath,
                        with: .color(.black.opacity(0.50)),
                        style: FillStyle(eoFill: true)
                    )

                    if let sample {
                        let local = ScreenshotOverlayGeometry.localRect(sample.rect, origin: origin, screenHeight: screenHeight)
                        let lineWidth: CGFloat = 2
                        let insetRect = local.width > lineWidth && local.height > lineWidth
                            ? local.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
                            : local
                        let radius = max(0, CGFloat(sample.cornerRadius) - lineWidth / 2)
                        let borderPath = radius > 0.01
                            ? Path(roundedRect: insetRect, cornerRadius: radius, style: .continuous)
                            : Path(insetRect)
                        context.stroke(borderPath, with: .color(PanelDesign.accent), lineWidth: lineWidth)
                    }
                }
                .allowsHitTesting(false)

                if let sample, let hint = hoverState.snapLevelHint, showsHintOnDisplay(sample.rect) {
                    let local = ScreenshotOverlayGeometry.localRect(sample.rect, origin: origin, screenHeight: screenHeight)
                    let clampedX = min(max(local.midX, 90), max(90, size.width - 90))
                    Text(hint)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(ScreenshotToolbarChrome.label)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            ScreenshotChromeBackground(
                                shape: PanelChromeShape(role: .capsule, corner: 5),
                                isNativeCapsule: true,
                                opacityMultiplier: 0.92
                            )
                        )
                        .overlay(
                            PanelChromeBorder(
                                role: .capsule,
                                color: ScreenshotToolbarChrome.usesStructuredChrome
                                    ? ScreenshotToolbarChrome.panelStroke
                                    : Color.clear,
                                calibrationColor: PanelDesign.accent,
                                corner: 5
                            )
                        )
                        .position(x: clampedX, y: max(18, local.minY - 16))
                        .allowsHitTesting(false)
                }
            }
        }
        .onAppear {
            hoverState.setReduceMotion(reduceMotion)
        }
        .onChange(of: reduceMotion) { _, value in
            hoverState.setReduceMotion(value)
        }
    }
}

/// Isolated dim-mask & live backdrop/window-chrome overlay observing `ScreenshotSelectionDragState`.
private struct ScreenshotDimOverlayView: View {
    let phase: CaptureInteractionState
    let selection: ScreenshotRect?
    @ObservedObject var selectionDragState: ScreenshotSelectionDragState
    let origin: CGPoint
    let screenHeight: Double
    let style: ScreenshotStyle
    let autoBackdropStops: ScreenshotBackdropGradientStops?

    private var activeSelection: ScreenshotRect? {
        switch phase {
        case .annotating, .exporting, .scrollingCapture:
            return selection
        case .selecting, .idle:
            return selectionDragState.draftSelection ?? selection
        }
    }

    var body: some View {
        Canvas { context, canvasSize in
            let fullBounds = CGRect(origin: .zero, size: canvasSize)
            if let rect = activeSelection {
                let content = ScreenshotOverlayGeometry.localRect(rect, origin: origin, screenHeight: screenHeight)
                let showFraming = phase == .annotating || phase == .exporting
                let effectiveStyle = showFraming ? style : ScreenshotStyle(
                    cornerRadius: style.cornerRadius,
                    shadowEnabled: false,
                    contentPadding: style.contentPadding
                )
                let layout = ScreenshotExportLayout.framedLayout(
                    contentWidth: Double(content.width),
                    contentHeight: Double(content.height),
                    style: effectiveStyle,
                    scale: 1.0
                )
                let radius = CGFloat(layout.cornerRadius)
                let chromeH = CGFloat(layout.chromeHeight)
                let padX = CGFloat(layout.paddingX)
                let padY = CGFloat(layout.paddingY)
                let cardRect = CGRect(
                    x: content.minX,
                    y: content.minY - chromeH,
                    width: content.width,
                    height: content.height + chromeH
                )
                let outerRect = CGRect(
                    x: cardRect.minX - padX,
                    y: cardRect.minY - padY,
                    width: CGFloat(layout.canvasWidth),
                    height: CGFloat(layout.canvasHeight)
                )
                let cardPath = Path(roundedRect: cardRect, cornerRadius: radius, style: .continuous)

                if showFraming && effectiveStyle.backdropPreset != .none {
                    var outerMask = Path(fullBounds)
                    outerMask.addRect(outerRect)
                    context.fill(
                        outerMask,
                        with: .color(.black.opacity(0.50)),
                        style: FillStyle(eoFill: true)
                    )

                    let colors = ScreenshotBackdropVisuals.gradientColors(
                        for: effectiveStyle.backdropPreset,
                        autoStops: autoBackdropStops
                    )
                    let gradientShading = GraphicsContext.Shading.linearGradient(
                        Gradient(colors: colors),
                        startPoint: CGPoint(x: outerRect.minX, y: outerRect.minY),
                        endPoint: CGPoint(x: outerRect.maxX, y: outerRect.maxY)
                    )

                    var backdropRing = Path(outerRect)
                    backdropRing.addPath(cardPath)
                    context.fill(backdropRing, with: gradientShading, style: FillStyle(eoFill: true))

                    if chromeH > 0.5 {
                        let chromeRect = CGRect(
                            x: cardRect.minX,
                            y: cardRect.minY,
                            width: cardRect.width,
                            height: chromeH
                        )
                        context.drawLayer { layer in
                            layer.clip(to: cardPath)
                            if effectiveStyle.windowChrome == .minimalBar {
                                layer.fill(Path(chromeRect), with: gradientShading)
                            }
                            ScreenshotBackdropVisuals.drawWindowChrome(
                                effectiveStyle.windowChrome,
                                in: chromeRect,
                                context: &layer
                            )
                        }
                    }
                } else {
                    if padX > 0.5 || padY > 0.5 {
                        let outerRadius = radius + min(padX, padY) * 0.15
                        var outerMask = Path(fullBounds)
                        outerMask.addRoundedRect(
                            in: outerRect,
                            cornerSize: CGSize(width: outerRadius, height: outerRadius),
                            style: .continuous
                        )
                        context.fill(
                            outerMask,
                            with: .color(.black.opacity(0.50)),
                            style: FillStyle(eoFill: true)
                        )

                        var paddingRing = Path(roundedRect: outerRect, cornerRadius: outerRadius, style: .continuous)
                        paddingRing.addPath(cardPath)
                        context.fill(
                            paddingRing,
                            with: .color(.black.opacity(0.225)),
                            style: FillStyle(eoFill: true)
                        )
                    } else {
                        var mask = Path(fullBounds)
                        mask.addPath(cardPath)
                        context.fill(
                            mask,
                            with: .color(.black.opacity(0.50)),
                            style: FillStyle(eoFill: true)
                        )
                    }

                    if showFraming && chromeH > 0.5 {
                        let chromeRect = CGRect(
                            x: cardRect.minX,
                            y: cardRect.minY,
                            width: cardRect.width,
                            height: chromeH
                        )
                        context.drawLayer { layer in
                            layer.clip(to: cardPath)
                            ScreenshotBackdropVisuals.drawWindowChrome(
                                effectiveStyle.windowChrome,
                                in: chromeRect,
                                context: &layer
                            )
                        }
                    }
                }
            } else {
                context.fill(Path(fullBounds), with: .color(.black.opacity(0.50)))
            }
        }
        .allowsHitTesting(false)
    }
}

/// Switches between the `.selecting` hover-snap overlay and the active-selection dim cutout
/// while keeping `ScreenshotOverlayView`'s background `Image` isolated from drag-selection diffs.
private struct ScreenshotBackdropOverlayView: View {
    let phase: CaptureInteractionState
    let selection: ScreenshotRect?
    let hoverState: ScreenshotHoverState
    @ObservedObject var selectionDragState: ScreenshotSelectionDragState
    let displayID: CGDirectDisplayID
    let showsHintOnDisplay: (ScreenshotRect) -> Bool
    let size: CGSize
    let origin: CGPoint
    let screenHeight: Double
    let style: ScreenshotStyle
    let autoBackdropStops: ScreenshotBackdropGradientStops?

    var body: some View {
        if phase == .selecting && selection == nil && selectionDragState.draftSelection == nil {
            ScreenshotSelectingHoverOverlay(
                hoverState: hoverState,
                displayID: displayID,
                showsHintOnDisplay: showsHintOnDisplay,
                size: size,
                origin: origin,
                screenHeight: screenHeight
            )
        } else {
            ScreenshotDimOverlayView(
                phase: phase,
                selection: selection,
                selectionDragState: selectionDragState,
                origin: origin,
                screenHeight: screenHeight,
                style: style,
                autoBackdropStops: autoBackdropStops
            )
        }
    }
}

/// Isolated shadow canvas so 60–120 Hz hoverTarget changes never re-run the Gaussian shadow filter.
private struct ScreenshotSelectionShadowView: View, Equatable {
    let cardSize: CGSize
    let outerSize: CGSize
    let outerMid: CGPoint
    let paddingX: CGFloat
    let paddingY: CGFloat
    let radius: CGFloat
    let blur: CGFloat
    let opacity: Double

    var body: some View {
        let cardPath = Path(
            roundedRect: CGRect(x: paddingX, y: paddingY, width: cardSize.width, height: cardSize.height),
            cornerRadius: radius,
            style: .continuous
        )
        Canvas { context, _ in
            context.drawLayer { layer in
                // SwiftUI 的阴影半径约为 Core Graphics 模糊值的一半。
                layer.addFilter(.shadow(
                    color: .black.opacity(opacity),
                    radius: blur / 2,
                    y: blur * ScreenshotExportLayout.shadowOffsetPerBlur
                ))
                layer.fill(cardPath, with: .color(.black))
            }
            context.blendMode = .destinationOut
            context.fill(cardPath, with: .color(.black))
        }
        .frame(width: max(outerSize.width, 1), height: max(outerSize.height, 1))
        .position(x: outerMid.x, y: outerMid.y)
        .allowsHitTesting(false)
    }
}

/// Isolated selection chrome observing `ScreenshotSelectionDragState` & `ScreenshotAnnotationInteractionState`.
private struct ScreenshotSelectionChromeView: View {
    let phase: CaptureInteractionState
    let selection: ScreenshotRect?
    @ObservedObject var selectionDragState: ScreenshotSelectionDragState
    @ObservedObject var interactionState: ScreenshotAnnotationInteractionState
    let isLongImageSession: Bool
    let isEditingPin: Bool
    let origin: CGPoint
    let screenHeight: Double
    let canvas: CGSize
    let style: ScreenshotStyle
    let toolbarFrame: CGRect?
    @State private var measuredSizeBadgeSize = CGSize(width: 84, height: 22)

    private var activeSelection: ScreenshotRect? {
        switch phase {
        case .annotating, .exporting, .scrollingCapture:
            return selection
        case .selecting, .idle:
            return selectionDragState.draftSelection ?? selection
        }
    }

    var body: some View {
        if let rect = activeSelection {
            let local = ScreenshotOverlayGeometry.localRect(rect, origin: origin, screenHeight: screenHeight)
            let showFraming = phase == .annotating || phase == .exporting
            let effectiveStyle = showFraming ? style : ScreenshotStyle(
                cornerRadius: style.cornerRadius,
                shadowEnabled: false,
                contentPadding: style.contentPadding
            )
            let layout = ScreenshotExportLayout.framedLayout(
                contentWidth: Double(local.width),
                contentHeight: Double(local.height),
                style: effectiveStyle,
                scale: 1.0
            )
            let radius = CGFloat(layout.cornerRadius)
            let chromeH = CGFloat(layout.chromeHeight)
            let padX = CGFloat(layout.paddingX)
            let padY = CGFloat(layout.paddingY)
            let cardRect = CGRect(
                x: local.minX,
                y: local.minY - chromeH,
                width: local.width,
                height: local.height + chromeH
            )
            let outerRect = CGRect(
                x: cardRect.minX - padX,
                y: cardRect.minY - padY,
                width: CGFloat(layout.canvasWidth),
                height: CGFloat(layout.canvasHeight)
            )
            let activeBorder: Bool = {
                switch interactionState.hoverTarget {
                case .selection, .resize:
                    return true
                case .none, .annotation:
                    return false
                }
            }()
            let borderWidth: CGFloat = activeBorder ? 2.5 : 1.5

            ZStack {
                if showFraming && effectiveStyle.backdropPreset != .none {
                    Rectangle()
                        .strokeBorder(
                            effectiveStyle.backdropPreset.isLightSurface
                                ? Color.black.opacity(0.18)
                                : Color.white.opacity(0.32),
                            lineWidth: 1
                        )
                        .frame(width: max(outerRect.width, 1), height: max(outerRect.height, 1))
                        .position(x: outerRect.midX, y: outerRect.midY)
                } else if padX > 0.5 || padY > 0.5 {
                    RoundedRectangle(cornerRadius: radius + min(padX, padY) * 0.15, style: .continuous)
                        .strokeBorder(
                            Color.white.opacity(0.35),
                            style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                        )
                        .frame(width: max(outerRect.width, 1), height: max(outerRect.height, 1))
                        .position(x: outerRect.midX, y: outerRect.midY)
                }

                if showFraming && layout.shadowBlur > 0.25 {
                    let shadowOpacity: Double = effectiveStyle.backdropPreset.isLightSurface
                        ? 0.22
                        : (effectiveStyle.backdropPreset != .none ? 0.38 : 0.42)
                    ScreenshotSelectionShadowView(
                        cardSize: cardRect.size,
                        outerSize: outerRect.size,
                        outerMid: CGPoint(x: outerRect.midX, y: outerRect.midY),
                        paddingX: padX,
                        paddingY: padY,
                        radius: radius,
                        blur: CGFloat(layout.shadowBlur),
                        opacity: shadowOpacity
                    )
                    .equatable()
                }

                if showFraming && effectiveStyle.cardBorderEnabled {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(
                            ScreenshotBackdropVisuals.cardBorderColor(for: effectiveStyle),
                            lineWidth: 1
                        )
                        .frame(width: max(cardRect.width, 1), height: max(cardRect.height, 1))
                        .position(x: cardRect.midX, y: cardRect.midY)
                }

                UnevenRoundedRectangle(
                    topLeadingRadius: chromeH > 0.5 ? 0 : radius,
                    bottomLeadingRadius: radius,
                    bottomTrailingRadius: radius,
                    topTrailingRadius: chromeH > 0.5 ? 0 : radius,
                    style: .continuous
                )
                    .strokeBorder(
                        PanelDesign.accent.opacity(showFraming && effectiveStyle.backdropPreset != .none && !activeBorder ? 0.65 : 1),
                        lineWidth: borderWidth
                    )
                    .frame(width: max(local.width, 1), height: max(local.height, 1))
                    .position(x: local.midX, y: local.midY)

                if phase == .annotating, !isLongImageSession, !isEditingPin {
                    ForEach(ScreenshotResizeHandle.allCases, id: \.self) { handle in
                        resizeHandle(handle, selection: local)
                    }
                }

                let badgeCenter = ScreenshotToolbarPlacement.sizeBadgeCenter(
                    selection: ScreenshotRect(
                        x: Double(local.minX),
                        y: Double(local.minY),
                        width: Double(local.width),
                        height: Double(local.height)
                    ),
                    previewPadding: Double(padY),
                    topInset: layout.topExtensionFromContent,
                    badgeWidth: Double(measuredSizeBadgeSize.width),
                    badgeHeight: Double(measuredSizeBadgeSize.height),
                    toolbarFrame: toolbarFrame.map {
                        ScreenshotRect(
                            x: Double($0.minX),
                            y: Double($0.minY),
                            width: Double($0.width),
                            height: Double($0.height)
                        )
                    },
                    canvasWidth: Double(canvas.width),
                    canvasHeight: Double(canvas.height)
                )

                let cropSizeText = "\(Int(rect.width.rounded())) × \(Int(rect.height.rounded()))"
                let badgeText: String = {
                    guard showFraming, layout.expandsCanvas else { return cropSizeText }
                    let outW = Int(layout.canvasWidth.rounded())
                    let outH = Int(layout.canvasHeight.rounded())
                    return "\(cropSizeText) → \(outW) × \(outH)"
                }()

                Text(badgeText)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(ScreenshotToolbarChrome.label)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        ScreenshotChromeBackground(
                            shape: PanelChromeShape(role: .capsule, corner: 5),
                            isNativeCapsule: true,
                            opacityMultiplier: 0.92
                        )
                    )
                    .overlay(
                        PanelChromeBorder(
                            role: .capsule,
                            color: ScreenshotToolbarChrome.usesStructuredChrome
                                ? ScreenshotToolbarChrome.panelStroke
                                : Color.clear,
                            calibrationColor: PanelDesign.accent,
                            corner: 5
                        )
                    )
                    .onGeometryChange(for: CGSize.self) { geometry in
                        geometry.size
                    } action: { newSize in
                        if abs(measuredSizeBadgeSize.width - newSize.width) > 0.5 ||
                            abs(measuredSizeBadgeSize.height - newSize.height) > 0.5 {
                            measuredSizeBadgeSize = newSize
                        }
                    }
                    .position(
                        x: badgeCenter.x,
                        y: badgeCenter.y
                    )
            }
            .frame(width: canvas.width, height: canvas.height)
            .allowsHitTesting(false)
        }
    }

    private func resizeHandle(_ handle: ScreenshotResizeHandle, selection: CGRect) -> some View {
        let point: CGPoint = switch handle {
        case .top:
            CGPoint(x: selection.midX, y: selection.minY)
        case .bottom:
            CGPoint(x: selection.midX, y: selection.maxY)
        case .left:
            CGPoint(x: selection.minX, y: selection.midY)
        case .right:
            CGPoint(x: selection.maxX, y: selection.midY)
        case .topLeft:
            CGPoint(x: selection.minX, y: selection.minY)
        case .topRight:
            CGPoint(x: selection.maxX, y: selection.minY)
        case .bottomLeft:
            CGPoint(x: selection.minX, y: selection.maxY)
        case .bottomRight:
            CGPoint(x: selection.maxX, y: selection.maxY)
        }
        let isActive = interactionState.hoverTarget == .resize(handle)
        return Circle()
            .fill(isActive ? PanelDesign.accent : Color.white)
            .overlay(Circle().strokeBorder(PanelDesign.accent, lineWidth: 1.5))
            .frame(width: isActive ? 9 : 7, height: isActive ? 9 : 7)
            .position(point)
    }
}

private struct ScreenshotSelectionMoveBadgeView: View {
    @ObservedObject var interactionState: ScreenshotAnnotationInteractionState
    let selection: ScreenshotRect
    let origin: CGPoint
    let screenHeight: Double

    var body: some View {
        if case .selection = interactionState.hoverTarget {
            let local = ScreenshotOverlayGeometry.localRect(selection, origin: origin, screenHeight: screenHeight)
            Image(appSymbol: "arrow.up.and.down.and.arrow.left.and.right", pointSize: 14)
                .foregroundStyle(PanelDesign.accentForeground)
                .padding(8)
                .background(
                    PanelChromeShape(role: .control, corner: 7)
                        .fill(PanelDesign.accent.opacity(0.94))
                )
                .overlay(
                    PanelChromeBorder(
                        role: .control,
                        color: PanelDesign.accentSecondary.opacity(0.72),
                        calibrationColor: PanelDesign.danger,
                        corner: 7
                    )
                )
                .shadow(
                    color: ScreenshotToolbarChrome.shadowColor(regularOpacity: 0.25),
                    radius: ScreenshotToolbarChrome.shadowRadius(4),
                    x: ScreenshotToolbarChrome.shadowX(),
                    y: ScreenshotToolbarChrome.shadowY(1)
                )
                .position(x: local.midX, y: local.midY)
                .allowsHitTesting(false)
        }
    }
}

private struct ScreenshotColorPickHUDView: View {
    @ObservedObject var colorPickerState: ScreenshotColorPickerState
    let size: CGSize
    let origin: CGPoint
    let screenHeight: Double

    var body: some View {
        let pointer = colorPickerState.pickPointerLocation
        let localX = pointer.x - origin.x
        let localY = (origin.y + screenHeight) - pointer.y
        let text = colorPickerState.pickedPreview.map {
            PickedColorFormatting.string($0, format: colorPickerState.pickedFormat)
        } ?? "—"
        let swatch = colorPickerState.pickedPreview.map {
            Color(
                red: Double($0.r) / 255,
                green: Double($0.g) / 255,
                blue: Double($0.b) / 255
            )
        } ?? Color.gray
        let side = ScreenshotCaptureController.pickLoupeRadius * 2 + 1
        let pixels = colorPickerState.pickLoupePixels

        HStack(spacing: 8) {
            colorPickLoupe(side: side, pixels: pixels)
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(swatch)
                .frame(width: 18, height: 18)
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .stroke(Color.white.opacity(0.55), lineWidth: 1)
                )
            VStack(alignment: .leading, spacing: 1) {
                Text(text)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(ScreenshotToolbarChrome.label)
                Text(L("单击复制 · ⇧ 切换格式 · Esc 取消", "Click to copy · ⇧ Switch format · Esc Cancel"))
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            ScreenshotChromeBackground(shape: PanelChromeShape(role: .panel, corner: 10), nativeCornerRadius: 10)
                .shadow(
                    color: ScreenshotToolbarChrome.shadowColor(regularOpacity: 0.35),
                    radius: ScreenshotToolbarChrome.shadowRadius(10),
                    x: ScreenshotToolbarChrome.shadowX(),
                    y: ScreenshotToolbarChrome.shadowY(4)
                )
        )
        .overlay(
            PanelChromeBorder(
                role: .panel,
                color: ScreenshotToolbarChrome.panelStroke,
                calibrationColor: PanelDesign.accent,
                corner: 10
            )
        )
        .position(
            x: min(max(localX + 72, 90), size.width - 90),
            y: min(max(localY + 68, 56), size.height - 48)
        )
        .allowsHitTesting(false)
        .zIndex(200)
    }

    private func colorPickLoupe(side: Int, pixels: [PickedColor]) -> some View {
        let cell: CGFloat = 7
        return Canvas { context, _ in
            guard pixels.count == side * side, side > 0 else { return }
            for row in 0..<side {
                for col in 0..<side {
                    let color = pixels[row * side + col]
                    let rect = CGRect(
                        x: CGFloat(col) * cell,
                        y: CGFloat(row) * cell,
                        width: cell,
                        height: cell
                    )
                    context.fill(
                        Path(rect),
                        with: .color(
                            Color(
                                red: Double(color.r) / 255,
                                green: Double(color.g) / 255,
                                blue: Double(color.b) / 255
                            )
                        )
                    )
                }
            }
            let mid = CGFloat(side / 2) * cell
            context.stroke(
                Path(CGRect(x: mid, y: mid, width: cell, height: cell)),
                with: .color(.white),
                lineWidth: 1.5
            )
            context.stroke(
                Path(CGRect(x: mid, y: mid, width: cell, height: cell)),
                with: .color(.black),
                lineWidth: 0.8
            )
        }
        .frame(width: cell * CGFloat(side), height: cell * CGFloat(side))
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .stroke(Color.white.opacity(0.55), lineWidth: 1)
        )
    }
}

/// Caches baked committed annotations as a Retina `CGImage` plus per-annotation stroke `Path`
/// and rasterized text `NSImage`s so 60–120 Hz hover/drag never re-rasterizes committed strokes.
@MainActor
private final class ScreenshotAnnotationRenderCache: ObservableObject {
    struct BakeKey: Equatable {
        let annotations: [ScreenshotAnnotation]
        let localSize: CGSize
        let localOriginIfSpatialSourcesUsed: CGPoint?
        let canvasSize: CGSize
        let cornerRadius: CGFloat
        let mosaicBlockSize: Double?
        let mosaicPreviewID: ObjectIdentifier?
        let restoreSourceID: ObjectIdentifier?
        let isScopedRestoreSource: Bool
        let scale: CGFloat
    }

    private struct PathKey: Hashable {
        let id: UUID
        let pointCount: Int
        let firstX: Double
        let firstY: Double
        let lastX: Double
        let lastY: Double
        let localWidth: Double
        let localHeight: Double
        let lineWidth: Double
        let lineStyle: ScreenshotLineStyle
        let kind: ScreenshotAnnotationKind
    }

    private struct TextKey: Hashable {
        let id: UUID
        let text: String
        let sequenceNumber: Int?
        let fontSize: Double
        let colorHex: UInt32
        let width: Double
        let height: Double
    }

    private var bakedKey: BakeKey?
    private var bakedImage: CGImage?
    private var bakedScale: CGFloat = 2
    private var pathCache: [PathKey: Path] = [:]
    private var textImageCache: [TextKey: NSImage] = [:]

    deinit {
        bakedImage = nil
        pathCache.removeAll()
        textImageCache.removeAll()
    }

    func invalidateAll() {
        bakedKey = nil
        bakedImage = nil
        pathCache.removeAll()
        textImageCache.removeAll()
    }

    func invalidateBakedImage() {
        bakedKey = nil
        bakedImage = nil
    }

    func bakedCGImage(
        for key: BakeKey,
        allowRebake: Bool,
        renderView: () -> AnyView
    ) -> (image: CGImage, scale: CGFloat)? {
        if key.annotations.isEmpty || key.localSize.width < 1 || key.localSize.height < 1 {
            invalidateBakedImage()
            return nil
        }
        if bakedKey == key, let bakedImage {
            return (bakedImage, bakedScale)
        }
        guard allowRebake else {
            return nil
        }
        let renderer = ImageRenderer(content: renderView())
        renderer.scale = key.scale
        renderer.proposedSize = ProposedViewSize(key.localSize)
        guard let cgImage = renderer.cgImage else {
            return nil
        }
        bakedKey = key
        bakedImage = cgImage
        bakedScale = key.scale
        return (cgImage, key.scale)
    }

    func cachedStrokePath(
        for annotation: ScreenshotAnnotation,
        in local: CGRect,
        geometryWidth: CGFloat,
        isCacheable: Bool,
        builder: () -> Path
    ) -> Path {
        guard isCacheable, let first = annotation.points.first, let last = annotation.points.last else {
            return builder()
        }
        let key = PathKey(
            id: annotation.id,
            pointCount: annotation.points.count,
            firstX: first.x,
            firstY: first.y,
            lastX: last.x,
            lastY: last.y,
            localWidth: Double(local.width),
            localHeight: Double(local.height),
            lineWidth: Double(geometryWidth),
            lineStyle: annotation.lineStyle,
            kind: annotation.kind
        )
        if let cached = pathCache[key] {
            return cached
        }
        if pathCache.count >= 256 {
            pathCache.removeAll(keepingCapacity: true)
        }
        let path = builder()
        pathCache[key] = path
        return path
    }

    func cachedTextImage(
        for annotation: ScreenshotAnnotation,
        textRect: CGRect,
        fontSize: CGFloat,
        isCacheable: Bool,
        builder: () -> NSImage
    ) -> NSImage {
        guard isCacheable else {
            return builder()
        }
        let key = TextKey(
            id: annotation.id,
            text: annotation.text,
            sequenceNumber: annotation.sequenceNumber,
            fontSize: Double(fontSize),
            colorHex: annotation.color.hex,
            width: Double(textRect.width),
            height: Double(textRect.height)
        )
        if let cached = textImageCache[key] {
            return cached
        }
        if textImageCache.count >= 128 {
            textImageCache.removeAll(keepingCapacity: true)
        }
        let img = builder()
        textImageCache[key] = img
        return img
    }
}

private struct ScreenshotAnnotationLayerView: View {
    let annotations: [ScreenshotAnnotation]
    let textDraftAnnotationID: UUID?
    let selectedAnnotationID: UUID?
    let annotationSelectionFeedbackID: UUID?
    let isDraggingMove: Bool
    let isScopedRestoreSource: Bool
    let mosaicPreview: NSImage?
    let mosaicBlockSize: Double
    let restoreSource: NSImage
    let displayScale: CGFloat
    let selection: ScreenshotRect
    let origin: CGPoint
    let screenHeight: Double
    let canvasSize: CGSize
    let cornerRadius: CGFloat
    let hasWindowChrome: Bool
    @ObservedObject var interactionState: ScreenshotAnnotationInteractionState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectionPulseOpacity: Double = 1
    @StateObject private var cache = ScreenshotAnnotationRenderCache()

    var body: some View {
        let local = ScreenshotOverlayGeometry.localRect(selection, origin: origin, screenHeight: screenHeight)
        let committed = annotations.filter { $0.id != textDraftAnnotationID }
        let draft = interactionState.draftAnnotation
        let hoveredID: UUID? = {
            if case let .annotation(id) = interactionState.hoverTarget { return id }
            return nil
        }()
        let isPulsing = selectedAnnotationID != nil && selectionPulseOpacity < 0.999
        let hasActiveHover = hoveredID != nil && hoveredID != selectedAnnotationID
        let usesMosaicOrRestore = committed.contains { $0.kind == .mosaic || $0.kind == .eraser }
        let shouldBake = !isPulsing
            && !hasActiveHover
            && (committed.count >= 12 || (usesMosaicOrRestore && committed.count >= 4))
        let _ = committed.isEmpty ? cache.invalidateBakedImage() : ()
        let bakeKey = ScreenshotAnnotationRenderCache.BakeKey(
            annotations: committed,
            localSize: local.size,
            localOriginIfSpatialSourcesUsed: (usesMosaicOrRestore && !isScopedRestoreSource) ? local.origin : nil,
            canvasSize: canvasSize,
            cornerRadius: cornerRadius,
            mosaicBlockSize: committed.contains(where: { $0.kind == .mosaic }) ? mosaicBlockSize : nil,
            mosaicPreviewID: committed.contains(where: { $0.kind == .mosaic }) ? mosaicPreview.map(ObjectIdentifier.init) : nil,
            restoreSourceID: committed.contains(where: { $0.kind == .eraser }) ? ObjectIdentifier(restoreSource) : nil,
            isScopedRestoreSource: isScopedRestoreSource,
            scale: max(displayScale, 1)
        )

        let baked: (image: CGImage, scale: CGFloat)? = shouldBake
            ? cache.bakedCGImage(for: bakeKey, allowRebake: !isDraggingMove) {
                AnyView(
                    committedContentView(
                        annotations: committed,
                        local: local,
                        hoveredID: nil,
                        applySelectionPulse: false
                    )
                    .frame(width: max(local.width, 1), height: max(local.height, 1))
                )
            }
            : nil

        Group {
            if let baked {
                Canvas { context, _ in
                    let localBounds = CGRect(origin: .zero, size: local.size)
                    context.draw(
                        Image(decorative: baked.image, scale: baked.scale),
                        in: localBounds
                    )
                    if let draft {
                        drawDraftLayer(draft, local: local, context: &context)
                    }
                }
            } else {
                let all = committed + (draft.map { [$0] } ?? [])
                committedContentView(
                    annotations: all,
                    local: local,
                    hoveredID: hoveredID,
                    applySelectionPulse: true
                )
            }
        }
        .frame(width: max(local.width, 1), height: max(local.height, 1))
        .clipShape(
            UnevenRoundedRectangle(
                topLeadingRadius: hasWindowChrome ? 0 : cornerRadius,
                bottomLeadingRadius: cornerRadius,
                bottomTrailingRadius: cornerRadius,
                topTrailingRadius: hasWindowChrome ? 0 : cornerRadius,
                style: .continuous
            )
        )
        .position(x: local.midX, y: local.midY)
        .allowsHitTesting(false)
        .task(id: annotationSelectionFeedbackID) {
            selectionPulseOpacity = 1
            guard annotationSelectionFeedbackID != nil else { return }
            withAnimation(PanelDesign.quickAnimation) {
                selectionPulseOpacity = reduceMotion ? 0.9 : 0.7
            }
            do {
                try await Task.sleep(for: .milliseconds(120))
            } catch {
                return
            }
            withAnimation(PanelDesign.quickAnimation) {
                selectionPulseOpacity = 1
            }
        }
        .onDisappear {
            cache.invalidateAll()
        }
    }

    @ViewBuilder
    private func committedContentView(
        annotations all: [ScreenshotAnnotation],
        local: CGRect,
        hoveredID: UUID?,
        applySelectionPulse: Bool
    ) -> some View {
        let segments = ScreenshotAnnotationLayering.segments(from: all)
        ZStack {
            ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                if let mosaicPreview, !segment.mosaics.isEmpty {
                    mosaicSegmentOverlay(
                        segment.mosaics,
                        preview: mosaicPreview,
                        canvasSize: canvasSize,
                        local: local
                    )
                }

                Canvas { context, _ in
                    let localBounds = CGRect(origin: .zero, size: local.size)

                    for annotation in segment.mosaics {
                        let selected = annotation.id == selectedAnnotationID
                        let highlighted = !selected && annotation.id == hoveredID
                        if selected || highlighted {
                            let bounds = CGRect(
                                x: min(annotation.startX, annotation.endX) * local.width,
                                y: min(annotation.startY, annotation.endY) * local.height,
                                width: abs(annotation.endX - annotation.startX) * local.width,
                                height: abs(annotation.endY - annotation.startY) * local.height
                            )
                            if highlighted {
                                context.stroke(Path(bounds), with: .color(PanelDesign.accent), lineWidth: 2)
                            }
                            if selected && applySelectionPulse {
                                context.fill(
                                    Path(bounds),
                                    with: .color(.white.opacity(0.3 * (1 - selectionPulseOpacity)))
                                )
                            }
                        }
                    }

                    for annotation in segment.highlighters {
                        let selected = annotation.id == selectedAnnotationID
                        let needsPulseLayer = applySelectionPulse && selected && selectionPulseOpacity < 0.999
                        let isCacheable = annotation.id != interactionState.draftAnnotation?.id
                        if needsPulseLayer {
                            context.drawLayer { layerCtx in
                                layerCtx.opacity = selectionPulseOpacity
                                drawAnnotation(
                                    annotation,
                                    in: localBounds,
                                    context: &layerCtx,
                                    highlighted: !selected && annotation.id == hoveredID,
                                    isCacheable: isCacheable
                                )
                            }
                        } else {
                            drawAnnotation(
                                annotation,
                                in: localBounds,
                                context: &context,
                                highlighted: !selected && annotation.id == hoveredID,
                                isCacheable: isCacheable
                            )
                        }
                    }

                    for annotation in segment.foregrounds {
                        let selected = annotation.id == selectedAnnotationID
                        let needsPulseLayer = applySelectionPulse && selected && selectionPulseOpacity < 0.999
                        let isCacheable = annotation.id != interactionState.draftAnnotation?.id
                        if needsPulseLayer {
                            context.drawLayer { layerCtx in
                                layerCtx.opacity = selectionPulseOpacity
                                drawAnnotation(
                                    annotation,
                                    in: localBounds,
                                    context: &layerCtx,
                                    highlighted: !selected && annotation.id == hoveredID,
                                    isCacheable: isCacheable
                                )
                            }
                        } else {
                            drawAnnotation(
                                annotation,
                                in: localBounds,
                                context: &context,
                                highlighted: !selected && annotation.id == hoveredID,
                                isCacheable: isCacheable
                            )
                        }
                    }

                    if let restoreMask = segment.restoreMask {
                        drawRestoreMask(
                            restoreMask,
                            restoreSource: restoreSource,
                            local: local,
                            canvasSize: canvasSize,
                            context: &context
                        )
                    }
                }
            }
        }
    }

    private func drawDraftLayer(
        _ draft: ScreenshotAnnotation,
        local: CGRect,
        context: inout GraphicsContext
    ) {
        let localBounds = CGRect(origin: .zero, size: local.size)
        if draft.kind == .mosaic, let mosaicPreview {
            let minX = min(draft.startX, draft.endX) * local.width
            let maxX = max(draft.startX, draft.endX) * local.width
            let minY = min(draft.startY, draft.endY) * local.height
            let maxY = max(draft.startY, draft.endY) * local.height
            let rect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            if rect.width > 0, rect.height > 0 {
                context.drawLayer { layerCtx in
                    layerCtx.clip(to: Path(rect))
                    let imageRect = isScopedRestoreSource
                        ? CGRect(origin: .zero, size: local.size)
                        : CGRect(x: -local.minX, y: -local.minY, width: canvasSize.width, height: canvasSize.height)
                    layerCtx.draw(Image(nsImage: mosaicPreview), in: imageRect)
                }
            }
            return
        }
        if draft.kind == .eraser {
            drawRestoreMask(
                draft,
                restoreSource: restoreSource,
                local: local,
                canvasSize: canvasSize,
                context: &context
            )
            return
        }
        drawAnnotation(
            draft,
            in: localBounds,
            context: &context,
            highlighted: false,
            isCacheable: false
        )
    }

    @ViewBuilder
    private func mosaicSegmentOverlay(
        _ mosaics: [ScreenshotAnnotation],
        preview: NSImage,
        canvasSize: CGSize,
        local: CGRect
    ) -> some View {
        if !mosaics.isEmpty {
            Image(nsImage: preview)
                .resizable()
                .interpolation(.none)
                .frame(
                    width: isScopedRestoreSource ? local.width : canvasSize.width,
                    height: isScopedRestoreSource ? local.height : canvasSize.height
                )
                .position(
                    x: isScopedRestoreSource ? local.width / 2 : (canvasSize.width / 2 - local.minX),
                    y: isScopedRestoreSource ? local.height / 2 : (canvasSize.height / 2 - local.minY)
                )
                .mask(
                    Canvas { context, _ in
                        for annotation in mosaics {
                            let start = CGPoint(
                                x: annotation.startX * local.width,
                                y: annotation.startY * local.height
                            )
                            let end = CGPoint(
                                x: annotation.endX * local.width,
                                y: annotation.endY * local.height
                            )
                            let rect = CGRect(
                                x: min(start.x, end.x),
                                y: min(start.y, end.y),
                                width: abs(end.x - start.x),
                                height: abs(end.y - start.y)
                            )
                            context.fill(Path(rect), with: .color(.white))
                        }
                    }
                )
                .allowsHitTesting(false)
        }
    }

    private func drawRestoreMask(
        _ annotation: ScreenshotAnnotation,
        restoreSource: NSImage,
        local: CGRect,
        canvasSize: CGSize,
        context: inout GraphicsContext
    ) {
        guard !annotation.points.isEmpty else { return }
        let shorter = min(local.width, local.height)
        let lineWidth = max(1, annotation.lineWidthNormalized * shorter)
        let clipPath = cache.cachedStrokePath(
            for: annotation,
            in: local,
            geometryWidth: lineWidth,
            isCacheable: annotation.id != interactionState.draftAnnotation?.id
        ) {
            let localPoints = annotation.points.map {
                ScreenshotPoint(x: $0.x * local.width, y: $0.y * local.height)
            }
            let first = localPoints[0]
            if localPoints.count == 1 {
                let r = lineWidth / 2
                return Path(ellipseIn: CGRect(x: first.x - r, y: first.y - r, width: lineWidth, height: lineWidth))
            }
            let points = ScreenshotPenGeometry.strokePoints(localPoints, lineWidth: Double(lineWidth))
            var rawPath = Path()
            rawPath.addLines(points.map { CGPoint(x: $0.x, y: $0.y) })
            return rawPath.strokedPath(StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
        }
        context.drawLayer { layerCtx in
            layerCtx.clip(to: clipPath)
            let imageRect = isScopedRestoreSource
                ? CGRect(origin: .zero, size: local.size)
                : CGRect(x: -local.minX, y: -local.minY, width: canvasSize.width, height: canvasSize.height)
            layerCtx.draw(Image(nsImage: restoreSource), in: imageRect)
        }
    }

    private func drawAnnotation(
        _ annotation: ScreenshotAnnotation,
        in local: CGRect,
        context: inout GraphicsContext,
        highlighted: Bool,
        isCacheable: Bool
    ) {
        let start = CGPoint(
            x: annotation.startX * local.width,
            y: annotation.startY * local.height
        )
        let end = CGPoint(
            x: annotation.endX * local.width,
            y: annotation.endY * local.height
        )
        let shorter = min(local.width, local.height)
        let lineWidth = max(1, annotation.lineWidthNormalized * shorter)
        let rgb = annotation.color.rgb
        let base = Color(red: rgb.r, green: rgb.g, blue: rgb.b)
        let color = highlighted ? base.opacity(0.92) : base
        let drawWidth = highlighted ? lineWidth + 1.0 : lineWidth

        if annotation.kind == .mosaic {
            if highlighted {
                let rect = CGRect(
                    x: min(start.x, end.x),
                    y: min(start.y, end.y),
                    width: abs(end.x - start.x),
                    height: abs(end.y - start.y)
                )
                context.stroke(Path(rect), with: .color(PanelDesign.accent), lineWidth: 2)
            }
            return
        }

        // 高亮只加粗笔画；波形、虚线间隔、平滑都按原始线宽计算，悬停时形状不变。
        if annotation.kind == .pen {
            strokePen(
                annotation,
                in: local,
                lineWidth: drawWidth,
                geometryWidth: lineWidth,
                color: color,
                context: &context,
                isCacheable: isCacheable
            )
            return
        }

        strokeAnnotation(
            annotation,
            in: local,
            start: start,
            end: end,
            shorter: shorter,
            lineWidth: drawWidth,
            geometryWidth: lineWidth,
            color: color,
            context: &context,
            isCacheable: isCacheable
        )
        drawSequenceBadge(
            annotation,
            start: start,
            shorter: shorter,
            lineWidth: lineWidth,
            color: color,
            context: &context
        )
    }

    /// 矩形、直线、箭头的序号徽标，画在起点上方；与导出共用同一套几何。
    private func drawSequenceBadge(
        _ annotation: ScreenshotAnnotation,
        start: CGPoint,
        shorter: CGFloat,
        lineWidth: CGFloat,
        color: Color,
        context: inout GraphicsContext
    ) {
        guard annotation.kind.drawsSequenceBadge, let number = annotation.sequenceNumber else { return }
        let badge = ScreenshotSequenceBadgeGeometry.layout(
            startX: Double(start.x),
            startY: Double(start.y),
            selectionShortSide: Double(shorter),
            lineWidth: Double(lineWidth)
        )
        let circle = CGRect(
            x: badge.centerX - badge.radius,
            y: badge.centerY - badge.radius,
            width: badge.radius * 2,
            height: badge.radius * 2
        )
        context.fill(Path(ellipseIn: circle), with: .color(color))
        let label = context.resolve(
            Text("\(number)")
                .font(.system(size: badge.fontSize, weight: .bold).monospacedDigit())
                .foregroundStyle(
                    ScreenshotSequenceBadgeGeometry.usesDarkLabel(on: annotation.color) ? Color.black : Color.white
                )
        )
        context.draw(label, at: CGPoint(x: badge.centerX, y: badge.centerY), anchor: .center)
    }

    /// 画笔笔迹：点先换算到本地坐标，再按线型生成折线。
    private func strokePen(
        _ annotation: ScreenshotAnnotation,
        in local: CGRect,
        lineWidth: CGFloat,
        geometryWidth: CGFloat,
        color: Color,
        context: inout GraphicsContext,
        isCacheable: Bool
    ) {
        guard !annotation.points.isEmpty else { return }
        let path = cache.cachedStrokePath(
            for: annotation,
            in: local,
            geometryWidth: geometryWidth,
            isCacheable: isCacheable
        ) {
            let localPoints = annotation.points.map {
                ScreenshotPoint(x: $0.x * local.width, y: $0.y * local.height)
            }
            let first = localPoints[0]
            var built = Path()
            if localPoints.count == 1 {
                // 只有一个点时画一个圆点，按下的瞬间就有反馈。
                built.move(to: CGPoint(x: first.x, y: first.y))
                built.addLine(to: CGPoint(x: first.x, y: first.y))
            } else {
                let points = annotation.lineStyle == .wavy
                    ? ScreenshotPenGeometry.wavePoints(localPoints, lineWidth: Double(geometryWidth))
                    : ScreenshotPenGeometry.strokePoints(localPoints, lineWidth: Double(geometryWidth))
                built.addLines(points.map { CGPoint(x: $0.x, y: $0.y) })
            }
            return built
        }
        let dash = annotation.lineStyle == .dashed
            ? ScreenshotLineGeometry.dashPattern(lineWidth: Double(geometryWidth)).map { CGFloat($0) }
            : []
        context.stroke(
            path,
            with: .color(color),
            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round, dash: dash)
        )
    }

    private func strokeAnnotation(
        _ annotation: ScreenshotAnnotation,
        in local: CGRect,
        start: CGPoint,
        end: CGPoint,
        shorter: CGFloat,
        lineWidth: CGFloat,
        geometryWidth: CGFloat,
        color: Color,
        context: inout GraphicsContext,
        isCacheable: Bool
    ) {
        switch annotation.kind {
        case .mosaic, .pen, .eraser:
            break

        case .line:
            var path = Path()
            switch annotation.lineStyle {
            case .solid, .dashed:
                path.move(to: start)
                path.addLine(to: end)
            case .wavy:
                let points = ScreenshotLineGeometry.wavePoints(
                    startX: Double(start.x),
                    startY: Double(start.y),
                    endX: Double(end.x),
                    endY: Double(end.y),
                    lineWidth: Double(geometryWidth)
                )
                path.addLines(points.map { CGPoint(x: $0.x, y: $0.y) })
            }
            let dash = annotation.lineStyle == .dashed
                ? ScreenshotLineGeometry.dashPattern(lineWidth: Double(geometryWidth)).map { CGFloat($0) }
                : []
            context.stroke(
                path,
                with: .color(color),
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round, dash: dash)
            )

        case .rectangle:
            let rect = CGRect(
                x: min(start.x, end.x),
                y: min(start.y, end.y),
                width: abs(end.x - start.x),
                height: abs(end.y - start.y)
            )
            let radius = annotation.rectangleCornerRadius(
                selectionShortSide: Double(shorter),
                rectWidth: Double(rect.width),
                rectHeight: Double(rect.height)
            )
            let path = radius > 0
                ? Path(roundedRect: rect, cornerRadius: CGFloat(radius), style: .circular)
                : Path(rect)
            context.stroke(path, with: .color(color), lineWidth: lineWidth)

        case .ellipse:
            let rect = CGRect(
                x: min(start.x, end.x),
                y: min(start.y, end.y),
                width: abs(end.x - start.x),
                height: abs(end.y - start.y)
            )
            let path: Path
            if annotation.lineStyle == .wavy {
                let cx = Double(rect.midX)
                let cy = Double(rect.midY)
                let rx = Double(rect.width) / 2
                let ry = Double(rect.height) / 2
                let count = 72
                let ovalPoints = (0...count).map { step -> ScreenshotPoint in
                    let angle = (Double(step) / Double(count)) * (2 * .pi)
                    return ScreenshotPoint(x: cx + rx * cos(angle), y: cy + ry * sin(angle))
                }
                let wave = ScreenshotPenGeometry.wavePoints(ovalPoints, lineWidth: Double(geometryWidth))
                var wavyPath = Path()
                wavyPath.addLines(wave.map { CGPoint(x: $0.x, y: $0.y) })
                wavyPath.closeSubpath()
                path = wavyPath
            } else {
                path = Path(ellipseIn: rect)
            }
            let dash = annotation.lineStyle == .dashed
                ? ScreenshotLineGeometry.dashPattern(lineWidth: Double(geometryWidth)).map { CGFloat($0) }
                : []
            context.stroke(
                path,
                with: .color(color),
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round, dash: dash)
            )

        case .highlighter:
            let fillOrStrokeColor = color.opacity(annotation.highlighterOpacity)
            if annotation.highlighterStyle == .rectangle {
                let rect = CGRect(
                    x: min(start.x, end.x),
                    y: min(start.y, end.y),
                    width: abs(end.x - start.x),
                    height: abs(end.y - start.y)
                )
                context.fill(Path(rect), with: .color(fillOrStrokeColor))
                if lineWidth > geometryWidth + 0.25 {
                    context.stroke(Path(rect), with: .color(color.opacity(0.6)), lineWidth: 1.5)
                }
            } else {
                guard !annotation.points.isEmpty else { return }
                let path = cache.cachedStrokePath(
                    for: annotation,
                    in: local,
                    geometryWidth: geometryWidth,
                    isCacheable: isCacheable
                ) {
                    let localPoints = annotation.points.map {
                        ScreenshotPoint(x: $0.x * local.width, y: $0.y * local.height)
                    }
                    let first = localPoints[0]
                    var built = Path()
                    if localPoints.count == 1 {
                        built.move(to: CGPoint(x: first.x, y: first.y))
                        built.addLine(to: CGPoint(x: first.x, y: first.y))
                    } else {
                        let points = ScreenshotPenGeometry.strokePoints(localPoints, lineWidth: Double(geometryWidth))
                        built.addLines(points.map { CGPoint(x: $0.x, y: $0.y) })
                    }
                    return built
                }
                context.stroke(
                    path,
                    with: .color(fillOrStrokeColor),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
                )
            }

        case .stepStamp:
            let stamp = ScreenshotStepStampGeometry.layout(
                centerX: Double(start.x),
                centerY: Double(start.y),
                lineWidth: Double(geometryWidth)
            )
            let circle = CGRect(
                x: stamp.centerX - stamp.radius,
                y: stamp.centerY - stamp.radius,
                width: stamp.radius * 2,
                height: stamp.radius * 2
            )
            let usesDark = ScreenshotSequenceBadgeGeometry.usesDarkLabel(on: annotation.color)
            let ringColor = usesDark ? Color.black.opacity(0.45) : Color.white.opacity(0.92)
            let ringRect = circle.insetBy(dx: -stamp.ringWidth / 2, dy: -stamp.ringWidth / 2)
            context.stroke(Path(ellipseIn: ringRect), with: .color(ringColor), lineWidth: stamp.ringWidth)
            context.fill(Path(ellipseIn: circle), with: .color(color))
            let label = context.resolve(
                Text("\(annotation.sequenceNumber ?? 1)")
                    .font(.system(size: stamp.fontSize, weight: .bold).monospacedDigit())
                    .foregroundStyle(usesDark ? Color.black : Color.white)
            )
            context.draw(label, at: CGPoint(x: stamp.centerX, y: stamp.centerY), anchor: .center)

        case .arrow:
            let headLength = max(geometryWidth * 3.5, shorter * 0.03)
            let control = ScreenshotCurvedArrowGeometry.controlPoint(
                startX: Double(start.x),
                startY: Double(start.y),
                endX: Double(end.x),
                endY: Double(end.y),
                curvature: annotation.curvature
            )
            let isCurved = annotation.curvature != 0
            // 弧形箭头的箭头头部沿终点切线（控制点 → 终点）方向。
            if let arrow = ScreenshotArrowGeometry.layout(
                startX: isCurved ? control.x : Double(start.x),
                startY: isCurved ? control.y : Double(start.y),
                endX: Double(end.x),
                endY: Double(end.y),
                headLength: headLength
            ) {
                var shaft = Path()
                shaft.move(to: start)
                let shaftEnd = CGPoint(x: arrow.shaftEnd.x, y: arrow.shaftEnd.y)
                if isCurved {
                    shaft.addQuadCurve(to: shaftEnd, control: CGPoint(x: control.x, y: control.y))
                } else {
                    shaft.addLine(to: shaftEnd)
                }
                context.stroke(
                    shaft,
                    with: .color(color),
                    style: StrokeStyle(
                        lineWidth: lineWidth,
                        lineCap: isCurved ? .round : .butt,
                        lineJoin: .miter
                    )
                )

                var headPath = Path()
                headPath.move(to: CGPoint(x: arrow.tip.x, y: arrow.tip.y))
                headPath.addLine(to: CGPoint(x: arrow.left.x, y: arrow.left.y))
                headPath.addLine(to: CGPoint(x: arrow.right.x, y: arrow.right.y))
                headPath.closeSubpath()
                context.fill(headPath, with: .color(color))
            }

        case .text:
            let fontSize = max(10, annotation.lineWidthNormalized * shorter)
            let textRect = CGRect(x: start.x, y: start.y, width: max(1, end.x - start.x), height: max(1, end.y - start.y))
            let image = cache.cachedTextImage(
                for: annotation,
                textRect: textRect,
                fontSize: fontSize,
                isCacheable: isCacheable
            ) {
                let rgb = annotation.color.rgb
                let attributed = ScreenshotTextLayout.attributedText(
                    annotation.text, sequenceNumber: annotation.sequenceNumber,
                    fontSize: fontSize, color: NSColor(calibratedRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1)
                )
                return NSImage(size: textRect.size, flipped: true) { bounds in
                    attributed.draw(with: bounds, options: ScreenshotTextLayout.drawingOptions)
                    return true
                }
            }
            context.draw(
                Image(nsImage: image),
                in: textRect
            )
        }
    }
}

struct ScreenshotOverlayView: View {
    @ObservedObject var controller: ScreenshotCaptureController
    let displayID: CGDirectDisplayID
    let displayFrame: CGRect
    let previewImage: NSImage
    @ObservedObject private var themeController = PanelThemeController.shared
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var measuredToolsRowWidth: CGFloat = 0
    @State private var measuredOptionsRowWidth: CGFloat = 0
    @State private var measuredToolbarHeight: CGFloat = 92
    @State private var toolbarDragStartCenter: CGPoint?
    @State private var measuredAgentDockHeight: CGFloat = 150
    @State private var agentDockDragStartOrigin: CGPoint?
    @State private var measuredFramingPopoverHeight: CGFloat = 340
    @StateObject private var tooltipState = ScreenshotToolbarTooltipState()
    @StateObject private var agentQuickBubbleState = ScreenshotAgentQuickBubbleState()

    private func appKitScreenRect(
        fromOverlayLocal localRect: CGRect,
        origin: CGPoint,
        screenHeight: Double
    ) -> CGRect {
        guard localRect.width > 0, localRect.height > 0 else { return .zero }
        return CGRect(
            x: origin.x + localRect.minX,
            y: origin.y + screenHeight - localRect.maxY,
            width: localRect.width,
            height: localRect.height
        )
    }

    var body: some View {
        let _ = themeController.revision
        let _ = controller.displaySnapshotRevision
        GeometryReader { geo in
            let origin = CGPoint(x: displayFrame.minX, y: displayFrame.minY)
            let screenHeight = Double(displayFrame.height)
            let style = controller.exportStyle
            let activeToolbarLayout: (width: CGFloat, placement: ScreenshotToolbarPlacement.Result)? = {
                guard controller.phase == .annotating,
                      let selection = controller.selection,
                      controller.shouldRenderToolbar(on: displayID) else {
                    return nil
                }
                return toolbarLayout(
                    in: geo.size,
                    selection: selection,
                    origin: origin,
                    screenHeight: screenHeight
                )
            }()
            ZStack(alignment: .topLeading) {
                if controller.isEditingPin, let selection = controller.selection {
                    Image(nsImage: controller.previewImage(for: displayID) ?? previewImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: geo.size.width, height: geo.size.height)
                    let local = ScreenshotOverlayGeometry.localRect(selection, origin: origin, screenHeight: screenHeight)
                    if let editPreview = controller.editingBasePreviewImage {
                        Image(nsImage: editPreview)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: max(local.width, 1), height: max(local.height, 1))
                            .position(x: local.midX, y: local.midY)
                    }
                } else if controller.isLongImageSession, let selection = controller.selection {
                    Color.black
                        .frame(width: geo.size.width, height: geo.size.height)
                    let local = ScreenshotOverlayGeometry.localRect(selection, origin: origin, screenHeight: screenHeight)
                    Image(nsImage: controller.screenPreviewImage ?? previewImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: max(local.width, 1), height: max(local.height, 1))
                        .position(x: local.midX, y: local.midY)
                } else {
                    Image(nsImage: controller.previewImage(for: displayID) ?? previewImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: geo.size.width, height: geo.size.height)
                }

                ScreenshotBackdropOverlayView(
                    phase: controller.phase,
                    selection: controller.selection,
                    hoverState: controller.hoverState,
                    selectionDragState: controller.selectionDragState,
                    displayID: displayID,
                    showsHintOnDisplay: { rect in
                        controller.shouldRenderHoverHint(on: displayID, rect: rect)
                    },
                    size: geo.size,
                    origin: origin,
                    screenHeight: screenHeight,
                    style: style,
                    autoBackdropStops: controller.liveAutoBackdropStops
                )

                ScreenshotSelectionChromeView(
                    phase: controller.phase,
                    selection: controller.selection,
                    selectionDragState: controller.selectionDragState,
                    interactionState: controller.annotationInteractionState,
                    isLongImageSession: controller.isLongImageSession,
                    isEditingPin: controller.isEditingPin,
                    origin: origin,
                    screenHeight: screenHeight,
                    canvas: geo.size,
                    style: style,
                    toolbarFrame: activeToolbarLayout.map { layout in
                        CGRect(
                            x: layout.placement.frame.x,
                            y: layout.placement.frame.y,
                            width: layout.placement.frame.width,
                            height: layout.placement.frame.height
                        )
                    }
                )

                if controller.phase == .annotating, let selection = controller.selection {
                    let local = ScreenshotOverlayGeometry.localRect(selection, origin: origin, screenHeight: screenHeight)
                    let restoreSource = controller.isEditingPin
                        ? (controller.editingBasePreviewImage ?? previewImage)
                        : (controller.previewImage(for: displayID) ?? previewImage)
                    ScreenshotAnnotationLayerView(
                        annotations: controller.annotations,
                        textDraftAnnotationID: controller.textDraft?.annotationID,
                        selectedAnnotationID: controller.selectedAnnotationID,
                        annotationSelectionFeedbackID: controller.annotationSelectionFeedbackID,
                        isDraggingMove: controller.isDraggingMove,
                        isScopedRestoreSource: controller.isLongImageSession || controller.isEditingPin,
                        mosaicPreview: controller.mosaicPreviewImage(for: displayID),
                        mosaicBlockSize: controller.mosaicBlockSize,
                        restoreSource: restoreSource,
                        displayScale: displayScale,
                        selection: selection,
                        origin: origin,
                        screenHeight: screenHeight,
                        canvasSize: geo.size,
                        cornerRadius: ScreenshotOverlayGeometry.previewCornerRadius(style: style, content: local),
                        hasWindowChrome: style.windowChrome != .none,
                        interactionState: controller.annotationInteractionState
                    )
                    ScreenshotAgentWorkingOverlayHost(
                        session: controller.agentSession,
                        selectionLocalRect: local,
                        cornerRadius: ScreenshotOverlayGeometry.previewCornerRadius(style: style, content: local),
                        previewPadding: ScreenshotOverlayGeometry.previewPadding(style: style),
                        toolbarFrame: activeToolbarLayout.map { layout in
                            CGRect(
                                x: layout.placement.frame.x,
                                y: layout.placement.frame.y,
                                width: layout.placement.frame.width,
                                height: layout.placement.frame.height
                            )
                        },
                        canvasSize: geo.size,
                        showsTopLeftBadge: controller.shouldRenderToolbar(on: displayID),
                        onOpenDialog: {
                            agentQuickBubbleState.dismissImmediately()
                            controller.isAgentDockPresented = true
                        },
                        onStop: {
                            controller.agentSession.cancel(controller: controller, appendMessage: true)
                            controller.statusMessage = L("已停止 AI 处理。", "Stopped AI processing.")
                        },
                        onBadgeLocalFrameChanged: { badgeLocal in
                            controller.agentWorkingBadgeFrame = appKitScreenRect(
                                fromOverlayLocal: badgeLocal,
                                origin: origin,
                                screenHeight: screenHeight
                            )
                        }
                    )
                    if controller.isOCRPresented, let analysis = controller.ocrResult?.analysis {
                        liveTextOverlay(
                            analysis,
                            selection: selection,
                            origin: origin,
                            screenHeight: screenHeight
                        )
                    }
                    if controller.shouldRenderToolbar(on: displayID) {
                        ScreenshotSelectionMoveBadgeView(
                            interactionState: controller.annotationInteractionState,
                            selection: selection,
                            origin: origin,
                            screenHeight: screenHeight
                        )
                    }
                    if let draft = controller.textDraft {
                        textDraftField(
                            draft,
                            selection: selection,
                            origin: origin,
                            screenHeight: screenHeight
                        )
                    }
                    if let activeToolbarLayout {
                        toolbar(
                            in: geo.size,
                            layout: activeToolbarLayout,
                            origin: origin,
                            screenHeight: screenHeight
                        )
                        if let tooltipID = tooltipState.presentedID,
                           let buttonFrame = tooltipState.buttonFrames[tooltipID] {
                            ScreenshotToolbarTooltipView(
                                content: ScreenshotToolbarTooltipContent.content(
                                    for: tooltipID,
                                    isPickingColor: controller.isPickingColor,
                                    isOCRPresented: controller.isOCRPresented,
                                    isTranslationAvailable: controller.isTranslationAvailable,
                                    hotKeys: ScreenshotToolbarHotKeys(
                                        pin: controller.pinHotKeyDisplay,
                                        copy: controller.copyHotKeyDisplay,
                                        save: controller.saveHotKeyDisplay,
                                        longScreenshot: controller.longCaptureHotKeyDisplay,
                                        ocr: controller.ocrHotKeyDisplay,
                                        translate: controller.translateHotKeyDisplay,
                                        record: controller.recordHotKeyDisplay,
                                        colorPicker: controller.colorPickerHotKeyDisplay
                                    )
                                ),
                                buttonFrame: buttonFrame,
                                toolbarFrame: tooltipState.toolbarFrame,
                                canvasSize: geo.size
                            )
                        }
                        if agentQuickBubbleState.isMounted,
                           !controller.isAgentDockPresented,
                           !controller.isLongImageSession,
                           !controller.isOCRPresented,
                           !controller.isPickingColor {
                            let bubbleToolbarFrame = tooltipState.toolbarFrame.height > 0
                                ? tooltipState.toolbarFrame
                                : CGRect(
                                    x: activeToolbarLayout.placement.frame.x,
                                    y: activeToolbarLayout.placement.frame.y,
                                    width: activeToolbarLayout.placement.frame.width,
                                    height: activeToolbarLayout.placement.frame.height
                                )
                            ScreenshotAgentQuickBubbleView(
                                state: agentQuickBubbleState,
                                session: controller.agentSession,
                                toolbarFrame: bubbleToolbarFrame,
                                selectionLocalRect: local,
                                canvasSize: geo.size,
                                onOpenChat: {
                                    controller.isAgentDockPresented = true
                                },
                                onRunQuickAction: { action in
                                    if let appState = controller.appState {
                                        controller.agentSession.submit(
                                            quickAction: action,
                                            fromQuickBubble: true,
                                            controller: controller,
                                            appState: appState
                                        )
                                    }
                                },
                                onLocalFrameChanged: { bubbleLocal in
                                    controller.agentQuickBubbleFrame = appKitScreenRect(
                                        fromOverlayLocal: bubbleLocal,
                                        origin: origin,
                                        screenHeight: screenHeight
                                    )
                                }
                            )
                        }
                        if controller.isFramingPopoverPresented {
                            framingPopover(
                                in: geo.size,
                                toolbarFrame: activeToolbarLayout.placement.frame,
                                origin: origin,
                                screenHeight: screenHeight
                            )
                        }
                        if controller.isOCRPresented {
                            ocrPopover(
                                in: geo.size,
                                selection: selection,
                                origin: origin,
                                screenHeight: screenHeight
                            )
                        }
                    }
                    if controller.isAgentDockPresented,
                       controller.shouldRenderToolbar(on: displayID),
                       let appState = controller.appState {
                        let dockSelection = ScreenshotOverlayGeometry.localRect(selection, origin: origin, screenHeight: screenHeight)
                        let dockPlacement = ScreenshotAgentDockPlacement.resolve(
                            selection: ScreenshotRect(
                                x: Double(dockSelection.minX),
                                y: Double(dockSelection.minY),
                                width: Double(dockSelection.width),
                                height: Double(dockSelection.height)
                            ),
                            obstacles: activeToolbarLayout.map { [$0.placement.frame] } ?? [],
                            dockWidth: 560,
                            dockHeight: Double(measuredAgentDockHeight),
                            expandedHeight: 380,
                            canvasWidth: Double(geo.size.width),
                            canvasHeight: Double(geo.size.height),
                            manualOrigin: controller.agentDockManualOrigin.map { (Double($0.x), Double($0.y)) }
                        )
                        let dockFrame = dockPlacement.frame
                        ScreenshotAgentPromptDockView(
                            controller: controller,
                            appState: appState,
                            session: controller.agentSession,
                            onOpenAgentSettings: {
                                NotificationCenter.default.post(
                                    name: Notification.Name("pasteplus.openAgentSettings"),
                                    object: nil
                                )
                            },
                            width: CGFloat(dockFrame.width),
                            maxHeight: CGFloat(dockPlacement.maxHeight),
                            onHeaderDrag: { translation in
                                let start = agentDockDragStartOrigin
                                    ?? CGPoint(x: dockFrame.x, y: dockFrame.y)
                                agentDockDragStartOrigin = start
                                controller.agentDockManualOrigin = CGPoint(
                                    x: start.x + translation.width,
                                    y: start.y + translation.height
                                )
                            },
                            onHeaderDragEnded: {
                                agentDockDragStartOrigin = nil
                                // 保存已夹紧到屏幕内的位置，避免下次拖动从屏幕外的原始坐标起算。
                                controller.agentDockManualOrigin = CGPoint(x: dockFrame.x, y: dockFrame.y)
                            }
                        )
                        .onGeometryChange(for: CGFloat.self) { geometry in
                            geometry.size.height
                        } action: { height in
                            measuredAgentDockHeight = height
                        }
                        .offset(x: CGFloat(dockFrame.x), y: CGFloat(dockFrame.y))
                        .onChange(of: dockFrame) { _, updated in
                            controller.agentDockFrame = appKitScreenRect(
                                fromOverlayLocal: CGRect(x: updated.x, y: updated.y, width: updated.width, height: updated.height),
                                origin: origin,
                                screenHeight: screenHeight
                            )
                        }
                        .onAppear {
                            controller.agentDockFrame = appKitScreenRect(
                                fromOverlayLocal: CGRect(x: dockFrame.x, y: dockFrame.y, width: dockFrame.width, height: dockFrame.height),
                                origin: origin,
                                screenHeight: screenHeight
                            )
                        }
                        .onDisappear {
                            controller.agentDockFrame = .zero
                        }
                        .zIndex(120)
                    }
                    if controller.isPickingColor,
                       controller.shouldRenderColorPickHUD(on: displayID) {
                        ScreenshotColorPickHUDView(
                            colorPickerState: controller.colorPickerState,
                            size: geo.size,
                            origin: origin,
                            screenHeight: screenHeight
                        )
                    }
                }

                // Recording HUD lives in a separate floating panel so the full-screen
                // overlay can be hidden and not block desktop interaction.

                if let message = controller.statusMessage,
                   controller.shouldRenderStatusMessage(on: displayID) {
                    Text(message)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color.black.opacity(0.72), in: Capsule())
                        .position(x: geo.size.width / 2, y: geo.size.height - 40)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .coordinateSpace(name: "screenshotOverlay")
            .contentShape(Rectangle())
            .transaction { $0.animation = nil }
        }
        .ignoresSafeArea()
        .transaction { $0.animation = nil }
        .onChange(of: controller.phase) { _, phase in
            tooltipState.dismissImmediately()
            agentQuickBubbleState.dismissImmediately()
            if phase != .annotating {
                measuredToolsRowWidth = 0
                measuredOptionsRowWidth = 0
            } else {
                controller.refreshAutoBackdropStopsIfNeeded()
            }
        }
        .onChange(of: controller.selection) { _, _ in
            if controller.phase == .annotating, controller.liveBackdropPreset == .autoDominant {
                controller.refreshAutoBackdropStopsIfNeeded()
            }
        }
        .onChange(of: controller.isFramingPopoverPresented) { _, presented in
            if presented {
                tooltipState.dismissImmediately()
                agentQuickBubbleState.dismissImmediately()
            } else {
                controller.framingPopoverFrame = .zero
            }
        }
        .onChange(of: controller.isDragging) { _, dragging in
            if dragging {
                tooltipState.dismissImmediately()
                agentQuickBubbleState.dismissImmediately()
            }
        }
        .onChange(of: controller.showRecordPopover) { _, _ in
            tooltipState.dismissImmediately()
            agentQuickBubbleState.dismissImmediately()
        }
        .onChange(of: controller.isOCRPresented) { _, _ in
            tooltipState.dismissImmediately()
            agentQuickBubbleState.dismissImmediately()
        }
        .onChange(of: controller.isPickingColor) { _, _ in
            tooltipState.dismissImmediately()
            agentQuickBubbleState.dismissImmediately()
        }
        .onChange(of: controller.isAgentDockPresented) { _, presented in
            if presented {
                tooltipState.dismissImmediately()
                agentQuickBubbleState.dismissImmediately()
            }
        }
        .onDisappear {
            tooltipState.dismissImmediately()
            agentQuickBubbleState.dismissImmediately()
            controller.agentQuickBubbleFrame = .zero
            controller.agentDockFrame = .zero
            controller.agentWorkingBadgeFrame = .zero
            measuredToolsRowWidth = 0
            measuredOptionsRowWidth = 0
            measuredToolbarHeight = 92
            toolbarDragStartCenter = nil
            controller.hoverState.reset()
        }
    }

    private func liveTextOverlay(
        _ analysis: ImageAnalysis,
        selection: ScreenshotRect,
        origin: CGPoint,
        screenHeight: Double
    ) -> some View {
        let local = ScreenshotOverlayGeometry.localRect(selection, origin: origin, screenHeight: screenHeight)
        return ScreenshotLiveTextOverlay(
            analysis: analysis,
            translationAvailable: controller.isTranslationAvailable,
            translationEnabled: !controller.isTranslationInProgress,
            onCopySelection: controller.copyOCRSelection,
            onTranslateSelection: controller.requestSelectionTranslation
        )
        .frame(width: max(local.width, 1), height: max(local.height, 1))
        .position(x: local.midX, y: local.midY)
        .zIndex(60)
    }

    private dynamic func textDraftField(
        _ draft: ScreenshotCaptureController.TextDraft,
        selection: ScreenshotRect,
        origin: CGPoint,
        screenHeight: Double
    ) -> ViewPart<some View> { ViewPart {
        let local = ScreenshotOverlayGeometry.localRect(selection, origin: origin, screenHeight: screenHeight)
        let shorter = min(local.width, local.height)
        let fontSize = max(10, draft.fontSizeNormalized * shorter)
        let textFrame = ScreenshotTextLayout.frame(
            text: draft.text,
            sequenceNumber: draft.sequenceNumber,
            fontSize: fontSize,
            anchor: CGPoint(x: draft.anchorX * local.width, y: draft.anchorY * local.height),
            selectionSize: local.size,
            isEditing: true
        )
        let prefix = draft.sequenceNumber.map(ScreenshotAnnotation.sequenceLabel(for:))
        let fieldSize = CGSize(
            width: textFrame.width + ScreenshotTextLayout.horizontalPadding * 2,
            height: min(textFrame.height + ScreenshotTextLayout.verticalPadding * 2, local.height)
        )
        return ScreenshotTextDraftField(
            text: Binding(
                get: { controller.textDraft?.text ?? "" },
                set: { controller.updateTextDraft($0) }
            ),
            prefix: prefix,
            fontSize: fontSize,
            color: draft.color,
            availableHeight: fieldSize.height
        )
        .id(draft.id)
        .frame(width: fieldSize.width, height: fieldSize.height, alignment: .leading)
        .position(
            x: textFrame.minX - ScreenshotTextLayout.horizontalPadding + fieldSize.width / 2,
            y: textFrame.minY - ScreenshotTextLayout.verticalPadding + fieldSize.height / 2
        )
        .frame(width: local.width, height: local.height, alignment: .topLeading)
        .clipped()
        .position(x: local.midX, y: local.midY)
        .colorScheme(PanelTheme.preferredColorScheme)
        .zIndex(50)
    } }

    private var colorPickerHelpText: String {
        if controller.isPickingColor {
            return L("退出取色（Esc）", "Exit Color Picker (Esc)")
        }
        if let key = controller.colorPickerHotKeyDisplay {
            return L("取色（\(key) · 单击复制，⇧ 切换格式）", "Color Picker (\(key) · click to copy, ⇧ to switch format)")
        }
        return L("取色（单击复制，⇧ 切换格式）", "Color Picker (click to copy, ⇧ to switch format)")
    }

    private var saveHelpText: String {
        if let key = controller.saveHotKeyDisplay {
            return L("保存到文件夹（\(key)）", "Save to Folder (\(key))")
        }
        return L("保存到文件夹", "Save to Folder")
    }

    private var recordHelpText: String {
        if controller.isRecordingActive {
            return L("当前已有录屏进行中", "Recording already in progress")
        }
        if let key = controller.recordHotKeyDisplay {
            return L("录制选区并导出 GIF / MP4（\(key)）", "Record region as GIF / MP4 (\(key))")
        }
        return L("录制选区并导出 GIF / MP4", "Record region as GIF / MP4")
    }

    private var longScreenshotHelpText: String {
        if let key = controller.longCaptureHotKeyDisplay {
            return L("长截图：滚动选区内容后拼接（\(key)）", "Scrolling capture: scroll to stitch (\(key))")
        }
        return L("长截图：滚动选区内容后拼接", "Scrolling capture: scroll to stitch")
    }

    private var ocrHelpText: String {
        if controller.isOCRPresented {
            return L("退出 OCR 文本模式（Esc）", "Exit OCR mode (Esc)")
        }
        if let key = controller.ocrHotKeyDisplay {
            return L("识别并选择截图文字（\(key)）", "Recognize and select text (\(key))")
        }
        return L("识别并选择截图文字", "Recognize and select text")
    }

    private var translateHelpText: String {
        if !controller.isTranslationAvailable {
            return L("系统翻译需要 macOS 15 或更高版本", "Translation requires macOS 15 or later")
        }
        if let key = controller.translateHotKeyDisplay {
            return L("翻译：识别并翻译选区文字（\(key)）", "Translate: recognize and translate text in selection (\(key))")
        }
        return L("翻译：识别并翻译选区文字", "Translate: recognize and translate text in selection")
    }

    private var pinHelpText: String {
        if controller.isEditingPin {
            if let key = controller.pinHotKeyDisplay {
                return L("完成并更新贴图（回车 / 双击选区 / \(key)）", "Done & Update Pin (Return / Double-click / \(key))")
            }
            return L("完成并更新贴图（回车 / 双击选区）", "Done & Update Pin (Return / Double-click)")
        }
        if let key = controller.pinHotKeyDisplay {
            return L("贴图到屏幕（\(key)）", "Pin to screen (\(key))")
        }
        return L("贴图到屏幕", "Pin to screen")
    }

    private var copyHelpText: String {
        if controller.isEditingPin {
            if let key = controller.copyHotKeyDisplay {
                return L("复制标注结果到剪贴板（\(key)）", "Copy edited image to clipboard (\(key))")
            }
            return L("复制标注结果到剪贴板", "Copy edited image to clipboard")
        }
        if let key = controller.copyHotKeyDisplay {
            return L("复制到剪贴板（\(key) / 回车 / 双击选区）", "Copy to clipboard (\(key) / Return / Double-click)")
        }
        return L("复制到剪贴板（回车 / 双击选区）", "Copy to clipboard (Return / Double-click)")
    }

    private func toolbarLayout(
        in size: CGSize,
        selection: ScreenshotRect,
        origin: CGPoint,
        screenHeight: Double
    ) -> (width: CGFloat, placement: ScreenshotToolbarPlacement.Result) {
        let local = ScreenshotOverlayGeometry.localRect(selection, origin: origin, screenHeight: screenHeight)
        let style = controller.exportStyle
        let framed = ScreenshotExportLayout.framedLayout(
            contentWidth: Double(local.width),
            contentHeight: Double(local.height),
            style: style,
            scale: 1.0
        )
        let baseMinimumWidth: CGFloat = AppLocalization.current == .en ? 640 : ScreenshotToolbarLayout.minimumWidth
        let gripAllowance: CGFloat = 20
        let contentWidth = max(
            measuredToolsRowWidth > 0 ? ceil(measuredToolsRowWidth) + gripAllowance + 20 : 0,
            measuredOptionsRowWidth > 0 ? ceil(measuredOptionsRowWidth) + gripAllowance + 20 : 0
        )
        let toolbarWidth = CGFloat(
            ScreenshotToolbarPlacement.fitWidth(
                contentWidth: Double(contentWidth),
                minimumWidth: Double(baseMinimumWidth),
                screenWidth: Double(size.width)
            )
        )
        let placement = ScreenshotToolbarPlacement.resolve(
            selection: ScreenshotRect(
                x: Double(local.minX),
                y: Double(local.minY),
                width: Double(local.width),
                height: Double(local.height)
            ),
            previewPadding: framed.bottomExtensionFromContent,
            topInset: framed.topExtensionFromContent,
            bottomInset: framed.bottomExtensionFromContent,
            toolbarWidth: Double(toolbarWidth),
            toolbarHeight: Double(measuredToolbarHeight),
            canvasWidth: Double(size.width),
            canvasHeight: Double(size.height),
            manualCenter: controller.toolbarManualCenter.map { (Double($0.x), Double($0.y)) }
        )
        return (toolbarWidth, placement)
    }

    private func toolbarDragGesture(
        currentCenter: CGPoint,
        toolbarSize: CGSize,
        canvasSize: CGSize
    ) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("screenshotOverlay"))
            .onChanged { value in
                if toolbarDragStartCenter == nil {
                    toolbarDragStartCenter = currentCenter
                }
                tooltipState.dismissImmediately()
                controller.setToolbarDragging(true)
                let start = toolbarDragStartCenter ?? currentCenter
                let clamped = ScreenshotToolbarPlacement.clampCenter(
                    x: Double(start.x + value.translation.width),
                    y: Double(start.y + value.translation.height),
                    toolbarWidth: Double(toolbarSize.width),
                    toolbarHeight: Double(toolbarSize.height),
                    canvasWidth: Double(canvasSize.width),
                    canvasHeight: Double(canvasSize.height)
                )
                controller.setToolbarManualCenter(CGPoint(x: clamped.x, y: clamped.y))
            }
            .onEnded { _ in
                toolbarDragStartCenter = nil
                controller.setToolbarDragging(false)
            }
    }

    private dynamic var toolbarDragGrip: ViewPart<some View> { ViewPart {
        VStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: 3) {
                    Circle().frame(width: 2.5, height: 2.5)
                    Circle().frame(width: 2.5, height: 2.5)
                }
            }
        }
        .foregroundStyle(ScreenshotToolbarChrome.labelMuted.opacity(0.75))
        .frame(width: 14, height: 52)
        .contentShape(Rectangle())
        .help(L("拖动移动工具栏 · 双击复位", "Drag to move toolbar · Double-click to reset"))
    } }

    private func toolbar(
        in size: CGSize,
        layout: (width: CGFloat, placement: ScreenshotToolbarPlacement.Result),
        origin: CGPoint,
        screenHeight: Double
    ) -> some View {
        guard let selection = controller.selection else {
            return AnyView(EmptyView())
        }
        let toolbarWidth = layout.width
        let placement = layout.placement
        let currentCenter = CGPoint(x: placement.centerX, y: placement.centerY)
        let toolbarSize = CGSize(width: toolbarWidth, height: measuredToolbarHeight)
        let dragGesture = toolbarDragGesture(
            currentCenter: currentCenter,
            toolbarSize: toolbarSize,
            canvasSize: size
        )
        // Solid chrome — not vibrancy/material — so labels stay bright over the dim mask.
        return AnyView(ScreenshotToolbarInteractionChrome(interactionState: controller.annotationInteractionState) {
            HStack(alignment: .center, spacing: 6) {
                toolbarDragGrip
                    .onGeometryChange(for: CGRect.self) { geometry in
                        geometry.frame(in: .named("screenshotOverlay"))
                    } action: { frame in
                        controller.annotationToolbarDragHandleFrame = CGRect(
                            x: origin.x + frame.minX,
                            y: origin.y + screenHeight - frame.maxY,
                            width: frame.width,
                            height: frame.height
                        )
                    }
                    .gesture(dragGesture)
                    .onTapGesture(count: 2) {
                        tooltipState.dismissImmediately()
                        controller.resetToolbarManualCenter()
                    }

                VStack(spacing: 6) {
                    screenshotPanelHeader(
                        title: controller.isEditingPin ? "PIN // EDIT" : "CAPTURE // ANNOTATE",
                        detail: "\(Int(selection.width.rounded())) × \(Int(selection.height.rounded()))"
                    )

                    HStack(alignment: .center, spacing: 5) {
                        toolButton(.line, icon: .line, title: L("直线标注", "Line"), tooltipID: .line)
                        toolButton(.pen, icon: .pen, title: L("画笔", "Pen"), tooltipID: .pen)
                        toolButton(.rectangle, icon: .rectangle, title: L("矩形标注", "Rectangle"), tooltipID: .rectangle)
                        toolButton(.ellipse, icon: .ellipse, title: L("椭圆标注", "Ellipse"), tooltipID: .ellipse)
                        toolButton(.arrow, icon: .arrow, title: L("箭头标注", "Arrow"), tooltipID: .arrow)
                        toolButton(.highlighter, icon: .highlighter, title: L("荧光笔", "Highlighter"), tooltipID: .highlighter)
                        toolButton(.mosaic, icon: .mosaic, title: L("马赛克", "Mosaic"), tooltipID: .mosaic)
                        toolButton(.text, icon: .text, title: L("文字", "Text"), tooltipID: .text)
                        toolButton(.stepStamp, icon: .stepStamp, title: L("步骤序号", "Step Stamp"), tooltipID: .stepStamp)
                        toolButton(.eraser, icon: .eraser, title: L("橡皮擦", "Eraser"), tooltipID: .eraser)

                        toolbarDivider

                        Button {
                            tooltipState.dismissImmediately()
                            controller.toggleColorPicker()
                        } label: {
                            toolbarIcon(.eyedropper, title: L("取色", "Color Picker"))
                        }
                        .buttonStyle(ScreenshotToolButtonStyle(isSelected: controller.isPickingColor))
                        .help(colorPickerHelpText)
                        .screenshotToolbarTooltip(.colorPicker, state: tooltipState)

                        toolbarDivider

                        Button {
                            tooltipState.dismissImmediately()
                            controller.undo()
                        } label: {
                            toolbarIcon(.undo, title: L("撤销", "Undo"))
                        }
                        .buttonStyle(ScreenshotToolButtonStyle(isSelected: false))
                        .disabled(!controller.canUndo)
                        .opacity(controller.canUndo ? 1 : 0.45)
                        .help(L("撤销（⌘Z）", "Undo (⌘Z)"))
                        .screenshotToolbarTooltip(.undo, state: tooltipState)

                        Button {
                            tooltipState.dismissImmediately()
                            controller.redo()
                        } label: {
                            toolbarIcon(.redo, title: L("重做", "Redo"))
                        }
                        .buttonStyle(ScreenshotToolButtonStyle(isSelected: false))
                        .disabled(!controller.canRedo)
                        .opacity(controller.canRedo ? 1 : 0.45)
                        .help(L("取消撤销（⇧⌘Z）", "Redo (⇧⌘Z)"))
                        .screenshotToolbarTooltip(.redo, state: tooltipState)

                        Button {
                            tooltipState.dismissImmediately()
                            controller.download()
                        } label: {
                            toolbarIcon(.download, title: L("下载", "Save"))
                        }
                        .buttonStyle(ScreenshotToolButtonStyle(isSelected: false))
                        .help(saveHelpText)
                        .screenshotToolbarTooltip(.save, state: tooltipState)

                        Button {
                            tooltipState.dismissImmediately()
                            controller.openRecordPopover()
                        } label: {
                            toolbarIcon(.record, title: L("录屏", "Record"))
                        }
                        .buttonStyle(ScreenshotToolButtonStyle(isSelected: controller.showRecordPopover))
                        .help(recordHelpText)
                        .disabled(controller.isLongImageSession || controller.isEditingPin || controller.isRecordingActive)
                        .opacity((controller.isLongImageSession || controller.isEditingPin || controller.isRecordingActive) ? 0.45 : 1)
                        .screenshotToolbarTooltip(.record, state: tooltipState)

                        Button {
                            tooltipState.dismissImmediately()
                            controller.beginScrollingCapture()
                        } label: {
                            toolbarIcon(.longScreenshot, title: L("长截图", "Long Screenshot"))
                        }
                        .buttonStyle(ScreenshotToolButtonStyle(isSelected: false))
                        .help(longScreenshotHelpText)
                        .disabled(controller.isLongImageSession || controller.isEditingPin)
                        .opacity((controller.isLongImageSession || controller.isEditingPin) ? 0.45 : 1)
                        .screenshotToolbarTooltip(.longScreenshot, state: tooltipState)

                        Button {
                            tooltipState.dismissImmediately()
                            controller.toggleOCR()
                        } label: {
                            toolbarIcon(.ocr, title: L("OCR 文本", "OCR Text"))
                        }
                        .buttonStyle(ScreenshotToolButtonStyle(isSelected: controller.isOCRPresented))
                        .help(ocrHelpText)
                        .screenshotToolbarTooltip(.ocr, state: tooltipState)

                        Button {
                            tooltipState.dismissImmediately()
                            controller.triggerDirectTranslate()
                        } label: {
                            toolbarIcon(.translate, title: L("翻译", "Translate"))
                        }
                        .buttonStyle(ScreenshotToolButtonStyle(isSelected: controller.isTranslateSessionActive))
                        .help(translateHelpText)
                        .disabled(!controller.isTranslationAvailable)
                        .opacity(controller.isTranslationAvailable ? 1 : 0.45)
                        .screenshotToolbarTooltip(.translate, state: tooltipState)

                        Button {
                            tooltipState.dismissImmediately()
                            agentQuickBubbleState.dismissImmediately()
                            controller.toggleAgentDock()
                        } label: {
                            toolbarIcon(.aiAssistant, title: L("AI 助手", "AI"))
                        }
                        .buttonStyle(ScreenshotToolButtonStyle(isSelected: controller.isAgentDockPresented))
                        .help(L("AI 助手（⌘K）", "AI Assistant (⌘K)"))
                        .disabled(controller.isLongImageSession)
                        .opacity(controller.isLongImageSession ? 0.45 : 1)
                        .onGeometryChange(for: CGRect.self) { geometry in
                            geometry.frame(in: .named("screenshotOverlay"))
                        } action: { frame in
                            agentQuickBubbleState.updateButtonFrame(frame)
                        }
                        .onHover { hovering in
                            if hovering {
                                tooltipState.dismissImmediately()
                                if let appState = controller.appState {
                                    controller.agentSession.refreshInstalledCLIs(appState: appState)
                                }
                            }
                            let canPresent = !controller.isLongImageSession
                                && !controller.isAgentDockPresented
                                && !controller.isOCRPresented
                                && !controller.isPickingColor
                                && !controller.isDragging
                            agentQuickBubbleState.iconHoverChanged(hovering, canPresent: canPresent)
                        }

                        Button {
                            tooltipState.dismissImmediately()
                            controller.pinToScreen()
                        } label: {
                            toolbarIcon(
                                .pin,
                                title: controller.isEditingPin ? L("更新贴图", "Update Pin") : L("贴图", "Pin")
                            )
                        }
                        .buttonStyle(ScreenshotToolButtonStyle(isSelected: controller.isEditingPin))
                        .help(pinHelpText)
                        .screenshotToolbarTooltip(.pin, state: tooltipState)

                        Button {
                            tooltipState.dismissImmediately()
                            controller.copyAndClose()
                        } label: {
                            toolbarIcon(.copy, title: L("复制", "Copy"))
                        }
                        .buttonStyle(ScreenshotToolButtonStyle(isSelected: !controller.isEditingPin))
                        .help(copyHelpText)
                        .screenshotToolbarTooltip(.copy, state: tooltipState)

                        Button {
                            tooltipState.dismissImmediately()
                            controller.cancel()
                        } label: {
                            toolbarIcon(.cancel, title: L("取消", "Cancel"))
                        }
                        .buttonStyle(ScreenshotToolButtonStyle(isSelected: false))
                        .help(L("取消（Esc / 右键）", "Cancel (Esc / Right-click)"))
                        .screenshotToolbarTooltip(.cancel, state: tooltipState)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .onGeometryChange(for: CGFloat.self) { geometry in
                        geometry.size.width
                    } action: { width in
                        if abs(measuredToolsRowWidth - width) > 0.5 {
                            measuredToolsRowWidth = width
                        }
                    }

                    HStack(alignment: .center, spacing: 5) {
                        toolSpecificOptions

                        toolbarDivider

                        framingTriggerChip
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .onGeometryChange(for: CGFloat.self) { geometry in
                        geometry.size.width
                    } action: { width in
                        if abs(measuredOptionsRowWidth - width) > 0.5 {
                            measuredOptionsRowWidth = width
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(width: toolbarWidth)
            .background(
                ScreenshotChromeBackground(shape: PanelChromeShape(role: .panel, corner: 12), nativeCornerRadius: 12)
                    .shadow(
                        color: ScreenshotToolbarChrome.shadowColor(regularOpacity: 0.45),
                        radius: ScreenshotToolbarChrome.shadowRadius(14),
                        x: ScreenshotToolbarChrome.shadowX(),
                        y: ScreenshotToolbarChrome.shadowY(6)
                    )
                    .contentShape(PanelChromeShape(role: .panel, corner: 12))
                    .gesture(dragGesture)
                    .onTapGesture(count: 2) {
                        tooltipState.dismissImmediately()
                        controller.resetToolbarManualCenter()
                    }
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
            // Isolate from parent vibrancy / dim compositing.
            .compositingGroup()
            .onGeometryChange(for: CGRect.self) { geometry in
                geometry.frame(in: .named("screenshotOverlay"))
            } action: { frame in
                if abs(measuredToolbarHeight - frame.height) > 0.5 {
                    measuredToolbarHeight = frame.height
                }
                tooltipState.updateToolbarFrame(frame)
                // SwiftUI 左上坐标转为 AppKit 屏幕坐标，供鼠标监听精确排除工具栏。
                controller.annotationToolbarFrame = CGRect(
                    x: origin.x + frame.minX,
                    y: origin.y + screenHeight - frame.maxY,
                    width: frame.width,
                    height: frame.height
                )
            }
        }
        .zIndex(100)
        .colorScheme(PanelTheme.preferredColorScheme)
        .position(
            x: placement.centerX,
            y: placement.centerY
        ))
    }

    @ViewBuilder
    private dynamic var toolSpecificOptions: ViewPart<some View> { ViewPart {
        Group {
            if controller.isTextTool {
                HStack(alignment: .center, spacing: 5) {
                    sliderChip(title: L("字号", "Size"), icon: .fontSize) {
                        ScreenshotCompactSlider(
                            value: Binding(
                                get: { controller.textDraft?.fontSizeNormalized ?? controller.textFontNormalized },
                                set: { controller.updateTextFontSize($0) }
                            ),
                            range: ScreenshotCaptureController.textFontRange,
                            width: 48
                        )
                    }
                    colorPickerChip
                    numberedTextChip
                }
            } else if controller.isMosaicTool {
                HStack(alignment: .center, spacing: 5) {
                    sliderChip(title: L("颗粒", "Block"), icon: .particle) {
                        ScreenshotCompactSlider(
                            value: Binding(
                                get: { controller.mosaicBlockSize },
                                set: { controller.updateMosaicBlockSize($0) }
                            ),
                            range: ScreenshotCaptureController.mosaicBlockSizeRange,
                            width: 48
                        )
                    }
                }
            } else if controller.isHighlighterTool {
                HStack(alignment: .center, spacing: 5) {
                    sliderChip(
                        title: L("粗细", "Width"),
                        icon: .stroke,
                        value: "\(Int((controller.strokeWidthNormalized * ScreenshotStyle.strokeReferenceSide).rounded()))"
                    ) {
                        ScreenshotCompactSlider(
                            value: Binding(
                                get: { controller.strokeWidthNormalized },
                                set: { controller.updateStrokeWidth($0) }
                            ),
                            range: ScreenshotCaptureController.strokeWidthRange,
                            width: 44
                        )
                    }
                    highlighterStyleChip
                    sliderChip(
                        title: L("透明", "Alpha"),
                        icon: .opacity,
                        value: "\(Int((controller.highlighterOpacity * 100).rounded()))%"
                    ) {
                        ScreenshotCompactSlider(
                            value: Binding(
                                get: { controller.highlighterOpacity },
                                set: { controller.updateHighlighterOpacity($0) }
                            ),
                            range: ScreenshotCaptureController.highlighterOpacityRange,
                            width: 42
                        )
                    }
                    colorPickerChip
                }
            } else if controller.isEraserTool {
                HStack(alignment: .center, spacing: 5) {
                    eraserModeChip
                    if controller.eraserMode == .restoreMask {
                        sliderChip(
                            title: L("粗细", "Width"),
                            icon: .stroke,
                            value: "\(Int((controller.strokeWidthNormalized * ScreenshotStyle.strokeReferenceSide).rounded()))"
                        ) {
                            ScreenshotCompactSlider(
                                value: Binding(
                                    get: { controller.strokeWidthNormalized },
                                    set: { controller.updateStrokeWidth($0) }
                                ),
                                range: ScreenshotCaptureController.strokeWidthRange,
                                width: 48
                            )
                        }
                    }
                }
            } else {
                HStack(alignment: .center, spacing: 5) {
                    sliderChip(
                        title: controller.isStepStampTool ? L("大小", "Size") : L("粗细", "Width"),
                        icon: .stroke,
                        value: "\(Int((controller.strokeWidthNormalized * ScreenshotStyle.strokeReferenceSide).rounded()))"
                    ) {
                        ScreenshotCompactSlider(
                            value: Binding(
                                get: { controller.strokeWidthNormalized },
                                set: { controller.updateStrokeWidth($0) }
                            ),
                            range: ScreenshotCaptureController.strokeWidthRange,
                            width: 48
                        )
                    }
                    if controller.annotationTool == .line
                        || controller.annotationTool == .pen
                        || controller.annotationTool == .ellipse {
                        lineStyleChip
                    }
                    if controller.annotationTool == .arrow {
                        arrowCurveChip
                    }
                    if controller.annotationTool.drawsSequenceBadge {
                        numberedTextChip
                    }
                    if controller.annotationTool == .rectangle {
                        sliderChip(
                            title: L("圆角", "Radius"),
                            icon: .rectangleCorner,
                            value: "\(Int(controller.rectangleCornerRadius.rounded()))"
                        ) {
                            ScreenshotCompactSlider(
                                value: Binding(
                                    get: { controller.rectangleCornerRadius },
                                    set: { controller.updateRectangleCornerRadius($0) }
                                ),
                                range: ScreenshotCaptureController.rectangleCornerRadiusRange,
                                width: 42
                            )
                        }
                        .help(L("矩形圆角", "Rectangle corner radius"))
                    }
                    colorPickerChip
                }
            }
        }
        .frame(height: 24, alignment: .leading)
        .animation(reduceMotion ? nil : PanelDesign.panelAnimation, value: controller.annotationTool)
    } }

    private dynamic var framingTriggerChip: ViewPart<some View> { ViewPart {
        let style = controller.exportStyle
        let isActive = style.hasAnyVisualStyle
        let summaryLabel: String = {
            if style.backdropPreset != .none {
                var parts = [style.backdropPreset.title]
                if style.windowChrome != .none {
                    parts.append(L("顶栏", "Bar"))
                }
                if style.backdropAspectRatio != .adaptive {
                    parts.append(style.backdropAspectRatio.title)
                }
                return parts.joined(separator: " · ")
            }
            if style.windowChrome != .none {
                return style.windowChrome.title
            }
            if style.cornerRadius > 0.5 || style.shadowEnabled || style.contentPadding > 0.5 || style.cardBorderEnabled {
                return L("外观已调", "Styled")
            }
            return L("外观", "Style")
        }()

        return HStack(spacing: 4) {
            Button {
                controller.toggleFramingPopover()
            } label: {
                HStack(spacing: 5) {
                    if style.backdropPreset != .none {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(
                                ScreenshotBackdropVisuals.linearGradient(
                                    for: style.backdropPreset,
                                    autoStops: controller.liveAutoBackdropStops
                                )
                            )
                            .frame(width: 11, height: 11)
                            .overlay(
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.35), lineWidth: 0.6)
                            )
                    } else {
                        Image(appSymbol: "paintpalette", pointSize: 10)
                    }
                    Text(summaryLabel)
                        .font(.system(size: 9, weight: .semibold))
                        .lineLimit(1)
                    Image(
                        appSymbol: controller.isFramingPopoverPresented ? "chevron.down" : "chevron.up",
                        pointSize: 7
                    )
                    .opacity(0.75)
                }
                .foregroundStyle(
                    (controller.isFramingPopoverPresented || isActive)
                        ? PanelDesign.accent
                        : ScreenshotToolbarChrome.label
                )
                .fixedSize()
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    PanelChromeShape(role: .capsule, corner: 5)
                        .fill(
                            controller.isFramingPopoverPresented
                                ? PanelDesign.accent.opacity(0.18)
                                : Color.clear
                        )
                )
                .screenshotChipSurface()
            }
            .buttonStyle(ScreenshotPlainButtonStyle())
            .help(L("外观与边框：实时预览背景、窗口顶栏、比例、圆角、间距、阴影与描边", "Frame & Style: live preview backdrop, window chrome, ratio, radius, padding, shadow & border"))

            if isActive {
                Button {
                    controller.resetSessionFraming()
                } label: {
                    Image(appSymbol: "xmark", pointSize: 8)
                        .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                        .frame(width: 18, height: 18)
                        .screenshotChipSurface()
                }
                .buttonStyle(ScreenshotPlainButtonStyle())
                .help(L("一键还原为直出截图", "Reset to raw screenshot"))
            }
        }
        .fixedSize()
    } }

    private dynamic func framingPopover(
        in canvasSize: CGSize,
        toolbarFrame: ScreenshotRect,
        origin: CGPoint,
        screenHeight: Double
    ) -> ViewPart<some View> { ViewPart {
        let width = ScreenshotFramingPopoverView.panelWidth
        let height = measuredFramingPopoverHeight
        let margin: CGFloat = 12
        let gap: CGFloat = 8

        let preferredRightX = CGFloat(toolbarFrame.maxX) - width / 2
        let centerX = min(
            max(preferredRightX, margin + width / 2),
            max(margin + width / 2, canvasSize.width - margin - width / 2)
        )
        let aboveCenterY = CGFloat(toolbarFrame.minY) - gap - height / 2
        let belowCenterY = CGFloat(toolbarFrame.maxY) + gap + height / 2
        let centerY: CGFloat = {
            if aboveCenterY - height / 2 >= margin {
                return aboveCenterY
            }
            if belowCenterY + height / 2 <= canvasSize.height - margin {
                return belowCenterY
            }
            return min(
                max(aboveCenterY, margin + height / 2),
                max(margin + height / 2, canvasSize.height - margin - height / 2)
            )
        }()

        return ScreenshotFramingPopoverView(
            controller: controller,
            onClose: { controller.dismissFramingPopover() }
        )
        .onGeometryChange(for: CGRect.self) { geometry in
            geometry.frame(in: .named("screenshotOverlay"))
        } action: { frame in
            if abs(measuredFramingPopoverHeight - frame.height) > 0.5 {
                measuredFramingPopoverHeight = frame.height
            }
            controller.framingPopoverFrame = appKitScreenRect(
                fromOverlayLocal: frame,
                origin: origin,
                screenHeight: screenHeight
            )
        }
        .zIndex(125)
        .position(x: centerX, y: centerY)
    } }

    @ViewBuilder
    private dynamic var highlighterStyleChip: ViewPart<some View> { ViewPart {
        HStack(spacing: 3) {
            Text(L("模式", "Mode"))
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(ScreenshotToolbarChrome.label)
                .lineLimit(1)
            ForEach(ScreenshotHighlighterStyle.allCases) { style in
                let isSelected = controller.highlighterStyle == style
                Button {
                    controller.updateHighlighterStyle(style)
                } label: {
                    Text(style.title)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(
                            isSelected ? PanelDesign.accentForeground : ScreenshotToolbarChrome.label
                        )
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            PanelChromeShape(role: .capsule, corner: 4)
                                .fill(isSelected ? PanelDesign.accent : Color.clear)
                        )
                }
                .buttonStyle(ScreenshotPlainButtonStyle())
                .help(style.title)
            }
        }
        .fixedSize()
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .screenshotChipSurface()
    } }

    private dynamic var eraserModeChip: ViewPart<some View> { ViewPart {
        HStack(spacing: 3) {
            Text(L("模式", "Mode"))
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(ScreenshotToolbarChrome.label)
                .lineLimit(1)
            ForEach(ScreenshotEraserMode.allCases) { mode in
                let isSelected = controller.eraserMode == mode
                Button {
                    controller.updateEraserMode(mode)
                } label: {
                    Text(mode.title)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(
                            isSelected ? PanelDesign.accentForeground : ScreenshotToolbarChrome.label
                        )
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            PanelChromeShape(role: .capsule, corner: 4)
                                .fill(isSelected ? PanelDesign.accent : Color.clear)
                        )
                }
                .buttonStyle(ScreenshotPlainButtonStyle())
                .help(
                    mode == .vector
                        ? L("点击或划过整条擦除标注", "Click or sweep to erase annotations")
                        : L("涂抹还原选区原始未标注画面", "Brush to restore original unannotated pixels")
                )
            }
        }
        .fixedSize()
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .screenshotChipSurface()
    } }

    private dynamic var arrowCurveChip: ViewPart<some View> { ViewPart {
        HStack(spacing: 4) {
            ScreenshotStrokeSample(kind: .curvedArrow)
                .foregroundStyle(
                    controller.arrowCurved ? PanelDesign.accent : ScreenshotToolbarChrome.label
                )
            Text(L("弧度", "Curve"))
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(ScreenshotToolbarChrome.label)
                .lineLimit(1)
            ScreenshotCompactToggle(
                isOn: Binding(
                    get: { controller.arrowCurved },
                    set: { controller.updateArrowCurved($0) }
                ),
                accessibilityTitle: L("箭头弧度", "Curved Arrow")
            )
        }
        .fixedSize()
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .screenshotChipSurface()
        .help(L("弧形箭头", "Curved arrow"))
    } }

    /// 直线与画笔共用的线型选项。
    private dynamic var lineStyleChip: ViewPart<some View> { ViewPart {
        HStack(spacing: 3) {
            Text(L("线型", "Style"))
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(ScreenshotToolbarChrome.label)
                .lineLimit(1)
            ForEach(ScreenshotLineStyle.allCases) { style in
                let isSelected = controller.lineStyle == style
                Button {
                    controller.updateLineStyle(style)
                } label: {
                    ScreenshotStrokeSample(kind: .line(style))
                        .foregroundStyle(
                            isSelected ? PanelDesign.accentForeground : ScreenshotToolbarChrome.label
                        )
                        .frame(width: 24, height: 14)
                        .background(
                            PanelChromeShape(role: .capsule, corner: 4)
                                .fill(isSelected ? PanelDesign.accent : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(ScreenshotPlainButtonStyle())
                .help(style.title)
                .accessibilityLabel(style.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .fixedSize()
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .screenshotChipSurface()
        .help(controller.annotationTool == .pen ? L("画笔线型", "Pen stroke style") : L("直线线型（按住 ⇧ 画水平或竖直线）", "Line style (hold ⇧ for horizontal/vertical)"))
    } }

    private dynamic var numberedTextChip: ViewPart<some View> { ViewPart {
        HStack(spacing: 4) {
            Text("①")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(
                    controller.numberedTextEnabled
                        ? PanelDesign.accent
                        : ScreenshotToolbarChrome.label
                )
            ScreenshotCompactToggle(
                isOn: Binding(
                    get: { controller.numberedTextEnabled },
                    set: { enabled in
                        if enabled != controller.numberedTextEnabled {
                            controller.toggleNumberedText()
                        }
                    }
                ),
                accessibilityTitle: L("标注序号", "Sequence Numbers")
            )
        }
        .fixedSize()
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .screenshotChipSurface()
        .help(L("标注序号：文字、矩形、直线、箭头共用一串序号，换工具后接着往下排", "Sequence numbers: shared across Text, Rectangle, Line, and Arrow tools"))
    } }

    /// 色板：6 个预设色 + 最近一次在色盘里选的颜色（只留一个），最后是色盘按钮，可以继续选。
    private dynamic var colorPickerChip: ViewPart<some View> { ViewPart {
        HStack(spacing: 3) {
            Text(L("颜色", "Color"))
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(ScreenshotToolbarChrome.label)
                .lineLimit(1)
            ForEach(controller.annotationColorSwatches) { color in
                Button {
                    controller.updateAnnotationColor(color)
                } label: {
                    Circle()
                        .fill(color.swiftUIColor)
                        .frame(width: 9, height: 9)
                        .overlay(
                            Circle()
                                .stroke(
                                    controller.annotationColor == color
                                        ? ScreenshotToolbarChrome.swatchRingSelected
                                        : ScreenshotToolbarChrome.swatchRing,
                                    lineWidth: controller.annotationColor == color ? 1 : 0.5
                                )
                        )
                }
                .buttonStyle(.plain)
                .help(color.title)
            }
            ScreenshotColorWheelButton(controller: controller)
        }
        .fixedSize()
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .screenshotChipSurface()
    } }

    @ViewBuilder
    private dynamic var ocrPopoverContent: ViewPart<some View> { ViewPart {
        switch controller.ocrState {
        case .idle, .recognizing:
            Spacer()
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text(L("正在识别选区文字…", "Recognizing text in selection…"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(ScreenshotToolbarChrome.label)
            }
            .frame(maxWidth: .infinity)
            Spacer()

        case .empty:
            Spacer()
            VStack(spacing: 10) {
                Image(appSymbol: "text.viewfinder", pointSize: 20)
                    .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                Text(L("未识别到文字", "No text found"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(ScreenshotToolbarChrome.label)
                Button(L("重新识别", "Retry")) {
                    controller.retryOCR()
                }
                .buttonStyle(ScreenshotToolButtonStyle(isSelected: false, isSquare: false))
            }
            .frame(maxWidth: .infinity)
            Spacer()

        case let .failed(message):
            Spacer()
            VStack(spacing: 10) {
                Image(appSymbol: "exclamationmark.triangle", pointSize: 20)
                    .foregroundStyle(PanelDesign.warning)
                Text(message)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(ScreenshotToolbarChrome.label)
                    .multilineTextAlignment(.center)
                Button(L("重试", "Retry")) {
                    controller.retryOCR()
                }
                .buttonStyle(ScreenshotToolButtonStyle(isSelected: false, isSquare: false))
            }
            .frame(maxWidth: .infinity)
            Spacer()

        case .ready:
            if let text = controller.ocrResult?.transcript {
                Text(L("识别原文", "Recognized Text"))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                ScreenshotSelectableTextView(
                    text: text,
                    fontSize: 12,
                    textColor: ScreenshotToolbarChrome.label,
                    accessibilityLabel: L("OCR 识别原文", "Recognized OCR Text"),
                    onCopySelection: controller.copyOCRSelection
                )
                .frame(maxHeight: controller.translationResult == nil ? 190 : 105)
                .padding(8)
                // Tall fields must not use capsule (radius = half height → huge gray pill).
                .screenshotChipSurface(role: .control, corner: 8)
                .layoutPriority(1)

                translationResultSection

                Spacer(minLength: 0)
                ocrActionRow
            }
        }
    } }

    @ViewBuilder
    private dynamic var translationResultSection: ViewPart<some View> { ViewPart {
        switch controller.translationState {
        case .idle:
            EmptyView()

        case let .recognizingText(_, _, startedAt):
            TimelineView(.periodic(from: startedAt, by: 1)) { context in
                let elapsed = max(0, context.date.timeIntervalSince(startedAt))
                let status = LocalAgentTiming.recognitionStatusText
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text(status)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(status)
                    Spacer(minLength: 4)
                    Text(LocalAgentTiming.liveRecognitionSummary(elapsedSeconds: elapsed))
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                        .lineLimit(1)
                }
            }

        case let .translating(scope, providerName, isCLI, startedAt, modelPhaseStartedAt, recognitionSeconds):
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text(L("\(providerName) 正在翻译\(scope.displayName)…", "\(providerName) translating \(scope.displayName)…"))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                TimelineView(.periodic(from: startedAt, by: 1)) { context in
                    let callElapsed = max(0, context.date.timeIntervalSince(startedAt))
                    let inv = modelPhaseStartedAt.map { max(0, $0.timeIntervalSince(startedAt)) }
                    Text(LocalAgentTiming.liveSummary(
                        totalSeconds: callElapsed + (recognitionSeconds ?? 0),
                        invocationSeconds: inv,
                        isCLI: isCLI,
                        recognitionSeconds: recognitionSeconds
                    ))
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                        .lineLimit(1)
                }
            }

        case let .ready(scope):
            if let result = controller.translationResult {
                Divider()
                    .overlay(ScreenshotToolbarChrome.panelStroke)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(L("\(scope.displayName) · 简体中文", "\(scope.displayName) · 繁體中文", "\(scope.displayName) · English"))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                        Spacer()
                        if controller.canRenderTranslatedOverlay {
                            Picker("", selection: $controller.translationDisplayMode) {
                                Text(L("文本", "Text")).tag(ScreenshotCaptureController.ScreenshotTranslationDisplayMode.text)
                                Text(L("原位图", "Image")).tag(ScreenshotCaptureController.ScreenshotTranslationDisplayMode.inPlaceImage)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 112)
                            .onChange(of: controller.translationDisplayMode) { _, mode in
                                if mode == .inPlaceImage {
                                    controller.ensureTranslatedOverlayRendered()
                                }
                            }
                        }
                        // 紧挨译文标题，不再和「复制全文」并排放两个相同图标。
                        Button(L("复制译文", "Copy")) {
                            controller.copyTranslation()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(PanelDesign.accent)
                        .help(L("复制译文", "Copy translation"))
                    }
                    if let timing = result.timing {
                        let prefix = result.providerName.isEmpty ? "" : "\(result.providerName) · "
                        let summary = prefix + timing.detailedSummary
                        Text(summary)
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(summary)
                    }
                }
                if controller.translationDisplayMode == .inPlaceImage {
                    if let overlayImage = controller.translatedOverlayImage {
                        Image(nsImage: overlayImage)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: .infinity, maxHeight: 200)
                            .clipShape(PanelChromeShape(role: .control, corner: 6))
                            .padding(4)
                            .screenshotChipSurface(role: .control, corner: 8)
                    } else {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text(L("正在渲染原位译文图…", "Rendering translated image…"))
                                .font(.system(size: 11))
                                .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                        }
                        .frame(maxWidth: .infinity, minHeight: 72)
                        .screenshotChipSurface(role: .control, corner: 8)
                    }
                } else {
                    if scope == .selection {
                        Text(result.sourceText)
                            .font(.system(size: 10))
                            .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                            .lineLimit(2)
                    }
                    ScreenshotSelectableTextView(
                        text: result.translatedText,
                        fontSize: 12,
                        textColor: ScreenshotToolbarChrome.label,
                        accessibilityLabel: L("OCR 中文译文", "OCR Translation"),
                        onCopySelection: controller.copyOCRSelection
                    )
                    .frame(maxHeight: 90)
                    .padding(8)
                    .screenshotChipSurface(role: .control, corner: 8)
                    .layoutPriority(1)
                }
            }

        case let .failed(message):
            HStack(spacing: 8) {
                Image(appSymbol: "exclamationmark.triangle")
                    .foregroundStyle(PanelDesign.warning)
                Text(message)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                    .lineLimit(2)
                Spacer()
                Button(L("重试", "Retry")) {
                    controller.retryTranslation()
                }
                .buttonStyle(ScreenshotToolButtonStyle(isSelected: false, isSquare: false))
            }
        }
    } }

    private dynamic var ocrActionRow: ViewPart<some View> { ViewPart {
        let translating = controller.translationState.isInProgress
        // 只显示图标，文字放进悬停提示：部分主题的按钮字号与内边距较大，带文字会被挤出窗口。
        return HStack(spacing: 6) {
            Button {
                controller.copyOCRTranscript()
            } label: {
                Label(L("复制全文", "Copy All"), appSymbol: "doc.on.doc")
            }
            .buttonStyle(ScreenshotToolButtonStyle(isSelected: false))
            .help(L("复制全文", "Copy All"))

            Button {
                controller.requestFullTranslation()
            } label: {
                Label(L("全文英译中", "Translate"), appSymbol: "translate")
            }
            .buttonStyle(ScreenshotToolButtonStyle(isSelected: false))
            .disabled(!controller.isTranslationAvailable || translating)
            .opacity(controller.isTranslationAvailable && !translating ? 1 : 0.45)
            .help(
                controller.isTranslationAvailable
                    ? L("将 OCR 全文翻译为简体中文", "將 OCR 全文翻譯為繁體中文", "Translate OCR text to English")
                    : L("系统翻译需要 macOS 15+，或在「设置 → 截图」选择模型端点", "Requires macOS 15+ or a model endpoint in Settings → Screenshot")
            )

            Menu {
                Button(L("复制为 Markdown 表格", "Copy Markdown Table")) {
                    controller.copyOCRAsMarkdownTable()
                }
                Button(L("复制为 TSV（贴入 Excel）", "Copy TSV (Excel/Sheets)")) {
                    controller.copyOCRAsTSVTable()
                }
                Divider()
                Button(L("去除行号复制代码", "Copy Clean Code")) {
                    controller.copyOCRAsCleanCode()
                }
            } label: {
                Image(appSymbol: "text.alignleft", pointSize: 13)
                    .foregroundStyle(ScreenshotToolbarChrome.label)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L("按 Markdown/TSV 表格或去行号代码格式复制", "Copy structured Markdown/TSV table or clean code"))

            if controller.canRenderTranslatedOverlay {
                Button {
                    controller.copyTranslatedImage()
                } label: {
                    Label(L("复制译文图", "Copy Image"), appSymbol: "photo")
                }
                .buttonStyle(ScreenshotToolButtonStyle(isSelected: false))
                .help(L("复制原位译文图片", "Copy translated image overlay"))
            }

            Spacer(minLength: 0)
        }
        .labelStyle(.iconOnly)
    } }

    @ViewBuilder
    private var translationTaskHost: some View {
        #if canImport(Translation)
        if #available(macOS 15.0, *),
           case .appleSystem = controller.resolvedTranslationProvider,
           let request = controller.translationRequest,
           case .translating = controller.translationState {
            ScreenshotAppleTranslationTaskHost(
                request: request,
                setPreparingLanguages: controller.setPreparingTranslationLanguages,
                onCompletion: { result in
                    controller.finishTranslation(requestID: request.id, result: result)
                }
            )
            .id(request.id)
        }
        #endif
    }

    private func ocrPopoverPosition(
        selection: CGRect,
        panelSize: CGSize,
        canvasSize: CGSize
    ) -> CGPoint {
        let margin: CGFloat = 12
        let gap: CGFloat = 12
        let halfWidth = panelSize.width / 2
        let halfHeight = panelSize.height / 2
        let clampedY = min(
            max(selection.midY, margin + halfHeight),
            canvasSize.height - margin - halfHeight
        )

        if selection.maxX + gap + panelSize.width <= canvasSize.width - margin {
            return CGPoint(x: selection.maxX + gap + halfWidth, y: clampedY)
        }
        if selection.minX - gap - panelSize.width >= margin {
            return CGPoint(x: selection.minX - gap - halfWidth, y: clampedY)
        }

        let clampedX = min(
            max(selection.midX, margin + halfWidth),
            canvasSize.width - margin - halfWidth
        )
        if selection.minY - gap - panelSize.height >= margin {
            return CGPoint(x: clampedX, y: selection.minY - gap - halfHeight)
        }
        if selection.maxY + gap + panelSize.height <= canvasSize.height - margin {
            return CGPoint(x: clampedX, y: selection.maxY + gap + halfHeight)
        }
        return CGPoint(x: clampedX, y: clampedY)
    }

    @ViewBuilder
    private dynamic func screenshotPanelHeader(title: String, detail: String) -> ViewPart<some View> { ViewPart {
        if ScreenshotToolbarChrome.isTechnical {
            HStack(spacing: 6) {
                Rectangle()
                    .fill(PanelDesign.accent)
                    .frame(width: 4, height: 12)
                Text(title)
                    .font(.system(size: 9, weight: .bold, design: .monospaced).italic())
                    .foregroundStyle(PanelDesign.accent)
                Rectangle()
                    .fill(PanelDesign.accentSecondary.opacity(0.55))
                    .frame(maxWidth: .infinity)
                    .frame(height: 1)
                Text(detail)
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(PanelDesign.textSecondary)
                Text("EDIT")
                    .font(.system(size: 8, weight: .heavy, design: .monospaced))
                    .foregroundStyle(PanelDesign.accentForeground)
                    .padding(.horizontal, 5)
                    .frame(height: 14)
                    .background(PanelDesign.accent)
                    .clipShape(PanelChromeShape(role: .control, corner: 3))
            }
            .frame(maxWidth: .infinity)
        } else if ScreenshotToolbarChrome.isPixel {
            HStack(spacing: 6) {
                HStack(spacing: 2) {
                    Rectangle()
                        .fill(PanelDesign.accent)
                        .frame(width: 4, height: 4)
                    Rectangle()
                        .fill(PanelDesign.accentSecondary)
                        .frame(width: 4, height: 4)
                }
                Text(title)
                    .font(.system(size: 9, weight: .black, design: .monospaced))
                    .foregroundStyle(PanelDesign.accent)
                Rectangle()
                    .fill(PanelDesign.borderSubtle)
                    .frame(maxWidth: .infinity)
                    .frame(height: 2)
                Text(detail)
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(PanelDesign.textSecondary)
                Text("SLOT")
                    .font(.system(size: 8, weight: .black, design: .monospaced))
                    .foregroundStyle(PanelDesign.accentForeground)
                    .padding(.horizontal, 5)
                    .frame(height: 14)
                    .background(PanelDesign.pixelAccentGradient)
                    .clipShape(PanelChromeShape(role: .control, corner: 3))
            }
            .frame(maxWidth: .infinity)
        } else if ScreenshotToolbarChrome.isBrutal {
            HStack(spacing: 7) {
                Text(title)
                    .font(.custom("Impact", size: 12))
                    .foregroundStyle(PanelDesign.accent)
                Rectangle()
                    .fill(PanelDesign.textPrimary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 2)
                Text(detail)
                    .font(.custom("Menlo-Bold", size: 9))
                    .foregroundStyle(PanelDesign.textPrimary)
                Text("RAW")
                    .font(.custom("Menlo-Bold", size: 8))
                    .foregroundStyle(PanelDesign.textPrimary)
                    .padding(.horizontal, 6)
                    .frame(height: 16)
                    .background(PanelDesign.accentSecondary)
            }
            .frame(maxWidth: .infinity)
        }
    } }

    private var toolbarDivider: some View {
        Rectangle()
            .fill(ScreenshotToolbarChrome.panelStroke)
            .frame(width: ScreenshotToolbarChrome.isBrutal ? 2 : 1, height: 16)
    }

    private func sliderChip<Content: View>(
        title: String,
        icon: ScreenshotToolbarIcon,
        value: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: 4) {
            toolbarChipIcon(icon, title: title)
            Text(title)
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(ScreenshotToolbarChrome.label)
                .lineLimit(1)
            if let value {
                // 固定宽度，拖动时数值位数变化不会让滑块跟着跳。
                Text(value)
                    .font(.system(size: 8, weight: .semibold).monospacedDigit())
                    .foregroundStyle(PanelDesign.accent)
                    .frame(width: 11, alignment: .trailing)
            }
            content()
        }
        .fixedSize()
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .screenshotChipSurface()
    }

    private dynamic func toolbarIcon(_ icon: ScreenshotToolbarIcon, title: String) -> ViewPart<some View> { ViewPart {
        Image(nsImage: icon.image)
            .renderingMode(.template)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: 15, height: 15)
            .frame(width: 28, height: 28, alignment: .center)
            .contentShape(Rectangle())
            .accessibilityLabel(title)
    } }

    private func toolbarChipIcon(_ icon: ScreenshotToolbarIcon, title: String) -> some View {
        Image(nsImage: icon.image)
            .renderingMode(.template)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .foregroundStyle(ScreenshotToolbarChrome.label)
            .frame(width: 10, height: 10)
            .accessibilityLabel(title)
    }

    private dynamic func toolButton(
        _ kind: ScreenshotAnnotationKind,
        icon: ScreenshotToolbarIcon,
        title: String,
        tooltipID: ScreenshotToolbarTooltipID
    ) -> ViewPart<some View> { ViewPart {
        Button {
            tooltipState.dismissImmediately()
            controller.selectAnnotationTool(kind)
        } label: {
            toolbarIcon(icon, title: title)
        }
        .buttonStyle(
            ScreenshotToolButtonStyle(
                isSelected: controller.annotationTool == kind && !controller.isOCRPresented
            )
        )
        .help(title)
        .screenshotToolbarTooltip(tooltipID, state: tooltipState)
    } }

    private dynamic func ocrPopover(
        in size: CGSize,
        selection: ScreenshotRect,
        origin: CGPoint,
        screenHeight: Double
    ) -> ViewPart<some View> { ViewPart {
        let local = ScreenshotOverlayGeometry.localRect(selection, origin: origin, screenHeight: screenHeight)
        let width = min(390, max(280, size.width - 24))
        let height = min(380, max(260, size.height - 24))
        let position = ocrPopoverPosition(
            selection: local,
            panelSize: CGSize(width: width, height: height),
            canvasSize: size
        )

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(appSymbol: "text.viewfinder")
                    .foregroundStyle(PanelDesign.accent)
                Text(L("OCR 文本", "OCR Text"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ScreenshotToolbarChrome.label)
                Spacer()
                Button {
                    controller.closeOCR()
                } label: {
                    Image(appSymbol: "xmark", pointSize: 10)
                }
                .buttonStyle(ScreenshotToolButtonStyle(isSelected: false))
                .help(L("关闭 OCR 文本（Esc）", "Close OCR Text (Esc)"))
                .accessibilityLabel(L("关闭 OCR 文本", "Close OCR Text"))
            }

            ocrPopoverContent

            translationTaskHost
        }
        .padding(12)
        .frame(width: width, height: height, alignment: .topLeading)
        .background(
            ScreenshotChromeBackground(shape: PanelChromeShape(role: .panel, corner: 12), nativeCornerRadius: 12)
                .shadow(
                    color: ScreenshotToolbarChrome.shadowColor(regularOpacity: 0.40),
                    radius: ScreenshotToolbarChrome.shadowRadius(12),
                    x: ScreenshotToolbarChrome.shadowX(),
                    y: ScreenshotToolbarChrome.shadowY(5)
                )
        )
        .overlay(
            PanelChromeBorder(
                role: .panel,
                color: ScreenshotToolbarChrome.panelStroke,
                calibrationColor: PanelDesign.accent,
                corner: 12
            )
        )
        .colorScheme(PanelTheme.preferredColorScheme)
        .position(position)
        .zIndex(180)
    } }
}

/// 截图工具栏的语义化 Lucide 图标映射，避免业务视图散落图标名称。
private enum ScreenshotToolbarIcon {
    case line
    case pen
    case rectangle
    case ellipse
    case arrow
    case highlighter
    case mosaic
    case text
    case stepStamp
    case eraser
    case eyedropper
    case undo
    case redo
    case download
    case record
    case longScreenshot
    case ocr
    case translate
    case aiAssistant
    case pin
    case copy
    case cancel
    case fontSize
    case particle
    case stroke
    case opacity
    case corner
    case rectangleCorner
    case padding
    case shadow

    var image: NSImage {
        AppSymbols.image(for: systemName)
    }

    private var systemName: String {
        switch self {
        case .line, .stroke: "minus"
        case .pen: "pencil"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .arrow: "arrow.up.right"
        case .highlighter: "highlighter"
        case .mosaic, .particle: "square.grid.3x3.fill"
        case .text, .fontSize: "textformat"
        case .stepStamp: "1.circle"
        case .eraser: "eraser"
        case .eyedropper: "eyedropper"
        case .undo: "arrow.uturn.backward"
        case .redo: "arrow.uturn.forward"
        case .download: "square.and.arrow.down"
        case .record: "record.circle"
        case .longScreenshot: "arrow.up.and.down"
        case .ocr: "text.viewfinder"
        case .translate: "translate"
        case .aiAssistant: "sparkles"
        case .pin: "pin.fill"
        case .copy: "doc.on.clipboard"
        case .cancel: "xmark"
        case .opacity: "circle.lefthalf.filled"
        case .corner: "button.roundedtop.horizontal"
        case .rectangleCorner: "square.roundedcorner"
        case .padding: "arrow.left.and.right"
        case .shadow: "shadow"
        }
    }
}

private struct ScreenshotTextDraftField: View {
    @Binding var text: String
    var prefix: String?
    var fontSize: CGFloat
    var color: ScreenshotAnnotationColor
    var availableHeight: CGFloat

    @ObservedObject private var themeController = PanelThemeController.shared

    var body: some View {
        let _ = themeController.revision
        HStack(alignment: .top, spacing: 0) {
            if let prefix {
                Text(prefix + " ")
                    .fixedSize()
                    .frame(maxHeight: max(0, availableHeight - ScreenshotTextLayout.verticalPadding * 2), alignment: .top)
                    .clipped()
            }
            ScreenshotTextEditor(text: $text, fontSize: fontSize, color: color)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text(L("说明", "Note"))
                            .foregroundStyle(color.swiftUIColor.opacity(0.5))
                            .allowsHitTesting(false)
                    }
                }
        }
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundStyle(color.swiftUIColor)
            .padding(.horizontal, ScreenshotTextLayout.horizontalPadding)
            .padding(.vertical, ScreenshotTextLayout.verticalPadding)
            .background(
                PanelChromeShape(role: .control, corner: 7)
                    .fill(fieldFill)
            )
            .overlay(
                PanelChromeBorder(
                    role: .control,
                    color: PanelDesign.accent,
                    calibrationColor: PanelDesign.accent,
                    corner: 7
                )
            )
            .shadow(
                color: ScreenshotToolbarChrome.shadowColor(regularOpacity: 0.25),
                radius: ScreenshotToolbarChrome.shadowRadius(8),
                x: ScreenshotToolbarChrome.shadowX(),
                y: ScreenshotToolbarChrome.shadowY(3)
            )
    }

    /// 黑白标注使用相反明度底色，保证输入可读。
    private var fieldFill: Color {
        switch color {
        case .black: .white.opacity(0.96)
        case .white: Color(red: 0.12, green: 0.13, blue: 0.16).opacity(0.96)
        default: ScreenshotToolbarChrome.panelFill
        }
    }
}

/// 原生多行编辑保留输入法、撤销和光标；内容过高时在截图内滚动。
private struct ScreenshotTextEditor: NSViewRepresentable {
    @Binding var text: String
    let fontSize: CGFloat
    let color: ScreenshotAnnotationColor

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        let editor = NSTextView(frame: .zero)
        editor.isRichText = false
        editor.allowsUndo = true
        editor.drawsBackground = false
        editor.textContainerInset = .zero
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = true
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.delegate = context.coordinator
        editor.setAccessibilityLabel(L("文字标注", "Text annotation"))
        scrollView.documentView = editor
        DispatchQueue.main.async {
            editor.window?.makeFirstResponder(editor)
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let editor = scrollView.documentView as? NSTextView else { return }
        context.coordinator.text = $text
        guard !editor.hasMarkedText() else { return }
        if editor.string != text { editor.string = text }
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        if editor.font != font { editor.font = font }
        let rgb = color.rgb
        let textColor = NSColor(calibratedRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1)
        if editor.textColor != textColor {
            editor.textColor = textColor
            editor.insertionPointColor = textColor
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            text.wrappedValue = editor.string
        }
    }
}

struct RecordSettingsPanelView: View {
    @ObservedObject var controller: ScreenshotCaptureController
    @ObservedObject private var themeController = PanelThemeController.shared

    var body: some View {
        let _ = themeController.revision
        let isMP4 = controller.recordDraft.exportFormat == .mp4
        let isUnlimited = controller.recordDraft.isUnlimited
        let durationSeconds = Int(controller.recordDraft.durationSeconds.rounded())
        let estimate = storageEstimate
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                RecordHUDDragHandle()
                Text(L("区域录屏", "Region Recording"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ScreenshotToolbarChrome.label)
                Spacer(minLength: 0)
                if let selection = controller.selection {
                    Text("\(Int(selection.width.rounded())) × \(Int(selection.height.rounded()))")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                }
            }

            HStack(spacing: 8) {
                Text(L("时长", "Length"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                    .frame(width: 48, alignment: .leading)
                RecordDurationSecondsField(
                    durationSeconds: durationBinding,
                    isUnlimited: isUnlimited,
                    format: controller.recordDraft.exportFormat
                )
                if isMP4 {
                    Button(L("不限", "Unlimited")) {
                        controller.recordDraft.durationSeconds = isUnlimited
                            ? ScreenRecordSettings.defaultDurationSeconds
                            : ScreenRecordSettings.unlimitedDurationSeconds
                    }
                    .buttonStyle(ScreenshotChoiceButtonStyle(isSelected: isUnlimited, horizontalPadding: 8))
                    .id("record-duration-unlimited-\(isUnlimited)")
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 6) {
                ForEach(ScreenRecordSettings.durationPresets, id: \.self) { seconds in
                    let isSelected = !isUnlimited && durationSeconds == seconds
                    Button("\(seconds)s") {
                        controller.recordDraft.durationSeconds = Double(seconds)
                    }
                    .buttonStyle(ScreenshotChoiceButtonStyle(isSelected: isSelected, horizontalPadding: 7))
                    .id("record-duration-\(seconds)-\(isSelected)")
                }
            }

            Text(estimate.caption)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(
                    estimate.isLarge ? PanelDesign.warning : ScreenshotToolbarChrome.labelMuted
                )
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                Text(L("帧率", "FPS"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                    .frame(width: 48, alignment: .leading)
                ForEach(ScreenRecordSettings.allowedFrameRates, id: \.self) { fps in
                    let selected = controller.recordDraft.framesPerSecond == fps
                    Button("\(fps)") {
                        controller.recordDraft.framesPerSecond = fps
                    }
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .buttonStyle(ScreenshotChoiceButtonStyle(isSelected: selected, horizontalPadding: 8))
                }
            }

            HStack(spacing: 6) {
                Text(L("格式", "Format"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                    .lineLimit(1)
                    .frame(width: 48, alignment: .leading)
                ForEach(ScreenRecordFileFormat.allCases, id: \.self) { format in
                    let selected = controller.recordDraft.exportFormat == format
                    Button(format.displayName) {
                        controller.recordDraft.exportFormat = format
                        if format == .gif && controller.recordDraft.durationSeconds == 0 {
                            controller.recordDraft.durationSeconds = ScreenRecordSettings.defaultDurationSeconds
                        }
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .buttonStyle(ScreenshotChoiceButtonStyle(isSelected: selected, horizontalPadding: 8))
                }
                Spacer(minLength: 0)
                Text(L("画质", "Quality"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                ForEach(ScreenRecordQuality.allCases, id: \.self) { quality in
                    let selected = controller.recordDraft.quality == quality
                    Button(quality.displayName) {
                        controller.recordDraft.quality = quality
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .buttonStyle(ScreenshotChoiceButtonStyle(isSelected: selected, horizontalPadding: 8))
                }
            }

            HStack(spacing: 14) {
                recordToggle(L("显示光标", "Cursor"), isOn: Binding(
                    get: { controller.recordDraft.showsCursor },
                    set: { controller.recordDraft.showsCursor = $0 }
                ))
                recordToggle(L("点击效果", "Click FX"), isOn: Binding(
                    get: { controller.recordDraft.showClickEffects },
                    set: { controller.recordDraft.showClickEffects = $0 }
                ))
            }

            HStack(spacing: 14) {
                recordToggle(L("按键显示", "Key HUD"), isOn: Binding(
                    get: { controller.recordDraft.showKeyHUD },
                    set: { controller.recordDraft.showKeyHUD = $0 }
                ))
                recordToggle(L("倒计时 3-2-1", "3-2-1"), isOn: Binding(
                    get: { controller.recordDraft.countdownEnabled },
                    set: { controller.recordDraft.countdownEnabled = $0 }
                ))
            }

            let soundAvailable = controller.recordDraft.exportFormat == .mp4

            HStack(spacing: 14) {
                recordToggle(L("系统声音", "System Audio"), isOn: Binding(
                    get: { controller.recordDraft.recordSystemAudio },
                    set: { controller.setRecordSystemAudio($0) }
                ))
                recordToggle(soundAvailable ? L("麦克风", "Mic") : L("麦克风（仅 MP4）", "Mic (MP4)"), isOn: Binding(
                    get: { controller.recordDraft.recordMicrophone },
                    set: { controller.setRecordMicrophone($0) }
                ))
            }
            .opacity(soundAvailable ? 1 : 0.45)
            .disabled(!soundAvailable)
            .help(soundAvailable ? L("把电脑播放的声音和麦克风录进视频", "Record system audio and microphone into the video") : L("GIF 没有声音，选择 MP4 才能录制", "GIF has no audio. Select MP4 to record sound."))

            let autoZoomAvailable = controller.recordDraft.exportFormat == .mp4

            recordToggle(
                autoZoomAvailable ? L("自动运镜", "Auto Zoom") : L("自动运镜（仅 MP4）", "Auto Zoom (MP4)"),
                isOn: Binding(
                    get: { controller.recordDraft.autoZoomEnabled },
                    set: { controller.setAutoZoomEnabled($0) }
                )
            )
            .disabled(!autoZoomAvailable)

            HStack(spacing: 6) {
                Text(L("镜头", "Zoom"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                    .frame(width: 48, alignment: .leading)
                ForEach(ScreenRecordAutoZoomIntensity.allCases, id: \.self) { intensity in
                    let selected = controller.recordDraft.autoZoomIntensity == intensity
                    Button(intensity.displayName) {
                        controller.setAutoZoomIntensity(intensity)
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .buttonStyle(ScreenshotChoiceButtonStyle(isSelected: selected))
                }
            }
            .opacity(controller.recordDraft.autoZoomEnabled && autoZoomAvailable ? 1 : 0.45)
            .disabled(!controller.recordDraft.autoZoomEnabled || !autoZoomAvailable)

            HStack(spacing: 6) {
                Text(L("灵敏度", "Sens."))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                    .frame(width: 48, alignment: .leading)
                ForEach(ScreenRecordAutoZoomSensitivity.allCases, id: \.self) { sensitivity in
                    let selected = controller.recordDraft.autoZoomSensitivity == sensitivity
                    Button(sensitivity.displayName) {
                        controller.setAutoZoomSensitivity(sensitivity)
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .buttonStyle(ScreenshotChoiceButtonStyle(isSelected: selected))
                }
            }
            .opacity(controller.recordDraft.autoZoomEnabled && autoZoomAvailable ? 1 : 0.45)
            .disabled(!controller.recordDraft.autoZoomEnabled || !autoZoomAvailable)

            if controller.showsAutoZoomTip {
                RecordAutoZoomTipView(controller: controller)
            }

            Spacer(minLength: 0)

            HStack {
                Button(L("取消", "Cancel")) {
                    controller.dismissRecordPopover()
                }
                .buttonStyle(ScreenshotToolButtonStyle(isSelected: false, isSquare: false))

                Spacer()

                Button {
                    controller.beginRecordingFromPopover()
                } label: {
                    Label(L("开始录制", "Record"), appSymbol: "record.circle.fill")
                }
                .buttonStyle(ScreenshotToolButtonStyle(isSelected: true, isSquare: false))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            ZStack {
                RecordHUDWindowDragView()
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(recordSettingsFill)
                    .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(ScreenshotToolbarChrome.panelStroke, lineWidth: 1)
                .allowsHitTesting(false)
        )
        .colorScheme(PanelTheme.preferredColorScheme)
        .tint(PanelDesign.accent)
    }

    private dynamic func recordToggle(_ title: String, isOn: Binding<Bool>) -> ViewPart<some View> { ViewPart {
        Toggle(isOn: isOn) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(ScreenshotToolbarChrome.label)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .panelToggleStyle()
        .controlSize(.mini)
        .tint(PanelDesign.accent)
        .frame(maxWidth: .infinity, alignment: .leading)
    } }

    private var recordSettingsFill: Color {
        if ScreenshotToolbarChrome.isLight {
            return PanelDesign.bgElevated
        }
        return Color(red: 0.14, green: 0.15, blue: 0.18)
    }

    private var durationBinding: Binding<Double> {
        Binding(
            get: { controller.recordDraft.durationSeconds },
            set: {
                controller.recordDraft.durationSeconds = ScreenRecordSettings.clampDuration(
                    $0,
                    format: controller.recordDraft.exportFormat
                )
            }
        )
    }

    private var storageEstimate: ScreenRecordStorageEstimate {
        let selection = controller.selection
        let selCenter = selection.map { NSPoint(x: $0.midX, y: $0.midY) }
        let screen = selCenter.flatMap { center in NSScreen.screens.first(where: { $0.frame.contains(center) }) }
            ?? NSScreen.screens.first(where: { $0.frame == controller.screenFrame })
            ?? NSScreen.screens.first(where: { $0.frame.intersects(controller.screenFrame) })
            ?? NSScreen.main
        return ScreenRecordStorageEstimate.estimate(
            settings: controller.recordDraft,
            pointWidth: selection?.width ?? 0,
            pointHeight: selection?.height ?? 0,
            backingScale: Double(screen?.backingScaleFactor ?? 2)
        )
    }
}

private struct RecordAutoZoomTipView: View {
    @ObservedObject var controller: ScreenshotCaptureController
    @ObservedObject private var themeController = PanelThemeController.shared

    var body: some View {
        let _ = themeController.revision
        HStack(alignment: .top, spacing: 8) {
            Image(appSymbol: "sparkles", pointSize: 12)
                .foregroundStyle(PanelDesign.accent)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("新功能：自动运镜", "New: Auto Zoom"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(ScreenshotToolbarChrome.label)
                Text(L("录完按点击位置自动推拉镜头（仅 MP4），也可在设置中开启。", "Automatically zooms and pans toward clicks after recording (MP4 only). Also configurable in Settings."))
                    .font(.system(size: 10))
                    .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button(L("试试", "Try")) {
                controller.enableAutoZoomFromTip()
            }
            .buttonStyle(ScreenshotToolButtonStyle(isSelected: true, isSquare: false))
            Button {
                controller.dismissAutoZoomTip()
            } label: {
                Image(appSymbol: "xmark", pointSize: 9)
                    .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
            }
            .buttonStyle(.plain)
            .help(L("不再提示", "Don't show again"))
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(PanelDesign.accent.opacity(0.10))
        )
    }
}

private struct RecordDurationSecondsField: View {
    @Binding var durationSeconds: Double
    var isUnlimited: Bool
    var format: ScreenRecordFileFormat
    @ObservedObject private var themeController = PanelThemeController.shared
    @State private var draft = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        let _ = themeController.revision
        HStack(spacing: 4) {
            TextField(L("秒", "sec"), text: $draft)
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(ScreenshotToolbarChrome.label)
                .multilineTextAlignment(.trailing)
                .frame(width: 52)
                .focused($isFocused)
                .onSubmit { commit() }
                .onChange(of: isFocused) { _, focused in
                    if focused && isUnlimited {
                        draft = ""
                    } else if !focused {
                        commit()
                    }
                }
                .onChange(of: draft) { _, _ in
                    applyDraftIfValid()
                }
                .onChange(of: durationSeconds) { _, value in
                    let label = Self.label(for: value, format: format)
                    if !isFocused || Int(draft) != Int(value.rounded()) {
                        draft = label
                    }
                }
            if !isUnlimited {
                Text("s")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            PanelChromeShape(role: .control, corner: 7)
                .fill(ScreenshotToolbarChrome.buttonFill)
        )
        .overlay(
            PanelChromeBorder(
                role: .control,
                color: isFocused ? PanelDesign.accent : ScreenshotToolbarChrome.panelStroke,
                calibrationColor: PanelDesign.accent,
                corner: 7
            )
        )
        .onAppear {
            draft = Self.label(for: durationSeconds, format: format)
        }
    }

    private func applyDraftIfValid() {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int(trimmed) else { return }
        let next = ScreenRecordSettings.clampDuration(Double(value), format: format)
        if durationSeconds != next {
            durationSeconds = next
        }
    }

    private func commit() {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if let value = Double(trimmed), value.isFinite {
            durationSeconds = ScreenRecordSettings.clampDuration(value.rounded(), format: format)
        }
        draft = Self.label(for: durationSeconds, format: format)
    }

    private static func label(for value: Double, format: ScreenRecordFileFormat) -> String {
        let clamped = ScreenRecordSettings.clampDuration(value, format: format)
        if format == .mp4 && clamped == ScreenRecordSettings.unlimitedDurationSeconds {
            return "∞"
        }
        return "\(Int(clamped.rounded()))"
    }
}

private struct ScreenshotToolbarInteractionChrome<Content: View>: View {
    @ObservedObject var interactionState: ScreenshotAnnotationInteractionState
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .opacity(interactionState.isToolbarDimmedForInteraction ? 0.15 : 1.0)
            .allowsHitTesting(!interactionState.isToolbarDimmedForInteraction)
            .animation(.easeOut(duration: 0.12), value: interactionState.isToolbarDimmedForInteraction)
    }
}

private enum ScreenshotToolbarLayout {
    static let minimumWidth: CGFloat = 720
    static let screenMargin: CGFloat = 12
}

/// 截图/录屏悬浮工具条与 HUD 的统一背景：macOS 26+ 原生液态玻璃下采用系统 `.glassEffect`（原生基础几何），
/// 其余形态或低版本系统保持原有填充色。
struct ScreenshotChromeBackground<S: Shape>: View {
    let shape: S
    var nativeCornerRadius: CGFloat? = nil
    var isNativeCapsule: Bool = false
    var opacityMultiplier: Double = 1.0

    @ObservedObject private var themeController = PanelThemeController.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let _ = themeController.revision
        if #available(macOS 26.0, *), PanelTheme.usesNativeLiquidGlass, !reduceTransparency {
            let opacity = PanelTheme.surfaceOpacity
            let glassAlpha = NativeLiquidGlassPolicy.glassViewAlpha(surfaceOpacity: opacity)
            let veilAlpha = NativeLiquidGlassPolicy.backdropVeilAlpha(
                surfaceOpacity: opacity,
                isDark: PanelDesign.isDark
            ) * opacityMultiplier
            ZStack {
                if veilAlpha > 0.001 {
                    shape.fill(ViewportBackdropColor.solid(PanelDesign.bgElevated).opacity(veilAlpha))
                }
                if isNativeCapsule {
                    Color.clear
                        .glassEffect(NativeLiquidGlass.glass(for: .toolbar), in: Capsule())
                        .opacity(glassAlpha)
                } else if let radius = nativeCornerRadius {
                    Color.clear
                        .glassEffect(
                            NativeLiquidGlass.glass(for: .toolbar),
                            in: RoundedRectangle(cornerRadius: radius, style: .continuous)
                        )
                        .opacity(glassAlpha)
                } else {
                    Color.clear
                        .glassEffect(NativeLiquidGlass.glass(for: .toolbar), in: shape)
                        .opacity(glassAlpha)
                }
            }
        } else {
            shape.fill(ScreenshotToolbarChrome.panelFill.opacity(opacityMultiplier))
        }
    }
}

/// Light-on-dark capture chrome. Structured themes supply their own palette and borders
/// while preserving contrast over arbitrary screenshot content.
enum ScreenshotToolbarChrome {
    static var isTechnical: Bool { PanelDesign.recipe.buttonChrome == .technical }
    static var isGlass: Bool { PanelDesign.recipe.buttonChrome == .glass }
    static var isPixel: Bool { PanelDesign.recipe.buttonChrome == .pixel }
    static var isBrutal: Bool { PanelDesign.recipe.buttonChrome == .brutal }
    static var isLight: Bool { PanelTheme.current.appearance == .light }
    static var usesStructuredChrome: Bool { isTechnical || isPixel || isBrutal }
    static var usesMonospacedTypography: Bool { isTechnical || isPixel || isBrutal }
    static var panelFill: Color {
        if isBrutal {
            return PanelDesign.bgBase
        }
        if isPixel {
            return PanelDesign.bgSidebar
        }
        if isTechnical {
            return PanelDesign.bgSidebar.opacity(0.98)
        }
        if isGlass {
            let baseColor: Color = isLight ? Color(red: 0.94, green: 0.97, blue: 1.0) : Color(red: 0.09, green: 0.14, blue: 0.22)
            return baseColor.opacity(
                ThemeSurfaceOpacity.effectiveAlpha(
                    baseAlpha: 0.84,
                    surfaceOpacity: PanelTheme.surfaceOpacity,
                    style: .glass
                )
            )
        }
        if isLight {
            return PanelDesign.bgElevated.opacity(0.96)
        }
        return Color(red: 0.12, green: 0.13, blue: 0.16).opacity(0.96)
    }
    static var panelStroke: Color {
        if isBrutal {
            return PanelDesign.textPrimary
        }
        if isPixel {
            return PanelDesign.borderSubtle
        }
        if isTechnical {
            return PanelDesign.accentSecondary.opacity(0.64)
        }
        if isLight {
            return PanelDesign.border
        }
        return PanelDesign.isDark && isGlass ? PanelDesign.border : Color.white.opacity(0.14)
    }
    static var chipFill: Color {
        if isPixel || isBrutal {
            return PanelDesign.bgHighlight
        }
        if isTechnical {
            return PanelDesign.bgHighlight.opacity(0.90)
        }
        if isLight {
            return PanelDesign.bgHighlight
        }
        return Color.white.opacity(0.10)
    }
    static var label: Color {
        usesStructuredChrome || isLight ? PanelDesign.textPrimary : Color.white.opacity(0.92)
    }
    static var labelMuted: Color {
        usesStructuredChrome || isLight ? PanelDesign.textMuted : Color.white.opacity(0.72)
    }
    static var buttonFill: Color {
        if isPixel || isBrutal {
            return PanelDesign.bgHighlight
        }
        if isTechnical {
            return PanelDesign.bgHighlight.opacity(0.96)
        }
        if isLight {
            return PanelDesign.bgHighlight
        }
        return Color.white.opacity(0.12)
    }
    static var buttonFillPressed: Color {
        if usesStructuredChrome {
            return PanelDesign.bgHover
        }
        if isLight {
            return PanelDesign.bgHover
        }
        return Color.white.opacity(0.20)
    }
    static var trackIdle: Color {
        isLight ? Color.black.opacity(0.12) : Color.white.opacity(0.16)
    }
    static var swatchRing: Color {
        isLight ? Color.black.opacity(0.18) : Color.white.opacity(0.28)
    }
    static var swatchRingSelected: Color {
        isLight ? Color.black.opacity(0.55) : Color.white
    }

    static func shadowColor(regularOpacity: Double) -> Color {
        if isPixel {
            return PanelDesign.border
        }
        if isBrutal {
            return .clear
        }
        if isLight {
            return Color.black.opacity(min(0.16, regularOpacity * 0.35))
        }
        return Color.black.opacity(regularOpacity)
    }

    static func shadowRadius(_ regularRadius: CGFloat) -> CGFloat {
        isPixel || isBrutal ? 0 : regularRadius
    }

    static func shadowX(_ regularX: CGFloat = 0) -> CGFloat {
        isBrutal ? 0 : (isPixel ? 4 : regularX)
    }

    static func shadowY(_ regularY: CGFloat) -> CGFloat {
        isBrutal ? 0 : (isPixel ? 4 : regularY)
    }

    static func buttonStroke(isSelected: Bool) -> Color {
        if isBrutal {
            return PanelDesign.textPrimary
        }
        return isSelected ? PanelDesign.accent : panelStroke
    }
}

private extension ScreenshotAnnotationColor {
    var swiftUIColor: Color {
        let rgb = self.rgb
        return Color(red: rgb.r, green: rgb.g, blue: rgb.b)
    }
}

/// 色盘按钮：彩虹色小圆点，点开后在旁边弹出色盘。
private struct ScreenshotColorWheelButton: View {
    @ObservedObject var controller: ScreenshotCaptureController
    @ObservedObject private var themeController = PanelThemeController.shared
    @State private var isPresented = false

    var body: some View {
        let _ = themeController.revision
        Button {
            isPresented.toggle()
        } label: {
            Circle()
                .fill(AngularGradient(colors: ScreenshotColorWheel.hueStops, center: .center))
                .frame(width: 11, height: 11)
                .overlay(Circle().stroke(ScreenshotToolbarChrome.swatchRing, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .help(L("色盘：自由选择颜色", "Color wheel: pick any color"))
        .accessibilityLabel(L("色盘", "Color Wheel"))
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            ScreenshotColorWheel(initial: controller.annotationColor) { color in
                controller.pickCustomAnnotationColor(color)
            }
        }
    }
}

/// 色盘：圆周方向是色相、半径方向是饱和度，下面一条亮度滑块。
/// 拖动时只更新预览，松手才提交（改色会进撤销记录，不能每动一下记一次）。
private struct ScreenshotColorWheel: View {
    static let hueStops: [Color] = stride(from: 0.0, through: 1.0, by: 1.0 / 6).map {
        Color(hue: $0, saturation: 1, brightness: 1)
    }

    var initial: ScreenshotAnnotationColor
    var commit: (ScreenshotAnnotationColor) -> Void

    @State private var hue: Double = 0
    @State private var saturation: Double = 1
    @State private var brightness: Double = 1

    private let diameter: CGFloat = 150

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(AngularGradient(colors: Self.hueStops, center: .center, angle: .degrees(0)))
                Circle()
                    .fill(RadialGradient(colors: [.white, .white.opacity(0)], center: .center, startRadius: 0, endRadius: diameter / 2))
                Circle()
                    .fill(Color.black.opacity(1 - brightness))
                Circle()
                    .stroke(Color.white, lineWidth: 2)
                    .background(Circle().fill(currentColor))
                    .frame(width: 14, height: 14)
                    .shadow(color: .black.opacity(0.35), radius: 1.5)
                    .offset(knobOffset)
            }
            .frame(width: diameter, height: diameter)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { pick(at: $0.location) }
                    .onEnded { pick(at: $0.location); commit(selectedColor) }
            )

            HStack(spacing: 8) {
                Image(appSymbol: "sun.min", pointSize: 10)
                    .foregroundStyle(PanelDesign.textMuted)
                Slider(value: $brightness, in: 0.05...1) { editing in
                    if !editing { commit(selectedColor) }
                }
                .controlSize(.small)
                .tint(PanelDesign.accent)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(currentColor)
                    .frame(width: 22, height: 14)
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(PanelDesign.hairline, lineWidth: 1))
            }
            .frame(width: diameter)
            Text(selectedColor.hexString)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(PanelDesign.textMuted)
        }
        .padding(12)
        .onAppear {
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            let rgb = initial.rgb
            NSColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
            hue = h
            saturation = s
            brightness = max(b, 0.05)
        }
    }

    private var currentColor: Color { Color(hue: hue, saturation: saturation, brightness: brightness) }

    private var selectedColor: ScreenshotAnnotationColor {
        let color = NSColor(hue: hue, saturation: saturation, brightness: brightness, alpha: 1).usingColorSpace(.sRGB)
            ?? NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        return ScreenshotAnnotationColor(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent)
    }

    private var knobOffset: CGSize {
        // AngularGradient 从正右方（0°）顺时针走，屏幕 y 向下。
        let angle = hue * 2 * .pi
        let radius = saturation * diameter / 2
        return CGSize(width: cos(angle) * radius, height: sin(angle) * radius)
    }

    private func pick(at location: CGPoint) {
        let dx = location.x - diameter / 2
        let dy = location.y - diameter / 2
        var angle = atan2(dy, dx)
        if angle < 0 { angle += 2 * .pi }
        hue = angle / (2 * .pi)
        saturation = min(hypot(dx, dy) / (diameter / 2), 1)
    }
}

private struct ScreenshotCompactSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var width: CGFloat

    @ObservedObject private var themeController = PanelThemeController.shared

    var body: some View {
        let _ = themeController.revision
        GeometryReader { geo in
            let span = range.upperBound - range.lowerBound
            let fraction = span == 0 ? 0 : (value - range.lowerBound) / span
            let clamped = min(max(CGFloat(fraction), 0), 1)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(ScreenshotToolbarChrome.trackIdle)
                    .frame(height: 2)
                Capsule()
                    .fill(PanelDesign.accent)
                    .frame(width: max(2, geo.size.width * clamped), height: 2)
                Circle()
                    .fill(Color.white)
                    .frame(width: 8, height: 8)
                    .shadow(color: .black.opacity(0.22), radius: 0.8, y: 0.4)
                    .offset(x: geo.size.width * clamped - 4)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { drag in
                    let x = min(max(drag.location.x, 0), geo.size.width)
                    let t = geo.size.width == 0 ? 0 : Double(x / geo.size.width)
                    value = range.lowerBound + span * t
                }
            )
        }
        .frame(width: width, height: 14)
    }
}

/// 线型与弧度按钮里的小样，复用导出时的几何。
private struct ScreenshotStrokeSample: View {
    enum Kind {
        case line(ScreenshotLineStyle)
        case curvedArrow

        var isLine: Bool {
            if case .line = self { return true }
            return false
        }
    }

    var kind: Kind

    var body: some View {
        Canvas { context, size in
            let lineWidth: CGFloat = 1.5
            switch kind {
            case let .line(style):
                let start = CGPoint(x: 3, y: size.height / 2)
                let end = CGPoint(x: size.width - 3, y: size.height / 2)
                var path = Path()
                if style == .wavy {
                    let points = ScreenshotLineGeometry.wavePoints(
                        startX: start.x,
                        startY: start.y,
                        endX: end.x,
                        endY: end.y,
                        lineWidth: 1
                    )
                    path.addLines(points.map { CGPoint(x: $0.x, y: $0.y) })
                } else {
                    path.move(to: start)
                    path.addLine(to: end)
                }
                context.stroke(
                    path,
                    with: .foreground,
                    style: StrokeStyle(
                        lineWidth: lineWidth,
                        lineCap: .round,
                        lineJoin: .round,
                        dash: style == .dashed ? [2, 3] : []
                    )
                )
            case .curvedArrow:
                let start = CGPoint(x: 1.5, y: size.height - 1.5)
                let end = CGPoint(x: size.width - 1, y: size.height - 1.5)
                let control = ScreenshotCurvedArrowGeometry.controlPoint(
                    startX: start.x,
                    startY: start.y,
                    endX: end.x,
                    endY: end.y,
                    curvature: 0.6
                )
                guard let arrow = ScreenshotArrowGeometry.layout(
                    startX: control.x,
                    startY: control.y,
                    endX: end.x,
                    endY: end.y,
                    headLength: 4.5
                ) else { return }
                var shaft = Path()
                shaft.move(to: start)
                shaft.addQuadCurve(
                    to: CGPoint(x: arrow.shaftEnd.x, y: arrow.shaftEnd.y),
                    control: CGPoint(x: control.x, y: control.y)
                )
                context.stroke(shaft, with: .foreground, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                var head = Path()
                head.move(to: CGPoint(x: arrow.tip.x, y: arrow.tip.y))
                head.addLine(to: CGPoint(x: arrow.left.x, y: arrow.left.y))
                head.addLine(to: CGPoint(x: arrow.right.x, y: arrow.right.y))
                head.closeSubpath()
                context.fill(head, with: .foreground)
            }
        }
        .frame(width: kind.isLine ? 18 : 16, height: 10)
    }
}

private struct ScreenshotCompactToggle: View {
    @Binding var isOn: Bool
    var accessibilityTitle = ""
    @ObservedObject private var themeController = PanelThemeController.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let width: CGFloat = 20
    private let height: CGFloat = 12
    private let knob: CGFloat = 8

    var body: some View {
        let _ = themeController.revision
        Button {
            isOn.toggle()
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? PanelDesign.accent : ScreenshotToolbarChrome.trackIdle)
                    .frame(width: width, height: height)
                Circle()
                    .fill(Color.white)
                    .frame(width: knob, height: knob)
                    .padding(.horizontal, 2)
            }
            .frame(width: width, height: height)
            .clipShape(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(ScreenshotPlainButtonStyle())
        .frame(width: width, height: height)
        .fixedSize()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: isOn)
        .accessibilityLabel(accessibilityTitle.isEmpty ? L("阴影", "Shadow") : accessibilityTitle)
        .accessibilityValue(isOn ? L("开", "On") : L("关", "Off"))
    }
}

struct ScreenshotPlainButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.82 : 1)
    }
}

private struct ScreenshotToolButtonStyle: ButtonStyle {
    var isSelected: Bool
    var isSquare = true

    func makeBody(configuration: Configuration) -> some View {
        ScreenshotToolButtonBody(
            configuration: configuration,
            isSelected: isSelected,
            isSquare: isSquare
        )
    }
}

/// 截图工具按钮外观。放进独立视图里订阅主题，避免 ButtonStyle 缓存旧边框和底色。
private struct ScreenshotToolButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let isSelected: Bool
    let isSquare: Bool

    @ObservedObject private var themeController = PanelThemeController.shared

    var body: some View {
        let _ = themeController.revision
        configuration.label
            .lineLimit(1)
            .fixedSize(horizontal: !isSquare, vertical: false)
            .foregroundStyle(isSelected ? PanelDesign.accentForeground : ScreenshotToolbarChrome.label)
            .padding(.horizontal, isSquare ? 0 : 8)
            .frame(width: isSquare ? 28 : nil, height: 28, alignment: .center)
            .background(
                ZStack {
                    PanelChromeShape(role: .capsule, corner: 6)
                        .fill(
                            isSelected
                                ? PanelDesign.accent
                                : (configuration.isPressed
                                    ? ScreenshotToolbarChrome.buttonFillPressed
                                    : ScreenshotToolbarChrome.buttonFill)
                        )
                    if isSelected, ScreenshotToolbarChrome.isTechnical {
                        PanelChromeShape(role: .capsule, corner: 6)
                            .fill(PanelDesign.technicalAccentGradient)
                    }
                    if isSelected, ScreenshotToolbarChrome.isPixel {
                        PanelChromeShape(role: .capsule, corner: 6)
                            .fill(PanelDesign.pixelAccentGradient)
                    }
                }
            )
            .overlay(
                PanelChromeBorder(
                    role: .capsule,
                    color: ScreenshotToolbarChrome.usesStructuredChrome
                        ? ScreenshotToolbarChrome.buttonStroke(isSelected: isSelected)
                        : Color.clear,
                    calibrationColor: isSelected ? PanelDesign.accentSecondary : PanelDesign.danger,
                    corner: 6
                )
            )
    }
}

private struct ScreenshotChoiceButtonStyle: ButtonStyle {
    var isSelected: Bool
    var horizontalPadding: CGFloat = 10

    func makeBody(configuration: Configuration) -> some View {
        ScreenshotChoiceButtonBody(
            configuration: configuration,
            isSelected: isSelected,
            horizontalPadding: horizontalPadding
        )
    }
}

private struct ScreenshotChoiceButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let isSelected: Bool
    let horizontalPadding: CGFloat

    @ObservedObject private var themeController = PanelThemeController.shared

    var body: some View {
        let _ = themeController.revision
        configuration.label
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .font(
                .system(
                    size: 10,
                    weight: .semibold,
                    design: ScreenshotToolbarChrome.usesMonospacedTypography ? .monospaced : .default
                )
            )
            .foregroundStyle(isSelected ? PanelDesign.accentForeground : ScreenshotToolbarChrome.labelMuted)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, 4)
            .background(
                ZStack {
                    PanelChromeShape(role: .capsule, corner: 6)
                        .fill(
                            isSelected
                                ? PanelDesign.accent
                                : (configuration.isPressed
                                    ? ScreenshotToolbarChrome.buttonFillPressed
                                    : ScreenshotToolbarChrome.buttonFill)
                        )
                    if isSelected, ScreenshotToolbarChrome.isTechnical {
                        PanelChromeShape(role: .capsule, corner: 6)
                            .fill(PanelDesign.technicalAccentGradient)
                    }
                    if isSelected, ScreenshotToolbarChrome.isPixel {
                        PanelChromeShape(role: .capsule, corner: 6)
                            .fill(PanelDesign.pixelAccentGradient)
                    }
                }
            )
            .overlay(
                PanelChromeBorder(
                    role: .capsule,
                    color: ScreenshotToolbarChrome.usesStructuredChrome
                        ? ScreenshotToolbarChrome.buttonStroke(isSelected: isSelected)
                        : Color.clear,
                    calibrationColor: PanelDesign.accentSecondary,
                    corner: 6
                )
            )
    }
}

private struct ScreenshotChipSurface: ViewModifier {
    var role: PanelShapeRole = .capsule
    var corner: CGFloat = 6

    @ObservedObject private var themeController = PanelThemeController.shared

    func body(content: Content) -> some View {
        let _ = themeController.revision
        return content
            .background(
                PanelChromeShape(role: role, corner: corner)
                    .fill(ScreenshotToolbarChrome.chipFill)
            )
            .overlay(
                PanelChromeBorder(
                    role: role,
                    color: ScreenshotToolbarChrome.usesStructuredChrome
                        ? ScreenshotToolbarChrome.panelStroke
                        : Color.clear,
                    calibrationColor: PanelDesign.accent,
                    corner: corner
                )
            )
            .clipShape(PanelChromeShape(role: role, corner: corner))
    }
}

private extension View {
    func screenshotChipSurface(
        role: PanelShapeRole = .capsule,
        corner: CGFloat = 6
    ) -> some View {
        modifier(ScreenshotChipSurface(role: role, corner: corner))
    }
}
