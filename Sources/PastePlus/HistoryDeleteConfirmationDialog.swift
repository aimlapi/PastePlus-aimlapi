import AppKit
import PastePlusCore
import SwiftUI

/// 删除确认框在面板内的按键结果。
enum HistoryDeleteKeyResult {
    case handled
    case cancel
    case confirm(HistoryDeletion)
}

extension HistoryDeleteConfirmation {
    /// 确认框打开期间接管面板按键：左右键或 Tab 切换按钮，回车执行焦点按钮，Esc 取消。
    /// 返回 nil 表示不处理（例如 ⌘ 组合键），其余按键一律吞掉，避免落到搜索框或列表。
    mutating func handleKey(_ event: NSEvent) -> HistoryDeleteKeyResult? {
        let modifiers = event.modifierFlags
            .intersection(.deviceIndependentFlagsMask)
            .intersection([.command, .option, .control])
        guard modifiers.isEmpty else { return nil }
        switch event.keyCode {
        case 123:
            moveFocus(toConfirm: false)
        case 124:
            moveFocus(toConfirm: true)
        case 48:
            toggleFocus()
        case 53:
            return .cancel
        case 36, 76:
            guard focusedChoice == .confirm, canConfirm else { return .cancel }
            return .confirm(deletion)
        default:
            break
        }
        return .handled
    }
}

/// 面板内的删除二次确认框，三种历史面板共用。
///
/// 排版沿用系统提醒框：左侧图标，标题、说明和勾选项共用一条文字列；
/// 底部分隔线下左侧是键盘提示，右侧是等宽的取消与删除按钮。
struct HistoryDeleteConfirmationDialog: View {
    @Binding var state: HistoryDeleteConfirmation
    /// 统计当前范围将删除的条数。
    var countMatching: (HistoryDeletion) async -> Int?
    var onCancel: () -> Void
    var onConfirm: (HistoryDeletion) -> Void

    @ObservedObject private var theme = PanelThemeController.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private let iconSize: CGFloat = 30
    private let columnSpacing: CGFloat = 12
    private let buttonWidth: CGFloat = 68

    var body: some View {
        let _ = theme.revision
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: columnSpacing) {
                ZStack {
                    Circle().fill(PanelDesign.danger.opacity(0.14))
                    Image(appSymbol: "trash", pointSize: 13)
                        .foregroundStyle(PanelDesign.danger)
                }
                .frame(width: iconSize, height: iconSize)

                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(PanelDesign.textPrimary)
                        .lineLimit(1)
                        .frame(minHeight: 16)

                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(PanelDesign.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 3)

                    if showsOptions {
                        VStack(alignment: .leading, spacing: 6) {
                            if state.showsDeleteAllOption {
                                DeleteOptionCheckbox(title: L("删除全部历史记录", "Delete all history"), isOn: state.deleteAll) {
                                    state.setDeleteAll(!state.deleteAll)
                                }
                            }
                            if !state.includeFavoritesLocked {
                                DeleteOptionCheckbox(title: L("同时删除收藏和收藏夹", "Also delete favorites & collections"), isOn: state.includeFavorites) {
                                    state.setIncludeFavorites(!state.includeFavorites)
                                }
                            }
                        }
                        .padding(.top, 12)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 14)

            Rectangle()
                .fill(PanelDesign.hairline)
                .frame(height: 1)

            HStack(spacing: 8) {
                Text(L("← → 切换　↩ 执行", "← → Switch  ↩ OK"))
                    .font(.system(size: 10))
                    .foregroundStyle(PanelDesign.textDim)
                    .lineLimit(1)
                Spacer(minLength: 8)
                choiceButton(L("取消", "Cancel"), choice: .cancel, isDestructive: false, action: onCancel)
                choiceButton(L("删除", "Delete"), choice: .confirm, isDestructive: true) {
                    if state.canConfirm { onConfirm(state.deletion) }
                }
                .disabled(!state.canConfirm)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(width: 292)
        .background {
            let dialogShape = RoundedRectangle(cornerRadius: PanelDesign.radius + 4, style: .continuous)
            NativeLiquidGlassBackground(shape: dialogShape, layer: .card) {
                dialogShape.fill(PanelDesign.bgElevated)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: PanelDesign.radius + 4, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: PanelDesign.radius + 4, style: .continuous)
                .stroke(
                    PanelTheme.usesNativeLiquidGlass && !reduceTransparency
                        ? PanelDesign.hairline.opacity(0.32)
                        : PanelDesign.hairline,
                    lineWidth: 1
                )
        )
        .shadow(color: PanelDesign.trayShadow, radius: 18, x: 0, y: 8)
        .animation(reduceMotion ? nil : PanelDesign.quickAnimation, value: state)
        .task(id: state.deletion) {
            let deletion = state.deletion
            let count = await countMatching(deletion)
            guard !Task.isCancelled else { return }
            state.setMatchingCount(count, for: deletion)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private var showsOptions: Bool {
        state.showsDeleteAllOption || !state.includeFavoritesLocked
    }

    private var title: String {
        if state.deletesAllHistory { return L("删除全部历史记录？", "Delete All History?") }
        switch state.scope {
        case .favorites: return L("删除全部收藏？", "Delete All Favorites?")
        case .all, .kind: return L("删除全部\(state.scopeTitle)记录？", "Delete All \(state.scopeTitle) Items?")
        }
    }

    private var detail: String {
        guard let count = state.matchingCount else { return L("正在统计记录数量…", "Counting matching items…") }
        if count == 0 { return L("没有可删除的记录。", "No items to delete.") }
        return L("将删除 \(count) 条记录，删除后无法恢复。", "This will permanently delete \(count) items.")
    }

    private dynamic func choiceButton(
        _ title: String,
        choice: HistoryDeleteConfirmation.Choice,
        isDestructive: Bool,
        action: @escaping () -> Void
    ) -> ViewPart<some View> { ViewPart {
        let isFocused = state.focusedChoice == choice
        let shape = RoundedRectangle(cornerRadius: PanelDesign.radius, style: .continuous)
        return Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(isDestructive ? Color.white : PanelDesign.textPrimary)
                .frame(width: buttonWidth, height: 26)
                .background(shape.fill(isDestructive ? PanelDesign.danger : PanelDesign.fieldFill))
                .overlay(shape.stroke(isDestructive ? Color.clear : PanelDesign.hairline, lineWidth: 1))
                .overlay(
                    RoundedRectangle(cornerRadius: PanelDesign.radius + 3, style: .continuous)
                        .stroke(PanelDesign.accent, lineWidth: 2)
                        .padding(-3)
                        .opacity(isFocused ? 1 : 0)
                )
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isFocused ? .isSelected : [])
    } }
}

/// 与面板主题一致的勾选项：方框与文字垂直居中，整行可点。
private struct DeleteOptionCheckbox: View {
    var title: String
    var isOn: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(isOn ? PanelDesign.accent : Color.clear)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .stroke(isOn ? PanelDesign.accent : PanelDesign.textMuted.opacity(0.7), lineWidth: 1.2)
                    if isOn {
                        Image(systemName: "checkmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(Color.white)
                    }
                }
                .frame(width: 14, height: 14)

                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(PanelDesign.textPrimary)
                    .lineLimit(1)
            }
            .frame(height: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? L("已勾选", "Checked") : L("未勾选", "Unchecked"))
    }
}

/// 卡片栏和紧凑面板使用的半透明遮罩，挡住下层点击，把确认框放在中间。
struct HistoryDeleteConfirmationScrim<Dialog: View>: View {
    @ViewBuilder var dialog: Dialog

    var body: some View {
        ZStack {
            Color.black.opacity(0.28)
                .contentShape(Rectangle())
                .onTapGesture {}
            dialog
        }
        .transition(.opacity)
    }
}
