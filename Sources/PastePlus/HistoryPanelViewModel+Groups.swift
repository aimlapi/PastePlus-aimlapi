import AppKit
import PastePlusCore
import SwiftUI

// MARK: - 收藏夹（代码里沿用 group）

extension HistoryPanelViewModel {
    /// 当前列表里每条记录所在收藏夹的颜色。只在列表重建时算一次，卡片重绘时直接查表。
    func rebuildGroupColors() {
        guard !appState.groupMembership.isEmpty else {
            if !displayedGroupColors.isEmpty { displayedGroupColors = [:] }
            return
        }
        var colors: [UUID: [Int]] = [:]
        for item in displayedItems {
            guard let record = item.record, colors[record.id] == nil else { continue }
            let indexes = appState.groupColorIndexes(for: record.id)
            if !indexes.isEmpty { colors[record.id] = indexes }
        }
        if colors != displayedGroupColors { displayedGroupColors = colors }
    }

    // MARK: 收藏夹网格

    var openFolderSummary: ClipboardGroupSummary? {
        folderGrid.summary
    }

    /// 气泡是否挂在这张卡片上。
    func isFolderAnchor(_ item: HistoryPanelItem) -> Bool {
        folderGrid.isAnchor(AnyHashable(item.id))
    }

    /// 记录右键「打开收藏夹」：记录在哪些收藏夹里就列哪些，气泡从这张卡片上弹出。
    func openFolderEntries(for record: ClipboardRecord, item: HistoryPanelItem) -> [HistoryMenuEntry] {
        let folders = (appState.groupMembership[record.id] ?? []).compactMap(appState.group(id:))
        guard !folders.isEmpty else { return [] }
        if folders.count == 1, let folder = folders.first {
            return [.action(L("打开收藏夹「\(folder.name)」", "Open Collection \"\(folder.name)\""), symbol: "square.grid.2x2") { [weak self] in
                self?.openFolder(folder.id, anchor: item.id)
            }]
        }
        return [.submenu(L("打开收藏夹", "Open Collection"), symbol: "square.grid.2x2", folders.map { folder in
            .action(folder.name) { [weak self] in
                self?.openFolder(folder.id, anchor: item.id)
            }
        })]
    }

    /// 单击收藏夹卡片：打开网格。已经打开、或刚被这次点击关掉时不动。
    func clickFolder(_ id: UUID) {
        folderGrid.click(id, anchor: AnyHashable(HistoryPanelItemID.group(id)))
    }

    /// 空格：打开或关闭网格。
    func toggleFolder(_ id: UUID) {
        if openFolderID == id {
            closeFolder()
        } else {
            openFolder(id)
        }
    }

    /// - Parameter anchor: 气泡挂在哪张卡片上，默认是收藏夹卡片本身。
    func openFolder(_ id: UUID, anchor: HistoryPanelItemID? = nil) {
        let anchor = anchor ?? .group(id)
        selectedItemID = anchor
        folderGrid.open(id, anchor: AnyHashable(anchor))
    }

    func closeFolder() {
        folderGrid.close()
    }

    /// 成员关系或历史变化后重新读取打开的收藏夹。
    func reloadFolderMembers() {
        folderGrid.reload()
    }

    // MARK: 新建与编辑

    /// 打开新建收藏夹浮层，默认名称取第一条记录的开头。
    func beginNewGroup(recordIDs: [UUID]) {
        let ids = recordIDs.isEmpty ? (selectedRecord.map { [$0.id] } ?? []) : recordIDs
        groupDraftRecordIDs = ids
        let firstRecord = ids.first.flatMap(knownRecord(id:))
        groupDraftName = ClipboardGroupPalette.defaultName(for: firstRecord)
        groupDraftColorIndex = appState.nextGroupColorIndex
        groupDraftCollects = false
        inspectorMode = .newGroup
    }

    func beginEditGroup(_ group: ClipboardGroup) {
        groupDraftName = group.name
        groupDraftColorIndex = group.colorIndex
        groupDraftCollects = appState.collectingGroupID == group.id
        groupDraftRecordIDs = []
        inspectorMode = .editGroup(group.id)
    }

    var canConfirmGroupDraft: Bool {
        !groupDraftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func confirmGroupDraft() {
        guard canConfirmGroupDraft, let mode = inspectorMode else { return }
        let name = groupDraftName
        let colorIndex = groupDraftColorIndex
        let collects = groupDraftCollects
        let recordIDs = groupDraftRecordIDs
        Task { @MainActor in
            switch mode {
            case .newGroup:
                guard let group = await appState.createGroup(
                    name: name,
                    colorIndex: colorIndex,
                    recordIDs: recordIDs,
                    startCollecting: collects
                ) else {
                    showFeedback(.persistenceFailed)
                    return
                }
                inspectorMode = nil
                exitMultiSelect()
                showFeedback(collects ? .groupCollecting(group.name) : .groupCreated(count: recordIDs.count))
            case .editGroup(let id):
                guard await appState.updateGroup(id, name: name, colorIndex: colorIndex) else {
                    showFeedback(.persistenceFailed)
                    return
                }
                if collects {
                    appState.startCollecting(into: id)
                } else if appState.collectingGroupID == id {
                    appState.stopCollecting()
                }
                inspectorMode = nil
            case .todo, .qrCode, .imageOCR:
                return
            }
        }
    }

    // MARK: 成员

    /// 把记录放进或移出收藏夹。放进去的同时收藏；移出后仍是收藏。
    func setMembership(_ recordIDs: [UUID], groupID: UUID, isMember: Bool) {
        guard !recordIDs.isEmpty else { return }
        Task { @MainActor in
            guard await appState.setGroupMembership(recordIDs, groupID: groupID, isMember: isMember) else {
                showFeedback(.persistenceFailed)
                return
            }
            let name = appState.group(id: groupID)?.name ?? L("收藏夹", "Collection")
            showFeedback(isMember ? .addedToGroup(name, count: recordIDs.count) : .removedFromGroup(name))
            if isMultiSelecting, isMember { exitMultiSelect() }
            reloadFolderMembers()
        }
    }

    /// 「收藏到」子菜单，见 `FavoriteFolderMenu`。
    func addToGroupEntries(for recordIDs: [UUID]) -> [HistoryMenuEntry] {
        FavoriteFolderMenu.addEntries(
            appState: appState,
            recordIDs: recordIDs,
            setMembership: { [weak self] groupID, isMember in
                self?.setMembership(recordIDs, groupID: groupID, isMember: isMember)
            },
            newFolder: { [weak self] in
                self?.beginNewGroup(recordIDs: recordIDs)
            }
        )
    }

    /// 收藏夹卡片的右键菜单。
    func groupMenuEntries(_ summary: ClipboardGroupSummary) -> [HistoryMenuEntry] {
        let group = summary.group
        let isCollecting = appState.collectingGroupID == group.id
        let isExporting = appState.isExportingGroup(group.id)
        return [
            .action(L("打开", "Open"), symbol: "square.grid.2x2") { [weak self] in
                self?.openFolder(group.id)
            },
            .action(L("重命名和颜色…", "Rename & Color…"), symbol: "pencil") { [weak self] in
                self?.closeFolder()
                self?.selectedItemID = .group(group.id)
                self?.beginEditGroup(group)
            },
            .action(isCollecting ? L("停止收集", "Stop Collecting") : L("开始收集", "Start Collecting"), symbol: isCollecting ? "stop.circle" : "tray.and.arrow.down") { [weak self] in
                self?.toggleCollecting(group)
            },
            .action(
                isExporting ? L("正在导出…", "Exporting…") : L("导出为 Markdown", "Export as Markdown"),
                symbol: "square.and.arrow.up",
                isEnabled: summary.memberCount > 0 && !isExporting
            ) { [weak self] in
                self?.exportGroup(group)
            },
            .submenu(
                L("加入顺序粘贴队列", "Start Paste Queue"),
                symbol: "list.number",
                [
                    .action(L("正序（先入先贴）", "FIFO (In Order)")) { [weak self] in
                        self?.startPasteQueueFromGroup(group, order: .fifo)
                    },
                    .action(L("倒序（后入先贴）", "LIFO (Reverse Order)")) { [weak self] in
                        self?.startPasteQueueFromGroup(group, order: .lifo)
                    }
                ]
            ),
            .separator,
            .action(L("删除收藏夹", "Delete Collection"), symbol: "trash", isDestructive: true) { [weak self] in
                self?.deleteGroup(group)
            }
        ]
    }

    func exportGroup(_ group: ClipboardGroup) {
        appState.exportCollectionAsMarkdown(group) { [weak self] status in
            guard let self else { return }
            switch status {
            case .started(let name), .alreadyExporting(let name):
                self.showFeedback(.groupExportStarted(name))
            case .succeeded(let name, let result):
                self.showFeedback(.groupExported(
                    name: name,
                    directoryPath: result.directoryURL.path,
                    markdownPath: result.markdownFileURL.path,
                    count: result.recordCount,
                    missingImages: result.missingImageCount
                ))
            case .empty(let name):
                self.showFeedback(.groupExportEmpty(name))
            case .failed(let name, let reason):
                self.showFeedback(.groupExportFailed(name, reason))
            }
        }
    }

    func startPasteQueueFromGroup(_ group: ClipboardGroup, order: PasteQueueOrder) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let members = await self.appState.groupMembers(groupID: group.id)
            guard !members.isEmpty else { return }
            PasteQueueController.shared.startQueue(records: members, order: order)
            self.showFeedback(.pasteQueueStarted(count: members.count, order: order))
            self.onClose()
        }
    }

    func startPasteQueueFromMultiSelection(order: PasteQueueOrder) {
        let records = multiSelection.compactMap { multiSelectedRecords[$0] }
        guard !records.isEmpty else { return }
        PasteQueueController.shared.startQueue(records: records, order: order)
        exitMultiSelect()
        showFeedback(.pasteQueueStarted(count: records.count, order: order))
        onClose()
    }

    func pasteQueueMenuEntriesFromMultiSelection() -> [HistoryMenuEntry] {
        [
            .action(L("正序粘贴（先选先贴）", "FIFO (Selection Order)"), symbol: "arrow.down.to.line") { [weak self] in
                self?.startPasteQueueFromMultiSelection(order: .fifo)
            },
            .action(L("倒序粘贴（后选先贴）", "LIFO (Reverse Order)"), symbol: "arrow.up.to.line") { [weak self] in
                self?.startPasteQueueFromMultiSelection(order: .lifo)
            }
        ]
    }

    func toggleCollecting(_ group: ClipboardGroup) {
        if appState.collectingGroupID == group.id {
            appState.stopCollecting()
            showFeedback(.groupCollectingStopped(group.name))
        } else {
            appState.startCollecting(into: group.id)
            showFeedback(.groupCollecting(group.name))
        }
    }

    func deleteGroup(_ group: ClipboardGroup) {
        Task { @MainActor in
            guard await appState.deleteGroup(group.id) else {
                showFeedback(.persistenceFailed)
                return
            }
            if openFolderID == group.id { closeFolder() }
            showFeedback(.groupDeleted(group.name))
        }
    }

    /// 多选操作条的「新建收藏夹」和 ⌘G：多选时用勾选的记录新建，否则用当前记录新建。
    func beginNewGroupFromSelection() {
        if isMultiSelecting {
            guard !multiSelection.isEmpty else { return }
            beginNewGroup(recordIDs: multiSelection)
        } else if let selectedRecord {
            beginNewGroup(recordIDs: [selectedRecord.id])
        }
    }

    /// 在已加载的内容里找记录，新建收藏夹的默认名称要用到它。
    func knownRecord(id: UUID) -> ClipboardRecord? {
        if let record = multiSelectedRecords[id] { return record }
        if let record = displayedItems.lazy.compactMap(\.record).first(where: { $0.id == id }) { return record }
        return appState.records.first(where: { $0.id == id })
    }
}

// MARK: - 多选

extension HistoryPanelViewModel {
    var canMultiSelect: Bool { selectedFilter.allowsRecordSelection }

    func enterMultiSelect() {
        guard canMultiSelect else { return }
        isMultiSelecting = true
        isConfirmingMultiDelete = false
        inspectorMode = nil
        // 进入时把当前选中的记录先勾上，顺手就能接着点别的。
        if multiSelection.isEmpty, let item = selectedItem, let record = item.record {
            check(record)
            selectionAnchor = item.id
        }
    }

    func exitMultiSelect() {
        isMultiSelecting = false
        isConfirmingMultiDelete = false
        multiSelection = []
        multiSelectedRecords = [:]
        selectionAnchor = nil
        transientShiftMultiSelect = nil
    }

    /// 若多选仅由同一张卡片上的「⇧ 单击」在双击间隔内刚刚触发，则退出临时多选以便「⇧ 双击」直接粘贴。
    func consumeTransientShiftMultiSelectIfMatching(_ item: HistoryPanelItem) {
        guard isMultiSelecting,
              let transient = transientShiftMultiSelect,
              transient.itemID == item.id,
              ProcessInfo.processInfo.systemUptime - transient.timestamp <= max(0.55, NSEvent.doubleClickInterval * 1.5) else {
            return
        }
        exitMultiSelect()
    }

    func isChecked(_ item: HistoryPanelItem) -> Bool {
        guard let record = item.record else { return false }
        return multiSelectedRecords[record.id] != nil
    }

    /// 单击卡片。⌘ / ⇧ 点击记录卡片直接进入多选。
    func handleClick(_ item: HistoryPanelItem, modifiers: NSEvent.ModifierFlags) {
        if case let .incoming(incoming) = item { return showFeedback(.stillReceiving(incoming.title)) }
        let wasMultiSelecting = isMultiSelecting
        let wantsMulti = !modifiers.intersection([.command, .shift]).isEmpty
        if !isMultiSelecting, wantsMulti, item.record != nil, canMultiSelect {
            enterMultiSelect()
        }
        guard isMultiSelecting, let record = item.record else {
            transientShiftMultiSelect = nil
            selectedItemID = item.id
            if !isMultiSelecting, let summary = item.groupSummary { clickFolder(summary.id) }
            return
        }
        if !wasMultiSelecting,
           modifiers.contains(.shift),
           !modifiers.contains(.command) {
            transientShiftMultiSelect = (item.id, ProcessInfo.processInfo.systemUptime)
        } else if transientShiftMultiSelect?.itemID != item.id || modifiers.contains(.command) {
            transientShiftMultiSelect = nil
        }
        if modifiers.contains(.shift), let anchor = selectionAnchor {
            checkRange(from: anchor, to: item.id)
        } else {
            toggleChecked(record, itemID: item.id)
        }
        selectedItemID = item.id
    }

    func toggleChecked(_ record: ClipboardRecord, itemID: HistoryPanelItemID) {
        isConfirmingMultiDelete = false
        if multiSelectedRecords[record.id] != nil {
            multiSelection.removeAll { $0 == record.id }
            multiSelectedRecords[record.id] = nil
        } else {
            check(record)
        }
        selectionAnchor = itemID
    }

    private func check(_ record: ClipboardRecord) {
        guard multiSelectedRecords[record.id] == nil else { return }
        multiSelection.append(record.id)
        multiSelectedRecords[record.id] = record
    }

    /// ⇧ 点击：勾上起点和终点之间的所有记录。
    private func checkRange(from anchor: HistoryPanelItemID, to target: HistoryPanelItemID) {
        guard let start = displayedItems.firstIndex(where: { $0.id == anchor }),
              let end = displayedItems.firstIndex(where: { $0.id == target }) else {
            if let record = displayedItems.first(where: { $0.id == target })?.record { check(record) }
            return
        }
        isConfirmingMultiDelete = false
        for item in displayedItems[min(start, end)...max(start, end)] {
            if let record = item.record { check(record) }
        }
    }

    /// 勾选的记录里只要有一条没收藏，批量操作就是「收藏」。
    var multiSelectionFavoritesAll: Bool {
        multiSelection.contains { multiSelectedRecords[$0]?.isFavorite != true }
    }

    func favoriteMultiSelection() {
        let records = multiSelection.compactMap { multiSelectedRecords[$0] }
        guard !records.isEmpty else { return }
        let favorite = multiSelectionFavoritesAll
        Task { @MainActor in
            guard await appState.setFavorite(records, isFavorite: favorite) else {
                showFeedback(.persistenceFailed)
                return
            }
            showFeedback(favorite ? .favoritedRecords(records.count) : .unfavoritedRecords(records.count))
            exitMultiSelect()
        }
    }

    /// 第一次点删除只进入确认，再点一次才真的删除。
    func deleteMultiSelection() {
        guard !multiSelection.isEmpty else { return }
        guard isConfirmingMultiDelete else {
            isConfirmingMultiDelete = true
            return
        }
        let records = multiSelection.compactMap { multiSelectedRecords[$0] }
        Task { @MainActor in
            guard let removed = await appState.deleteRecords(records) else {
                showFeedback(.persistenceFailed)
                return
            }
            exitMultiSelect()
            ensureValidSelection()
            showFeedback(.historyDeleted(count: removed))
        }
    }
}
