import AppKit
import PastePlusCore
import SwiftUI

/// Controls the ordered sequential paste queue and its non-activating floating pill HUD.
@MainActor
final class PasteQueueController: ObservableObject {
    static let shared = PasteQueueController()

    @Published private(set) var state = PasteQueueState()
    @Published private(set) var statusMessage: String?

    private weak var appState: AppState?
    private weak var externalApplicationTracker: ExternalApplicationTracker?
    private var panel: NSPanel?
    private var statusClearTask: Task<Void, Never>?

    private init() {}

    func configure(appState: AppState, externalApplicationTracker: ExternalApplicationTracker) {
        self.appState = appState
        self.externalApplicationTracker = externalApplicationTracker
    }

    func startQueue(records: [ClipboardRecord], order: PasteQueueOrder) {
        guard !records.isEmpty else { return }
        state.enqueue(records, order: order)
        statusMessage = nil
        showPill()
    }

    func toggleOrder() {
        guard state.isActive else { return }
        state.toggleOrder()
    }

    func skipCurrent() {
        guard state.isActive else { return }
        state.skip()
        if !state.isActive {
            close()
        }
    }

    func close() {
        statusClearTask?.cancel()
        statusClearTask = nil
        statusMessage = nil
        state.clear()
        panel?.orderOut(nil)
    }

    func pasteNext() {
        guard let record = state.currentRecord else {
            close()
            return
        }
        let targetApp = externalApplicationTracker?.currentExternalApplication()
        PasteController.paste(
            record: record,
            targetApplication: targetApp,
            source: "paste-queue"
        ) { [weak self] result in
            guard let self else { return }
            switch result {
            case .pasted, .copiedNoTarget:
                if case .pasted = result {
                    self.appState?.markRecordUsed(record)
                    SoundFeedbackManager.shared.play(.clipboardPaste)
                } else {
                    // 没有目标应用时内容已在剪贴板，用户可以手动粘贴，再继续下一条。
                    self.showTransientStatus(L("已复制，请手动粘贴", "Copied; paste manually"))
                }
                self.state.advance()
                if !self.state.isActive {
                    self.close()
                }
            case .copiedNeedsPermission:
                // 没有辅助功能权限时一条都贴不出去；停在当前这条，开好权限后从这里继续。
                self.showTransientStatus(L("需要开启辅助功能权限才能自动粘贴", "Turn on Accessibility permission to auto-paste"))
            case .writeFailed:
                self.showTransientStatus(L("该记录已失效，已跳过", "Item unavailable; skipped"))
                self.state.skip()
                if !self.state.isActive {
                    self.close()
                }
            case .activationFailed:
                self.showTransientStatus(L("未能切换到目标应用", "Could not focus target app"))
            }
        }
    }

    private func showTransientStatus(_ message: String) {
        statusClearTask?.cancel()
        statusMessage = message
        statusClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            self?.statusMessage = nil
        }
    }

    private func showPill() {
        let panel = ensurePanel()
        positionPill(panel)
        panel.orderFrontRegardless()
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let hosting = NSHostingView(rootView: PasteQueuePillView(controller: self))
        let created = NonActivatingQueuePanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 68),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        created.isOpaque = false
        created.backgroundColor = .clear
        created.hasShadow = true
        created.level = .floating
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        created.isMovableByWindowBackground = true
        created.hidesOnDeactivate = false
        created.contentView = hosting
        self.panel = created
        return created
    }

    private func positionPill(_ panel: NSPanel) {
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) ?? NSScreen.main
        guard let visibleFrame = screen?.visibleFrame else { return }
        let size = panel.frame.size
        let x = visibleFrame.midX - size.width / 2
        let y = visibleFrame.minY + 26
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}

private final class NonActivatingQueuePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private struct PasteQueuePillView: View {
    @ObservedObject var controller: PasteQueueController
    @ObservedObject private var theme = PanelThemeController.shared

    var body: some View {
        let _ = theme.revision
        let state = controller.state
        let current = state.currentRecord

        HStack(spacing: 10) {
            Button {
                controller.toggleOrder()
            } label: {
                Text(state.order.shortLabel)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(PanelDesign.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(PanelDesign.accent.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
            .help(L("切换正序 / 倒序", "Toggle FIFO / LIFO"))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("\(state.currentPositionOneBased) / \(state.totalCount)")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(PanelDesign.textSecondary)
                    if let message = controller.statusMessage {
                        Text(message)
                            .font(.system(size: 11))
                            .foregroundStyle(PanelDesign.warning)
                            .lineLimit(1)
                    }
                }
                Text(previewLabel(for: current))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(PanelDesign.textPrimary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                controller.pasteNext()
            } label: {
                Label(L("粘贴下一条", "Paste Next"), appSymbol: "doc.on.clipboard")
            }
            .buttonStyle(CapsuleActionButtonStyle(isProminent: true))

            PanelToolbarIconButton(
                systemName: "forward.end",
                helpText: L("跳过当前条", "Skip Current")
            ) {
                controller.skipCurrent()
            }

            PanelToolbarIconButton(
                systemName: "xmark",
                helpText: L("结束顺序粘贴", "Close Paste Queue")
            ) {
                controller.close()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: 396)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(PanelDesign.bgElevated.opacity(0.96))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(PanelDesign.hairline, lineWidth: 1)
        )
        .appColorScheme()
    }

    private func previewLabel(for record: ClipboardRecord?) -> String {
        guard let record else { return L("队列已完成", "Queue finished") }
        let trimmed = record.preview.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        switch record.kind {
        case .image: return L("图片", "Image")
        case .file: return L("文件", "Files")
        case .link: return record.urlString ?? L("链接", "Link")
        case .text: return L("文本", "Text")
        }
    }
}
