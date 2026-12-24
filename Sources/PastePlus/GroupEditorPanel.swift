import PastePlusCore
import SwiftUI

/// 新建 / 编辑收藏夹的浮层：晾衣架把它浮在横杆上方，标准卡片栏放在右侧抽屉里。
struct GroupEditorPanel: View {
    @ObservedObject var model: HistoryPanelViewModel

    private var isNew: Bool { model.inspectorMode == .newGroup }

    var body: some View {
        GroupEditorForm(
            isNew: isNew,
            recordCount: isNew ? model.groupDraftRecordIDs.count : 0,
            name: $model.groupDraftName,
            colorIndex: $model.groupDraftColorIndex,
            collects: $model.groupDraftCollects,
            onConfirm: model.confirmGroupDraft,
            onCancel: { model.inspectorMode = nil }
        )
    }
}

/// 收藏夹表单：名称、颜色、是否收集之后复制的内容。三种历史面板形态共用。
struct GroupEditorForm: View {
    var isNew: Bool
    var recordCount: Int
    @Binding var name: String
    @Binding var colorIndex: Int
    @Binding var collects: Bool
    var onConfirm: () -> Void
    var onCancel: () -> Void

    @ObservedObject private var theme = PanelThemeController.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @FocusState private var isNameFocused: Bool

    private var canConfirm: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let _ = theme.revision
        VStack(alignment: .leading, spacing: PanelDesign.spacingS) {
            HStack(spacing: PanelDesign.spacingS) {
                Label(isNew ? L("新建收藏夹", "New Collection") : L("编辑收藏夹", "Edit Collection"), appSymbol: "folder")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(PanelDesign.textPrimary)
                    .lineLimit(1)
                if recordCount > 0 {
                    Text(L("放入 \(recordCount) 条", "Add \(recordCount) items"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(PanelDesign.textMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Button(action: confirm) {
                    Label(isNew ? L("新建", "Create") : L("保存", "Save"), appSymbol: "checkmark")
                }
                .buttonStyle(CapsuleActionButtonStyle(isProminent: true))
                .disabled(!canConfirm)
                PanelToolbarIconButton(systemName: "xmark", helpText: L("关闭", "Close"), action: onCancel)
            }

            TextField(L("收藏夹名称", "Collection Name"), text: $name)
                .textFieldStyle(.roundedBorder)
                .controlSize(.regular)
                .focused($isNameFocused)
                .onSubmit(confirm)

            HStack(spacing: 8) {
                ForEach(0..<ClipboardGroupPalette.count, id: \.self) { index in
                    colorSwatch(index)
                }
                Spacer(minLength: 0)
            }

            Toggle(isOn: $collects) {
                Text(L("收集之后复制的内容", "Collect future copies"))
                    .font(.system(size: 12))
                    .foregroundStyle(PanelDesign.textPrimary)
            }
            .toggleStyle(.checkbox)
            .help(L("打开后，接下来复制的内容会自动加入这个收藏夹，直到停止收集或退出 PastePlus", "When enabled, newly copied items are automatically added to this collection until you stop collecting or quit PastePlus."))
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(
            PanelTheme.usesNativeLiquidGlass && !reduceTransparency
                ? Color.clear
                : PanelDesign.inspectorFill
        )
        .onAppear {
            // 下一轮再请求焦点，等输入框挂进窗口。
            Task { @MainActor in isNameFocused = true }
        }
    }

    private func confirm() {
        guard canConfirm else { return }
        onConfirm()
    }

    private dynamic func colorSwatch(_ index: Int) -> ViewPart<some View> { ViewPart {
        let isSelected = ClipboardGroupPalette.normalized(colorIndex) == index
        return Button {
            colorIndex = index
        } label: {
            Circle()
                .fill(ClipboardGroupColors.color(index))
                .frame(width: 18, height: 18)
                .overlay(
                    Circle()
                        .stroke(PanelDesign.textPrimary.opacity(isSelected ? 0.9 : 0), lineWidth: 2)
                        .padding(-3)
                )
        }
        .buttonStyle(.plain)
        .help(L("\(ClipboardGroupColors.names[index])色", ClipboardGroupColors.names[index]))
        .accessibilityLabel(L("\(ClipboardGroupColors.names[index])色", ClipboardGroupColors.names[index]))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    } }
}

/// 收集模式提示条：显示正在收集的收藏夹，点停止结束收集。
struct GroupCollectingChip: View {
    var group: ClipboardGroup
    var onStop: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(ClipboardGroupColors.color(group.colorIndex))
                .frame(width: 8, height: 8)
            Text(L("正在收集：\(group.name)", "To: \(group.name)"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(PanelDesign.textPrimary)
                .lineLimit(1)
                .help(L("正在收集到「\(group.name)」", "Collecting into \"\(group.name)\""))
            Button(action: onStop) {
                Image(appSymbol: "stop.circle.fill", pointSize: 12)
                    .foregroundStyle(PanelDesign.textMuted)
            }
            .buttonStyle(.plain)
            .help(L("停止收集", "Stop Collecting"))
            .accessibilityLabel(L("停止收集", "Stop Collecting"))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(
            Capsule().fill(ClipboardGroupColors.color(group.colorIndex).opacity(0.16))
        )
        .overlay(Capsule().stroke(ClipboardGroupColors.color(group.colorIndex).opacity(0.45), lineWidth: 1))
    }
}
