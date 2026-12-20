import Foundation

/// Output styling + annotation tool prefs for screenshot sessions.
/// Lengths for export are in **screen points** and scaled to pixels at export time.
public struct ScreenshotStyle: Equatable, Sendable, Codable {
    /// Corner radius in screen points (scaled by capture pixel density on export).
    public var cornerRadius: Double
    public var shadowEnabled: Bool
    /// 旧版固定的阴影模糊半径，仅为兼容已保存的设置而保留；
    /// 实际阴影跟随「间距」，见 `ScreenshotExportLayout.shadowBlurPoints(style:)`。
    public var shadowBlur: Double
    /// Transparent margin around the crop (screen points). Always applied; gives room for shadows.
    public var contentPadding: Double
    /// Last used shape stroke width, normalized to `strokeReferenceSide` (not the selection):
    /// a new stroke is `strokeWidthNormalized × strokeReferenceSide` screen points wide,
    /// whatever the selection size. See `annotationLineWidth(strokeWidth:selectionShortSide:)`.
    public var strokeWidthNormalized: Double
    /// Last used text annotation font size (normalized to selection short side).
    public var textFontNormalized: Double
    /// Mosaic block edge length in screen points.
    public var mosaicBlockSize: Double
    /// 新建文字是否使用编号，默认关闭。
    public var numberedTextEnabled: Bool
    /// 删除带编号的文字后是否重排，默认开启。
    public var renumberNumberedTextOnDelete: Bool
    /// 新建箭头是否带弧度。
    public var arrowCurved: Bool
    /// 直线与画笔的线型。
    public var lineStyle: ScreenshotLineStyle
    /// 矩形标注的圆角半径（屏幕点），不随选区大小变化。
    public var rectangleCornerRadius: Double
    /// 上次手动选择的标注工具；开启 `rememberLastAnnotationTool` 时下次进入标注沿用。
    public var lastAnnotationTool: ScreenshotAnnotationKind
    /// 进入标注时是否沿用上次的工具；关闭时用 `defaultAnnotationTool`。旧设置里没有这项，按开启处理。
    public var rememberLastAnnotationTool: Bool
    /// 不记住上次工具时，进入标注默认选中的工具。
    public var defaultAnnotationTool: ScreenshotAnnotationKind
    /// 按屏幕分别记住的粗细与字号；键来自 `ScreenshotDisplayProfile.key`。
    /// 未记录过的屏幕回退到上面的全局值（最近一次使用的值）。
    public var toolSizesByDisplay: [String: ScreenshotToolSizes]
    /// 上次使用的标注颜色，下次截图时沿用。
    public var annotationColor: ScreenshotAnnotationColor
    /// 最近一次在色盘里选的颜色：作为色板最后一格一直保留（只记一个）。
    public var customAnnotationColor: ScreenshotAnnotationColor?
    /// 截图选区时鼠标停留多久后吸附到界面元素（毫秒）。
    public var elementSnapDelayMilliseconds: Int
    /// 完成选区后的默认动作：进入标注（默认）或直接复制/贴图/保存/OCR。
    public var postSelectionAction: ScreenshotPostSelectionAction
    /// 荧光笔绘制模式：手绘（默认）或矩形高亮框。
    public var highlighterStyle: ScreenshotHighlighterStyle
    /// 荧光笔不透明度（0.2…0.7，默认 0.38）。
    public var highlighterOpacity: Double
    /// 橡皮擦模式：整条擦除（默认）或还原涂抹遮罩。
    public var eraserMode: ScreenshotEraserMode
    /// HDR/EDR 显示器截图时启用色调映射校准，关闭时保留原始色彩缓冲。
    public var hdrToneMappingEnabled: Bool
    /// 自动吸附到下方被遮挡窗口或其元素时，透视预览并截取该窗口无遮挡的实际画面，默认关闭。
    public var captureOccludedWindows: Bool
    /// 截图外框背景样式预设（默认无背景，不改变现有直出导出样式）。
    public var backdropPreset: ScreenshotBackdropPreset
    /// 截图模拟窗口顶栏样式（默认无顶栏）。
    public var windowChrome: ScreenshotWindowChrome
    /// 截图卡片细描边（1pt 半透明高光/描边，默认关闭）。
    public var cardBorderEnabled: Bool
    /// 开启背景框时的外框输出比例（默认自适应，不裁切截图内容）。
    public var backdropAspectRatio: ScreenshotBackdropAspectRatio

    public static let `default` = ScreenshotStyle()

    /// 约 1–20 个屏幕点（乘以 `strokeReferenceSide`）。
    public static let strokeWidthRange: ClosedRange<Double> = 0.0025...0.05
    public static let textFontRange: ClosedRange<Double> = 0.022...0.09
    public static let mosaicBlockSizeRange: ClosedRange<Double> = 6...36
    public static let defaultStrokeWidthNormalized: Double = 0.012
    public static let defaultTextFontNormalized: Double = 0.032
    /// 粗细的参考边长（屏幕点）。粗细按它换算成固定的屏幕点数，
    /// 不随选区大小变化：大屏上框选大区域时，最细的线也不会被放大。
    public static let strokeReferenceSide: Double = 400
    public static let defaultElementSnapDelayMilliseconds: Int = 0
    public static let elementSnapDelayRange: ClosedRange<Int> = 0...1000
    public static let elementSnapDelayStep: Int = 20
    public static let defaultHighlighterOpacity: Double = 0.38
    public static let highlighterOpacityRange: ClosedRange<Double> = 0.2...0.7

    public static func clampedHighlighterOpacity(_ value: Double) -> Double {
        guard value.isFinite else { return defaultHighlighterOpacity }
        return min(max(value, highlighterOpacityRange.lowerBound), highlighterOpacityRange.upperBound)
    }

    public static func clampedElementSnapDelayMilliseconds(_ value: Int) -> Int {
        min(max(value, elementSnapDelayRange.lowerBound), elementSnapDelayRange.upperBound)
    }

    /// 新标注的线宽（相对选区短边归一化，标注里保存的格式）。
    public static func annotationLineWidth(strokeWidth: Double, selectionShortSide: Double) -> Double {
        strokeWidth * strokeReferenceSide / max(selectionShortSide, 1)
    }
    public static let defaultMosaicBlockSize: Double = 14
    public static let rectangleCornerRadiusRange: ClosedRange<Double> = 0...40

    /// 新矩形的圆角（相对选区短边归一化，标注里保存的格式）。
    public static func annotationCornerRadius(radius: Double, selectionShortSide: Double) -> Double {
        radius / max(selectionShortSide, 1)
    }

    private enum CodingKeys: String, CodingKey {
        case cornerRadius
        case shadowEnabled
        case shadowBlur
        case contentPadding
        case strokeWidthNormalized
        case textFontNormalized
        case mosaicBlockSize
        case numberedTextEnabled
        case renumberNumberedTextOnDelete
        case arrowCurved
        case lineStyle
        case rectangleCornerRadius
        case lastAnnotationTool
        case rememberLastAnnotationTool
        case defaultAnnotationTool
        case toolSizesByDisplay
        case annotationColor
        case customAnnotationColor
        case elementSnapDelayMilliseconds
        case postSelectionAction
        case highlighterStyle
        case highlighterOpacity
        case eraserMode
        case hdrToneMappingEnabled
        case captureOccludedWindows
        case backdropPreset
        case windowChrome
        case cardBorderEnabled
        case backdropAspectRatio
        /// Legacy key — migrated into `contentPadding` when present.
        case shadowPadding
    }

    public init(
        cornerRadius: Double = 0,
        shadowEnabled: Bool = false,
        shadowBlur: Double = 18,
        contentPadding: Double = 24,
        strokeWidthNormalized: Double = ScreenshotStyle.defaultStrokeWidthNormalized,
        textFontNormalized: Double = ScreenshotStyle.defaultTextFontNormalized,
        mosaicBlockSize: Double = ScreenshotStyle.defaultMosaicBlockSize,
        numberedTextEnabled: Bool = false,
        renumberNumberedTextOnDelete: Bool = true,
        arrowCurved: Bool = false,
        lineStyle: ScreenshotLineStyle = .solid,
        rectangleCornerRadius: Double = 0,
        lastAnnotationTool: ScreenshotAnnotationKind = .rectangle,
        rememberLastAnnotationTool: Bool = true,
        defaultAnnotationTool: ScreenshotAnnotationKind = .rectangle,
        toolSizesByDisplay: [String: ScreenshotToolSizes] = [:],
        annotationColor: ScreenshotAnnotationColor = .default,
        customAnnotationColor: ScreenshotAnnotationColor? = nil,
        elementSnapDelayMilliseconds: Int = ScreenshotStyle.defaultElementSnapDelayMilliseconds,
        postSelectionAction: ScreenshotPostSelectionAction = .annotate,
        highlighterStyle: ScreenshotHighlighterStyle = .freehand,
        highlighterOpacity: Double = ScreenshotStyle.defaultHighlighterOpacity,
        eraserMode: ScreenshotEraserMode = .vector,
        hdrToneMappingEnabled: Bool = true,
        captureOccludedWindows: Bool = false,
        backdropPreset: ScreenshotBackdropPreset = .none,
        windowChrome: ScreenshotWindowChrome = .none,
        cardBorderEnabled: Bool = false,
        backdropAspectRatio: ScreenshotBackdropAspectRatio = .adaptive
    ) {
        self.cornerRadius = cornerRadius.isFinite ? min(max(cornerRadius, 0), 200) : 0
        self.shadowEnabled = shadowEnabled
        self.shadowBlur = shadowBlur.isFinite ? min(max(shadowBlur, 0), 60) : 18
        self.contentPadding = contentPadding.isFinite ? min(max(contentPadding, 0), 120) : 24
        self.strokeWidthNormalized = strokeWidthNormalized.isFinite
            ? min(
                max(strokeWidthNormalized, Self.strokeWidthRange.lowerBound),
                Self.strokeWidthRange.upperBound
            )
            : Self.defaultStrokeWidthNormalized
        self.textFontNormalized = textFontNormalized.isFinite
            ? min(
                max(textFontNormalized, Self.textFontRange.lowerBound),
                Self.textFontRange.upperBound
            )
            : Self.defaultTextFontNormalized
        self.mosaicBlockSize = mosaicBlockSize.isFinite
            ? min(
                max(mosaicBlockSize, Self.mosaicBlockSizeRange.lowerBound),
                Self.mosaicBlockSizeRange.upperBound
            )
            : Self.defaultMosaicBlockSize
        self.numberedTextEnabled = numberedTextEnabled
        self.renumberNumberedTextOnDelete = renumberNumberedTextOnDelete
        self.arrowCurved = arrowCurved
        self.lineStyle = lineStyle
        self.rectangleCornerRadius = rectangleCornerRadius.isFinite
            ? min(
                max(rectangleCornerRadius, Self.rectangleCornerRadiusRange.lowerBound),
                Self.rectangleCornerRadiusRange.upperBound
            )
            : 0
        self.lastAnnotationTool = lastAnnotationTool
        self.rememberLastAnnotationTool = rememberLastAnnotationTool
        self.defaultAnnotationTool = defaultAnnotationTool
        self.toolSizesByDisplay = toolSizesByDisplay
        self.annotationColor = annotationColor
        self.customAnnotationColor = customAnnotationColor
        self.elementSnapDelayMilliseconds = Self.clampedElementSnapDelayMilliseconds(elementSnapDelayMilliseconds)
        self.postSelectionAction = postSelectionAction
        self.highlighterStyle = highlighterStyle
        self.highlighterOpacity = Self.clampedHighlighterOpacity(highlighterOpacity)
        self.eraserMode = eraserMode
        self.hdrToneMappingEnabled = hdrToneMappingEnabled
        self.captureOccludedWindows = captureOccludedWindows
        self.backdropPreset = backdropPreset
        self.windowChrome = windowChrome
        self.cardBorderEnabled = cardBorderEnabled
        self.backdropAspectRatio = backdropAspectRatio
    }

    /// 是否启用了背景框、窗口顶栏、细描边或固定比例等外框包装效果。
    public var hasActiveFraming: Bool {
        backdropPreset != .none
            || windowChrome != .none
            || cardBorderEnabled
            || (backdropPreset != .none && backdropAspectRatio != .adaptive)
    }

    /// 是否启用了任意输出外观样式（含圆角、间距、阴影或外框包装）。
    public var hasAnyVisualStyle: Bool {
        hasActiveFraming || cornerRadius > 0.5 || shadowEnabled || contentPadding > 0.5
    }

    /// 判断两组输出外观参数是否一致（用于在截图会话里提示是否与全局默认不同）。
    public func matchesAppearance(of other: ScreenshotStyle) -> Bool {
        abs(cornerRadius - other.cornerRadius) < 0.01
            && abs(contentPadding - other.contentPadding) < 0.01
            && shadowEnabled == other.shadowEnabled
            && backdropPreset == other.backdropPreset
            && windowChrome == other.windowChrome
            && cardBorderEnabled == other.cardBorderEnabled
            && backdropAspectRatio == other.backdropAspectRatio
    }

    /// 进入标注时选中的工具：记住上次时用上次的工具，否则用设置里的默认工具。
    public var startingAnnotationTool: ScreenshotAnnotationKind {
        rememberLastAnnotationTool ? lastAnnotationTool : defaultAnnotationTool
    }

    /// 当前屏幕应使用的粗细与字号；没有记录时沿用全局值。
    public func toolSizes(forDisplay key: String?) -> ScreenshotToolSizes {
        if let key, let stored = toolSizesByDisplay[key] {
            return stored
        }
        return ScreenshotToolSizes(
            strokeWidthNormalized: strokeWidthNormalized,
            textFontNormalized: textFontNormalized
        )
    }

    /// 记住某块屏幕的粗细与字号，同时作为新屏幕的回退值。
    public mutating func rememberToolSizes(_ sizes: ScreenshotToolSizes, forDisplay key: String?) {
        strokeWidthNormalized = sizes.strokeWidthNormalized
        textFontNormalized = sizes.textFontNormalized
        if let key {
            toolSizesByDisplay[key] = sizes
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let legacyShadowPadding = try container.decodeIfPresent(Double.self, forKey: .shadowPadding)
        let decodedPadding = try container.decodeIfPresent(Double.self, forKey: .contentPadding)
            ?? legacyShadowPadding
            ?? 24
        let decodedElementSnapDelay: Int = {
            if let intValue = try? container.decode(Int.self, forKey: .elementSnapDelayMilliseconds) {
                return intValue
            }
            if let doubleValue = try? container.decode(Double.self, forKey: .elementSnapDelayMilliseconds),
               doubleValue.isFinite {
                return Int(doubleValue.rounded())
            }
            return Self.defaultElementSnapDelayMilliseconds
        }()
        self.init(
            cornerRadius: try container.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? 0,
            shadowEnabled: try container.decodeIfPresent(Bool.self, forKey: .shadowEnabled) ?? false,
            shadowBlur: try container.decodeIfPresent(Double.self, forKey: .shadowBlur) ?? 18,
            contentPadding: decodedPadding,
            strokeWidthNormalized: try container.decodeIfPresent(Double.self, forKey: .strokeWidthNormalized)
                ?? Self.defaultStrokeWidthNormalized,
            textFontNormalized: try container.decodeIfPresent(Double.self, forKey: .textFontNormalized)
                ?? Self.defaultTextFontNormalized,
            mosaicBlockSize: try container.decodeIfPresent(Double.self, forKey: .mosaicBlockSize)
                ?? Self.defaultMosaicBlockSize,
            numberedTextEnabled: try container.decodeIfPresent(Bool.self, forKey: .numberedTextEnabled) ?? false,
            renumberNumberedTextOnDelete: try container.decodeIfPresent(Bool.self, forKey: .renumberNumberedTextOnDelete)
                ?? true,
            arrowCurved: try container.decodeIfPresent(Bool.self, forKey: .arrowCurved) ?? false,
            lineStyle: (try? container.decodeIfPresent(ScreenshotLineStyle.self, forKey: .lineStyle)) ?? .solid,
            rectangleCornerRadius: try container.decodeIfPresent(Double.self, forKey: .rectangleCornerRadius) ?? 0,
            // 旧版本不认识的工具值（例如降级后读到画笔）回退到矩形。
            lastAnnotationTool: (try? container.decodeIfPresent(
                ScreenshotAnnotationKind.self,
                forKey: .lastAnnotationTool
            )) ?? .rectangle,
            rememberLastAnnotationTool: (try? container.decodeIfPresent(
                Bool.self,
                forKey: .rememberLastAnnotationTool
            )) ?? true,
            defaultAnnotationTool: (try? container.decodeIfPresent(
                ScreenshotAnnotationKind.self,
                forKey: .defaultAnnotationTool
            )) ?? .rectangle,
            toolSizesByDisplay: (try? container.decodeIfPresent(
                [String: ScreenshotToolSizes].self,
                forKey: .toolSizesByDisplay
            )) ?? [:],
            annotationColor: (try? container.decodeIfPresent(ScreenshotAnnotationColor.self, forKey: .annotationColor)) ?? .default,
            customAnnotationColor: try? container.decodeIfPresent(ScreenshotAnnotationColor.self, forKey: .customAnnotationColor),
            elementSnapDelayMilliseconds: decodedElementSnapDelay,
            postSelectionAction: (try? container.decodeIfPresent(
                ScreenshotPostSelectionAction.self,
                forKey: .postSelectionAction
            )) ?? .annotate,
            highlighterStyle: (try? container.decodeIfPresent(
                ScreenshotHighlighterStyle.self,
                forKey: .highlighterStyle
            )) ?? .freehand,
            highlighterOpacity: (try? container.decodeIfPresent(
                Double.self,
                forKey: .highlighterOpacity
            )) ?? Self.defaultHighlighterOpacity,
            eraserMode: (try? container.decodeIfPresent(
                ScreenshotEraserMode.self,
                forKey: .eraserMode
            )) ?? .vector,
            hdrToneMappingEnabled: (try? container.decodeIfPresent(
                Bool.self,
                forKey: .hdrToneMappingEnabled
            )) ?? true,
            captureOccludedWindows: (try? container.decodeIfPresent(
                Bool.self,
                forKey: .captureOccludedWindows
            )) ?? false,
            backdropPreset: (try? container.decodeIfPresent(
                ScreenshotBackdropPreset.self,
                forKey: .backdropPreset
            )) ?? .none,
            windowChrome: (try? container.decodeIfPresent(
                ScreenshotWindowChrome.self,
                forKey: .windowChrome
            )) ?? .none,
            cardBorderEnabled: (try? container.decodeIfPresent(
                Bool.self,
                forKey: .cardBorderEnabled
            )) ?? false,
            backdropAspectRatio: (try? container.decodeIfPresent(
                ScreenshotBackdropAspectRatio.self,
                forKey: .backdropAspectRatio
            )) ?? .adaptive
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(cornerRadius, forKey: .cornerRadius)
        try container.encode(shadowEnabled, forKey: .shadowEnabled)
        try container.encode(shadowBlur, forKey: .shadowBlur)
        try container.encode(contentPadding, forKey: .contentPadding)
        try container.encode(strokeWidthNormalized, forKey: .strokeWidthNormalized)
        try container.encode(textFontNormalized, forKey: .textFontNormalized)
        try container.encode(mosaicBlockSize, forKey: .mosaicBlockSize)
        try container.encode(numberedTextEnabled, forKey: .numberedTextEnabled)
        try container.encode(renumberNumberedTextOnDelete, forKey: .renumberNumberedTextOnDelete)
        try container.encode(arrowCurved, forKey: .arrowCurved)
        try container.encode(lineStyle, forKey: .lineStyle)
        try container.encode(rectangleCornerRadius, forKey: .rectangleCornerRadius)
        try container.encode(lastAnnotationTool, forKey: .lastAnnotationTool)
        try container.encode(rememberLastAnnotationTool, forKey: .rememberLastAnnotationTool)
        try container.encode(defaultAnnotationTool, forKey: .defaultAnnotationTool)
        try container.encode(toolSizesByDisplay, forKey: .toolSizesByDisplay)
        try container.encode(annotationColor, forKey: .annotationColor)
        try container.encodeIfPresent(customAnnotationColor, forKey: .customAnnotationColor)
        try container.encode(elementSnapDelayMilliseconds, forKey: .elementSnapDelayMilliseconds)
        try container.encode(postSelectionAction, forKey: .postSelectionAction)
        try container.encode(highlighterStyle, forKey: .highlighterStyle)
        try container.encode(highlighterOpacity, forKey: .highlighterOpacity)
        try container.encode(eraserMode, forKey: .eraserMode)
        try container.encode(hdrToneMappingEnabled, forKey: .hdrToneMappingEnabled)
        try container.encode(captureOccludedWindows, forKey: .captureOccludedWindows)
        try container.encode(backdropPreset, forKey: .backdropPreset)
        try container.encode(windowChrome, forKey: .windowChrome)
        try container.encode(cardBorderEnabled, forKey: .cardBorderEnabled)
        try container.encode(backdropAspectRatio, forKey: .backdropAspectRatio)
    }
}

/// 渐变衬底的双色端点（sRGB 0...1），供实时预览和导出渲染共享。
public struct ScreenshotBackdropGradientStops: Equatable, Sendable {
    public var startR: Double
    public var startG: Double
    public var startB: Double
    public var endR: Double
    public var endG: Double
    public var endB: Double

    public init(
        start: (Double, Double, Double),
        end: (Double, Double, Double)
    ) {
        self.startR = start.0
        self.startG = start.1
        self.startB = start.2
        self.endR = end.0
        self.endG = end.1
        self.endB = end.2
    }

    public var tupleStops: (start: (Double, Double, Double), end: (Double, Double, Double)) {
        ((startR, startG, startB), (endR, endG, endB))
    }
}

/// 截图包装背景预设：用于导出的美化衬底与自动取色渐变（默认 `.none`）。
public enum ScreenshotBackdropPreset: String, Codable, Equatable, Sendable, CaseIterable, Identifiable {
    case none
    case autoDominant
    case arcticAurora
    case midnightSlate
    case warmSunset
    case mintBreeze
    case graphiteStudio
    case paperCream
    case pureWhite
    case obsidianBlack

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: L("无背景", "None")
        case .autoDominant: L("自动取色", "Auto Color")
        case .arcticAurora: L("极光冰蓝", "Arctic Aurora")
        case .midnightSlate: L("午夜岩灰", "Midnight Slate")
        case .warmSunset: L("暖日落霞", "Warm Sunset")
        case .mintBreeze: L("薄荷微风", "Mint Breeze")
        case .graphiteStudio: L("石墨暗室", "Graphite Studio")
        case .paperCream: L("米白纸感", "Paper Cream")
        case .pureWhite: L("纯白画布", "Pure White")
        case .obsidianBlack: L("曜石纯黑", "Obsidian")
        }
    }

    /// 浅色背景面，用于调整阴影浓度与细描边配色。
    public var isLightSurface: Bool {
        switch self {
        case .paperCream, .pureWhite: true
        default: false
        }
    }

    /// 静态预设对应的渐变双色端点（sRGB 0...1）；`.none` 与 `.autoDominant` 返回 nil。
    public var gradientRGBStops: (start: (Double, Double, Double), end: (Double, Double, Double))? {
        switch self {
        case .none, .autoDominant:
            return nil
        case .arcticAurora:
            return ((0.33, 0.56, 0.96), (0.48, 0.85, 0.92))
        case .midnightSlate:
            return ((0.11, 0.14, 0.22), (0.22, 0.27, 0.39))
        case .warmSunset:
            return ((0.95, 0.45, 0.36), (0.97, 0.72, 0.39))
        case .mintBreeze:
            return ((0.20, 0.72, 0.65), (0.58, 0.89, 0.77))
        case .graphiteStudio:
            return ((0.15, 0.16, 0.18), (0.26, 0.27, 0.30))
        case .paperCream:
            return ((0.96, 0.95, 0.91), (0.91, 0.88, 0.82))
        case .pureWhite:
            return ((0.99, 0.99, 0.99), (0.965, 0.97, 0.98))
        case .obsidianBlack:
            return ((0.06, 0.07, 0.09), (0.12, 0.13, 0.16))
        }
    }

    public var gradientStops: ScreenshotBackdropGradientStops? {
        gradientRGBStops.map { ScreenshotBackdropGradientStops(start: $0.start, end: $0.end) }
    }
}

/// 截图带背景框时的外框比例（仅扩张衬底，不裁切截图内容）。
public enum ScreenshotBackdropAspectRatio: String, Codable, Equatable, Sendable, CaseIterable, Identifiable {
    case adaptive
    case sixteenByNine
    case fourByThree
    case oneByOne

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .adaptive: L("自适应", "Auto")
        case .sixteenByNine: "16:9"
        case .fourByThree: "4:3"
        case .oneByOne: "1:1"
        }
    }

    public var ratio: Double? {
        switch self {
        case .adaptive: nil
        case .sixteenByNine: 16.0 / 9.0
        case .fourByThree: 4.0 / 3.0
        case .oneByOne: 1.0
        }
    }
}

/// 截图窗口装饰顶栏风格（默认 `.none`）。
public enum ScreenshotWindowChrome: String, Codable, Equatable, Sendable, CaseIterable, Identifiable {
    case none
    case macosLight
    case macosDark
    case minimalBar

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: L("无窗口栏", "None")
        case .macosLight: L("浅色窗口栏", "Light Chrome")
        case .macosDark: L("深色窗口栏", "Dark Chrome")
        case .minimalBar: L("极简眉栏", "Minimal Bar")
        }
    }

    public var headerHeightPoints: Double {
        switch self {
        case .none: 0
        case .macosLight, .macosDark: 28
        case .minimalBar: 20
        }
    }
}

/// 框选或单击确定截图区域后执行的操作。
public enum ScreenshotPostSelectionAction: String, Codable, Equatable, Sendable, CaseIterable, Identifiable {
    case annotate
    case copy
    case pin
    case save
    case ocr

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .annotate: L("进入标注（默认）", "Annotate (Default)")
        case .copy: L("直接复制", "Direct Copy")
        case .pin: L("直接贴图", "Direct Pin")
        case .save: L("直接保存", "Direct Save")
        case .ocr: L("直接 OCR 识别", "Direct OCR")
        }
    }
}

/// 快速截图预设绑定的直接输出动作。
public enum ScreenshotQuickPresetAction: String, Codable, Equatable, Sendable, CaseIterable, Identifiable {
    case copy
    case pin
    case save
    case ocr

    public var id: String { rawValue }

    public var postSelectionAction: ScreenshotPostSelectionAction {
        switch self {
        case .copy: .copy
        case .pin: .pin
        case .save: .save
        case .ocr: .ocr
        }
    }

    public var title: String {
        switch self {
        case .copy: L("直接复制", "Direct Copy")
        case .pin: L("直接贴图", "Direct Pin")
        case .save: L("直接保存", "Direct Save")
        case .ocr: L("直接 OCR", "Direct OCR")
        }
    }
}

/// 独立的快速截图预设，支持绑定专属全局快捷键与输出目录。
public struct ScreenshotQuickPreset: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var action: ScreenshotQuickPresetAction
    public var applyStyle: Bool
    public var saveDirectoryPath: String?
    public var hotKey: HotKey?

    public init(
        id: UUID = UUID(),
        name: String = "",
        action: ScreenshotQuickPresetAction = .copy,
        applyStyle: Bool = true,
        saveDirectoryPath: String? = nil,
        hotKey: HotKey? = nil
    ) {
        self.id = id
        self.name = name
        self.action = action
        self.applyStyle = applyStyle
        let trimmedPath = saveDirectoryPath?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.saveDirectoryPath = (trimmedPath?.isEmpty == false) ? trimmedPath : nil
        self.hotKey = (hotKey?.isAssigned == true) ? hotKey : nil
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, action, applyStyle, saveDirectoryPath, hotKey
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedID = (try? container.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        let decodedName = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? ""
        let decodedAction = (try? container.decodeIfPresent(ScreenshotQuickPresetAction.self, forKey: .action)) ?? .copy
        let decodedApplyStyle = (try? container.decodeIfPresent(Bool.self, forKey: .applyStyle)) ?? true
        let decodedPath = try? container.decodeIfPresent(String.self, forKey: .saveDirectoryPath)
        let decodedHotKey = try? container.decodeIfPresent(HotKey.self, forKey: .hotKey)
        self.init(
            id: decodedID,
            name: decodedName,
            action: decodedAction,
            applyStyle: decodedApplyStyle,
            saveDirectoryPath: decodedPath,
            hotKey: decodedHotKey
        )
    }

    public var assignedHotKey: HotKey {
        hotKey ?? .unset
    }

    public var displayTitle: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? action.title : trimmed
    }
}

/// 荧光笔绘制样式。
public enum ScreenshotHighlighterStyle: String, Codable, Equatable, Sendable, CaseIterable, Identifiable {
    case freehand
    case rectangle

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .freehand: L("手绘", "Freehand")
        case .rectangle: L("矩形", "Rectangle")
        }
    }
}

/// 橡皮擦工作模式。
public enum ScreenshotEraserMode: String, Codable, Equatable, Sendable, CaseIterable, Identifiable {
    case vector
    case restoreMask

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .vector: L("整条擦除", "Vector")
        case .restoreMask: L("还原涂抹", "Restore")
        }
    }
}

/// 一块屏幕上记住的标注粗细与文字字号（均相对选区短边归一化）。
public struct ScreenshotToolSizes: Equatable, Sendable, Codable {
    public var strokeWidthNormalized: Double
    public var textFontNormalized: Double

    public init(strokeWidthNormalized: Double, textFontNormalized: Double) {
        self.strokeWidthNormalized = strokeWidthNormalized.isFinite
            ? min(
                max(strokeWidthNormalized, ScreenshotStyle.strokeWidthRange.lowerBound),
                ScreenshotStyle.strokeWidthRange.upperBound
            )
            : ScreenshotStyle.defaultStrokeWidthNormalized
        self.textFontNormalized = textFontNormalized.isFinite
            ? min(
                max(textFontNormalized, ScreenshotStyle.textFontRange.lowerBound),
                ScreenshotStyle.textFontRange.upperBound
            )
            : ScreenshotStyle.defaultTextFontNormalized
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            strokeWidthNormalized: try container.decode(Double.self, forKey: .strokeWidthNormalized),
            textFontNormalized: try container.decode(Double.self, forKey: .textFontNormalized)
        )
    }
}

/// 按分辨率与缩放倍率区分屏幕，外接 1080p 与 Retina 内建屏各自记住标注尺寸。
public enum ScreenshotDisplayProfile {
    public static func key(pointWidth: Double, pointHeight: Double, scale: Double) -> String {
        let scaleLabel = scale.rounded() == scale
            ? String(Int(scale))
            : String(format: "%.2f", scale)
        return "\(Int(pointWidth.rounded()))x\(Int(pointHeight.rounded()))@\(scaleLabel)x"
    }
}

/// 直线与画笔标注线型。
public enum ScreenshotLineStyle: String, Codable, Equatable, Sendable, CaseIterable, Identifiable {
    case solid
    case dashed
    case wavy

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .solid: L("实线", "Solid")
        case .dashed: L("虚线", "Dashed")
        case .wavy: L("波浪线", "Wavy")
        }
    }
}

public enum ScreenshotAnnotationKind: String, Codable, Equatable, Sendable, CaseIterable {
    case line
    /// 画笔：自由绘制的笔迹，几何在 `points` 里。
    case pen
    case rectangle
    case ellipse
    case arrow
    case highlighter
    case mosaic
    case text
    case stepStamp
    case eraser

    /// 可以带序号的标注：文字把序号写在前缀里，步骤序号本身是圆章，矩形、椭圆、直线、箭头在起点上方画序号徽标。
    public var supportsSequenceNumber: Bool {
        switch self {
        case .text, .rectangle, .ellipse, .line, .arrow, .stepStamp: true
        case .pen, .highlighter, .mosaic, .eraser: false
        }
    }

    /// 设置里显示的工具名，与截图工具条一致。
    public var displayName: String {
        switch self {
        case .line: L("直线", "Line")
        case .pen: L("画笔", "Pen")
        case .rectangle: L("矩形", "Rectangle")
        case .ellipse: L("椭圆", "Ellipse")
        case .arrow: L("箭头", "Arrow")
        case .highlighter: L("荧光笔", "Highlighter")
        case .mosaic: L("马赛克", "Mosaic")
        case .text: L("文字", "Text")
        case .stepStamp: L("步骤序号", "Step Stamp")
        case .eraser: L("橡皮擦", "Eraser")
        }
    }

    /// 序号以徽标形式画在起点上方（文字标注在文本里、步骤序号本身是圆章，均不额外画悬浮徽标）。
    public var drawsSequenceBadge: Bool {
        supportsSequenceNumber && self != .text && self != .stepStamp
    }
}

/// Preset annotation colors (stroke + text).
/// 标注颜色：色板上的 6 个预设色，或在色盘里自由选择的任意颜色（0xRRGGBB）。
/// 编码成字符串：预设色和旧版的白、黑沿用原来的名字（"red"…，旧数据、旧版本都能读），其余写成 "#RRGGBB"。
public struct ScreenshotAnnotationColor: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let hex: UInt32

    public init(hex: UInt32) {
        self.hex = hex & 0xFF_FFFF
    }

    /// 0…1 的 sRGB 分量。
    public init(red: Double, green: Double, blue: Double) {
        func byte(_ value: Double) -> UInt32 {
            UInt32((min(max(value.isFinite ? value : 0, 0), 1) * 255).rounded())
        }
        self.init(hex: byte(red) << 16 | byte(green) << 8 | byte(blue))
    }

    public static let red = ScreenshotAnnotationColor(hex: 0xFF3B30)
    public static let orange = ScreenshotAnnotationColor(hex: 0xFF9400)
    public static let yellow = ScreenshotAnnotationColor(hex: 0xFFD60A)
    public static let green = ScreenshotAnnotationColor(hex: 0x33C759)
    public static let blue = ScreenshotAnnotationColor(hex: 0x337AFF)
    public static let purple = ScreenshotAnnotationColor(hex: 0xBA66FA)
    /// 旧版色板里的白、黑：已从色板移除（改由色盘自选），旧标注照常读取。
    public static let white = ScreenshotAnnotationColor(hex: 0xFFFFFF)
    public static let black = ScreenshotAnnotationColor(hex: 0x14141A)

    public static let `default`: ScreenshotAnnotationColor = .red

    /// 色板上的预设色（不含黑白）。
    public static let presets: [ScreenshotAnnotationColor] = [.red, .orange, .yellow, .green, .blue, .purple]

    private static let named: [(key: String, zh: String, en: String, color: ScreenshotAnnotationColor)] = [
        ("red", "红色", "Red", .red), ("orange", "橙色", "Orange", .orange), ("yellow", "黄色", "Yellow", .yellow),
        ("green", "绿色", "Green", .green), ("blue", "蓝色", "Blue", .blue), ("purple", "紫色", "Purple", .purple),
        ("white", "白色", "White", .white), ("black", "黑色", "Black", .black),
    ]

    public var isPreset: Bool { Self.presets.contains(self) }

    public var hexString: String { String(format: "#%06X", hex) }

    /// 色板提示里的名字：预设色按当前语言显示，自定义色是十六进制。
    public var title: String {
        guard let item = Self.named.first(where: { $0.color == self }) else {
            return hexString
        }
        return L(item.zh, item.en)
    }

    public var id: String { stringValue }

    public var stringValue: String { Self.named.first { $0.color == self }?.key ?? hexString }

    public init?(string: String) {
        let trimmed = string.trimmingCharacters(in: .whitespaces)
        if let match = Self.named.first(where: { $0.key == trimmed }) {
            self = match.color
            return
        }
        guard trimmed.hasPrefix("#"), trimmed.count == 7, let value = UInt32(trimmed.dropFirst(), radix: 16) else {
            return nil
        }
        self.init(hex: value)
    }

    public var rgb: (r: Double, g: Double, b: Double) {
        (Double(hex >> 16 & 0xFF) / 255, Double(hex >> 8 & 0xFF) / 255, Double(hex & 0xFF) / 255)
    }

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = ScreenshotAnnotationColor(string: value) ?? .default
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(stringValue)
    }
}

/// 归一化坐标点（相对选区，左上为原点）。
public struct ScreenshotPoint: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// Annotation geometry stored in coordinates normalized relative to the crop.
/// New annotations stay inside 0…1. Resizing a crop may temporarily place coordinates outside
/// that range so the annotation keeps its screen position and is clipped by the crop.
/// For `.text`, `(startX, startY)` is the top-left anchor; `(endX, endY)` is the bottom-right of the text box.
/// For `.pen`, the stroke lives in `points`; `(startX, startY)`…`(endX, endY)` is its bounding box.
public struct ScreenshotAnnotation: Equatable, Sendable, Codable, Identifiable {
    public var id: UUID
    public var kind: ScreenshotAnnotationKind
    public var startX: Double
    public var startY: Double
    public var endX: Double
    public var endY: Double
    /// Stroke width relative to the shorter side of the crop (0…1). Typical ~0.01.
    /// For `.text`, this is the normalized font size (fraction of the shorter crop side).
    public var lineWidthNormalized: Double
    /// Label content when `kind == .text`; empty for stroke tools.
    public var text: String
    public var color: ScreenshotAnnotationColor
    /// 序号；文字、矩形、直线、箭头共用同一串连续编号，旧标注缺失该字段时不显示序号。
    public var sequenceNumber: Int?
    /// 直线与画笔的线型；其他标注固定为实线。
    public var lineStyle: ScreenshotLineStyle
    /// 箭头弧度：控制点偏离弦中点的距离 / 弦长，带符号；0 为直箭头。
    public var curvature: Double
    /// 矩形圆角半径，相对选区短边归一化；其他标注为 0。
    public var cornerRadiusNormalized: Double
    /// 画笔、手绘荧光笔、还原橡皮擦笔迹的折线点；其他标注为空。
    public var points: [ScreenshotPoint]
    /// 荧光笔样式（手绘 / 矩形）；其他标注固定为 `.freehand`。
    public var highlighterStyle: ScreenshotHighlighterStyle
    /// 荧光笔不透明度（0.2…0.7）；其他标注保留默认值。
    public var highlighterOpacity: Double

    private enum CodingKeys: String, CodingKey {
        case id, kind, startX, startY, endX, endY, lineWidthNormalized, text, color, sequenceNumber
        case lineStyle, curvature, cornerRadiusNormalized, points
        case highlighterStyle, highlighterOpacity
    }

    public var usesStrokePoints: Bool {
        kind == .pen
            || (kind == .highlighter && highlighterStyle == .freehand)
            || kind == .eraser
    }

    public init(
        id: UUID = UUID(),
        kind: ScreenshotAnnotationKind,
        startX: Double,
        startY: Double,
        endX: Double,
        endY: Double,
        lineWidthNormalized: Double = 0.012,
        text: String = "",
        color: ScreenshotAnnotationColor = .default,
        sequenceNumber: Int? = nil,
        lineStyle: ScreenshotLineStyle = .solid,
        curvature: Double = 0,
        cornerRadiusNormalized: Double = 0,
        points: [ScreenshotPoint] = [],
        highlighterStyle: ScreenshotHighlighterStyle = .freehand,
        highlighterOpacity: Double = ScreenshotStyle.defaultHighlighterOpacity
    ) {
        self.id = id
        self.kind = kind
        let resolvedHighlighterStyle: ScreenshotHighlighterStyle = kind == .highlighter ? highlighterStyle : .freehand
        self.highlighterStyle = resolvedHighlighterStyle
        self.highlighterOpacity = ScreenshotStyle.clampedHighlighterOpacity(highlighterOpacity)
        let usesPoints = kind == .pen
            || (kind == .highlighter && resolvedHighlighterStyle == .freehand)
            || kind == .eraser
        let clampedPoints = usesPoints
            ? points.map { ScreenshotPoint(x: min(max($0.x, 0), 1), y: min(max($0.y, 0), 1)) }
            : []
        self.points = clampedPoints
        if let bounds = Self.bounds(of: clampedPoints) {
            self.startX = bounds.minX
            self.startY = bounds.minY
            self.endX = bounds.maxX
            self.endY = bounds.maxY
        } else {
            self.startX = min(max(startX, 0), 1)
            self.startY = min(max(startY, 0), 1)
            self.endX = min(max(endX, 0), 1)
            self.endY = min(max(endY, 0), 1)
        }
        let maxLineWidth: Double = {
            switch kind {
            case .text: ScreenshotStyle.textFontRange.upperBound
            case .highlighter, .eraser: 0.16
            default: 0.08
            }
        }()
        // 下限很小：粗细按屏幕点计算，大选区里 1 点的线归一化后可能只有 0.001。
        self.lineWidthNormalized = min(
            max(lineWidthNormalized, Self.minimumLineWidthNormalized),
            maxLineWidth
        )
        self.text = text
        self.color = color
        self.sequenceNumber = kind.supportsSequenceNumber ? sequenceNumber.map { max(1, $0) } : nil
        self.lineStyle = (kind == .line || kind == .pen || kind == .ellipse) ? lineStyle : .solid
        self.curvature = kind == .arrow && curvature.isFinite ? min(max(curvature, -1), 1) : 0
        self.cornerRadiusNormalized = kind == .rectangle && cornerRadiusNormalized.isFinite
            ? min(max(cornerRadiusNormalized, 0), 1)
            : 0
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedStartX = try container.decode(Double.self, forKey: .startX)
        let decodedStartY = try container.decode(Double.self, forKey: .startY)
        let decodedEndX = try container.decode(Double.self, forKey: .endX)
        let decodedEndY = try container.decode(Double.self, forKey: .endY)
        let decodedLineWidth = try container.decodeIfPresent(Double.self, forKey: .lineWidthNormalized) ?? 0.012
        let decodedPoints = try container.decodeIfPresent([ScreenshotPoint].self, forKey: .points) ?? []
        let decodedHighlighterStyle = (try? container.decodeIfPresent(
            ScreenshotHighlighterStyle.self,
            forKey: .highlighterStyle
        )) ?? .freehand
        let decodedHighlighterOpacity = (try? container.decodeIfPresent(
            Double.self,
            forKey: .highlighterOpacity
        )) ?? ScreenshotStyle.defaultHighlighterOpacity
        self.init(
            id: try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            kind: try container.decode(ScreenshotAnnotationKind.self, forKey: .kind),
            startX: decodedStartX,
            startY: decodedStartY,
            endX: decodedEndX,
            endY: decodedEndY,
            lineWidthNormalized: decodedLineWidth,
            text: try container.decodeIfPresent(String.self, forKey: .text) ?? "",
            color: try container.decodeIfPresent(ScreenshotAnnotationColor.self, forKey: .color) ?? .default,
            sequenceNumber: try container.decodeIfPresent(Int.self, forKey: .sequenceNumber),
            lineStyle: (try? container.decodeIfPresent(ScreenshotLineStyle.self, forKey: .lineStyle)) ?? .solid,
            curvature: try container.decodeIfPresent(Double.self, forKey: .curvature) ?? 0,
            cornerRadiusNormalized: try container.decodeIfPresent(Double.self, forKey: .cornerRadiusNormalized) ?? 0,
            points: decodedPoints,
            highlighterStyle: decodedHighlighterStyle,
            highlighterOpacity: decodedHighlighterOpacity
        )
        // Preserve resize-produced, off-canvas coordinates across relaunch. New annotations still
        // use the clamping initializer above.
        startX = decodedStartX
        startY = decodedStartY
        endX = decodedEndX
        endY = decodedEndY
        if usesStrokePoints {
            points = decodedPoints
        }
        lineWidthNormalized = max(decodedLineWidth, Self.minimumLineWidthNormalized)
    }

    static let minimumLineWidthNormalized = 0.0002

    /// 矩形实际绘制的圆角（与 `selectionShortSide` 同单位），不超过矩形短边的一半。
    public func rectangleCornerRadius(selectionShortSide: Double, rectWidth: Double, rectHeight: Double) -> Double {
        guard kind == .rectangle else { return 0 }
        return max(0, min(cornerRadiusNormalized * selectionShortSide, min(abs(rectWidth), abs(rectHeight)) / 2))
    }

    /// 更新文字内容和边界，保留标注身份、锚点、颜色及编号。
    public func replacingText(
        _ text: String,
        endX: Double,
        endY: Double,
        lineWidthNormalized: Double
    ) -> ScreenshotAnnotation {
        var copy = self
        copy.text = text
        copy.endX = endX
        copy.endY = endY
        copy.lineWidthNormalized = lineWidthNormalized
        return copy
    }

    /// Translate while keeping the whole shape inside the unit square.
    public func moved(dx: Double, dy: Double) -> ScreenshotAnnotation {
        let minX = min(startX, endX)
        let maxX = max(startX, endX)
        let minY = min(startY, endY)
        let maxY = max(startY, endY)
        func clampedDelta(_ requested: Double, minimum: Double, maximum: Double) -> Double {
            if minimum >= 0, maximum <= 1 {
                return min(max(requested, -minimum), 1 - maximum)
            }
            // A resize-clipped annotation may extend outside the crop. Preserve its position and
            // only keep some part intersecting the crop instead of snapping it fully inside.
            return min(max(requested, -maximum), 1 - minimum)
        }
        let clampedDX = clampedDelta(dx, minimum: minX, maximum: maxX)
        let clampedDY = clampedDelta(dy, minimum: minY, maximum: maxY)
        var copy = self
        copy.startX = startX + clampedDX
        copy.startY = startY + clampedDY
        copy.endX = endX + clampedDX
        copy.endY = endY + clampedDY
        copy.points = points.map { ScreenshotPoint(x: $0.x + clampedDX, y: $0.y + clampedDY) }
        return copy
    }

    /// 点集的外接框；空集返回 nil。
    static func bounds(of points: [ScreenshotPoint]) -> (minX: Double, minY: Double, maxX: Double, maxY: Double)? {
        guard let first = points.first else { return nil }
        var result = (minX: first.x, minY: first.y, maxX: first.x, maxY: first.y)
        for point in points.dropFirst() {
            result.minX = min(result.minX, point.x)
            result.minY = min(result.minY, point.y)
            result.maxX = max(result.maxX, point.x)
            result.maxY = max(result.maxY, point.y)
        }
        return result
    }

    /// Estimated text box size in normalized coordinates for a given crop size (points).
    /// Uses a simple glyph metric so Core stays AppKit-free; UI may refine with real font metrics.
    /// Box is only slightly larger than the glyphs so drag hit-targets stay tight.
    public static func textBoxSize(
        text: String,
        fontSizeNormalized: Double,
        selectionWidth: Double,
        selectionHeight: Double,
        sequenceNumber: Int? = nil
    ) -> (width: Double, height: Double) {
        let shorter = max(min(selectionWidth, selectionHeight), 1)
        let fontSize = max(10, fontSizeNormalized * shorter)
        let displayText = Self.displayText(text: text, sequenceNumber: sequenceNumber)
        let display = displayText.isEmpty ? "A" : displayText
        // Approximate average advance: CJK ≈ fontSize, Latin ≈ 0.55×fontSize.
        var advance = 0.0
        for scalar in display.unicodeScalars {
            if scalar.value > 0x2E80 {
                advance += fontSize
            } else {
                advance += fontSize * 0.55
            }
        }
        // Small cushion so the hit area is only slightly larger than the glyphs.
        let padX = fontSize * 0.08
        let padY = fontSize * 0.06
        let w = min(1, max(0.02, (advance + padX * 2) / max(selectionWidth, 1)))
        let h = min(1, max(0.015, (fontSize * 1.05 + padY * 2) / max(selectionHeight, 1)))
        return (w, h)
    }

    /// 预览和导出共用同色编号前缀。
    public var displayText: String {
        Self.displayText(text: text, sequenceNumber: kind == .text ? sequenceNumber : nil)
    }

    /// 1–20 使用圈号，之后使用括号数字。
    public static func sequenceLabel(for number: Int) -> String {
        guard number > 0 else { return "" }
        if number <= 20, let scalar = UnicodeScalar(0x245F + number) {
            return String(scalar)
        }
        return "(\(number))"
    }

    public static func displayText(text: String, sequenceNumber: Int?) -> String {
        guard let sequenceNumber, sequenceNumber > 0 else { return text }
        return "\(sequenceLabel(for: sequenceNumber)) \(text)"
    }
}

/// 截图时改颜色作用在哪条标注上：点选过的标注优先（与删除相同），否则是最新添加的那条。
/// 马赛克没有颜色，不参与；颜色本来就相同时不产生撤销记录。
public enum ScreenshotAnnotationRecolor {
    public static func targetIndex(
        in annotations: [ScreenshotAnnotation],
        selectedID: UUID?,
        color: ScreenshotAnnotationColor
    ) -> Int? {
        let index: Int?
        if let selectedID {
            index = annotations.firstIndex(where: { $0.id == selectedID })
        } else {
            index = annotations.indices.last
        }
        guard let index,
              annotations[index].kind != .mosaic,
              annotations[index].kind != .eraser,
              annotations[index].color != color else {
            return nil
        }
        return index
    }
}

/// 批量删除标注并在需要时重排序号（用于矢量橡皮擦与单条删除共用）。
public enum ScreenshotAnnotationBatchDelete {
    public struct Result: Equatable, Sendable {
        public var annotations: [ScreenshotAnnotation]
        public var removedCount: Int
        public var removedAnyNumbered: Bool
    }

    public static func delete(
        ids: Set<UUID>,
        from annotations: [ScreenshotAnnotation],
        renumber: Bool
    ) -> Result {
        guard !ids.isEmpty else {
            return Result(annotations: annotations, removedCount: 0, removedAnyNumbered: false)
        }
        var removedCount = 0
        var removedAnyNumbered = false
        var remaining: [ScreenshotAnnotation] = []
        remaining.reserveCapacity(annotations.count)
        for annotation in annotations {
            if ids.contains(annotation.id) {
                removedCount += 1
                if annotation.sequenceNumber != nil {
                    removedAnyNumbered = true
                }
            } else {
                remaining.append(annotation)
            }
        }
        guard removedCount > 0 else {
            return Result(annotations: annotations, removedCount: 0, removedAnyNumbered: false)
        }
        if removedAnyNumbered && renumber {
            remaining = ScreenshotAnnotationNumbering.renumber(remaining)
        }
        return Result(
            annotations: remaining,
            removedCount: removedCount,
            removedAnyNumbered: removedAnyNumbered
        )
    }
}

/// 将标注按还原橡皮擦（`restoreMask`）切分为有序图层段：
/// 每段内先绘制马赛克，再绘制荧光笔（位于前景笔画/文字之下），最后绘制前景标注，
/// 随后由该段末尾的还原橡皮擦恢复原始未标注像素。
public struct ScreenshotAnnotationRenderSegment: Equatable, Sendable {
    public var mosaics: [ScreenshotAnnotation]
    public var highlighters: [ScreenshotAnnotation]
    public var foregrounds: [ScreenshotAnnotation]
    public var restoreMask: ScreenshotAnnotation?
}

public enum ScreenshotAnnotationLayering {
    public static func segments(from annotations: [ScreenshotAnnotation]) -> [ScreenshotAnnotationRenderSegment] {
        var result: [ScreenshotAnnotationRenderSegment] = []
        var mosaics: [ScreenshotAnnotation] = []
        var highlighters: [ScreenshotAnnotation] = []
        var foregrounds: [ScreenshotAnnotation] = []

        func flush(restoreMask: ScreenshotAnnotation?) {
            guard !mosaics.isEmpty || !highlighters.isEmpty || !foregrounds.isEmpty || restoreMask != nil else {
                return
            }
            result.append(
                ScreenshotAnnotationRenderSegment(
                    mosaics: mosaics,
                    highlighters: highlighters,
                    foregrounds: foregrounds,
                    restoreMask: restoreMask
                )
            )
            mosaics.removeAll(keepingCapacity: true)
            highlighters.removeAll(keepingCapacity: true)
            foregrounds.removeAll(keepingCapacity: true)
        }

        for annotation in annotations {
            switch annotation.kind {
            case .mosaic:
                mosaics.append(annotation)
            case .highlighter:
                highlighters.append(annotation)
            case .eraser:
                flush(restoreMask: annotation)
            case .line, .pen, .rectangle, .ellipse, .arrow, .text, .stepStamp:
                foregrounds.append(annotation)
            }
        }
        flush(restoreMask: nil)
        return result
    }
}

/// 步骤序号圆章的几何：中心即点击位置，带高对比度外环与数字。
public enum ScreenshotStepStampGeometry {
    public struct Layout: Equatable, Sendable {
        public var centerX: Double
        public var centerY: Double
        public var radius: Double
        public var fontSize: Double
        public var ringWidth: Double
    }

    public static func layout(
        centerX: Double,
        centerY: Double,
        lineWidth: Double
    ) -> Layout {
        let fontSize = max(11.0, min(36.0, lineWidth * 1.8 + 4.0))
        let radius = fontSize * 0.85
        let ringWidth = max(1.2, radius * 0.14)
        return Layout(
            centerX: centerX,
            centerY: centerY,
            radius: radius,
            fontSize: fontSize,
            ringWidth: ringWidth
        )
    }
}

/// 编号仅依赖当前标注，新截图和历史恢复无需独立计数器。
/// 文字、矩形、直线、箭头共用一串编号：换工具后序号接着往下排。
public enum ScreenshotAnnotationNumbering {
    public static func nextNumber(in annotations: [ScreenshotAnnotation]) -> Int {
        annotations
            .compactMap(\.sequenceNumber)
            .max()
            .map { $0 + 1 } ?? 1
    }

    /// 只重排已有编号的标注，没有编号的保持原样。
    public static func renumber(_ annotations: [ScreenshotAnnotation]) -> [ScreenshotAnnotation] {
        var next = 1
        return annotations.map { annotation in
            guard annotation.sequenceNumber != nil else { return annotation }
            var copy = annotation
            copy.sequenceNumber = next
            next += 1
            return copy
        }
    }
}

/// 矩形、直线、箭头的序号徽标：实心圆加数字，画在起点（按下鼠标的位置）正上方。
public enum ScreenshotSequenceBadgeGeometry {
    public struct Layout: Equatable, Sendable {
        public var centerX: Double
        public var centerY: Double
        public var radius: Double
        public var fontSize: Double
    }

    /// 坐标与 `shorter` 同单位，原点在选区左上、y 向下；`yAxisUp` 用于导出画布（y 向上）。
    /// 起点太靠近选区上边、上方放不下时改放到起点下方，避免徽标被裁掉。
    public static func layout(
        startX: Double,
        startY: Double,
        selectionShortSide shorter: Double,
        lineWidth: Double,
        topEdge: Double = 0,
        yAxisUp: Bool = false
    ) -> Layout {
        let fontSize = max(10, ScreenshotStyle.defaultTextFontNormalized * shorter)
        let radius = fontSize * 0.78
        let gap = lineWidth / 2 + fontSize * 0.3
        let direction: Double = yAxisUp ? 1 : -1
        var centerY = startY + direction * (gap + radius)
        let overflowsTop = yAxisUp ? centerY + radius > topEdge : centerY - radius < topEdge
        if overflowsTop {
            centerY = startY - direction * (gap + radius)
        }
        return Layout(centerX: startX, centerY: centerY, radius: radius, fontSize: fontSize)
    }

    /// 徽标上的数字颜色：浅色底用深色字，其余用白字。
    public static func usesDarkLabel(on color: ScreenshotAnnotationColor) -> Bool {
        let rgb = color.rgb
        return 0.299 * rgb.r + 0.587 * rgb.g + 0.114 * rgb.b > 0.7
    }
}

public enum ScreenshotAnnotationTransform {
    /// Rebase annotations into a new crop while keeping their screen-space geometry and size.
    /// Coordinates may fall outside 0…1; renderers are expected to clip to the crop.
    public static func rebase(
        _ annotations: [ScreenshotAnnotation],
        from oldSelection: ScreenshotRect,
        to newSelection: ScreenshotRect
    ) -> [ScreenshotAnnotation] {
        let old = oldSelection.standardized
        let new = newSelection.standardized
        guard old.width > 0, old.height > 0, new.width > 0, new.height > 0 else {
            return annotations
        }
        let sizeScale = min(old.width, old.height) / min(new.width, new.height)
        return annotations.map { annotation in
            func screenPoint(x: Double, y: Double) -> (x: Double, y: Double) {
                (
                    x: old.minX + x * old.width,
                    y: old.maxY - y * old.height
                )
            }
            func normalizedPoint(x: Double, y: Double) -> (x: Double, y: Double) {
                (
                    x: (x - new.minX) / new.width,
                    y: (new.maxY - y) / new.height
                )
            }

            let absoluteStart = screenPoint(x: annotation.startX, y: annotation.startY)
            let absoluteEnd = screenPoint(x: annotation.endX, y: annotation.endY)
            let rebasedStart = normalizedPoint(x: absoluteStart.x, y: absoluteStart.y)
            let rebasedEnd = normalizedPoint(x: absoluteEnd.x, y: absoluteEnd.y)
            var copy = annotation
            copy.startX = rebasedStart.x
            copy.startY = rebasedStart.y
            copy.endX = rebasedEnd.x
            copy.endY = rebasedEnd.y
            copy.points = annotation.points.map { point in
                let absolute = screenPoint(x: point.x, y: point.y)
                let rebased = normalizedPoint(x: absolute.x, y: absolute.y)
                return ScreenshotPoint(x: rebased.x, y: rebased.y)
            }
            copy.lineWidthNormalized = annotation.lineWidthNormalized * sizeScale
            copy.cornerRadiusNormalized = annotation.cornerRadiusNormalized * sizeScale
            return copy
        }
    }
}

public enum ScreenshotAnnotationHitTest {
    /// Hit-test threshold as a fraction of the shorter selection side (also used for stroke padding).
    public static let defaultNormalizedThreshold: Double = 0.02

    /// Returns the topmost annotation under a normalized top-left point, if any.
    /// `selectionAspect` (width / height) keeps curved arrows hit-tested on their drawn arc.
    public static func annotation(
        atX x: Double,
        y: Double,
        in annotations: [ScreenshotAnnotation],
        threshold: Double = defaultNormalizedThreshold,
        selectionAspect: Double = 1
    ) -> ScreenshotAnnotation? {
        for annotation in annotations.reversed() {
            if hits(annotation, x: x, y: y, threshold: threshold, selectionAspect: selectionAspect) {
                return annotation
            }
        }
        return nil
    }

    public static func hits(
        _ annotation: ScreenshotAnnotation,
        x: Double,
        y: Double,
        threshold: Double,
        selectionAspect: Double = 1
    ) -> Bool {
        switch annotation.kind {
        case .arrow where annotation.curvature != 0:
            let pad = max(threshold, annotation.lineWidthNormalized * 1.5)
            // 在宽高比一致的空间里取弧线采样点，再还原为归一化坐标。
            let aspect = selectionAspect.isFinite && selectionAspect > 0 ? selectionAspect : 1
            let points = ScreenshotCurvedArrowGeometry.samplePoints(
                startX: annotation.startX * aspect,
                startY: annotation.startY,
                endX: annotation.endX * aspect,
                endY: annotation.endY,
                curvature: annotation.curvature
            ).map { (x: $0.x / aspect, y: $0.y) }
            for index in 1..<points.count {
                let a = points[index - 1]
                let b = points[index]
                if distanceToSegment(px: x, py: y, x1: a.x, y1: a.y, x2: b.x, y2: b.y) <= pad {
                    return true
                }
            }
            return false
        case .pen:
            let pad = max(threshold, annotation.lineWidthNormalized * 1.5)
            return hitsPolyline(annotation.points, x: x, y: y, pad: pad)
        case .highlighter:
            if annotation.highlighterStyle == .rectangle {
                let pad = max(threshold * 0.5, 0.006)
                let minX = min(annotation.startX, annotation.endX)
                let maxX = max(annotation.startX, annotation.endX)
                let minY = min(annotation.startY, annotation.endY)
                let maxY = max(annotation.startY, annotation.endY)
                return x >= minX - pad && x <= maxX + pad && y >= minY - pad && y <= maxY + pad
            }
            let pad = max(threshold, annotation.lineWidthNormalized * 0.65)
            return hitsPolyline(annotation.points, x: x, y: y, pad: pad)
        case .stepStamp:
            let aspect = selectionAspect.isFinite && selectionAspect > 0 ? selectionAspect : 1
            let scaleX = aspect >= 1 ? aspect : 1
            let scaleY = aspect >= 1 ? 1 : 1 / aspect
            let dx = (x - annotation.startX) * scaleX
            let dy = (y - annotation.startY) * scaleY
            let hitRadius = max(threshold, annotation.lineWidthNormalized * 1.6 + 0.012)
            return (dx * dx + dy * dy).squareRoot() <= hitRadius
        case .ellipse:
            let pad = max(threshold, annotation.lineWidthNormalized * 1.5)
            let aspect = selectionAspect.isFinite && selectionAspect > 0 ? selectionAspect : 1
            let scaleX = aspect >= 1 ? aspect : 1
            let scaleY = aspect >= 1 ? 1 : 1 / aspect
            let cx = (annotation.startX + annotation.endX) * 0.5
            let cy = (annotation.startY + annotation.endY) * 0.5
            let rx = abs(annotation.endX - annotation.startX) * 0.5 * scaleX
            let ry = abs(annotation.endY - annotation.startY) * 0.5 * scaleY
            let px = (x - cx) * scaleX
            let py = (y - cy) * scaleY
            if rx < 1e-6 && ry < 1e-6 {
                return hypot(px, py) <= pad
            }
            if rx < pad * 1.5 || ry < pad * 1.5 {
                let nx = px / max(rx + pad, pad)
                let ny = py / max(ry + pad, pad)
                return nx * nx + ny * ny <= 1.0
            }
            let segments = 48
            var prevX = rx
            var prevY = 0.0
            for step in 1...segments {
                let angle = (Double(step) / Double(segments)) * (2.0 * .pi)
                let curX = rx * cos(angle)
                let curY = ry * sin(angle)
                if distanceToSegment(px: px, py: py, x1: prevX, y1: prevY, x2: curX, y2: curY) <= pad {
                    return true
                }
                prevX = curX
                prevY = curY
            }
            return false
        case .eraser:
            return false
        case .line, .arrow:
            let pad = max(threshold, annotation.lineWidthNormalized * 1.5)
            return distanceToSegment(
                px: x,
                py: y,
                x1: annotation.startX,
                y1: annotation.startY,
                x2: annotation.endX,
                y2: annotation.endY
            ) <= pad
        case .rectangle, .mosaic:
            let pad = max(threshold, annotation.lineWidthNormalized * 1.5)
            let minX = min(annotation.startX, annotation.endX)
            let maxX = max(annotation.startX, annotation.endX)
            let minY = min(annotation.startY, annotation.endY)
            let maxY = max(annotation.startY, annotation.endY)
            // Hit near the stroke (ring), not deep inside large rects.
            let outer = x >= minX - pad && x <= maxX + pad && y >= minY - pad && y <= maxY + pad
            let inner = x >= minX + pad && x <= maxX - pad && y >= minY + pad && y <= maxY - pad
            // Small rects: whole area is draggable.
            if maxX - minX < pad * 3 || maxY - minY < pad * 3 {
                return outer
            }
            return outer && !inner
        case .text:
            // Hit only slightly beyond the text box so drag doesn't steal large empty areas.
            let pad = max(0.003, annotation.lineWidthNormalized * 0.15)
            let minX = min(annotation.startX, annotation.endX)
            let maxX = max(annotation.startX, annotation.endX)
            let minY = min(annotation.startY, annotation.endY)
            let maxY = max(annotation.startY, annotation.endY)
            return x >= minX - pad && x <= maxX + pad && y >= minY - pad && y <= maxY + pad
        }
    }

    private static func distanceToSegment(
        px: Double,
        py: Double,
        x1: Double,
        y1: Double,
        x2: Double,
        y2: Double
    ) -> Double {
        let dx = x2 - x1
        let dy = y2 - y1
        let lengthSq = dx * dx + dy * dy
        if lengthSq < 1e-12 {
            let ex = px - x1
            let ey = py - y1
            return (ex * ex + ey * ey).squareRoot()
        }
        var t = ((px - x1) * dx + (py - y1) * dy) / lengthSq
        t = min(max(t, 0), 1)
        let projX = x1 + t * dx
        let projY = y1 + t * dy
        let ex = px - projX
        let ey = py - projY
        return (ex * ex + ey * ey).squareRoot()
    }

    private static func hitsPolyline(
        _ points: [ScreenshotPoint],
        x: Double,
        y: Double,
        pad: Double
    ) -> Bool {
        guard let first = points.first else { return false }
        if points.count == 1 {
            return distanceToSegment(px: x, py: y, x1: first.x, y1: first.y, x2: first.x, y2: first.y) <= pad
        }
        for index in 1..<points.count {
            let a = points[index - 1]
            let b = points[index]
            if distanceToSegment(px: x, py: y, x1: a.x, y1: a.y, x2: b.x, y2: b.y) <= pad {
                return true
            }
        }
        return false
    }
}

public enum ScreenshotSelectionMove {
    /// Move a selection rect by screen-point delta, keeping size and clamping inside bounds.
    public static func move(
        _ rect: ScreenshotRect,
        dx: Double,
        dy: Double,
        bounds: ScreenshotRect
    ) -> ScreenshotRect {
        let s = rect.standardized
        var next = ScreenshotRect(x: s.x + dx, y: s.y + dy, width: s.width, height: s.height)
        next = ScreenshotSelectionPolicy.clamp(next, to: bounds)
        // Preserve size if clamp shrank due to edge (re-clamp origin only).
        if abs(next.width - s.width) > 0.5 || abs(next.height - s.height) > 0.5 {
            let x = min(max(s.x + dx, bounds.minX), bounds.maxX - s.width)
            let y = min(max(s.y + dy, bounds.minY), bounds.maxY - s.height)
            next = ScreenshotRect(x: x, y: y, width: s.width, height: s.height)
        }
        return next
    }
}

public enum ScreenshotResizeHandle: String, CaseIterable, Equatable, Hashable, Sendable {
    case top
    case bottom
    case left
    case right
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
}

public enum ScreenshotSelectionResize {
    /// Find one of the eight resize targets around a crop. Corners take precedence over sides.
    public static func handle(
        atX x: Double,
        y: Double,
        in rect: ScreenshotRect,
        tolerance: Double = 8,
        bounds: ScreenshotRect? = nil,
        cornerTolerance: Double = 11,
        screenEdgeTolerance: Double = 12
    ) -> ScreenshotResizeHandle? {
        let selection = rect.standardized
        let limit = bounds?.standardized

        let leftTol = (limit != nil && abs(selection.minX - limit!.minX) <= 2) ? screenEdgeTolerance : tolerance
        let rightTol = (limit != nil && abs(selection.maxX - limit!.maxX) <= 2) ? screenEdgeTolerance : tolerance
        let bottomTol = (limit != nil && abs(selection.minY - limit!.minY) <= 2) ? screenEdgeTolerance : tolerance
        let topTol = (limit != nil && abs(selection.maxY - limit!.maxY) <= 2) ? screenEdgeTolerance : tolerance

        // Corners take precedence over edges, using Euclidean distance as tie-breaker on small crops.
        let corners: [(ScreenshotResizeHandle, Double, Double, Double, Double)] = [
            (.topLeft, selection.minX, selection.maxY, max(cornerTolerance, leftTol), max(cornerTolerance, topTol)),
            (.topRight, selection.maxX, selection.maxY, max(cornerTolerance, rightTol), max(cornerTolerance, topTol)),
            (.bottomLeft, selection.minX, selection.minY, max(cornerTolerance, leftTol), max(cornerTolerance, bottomTol)),
            (.bottomRight, selection.maxX, selection.minY, max(cornerTolerance, rightTol), max(cornerTolerance, bottomTol)),
        ]
        var bestCorner: (handle: ScreenshotResizeHandle, dist: Double)?
        for (handle, cx, cy, tx, ty) in corners {
            guard abs(x - cx) <= tx, abs(y - cy) <= ty else { continue }
            let dist = hypot(x - cx, y - cy)
            if bestCorner == nil || dist < bestCorner!.dist {
                bestCorner = (handle, dist)
            }
        }
        if let bestCorner {
            return bestCorner.handle
        }

        let withinX = x >= selection.minX - leftTol && x <= selection.maxX + rightTol
        let withinY = y >= selection.minY - bottomTol && y <= selection.maxY + topTol
        guard withinX, withinY else { return nil }

        let edges: [(ScreenshotResizeHandle, Double, Double)] = [
            (.top, abs(y - selection.maxY), topTol),
            (.bottom, abs(y - selection.minY), bottomTol),
            (.left, abs(x - selection.minX), leftTol),
            (.right, abs(x - selection.maxX), rightTol),
        ]
        var bestEdge: (handle: ScreenshotResizeHandle, dist: Double)?
        for (handle, dist, tol) in edges where dist <= tol {
            if bestEdge == nil || dist < bestEdge!.dist {
                bestEdge = (handle, dist)
            }
        }
        return bestEdge?.handle
    }

    /// Move only the edge(s) represented by `handle`, keeping the opposite edge/corner fixed.
    public static func resize(
        _ rect: ScreenshotRect,
        handle: ScreenshotResizeHandle,
        toX x: Double,
        y: Double,
        bounds: ScreenshotRect,
        minimumSide: Double = ScreenshotSelectionPolicy.minimumSide
    ) -> ScreenshotRect {
        let selection = rect.standardized
        let limit = bounds.standardized
        let minimumWidth = min(max(0, minimumSide), limit.width)
        let minimumHeight = min(max(0, minimumSide), limit.height)
        var minX = selection.minX
        var maxX = selection.maxX
        var minY = selection.minY
        var maxY = selection.maxY

        switch handle {
        case .left, .topLeft, .bottomLeft:
            minX = min(max(x, limit.minX), maxX - minimumWidth)
        case .right, .topRight, .bottomRight:
            maxX = max(min(x, limit.maxX), minX + minimumWidth)
        case .top, .bottom:
            break
        }

        switch handle {
        case .bottom, .bottomLeft, .bottomRight:
            minY = min(max(y, limit.minY), maxY - minimumHeight)
        case .top, .topLeft, .topRight:
            maxY = max(min(y, limit.maxY), minY + minimumHeight)
        case .left, .right:
            break
        }

        return ScreenshotRect(
            x: minX,
            y: minY,
            width: maxX - minX,
            height: maxY - minY
        )
    }
}

public enum ScreenshotToolbarDock: Equatable, Sendable {
    case below
    case above
    case insideBottom
    case manual
}

/// Smart 3-tier placement and manual clamping for the screenshot annotation toolbar
/// in top-left-origin canvas coordinates (Y increases downward).
public struct ScreenshotToolbarPlacement: Sendable {
    public static let screenMargin: Double = 12
    public static let selectionGap: Double = 10
    public static let bottomEdgeSafeMargin: Double = 26

    public struct Result: Equatable, Sendable {
        public let centerX: Double
        public let centerY: Double
        public let dock: ScreenshotToolbarDock
        public let frame: ScreenshotRect

        public init(centerX: Double, centerY: Double, dock: ScreenshotToolbarDock, frame: ScreenshotRect) {
            self.centerX = centerX
            self.centerY = centerY
            self.dock = dock
            self.frame = frame
        }
    }

    public static func fitWidth(
        contentWidth: Double,
        minimumWidth: Double,
        screenWidth: Double,
        screenMargin: Double = screenMargin
    ) -> Double {
        let available = max(1, screenWidth - screenMargin * 2)
        return min(max(contentWidth, minimumWidth), available)
    }

    public static func clampCenter(
        x: Double,
        y: Double,
        toolbarWidth: Double,
        toolbarHeight: Double,
        canvasWidth: Double,
        canvasHeight: Double,
        screenMargin: Double = screenMargin
    ) -> (x: Double, y: Double) {
        let halfW = toolbarWidth / 2
        let minX = screenMargin + halfW
        let maxX = canvasWidth - screenMargin - halfW
        let clampedX = minX <= maxX ? min(max(x, minX), maxX) : canvasWidth / 2

        let halfH = toolbarHeight / 2
        let minY = screenMargin + halfH
        let maxY = canvasHeight - screenMargin - halfH
        let clampedY = minY <= maxY ? min(max(y, minY), maxY) : canvasHeight / 2

        return (clampedX, clampedY)
    }

    public static func resolve(
        selection: ScreenshotRect,
        previewPadding: Double,
        topInset: Double? = nil,
        bottomInset: Double? = nil,
        toolbarWidth: Double,
        toolbarHeight: Double,
        canvasWidth: Double,
        canvasHeight: Double,
        manualCenter: (x: Double, y: Double)? = nil
    ) -> Result {
        if let manual = manualCenter {
            let clamped = clampCenter(
                x: manual.x,
                y: manual.y,
                toolbarWidth: toolbarWidth,
                toolbarHeight: toolbarHeight,
                canvasWidth: canvasWidth,
                canvasHeight: canvasHeight
            )
            let frame = ScreenshotRect(
                x: clamped.x - toolbarWidth / 2,
                y: clamped.y - toolbarHeight / 2,
                width: toolbarWidth,
                height: toolbarHeight
            )
            return Result(centerX: clamped.x, centerY: clamped.y, dock: .manual, frame: frame)
        }

        let sel = selection.standardized
        let autoX = clampCenter(
            x: sel.midX,
            y: 0,
            toolbarWidth: toolbarWidth,
            toolbarHeight: toolbarHeight,
            canvasWidth: canvasWidth,
            canvasHeight: canvasHeight
        ).x
        let outerTop = sel.minY - (topInset ?? previewPadding)
        let outerBottom = sel.maxY + (bottomInset ?? previewPadding)

        // Tier 1: outside below selection.
        let belowTop = outerBottom + selectionGap
        if belowTop + toolbarHeight <= canvasHeight - screenMargin {
            let cy = clampCenter(
                x: autoX,
                y: belowTop + toolbarHeight / 2,
                toolbarWidth: toolbarWidth,
                toolbarHeight: toolbarHeight,
                canvasWidth: canvasWidth,
                canvasHeight: canvasHeight
            ).y
            let frame = ScreenshotRect(
                x: autoX - toolbarWidth / 2,
                y: cy - toolbarHeight / 2,
                width: toolbarWidth,
                height: toolbarHeight
            )
            return Result(centerX: autoX, centerY: cy, dock: .below, frame: frame)
        }

        // Tier 2: outside above selection.
        let aboveTop = outerTop - selectionGap - toolbarHeight
        if aboveTop >= screenMargin {
            let cy = clampCenter(
                x: autoX,
                y: aboveTop + toolbarHeight / 2,
                toolbarWidth: toolbarWidth,
                toolbarHeight: toolbarHeight,
                canvasWidth: canvasWidth,
                canvasHeight: canvasHeight
            ).y
            let frame = ScreenshotRect(
                x: autoX - toolbarWidth / 2,
                y: cy - toolbarHeight / 2,
                width: toolbarWidth,
                height: toolbarHeight
            )
            return Result(centerX: autoX, centerY: cy, dock: .above, frame: frame)
        }

        // Tier 3: inside bottom with a safe bottom channel so the bottom crop edge & handle stay accessible.
        let safeBottomLimit = max(screenMargin + toolbarHeight, canvasHeight - bottomEdgeSafeMargin)
        let targetBottom = min(sel.maxY - bottomEdgeSafeMargin, safeBottomLimit)
        let rawCenterY = targetBottom - toolbarHeight / 2
        let clamped = clampCenter(
            x: autoX,
            y: rawCenterY,
            toolbarWidth: toolbarWidth,
            toolbarHeight: toolbarHeight,
            canvasWidth: canvasWidth,
            canvasHeight: canvasHeight
        )
        let frame = ScreenshotRect(
            x: clamped.x - toolbarWidth / 2,
            y: clamped.y - toolbarHeight / 2,
            width: toolbarWidth,
            height: toolbarHeight
        )
        return Result(centerX: clamped.x, centerY: clamped.y, dock: .insideBottom, frame: frame)
    }

    public static func sizeBadgeCenter(
        selection: ScreenshotRect,
        previewPadding: Double,
        topInset: Double? = nil,
        badgeWidth: Double,
        badgeHeight: Double,
        toolbarFrame: ScreenshotRect?,
        canvasWidth: Double,
        canvasHeight: Double
    ) -> (x: Double, y: Double) {
        let sel = selection.standardized
        let minCenterX = badgeWidth / 2 + 8
        let maxCenterX = max(minCenterX, canvasWidth - badgeWidth / 2 - 8)
        let minCenterY = badgeHeight / 2 + 8
        let maxCenterY = max(minCenterY, canvasHeight - badgeHeight / 2 - 8)

        let defaultX = min(max(sel.midX, minCenterX), maxCenterX)
        let defaultY = max(14, sel.minY - (topInset ?? previewPadding) - 16)

        guard let toolbarFrame else {
            return (defaultX, defaultY)
        }

        func inflated(_ cx: Double, _ cy: Double) -> ScreenshotRect {
            let pad = 4.0
            return ScreenshotRect(
                x: cx - badgeWidth / 2 - pad,
                y: cy - badgeHeight / 2 - pad,
                width: badgeWidth + pad * 2,
                height: badgeHeight + pad * 2
            )
        }

        if inflated(defaultX, defaultY).intersection(with: toolbarFrame) == nil {
            return (defaultX, defaultY)
        }

        let insideY = min(max(sel.minY + 10 + badgeHeight / 2, minCenterY), maxCenterY)
        let insideLeftX = min(max(sel.minX + 10 + badgeWidth / 2, minCenterX), maxCenterX)
        if inflated(insideLeftX, insideY).intersection(with: toolbarFrame) == nil {
            return (insideLeftX, insideY)
        }

        let insideRightX = min(max(sel.maxX - 10 - badgeWidth / 2, minCenterX), maxCenterX)
        if inflated(insideRightX, insideY).intersection(with: toolbarFrame) == nil {
            return (insideRightX, insideY)
        }

        return (insideLeftX, insideY)
    }

    public static func shouldDimDuringInteraction(
        toolbarFrame: ScreenshotRect,
        selection: ScreenshotRect,
        isInteracting: Bool
    ) -> Bool {
        guard isInteracting, toolbarFrame.width > 0, toolbarFrame.height > 0 else {
            return false
        }
        return toolbarFrame.standardized.intersection(with: selection.standardized) != nil
    }
}

public enum ScreenshotScreenMapping {
    /// Map a crop between display frames using independent normalized X/Y coordinates.
    public static func map(
        _ rect: ScreenshotRect,
        from sourceFrame: ScreenshotRect,
        to targetFrame: ScreenshotRect
    ) -> ScreenshotRect {
        let source = sourceFrame.standardized
        let target = targetFrame.standardized
        guard source.width > 0, source.height > 0 else {
            return ScreenshotSelectionPolicy.clamp(rect, to: target)
        }
        let selection = rect.standardized
        return ScreenshotRect(
            x: target.minX + ((selection.minX - source.minX) / source.width) * target.width,
            y: target.minY + ((selection.minY - source.minY) / source.height) * target.height,
            width: (selection.width / source.width) * target.width,
            height: (selection.height / source.height) * target.height
        )
    }
}

/// Axis-aligned rect in a shared coordinate space (screen points or normalized).
public struct ScreenshotRect: Equatable, Sendable, Codable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var minX: Double { min(x, x + width) }
    public var maxX: Double { max(x, x + width) }
    public var minY: Double { min(y, y + height) }
    public var maxY: Double { max(y, y + height) }
    public var midX: Double { (minX + maxX) / 2 }
    public var midY: Double { (minY + maxY) / 2 }
    public var area: Double { abs(width) * abs(height) }

    public func contains(x px: Double, y py: Double) -> Bool {
        px >= minX && px < maxX && py >= minY && py < maxY
    }

    public func intersection(with other: ScreenshotRect) -> ScreenshotRect? {
        let ix = max(minX, other.minX)
        let iy = max(minY, other.minY)
        let ax = min(maxX, other.maxX)
        let ay = min(maxY, other.maxY)
        let w = ax - ix
        let h = ay - iy
        guard w > 0, h > 0 else { return nil }
        return ScreenshotRect(x: ix, y: iy, width: w, height: h)
    }

    /// Normalize negative width/height into a positive rect.
    public var standardized: ScreenshotRect {
        ScreenshotRect(x: minX, y: minY, width: abs(width), height: abs(height))
    }
}

public enum ScreenshotSelectionPolicy {
    public static let minimumSide: Double = 4

    public static func isValidSelection(_ rect: ScreenshotRect) -> Bool {
        let s = rect.standardized
        return s.width >= minimumSide && s.height >= minimumSide
    }

    /// Clamp a rect so it stays fully inside `bounds`.
    public static func clamp(_ rect: ScreenshotRect, to bounds: ScreenshotRect) -> ScreenshotRect {
        let s = rect.standardized
        var x = max(bounds.minX, min(s.x, bounds.maxX))
        var y = max(bounds.minY, min(s.y, bounds.maxY))
        var w = min(s.width, bounds.maxX - x)
        var h = min(s.height, bounds.maxY - y)
        if x + w > bounds.maxX {
            w = max(0, bounds.maxX - x)
        }
        if y + h > bounds.maxY {
            h = max(0, bounds.maxY - y)
        }
        // If overflowed only on origin, shift back.
        if w < s.width {
            x = max(bounds.minX, bounds.maxX - s.width)
            w = min(s.width, bounds.maxX - x)
        }
        if h < s.height {
            y = max(bounds.minY, bounds.maxY - s.height)
            h = min(s.height, bounds.maxY - y)
        }
        return ScreenshotRect(x: x, y: y, width: max(0, w), height: max(0, h))
    }

    /// Build a rect from two corner points, clamped to bounds.
    public static func rect(from start: (x: Double, y: Double), to end: (x: Double, y: Double), bounds: ScreenshotRect) -> ScreenshotRect {
        let raw = ScreenshotRect(
            x: start.x,
            y: start.y,
            width: end.x - start.x,
            height: end.y - start.y
        ).standardized
        return clamp(raw, to: bounds)
    }
}

public enum ScreenshotWindowHitTest {
    /// Windows are ordered front-to-back; first match wins.
    public static func windowUnderPoint(
        x: Double,
        y: Double,
        windows: [ScreenshotRect]
    ) -> ScreenshotRect? {
        windows.first { $0.contains(x: x, y: y) }
    }

    public static func shouldIncludeCandidateWindow(
        windowID: UInt32,
        ownerPID: Int32,
        ownPID: Int32,
        layer: Int,
        snappableSelfWindowIDs: Set<UInt32>,
        excludedWindowIDs: Set<UInt32> = [],
        allowSelfSnap: Bool = false,
        maxSelfSnapLayer: Int = 0
    ) -> Bool {
        if excludedWindowIDs.contains(windowID) {
            return false
        }
        if ownerPID != ownPID {
            return layer == 0
        }
        if layer == 0 && snappableSelfWindowIDs.contains(windowID) {
            return true
        }
        return allowSelfSnap && layer <= maxSelfSnapLayer
    }
}

public enum ScreenshotHoverTargetKind: Equatable, Sendable {
    case element
    case window
    case fullScreen

    public var displayName: String {
        switch self {
        case .element: L("元素", "Element")
        case .window: L("窗口", "Window")
        case .fullScreen: L("全屏", "Full Screen")
        }
    }
}

public struct ScreenshotHoverTarget: Equatable, Sendable {
    public let rect: ScreenshotRect
    public let kind: ScreenshotHoverTargetKind

    public init(rect: ScreenshotRect, kind: ScreenshotHoverTargetKind) {
        self.rect = rect
        self.kind = kind
    }
}

public enum ScreenshotHoverPolicy {
    public static func resolve(
        element: ScreenshotRect?,
        window: ScreenshotRect?,
        screenBounds: ScreenshotRect
    ) -> ScreenshotHoverTarget? {
        if let element, ScreenshotSelectionPolicy.isValidSelection(element) {
            return ScreenshotHoverTarget(rect: element.standardized, kind: .element)
        }
        if let window, ScreenshotSelectionPolicy.isValidSelection(window) {
            return ScreenshotHoverTarget(rect: window.standardized, kind: .window)
        }
        if ScreenshotSelectionPolicy.isValidSelection(screenBounds) {
            return ScreenshotHoverTarget(rect: screenBounds.standardized, kind: .fullScreen)
        }
        return nil
    }

    public static func cornerRadius(for kind: ScreenshotHoverTargetKind) -> Double {
        switch kind {
        case .element:
            return 2
        case .window, .fullScreen:
            return 0
        }
    }
}

/// Pure analytical critically-damped spring morph engine for hover snap targets.
public struct ScreenshotSnapMorph: Equatable, Sendable {
    public struct Sample: Equatable, Sendable {
        public let rect: ScreenshotRect
        public let cornerRadius: Double
        public let settled: Bool

        public init(rect: ScreenshotRect, cornerRadius: Double, settled: Bool) {
            self.rect = rect
            self.cornerRadius = cornerRadius
            self.settled = settled
        }
    }

    private struct Channel: Equatable, Sendable {
        var start: Double
        var velocity: Double
        var target: Double

        func evaluate(dt: Double, omega: Double) -> (position: Double, velocity: Double) {
            let x0 = start - target
            let v0 = velocity
            let decay = exp(-omega * dt)
            let c2 = v0 + omega * x0
            let x = (x0 + c2 * dt) * decay
            let v = (v0 - omega * c2 * dt) * decay
            return (target + x, v)
        }
    }

    private struct State: Equatable, Sendable {
        var x: Channel
        var y: Channel
        var width: Channel
        var height: Channel
        var cornerRadius: Channel
        var startTime: Double
        var settled: Bool
    }

    public static let response: Double = 0.11
    public static let omega: Double = 2 * .pi / response
    public static let maximumSettleDuration: Double = 0.22
    public static let positionEpsilon: Double = 0.25
    public static let velocityEpsilon: Double = 1.0
    private static let targetEqualityEpsilon: Double = 0.01

    private var state: State?

    public init() {}

    public mutating func setTarget(
        _ target: ScreenshotHoverTarget,
        at time: Double,
        reduceMotion: Bool
    ) {
        let targetRect = target.rect.standardized
        let targetRadius = ScreenshotHoverPolicy.cornerRadius(for: target.kind)

        guard let current = state, !reduceMotion else {
            state = State(
                x: Channel(start: targetRect.x, velocity: 0, target: targetRect.x),
                y: Channel(start: targetRect.y, velocity: 0, target: targetRect.y),
                width: Channel(start: targetRect.width, velocity: 0, target: targetRect.width),
                height: Channel(start: targetRect.height, velocity: 0, target: targetRect.height),
                cornerRadius: Channel(start: targetRadius, velocity: 0, target: targetRadius),
                startTime: time,
                settled: true
            )
            return
        }

        if abs(current.x.target - targetRect.x) <= Self.targetEqualityEpsilon,
           abs(current.y.target - targetRect.y) <= Self.targetEqualityEpsilon,
           abs(current.width.target - targetRect.width) <= Self.targetEqualityEpsilon,
           abs(current.height.target - targetRect.height) <= Self.targetEqualityEpsilon,
           abs(current.cornerRadius.target - targetRadius) <= Self.targetEqualityEpsilon {
            return
        }

        let dt = max(0, time - current.startTime)
        let currentSettled = current.settled || dt >= Self.maximumSettleDuration

        func retarget(_ channel: Channel, to newTarget: Double) -> Channel {
            if currentSettled {
                return Channel(start: channel.target, velocity: 0, target: newTarget)
            }
            let evaluated = channel.evaluate(dt: dt, omega: Self.omega)
            return Channel(start: evaluated.position, velocity: evaluated.velocity, target: newTarget)
        }

        let nextX = retarget(current.x, to: targetRect.x)
        let nextY = retarget(current.y, to: targetRect.y)
        let nextWidth = retarget(current.width, to: targetRect.width)
        let nextHeight = retarget(current.height, to: targetRect.height)
        let nextRadius = retarget(current.cornerRadius, to: targetRadius)

        let alreadySettled =
            abs(nextX.start - nextX.target) < Self.positionEpsilon && abs(nextX.velocity) < Self.velocityEpsilon &&
            abs(nextY.start - nextY.target) < Self.positionEpsilon && abs(nextY.velocity) < Self.velocityEpsilon &&
            abs(nextWidth.start - nextWidth.target) < Self.positionEpsilon && abs(nextWidth.velocity) < Self.velocityEpsilon &&
            abs(nextHeight.start - nextHeight.target) < Self.positionEpsilon && abs(nextHeight.velocity) < Self.velocityEpsilon &&
            abs(nextRadius.start - nextRadius.target) < Self.positionEpsilon && abs(nextRadius.velocity) < Self.velocityEpsilon

        state = State(
            x: nextX,
            y: nextY,
            width: nextWidth,
            height: nextHeight,
            cornerRadius: nextRadius,
            startTime: time,
            settled: alreadySettled
        )
    }

    public func evaluate(at time: Double) -> Sample? {
        guard let state else { return nil }

        let targetSample = Sample(
            rect: ScreenshotRect(
                x: state.x.target,
                y: state.y.target,
                width: state.width.target,
                height: state.height.target
            ),
            cornerRadius: state.cornerRadius.target,
            settled: true
        )

        if state.settled {
            return targetSample
        }

        let dt = max(0, time - state.startTime)
        if dt >= Self.maximumSettleDuration {
            return targetSample
        }

        let ex = state.x.evaluate(dt: dt, omega: Self.omega)
        let ey = state.y.evaluate(dt: dt, omega: Self.omega)
        let ew = state.width.evaluate(dt: dt, omega: Self.omega)
        let eh = state.height.evaluate(dt: dt, omega: Self.omega)
        let er = state.cornerRadius.evaluate(dt: dt, omega: Self.omega)

        let isSettled =
            abs(ex.position - state.x.target) < Self.positionEpsilon && abs(ex.velocity) < Self.velocityEpsilon &&
            abs(ey.position - state.y.target) < Self.positionEpsilon && abs(ey.velocity) < Self.velocityEpsilon &&
            abs(ew.position - state.width.target) < Self.positionEpsilon && abs(ew.velocity) < Self.velocityEpsilon &&
            abs(eh.position - state.height.target) < Self.positionEpsilon && abs(eh.velocity) < Self.velocityEpsilon &&
            abs(er.position - state.cornerRadius.target) < Self.positionEpsilon && abs(er.velocity) < Self.velocityEpsilon

        if isSettled {
            return targetSample
        }

        return Sample(
            rect: ScreenshotRect(
                x: ex.position,
                y: ey.position,
                width: max(0, ew.position),
                height: max(0, eh.position)
            ),
            cornerRadius: max(0, er.position),
            settled: false
        )
    }

    public mutating func reset() {
        state = nil
    }
}

/// Ordered hierarchy of snap targets under a screen point (smallest element → containers → window → full screen).
public struct ScreenshotSnapHierarchy: Equatable, Sendable {
    public let levels: [ScreenshotHoverTarget]
    public private(set) var selectedIndex: Int

    public static let empty = ScreenshotSnapHierarchy(levels: [], selectedIndex: 0)

    public init(levels: [ScreenshotHoverTarget], selectedIndex: Int = 0) {
        self.levels = levels
        if levels.isEmpty {
            self.selectedIndex = 0
        } else {
            self.selectedIndex = min(max(selectedIndex, 0), levels.count - 1)
        }
    }

    public var count: Int { levels.count }

    public var current: ScreenshotHoverTarget? {
        guard levels.indices.contains(selectedIndex) else { return nil }
        return levels[selectedIndex]
    }

    public mutating func step(by delta: Int) -> Bool {
        guard !levels.isEmpty, delta != 0 else { return false }
        let next = min(max(selectedIndex + delta, 0), levels.count - 1)
        guard next != selectedIndex else { return false }
        selectedIndex = next
        return true
    }

    public static func build(
        candidates: [ScreenshotUIElementPolicy.Candidate],
        preferredRect: ScreenshotRect?,
        windowRect: ScreenshotRect?,
        screenBounds: ScreenshotRect
    ) -> ScreenshotSnapHierarchy {
        let validScreen: ScreenshotRect? = ScreenshotSelectionPolicy.isValidSelection(screenBounds)
            ? screenBounds.standardized
            : nil

        let validWindow: ScreenshotRect? = {
            guard let windowRect else { return nil }
            let clipped = validScreen.flatMap { windowRect.standardized.intersection(with: $0) }
                ?? windowRect.standardized
            return ScreenshotSelectionPolicy.isValidSelection(clipped) ? clipped.standardized : nil
        }()

        let validPreferred: ScreenshotRect? = {
            guard let preferredRect else { return nil }
            var rect = preferredRect.standardized
            if let validScreen {
                guard let clipped = rect.intersection(with: validScreen) else { return nil }
                rect = clipped.standardized
            }
            if let validWindow {
                guard let clipped = rect.intersection(with: validWindow) else { return nil }
                rect = clipped.standardized
            }
            return ScreenshotSelectionPolicy.isValidSelection(rect) ? rect : nil
        }()

        struct Entry {
            let target: ScreenshotHoverTarget
            let isPreferredRole: Bool
            let matchesPreferred: Bool

            var kindPriority: Int {
                switch target.kind {
                case .element: 1
                case .window: 2
                case .fullScreen: 3
                }
            }

            var perimeter: Double {
                2 * (target.rect.width + target.rect.height)
            }
        }

        func rectsMatch(_ a: ScreenshotRect, _ b: ScreenshotRect) -> Bool {
            max(
                abs(a.minX - b.minX),
                abs(a.minY - b.minY),
                abs(a.maxX - b.maxX),
                abs(a.maxY - b.maxY)
            ) <= 0.01
        }

        func areVisuallyDuplicates(_ a: ScreenshotRect, _ b: ScreenshotRect) -> Bool {
            let maxEdgeDiff = max(
                abs(a.minX - b.minX),
                abs(a.minY - b.minY),
                abs(a.maxX - b.maxX),
                abs(a.maxY - b.maxY)
            )
            if maxEdgeDiff <= 4.0 {
                return true
            }
            let (smaller, larger) = a.area <= b.area ? (a, b) : (b, a)
            guard larger.area > 0 else { return false }
            let contained =
                smaller.minX >= larger.minX - 2.0 &&
                smaller.minY >= larger.minY - 2.0 &&
                smaller.maxX <= larger.maxX + 2.0 &&
                smaller.maxY <= larger.maxY + 2.0
            return contained && (smaller.area / larger.area) >= 0.94
        }

        func preferredEntry(_ existing: Entry, _ incoming: Entry) -> Entry {
            if incoming.kindPriority != existing.kindPriority {
                return incoming.kindPriority > existing.kindPriority ? incoming : existing
            }
            if existing.target.kind == .element, incoming.target.kind == .element {
                if existing.matchesPreferred != incoming.matchesPreferred {
                    return incoming.matchesPreferred ? incoming : existing
                }
                return incoming.target.rect.area >= existing.target.rect.area ? incoming : existing
            }
            return incoming.target.rect.area >= existing.target.rect.area ? incoming : existing
        }

        var elementEntries: [Entry] = []
        elementEntries.reserveCapacity(candidates.count)
        for candidate in candidates {
            var rect = candidate.rect.standardized
            if let validScreen {
                guard let clipped = rect.intersection(with: validScreen) else { continue }
                rect = clipped.standardized
            }
            if let validWindow {
                guard let clipped = rect.intersection(with: validWindow) else { continue }
                rect = clipped.standardized
            }
            guard ScreenshotSelectionPolicy.isValidSelection(rect) else { continue }
            let matchesPreferred = validPreferred.map { rectsMatch(rect, $0) } ?? false
            elementEntries.append(
                Entry(
                    target: ScreenshotHoverTarget(rect: rect, kind: .element),
                    isPreferredRole: ScreenshotUIElementPolicy.isPreferredRole(candidate.role),
                    matchesPreferred: matchesPreferred
                )
            )
        }

        elementEntries.sort { lhs, rhs in
            if lhs.target.rect.area != rhs.target.rect.area {
                return lhs.target.rect.area < rhs.target.rect.area
            }
            if lhs.perimeter != rhs.perimeter {
                return lhs.perimeter < rhs.perimeter
            }
            if lhs.isPreferredRole != rhs.isPreferredRole {
                return lhs.isPreferredRole
            }
            return lhs.matchesPreferred && !rhs.matchesPreferred
        }

        var orderedEntries = elementEntries
        if let validWindow {
            orderedEntries.append(
                Entry(
                    target: ScreenshotHoverTarget(rect: validWindow, kind: .window),
                    isPreferredRole: false,
                    matchesPreferred: false
                )
            )
        }
        if let validScreen {
            orderedEntries.append(
                Entry(
                    target: ScreenshotHoverTarget(rect: validScreen, kind: .fullScreen),
                    isPreferredRole: false,
                    matchesPreferred: false
                )
            )
        }

        var deduplicated: [Entry] = []
        deduplicated.reserveCapacity(orderedEntries.count)
        for entry in orderedEntries {
            if let dupIndex = deduplicated.firstIndex(where: {
                areVisuallyDuplicates($0.target.rect, entry.target.rect)
            }) {
                deduplicated[dupIndex] = preferredEntry(deduplicated[dupIndex], entry)
            } else {
                deduplicated.append(entry)
            }
        }

        deduplicated.sort { lhs, rhs in
            if lhs.target.kind == .fullScreen || rhs.target.kind == .fullScreen {
                return lhs.target.kind != .fullScreen
            }
            if lhs.target.rect.area != rhs.target.rect.area {
                return lhs.target.rect.area < rhs.target.rect.area
            }
            if lhs.kindPriority != rhs.kindPriority {
                return lhs.kindPriority < rhs.kindPriority
            }
            return lhs.perimeter < rhs.perimeter
        }

        guard !deduplicated.isEmpty else {
            return .empty
        }

        let initialIndex: Int
        if let preferredIdx = deduplicated.firstIndex(where: { $0.matchesPreferred }) {
            initialIndex = preferredIdx
        } else if let windowIdx = deduplicated.lastIndex(where: { $0.target.kind == .window }) {
            initialIndex = windowIdx
        } else {
            initialIndex = deduplicated.count - 1
        }

        return ScreenshotSnapHierarchy(
            levels: deduplicated.map(\.target),
            selectedIndex: initialIndex
        )
    }
}

/// Accumulates trackpad/mouse scroll wheel deltas into discrete hierarchy steps.
public struct ScreenshotSnapScrollAccumulator: Equatable, Sendable {
    public static let preciseThreshold: Double = 24.0
    public static let resetIdleSeconds: Double = 0.25

    private var accumulated: Double = 0
    private var lastEventTime: Double?

    public init() {}

    public mutating func consume(
        deltaY: Double,
        isDirectionInverted: Bool,
        isPrecise: Bool,
        isMomentum: Bool,
        now: Double
    ) -> Int {
        guard !isMomentum else { return 0 }
        let physicalDelta = isDirectionInverted ? -deltaY : deltaY
        guard physicalDelta != 0 else { return 0 }

        if !isPrecise {
            reset()
            return physicalDelta > 0 ? 1 : -1
        }

        if let lastEventTime, (now - lastEventTime) > Self.resetIdleSeconds {
            accumulated = 0
        }
        if (accumulated > 0 && physicalDelta < 0) || (accumulated < 0 && physicalDelta > 0) {
            accumulated = 0
        }
        lastEventTime = now
        accumulated += physicalDelta

        let rawSteps = Int(accumulated / Self.preciseThreshold)
        let emitted = min(max(rawSteps, -2), 2)
        if emitted != 0 {
            accumulated -= Double(emitted) * Self.preciseThreshold
        }
        return emitted
    }

    public mutating func reset() {
        accumulated = 0
        lastEventTime = nil
    }
}

// MARK: - Recent region memory

public struct ScreenshotScreenSnapshot: Codable, Equatable, Sendable {
    public var imageFileName: String
    public var screenFrame: ScreenshotRect
    public var displayUUID: String?
    public var annotations: [ScreenshotAnnotation]

    public init(
        imageFileName: String,
        screenFrame: ScreenshotRect,
        displayUUID: String?,
        annotations: [ScreenshotAnnotation]
    ) {
        self.imageFileName = imageFileName
        self.screenFrame = screenFrame.standardized
        self.displayUUID = displayUUID
        self.annotations = annotations
    }
}

public struct ScreenshotRegionMemoryEntry: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var selection: ScreenshotRect
    public var snapshot: ScreenshotScreenSnapshot?

    public init(
        id: String = UUID().uuidString,
        selection: ScreenshotRect,
        snapshot: ScreenshotScreenSnapshot? = nil
    ) {
        self.id = id
        self.selection = selection.standardized
        self.snapshot = snapshot
    }
}

/// Newest-first list of past crop entries for quick restore while selecting.
/// `regions` remains encoded for rollback compatibility with older PastePlus builds.
public struct ScreenshotRegionMemory: Codable, Equatable, Sendable {
    public static let capacity = 5
    public static let empty = ScreenshotRegionMemory()

    public private(set) var entries: [ScreenshotRegionMemoryEntry]

    public var regions: [ScreenshotRect] {
        get { entries.map(\.selection) }
        set { self = ScreenshotRegionMemory(regions: newValue) }
    }

    private enum CodingKeys: String, CodingKey {
        case entries
        case regions
    }

    public init(regions: [ScreenshotRect] = []) {
        entries = Array(regions.prefix(Self.capacity).enumerated()).compactMap { index, rect in
            let selection = rect.standardized
            guard ScreenshotSelectionPolicy.isValidSelection(selection) else { return nil }
            return ScreenshotRegionMemoryEntry(
                id: Self.legacyID(index: index, selection: selection),
                selection: selection
            )
        }
    }

    public init(entries: [ScreenshotRegionMemoryEntry]) {
        self.entries = Array(
            entries
                .filter { ScreenshotSelectionPolicy.isValidSelection($0.selection) }
                .prefix(Self.capacity)
        )
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let decodedEntries = try container.decodeIfPresent(
            [ScreenshotRegionMemoryEntry].self,
            forKey: .entries
        ) {
            self.init(entries: decodedEntries)
        } else {
            self.init(regions: try container.decodeIfPresent([ScreenshotRect].self, forKey: .regions) ?? [])
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(entries, forKey: .entries)
        try container.encode(regions, forKey: .regions)
    }

    /// Remember or promote a selection. Returns snapshot files no longer referenced by memory.
    @discardableResult
    public mutating func remember(_ rect: ScreenshotRect) -> [String] {
        let s = rect.standardized
        guard ScreenshotSelectionPolicy.isValidSelection(s) else { return [] }
        if entries.first?.selection == s { return [] }

        let existing = entries.first { $0.selection == s }
            ?? ScreenshotRegionMemoryEntry(selection: s)
        entries.removeAll { $0.selection == s }
        entries.insert(existing, at: 0)
        guard entries.count > Self.capacity else { return [] }
        let overflowCount = entries.count - Self.capacity
        let evicted = Array(entries.suffix(overflowCount))
        entries.removeLast(overflowCount)
        return evicted.compactMap { $0.snapshot?.imageFileName }
    }

    public func entry(id: String) -> ScreenshotRegionMemoryEntry? {
        entries.first { $0.id == id }
    }

    public var snapshotFileNames: [String] {
        entries.compactMap { $0.snapshot?.imageFileName }
    }

    /// Attach or replace a full-screen snapshot. Returns the replaced file, if any.
    @discardableResult
    public mutating func setSnapshot(
        _ snapshot: ScreenshotScreenSnapshot,
        forEntryID id: String
    ) -> String? {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return nil }
        let replaced = entries[index].snapshot?.imageFileName
        entries[index].snapshot = snapshot
        return replaced == snapshot.imageFileName ? nil : replaced
    }

    /// Update an active entry without changing its position in the cycle order.
    /// Returns files evicted if the new selection duplicates another entry.
    @discardableResult
    public mutating func updateEntry(
        id: String,
        selection: ScreenshotRect,
        annotations: [ScreenshotAnnotation]
    ) -> [String] {
        let s = selection.standardized
        guard ScreenshotSelectionPolicy.isValidSelection(s),
              let index = entries.firstIndex(where: { $0.id == id }) else { return [] }
        entries[index].selection = s
        if entries[index].snapshot != nil {
            entries[index].snapshot?.annotations = annotations
        }

        var removedFiles: [String] = []
        entries.removeAll { entry in
            guard entry.id != id, entry.selection == s else { return false }
            if let fileName = entry.snapshot?.imageFileName {
                removedFiles.append(fileName)
            }
            return true
        }
        return removedFiles
    }

    @discardableResult
    public mutating func removeSnapshot(forEntryID id: String) -> String? {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return nil }
        let fileName = entries[index].snapshot?.imageFileName
        entries[index].snapshot = nil
        return fileName
    }

    public mutating func removeSnapshots(fileNames: Set<String>) {
        guard !fileNames.isEmpty else { return }
        for index in entries.indices where entries[index].snapshot.map({
            fileNames.contains($0.imageFileName)
        }) == true {
            entries[index].snapshot = nil
        }
    }

    /// Remove screen and annotation payloads while retaining plain crop history.
    @discardableResult
    public mutating func clearSnapshots() -> [String] {
        let files = entries.compactMap { $0.snapshot?.imageFileName }
        for index in entries.indices {
            entries[index].snapshot = nil
        }
        return files
    }

    /// Advance a session cursor through remembered regions.
    /// - Parameter index: `-1` means nothing applied yet this session.
    /// - Parameter delta: `+1` next/newer direction, `-1` previous/older.
    public func cycle(from index: inout Int, delta: Int) -> ScreenshotRect? {
        cycleEntry(from: &index, delta: delta)?.selection
    }

    public func cycleEntry(from index: inout Int, delta: Int) -> ScreenshotRegionMemoryEntry? {
        guard !entries.isEmpty else { return nil }
        if index < 0 || index >= entries.count {
            index = delta >= 0 ? 0 : entries.count - 1
        } else {
            let count = entries.count
            index = ((index + delta) % count + count) % count
        }
        return entries[index]
    }

    private static func legacyID(index: Int, selection: ScreenshotRect) -> String {
        [
            "legacy",
            String(index),
            String(selection.x.bitPattern, radix: 16),
            String(selection.y.bitPattern, radix: 16),
            String(selection.width.bitPattern, radix: 16),
            String(selection.height.bitPattern, radix: 16)
        ].joined(separator: "-")
    }
}

// MARK: - Eyedropper color formats

public enum PickedColorFormat: String, Codable, Equatable, Sendable, CaseIterable, Identifiable {
    case hex
    case rgb
    case components

    public var id: String { rawValue }

    public var next: PickedColorFormat {
        let all = Self.allCases
        guard let i = all.firstIndex(of: self) else { return .hex }
        return all[(i + 1) % all.count]
    }
}

public struct PickedColor: Equatable, Sendable {
    public var r: Int
    public var g: Int
    public var b: Int

    public init(r: Int, g: Int, b: Int) {
        self.r = min(max(r, 0), 255)
        self.g = min(max(g, 0), 255)
        self.b = min(max(b, 0), 255)
    }
}

public enum PickedColorFormatting {
    public static func string(_ color: PickedColor, format: PickedColorFormat) -> String {
        switch format {
        case .hex:
            return String(format: "#%02X%02X%02X", color.r, color.g, color.b)
        case .rgb:
            return "rgb(\(color.r), \(color.g), \(color.b))"
        case .components:
            return "\(color.r), \(color.g), \(color.b)"
        }
    }
}

/// Parse common color strings produced by the eyedropper (and similar) for history preview.
public enum PickedColorParsing {
    /// Returns a color when `text` is (only) a color value; ignores surrounding whitespace.
    public static func parse(_ text: String) -> PickedColor? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 64 else { return nil }

        if let hex = parseHex(trimmed) { return hex }
        if let rgb = parseRGBFunction(trimmed) { return rgb }
        if let comps = parseComponents(trimmed) { return comps }
        return nil
    }

    /// Relative luminance 0…1 (sRGB, approximate) for contrast decisions.
    public static func relativeLuminance(_ color: PickedColor) -> Double {
        func lin(_ c: Int) -> Double {
            let s = Double(c) / 255.0
            return s <= 0.03928 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(color.r) + 0.7152 * lin(color.g) + 0.0722 * lin(color.b)
    }

    public static func prefersDarkForeground(_ color: PickedColor) -> Bool {
        relativeLuminance(color) > 0.55
    }

    private static func parseHex(_ text: String) -> PickedColor? {
        var s = text
        if s.hasPrefix("#") {
            s = String(s.dropFirst())
        } else if s.hasPrefix("0x") || s.hasPrefix("0X") {
            s = String(s.dropFirst(2))
        } else {
            // Require # / 0x so plain words are not mistaken for colors.
            return nil
        }
        guard s.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "0123456789abcdefABCDEF").contains($0) }) else {
            return nil
        }
        switch s.count {
        case 3:
            // #RGB
            let chars = Array(s)
            guard let r = Int(String([chars[0], chars[0]]), radix: 16),
                  let g = Int(String([chars[1], chars[1]]), radix: 16),
                  let b = Int(String([chars[2], chars[2]]), radix: 16) else { return nil }
            return PickedColor(r: r, g: g, b: b)
        case 6, 8:
            // #RRGGBB or #RRGGBBAA (alpha ignored for preview)
            guard let r = Int(s.prefix(2), radix: 16),
                  let g = Int(s.dropFirst(2).prefix(2), radix: 16),
                  let b = Int(s.dropFirst(4).prefix(2), radix: 16) else { return nil }
            return PickedColor(r: r, g: g, b: b)
        default:
            return nil
        }
    }

    private static func parseRGBFunction(_ text: String) -> PickedColor? {
        let lower = text.lowercased()
        guard lower.hasPrefix("rgb") else { return nil }
        guard let open = text.firstIndex(of: "("),
              let close = text.lastIndex(of: ")"),
              open < close else { return nil }
        let inside = text[text.index(after: open)..<close]
        let parts = inside.split(separator: ",").map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard parts.count >= 3,
              let r = parseChannel(parts[0]),
              let g = parseChannel(parts[1]),
              let b = parseChannel(parts[2]) else { return nil }
        return PickedColor(r: r, g: g, b: b)
    }

    private static func parseComponents(_ text: String) -> PickedColor? {
        // "170, 187, 204" or "170,187,204"
        let parts = text.split(separator: ",").map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard parts.count == 3,
              let r = parseChannel(parts[0]),
              let g = parseChannel(parts[1]),
              let b = parseChannel(parts[2]) else { return nil }
        return PickedColor(r: r, g: g, b: b)
    }

    private static func parseChannel(_ raw: String) -> Int? {
        // "170" or "66.6%" (CSS)
        if raw.hasSuffix("%"),
           let pct = Double(raw.dropLast()) {
            return min(max(Int((pct / 100.0 * 255.0).rounded()), 0), 255)
        }
        if let v = Int(raw) {
            return min(max(v, 0), 255)
        }
        if let v = Double(raw) {
            return min(max(Int(v.rounded()), 0), 255)
        }
        return nil
    }
}

public enum ScreenshotSnapPolicy {
    public static let defaultThreshold: Double = 8

    /// Snap each edge of `proposed` to nearby window edges within `threshold`.
    public static func snapRect(
        proposed: ScreenshotRect,
        windows: [ScreenshotRect],
        threshold: Double = defaultThreshold
    ) -> ScreenshotRect {
        guard threshold > 0, !windows.isEmpty else {
            return proposed.standardized
        }
        let rect = proposed.standardized
        var left = rect.minX
        var right = rect.maxX
        var bottom = rect.minY
        var top = rect.maxY

        func nearest(_ value: Double, candidates: [Double]) -> Double {
            var best = value
            var bestDist = threshold
            for c in candidates {
                let d = abs(c - value)
                if d <= bestDist {
                    bestDist = d
                    best = c
                }
            }
            return best
        }

        var edgesX: [Double] = []
        var edgesY: [Double] = []
        edgesX.reserveCapacity(windows.count * 2)
        edgesY.reserveCapacity(windows.count * 2)
        for w in windows {
            edgesX.append(w.minX)
            edgesX.append(w.maxX)
            edgesY.append(w.minY)
            edgesY.append(w.maxY)
        }

        left = nearest(left, candidates: edgesX)
        right = nearest(right, candidates: edgesX)
        bottom = nearest(bottom, candidates: edgesY)
        top = nearest(top, candidates: edgesY)

        if right < left { swap(&left, &right) }
        if top < bottom { swap(&bottom, &top) }
        return ScreenshotRect(x: left, y: bottom, width: right - left, height: top - bottom)
    }
}

public enum ScreenshotExportLayout {
    /// Convert screen-point lengths to pixel lengths using the crop's pixel density.
    public static func pointsToPixels(
        imageWidth: Double,
        selectionWidthPoints: Double
    ) -> Double {
        guard selectionWidthPoints > 0.5 else { return 1 }
        return imageWidth / selectionWidthPoints
    }

    /// Transparent content margin in pixels — exactly the user-facing「间距」slider (scaled).
    public static func contentPaddingPixels(
        style: ScreenshotStyle,
        pointsToPixels: Double
    ) -> Double {
        max(0, style.contentPadding * pointsToPixels)
    }

    /// Recommended headroom for an unclipped drop shadow (informational / tests).
    /// Not added on top of content padding anymore — canvas margin follows the slider only,
    /// so reducing「间距」actually shrinks the exported image border.
    public static func shadowBleedPixels(
        style: ScreenshotStyle,
        pointsToPixels: Double
    ) -> Double {
        guard style.shadowEnabled else { return 0 }
        let blur = scaledShadowBlur(style: style, pointsToPixels: pointsToPixels)
        return blur * 1.75 + 10
    }

    /// Total inset from canvas edge to content = user content padding only.
    public static func totalPaddingPixels(
        style: ScreenshotStyle,
        pointsToPixels: Double
    ) -> Double {
        contentPaddingPixels(style: style, pointsToPixels: pointsToPixels)
    }

    /// Pixel canvas size: content + transparent spacing from `style.contentPadding`.
    /// Shadow is drawn into that margin (may soft-clip if padding is smaller than blur).
    public static func canvasSize(
        imageWidth: Double,
        imageHeight: Double,
        style: ScreenshotStyle,
        selectionWidthPoints: Double
    ) -> (
        width: Double,
        height: Double,
        contentOriginX: Double,
        contentOriginY: Double,
        padding: Double,
        contentPadding: Double,
        shadowBleed: Double
    ) {
        let scale = pointsToPixels(imageWidth: imageWidth, selectionWidthPoints: selectionWidthPoints)
        let contentPad = contentPaddingPixels(style: style, pointsToPixels: scale)
        // Keep reporting recommended shadow headroom for diagnostics; do not expand canvas by it.
        let recommendedBleed = shadowBleedPixels(style: style, pointsToPixels: scale)
        let padding = contentPad
        return (
            width: imageWidth + padding * 2,
            height: imageHeight + padding * 2,
            contentOriginX: padding,
            contentOriginY: padding,
            padding: padding,
            contentPadding: contentPad,
            shadowBleed: recommendedBleed
        )
    }

    /// Pixel-aligned canvas layout for raster export so the clipped content image lands on exact integer pixels
    /// with symmetric margins and zero subpixel resampling blur.
    public static func pixelAlignedCanvas(
        imageWidth: Int,
        imageHeight: Int,
        style: ScreenshotStyle,
        selectionWidthPoints: Double
    ) -> (
        width: Int,
        height: Int,
        contentOriginX: Int,
        contentOriginY: Int,
        padding: Int
    ) {
        let clampedWidth = max(0, imageWidth)
        let clampedHeight = max(0, imageHeight)
        let layout = canvasSize(
            imageWidth: Double(clampedWidth),
            imageHeight: Double(clampedHeight),
            style: style,
            selectionWidthPoints: selectionWidthPoints
        )
        let padding = max(0, Int(layout.padding.rounded()))
        return (
            width: clampedWidth + padding * 2,
            height: clampedHeight + padding * 2,
            contentOriginX: padding,
            contentOriginY: padding,
            padding: padding
        )
    }

    /// Corner radius in pixels, scaled from screen points and clamped to half the short side.
    public static func scaledCornerRadius(
        style: ScreenshotStyle,
        imageWidth: Double,
        imageHeight: Double,
        selectionWidthPoints: Double
    ) -> Double {
        let scale = pointsToPixels(imageWidth: imageWidth, selectionWidthPoints: selectionWidthPoints)
        let radius = style.cornerRadius * scale
        let maxRadius = min(imageWidth, imageHeight) / 2
        return min(max(radius, 0), maxRadius)
    }

    /// 阴影模糊半径占「间距」的比例。阴影向下偏移 `shadowOffsetPerBlur` 倍模糊半径，
    /// 最靠下的阴影约延伸 blur × 1.35，取 0.7 让它仍落在间距内，不被画布边缘切出硬边。
    public static let shadowBlurPerPadding = 0.7
    /// 间距很大时阴影不再继续变大，避免变成一大片灰雾。
    public static let maxShadowBlurPoints = 36.0
    /// 阴影向下偏移量与模糊半径之比。
    public static let shadowOffsetPerBlur = 0.35

    /// Shadow blur in screen points. Follows「间距」since the shadow only has a switch, no own slider.
    public static func shadowBlurPoints(style: ScreenshotStyle) -> Double {
        min(max(0, style.contentPadding) * shadowBlurPerPadding, maxShadowBlurPoints)
    }

    /// Shadow blur in pixels.
    public static func scaledShadowBlur(
        style: ScreenshotStyle,
        pointsToPixels: Double
    ) -> Double {
        shadowBlurPoints(style: style) * max(0, pointsToPixels)
    }

    /// 预览与导出共享的带框（背景 / 顶栏 / 圆角 / 比例）统一几何布局。
    /// 预览传 `scale = 1`（屏幕点），导出传 `scale = pointsToPixels`（像素）。
    public struct FramedLayout: Equatable, Sendable {
        public var canvasWidth: Double
        public var canvasHeight: Double
        public var cardWidth: Double
        public var cardHeight: Double
        public var chromeHeight: Double
        public var paddingX: Double
        public var paddingY: Double
        public var cornerRadius: Double
        public var shadowBlur: Double

        /// 选区内容上方需要向外留出的总高度（顶栏 + 顶边距），用于实时预览与工具栏/角标避让。
        public var topExtensionFromContent: Double { chromeHeight + paddingY }
        /// 选区内容下方需要向外留出的总高度。
        public var bottomExtensionFromContent: Double { paddingY }
        /// 选区内容左右需要向外留出的宽度。
        public var horizontalExtensionFromContent: Double { paddingX }
        /// 最终画布尺寸是否大于原始内容尺寸（用于决定角标是否展示导出尺寸）。
        public var expandsCanvas: Bool {
            chromeHeight > 0.5 || paddingX > 0.5 || paddingY > 0.5
        }
    }

    /// 计算预览/导出共享的包装布局，忠实遵循用户的圆角、间距、阴影、顶栏与比例设置（不再静默强改滑块值）。
    public static func framedLayout(
        contentWidth: Double,
        contentHeight: Double,
        style: ScreenshotStyle,
        scale: Double = 1.0
    ) -> FramedLayout {
        let safeScale = max(scale, 0.0001)
        let safeW = max(1, contentWidth)
        let safeH = max(1, contentHeight)
        let chromeHeight = max(0, style.windowChrome.headerHeightPoints * safeScale)
        let cardWidth = safeW
        let cardHeight = safeH + chromeHeight
        let basePad = max(0, style.contentPadding * safeScale)
        let minCanvasWidth = cardWidth + basePad * 2
        let minCanvasHeight = cardHeight + basePad * 2

        let canvasWidth: Double
        let canvasHeight: Double
        if style.backdropPreset != .none, let targetRatio = style.backdropAspectRatio.ratio {
            let currentRatio = minCanvasWidth / max(minCanvasHeight, 1)
            if currentRatio < targetRatio {
                canvasWidth = minCanvasHeight * targetRatio
                canvasHeight = minCanvasHeight
            } else {
                canvasWidth = minCanvasWidth
                canvasHeight = minCanvasWidth / targetRatio
            }
        } else {
            canvasWidth = minCanvasWidth
            canvasHeight = minCanvasHeight
        }

        let paddingX = max(0, (canvasWidth - cardWidth) / 2)
        let paddingY = max(0, (canvasHeight - cardHeight) / 2)
        let maxRadius = min(cardWidth, cardHeight) / 2
        let cornerRadius = min(max(0, style.cornerRadius * safeScale), maxRadius)
        let effectivePadPoints = min(paddingX, paddingY) / safeScale
        let shadowBlur: Double = {
            guard style.shadowEnabled, effectivePadPoints > 0.5 else { return 0 }
            let blurPts = min(effectivePadPoints * shadowBlurPerPadding, maxShadowBlurPoints)
            return blurPts * safeScale
        }()

        return FramedLayout(
            canvasWidth: canvasWidth,
            canvasHeight: canvasHeight,
            cardWidth: cardWidth,
            cardHeight: cardHeight,
            chromeHeight: chromeHeight,
            paddingX: paddingX,
            paddingY: paddingY,
            cornerRadius: cornerRadius,
            shadowBlur: shadowBlur
        )
    }

    /// 导出时使用的像素对齐版本，确保裁剪图落在整数像素边界上无半像素模糊。
    public static func pixelAlignedFramedLayout(
        imageWidth: Int,
        imageHeight: Int,
        style: ScreenshotStyle,
        selectionWidthPoints: Double
    ) -> (
        canvasWidth: Int,
        canvasHeight: Int,
        cardWidth: Int,
        cardHeight: Int,
        chromeHeight: Int,
        paddingX: Int,
        paddingY: Int,
        cornerRadius: Double,
        shadowBlur: Double,
        scale: Double
    ) {
        let clampedW = max(1, imageWidth)
        let clampedH = max(1, imageHeight)
        let scale = pointsToPixels(imageWidth: Double(clampedW), selectionWidthPoints: selectionWidthPoints)
        let continuous = framedLayout(
            contentWidth: Double(clampedW),
            contentHeight: Double(clampedH),
            style: style,
            scale: scale
        )
        let chromeHeight = max(0, Int(continuous.chromeHeight.rounded()))
        let cardWidth = clampedW
        let cardHeight = clampedH + chromeHeight
        let padX = max(0, Int(continuous.paddingX.rounded()))
        let padY = max(0, Int(continuous.paddingY.rounded()))
        let canvasWidth = cardWidth + padX * 2
        let canvasHeight = cardHeight + padY * 2
        let cornerRadius = min(continuous.cornerRadius, min(Double(cardWidth), Double(cardHeight)) / 2)
        return (
            canvasWidth: canvasWidth,
            canvasHeight: canvasHeight,
            cardWidth: cardWidth,
            cardHeight: cardHeight,
            chromeHeight: chromeHeight,
            paddingX: padX,
            paddingY: padY,
            cornerRadius: cornerRadius,
            shadowBlur: continuous.shadowBlur,
            scale: scale
        )
    }
}

public struct ScreenshotArrowLayout: Sendable {
    /// Tip of the arrow.
    public var tip: (x: Double, y: Double)
    /// Where the shaft should end (base center of the head, so the stroke does not poke past the tip).
    public var shaftEnd: (x: Double, y: Double)
    public var left: (x: Double, y: Double)
    public var right: (x: Double, y: Double)
}

public enum ScreenshotArrowGeometry {
    /// Builds an arrow head at `end` pointing from `start`.
    /// The shaft must be drawn only to `shaftEnd` (not to the tip) so the stroke does not stick out of the head.
    public static func layout(
        startX: Double,
        startY: Double,
        endX: Double,
        endY: Double,
        headLength: Double,
        headAngleRadians: Double = .pi / 7
    ) -> ScreenshotArrowLayout? {
        let dx = endX - startX
        let dy = endY - startY
        let length = (dx * dx + dy * dy).squareRoot()
        guard length > 0.0001 else { return nil }

        // Keep head proportional on short strokes.
        let effectiveHead = min(headLength, length * 0.45)
        guard effectiveHead > 0.0001 else { return nil }

        let ux = dx / length
        let uy = dy / length

        // Base of the triangular head sits behind the tip along the shaft.
        let shaftEnd = (x: endX - ux * effectiveHead, y: endY - uy * effectiveHead)
        let halfWidth = effectiveHead * tan(headAngleRadians)
        let nx = -uy
        let ny = ux
        let left = (x: shaftEnd.x + nx * halfWidth, y: shaftEnd.y + ny * halfWidth)
        let right = (x: shaftEnd.x - nx * halfWidth, y: shaftEnd.y - ny * halfWidth)
        return ScreenshotArrowLayout(
            tip: (endX, endY),
            shaftEnd: shaftEnd,
            left: left,
            right: right
        )
    }
}

/// 弧形箭头：从起点到终点的二次贝塞尔曲线，箭头沿终点切线方向。
public enum ScreenshotCurvedArrowGeometry {
    /// 控制点偏离弦中点的距离占弦长的比例。
    public static let defaultCurvature: Double = 0.28

    /// 新箭头的带符号弧度：横向箭头向上拱起，竖直箭头朝其法线一侧。
    /// 坐标需在宽高等比的左上原点空间内（例如归一化坐标乘以选区宽高）。
    public static func curvature(
        startX: Double,
        startY: Double,
        endX: Double,
        endY: Double,
        magnitude: Double = defaultCurvature
    ) -> Double {
        let dx = endX - startX
        let dy = endY - startY
        let length = (dx * dx + dy * dy).squareRoot()
        guard length > 0.0001 else { return magnitude }
        // 正弧度的法线为 (dy, -dx)；其 y 分量为 -dx / length。
        let normalY = -dx / length
        return normalY > 0.0001 ? -magnitude : magnitude
    }

    /// 二次贝塞尔控制点。`yAxisUp` 为 true 时（AppKit 导出坐标）翻转法线，使导出与预览朝向一致。
    public static func controlPoint(
        startX: Double,
        startY: Double,
        endX: Double,
        endY: Double,
        curvature: Double,
        yAxisUp: Bool = false
    ) -> (x: Double, y: Double) {
        let dx = endX - startX
        let dy = endY - startY
        let length = (dx * dx + dy * dy).squareRoot()
        let midX = (startX + endX) / 2
        let midY = (startY + endY) / 2
        guard length > 0.0001 else { return (midX, midY) }
        let signed = yAxisUp ? -curvature : curvature
        let nx = dy / length
        let ny = -dx / length
        return (midX + nx * signed * length, midY + ny * signed * length)
    }

    /// 弧线上的等参采样点（含两端），用于命中测试。
    public static func samplePoints(
        startX: Double,
        startY: Double,
        endX: Double,
        endY: Double,
        curvature: Double,
        segments: Int = 24
    ) -> [(x: Double, y: Double)] {
        let control = controlPoint(
            startX: startX,
            startY: startY,
            endX: endX,
            endY: endY,
            curvature: curvature
        )
        let count = max(segments, 2)
        return (0...count).map { step in
            let t = Double(step) / Double(count)
            let u = 1 - t
            return (
                x: u * u * startX + 2 * u * t * control.x + t * t * endX,
                y: u * u * startY + 2 * u * t * control.y + t * t * endY
            )
        }
    }
}

public enum ScreenshotLineGeometry {
    /// 按住 Shift 时把终点吸附到水平或竖直方向，取位移更大的轴。
    public static func axisAligned(
        from start: (x: Double, y: Double),
        to end: (x: Double, y: Double)
    ) -> (x: Double, y: Double) {
        if abs(end.x - start.x) >= abs(end.y - start.y) {
            return (end.x, start.y)
        }
        return (start.x, end.y)
    }

    /// 虚线的绘制段长与间隔（配合圆头线帽，视觉上约为 2.5 倍线宽的短划与 1.5 倍线宽的间隔）。
    public static func dashPattern(lineWidth: Double) -> [Double] {
        let width = max(lineWidth, 1)
        return [width * 1.5, width * 2.5]
    }

    /// 波浪线折线点。与画笔共用同一套波形：波长固定、相位从起点累计，
    /// 拖动终点时已画出的部分不会随长度伸缩；两端收到零，落在原直线上。
    /// `yAxisUp` 为 true 时翻转波形，使导出与预览一致。
    public static func wavePoints(
        startX: Double,
        startY: Double,
        endX: Double,
        endY: Double,
        lineWidth: Double,
        yAxisUp: Bool = false
    ) -> [(x: Double, y: Double)] {
        ScreenshotPenGeometry.wavePoints(
            [ScreenshotPoint(x: startX, y: startY), ScreenshotPoint(x: endX, y: endY)],
            lineWidth: lineWidth,
            yAxisUp: yAxisUp
        ).map { (x: $0.x, y: $0.y) }
    }
}

/// 画笔笔迹的几何。输入输出都在同一绘制坐标系里（预览用屏幕点，导出用像素），
/// 采样间距、平滑范围与波形尺寸都随线宽缩放，预览与导出因此一致。
public enum ScreenshotPenGeometry {
    /// 单条笔迹的最多采样点数，防止极长笔迹在每次重绘时拖慢界面。
    static let maximumSamples = 6000

    /// 实线与虚线的绘制折线：等距重采样后平滑，消除手抖与鼠标采样的锯齿。
    public static func strokePoints(_ points: [ScreenshotPoint], lineWidth: Double) -> [ScreenshotPoint] {
        let spacing = max(max(lineWidth, 1) * 0.5, 1)
        return smoothed(resampled(points, spacing: spacing), radius: 4)
    }

    /// 波浪线折线点：沿笔迹前进，按法线方向做正弦偏移。
    ///
    /// 波长固定、相位从起点累计，笔迹变长时已画出的部分不会重新排布，
    /// 绘制中不会整条抖动；两端各用半个波长把振幅收到零，首尾落在笔迹上。
    /// 波长与振幅与直线的波浪线相同，`yAxisUp` 为 true 时翻转波形，使导出与预览一致。
    public static func wavePoints(
        _ points: [ScreenshotPoint],
        lineWidth: Double,
        yAxisUp: Bool = false
    ) -> [ScreenshotPoint] {
        let width = max(lineWidth, 1)
        let amplitude = max(width * 1.2, 2) * (yAxisUp ? -1 : 1)
        let wavelength = max(width * 6, 10)
        // 每个波长 16 个采样点；平滑半径约半个波长，法线不会被手抖带偏。
        let path = smoothed(resampled(points, spacing: wavelength / 16), radius: 8)
        guard path.count > 2 else { return path }

        var lengths = [0.0]
        lengths.reserveCapacity(path.count)
        for index in 1..<path.count {
            let a = path[index - 1]
            let b = path[index]
            lengths.append(lengths[index - 1] + ((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)).squareRoot())
        }
        let total = lengths[lengths.count - 1]
        guard total > 0.0001 else { return path }
        let taper = wavelength / 2
        let span = 4
        return path.indices.map { index in
            let a = path[max(index - span, 0)]
            let b = path[min(index + span, path.count - 1)]
            var tx = b.x - a.x
            var ty = b.y - a.y
            let length = (tx * tx + ty * ty).squareRoot()
            if length < 1e-9 {
                tx = 1
                ty = 0
            } else {
                tx /= length
                ty /= length
            }
            // 与直线波浪线一致：左上坐标系中 (ty, -tx) 指向前进方向的左侧。
            let distance = lengths[index]
            let edge = min(1, distance / taper, (total - distance) / taper)
            let envelope = edge * edge * (3 - 2 * edge)
            let offset = sin(distance / wavelength * 2 * .pi) * amplitude * envelope
            return ScreenshotPoint(x: path[index].x + ty * offset, y: path[index].y - tx * offset)
        }
    }

    /// 笔迹总长。
    public static func length(of points: [ScreenshotPoint]) -> Double {
        guard points.count > 1 else { return 0 }
        var total = 0.0
        for index in 1..<points.count {
            let a = points[index - 1]
            let b = points[index]
            total += ((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)).squareRoot()
        }
        return total
    }

    /// 沿折线按弧长等距重采样，保留首尾点。
    static func resampled(_ points: [ScreenshotPoint], spacing requested: Double) -> [ScreenshotPoint] {
        guard points.count > 1, requested > 0 else { return points }
        let total = length(of: points)
        guard total > 0 else { return [points[0]] }
        let spacing = max(requested, total / Double(maximumSamples))
        var result = [points[0]]
        var travelled = 0.0
        for index in 1..<points.count {
            var a = points[index - 1]
            let b = points[index]
            var segment = ((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)).squareRoot()
            while travelled + segment >= spacing, segment > 0 {
                let t = (spacing - travelled) / segment
                let point = ScreenshotPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                result.append(point)
                a = point
                segment = ((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)).squareRoot()
                travelled = 0
            }
            travelled += segment
        }
        if travelled > spacing * 0.01, let last = points.last {
            result.append(last)
        }
        return result
    }

    /// 移动平均平滑。越靠近两端窗口越小，端点保持不动。
    static func smoothed(_ points: [ScreenshotPoint], radius: Int) -> [ScreenshotPoint] {
        let count = points.count
        guard count > 2, radius > 0 else { return points }
        var sumX = [0.0]
        var sumY = [0.0]
        sumX.reserveCapacity(count + 1)
        sumY.reserveCapacity(count + 1)
        for point in points {
            sumX.append(sumX[sumX.count - 1] + point.x)
            sumY.append(sumY[sumY.count - 1] + point.y)
        }
        return (0..<count).map { index in
            let window = min(radius, index, count - 1 - index)
            guard window > 0 else { return points[index] }
            let lower = index - window
            let upper = index + window + 1
            let size = Double(upper - lower)
            return ScreenshotPoint(
                x: (sumX[upper] - sumX[lower]) / size,
                y: (sumY[upper] - sumY[lower]) / size
            )
        }
    }
}

/// Discrete stroke widths for screenshot annotations (points relative to a ~800pt reference short side).
public enum ScreenshotStrokeWidth: Int, CaseIterable, Equatable, Sendable {
    case thin = 1
    case regular = 2
    case medium = 3
    case thick = 4
    case bold = 5

    public static let `default`: ScreenshotStrokeWidth = .regular

    /// Normalized width against the shorter side of the crop.
    public var normalized: Double {
        switch self {
        case .thin: 0.006
        case .regular: 0.012
        case .medium: 0.018
        case .thick: 0.028
        case .bold: 0.040
        }
    }

    public var title: String {
        switch self {
        case .thin: L("细", "Thin")
        case .regular: L("中", "Regular")
        case .medium: L("中粗", "Medium")
        case .thick: L("粗", "Thick")
        case .bold: L("特粗", "Bold")
        }
    }

    public var previous: ScreenshotStrokeWidth? {
        ScreenshotStrokeWidth(rawValue: rawValue - 1)
    }

    public var next: ScreenshotStrokeWidth? {
        ScreenshotStrokeWidth(rawValue: rawValue + 1)
    }
}

/// 截图 ⌘K AI 助手浮窗的定位策略（画布局部坐标，左上角原点）：
/// - 优先贴在选区与工具栏的下方，其次上方，避免遮挡截图内容；
/// - 贴在上方时以底边为锚点向上生长，贴在下方时以顶边为锚点向下生长，对话变长也不会被推出屏幕；
/// - 用户手动拖动后使用手动位置，并始终限制在屏幕安全边距内。
public enum ScreenshotAgentDockPlacement {
    public static let screenMargin: Double = 12
    public static let gap: Double = 10
    /// 浮窗外侧空间低于该高度时不再贴边，改为浮在屏幕顶部（可拖动）。
    public static let minimumUsefulHeight: Double = 170

    public struct Result: Equatable, Sendable {
        public let frame: ScreenshotRect
        /// 浮窗允许的最大高度，供对话区据此收缩并改为滚动。
        public let maxHeight: Double

        public init(frame: ScreenshotRect, maxHeight: Double) {
            self.frame = frame
            self.maxHeight = maxHeight
        }
    }

    public static func resolve(
        selection: ScreenshotRect,
        obstacles: [ScreenshotRect] = [],
        dockWidth: Double,
        dockHeight: Double,
        expandedHeight: Double,
        canvasWidth: Double,
        canvasHeight: Double,
        manualOrigin: (x: Double, y: Double)? = nil
    ) -> Result {
        let margin = screenMargin
        let width = max(1, min(dockWidth, canvasWidth - margin * 2))
        let screenMaxHeight = max(1, canvasHeight - margin * 2)

        func clampX(_ x: Double) -> Double {
            min(max(x, margin), max(margin, canvasWidth - margin - width))
        }
        func clampedFrame(x: Double, y: Double, maxHeight: Double) -> Result {
            let height = max(1, min(dockHeight, maxHeight))
            let clampedY = min(max(y, margin), max(margin, canvasHeight - margin - height))
            return Result(
                frame: ScreenshotRect(x: clampX(x), y: clampedY, width: width, height: height),
                maxHeight: maxHeight
            )
        }

        if let manual = manualOrigin {
            return clampedFrame(x: manual.x, y: manual.y, maxHeight: screenMaxHeight)
        }

        var top = selection.minY
        var bottom = selection.maxY
        for rect in obstacles where rect.area > 0 {
            top = min(top, rect.minY)
            bottom = max(bottom, rect.maxY)
        }
        let x = selection.midX - width / 2
        let spaceBelow = canvasHeight - margin - (bottom + gap)
        let spaceAbove = top - gap - margin
        let reference = min(max(expandedHeight, dockHeight), screenMaxHeight)

        func below(maxHeight: Double) -> Result {
            clampedFrame(x: x, y: bottom + gap, maxHeight: maxHeight)
        }
        func above(maxHeight: Double) -> Result {
            let height = max(1, min(dockHeight, maxHeight))
            return clampedFrame(x: x, y: top - gap - height, maxHeight: maxHeight)
        }

        if spaceBelow >= reference { return below(maxHeight: spaceBelow) }
        if spaceAbove >= reference { return above(maxHeight: spaceAbove) }
        let larger = max(spaceAbove, spaceBelow)
        if larger >= minimumUsefulHeight {
            return spaceBelow >= spaceAbove ? below(maxHeight: spaceBelow) : above(maxHeight: spaceAbove)
        }
        // 选区几乎占满屏幕：浮在屏幕顶部，用户可拖开。
        return clampedFrame(x: x, y: margin, maxHeight: min(screenMaxHeight, max(reference, canvasHeight * 0.6)))
    }
}

/// 截图工具栏 AI 助手图标悬停快捷气泡的定位策略（画布局部坐标，左上角原点）：
/// - 优先出现在工具栏下方，其次上方；
/// - 自动避开截图选区（不遮挡框选区域），并保证气泡完全落在画布安全边距内。
public enum ScreenshotAgentQuickBubblePlacement {
    public static let screenMargin: Double = 12
    public static let gap: Double = 8

    public enum Edge: Equatable, Sendable {
        case below
        case above
    }

    public struct Result: Equatable, Sendable {
        public let frame: ScreenshotRect
        public let edge: Edge

        public init(frame: ScreenshotRect, edge: Edge) {
            self.frame = frame
            self.edge = edge
        }
    }

    public static func resolve(
        buttonFrame: ScreenshotRect,
        toolbarFrame: ScreenshotRect,
        selection: ScreenshotRect,
        bubbleWidth: Double,
        bubbleHeight: Double,
        canvasWidth: Double,
        canvasHeight: Double
    ) -> Result {
        let margin = screenMargin
        let width = max(1, min(bubbleWidth, canvasWidth - margin * 2))
        let height = max(1, min(bubbleHeight, canvasHeight - margin * 2))
        let anchor = toolbarFrame.area > 0 ? toolbarFrame : buttonFrame
        let anchorCenterX = buttonFrame.area > 0 ? buttonFrame.midX : anchor.midX
        let x = min(max(anchorCenterX - width / 2, margin), max(margin, canvasWidth - margin - width))

        let belowY = anchor.maxY + gap
        let aboveY = anchor.minY - gap - height
        let belowRect = ScreenshotRect(x: x, y: belowY, width: width, height: height)
        let aboveRect = ScreenshotRect(x: x, y: aboveY, width: width, height: height)

        let belowInBounds = belowY >= margin && (belowY + height) <= (canvasHeight - margin)
        let aboveInBounds = aboveY >= margin && (aboveY + height) <= (canvasHeight - margin)
        let sel = selection.standardized
        let belowClearOfSelection = belowRect.intersection(with: sel) == nil
        let aboveClearOfSelection = aboveRect.intersection(with: sel) == nil

        // 1. 优先下方且不遮挡选区；2. 否则上方且不遮挡选区。
        if belowInBounds && belowClearOfSelection {
            return Result(frame: belowRect, edge: .below)
        }
        if aboveInBounds && aboveClearOfSelection {
            return Result(frame: aboveRect, edge: .above)
        }
        // 3. 若因选区极大导致工具栏本就位于选区内，仍优先放在屏幕内不裁切的一侧。
        if belowInBounds {
            return Result(frame: belowRect, edge: .below)
        }
        if aboveInBounds {
            return Result(frame: aboveRect, edge: .above)
        }
        let clampedBelowY = min(max(belowY, margin), max(margin, canvasHeight - margin - height))
        let clampedAboveY = min(max(aboveY, margin), max(margin, canvasHeight - margin - height))
        let spaceBelow = canvasHeight - margin - anchor.maxY
        let spaceAbove = anchor.minY - margin
        if spaceBelow >= spaceAbove {
            return Result(frame: ScreenshotRect(x: x, y: clampedBelowY, width: width, height: height), edge: .below)
        }
        return Result(frame: ScreenshotRect(x: x, y: clampedAboveY, width: width, height: height), edge: .above)
    }
}

/// 截图选区左上方「当前正在处理的 AI」状态徽章定位（画布局部坐标，左上角原点）：
/// - 优先放在选区左上角外侧，避开尺寸胶囊与工具栏；
/// - 贴近屏幕顶边或与工具栏/尺寸胶囊重叠时，自动内收到选区左上角内侧。
public enum ScreenshotAgentWorkingBadgePlacement {
    public static let screenMargin: Double = 8
    public static let outerGap: Double = 8
    public static let innerInset: Double = 10

    public static func resolve(
        selection: ScreenshotRect,
        previewPadding: Double,
        badgeWidth: Double,
        badgeHeight: Double,
        obstacles: [ScreenshotRect] = [],
        canvasWidth: Double,
        canvasHeight: Double
    ) -> ScreenshotRect {
        let sel = selection.standardized
        let width = max(1, min(badgeWidth, canvasWidth - screenMargin * 2))
        let height = max(1, min(badgeHeight, canvasHeight - screenMargin * 2))

        func clamp(_ x: Double, _ y: Double) -> ScreenshotRect {
            let cx = min(max(x, screenMargin), max(screenMargin, canvasWidth - screenMargin - width))
            let cy = min(max(y, screenMargin), max(screenMargin, canvasHeight - screenMargin - height))
            return ScreenshotRect(x: cx, y: cy, width: width, height: height)
        }

        func isClear(_ candidate: ScreenshotRect) -> Bool {
            let padded = ScreenshotRect(
                x: candidate.x - 4,
                y: candidate.y - 4,
                width: candidate.width + 8,
                height: candidate.height + 8
            )
            return obstacles.allSatisfy { $0.area <= 0 || padded.intersection(with: $0) == nil }
        }

        // 1. 选区左上角外侧
        let outerY = sel.minY - previewPadding - outerGap - height
        if outerY >= screenMargin {
            let outer = clamp(sel.minX, outerY)
            if isClear(outer) {
                return outer
            }
        }

        // 2. 选区左上角内侧
        let inner = clamp(sel.minX + innerInset, sel.minY + innerInset)
        if isClear(inner) {
            return inner
        }

        // 3. 退回左下角内侧（避免被顶部工具栏遮挡）
        let innerBottom = clamp(sel.minX + innerInset, sel.maxY - innerInset - height)
        if isClear(innerBottom) {
            return innerBottom
        }

        return inner
    }
}
