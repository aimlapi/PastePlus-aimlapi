import AppKit
import Combine
import PastePlusCore
import SwiftUI

/// 卡片和格子的拖拽，交给所在的面板处理。
struct RecordDragHandlers {
    var began: (HistoryPanelItem, RecordLift) -> Void
    var ended: (HistoryPanelItem, UUID, NSPoint, NSDragOperation, ClotheslineDropPolicy.EndReason) -> Void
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
        case cancelled
        /// 目标应用不接收拖放，改成粘贴过去。
        case paste([ClipboardRecord])
    }

    /// 正在被拎起的卡片。
    @Published private(set) var lifted: Lifted?
    private var lift: RecordLift?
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

    var isDragging: Bool { lifted != nil }

    /// - Parameter isFromPopover: 从收藏夹的网格气泡里拎起来的。
    func begin(_ item: HistoryPanelItem, _ lift: RecordLift, isFromPopover: Bool = false) {
        sessionTracker.begin(lift.id)
        (self.lift, origin) = (lift, NSEvent.mouseLocation)
        lifted = Lifted(itemID: item.id, recordIDs: Set(lift.records.map(\.id)))
        DeviceBar.shared.beginDrag(lift, from: host, isFromPopover: isFromPopover)
    }

    /// 拖拽结束，复原全部状态。
    /// - Returns: 面板隐藏、形态切换或新拖拽已经提前复位时是空的，旧会话迟到的回调要忽略。
    func end(_ sessionID: UUID, at point: NSPoint, operation: NSDragOperation, reason: ClotheslineDropPolicy.EndReason) -> Landing? {
        guard sessionTracker.matches(sessionID), let lift else { return nil }
        defer { reset() }
        let isInsidePanel = DeviceBar.shared.takesBack(at: point)
        switch DeviceBar.shared.endDrag(at: point, isCancelled: reason == .cancelledByUser) {
        case .sent: return .sent
        case .refused: return .refused
        case .elsewhere: break
        }
        // 目标已原生接收载荷，不需要再粘贴；否则按结束原因与位移决定后续。
        let outcome = ClotheslineDropPolicy.outcome(
            operationAccepted: !operation.isEmpty, dropDistance: hypot(point.x - origin.x, point.y - origin.y),
            reason: reason, isInsidePanel: isInsidePanel
        )
        return switch outcome {
        case .acceptedNatively: .accepted
        case .cancelled: .cancelled
        case .needsSynthesizedPaste: .paste(lift.records)
        }
    }

    func reset() {
        guard lifted != nil || sessionTracker.isActive else { return }
        sessionTracker.reset()
        lift = nil
        lifted = nil
    }
}

/// 目标应用不接收拖放时的降级粘贴。
@MainActor
enum RecordDrop {
    /// 落点下面认不出应用时的兜底：面板打开前的前台应用。
    static var fallbackTarget: () -> NSRunningApplication? = { nil }

    /// - Parameter finish: 要给用户看的结果，以及有没有粘贴过去。
    static func paste(
        _ records: [ClipboardRecord], at point: NSPoint, source: String, finish: @escaping (HistoryFeedback, Bool) -> Void
    ) {
        guard records.count == 1, let record = records.first else { return finish(.dragSeveralNotAccepted, false) }
        // 用落点做 AX 命中测试找到目标 App，复用既有的粘贴管线。
        guard let target = ClotheslineDropResolver.application(atScreenPoint: point) ?? fallbackTarget() else {
            // 连兜底目标都没有，只把内容留在剪贴板里。
            let isCopied = ClipboardCoordinator.shared.writeRecord(record, policy: .share)
            return finish(isCopied ? .dragCopiedToClipboardOnly : .persistenceFailed, false)
        }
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
    func finishDrag(_ landing: RecordDragState.Landing, at point: NSPoint, source: String) {
        switch landing {
        case .sent:
            exitMultiSelect()
        case .refused:
            break
        case .accepted:
            exitMultiSelect()
            showFeedback(.dragAcceptedNatively)
        case .cancelled:
            // 卡片滑回原位、工具栏回来，已经看得出是取消了。晾衣架透明，卡片松在下面的应用上，要说一声。
            if source == "clothesline-drop" { showFeedback(.dragCancelled) }
        case let .paste(records):
            RecordDrop.paste(records, at: point, source: source) { [weak self] feedback, isPasted in
                self?.showFeedback(feedback)
                if isPasted { self?.onClose() }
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
                    onDragEnded: { handlers.ended(item, $0, $1, $2, $3) },
                    onPressChange: { isPressed = $0 },
                    onDragFailed: handlers.failed
                )
            }
    }
}
