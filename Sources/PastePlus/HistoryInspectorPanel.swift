import PastePlusCore
import SwiftUI

/// 历史记录的转换面板：把当前记录转为待办或二维码。
///
/// 标准卡片栏把它放在右侧抽屉里，晾衣架形态把它作为悬浮层浮在绳子上方。
/// 两种形态共用同一份表单，不重复实现。
struct HistoryInspectorPanel: View {
    @ObservedObject var model: HistoryPanelViewModel
    @ObservedObject private var theme = PanelThemeController.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let _ = theme.revision
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: PanelDesign.spacingS) {
                HStack(spacing: PanelDesign.spacingS) {
                    Picker(L("转换类型", "Convert Type"), selection: inspectorBinding) {
                        Label(L("待办", "Todo"), appSymbol: "checklist").tag(HistoryInspectorMode.todo)
                        Label(L("二维码", "QR"), appSymbol: "qrcode").tag(HistoryInspectorMode.qrCode)
                        if let ocrText = model.selectedRecord?.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !ocrText.isEmpty {
                            Label(L("图中文字", "Image OCR"), appSymbol: "text.viewfinder").tag(HistoryInspectorMode.imageOCR)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                    .frame(minWidth: 132, maxWidth: 220)

                    if model.inspectorMode == .todo {
                        Text(L("优先级", "Priority"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(PanelDesign.mutedInk)
                            .lineLimit(1)

                        Picker(L("优先级", "Priority"), selection: $model.priority) {
                            ForEach(TodoPriority.allCases) { priority in
                                Text(priority.panelTitle).tag(priority)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .controlSize(.small)
                        .frame(width: 86)
                    }

                    Spacer(minLength: 0)

                    if model.inspectorMode == .todo {
                        Button {
                            model.createTodoFromSelection()
                        } label: {
                            Label(L("创建待办", "Create"), appSymbol: "checkmark")
                        }
                        .buttonStyle(CapsuleActionButtonStyle(isProminent: true))
                        .disabled(!model.canCreateTodo)
                    } else if model.inspectorMode == .imageOCR {
                        Button {
                            if let record = model.selectedRecord {
                                model.copyImageOCRText(record)
                            }
                        } label: {
                            Label(L("复制文字", "Copy Text"), appSymbol: "doc.on.doc")
                        }
                        .buttonStyle(CapsuleActionButtonStyle(isProminent: true))
                        .disabled((model.selectedRecord?.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) ?? true)
                    } else {
                        Button {
                            model.generateQRCodeFromSelection()
                        } label: {
                            Label(L("生成二维码", "Generate"), appSymbol: "qrcode")
                        }
                        .buttonStyle(CapsuleActionButtonStyle(isProminent: true))
                        .disabled(!model.canGenerateQRCode)
                    }

                    PanelToolbarIconButton(systemName: "xmark", helpText: L("关闭转换区域", "Close Inspector")) {
                        model.inspectorMode = nil
                    }
                }

                if model.inspectorMode == .todo {
                    todoForm
                } else if model.inspectorMode == .imageOCR {
                    imageOCRForm
                } else {
                    qrCodeForm
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(
            PanelTheme.usesNativeLiquidGlass && !reduceTransparency
                ? Color.clear
                : PanelDesign.inspectorFill
        )
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private dynamic var todoForm: ViewPart<some View> { ViewPart {
        HStack(alignment: .top, spacing: PanelDesign.spacingM) {
            VStack(alignment: .leading, spacing: PanelDesign.spacingXS) {
                Text(L("标题", "Title"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(PanelDesign.mutedInk)
                TextEditor(text: $model.todoTitle)
                    .font(.system(size: 12))
                    .scrollContentBackground(.hidden)
                    .frame(height: 50)
                    .padding(5)
                    .background(PanelDesign.fieldFill)
                    .clipShape(RoundedRectangle(cornerRadius: PanelDesign.cardRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: PanelDesign.cardRadius, style: .continuous)
                            .stroke(PanelDesign.hairline, lineWidth: 1)
                    )
            }

            VStack(alignment: .leading, spacing: PanelDesign.spacingS) {
                VStack(alignment: .leading, spacing: PanelDesign.spacingXS) {
                    Text(L("分类", "Category"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(PanelDesign.mutedInk)
                    TextField(L("分类路径", "Category"), text: $model.categoryPath)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                }

                HStack(spacing: PanelDesign.spacingXS) {
                    Toggle(L("截止日期", "Due Date"), isOn: model.hasDueDate)
                        .toggleStyle(.checkbox)
                        .controlSize(.small)

                    if model.dueDate != nil {
                        DatePicker(
                            L("截止日期", "Due Date"),
                            selection: model.dueDateBinding,
                            displayedComponents: .date
                        )
                        .labelsHidden()
                        .datePickerStyle(.compact)
                        .controlSize(.small)
                    }
                }
            }
            .frame(width: 184, alignment: .leading)
        }
        .padding(10)
        .pasteCardSurface()
    } }

    private dynamic var qrCodeForm: ViewPart<some View> { ViewPart {
        VStack(alignment: .leading, spacing: PanelDesign.spacingXS) {
            Text(L("二维码内容", "QR Content"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(PanelDesign.mutedInk)
            TextField(
                model.selectedQRCodeDefaultContent == nil ? L("当前记录不支持二维码", "This item cannot be converted to a QR code") : L("二维码内容", "QR Content"),
                text: $model.qrContent
            )
            .font(.system(size: 12))
            .textFieldStyle(.roundedBorder)
            .controlSize(.small)
            .frame(height: HistoryPanelLayout.qrInputHeight)
            .disabled(model.selectedQRCodeDefaultContent == nil)

            if let qrErrorMessage = model.qrErrorMessage {
                Label(qrErrorMessage, appSymbol: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(PanelDesign.danger)
            }
        }
        .padding(10)
        .pasteCardSurface()
    } }

    private dynamic var imageOCRForm: ViewPart<some View> { ViewPart {
        let recognized = model.selectedRecord?.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return VStack(alignment: .leading, spacing: PanelDesign.spacingXS) {
            Text(L("离线识别出的图片文字", "Offline Recognized Image Text"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(PanelDesign.mutedInk)
            ScrollView(.vertical, showsIndicators: true) {
                Text(recognized.isEmpty ? L("未检测到可识别文字", "No recognizable text found") : recognized)
                    .font(.system(size: 12))
                    .foregroundStyle(recognized.isEmpty ? PanelDesign.textMuted : PanelDesign.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(6)
            }
            .frame(height: 88)
            .background(PanelDesign.fieldFill)
            .clipShape(RoundedRectangle(cornerRadius: PanelDesign.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: PanelDesign.cardRadius, style: .continuous)
                    .stroke(PanelDesign.hairline, lineWidth: 1)
            )
        }
        .padding(10)
        .pasteCardSurface()
    } }

    private var inspectorBinding: Binding<HistoryInspectorMode> {
        Binding(
            get: { model.inspectorMode ?? .todo },
            set: { model.openInspector($0) }
        )
    }
}
