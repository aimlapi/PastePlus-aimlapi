import PastePlusCore
import SwiftUI

/// 新功能角标：紧凑克制的主题强调色胶囊。
struct SettingsNewBadge: View {
    @ObservedObject private var themeController = PanelThemeController.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let _ = themeController.revision
        Text("NEW")
            .font(.system(size: 9, weight: .bold))
            .tracking(0.3)
            .foregroundStyle(PanelDesign.accent)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(PanelDesign.accent.opacity(0.14))
            .clipShape(PanelChromeShape(role: .capsule))
            .overlay(
                PanelChromeBorder(
                    role: .capsule,
                    color: PanelDesign.accent.opacity(0.35),
                    calibrationColor: PanelDesign.accentSecondary
                )
            )
    }
}

/// Beta 试验板块角标：与 NEW 胶囊保持同一设计语言，供侧栏菜单、页面标题和浮窗标题复用。
struct SettingsBetaBadge: View {
    var compact: Bool = false

    @ObservedObject private var themeController = PanelThemeController.shared

    var body: some View {
        let _ = themeController.revision
        Text("BETA")
            .font(.system(size: compact ? 8.5 : 9.5, weight: .bold))
            .tracking(0.35)
            .foregroundStyle(PanelDesign.accent)
            .padding(.horizontal, compact ? 4.5 : 6)
            .padding(.vertical, compact ? 1.2 : 2)
            .background(PanelDesign.accent.opacity(0.14))
            .clipShape(PanelChromeShape(role: .capsule))
            .overlay(
                PanelChromeBorder(
                    role: .capsule,
                    color: PanelDesign.accent.opacity(0.32),
                    calibrationColor: PanelDesign.accentSecondary
                )
            )
    }
}

/// 统一的渐进式折叠容器：默认收起以保持首屏清爽；支持新功能角标与已自定义计数。
struct SettingsAdvancedSection<Content: View>: View {
    @Binding var isExpanded: Bool
    var title: String = L("高级设置", "Advanced")
    var subtitle: String? = nil
    var hasUnseenBadge: Bool = false
    var customizedCount: Int = 0
    @ViewBuilder var content: () -> Content

    @ObservedObject private var themeController = PanelThemeController.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var isHovering = false

    var body: some View {
        let _ = themeController.revision
        VStack(alignment: .leading, spacing: 14) {
            Button {
                withAnimation(reduceMotion ? nil : PanelDesign.quickAnimation) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(PanelDesign.textSecondary)
                        .frame(width: 14, height: 14)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(PanelDesign.labelFont)
                            .foregroundStyle(PanelDesign.textPrimary)
                        if let subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(PanelDesign.captionFont)
                                .foregroundStyle(PanelDesign.textMuted)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }

                    Spacer(minLength: 8)

                    trailingPill
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    NativeLiquidGlass.innerSurfaceFill(
                        for: isHovering ? PanelDesign.bgHover : PanelDesign.settingsGroup,
                        reduceTransparency: reduceTransparency
                    )
                )
                .clipShape(PanelChromeShape(role: .card))
                .overlay(
                    PanelChromeBorder(
                        role: .card,
                        color: isExpanded ? PanelDesign.accent.opacity(0.4) : PanelDesign.hairline,
                        calibrationColor: PanelDesign.accent
                    )
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isHovering = $0 }
            .accessibilityLabel(title)
            .accessibilityValue(isExpanded ? L("已展开", "Expanded") : L("已收起", "Collapsed"))

            if isExpanded {
                VStack(alignment: .leading, spacing: 18) {
                    content()
                }
                .transition(.opacity)
            }
        }
    }

    @ViewBuilder
    private var trailingPill: some View {
        if hasUnseenBadge {
            Text(L("含新功能 · NEW", "New Features · NEW"))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(PanelDesign.accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(PanelDesign.accent.opacity(0.14))
                .clipShape(PanelChromeShape(role: .capsule))
                .overlay(
                    PanelChromeBorder(
                        role: .capsule,
                        color: PanelDesign.accent.opacity(0.32),
                        calibrationColor: PanelDesign.accentSecondary
                    )
                )
        } else if customizedCount > 0 {
            Text(L("已自定义 \(customizedCount) 项", "\(customizedCount) customized"))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(PanelDesign.textSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(PanelDesign.bgHighlight)
                .clipShape(PanelChromeShape(role: .capsule))
                .overlay(
                    PanelChromeBorder(
                        role: .capsule,
                        color: PanelDesign.borderSubtle,
                        calibrationColor: PanelDesign.accent
                    )
                )
        }
    }
}

/// 组内紧凑行内提示与跳转入口。
struct SettingsInlineHintRow: View {
    var message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(message)
                .font(PanelDesign.captionFont)
                .foregroundStyle(PanelDesign.textMuted)
                .lineSpacing(1.5)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 8)

            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(PanelDesign.captionFont.weight(.semibold))
                        .foregroundStyle(PanelDesign.accent)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    if hovering { NSCursor.pointingHand.push() } else { NSCursor.pop() }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }
}

/// 首次安装展示的新手快速上手卡片。
struct SettingsQuickStartCard: View {
    let historyShortcut: String
    let screenshotShortcut: String
    let accessibilityGranted: Bool
    let screenCaptureGranted: Bool
    let onOpenAccessibility: () -> Void
    let onOpenScreenCapture: () -> Void
    let onDismiss: () -> Void

    @ObservedObject private var themeController = PanelThemeController.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let _ = themeController.revision
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                AppIcon(
                    systemName: "sparkles",
                    size: .sm,
                    style: .badge(PanelDesign.accent)
                )
                Text(L("快速上手 PastePlus", "Quick Start"))
                    .font(PanelDesign.sectionTitleFont)
                    .foregroundStyle(PanelDesign.textPrimary)
                Spacer(minLength: 8)
                Button(L("知道了", "Got it"), action: onDismiss)
                    .buttonStyle(CapsuleActionButtonStyle(isProminent: true))
            }

            HStack(spacing: 10) {
                shortcutChip(
                    key: historyShortcut,
                    label: L("剪贴板历史", "Clipboard History")
                )
                shortcutChip(
                    key: screenshotShortcut,
                    label: L("区域截图", "Region Screenshot")
                )
            }

            SettingsDivider()
                .padding(.horizontal, -14)

            HStack(spacing: 12) {
                permissionPill(
                    title: L("辅助功能", "Accessibility"),
                    granted: accessibilityGranted,
                    action: onOpenAccessibility
                )
                permissionPill(
                    title: L("屏幕录制", "Screen Recording"),
                    granted: screenCaptureGranted,
                    action: onOpenScreenCapture
                )
                Spacer(minLength: 0)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            NativeLiquidGlass.innerSurfaceFill(
                for: PanelDesign.settingsGroup,
                reduceTransparency: reduceTransparency
            )
        )
        .clipShape(PanelChromeShape(role: .card))
        .overlay(
            PanelChromeBorder(
                role: .card,
                color: PanelDesign.accent.opacity(0.32),
                calibrationColor: PanelDesign.accentSecondary
            )
        )
    }

    private dynamic func shortcutChip(key: String, label: String) -> ViewPart<some View> { ViewPart {
        HStack(spacing: 7) {
            Text(key)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(PanelDesign.accent)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(PanelDesign.selectedFill)
                .clipShape(PanelChromeShape(role: .control, corner: 5))
            Text(label)
                .font(PanelDesign.captionFont.weight(.medium))
                .foregroundStyle(PanelDesign.textSecondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            NativeLiquidGlass.recessedWellFill(
                for: PanelDesign.fieldFill,
                reduceTransparency: reduceTransparency
            )
        )
        .clipShape(PanelChromeShape(role: .control))
        .overlay(
            PanelChromeShape(role: .control)
                .stroke(PanelDesign.borderSubtle, lineWidth: 0.75)
        )
    } }

    private dynamic func permissionPill(title: String, granted: Bool, action: @escaping () -> Void) -> ViewPart<some View> { ViewPart {
        HStack(spacing: 6) {
            Image(
                appSymbol: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                pointSize: 11
            )
            .foregroundStyle(granted ? PanelDesign.success : PanelDesign.warning)

            Text(title)
                .font(PanelDesign.captionFont.weight(.medium))
                .foregroundStyle(PanelDesign.textPrimary)

            if granted {
                Text(L("已开启", "Enabled"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(PanelDesign.success)
            } else {
                Button(L("去开启", "Enable"), action: action)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(PanelDesign.accent)
                    .buttonStyle(.plain)
            }
        }
    } }
}

/// 老版本升级后展示的单行版本更新微横幅。
struct SettingsUpdateMicroBanner: View {
    let version: String
    let onOpenChangelog: () -> Void
    let onDismiss: () -> Void

    @ObservedObject private var themeController = PanelThemeController.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let _ = themeController.revision
        HStack(alignment: .center, spacing: 10) {
            AppIcon(
                systemName: "sparkles",
                size: .xs,
                style: .badge(PanelDesign.accent)
            )
            Text(bannerText)
            .font(PanelDesign.captionFont.weight(.medium))
            .foregroundStyle(PanelDesign.textPrimary)
            .lineLimit(1)
            .truncationMode(.tail)

            Spacer(minLength: 6)

            Button(L("查看更新说明 ↗", "Release Notes ↗"), action: onOpenChangelog)
                .font(PanelDesign.captionFont.weight(.semibold))
                .foregroundStyle(PanelDesign.accent)
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)

            Button(action: onDismiss) {
                Image(appSymbol: "xmark", pointSize: 10)
                    .foregroundStyle(PanelDesign.textMuted)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("关闭更新提示", "Dismiss update banner"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PanelDesign.selectedFill.opacity(0.65))
        .clipShape(PanelChromeShape(role: .card))
        .overlay(
            PanelChromeBorder(
                role: .card,
                color: PanelDesign.accent.opacity(0.30),
                calibrationColor: PanelDesign.accentSecondary
            )
        )
    }

    private var bannerText: String {
        switch version {
        case "0.21.2":
            return L(
                "已更新至 v\(version)：焕新精简设置界面、高级选项折叠与新功能引导",
                "Updated to v\(version): streamlined Settings layout, collapsible Advanced options & guidance"
            )
        default:
            return L(
                "已更新至 v\(version)",
                "Updated to v\(version)"
            )
        }
    }
}
