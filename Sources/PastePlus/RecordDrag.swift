import AppKit
import Combine
import PastePlusCore
import SwiftUI

/// 卡片和格子的拖拽，交给所在的面板处理。
struct RecordDragHandlers {
    var began: (HistoryPanelItem, RecordLift) -> Void
    var ended: (HistoryPanelItem, RecordDragEnd) -> Void
    /// 原始数据已经不在了，拖不起来。
    var failed: () -> Void
}

/// 一个历史面板里的拖拽，从拎起到落地。晾衣架、卡片栏和菜单栏列表共用。
///
/// 拖放会话的结束回调不一定送达（源视图被释放、面板被隐藏、形态被切换），
/// 因此这份状态必须能被面板控制器在外部强制复位，
/// 否则窗口会永久失去鼠标响应、界面停留在拖拽中。
@MainActor
final class RecordDragState: ObservableObject {
    struct Lifted: Equatable {
        let itemID: HistoryPanelItemID
        /// 几条一起拎起时，它们的卡片都要变淡。
        let recordIDs: Set<UUID>

        func contains(_ item: HistoryPanelItem) -> Bool {
            item.id == itemID || recordIDs.count > 1 && item.record.map { recordIDs.contains($0.id) } == true
        }
    }

    /// 松手以后怎么收尾。
    enum Landing {
        /// 发给了一台设备，进度由设备栏显示。
        case sent
        /// 停在收不到的设备上，原因已经写在上面了。
        case refused
        /// 目标应用自己收下了。
        case accepted
        /// 放弃了，卡片回到原位。
        case cancelled
        /// 目标应用不接收拖放，一次又只能粘贴一条，卡片回到原位。
        case severalNotAccepted
        /// 目标应用不接收拖放，改成粘贴过去。
        case paste(ClipboardRecord, NSRunningApplication)

        var isReturned: Bool {
            switch self {
            case .cancelled, .severalNotAccepted: true
            default: false
            }
        }
    }

    /// 被拎起的卡片，原处留一个淡影。放弃以后要等卡片飞回来才复原。
    @Published private(set) var lifted: Lifted?
    /// 已经松手，卡片正在飞回来。
    @Published private(set) var isReturning = false
    /// 正在往别的应用里粘贴。面板会失去焦点，但不能因此收起来。
    @Published private(set) var isPasting = false
    private var lift: RecordLift?
    /// 在哪张卡片上拎起来的，要飞回那里。
    private var cardID: UUID?
    private var endedAt: TimeInterval = 0
    private var pasting: Task<Void, Never>?
    private let host: DeviceBar.Host
    /// 拖拽起点（屏幕坐标），用于识别「原地松手」这种取消操作。
    private var origin = NSPoint.zero
    /// 当前拖放会话的标识，用于区分正常结束（含气泡已关闭的源视图）与面板复位后迟到的旧回调。
    private var sessionTracker = ClotheslineDropPolicy.SessionTracker()

    init(host: DeviceBar.Host) {
        self.host = host
        #if PASTEPLUS_DEBUG_TOOLS
        Self.debugStates[host] = self
        #endif
    }

    #if PASTEPLUS_DEBUG_TOOLS
    /// 截图用：不经过鼠标，由调试命令代替拎起和松手。
    static var debugStates: [DeviceBar.Host: RecordDragState] = [:]
    #endif

    var isDragging: Bool { lifted != nil && !isReturning }

    /// 取消拖拽的那一下 Esc 按得久了会送到面板，不能再当成关闭面板。
    var takesEscape: Bool { isDragging || ProcessInfo.processInfo.systemUptime - endedAt < 0.6 }

    /// - Parameter isFromPopover: 从收藏夹的网格气泡里拎起来的。
    func begin(_ item: HistoryPanelItem, _ lift: RecordLift, isFromPopover: Bool = false) {
        sessionTracker.begin(lift.id)
        (self.lift, origin, cardID, isReturning) = (lift, NSEvent.mouseLocation, item.stableUUID, false)
        lifted = Lifted(itemID: item.id, recordIDs: Set(lift.records.map(\.id)))
        DeviceBar.shared.beginDrag(lift, from: host, isFromPopover: isFromPopover)
    }

    /// 拖拽结束，复原全部状态。
    /// - Returns: 面板隐藏、形态切换或新拖拽已经提前复位时是空的，旧会话迟到的回调要忽略。
    func end(_ end: RecordDragEnd) -> Landing? {
        guard sessionTracker.matches(end.liftID), let lift else { return nil }
        endedAt = ProcessInfo.processInfo.systemUptime
        let landing = landing(of: end, lift: lift)
        if landing.isReturned, let start = end.imageFrame, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            flyBack(lift, from: start)
        } else {
            reset()
        }
        return landing
    }

    private func landing(of end: RecordDragEnd, lift: RecordLift) -> Landing {
        let (point, isInsidePanel) = (end.point, DeviceBar.shared.takesBack(at: end.point))
        switch DeviceBar.shared.endDrag(at: point, isCancelled: end.reason == .cancelledByUser) {
        case .sent: return .sent
        case .refused: return .refused
        case .elsewhere: break
        }
        // 目标已原生接收载荷，不需要再粘贴；否则按结束原因与位移决定后续。
        let outcome = ClotheslineDropPolicy.outcome(
            operationAccepted: !end.operation.isEmpty, dropDistance: hypot(point.x - origin.x, point.y - origin.y),
            reason: end.reason, isInsidePanel: isInsidePanel
        )
        switch outcome {
        case .acceptedNatively: return .accepted
        case .cancelled: return .cancelled
        case .needsSynthesizedPaste:
            guard let target = RecordDrop.target(at: point) else { return .cancelled }
            guard lift.records.count == 1 else { return .severalNotAccepted }
            return .paste(lift.records[0], target)
        }
    }

    /// 面板马上恢复，卡片从松手的地方飞回去，到了以后淡影才变回卡片。
    private func flyBack(_ lift: RecordLift, from start: NSRect) {
        sessionTracker.reset()
        self.lift = nil
        isReturning = true
        let card = cardID.flatMap { DragSourceNSView.card($0) }
        CardFlight.back(lift.image, from: start, to: card?.frame, above: card?.view.window ?? DeviceBar.shared.window(of: host)) { [weak self] in
            // 飞到一半又拎起了别的卡片。
            guard let self, isReturning else { return }
            (lifted, isReturning) = (nil, false)
        }
    }

    /// 粘贴时目标应用要到前台来，等它稳定了再恢复自动收起。
    func holdOpenWhilePasting() {
        pasting?.cancel()
        isPasting = true
        pasting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            self?.isPasting = false
        }
    }

    func reset() {
        guard lifted != nil || sessionTracker.isActive else { return }
        sessionTracker.reset()
        (lift, lifted, isReturning) = (nil, nil, false)
    }
}

/// 目标应用不接收拖放时的降级粘贴。
@MainActor
enum RecordDrop {
    /// 松手的地方能粘贴的应用。松在桌面或者空白处时没有。
    static func target(at point: NSPoint) -> NSRunningApplication? {
        guard let application = ClotheslineDropResolver.application(atScreenPoint: point),
              ClotheslineDropPolicy.takesPaste(bundleIdentifier: application.bundleIdentifier) else { return nil }
        return application
    }

    /// - Parameter finish: 要给用户看的结果，以及有没有粘贴过去。
    static func paste(_ record: ClipboardRecord, into target: NSRunningApplication, source: String, finish: @escaping (HistoryFeedback, Bool) -> Void) {
        PasteController.paste(record: record, targetApplication: target, source: source) { result in
            switch result {
            case .pasted:
                SoundFeedbackManager.shared.play(.clipboardPaste)
                finish(.dragPastedToTarget, true)
            case .copiedNoTarget, .activationFailed: finish(.dragCopiedToClipboardOnly, false)
            case .writeFailed: finish(.persistenceFailed, false)
            case .copiedNeedsPermission: finish(.dragNeedsPermission, false)
            }
        }
    }
}

extension HistoryPanelViewModel {
    /// 拎起一张卡片时带走哪些记录：它已经勾上时，勾上的都跟着走。
    func dragRecords(for item: HistoryPanelItem) -> [ClipboardRecord] {
        guard let record = item.pasteRecord else { return [] }
        guard isMultiSelecting, isChecked(item) else { return [record] }
        return multiSelectedInOrder
    }

    /// 松手以后的收尾。
    /// - Parameter staysOpen: 粘贴过去以后面板不收起，和目标应用自己收下时一样。
    func finishDrag(_ landing: RecordDragState.Landing, source: String, staysOpen: Bool = false) {
        switch landing {
        case .sent:
            exitMultiSelect()
        case .refused, .cancelled:
            // 卡片回到原位、工具栏回来，已经看得出是取消了。
            break
        case .accepted:
            exitMultiSelect()
            showFeedback(.dragAcceptedNatively)
        case .severalNotAccepted:
            showFeedback(.dragSeveralNotAccepted)
        case let .paste(record, target):
            RecordDrop.paste(record, into: target, source: source) { [weak self] feedback, isPasted in
                self?.showFeedback(feedback)
                if isPasted, !staysOpen { self?.onClose() }
            }
        }
    }

    func dragFailed() {
        appState.showClipboardFeedback(L("无法拖放：原始数据不可用，或文件已被移动或删除。请重新复制后再试。", "Cannot drag: original data is unavailable, or the file was moved or deleted. Copy again and retry."))
    }
}

extension View {
    /// 让一张卡片或一行能被拖走。左键都交给拖拽源判断：按下移开是拖走，原地松开是点击。
    /// 悬停和右键菜单不受影响。
    func recordDragSource(
        _ item: HistoryPanelItem, corner: CGFloat, isLifted: Bool, selectsOnRelease: Bool = false,
        records: @escaping () -> [ClipboardRecord], handlers: RecordDragHandlers,
        onClick: @escaping (NSEvent.ModifierFlags) -> Void, onDoubleClick: @escaping (NSEvent.ModifierFlags) -> Void = { _ in }
    ) -> some View {
        modifier(RecordDragSourceModifier(
            item: item, corner: corner, isLifted: isLifted, selectsOnRelease: selectsOnRelease,
            records: records, handlers: handlers, onClick: onClick, onDoubleClick: onDoubleClick
        ))
    }
}

struct RecordDragSourceModifier: ViewModifier {
    let item: HistoryPanelItem
    let corner: CGFloat
    let isLifted: Bool
    let selectsOnRelease: Bool
    /// 地方小，发送进度只写百分比。
    var isCompact = false
    let records: () -> [ClipboardRecord]
    let handlers: RecordDragHandlers
    let onClick: (NSEvent.ModifierFlags) -> Void
    var onDoubleClick: (NSEvent.ModifierFlags) -> Void = { _ in }

    @State private var isPressed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: isCompact ? .trailing : .bottomTrailing) {
                if let record = item.record { OutgoingBadge(recordID: record.id, isCompact: isCompact).padding(isCompact ? 8 : 6) }
            }
            // 按下时微微沉一点，拎走以后原处留一个淡影：松手没发出去，卡片会回到这里。
            .scaleEffect(isPressed && !reduceMotion ? 0.985 : 1)
            .opacity(isLifted ? 0.35 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isPressed)
            .animation(.easeOut(duration: 0.18), value: isLifted)
            .overlay {
                ClotheslineDragSourceView(
                    records: records, clickID: item.stableUUID, isLeftClickOnly: true,
                    selectsOnRelease: selectsOnRelease, corner: corner,
                    onSelect: onClick, onDoubleTap: onDoubleClick,
                    onDragBegan: { handlers.began(item, $0) },
                    onDragEnded: { handlers.ended(item, $0) },
                    onPressChange: { isPressed = $0 },
                    onDragFailed: handlers.failed
                )
            }
    }
}
