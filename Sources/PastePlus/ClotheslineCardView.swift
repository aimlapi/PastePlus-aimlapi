import AppKit
import PastePlusCore
import SwiftUI

// MARK: - 横杆（视口级单根连续悬链）

/// 视口级晾衣杆：从左端帽连续贯穿到右端帽的一整根绳/杆，横向滚动时自身完全静止不重绘。
/// 软硬度 > 0 时按二次悬链方程向下自然垂弧，并在拖起卡片或调整软硬度时平滑回弹。
struct ClotheslineViewportRail: View {
    var sag: CGFloat
    var themeRevision: UInt

    @ObservedObject private var themeController = PanelThemeController.shared

    var body: some View {
        let _ = themeRevision
        let _ = themeController.revision
        let railStyle = PanelDesign.Clothesline.railStyle
        let finialSize = ClotheslineRodFinial.size(for: railStyle)
        let rodCenterY = CGFloat(ClotheslineLayout.rodInset + ClotheslineLayout.rodThickness / 2)

        ZStack(alignment: .top) {
            AnimatableViewportRail(
                sag: sag,
                railStyle: railStyle,
                thickness: PanelDesign.Clothesline.rodVisualThickness,
                topOffset: PanelDesign.Clothesline.rodTopOffset,
                shadowHeight: PanelDesign.Clothesline.rodShadowHeight,
                isDark: PanelDesign.isDark,
                rodColors: PanelDesign.Clothesline.rodColors,
                topHighlight: PanelDesign.Clothesline.rodTopHighlight,
                bottomCrease: PanelDesign.Clothesline.rodBottomCrease,
                rodShadow: PanelDesign.Clothesline.rodShadow,
                accentDetail: PanelDesign.Clothesline.railAccentDetail,
                secondaryDetail: PanelDesign.Clothesline.railSecondaryDetail,
                accent: PanelDesign.accent,
                bgBase: PanelDesign.bgBase,
                bgElevated: PanelDesign.bgElevated,
                bgHover: PanelDesign.bgHover,
                border: PanelDesign.border,
                textPrimary: PanelDesign.textPrimary
            )

            HStack(spacing: 0) {
                ClotheslineRodFinial(isLeading: true)
                    .padding(.leading, 4)
                    .padding(.top, rodCenterY - finialSize.height / 2)
                Spacer(minLength: 0)
                ClotheslineRodFinial(isLeading: false)
                    .padding(.trailing, 4)
                    .padding(.top, rodCenterY - finialSize.height / 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: ClotheslineLayout.railHeight, alignment: .top)
        .allowsHitTesting(false)
    }
}

private struct AnimatableViewportRail: View, Animatable {
    var sag: CGFloat
    let railStyle: ThemeClotheslineRailStyle
    let thickness: CGFloat
    let topOffset: CGFloat
    let shadowHeight: CGFloat
    let isDark: Bool
    let rodColors: [Color]
    let topHighlight: Color
    let bottomCrease: Color
    let rodShadow: Color
    let accentDetail: Color
    let secondaryDetail: Color
    let accent: Color
    let bgBase: Color
    let bgElevated: Color
    let bgHover: Color
    let border: Color
    let textPrimary: Color

    nonisolated var animatableData: CGFloat {
        get { sag }
        set { sag = newValue }
    }

    var body: some View {
        let maxSagBudget = CGFloat(ClotheslineRailSoftness.maxSag) + 6
        let canvasHeight = maxSagBudget + thickness + shadowHeight + 2
        let inset = CGFloat(ClotheslineRailSoftness.anchorInset)

        Canvas { context, size in
            let w = size.width
            guard w > inset * 2 + 2 else { return }
            let startX = inset
            let endX = w - inset

            switch railStyle {
            case .brushedMetal:
                drawBrushedMetal(context: &context, width: w, startX: startX, endX: endX)
            case .glassTube:
                drawGlassTube(context: &context, width: w, startX: startX, endX: endX)
            case .cyberTrack:
                drawCyberTrack(context: &context, width: w, startX: startX, endX: endX)
            case .pixelChain:
                drawPixelChain(context: &context, width: w, startX: startX, endX: endX)
            case .brutalBeam:
                drawBrutalBeam(context: &context, width: w, startX: startX, endX: endX)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: canvasHeight)
        .padding(.top, topOffset)
    }

    private func sagAt(_ x: CGFloat, width: CGFloat) -> CGFloat {
        guard sag > 0.05 else { return 0 }
        return CGFloat(ClotheslineRailSoftness.catenaryOffsetY(
            x: Double(x),
            viewportWidth: Double(width),
            sag: Double(sag)
        ))
    }

    private func curvePath(startX: CGFloat, endX: CGFloat, width: CGFloat, baseY: CGFloat, step: CGFloat = 8) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: startX, y: baseY + sagAt(startX, width: width)))
        var x = startX + step
        while x < endX {
            path.addLine(to: CGPoint(x: x, y: baseY + sagAt(x, width: width)))
            x += step
        }
        path.addLine(to: CGPoint(x: endX, y: baseY + sagAt(endX, width: width)))
        return path
    }

    private func ribbonPath(startX: CGFloat, endX: CGFloat, width: CGFloat, topY: CGFloat, bottomY: CGFloat, step: CGFloat = 8) -> Path {
        var xs: [CGFloat] = [startX]
        var x = startX + step
        while x < endX {
            xs.append(x)
            x += step
        }
        xs.append(endX)

        var path = Path()
        for (index, px) in xs.enumerated() {
            let y = topY + sagAt(px, width: width)
            if index == 0 {
                path.move(to: CGPoint(x: px, y: y))
            } else {
                path.addLine(to: CGPoint(x: px, y: y))
            }
        }
        for px in xs.reversed() {
            let y = bottomY + sagAt(px, width: width)
            path.addLine(to: CGPoint(x: px, y: y))
        }
        path.closeSubpath()
        return path
    }

    private func drawBrushedMetal(context: inout GraphicsContext, width: CGFloat, startX: CGFloat, endX: CGFloat) {
        if shadowHeight > 0 {
            let shadowRibbon = ribbonPath(startX: startX, endX: endX, width: width, topY: thickness, bottomY: thickness + shadowHeight * 0.72)
            context.fill(
                shadowRibbon,
                with: .linearGradient(
                    Gradient(colors: [rodShadow, rodShadow.opacity(0)]),
                    startPoint: CGPoint(x: 0, y: thickness),
                    endPoint: CGPoint(x: 0, y: thickness + shadowHeight + sag)
                )
            )
        }
        let body = ribbonPath(startX: startX, endX: endX, width: width, topY: 0, bottomY: thickness)
        context.fill(
            body,
            with: .linearGradient(
                Gradient(colors: rodColors),
                startPoint: .zero,
                endPoint: CGPoint(x: 0, y: thickness + sag)
            )
        )
        context.stroke(curvePath(startX: startX, endX: endX, width: width, baseY: 0.4), with: .color(topHighlight), lineWidth: 0.6)
        context.stroke(curvePath(startX: startX, endX: endX, width: width, baseY: thickness - 0.4), with: .color(bottomCrease), lineWidth: 0.6)
    }

    private func drawGlassTube(context: inout GraphicsContext, width: CGFloat, startX: CGFloat, endX: CGFloat) {
        if shadowHeight > 0 {
            let shadowRibbon = ribbonPath(startX: startX, endX: endX, width: width, topY: thickness, bottomY: thickness + shadowHeight * 0.65)
            context.fill(shadowRibbon, with: .color(rodShadow.opacity(0.42)))
        }
        let body = ribbonPath(startX: startX, endX: endX, width: width, topY: 0, bottomY: thickness)
        context.fill(
            body,
            with: .linearGradient(
                Gradient(colors: rodColors),
                startPoint: .zero,
                endPoint: CGPoint(x: 0, y: thickness + sag)
            )
        )
        let specularRibbon = ribbonPath(startX: startX, endX: endX, width: width, topY: 0.4, bottomY: 2.0)
        context.fill(specularRibbon, with: .color(accentDetail))
        let chromaRibbon = ribbonPath(startX: startX, endX: endX, width: width, topY: thickness - 2.2, bottomY: thickness - 0.4)
        context.fill(chromaRibbon, with: .color(secondaryDetail))
        context.stroke(curvePath(startX: startX, endX: endX, width: width, baseY: 0.4), with: .color(topHighlight), lineWidth: 0.5)
        context.stroke(curvePath(startX: startX, endX: endX, width: width, baseY: thickness - 0.4), with: .color(bottomCrease), lineWidth: 0.5)
    }

    private func drawCyberTrack(context: inout GraphicsContext, width: CGFloat, startX: CGFloat, endX: CGFloat) {
        if shadowHeight > 0 {
            let shadowRibbon = ribbonPath(startX: startX, endX: endX, width: width, topY: thickness, bottomY: thickness + shadowHeight * 0.6)
            context.fill(shadowRibbon, with: .color(rodShadow.opacity(0.65)))
        }
        let body = ribbonPath(startX: startX, endX: endX, width: width, topY: 0, bottomY: thickness)
        context.fill(
            body,
            with: .linearGradient(
                Gradient(colors: [bgElevated, bgBase]),
                startPoint: .zero,
                endPoint: CGPoint(x: 0, y: thickness + sag)
            )
        )
        let channel = ribbonPath(startX: startX, endX: endX, width: width, topY: 2.5, bottomY: max(3.5, thickness - 2.5))
        context.fill(channel, with: .color(bgBase.opacity(0.92)))
        context.stroke(curvePath(startX: startX, endX: endX, width: width, baseY: 0.5), with: .color(accentDetail), lineWidth: 1)
        context.stroke(curvePath(startX: startX, endX: endX, width: width, baseY: thickness - 0.4), with: .color(border), lineWidth: 0.8)

        let step: CGFloat = 19
        var tickIndex = 0
        var x = startX + 8
        while x < endX - 10 {
            let dy = sagAt(x, width: width)
            context.fill(Path(CGRect(x: x, y: dy + 2.5, width: 1, height: 3)), with: .color(border.opacity(0.85)))
            if tickIndex.isMultiple(of: 2), x + 9 < endX {
                let dashY = sagAt(x + 6, width: width) + thickness / 2 - 0.75
                context.fill(Path(CGRect(x: x + 4, y: dashY, width: 4, height: 1.5)), with: .color(secondaryDetail.opacity(0.9)))
            }
            tickIndex += 1
            x += step
        }
    }

    private func drawPixelChain(context: inout GraphicsContext, width: CGFloat, startX: CGFloat, endX: CGFloat) {
        let period: CGFloat = 10
        var x = startX
        while x < endX {
            let segW = min(period, endX - x)
            let centerX = x + segW / 2
            let quantizedY = (sagAt(centerX, width: width) / 2).rounded() * 2

            if shadowHeight > 0 {
                context.fill(
                    Path(CGRect(x: x, y: quantizedY + thickness, width: segW, height: shadowHeight)),
                    with: .color(rodShadow)
                )
            }
            context.fill(Path(CGRect(x: x, y: quantizedY, width: segW, height: thickness)), with: .color(bgElevated))
            context.fill(Path(CGRect(x: x, y: quantizedY, width: segW, height: 2)), with: .color(accentDetail))
            context.fill(Path(CGRect(x: x, y: quantizedY + thickness - 2, width: segW, height: 2)), with: .color(border))
            if segW >= 8 {
                context.fill(Path(CGRect(x: x, y: quantizedY + 2, width: 8, height: 4)), with: .color(bgHover))
                context.fill(Path(CGRect(x: x + 2, y: quantizedY + 3, width: 4, height: 2)), with: .color(bgBase))
                context.fill(Path(CGRect(x: x + 8, y: quantizedY + 2, width: segW - 8, height: 4)), with: .color(border))
            }
            x += period
        }
    }

    private func drawBrutalBeam(context: inout GraphicsContext, width: CGFloat, startX: CGFloat, endX: CGFloat) {
        let core = ribbonPath(startX: startX, endX: endX, width: width, topY: 1.8, bottomY: thickness - 1.8)
        context.fill(core, with: .color(bgElevated))
        let topFlange = ribbonPath(startX: startX, endX: endX, width: width, topY: 0, bottomY: 2)
        let bottomFlange = ribbonPath(startX: startX, endX: endX, width: width, topY: thickness - 2, bottomY: thickness)
        context.fill(topFlange, with: .color(textPrimary))
        context.fill(bottomFlange, with: .color(textPrimary))

        let ribOpacity = isDark ? 0.34 : 0.25
        let step: CGFloat = 19
        var x = startX + 8
        while x < endX - 6 {
            let dy = sagAt(x + 1, width: width)
            context.fill(
                Path(CGRect(x: x, y: dy + 2, width: 2, height: max(0, thickness - 4))),
                with: .color(textPrimary.opacity(ribOpacity))
            )
            x += step
        }
    }
}

private struct ClotheslineRodFinial: View {
    let isLeading: Bool

    @ObservedObject private var themeController = PanelThemeController.shared

    static func size(for railStyle: ThemeClotheslineRailStyle) -> CGSize {
        switch railStyle {
        case .brushedMetal: CGSize(width: 14, height: 14)
        case .glassTube: CGSize(width: 16, height: 16)
        case .cyberTrack: CGSize(width: 20, height: 14)
        case .pixelChain: CGSize(width: 16, height: 16)
        case .brutalBeam: CGSize(width: 12, height: 18)
        }
    }

    var body: some View {
        let _ = themeController.revision
        let railStyle = PanelDesign.Clothesline.railStyle
        let finialSize = Self.size(for: railStyle)

        switch railStyle {
        case .brushedMetal:
            HStack(spacing: 0) {
                if !isLeading { collarView }
                Circle()
                    .fill(
                        RadialGradient(
                            colors: PanelDesign.Clothesline.finialColors,
                            center: UnitPoint(x: 0.35, y: 0.3),
                            startRadius: 0,
                            endRadius: 9
                        )
                    )
                    .frame(width: finialSize.width, height: finialSize.height)
                    .overlay(Circle().stroke(PanelDesign.Clothesline.finialBorder, lineWidth: 0.7))
                    .shadow(color: PanelDesign.Clothesline.finialShadow, radius: 2, x: 0, y: 1)
                if isLeading { collarView }
            }

        case .glassTube:
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: PanelDesign.Clothesline.finialColors,
                            center: UnitPoint(x: 0.35, y: 0.3),
                            startRadius: 0,
                            endRadius: 10
                        )
                    )
                // 玻璃球顶部月牙高光与内芯微光
                Circle()
                    .fill(PanelDesign.Clothesline.finialCoreColor)
                    .frame(width: 5, height: 5)
                    .offset(x: -2, y: -2)
                Circle()
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(PanelDesign.isDark ? 0.48 : 0.96),
                                PanelDesign.accentSecondary.opacity(0.35)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.2
                    )
            }
            .frame(width: finialSize.width, height: finialSize.height)
            .shadow(color: PanelDesign.Clothesline.finialShadow, radius: 3, x: 0, y: 1.5)

        case .cyberTrack:
            let shape = PanelChromeShape(role: .control, corner: 4)
            ZStack {
                shape
                    .fill(
                        LinearGradient(
                            colors: PanelDesign.Clothesline.finialColors,
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                HStack(spacing: 0) {
                    if isLeading {
                        Rectangle()
                            .fill(PanelDesign.accent)
                            .frame(width: 3)
                        Spacer(minLength: 0)
                        Circle()
                            .fill(PanelDesign.Clothesline.finialCoreColor)
                            .frame(width: 3.5, height: 3.5)
                            .padding(.trailing, 4)
                    } else {
                        Circle()
                            .fill(PanelDesign.Clothesline.finialCoreColor)
                            .frame(width: 3.5, height: 3.5)
                            .padding(.leading, 4)
                        Spacer(minLength: 0)
                        Rectangle()
                            .fill(PanelDesign.accent)
                            .frame(width: 3)
                    }
                }
                .clipShape(shape)
            }
            .frame(width: finialSize.width, height: finialSize.height)
            .overlay(shape.stroke(PanelDesign.Clothesline.finialBorder, lineWidth: 1.1))
            .shadow(color: PanelDesign.Clothesline.finialShadow, radius: 2, x: 0, y: 1)

        case .pixelChain:
            ZStack {
                Rectangle()
                    .fill(PanelDesign.Clothesline.finialColors[0])
                // 2pt 像素斜面高光/阴影
                VStack(spacing: 0) {
                    Rectangle().fill(PanelDesign.borderSubtle).frame(height: 2)
                    Spacer(minLength: 0)
                    Rectangle().fill(PanelDesign.border).frame(height: 2)
                }
                HStack(spacing: 0) {
                    Rectangle().fill(PanelDesign.borderSubtle).frame(width: 2)
                    Spacer(minLength: 0)
                    Rectangle().fill(PanelDesign.border).frame(width: 2)
                }
                Rectangle()
                    .fill(PanelDesign.Clothesline.finialCoreColor)
                    .frame(width: 4, height: 4)
            }
            .frame(width: finialSize.width, height: finialSize.height)
            .overlay(Rectangle().stroke(PanelDesign.Clothesline.finialBorder, lineWidth: 1))
            .shadow(color: PanelDesign.Clothesline.finialShadow, radius: 0, x: 2, y: 2)

        case .brutalBeam:
            Rectangle()
                .fill(PanelDesign.Clothesline.finialColors[0])
                .frame(width: finialSize.width, height: finialSize.height)
                .overlay(Rectangle().stroke(PanelDesign.Clothesline.finialBorder, lineWidth: 2))
        }
    }

    private var collarView: some View {
        Rectangle()
            .fill(PanelDesign.Clothesline.rodBottomCrease)
            .frame(width: 2.5, height: 8)
    }
}

// MARK: - 悬挂件（五套形态各自独立的物理挂法）

/// 按 `(themeRevision, isSelected, displayScale)` 预栅格化悬挂件为共享 Retina `NSImage`。
///
/// 整条晾衣架上数百张卡片仅共享 2 张预烘焙位图（未选中 + 选中，约 120 KB），
/// 彻底避免每张卡片各自创建 SwiftUI `Canvas`（AppKit `_NSGraphicsView` + 离屏阴影纹理）。
@MainActor
enum ClotheslineFastenerImageCache {
    private struct Key: Hashable {
        let themeRevision: UInt
        let isSelected: Bool
        let scaleBucket: Int
    }

    private static var lastThemeRevision: UInt = .max
    private static var images: [Key: NSImage] = [:]

    static let shadowBleed: CGFloat = 4

    static func image(themeRevision: UInt, isSelected: Bool, displayScale: CGFloat) -> NSImage? {
        if lastThemeRevision != themeRevision {
            images.removeAll(keepingCapacity: true)
            lastThemeRevision = themeRevision
        }
        let scale = max(1, min(displayScale, 3))
        let key = Key(
            themeRevision: themeRevision,
            isSelected: isSelected,
            scaleBucket: Int((scale * 10).rounded())
        )
        if let cached = images[key] {
            return cached
        }
        let tokens = PanelDesign.Clothesline.fastenerTokens(isSelected: isSelected)
        let contentWidth = CGFloat(ClotheslineLayout.cardWidth)
        let contentHeight = ClotheslineFastener.canvasHeight
        let renderedView = ClotheslineFastenerCanvas(isSelected: isSelected, tokens: tokens)
            .frame(width: contentWidth, height: contentHeight)
            .shadow(
                color: tokens.shadowColor,
                radius: tokens.shadowRadius,
                x: tokens.shadowOffset.width,
                y: tokens.shadowOffset.height
            )
            .padding(shadowBleed)
        let renderer = ImageRenderer(content: renderedView)
        renderer.scale = scale
        guard let cgImage = renderer.cgImage else { return nil }
        let pointSize = NSSize(
            width: contentWidth + shadowBleed * 2,
            height: contentHeight + shadowBleed * 2
        )
        let image = NSImage(cgImage: cgImage, size: pointSize)
        images[key] = image
        return image
    }

    static func clear() {
        images.removeAll(keepingCapacity: false)
        lastThemeRevision = .max
    }
}

/// 卡片悬挂件：连接横杆与卡片顶部。
///
/// 五套主题形态各自拥有截然不同的物理悬挂方式（绳子打扣 / 顶角双吊线 /
/// 战术快拆吊带 / 8-bit 铁环挂钩 / 工业图钉），渲染结果按主题与选中态缓存为共享位图。
struct ClotheslineFastener: View {
    var isSelected: Bool
    var themeRevision: UInt = 0

    @Environment(\.displayScale) private var displayScale

    /// 悬挂件画布顶端高出横杆中线的距离（canvasY = 10 对应横杆中线 y = 0）。
    static let overhang: CGFloat = 10
    /// 悬挂件画布总高度，覆盖横杆上沿到卡片顶部穿孔/卡扣区域。
    static let canvasHeight: CGFloat = 42

    var body: some View {
        let bleed = ClotheslineFastenerImageCache.shadowBleed
        Group {
            if let image = ClotheslineFastenerImageCache.image(
                themeRevision: themeRevision,
                isSelected: isSelected,
                displayScale: displayScale
            ) {
                Image(nsImage: image)
                    .resizable()
                    .frame(
                        width: CGFloat(ClotheslineLayout.cardWidth) + bleed * 2,
                        height: Self.canvasHeight + bleed * 2
                    )
                    .offset(y: -bleed)
            } else {
                let tokens = PanelDesign.Clothesline.fastenerTokens(isSelected: isSelected)
                ClotheslineFastenerCanvas(isSelected: isSelected, tokens: tokens)
                    .frame(width: CGFloat(ClotheslineLayout.cardWidth), height: Self.canvasHeight)
            }
        }
        .frame(width: CGFloat(ClotheslineLayout.cardWidth), height: Self.canvasHeight, alignment: .top)
        .allowsHitTesting(false)
    }
}

private struct ClotheslineFastenerCanvas: View {
    let isSelected: Bool
    let tokens: PanelDesign.Clothesline.FastenerTokens

    private static let overhang: CGFloat = ClotheslineFastener.overhang

    var body: some View {
        fastenerBody(tokens: tokens)
    }

    @ViewBuilder
    private func fastenerBody(tokens: PanelDesign.Clothesline.FastenerTokens) -> some View {
        switch tokens.style {
        case .knottedCord:
            knottedCordView(tokens: tokens)
        case .dualCables:
            dualCablesView(tokens: tokens)
        case .tacticalLanyard:
            tacticalLanyardView(tokens: tokens)
        case .pixelHook:
            pixelHookView(tokens: tokens)
        case .brutalTack:
            brutalTackView(tokens: tokens)
        }
    }

    /// 标准形态：编织挂绳绕杆打结 + 卡片顶部居中打孔金属眼。
    private func knottedCordView(tokens: PanelDesign.Clothesline.FastenerTokens) -> some View {
        Canvas { context, size in
            let cx = size.width * 0.5
            let rodY: CGFloat = Self.overhang
            let cardTopY = rodY + CGFloat(ClotheslineLayout.rodThickness / 2 + ClotheslineLayout.hangGap) + tokens.hangDropOffset
            let eyeletY = cardTopY + 7.5

            // 1. 卡片顶部的金属鸡眼孔（先画底孔与外环）
            let outerEyelet = Path(ellipseIn: CGRect(x: cx - 5, y: eyeletY - 5, width: 10, height: 10))
            let innerHole = Path(ellipseIn: CGRect(x: cx - 2.6, y: eyeletY - 2.6, width: 5.2, height: 5.2))
            context.fill(outerEyelet, with: .color(tokens.hardwareColor))
            context.stroke(outerEyelet, with: .color(tokens.borderColor), lineWidth: 0.7)
            context.fill(innerHole, with: .color(tokens.cavityColor))
            context.stroke(
                Path(ellipseIn: CGRect(x: cx - 4.2, y: eyeletY - 4.2, width: 8.4, height: 8.4)),
                with: .color(tokens.hardwareAccentColor.opacity(0.65)),
                lineWidth: 0.6
            )

            // 2. 绕到横杆背后上方的双股绳圈阴影
            var backLoop = Path()
            backLoop.move(to: CGPoint(x: cx - 4.2, y: rodY - 1))
            backLoop.addQuadCurve(to: CGPoint(x: cx, y: rodY - 5.2), control: CGPoint(x: cx - 4.2, y: rodY - 5.2))
            backLoop.addQuadCurve(to: CGPoint(x: cx + 4.2, y: rodY - 1), control: CGPoint(x: cx + 4.2, y: rodY - 5.2))
            context.stroke(backLoop, with: .color(tokens.secondaryColor), style: StrokeStyle(lineWidth: 2.8, lineCap: .round))

            // 3. 垂向卡片的编织主绳段（穿过鸡眼孔并轻扣下沿）
            var dropCord = Path()
            dropCord.move(to: CGPoint(x: cx, y: rodY + 5))
            dropCord.addLine(to: CGPoint(x: cx, y: eyeletY + 1.5))
            context.stroke(dropCord, with: .color(tokens.borderColor), style: StrokeStyle(lineWidth: 3.6, lineCap: .round))
            context.stroke(dropCord, with: .color(tokens.primaryColor), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))

            // 垂绳编织斜纹高光
            for dy in stride(from: rodY + 7.5, through: eyeletY - 1.5, by: 3.2) {
                var twist = Path()
                twist.move(to: CGPoint(x: cx - 0.9, y: dy))
                twist.addLine(to: CGPoint(x: cx + 0.9, y: dy + 1.4))
                context.stroke(twist, with: .color(tokens.highlightColor), style: StrokeStyle(lineWidth: 0.9, lineCap: .round))
            }

            // 穿过鸡眼孔的底部绳环扣
            var grommetWrap = Path()
            grommetWrap.move(to: CGPoint(x: cx - 1.2, y: eyeletY + 0.5))
            grommetWrap.addQuadCurve(to: CGPoint(x: cx + 1.2, y: eyeletY + 0.5), control: CGPoint(x: cx, y: eyeletY + 4.6))
            context.stroke(grommetWrap, with: .color(tokens.primaryColor), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))

            // 4. 绕杆正面的双道交叉打扣（双套结质感）
            var wrapLeft = Path()
            wrapLeft.move(to: CGPoint(x: cx - 4.4, y: rodY - 4.0))
            wrapLeft.addCurve(
                to: CGPoint(x: cx + 2.4, y: rodY + 4.6),
                control1: CGPoint(x: cx - 4.2, y: rodY + 0.5),
                control2: CGPoint(x: cx - 1.0, y: rodY + 3.2)
            )
            var wrapRight = Path()
            wrapRight.move(to: CGPoint(x: cx + 4.4, y: rodY - 4.0))
            wrapRight.addCurve(
                to: CGPoint(x: cx - 2.4, y: rodY + 4.6),
                control1: CGPoint(x: cx + 4.2, y: rodY + 0.5),
                control2: CGPoint(x: cx + 1.0, y: rodY + 3.2)
            )
            for wrap in [wrapLeft, wrapRight] {
                context.stroke(wrap, with: .color(tokens.borderColor), style: StrokeStyle(lineWidth: 3.8, lineCap: .round))
                context.stroke(wrap, with: .color(tokens.primaryColor), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                context.stroke(wrap, with: .color(tokens.highlightColor.opacity(0.7)), style: StrokeStyle(lineWidth: 0.8, lineCap: .round))
            }

            // 5. 杆下收紧的横向绳结箍 + 右侧俏皮短绳尾
            var tail = Path()
            tail.move(to: CGPoint(x: cx + 2.5, y: rodY + 6.4))
            tail.addQuadCurve(to: CGPoint(x: cx + 7.2, y: rodY + 10.2), control: CGPoint(x: cx + 6.0, y: rodY + 7.4))
            context.stroke(tail, with: .color(tokens.borderColor), style: StrokeStyle(lineWidth: 2.8, lineCap: .round))
            context.stroke(tail, with: .color(tokens.secondaryColor), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))

            let knotRect = CGRect(x: cx - 5.2, y: rodY + 3.6, width: 10.4, height: 4.8)
            let knotPath = Path(roundedRect: knotRect, cornerRadius: 2.4)
            context.fill(
                knotPath,
                with: .linearGradient(
                    Gradient(colors: [tokens.primaryColor, tokens.secondaryColor]),
                    startPoint: CGPoint(x: cx, y: knotRect.minY),
                    endPoint: CGPoint(x: cx, y: knotRect.maxY)
                )
            )
            context.stroke(knotPath, with: .color(tokens.borderColor), lineWidth: 0.8)

            var knotCrease = Path()
            knotCrease.move(to: CGPoint(x: cx - 3.0, y: knotRect.minY + 1.2))
            knotCrease.addLine(to: CGPoint(x: cx + 3.0, y: knotRect.minY + 1.2))
            context.stroke(knotCrease, with: .color(tokens.highlightColor), style: StrokeStyle(lineWidth: 0.9, lineCap: .round))
        }
    }

    /// 流光玻璃形态：两根极细微光吊线，从玻璃管左右绕环垂下，勾住卡片左上/右上双顶角孔。
    private func dualCablesView(tokens: PanelDesign.Clothesline.FastenerTokens) -> some View {
        Canvas { context, size in
            let rodY: CGFloat = Self.overhang
            let cardTopY = rodY + CGFloat(ClotheslineLayout.rodThickness / 2 + ClotheslineLayout.hangGap) + tokens.hangDropOffset
            let eyeletY = cardTopY + 6.0
            let anchors: [CGFloat] = [28, size.width - 28]

            for x in anchors {
                // 1. 卡片顶角透光金属眼（左上 / 右上）
                let outerRing = Path(ellipseIn: CGRect(x: x - 4.0, y: eyeletY - 4.0, width: 8.0, height: 8.0))
                let innerHole = Path(ellipseIn: CGRect(x: x - 2.0, y: eyeletY - 2.0, width: 4.0, height: 4.0))
                context.fill(outerRing, with: .color(tokens.secondaryColor))
                context.fill(innerHole, with: .color(tokens.cavityColor))
                context.stroke(outerRing, with: .color(tokens.hardwareColor), lineWidth: 1.25)

                // 2. 绕在玻璃管上的极细金属/晶透挂环
                let collarRect = CGRect(x: x - 2.6, y: rodY - 5.0, width: 5.2, height: 10.0)
                let collar = Path(roundedRect: collarRect, cornerRadius: 2.6)
                context.stroke(collar, with: .color(tokens.borderColor), lineWidth: 2.2)
                context.stroke(collar, with: .color(tokens.hardwareColor), lineWidth: 1.4)
                var collarGlint = Path()
                collarGlint.move(to: CGPoint(x: x - 1.5, y: rodY - 4.2))
                collarGlint.addLine(to: CGPoint(x: x + 0.8, y: rodY - 4.2))
                context.stroke(collarGlint, with: .color(tokens.highlightColor), style: StrokeStyle(lineWidth: 0.9, lineCap: .round))

                // 3. 绷直的极细半透明微光吊线
                var wire = Path()
                wire.move(to: CGPoint(x: x, y: rodY + 4.8))
                wire.addLine(to: CGPoint(x: x, y: eyeletY - 2.0))
                context.stroke(wire, with: .color(tokens.primaryColor), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                var wireHighlight = Path()
                wireHighlight.move(to: CGPoint(x: x - 0.5, y: rodY + 5.2))
                wireHighlight.addLine(to: CGPoint(x: x - 0.5, y: eyeletY - 2.5))
                context.stroke(wireHighlight, with: .color(tokens.highlightColor.opacity(0.75)), style: StrokeStyle(lineWidth: 0.6, lineCap: .round))

                // 4. 卡片顶边处的微型止动晶珠 + 穿孔小环
                let bead = Path(ellipseIn: CGRect(x: x - 1.8, y: cardTopY - 2.0, width: 3.6, height: 3.6))
                context.fill(bead, with: .color(tokens.hardwareAccentColor))
                context.stroke(bead, with: .color(tokens.highlightColor), lineWidth: 0.6)

                var hook = Path()
                hook.move(to: CGPoint(x: x, y: eyeletY - 2.2))
                hook.addLine(to: CGPoint(x: x, y: eyeletY + 1.0))
                context.stroke(hook, with: .color(tokens.highlightColor), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
            }
        }
    }

    /// 赛博朋克形态：战术织带绕轨 + 倒角快拆机械卡扣 + 卡片顶部长条工牌孔。
    private func tacticalLanyardView(tokens: PanelDesign.Clothesline.FastenerTokens) -> some View {
        Canvas { context, size in
            let cx = size.width * 0.5
            let rodY: CGFloat = Self.overhang
            let cardTopY = rodY + CGFloat(ClotheslineLayout.rodThickness / 2 + ClotheslineLayout.hangGap) + tokens.hangDropOffset
            let slotY = cardTopY + 6.5

            // 1. 卡片顶部长条工牌冲孔
            let slotRect = CGRect(x: cx - 10, y: slotY - 2.3, width: 20, height: 4.6)
            let slotPath = Path(roundedRect: slotRect, cornerRadius: 2.2)
            context.fill(slotPath, with: .color(tokens.cavityColor))
            context.stroke(slotPath, with: .color(tokens.borderColor), lineWidth: 1.0)

            // 2. 绕过战术导轨的尼龙织带（含两侧霓虹缝线与横纹）
            let strapRect = CGRect(x: cx - 5.5, y: rodY - 5.5, width: 11, height: 11.5)
            let strapPath = Path(roundedRect: strapRect, cornerRadius: 1.5)
            context.fill(
                strapPath,
                with: .linearGradient(
                    Gradient(colors: [tokens.primaryColor, tokens.secondaryColor]),
                    startPoint: CGPoint(x: cx, y: strapRect.minY),
                    endPoint: CGPoint(x: cx, y: strapRect.maxY)
                )
            )
            context.stroke(strapPath, with: .color(tokens.borderColor), lineWidth: 0.9)
            for ribY in stride(from: rodY - 3.0, through: rodY + 3.0, by: 2.5) {
                var rib = Path()
                rib.move(to: CGPoint(x: cx - 3.6, y: ribY))
                rib.addLine(to: CGPoint(x: cx + 3.6, y: ribY))
                context.stroke(rib, with: .color(tokens.highlightColor.opacity(0.45)), lineWidth: 0.8)
            }

            // 3. 卡扣下方的金属旋转挂环，穿过工牌长孔
            let shackleRect = CGRect(x: cx - 2.6, y: rodY + 13.0, width: 5.2, height: slotY - (rodY + 12.0))
            let shackle = Path(roundedRect: shackleRect, cornerRadius: 2.0)
            context.stroke(shackle, with: .color(tokens.borderColor), lineWidth: 2.4)
            context.stroke(shackle, with: .color(tokens.hardwareColor), lineWidth: 1.2)

            // 4. 倒角快拆机械卡扣主体 + 两侧按压释放耳
            let buckleRect = CGRect(x: cx - 7.5, y: rodY + 5.0, width: 15, height: 9.5)
            let cut: CGFloat = 2.2
            var buckle = Path()
            buckle.move(to: CGPoint(x: buckleRect.minX + cut, y: buckleRect.minY))
            buckle.addLine(to: CGPoint(x: buckleRect.maxX - cut, y: buckleRect.minY))
            buckle.addLine(to: CGPoint(x: buckleRect.maxX, y: buckleRect.minY + cut))
            buckle.addLine(to: CGPoint(x: buckleRect.maxX, y: buckleRect.maxY - cut))
            buckle.addLine(to: CGPoint(x: buckleRect.maxX - cut, y: buckleRect.maxY))
            buckle.addLine(to: CGPoint(x: buckleRect.minX + cut, y: buckleRect.maxY))
            buckle.addLine(to: CGPoint(x: buckleRect.minX, y: buckleRect.maxY - cut))
            buckle.addLine(to: CGPoint(x: buckleRect.minX, y: buckleRect.minY + cut))
            buckle.closeSubpath()

            // 左右按压耳
            let leftTab = Path(CGRect(x: buckleRect.minX - 1.8, y: buckleRect.midY - 2.0, width: 2.0, height: 4.0))
            let rightTab = Path(CGRect(x: buckleRect.maxX - 0.2, y: buckleRect.midY - 2.0, width: 2.0, height: 4.0))
            context.fill(leftTab, with: .color(tokens.hardwareAccentColor))
            context.fill(rightTab, with: .color(tokens.hardwareAccentColor))

            context.fill(
                buckle,
                with: .linearGradient(
                    Gradient(colors: [tokens.primaryColor, tokens.secondaryColor]),
                    startPoint: CGPoint(x: cx, y: buckleRect.minY),
                    endPoint: CGPoint(x: cx, y: buckleRect.maxY)
                )
            )
            context.stroke(buckle, with: .color(tokens.borderColor), lineWidth: 1.0)

            // 5. 中央菱形发光锁芯
            let coreCy = buckleRect.midY
            var diamond = Path()
            diamond.move(to: CGPoint(x: cx, y: coreCy - 2.7))
            diamond.addLine(to: CGPoint(x: cx + 2.7, y: coreCy))
            diamond.addLine(to: CGPoint(x: cx, y: coreCy + 2.7))
            diamond.addLine(to: CGPoint(x: cx - 2.7, y: coreCy))
            diamond.closeSubpath()
            if isSelected {
                context.fill(diamond, with: .color(tokens.hardwareColor))
            }
            context.stroke(diamond, with: .color(tokens.hardwareColor), lineWidth: 1.1)
        }
    }

    /// 像素复古形态：严格 2pt 栅格的 8-bit 铁环 + S 钩 + 卡片顶部像素铆孔。
    private func pixelHookView(tokens: PanelDesign.Clothesline.FastenerTokens) -> some View {
        Canvas { context, size in
            let cx = (size.width * 0.5).rounded()
            let border = tokens.borderColor
            let primary = tokens.primaryColor
            let secondary = tokens.secondaryColor
            let hi = tokens.highlightColor
            let cavity = tokens.cavityColor

            func px(_ dx: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: Color) {
                context.fill(Path(CGRect(x: cx + dx, y: y, width: w, height: h)), with: .color(color))
            }

            // 1. 卡片顶部 8-bit 像素铆孔挂耳（cardTop = 24）
            px(-6, 26, 12, 10, border)
            px(-4, 28, 8, 6, secondary)
            px(-4, 28, 8, 2, hi)
            px(-2, 30, 4, 4, cavity)

            // 2. 绕在像素铁链上的 8-bit 上方铁环（rodCenter = 10）
            px(-6, 4, 12, 12, border)
            px(-4, 6, 8, 8, primary)
            px(-4, 6, 8, 2, hi)
            px(-2, 8, 4, 4, cavity)

            // 3. 垂下的 8-bit 阶梯 S 钩 / 竖向铁环连接上环与铆孔
            px(-4, 14, 8, 18, border)
            px(-2, 16, 4, 14, primary)
            px(-2, 16, 2, 10, hi)
            // 钩舌勾进像素孔内
            px(0, 28, 4, 4, border)
            px(0, 30, 2, 2, tokens.hardwareAccentColor)
        }
    }

    /// 粗野主义形态：零阴影粗框工业大帽图钉，直接将卡片顶边钉在工字钢横梁上。
    private func brutalTackView(tokens: PanelDesign.Clothesline.FastenerTokens) -> some View {
        Canvas { context, size in
            let cx = size.width * 0.5
            let rodY: CGFloat = Self.overhang
            let cardTopY = rodY + CGFloat(ClotheslineLayout.rodThickness / 2 + ClotheslineLayout.hangGap) + tokens.hangDropOffset
            let pinholeY = cardTopY + 7.0

            // 1. 卡片顶部的工业加固方片与钉孔标记
            let plateRect = CGRect(x: cx - 8.5, y: cardTopY, width: 17, height: 12)
            let plate = Path(plateRect)
            context.fill(plate, with: .color(tokens.secondaryColor))
            context.stroke(plate, with: .color(tokens.borderColor), lineWidth: 1.5)
            context.fill(
                Path(CGRect(x: cx - 2, y: pinholeY - 2, width: 4, height: 4)),
                with: .color(tokens.cavityColor)
            )

            // 2. 粗钢图钉钉针（从图钉帽底面垂直钉入卡片钉孔）
            context.fill(
                Path(CGRect(x: cx - 1.5, y: rodY + 4.5, width: 3.0, height: pinholeY - (rodY + 4.5))),
                with: .color(tokens.borderColor)
            )

            // 3. 粗野主义大帽工业图钉头（跨骑在工字钢下缘与卡片顶边之间）
            let headCenterY = rodY + 1.5
            let headRect = CGRect(x: cx - 8.0, y: headCenterY - 8.0, width: 16.0, height: 16.0)
            let head = Path(ellipseIn: headRect)
            context.fill(head, with: .color(tokens.primaryColor))
            context.stroke(head, with: .color(tokens.borderColor), lineWidth: 2.0)

            // 内圈凸台与高对比铆心
            let innerRect = CGRect(x: cx - 3.6, y: headCenterY - 3.6, width: 7.2, height: 7.2)
            context.stroke(Path(ellipseIn: innerRect), with: .color(tokens.hardwareColor), lineWidth: 1.5)
            context.fill(
                Path(ellipseIn: CGRect(x: cx - 1.5, y: headCenterY - 1.5, width: 3.0, height: 3.0)),
                with: .color(isSelected ? tokens.hardwareColor : tokens.hardwareAccentColor)
            )
        }
    }
}

// MARK: - 悬挂的卡片

/// 夹在横杆上的一张卡片（含夹子）。只负责外观，状态都由调用方传入。
///
/// 旋转以夹子与横杆的接触点为轴，因此晃动时夹子留在横杆上，卡片绕它摆动。
/// 阴影画在单独的底板形状上，而不是整张卡片上：
/// 对带文字、图片的复杂内容直接加 `.shadow` 会让系统逐帧离屏渲染整张卡片。
struct ClotheslineHangingCard<Content: View>: View {
    var isSelected: Bool
    var isHovering: Bool
    var isPressed: Bool
    var angle: Double
    var fill: Color?
    var edgeColor: Color?
    /// 所属收藏夹的颜色，卡片顶边画成色带。
    var groupColors: [Int]
    /// 收藏夹卡片：后面错开露出两张纸边，像夹着一叠纸。
    var stackTint: Color?
    /// 多选模式下的勾选状态；不在多选模式时为空，不显示勾选圈。
    var checkState: Bool?
    var backdrop: PanelBackdropSnapshot = .inactive
    var viewportSag: CGFloat = 0
    var viewportWidth: CGFloat = 0
    var pressOffset: CGFloat = 0
    var themeRevision: UInt = 0
    var content: Content

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(
        isSelected: Bool = false,
        isHovering: Bool = false,
        isPressed: Bool = false,
        angle: Double = 0,
        fill: Color? = nil,
        edgeColor: Color? = nil,
        groupColors: [Int] = [],
        stackTint: Color? = nil,
        checkState: Bool? = nil,
        backdrop: PanelBackdropSnapshot = .inactive,
        viewportSag: CGFloat = 0,
        viewportWidth: CGFloat = 0,
        pressOffset: CGFloat = 0,
        themeRevision: UInt = 0,
        @ViewBuilder content: () -> Content
    ) {
        self.isSelected = isSelected
        self.isHovering = isHovering
        self.isPressed = isPressed
        self.angle = angle
        self.fill = fill
        self.edgeColor = edgeColor
        self.groupColors = groupColors
        self.stackTint = stackTint
        self.checkState = checkState
        self.backdrop = backdrop
        self.viewportSag = viewportSag
        self.viewportWidth = viewportWidth
        self.pressOffset = pressOffset
        self.themeRevision = themeRevision
        self.content = content()
    }

    /// 以横杆中线为原点的组高度：悬挂间隙（含形态偏移）+ 卡片高度。
    static func groupHeight(hangDropOffset: CGFloat) -> CGFloat {
        CGFloat(ClotheslineLayout.rodThickness / 2 + ClotheslineLayout.hangGap)
            + hangDropOffset
            + CGFloat(ClotheslineLayout.cardHeight)
    }

    var body: some View {
        let _ = themeRevision
        let sag = viewportSag
        let vpWidth = viewportWidth
        let extraPress = pressOffset
        let hangDrop = PanelDesign.Clothesline.hangDropOffset
        let cardTop = CGFloat(ClotheslineLayout.rodThickness / 2 + ClotheslineLayout.hangGap) + hangDrop
        ZStack(alignment: .top) {
            if let stackTint {
                stackSheets(tint: stackTint)
                    .padding(.top, cardTop)
            }
            card
                .padding(.top, cardTop)
            ClotheslineFastener(isSelected: isSelected || checkState == true, themeRevision: themeRevision)
                .offset(y: -ClotheslineFastener.overhang)
        }
        .frame(width: ClotheslineLayout.cardWidth, height: Self.groupHeight(hangDropOffset: hangDrop), alignment: .top)
        .scaleEffect(scale, anchor: .top)
        // 卡片与夹子绑定为同一刚体，绕绳索挂点（.top）一起做入场/惯性钟摆晃动，避免夹口错位。
        .rotationEffect(.degrees(angle), anchor: .top)
        .visualEffect { content, proxy in
            guard sag > 0.05, vpWidth > 1 else {
                return content
                    .rotationEffect(.zero, anchor: .top)
                    .offset(y: extraPress)
            }
            let midX = proxy.frame(in: .named(ClotheslineCoordinateSpace.root)).midX
            let sagY = CGFloat(ClotheslineRailSoftness.catenaryOffsetY(
                x: Double(midX),
                viewportWidth: Double(vpWidth),
                sag: Double(sag)
            ))
            let slopeDeg = ClotheslineRailSoftness.catenarySlopeDegrees(
                x: Double(midX),
                viewportWidth: Double(vpWidth),
                sag: Double(sag)
            ) * ClotheslineRailSoftness.catenaryCardTiltFactor
            return content
                .rotationEffect(.degrees(slopeDeg), anchor: .top)
                .offset(y: sagY + extraPress)
        }
    }

    private var card: some View {
        let corner = PanelDesign.Clothesline.cardCorner
        let shape = PanelChromeShape(role: .card, corner: corner)
        let isHighlighted = isSelected || checkState == true
        let usesCustomBackdrop = fill == nil && backdrop.isActive && !reduceTransparency
        let usesNativeGlass = fill == nil && !usesCustomBackdrop && PanelTheme.usesNativeLiquidGlass && !reduceTransparency
        return VStack(spacing: 0) {
            // 夹子压在卡片顶部，内容从夹子下沿开始。
            // 头部自带 10pt 上边距，这里只补足剩余部分。
            Color.clear.frame(height: ClotheslineLayout.pegClearance - 9)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: ClotheslineLayout.cardWidth, height: ClotheslineLayout.cardHeight)
        .background {
            if usesCustomBackdrop {
                ViewportBackdropSurface(
                    shape: shape,
                    coordinateSpaceName: ClotheslineCoordinateSpace.root,
                    scrimColor: PanelDesign.cardFill,
                    isDark: PanelDesign.isDark,
                    backdrop: backdrop,
                    counterRotation: .degrees(angle),
                    counterScale: scale,
                    catenarySag: viewportSag
                )
            }
        }
        .overlay(alignment: .top) {
            // 色带避开夹子，贴着卡片顶边。
            GroupMembershipStripe(colorIndexes: groupColors)
                .padding(.horizontal, 10)
                .padding(.top, 3)
        }
        .overlay(alignment: .topTrailing) {
            if let checkState {
                MultiSelectCheckmark(isChecked: checkState)
                    .padding(.top, 8)
                    .padding(.trailing, 8)
            }
        }
        .clipShape(shape)
        .overlay(
            PanelChromeBorder(
                role: .card,
                color: usesNativeGlass && !isHighlighted ? borderColor.opacity(0.32) : borderColor,
                calibrationColor: isHighlighted ? PanelDesign.accentSecondary : borderColor,
                lineWidth: borderWidth,
                corner: corner
            )
        )
        .background {
            if usesNativeGlass {
                NativeLiquidGlassBackground(
                    shape: shape,
                    layer: .card,
                    tintBase: isHighlighted ? PanelDesign.selectedFill : nil
                ) {
                    shape.fill(PanelDesign.cardFill)
                }
                .shadow(
                    color: shadowColor,
                    radius: shadowRadius,
                    x: PanelDesign.Clothesline.cardShadowOffset.width,
                    y: PanelDesign.Clothesline.cardShadowOffset.height
                )
            } else {
                shape
                    .fill(fill ?? PanelDesign.cardFill)
                    .shadow(
                        color: shadowColor,
                        radius: shadowRadius,
                        x: PanelDesign.Clothesline.cardShadowOffset.width,
                        y: PanelDesign.Clothesline.cardShadowOffset.height
                    )
            }
        }
    }

    /// 收藏夹卡片后面错开的两张纸。
    private func stackSheets(tint: Color) -> some View {
        let corner = PanelDesign.Clothesline.cardCorner
        let shape = PanelChromeShape(role: .card, corner: corner)
        let sheetFill: Color = PanelTheme.usesNativeLiquidGlass && !reduceTransparency
            ? NativeLiquidGlass.tintColor(for: .card)
            : PanelDesign.cardFill
        return ZStack(alignment: .top) {
            shape
                .fill(sheetFill)
                .overlay(shape.stroke(tint.opacity(0.35), lineWidth: 1))
                .frame(width: ClotheslineLayout.cardWidth - 14, height: ClotheslineLayout.cardHeight)
                .offset(x: 7, y: 8)
                .rotationEffect(.degrees(3), anchor: .top)
            shape
                .fill(sheetFill)
                .overlay(shape.stroke(tint.opacity(0.5), lineWidth: 1))
                .frame(width: ClotheslineLayout.cardWidth - 6, height: ClotheslineLayout.cardHeight)
                .offset(x: -4, y: 4)
                .rotationEffect(.degrees(-2), anchor: .top)
        }
        .shadow(
            color: PanelDesign.isBrutal ? .clear : Color.black.opacity(0.18),
            radius: PanelDesign.isBrutal || PanelDesign.usesHardShadow ? 0 : 4,
            x: PanelDesign.usesHardShadow ? 2 : 0,
            y: PanelDesign.isBrutal ? 0 : 3
        )
    }

    private var scale: CGFloat {
        if isPressed { return 0.985 }
        return isHovering ? 1.04 : 1
    }

    private var borderColor: Color {
        if isSelected || checkState == true { return PanelDesign.accent }
        if let edgeColor { return edgeColor }
        return PanelDesign.hairline
    }

    private var borderWidth: CGFloat {
        isSelected || checkState == true ? PanelDesign.selectionBorderWidth : 1
    }

    /// 只有选中会加重阴影。悬停只做放大与摆正：滚轮滚动时光标下的卡片接连进出悬停，
    /// 每张都跟着加深阴影会在整排卡片下拖出一片大阴影。
    private var isRaised: Bool { isSelected }

    private var shadowRadius: CGFloat {
        PanelDesign.Clothesline.cardShadowRadius(isRaised: isRaised)
    }

    /// 透明背景下卡片直接浮在桌面上，阴影要比标准面板里重一些才托得住轮廓。
    private var shadowColor: Color {
        PanelDesign.Clothesline.cardShadowColor(isRaised: isRaised)
    }
}

// MARK: - 一格（横杆 + 卡片 + 交互层）

/// 一格里需要上层处理的动作。
///
/// 打包成一个值传给每个格子，格子本身不依赖面板视图，
/// 这样滚动列表可以用 `Equatable` 跳过无关刷新。
struct ClotheslineSlotActions {
    /// 单击卡片，带上按下时的修饰键。
    var select: (HistoryPanelItem, NSEvent.ModifierFlags) -> Void
    /// 双击：粘贴，或打开收藏夹网格。
    var activate: (HistoryPanelItem) -> Void
    /// 打开的收藏夹网格气泡的内容和关闭。
    var folderPopover: () -> AnyView
    var closeFolder: () -> Void
    /// 网格气泡弹出的方向：面板贴在底部时向上，贴在顶部时向下。
    var folderArrowEdge: Edge
    var dragBegan: (HistoryPanelItem, UUID) -> Void
    var dragEnded: (HistoryPanelItem, UUID, NSPoint, NSDragOperation, ClotheslineDropPolicy.EndReason) -> Void
    var dragFailed: () -> Void
    var contextMenuItems: (HistoryPanelItem) -> [NSMenuItem]
    /// 靠近列表末尾时请求下一页。
    var loadMore: () -> Void
}

/// 滚动列表里的一格。悬停、按下、入场摆动都是这一格自己的状态，
/// 不会把整排卡片一起拖去重绘。
struct ClotheslineSlotView: View, Equatable {
    let item: HistoryPanelItem
    let isSelected: Bool
    /// 所属收藏夹的颜色。
    let groupColors: [Int]
    /// 多选模式下的勾选状态，不在多选模式时为空。
    let checkState: Bool?
    /// 收藏夹卡片的网格是否打开。
    let isFolderOpen: Bool
    /// 网格气泡是否挂在这张卡片上。
    let isFolderAnchor: Bool
    let isLifted: Bool
    let liftRotation: Double
    let isNearEnd: Bool
    let themeRevision: UInt
    let backdrop: PanelBackdropSnapshot
    let viewportSag: CGFloat
    let viewportWidth: CGFloat
    @ObservedObject var scrollMotion: ClotheslineScrollMotion
    let actions: ClotheslineSlotActions

    @State private var isHovering = false
    @State private var isPressed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        item: HistoryPanelItem,
        isSelected: Bool,
        groupColors: [Int] = [],
        checkState: Bool? = nil,
        isFolderOpen: Bool = false,
        isFolderAnchor: Bool = false,
        isLifted: Bool,
        liftRotation: Double,
        isNearEnd: Bool,
        themeRevision: UInt = 0,
        backdrop: PanelBackdropSnapshot = .inactive,
        viewportSag: CGFloat = 0,
        viewportWidth: CGFloat = 0,
        scrollMotion: ClotheslineScrollMotion,
        actions: ClotheslineSlotActions
    ) {
        self.item = item
        self.isSelected = isSelected
        self.groupColors = groupColors
        self.checkState = checkState
        self.isFolderOpen = isFolderOpen
        self.isFolderAnchor = isFolderAnchor
        self.isLifted = isLifted
        self.liftRotation = liftRotation
        self.isNearEnd = isNearEnd
        self.themeRevision = themeRevision
        self.backdrop = backdrop
        self.viewportSag = viewportSag
        self.viewportWidth = viewportWidth
        self.scrollMotion = scrollMotion
        self.actions = actions
    }

    /// 由卡片标识派生的稳定种子：同一张卡片永远是同一个姿态。
    private var seed: UInt32 {
        let bytes = item.stableUUID.uuid
        var value = UInt32(bytes.0) << 24
        value |= UInt32(bytes.1) << 16
        value |= UInt32(bytes.2) << 8
        value |= UInt32(bytes.3)
        return value
    }

    private var railSoftness: Double {
        PanelDesign.Clothesline.railSoftness
    }

    private var pressOffset: CGFloat {
        isPressed ? CGFloat(railSoftness * 2.5) : 0
    }

    private var restingAngle: Double {
        ClotheslineRailSoftness.restingAngle(seed: seed, softness: railSoftness)
    }

    /// 悬停和选中时卡片摆正，其余时候保持各自的随性角度，并叠加滚动中的倾斜与停下时的惯性摆动。
    private var angle: Double {
        if isLifted { return liftRotation }
        let baseAngle = (isHovering || isSelected) ? restingAngle * 0.15 : restingAngle
        let kickVariance = 0.88 + Double(seed % 7) * 0.04
        return baseAngle + scrollMotion.angle * kickVariance
    }

    var body: some View {
        let _ = themeRevision
        // 一次重绘里只解析一次颜色信息。
        let info = item.colorInfo
        let maxDrop = CGFloat(ClotheslineRailSoftness.maxSag) + 4
        ZStack(alignment: .top) {
            ClotheslineHangingCard(
                isSelected: isSelected,
                isHovering: isHovering,
                isPressed: isPressed,
                angle: angle,
                fill: info?.fill,
                edgeColor: info.map { $0.ink.opacity(0.28) },
                groupColors: groupColors,
                stackTint: item.groupSummary.map { ClipboardGroupColors.color($0.group.colorIndex) },
                checkState: checkState,
                backdrop: backdrop,
                viewportSag: viewportSag,
                viewportWidth: viewportWidth,
                pressOffset: pressOffset,
                themeRevision: themeRevision
            ) {
                HistoryItemCardContent(item: item, colorInfo: info)
                    .environment(\.historyGroupExpanded, isFolderOpen)
            }
            // 组的原点是横杆中线，夹子和卡片绕它摆动，再通过 GPU visualEffect 沿视口悬链下垂。
            .padding(.top, CGFloat(ClotheslineLayout.rodInset + ClotheslineLayout.rodThickness / 2))
            .opacity(isLifted ? 0.35 : 1)

            // 拖拽源高度覆盖悬链下垂区间，内部通过 hitTest 精确对齐视觉卡片矩形。
            let hangDrop = PanelDesign.Clothesline.hangDropOffset
            ClotheslineDragSourceView(
                // 多选模式下卡片只能勾选，不能拖出。
                record: checkState == nil ? item.pasteRecord : nil,
                clickID: item.stableUUID,
                onSelect: { modifiers in actions.select(item, modifiers) },
                onDoubleTap: { actions.activate(item) },
                onDragBegan: { sessionID in actions.dragBegan(item, sessionID) },
                onDragEnded: { sessionID, point, operation, reason in
                    actions.dragEnded(item, sessionID, point, operation, reason)
                },
                contextMenuItems: { actions.contextMenuItems(item) },
                onHoverChange: { hovering in setHovering(hovering) },
                onPressChange: { pressed in setPressed(pressed) },
                onDragFailed: { actions.dragFailed() },
                viewportSag: viewportSag,
                viewportWidth: viewportWidth,
                hangDropOffset: hangDrop
            )
            .frame(width: ClotheslineLayout.cardWidth, height: CGFloat(ClotheslineLayout.cardHeight) + maxDrop)
            // 气泡只挂在需要弹出的那张卡片上：每张卡片都挂 popover 会给每一格多建一套展示宿主。
            .background {
                if isFolderAnchor {
                    Color.clear
                        .popover(isPresented: folderPresented, arrowEdge: actions.folderArrowEdge) {
                            actions.folderPopover()
                        }
                }
            }
            .padding(.top, CGFloat(ClotheslineLayout.cardTop) + hangDrop)
        }
        .frame(width: ClotheslineLayout.cardPitch, height: ClotheslineLayout.railHeight, alignment: .top)
        .animation(reduceMotion ? nil : swingAnimation, value: isSelected)
        .animation(reduceMotion ? nil : PanelDesign.quickAnimation, value: isLifted)
        .onAppear {
            if isNearEnd { actions.loadMore() }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(item.accessibilityLabel)
        .accessibilityHint(item.accessibilityHint)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var folderPresented: Binding<Bool> {
        Binding(
            get: { isFolderAnchor },
            set: { presented in if !presented { actions.closeFolder() } }
        )
    }

    private var swingAnimation: Animation {
        let s = railSoftness
        return .spring(
            response: 0.22 + 0.14 * s,
            dampingFraction: 0.86 - 0.30 * s
        )
    }

    private func setHovering(_ value: Bool) {
        guard isHovering != value else { return }
        if reduceMotion {
            isHovering = value
        } else {
            withAnimation(swingAnimation) { isHovering = value }
        }
    }

    private func setPressed(_ value: Bool) {
        guard isPressed != value else { return }
        if reduceMotion {
            isPressed = value
        } else {
            withAnimation(PanelDesign.pressAnimation) { isPressed = value }
        }
    }

    nonisolated static func == (lhs: ClotheslineSlotView, rhs: ClotheslineSlotView) -> Bool {
        lhs.item == rhs.item
            && lhs.isSelected == rhs.isSelected
            && lhs.groupColors == rhs.groupColors
            && lhs.checkState == rhs.checkState
            && lhs.isFolderOpen == rhs.isFolderOpen
            && lhs.isFolderAnchor == rhs.isFolderAnchor
            && lhs.isLifted == rhs.isLifted
            && lhs.liftRotation == rhs.liftRotation
            && lhs.isNearEnd == rhs.isNearEnd
            && lhs.themeRevision == rhs.themeRevision
            && lhs.backdrop == rhs.backdrop
            && lhs.viewportSag == rhs.viewportSag
            && lhs.viewportWidth == rhs.viewportWidth
    }
}

/// 隔离滚动倾斜与停下回摆状态，避免每帧倾斜更新触发 `ClotheslineRailView` 全列表重算。
@MainActor
final class ClotheslineScrollMotion: ObservableObject {
    @Published var angle: Double = 0
}

/// 最近一次由鼠标点击发起的选中。
@MainActor
final class ClotheslinePointerSelection {
    var itemID: HistoryPanelItemID?
}

// MARK: - 空状态

/// 没有记录时挂在横杆上的一张空白提示卡。
struct ClotheslineEmptyCard: View {
    var symbol: String
    var title: String
    var detail: String
    var backdrop: PanelBackdropSnapshot = .inactive
    var viewportSag: CGFloat = 0
    var viewportWidth: CGFloat = 0

    @ObservedObject private var themeController = PanelThemeController.shared

    var body: some View {
        let _ = themeController.revision
        ClotheslineHangingCard(
            angle: -1.2,
            backdrop: backdrop,
            viewportSag: viewportSag,
            viewportWidth: viewportWidth,
            themeRevision: themeController.revision
        ) {
            VStack(spacing: 8) {
                Image(appSymbol: symbol)
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(PanelDesign.textMuted)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(PanelDesign.textPrimary)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(PanelDesign.textMuted)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - 滚动列表

/// 晾衣架的滚动列表：横杆 + 一排卡片。
///
/// 单独成视图并实现 `Equatable`：面板根视图会因为搜索框输入、检查器表单、
/// 拖拽状态等与列表无关的状态变化而重算，列表只在记录、选中、拖起、
/// 入场标记这几项真正变化时才重算。比较时有意忽略 `actions`，
/// 动作里捕获的都是引用类型或状态存储，旧闭包依然有效。
struct ClotheslineRailView: View, Equatable {
    let items: [HistoryPanelItem]
    let selectedItemID: HistoryPanelItemID?
    /// 每条记录的收藏夹颜色。
    let groupColors: [UUID: [Int]]
    /// 多选模式下勾选的记录；不在多选模式时为空。
    let checkedRecordIDs: Set<UUID>?
    /// 网格打开的收藏夹，和气泡挂在哪张卡片上。
    let openFolderID: UUID?
    let folderAnchorID: HistoryPanelItemID?
    let liftedItemID: HistoryPanelItemID?
    let liftedRotation: Double
    /// 结果换代序号，变化时列表回到起点。
    let resultsRevision: Int
    let emptySymbol: String
    let emptyTitle: String
    let emptyDetail: String
    var themeRevision: UInt = 0
    var backdrop: PanelBackdropSnapshot = .inactive
    let actions: ClotheslineSlotActions

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.panelBackdropViewportSize) private var viewportSize
    /// 鼠标点中的卡片。用引用盒子而不是普通状态，记录它不会触发重绘。
    @State private var pointerSelection = ClotheslinePointerSelection()
    @StateObject private var scrollMotion = ClotheslineScrollMotion()
    @State private var scrollSwingTask: Task<Void, Never>?

    nonisolated static func == (lhs: ClotheslineRailView, rhs: ClotheslineRailView) -> Bool {
        lhs.selectedItemID == rhs.selectedItemID
            && lhs.groupColors == rhs.groupColors
            && lhs.checkedRecordIDs == rhs.checkedRecordIDs
            && lhs.openFolderID == rhs.openFolderID
            && lhs.folderAnchorID == rhs.folderAnchorID
            && lhs.liftedItemID == rhs.liftedItemID
            && lhs.liftedRotation == rhs.liftedRotation
            && lhs.resultsRevision == rhs.resultsRevision
            && lhs.emptySymbol == rhs.emptySymbol
            && lhs.emptyTitle == rhs.emptyTitle
            && lhs.emptyDetail == rhs.emptyDetail
            && lhs.themeRevision == rhs.themeRevision
            && lhs.backdrop == rhs.backdrop
            && lhs.items == rhs.items
    }

    private var effectiveViewportWidth: CGFloat {
        if viewportSize.width > 1 { return viewportSize.width }
        return NSScreen.main?.frame.width ?? 1440
    }

    private var activeViewportSag: CGFloat {
        let _ = themeRevision
        return CGFloat(ClotheslineRailSoftness.viewportSag(
            softness: PanelDesign.Clothesline.railSoftness,
            isAnyCardLifted: liftedItemID != nil
        ))
    }

    var body: some View {
        let sag = activeViewportSag
        let vpWidth = effectiveViewportWidth
        ZStack(alignment: .top) {
            ClotheslineViewportRail(sag: sag, themeRevision: themeRevision)
                .animation(
                    reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.62),
                    value: sag
                )

            if items.isEmpty {
                emptyRail(sag: sag, viewportWidth: vpWidth)
            } else {
                scrollingRail(sag: sag, viewportWidth: vpWidth)
            }
        }
        .frame(height: ClotheslineLayout.railHeight, alignment: .top)
    }

    private func emptyRail(sag: CGFloat, viewportWidth: CGFloat) -> some View {
        ZStack(alignment: .top) {
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            ClotheslineEmptyCard(
                symbol: emptySymbol,
                title: emptyTitle,
                detail: emptyDetail,
                backdrop: backdrop,
                viewportSag: sag,
                viewportWidth: viewportWidth
            )
            .padding(.top, CGFloat(ClotheslineLayout.rodInset + ClotheslineLayout.rodThickness / 2))
        }
        .frame(height: ClotheslineLayout.railHeight, alignment: .top)
    }

    /// 在选中动作外记下这是鼠标点击，选中变化时据此跳过滚动。
    private var pointerTrackingActions: ClotheslineSlotActions {
        var tracked = actions
        let pointerSelection = pointerSelection
        let select = actions.select
        tracked.select = { item, modifiers in
            pointerSelection.itemID = item.id
            select(item, modifiers)
        }
        return tracked
    }

    private func checkState(for item: HistoryPanelItem) -> Bool? {
        guard let checkedRecordIDs, let record = item.record else { return nil }
        return checkedRecordIDs.contains(record.id)
    }

    private func scrollingRail(sag: CGFloat, viewportWidth: CGFloat) -> some View {
        // 只有末尾几张卡片出现时才请求下一页，避免每张卡片出现都去问一次。
        let tail = Set(items.suffix(8).map(\.id))
        let slotActions = pointerTrackingActions
        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 0) {
                    Color.clear
                        .frame(width: ClotheslineLayout.leadingPadding, height: ClotheslineLayout.railHeight)
                    ForEach(items) { item in
                        ClotheslineSlotView(
                            item: item,
                            isSelected: selectedItemID == item.id,
                            groupColors: item.record.flatMap { groupColors[$0.id] } ?? [],
                            checkState: checkState(for: item),
                            isFolderOpen: openFolderID != nil && item.groupSummary?.id == openFolderID,
                            isFolderAnchor: openFolderID != nil && folderAnchorID == item.id,
                            isLifted: liftedItemID == item.id,
                            liftRotation: liftedRotation,
                            isNearEnd: tail.contains(item.id),
                            themeRevision: themeRevision,
                            backdrop: backdrop,
                            viewportSag: sag,
                            viewportWidth: viewportWidth,
                            scrollMotion: scrollMotion,
                            actions: slotActions
                        )
                        .equatable()
                        .id(item.id)
                    }
                    Color.clear
                        .frame(width: ClotheslineLayout.trailingPadding, height: ClotheslineLayout.railHeight)
                }
                .background(
                    ClotheslineScrollInertiaObserver(
                        onScrollStart: handleScrollStart,
                        onScrollVelocity: handleScrollVelocity,
                        onScrollStop: handleScrollStop
                    )
                    .allowsHitTesting(false)
                )
                .frame(height: ClotheslineLayout.railHeight, alignment: .top)
            }
            .frame(height: ClotheslineLayout.railHeight)
            .onDisappear {
                scrollSwingTask?.cancel()
                scrollSwingTask = nil
                scrollMotion.angle = 0
            }
            .onChange(of: liftedItemID) {
                guard liftedItemID != nil else { return }
                scrollSwingTask?.cancel()
                scrollSwingTask = nil
                if scrollMotion.angle != 0 {
                    scrollMotion.angle = 0
                }
            }
            .onChange(of: resultsRevision) {
                // 新结果从头开始看；首项没变时选中不会变化，也要回到起点。
                guard let first = items.first?.id else { return }
                withAnimation(reduceMotion ? nil : PanelDesign.panelAnimation) {
                    proxy.scrollTo(first, anchor: .center)
                }
            }
            .onChange(of: selectedItemID) {
                let pointerSelectedID = pointerSelection.itemID
                pointerSelection.itemID = nil
                guard let selectedItemID else { return }
                // 鼠标点中的卡片本来就在眼前，不滚动；否则双击粘贴时
                // 第一下单击会先把卡片滚到中间，面板再收起。
                guard selectedItemID != pointerSelectedID else { return }
                // 键盘导航时把选中的卡片滚到可见区，
                // 否则工具条上的操作会作用在看不见的记录上。
                if reduceMotion {
                    proxy.scrollTo(selectedItemID, anchor: .center)
                } else {
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo(selectedItemID, anchor: .center)
                    }
                }
            }
        }
    }

    private func handleScrollStart() {
        scrollSwingTask?.cancel()
        scrollSwingTask = nil
        if reduceMotion && scrollMotion.angle != 0 {
            scrollMotion.angle = 0
        }
    }

    private func handleScrollVelocity(_ velocity: Double) {
        guard !reduceMotion, !items.isEmpty, liftedItemID == nil else {
            if scrollMotion.angle != 0 {
                scrollMotion.angle = 0
            }
            return
        }
        scrollSwingTask?.cancel()
        scrollSwingTask = nil
        let target = ClotheslineRailSoftness.scrollTiltDegrees(
            velocity: velocity,
            softness: PanelDesign.Clothesline.railSoftness
        )
        guard abs(target - scrollMotion.angle) >= 0.2 || (target == 0 && scrollMotion.angle != 0) else {
            return
        }
        withAnimation(.easeOut(duration: 0.14)) {
            scrollMotion.angle = target
        }
    }

    private func handleScrollStop(peakVelocity: Double, totalTravel: Double) {
        scrollSwingTask?.cancel()
        scrollSwingTask = nil
        guard !reduceMotion, !items.isEmpty, liftedItemID == nil else {
            if scrollMotion.angle != 0 {
                scrollMotion.angle = 0
            }
            return
        }
        let softness = PanelDesign.Clothesline.railSoftness
        let kick = ClotheslineRailSoftness.scrollStopKickDegrees(
            peakVelocity: peakVelocity,
            totalTravel: totalTravel,
            softness: softness
        )
        let settleSpring = Animation.spring(
            response: 0.36 + 0.10 * softness,
            dampingFraction: 0.50 - 0.10 * softness
        )
        if abs(kick) >= 0.35 {
            withAnimation(.easeOut(duration: 0.06)) {
                scrollMotion.angle = kick
            }
            scrollSwingTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(60))
                guard !Task.isCancelled else { return }
                withAnimation(settleSpring) {
                    scrollMotion.angle = 0
                }
            }
        } else if scrollMotion.angle != 0 {
            withAnimation(settleSpring) {
                scrollMotion.angle = 0
            }
        }
    }
}

/// 监听所在 `NSScrollView` 的横向滚动与停止事件：
/// 滚动期间按节流实时输出平滑速度以驱动持续微倾；
/// 停止瞬间回调一次 `onScrollStop`，驱动所有可见卡片完成物理惯性钟摆。
private struct ClotheslineScrollInertiaObserver: NSViewRepresentable {
    var onScrollStart: () -> Void
    var onScrollVelocity: (Double) -> Void
    var onScrollStop: (Double, Double) -> Void

    func makeNSView(context: Context) -> ScrollInertiaMonitorView {
        let view = ScrollInertiaMonitorView()
        view.onScrollStart = onScrollStart
        view.onScrollVelocity = onScrollVelocity
        view.onScrollStop = onScrollStop
        return view
    }

    func updateNSView(_ nsView: ScrollInertiaMonitorView, context: Context) {
        nsView.onScrollStart = onScrollStart
        nsView.onScrollVelocity = onScrollVelocity
        nsView.onScrollStop = onScrollStop
    }
}

private final class ScrollInertiaMonitorView: NSView {
    var onScrollStart: () -> Void = {}
    var onScrollVelocity: (Double) -> Void = { _ in }
    var onScrollStop: (Double, Double) -> Void = { _, _ in }

    private nonisolated(unsafe) var boundsObserver: NSObjectProtocol?
    private nonisolated(unsafe) var startObserver: NSObjectProtocol?
    private nonisolated(unsafe) var endObserver: NSObjectProtocol?
    private nonisolated(unsafe) var debounceWorkItem: DispatchWorkItem?

    private var hasBaselineOrigin = false
    private var lastOriginX: CGFloat = 0
    private var lastEventTime: CFTimeInterval = 0
    private var gestureTravel: Double = 0
    private var peakVelocity: Double = 0
    private var smoothedVelocity: Double = 0
    private var lastTiltEmitTime: CFTimeInterval = 0
    private var hasActiveGesture = false
    private var isInLiveScroll = false

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        detachObservers()
        hasBaselineOrigin = false
        hasActiveGesture = false
        isInLiveScroll = false
        smoothedVelocity = 0
        lastTiltEmitTime = 0
        guard window != nil, let scrollView = findEnclosingScrollView() else { return }
        let clipView = scrollView.contentView
        clipView.postsBoundsChangedNotifications = true
        lastOriginX = clipView.bounds.origin.x
        lastEventTime = CACurrentMediaTime()
        hasBaselineOrigin = true

        boundsObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: clipView,
            queue: .main
        ) { [weak self, weak clipView] _ in
            MainActor.assumeIsolated {
                guard let self, let clipView else { return }
                self.handleBoundsChanged(clipView: clipView)
            }
        }
        startObserver = NotificationCenter.default.addObserver(
            forName: NSScrollView.willStartLiveScrollNotification,
            object: scrollView,
            queue: .main
        ) { [weak self, weak clipView] _ in
            MainActor.assumeIsolated {
                guard let self, let clipView else { return }
                self.handleLiveScrollStart(clipView: clipView)
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: NSScrollView.didEndLiveScrollNotification,
            object: scrollView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleLiveScrollEnd()
            }
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            detachObservers()
        }
    }

    deinit {
        debounceWorkItem?.cancel()
        if let boundsObserver { NotificationCenter.default.removeObserver(boundsObserver) }
        if let startObserver { NotificationCenter.default.removeObserver(startObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    }

    private func findEnclosingScrollView() -> NSScrollView? {
        if let scrollView = enclosingScrollView { return scrollView }
        var ancestor = superview
        while let current = ancestor {
            if let scrollView = current as? NSScrollView { return scrollView }
            ancestor = current.superview
        }
        return nil
    }

    private func detachObservers() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        if let boundsObserver {
            NotificationCenter.default.removeObserver(boundsObserver)
            self.boundsObserver = nil
        }
        if let startObserver {
            NotificationCenter.default.removeObserver(startObserver)
            self.startObserver = nil
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
    }

    private func handleLiveScrollStart(clipView: NSClipView) {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        isInLiveScroll = true
        hasActiveGesture = true
        lastOriginX = clipView.bounds.origin.x
        lastEventTime = CACurrentMediaTime()
        gestureTravel = 0
        peakVelocity = 0
        smoothedVelocity = 0
        lastTiltEmitTime = 0
        onScrollStart()
    }

    private func handleBoundsChanged(clipView: NSClipView) {
        let originX = clipView.bounds.origin.x
        let now = CACurrentMediaTime()
        guard hasBaselineOrigin else {
            lastOriginX = originX
            lastEventTime = now
            hasBaselineOrigin = true
            return
        }
        let dx = Double(originX - lastOriginX)
        guard abs(dx) >= 0.25 else { return }

        if !hasActiveGesture {
            hasActiveGesture = true
            gestureTravel = 0
            peakVelocity = 0
            smoothedVelocity = 0
            lastTiltEmitTime = 0
            lastEventTime = now - 0.016
            onScrollStart()
        }

        let dt = min(max(now - lastEventTime, 0.008), 0.12)
        let instantVelocity = dx / dt
        let flippedDirection = smoothedVelocity != 0 && (instantVelocity * smoothedVelocity < 0)
        if flippedDirection {
            smoothedVelocity = instantVelocity
        } else {
            let alpha = 1.0 - exp(-dt / 0.045)
            smoothedVelocity += (instantVelocity - smoothedVelocity) * alpha
        }
        if flippedDirection || (now - lastTiltEmitTime) >= 0.032 {
            lastTiltEmitTime = now
            onScrollVelocity(smoothedVelocity)
        }
        if peakVelocity != 0 && (instantVelocity * peakVelocity < 0) {
            peakVelocity = instantVelocity
            gestureTravel = dx
        } else {
            let decayedPeak = peakVelocity * exp(-dt * 1.4)
            peakVelocity = abs(instantVelocity) > abs(decayedPeak) ? instantVelocity : decayedPeak
            gestureTravel += dx
        }
        lastOriginX = originX
        lastEventTime = now

        if !isInLiveScroll {
            debounceWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    self?.fireStopIfNeeded()
                }
            }
            debounceWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.075, execute: work)
        }
    }

    private func handleLiveScrollEnd() {
        isInLiveScroll = false
        fireStopIfNeeded()
    }

    private func fireStopIfNeeded() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        guard hasActiveGesture else { return }
        hasActiveGesture = false
        let velocity = peakVelocity
        let travel = gestureTravel
        peakVelocity = 0
        gestureTravel = 0
        smoothedVelocity = 0
        lastTiltEmitTime = 0
        onScrollStop(velocity, travel)
    }
}

/// 多选模式下卡片右上角的勾选圈。
struct MultiSelectCheckmark: View {
    var isChecked: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(isChecked ? PanelDesign.accent : PanelDesign.bgElevated.opacity(0.92))
            Circle()
                .strokeBorder(isChecked ? PanelDesign.accent : PanelDesign.textDim, lineWidth: 1.5)
            if isChecked {
                Image(appSymbol: "checkmark", pointSize: 10)
                    .foregroundStyle(Color.white)
            }
        }
        .frame(width: 20, height: 20)
        .shadow(color: Color.black.opacity(0.18), radius: 2, x: 0, y: 1)
        .accessibilityHidden(true)
    }
}
