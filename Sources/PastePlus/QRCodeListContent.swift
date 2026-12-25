import AppKit
import PastePlusCore
import SwiftUI
import UniformTypeIdentifiers

/// Shared QR grid used by the todo drawer tab and the menu-bar dropdown tab.
struct QRCodeListContent: View {
    @ObservedObject var appState: AppState

    @ObservedObject private var theme = PanelThemeController.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var feedback: QRCodeListFeedback?
    @State private var feedbackDismissTask: Task<Void, Never>?

    var body: some View {
        let _ = theme.revision
        ScrollView {
            LazyVGrid(columns: columns, spacing: CGFloat(QRCodeGridPresentation.columnSpacing)) {
                if appState.qrCodes.isEmpty {
                    emptyState
                        .gridCellColumns(2)
                } else {
                    ForEach(Array(appState.qrCodes.prefix(50))) { qrCode in
                        QRCodeCard(
                            qrCode: qrCode,
                            copy: { copyQRCode(qrCode) },
                            export: { exportQRCode(qrCode) },
                            reveal: { revealQRCode(qrCode) },
                            delete: { deleteQRCode(qrCode) }
                        )
                    }
                }
            }
            .padding(16)
        }
        .background(Color.clear)
        .overlay(alignment: .bottom) {
            if let feedback {
                PanelFeedbackBanner(
                    message: feedback.message,
                    systemImage: feedback.systemImage,
                    tint: feedback.tint,
                    actionTitle: feedback == .qrDeleted ? L("撤销", "Undo") : nil,
                    action: feedback == .qrDeleted ? {
                        if appState.undoLastQRCodeDeletion() {
                            self.feedback = nil
                        } else {
                            showFeedback(.persistenceFailed)
                        }
                    } : nil,
                    dismiss: { self.feedback = nil }
                )
                .padding(.bottom, 14)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : PanelDesign.panelAnimation, value: feedback)
    }

    private var columns: [GridItem] {
        [
            GridItem(
                .adaptive(
                    minimum: CGFloat(QRCodeGridPresentation.cardMinimumWidth),
                    maximum: CGFloat(QRCodeGridPresentation.cardMaximumWidth)
                ),
                spacing: CGFloat(QRCodeGridPresentation.columnSpacing),
                alignment: .top
            )
        ]
    }

    private var emptyState: some View {
        PanelEmptyState(
            systemName: "qrcode",
            title: L("还没有二维码", "No QR codes yet"),
            detail: L("从复制历史的转换区域生成后会显示在这里。", "QR codes generated from clipboard history will appear here."),
            minHeight: 220
        )
    }

    private func deleteQRCode(_ qrCode: QRCodeRecord) {
        guard appState.deleteQRCode(qrCode) else {
            showFeedback(.persistenceFailed)
            return
        }
        showFeedback(.qrDeleted)
    }

    private func copyQRCode(_ qrCode: QRCodeRecord) {
        let path = qrCode.imagePath
        Task { @MainActor in
            let data = await Task.detached(priority: .userInitiated) {
                try? Data(contentsOf: URL(fileURLWithPath: path))
            }.value
            guard let data else {
                showFeedback(.fileMissing)
                return
            }
            if ClipboardCoordinator.shared.writePNG(data, policy: .share) {
                showFeedback(.qrCopied)
            } else {
                showFeedback(.persistenceFailed)
            }
        }
    }

    private func exportQRCode(_ qrCode: QRCodeRecord) {
        let path = qrCode.imagePath
        guard FileManager.default.fileExists(atPath: path) else {
            showFeedback(.fileMissing)
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "PastePlus-QRCode-\(qrCode.id.uuidString.prefix(8)).png"
        panel.directoryURL = ClipboardRecordExport.resolvedDirectory(
            configuredPath: appState.settings.exportDirectoryPath
        )
        guard panel.runModal() == .OK, let destination = panel.url else {
            return
        }
        Task { @MainActor in
            do {
                try await Task.detached(priority: .userInitiated) {
                    let data = try Data(contentsOf: URL(fileURLWithPath: path))
                    try data.write(to: destination, options: .atomic)
                }.value
                showFeedback(.qrExported)
            } catch {
                showFeedback(.exportFailed)
            }
        }
    }

    private func revealQRCode(_ qrCode: QRCodeRecord) {
        guard FileManager.default.fileExists(atPath: qrCode.imagePath) else {
            showFeedback(.fileMissing)
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: qrCode.imagePath)])
    }

    private func showFeedback(_ value: QRCodeListFeedback) {
        feedback = value
        feedbackDismissTask?.cancel()
        let delay: Duration = .seconds(value == .qrDeleted ? 5 : 4)
        feedbackDismissTask = Task { @MainActor in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            if feedback == value {
                feedback = nil
            }
        }
    }
}

struct QRCodeCard: View {
    var qrCode: QRCodeRecord
    var copy: () -> Void
    var export: () -> Void
    var reveal: () -> Void
    var delete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            QRCodeImage(path: qrCode.imagePath)
                .frame(
                    maxWidth: .infinity,
                    minHeight: CGFloat(QRCodeGridPresentation.imageLength),
                    maxHeight: CGFloat(QRCodeGridPresentation.imageLength)
                )

            VStack(alignment: .leading, spacing: 3) {
                Text(qrCode.content)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(PanelDesign.textPrimary)
                    .lineLimit(2)
                    .textSelection(.enabled)

                Text(qrCode.createdAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: AppLocalization.locale)))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(PanelDesign.textMuted)
            }

            HStack(spacing: 4) {
                Button(action: copy) {
                    Image(appSymbol: "doc.on.doc")
                }
                .buttonStyle(IconOnlyButtonStyle())
                .help(L("复制二维码图片", "Copy QR Image"))
                .accessibilityLabel(L("复制二维码图片", "Copy QR Image"))

                Button(action: export) {
                    Image(appSymbol: "square.and.arrow.down")
                }
                .buttonStyle(IconOnlyButtonStyle())
                .help(L("另存为 PNG", "Save as PNG"))
                .accessibilityLabel(L("另存为 PNG", "Save as PNG"))

                Button(action: reveal) {
                    Image(appSymbol: "folder")
                }
                .buttonStyle(IconOnlyButtonStyle())
                .help(L("在 Finder 中显示", "Reveal in Finder"))
                .accessibilityLabel(L("在 Finder 中显示", "Reveal in Finder"))

                Spacer()

                Button(action: delete) {
                    Image(appSymbol: "trash")
                        .foregroundStyle(PanelDesign.danger)
                }
                .buttonStyle(IconOnlyButtonStyle())
                .help(L("删除二维码", "Delete QR Code"))
                .accessibilityLabel(L("删除二维码", "Delete QR Code"))
            }
        }
        .frame(maxWidth: CGFloat(QRCodeGridPresentation.cardMaximumWidth), alignment: .top)
        .padding(12)
        .pasteCardSurface()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("二维码，\(qrCode.content)", "QR code, \(qrCode.content)"))
    }
}

struct QRCodeImage: View {
    var path: String

    var body: some View {
        AsyncImagePreview(path: path, maxPixelSize: 512) { image, didLoadPreview in
            if let image {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .padding(12)
                    .background(Color.white)
            } else if didLoadPreview {
                VStack(spacing: 8) {
                    Image(appSymbol: "exclamationmark.triangle", pointSize: 24)
                    Text(L("图片文件不存在", "Image file missing"))
                        .font(.system(size: 12, weight: .semibold))
                    Text(L("请删除后从复制记录重新生成。", "Delete it and regenerate from clipboard history."))
                        .font(.system(size: 10))
                }
                .foregroundStyle(PanelDesign.textMuted)
                .multilineTextAlignment(.center)
            } else {
                ProgressView(L("图片加载中", "Loading image"))
                    .font(PanelDesign.captionFont)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .clipShape(PanelChromeShape(role: .card))
        .overlay(
            PanelChromeBorder(
                role: .card,
                color: PanelDesign.hairline,
                calibrationColor: PanelDesign.accent
            )
        )
    }
}

private enum QRCodeListFeedback: Equatable {
    case qrDeleted
    case qrCopied
    case qrExported
    case exportFailed
    case fileMissing
    case persistenceFailed

    var message: String {
        switch self {
        case .qrDeleted: L("二维码已删除", "QR code deleted")
        case .qrCopied: L("二维码图片已复制", "QR image copied")
        case .qrExported: L("二维码已导出", "QR code exported")
        case .exportFailed: L("导出失败，请检查目标位置", "Export failed; check destination")
        case .fileMissing: L("二维码图片文件不存在", "QR image file is missing")
        case .persistenceFailed: L("数据库保存失败，操作已回滚", "Failed to save database; changes reverted")
        }
    }

    var systemImage: String {
        switch self {
        case .qrCopied, .qrExported: "checkmark.circle.fill"
        case .qrDeleted: "trash.fill"
        case .exportFailed, .fileMissing, .persistenceFailed: "exclamationmark.triangle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .exportFailed, .fileMissing, .qrDeleted, .persistenceFailed: PanelDesign.danger
        case .qrCopied, .qrExported: PanelDesign.success
        }
    }
}
