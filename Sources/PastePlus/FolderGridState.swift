import AppKit
import PastePlusCore
import SwiftUI

/// 收藏夹网格气泡的状态：打开了哪个收藏夹、气泡挂在哪张卡片上、里面的记录和选中项。
///
/// 晾衣架、标准卡片栏和跟随光标的小面板共用这一份，网格的交互因此在三处完全一致；
/// 各处只通过回调决定粘贴、右键菜单、编辑和收集具体怎么做。
@MainActor
final class FolderGridState: ObservableObject {
    let appState: AppState

    @Published private(set) var openFolderID: UUID?
    /// 气泡挂在哪张卡片上，由各面板自己定义标识。
    @Published private(set) var anchor: AnyHashable?
    /// 打开的收藏夹的记录，按放入时间倒序。
    @Published private(set) var members: [ClipboardRecord] = []
    @Published var selectedRecordID: UUID?
    /// 记录读取完之前网格显示加载中。
    @Published private(set) var isLoaded = false

    /// 网格里粘贴一条记录。调用前网格已经关闭。
    var onPaste: (_ folderID: UUID, _ record: ClipboardRecord, _ stripFormatting: Bool) -> Void = { _, _, _ in }
    /// 网格里一格的右键菜单。
    var menuEntries: (_ folderID: UUID, _ record: ClipboardRecord) -> [HistoryMenuEntry] = { _, _ in [] }
    /// 气泡顶部的「重命名和颜色」。调用前网格已经关闭。
    var onEdit: (ClipboardGroup) -> Void = { _ in }
    var onToggleCollecting: (ClipboardGroup) -> Void = { _ in }
    var onToggleFavorite: (ClipboardRecord) -> Void = { _ in }
    var onExport: (ClipboardGroup) -> Void = { _ in }

    /// 最近一次网格被关掉的收藏夹和时间。点卡片关掉网格时，
    /// 气泡先收到外部点击关闭，卡片随后收到点击，不能马上又打开。
    private var dismissal: (id: UUID, date: Date)?
    private var loadTask: Task<Void, Never>?

    init(appState: AppState) {
        self.appState = appState
    }

    var summary: ClipboardGroupSummary? {
        openFolderID.flatMap { id in appState.groups.first { $0.id == id } }
    }

    var selectedRecord: ClipboardRecord? {
        selectedRecordID.flatMap { id in members.first { $0.id == id } }
    }

    func isAnchor(_ id: AnyHashable) -> Bool {
        openFolderID != nil && anchor == id
    }

    /// 单击打开网格。已经打开、或刚被这次点击关掉时不动。
    func click(_ id: UUID, anchor: AnyHashable) {
        guard openFolderID != id else { return }
        if let dismissal, dismissal.id == id, Date().timeIntervalSince(dismissal.date) < 0.4 {
            return
        }
        open(id, anchor: anchor)
    }

    /// 回车、空格：打开或关闭。
    func toggle(_ id: UUID, anchor: AnyHashable) {
        if openFolderID == id {
            close()
        } else {
            open(id, anchor: anchor)
        }
    }

    func open(_ id: UUID, anchor: AnyHashable) {
        loadTask?.cancel()
        dismissal = nil
        self.anchor = anchor
        openFolderID = id
        members = []
        selectedRecordID = nil
        isLoaded = false
        reload()
    }

    func close() {
        loadTask?.cancel()
        loadTask = nil
        guard let id = openFolderID else { return }
        dismissal = (id, Date())
        openFolderID = nil
        anchor = nil
        members = []
        selectedRecordID = nil
        isLoaded = false
    }

    /// 成员关系或历史变化后重新读取打开的收藏夹。
    func reload() {
        guard let folderID = openFolderID else { return }
        loadTask?.cancel()
        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let members = await self.appState.groupMembers(groupID: folderID)
            guard !Task.isCancelled, self.openFolderID == folderID else { return }
            // 收藏夹已被删除时自动关闭。
            guard self.appState.group(id: folderID) != nil else {
                self.close()
                return
            }
            self.members = members
            self.isLoaded = true
            if let selected = self.selectedRecordID, !members.contains(where: { $0.id == selected }) {
                self.selectedRecordID = nil
            }
            if self.selectedRecordID == nil {
                self.selectedRecordID = members.first?.id
            }
        }
    }

    func paste(_ record: ClipboardRecord, stripFormatting: Bool = false) {
        guard let folderID = openFolderID else { return }
        close()
        onPaste(folderID, record, stripFormatting)
    }

    func edit(_ folder: ClipboardGroup) {
        close()
        onEdit(folder)
    }

    /// 网格的键盘：方向键移动，回车粘贴，Esc 关闭，收藏快捷键切换收藏。
    func handleKey(_ event: NSEvent, columns: Int) -> Bool {
        let members = members
        let index = selectedRecordID.flatMap { id in members.firstIndex { $0.id == id } }
        func move(_ offset: Int) {
            guard !members.isEmpty else { return }
            let next = min(max((index ?? 0) + (index == nil ? 0 : offset), 0), members.count - 1)
            selectedRecordID = members[next].id
        }
        switch event.keyCode {
        case 53:
            close()
            return true
        case 123: move(-1); return true
        case 124: move(1); return true
        case 126: move(-columns); return true
        case 125: move(columns); return true
        case 36, 76:
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard modifiers.intersection([.command, .option, .control]).isEmpty else { return false }
            if let record = selectedRecord {
                paste(record, stripFormatting: modifiers.contains(.shift))
            }
            return true
        default:
            if appState.settings.favoriteHotKey.matches(event), let record = selectedRecord {
                onToggleFavorite(record)
                return true
            }
            return false
        }
    }
}
