import AppKit
import PastePlusCore
import SwiftUI

/// 从面板里拎起来的内容。
struct RecordLift {
    let id = UUID()
    let records: [ClipboardRecord]
    /// 跟着光标走的图：卡片本来的样子，微微倾斜；几条一起时叠在一起，角上写着条数。
    let image: NSImage
}

/// 一次拖拽结束时的情况。
struct RecordDragEnd {
    let liftID: UUID
    /// 松手的位置（屏幕坐标）。
    let point: NSPoint
    let operation: NSDragOperation
    let reason: ClotheslineDropPolicy.EndReason
    /// 那一刻卡片在屏幕上的位置，没有发出去时从这里飞回去。系统自己让它滑回去时没有。
    var imageFrame: NSRect?
}

/// 卡片和列表行的拖拽源。
///
/// SwiftUI 的 `.onDrag` 在 macOS 上生成的是 `NSItemProvider` 载荷，
/// 既不能可靠携带任意自定义 pasteboard 类型，也不暴露目标 App 信息，
/// 因此跨 App 拖放必须走 AppKit 层：自己接管 mouseDown / mouseDragged，
/// 在超过阈值后发起 `NSDraggingSession`。
struct ClotheslineDragSourceView: NSViewRepresentable {
    /// 拖出去的内容，越过阈值时才问。为空时只能点击，不能拖出（例如收藏夹卡片）。
    var records: () -> [ClipboardRecord]
    /// 判定双击用的卡片标识。
    var clickID: UUID
    /// 只接管左键：悬停、右键菜单和提示仍由下面的 SwiftUI 视图处理。
    /// 晾衣架的卡片会下垂摆动，悬停和右键也由这里按实际位置判断，所以不用这个模式。
    var isLeftClickOnly = false
    /// 松开时才算点击。多选时按住已勾选的卡片可以拖走整批，按下就取消勾选的话会少一条。
    var selectsOnRelease = false
    /// 卡片的圆角，拎起来的图按它裁切。
    var corner: CGFloat = 0
    /// 单击选中，带上按下时的修饰键，⌘ / ⇧ 点击用来多选。
    var onSelect: (NSEvent.ModifierFlags) -> Void
    var onDoubleTap: (NSEvent.ModifierFlags) -> Void
    /// 拖拽开始回调，用于挂起面板自动隐藏并让面板淡出。
    var onDragBegan: (RecordLift) -> Void
    /// 拖拽结束回调：会话标识、落点、系统给出的操作结果与结束原因。
    /// 结束原因与落点打包一起回调：用户按 Esc 明确放弃时不应该把内容塞进别的应用，
    /// 也避免旧会话覆盖新会话的原因状态。
    var onDragEnded: (RecordDragEnd) -> Void
    /// 右键菜单项，由 SwiftUI 侧构造。
    var contextMenuItems: () -> [NSMenuItem] = { [] }
    /// 鼠标悬停状态变化。拖拽源铺在卡片上会截获 hover，
    /// 因此悬停表现由这里上报给 SwiftUI 侧。
    var onHoverChange: (Bool) -> Void = { _ in }
    /// 鼠标按下与松开。按下时卡片轻微下压，松开或发起拖拽时复原。
    var onPressChange: (Bool) -> Void = { _ in }
    var onDragFailed: () -> Void = {}
    var viewportSag: CGFloat = 0
    var viewportWidth: CGFloat = 0
    var hangDropOffset: CGFloat = 0

    func makeNSView(context: Context) -> DragSourceNSView {
        let view = DragSourceNSView()
        configure(view)
        // 下面的 SwiftUI 视图已经能用旁白操作，不再多出一个空的元素。
        view.setAccessibilityElement(false)
        return view
    }

    func updateNSView(_ nsView: DragSourceNSView, context: Context) {
        let layoutChanged = abs(nsView.viewportSag - viewportSag) > 0.01
            || abs(nsView.viewportWidth - viewportWidth) > 0.5
            || abs(nsView.hangDropOffset - hangDropOffset) > 0.01
        configure(nsView)
        if layoutChanged {
            nsView.reconcileHoverAfterLayoutChange()
        }
    }

    private func configure(_ view: DragSourceNSView) {
        view.records = records
        view.clickID = clickID
        view.isLeftClickOnly = isLeftClickOnly
        view.selectsOnRelease = selectsOnRelease
        view.corner = corner
        view.onSelect = onSelect
        view.onDoubleTap = onDoubleTap
        view.onDragBegan = onDragBegan
        view.onDragEnded = onDragEnded
        view.contextMenuItems = contextMenuItems
        view.onHoverChange = onHoverChange
        view.onPressChange = onPressChange
        view.onDragFailed = onDragFailed
        view.viewportSag = viewportSag
        view.viewportWidth = viewportWidth
        view.hangDropOffset = hangDropOffset
    }
}

/// 实际处理鼠标事件的拖拽源视图。
///
/// 视图铺满卡片区域，命中测试优先于下方的 SwiftUI 手势，
/// 因此拖拽与点击选中不会互相抢事件。
final class DragSourceNSView: NSView {
    /// 屏幕上所有能拖的卡片，用来找到某条记录现在在哪里。
    private static let mounted = NSHashTable<DragSourceNSView>.weakObjects()

    var records: () -> [ClipboardRecord] = { [] }
    var clickID: UUID?
    var isLeftClickOnly = false
    var selectsOnRelease = false
    var corner: CGFloat = 0
    var onSelect: (NSEvent.ModifierFlags) -> Void = { _ in }
    var onDoubleTap: (NSEvent.ModifierFlags) -> Void = { _ in }
    var onDragBegan: (RecordLift) -> Void = { _ in }
    var onDragFailed: () -> Void = {}
    var onDragEnded: (RecordDragEnd) -> Void = { _ in }
    /// 右键菜单项，由 SwiftUI 侧构造。
    var contextMenuItems: () -> [NSMenuItem] = { [] }
    /// 鼠标悬停状态变化。拖拽源铺在卡片上会截获 hover，
    /// 因此悬停表现由这里上报给 SwiftUI 侧。
    var onHoverChange: (Bool) -> Void = { _ in }
    /// 鼠标按下与松开。
    var onPressChange: (Bool) -> Void = { _ in }
    var viewportSag: CGFloat = 0
    var viewportWidth: CGFloat = 0
    var hangDropOffset: CGFloat = 0
    /// 悬停追踪区域。
    private var trackingArea: NSTrackingArea?
    /// 最近一次上报的悬停状态，用于去重与滚动后校正。
    private var isHovered = false
    /// 所在滚动视图的位移监听。
    private nonisolated(unsafe) var scrollObserver: NSObjectProtocol?

    /// 拖放会话的持有者，避免会话在回调前被释放。
    private var draggingSession: NSDraggingSession?
    /// 当前正在进行的拖放，标识回传给上层判定该回调是否仍然有效。
    private var activeLift: RecordLift?
    /// 拎起来的图现在是不是缩小了。
    private var isImageSmall = false
    /// 拎起来的图相对光标的位置和大小。
    private var imageOffset = NSRect.zero
    /// 这一次按下要等松开才算点击，和按下时的修饰键。
    /// 按下时就定下来：⇧ 点击会当场进入多选，松开时不能再算一次。
    private var pendingClick: NSEvent.ModifierFlags?
    /// 拖拽起点（视图坐标）。
    private var dragOrigin: NSPoint = .zero
    /// 是否已经越过拖拽阈值。
    private var hasExceededThreshold = false
    /// 落点（屏幕坐标），用于结束回调。
    private var dropPoint: NSPoint = .zero
    /// 用户是否按 Esc 取消了这次拖放。
    private var isCancelledByUser = false
    /// 拖放期间用于捕获 Esc 的键盘监视器。
    private nonisolated(unsafe) var keyMonitor: Any?
    /// 这次按下是否构成双击，松开时据此粘贴。
    private var isDoubleClickPress = false
    /// 上一次单击的按下。所有卡片共用：卡片视图在两次点击之间可能被重建。
    private static var lastPress: ClotheslineClickPolicy.Press?

    private func currentVisualCardRect() -> NSRect {
        guard !isLeftClickOnly else { return bounds }
        let cardHeight = CGFloat(ClotheslineLayout.cardHeight)
        guard viewportSag > 0.05, let window else {
            return NSRect(
                x: 0,
                y: isFlipped ? 0 : max(0, bounds.height - cardHeight),
                width: bounds.width,
                height: cardHeight
            )
        }
        let effectiveViewportWidth = viewportWidth > 1 ? viewportWidth : window.frame.width
        let midInWindow = convert(NSPoint(x: bounds.midX, y: bounds.midY), to: nil)
        let sagY = CGFloat(ClotheslineRailSoftness.catenaryOffsetY(
            x: Double(midInWindow.x),
            viewportWidth: Double(effectiveViewportWidth),
            sag: Double(viewportSag)
        ))
        let clampedSag = min(max(0, sagY), max(0, bounds.height - cardHeight))
        return NSRect(
            x: 0,
            y: isFlipped ? clampedSag : max(0, bounds.height - clampedSag - cardHeight),
            width: bounds.width,
            height: cardHeight
        )
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview else { return super.hitTest(point) }
        if isLeftClickOnly {
            // 按住 ⌃ 点击等于右键，也交给下面的视图。
            guard let event = NSApp.currentEvent, [.leftMouseDown, .leftMouseDragged, .leftMouseUp].contains(event.type),
                  !event.modifierFlags.contains(.control) else { return nil }
        }
        let local = convert(point, from: superview)
        return currentVisualCardRect().contains(local) ? super.hitTest(point) : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        trackingArea = nil
        guard !isLeftClickOnly else { return }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        setHovered(currentVisualCardRect().contains(local))
    }

    override func mouseMoved(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        setHovered(currentVisualCardRect().contains(local))
    }

    override func mouseExited(with event: NSEvent) {
        setHovered(false)
    }

    private func setHovered(_ hovered: Bool) {
        guard isHovered != hovered else { return }
        isHovered = hovered
        onHoverChange(hovered)
    }

    func reconcileHoverAfterLayoutChange() {
        reconcileHoverWithCursor()
    }

    /// 滚动时卡片从静止的光标下滑过，追踪区域不一定补发进出事件，
    /// 卡片会停留在悬停外观上。滚动后按光标的实际位置重新判定。
    private func reconcileHoverWithCursor() {
        guard let window, draggingSession == nil else { return }
        guard window.isKeyWindow else {
            setHovered(false)
            return
        }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        setHovered(currentVisualCardRect().contains(point))
    }

    private func removeScrollObserver() {
        if let scrollObserver {
            NotificationCenter.default.removeObserver(scrollObserver)
            self.scrollObserver = nil
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeScrollObserver()
        if window != nil { Self.mounted.add(self) }
        guard !isLeftClickOnly, window != nil, let clipView = enclosingScrollView?.contentView else { return }
        clipView.postsBoundsChangedNotifications = true
        scrollObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: clipView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.reconcileHoverWithCursor()
            }
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            removeScrollObserver()
            if let trackingArea {
                removeTrackingArea(trackingArea)
                self.trackingArea = nil
            }
            isHovered = false
            // 收藏夹气泡自动关闭或列表滚动回收卡片时，源视图会先离开窗口，
            // 但 NSDraggingSession 仍在运行且结束时仍会回调 source。
            // 保留键盘监视器直到会话结束，避免 Esc 取消失效。
            if draggingSession == nil {
                removeKeyMonitor()
            }
        }
    }

    deinit {
        if let scrollObserver {
            NotificationCenter.default.removeObserver(scrollObserver)
        }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
    }

    /// 面板刚弹出、还不是 key window 时，第一次点击也要直接生效，
    /// 不能只用来激活窗口。
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        updateDoubleClickState(for: event)
        dragOrigin = convert(event.locationInWindow, from: nil)
        hasExceededThreshold = false
        dropPoint = NSEvent.mouseLocation
        onPressChange(true)
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        pendingClick = nil
        guard !(isDoubleClickPress && modifiers.contains(.shift)) else { return }
        if selectsOnRelease {
            pendingClick = modifiers
        } else {
            onSelect(modifiers)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if !hasExceededThreshold {
            let current = convert(event.locationInWindow, from: nil)
            let distance = hypot(current.x - dragOrigin.x, current.y - dragOrigin.y)
            guard distance >= ClotheslineDragController.dragThreshold else { return }
            let records = records()
            guard !records.isEmpty else { return }
            hasExceededThreshold = true
            isDoubleClickPress = false
            Self.lastPress = nil
            onPressChange(false)
            beginDraggingSession(records, event: event)
            return
        }
        dropPoint = NSEvent.mouseLocation
    }

    override func mouseUp(with event: NSEvent) {
        onPressChange(false)
        if hasExceededThreshold {
            // 拖拽已经发起，结束由 NSDraggingSession 回调处理。
            hasExceededThreshold = false
            return
        }
        // 按下后移到别处才松开，是反悔了。
        if let pendingClick, currentVisualCardRect().contains(convert(event.locationInWindow, from: nil)) { onSelect(pendingClick) }
        pendingClick = nil
        // 没有越过阈值就是普通点击：单击选中，双击粘贴（⇧ 双击去格式粘贴）。
        if isDoubleClickPress {
            isDoubleClickPress = false
            onDoubleTap(event.modifierFlags.intersection(.deviceIndependentFlagsMask))
        }
    }

    /// 自行判定双击，不只依赖系统的 `clickCount`，见 `ClotheslineClickPolicy`。
    private func updateDoubleClickState(for event: NSEvent) {
        guard let clickID else {
            isDoubleClickPress = false
            Self.lastPress = nil
            return
        }
        // ⌘ 点击是多选切换，不参与双击判定；⇧ 允许双击以触发去格式粘贴。
        guard !event.modifierFlags.contains(.command) else {
            isDoubleClickPress = false
            Self.lastPress = nil
            return
        }
        // 用事件发生时的位置，而不是处理时的光标位置：主线程慢的时候光标可能已经移开。
        let location = window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
        let press = ClotheslineClickPolicy.Press(
            time: event.timestamp,
            x: Double(location.x),
            y: Double(location.y),
            recordID: clickID
        )
        isDoubleClickPress = ClotheslineClickPolicy.isDoubleClick(
            previous: Self.lastPress,
            current: press,
            systemClickCount: event.clickCount,
            interval: NSEvent.doubleClickInterval
        )
        // 双击之后清空，第三下重新算作单击，不会连着再粘贴一次。
        Self.lastPress = isDoubleClickPress ? nil : press
    }

    /// 右键菜单由这里弹出。SwiftUI 的 `.contextMenu` 在有覆盖视图时会失效，
    /// 因此菜单项由 SwiftUI 侧构造，在这里用 AppKit 弹出。
    override func rightMouseDown(with event: NSEvent) {
        let items = contextMenuItems()
        guard !items.isEmpty else { return }
        let menu = NSMenu()
        items.forEach { menu.addItem($0) }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    private func beginDraggingSession(_ records: [ClipboardRecord], event: NSEvent) {
        guard window != nil, draggingSession == nil else { return }
        let items = records.compactMap(ClotheslineDragPayload.draggingItems(for:)).flatMap(\.self)
        guard !items.isEmpty else {
            onDragFailed()
            return
        }

        // 从卡片所在的位置直接拎起来，样子和卡片一样，光标还捏在原来的地方。
        let (picture, card) = snapshot() ?? (ClotheslineDragPayload.dragImage(for: records[0]), currentVisualCardRect())
        let image = RecordDragImage.lifted(picture, corner: corner, count: records.count)
        let lift = RecordLift(records: records, image: image)
        let frame = NSRect(
            x: card.midX - image.size.width / 2, y: card.midY - image.size.height / 2, width: image.size.width, height: image.size.height
        )
        let draggingItems = items.enumerated().map { index, item in
            let draggingItem = NSDraggingItem(pasteboardWriter: item)
            draggingItem.setDraggingFrame(frame, contents: index == 0 ? image : nil)
            return draggingItem
        }

        activeLift = lift
        isImageSmall = false
        onDragBegan(lift)
        guard window != nil else {
            activeLift = nil
            onDragEnded(RecordDragEnd(liftID: lift.id, point: NSEvent.mouseLocation, operation: [], reason: .cancelledByUser))
            return
        }
        if let window {
            let start = window.convertPoint(toScreen: event.locationInWindow)
            imageOffset = window.convertToScreen(convert(frame, to: nil)).offsetBy(dx: -start.x, dy: -start.y)
        }
        installKeyMonitor()
        let session = beginDraggingSession(
            with: draggingItems,
            event: event,
            source: self
        )
        session.draggingFormation = .none
        if activeLift?.id == lift.id {
            draggingSession = session
        }
    }

    /// 卡片现在在屏幕上的样子，和它在这个视图里的位置。
    func snapshot() -> (image: NSImage, frame: NSRect)? {
        guard let window, var root: NSView = superview else { return nil }
        while let parent = root.superview, !(parent is PanelVibrancyContainerView), parent !== window.contentView?.superview { root = parent }
        let area = convert(currentVisualCardRect(), to: root).intersection(root.bounds)
        guard area.width > 1, area.height > 1, let picture = root.bitmapImageRepForCachingDisplay(in: area) else { return nil }
        root.cacheDisplay(in: area, to: picture)
        if Self.isBlank(picture) { drawPieces(into: picture) }
        let image = NSImage(size: area.size)
        image.addRepresentation(picture)
        return (image, convert(area, from: root))
    }

    private static func isBlank(_ picture: NSBitmapImageRep) -> Bool {
        for row in 1..<12 {
            for column in 1..<12 where (picture.colorAt(x: picture.pixelsWide * column / 12, y: picture.pixelsHigh * row / 12)?.alphaComponent ?? 0) > 0.02 { return false }
        }
        return true
    }

    /// 晾衣架的卡片用上系统的液态玻璃以后，整块画出来是空的，里面的每一层单独画却都有内容。
    /// 按从后到前的顺序把这张卡片的几层叠起来，顺便摆正。
    private func drawPieces(into picture: NSBitmapImageRep) {
        guard let host = superview, let group = host.superview, let context = NSGraphicsContext(bitmapImageRep: picture) else { return }
        let area = convert(currentVisualCardRect(), to: group)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        for piece in group.subviews where piece !== host && !piece.isHidden {
            let frame = piece.convert(piece.bounds, to: group)
            guard frame.intersects(area), frame.minX > area.minX - 12, frame.maxX < area.maxX + 12 else { continue }
            let part = piece.convert(area, from: group)
            guard let layer = piece.bitmapImageRepForCachingDisplay(in: part) else { continue }
            piece.cacheDisplay(in: part, to: layer)
            layer.draw(in: NSRect(x: (picture.size.width - part.width) / 2, y: (picture.size.height - part.height) / 2, width: part.width, height: part.height),
                       from: .zero, operation: .sourceOver, fraction: piece.alphaValue, respectFlipped: false, hints: nil)
        }
        context.flushGraphics()
    }

    /// 某条记录的卡片在一个窗口里的位置（屏幕坐标）和样子。滚到看不见的地方时没有。
    /// - Parameter window: 不写时在所有打开的面板和气泡里找。
    static func card(_ id: UUID, in window: NSWindow? = nil) -> (frame: NSRect, view: DragSourceNSView)? {
        for view in mounted.allObjects where view.clickID == id && !view.isHiddenOrHasHiddenAncestor {
            guard let owner = view.window, window.map({ $0 === owner }) ?? owner.isVisible else { continue }
            let visible = view.currentVisualCardRect().intersection(view.visibleRect)
            guard visible.width > 12, visible.height > 8 else { continue }
            return (owner.convertToScreen(view.convert(view.currentVisualCardRect(), to: nil)), view)
        }
        return nil
    }

    /// 离开面板以后缩小并让到光标旁边，看得清要放到哪里；回到面板时恢复原样。
    private func resizeImage(of session: NSDraggingSession, at point: NSPoint) {
        guard let lift = activeLift, let host = DeviceBar.shared.panelFrame else { return }
        let isSmall = !host.insetBy(dx: -12, dy: -12).contains(point)
        guard isSmall != isImageSmall else { return }
        isImageSmall = isSmall
        let size = isSmall ? ClotheslineDragPayload.fittedSize(lift.image.size, maxEdge: 120) : lift.image.size
        let frame = isSmall
            ? NSRect(x: point.x + 10, y: point.y - 12 - size.height, width: size.width, height: size.height)
            : NSRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height)
        imageOffset = frame.offsetBy(dx: -point.x, dy: -point.y)
        session.enumerateDraggingItems(options: [], for: nil, classes: [NSPasteboardItem.self], searchOptions: [:]) { item, index, _ in
            item.setDraggingFrame(frame, contents: index == 0 ? lift.image : nil)
        }
    }

    /// 拖放期间监听 Esc。系统取消拖放时不会给出额外信号，
    /// 只能靠键盘事件识别用户的取消意图。
    ///
    /// 这里只记录意图，不消费事件：Esc 还要继续传给拖放会话，
    /// 由系统真正取消这次拖放，面板也不应该因此关闭。
    private func installKeyMonitor() {
        removeKeyMonitor()
        isCancelledByUser = false
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 {
                self.isCancelledByUser = true
                self.draggingSession?.animatesToStartingPositionsOnCancelOrFail = true
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        keyMonitor = nil
    }
}

/// NSDraggingSource 协议实现。挂在 NSView 上由视图自己代理。
extension DragSourceNSView: NSDraggingSource {
    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        dropPoint = screenPoint
        // 在面板里放弃时由系统滑回原位；放到别的应用上时，要等松手才知道是不是放弃，见 RecordDragState。
        session.animatesToStartingPositionsOnCancelOrFail =
            isCancelledByUser || DeviceBar.shared.takesBack(at: screenPoint)
        resizeImage(of: session, at: screenPoint)
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        draggingSession = nil
        hasExceededThreshold = false
        removeKeyMonitor()
        let reason = ClotheslineDropPolicy.endReason(
            sawEscape: isCancelledByUser || CGEventSource.keyState(.combinedSessionState, key: 53),
            isButtonDown: NSEvent.pressedMouseButtons & 1 != 0
        )
        isCancelledByUser = false
        // 拖放期间收不到鼠标进出事件，结束时光标多半已不在这张卡片上，
        // 不复位的话卡片会一直保持悬停外观；源视图已离窗时不再回写旧格子的 SwiftUI 状态。
        if window != nil {
            setHovered(false)
            onPressChange(false)
        } else {
            isHovered = false
        }
        guard let lift = activeLift else { return }
        activeLift = nil
        // 即使源视图已离开窗口（例如收藏夹气泡自动关闭），仍必须把结束回调交给上层；
        // 面板隐藏或形态切换引起的过期会话由上层按会话标识忽略。
        onDragEnded(RecordDragEnd(
            liftID: lift.id, point: screenPoint, operation: operation, reason: reason,
            imageFrame: session.animatesToStartingPositionsOnCancelOrFail ? nil : imageOffset.offsetBy(dx: screenPoint.x, dy: screenPoint.y)
        ))
    }

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {}
}

/// 拖放目标真正索取图片数据时才读盘。
///
/// `NSPasteboardItem` 不保证持有数据提供者，这里自行保留，
/// 在拖放剪贴板用完后释放；只保留最近几次，异常情况下也不会无限累积。
@MainActor
final class ClotheslineImageDataProvider: NSObject, NSPasteboardItemDataProvider {
    private static var live: [ClotheslineImageDataProvider] = []
    private static let liveLimit = 4

    private let path: String

    private init(path: String) {
        self.path = path
    }

    static func retained(path: String) -> ClotheslineImageDataProvider {
        let provider = ClotheslineImageDataProvider(path: path)
        live.append(provider)
        if live.count > liveLimit {
            live.removeFirst(live.count - liveLimit)
        }
        return provider
    }

    nonisolated func pasteboard(
        _ pasteboard: NSPasteboard?,
        item: NSPasteboardItem,
        provideDataForType type: NSPasteboard.PasteboardType
    ) {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: [.mappedIfSafe]) else {
            return
        }
        item.setData(data, forType: type)
    }

    /// AppKit 在主线程回调。
    nonisolated func pasteboardFinishedWithDataProvider(_ pasteboard: NSPasteboard) {
        MainActor.assumeIsolated {
            Self.live.removeAll { $0 === self }
        }
    }
}

/// 拖放载荷的构造。
enum ClotheslineDragPayload {
    /// 每次拖放都带着它，设备栏靠它认出是自己的卡片。
    static let recordType = NSPasteboard.PasteboardType("local.pasteplus.record-id")

    /// 构造携带真实数据的拖放载荷。
    ///
    /// 使用 `NSPasteboardItem` 而不是 `NSPasteboard`：后者是往系统剪贴板写，
    /// 会污染用户剪贴板；拖放载荷是独立的。
    @MainActor
    static func draggingItems(for record: ClipboardRecord) -> [NSPasteboardItem]? {
        let item = NSPasteboardItem()
        switch record.kind {
        case .text, .link:
            let text = record.text ?? record.urlString ?? record.preview
            guard item.setString(text, forType: .string) else { return nil }
        case .file:
            let urls = FileRecordSupport.existingURLs(for: record)
            guard !urls.isEmpty else { return nil }
            var fileItems: [NSPasteboardItem] = []
            fileItems.reserveCapacity(urls.count)
            for (index, url) in urls.enumerated() {
                let fileItem = NSPasteboardItem()
                guard fileItem.setString(url.absoluteString, forType: .fileURL) else {
                    return nil
                }
                if index == 0 {
                    fileItem.setString(record.id.uuidString, forType: recordType)
                }
                fileItems.append(fileItem)
            }
            return fileItems
        case .image:
            guard let path = record.imagePath,
                  FileManager.default.isReadableFile(atPath: path) else {
                return nil
            }
            let imageURL = URL(fileURLWithPath: path)
            if imageURL.deletingPathExtension().pathExtension == "source" {
                guard let preview = try? Data(contentsOf: imageURL, options: [.mappedIfSafe]),
                      let snapshot = try? Data(contentsOf: ClipboardImageStorage.pasteboardURL(for: imageURL)) else {
                    return nil
                }
                let items = try? ClipboardPasteboardSnapshot.restoredItems(snapshot, preview: preview)
                items?.first?.setString(record.id.uuidString, forType: recordType)
                return items
            }
            let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
            let type: NSPasteboard.PasteboardType = switch ext {
            case "png": .png
            case "jpg", "jpeg": NSPasteboard.PasteboardType("public.jpeg")
            default: .tiff
            }
            // 图片数据等到放下时才读：拖拽开始不再同步把整张原图读进内存并送进拖放剪贴板。
            guard item.setDataProvider(ClotheslineImageDataProvider.retained(path: path), forTypes: [type]) else {
                return nil
            }
        }
        // 附带记录 ID，便于目标是我们自己时识别来源。
        item.setString(record.id.uuidString, forType: recordType)
        return [item]
    }

    /// 拖影：文本与链接渲染成卡片图，图片用卡片已缓存的预览图。
    ///
    /// 图片不再走贴图用的 1600px 大图：那会在拖拽开始的瞬间同步解码并把大图塞进缓存，
    /// 而 512px 预览在卡片上已经加载过，直接命中缓存。
    @MainActor
    static func dragImage(for record: ClipboardRecord) -> NSImage {
        if record.kind == .image {
            if let path = record.imagePath,
               let preview = ImagePreviewCache.preview(at: path, maxPixelSize: 320) {
                return preview
            }
        } else if let prepared = HistoryPinSupport.prepare(record) {
            return prepared.image
        }
        let size = NSSize(width: 120, height: 60)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.secondaryLabelColor.setFill()
        NSRect(origin: .zero, size: size).fill()
        image.unlockFocus()
        return image
    }

    /// 按最长边等比缩小到 `maxEdge` 以内，不放大。
    static func fittedSize(_ size: NSSize, maxEdge: CGFloat) -> NSSize {
        let longest = max(size.width, size.height)
        guard longest > maxEdge, longest > 0 else { return size }
        let scale = maxEdge / longest
        return NSSize(width: size.width * scale, height: size.height * scale)
    }
}
