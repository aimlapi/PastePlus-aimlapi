import AppKit
import PastePlusCore
import SwiftUI

/// 统一加载设置页和状态栏使用的品牌图标资源。
@MainActor
enum PastePlusBrandAssets {
    static let menuBarTemplateImage: NSImage? = {
        guard let iconURL = Bundle.main.url(
            forResource: "MenuBarIconTemplate",
            withExtension: "png"
        ), let image = NSImage(contentsOf: iconURL) else {
            return nil
        }
        image.isTemplate = true
        return image
    }()
}

// MARK: - Themes

/// Complete semantic token set for a skin. Pages consume `PanelDesign`, never concrete colors.
struct ThemePalette {
    // 表面色可以被「表面不透明度」调整，因此是 var，见 `ThemeDefinition.applyingSurfaceSolidity`。
    var bgBase: Color
    var bgElevated: Color
    var bgHighlight: Color
    var bgHover: Color
    var bgSidebar: Color

    let textPrimary: Color
    let textSecondary: Color
    let textMuted: Color
    let textDim: Color

    let border: Color
    let borderSubtle: Color

    let accent: Color
    let accentSecondary: Color
    let accentForeground: Color
    let danger: Color
    let success: Color
    let warning: Color
    let kindText: Color
    let kindLink: Color
    let kindImage: Color
    let qrTint: Color

    let trayShadowOpacity: Double
    let trayShadowRadius: CGFloat
    let cardShadowSelectedOpacity: Double
    let cardShadowNormalOpacity: Double
    let elevatedShadowOpacity: Double

    let nsBgBase: NSColor
}

/// A skin can alter visual grammar as well as color. These values stay data-driven so a
/// future theme can opt into a new combination without branching in every feature view.
enum ThemeShapeStyle: Equatable {
    case rounded
    case chamfered
    case square
}

enum ThemeBorderStyle: Equatable {
    case single
    case signalCorners
    case specular
    case pixelBevel
}

enum ThemeButtonChrome: Equatable {
    case soft
    case technical
    case glass
    case pixel
    case brutal
}

enum ThemeBackdropStyle: Equatable {
    case plain
    case draftingGrid
    case liquidGlass
    case pixelGrid
}

enum ThemeTypographyStyle: Equatable {
    case rounded
    case technical
    case system
    case pixel
    case brutal
}

enum ThemeMotionStyle: Equatable {
    case fluid
    case precise
    case stepped
    case brutal
}

enum ThemeClotheslineRailStyle: Equatable {
    case brushedMetal
    case glassTube
    case cyberTrack
    case pixelChain
    case brutalBeam
}

/// 晾衣架悬挂件形态：五套主题各自采用不同的物理悬挂方式，而非同一种夹子的换色。
enum ThemeClotheslineFastenerStyle: Equatable {
    /// 编织绳绕杆打结 + 卡片顶部金属孔。
    case knottedCord
    /// 两根极细微光吊线分别挂住卡片左上/右上两顶角。
    case dualCables
    /// 战术织带绕轨 + 快拆机械锁扣 + 卡片顶部长条工牌孔。
    case tacticalLanyard
    /// 8-bit 像素铁环 + S 钩挂住卡片顶部像素铆孔。
    case pixelHook
    /// 粗野主义工业大帽图钉，直接将卡片钉在工字钢横梁上。
    case brutalTack
}

struct ThemeMetrics {
    let panelCorner: CGFloat
    let cardCorner: CGFloat
    let controlCorner: CGFloat
    let toolbarIconSize: CGFloat
}

struct ThemeRecipe {
    let shape: ThemeShapeStyle
    let border: ThemeBorderStyle
    let buttonChrome: ThemeButtonChrome
    let backdrop: ThemeBackdropStyle
    let typography: ThemeTypographyStyle
    let motion: ThemeMotionStyle
    let metrics: ThemeMetrics
    let clotheslineRail: ThemeClotheslineRailStyle
    let clotheslineFastener: ThemeClotheslineFastenerStyle
}

struct ThemeStyleDefinition: Identifiable {
    let id: ThemeStyle
    let nameZh: String
    let nameEn: String
    let subtitleZh: String
    let subtitleEn: String
    let recipe: ThemeRecipe
    var supportsTranslucency: Bool = false

    var name: String { L(nameZh, nameEn) }
    var subtitle: String { L(subtitleZh, subtitleEn) }
}

struct ThemePaletteDefinition: Identifiable {
    let id: ThemePaletteID
    let style: ThemeStyle
    let nameZh: String
    let nameEn: String
    let appearance: AppAppearance
    var palette: ThemePalette

    var name: String { L(nameZh, nameEn) }
}

struct ThemeDefinition: Identifiable {
    let style: ThemeStyle
    let paletteID: ThemePaletteID
    let styleNameZh: String
    let styleNameEn: String
    let paletteNameZh: String
    let paletteNameEn: String
    let appearance: AppAppearance
    var palette: ThemePalette
    let recipe: ThemeRecipe
    /// 主题的表面是否半透明。半透明主题在设置里多一个「不透明度」滑块，每个形态各存一份。
    var supportsTranslucency = false

    var id: ThemePaletteID { paletteID }
    var styleName: String { L(styleNameZh, styleNameEn) }
    var paletteName: String { L(paletteNameZh, paletteNameEn) }
    var name: String { styleName }

    /// 按通用表面不透明度（0.50–1.0）调整全部表面背景色 alpha，文字、图标与边框不受影响。
    @MainActor
    func applyingSurfaceOpacity(_ opacity: Double) -> ThemeDefinition {
        let target = ThemeSurfaceOpacity.clampedOpacity(opacity)
        if style != .glass && target >= 0.999 {
            return self
        }
        func adjust(_ color: Color, isElevated: Bool) -> Color {
            guard let ns = NSColor(color).usingColorSpace(.sRGB) else { return color }
            let resolved = ThemeSurfaceOpacity.effectiveAlpha(
                baseAlpha: Double(ns.alphaComponent),
                surfaceOpacity: target,
                style: style,
                isElevatedSurface: isElevated
            )
            return Color(nsColor: ns.withAlphaComponent(CGFloat(resolved)))
        }
        var adjusted = self
        adjusted.palette.bgBase = adjust(palette.bgBase, isElevated: false)
        adjusted.palette.bgElevated = adjust(palette.bgElevated, isElevated: true)
        adjusted.palette.bgHighlight = adjust(palette.bgHighlight, isElevated: false)
        adjusted.palette.bgHover = adjust(palette.bgHover, isElevated: true)
        adjusted.palette.bgSidebar = adjust(palette.bgSidebar, isElevated: false)
        return adjusted
    }
}

/// 两层皮肤目录：第一层为形态（Style），第二层为归属该形态的配色（Palette）。
enum ThemeCatalog {
    private static let softRecipe = ThemeRecipe(
        shape: .rounded,
        border: .single,
        buttonChrome: .soft,
        backdrop: .plain,
        typography: .rounded,
        motion: .fluid,
        metrics: ThemeMetrics(
            panelCorner: 18,
            cardCorner: 12,
            controlCorner: 9,
            toolbarIconSize: 30
        ),
        clotheslineRail: .brushedMetal,
        clotheslineFastener: .knottedCord
    )

    private static let glassRecipe = ThemeRecipe(
        shape: .rounded,
        border: .specular,
        buttonChrome: .glass,
        backdrop: .liquidGlass,
        typography: .system,
        motion: .fluid,
        metrics: ThemeMetrics(
            panelCorner: 22,
            cardCorner: 16,
            controlCorner: 12,
            toolbarIconSize: 30
        ),
        clotheslineRail: .glassTube,
        clotheslineFastener: .dualCables
    )

    private static let cyberpunkRecipe = ThemeRecipe(
        shape: .chamfered,
        border: .signalCorners,
        buttonChrome: .technical,
        backdrop: .draftingGrid,
        typography: .technical,
        motion: .precise,
        metrics: ThemeMetrics(
            panelCorner: 16,
            cardCorner: 10,
            controlCorner: 7,
            toolbarIconSize: 30
        ),
        clotheslineRail: .cyberTrack,
        clotheslineFastener: .tacticalLanyard
    )

    private static let pixelRecipe = ThemeRecipe(
        shape: .square,
        border: .pixelBevel,
        buttonChrome: .pixel,
        backdrop: .pixelGrid,
        typography: .pixel,
        motion: .stepped,
        metrics: ThemeMetrics(
            panelCorner: 0,
            cardCorner: 0,
            controlCorner: 0,
            toolbarIconSize: 32
        ),
        clotheslineRail: .pixelChain,
        clotheslineFastener: .pixelHook
    )

    private static let brutalismRecipe = ThemeRecipe(
        shape: .square,
        border: .single,
        buttonChrome: .brutal,
        backdrop: .plain,
        typography: .brutal,
        motion: .brutal,
        metrics: ThemeMetrics(
            panelCorner: 0,
            cardCorner: 0,
            controlCorner: 0,
            toolbarIconSize: 32
        ),
        clotheslineRail: .brutalBeam,
        clotheslineFastener: .brutalTack
    )

    static let styles: [ThemeStyleDefinition] = [
        ThemeStyleDefinition(
            id: .standard,
            nameZh: "默认现代",
            nameEn: "Standard",
            subtitleZh: "柔和圆角",
            subtitleEn: "Soft & Rounded",
            recipe: softRecipe
        ),
        ThemeStyleDefinition(
            id: .glass,
            nameZh: "流光玻璃",
            nameEn: "Liquid Glass",
            subtitleZh: "透光镜面",
            subtitleEn: "Translucent",
            recipe: glassRecipe,
            supportsTranslucency: true
        ),
        ThemeStyleDefinition(
            id: .cyberpunk,
            nameZh: "赛博朋克",
            nameEn: "Cyberpunk",
            subtitleZh: "切角网格",
            subtitleEn: "Chamfered HUD",
            recipe: cyberpunkRecipe
        ),
        ThemeStyleDefinition(
            id: .pixel,
            nameZh: "像素背包",
            nameEn: "Pixel Pack",
            subtitleZh: "像素硬边",
            subtitleEn: "Retro Bevel",
            recipe: pixelRecipe
        ),
        ThemeStyleDefinition(
            id: .brutalism,
            nameZh: "粗野主义",
            nameEn: "Brutalism",
            subtitleZh: "极简粗框",
            subtitleEn: "Raw Sharp",
            recipe: brutalismRecipe
        ),
    ]

    static let inkPalette = ThemePaletteDefinition(
        id: .ink,
        style: .standard,
        nameZh: "暗夜墨色",
        nameEn: "Midnight Ink",
        appearance: .dark,
        palette: ThemePalette(
            bgBase: Color(hex: 0x0B0E14),
            bgElevated: Color(hex: 0x121722),
            bgHighlight: Color(hex: 0x1A2230),
            bgHover: Color(hex: 0x253044),
            bgSidebar: Color(hex: 0x0F131C),
            textPrimary: Color(hex: 0xEEF2F8),
            textSecondary: Color(hex: 0xC7D0DF),
            textMuted: Color(hex: 0x8390A3),
            textDim: Color(hex: 0x5F6B7C),
            border: Color(hex: 0x2D394D),
            borderSubtle: Color.white.opacity(0.075),
            accent: Color(hex: 0xBB9AF7),
            accentSecondary: Color(hex: 0x7AA2F7),
            accentForeground: Color(hex: 0x101624),
            danger: Color(hex: 0xFF7A90),
            success: Color(hex: 0x73D5A2),
            warning: Color(hex: 0xF5C76A),
            kindText: Color(hex: 0x78A9FF),
            kindLink: Color(hex: 0xA995FF),
            kindImage: Color(hex: 0x63C8BE),
            qrTint: Color(hex: 0xB08CFF),
            trayShadowOpacity: 0.42,
            trayShadowRadius: 30,
            cardShadowSelectedOpacity: 0.22,
            cardShadowNormalOpacity: 0.10,
            elevatedShadowOpacity: 0.32,
            nsBgBase: NSColor(srgbRed: 0x0B / 255, green: 0x0E / 255, blue: 0x14 / 255, alpha: 1)
        )
    )

    static let paperPalette = ThemePaletteDefinition(
        id: .paper,
        style: .standard,
        nameZh: "晨雾微光",
        nameEn: "Morning Paper",
        appearance: .light,
        palette: ThemePalette(
            bgBase: Color(hex: 0xF2F4F8),
            bgElevated: Color(hex: 0xFFFFFF),
            bgHighlight: Color(hex: 0xE9EDF4),
            bgHover: Color(hex: 0xDDE4EE),
            bgSidebar: Color(hex: 0xECEFF5),
            textPrimary: Color(hex: 0x1B2430),
            textSecondary: Color(hex: 0x3A4656),
            textMuted: Color(hex: 0x6F7D90),
            textDim: Color(hex: 0x9BA6B4),
            border: Color(hex: 0xC9D2DE),
            borderSubtle: Color.black.opacity(0.07),
            accent: Color(hex: 0x586FD6),
            accentSecondary: Color(hex: 0x2B858A),
            accentForeground: Color.white,
            danger: Color(hex: 0xC94B67),
            success: Color(hex: 0x27865E),
            warning: Color(hex: 0xA56B00),
            kindText: Color(hex: 0x386FC5),
            kindLink: Color(hex: 0x7556B8),
            kindImage: Color(hex: 0x267F78),
            qrTint: Color(hex: 0x7659B5),
            trayShadowOpacity: 0.13,
            trayShadowRadius: 24,
            cardShadowSelectedOpacity: 0.11,
            cardShadowNormalOpacity: 0.045,
            elevatedShadowOpacity: 0.11,
            nsBgBase: NSColor(srgbRed: 0xF2 / 255, green: 0xF4 / 255, blue: 0xF8 / 255, alpha: 1)
        )
    )

    static let sakuraPalette = ThemePaletteDefinition(
        id: .sakura,
        style: .standard,
        nameZh: "绯樱粉",
        nameEn: "Sakura Pink",
        appearance: .light,
        palette: ThemePalette(
            bgBase: Color(hex: 0xFFF7FA),
            bgElevated: Color(hex: 0xFFFFFF),
            bgHighlight: Color(hex: 0xFFEBF2),
            bgHover: Color(hex: 0xFFE0EC),
            bgSidebar: Color(hex: 0xFFF2F7),
            textPrimary: Color(hex: 0x2E2429),
            textSecondary: Color(hex: 0x5C4D55),
            textMuted: Color(hex: 0x877680),
            textDim: Color(hex: 0xB3A2AC),
            border: Color(hex: 0xFAD3E1),
            borderSubtle: Color(hex: 0xEE5E8F, opacity: 0.12),
            accent: Color(hex: 0xEE5E8F),
            accentSecondary: Color(hex: 0xE66E85),
            accentForeground: Color.white,
            danger: Color(hex: 0xDF465B),
            success: Color(hex: 0x2FA075),
            warning: Color(hex: 0xC47E19),
            kindText: Color(hex: 0x4B84CE),
            kindLink: Color(hex: 0x8D6CD8),
            kindImage: Color(hex: 0x2F9E8F),
            qrTint: Color(hex: 0xE35D8D),
            trayShadowOpacity: 0.09,
            trayShadowRadius: 24,
            cardShadowSelectedOpacity: 0.09,
            cardShadowNormalOpacity: 0.035,
            elevatedShadowOpacity: 0.08,
            nsBgBase: NSColor(srgbRed: 0xFF / 255, green: 0xF7 / 255, blue: 0xFA / 255, alpha: 1)
        )
    )

    static let glassLightPalette = ThemePaletteDefinition(
        id: .glassLight,
        style: .glass,
        nameZh: "冰蓝流光",
        nameEn: "Frosted Ice",
        appearance: .light,
        palette: ThemePalette(
            bgBase: Color(hex: 0xF7F8FA),
            bgElevated: Color.white.opacity(0.90),
            bgHighlight: Color(hex: 0xF0F2F5, opacity: 0.74),
            bgHover: Color(hex: 0xE7EAF0, opacity: 0.84),
            bgSidebar: Color(hex: 0xF2F4F7, opacity: 0.72),
            textPrimary: Color(hex: 0x111A26),
            textSecondary: Color(hex: 0x344152),
            textMuted: Color(hex: 0x647182),
            textDim: Color(hex: 0x8B96A6),
            border: Color(hex: 0x1D2430, opacity: 0.12),
            borderSubtle: Color(hex: 0x1D2430, opacity: 0.08),
            accent: Color(hex: 0x0A84FF),
            accentSecondary: Color(hex: 0x6E5CF6),
            accentForeground: Color.white,
            danger: Color(hex: 0xD92D55),
            success: Color(hex: 0x16845B),
            warning: Color(hex: 0xA96700),
            kindText: Color(hex: 0x0A72D8),
            kindLink: Color(hex: 0x6750C9),
            kindImage: Color(hex: 0x148072),
            qrTint: Color(hex: 0x735ACB),
            trayShadowOpacity: 0.14,
            trayShadowRadius: 26,
            cardShadowSelectedOpacity: 0.12,
            cardShadowNormalOpacity: 0.05,
            elevatedShadowOpacity: 0.12,
            nsBgBase: NSColor(srgbRed: 0xF7 / 255, green: 0xF8 / 255, blue: 0xFA / 255, alpha: 1)
        )
    )

    static let glassDarkPalette = ThemePaletteDefinition(
        id: .glassDark,
        style: .glass,
        nameZh: "曜石流光",
        nameEn: "Obsidian Glass",
        appearance: .dark,
        palette: ThemePalette(
            bgBase: Color(hex: 0x0F1218),
            bgElevated: Color(hex: 0x1A1F29, opacity: 0.78),
            bgHighlight: Color(hex: 0x252C38, opacity: 0.68),
            bgHover: Color(hex: 0x303948, opacity: 0.80),
            bgSidebar: Color(hex: 0x0B0E13, opacity: 0.72),
            textPrimary: Color(hex: 0xEEF3FA),
            textSecondary: Color(hex: 0xC3CCD9),
            textMuted: Color(hex: 0x8893A4),
            textDim: Color(hex: 0x5E6878),
            border: Color(hex: 0xDCE8FF, opacity: 0.14),
            borderSubtle: Color(hex: 0xDCE8FF, opacity: 0.095),
            accent: Color(hex: 0x38A3FF),
            accentSecondary: Color(hex: 0x8F7BFF),
            accentForeground: Color.white,
            danger: Color(hex: 0xFF6B8B),
            success: Color(hex: 0x4ADE9B),
            warning: Color(hex: 0xFBBF49),
            kindText: Color(hex: 0x60B2FF),
            kindLink: Color(hex: 0xA896FF),
            kindImage: Color(hex: 0x4FD1C5),
            qrTint: Color(hex: 0xA28BFF),
            trayShadowOpacity: 0.44,
            trayShadowRadius: 28,
            cardShadowSelectedOpacity: 0.24,
            cardShadowNormalOpacity: 0.12,
            elevatedShadowOpacity: 0.34,
            nsBgBase: NSColor(srgbRed: 0x0F / 255, green: 0x12 / 255, blue: 0x18 / 255, alpha: 1)
        )
    )

    static let cyberNightPalette = ThemePaletteDefinition(
        id: .cyberNight,
        style: .cyberpunk,
        nameZh: "夜城霓虹",
        nameEn: "Night City",
        appearance: .dark,
        palette: ThemePalette(
            bgBase: Color(hex: 0x08090B),
            bgElevated: Color(hex: 0x12161C),
            bgHighlight: Color(hex: 0x1B222B),
            bgHover: Color(hex: 0x252E38),
            bgSidebar: Color(hex: 0x0D1014),
            textPrimary: Color(hex: 0xEAFBFF),
            textSecondary: Color(hex: 0xC3D4D9),
            textMuted: Color(hex: 0x82949B),
            textDim: Color(hex: 0x536168),
            border: Color(hex: 0x168D99),
            borderSubtle: Color(hex: 0x00F0FF).opacity(0.24),
            accent: Color(hex: 0xFCEE0A),
            accentSecondary: Color(hex: 0x00F0FF),
            accentForeground: Color(hex: 0x08090B),
            danger: Color(hex: 0xFF2A4F),
            success: Color(hex: 0x34F5A4),
            warning: Color(hex: 0xFCEE0A),
            kindText: Color(hex: 0x00F0FF),
            kindLink: Color(hex: 0xB892FF),
            kindImage: Color(hex: 0x34F5A4),
            qrTint: Color(hex: 0xFF2A4F),
            trayShadowOpacity: 0.46,
            trayShadowRadius: 24,
            cardShadowSelectedOpacity: 0.24,
            cardShadowNormalOpacity: 0.11,
            elevatedShadowOpacity: 0.34,
            nsBgBase: NSColor(srgbRed: 0x08 / 255, green: 0x09 / 255, blue: 0x0B / 255, alpha: 1)
        )
    )

    static let pixelNightPalette = ThemePaletteDefinition(
        id: .pixelNight,
        style: .pixel,
        nameZh: "暗夜地牢",
        nameEn: "Retro RPG",
        appearance: .dark,
        palette: ThemePalette(
            bgBase: Color(hex: 0x17182B),
            bgElevated: Color(hex: 0x262A43),
            bgHighlight: Color(hex: 0x343B5A),
            bgHover: Color(hex: 0x465273),
            bgSidebar: Color(hex: 0x111322),
            textPrimary: Color(hex: 0xFFF3C4),
            textSecondary: Color(hex: 0xCAD1C5),
            textMuted: Color(hex: 0x8B9BB4),
            textDim: Color(hex: 0x596681),
            border: Color(hex: 0x0B0D18),
            borderSubtle: Color(hex: 0x596681),
            accent: Color(hex: 0xFFD35A),
            accentSecondary: Color(hex: 0x55C4D3),
            accentForeground: Color(hex: 0x17182B),
            danger: Color(hex: 0xE05263),
            success: Color(hex: 0x64C260),
            warning: Color(hex: 0xF29B42),
            kindText: Color(hex: 0x55C4D3),
            kindLink: Color(hex: 0xA98AD4),
            kindImage: Color(hex: 0x64C260),
            qrTint: Color(hex: 0xFFD35A),
            trayShadowOpacity: 0.82,
            trayShadowRadius: 0,
            cardShadowSelectedOpacity: 0.92,
            cardShadowNormalOpacity: 0.72,
            elevatedShadowOpacity: 0.78,
            nsBgBase: NSColor(srgbRed: 0x17 / 255, green: 0x18 / 255, blue: 0x2B / 255, alpha: 1)
        )
    )

    static let brutalDarkPalette = ThemePaletteDefinition(
        id: .brutalDark,
        style: .brutalism,
        nameZh: "暗黑工业",
        nameEn: "Carbon Signal",
        appearance: .dark,
        palette: ThemePalette(
            bgBase: Color(hex: 0x0A0A0A),
            bgElevated: Color(hex: 0x0A0A0A),
            bgHighlight: Color(hex: 0x171717),
            bgHover: Color(hex: 0x242424),
            bgSidebar: Color(hex: 0x0A0A0A),
            textPrimary: Color.white,
            textSecondary: Color.white,
            textMuted: Color.white.opacity(0.72),
            textDim: Color.white.opacity(0.46),
            border: Color.white.opacity(0.42),
            borderSubtle: Color.white.opacity(0.25),
            accent: Color(hex: 0xF25C2A),
            accentSecondary: Color(hex: 0x38D9E8),
            accentForeground: Color(hex: 0x0A0A0A),
            danger: Color(hex: 0xFF3B5C),
            success: Color(hex: 0x2CE59B),
            warning: Color(hex: 0xF5A623),
            kindText: Color(hex: 0x38D9E8),
            kindLink: Color(hex: 0xFF6B8B),
            kindImage: Color(hex: 0xF25C2A),
            qrTint: Color(hex: 0x38D9E8),
            trayShadowOpacity: 0,
            trayShadowRadius: 0,
            cardShadowSelectedOpacity: 0,
            cardShadowNormalOpacity: 0,
            elevatedShadowOpacity: 0,
            nsBgBase: NSColor(srgbRed: 0x0A / 255, green: 0x0A / 255, blue: 0x0A / 255, alpha: 1)
        )
    )

    static let brutalLightPalette = ThemePaletteDefinition(
        id: .brutalLight,
        style: .brutalism,
        nameZh: "报刊白纸",
        nameEn: "Newsprint",
        appearance: .light,
        palette: ThemePalette(
            bgBase: Color(hex: 0xF5F3EC),
            bgElevated: Color(hex: 0xFFFFFF),
            bgHighlight: Color(hex: 0xEAE6DC),
            bgHover: Color(hex: 0xDDD7C9),
            bgSidebar: Color(hex: 0xEFECE3),
            textPrimary: Color(hex: 0x0A0A0A),
            textSecondary: Color(hex: 0x1F1F1F),
            textMuted: Color(hex: 0x525252),
            textDim: Color(hex: 0x7A7A7A),
            border: Color(hex: 0x0A0A0A),
            borderSubtle: Color(hex: 0x0A0A0A, opacity: 0.45),
            accent: Color(hex: 0xD9381E),
            accentSecondary: Color(hex: 0x1D4ED8),
            accentForeground: Color(hex: 0xFFFFFF),
            danger: Color(hex: 0xC81E3A),
            success: Color(hex: 0x0F7A53),
            warning: Color(hex: 0xB85D00),
            kindText: Color(hex: 0x1D4ED8),
            kindLink: Color(hex: 0xB8255F),
            kindImage: Color(hex: 0x0F7A53),
            qrTint: Color(hex: 0x1D4ED8),
            trayShadowOpacity: 0,
            trayShadowRadius: 0,
            cardShadowSelectedOpacity: 0,
            cardShadowNormalOpacity: 0,
            elevatedShadowOpacity: 0,
            nsBgBase: NSColor(srgbRed: 0xF5 / 255, green: 0xF3 / 255, blue: 0xEC / 255, alpha: 1)
        )
    )

    static let palettes: [ThemePaletteDefinition] = [
        inkPalette,
        paperPalette,
        sakuraPalette,
        glassLightPalette,
        glassDarkPalette,
        cyberNightPalette,
        pixelNightPalette,
        brutalDarkPalette,
        brutalLightPalette,
    ]

    static let ink: ThemeDefinition = definition(for: ThemePaletteID.ink)

    static func styleDefinition(for style: ThemeStyle) -> ThemeStyleDefinition {
        styles.first { $0.id == style } ?? styles[0]
    }

    static func palettes(for style: ThemeStyle) -> [ThemePaletteDefinition] {
        palettes.filter { $0.style == style }
    }

    static func paletteDefinition(for paletteID: ThemePaletteID) -> ThemePaletteDefinition {
        palettes.first { $0.id == paletteID } ?? inkPalette
    }

    static func definition(for paletteID: ThemePaletteID) -> ThemeDefinition {
        let paletteDef = paletteDefinition(for: paletteID)
        let styleDef = styleDefinition(for: paletteDef.style)
        return ThemeDefinition(
            style: styleDef.id,
            paletteID: paletteDef.id,
            styleNameZh: styleDef.nameZh,
            styleNameEn: styleDef.nameEn,
            paletteNameZh: paletteDef.nameZh,
            paletteNameEn: paletteDef.nameEn,
            appearance: paletteDef.appearance,
            palette: paletteDef.palette,
            recipe: styleDef.recipe,
            supportsTranslucency: true
        )
    }

    static func definition(
        for style: ThemeStyle,
        selection: ThemeColorSelection?,
        systemAppearance: AppAppearance
    ) -> ThemeDefinition {
        let paletteID = style.resolvedPalette(for: selection, systemAppearance: systemAppearance)
        return definition(for: paletteID)
    }

    static func definition(for theme: AppTheme) -> ThemeDefinition {
        let components = theme.themeComponents
        return definition(for: components.style, selection: components.selection, systemAppearance: .dark)
    }
}

/// Process-wide current theme for token lookups and AppKit bridges.
/// Written only from the main actor via settings load/update; safe for UI token reads.
enum PanelTheme {
    nonisolated(unsafe) private(set) static var style: ThemeStyle = .standard
    nonisolated(unsafe) private(set) static var colorSelection: ThemeColorSelection = .palette(.ink)
    nonisolated(unsafe) private(set) static var paletteID: ThemePaletteID = .ink
    nonisolated(unsafe) private(set) static var systemAppearance: AppAppearance = .dark
    nonisolated(unsafe) private(set) static var current: ThemeDefinition = ThemeCatalog.ink
    /// 兼容旧接口：每个半透明形态的实度增量。
    nonisolated(unsafe) private(set) static var surfaceSolidityByStyle: [ThemeStyle: Double] = [:]
    /// 每个主题形态的表面不透明度（0.50–1.0），来自设置。
    nonisolated(unsafe) private(set) static var surfaceOpacityByStyle: [ThemeStyle: Double] = [:]
    /// macOS 26+ 流光玻璃是否优先使用系统原生液态玻璃材质。
    nonisolated(unsafe) private(set) static var prefersNativeLiquidGlass: Bool = true
    /// 当前生效的晾衣架横杆软硬度（0 = 刚性，1 = 最软）。
    nonisolated(unsafe) private(set) static var clotheslineRailSoftness: Double = ClotheslineRailSoftness.defaultSoftness(for: .standard)

    /// 兼容旧调用方的一维主题标识。
    static var theme: AppTheme {
        AppTheme.legacyApproximation(style: style, palette: paletteID)
    }

    /// 当前主题生效的表面不透明度（原生液态玻璃 0.0–1.0，其余形态 0.50–1.0）。
    static var surfaceOpacity: Double {
        let allowsNativeRange = supportsNativeLiquidGlass && style == .glass && prefersNativeLiquidGlass
        if let override = surfaceOpacityByStyle[style] {
            return ThemeSurfaceOpacity.clampedOpacity(
                override,
                for: style,
                allowsNativeLiquidGlass: allowsNativeRange
            )
        }
        return ThemeSurfaceOpacity.defaultOpacity(for: style)
    }

    /// 当前主题是否处于半透明状态（非晾衣架面板据此启用系统毛玻璃）。
    static var isTranslucent: Bool {
        surfaceOpacity < 0.995
    }

    /// 当前运行系统是否具备 macOS 26+ 原生 Liquid Glass API。
    static var supportsNativeLiquidGlass: Bool {
        if #available(macOS 26.0, *) {
            return true
        }
        return false
    }

    /// 当前主题是否应以 macOS 26+ 原生 Liquid Glass 材质渲染。
    static var usesNativeLiquidGlass: Bool {
        NativeLiquidGlassPolicy.isActive(
            style: style,
            prefersNativeLiquidGlass: prefersNativeLiquidGlass,
            surfaceOpacity: surfaceOpacity,
            supportsNativeLiquidGlass: supportsNativeLiquidGlass
        )
    }

    /// 兼容旧接口：当前主题生效的表面实度增量。
    static var surfaceSolidity: Double {
        ThemeSurfaceOpacity.legacySolidity(fromOpacity: surfaceOpacity, for: style)
    }

    @MainActor
    static func currentSystemAppearance() -> AppAppearance {
        guard let app = NSApp else { return .dark }
        return app.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
    }

    @MainActor
    static func apply(
        style: ThemeStyle,
        colorSelection: ThemeColorSelection,
        surfaceSolidity: [ThemeStyle: Double]? = nil,
        surfaceOpacity: [ThemeStyle: Double]? = nil,
        prefersNativeLiquidGlass: Bool? = nil,
        clotheslineRailSoftness: Double? = nil,
        systemAppearance: AppAppearance? = nil
    ) {
        let resolvedAppearance = systemAppearance ?? currentSystemAppearance()
        let normalized = style.normalizedSelection(colorSelection)
        let resolvedPalette = style.resolvedPalette(for: normalized, systemAppearance: resolvedAppearance)
        let resolvedSoftness = ClotheslineRailSoftness.clamped(
            clotheslineRailSoftness ?? ClotheslineRailSoftness.defaultSoftness(for: style)
        )

        self.style = style
        self.colorSelection = normalized
        self.paletteID = resolvedPalette
        self.systemAppearance = resolvedAppearance
        self.clotheslineRailSoftness = resolvedSoftness
        if let prefersNativeLiquidGlass {
            self.prefersNativeLiquidGlass = prefersNativeLiquidGlass
        }
        if let surfaceSolidity { surfaceSolidityByStyle = surfaceSolidity }
        if let surfaceOpacity {
            surfaceOpacityByStyle = surfaceOpacity
        } else if let surfaceSolidity, let glassSolidity = surfaceSolidity[.glass], glassSolidity > 0.001 {
            surfaceOpacityByStyle[.glass] = ThemeSurfaceOpacity.opacityFromLegacySolidity(glassSolidity, for: .glass)
        }
        let effectiveOpacity = surfaceOpacityByStyle[style]
            .map(ThemeSurfaceOpacity.clampedOpacity)
            ?? ThemeSurfaceOpacity.defaultOpacity(for: style)
        let base = ThemeCatalog.definition(for: resolvedPalette)
        current = base.applyingSurfaceOpacity(effectiveOpacity)
    }

    @MainActor
    static func apply(_ theme: AppTheme, surfaceSolidity: [AppTheme: Double]? = nil) {
        let components = theme.themeComponents
        let styleSolidity: [ThemeStyle: Double]? = surfaceSolidity.map { dict in
            var mapped: [ThemeStyle: Double] = [:]
            for (legacyTheme, value) in dict {
                mapped[legacyTheme.themeComponents.style] = ThemeSurfaceOpacity.clamped(value)
            }
            return mapped
        }
        apply(
            style: components.style,
            colorSelection: components.selection,
            surfaceSolidity: styleSolidity
        )
    }

    static var nsAppearance: NSAppearance? {
        NSAppearance(named: current.appearance == .dark ? .darkAqua : .aqua)
    }

    static var preferredColorScheme: ColorScheme {
        current.appearance == .dark ? .dark : .light
    }
}

/// Observable façade so SwiftUI trees re-render when the active theme or system appearance changes.
/// Static `PanelTheme` alone does not invalidate view bodies (lazy rows stay stale until hover).
@MainActor
final class PanelThemeController: ObservableObject {
    static let shared = PanelThemeController()

    private(set) var style: ThemeStyle = .standard
    private(set) var paletteID: ThemePaletteID = .ink
    /// Bumps once on every apply so dependents refresh in a single objectWillChange pass.
    @Published private(set) var revision: UInt = 0
    var onSystemAppearanceThemeChanged: (() -> Void)?

    private var hasAppliedInitialTheme = false
    private var appearanceObservation: NSKeyValueObservation?

    var theme: AppTheme {
        AppTheme.legacyApproximation(style: style, palette: paletteID)
    }

    private init() {
        style = PanelTheme.style
        paletteID = PanelTheme.paletteID
    }

    func startObservingSystemAppearance() {
        guard appearanceObservation == nil, let app = NSApp else { return }
        appearanceObservation = app.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.handleSystemAppearanceChanged()
            }
        }
    }

    private func handleSystemAppearanceChanged() {
        let nextAppearance = PanelTheme.currentSystemAppearance()
        guard PanelTheme.colorSelection == .system,
              nextAppearance != PanelTheme.systemAppearance
        else { return }
        apply(
            style: PanelTheme.style,
            colorSelection: PanelTheme.colorSelection,
            surfaceSolidity: nil,
            prefersNativeLiquidGlass: PanelTheme.prefersNativeLiquidGlass,
            clotheslineRailSoftness: PanelTheme.clotheslineRailSoftness,
            systemAppearance: nextAppearance
        )
        onSystemAppearanceThemeChanged?()
    }

    func apply(settings: AppSettings) {
        apply(
            style: settings.themeStyle,
            colorSelection: settings.themeColorSelection,
            surfaceSolidity: settings.themeStyleSurfaceSolidity,
            surfaceOpacity: settings.themeStyleSurfaceOpacity,
            prefersNativeLiquidGlass: settings.prefersNativeLiquidGlass,
            clotheslineRailSoftness: settings.effectiveClotheslineRailSoftness
        )
    }

    func apply(
        style: ThemeStyle,
        colorSelection: ThemeColorSelection,
        surfaceSolidity: [ThemeStyle: Double]? = nil,
        surfaceOpacity: [ThemeStyle: Double]? = nil,
        prefersNativeLiquidGlass: Bool? = nil,
        clotheslineRailSoftness: Double? = nil,
        systemAppearance: AppAppearance? = nil
    ) {
        let resolvedAppearance = systemAppearance ?? PanelTheme.currentSystemAppearance()
        let normalizedSelection = style.normalizedSelection(colorSelection)
        let resolvedPalette = style.resolvedPalette(for: normalizedSelection, systemAppearance: resolvedAppearance)
        let resolvedSoftness = ClotheslineRailSoftness.clamped(
            clotheslineRailSoftness ?? ClotheslineRailSoftness.defaultSoftness(for: style)
        )
        let solidityUnchanged = surfaceSolidity == nil || surfaceSolidity == PanelTheme.surfaceSolidityByStyle
        let opacityUnchanged = surfaceOpacity == nil || surfaceOpacity == PanelTheme.surfaceOpacityByStyle
        let nativeGlassUnchanged = prefersNativeLiquidGlass == nil || prefersNativeLiquidGlass == PanelTheme.prefersNativeLiquidGlass
        let softnessUnchanged = abs(resolvedSoftness - PanelTheme.clotheslineRailSoftness) < 0.0001
        if hasAppliedInitialTheme
            && self.style == style
            && self.paletteID == resolvedPalette
            && PanelTheme.colorSelection == normalizedSelection
            && solidityUnchanged
            && opacityUnchanged
            && nativeGlassUnchanged
            && softnessUnchanged
        {
            return
        }
        hasAppliedInitialTheme = true
        PanelTheme.apply(
            style: style,
            colorSelection: normalizedSelection,
            surfaceSolidity: surfaceSolidity,
            surfaceOpacity: surfaceOpacity,
            prefersNativeLiquidGlass: prefersNativeLiquidGlass,
            clotheslineRailSoftness: resolvedSoftness,
            systemAppearance: resolvedAppearance
        )
        self.style = style
        self.paletteID = resolvedPalette
        revision &+= 1
    }

    /// 兼容旧接口：按一维 `AppTheme` 应用主题。
    func apply(_ theme: AppTheme, surfaceSolidity: [AppTheme: Double]? = nil) {
        let components = theme.themeComponents
        let styleSolidity: [ThemeStyle: Double]? = surfaceSolidity.map { dict in
            var mapped: [ThemeStyle: Double] = [:]
            for (legacyTheme, value) in dict {
                mapped[legacyTheme.themeComponents.style] = ThemeSurfaceOpacity.clamped(value)
            }
            return mapped
        }
        apply(
            style: components.style,
            colorSelection: components.selection,
            surfaceSolidity: styleSolidity
        )
    }

    func notifyLanguageChanged() {
        revision &+= 1
    }

    var nsAppearance: NSAppearance? { PanelTheme.nsAppearance }
    var preferredColorScheme: ColorScheme { PanelTheme.preferredColorScheme }
}

// MARK: - Design tokens

/// PastePlus semantic visual tokens. All feature views should resolve color and motion here.
enum PanelDesign {
    static var recipe: ThemeRecipe { PanelTheme.current.recipe }
    static var isDark: Bool { PanelTheme.current.appearance == .dark }
    static var isPixel: Bool { recipe.buttonChrome == .pixel }
    static var isBrutal: Bool { recipe.buttonChrome == .brutal }
    static var usesHardShadow: Bool { isPixel }

    /// 晾衣架形态专用语义令牌：完全由当前形态配方（`recipe`）与配色令牌（`palette`）驱动，不针对单配色写特判。
    enum Clothesline {
        static var railStyle: ThemeClotheslineRailStyle { recipe.clotheslineRail }
        static var fastenerStyle: ThemeClotheslineFastenerStyle { recipe.clotheslineFastener }
        static var railSoftness: Double { PanelTheme.clotheslineRailSoftness }

        /// 相对基准 `ClotheslineLayout.hangGap` 的额外悬垂偏移（pt）。
        /// 绳结/双吊线/铁环需要露出悬挂结构故略微下垂；图钉则略微上提紧贴工字钢横梁。
        static var hangDropOffset: CGFloat {
            switch fastenerStyle {
            case .knottedCord: 8
            case .dualCables: 9
            case .tacticalLanyard: 8
            case .pixelHook: 7
            case .brutalTack: -2
            }
        }

        /// 统一对齐 `ClotheslineLayout` 横杆中心线（`rodInset + rodThickness / 2 = 13pt`）。
        static var rodVisualThickness: CGFloat {
            railStyle == .brushedMetal ? CGFloat(ClotheslineLayout.rodThickness) : 8
        }

        static var rodTopOffset: CGFloat {
            CGFloat(ClotheslineLayout.rodInset + ClotheslineLayout.rodThickness / 2) - rodVisualThickness / 2
        }

        /// 端帽内缩偏移，避免横杆从端帽外侧冒头。
        static var finialInset: CGFloat {
            switch railStyle {
            case .brushedMetal, .glassTube, .pixelChain: 11
            case .cyberTrack: 12
            case .brutalBeam: 10
            }
        }

        /// 悬挂件视觉令牌：五套物理悬挂形态共用一套语义结构，视图层不硬编码颜色或阴影。
        struct FastenerTokens {
            let style: ThemeClotheslineFastenerStyle
            let hangDropOffset: CGFloat
            let primaryColor: Color
            let secondaryColor: Color
            let highlightColor: Color
            let hardwareColor: Color
            let hardwareAccentColor: Color
            let borderColor: Color
            let cavityColor: Color
            let shadowColor: Color
            let shadowRadius: CGFloat
            let shadowOffset: CGSize
        }

        static func fastenerTokens(isSelected: Bool) -> FastenerTokens {
            switch fastenerStyle {
            case .knottedCord:
                return FastenerTokens(
                    style: .knottedCord,
                    hangDropOffset: hangDropOffset,
                    primaryColor: isSelected
                        ? accent
                        : (isDark
                            ? Color(red: 0.78, green: 0.65, blue: 0.48)
                            : Color(red: 0.68, green: 0.52, blue: 0.34)),
                    secondaryColor: isSelected
                        ? accent.opacity(0.68)
                        : (isDark
                            ? Color(red: 0.52, green: 0.41, blue: 0.28)
                            : Color(red: 0.48, green: 0.35, blue: 0.21)),
                    highlightColor: Color.white.opacity(isSelected ? 0.55 : (isDark ? 0.28 : 0.42)),
                    hardwareColor: isSelected
                        ? accent
                        : (isDark ? Color(white: 0.74) : Color(white: 0.46)),
                    hardwareAccentColor: isSelected ? accentForeground : Color.white.opacity(0.65),
                    borderColor: Color.black.opacity(isDark ? 0.52 : 0.30),
                    cavityColor: bgBase.opacity(0.92),
                    shadowColor: Color.black.opacity(isSelected ? 0.34 : 0.24),
                    shadowRadius: 1.6,
                    shadowOffset: CGSize(width: 0, height: 1.2)
                )

            case .dualCables:
                return FastenerTokens(
                    style: .dualCables,
                    hangDropOffset: hangDropOffset,
                    primaryColor: isSelected
                        ? accent
                        : (isDark ? Color.white.opacity(0.58) : Color(white: 0.42).opacity(0.65)),
                    secondaryColor: isSelected
                        ? accentSecondary
                        : (isDark ? Color.white.opacity(0.26) : Color.white.opacity(0.88)),
                    highlightColor: Color.white.opacity(isSelected ? 0.85 : (isDark ? 0.65 : 0.96)),
                    hardwareColor: isSelected
                        ? accent
                        : (isDark ? Color.white.opacity(0.45) : Color(white: 0.55)),
                    hardwareAccentColor: isSelected ? accentSecondary : accent.opacity(0.55),
                    borderColor: isSelected
                        ? Color.white.opacity(0.75)
                        : (isDark ? Color.white.opacity(0.32) : Color.black.opacity(0.22)),
                    cavityColor: isDark ? Color.black.opacity(0.55) : Color.black.opacity(0.22),
                    shadowColor: Color.black.opacity(isSelected ? 0.26 : 0.16),
                    shadowRadius: 2.0,
                    shadowOffset: CGSize(width: 0, height: 1)
                )

            case .tacticalLanyard:
                return FastenerTokens(
                    style: .tacticalLanyard,
                    hangDropOffset: hangDropOffset,
                    primaryColor: isSelected ? accent : bgHover,
                    secondaryColor: isSelected ? accent.opacity(0.76) : bgBase,
                    highlightColor: isSelected ? accentForeground : accentSecondary,
                    hardwareColor: isSelected ? accentForeground : accentSecondary,
                    hardwareAccentColor: isSelected ? accentForeground : accent,
                    borderColor: isSelected ? accent : accentSecondary.opacity(0.85),
                    cavityColor: bgBase,
                    shadowColor: Color.black.opacity(isSelected ? 0.44 : 0.34),
                    shadowRadius: 2.0,
                    shadowOffset: CGSize(width: 0, height: 1.5)
                )

            case .pixelHook:
                return FastenerTokens(
                    style: .pixelHook,
                    hangDropOffset: hangDropOffset,
                    primaryColor: isSelected ? accent : bgHover,
                    secondaryColor: isSelected ? warning : bgHighlight,
                    highlightColor: isSelected ? Color.white.opacity(0.55) : borderSubtle,
                    hardwareColor: isSelected ? accentForeground : accentSecondary,
                    hardwareAccentColor: isSelected ? accent : accentSecondary,
                    borderColor: border,
                    cavityColor: bgBase,
                    shadowColor: border,
                    shadowRadius: 0,
                    shadowOffset: CGSize(width: 2, height: 2)
                )

            case .brutalTack:
                return FastenerTokens(
                    style: .brutalTack,
                    hangDropOffset: hangDropOffset,
                    primaryColor: isSelected ? accent : bgElevated,
                    secondaryColor: isSelected ? accentForeground : bgHighlight,
                    highlightColor: isSelected ? accentForeground : textPrimary,
                    hardwareColor: isSelected ? accentForeground : textPrimary,
                    hardwareAccentColor: accent,
                    borderColor: textPrimary,
                    cavityColor: textPrimary,
                    shadowColor: Color.clear,
                    shadowRadius: 0,
                    shadowOffset: .zero
                )
            }
        }

        static var rodColors: [Color] {
            switch railStyle {
            case .brushedMetal:
                return isDark
                    ? [Color(white: 0.72), Color(white: 0.56), Color(white: 0.38)]
                    : [Color(white: 0.97), Color(white: 0.80), Color(white: 0.56)]
            case .glassTube:
                return isDark
                    ? [Color.white.opacity(0.24), bgElevated, Color.black.opacity(0.32)]
                    : [Color.white.opacity(0.94), bgElevated, Color(hex: 0xDDE2EA, opacity: 0.65)]
            case .cyberTrack:
                return [bgHover, bgElevated, bgBase]
            case .pixelChain:
                return [bgHover, bgElevated, border]
            case .brutalBeam:
                return [bgElevated, bgElevated]
            }
        }

        static var railAccentDetail: Color {
            switch railStyle {
            case .brushedMetal: Color.white.opacity(isDark ? 0.45 : 0.85)
            case .glassTube: Color.white.opacity(isDark ? 0.42 : 0.92)
            case .cyberTrack: accentSecondary.opacity(0.85)
            case .pixelChain: borderSubtle
            case .brutalBeam: textPrimary
            }
        }

        static var railSecondaryDetail: Color {
            switch railStyle {
            case .brushedMetal: Color.black.opacity(0.28)
            case .glassTube: accentSecondary.opacity(isDark ? 0.24 : 0.16)
            case .cyberTrack: accent
            case .pixelChain: bgHighlight
            case .brutalBeam: bgElevated
            }
        }

        static var rodTopHighlight: Color {
            switch railStyle {
            case .brushedMetal: Color.white.opacity(isDark ? 0.45 : 0.85)
            case .glassTube: Color.white.opacity(isDark ? 0.42 : 0.92)
            case .cyberTrack: accentSecondary.opacity(0.75)
            case .pixelChain: borderSubtle
            case .brutalBeam: textPrimary
            }
        }

        static var rodBottomCrease: Color {
            switch railStyle {
            case .brushedMetal: Color.black.opacity(0.28)
            case .glassTube: isDark ? Color.black.opacity(0.40) : Color(hex: 0x1D2430, opacity: 0.16)
            case .cyberTrack: border.opacity(0.75)
            case .pixelChain: border
            case .brutalBeam: textPrimary
            }
        }

        static var rodShadow: Color {
            switch railStyle {
            case .brutalBeam: Color.clear
            case .pixelChain: border.opacity(0.65)
            case .cyberTrack: Color.black.opacity(0.34)
            case .brushedMetal, .glassTube: Color.black.opacity(0.20)
            }
        }

        static var rodShadowHeight: CGFloat {
            switch railStyle {
            case .brutalBeam: 0
            case .pixelChain: 2
            case .cyberTrack: 7
            case .brushedMetal: 8
            case .glassTube: 9
            }
        }

        static var finialColors: [Color] {
            switch railStyle {
            case .brushedMetal:
                return isDark
                    ? [Color(white: 0.76), Color(white: 0.44)]
                    : [Color(white: 0.98), Color(white: 0.60)]
            case .glassTube:
                return isDark
                    ? [Color.white.opacity(0.38), bgElevated]
                    : [Color.white.opacity(0.96), Color(hex: 0xE2E6ED, opacity: 0.90)]
            case .cyberTrack:
                return [bgHover, bgBase]
            case .pixelChain:
                return [bgHighlight, bgElevated]
            case .brutalBeam:
                return [accent, accent]
            }
        }

        static var finialBorder: Color {
            switch railStyle {
            case .brushedMetal: Color.black.opacity(0.25)
            case .glassTube: border
            case .cyberTrack: accentSecondary
            case .pixelChain: border
            case .brutalBeam: textPrimary
            }
        }

        static var finialCoreColor: Color {
            switch railStyle {
            case .brushedMetal: Color.white.opacity(isDark ? 0.35 : 0.70)
            case .glassTube: accent.opacity(isDark ? 0.55 : 0.35)
            case .cyberTrack: danger
            case .pixelChain: accent
            case .brutalBeam: textPrimary
            }
        }

        static var finialShadow: Color {
            switch railStyle {
            case .brutalBeam: Color.clear
            case .pixelChain: border
            case .brushedMetal, .glassTube, .cyberTrack: Color.black.opacity(0.25)
            }
        }

        static var cardCorner: CGFloat {
            switch recipe.shape {
            case .square: 0
            case .chamfered: min(cardRadius, 10)
            case .rounded: min(cardRadius, 14)
            }
        }

        static func cardShadowColor(isRaised: Bool) -> Color {
            if isBrutal { return .clear }
            if usesHardShadow { return border }
            return Color.black.opacity(isRaised ? 0.34 : 0.24)
        }

        static func cardShadowRadius(isRaised: Bool) -> CGFloat {
            if isBrutal || usesHardShadow { return 0 }
            return isRaised ? 14 : 8
        }

        static var cardShadowOffset: CGSize {
            if isBrutal { return .zero }
            if usesHardShadow { return CGSize(width: 3, height: 3) }
            return CGSize(width: 0, height: 5)
        }
    }

    // MARK: - Backgrounds (theme-dependent)

    static var bgBase: Color { PanelTheme.current.palette.bgBase }
    static var bgElevated: Color { PanelTheme.current.palette.bgElevated }
    static var bgHighlight: Color { PanelTheme.current.palette.bgHighlight }
    static var bgHover: Color { PanelTheme.current.palette.bgHover }
    static var bgSidebar: Color { PanelTheme.current.palette.bgSidebar }

    // MARK: - Text (theme-dependent)

    static var textPrimary: Color { PanelTheme.current.palette.textPrimary }
    static var textSecondary: Color { PanelTheme.current.palette.textSecondary }
    static var textMuted: Color { PanelTheme.current.palette.textMuted }
    static var textDim: Color { PanelTheme.current.palette.textDim }

    // MARK: - Accents & semantic

    static var accent: Color { PanelTheme.current.palette.accent }
    static var accentSecondary: Color { PanelTheme.current.palette.accentSecondary }
    static var accentForeground: Color { PanelTheme.current.palette.accentForeground }
    static var danger: Color { PanelTheme.current.palette.danger }
    static var success: Color { PanelTheme.current.palette.success }
    static var warning: Color { PanelTheme.current.palette.warning }
    static var kindText: Color { PanelTheme.current.palette.kindText }
    static var kindLink: Color { PanelTheme.current.palette.kindLink }
    static var kindImage: Color { PanelTheme.current.palette.kindImage }
    static var qrTint: Color { PanelTheme.current.palette.qrTint }

    // MARK: - Borders & fills

    static var border: Color { PanelTheme.current.palette.border }
    static var borderSubtle: Color { PanelTheme.current.palette.borderSubtle }
    static var hairline: Color { border }
    /// 组内行分割线与卡片内部细分隔线：避免 0.5pt 亚像素虚化或浅色玻璃白底白线。
    static var divider: Color {
        if isBrutal || usesHardShadow {
            return hairline
        }
        if PanelTheme.current.style == .glass {
            return isDark
                ? Color(hex: 0xDCE8FF, opacity: 0.095)
                : Color(hex: 0x1D2430, opacity: 0.085)
        }
        return hairline.opacity(0.72)
    }
    static var accentSoft: Color {
        if usesHardShadow { return bgHighlight }
        if isBrutal { return accent.opacity(isDark ? 0.18 : 0.14) }
        if PanelTheme.current.style == .glass { return accent.opacity(isDark ? 0.16 : 0.10) }
        return accent.opacity(0.14)
    }
    static var pressedFill: Color {
        if usesHardShadow { return bgHover }
        if isBrutal { return accent.opacity(isDark ? 0.28 : 0.22) }
        if PanelTheme.current.style == .glass && !isDark { return accent.opacity(0.15) }
        return accent.opacity(0.20)
    }
    static var selectedFill: Color { accentSoft }
    /// 内容卡片被选中时的底色：保持卡片洁白通透（仅极淡一丝微光），依靠高亮边框表达选中，避免整张卡片发蓝。
    static var selectedCardFill: Color {
        if PanelTheme.current.style == .glass {
            return isDark
                ? Color(hex: 0x1F3250, opacity: 0.80)
                : Color(hex: 0xFCFEFF, opacity: 0.95)
        }
        return selectedFill
    }
    /// 分段选择器中被选中的抬升滑块底色：在暗色主题与流光玻璃凹槽轨道上始终高于轨道亮度。
    static var segmentedThumbFill: Color {
        if PanelTheme.current.style == .glass {
            return isDark
                ? Color(hex: 0x323B4B, opacity: 0.94)
                : Color.white.opacity(0.96)
        }
        return isDark ? bgHover : bgElevated
    }
    static var technicalAccentGradient: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: accent, location: 0),
                .init(color: accent, location: 0.80),
                .init(color: accentSecondary, location: 0.81),
                .init(color: accentSecondary, location: 1)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
    static var pixelAccentGradient: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: accent, location: 0),
                .init(color: accent, location: 0.58),
                .init(color: warning, location: 0.59),
                .init(color: warning, location: 1)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
    static var selectionAccentStyle: AnyShapeStyle {
        if isBrutal {
            return AnyShapeStyle(accent)
        }
        return AnyShapeStyle(
            LinearGradient(
                colors: [accent, accentSecondary],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    // MARK: - Compatibility aliases (existing call sites)

    static var primary: Color { accent }
    static var secondary: Color { accentSecondary }
    static var ink: Color { textPrimary }
    static var mutedInk: Color { textMuted }
    static var trayFill: Color { bgBase }
    static var trayChrome: Color { bgHighlight }
    static var cardFill: Color { bgElevated }
    static var subtleFill: Color { bgHighlight }
    /// 输入框、搜索框、分段选择器底轨与进度槽：暗色流光玻璃采用深曜石内凹槽，亮色采用冰蓝微凹槽。
    static var fieldFill: Color {
        if PanelTheme.current.style == .glass && isDark {
            return Color(hex: 0x080A0F, opacity: 0.52)
        }
        return bgHighlight
    }
    static var controlFill: Color { bgHighlight }
    static var inspectorFill: Color { bgElevated }
    static var settingsBackground: Color { bgBase }
    static var settingsSidebar: Color { bgSidebar }
    static var settingsGroup: Color { bgElevated }

    // MARK: - Shadows (theme-dependent)

    static var trayShadow: Color {
        if isPixel {
            return border
        }
        return Color.black.opacity(PanelTheme.current.palette.trayShadowOpacity)
    }
    static var trayShadowRadius: CGFloat { PanelTheme.current.palette.trayShadowRadius }
    static var elevatedShadow: Color {
        if isPixel {
            return border
        }
        return Color.black.opacity(PanelTheme.current.palette.elevatedShadowOpacity)
    }

    static func cardShadow(isSelected: Bool) -> Color {
        if isPixel {
            return border
        }
        return Color.black.opacity(
            isSelected
                ? PanelTheme.current.palette.cardShadowSelectedOpacity
                : PanelTheme.current.palette.cardShadowNormalOpacity
        )
    }

    // MARK: - Geometry

    static var radius: CGFloat { recipe.metrics.controlCorner }
    static var trayRadius: CGFloat { recipe.metrics.panelCorner }
    static var cardRadius: CGFloat { recipe.metrics.cardCorner }
    static var toolbarIconSize: CGFloat { recipe.metrics.toolbarIconSize }
    static let spacingXS: CGFloat = 4
    static let spacingS: CGFloat = 8
    static let spacingM: CGFloat = 12
    static let spacingL: CGFloat = 16
    static let spacingXL: CGFloat = 24
    static var selectionBorderWidth: CGFloat {
        2
    }
    static var accentBarWidth: CGFloat {
        isBrutal ? 6 : (isPixel ? 4 : 3)
    }

    // MARK: - Motion

    static var pressAnimation: Animation {
        switch recipe.motion {
        case .fluid: .easeOut(duration: 0.10)
        case .precise: .easeOut(duration: 0.08)
        case .stepped: .linear(duration: 0.04)
        case .brutal: .linear(duration: 0.08)
        }
    }

    static var quickAnimation: Animation {
        switch recipe.motion {
        case .fluid: .easeOut(duration: 0.12)
        case .precise: .easeOut(duration: 0.10)
        case .stepped: .linear(duration: 0.06)
        case .brutal: .linear(duration: 0.10)
        }
    }

    static var selectionAnimation: Animation {
        switch recipe.motion {
        case .fluid: .snappy(duration: 0.18, extraBounce: 0.04)
        case .precise: .easeOut(duration: 0.14)
        case .stepped: .linear(duration: 0.08)
        case .brutal: .linear(duration: 0.10)
        }
    }

    static var panelAnimation: Animation {
        switch recipe.motion {
        case .fluid: .smooth(duration: 0.24)
        case .precise: .easeInOut(duration: 0.18)
        case .stepped: .linear(duration: 0.10)
        case .brutal: .linear(duration: 0.14)
        }
    }

    static var themeAnimation: Animation {
        recipe.motion == .stepped || recipe.motion == .brutal
            ? .linear(duration: 0.10)
            : .easeInOut(duration: 0.22)
    }

    // MARK: - Typography

    private static var titleFontDesign: Font.Design {
        switch recipe.typography {
        case .rounded:
            .rounded
        case .technical:
            .monospaced
        case .system:
            .default
        case .pixel:
            .monospaced
        case .brutal:
            .default
        }
    }

    static var pageTitleFont: Font {
        if isBrutal {
            return Font.custom("Impact", size: 24)
        }
        let font = Font.system(
            size: 22,
            weight: recipe.typography == .pixel ? .black : .semibold,
            design: titleFontDesign
        )
        return recipe.typography == .technical ? font.italic() : font
    }

    static var brandFont: Font {
        isBrutal
            ? Font.custom("Impact", size: 16)
            : Font.system(size: 14, weight: .semibold, design: titleFontDesign)
    }

    static var sectionTitleFont: Font {
        if isBrutal {
            return Font.custom("Impact", size: 16)
        }
        return Font.system(
            size: 14,
            weight: recipe.typography == .pixel ? .bold : .semibold,
            design: titleFontDesign
        )
    }

    static var bodyFont: Font {
        if isBrutal {
            return Font.custom("Menlo", size: 13)
        }
        return Font.system(
            size: 13,
            weight: .regular,
            design: recipe.typography == .pixel ? .monospaced : .default
        )
    }
    static var labelFont: Font {
        if isBrutal {
            return Font.custom("Menlo-Bold", size: 12)
        }
        return Font.system(
            size: 12,
            weight: recipe.typography == .pixel ? .bold : .semibold,
            design: recipe.typography == .technical || recipe.typography == .pixel ? .monospaced : .default
        )
    }
    static var captionFont: Font {
        if isBrutal {
            return Font.custom("Menlo", size: 11)
        }
        return Font.system(
            size: 11,
            weight: .medium,
            design: recipe.typography == .pixel ? .monospaced : .default
        )
    }
    static var utilityFont: Font {
        isBrutal
            ? Font.custom("Menlo-Bold", size: 11)
            : Font.system(size: 11, weight: .medium, design: .monospaced)
    }

    // MARK: - AppKit bridges

    static var nsBgBase: NSColor { PanelTheme.current.palette.nsBgBase }
    static var nsAccent: NSColor { NSColor(PanelTheme.current.palette.accent) }
    static var nsCardFill: NSColor { NSColor(PanelTheme.current.palette.bgElevated) }
    static var nsTextPrimary: NSColor { NSColor(PanelTheme.current.palette.textPrimary) }
    static var nsBorder: NSColor { NSColor(PanelTheme.current.palette.border) }
}

// MARK: - Hex color

private extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        let r = Double((hex >> 16) & 0xFF) / 255
        let g = Double((hex >> 8) & 0xFF) / 255
        let b = Double(hex & 0xFF) / 255
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}

// MARK: - Theme chrome

enum PanelShapeRole: Equatable {
    case panel
    case card
    case control
    case capsule
}

/// One shape shared by panels, cards and controls. Technical skins use a diagonal cut;
/// pixel skins use the same crisp 90-degree geometry at every component size.
struct PanelChromeShape: InsettableShape {
    private let style: ThemeShapeStyle
    private let role: PanelShapeRole
    private let corner: CGFloat
    private var insetAmount: CGFloat = 0

    init(
        role: PanelShapeRole,
        corner: CGFloat? = nil,
        definition: ThemeDefinition = PanelTheme.current
    ) {
        style = definition.recipe.shape
        self.role = role
        self.corner = corner ?? Self.defaultCorner(for: role, metrics: definition.recipe.metrics)
    }

    func path(in sourceRect: CGRect) -> Path {
        let rect = sourceRect.insetBy(dx: insetAmount, dy: insetAmount)
        guard rect.width > 0, rect.height > 0 else {
            return Path()
        }

        switch style {
        case .rounded:
            let radius = role == .capsule
                ? min(rect.width, rect.height) / 2
                : max(0, corner - insetAmount)
            return RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect)
        case .chamfered:
            let cut = min(
                max(1, corner - insetAmount * 0.35),
                min(rect.width, rect.height) / 2
            )
            var path = Path()
            path.move(to: CGPoint(x: rect.minX + cut, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX - cut, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + cut))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - cut))
            path.addLine(to: CGPoint(x: rect.maxX - cut, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX + cut, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - cut))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + cut))
            path.closeSubpath()
            return path
        case .square:
            return Rectangle().path(in: rect)
        }
    }

    func inset(by amount: CGFloat) -> PanelChromeShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    private static func defaultCorner(for role: PanelShapeRole, metrics: ThemeMetrics) -> CGFloat {
        switch role {
        case .panel:
            metrics.panelCorner
        case .card:
            metrics.cardCorner
        case .control, .capsule:
            metrics.controlCorner
        }
    }
}

/// Renders the selected theme's border recipe. Technical skins add only short localized
/// hazard/signal marks so compact lists keep a calm, uninterrupted reading rhythm.
struct PanelChromeBorder: View {
    let role: PanelShapeRole
    let color: Color
    let calibrationColor: Color
    let lineWidth: CGFloat
    let corner: CGFloat?
    let definition: ThemeDefinition

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(
        role: PanelShapeRole,
        color: Color,
        calibrationColor: Color? = nil,
        lineWidth: CGFloat = 1,
        corner: CGFloat? = nil,
        definition: ThemeDefinition = PanelTheme.current
    ) {
        self.role = role
        self.color = color
        self.calibrationColor = calibrationColor ?? color
        self.lineWidth = lineWidth
        self.corner = corner
        self.definition = definition
    }

    var body: some View {
        ZStack {
            PanelChromeShape(role: role, corner: corner, definition: definition)
                .stroke(color, lineWidth: lineWidth)

            if definition.recipe.border == .signalCorners {
                CyberCornerSignals(
                    role: role,
                    hazard: calibrationColor,
                    alert: definition.palette.danger
                )
            }

            if definition.recipe.border == .specular {
                let isDarkGlass = definition.appearance == .dark
                let isNativeGlassActive = PanelTheme.usesNativeLiquidGlass
                    && definition.style == .glass
                    && !reduceTransparency
                if !isNativeGlassActive {
                    PanelChromeShape(role: role, corner: corner, definition: definition)
                        .inset(by: 0.75)
                        .stroke(
                            LinearGradient(
                                stops: isDarkGlass
                                    ? [
                                        .init(color: Color.white.opacity(0.26), location: 0),
                                        .init(color: Color.white.opacity(0.06), location: 0.38),
                                        .init(color: definition.palette.accent.opacity(0.16), location: 0.70),
                                        .init(color: definition.palette.accentSecondary.opacity(0.20), location: 1)
                                    ]
                                    : [
                                        .init(color: Color.white.opacity(0.86), location: 0),
                                        .init(color: Color.white.opacity(0.28), location: 0.40),
                                        .init(color: definition.palette.accent.opacity(0.10), location: 0.72),
                                        .init(color: definition.palette.accentSecondary.opacity(0.14), location: 1)
                                    ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: max(0.8, lineWidth * 0.85)
                        )
                } else if role == .card {
                    // 原生液态玻璃容器内部的单层分组卡片补一缕极细顶沿内高光，外沿由冷墨色/月光色 hairline 收边。
                    PanelChromeShape(role: role, corner: corner, definition: definition)
                        .inset(by: 1.0)
                        .stroke(
                            LinearGradient(
                                stops: isDarkGlass
                                    ? [
                                        .init(color: Color.white.opacity(0.11), location: 0),
                                        .init(color: Color.white.opacity(0.02), location: 0.42),
                                        .init(color: Color.clear, location: 1)
                                    ]
                                    : [
                                        .init(color: Color.white.opacity(0.68), location: 0),
                                        .init(color: Color.white.opacity(0.16), location: 0.42),
                                        .init(color: Color.clear, location: 1)
                                    ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.85
                        )
                }
            }

            if definition.recipe.border == .pixelBevel {
                PixelBevelEdges(
                    highlight: definition.palette.borderSubtle,
                    shadow: definition.palette.border
                )
            }
        }
        .allowsHitTesting(false)
    }
}

/// 使用纯 SwiftUI `Shape` 绘制像素斜面边，避免 `Canvas` 为每张卡片额外分配 AppKit `_NSGraphicsView` 与离屏纹理。
private struct PixelBevelEdges: View {
    let highlight: Color
    let shadow: Color

    var body: some View {
        ZStack {
            PixelBevelLightShape()
                .fill(highlight)
            PixelBevelDarkShape()
                .fill(shadow)
        }
    }
}

private struct PixelBevelLightShape: Shape {
    func path(in rect: CGRect) -> Path {
        let thickness: CGFloat = 2
        var path = Path()
        path.addRect(CGRect(x: 0, y: 0, width: rect.width, height: thickness))
        path.addRect(CGRect(x: 0, y: thickness, width: thickness, height: max(0, rect.height - thickness)))
        return path
    }
}

private struct PixelBevelDarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let thickness: CGFloat = 2
        var path = Path()
        path.addRect(CGRect(x: thickness, y: max(0, rect.height - thickness), width: max(0, rect.width - thickness), height: thickness))
        path.addRect(CGRect(x: max(0, rect.width - thickness), y: thickness, width: thickness, height: max(0, rect.height - thickness)))
        return path
    }
}

/// 使用纯 SwiftUI `Shape` 绘制赛博角标，避免 `Canvas` 带来的 `_NSGraphicsView` 膨胀。
private struct CyberCornerSignals: View {
    let role: PanelShapeRole
    let hazard: Color
    let alert: Color

    var body: some View {
        let strokeWidth: CGFloat = role == .panel ? 2 : 1.4
        ZStack {
            CyberCornerHazardShape(role: role)
                .stroke(hazard.opacity(0.92), lineWidth: strokeWidth)
            CyberCornerAlertShape(role: role)
                .stroke(alert.opacity(0.88), lineWidth: strokeWidth)
        }
    }
}

private struct CyberCornerHazardShape: Shape {
    let role: PanelShapeRole

    func path(in rect: CGRect) -> Path {
        let available = max(0, rect.width - 16)
        let signalLength = min(role == .panel ? 34 : 20, available * 0.28)
        guard signalLength > 2 else { return Path() }
        var path = Path()
        path.move(to: CGPoint(x: 8, y: 1))
        path.addLine(to: CGPoint(x: 8 + signalLength, y: 1))
        return path
    }
}

private struct CyberCornerAlertShape: Shape {
    let role: PanelShapeRole

    func path(in rect: CGRect) -> Path {
        let available = max(0, rect.width - 16)
        let signalLength = min(role == .panel ? 34 : 20, available * 0.28)
        guard signalLength > 2 else { return Path() }
        var path = Path()
        path.move(to: CGPoint(x: rect.width - 8 - signalLength * 0.58, y: rect.height - 1))
        path.addLine(to: CGPoint(x: rect.width - 8, y: rect.height - 1))
        return path
    }
}

enum PanelBackdropLevel: Equatable {
    case base
    case elevated
    case sidebar
}

/// Static, inexpensive data grid. It is deliberately non-animated so scrolling card
/// content stays crisp and the texture never competes with clipboard previews.
struct PanelBackdrop: View {
    let level: PanelBackdropLevel
    let definition: ThemeDefinition
    let usesNativeGlass: Bool

    @ObservedObject private var themeController = PanelThemeController.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(
        level: PanelBackdropLevel,
        definition: ThemeDefinition = PanelTheme.current,
        usesNativeGlass: Bool = PanelTheme.usesNativeLiquidGlass
    ) {
        self.level = level
        self.definition = definition
        self.usesNativeGlass = usesNativeGlass
    }

    var body: some View {
        let _ = themeController.revision
        ZStack {
            if usesNativeGlass && definition.style == .glass && !reduceTransparency {
                NativeLiquidGlassBackdropVeil(level: level, definition: definition)
            } else {
                reduceTransparency ? ViewportBackdropColor.solid(fillColor) : fillColor
                switch definition.recipe.backdrop {
                case .plain:
                    EmptyView()
                case .draftingGrid:
                    CyberDataGrid(
                        gridColor: definition.palette.accentSecondary,
                        signalColor: definition.palette.accent,
                        opacity: gridOpacity
                    )
                case .liquidGlass:
                    LiquidGlassBackdrop(level: level, definition: definition)
                case .pixelGrid:
                    PixelTileGrid(
                        gridColor: definition.palette.borderSubtle,
                        markerColor: definition.palette.accentSecondary,
                        opacity: pixelGridOpacity
                    )
                }
            }
        }
        .allowsHitTesting(false)
    }

    private var fillColor: Color {
        switch level {
        case .base:
            definition.palette.bgBase
        case .elevated:
            definition.palette.bgElevated
        case .sidebar:
            definition.palette.bgSidebar
        }
    }

    private var gridOpacity: Double {
        switch level {
        case .base: 0.09
        case .elevated: 0.045
        case .sidebar: 0.055
        }
    }

    private var pixelGridOpacity: Double {
        switch level {
        case .base: 0.34
        case .elevated: 0.16
        case .sidebar: 0.24
        }
    }
}

/// 原生 Liquid Glass 容器上方的分层柔雾衬底：
/// - 侧栏（`.sidebar`）保持轻透折射并带温和冷雾/曜石染色，突显分栏层次；
/// - 浮窗底板（`.base` / `.elevated`）提供温润非纯透冰瓷/曜石柔雾衬底，托住上方卡片与液态玻璃胶囊。
private struct NativeLiquidGlassBackdropVeil: View {
    let level: PanelBackdropLevel
    let definition: ThemeDefinition

    var body: some View {
        let isDark = definition.appearance == .dark
        let opacity = PanelTheme.surfaceOpacity
        let separatorScale = NativeLiquidGlassPolicy.normalizedOpacity(opacity)
        let veilAlpha = level == .sidebar
            ? NativeLiquidGlassPolicy.sidebarVeilAlpha(surfaceOpacity: opacity, isDark: isDark)
            : NativeLiquidGlassPolicy.backdropVeilAlpha(surfaceOpacity: opacity, isDark: isDark)
        let baseSolid = ViewportBackdropColor.solid(
            level == .sidebar
                ? definition.palette.bgSidebar
                : (level == .elevated ? definition.palette.bgElevated : definition.palette.bgBase)
        )
        ZStack {
            if veilAlpha > 0.001 {
                baseSolid.opacity(veilAlpha)
            }
            if level == .sidebar {
                Color(isDark ? .black : .white)
                    .opacity((isDark ? 0.10 : 0.06) * (0.12 + 0.88 * separatorScale))
            } else if level == .elevated {
                Color.white
                    .opacity((isDark ? 0.035 : 0.10) * (0.12 + 0.88 * separatorScale))
            }
        }
    }
}

/// macOS 26+ 原生 Liquid Glass 统有着色与材质构造器（AppKit `NSGlassEffectView` 与 SwiftUI `.glassEffect` 共用）。
enum NativeLiquidGlass {
    /// 原生 `NSGlassEffectView` / `Glass.tint` 底层基础染色：
    /// macOS 26 玻璃着色器只要检测到 `R < G < B`（非零蓝色饱和度），就会提取色相并成倍放大成明显蓝色玻璃。
    /// 因此亮色「冰蓝流光」所有层级的玻璃着色器基底必须使用 **100% 无色差纯白 `(1, 1, 1)`（饱和度 = 0）**，
    /// 让玻璃本身保持苹果原生的纯净白水晶磨砂质感，蓝色仅由高对比度边框与强调控件点缀。
    private static func baseRGB(for layer: NativeLiquidGlassLayer, isDark: Bool) -> (CGFloat, CGFloat, CGFloat) {
        switch (layer, isDark) {
        case (_, false): (1.0, 1.0, 1.0)
        case (.panel, true): (0x10 / 255.0, 0x13 / 255.0, 0x19 / 255.0)
        case (.card, true): (0x1A / 255.0, 0x1F / 255.0, 0x28 / 255.0)
        case (.toolbar, true): (0x15 / 255.0, 0x19 / 255.0, 0x21 / 255.0)
        case (.control, true): (0x24 / 255.0, 0x2A / 255.0, 0x35 / 255.0)
        }
    }

    /// 将低 alpha 强调色薄雾（如 `selectedFill` / `pressedFill`）温和叠合到当前明暗基底 RGB，
    /// 亮色下克制混合比例，只留淡淡一缕冰蓝微光，绝不染蓝整个控件或卡片。
    private static func resolvedTintRGB(
        from base: Color?,
        fallbackLayer: NativeLiquidGlassLayer,
        isDark: Bool
    ) -> (CGFloat, CGFloat, CGFloat) {
        let (fr, fg, fb) = baseRGB(for: fallbackLayer, isDark: isDark)
        guard let base, let ns = NSColor(base).usingColorSpace(.sRGB) else {
            return (fr, fg, fb)
        }
        let a = ns.alphaComponent
        if a < 0.45 {
            let scale: CGFloat = isDark ? 1.05 : 0.72
            let mix = max(0, min(1, a * scale))
            return (
                fr * (1 - mix) + ns.redComponent * mix,
                fg * (1 - mix) + ns.greenComponent * mix,
                fb * (1 - mix) + ns.blueComponent * mix
            )
        }
        return (ns.redComponent, ns.greenComponent, ns.blueComponent)
    }

    static func nsTintColor(
        for layer: NativeLiquidGlassLayer,
        base: Color? = nil,
        definition: ThemeDefinition = PanelTheme.current,
        surfaceOpacity: Double = PanelTheme.surfaceOpacity
    ) -> NSColor? {
        let isDark = definition.appearance == .dark
        let alpha = NativeLiquidGlassPolicy.tintAlpha(
            surfaceOpacity: surfaceOpacity,
            isDark: isDark,
            layer: layer
        )
        guard alpha > 0.004 else { return nil }
        let (r, g, b) = resolvedTintRGB(from: base, fallbackLayer: layer, isDark: isDark)
        return NSColor(srgbRed: r, green: g, blue: b, alpha: CGFloat(alpha))
    }

    static func tintColor(
        for layer: NativeLiquidGlassLayer,
        base: Color? = nil,
        definition: ThemeDefinition = PanelTheme.current,
        surfaceOpacity: Double = PanelTheme.surfaceOpacity
    ) -> Color? {
        let isDark = definition.appearance == .dark
        let alpha = NativeLiquidGlassPolicy.tintAlpha(
            surfaceOpacity: surfaceOpacity,
            isDark: isDark,
            layer: layer
        )
        guard alpha > 0.004 else { return nil }
        let (r, g, b) = resolvedTintRGB(from: base, fallbackLayer: layer, isDark: isDark)
        return Color(red: r, green: g, blue: b, opacity: alpha)
    }

    @available(macOS 26.0, *)
    static func glass(
        for layer: NativeLiquidGlassLayer,
        base: Color? = nil,
        interactive: Bool = false,
        definition: ThemeDefinition = PanelTheme.current,
        surfaceOpacity: Double = PanelTheme.surfaceOpacity
    ) -> Glass {
        let style: Glass = .clear
        let tinted: Glass
        if let tint = tintColor(for: layer, base: base, definition: definition, surfaceOpacity: surfaceOpacity) {
            tinted = style.tint(tint)
        } else {
            tinted = style
        }
        return interactive ? tinted.interactive() : tinted
    }

    /// 独立分栏工作台（设置右侧详情区、拼图画布区）的沉稳内容衬底：
    /// 非原生液态玻璃下返回 `.clear`（交由底层常规 `PanelBackdrop` 绘制），原生液态玻璃下铺设非纯透冰瓷/曜石画布。
    @MainActor
    static func contentCanvasFill(
        for baseColor: Color,
        reduceTransparency: Bool
    ) -> Color {
        guard PanelTheme.usesNativeLiquidGlass, !reduceTransparency else {
            return .clear
        }
        let alpha = NativeLiquidGlassPolicy.contentCanvasAlpha(
            surfaceOpacity: PanelTheme.surfaceOpacity,
            isDark: PanelDesign.isDark
        )
        return ViewportBackdropColor.solid(baseColor).opacity(alpha)
    }

    /// 位于原生液态玻璃窗口内部的卡片/设置分组的自适应单层抬升底色。
    @MainActor
    static func innerSurfaceFill(
        for baseColor: Color,
        reduceTransparency: Bool
    ) -> Color {
        guard PanelTheme.usesNativeLiquidGlass, !reduceTransparency else {
            return baseColor
        }
        let isDark = PanelDesign.isDark
        let alpha = NativeLiquidGlassPolicy.innerCardFillAlpha(
            surfaceOpacity: PanelTheme.surfaceOpacity,
            isDark: isDark
        )
        let (r, g, b) = resolvedTintRGB(from: baseColor, fallbackLayer: .card, isDark: isDark)
        return Color(red: r, green: g, blue: b, opacity: alpha)
    }

    /// 位于原生液态玻璃窗口内部的搜索框、数字输入槽、分段底轨与进度条轨道的自适应内凹底色。
    @MainActor
    static func recessedWellFill(
        for baseColor: Color,
        reduceTransparency: Bool
    ) -> Color {
        guard PanelTheme.usesNativeLiquidGlass, !reduceTransparency else {
            return baseColor
        }
        let isDark = PanelDesign.isDark
        let alpha = NativeLiquidGlassPolicy.recessedWellAlpha(
            surfaceOpacity: PanelTheme.surfaceOpacity,
            isDark: isDark
        )
        if isDark {
            return Color(hex: 0x080A0F, opacity: alpha)
        }
        return ViewportBackdropColor.solid(baseColor).opacity(alpha)
    }

    /// 交互式液态玻璃控件（按钮、图标按钮、胶囊芯片）下方的非纯透珠光/曜石垫层。
    @MainActor
    static func controlUnderlayFill(
        for baseColor: Color,
        isDark: Bool = PanelDesign.isDark,
        surfaceOpacity: Double = PanelTheme.surfaceOpacity
    ) -> Color {
        let alpha = NativeLiquidGlassPolicy.controlUnderlayAlpha(
            surfaceOpacity: surfaceOpacity,
            isDark: isDark
        )
        let (r, g, b) = resolvedTintRGB(from: baseColor, fallbackLayer: .control, isDark: isDark)
        return Color(red: r, green: g, blue: b, opacity: alpha)
    }
}

/// 跨版本原生液态玻璃形状背景：macOS 26+ 且流光玻璃启用原生材质时调用 `.glassEffect`，
/// 其余情况或开启「减弱透明度」时自动回落到常规填充。
struct NativeLiquidGlassBackground<S: Shape, Fallback: View>: View {
    let shape: S
    let layer: NativeLiquidGlassLayer
    let tintBase: Color?
    let interactive: Bool
    let fallback: Fallback

    @ObservedObject private var themeController = PanelThemeController.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(
        shape: S,
        layer: NativeLiquidGlassLayer,
        tintBase: Color? = nil,
        interactive: Bool = false,
        @ViewBuilder fallback: () -> Fallback
    ) {
        self.shape = shape
        self.layer = layer
        self.tintBase = tintBase
        self.interactive = interactive
        self.fallback = fallback()
    }

    var body: some View {
        let _ = themeController.revision
        if #available(macOS 26.0, *), PanelTheme.usesNativeLiquidGlass, !reduceTransparency {
            let glassTintBase: Color? = {
                if !PanelDesign.isDark,
                   let tintBase,
                   let ns = NSColor(tintBase).usingColorSpace(.sRGB),
                   ns.alphaComponent >= 0.45
                {
                    return nil
                }
                return tintBase
            }()
            ZStack {
                if layer == .control {
                    shape.fill(NativeLiquidGlass.controlUnderlayFill(for: tintBase ?? PanelDesign.controlFill))
                } else if layer == .toolbar {
                    let veilAlpha = NativeLiquidGlassPolicy.backdropVeilAlpha(
                        surfaceOpacity: PanelTheme.surfaceOpacity,
                        isDark: PanelDesign.isDark
                    )
                    if veilAlpha > 0.001 {
                        shape.fill(ViewportBackdropColor.solid(PanelDesign.bgElevated).opacity(veilAlpha))
                    }
                }
                Color.clear
                    .glassEffect(
                        NativeLiquidGlass.glass(
                            for: layer,
                            base: glassTintBase,
                            interactive: interactive
                        ),
                        in: shape
                    )
                    .opacity(NativeLiquidGlassPolicy.glassViewAlpha(surfaceOpacity: PanelTheme.surfaceOpacity))
            }
        } else {
            fallback
        }
    }
}

/// AppKit `NSGlassEffectView` 的无命中包装：不会拦截点击/拖拽事件，
/// 且在 SwiftUI 旋转（`.rotationEffect`）、缩放与滚动惯性动画下保持精确边界，
/// 避免 SwiftUI `.glassEffect` 在旋转态出现 SDF 外扩与双重轮廓。
@available(macOS 26.0, *)
final class NonInteractiveGlassEffectView: NSGlassEffectView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

@available(macOS 26.0, *)
struct NativeGlassEffectNSView: NSViewRepresentable {
    let cornerRadius: CGFloat
    let layer: NativeLiquidGlassLayer
    var tintBase: Color? = nil
    var themeRevision: UInt = PanelThemeController.shared.revision

    func makeNSView(context: Context) -> NonInteractiveGlassEffectView {
        let view = NonInteractiveGlassEffectView()
        configure(view)
        return view
    }

    func updateNSView(_ nsView: NonInteractiveGlassEffectView, context: Context) {
        configure(nsView)
    }

    private func configure(_ view: NonInteractiveGlassEffectView) {
        let opacity = PanelTheme.surfaceOpacity
        view.appearance = PanelTheme.nsAppearance
        view.cornerRadius = cornerRadius
        view.style = .clear
        view.tintColor = NativeLiquidGlass.nsTintColor(for: layer, base: tintBase, surfaceOpacity: opacity)
        view.alphaValue = CGFloat(NativeLiquidGlassPolicy.glassViewAlpha(surfaceOpacity: opacity))
    }
}

private struct LiquidGlassBackdrop: View {
    let level: PanelBackdropLevel
    let definition: ThemeDefinition

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let isDark = definition.appearance == .dark
        GeometryReader { proxy in
            if reduceTransparency {
                if isDark {
                    Color(hex: 0x121B2B, opacity: level == .base ? 0.92 : 0.96)
                } else {
                    Color.white.opacity(level == .base ? 0.52 : 0.86)
                }
            } else if level == .base {
                ZStack {
                    LinearGradient(
                        colors: isDark
                            ? [
                                Color.white.opacity(0.08),
                                definition.palette.accent.opacity(0.07),
                                definition.palette.accentSecondary.opacity(0.08),
                                Color.white.opacity(0.02)
                            ]
                            : [
                                Color.white.opacity(0.55),
                                definition.palette.accent.opacity(0.035),
                                definition.palette.accentSecondary.opacity(0.04),
                                Color.white.opacity(0.45)
                            ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )

                    RadialGradient(
                        colors: [
                            definition.palette.accent.opacity(isDark ? 0.16 : 0.06),
                            definition.palette.accent.opacity(0)
                        ],
                        center: UnitPoint(x: 0.24, y: 0.28),
                        startRadius: 0,
                        endRadius: max(36, proxy.size.width * 0.44)
                    )

                    RadialGradient(
                        colors: [
                            definition.palette.accentSecondary.opacity(isDark ? 0.15 : 0.05),
                            definition.palette.accentSecondary.opacity(0)
                        ],
                        center: UnitPoint(x: 0.78, y: 0.74),
                        startRadius: 0,
                        endRadius: max(32, proxy.size.width * 0.38)
                    )
                }
            } else {
                ZStack {
                    // SwiftUI Material punches a behind-window hole in a
                    // non-opaque NSPanel, so clicks miss controls and auto-hide.
                    Rectangle()
                        .fill(
                            isDark
                                ? Color.white.opacity(level == .elevated ? 0.08 : 0.05)
                                : Color.white.opacity(level == .elevated ? 0.42 : 0.28)
                        )
                    LinearGradient(
                        colors: isDark
                            ? [
                                Color.white.opacity(level == .elevated ? 0.10 : 0.06),
                                Color.white.opacity(0.01),
                                definition.palette.accent.opacity(0.08)
                            ]
                            : [
                                Color.white.opacity(level == .elevated ? 0.34 : 0.22),
                                Color.white.opacity(0.05),
                                definition.palette.accent.opacity(0.06)
                            ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
            }
        }
        .clipped()
    }
}

private struct CyberDataGrid: View {
    let gridColor: Color
    let signalColor: Color
    let opacity: Double

    var body: some View {
        Canvas { context, size in
            var minorLines = Path()
            for x in stride(from: CGFloat.zero, through: size.width, by: 24) {
                minorLines.move(to: CGPoint(x: x, y: 0))
                minorLines.addLine(to: CGPoint(x: x, y: size.height))
            }
            for y in stride(from: CGFloat.zero, through: size.height, by: 24) {
                minorLines.move(to: CGPoint(x: 0, y: y))
                minorLines.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(minorLines, with: .color(gridColor.opacity(opacity)), lineWidth: 0.5)

            var majorLines = Path()
            for x in stride(from: CGFloat.zero, through: size.width, by: 96) {
                majorLines.move(to: CGPoint(x: x, y: 0))
                majorLines.addLine(to: CGPoint(x: x, y: size.height))
            }
            for y in stride(from: CGFloat.zero, through: size.height, by: 96) {
                majorLines.move(to: CGPoint(x: 0, y: y))
                majorLines.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(majorLines, with: .color(gridColor.opacity(opacity * 1.8)), lineWidth: 0.8)

            var signalTicks = Path()
            for x in stride(from: CGFloat.zero, through: size.width, by: 96) {
                for y in stride(from: CGFloat.zero, through: size.height, by: 96) {
                    signalTicks.move(to: CGPoint(x: x + 4, y: y + 1))
                    signalTicks.addLine(to: CGPoint(x: x + 14, y: y + 1))
                }
            }
            context.stroke(signalTicks, with: .color(signalColor.opacity(opacity * 2.4)), lineWidth: 1)
        }
    }
}

private struct PixelTileGrid: View {
    let gridColor: Color
    let markerColor: Color
    let opacity: Double

    var body: some View {
        Canvas { context, size in
            let cell: CGFloat = 16
            var grid = Path()
            for x in stride(from: CGFloat.zero, through: size.width, by: cell) {
                grid.addRect(CGRect(x: x, y: 0, width: 1, height: size.height))
            }
            for y in stride(from: CGFloat.zero, through: size.height, by: cell) {
                grid.addRect(CGRect(x: 0, y: y, width: size.width, height: 1))
            }
            context.fill(grid, with: .color(gridColor.opacity(opacity)))

            var markers = Path()
            var column = 0
            for x in stride(from: CGFloat.zero, through: size.width, by: cell * 4) {
                var row = 0
                for y in stride(from: CGFloat.zero, through: size.height, by: cell * 4) {
                    if (column + row * 3).isMultiple(of: 2) {
                        markers.addRect(CGRect(x: x + 5, y: y + 5, width: 4, height: 4))
                    }
                    row += 1
                }
                column += 1
            }
            context.fill(markers, with: .color(markerColor.opacity(min(1, opacity * 1.8))))
        }
    }
}

enum PanelGlassLayer: Equatable {
    case content
    case control
}

/// Adds material only where it serves interaction hierarchy. Content cards receive a
/// lighter treatment than controls so text and previews remain the visual focus.
struct PanelSurfaceFill: View {
    let role: PanelShapeRole
    let color: Color
    let glassLayer: PanelGlassLayer
    let corner: CGFloat?
    let nativeLayer: NativeLiquidGlassLayer?
    let interactiveGlass: Bool
    let isProminentTint: Bool

    @ObservedObject private var themeController = PanelThemeController.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(
        role: PanelShapeRole,
        color: Color,
        glassLayer: PanelGlassLayer,
        corner: CGFloat? = nil,
        nativeLayer: NativeLiquidGlassLayer? = nil,
        interactiveGlass: Bool = false,
        isProminentTint: Bool = false
    ) {
        self.role = role
        self.color = color
        self.glassLayer = glassLayer
        self.corner = corner
        self.nativeLayer = nativeLayer
        self.interactiveGlass = interactiveGlass
        self.isProminentTint = isProminentTint
    }

    var body: some View {
        let _ = themeController.revision
        let shape = PanelChromeShape(role: role, corner: corner)
        if #available(macOS 26.0, *), PanelTheme.usesNativeLiquidGlass, !reduceTransparency {
            let resolvedCorner = resolvedCornerRadius
            if nativeLayer == .toolbar {
                // 独立悬浮工具条（如晾衣架工具条）使用 AppKit 原生 NSGlassEffectView + 纯白/曜石柔雾垫层，单层无外扩且不透蓝。
                let veilAlpha = NativeLiquidGlassPolicy.backdropVeilAlpha(
                    surfaceOpacity: PanelTheme.surfaceOpacity,
                    isDark: PanelDesign.isDark
                )
                ZStack {
                    NativeGlassEffectNSView(
                        cornerRadius: resolvedCorner,
                        layer: .toolbar,
                        themeRevision: themeController.revision
                    )
                    if veilAlpha > 0.001 {
                        shape.fill(ViewportBackdropColor.solid(PanelDesign.bgElevated).opacity(veilAlpha))
                    }
                }
            } else if glassLayer == .content && nativeLayer == nil {
                // 已处于原生液态玻璃面板内部的卡片（标准卡片栏/待办/设置卡片）不再嵌套第二层玻璃，
                // 避免「玻璃叠玻璃」造成的双重轮廓，改用单层轻透磨砂底面与面板玻璃自然融合。
                shape
                    .fill(NativeLiquidGlass.innerSurfaceFill(for: color, reduceTransparency: reduceTransparency))
            } else {
                let resolvedLayer = nativeLayer ?? .control
                let glassAlpha = isProminentTint
                    ? 1.0
                    : NativeLiquidGlassPolicy.glassViewAlpha(surfaceOpacity: PanelTheme.surfaceOpacity)
                let glass: Glass = {
                    if isProminentTint {
                        let base: Glass = .regular.tint(color.opacity(0.88))
                        return interactiveGlass ? base.interactive() : base
                    }
                    // 亮色下底层已有 controlUnderlayFill 微垫层，不再向玻璃着色器重复叠加蓝色度，仅对低 alpha 选中态保留淡淡微光。
                    let glassTintBase: Color? = {
                        if !PanelDesign.isDark,
                           let ns = NSColor(color).usingColorSpace(.sRGB),
                           ns.alphaComponent >= 0.45
                        {
                            return nil
                        }
                        return color
                    }()
                    return NativeLiquidGlass.glass(
                        for: resolvedLayer,
                        base: glassTintBase,
                        interactive: interactiveGlass
                    )
                }()
                ZStack {
                    if !isProminentTint {
                        shape.fill(NativeLiquidGlass.controlUnderlayFill(for: color))
                    }
                    if role == .capsule {
                        Color.clear
                            .glassEffect(glass, in: Capsule())
                            .opacity(glassAlpha)
                    } else {
                        Color.clear
                            .glassEffect(glass, in: RoundedRectangle(cornerRadius: resolvedCorner, style: .continuous))
                            .opacity(glassAlpha)
                    }
                }
            }
        } else {
            ZStack {
                shape
                    .fill(color)

                if PanelDesign.recipe.buttonChrome == .glass {
                    let isDark = PanelDesign.isDark
                    if reduceTransparency {
                        shape
                            .fill(
                                Color.white.opacity(
                                    isDark
                                        ? (glassLayer == .control ? 0.10 : 0.05)
                                        : (glassLayer == .control ? 0.24 : 0.42)
                                )
                            )
                    } else {
                        shape
                            .fill(
                                LinearGradient(
                                    colors: isDark
                                        ? [
                                            Color.white.opacity(glassLayer == .control ? 0.11 : 0.06),
                                            Color.white.opacity(0.01),
                                            PanelDesign.accentSecondary.opacity(0.07)
                                        ]
                                        : [
                                            Color.white.opacity(glassLayer == .control ? 0.32 : 0.20),
                                            Color.white.opacity(0.03),
                                            PanelDesign.accentSecondary.opacity(0.05)
                                        ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    }
                }
            }
        }
    }

    private var resolvedCornerRadius: CGFloat {
        if let corner { return corner }
        let metrics = PanelTheme.current.recipe.metrics
        switch role {
        case .panel: return metrics.panelCorner
        case .card: return metrics.cardCorner
        case .control, .capsule: return metrics.controlCorner
        }
    }
}

// MARK: - Native macOS frosted & liquid glass (non-clothesline panels)

/// 浮窗与独立窗口的 AppKit 原生玻璃容器视图。
///
/// - macOS 26+ 且流光玻璃启用原生材质时，将无命中 `NonInteractiveGlassEffectView` 恒定挂在 `NSHostingView` 下方：
///   1. **绝不在运行期拆装 `hostingView`（`removeFromSuperview`）**，防止按住设置页 `NSSlider` 拖到 100% 切换实色时脱离 `NSWindow` 导致滑块跳回 0%；
///   2. 全程固定 `.clear` 材质并支持在低不透明度平滑衰减玻璃层自身 alpha，同时上层文字、图标与控件保持 100% 清晰；
/// - 其余半透明场景（经典自绘流光或低版本 macOS 14/15）将 `NSVisualEffectView` 置于最底层。
final class PanelVibrancyContainerView: NSView {
    private let vibrancyView: PanelVibrancyNSView
    private var nativeGlassView: NSView?
    private let hostingView: NSView
    private let cornerOverride: CGFloat?
    /// 为 true 时仅在 macOS 26+ 原生液态玻璃下启用玻璃容器，其余主题保持窗口原有不透明行为（如设置/拼图窗口）。
    private let nativeGlassOnly: Bool

    init(
        hostingView: NSView,
        cornerRadiusOverride: CGFloat? = nil,
        nativeGlassOnly: Bool = false
    ) {
        self.vibrancyView = PanelVibrancyNSView()
        self.hostingView = hostingView
        self.cornerOverride = cornerRadiusOverride
        self.nativeGlassOnly = nativeGlassOnly
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        vibrancyView.blendingMode = .behindWindow
        vibrancyView.state = .active
        vibrancyView.isEmphasized = false
        vibrancyView.translatesAutoresizingMaskIntoConstraints = false

        hostingView.translatesAutoresizingMaskIntoConstraints = false

        addSubview(vibrancyView)
        addSubview(hostingView)
        NSLayoutConstraint.activate([
            vibrancyView.leadingAnchor.constraint(equalTo: leadingAnchor),
            vibrancyView.trailingAnchor.constraint(equalTo: trailingAnchor),
            vibrancyView.topAnchor.constraint(equalTo: topAnchor),
            vibrancyView.bottomAnchor.constraint(equalTo: bottomAnchor),
            hostingView.leadingAnchor.constraint(equalTo: leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        applyTheme()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @MainActor
    func applyTheme(isSuppressed: Bool = false) {
        let nsAppearance = PanelTheme.nsAppearance
        appearance = nsAppearance
        hostingView.appearance = nsAppearance

        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let shouldUseNativeGlass = !isSuppressed
            && PanelTheme.usesNativeLiquidGlass
            && !reduceTransparency

        if #available(macOS 26.0, *), shouldUseNativeGlass {
            let glassView = ensureNativeGlassView()
            let opacity = PanelTheme.surfaceOpacity
            // 独立分栏窗口（如设置/拼图，`nativeGlassOnly == true`）主内容区自带沉稳画布衬底，
            // 底层玻璃减淡染色以让左侧液态玻璃导航栏更通透灵动。
            let effectiveGlassOpacity = nativeGlassOnly ? opacity * 0.68 : opacity
            vibrancyView.isHidden = true
            glassView.isHidden = false
            glassView.appearance = nsAppearance
            glassView.cornerRadius = cornerOverride ?? PanelDesign.trayRadius
            glassView.style = .clear
            glassView.tintColor = NativeLiquidGlass.nsTintColor(for: .panel, surfaceOpacity: effectiveGlassOpacity)
            glassView.alphaValue = CGFloat(NativeLiquidGlassPolicy.glassViewAlpha(surfaceOpacity: opacity))
            return
        }

        if #available(macOS 26.0, *), let glassView = nativeGlassView as? NonInteractiveGlassEffectView {
            glassView.isHidden = true
        }

        let shouldShowVibrancy = !nativeGlassOnly
            && !isSuppressed
            && PanelTheme.isTranslucent
            && !reduceTransparency
        vibrancyView.isHidden = !shouldShowVibrancy
        guard shouldShowVibrancy else { return }
        let isDark = PanelDesign.isDark
        vibrancyView.material = isDark ? .hudWindow : .popover
        vibrancyView.appearance = nsAppearance
        vibrancyView.shapeStyle = PanelDesign.recipe.shape
        vibrancyView.cornerRadius = cornerOverride ?? PanelDesign.trayRadius
    }

    @available(macOS 26.0, *)
    private func ensureNativeGlassView() -> NonInteractiveGlassEffectView {
        if let existing = nativeGlassView as? NonInteractiveGlassEffectView {
            return existing
        }
        let glassView = NonInteractiveGlassEffectView()
        glassView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glassView, positioned: .below, relativeTo: hostingView)
        NSLayoutConstraint.activate([
            glassView.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassView.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassView.topAnchor.constraint(equalTo: topAnchor),
            glassView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        nativeGlassView = glassView
        return glassView
    }
}

final class PanelVibrancyNSView: NSVisualEffectView {
    var shapeStyle: ThemeShapeStyle = .rounded {
        didSet {
            if oldValue != shapeStyle {
                updateMaskIfNeeded(force: true)
            }
        }
    }

    var cornerRadius: CGFloat = 18 {
        didSet {
            if abs(oldValue - cornerRadius) > 0.1 {
                updateMaskIfNeeded(force: true)
            }
        }
    }

    private var lastMaskedSize: CGSize = .zero

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func layout() {
        super.layout()
        updateMaskIfNeeded(force: false)
    }

    private func updateMaskIfNeeded(force: Bool) {
        let size = bounds.size
        guard size.width > 1, size.height > 1 else { return }
        guard force
            || abs(size.width - lastMaskedSize.width) > 0.5
            || abs(size.height - lastMaskedSize.height) > 0.5
        else { return }
        lastMaskedSize = size

        if shapeStyle == .square {
            maskImage = nil
            return
        }

        let rect = CGRect(origin: .zero, size: size)
        let style = shapeStyle
        let corner = cornerRadius
        maskImage = NSImage(size: size, flipped: false) { _ in
            NSColor.black.setFill()
            let cgPath: CGPath
            switch style {
            case .rounded:
                let radius = min(corner, min(size.width, size.height) * 0.5)
                cgPath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            case .chamfered:
                let cut = min(max(1, corner), min(size.width, size.height) * 0.5)
                let path = CGMutablePath()
                path.move(to: CGPoint(x: rect.minX + cut, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX - cut, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + cut))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - cut))
                path.addLine(to: CGPoint(x: rect.maxX - cut, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX + cut, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - cut))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + cut))
                path.closeSubpath()
                cgPath = path
            case .square:
                cgPath = CGPath(rect: rect, transform: nil)
            }
            if let ctx = NSGraphicsContext.current?.cgContext {
                ctx.addPath(cgPath)
                ctx.fillPath()
            }
            return true
        }
    }
}

// MARK: - Surfaces

struct PremiumPanelBackground: ViewModifier {
    /// 直接订阅主题控制器：只靠环境值时，按钮样式等被 SwiftUI 缓存的部分
    /// 切换主题后不会重画，要等悬停之类的内部状态变化才更新。
    @ObservedObject private var themeController = PanelThemeController.shared
    private var themeRevision: UInt { themeController.revision }
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let _ = themeRevision
        let usesNativeGlass = PanelTheme.usesNativeLiquidGlass && !reduceTransparency
        content
            .background(
                PanelBackdrop(level: .base)
                    .clipShape(PanelChromeShape(role: .panel))
                    .shadow(
                        color: usesNativeGlass ? .clear : PanelDesign.trayShadow,
                        radius: PanelDesign.trayShadowRadius,
                        x: PanelDesign.usesHardShadow ? 6 : 0,
                        y: PanelDesign.usesHardShadow ? 6 : 14
                    )
            )
            .contentShape(PanelChromeShape(role: .panel))
            .overlay {
                if !usesNativeGlass {
                    PanelChromeBorder(
                        role: .panel,
                        color: PanelDesign.borderSubtle,
                        calibrationColor: PanelDesign.accent
                    )
                }
            }
    }
}

struct PremiumSurface: ViewModifier {
    var isSelected = false
    var isAttention = false
    /// 直接订阅主题控制器：只靠环境值时，按钮样式等被 SwiftUI 缓存的部分
    /// 切换主题后不会重画，要等悬停之类的内部状态变化才更新。
    @ObservedObject private var themeController = PanelThemeController.shared
    private var themeRevision: UInt { themeController.revision }

    func body(content: Content) -> some View {
        let _ = themeRevision
        content
            .background(
                PanelSurfaceFill(
                    role: .control,
                    color: isSelected ? PanelDesign.selectedFill : PanelDesign.controlFill,
                    glassLayer: .control
                )
            )
            .overlay(
                PanelChromeBorder(
                    role: .control,
                    color: borderColor,
                    calibrationColor: isSelected ? PanelDesign.accentSecondary : borderColor,
                    lineWidth: isSelected ? PanelDesign.selectionBorderWidth : 1
                )
            )
    }

    private var borderColor: Color {
        if isAttention {
            return PanelDesign.danger.opacity(0.70)
        }
        return isSelected ? PanelDesign.accent.opacity(0.90) : PanelDesign.hairline
    }
}

struct PasteCardSurface: ViewModifier {
    var isAttention = false
    var isSelected = false
    /// 直接订阅主题控制器：只靠环境值时，按钮样式等被 SwiftUI 缓存的部分
    /// 切换主题后不会重画，要等悬停之类的内部状态变化才更新。
    @ObservedObject private var themeController = PanelThemeController.shared
    private var themeRevision: UInt { themeController.revision }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let _ = themeRevision
        content
            .clipShape(PanelChromeShape(role: .card))
            .background(
                PanelSurfaceFill(
                    role: .card,
                    color: PanelDesign.cardFill,
                    glassLayer: .content
                )
                .clipShape(PanelChromeShape(role: .card))
                .shadow(
                    color: PanelDesign.cardShadow(isSelected: isSelected),
                    radius: PanelDesign.usesHardShadow ? 0 : (isSelected ? 9 : 5),
                    x: PanelDesign.usesHardShadow ? 3 : 0,
                    y: 3
                )
            )
            .overlay(
                PanelChromeBorder(
                    role: .card,
                    color: borderColor,
                    calibrationColor: isSelected ? PanelDesign.accentSecondary : borderColor,
                    lineWidth: isSelected || isAttention ? PanelDesign.selectionBorderWidth : 1
                )
            )
            .animation(reduceMotion ? nil : PanelDesign.selectionAnimation, value: isSelected)
    }

    private var borderColor: Color {
        if isAttention {
            return PanelDesign.danger.opacity(0.75)
        }
        if isSelected {
            return PanelDesign.accent
        }
        return PanelDesign.hairline
    }
}

struct CapsuleActionButtonStyle: ButtonStyle {
    var isProminent = false

    func makeBody(configuration: Configuration) -> some View {
        CapsuleActionButtonBody(configuration: configuration, isProminent: isProminent)
    }
}

/// 胶囊按钮的外观。放在单独的视图里，才能订阅主题变化：
/// `ButtonStyle` 自身的结果会被缓存，切换主题后边框和底色要等悬停才更新。
private struct CapsuleActionButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let isProminent: Bool

    @Environment(\.isEnabled) private var isEnabled
    @ObservedObject private var themeController = PanelThemeController.shared

    var body: some View {
        let _ = themeController.revision
        configuration.label
            .font(PanelDesign.labelFont)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(minHeight: 32)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(isProminent ? PanelDesign.accentForeground : PanelDesign.textPrimary)
            .background(
                ZStack {
                    PanelSurfaceFill(
                        role: .control,
                        color: isProminent ? PanelDesign.accent : PanelDesign.bgHighlight,
                        glassLayer: .control,
                        interactiveGlass: true,
                        isProminentTint: isProminent
                    )
                    if isProminent, PanelDesign.recipe.buttonChrome == .technical {
                        PanelChromeShape(role: .control)
                            .fill(PanelDesign.technicalAccentGradient)
                    }
                    if isProminent, PanelDesign.isPixel {
                        PanelChromeShape(role: .control)
                            .fill(PanelDesign.pixelAccentGradient)
                    }
                }
            )
            .overlay(
                PanelChromeBorder(
                    role: .control,
                    color: PanelDesign.isBrutal
                        ? PanelDesign.textPrimary
                        : (isProminent ? PanelDesign.accent.opacity(0.72) : PanelDesign.hairline),
                    calibrationColor: isProminent ? PanelDesign.accentForeground : PanelDesign.accent
                )
            )
            .opacity(
                !isEnabled
                    ? 0.42
                    : (PanelDesign.usesHardShadow ? 1 : (configuration.isPressed ? 0.82 : 1))
            )
            .modifier(
                ThemeButtonInteraction(
                    isPressed: configuration.isPressed,
                    isEnabled: isEnabled,
                    pressedScale: 0.975
                )
            )
    }
}

private struct ThemeButtonInteraction: ViewModifier {
    let isPressed: Bool
    let isEnabled: Bool
    let pressedScale: CGFloat

    @ObservedObject private var themeController = PanelThemeController.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let _ = themeController.revision
        return content
            .scaleEffect(scale)
            .offset(x: offset.width, y: offset.height)
            .shadow(
                color: shadowColor,
                radius: 0,
                x: shadowOffset.width,
                y: shadowOffset.height
            )
            .animation(reduceMotion ? nil : PanelDesign.pressAnimation, value: isPressed)
    }

    private var scale: CGFloat {
        PanelDesign.usesHardShadow ? 1 : (isPressed ? pressedScale : 1)
    }

    private var offset: CGSize {
        if PanelDesign.isPixel, isPressed {
            return CGSize(width: 0, height: 2)
        }
        return .zero
    }

    private var shadowColor: Color {
        if PanelDesign.isPixel, isEnabled, !isPressed {
            return PanelDesign.border
        }
        return .clear
    }

    private var shadowOffset: CGSize {
        if PanelDesign.isPixel, !isPressed {
            return CGSize(width: 2, height: 2)
        }
        return .zero
    }
}

struct IconOnlyButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        IconOnlyButtonBody(configuration: configuration)
    }
}

private struct IconOnlyButtonBody: View {
    let configuration: ButtonStyleConfiguration

    @Environment(\.isEnabled) private var isEnabled
    /// 直接订阅主题控制器：只靠环境值时，按钮样式等被 SwiftUI 缓存的部分
    /// 切换主题后不会重画，要等悬停之类的内部状态变化才更新。
    @ObservedObject private var themeController = PanelThemeController.shared
    private var themeRevision: UInt { themeController.revision }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    var body: some View {
        let _ = themeRevision
        configuration.label
            .frame(width: PanelDesign.toolbarIconSize, height: PanelDesign.toolbarIconSize)
            .background(
                PanelSurfaceFill(
                    role: .control,
                    color: configuration.isPressed
                        ? PanelDesign.pressedFill
                        : (isHovering ? PanelDesign.bgHover : PanelDesign.bgHighlight),
                    glassLayer: .control,
                    interactiveGlass: true
                )
            )
            .overlay(
                PanelChromeBorder(
                    role: .control,
                    color: isHovering ? PanelDesign.accent.opacity(0.48) : PanelDesign.hairline,
                    calibrationColor: PanelDesign.accentSecondary
                )
            )
            .opacity(isEnabled ? 1 : 0.42)
            .modifier(
                ThemeButtonInteraction(
                    isPressed: configuration.isPressed,
                    isEnabled: isEnabled,
                    pressedScale: 0.92
                )
            )
            .animation(reduceMotion ? nil : PanelDesign.quickAnimation, value: isHovering)
            .onHover { isHovering = $0 }
    }
}

private struct PanelHoverSurface: ViewModifier {
    var cornerRadius: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var themeController = PanelThemeController.shared
    @State private var isHovering = false

    func body(content: Content) -> some View {
        let _ = themeController.revision
        return content
            .background {
                if isHovering {
                    PanelChromeShape(role: .control, corner: cornerRadius)
                        .fill(PanelDesign.bgHighlight)
                }
            }
            .overlay {
                if isHovering {
                    PanelChromeBorder(
                        role: .control,
                        color: PanelDesign.accent.opacity(0.28),
                        calibrationColor: PanelDesign.accentSecondary,
                        corner: cornerRadius
                    )
                }
            }
            .animation(reduceMotion ? nil : PanelDesign.quickAnimation, value: isHovering)
            .onHover { isHovering = $0 }
    }
}

extension View {
    func premiumPanelBackground() -> some View {
        modifier(PremiumPanelBackground())
    }

    func premiumSurface(isSelected: Bool = false, isAttention: Bool = false) -> some View {
        modifier(PremiumSurface(isSelected: isSelected, isAttention: isAttention))
    }

    func pasteCardSurface(isAttention: Bool = false, isSelected: Bool = false) -> some View {
        modifier(PasteCardSurface(isAttention: isAttention, isSelected: isSelected))
    }

    func panelHoverSurface(cornerRadius: CGFloat = PanelDesign.radius) -> some View {
        modifier(PanelHoverSurface(cornerRadius: cornerRadius))
    }

    /// Observe theme controller + apply preferred color scheme so panels repaint on switch.
    func appColorScheme() -> some View {
        modifier(AppColorSchemeModifier())
    }
}

private struct AppColorSchemeModifier: ViewModifier {
    @ObservedObject private var theme = PanelThemeController.shared

    func body(content: Content) -> some View {
        let _ = theme.revision
        content
            .preferredColorScheme(theme.preferredColorScheme)
            .tint(PanelDesign.accent)
    }
}

private struct PanelCompactToolbarKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// 紧凑工具栏：按钮、搜索框和筛选项整体缩小一档，用于标准卡片栏的顶栏。
    var panelCompactToolbar: Bool {
        get { self[PanelCompactToolbarKey.self] }
        set { self[PanelCompactToolbarKey.self] = newValue }
    }
}
