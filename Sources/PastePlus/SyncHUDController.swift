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
        /// 指定发来内容的设备。
        var sender: String?
    }

    @Published private(set) var offers: [SyncOffer] = []
    @Published private(set) var transfers: [SyncTransferStatus] = []
    @Published private(set) var messages: [Message] = []
    /// 用快捷键发出去的内容。面板没有打开，进度和结果都在这里说。
    @Published private(set) var outgoing: [OutgoingDelivery] = []

    var onAccept: (SyncTimestamp) -> Void = { _ in }
    var onDismiss: (SyncTimestamp) -> Void = { _ in }
    var onCancel: (SyncTimestamp) -> Void = { _ in }
    var onCancelDelivery: (OutgoingDelivery) -> Void = { _ in }
    var onOpenSettings: () -> Void = {}

    /// 全部进行中的传输。一秒内能传完的不显示，用户收起来的也不再显示，所以和 `transfers` 分开。
    private var running: [SyncTimestamp: SyncTransferStatus] = [:]
    /// 显示过的传输。就算后来收起来了，结果也要说一声。
    private var shown: Set<SyncTimestamp> = []
    private var received: [SyncTimestamp: (isOnClipboard: Bool, files: [URL])] = [:]
    /// 同一台设备接连指定发来几份时合在一起说。
    private var announced: (device: String, count: Int, at: TimeInterval)?
    private var panel: NSPanel?
    private var size = CGSize.zero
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
            } else if isNew {
                Task {
                    if !transfer.isRequested { try? await Task.sleep(for: .seconds(1)) }
                    guard let current = running[id] else { return }
                    shown.insert(id)
                    transfers.append(current)
                    refresh()
                }
            }
        case .finished:
            let wasShown = finish(id)
            let arrival = received.removeValue(forKey: id)
            // 指定发来的内容，到的时候已经说过了。
            guard wasShown, !transfer.isDirect else { return }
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

    /// 收起一张卡片，内容继续在后台传。
    func hide(_ id: SyncTimestamp) {
        transfers.removeAll { $0.id == id }
        refresh()
    }

    /// 内容已经交给应用。随后引擎会报告传输完成。
    func didReceive(_ clip: SyncIncomingClip, isOnClipboard: Bool) {
        guard running[clip.id] != nil else { return }
        received[clip.id] = (isOnClipboard, clip.content.files)
    }

    /// 有人在另一台设备上指定发到这里来的。人可能不在那台设备旁边，所以再小也说一声是谁发来的。
    func announce(_ clip: SyncIncomingClip, isOnClipboard: Bool) {
        let device = clip.origin.deviceID
        let now = SyncClock.now
        let count = announced.map { $0.device == device && now - $0.at < 6 ? $0.count + 1 : 1 } ?? 1
        announced = (device, count, now)
        let name = SyncDeviceDirectory.shared.name(of: .init(id: device, name: clip.origin.deviceName))
        messages.removeAll { $0.sender == device }
        show(
            count > 1 ? L("“\(name)”发来 \(count) 条内容", "\(count) items from “\(name)”") : L("“\(name)”发来\(clip.label)", "\(clip.label) from “\(name)”"),
            detail: isOnClipboard
                ? (count > 1 ? L("最后一条可以直接粘贴，其余的在历史里", "The last one is ready to paste. The rest are in History.") : L("可以粘贴了", "Ready to paste"))
                : L("已放进历史，你刚复制的内容没有动", "Saved to History. What you just copied is untouched."),
            symbol: clip.symbol, action: clip.content.files.isEmpty ? nil : .reveal(clip.content.files), sender: device
        )
    }

    // MARK: - 发出去的内容

    func follow(_ delivery: OutgoingDelivery) {
        delivery.isInHUD = true
        outgoing.append(delivery)
        refresh()
    }

    /// - Parameter isPanelVisible: 历史面板还开着的话，送到了由卡片上的勾来说，这里只说没送到的。
    func didFinish(_ delivery: OutgoingDelivery, isPanelVisible: Bool) {
        if delivery.isInHUD {
            let isFailed = if case .failed = delivery.phase { true } else { false }
            Task {
                try? await Task.sleep(for: .seconds(delivery.phase == .cancelled ? 0 : isFailed ? 6 : 2.4))
                outgoing.removeAll { $0 === delivery }
                refresh()
            }
            return
        }
        let name = SyncDeviceDirectory.shared.name(ofDevice: delivery.deviceID)
        switch delivery.phase {
        case let .failed(reason):
            show(L("没有送到“\(name)”", "Not delivered to “\(name)”"), detail: delivery.count > 1 ? reason : "\(delivery.label)\n\(reason)", symbol: "exclamationmark.triangle")
        case .delivered where !isPanelVisible:
            show(L("已送到“\(name)”", "Delivered to “\(name)”"), detail: delivery.label, symbol: "checkmark.circle")
        default: break
        }
    }

    /// - Returns: 有没有显示过。
    @discardableResult
    private func finish(_ id: SyncTimestamp) -> Bool {
        running[id] = nil
        hide(id)
        return shown.remove(id) != nil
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

    func show(_ title: String, detail: String? = nil, symbol: String, action: Action? = nil, sender: String? = nil) {
        let message = Message(title: title, detail: detail, symbol: symbol, action: action, sender: sender)
        messages.removeAll { $0.title == title }
        messages = messages.suffix(2) + [message]
        refresh()
        let duration = detail == nil ? 5.0 : 9
        Task {
            // 没有人在用这台电脑时一直留着，等人回来能看到。
            repeat { try? await Task.sleep(for: .seconds(duration)) } while ClipboardCoordinator.secondsSinceInput() > duration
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
        guard !offers.isEmpty || !transfers.isEmpty || !messages.isEmpty || !outgoing.isEmpty else {
            panel?.orderOut(nil)
            return
        }
        let panel = panel ?? makePanel()
        guard !panel.isVisible else { return }
        if let content = panel.contentView { fit(content.fittingSize) }
        panel.orderFrontRegardless()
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
        // 接上或断开显示器、远程桌面改了分辨率以后，也要回到右上角。
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }
        return created
    }

    fileprivate func fit(_ size: CGSize) {
        self.size = size
        place()
    }

    /// 放在鼠标所在屏幕的右上角。已经显示着的留在原来的屏幕上，内容变高变矮时右上角不动。
    private func place() {
        guard let panel, size.height > 0 else { return }
        let pointed = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
        guard let area = ((panel.isVisible ? panel.screen : nil) ?? pointed ?? NSScreen.main)?.visibleFrame else { return }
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
    /// 最多同时显示几份正在传的内容，再多只写个数。
    private static let maximumTransfers = 3

    @ObservedObject var hud: SyncHUDController
    @ObservedObject private var theme = PanelThemeController.shared

    var body: some View {
        let _ = theme.revision
        VStack(spacing: 8) {
            ForEach(hud.offers) { offer in
                SyncHUDCard(offer.summary.symbol, L("来自“\(offer.origin.deviceName)”", "From “\(offer.origin.deviceName)”"), detail: offer.summary.line) {
                    Button(L("接收", "Receive")) { hud.accept(offer) }
                        .buttonStyle(SyncHUDPrimaryButtonStyle())
                    closeButton(L("忽略", "Ignore")) { hud.dismiss(offer) }
                }
            }
            let shown = hud.transfers.suffix(Self.maximumTransfers)
            ForEach(shown) { transfer in
                VStack(alignment: .leading, spacing: 2) {
                    SyncHUDCard(transfer.summary.symbol, title(transfer), detail: progress(transfer), isBare: true) {
                        Button(L("取消", "Cancel")) { hud.onCancel(transfer.id) }
                            .buttonStyle(CapsuleActionButtonStyle())
                        closeButton(L("收起，继续在后台接收", "Hide and keep receiving")) { hud.hide(transfer.id) }
                    }
                    ProgressView(value: transfer.fraction)
                        .progressViewStyle(SyncProgressBarStyle())
                        .padding(.horizontal, 12)
                        .padding(.bottom, 12)
                }
                .modifier(SyncHUDCardSurface())
            }
            if hud.transfers.count > shown.count {
                Text(L("另外还有 \(hud.transfers.count - shown.count) 份在接收", "Receiving \(hud.transfers.count - shown.count) more"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(PanelDesign.textMuted)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .modifier(SyncHUDCardSurface())
            }
            ForEach(hud.outgoing) { delivery in
                SyncHUDOutgoingCard(delivery: delivery) { hud.onCancelDelivery(delivery) }
            }
            ForEach(hud.messages) { message in
                SyncHUDCard(message.symbol, message.title, detail: message.detail) {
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
            ? L("“\(transfer.origin.deviceName)”不在线", "“\(transfer.origin.deviceName)” is offline")
            : L("正在接收 · \(transfer.origin.deviceName)", "Receiving · \(transfer.origin.deviceName)")
    }

    private func progress(_ transfer: SyncTransferStatus) -> String {
        var text = "\(transfer.summary.label)\n\(transfer.amount)"
        guard let outlook = transfer.outlook else { return text }
        if transfer.phase == .running, let speed = transfer.bytesPerSecond { text += " · \(SyncClipSummary.format(speed))/s" }
        return "\(text)\n\(outlook)"
    }

    private func closeButton(_ label: String, action: @escaping () -> Void) -> some View {
        PanelToolbarIconButton(systemName: "xmark", helpText: label, action: action)
    }
}

/// 一张小卡片：图标、标题、说明和右边的按钮。
private struct SyncHUDCard<Actions: View>: View {
    let symbol: String
    let title: String
    let detail: String?
    var tint = PanelDesign.accent
    var isBare = false
    let actions: Actions

    init(
        _ symbol: String, _ title: String, detail: String?, tint: Color = PanelDesign.accent, isBare: Bool = false,
        @ViewBuilder actions: () -> Actions
    ) {
        (self.symbol, self.title, self.detail, self.tint, self.isBare, self.actions) = (symbol, title, detail, tint, isBare, actions())
    }

    var body: some View {
        if isBare { content } else { content.modifier(SyncHUDCardSurface()) }
    }

    private var content: some View {
        HStack(spacing: 10) {
            AppIcon(systemName: symbol, size: .md, style: .plain, foregroundColor: tint)
                .contentTransition(.symbolEffect(.replace))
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
            actions
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 10)
    }
}

/// 正在发给另一台设备的内容。送到以后原地变成勾，不另弹一张。
private struct SyncHUDOutgoingCard: View {
    @ObservedObject var delivery: OutgoingDelivery
    let onCancel: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            SyncHUDCard(symbol, title, detail: detail, tint: tint, isBare: true) {
                if !delivery.phase.isFinished {
                    Button(L("取消", "Cancel"), action: onCancel).buttonStyle(CapsuleActionButtonStyle())
                }
            }
            if !delivery.phase.isFinished {
                ProgressView(value: delivery.fraction)
                    .progressViewStyle(SyncProgressBarStyle(tint: tint))
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
            }
        }
        .modifier(SyncHUDCardSurface())
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: delivery.phase)
    }

    private var name: String { SyncDeviceDirectory.shared.name(ofDevice: delivery.deviceID) }

    private var title: String {
        switch delivery.phase {
        case .sending: L("正在发送到“\(name)”", "Sending to “\(name)”")
        case .waiting: L("“\(name)”不在线", "“\(name)” is offline")
        case .delivered: L("已送到“\(name)”", "Delivered to “\(name)”")
        case .cancelled: L("已取消发送", "Sending cancelled")
        case .failed: L("没有送到“\(name)”", "Not delivered to “\(name)”")
        }
    }

    private var detail: String {
        switch delivery.phase {
        case let .failed(reason): delivery.count > 1 ? reason : "\(delivery.label)\n\(reason)"
        case .waiting: "\(delivery.label)\n\(L("对方上线后继续", "Resumes when it's back online"))"
        default: [delivery.label, delivery.percent].compactMap(\.self).joined(separator: " · ")
        }
    }

    private var symbol: String {
        switch delivery.phase {
        case .sending, .waiting: "paperplane"
        case .delivered: "checkmark.circle"
        case .cancelled: "xmark.circle"
        case .failed: "exclamationmark.triangle"
        }
    }

    private var tint: Color {
        switch delivery.phase {
        case .sending, .waiting: SyncDeviceDirectory.shared.color(ofDevice: delivery.deviceID)
        case .delivered: PanelDesign.success
        case .cancelled: PanelDesign.textMuted
        case .failed: PanelDesign.danger
        }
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

private struct SyncHUDCardSurface: ViewModifier {
    @ObservedObject private var theme = PanelThemeController.shared

    func body(content: Content) -> some View {
        let _ = theme.revision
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
        case .text: L("一段文字", "Text")
        case .image: L("一张图片", "Image")
        case let .files(names, count): Self.label(names: names, count: count)
        }
    }

    static func label(names: [String], count: Int) -> String {
        var first = names.first ?? L("文件", "File")
        if first.count > 36 { first = first.prefix(22) + "…" + first.suffix(12) }
        return count > 1 ? L("“\(first)”等 \(count) 个", "“\(first)” and \(count - 1) more") : first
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

private extension SyncIncomingClip {
    var symbol: String {
        switch content.kind {
        case .text: "text.alignleft"
        case .image: "photo"
        case .files: "doc"
        }
    }

    var label: String {
        switch content.kind {
        case .text: L("一段文字", "Text")
        case .image: L("一张图片", "Image")
        case .files: SyncClipSummary.label(names: content.files.map(\.lastPathComponent), count: content.files.count)
        }
    }
}

private extension SyncTransferStatus {
    var line: String { "\(origin.deviceName) · \(summary.line)" }
}
