import AppKit
import PastePlusCore
import QuartzCore
import SwiftUI

/// 每次打开面板时通知视图：清空搜索、聚焦搜索框；快捷键打开时直接显示键盘选中项。
@MainActor
final class MenuBarDropdownSession: ObservableObject {
    struct OpenRequest: Equatable {
        let id = UUID()
        let viaKeyboard: Bool
        let targetTab: HistoryFilter?
    }

    struct TabSwitchRequest: Equatable {
        let id = UUID()
        let tab: HistoryFilter
    }

    @Published private(set) var openRequest: OpenRequest?
    @Published private(set) var tabSwitchRequest: TabSwitchRequest?
    /// 正拎着一条内容往外拖。
    var isDragging = false

    func requestOpen(viaKeyboard: Bool, targetTab: HistoryFilter? = nil) {
        openRequest = OpenRequest(viaKeyboard: viaKeyboard, targetTab: targetTab)
    }

    func requestSelectTab(_ tab: HistoryFilter) {
        tabSwitchRequest = TabSwitchRequest(tab: tab)
    }
}

/// Borderless panel anchored under the status item, or next to the pointer in
/// the cursor-follow history style (no edge-drawer slide).
@MainActor
final class MenuBarDropdownController: NSObject {
    let session = MenuBarDropdownSession()
    private let panel: DrawerPanel
    /// 下拉菜单隐藏后释放子视图持有的预览资源。
    private let contentVisibility = PanelVisibilityState()
    private var localMouseMonitor: Any?
    private var globalMouseMonitor: Any?
    private var isAnimatingHide = false
    private var isMenuTracking = false
    #if PASTEPLUS_DEBUG_TOOLS
    /// 控制通道截图时保持下拉面板不因失焦或外部点击收起。
    private var isAutoHideSuspended = false
    #else
    private var isAutoHideSuspended: Bool { false }
    #endif
    private var transitionID = UUID()
    private var ignoredOutsideClickUntil: Date?
    /// 打开后短时间内被本应用其他窗口抢走焦点时取回焦点，见 `windowDidResignKey`。
    private var reclaimKeyUntil: Date?
    private var openedAt: Date?
    private static let reclaimKeyInterval: TimeInterval = 0.8
    nonisolated private static let resignKeySettleNanoseconds: UInt64 = 120_000_000
    /// Frame of the status item button, excluded from outside-click dismissal.
    private var statusButtonFrame: NSRect = .zero
    /// 最近一次同步到本窗口的主题版本号，用于跳过隐藏窗口的冗余重绘并在显示前补齐。
    private var appliedThemeRevision: UInt = .max
    /// 下拉面板底层的原生毛玻璃容器（位于 NSHostingView 之下）。
    private weak var vibrancyContainer: PanelVibrancyContainerView?

    var isVisible: Bool {
        panel.isVisible && !isAnimatingHide
    }

    #if PASTEPLUS_DEBUG_TOOLS
    var windowNumber: Int {
        panel.windowNumber
    }

    var windowFrame: NSRect {
        panel.frame
    }

    var windowLevel: Int {
        panel.level.rawValue
    }

    func setAutoHideSuspended(_ suspended: Bool) {
        isAutoHideSuspended = suspended
        if suspended {
            removeOutsideClickMonitors()
        } else if isVisible {
            installOutsideClickMonitors()
        }
    }
    #endif

    override init() {
        let size = NSSize(
            width: MenuBarDropdownLayout.preferredWidth,
            height: MenuBarDropdownLayout.preferredHeight
        )
        panel = DrawerPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: true
        )
        super.init()
        panel.title = "PastePlus"
        applyTheme(force: true)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.isReleasedWhenClosed = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.delegate = self
        panel.hasShadow = true
        NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            guard Thread.isMainThread else { return }
            MainActor.assumeIsolated {
                guard let self, self.panel.isVisible else { return }
                self.isMenuTracking = true
            }
        }
        NotificationCenter.default.addObserver(
            forName: NSMenu.didEndTrackingNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            guard Thread.isMainThread else { return }
            MainActor.assumeIsolated {
                self?.isMenuTracking = false
            }
        }
    }

    func setContent<Content: View>(_ content: Content) {
        let hosting = NSHostingView(rootView: PanelVisibilityHost(visibility: contentVisibility, content: content))
        hosting.appearance = PanelTheme.nsAppearance
        let container = PanelVibrancyContainerView(hostingView: hosting, cornerRadiusOverride: 10)
        vibrancyContainer = container
        panel.contentView = container
    }

    func applyTheme(force: Bool = false) {
        let currentRevision = PanelThemeController.shared.revision
        if !force && !panel.isVisible {
            return
        }
        appliedThemeRevision = currentRevision
        let nsAppearance = PanelTheme.nsAppearance
        panel.appearance = nsAppearance
        panel.contentView?.appearance = nsAppearance
        vibrancyContainer?.applyTheme()
        panel.contentView?.needsLayout = true
        panel.contentView?.needsDisplay = true
        panel.invalidateShadow()
    }

    private func applyThemeIfNeeded() {
        if appliedThemeRevision != PanelThemeController.shared.revision {
            applyTheme(force: true)
        } else {
            vibrancyContainer?.applyTheme()
        }
    }

    func flushHiddenLayoutIfNeeded() {
        guard !panel.isVisible else { return }
        panel.contentView?.needsLayout = true
        panel.contentView?.layoutSubtreeIfNeeded()
    }

    func toggle(relativeTo statusButton: NSStatusBarButton?) {
        if isVisible {
            hide()
        } else {
            show(relativeTo: statusButton)
        }
    }

    func show(relativeTo statusButton: NSStatusBarButton?) {
        applyThemeIfNeeded()
        beginShowing()
        contentVisibility.isVisible = true
        updateAnchor(from: statusButton)
        session.requestOpen(viaKeyboard: false)
        present()
    }

    /// 跟随光标：在指针所在屏幕上，按上下左右的剩余空间放下整个面板。
    func show(atCursor cursor: NSPoint, targetTab: HistoryFilter? = nil) {
        applyThemeIfNeeded()
        beginShowing()
        contentVisibility.isVisible = true
        statusButtonFrame = .zero
        let screen = NSScreen.screens.first { NSMouseInRect(cursor, $0.frame, false) }
            ?? NSScreen.main ?? NSScreen.screens[0]
        let frame = CursorPanelAnchor.frame(
            cursor: PanelPoint(x: cursor.x, y: cursor.y),
            screenVisibleFrame: PanelScreenFrame(rect: screen.visibleFrame)
        )
        panel.setFrame(NSRect(frame), display: true)
        panel.alphaValue = 1
        session.requestOpen(viaKeyboard: true, targetTab: targetTab)
        present()
    }

    func selectTab(_ tab: HistoryFilter) {
        session.requestSelectTab(tab)
    }

    private func present() {
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        // Avoid dismissing from the same click that opened the panel.
        ignoredOutsideClickUntil = Date().addingTimeInterval(0.25)
        openedAt = Date()
        reclaimKeyUntil = Date().addingTimeInterval(Self.reclaimKeyInterval)
        installOutsideClickMonitors()
    }

    func hide(animated: Bool = true) {
        guard panel.isVisible else {
            contentVisibility.isVisible = false
            return
        }
        removeOutsideClickMonitors()
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            transitionID = UUID()
            panel.orderOut(nil)
            contentVisibility.isVisible = false
            panel.alphaValue = 1
            isAnimatingHide = false
            return
        }
        let id = beginHiding()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.10
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor in
                self?.finishHide(id: id)
            }
        }
    }

    private func updateAnchor(from statusButton: NSStatusBarButton?) {
        let preferred = NSSize(
            width: MenuBarDropdownLayout.preferredWidth,
            height: MenuBarDropdownLayout.preferredHeight
        )
        guard let button = statusButton,
              let buttonWindow = button.window else {
            if let screen = NSScreen.main {
                let frame = MenuBarDropdownAnchor.frame(
                    buttonFrame: PanelScreenFrame(
                        x: screen.visibleFrame.midX - 14,
                        y: screen.visibleFrame.maxY - 24,
                        width: 28,
                        height: 24
                    ),
                    screenVisibleFrame: PanelScreenFrame(rect: screen.visibleFrame)
                )
                panel.setFrame(NSRect(frame), display: true)
            }
            return
        }

        let buttonBounds = button.convert(button.bounds, to: nil)
        let buttonScreenFrame = buttonWindow.convertToScreen(buttonBounds)
        statusButtonFrame = buttonScreenFrame.insetBy(dx: -4, dy: -4)

        let screen = buttonWindow.screen ?? NSScreen.main ?? NSScreen.screens[0]
        let frame = MenuBarDropdownAnchor.frame(
            buttonFrame: PanelScreenFrame(rect: buttonScreenFrame),
            preferredWidth: preferred.width,
            preferredHeight: preferred.height,
            screenVisibleFrame: PanelScreenFrame(rect: screen.visibleFrame)
        )
        panel.setFrame(NSRect(frame), display: true)
        panel.alphaValue = 1
    }

    private func beginShowing() {
        transitionID = UUID()
        isAnimatingHide = false
        panel.alphaValue = 1
    }

    private func beginHiding() -> UUID {
        let id = UUID()
        transitionID = id
        isAnimatingHide = true
        return id
    }

    private func finishHide(id: UUID) {
        guard transitionID == id else {
            return
        }
        panel.orderOut(nil)
        contentVisibility.isVisible = false
        panel.alphaValue = 1
        isAnimatingHide = false
    }

    private func installOutsideClickMonitors() {
        guard panel.isVisible else { return }
        if localMouseMonitor == nil {
            localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                let clickPoint = NSEvent.mouseLocation
                Task { @MainActor in
                    self?.hideIfClickIsOutside(at: clickPoint)
                }
                return event
            }
        }
        if globalMouseMonitor == nil {
            globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                let clickPoint = NSEvent.mouseLocation
                Task { @MainActor in
                    self?.hideIfClickIsOutside(at: clickPoint)
                }
            }
        }
    }

    private func hideIfClickIsOutside(at clickPoint: NSPoint) {
        guard isVisible, !isMenuTracking, !isAutoHideSuspended, !session.isDragging else {
            return
        }
        if let ignoredOutsideClickUntil, Date() < ignoredOutsideClickUntil {
            return
        }
        if panel.frame.contains(clickPoint) || statusButtonFrame.contains(clickPoint) {
            return
        }
        // 点在面板弹出的收藏夹网格气泡里，不算点到外面。
        if ownedPopoverWindows.contains(where: { $0.frame.contains(clickPoint) }) {
            return
        }
        hide(animated: true)
    }

    /// 面板弹出的气泡窗口（收藏夹网格）。气泡拿到焦点或被点击时面板不能收起。
    private var ownedPopoverWindows: [NSWindow] {
        let children = panel.childWindows ?? []
        let popovers = NSApp.windows.filter { window in
            window.isVisible && String(describing: type(of: window)).contains("Popover")
        }
        return (children + popovers).filter(\.isVisible)
    }

    private func removeOutsideClickMonitors() {
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
    }
}

extension MenuBarDropdownController: NSWindowDelegate {
    nonisolated func windowWillClose(_ notification: Notification) {
        Task { @MainActor [weak self] in
            // 重新打开后到达的旧关闭回调不能暂停新一轮预览。
            guard let self, !self.panel.isVisible else { return }
            self.transitionID = UUID()
            self.isAnimatingHide = false
            self.contentVisibility.isVisible = false
            self.removeOutsideClickMonitors()
        }
    }

    nonisolated func windowDidResignKey(_ notification: Notification) {
        Task { @MainActor [weak self] in
            // 应用激活过程中焦点会在本应用窗口间来回切换（录屏控制条、面板自身），
            // 等切换稳定后再判断；面板已经重新拿到焦点就什么都不做。
            try? await Task.sleep(nanoseconds: Self.resignKeySettleNanoseconds)
            guard let self, self.isVisible, !self.isMenuTracking, !self.isAutoHideSuspended, !self.session.isDragging,
                  !self.panel.isKeyWindow else {
                return
            }
            // Keep open when a child sheet/popover/settings takes key.
            if NSApp.modalWindow != nil {
                return
            }
            // 收藏夹网格气泡拿到焦点：它是面板弹出来的，面板保持打开。
            if let keyWindow = NSApp.keyWindow, self.ownedPopoverWindows.contains(where: { $0 === keyWindow }) {
                return
            }
            let keyWindow = NSApp.keyWindow
            let keyWindowName = keyWindow.map { "\(type(of: $0))(\($0.title))" } ?? "none"
            let sinceOpen = self.openedAt.map { Int(Date().timeIntervalSince($0) * 1000) } ?? -1
            // 打开后不久被本应用其他窗口拿走焦点，而本应用仍在前台：这是激活时系统把焦点
            // 还给了原来的焦点窗口（如录屏控制条），不是用户操作，面板取回焦点而不是收起。
            if let reclaimKeyUntil = self.reclaimKeyUntil, Date() < reclaimKeyUntil, NSApp.isActive {
                DiagnosticLogger.info(.panel, "dropdown reclaim key from=\(keyWindowName) sinceOpen=\(sinceOpen)ms")
                self.panel.makeKey()
                return
            }
            if PanelScreenFrame(rect: self.panel.frame).contains(
                PanelPoint(x: NSEvent.mouseLocation.x, y: NSEvent.mouseLocation.y)
            ) {
                return
            }
            DiagnosticLogger.info(
                .panel,
                "dropdown hide reason=resignKey key=\(keyWindowName) active=\(NSApp.isActive) sinceOpen=\(sinceOpen)ms"
            )
            self.hide(animated: true)
        }
    }
}

private extension PanelScreenFrame {
    init(rect: NSRect) {
        self.init(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
    }
}

private extension NSRect {
    init(_ frame: PanelScreenFrame) {
        self.init(x: frame.x, y: frame.y, width: frame.width, height: frame.height)
    }
}
