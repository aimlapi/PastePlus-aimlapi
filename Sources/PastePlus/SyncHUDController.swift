import AppKit
import PastePlusCore
import PastePlusSync
import SwiftUI

/// 屏幕右上角的小卡片：等用户决定的大文件、比较慢的传输和提示。不抢焦点，也不出声。
@MainActor
final class SyncHUDController: ObservableObject {
    enum Action: Equatable {
        case openSettings
        case reveal([URL])
    }

    struct Message: Identifiable, Equatable {
        let id = UUID()
        let title: String
        var detail: String?
        let symbol: String
        var action: Action?
    }

    @Published private(set) var offers: [SyncOffer] = []
    @Published private(set) var transfers: [SyncTransferStatus] = []
    @Published private(set) var messages: [Message] = []

    var onAccept: (SyncTimestamp) -> Void = { _ in }
    var onDismiss: (SyncTimestamp) -> Void = { _ in }
    var onCancel: (SyncTimestamp) -> Void = { _ in }
    var onOpenSettings: () -> Void = {}

    /// 全部进行中的传输。一秒内能传完的不显示，所以和 `transfers` 分开。
    private var running: [SyncTimestamp: SyncTransferStatus] = [:]
    private var received: [SyncTimestamp: (isOnClipboard: Bool, files: [URL])] = [:]
    private var panel: NSPanel?
    #if PASTEPLUS_DEBUG_TOOLS
    var debugPanel: NSPanel? { panel }
    #endif

    // MARK: - 大内容

    func add(_ offer: SyncOffer) {
        offers.append(offer)
        refresh()
    }

    func removeOffer(_ id: SyncTimestamp) {
        offers.removeAll { $0.id == id }
        refresh()
    }

    func accept(_ offer: SyncOffer) {
        removeOffer(offer.id)
        onAccept(offer.id)
    }

    func dismiss(_ offer: SyncOffer) {
        removeOffer(offer.id)
        onDismiss(offer.id)
    }

    // MARK: - 传输

    func update(_ transfer: SyncTransferStatus) {
        let id = transfer.id
        switch transfer.phase {
        case .running, .waiting:
            let isNew = running.updateValue(transfer, forKey: id) == nil
            if let index = transfers.firstIndex(where: { $0.id == id }) {
                transfers[index] = transfer
            } else if transfer.isRequested {
                transfers.append(transfer)
                refresh()
            } else if isNew {
                Task {
                    try? await Task.sleep(for: .seconds(1))
                    guard let current = running[id], !transfers.contains(where: { $0.id == id }) else { return }
                    transfers.append(current)
                    refresh()
                }
            }
        case .finished:
            let wasVisible = finish(id)
            let arrival = received.removeValue(forKey: id)
            guard wasVisible else { return }
            show(
                arrival?.isOnClipboard == false ? L("已收到，在历史里可以找到", "Saved to History") : L("已收到，可以粘贴了", "Ready to paste"),
                detail: transfer.summary.line, symbol: "checkmark.circle",
                action: arrival.flatMap { $0.files.isEmpty ? nil : .reveal($0.files) }
            )
        case .cancelled:
            finish(id)
        case let .failed(error):
            finish(id)
            show(L("没有收完", "Couldn't finish receiving"), detail: "\(transfer.line)\n\(Self.explain(error))", symbol: "exclamationmark.triangle")
        }
    }

    /// 内容已经交给应用。随后引擎会报告传输完成。
    func didReceive(_ clip: SyncIncomingClip, isOnClipboard: Bool) {
        guard running[clip.id] != nil else { return }
        received[clip.id] = (isOnClipboard, clip.content.files)
    }

    @discardableResult
    private func finish(_ id: SyncTimestamp) -> Bool {
        running[id] = nil
        let wasVisible = transfers.contains { $0.id == id }
        transfers.removeAll { $0.id == id }
        refresh()
        return wasVisible
    }

    private static func explain(_ error: SyncError) -> String {
        switch error {
        case .diskFull: L("磁盘空间不够。", "Not enough disk space.")
        case .sourceUnavailable: L("那边已经没有这份内容了，请在那边重新复制一次。", "The other computer no longer has it. Copy it again there.")
        case .malformed, .authenticationFailed, .tooLarge: L("内容校验不通过，已丢弃。", "The content failed verification and was discarded.")
        default: L("连接中断。", "The connection was lost.")
        }
    }

    // MARK: - 提示

    func show(_ title: String, detail: String? = nil, symbol: String, action: Action? = nil) {
        let message = Message(title: title, detail: detail, symbol: symbol, action: action)
        messages.removeAll { $0.title == title }
        messages = messages.suffix(2) + [message]
        refresh()
        Task {
            try? await Task.sleep(for: .seconds(detail == nil ? 5 : 9))
            dismiss(message)
        }
    }

    func dismiss(_ message: Message) {
        messages.removeAll { $0.id == message.id }
        refresh()
    }

    func perform(_ action: Action, for message: Message) {
        dismiss(message)
        switch action {
        case .openSettings: onOpenSettings()
        case let .reveal(files): NSWorkspace.shared.activateFileViewerSelecting(files)
        }
    }

    // MARK: - 窗口

    private func refresh() {
        guard !offers.isEmpty || !transfers.isEmpty || !messages.isEmpty else {
            panel?.orderOut(nil)
            return
        }
        let panel = panel ?? makePanel()
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private func makePanel() -> NSPanel {
        let created = SyncHUDPanel(
            contentRect: NSRect(x: 0, y: 0, width: SyncHUDView.width, height: 80),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        created.isOpaque = false
        created.backgroundColor = .clear
        created.hasShadow = false
        created.level = .statusBar
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        created.hidesOnDeactivate = false
        created.contentView = NSHostingView(rootView: SyncHUDView(hud: self))
        panel = created
        return created
    }

    /// 内容变高变矮时，保持右上角不动。
    fileprivate func fit(_ size: CGSize) {
        guard let panel, size.height > 0 else { return }
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        panel.setFrame(
            NSRect(x: area.maxX - size.width, y: area.maxY - size.height, width: size.width, height: size.height), display: true
        )
    }
}

private final class SyncHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private struct SyncHUDView: View {
    static let width: CGFloat = 372

    @ObservedObject var hud: SyncHUDController
    @ObservedObject private var theme = PanelThemeController.shared

    var body: some View {
        let _ = theme.revision
        VStack(spacing: 8) {
            ForEach(hud.offers) { offer in
                card(offer.summary.symbol, L("来自“\(offer.deviceName)”", "From “\(offer.deviceName)”"), detail: offer.summary.line) {
                    Button(L("接收", "Receive")) { hud.accept(offer) }
                        .buttonStyle(SyncHUDPrimaryButtonStyle())
                    closeButton(L("忽略", "Ignore")) { hud.dismiss(offer) }
                }
            }
            ForEach(hud.transfers) { transfer in
                VStack(alignment: .leading, spacing: 2) {
                    card(transfer.summary.symbol, title(transfer), detail: progress(transfer), isBare: true) {
                        closeButton(L("取消", "Cancel")) { hud.onCancel(transfer.id) }
                    }
                    ProgressView(value: Double(transfer.completed), total: Double(max(transfer.summary.size, transfer.completed, 1)))
                        .progressViewStyle(SyncHUDProgressStyle())
                        .padding(.horizontal, 12)
                        .padding(.bottom, 12)
                }
                .modifier(SyncHUDCardSurface())
            }
            ForEach(hud.messages) { message in
                card(message.symbol, message.title, detail: message.detail) {
                    if let action = message.action {
                        Button(action == .openSettings ? L("查看", "View") : L("查看文件", "Show File")) {
                            hud.perform(action, for: message)
                        }
                        .buttonStyle(CapsuleActionButtonStyle())
                    }
                    closeButton(L("关闭", "Close")) { hud.dismiss(message) }
                }
            }
        }
        .padding(12)
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGSize.self, of: \.size) { hud.fit($0) }
        .appColorScheme()
    }

    private func title(_ transfer: SyncTransferStatus) -> String {
        transfer.phase == .waiting
            ? L("“\(transfer.deviceName)”不在线，连上后继续", "“\(transfer.deviceName)” is offline. Will resume when it's back.")
            : L("正在接收“\(transfer.deviceName)”的内容", "Receiving from “\(transfer.deviceName)”")
    }

    private func progress(_ transfer: SyncTransferStatus) -> String {
        "\(transfer.summary.label) · \(SyncClipSummary.format(transfer.completed)) / \(SyncClipSummary.format(transfer.summary.size))"
    }

    private func closeButton(_ label: String, action: @escaping () -> Void) -> some View {
        PanelToolbarIconButton(systemName: "xmark", helpText: label, action: action)
    }

    @ViewBuilder
    private func card(
        _ symbol: String, _ title: String, detail: String?, isBare: Bool = false, @ViewBuilder actions: () -> some View
    ) -> some View {
        let content = HStack(spacing: 10) {
            AppIcon(systemName: symbol, size: .md, style: .plain, foregroundColor: PanelDesign.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(PanelDesign.textPrimary)
                if let detail {
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(PanelDesign.textMuted)
                        .lineLimit(4)
                        .truncationMode(.middle)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            actions()
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 10)
        if isBare { content } else { content.modifier(SyncHUDCardSurface()) }
    }
}

/// 这个窗口从不成为焦点，玻璃材质的主按钮在里面会变成灰色，看起来像不能点，所以自己画底色。
private struct SyncHUDPrimaryButtonStyle: ButtonStyle {
    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        if PanelTheme.usesNativeLiquidGlass {
            configuration.label
                .font(PanelDesign.labelFont)
                .foregroundStyle(PanelDesign.accentForeground)
                .padding(.horizontal, 12)
                .frame(minHeight: 32)
                .background(PanelChromeShape(role: .control).fill(PanelDesign.accent))
                .opacity(configuration.isPressed ? 0.82 : 1)
        } else {
            CapsuleActionButtonStyle(isProminent: true).makeBody(configuration: configuration)
        }
    }
}

private struct SyncHUDProgressStyle: ProgressViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        Capsule()
            .fill(PanelDesign.textMuted.opacity(0.2))
            .frame(height: 4)
            .overlay {
                GeometryReader { proxy in
                    Capsule()
                        .fill(PanelDesign.accent)
                        .frame(width: max(4, proxy.size.width * (configuration.fractionCompleted ?? 0)))
                }
            }
    }
}

private struct SyncHUDCardSurface: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        content
            .background(shape.fill(PanelDesign.bgElevated.opacity(0.97)).shadow(color: .black.opacity(0.18), radius: 8, y: 3))
            .overlay(shape.stroke(PanelDesign.hairline, lineWidth: 1))
    }
}

extension SyncClipSummary {
    var symbol: String {
        switch kind {
        case .text: "text.alignleft"
        case .image: "photo"
        case .files: "doc"
        }
    }

    /// 例如「报告.pdf 等 3 个」。
    var label: String {
        switch kind {
        case .text: return L("一段文字", "Text")
        case .image: return L("一张图片", "Image")
        case let .files(names, count):
            var first = names.first ?? L("文件", "File")
            if first.count > 36 { first = first.prefix(22) + "…" + first.suffix(12) }
            return count > 1 ? L("“\(first)”等 \(count) 个", "“\(first)” and \(count - 1) more") : first
        }
    }

    var line: String { "\(label) · \(Self.format(size))" }

    static func format(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        // 数字和单位不拆到两行。
        return formatter.string(fromByteCount: bytes).replacingOccurrences(of: " ", with: "\u{00A0}")
    }
}

private extension SyncTransferStatus {
    var line: String { "\(deviceName) · \(summary.line)" }
}
