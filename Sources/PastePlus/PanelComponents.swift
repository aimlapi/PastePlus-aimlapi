import PastePlusCore
import SwiftUI

/// PastePlus's signature selection rail: contextual while idle, luminous when selected.
struct PanelAccentRail: View {
    var tint: Color
    var isSelected: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            PanelChromeShape(role: .capsule)
                .fill(tint.opacity(0.55))
                .opacity(isSelected ? 0 : 1)
            PanelChromeShape(role: .capsule)
                .fill(PanelDesign.selectionAccentStyle)
                .opacity(isSelected ? 1 : 0)
        }
        .frame(width: PanelDesign.accentBarWidth)
        .padding(.vertical, 10)
        .scaleEffect(y: isSelected ? 1 : 0.78)
        .animation(reduceMotion ? nil : PanelDesign.selectionAnimation, value: isSelected)
    }
}

struct PanelToolbarIconButton: View {
    var systemName: String
    var helpText: String
    var foreground: Color? = nil
    var action: () -> Void

    /// 直接订阅主题控制器：只靠环境值时，按钮样式等被 SwiftUI 缓存的部分
    /// 切换主题后不会重画，要等悬停之类的内部状态变化才更新。
    @ObservedObject private var themeController = PanelThemeController.shared
    private var themeRevision: UInt { themeController.revision }
    @Environment(\.panelCompactToolbar) private var isCompactToolbar
    var body: some View {
        let _ = themeRevision
        Button(action: action) {
            AppIcon(
                systemName: systemName,
                size: .custom(
                    pointSize: isCompactToolbar ? 13 : 14,
                    containerSize: PanelDesign.toolbarIconSize - (isCompactToolbar ? 4 : 0),
                    corner: PanelDesign.radius
                ),
                style: .plain,
                foregroundColor: foreground ?? PanelDesign.textMuted
            )
        }
        .buttonStyle(IconOnlyButtonStyle())
        .help(helpText)
        .accessibilityLabel(helpText)
    }
}

struct PanelFilterButton: View {
    var title: String
    var tint: Color
    var isSelected: Bool
    /// 窄面板使用更紧凑的文字按钮，避免筛选项横向溢出。
    var isCompact = false
    var action: () -> Void

    /// 直接订阅主题控制器：只靠环境值时，按钮样式等被 SwiftUI 缓存的部分
    /// 切换主题后不会重画，要等悬停之类的内部状态变化才更新。
    @ObservedObject private var themeController = PanelThemeController.shared
    private var themeRevision: UInt { themeController.revision }
    @Environment(\.panelCompactToolbar) private var isCompactToolbar
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var isHovering = false

    var body: some View {
        let _ = themeRevision
        Button {
            withAnimation(reduceMotion ? nil : PanelDesign.selectionAnimation) {
                action()
            }
        } label: {
            HStack(spacing: isCompact ? 4 : 6) {
                if !isCompact {
                    Circle()
                        .fill(tint.opacity(isSelected ? 1 : 0.55))
                        .frame(width: 7, height: 7)
                }
                Text(title)
                    .font(PanelDesign.labelFont)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(isSelected ? PanelDesign.textPrimary : PanelDesign.textMuted)
            .padding(.horizontal, isCompact ? 7 : 10)
            .frame(height: isCompactToolbar ? 24 : 28)
            .fixedSize(horizontal: true, vertical: false)
            .background {
                let shape = PanelChromeShape(role: .capsule)
                if isSelected {
                    NativeLiquidGlassBackground(
                        shape: Capsule(),
                        layer: .control,
                        tintBase: nil,
                        interactive: true
                    ) {
                        shape.fill(PanelDesign.segmentedThumbFill)
                    }
                } else if isHovering {
                    shape.fill(PanelDesign.bgHighlight)
                }
            }
            .clipShape(PanelChromeShape(role: .capsule))
            .overlay(
                PanelChromeBorder(
                    role: .capsule,
                    color: isSelected ? PanelDesign.accent.opacity(0.75) : Color.clear,
                    calibrationColor: PanelDesign.accentSecondary,
                    lineWidth: isSelected ? 1.5 : 1
                )
            )
            .contentShape(PanelChromeShape(role: .capsule))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : PanelDesign.quickAnimation) {
                isHovering = hovering
            }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct PanelStatusChip: View {
    var text: String
    var systemImage: String?

    /// 直接订阅主题控制器：只靠环境值时，按钮样式等被 SwiftUI 缓存的部分
    /// 切换主题后不会重画，要等悬停之类的内部状态变化才更新。
    @ObservedObject private var themeController = PanelThemeController.shared
    private var themeRevision: UInt { themeController.revision }
    @Environment(\.panelCompactToolbar) private var isCompactToolbar

    var body: some View {
        let _ = themeRevision
        HStack(spacing: 6) {
            if let systemImage {
                AppIcon(
                    systemName: systemImage,
                    size: .xs,
                    style: .plain,
                    foregroundColor: PanelDesign.textSecondary
                )
            }
            Text(text)
                .lineLimit(1)
        }
        .font(PanelDesign.labelFont)
        .foregroundStyle(PanelDesign.textSecondary)
        .padding(.horizontal, 10)
        .frame(height: isCompactToolbar ? 24 : 28)
        .background {
            let shape = PanelChromeShape(role: .capsule)
            NativeLiquidGlassBackground(shape: Capsule(), layer: .control, tintBase: nil) {
                shape.fill(PanelDesign.bgHighlight)
            }
        }
        .clipShape(PanelChromeShape(role: .capsule))
        .overlay(
            PanelChromeBorder(
                role: .capsule,
                color: PanelDesign.hairline,
                calibrationColor: PanelDesign.accent
            )
        )
    }
}

struct PanelSearchField: View {
    var placeholder: String
    @Binding var text: String
    var width: CGFloat = 280
    var focusRequestID = 0
    var onSubmit: () -> Void = {}
    var onFocusChange: (Bool) -> Void = { _ in }

    @FocusState private var isFocused: Bool
    /// 直接订阅主题控制器：只靠环境值时，按钮样式等被 SwiftUI 缓存的部分
    /// 切换主题后不会重画，要等悬停之类的内部状态变化才更新。
    @ObservedObject private var themeController = PanelThemeController.shared
    private var themeRevision: UInt { themeController.revision }
    @Environment(\.panelCompactToolbar) private var isCompactToolbar
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let _ = themeRevision
        HStack(spacing: 8) {
            AppIcon(
                systemName: "magnifyingglass",
                size: .xs,
                style: .plain,
                foregroundColor: isFocused ? PanelDesign.accent : PanelDesign.textMuted
            )
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(PanelDesign.bodyFont)
                .foregroundStyle(PanelDesign.textPrimary)
                .focused($isFocused)
                .onSubmit(onSubmit)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    AppIcon(
                        systemName: "xmark.circle.fill",
                        size: .xs,
                        style: .plain,
                        foregroundColor: PanelDesign.textMuted
                    )
                }
                .buttonStyle(.plain)
                .help(L("清空搜索", "Clear search"))
            }
        }
        .padding(.horizontal, 12)
        .frame(width: width, height: isCompactToolbar ? 28 : 32)
        .background(
            NativeLiquidGlass.recessedWellFill(
                for: PanelDesign.fieldFill,
                reduceTransparency: reduceTransparency
            )
        )
        .clipShape(PanelChromeShape(role: .capsule))
        .overlay(
            PanelChromeBorder(
                role: .capsule,
                color: isFocused ? PanelDesign.accent.opacity(0.75) : PanelDesign.borderSubtle,
                calibrationColor: PanelDesign.accentSecondary
            )
        )
        .onChange(of: focusRequestID) {
            isFocused = true
        }
        .onChange(of: isFocused) {
            onFocusChange(isFocused)
        }
        .animation(reduceMotion ? nil : PanelDesign.quickAnimation, value: isFocused)
        .accessibilityLabel(placeholder)
    }
}

struct PanelEmptyState: View {
    var systemName: String
    var title: String
    var detail: String
    var minHeight: CGFloat

    var body: some View {
        VStack(spacing: 10) {
            AppIcon(
                systemName: systemName,
                size: .xl,
                style: .badge(PanelDesign.accent)
            )
            Text(title)
                .font(PanelDesign.sectionTitleFont)
                .foregroundStyle(PanelDesign.textPrimary)
            Text(detail)
                .font(PanelDesign.captionFont)
                .foregroundStyle(PanelDesign.textMuted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: minHeight)
        .pasteCardSurface()
    }
}

struct PanelFeedbackBanner: View {
    var message: String
    var systemImage: String
    var tint: Color = PanelDesign.success
    var actionTitle: String?
    var action: (() -> Void)?
    var dismiss: () -> Void

    var body: some View {
        HStack(spacing: PanelDesign.spacingS) {
            AppIcon(
                systemName: systemImage,
                size: .sm,
                style: .badge(tint)
            )
            Text(message)
                .font(PanelDesign.labelFont)
                .foregroundStyle(PanelDesign.textPrimary)
                .lineLimit(1)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.link)
                    .tint(PanelDesign.accent)
                    .controlSize(.small)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            Button(action: dismiss) {
                AppIcon(
                    systemName: "xmark",
                    size: .xs,
                    style: .plain,
                    foregroundColor: PanelDesign.textMuted
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("关闭提示", "Dismiss notification"))
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background {
            let shape = PanelChromeShape(role: .card)
            NativeLiquidGlassBackground(
                shape: RoundedRectangle(cornerRadius: PanelDesign.cardRadius, style: .continuous),
                layer: .toolbar
            ) {
                shape.fill(PanelDesign.bgElevated)
            }
            .shadow(
                color: PanelTheme.usesNativeLiquidGlass ? .clear : PanelDesign.elevatedShadow,
                radius: PanelDesign.usesHardShadow ? 0 : 12,
                x: PanelDesign.usesHardShadow ? 3 : 0,
                y: PanelDesign.usesHardShadow ? 3 : 4
            )
        }
        .overlay(
            PanelChromeBorder(
                role: .card,
                color: PanelDesign.hairline,
                calibrationColor: tint
            )
        )
        .accessibilityElement(children: .combine)
    }
}

struct OptionalDueDateControl: View {
    @Binding var dueDate: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: PanelDesign.spacingS) {
            Toggle(L("设置截止日期", "Set Due Date"), isOn: hasDueDate)
                .panelToggleStyle()
                .controlSize(.small)
                .tint(PanelDesign.accent)

            if let binding = optionalDateBinding {
                DatePicker(L("截止日期", "Due Date"), selection: binding, displayedComponents: .date)
                    .datePickerStyle(.compact)
                    .controlSize(.small)
            }
        }
    }

    private var hasDueDate: Binding<Bool> {
        Binding {
            dueDate != nil
        } set: { enabled in
            dueDate = enabled ? (dueDate ?? Calendar.current.startOfDay(for: Date())) : nil
        }
    }

    private var optionalDateBinding: Binding<Date>? {
        guard dueDate != nil else {
            return nil
        }
        return Binding(
            get: { dueDate ?? Date() },
            set: { dueDate = $0 }
        )
    }
}

private struct BrutalToggleStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 8) {
                configuration.label
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Rectangle()
                        .fill(configuration.isOn ? PanelDesign.accent : PanelDesign.bgBase)
                    Rectangle()
                        .fill(configuration.isOn ? PanelDesign.accentForeground : PanelDesign.textPrimary)
                        .frame(width: 10, height: 10)
                        .padding(5)
                }
                .frame(width: 36, height: 20)
                .overlay(
                    PanelChromeBorder(
                        role: .control,
                        color: PanelDesign.textPrimary,
                        lineWidth: 2
                    )
                )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.42)
        .animation(reduceMotion ? nil : PanelDesign.quickAnimation, value: configuration.isOn)
    }
}

extension View {
    @ViewBuilder
    func panelToggleStyle() -> some View {
        if PanelDesign.isBrutal {
            toggleStyle(BrutalToggleStyle())
        } else {
            toggleStyle(.switch)
        }
    }
}

struct SettingsThemeStylePicker: View {
    let selectedStyle: ThemeStyle
    let paletteSelectionForStyle: (ThemeStyle) -> ThemeColorSelection
    let onSelectStyle: (ThemeStyle) -> Void

    @ObservedObject private var themeController = PanelThemeController.shared

    var body: some View {
        let _ = themeController.revision
        HStack(spacing: 8) {
            ForEach(ThemeCatalog.styles) { styleDef in
                let isSelected = selectedStyle == styleDef.id
                let previewDefinition = ThemeCatalog.definition(
                    for: styleDef.id,
                    selection: paletteSelectionForStyle(styleDef.id),
                    systemAppearance: PanelTheme.systemAppearance
                )
                ThemeStyleOptionButton(
                    styleDefinition: styleDef,
                    definition: previewDefinition,
                    isSelected: isSelected
                ) {
                    onSelectStyle(styleDef.id)
                }
            }
        }
    }
}

private struct ThemeStyleOptionButton: View {
    @ObservedObject private var themeController = PanelThemeController.shared
    let styleDefinition: ThemeStyleDefinition
    let definition: ThemeDefinition
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    private var isPixel: Bool { definition.recipe.buttonChrome == .pixel }
    private var isBrutal: Bool { definition.recipe.buttonChrome == .brutal }

    var body: some View {
        let _ = themeController.revision

        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                ZStack(alignment: .topTrailing) {
                    styleHardwareGlyph
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .background(definition.palette.bgHighlight.opacity(0.62))
                        .clipShape(PanelChromeShape(role: .control, corner: max(0, definition.recipe.metrics.cardCorner - 3), definition: definition))

                    if isSelected {
                        Image(appSymbol: "checkmark", pointSize: 8.5)
                            .foregroundStyle(definition.palette.accentForeground)
                            .frame(width: 16, height: 16)
                            .background(definition.palette.accent)
                            .clipShape(PanelChromeShape(role: .control, corner: 4, definition: definition))
                            .padding(4)
                    }
                }

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(styleDefinition.name)
                        .font(optionTitleFont)
                        .foregroundStyle(definition.palette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text(styleDefinition.subtitle)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(definition.palette.textMuted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, minHeight: 82, alignment: .leading)
            .background(
                PanelBackdrop(level: .base, definition: definition, usesNativeGlass: false)
                    .clipShape(PanelChromeShape(role: .card, definition: definition))
                    .shadow(
                        color: isBrutal
                            ? .clear
                            : (isPixel ? definition.palette.border : Color.black.opacity(isHovering ? 0.12 : 0.05)),
                        radius: isBrutal || isPixel ? 0 : (isHovering ? 7 : 3),
                        x: isPixel ? 2 : 0,
                        y: isBrutal ? 0 : (isPixel ? 2 : (isHovering ? 3 : 1))
                    )
            )
            .overlay(
                PanelChromeBorder(
                    role: .card,
                    color: isSelected
                        ? definition.palette.accent
                        : (isHovering ? definition.palette.border : definition.palette.borderSubtle),
                    calibrationColor: definition.palette.accentSecondary,
                    lineWidth: isSelected ? PanelDesign.selectionBorderWidth : 1,
                    definition: definition
                )
            )
            .contentShape(Rectangle())
            .offset(y: isHovering && !isBrutal ? -1 : 0)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : PanelDesign.quickAnimation) {
                isHovering = hovering
            }
        }
        .help(isSelected ? L("当前主题形态", "Current theme style") : L("切换到\(styleDefinition.name)", "Switch to \(styleDefinition.name)"))
        .accessibilityLabel(isSelected ? L("\(styleDefinition.name)，当前主题形态", "\(styleDefinition.name), current theme style") : styleDefinition.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// 微缩展示每种形态独特的横杆 + 悬挂方式与卡片轮廓特征。
    private var styleHardwareGlyph: some View {
        ZStack(alignment: .top) {
            // 微缩横杆
            Rectangle()
                .fill(
                    definition.recipe.clotheslineRail == .glassTube
                        ? definition.palette.accent.opacity(0.65)
                        : definition.palette.textSecondary.opacity(0.55)
                )
                .frame(height: definition.recipe.clotheslineRail == .brutalBeam ? 3 : 2)
                .padding(.horizontal, 8)
                .padding(.top, 6)

            // 微缩挂件 + 卡片顶沿
            VStack(spacing: 0) {
                switch definition.recipe.clotheslineFastener {
                case .knottedCord:
                    Circle()
                        .fill(definition.palette.accent)
                        .frame(width: 4.5, height: 4.5)
                        .padding(.top, 4.5)
                    Rectangle()
                        .fill(definition.palette.accent)
                        .frame(width: 1.5, height: 4)
                case .dualCables:
                    HStack(spacing: 16) {
                        Rectangle().fill(definition.palette.accent.opacity(0.8)).frame(width: 1.2, height: 7)
                        Rectangle().fill(definition.palette.accent.opacity(0.8)).frame(width: 1.2, height: 7)
                    }
                    .padding(.top, 6)
                case .tacticalLanyard:
                    Rectangle()
                        .fill(definition.palette.accent)
                        .frame(width: 7, height: 6)
                        .padding(.top, 5)
                case .pixelHook:
                    Rectangle()
                        .fill(definition.palette.accent)
                        .frame(width: 4, height: 7)
                        .padding(.top, 5)
                case .brutalTack:
                    Spacer().frame(height: 9)
                }

                ZStack(alignment: .top) {
                    PanelChromeShape(
                        role: .control,
                        corner: max(0, min(5, definition.recipe.metrics.cardCorner * 0.45)),
                        definition: definition
                    )
                    .fill(definition.palette.bgElevated)
                    .frame(width: 34, height: 13)
                    .overlay(
                        PanelChromeBorder(
                            role: .control,
                            color: definition.palette.accent.opacity(0.7),
                            calibrationColor: definition.palette.accentSecondary,
                            lineWidth: isBrutal ? 1.5 : 1,
                            corner: max(0, min(5, definition.recipe.metrics.cardCorner * 0.45)),
                            definition: definition
                        )
                    )

                    if definition.recipe.clotheslineFastener == .brutalTack {
                        Circle()
                            .fill(definition.palette.accent)
                            .frame(width: 5.5, height: 5.5)
                            .offset(y: -2.5)
                    }
                }
            }
        }
    }

    private var optionTitleFont: Font {
        if definition.recipe.typography == .brutal {
            return Font.custom("Impact", size: 14)
        }
        let design: Font.Design = switch definition.recipe.typography {
        case .rounded: .rounded
        case .technical: .monospaced
        case .system: .default
        case .pixel: .monospaced
        case .brutal: .default
        }
        return Font.system(
            size: 12.5,
            weight: definition.recipe.typography == .pixel ? .black : .semibold,
            design: design
        )
    }
}

struct SettingsThemePaletteInlineGrid: View {
    let style: ThemeStyle
    let selection: ThemeColorSelection
    let onSelect: (ThemeColorSelection) -> Void

    @ObservedObject private var themeController = PanelThemeController.shared

    var body: some View {
        let _ = themeController.revision
        let palettes = ThemeCatalog.palettes(for: style)
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 124), spacing: 8)],
            spacing: 8
        ) {
            if let systemPair = style.systemPalettes {
                let lightDef = ThemeCatalog.paletteDefinition(for: systemPair.light)
                let darkDef = ThemeCatalog.paletteDefinition(for: systemPair.dark)
                ThemePaletteOptionChip(
                    title: L("跟随系统", "System"),
                    isSelected: selection == .system,
                    swatch: .split(
                        lightBg: lightDef.palette.bgBase,
                        lightAccent: lightDef.palette.accent,
                        darkBg: darkDef.palette.bgBase,
                        darkAccent: darkDef.palette.accent
                    )
                ) {
                    onSelect(.system)
                }
            }

            ForEach(palettes) { paletteDef in
                ThemePaletteOptionChip(
                    title: paletteDef.name,
                    isSelected: selection == .palette(paletteDef.id),
                    swatch: .solid(
                        bg: paletteDef.palette.bgBase,
                        accent: paletteDef.palette.accent,
                        secondary: paletteDef.palette.accentSecondary
                    )
                ) {
                    onSelect(.palette(paletteDef.id))
                }
            }
        }
    }
}

struct SettingsThemePalettePicker: View {
    let style: ThemeStyle
    let selection: ThemeColorSelection
    let onSelect: (ThemeColorSelection) -> Void

    var body: some View {
        SettingsGroup(title: L("配色方案", "Color Scheme")) {
            SettingsThemePaletteInlineGrid(
                style: style,
                selection: selection,
                onSelect: onSelect
            )
            .padding(12)
        }
    }
}

private struct ThemePaletteOptionChip: View {
    enum SwatchKind {
        case solid(bg: Color, accent: Color, secondary: Color)
        case split(lightBg: Color, lightAccent: Color, darkBg: Color, darkAccent: Color)
    }

    let title: String
    let isSelected: Bool
    let swatch: SwatchKind
    let action: () -> Void

    @ObservedObject private var themeController = PanelThemeController.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    var body: some View {
        let _ = themeController.revision
        Button(action: action) {
            HStack(spacing: 8) {
                swatchView
                Text(title)
                    .font(PanelDesign.labelFont)
                    .foregroundStyle(isSelected ? PanelDesign.textPrimary : PanelDesign.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 2)
                if isSelected {
                    Image(appSymbol: "checkmark", pointSize: 9)
                        .foregroundStyle(PanelDesign.accent)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                PanelSurfaceFill(
                    role: .control,
                    color: isHovering ? PanelDesign.bgHover : PanelDesign.bgHighlight,
                    glassLayer: .control
                )
            )
            .overlay(
                PanelChromeBorder(
                    role: .control,
                    color: isSelected
                        ? PanelDesign.accent
                        : (isHovering ? PanelDesign.border : PanelDesign.hairline),
                    calibrationColor: PanelDesign.accentSecondary,
                    lineWidth: isSelected ? PanelDesign.selectionBorderWidth : 1
                )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : PanelDesign.quickAnimation) {
                isHovering = hovering
            }
        }
        .accessibilityLabel(isSelected ? L("\(title)，当前配色", "\(title), current color scheme") : title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var swatchView: some View {
        let shape = PanelChromeShape(role: .control, corner: 5)
        switch swatch {
        case .solid(let bg, let accent, let secondary):
            ZStack {
                shape.fill(bg)
                HStack(spacing: 2) {
                    Circle().fill(accent).frame(width: 7, height: 7)
                    Circle().fill(secondary).frame(width: 5, height: 5)
                }
            }
            .frame(width: 24, height: 18)
            .overlay(shape.stroke(PanelDesign.border.opacity(0.65), lineWidth: 0.7))
        case .split(let lightBg, let lightAccent, let darkBg, let darkAccent):
            HStack(spacing: 0) {
                ZStack {
                    lightBg
                    Circle().fill(lightAccent).frame(width: 5, height: 5)
                }
                ZStack {
                    darkBg
                    Circle().fill(darkAccent).frame(width: 5, height: 5)
                }
            }
            .frame(width: 24, height: 18)
            .clipShape(shape)
            .overlay(shape.stroke(PanelDesign.border.opacity(0.65), lineWidth: 0.7))
        }
    }
}

/// 轻量问号帮助图标：点击弹出紧凑说明气泡，避免设置页正文堆砌长段解释。
struct SettingsHelpButton: View {
    let text: String

    @ObservedObject private var themeController = PanelThemeController.shared
    @State private var isPresented = false
    @State private var isHovering = false

    var body: some View {
        let _ = themeController.revision
        Button {
            isPresented.toggle()
        } label: {
            Image(appSymbol: "questionmark.circle", pointSize: 12)
                .foregroundStyle(
                    isPresented
                        ? PanelDesign.accent
                        : (isHovering ? PanelDesign.textSecondary : PanelDesign.textDim)
                )
                .frame(width: 18, height: 18)
                .background(
                    Circle()
                        .fill(isHovering || isPresented ? PanelDesign.bgHover : Color.clear)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .popover(isPresented: $isPresented, arrowEdge: .top) {
            Text(text)
                .font(PanelDesign.captionFont)
                .foregroundStyle(PanelDesign.textPrimary)
                .lineSpacing(2.5)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 236, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .appColorScheme()
        }
        .accessibilityLabel(L("说明", "Help"))
        .accessibilityHint(text)
    }
}

/// 设置分组：可选的分组标题在卡片外上方，补充说明在卡片外下方，
/// 与系统设置的分组表单保持同一阅读节奏。
struct SettingsGroup<Content: View>: View {
    var title: String?
    var help: String? = nil
    var footer: String? = nil
    var isNew: Bool = false
    private let content: Content

    @ObservedObject private var themeController = PanelThemeController.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(
        title: String? = nil,
        help: String? = nil,
        footer: String? = nil,
        isNew: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.help = help
        self.footer = footer
        self.isNew = isNew
        self.content = content()
    }

    var body: some View {
        let _ = themeController.revision
        let groupFill = NativeLiquidGlass.innerSurfaceFill(
            for: PanelDesign.settingsGroup,
            reduceTransparency: reduceTransparency
        )
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                SettingsGroupHeader(title: title, help: help, isNew: isNew)
            }
            VStack(spacing: 0) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipShape(PanelChromeShape(role: .card))
            .background(
                PanelChromeShape(role: .card)
                    .fill(groupFill)
                    .shadow(
                        color: PanelDesign.isBrutal
                            ? .clear
                            : (PanelDesign.usesHardShadow
                                ? PanelDesign.cardShadow(isSelected: false)
                                : Color.black.opacity(PanelDesign.isDark ? 0.16 : 0.04)),
                        radius: PanelDesign.usesHardShadow ? 0 : 8,
                        x: PanelDesign.usesHardShadow ? 3 : 0,
                        y: PanelDesign.usesHardShadow ? 3 : 2
                    )
            )
            .overlay(
                PanelChromeBorder(
                    role: .card,
                    color: PanelDesign.hairline,
                    calibrationColor: PanelDesign.accent
                )
            )
            if let footer, !footer.isEmpty {
                SettingsFootnote(footer)
            }
        }
    }
}

/// 分组标题，可在右侧放置与该分组相关的操作。
struct SettingsGroupHeader<Accessory: View>: View {
    var title: String
    var help: String? = nil
    var isNew: Bool = false
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            HStack(alignment: .center, spacing: 5) {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .tracking(0.2)
                    .foregroundStyle(PanelDesign.textMuted)
                if isNew {
                    SettingsNewBadge()
                }
                if let help, !help.isEmpty {
                    SettingsHelpButton(text: help)
                }
            }
            Spacer(minLength: 8)
            accessory()
        }
        .padding(.horizontal, 2)
    }
}

extension SettingsGroupHeader where Accessory == EmptyView {
    init(title: String, help: String? = nil, isNew: Bool = false) {
        self.init(title: title, help: help, isNew: isNew) { EmptyView() }
    }
}

/// 分组下方的补充说明文字。
struct SettingsFootnote: View {
    var text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(PanelDesign.captionFont)
            .foregroundStyle(PanelDesign.textMuted)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }
}

struct SettingsRow<Trailing: View>: View {
    var title: String
    var detail: String? = nil
    var help: String? = nil
    var isEnabled = true
    var isNew = false
    var isHighlighted = false
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .center, spacing: 5) {
                    Text(title)
                        .font(PanelDesign.bodyFont.weight(.medium))
                        .foregroundStyle(PanelDesign.textPrimary)
                    if isNew {
                        SettingsNewBadge()
                    }
                    if let help, !help.isEmpty {
                        SettingsHelpButton(text: help)
                    }
                }
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(PanelDesign.captionFont)
                        .foregroundStyle(PanelDesign.textMuted)
                        .lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 16)
            trailing()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        // 统一行高：开关、菜单、数字框混排时不再高低不齐。
        .frame(minHeight: 42)
        .background {
            if isHighlighted {
                PanelDesign.accent.opacity(0.12)
            }
        }
        .overlay {
            if isHighlighted {
                PanelChromeBorder(
                    role: .control,
                    color: PanelDesign.accent.opacity(0.55),
                    calibrationColor: PanelDesign.accentSecondary,
                    corner: 6
                )
                .padding(2)
            }
        }
        .opacity(isEnabled ? 1 : 0.56)
    }
}

struct SettingsDivider: View {
    @ObservedObject private var themeController = PanelThemeController.shared

    var body: some View {
        let _ = themeController.revision
        Rectangle()
            .fill(PanelDesign.divider)
            .frame(height: 1)
            .padding(.horizontal, 16)
    }
}

/// 设置页统一的滑块控件：固定轨道宽度、等宽右对齐数值列与恒定槽位的重置按钮，
/// 保证同一页内多行滑块的右边缘严丝合缝对齐在同一条基准线上。
struct SettingsSliderControl: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var step: Double? = nil
    var valueText: String
    var accessibilityLabel: String
    var accessibilityValue: String? = nil
    var onEditingChanged: ((Bool) -> Void)? = nil
    var canReset: Bool = false
    var resetHelp: String = L("恢复默认", "Reset")
    var onReset: (() -> Void)? = nil

    @ObservedObject private var themeController = PanelThemeController.shared

    var body: some View {
        let _ = themeController.revision
        HStack(spacing: 8) {
            Group {
                if let step {
                    Slider(
                        value: $value,
                        in: range,
                        step: step,
                        onEditingChanged: { onEditingChanged?($0) }
                    )
                } else {
                    Slider(
                        value: $value,
                        in: range,
                        onEditingChanged: { onEditingChanged?($0) }
                    )
                }
            }
            .tint(PanelDesign.accent)
            .frame(width: 162)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityValue(accessibilityValue ?? valueText)

            Text(valueText)
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(PanelDesign.textSecondary)
                .frame(width: 44, alignment: .trailing)

            if let onReset {
                Button(action: onReset) {
                    Image(appSymbol: "arrow.counterclockwise", pointSize: 11)
                }
                .buttonStyle(IconOnlyButtonStyle())
                .frame(width: 24, height: 24)
                .opacity(canReset ? 1 : 0)
                .disabled(!canReset)
                .help(resetHelp)
                .accessibilityLabel(resetHelp)
            } else {
                Color.clear
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// 设置页统一的开关样式。
struct SettingsToggle: View {
    @Binding var isOn: Bool

    var body: some View {
        Toggle("", isOn: $isOn)
            .labelsHidden()
            .panelToggleStyle()
            .tint(PanelDesign.accent)
    }
}

/// 设置页统一的下拉菜单宽度与尺寸。
extension View {
    func settingsMenuPicker(width: CGFloat = 140) -> some View {
        labelsHidden()
            .pickerStyle(.menu)
            .frame(width: width)
    }
}

/// 把几个下拉选项并成一个控件：每格显示当前值，点击弹出菜单。
/// 用在需要一行放下多个选择项的紧凑列表里。
struct SettingsMenuChip: View {
    struct Segment: Identifiable {
        var id: String
        /// 辅助功能与菜单标题，例如「动作」。
        var label: String
        var title: String
        var options: [Option]
    }

    struct Option: Identifiable {
        var id: String
        var title: String
        var isSelected: Bool
        var select: () -> Void
    }

    var segments: [Segment]

    /// 直接订阅主题控制器：只靠环境值时，按钮样式等被 SwiftUI 缓存的部分
    /// 切换主题后不会重画，要等悬停之类的内部状态变化才更新。
    @ObservedObject private var themeController = PanelThemeController.shared
    private var themeRevision: UInt { themeController.revision }
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let _ = themeRevision
        HStack(spacing: 0) {
            ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
                if index > 0 {
                    Rectangle()
                        .fill(PanelDesign.divider)
                        .frame(width: 1, height: 14)
                }
                Menu {
                    ForEach(segment.options) { option in
                        Toggle(option.title, isOn: Binding(
                            get: { option.isSelected },
                            set: { if $0 { option.select() } }
                        ))
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(segment.title)
                            .font(PanelDesign.captionFont.weight(.medium))
                            .foregroundStyle(PanelDesign.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 7, weight: .bold))
                            .foregroundStyle(PanelDesign.textMuted)
                    }
                    .padding(.horizontal, 4)
                    .frame(maxWidth: .infinity)
                    .frame(height: 28)
                    .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .accessibilityLabel("\(segment.label)：\(segment.title)")
            }
        }
        .background(
            NativeLiquidGlass.recessedWellFill(
                for: PanelDesign.fieldFill,
                reduceTransparency: reduceTransparency
            )
        )
        .clipShape(PanelChromeShape(role: .control))
        .overlay(
            PanelChromeBorder(
                role: .control,
                color: PanelDesign.borderSubtle,
                calibrationColor: PanelDesign.accentSecondary
            )
        )
    }
}

/// 跟随主题外形的分段选择器，用于两到四个互斥选项。
struct SettingsSegmentedPicker<Value: Hashable>: View {
    struct Option: Identifiable {
        var value: Value
        var title: String
        var systemImage: String? = nil
        var id: String { title }
    }

    @Binding var selection: Value
    var options: [Option]

    @Namespace private var selectionNamespace
    /// 直接订阅主题控制器：只靠环境值时，按钮样式等被 SwiftUI 缓存的部分
    /// 切换主题后不会重画，要等悬停之类的内部状态变化才更新。
    @ObservedObject private var themeController = PanelThemeController.shared
    private var themeRevision: UInt { themeController.revision }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let _ = themeRevision
        let innerCorner = max(0, PanelDesign.radius - 2)
        HStack(spacing: 2) {
            ForEach(options) { option in
                let isSelected = option.value == selection
                Button {
                    withAnimation(reduceMotion ? nil : PanelDesign.selectionAnimation) {
                        selection = option.value
                    }
                } label: {
                    HStack(spacing: 5) {
                        if let systemImage = option.systemImage {
                            Image(appSymbol: systemImage, pointSize: 10)
                        }
                        Text(option.title)
                            .font(PanelDesign.captionFont.weight(.semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? PanelDesign.textPrimary : PanelDesign.textMuted)
                    .padding(.horizontal, 11)
                    .frame(minWidth: 56, minHeight: 24)
                    .fixedSize(horizontal: true, vertical: false)
                    .background {
                        if isSelected {
                            PanelChromeShape(role: .control, corner: innerCorner)
                                .fill(PanelDesign.segmentedThumbFill)
                                .overlay(
                                    PanelChromeBorder(
                                        role: .control,
                                        color: PanelDesign.isDark
                                            ? PanelDesign.accent.opacity(0.36)
                                            : PanelDesign.border,
                                        calibrationColor: PanelDesign.accentSecondary,
                                        corner: innerCorner
                                    )
                                )
                                .shadow(
                                    color: PanelDesign.isBrutal
                                        ? .clear
                                        : (PanelDesign.usesHardShadow
                                            ? PanelDesign.cardShadow(isSelected: false)
                                            : Color.black.opacity(PanelDesign.isDark ? 0.22 : 0.08)),
                                    radius: PanelDesign.usesHardShadow ? 0 : 2.5,
                                    x: 0,
                                    y: PanelDesign.usesHardShadow ? 2 : 1
                                )
                                .matchedGeometryEffect(id: "selection", in: selectionNamespace)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(
            NativeLiquidGlass.recessedWellFill(
                for: PanelDesign.fieldFill,
                reduceTransparency: reduceTransparency
            )
        )
        .clipShape(PanelChromeShape(role: .control))
        .overlay(
            PanelChromeBorder(
                role: .control,
                color: PanelDesign.borderSubtle,
                calibrationColor: PanelDesign.accentSecondary
            )
        )
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .contain)
    }
}

/// 数字输入框与步进按钮共用的外框，跟随主题外形与聚焦状态。
private struct SettingsFieldChrome: ViewModifier {
    var isFocused: Bool
    var isInvalid = false

    @ObservedObject private var themeController = PanelThemeController.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let _ = themeController.revision
        return content
            .frame(height: 30)
            .background(
                NativeLiquidGlass.recessedWellFill(
                    for: PanelDesign.fieldFill,
                    reduceTransparency: reduceTransparency
                )
            )
            .clipShape(PanelChromeShape(role: .control))
            .overlay(
                PanelChromeBorder(
                    role: .control,
                    color: isInvalid
                        ? PanelDesign.danger
                        : (isFocused ? PanelDesign.accent.opacity(0.6) : PanelDesign.borderSubtle),
                    calibrationColor: PanelDesign.accentSecondary
                )
            )
    }
}

/// 输入框内的 −/+ 步进按钮组。
private struct SettingsStepperButtons: View {
    var canDecrement: Bool
    var canIncrement: Bool
    var decrement: () -> Void
    var increment: () -> Void

    @ObservedObject private var themeController = PanelThemeController.shared

    var body: some View {
        let _ = themeController.revision
        HStack(spacing: 0) {
            button(systemName: "minus", enabled: canDecrement, action: decrement)
            Rectangle()
                .fill(PanelDesign.divider)
                .frame(width: 1, height: 14)
            button(systemName: "plus", enabled: canIncrement, action: increment)
        }
        .frame(height: 24)
        .background(PanelDesign.segmentedThumbFill.opacity(PanelDesign.isDark ? 0.72 : 0.88))
        .clipShape(PanelChromeShape(role: .control, corner: max(0, PanelDesign.radius - 3)))
        .overlay(
            PanelChromeShape(role: .control, corner: max(0, PanelDesign.radius - 3))
                .stroke(PanelDesign.borderSubtle, lineWidth: 0.75)
        )
    }

    private func button(systemName: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(appSymbol: systemName, pointSize: 10)
                .foregroundStyle(enabled ? PanelDesign.textSecondary : PanelDesign.textDim)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

/// Compact numeric control: editable field + steppers.
struct SettingsNumericControl: View {
    @Binding var value: Int
    var range: ClosedRange<Int>
    var unit: String
    var step: Int = 1

    @State private var draft: String = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                TextField("", text: $draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(PanelDesign.textPrimary)
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .frame(minWidth: 36, maxWidth: 56)
                    .focused($isFocused)
                    .onSubmit { commitDraft() }
                    .onChange(of: isFocused) { _, focused in
                        if !focused {
                            commitDraft()
                        }
                    }

                Text(unit)
                    .font(PanelDesign.captionFont)
                    .foregroundStyle(PanelDesign.textMuted)
            }

            SettingsStepperButtons(
                canDecrement: value > range.lowerBound,
                canIncrement: value < range.upperBound,
                decrement: {
                    value = max(range.lowerBound, value - step)
                    draft = "\(value)"
                },
                increment: {
                    value = min(range.upperBound, value + step)
                    draft = "\(value)"
                }
            )
        }
        .padding(.leading, 10)
        .padding(.trailing, 3)
        .modifier(SettingsFieldChrome(isFocused: isFocused))
        .onAppear {
            draft = "\(value)"
        }
        .onChange(of: value) { _, newValue in
            if !isFocused {
                draft = "\(newValue)"
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(value) \(unit)")
        .accessibilityValue("\(value)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                value = min(range.upperBound, value + step)
            case .decrement:
                value = max(range.lowerBound, value - step)
            @unknown default:
                break
            }
            draft = "\(value)"
        }
    }

    private func commitDraft() {
        let digits = draft.filter(\.isNumber)
        guard let parsed = Int(digits) else {
            draft = "\(value)"
            return
        }
        let clamped = min(max(parsed, range.lowerBound), range.upperBound)
        value = clamped
        draft = "\(clamped)"
    }
}

/// Numeric editor used for user-controlled resource budgets.  It never silently clamps an
/// out-of-range draft; invalid text remains visible with a field-local error.
struct SettingsBudgetField: View {
    @Binding var text: String
    var range: ClosedRange<Int>
    var unit: String
    var onCommit: (() -> Void)? = nil

    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            HStack(spacing: 7) {
                TextField("", text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(PanelDesign.textPrimary)
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .frame(minWidth: 48, maxWidth: 82)
                    .focused($isFocused)
                    .onSubmit { commit() }
                    .onChange(of: isFocused) { _, focused in
                        if !focused, parsed != nil { commit() }
                    }
                Text(unit)
                    .font(PanelDesign.captionFont)
                    .foregroundStyle(PanelDesign.textMuted)
                SettingsStepperButtons(
                    canDecrement: (parsed ?? range.lowerBound) > range.lowerBound,
                    canIncrement: (parsed ?? range.upperBound) < range.upperBound,
                    decrement: {
                        if let value = parsed, value > range.lowerBound {
                            text = "\(value - 1)"
                            onCommit?()
                        }
                    },
                    increment: {
                        if let value = parsed, value < range.upperBound {
                            text = "\(value + 1)"
                            onCommit?()
                        }
                    }
                )
            }
            .padding(.leading, 10)
            .padding(.trailing, 3)
            .modifier(SettingsFieldChrome(isFocused: isFocused, isInvalid: invalidDraft))
            if invalidDraft {
                Text(L("请输入 \(range.lowerBound)–\(range.upperBound) 的整数", "Enter an integer between \(range.lowerBound) and \(range.upperBound)"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(PanelDesign.danger)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .onAppear {
            if parsed == nil { text = "\(range.lowerBound)" }
        }
    }

    private var parsed: Int? {
        guard let value = try? HistoryBudgetInputParser.parseUnsignedInteger(
            text,
            range: Int64(range.lowerBound)...Int64(range.upperBound)
        ) else { return nil }
        return Int(value)
    }

    private var invalidDraft: Bool {
        parsed == nil
    }

    private func commit() {
        guard let value = parsed else { return }
        text = "\(value)"
        onCommit?()
    }
}
