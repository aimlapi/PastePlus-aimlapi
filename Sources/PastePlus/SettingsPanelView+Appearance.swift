import AppKit
import PastePlusCore
import SwiftUI
import UniformTypeIdentifiers

extension SettingsPanelView {
    var appearanceSettings: some View {
        let palettesCount = appState.settings.themeStyle.availablePalettes.count

        return VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                SettingsGroupHeader(title: L("主题形态", "Theme Style"))
                SettingsThemeStylePicker(
                    selectedStyle: appState.settings.themeStyle,
                    paletteSelectionForStyle: { appState.settings.colorSelection(for: $0) },
                    onSelectStyle: { style in
                        appState.updateSettings { $0.themeStyle = style }
                    }
                )
            }

            if palettesCount > 1 {
                VStack(alignment: .leading, spacing: 8) {
                    SettingsGroupHeader(title: L("配色方案", "Color Scheme"))
                    SettingsThemePaletteInlineGrid(
                        style: appState.settings.themeStyle,
                        selection: appState.settings.themeColorSelection,
                        onSelect: { selection in
                            appState.updateSettings { $0.themeColorSelection = selection }
                        }
                    )
                }
            }

            SettingsGroup(title: L("质感与物理", "Surface & Physics")) {
                if appState.settings.themeStyle == .glass {
                    let supportsNativeGlass = PanelTheme.supportsNativeLiquidGlass
                    SettingsRow(
                        title: L("系统原生液态玻璃", "Native Liquid Glass"),
                        detail: nativeLiquidGlassDetail,
                        isEnabled: supportsNativeGlass,
                        isHighlighted: highlightedTargetID == "native_liquid_glass"
                    ) {
                        SettingsToggle(isOn: nativeLiquidGlassBinding)
                            .disabled(!supportsNativeGlass)
                    }
                    .id("native_liquid_glass")

                    SettingsDivider()
                }

                SettingsRow(
                    title: L("表面不透明度", "Surface Opacity"),
                    help: surfaceOpacityHelpText
                ) {
                    SettingsSliderControl(
                        value: surfaceOpacityBinding,
                        range: surfaceOpacityRange,
                        valueText: "\(Int((displayedSurfaceOpacity * 100).rounded()))%",
                        accessibilityLabel: L("表面不透明度", "Surface Opacity"),
                        accessibilityValue: surfaceOpacityDetail,
                        canReset: appState.settings.isCustomSurfaceOpacity,
                        resetHelp: L("恢复形态默认", "Reset to style default")
                    ) {
                        appState.updateSettings {
                            $0.themeStyleSurfaceOpacity.removeValue(forKey: $0.themeStyle)
                            if $0.themeStyle == .glass {
                                $0.themeStyleSurfaceSolidity.removeValue(forKey: .glass)
                            }
                        }
                    }
                }

                SettingsDivider()

                SettingsRow(
                    title: L("晾衣杆软硬度", "Rail Softness"),
                    help: L(
                        "数值越高横杆越自然垂弯、卡片顺弧微倾，不改变横杆原有材质。",
                        "Adds natural catenary sag and card tilt without changing the rail material."
                    )
                ) {
                    SettingsSliderControl(
                        value: clotheslineSoftnessBinding,
                        range: 0...1,
                        valueText: "\(Int((appState.settings.effectiveClotheslineRailSoftness * 100).rounded()))%",
                        accessibilityLabel: L("晾衣杆软硬度", "Rail Softness"),
                        accessibilityValue: clotheslineSoftnessDetail,
                        canReset: appState.settings.clotheslineRailSoftness != nil,
                        resetHelp: L("恢复形态默认", "Reset to style default")
                    ) {
                        appState.updateSettings { $0.clotheslineRailSoftness = nil }
                    }
                }
            }

            panelBackdropSettingsGroup
                .id("panel_backdrop")
        }
    }

    private var panelBackdropSettingsGroup: some View {
        let backdrop = appState.settings.panelBackdrop
        let isHighlighted = highlightedTargetID == "panel_backdrop"

        return SettingsGroup(
            title: L("面板背景图", "Panel Backdrop"),
            help: L(
                "晾衣架仅在卡片与工具条内透出切片、间隙保持透明；标准卡片栏铺满底板；选图后自动保存本地副本。",
                "Clothesline slices the image inside cards and toolbar with transparent gaps; Cards fills the panel. A local copy is stored automatically."
            )
        ) {
            SettingsRow(
                title: L("自定义背景图", "Custom Backdrop Image"),
                detail: panelBackdropImageDetail,
                isHighlighted: isHighlighted
            ) {
                HStack(spacing: 8) {
                    if backdrop.hasImage {
                        SettingsToggle(isOn: backdropEnabledBinding)

                        Button {
                            chooseBackdropImage()
                        } label: {
                            Text(L("更换…", "Replace…"))
                        }
                        .buttonStyle(CapsuleActionButtonStyle())

                        Button {
                            let cleared = backdropStore.removeImage(currentSettings: appState.settings.panelBackdrop)
                            appState.updateSettings { $0.panelBackdrop = cleared }
                        } label: {
                            Image(appSymbol: "trash", pointSize: 11)
                        }
                        .buttonStyle(IconOnlyButtonStyle())
                        .help(L("清除背景图片", "Remove backdrop image"))
                        .accessibilityLabel(L("清除背景图片", "Remove backdrop image"))
                    } else {
                        Button {
                            chooseBackdropImage()
                        } label: {
                            Label(L("选择图片…", "Choose Image…"), appSymbol: "photo")
                        }
                        .buttonStyle(CapsuleActionButtonStyle())
                    }
                }
            }

            if backdrop.hasImage && backdrop.enabled {
                SettingsDivider()

                SettingsRow(title: L("显影度", "Intensity")) {
                    SettingsSliderControl(
                        value: backdropIntensityBinding,
                        range: PanelBackdropPolicy.intensityRange,
                        valueText: "\(Int((backdrop.imageIntensity * 100).rounded()))%",
                        accessibilityLabel: L("显影度", "Intensity"),
                        canReset: abs(backdrop.imageIntensity - PanelBackdropSettings.default.imageIntensity) >= 0.005,
                        resetHelp: L("恢复默认显影度", "Reset intensity")
                    ) {
                        appState.updateSettings {
                            $0.panelBackdrop.imageIntensity = PanelBackdropSettings.default.imageIntensity
                        }
                    }
                }

                SettingsDivider()

                SettingsRow(title: L("垂直位置", "Vertical Position")) {
                    SettingsSliderControl(
                        value: backdropVerticalPositionBinding,
                        range: PanelBackdropPolicy.verticalPositionRange,
                        valueText: "\(Int((backdrop.verticalPosition * 100).rounded()))%",
                        accessibilityLabel: L("垂直位置", "Vertical Position"),
                        canReset: abs(backdrop.verticalPosition - PanelBackdropSettings.default.verticalPosition) >= 0.005,
                        resetHelp: L("恢复垂直居中", "Reset to center")
                    ) {
                        appState.updateSettings {
                            $0.panelBackdrop.verticalPosition = PanelBackdropSettings.default.verticalPosition
                        }
                    }
                }

                SettingsDivider()

                SettingsRow(title: L("背景模糊", "Blur")) {
                    SettingsSliderControl(
                        value: backdropBlurRadiusBinding,
                        range: PanelBackdropPolicy.blurRadiusRange,
                        valueText: "\(Int(backdrop.blurRadius.rounded())) pt",
                        accessibilityLabel: L("背景模糊", "Blur"),
                        canReset: backdrop.blurRadius >= 0.05,
                        resetHelp: L("关闭模糊", "Reset blur")
                    ) {
                        appState.updateSettings { $0.panelBackdrop.blurRadius = 0 }
                    }
                }
            }

            if let errorMessage = backdropStore.lastErrorMessage {
                SettingsDivider()
                HStack(spacing: 6) {
                    Image(appSymbol: "exclamationmark.triangle.fill", pointSize: 11)
                        .foregroundStyle(PanelDesign.danger)
                    Text(errorMessage)
                        .font(.system(size: 11))
                        .foregroundStyle(PanelDesign.danger)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }

            if reduceTransparency && backdrop.isActive {
                SettingsDivider()
                HStack(spacing: 6) {
                    Image(appSymbol: "eye.slash", pointSize: 11)
                        .foregroundStyle(PanelDesign.warning)
                    Text(L("已开启系统「减弱透明度」，背景图已暂停。", "Paused while Reduce Transparency is on."))
                        .font(.system(size: 11))
                        .foregroundStyle(PanelDesign.warning)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
    }

    private var panelBackdropImageDetail: String {
        guard appState.settings.panelBackdrop.hasImage else {
            return L("未设置", "None")
        }
        let status = appState.settings.panelBackdrop.enabled
            ? L("已启用", "Active")
            : L("已暂停", "Paused")
        if let size = backdropStore.sourcePixelSize, size.width > 0, size.height > 0 {
            return "\(status) · \(Int(size.width)) × \(Int(size.height)) px"
        }
        return status
    }

    private var backdropEnabledBinding: Binding<Bool> {
        Binding(
            get: { appState.settings.panelBackdrop.enabled },
            set: { next in
                if next && !appState.settings.panelBackdrop.hasImage {
                    chooseBackdropImage()
                    return
                }
                guard next != appState.settings.panelBackdrop.enabled else { return }
                appState.updateSettings { $0.panelBackdrop.enabled = next }
            }
        )
    }

    private var backdropIntensityBinding: Binding<Double> {
        Binding(
            get: { appState.settings.panelBackdrop.imageIntensity },
            set: { value in
                let stepped = (PanelBackdropPolicy.clampedIntensity(value) * 20).rounded() / 20
                guard abs(stepped - appState.settings.panelBackdrop.imageIntensity) >= 0.001 else { return }
                appState.updateSettings { $0.panelBackdrop.imageIntensity = stepped }
            }
        )
    }

    private var backdropVerticalPositionBinding: Binding<Double> {
        Binding(
            get: { appState.settings.panelBackdrop.verticalPosition },
            set: { value in
                let stepped = (PanelBackdropPolicy.clampedVerticalPosition(value) * 50).rounded() / 50
                guard abs(stepped - appState.settings.panelBackdrop.verticalPosition) >= 0.001 else { return }
                appState.updateSettings { $0.panelBackdrop.verticalPosition = stepped }
            }
        )
    }

    private var backdropBlurRadiusBinding: Binding<Double> {
        Binding(
            get: { appState.settings.panelBackdrop.blurRadius },
            set: { value in
                let stepped = PanelBackdropPolicy.clampedBlurRadius(value).rounded()
                guard abs(stepped - appState.settings.panelBackdrop.blurRadius) >= 0.05 else { return }
                appState.updateSettings { $0.panelBackdrop.blurRadius = stepped }
            }
        )
    }

    private func chooseBackdropImage() {
        let panel = NSOpenPanel()
        panel.title = L("选择面板背景图片", "Choose Panel Backdrop Image")
        panel.prompt = L("设为背景", "Use as Backdrop")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .jpeg, .webP, .heic, .image]
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                if let updated = backdropStore.importImage(
                    from: url,
                    currentSettings: appState.settings.panelBackdrop
                ) {
                    appState.updateSettings { $0.panelBackdrop = updated }
                }
            }
        }
    }

    private var nativeLiquidGlassDetail: String {
        if PanelTheme.supportsNativeLiquidGlass {
            return L(
                "开启后使用 macOS 26+ 原生 Liquid Glass 折射材质；关闭切回经典自绘流光效果。",
                "Use native macOS 26+ Liquid Glass refraction; turn off for classic custom glow."
            )
        }
        return L(
            "需要 macOS 26 及以上系统支持；当前系统自动使用经典自绘流光效果。",
            "Requires macOS 26 or later; using classic custom glow on this Mac."
        )
    }

    private var nativeLiquidGlassBinding: Binding<Bool> {
        Binding(
            get: { PanelTheme.supportsNativeLiquidGlass && appState.settings.prefersNativeLiquidGlass },
            set: { next in
                guard PanelTheme.supportsNativeLiquidGlass else { return }
                guard next != appState.settings.prefersNativeLiquidGlass else { return }
                appState.updateSettings { $0.prefersNativeLiquidGlass = next }
            }
        )
    }

    private var displayedSurfaceOpacity: Double {
        appState.settings.effectiveSurfaceOpacity(supportsNativeLiquidGlass: PanelTheme.supportsNativeLiquidGlass)
    }

    private var surfaceOpacityRange: ClosedRange<Double> {
        let allowsNativeRange = PanelTheme.supportsNativeLiquidGlass
            && appState.settings.themeStyle == .glass
            && appState.settings.prefersNativeLiquidGlass
        let minOpacity = ThemeSurfaceOpacity.minimumOpacity(
            for: appState.settings.themeStyle,
            allowsNativeLiquidGlass: allowsNativeRange
        )
        return minOpacity...ThemeSurfaceOpacity.maximumOpacity
    }

    private var surfaceOpacityHelpText: String {
        if PanelTheme.supportsNativeLiquidGlass
            && appState.settings.themeStyle == .glass
            && appState.settings.prefersNativeLiquidGlass
        {
            return L(
                "控制原生液态玻璃的着色浓度与通透度：0% 为纯净极清液态玻璃，100% 转为实色，各形态独立记忆。",
                "Controls native Liquid Glass tint density: 0% is pure clear glass, 100% is solid; saved per style."
            )
        }
        return L(
            "非晾衣架面板在半透明时自动呈现原生系统毛玻璃，各形态独立记忆。",
            "Non-clothesline panels enable native frosted glass when translucent; saved per style."
        )
    }

    private var surfaceOpacityBinding: Binding<Double> {
        Binding(
            get: { displayedSurfaceOpacity },
            set: { value in
                let allowsNativeRange = PanelTheme.supportsNativeLiquidGlass
                    && appState.settings.themeStyle == .glass
                    && appState.settings.prefersNativeLiquidGlass
                let clamped = ThemeSurfaceOpacity.clampedOpacity(
                    value,
                    for: appState.settings.themeStyle,
                    allowsNativeLiquidGlass: allowsNativeRange
                )
                let stepped = (clamped * 50).rounded() / 50
                guard abs(stepped - displayedSurfaceOpacity) >= 0.001 else { return }
                appState.updateSettings { $0.surfaceOpacity = stepped }
            }
        )
    }

    private var surfaceOpacityDetail: String {
        let pct = "\(Int((displayedSurfaceOpacity * 100).rounded()))%"
        return appState.settings.isCustomSurfaceOpacity
            ? pct
            : L("形态默认（\(pct)）", "Style Default (\(pct))")
    }

    private var clotheslineSoftnessBinding: Binding<Double> {
        Binding(
            get: { appState.settings.effectiveClotheslineRailSoftness },
            set: { value in
                let stepped = (ClotheslineRailSoftness.clamped(value) * 20).rounded() / 20
                guard abs(stepped - appState.settings.effectiveClotheslineRailSoftness) >= 0.001 else { return }
                appState.updateSettings { $0.clotheslineRailSoftness = stepped }
            }
        )
    }

    private var clotheslineSoftnessDetail: String {
        let value = appState.settings.effectiveClotheslineRailSoftness
        let pct = "\(Int((value * 100).rounded()))%"
        return appState.settings.clotheslineRailSoftness == nil
            ? L("形态默认（\(pct)）", "Style Default (\(pct))")
            : pct
    }
}
