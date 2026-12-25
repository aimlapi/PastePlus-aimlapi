import AppKit
import Combine
import PastePlusCore
import PastePlusSync
import SwiftUI

/// 「设备栏」：拎起卡片时盖在历史面板工具栏上的一排设备，松手就发到那一台。
///
/// 它是自己的一个小窗口，三种历史面板共用：晾衣架拖拽时整个面板会淡出、让鼠标穿过去，
/// 设备栏不能跟着变淡，也必须真正接住松手，否则内容会落到下面的应用里。
@MainActor
final class DeviceBar {
    static let shared = DeviceBar()

    enum Host: Hashable {
        case cards, clothesline, dropdown
    }

    /// 松手以后的归宿。
    enum Drop {
        /// 不是在设备上松的手。
        case elsewhere
        case sent
        /// 停在现在收不到的设备上。
        case refused
    }

    /// 哪个面板的工具栏让开了。单独放着，其他变化不会让整个面板重绘。
    let cover = DeviceBarCover()
    fileprivate let model = DeviceBarModel()

    private var anchors: [Host: Weak<NSView>] = [:]
    private var panel: DeviceBarPanel?
    private var host: Host?
    private var lift: RecordLift?
    private var drop = Drop.elsewhere
    /// 设备栏上正在显示进度的那次发送。
    private var current: OutgoingDelivery?
    private var releasedAt: TimeInterval = 0
    /// 每次出现或收起都加一，晚到的收尾动作据此作废。
    private var generation = 0
    private var statusObservation: AnyCancellable?

    private struct Weak<Value: AnyObject> { weak var value: Value? }

    private init() {}

    fileprivate func register(_ view: NSView, as host: Host) { anchors[host] = Weak(value: view) }

    func window(of host: Host) -> NSWindow? {
        guard let window = anchors[host]?.value?.window, window.isVisible else { return nil }
        return window
    }

    // MARK: - 拖拽

    /// 有没有可以拖过去的设备。
    var isAvailable: Bool { !SyncController.shared.deliveryTargets.isEmpty }

    /// 正从哪个面板往外拖。
    var panelFrame: NSRect? { lift == nil ? nil : host.flatMap(window(of:))?.frame }

    /// 在这里松手是不是等于放弃，拎起来的卡片要滑回原位。晾衣架是透明的，下面的应用愿意接收时仍然归它。
    func takesBack(at point: NSPoint) -> Bool {
        if let panel, panel.isVisible, panel.frame.contains(point) { return true }
        return panelFrame?.contains(point) == true
    }

    /// 卡片刚被拎起来：工具栏让开，设备一个接一个出现。
    /// - Parameter isFromPopover: 从收藏夹气泡里拖出来的，气泡可能正好挡在工具栏前面。
    func beginDrag(_ lift: RecordLift, from host: Host, isFromPopover: Bool = false) {
        handOver()
        (self.host, self.lift, drop) = (host, lift, .elsewhere)
        let targets = SyncController.shared.deliveryTargets
        guard !targets.isEmpty else { return close() }
        present(targets, on: host, count: lift.records.count, acceptsDrops: true, hasBackdrop: host == .clothesline || isFromPopover)
    }

    /// 拖拽结束。没有发出去的话，工具栏在这里回来。
    func endDrag(at point: NSPoint, isCancelled: Bool) -> Drop {
        defer { lift = nil }
        guard drop != .sent else { return .sent }
        model.hovered = nil
        guard !isCancelled, let chip = chip(at: point), chip.obstacle != nil else {
            close()
            return .elsewhere
        }
        // 收不到的设备摇一摇，原因就写在它上面。
        model.refused = chip.id
        model.refusals += 1
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        closeLater(after: DeviceBarTiming.refusal)
        return .refused
    }

    private func chip(at point: NSPoint) -> DeviceBarModel.Chip? {
        guard let panel, panel.isVisible, model.isShown else { return nil }
        return chip(at: PanelPoint(x: point.x - panel.frame.minX, y: panel.frame.maxY - point.y))
    }

    private func chip(at point: PanelPoint) -> DeviceBarModel.Chip? {
        model.layout.chip(at: point).flatMap { model.chips.indices.contains($0) ? model.chips[$0] : nil }
    }

    /// 拎着卡片在设备栏上移动。
    /// - Returns: 松手能不能发。
    fileprivate func hover(at point: PanelPoint?) -> Bool {
        let chip = lift == nil ? nil : point.flatMap(chip(at:))
        if model.hovered != chip?.id {
            model.hovered = chip?.id
            if let chip, chip.obstacle == nil {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
        }
        return chip != nil && chip?.obstacle == nil
    }

    fileprivate var dragImage: NSImage? { lift?.image }

    /// 在能收到的设备上松手。
    /// - Returns: 卡片要飞进去的图标位置（窗口左上角为原点）。
    fileprivate func release(at point: PanelPoint) -> CGRect? {
        guard let lift, let chip = chip(at: point), chip.obstacle == nil else { return nil }
        drop = .sent
        follow(SyncController.shared.send(lift.records, to: chip.id))
        return DeviceBarModel.icon(in: chip.frame, style: model.layout.style)
    }

    // MARK: - 右键、按钮和快捷键

    /// 不经过拖拽直接发送。面板开着时卡片自己飞到工具栏上的设备里，否则进度显示在屏幕角落。
    func send(_ records: [ClipboardRecord], to device: String, from host: Host?) {
        guard !records.isEmpty else { return }
        let sync = SyncController.shared
        guard let target = sync.deliveryTargets.first(where: { $0.id == device }) else { return }
        guard target.takesDeliveries else {
            let reason = target.deliveryObstacle ?? ""
            sync.hud.show(L("“\(target.name)”现在收不到", "“\(target.name)” can't receive right now"), detail: reason, symbol: "exclamationmark.triangle")
            return
        }
        handOver()
        let delivery = sync.send(records, to: device)
        guard let host, let window = window(of: host) else { return sync.hud.follow(delivery) }
        self.host = host
        // 先记下卡片的样子和位置，工具栏让开时列表可能会动。
        let card = records.lazy.compactMap { DragSourceNSView.card($0.id, in: window) }.first
        present([target], on: host, count: records.count, acceptsDrops: false, hasBackdrop: host == .clothesline)
        follow(delivery)
        guard let panel, let chip = model.chips.first, let card, let picture = card.view.snapshot(),
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let icon = DeviceBarModel.icon(in: chip.frame, style: model.layout.style)
        CardFlight.fly(
            RecordDragImage.lifted(picture.image, corner: card.view.corner, count: records.count), from: card.frame,
            to: NSRect(x: panel.frame.minX + icon.minX, y: panel.frame.maxY - icon.maxY, width: icon.width, height: icon.height), above: panel
        )
    }

    /// 用快捷键发送。没有指定设备时发给排在最前面的那台。
    func sendFromShortcut(_ record: ClipboardRecord, to device: String?) {
        let sync = SyncController.shared
        guard let target = sync.deliveryTargets.first(where: { device == nil || $0.id == device }) else {
            return sync.hud.show(
                device == nil || !sync.status.isRunning ? L("还没有可以发送的设备", "No device to send to") : L("那台设备已经不在同步里了", "That device is no longer syncing"),
                detail: sync.status.isRunning && device != nil
                    ? L("请在“设置 → 快捷键”里换一台", "Choose another one in Settings → Shortcuts") : L("请先在“设置 → 同步”里加入一台", "Add one in Settings → Sync first"),
                symbol: "exclamationmark.triangle"
            )
        }
        send([record], to: target.id, from: anchors.keys.first { window(of: $0) != nil })
    }

    // MARK: - 发送以后

    private func follow(_ delivery: OutgoingDelivery) {
        current = delivery
        releasedAt = SyncClock.now
        model.hovered = nil
        (model.result, model.hasLanded, model.delivery) = (nil, false, delivery)
        generation += 1
        let mine = generation
        Task {
            // 卡片飞进图标要一点时间，到了再荡开一圈、开始走进度。
            try? await Task.sleep(for: .seconds(CardFlight.duration))
            guard current === delivery else { return }
            model.hasLanded = true
            try? await Task.sleep(for: .seconds(DeviceBarTiming.patience - CardFlight.duration))
            guard generation == mine, current === delivery, !delivery.phase.isFinished else { return }
            handOver()
            close()
        }
    }

    /// 一次发送有了结果。
    func didFinish(_ delivery: OutgoingDelivery) {
        guard delivery === current else {
            SyncController.shared.hud.didFinish(delivery, isPanelVisible: anchors.keys.contains { window(of: $0) != nil })
            return
        }
        // 好几条里有没送到的，设备上写不下原因。
        if case .failed = delivery.phase, delivery.count > 1 { SyncController.shared.hud.didFinish(delivery, isPanelVisible: true) }
        generation += 1
        let mine = generation
        Task {
            // 再快也让人看清：卡片进去、进度走满，然后才打勾。
            try? await Task.sleep(for: .seconds(max(0, CardFlight.duration + 0.32 - (SyncClock.now - releasedAt))))
            guard generation == mine else { return }
            model.hasLanded = true
            model.result = delivery.phase
            if case .failed = delivery.phase { model.refusals += 1 }
            announce(delivery)
            let pause = switch delivery.phase {
            case .failed: DeviceBarTiming.failure
            case .cancelled: 0.4
            default: DeviceBarTiming.success
            }
            closeLater(after: pause)
        }
    }

    /// 旁白用户看不到打勾，读出来。
    private func announce(_ delivery: OutgoingDelivery) {
        let name = SyncDeviceDirectory.shared.name(ofDevice: delivery.deviceID)
        let text: String? = switch delivery.phase {
        case .delivered: L("已送到\(name)", "Delivered to \(name)")
        case let .failed(reason): L("没有送到\(name)，\(reason)", "Not delivered to \(name). \(reason)")
        default: nil
        }
        guard let text else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue
        ])
    }

    /// 还没送完就要把工具栏还回去：进度转到原来的卡片上。
    private func handOver() {
        guard let delivery = current else { return }
        current = nil
        if !delivery.phase.isFinished { delivery.showsOnCards = true }
    }

    // MARK: - 出现和收起

    private func present(_ devices: [SyncDeviceStatus], on host: Host, count: Int, acceptsDrops: Bool, hasBackdrop: Bool) {
        guard let anchor = anchors[host]?.value, let window = anchor.window else { return }
        let area = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let layout = host == .dropdown
            ? DeviceBarLayout.shared(count: devices.count, width: area.width, height: area.height)
            : DeviceBarLayout.strip(ideals: devices.map { DeviceBarModel.idealWidth($0, count: count) }, available: area.width, chipHeight: 36)
        generation += 1
        model.reset(to: devices.prefix(layout.chips.count).enumerated().map { index, device in
            DeviceBarModel.Chip(device, frame: layout.chips[index])
        }, layout: layout, count: count, hasBackdrop: hasBackdrop)

        let panel = panel ?? DeviceBarPanel(DeviceBarView(model: model))
        self.panel = panel
        panel.appearance = PanelTheme.nsAppearance
        panel.level = NSWindow.Level(window.level.rawValue + 1)
        panel.ignoresMouseEvents = !acceptsDrops
        panel.setFrame(NSRect(
            x: (area.midX - layout.width / 2).rounded(), y: (area.midY - layout.height / 2).rounded(), width: layout.width, height: layout.height
        ), display: true)
        panel.orderFrontRegardless()
        cover.host = host
        // 先按收起的样子画一遍，下一轮再出现，才有动画。
        let mine = generation
        Task {
            await Task.yield()
            if generation == mine || model.delivery != nil { model.isShown = true }
        }
        // 拖着的时候设备上线或离线，马上跟着变。
        statusObservation = SyncController.shared.$status.sink { [weak self] status in
            self?.model.refresh(status.devices)
        }
    }

    private func closeLater(after delay: TimeInterval) {
        generation += 1
        let mine = generation
        Task {
            try? await Task.sleep(for: .seconds(delay))
            guard generation == mine else { return }
            current = nil
            close()
        }
    }

    private func close() {
        generation += 1
        let mine = generation
        statusObservation = nil
        if cover.host != nil { cover.host = nil }
        guard let panel, panel.isVisible else { return }
        panel.ignoresMouseEvents = true
        model.hovered = nil
        model.isShown = false
        Task {
            try? await Task.sleep(for: .milliseconds(240))
            guard generation == mine else { return }
            panel.orderOut(nil)
            model.delivery = nil
        }
    }

    /// 面板收起来了，设备栏跟着走。发送继续，结果改由屏幕角落的提示来说。
    fileprivate func hostDidHide(_ host: Host) {
        guard self.host == host else { return }
        handOver()
        lift = nil
        close()
        panel?.orderOut(nil)
    }

    #if PASTEPLUS_DEBUG_TOOLS
    var debugPanel: NSPanel? { panel }
    var debugState: String {
        "shown=\(model.isShown) chips=\(model.chips.map(\.name)) hovered=\(model.hovered ?? "-") result=\(model.result.map { "\($0)" } ?? "-") "
            + "fraction=\(model.delivery?.fraction ?? -1)"
    }

    /// 截图用：不经过鼠标，直接摆成拖拽中的样子。
    func debugHover(_ index: Int?) { model.hovered = index.flatMap { model.chips.indices.contains($0) ? model.chips[$0].id : nil } }

    func debugPoint(_ index: Int) -> NSPoint? {
        guard let panel, model.chips.indices.contains(index) else { return nil }
        let frame = model.chips[index].frame
        return NSPoint(x: panel.frame.minX + frame.midX, y: panel.frame.maxY - frame.midY)
    }

    func debugRelease(_ index: Int) -> Bool {
        guard model.chips.indices.contains(index) else { return false }
        let frame = model.chips[index].frame
        return release(at: PanelPoint(x: frame.midX, y: frame.midY)) != nil
    }

    func debugWindow(_ host: Host) -> NSWindow? { window(of: host) }
    #endif
}

@MainActor
final class DeviceBarCover: ObservableObject {
    @Published fileprivate(set) var host: DeviceBar.Host?
}

// MARK: - 工具栏

extension View {
    /// 标出面板的工具栏：设备栏出现在它的位置上，这时它自己淡出。
    func deviceBarAnchor(_ host: DeviceBar.Host) -> some View { modifier(DeviceBarAnchor(host: host)) }
}

private struct DeviceBarAnchor: ViewModifier {
    let host: DeviceBar.Host

    @ObservedObject private var cover = DeviceBar.shared.cover
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isPanelVisible) private var isPanelVisible

    func body(content: Content) -> some View {
        let isCovered = cover.host == host
        content
            .opacity(isCovered ? 0 : 1)
            .offset(y: isCovered && !reduceMotion ? -5 : 0)
            .allowsHitTesting(!isCovered)
            .animation(.easeOut(duration: isCovered ? 0.16 : 0.26), value: isCovered)
            .background(DeviceBarProbe(host: host))
            .onChange(of: isPanelVisible) { if !isPanelVisible { DeviceBar.shared.hostDidHide(host) } }
    }
}

private struct DeviceBarProbe: NSViewRepresentable {
    let host: DeviceBar.Host

    func makeNSView(context _: Context) -> NSView {
        let view = NSView()
        DeviceBar.shared.register(view, as: host)
        return view
    }

    func updateNSView(_ view: NSView, context _: Context) { DeviceBar.shared.register(view, as: host) }
}

// MARK: - 窗口

private final class DeviceBarPanel: NSPanel {
    init(_ content: DeviceBarView) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        contentView = DeviceBarDropView(content)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class DeviceBarDropView: NSView {
    override var isFlipped: Bool { true }

    init(_ content: DeviceBarView) {
        super.init(frame: .zero)
        let hosting = NSHostingView(rootView: content)
        hosting.sizingOptions = []
        hosting.autoresizingMask = [.width, .height]
        addSubview(hosting)
        registerForDraggedTypes([ClotheslineDragPayload.recordType])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    private func point(_ sender: NSDraggingInfo) -> PanelPoint {
        let location = convert(sender.draggingLocation, from: nil)
        return PanelPoint(x: location.x, y: location.y)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        DeviceBar.shared.hover(at: point(sender)) ? .copy : []
    }

    override func draggingExited(_: NSDraggingInfo?) { _ = DeviceBar.shared.hover(at: nil) }

    /// 靠近设备时卡片缩小，让到光标下面，设备的名字始终看得见。离开以后系统会自动恢复。
    override func updateDraggingItemsForDrag(_ sender: NSDraggingInfo?) {
        guard let sender, let image = DeviceBar.shared.dragImage else { return }
        let size = ClotheslineDragPayload.fittedSize(image.size, maxEdge: 92)
        let cursor = convert(sender.draggingLocation, from: nil)
        place(image, at: NSRect(x: cursor.x + 6, y: cursor.y + 14, width: size.width, height: size.height), in: sender)
    }

    override func prepareForDragOperation(_: NSDraggingInfo) -> Bool { true }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let icon = DeviceBar.shared.release(at: point(sender)) else { return false }
        // 卡片缩进设备的图标里。
        sender.animatesToDestination = true
        if let image = DeviceBar.shared.dragImage { place(image, at: icon.insetBy(dx: 5, dy: 5), in: sender) }
        return true
    }

    private func place(_ image: NSImage, at frame: NSRect, in sender: NSDraggingInfo) {
        sender.enumerateDraggingItems(options: [], for: self, classes: [NSPasteboardItem.self], searchOptions: [:]) { item, index, _ in
            item.setDraggingFrame(frame, contents: index == 0 ? image : nil)
        }
    }
}

/// 右键或快捷键发送时，卡片自己从原处飞进设备的图标。
@MainActor
enum CardFlight {
    static let duration: TimeInterval = 0.34

    static func fly(_ image: NSImage, from start: NSRect, to end: NSRect, above window: NSWindow) {
        let begin = NSRect(x: start.midX - image.size.width / 2, y: start.midY - image.size.height / 2, width: image.size.width, height: image.size.height)
        let area = begin.union(end).insetBy(dx: -40, dy: -40)
        let (panel, card) = stage(image, in: area, above: window)
        let from = CGPoint(x: begin.midX - area.minX, y: begin.midY - area.minY)
        let to = CGPoint(x: end.midX - area.minX, y: end.midY - area.minY)
        card.position = to

        // 先稳稳提起来，再加速冲进去。
        let path = CGMutablePath()
        path.move(to: from)
        path.addQuadCurve(to: to, control: CGPoint(x: from.x + (to.x - from.x) * 0.25, y: max(from.y, to.y) + 24))
        let move = CAKeyframeAnimation(keyPath: "position")
        move.path = path
        let shrink = CABasicAnimation(keyPath: "transform.scale")
        shrink.fromValue = 1
        shrink.toValue = max(end.width / begin.width, 0.05)
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [1, 1, 0.2]
        fade.keyTimes = [0, 0.8, 1]
        let group = CAAnimationGroup()
        group.animations = [move, shrink, fade]
        group.duration = duration
        group.timingFunction = CAMediaTimingFunction(controlPoints: 0.45, 0, 0.7, 1)
        card.add(group, forKey: "flight")
        panel.orderFrontRegardless()
        Task {
            try? await Task.sleep(for: .seconds(duration + 0.05))
            panel.close()
        }
    }

    /// 没有放到哪里，卡片飞回原来的位置。
    /// - Parameters:
    ///   - end: 原来那张卡片的位置。已经看不见时没有，就地缩小消失。
    ///   - landed: 到了，原处的卡片可以复原了。
    static func back(_ image: NSImage, from start: NSRect, to end: NSRect?, above window: NSWindow?, landed: @escaping () -> Void) {
        let (scale, duration) = (start.width / max(image.size.width, 1), end == nil ? 0.18 : 0.3)
        let goal = end ?? start
        let full = NSRect(x: goal.midX - image.size.width / 2, y: goal.midY - image.size.height / 2, width: image.size.width, height: image.size.height)
        let area = start.union(full).insetBy(dx: -40, dy: -40)
        let (panel, card) = stage(image, in: area, above: window)
        card.position = CGPoint(x: goal.midX - area.minX, y: goal.midY - area.minY)
        let move = CABasicAnimation(keyPath: "position")
        move.fromValue = CGPoint(x: start.midX - area.minX, y: start.midY - area.minY)
        let grow = CABasicAnimation(keyPath: "transform.scale")
        (grow.fromValue, grow.toValue) = (scale, end == nil ? scale * 0.7 : 1)
        for animation in [move, grow] {
            animation.duration = duration
            // 一松手就动，快到时慢下来。
            animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.7, 0.25, 1)
            card.add(animation, forKey: animation.keyPath)
        }
        // 到了以后多留一会儿，等原处的卡片显出来再淡掉，中间才不会暗一下。
        let stay = end == nil ? 0 : 0.22
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        (fade.values, fade.keyTimes) = end == nil ? ([1, 0], [0, 1]) : ([1, 1, 0], [0, 0.78, 1])
        fade.duration = duration + stay
        card.add(fade, forKey: "opacity")
        panel.orderFrontRegardless()
        Task {
            try? await Task.sleep(for: .seconds(duration * 0.75))
            landed()
            try? await Task.sleep(for: .seconds(duration * 0.25 + stay + 0.05))
            panel.close()
        }
    }

    /// 盖在所有面板上面、不挡鼠标的一块透明区域，上面只有这张卡片。动画之外卡片是看不见的。
    private static func stage(_ image: NSImage, in area: NSRect, above window: NSWindow?) -> (panel: NSPanel, card: CALayer) {
        let panel = NSPanel(contentRect: area, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.level = NSWindow.Level((window?.level ?? .floating).rawValue + 1)
        let view = NSView(frame: NSRect(origin: .zero, size: area.size))
        view.wantsLayer = true
        panel.contentView = view
        let card = CALayer()
        card.contents = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        card.bounds = NSRect(origin: .zero, size: image.size)
        card.opacity = 0
        view.layer?.addSublayer(card)
        return (panel, card)
    }
}
