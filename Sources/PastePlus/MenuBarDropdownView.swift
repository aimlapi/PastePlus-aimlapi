import AppKit
import PastePlusCore
import SwiftUI
import UniformTypeIdentifiers

/// Compact status-item dropdown: dense lists / media grids, not the full drawer panels.
/// 也是「跟随光标」历史形态的面板：支持搜索、Tab 切换分类、方向键选择和回车粘贴。
struct MenuBarDropdownView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var session: MenuBarDropdownSession
    var onPaste: (ClipboardRecord) -> Void
    var onOpenSettings: () -> Void
    var onClose: () -> Void

    @ObservedObject private var theme = PanelThemeController.shared
    @ObservedObject private var pinBoard = ScreenshotPinBoard.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.isPanelVisible) private var isPanelVisible
    @State private var selectedTab: HistoryFilter
    /// 各分页标签独立分页，避免受历史面板的筛选或已加载窗口影响。
    @State private var pages: [PagedTab: PagedRecords] = [:]
    @State private var quickTodoTitle = ""
    /// 输入框实时内容；`appliedQuery` 是防抖后真正用于查询的关键词。
    @State private var searchText = ""
    @State private var appliedQuery = ""
    @State private var selectedIndex = 0
    /// 键盘操作或快捷键打开时才高亮选中项，纯鼠标使用保持原样。
    @State private var showsKeyboardSelection = false
    /// 右上角删除按钮的二次确认；打开期间按键交给确认框。
    @State private var deleteConfirmation: HistoryDeleteConfirmation?
    /// 收藏夹网格：和另外两种形态同一个气泡，从面板右侧弹出。
    @StateObject private var dragState = RecordDragState(host: .dropdown)
    @StateObject private var folderGrid: FolderGridState
    /// 新建 / 编辑收藏夹的表单，打开期间按键交给表单。
    @State private var folderEditor: FolderEditorDraft?
    @State private var idleReclaimTask: Task<Void, Never>?
    @FocusState private var focusedField: Field?

    private struct FolderEditorDraft {
        /// 为空表示新建。
        var folderID: UUID?
        var name: String
        var colorIndex: Int
        var collects: Bool
        var recordIDs: [UUID]
    }


    private enum Field: Hashable {
        case search
        case quickTodo
    }

    private struct LoadKey: Equatable {
        let revision: Int
        let query: String
    }

    private struct ActiveLoadKey: Equatable {
        let isVisible: Bool
        let tab: HistoryFilter
        let loadKey: LoadKey
    }

    /// 全部、收藏、文本、链接、图片从数据库分页读取，滚到底部自动加载下一页。
    private enum PagedTab: Hashable, CaseIterable {
        case all
        case favorites
        case text
        case link
        case image
    }

    private struct PagedRecords {
        var records: [ClipboardRecord] = []
        var cursor: HistoryCursor?
        var isLoading = false
        var loadID = UUID()
        var errorMessage: String?
        var reachedLimit = false
        var loadedKey: LoadKey?
    }

    private let pageSize = 40
    /// 与历史面板一致的内存窗口上限。
    private let maxLoadedRecords = 600

    private var mediaPadding: CGFloat { CGFloat(MenuBarDropdownLayout.mediaGridPadding) }
    private var mediaSpacing: CGFloat { CGFloat(MenuBarDropdownLayout.mediaGridSpacing) }

    init(
        appState: AppState,
        session: MenuBarDropdownSession,
        onPaste: @escaping (ClipboardRecord) -> Void,
        onOpenSettings: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.appState = appState
        self.session = session
        self.onPaste = onPaste
        self.onOpenSettings = onOpenSettings
        self.onClose = onClose
        _selectedTab = State(initialValue: appState.currentResolvedHistoryTab)
        _folderGrid = StateObject(wrappedValue: FolderGridState(appState: appState))
    }

    private var visibleTabs: [HistoryFilter] {
        appState.settings.historyTabs.visibleTabs
    }

    private var currentLoadKey: LoadKey {
        LoadKey(revision: Int(truncatingIfNeeded: appState.historyRevision), query: appliedQuery)
    }

    private func pagedTab(for tab: HistoryFilter) -> PagedTab? {
        switch tab {
        case .all: .all
        case .favorites: .favorites
        case .text: .text
        case .link: .link
        case .image: .image
        case .todos, .qrCodes: nil
        }
    }

    var body: some View {
        let _ = theme.revision
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                header
                searchRow
            }
            .deviceBarAnchor(.dropdown)
            if let collecting = appState.collectingGroupID.flatMap(appState.group(id:)) {
                GroupCollectingChip(group: collecting) { appState.stopCollecting() }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if pinBoard.hasClickThroughPins || pinBoard.hasRecentlyClosedPins {
                pinControlsBar
            }
            Divider().overlay(PanelDesign.hairline)
            tabContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay {
            if deleteConfirmation != nil {
                HistoryDeleteConfirmationScrim {
                    HistoryDeleteConfirmationDialog(
                        state: Binding(
                            get: { deleteConfirmation ?? HistoryDeleteConfirmation(scope: .all, scopeTitle: "") },
                            set: { deleteConfirmation = $0 }
                        ),
                        countMatching: appState.historyDeletionCount,
                        onCancel: cancelDeleteConfirmation,
                        onConfirm: performDelete
                    )
                }
            }
        }
        .overlay {
            if folderEditor != nil {
                HistoryDeleteConfirmationScrim {
                    folderEditorForm
                        .frame(width: CGFloat(MenuBarDropdownLayout.preferredWidth) - 24)
                        .clipShape(PanelChromeShape(role: .card, corner: 10))
                        .overlay(
                            PanelChromeBorder(role: .card, color: PanelDesign.hairline, calibrationColor: PanelDesign.accent, corner: 10)
                        )
                        .shadow(color: PanelDesign.trayShadow, radius: 14, x: 0, y: 6)
                }
            }
        }
        .animation(reduceMotion ? nil : PanelDesign.quickAnimation, value: deleteConfirmation != nil)
        .animation(reduceMotion ? nil : PanelDesign.quickAnimation, value: folderEditor != nil)
        .background(PanelBackdrop(level: .elevated))
        .clipShape(PanelChromeShape(role: .panel, corner: 10))
        .contentShape(PanelChromeShape(role: .panel, corner: 10))
        .overlay {
            if !(PanelTheme.usesNativeLiquidGlass && !reduceTransparency) {
                PanelChromeBorder(
                    role: .panel,
                    color: PanelDesign.borderSubtle,
                    calibrationColor: PanelDesign.accent,
                    corner: 10
                )
            }
        }
        .appColorScheme()
        .background(KeyboardHandlingView(onKeyDown: handleKey))
        .task(id: ActiveLoadKey(isVisible: isPanelVisible, tab: selectedTab, loadKey: currentLoadKey)) {
            guard isPanelVisible else { return }
            let key = currentLoadKey
            if let paged = pagedTab(for: selectedTab),
               pages[paged]?.loadedKey != key {
                await loadPage(paged, reset: true, loadKey: key)
            }
            if folderGrid.openFolderID != nil {
                folderGrid.reload()
            }
        }
        .task(id: searchText) {
            guard !searchText.isEmpty else {
                appliedQuery = ""
                return
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            appliedQuery = searchText
        }
        .onChange(of: searchText) { _, text in
            if !text.isEmpty { showsKeyboardSelection = true }
        }
        .onChange(of: appliedQuery) { selectedIndex = 0 }
        .onChange(of: selectedTab) {
            appState.rememberHistoryTab(selectedTab)
            selectedIndex = 0
            folderGrid.close()
        }
        .onChange(of: appState.settings.historyTabs) {
            let visiblePagedTabs = Set(visibleTabs.compactMap(pagedTab(for:)))
            for tab in PagedTab.allCases where !visiblePagedTabs.contains(tab) {
                pages.removeValue(forKey: tab)
            }
            let resolved = appState.settings.historyTabs.resolvedTab(for: selectedTab)
            if selectedTab != resolved {
                selectedTab = resolved
            }
        }
        .onAppear(perform: configureFolderGrid)
        .onChange(of: isPanelVisible) {
            // 面板收起时网格气泡跟着关掉；隐藏超过 2 秒后释放离屏分页与缩略图缓存。
            if isPanelVisible {
                idleReclaimTask?.cancel()
                idleReclaimTask = nil
            } else {
                session.isDragging = false
                dragState.reset()
                folderGrid.close()
                idleReclaimTask?.cancel()
                idleReclaimTask = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled, !isPanelVisible else { return }
                    pages.removeAll(keepingCapacity: false)
                    appState.requestIdleMemoryReclaim()
                }
            }
        }
        .onDisappear {
            idleReclaimTask?.cancel()
            idleReclaimTask = nil
        }
        .onReceive(session.$openRequest) { request in
            guard let request else { return }
            cancelDeleteConfirmation()
            folderEditor = nil
            folderGrid.close()
            searchText = ""
            appliedQuery = ""
            selectedIndex = 0
            showsKeyboardSelection = request.viaKeyboard
            if let target = request.targetTab, visibleTabs.contains(target) {
                selectedTab = target
            } else {
                selectedTab = appState.settings.historyTabs.resolvedTab(
                    for: appState.lastHistoryTab ?? selectedTab
                )
            }
            Task { @MainActor in
                await Task.yield()
                focusedField = .search
            }
        }
        .onReceive(session.$tabSwitchRequest) { request in
            guard let request, visibleTabs.contains(request.tab) else { return }
            cancelDeleteConfirmation()
            folderEditor = nil
            folderGrid.close()
            searchText = ""
            appliedQuery = ""
            selectedIndex = 0
            switchTab(to: request.tab)
        }
        #if PASTEPLUS_DEBUG_TOOLS
        .onReceive(appState.debugUIControl.$dropdownTab) { command in
            guard let command else { return }
            appState.debugUIControl.consumeDropdownTab(command)
            switch command.key.lowercased() {
            case "all": selectedTab = .all
            case "favorites", "starred": selectedTab = .favorites
            case "text": selectedTab = .text
            case "link", "links": selectedTab = .link
            case "images", "image": selectedTab = .image
            case "todos", "todo": selectedTab = .todos
            case "qr", "qrcodes", "qrcode": selectedTab = .qrCodes
            default: break
            }
        }
        .debugAutomationIdentifier(AccessibilityIdentifiers.dropdownPanel)
        #endif
    }

    /// 搜索框与删除、设置同一行，标签栏独占整行宽度。
    private dynamic var searchRow: ViewPart<some View> { ViewPart {
        HStack(spacing: 4) {
            searchField
            // 待办和二维码有各自的删除方式，这里只批量删除剪贴板记录。
            if deleteScope != nil {
                Button(action: requestDeleteConfirmation) {
                    AppIcon(
                        systemName: "trash",
                        size: .sm,
                        style: .plain,
                        foregroundColor: PanelDesign.textMuted
                    )
                }
                .buttonStyle(IconOnlyButtonStyle())
                .help(L("删除全部\(selectedTab.title)", "Delete all \(selectedTab.title)"))
                .accessibilityLabel(L("删除全部\(selectedTab.title)", "Delete all \(selectedTab.title)"))
            }

            Button(action: onOpenSettings) {
                AppIcon(
                    systemName: "gearshape",
                    size: .sm,
                    style: .plain,
                    foregroundColor: PanelDesign.textMuted
                )
            }
            .buttonStyle(IconOnlyButtonStyle())
            .help(L("设置", "Settings"))
            .accessibilityLabel(L("设置", "Settings"))
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    } }

    private dynamic var searchField: ViewPart<some View> { ViewPart {
        HStack(spacing: 6) {
            Image(appSymbol: "magnifyingglass", pointSize: 11)
                .foregroundStyle(focusedField == .search ? PanelDesign.accent : PanelDesign.textMuted)
            TextField(L("搜索\(selectedTab.title)", "Search \(selectedTab.title)"), text: $searchText)
                .textFieldStyle(.plain)
                .font(PanelDesign.bodyFont)
                .foregroundStyle(PanelDesign.textPrimary)
                .focused($focusedField, equals: .search)
                .accessibilityLabel(L("搜索\(selectedTab.title)", "Search \(selectedTab.title)"))
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                    appliedQuery = ""
                } label: {
                    Image(appSymbol: "xmark.circle.fill", pointSize: 11)
                        .foregroundStyle(PanelDesign.textMuted)
                }
                .buttonStyle(.plain)
                .help(L("清除搜索", "Clear search"))
                .accessibilityLabel(L("清除搜索", "Clear search"))
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(
            NativeLiquidGlass.recessedWellFill(
                for: PanelDesign.fieldFill,
                reduceTransparency: reduceTransparency
            )
        )
        .clipShape(PanelChromeShape(role: .capsule))
        .overlay(
            PanelChromeBorder(
                role: .capsule,
                color: focusedField == .search ? PanelDesign.accent.opacity(0.75) : PanelDesign.borderSubtle,
                calibrationColor: PanelDesign.accentSecondary
            )
        )
        .animation(reduceMotion ? nil : PanelDesign.quickAnimation, value: focusedField)
    } }

    // MARK: - Keyboard

    private func handleKey(_ event: NSEvent) -> Bool {
        // 输入法组字期间，Tab、回车和方向键先交给输入法。
        guard !PanelEventRouting.hasMarkedText(in: event.window) else { return false }
        if var state = deleteConfirmation {
            guard let result = state.handleKey(event) else { return false }
            switch result {
            case .handled: deleteConfirmation = state
            case .cancel: cancelDeleteConfirmation()
            case .confirm(let deletion): performDelete(deletion)
            }
            return true
        }
        // 收藏夹表单打开时，按键交给输入框；Esc 关闭表单。
        if folderEditor != nil {
            guard event.keyCode == 53 else { return false }
            folderEditor = nil
            return true
        }
        let modifiers = event.modifierFlags
            .intersection(.deviceIndependentFlagsMask)
            .intersection([.command, .option, .control, .shift])
        switch event.keyCode {
        case 48:
            guard modifiers.isEmpty || modifiers == .shift else { return false }
            switchTab(to: appState.settings.historyTabs.advancedTab(from: selectedTab, by: modifiers == .shift ? -1 : 1))
            return true
        case 18, 19, 20, 21, 23, 22, 26:
            guard modifiers == .command else { return false }
            if let number = HistoryFilter.fromShortcutKeyCode(event.keyCode),
               let target = appState.settings.historyTabs.tab(atShortcutNumber: number) {
                switchTab(to: target)
            }
            return true
        case 53:
            // 拖拽途中的 Esc 是放弃这次拖拽，不是收起面板。
            guard modifiers.isEmpty, !dragState.isDragging else { return false }
            if folderGrid.openFolderID != nil {
                folderGrid.close()
            } else if !searchText.isEmpty {
                searchText = ""
                appliedQuery = ""
            } else {
                onClose()
            }
            return true
        case 3 where modifiers == .command:
            focusedField = .search
            return true
        case 125, 126:
            guard modifiers.isEmpty else { return false }
            moveSelection(by: (event.keyCode == 125 ? 1 : -1) * verticalStep)
            return true
        case 123, 124:
            guard modifiers.isEmpty, allowsHorizontalNavigation else { return false }
            moveSelection(by: event.keyCode == 124 ? 1 : -1)
            return true
        case 36, 76:
            guard (modifiers.isEmpty || modifiers == .shift), focusedField != .quickTodo else { return false }
            return activateSelection(stripFormatting: modifiers == .shift)
        default:
            return false
        }
    }

    /// 图片和二维码是两列网格，上下键按行移动。
    private var verticalStep: Int {
        switch selectedTab {
        case .image, .qrCodes: MenuBarDropdownLayout.mediaGridColumns
        default: 1
        }
    }

    /// 网格里左右键选择相邻项；搜索框有文字时左右键留给输入框移动光标。
    private var allowsHorizontalNavigation: Bool {
        switch selectedTab {
        case .favorites, .image, .qrCodes:
            focusedField == nil || (focusedField == .search && searchText.isEmpty)
        case .all, .text, .link, .todos:
            false
        }
    }

    private func switchTab(to tab: HistoryFilter) {
        withAnimation(reduceMotion ? nil : PanelDesign.selectionAnimation) {
            selectedTab = tab
        }
        // 键盘切换分类时继续留在搜索框，接着打字或再按 Tab。
        if focusedField != .search { focusedField = .search }
    }

    private func moveSelection(by offset: Int) {
        let count = currentItemIDs.count
        guard count > 0 else { return }
        guard showsKeyboardSelection else {
            showsKeyboardSelection = true
            selectedIndex = min(selectedIndex, count - 1)
            return
        }
        selectedIndex = min(max(selectedIndex + offset, 0), count - 1)
    }

    private func clampSelection() {
        selectedIndex = min(selectedIndex, max(0, currentItemIDs.count - 1))
    }

    private func pasteRecord(_ record: ClipboardRecord, stripFormatting: Bool = false) {
        if stripFormatting, ClipboardTextTransforms.hasStrippableFormatting(in: record) {
            applyTextTransform(.stripFormatting, to: record, pasteAfter: true)
        } else {
            onPaste(record)
        }
    }

    private func pasteRecordFromPointer(_ record: ClipboardRecord) {
        let strip = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.shift)
        pasteRecord(record, stripFormatting: strip)
    }

    /// 回车：剪贴板记录直接粘贴（⇧↩ 去格式粘贴），待办切换完成状态，二维码复制图片。
    private func activateSelection(stripFormatting: Bool = false) -> Bool {
        switch selectedTab {
        case .all:
            guard allRecords.indices.contains(selectedIndex) else { return false }
            pasteRecord(allRecords[selectedIndex], stripFormatting: stripFormatting)
        case .favorites:
            let items = favoriteEntries
            guard items.indices.contains(selectedIndex) else { return false }
            switch items[selectedIndex] {
            case .folder(let summary): folderGrid.toggle(summary.id, anchor: AnyHashable(summary.id))
            case .record(let record): pasteRecord(record, stripFormatting: stripFormatting)
            }
        case .text:
            guard textRecords.indices.contains(selectedIndex) else { return false }
            pasteRecord(textRecords[selectedIndex], stripFormatting: stripFormatting)
        case .link:
            guard linkRecords.indices.contains(selectedIndex) else { return false }
            pasteRecord(linkRecords[selectedIndex], stripFormatting: stripFormatting)
        case .image:
            guard imageRecords.indices.contains(selectedIndex) else { return false }
            onPaste(imageRecords[selectedIndex])
        case .todos:
            let todos = filteredTodos
            guard todos.indices.contains(selectedIndex) else { return false }
            appState.toggleTodo(todos[selectedIndex])
        case .qrCodes:
            let codes = filteredQRCodes
            guard codes.indices.contains(selectedIndex) else { return false }
            copyQRImage(codes[selectedIndex])
        }
        return true
    }

    private var currentItemIDs: [UUID] {
        switch selectedTab {
        case .all: allRecords.map(\.id)
        case .favorites: favoriteEntries.map(\.id)
        case .text: textRecords.map(\.id)
        case .link: linkRecords.map(\.id)
        case .image: imageRecords.map(\.id)
        case .todos: filteredTodos.map(\.id)
        case .qrCodes: filteredQRCodes.map(\.id)
        }
    }

    private var selectedItemID: UUID? {
        guard showsKeyboardSelection else { return nil }
        let ids = currentItemIDs
        return ids.indices.contains(selectedIndex) ? ids[selectedIndex] : nil
    }

    /// 键盘选中项变化时滚动到可见位置。
    private func selectionScrollView<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let content = content()
        return ScrollViewReader { proxy in
            ScrollView { content }
                .onChange(of: selectedIndex) {
                    guard let id = selectedItemID else { return }
                    withAnimation(reduceMotion ? nil : PanelDesign.quickAnimation) {
                        proxy.scrollTo(id)
                    }
                }
        }
    }

    private var hasSearch: Bool { !appliedQuery.isEmpty }

    private dynamic var pinControlsBar: ViewPart<some View> { ViewPart {
        HStack(spacing: 6) {
            if pinBoard.hasClickThroughPins {
                Button {
                    pinBoard.disableAllClickThrough()
                } label: {
                    let toggleKey = appState.settings.pinClickThroughToggleHotKey
                    let title = toggleKey.isAssigned
                        ? L("取消全部贴图穿透 (\(toggleKey.displayString))", "Disable All Pin Click-Through (\(toggleKey.displayString))")
                        : L("取消全部贴图穿透", "Disable All Pin Click-Through")
                    Label(
                        title,
                        appSymbol: "hand.raised.slash"
                    )
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(PanelDesign.accent)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(PanelDesign.accent.opacity(0.12))
                    .clipShape(PanelChromeShape(role: .capsule))
                }
                .buttonStyle(.plain)
            }
            if pinBoard.hasRecentlyClosedPins {
                Button {
                    pinBoard.reopenMostRecentClosedPin()
                    onClose()
                } label: {
                    Label(
                        L("恢复最近关闭的贴图", "Reopen Closed Pin"),
                        appSymbol: "arrow.uturn.backward.circle"
                    )
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(PanelDesign.textSecondary)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(PanelDesign.selectedFill)
                    .clipShape(PanelChromeShape(role: .capsule))
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 6)
    } }

    private dynamic var header: ViewPart<some View> { ViewPart {
        HStack(spacing: 4) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(visibleTabs) { tab in
                            Button {
                                withAnimation(reduceMotion ? nil : PanelDesign.selectionAnimation) {
                                    selectedTab = tab
                                }
                                if tab == .todos {
                                    requestQuickTodoFocus()
                                }
                            } label: {
                                Text(tab.title)
                                    .font(.system(size: 11, weight: selectedTab == tab ? .semibold : .medium))
                                    .foregroundStyle(selectedTab == tab ? PanelDesign.textPrimary : PanelDesign.textMuted)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 5)
                                    .background(selectedTab == tab ? PanelDesign.selectedFill : Color.clear)
                                    .clipShape(PanelChromeShape(role: .capsule))
                                    .panelHoverSurface(cornerRadius: 14)
                            }
                            .buttonStyle(.plain)
                            .id(tab)
                            .layoutPriority(1)
                        }
                    }
                }
                .onChange(of: selectedTab) {
                    withAnimation(reduceMotion ? nil : PanelDesign.quickAnimation) {
                        proxy.scrollTo(selectedTab, anchor: .center)
                    }
                }
                // 每次打开都让当前标签露出来，不沿用上次的滚动位置。
                .onReceive(session.$openRequest) { request in
                    guard request != nil else { return }
                    Task { @MainActor in
                        await Task.yield()
                        proxy.scrollTo(selectedTab, anchor: .center)
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
    } }

    @ViewBuilder
    private dynamic var tabContent: ViewPart<some View> { ViewPart {
        switch selectedTab {
        case .all:
            allList
        case .favorites:
            favoriteGrid
        case .text:
            textList
        case .link:
            linkList
        case .image:
            imageGrid
        case .todos:
            todoList
        case .qrCodes:
            qrGrid
        }
    } }

    // MARK: - 全部

    /// 一页记录，加上正在接收、还没传完的内容。后者只能看，键盘选择会跳过它们。
    private func listItems(_ filter: HistoryFilter, _ records: [ClipboardRecord]) -> [HistoryPanelItem] {
        HistoryPanelItems.items(.init(filter: filter, records: records, incoming: appState.incomingItems, query: appliedQuery))
    }

    @ViewBuilder
    private func incomingRow(_ item: IncomingHistoryItem) -> some View {
        if let transfer = SyncController.shared.transfer(of: item) { IncomingHistoryRow(transfer: transfer) }
    }

    private var allRecords: [ClipboardRecord] { pages[.all]?.records ?? [] }

    private dynamic var allList: ViewPart<some View> { ViewPart {
        let items = listItems(.all, allRecords)
        let selected = selectedItemID
        return Group {
            if items.isEmpty {
                pagedEmptyState(.all, icon: "doc.on.clipboard", empty: L("暂无剪贴板记录", "No clipboard items"), noMatch: L("没有匹配的记录", "No matching items"))
            } else {
                selectionScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(items) { item in
                            if case let .incoming(incoming) = item {
                                incomingRow(incoming)
                            } else if let record = item.record {
                                Button {
                                    pasteRecordFromPointer(record)
                                } label: {
                                    allRow(record, isSelected: selected == record.id)
                                }
                                .buttonStyle(.plain)
                                .modifier(dragSource(record))
                                .id(record.id)
                                .folderFlyout(grid: folderGrid, appState: appState, anchor: record.id, drag: dragHandlers(closesFolder: true))
                                .contextMenu { recordMenu(record) }
                            }
                        }
                        pagingFooter(.all)
                    }
                }
            }
        }
    } }

    @ViewBuilder
    private dynamic func allRow(_ record: ClipboardRecord, isSelected: Bool) -> ViewPart<some View> { ViewPart {
        if record.kind == .image {
            HStack(spacing: 8) {
                ZStack {
                    PanelDesign.bgHighlight
                    AsyncImagePreview(path: record.imagePath, maxPixelSize: 96) { image, didLoadPreview in
                        if let image {
                            Image(nsImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: 32, height: 32)
                                .clipped()
                        } else if didLoadPreview {
                            Image(appSymbol: "photo", pointSize: 13)
                                .foregroundStyle(PanelDesign.textDim)
                        } else {
                            ProgressView().controlSize(.mini)
                        }
                    }
                }
                .frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(PanelDesign.hairline, lineWidth: 1)
                )

                Text(compactPreview(record.preview))
                    .font(PanelDesign.labelFont)
                    .foregroundStyle(PanelDesign.textPrimary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                FolderDots(colorIndexes: appState.groupColorIndexes(for: record.id))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(isSelected ? PanelDesign.selectedFill : Color.clear)
            .compactHover(cornerRadius: 7)
            .overlay(alignment: .bottom) {
                Rectangle().fill(PanelDesign.divider).frame(height: 1)
            }
        } else {
            textRow(record, isSelected: isSelected)
        }
    } }

    // MARK: - 收藏

    private var favoriteRecords: [ClipboardRecord] { pages[.favorites]?.records ?? [] }

    /// 「收藏」里的一项：收藏夹或一条收藏。键盘选择按这个顺序走。
    private enum FavoriteEntry {
        case folder(ClipboardGroupSummary)
        case record(ClipboardRecord)

        var id: UUID {
            switch self {
            case .folder(let summary): summary.id
            case .record(let record): record.id
            }
        }
    }

    /// 收藏夹排在前面，后面是全部收藏。
    ///
    /// 小面板里的收藏按全部收藏排序，不去掉收藏夹里的记录：
    /// 卡片上标着「粘贴第 N 个收藏」的快捷键号，去掉一部分号码就对不上了。
    private var favoriteEntries: [FavoriteEntry] {
        visibleFolders.map(FavoriteEntry.folder) + favoriteRecords.map(FavoriteEntry.record)
    }

    private var visibleFolders: [ClipboardGroupSummary] {
        guard hasSearch else { return appState.groups }
        let query = FuzzySearch.normalize(appliedQuery)
        return appState.groups.filter { FuzzySearch.matches(query, in: FuzzySearch.normalize($0.group.name)) }
    }

    private dynamic var favoriteGrid: ViewPart<some View> { ViewPart {
        let records = favoriteRecords
        let folders = visibleFolders
        let selected = selectedItemID
        return Group {
            if records.isEmpty && folders.isEmpty {
                if pages[.favorites]?.isLoading == true {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let message = pages[.favorites]?.errorMessage {
                    pagingFooter(.favorites, message: message)
                } else {
                    emptyState(
                        icon: hasSearch ? "magnifyingglass" : "tray",
                        text: hasSearch
                            ? L("没有匹配的收藏", "No matching favorites")
                            : L("暂无收藏，请在历史面板中收藏记录", "No favorites yet. Star items in the history panel.")
                    )
                }
            } else {
                selectionScrollView {
                    // 瀑布流本身不是懒加载容器；外层用 LazyVStack，底部的加载触发器滚到附近才出现。
                    LazyVStack(alignment: .leading, spacing: mediaSpacing) {
                        if !folders.isEmpty {
                            sectionTitle(L("收藏夹", "Collections"), count: folders.count)
                            LazyVGrid(columns: mediaColumns, spacing: mediaSpacing) {
                                ForEach(folders) { folder in
                                    Button {
                                        folderGrid.click(folder.id, anchor: AnyHashable(folder.id))
                                    } label: {
                                        folderTile(folder, isSelected: selected == folder.id)
                                    }
                                    .buttonStyle(.plain)
                                    .id(folder.id)
                                    .folderFlyout(grid: folderGrid, appState: appState, anchor: folder.id, drag: dragHandlers(closesFolder: true))
                                    .contextMenu { HistoryMenuContent(entries: folderMenuEntries(folder.group)) }
                                }
                            }
                            if !records.isEmpty {
                                sectionTitle(L("全部收藏", "All Favorites"), count: nil)
                                    .padding(.top, 4)
                            }
                        }
                        FavoriteMasonryLayout(spacing: mediaSpacing) {
                            ForEach(Array(records.enumerated()), id: \.element.id) { index, record in
                                favoriteCard(record, position: index, isSelected: selected == record.id)
                            }
                        }
                        pagingFooter(.favorites)
                    }
                    .padding(mediaPadding)
                }
            }
        }
    } }

    private func sectionTitle(_ title: String, count: Int?) -> some View {
        HStack(spacing: 4) {
            Text(title)
            if let count { Text("\(count)").foregroundStyle(PanelDesign.textDim) }
        }
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(PanelDesign.textMuted)
        .padding(.leading, 2)
    }

    private dynamic func favoriteCard(_ record: ClipboardRecord, position: Int, isSelected: Bool) -> ViewPart<some View> { ViewPart {
        Button { pasteRecordFromPointer(record) } label: {
            FavoriteHistoryCard(
                record: record,
                position: position,
                isSelected: isSelected,
                hotKey: position < 5
                    ? QuickActionBinding.pasteHotKey(source: .favorites, position: position + 1, in: appState.settings.quickActions)
                    : .unset,
                folderColors: appState.groupColorIndexes(for: record.id)
            )
        }
        .buttonStyle(.plain)
        .modifier(dragSource(record))
        .id(record.id)
        .folderFlyout(grid: folderGrid, appState: appState, anchor: record.id, drag: dragHandlers(closesFolder: true))
        .contextMenu { recordMenu(record) }
    } }

    /// 收藏夹小卡片：左侧色条、文件夹图标、名称和条数。
    private dynamic func folderTile(_ folder: ClipboardGroupSummary, isSelected: Bool) -> ViewPart<some View> { ViewPart {
        let tint = ClipboardGroupColors.color(folder.group.colorIndex)
        let isOpen = folderGrid.openFolderID == folder.id
        let isCollecting = appState.collectingGroupID == folder.id
        return HStack(spacing: 7) {
            Image(appSymbol: "folder", pointSize: 13)
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(folder.group.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(PanelDesign.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(L("\(folder.memberCount) 条", "\(folder.memberCount) items"))
                    if isCollecting {
                        Text(L("收集中", "Collecting")).foregroundStyle(tint)
                    }
                }
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(PanelDesign.textMuted)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PanelDesign.bgHighlight)
        .overlay(alignment: .leading) {
            Rectangle().fill(tint).frame(width: 3)
        }
        .clipShape(PanelChromeShape(role: .card, corner: 8))
        .overlay(
            PanelChromeShape(role: .card, corner: 8)
                .strokeBorder(isOpen || isSelected ? PanelDesign.accent : PanelDesign.hairline, lineWidth: isOpen || isSelected ? 2 : 1)
        )
        .compactHover(cornerRadius: 8)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L("收藏夹，\(folder.group.name)，\(folder.memberCount) 条", "Collection, \(folder.group.name), \(folder.memberCount) items"))
        .accessibilityHint(L("点击或回车打开", "Click or press Return to open"))
    } }

    // MARK: - 拖拽

    /// 一行或一格：按下移开是拖走，原地松开就粘贴。
    private func dragSource(_ record: ClipboardRecord, stripsWithShift: Bool = true) -> RecordDragSourceModifier {
        let item = HistoryPanelItem.record(record)
        return RecordDragSourceModifier(
            item: item, corner: 8, isLifted: dragState.lifted?.contains(item) == true, selectsOnRelease: true,
            isCompact: true, records: { [record] }, handlers: dragHandlers(closesFolder: false),
            onClick: { modifiers in pasteRecord(record, stripFormatting: stripsWithShift && modifiers.contains(.shift)) }
        )
    }

    /// - Parameter closesFolder: 从收藏夹的网格气泡里拖出来的，松手后气泡一起收起。
    private func dragHandlers(closesFolder: Bool) -> RecordDragHandlers {
        RecordDragHandlers(
            began: { item, lift in
                // 拖到别的应用上时面板会失去焦点，这时不能收起。
                session.isDragging = true
                dragState.begin(item, lift, isFromPopover: closesFolder)
            },
            ended: { _, sessionID, point, operation, reason in
                session.isDragging = false
                guard let landing = dragState.end(sessionID, at: point, operation: operation, reason: reason) else { return }
                if closesFolder { folderGrid.close() }
                finishDrag(landing, at: point)
            },
            failed: {
                SyncController.shared.hud.show(
                    L("拖不起来", "Can't drag this"), detail: L("原来的文件已经不在了", "The original file is gone"), symbol: "exclamationmark.triangle"
                )
            }
        )
    }

    private func finishDrag(_ landing: RecordDragState.Landing, at point: NSPoint) {
        switch landing {
        case .sent, .refused, .cancelled: break
        // 内容已经放到别的应用里，列表的任务完成了。
        case .accepted: onClose()
        case let .paste(records):
            RecordDrop.paste(records, at: point, source: "menu-drop") { feedback, isPasted in
                if isPasted { return onClose() }
                SyncController.shared.hud.show(feedback.message, symbol: feedback.systemImage)
            }
        }
    }

    // MARK: - 收藏夹

    /// 网格气泡的粘贴、菜单、编辑、收集都交回小面板处理。
    private func configureFolderGrid() {
        folderGrid.onPaste = { _, record, stripFormatting in
            pasteRecord(record, stripFormatting: stripFormatting)
        }
        folderGrid.menuEntries = { folderID, record in memberMenuEntries(record, folderID: folderID) }
        folderGrid.onEdit = { folder in
            folderEditor = FolderEditorDraft(
                folderID: folder.id,
                name: folder.name,
                colorIndex: folder.colorIndex,
                collects: appState.collectingGroupID == folder.id,
                recordIDs: []
            )
        }
        folderGrid.onToggleCollecting = { folder in
            if appState.collectingGroupID == folder.id {
                appState.stopCollecting()
            } else {
                appState.startCollecting(into: folder.id)
            }
        }
        folderGrid.onToggleFavorite = { record in
            Task { _ = await appState.toggleFavorite(record) }
        }
        folderGrid.onExport = { folder in
            appState.exportCollectionAsMarkdown(folder)
        }
    }

    /// 网格里一格的右键菜单。
    private func memberMenuEntries(_ record: ClipboardRecord, folderID: UUID) -> [HistoryMenuEntry] {
        var entries: [HistoryMenuEntry] = [
            .action(L("粘贴", "Paste"), symbol: "doc.on.clipboard") { folderGrid.paste(record) }
        ]
        if ClipboardTextTransforms.availableTransforms(for: record).contains(.stripFormatting) {
            entries.append(.action(
                L("去除格式并粘贴", "Strip Formatting & Paste"),
                symbol: "wand.and.stars",
                showsShiftReturnShortcut: true
            ) {
                folderGrid.paste(record, stripFormatting: true)
            })
        }
        entries += [
            .action(record.isFavorite ? L("取消收藏", "Unfavorite") : L("收藏", "Favorite"), symbol: record.isFavorite ? "star.slash" : "star") {
                Task { _ = await appState.toggleFavorite(record) }
            },
            .submenu(L("收藏到", "Add to Collection"), symbol: "folder", FavoriteFolderMenu.addEntries(
                appState: appState,
                recordIDs: [record.id],
                setMembership: { id, isMember in setMembership([record.id], folderID: id, isMember: isMember) },
                newFolder: { beginNewFolder(recordIDs: [record.id]) }
            ))
        ]
        if let folder = appState.group(id: folderID) {
            entries.append(.action(L("移出「\(folder.name)」", "Remove from \"\(folder.name)\""), symbol: "minus.square") {
                setMembership([record.id], folderID: folderID, isMember: false)
            })
        }
        entries.append(contentsOf: [
            .action(L("下载", "Download"), symbol: "arrow.down.circle") { downloadRecord(record) },
            .action(L("另存为…", "Save As…"), symbol: "square.and.arrow.down") { saveRecordAs(record) },
            .action(L("贴图到屏幕", "Pin to Screen"), symbol: "pin") {
                if HistoryPinSupport.pin(record) { onClose() }
            }
        ])
        entries += DeviceMenu.entries(for: [record], from: .dropdown) { folderGrid.close() }
        entries.append(.separator)
        entries.append(.action(L("删除", "Delete"), symbol: "trash", isDestructive: true) {
            appState.deleteRecord(record)
        })
        return entries
    }

    private func setMembership(_ recordIDs: [UUID], folderID: UUID, isMember: Bool) {
        Task { @MainActor in
            _ = await appState.setGroupMembership(recordIDs, groupID: folderID, isMember: isMember)
            folderGrid.reload()
        }
    }

    private func folderMenuEntries(_ folder: ClipboardGroup) -> [HistoryMenuEntry] {
        let isCollecting = appState.collectingGroupID == folder.id
        let memberCount = appState.groups.first(where: { $0.id == folder.id })?.memberCount ?? 0
        let isExporting = appState.isExportingGroup(folder.id)
        return [
            .action(L("打开", "Open"), symbol: "square.grid.2x2") {
                folderGrid.open(folder.id, anchor: AnyHashable(folder.id))
            },
            .action(L("重命名和颜色…", "Rename & Color…"), symbol: "pencil") { folderGrid.edit(folder) },
            .action(isCollecting ? L("停止收集", "Stop Collecting") : L("开始收集", "Start Collecting"), symbol: isCollecting ? "stop.circle" : "tray.and.arrow.down") {
                folderGrid.onToggleCollecting(folder)
            },
            .action(
                isExporting ? L("正在导出…", "Exporting…") : L("导出为 Markdown", "Export as Markdown"),
                symbol: "square.and.arrow.up",
                isEnabled: memberCount > 0 && !isExporting
            ) {
                appState.exportCollectionAsMarkdown(folder)
            },
            .separator,
            .action(L("删除收藏夹", "Delete Collection"), symbol: "trash", isDestructive: true) {
                if folderGrid.openFolderID == folder.id { folderGrid.close() }
                Task { _ = await appState.deleteGroup(folder.id) }
            }
        ]
    }

    private func beginNewFolder(recordIDs: [UUID]) {
        let first = recordIDs.first.flatMap { id in
            (allRecords + favoriteRecords + textRecords + linkRecords + imageRecords + folderGrid.members).first { $0.id == id }
        }
        folderGrid.close()
        folderEditor = FolderEditorDraft(
            folderID: nil,
            name: ClipboardGroupPalette.defaultName(for: first),
            colorIndex: appState.nextGroupColorIndex,
            collects: false,
            recordIDs: recordIDs
        )
    }

    @ViewBuilder
    private var folderEditorForm: some View {
        if let draft = folderEditor {
            GroupEditorForm(
                isNew: draft.folderID == nil,
                recordCount: draft.recordIDs.count,
                name: Binding(get: { folderEditor?.name ?? "" }, set: { folderEditor?.name = $0 }),
                colorIndex: Binding(get: { folderEditor?.colorIndex ?? 0 }, set: { folderEditor?.colorIndex = $0 }),
                collects: Binding(get: { folderEditor?.collects ?? false }, set: { folderEditor?.collects = $0 }),
                onConfirm: saveFolderEditor,
                onCancel: { folderEditor = nil }
            )
        }
    }

    private func saveFolderEditor() {
        guard let draft = folderEditor else { return }
        folderEditor = nil
        Task { @MainActor in
            if let id = draft.folderID {
                guard await appState.updateGroup(id, name: draft.name, colorIndex: draft.colorIndex) else { return }
                if draft.collects {
                    appState.startCollecting(into: id)
                } else if appState.collectingGroupID == id {
                    appState.stopCollecting()
                }
            } else {
                _ = await appState.createGroup(
                    name: draft.name,
                    colorIndex: draft.colorIndex,
                    recordIDs: draft.recordIDs,
                    startCollecting: draft.collects
                )
            }
            folderGrid.reload()
        }
    }

    private func historyQuery(for tab: PagedTab, cursor: HistoryCursor?) -> HistoryQuery {
        switch tab {
        case .all:
            HistoryQuery(query: appliedQuery, kind: .all, limit: pageSize, cursor: cursor)
        case .favorites:
            HistoryQuery(query: appliedQuery, favoritesOnly: true, limit: pageSize, cursor: cursor)
        case .text:
            HistoryQuery(query: appliedQuery, kind: .text, limit: pageSize, cursor: cursor)
        case .link:
            HistoryQuery(query: appliedQuery, kind: .link, limit: pageSize, cursor: cursor)
        case .image:
            HistoryQuery(query: appliedQuery, kind: .image, limit: pageSize, cursor: cursor)
        }
    }

    /// 重新加载第一页或追加下一页。新一轮请求使旧请求失效，追加结果按 ID 去重。
    private func loadPage(_ tab: PagedTab, reset: Bool, loadKey: LoadKey? = nil) async {
        let state = pages[tab] ?? PagedRecords()
        guard reset || (!state.isLoading && state.cursor != nil) else { return }
        let targetKey = loadKey ?? currentLoadKey
        let loadID = UUID()
        var loading = state
        loading.loadID = loadID
        loading.isLoading = true
        pages[tab] = loading
        defer {
            if pages[tab]?.loadID == loadID { pages[tab]?.isLoading = false }
        }
        do {
            let page = try await appState.historyPage(historyQuery(for: tab, cursor: reset ? nil : state.cursor))
            guard !Task.isCancelled, var current = pages[tab], current.loadID == loadID else { return }
            if reset {
                current.records = page.records
                current.loadedKey = targetKey
            } else {
                let existingIDs = Set(current.records.map(\.id))
                current.records.append(contentsOf: page.records.filter { !existingIDs.contains($0.id) })
            }
            let hasMore = page.nextCursor != nil
            if current.records.count >= maxLoadedRecords {
                current.records = Array(current.records.prefix(maxLoadedRecords))
                current.cursor = nil
                current.reachedLimit = hasMore
            } else {
                current.cursor = page.nextCursor
                current.reachedLimit = false
            }
            current.errorMessage = nil
            pages[tab] = current
            clampSelection()
        } catch is CancellationError {
            return
        } catch {
            guard pages[tab]?.loadID == loadID else { return }
            pages[tab]?.errorMessage = L("读取失败：\(error.localizedDescription)", "Load failed: \(error.localizedDescription)")
        }
    }

    /// 列表底部：还有下一页时放一个加载触发器，出现在视野里就加载；出错时提供重试。
    @ViewBuilder
    private dynamic func pagingFooter(_ tab: PagedTab, message: String? = nil) -> ViewPart<some View> { ViewPart {
        let state = pages[tab] ?? PagedRecords()
        if let message = message ?? state.errorMessage {
            VStack(spacing: 4) {
                Text(message)
                    .foregroundStyle(PanelDesign.danger)
                Button(L("重试", "Retry")) {
                    Task { await loadPage(tab, reset: state.records.isEmpty, loadKey: currentLoadKey) }
                }
                .disabled(state.isLoading)
            }
            .font(PanelDesign.captionFont)
            .frame(maxWidth: .infinity)
            .padding(8)
        } else if state.cursor != nil {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity)
                .padding(8)
                // 每加载一页换一次身份：新页仍不够填满时，触发器还在视野里也会再次加载。
                .id(state.records.count)
                .onAppear {
                    Task { await loadPage(tab, reset: false) }
                }
        } else if state.reachedLimit {
            Text(L("这里最多显示 \(maxLoadedRecords) 条，更早的记录请在历史面板中搜索", "Showing up to \(maxLoadedRecords) items here. Search older items in the history panel."))
                .font(PanelDesign.captionFont)
                .foregroundStyle(PanelDesign.textMuted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(8)
        }
    } }

    // MARK: - Text (text + link clipboard)

    private var textRecords: [ClipboardRecord] { pages[.text]?.records ?? [] }

    private dynamic var textList: ViewPart<some View> { ViewPart {
        let items = listItems(.text, textRecords)
        let selected = selectedItemID
        return Group {
            if items.isEmpty {
                pagedEmptyState(.text, icon: "text.alignleft", empty: L("暂无文本记录", "No text items"), noMatch: L("没有匹配的文本", "No matching text"))
            } else {
                selectionScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(items) { item in
                            if case let .incoming(incoming) = item {
                                incomingRow(incoming)
                            } else if let record = item.record {
                                Button {
                                    pasteRecordFromPointer(record)
                                } label: {
                                    textRow(record, isSelected: selected == record.id)
                                }
                                .buttonStyle(.plain)
                                .modifier(dragSource(record))
                                .id(record.id)
                                .folderFlyout(grid: folderGrid, appState: appState, anchor: record.id, drag: dragHandlers(closesFolder: true))
                                .contextMenu { recordMenu(record) }
                            }
                        }
                        pagingFooter(.text)
                    }
                }
            }
        }
    } }

    /// 第一页加载中显示进度，失败显示重试，否则显示空状态。
    @ViewBuilder
    private func pagedEmptyState(_ tab: PagedTab, icon: String, empty: String, noMatch: String) -> some View {
        if pages[tab]?.isLoading == true {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let message = pages[tab]?.errorMessage {
            pagingFooter(tab, message: message)
        } else {
            emptyState(icon: hasSearch ? "magnifyingglass" : icon, text: hasSearch ? noMatch : empty)
        }
    }

    private dynamic func textRow(_ record: ClipboardRecord, isSelected: Bool) -> ViewPart<some View> { ViewPart {
        HStack(spacing: 8) {
            AppIcon(
                systemName: record.kind.panelFooterIcon,
                size: .xs,
                style: .badge(record.kind.panelTint)
            )

            Text(compactPreview(record.preview))
                .font(PanelDesign.labelFont)
                .foregroundStyle(PanelDesign.textPrimary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            let formattingState = ClipboardTextFormattingState.state(for: record)
            if let badgeTitle = formattingState.badgeTitle {
                let badgeTint = formattingState.isMarkup ? PanelDesign.accent : PanelDesign.kindText
                Text(badgeTitle)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(badgeTint)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(badgeTint.opacity(0.14))
                    .clipShape(PanelChromeShape(role: .capsule))
                    .help(formattingState.tooltip)
            }

            FolderDots(colorIndexes: appState.groupColorIndexes(for: record.id))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(isSelected ? PanelDesign.selectedFill : Color.clear)
        .compactHover(cornerRadius: 7)
        // 分隔线画在行内：单独一条 1pt 的线会让光标划过时先离开上一行、再进入下一行，高亮跟着闪一下。
        .overlay(alignment: .bottom) {
            Rectangle().fill(PanelDesign.hairline.opacity(0.6)).frame(height: 1)
        }
    } }

    // MARK: - Links

    private var linkRecords: [ClipboardRecord] { pages[.link]?.records ?? [] }

    private dynamic var linkList: ViewPart<some View> { ViewPart {
        let items = listItems(.link, linkRecords)
        let selected = selectedItemID
        return Group {
            if items.isEmpty {
                pagedEmptyState(.link, icon: "link", empty: L("暂无链接记录", "No link items"), noMatch: L("没有匹配的链接", "No matching links"))
            } else {
                selectionScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(items) { item in
                            if case let .incoming(incoming) = item {
                                incomingRow(incoming)
                            } else if let record = item.record {
                                Button {
                                    pasteRecordFromPointer(record)
                                } label: {
                                    textRow(record, isSelected: selected == record.id)
                                }
                                .buttonStyle(.plain)
                                .modifier(dragSource(record))
                                .id(record.id)
                                .folderFlyout(grid: folderGrid, appState: appState, anchor: record.id, drag: dragHandlers(closesFolder: true))
                                .contextMenu { recordMenu(record) }
                            }
                        }
                        pagingFooter(.link)
                    }
                }
            }
        }
    } }

    // MARK: - Images

    private var imageRecords: [ClipboardRecord] { pages[.image]?.records ?? [] }

    private dynamic var imageGrid: ViewPart<some View> { ViewPart {
        let items = listItems(.image, imageRecords)
        let selected = selectedItemID
        return Group {
            if items.isEmpty {
                pagedEmptyState(.image, icon: "photo", empty: L("暂无图片记录", "No image items"), noMatch: L("没有匹配的图片", "No matching images"))
            } else {
                selectionScrollView {
                    LazyVStack(spacing: 0) {
                        LazyVGrid(columns: mediaColumns, spacing: mediaSpacing) {
                            ForEach(items) { item in
                                if case let .incoming(incoming) = item {
                                    if let transfer = SyncController.shared.transfer(of: incoming) { IncomingHistoryTile(transfer: transfer) }
                                } else if let record = item.record {
                                    Button {
                                        onPaste(record)
                                    } label: {
                                        // Variable aspect ratios: fixed square cell + fit (letterbox).
                                        mediaTile(
                                            path: record.imagePath,
                                            missingIcon: "photo",
                                            fit: .contain,
                                            isSelected: selected == record.id
                                        )
                                        .overlay(alignment: .topTrailing) {
                                            FolderDots(colorIndexes: appState.groupColorIndexes(for: record.id))
                                                .padding(6)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    .modifier(dragSource(record, stripsWithShift: false))
                                    .id(record.id)
                                    .folderFlyout(grid: folderGrid, appState: appState, anchor: record.id, drag: dragHandlers(closesFolder: true))
                                    .contextMenu { recordMenu(record) }
                                    .accessibilityLabel(L("粘贴图片", "Paste image"))
                                }
                            }
                        }
                        .padding(mediaPadding)
                        pagingFooter(.image)
                    }
                }
            }
        }
    } }

    // MARK: - Todos

    /// 待办和二维码已全部在内存里：本地按关键词过滤，懒加载列表只渲染可见部分。
    private var filteredTodos: [TodoItem] {
        let query = FuzzySearch.normalize(appliedQuery)
        let todos = query.isEmpty
            ? appState.todos
            : appState.todos.filter { FuzzySearch.matches(query, in: FuzzySearch.normalize($0.title)) }
        return todos
    }

    private var filteredQRCodes: [QRCodeRecord] {
        let query = FuzzySearch.normalize(appliedQuery)
        let codes = query.isEmpty
            ? appState.qrCodes
            : appState.qrCodes.filter { FuzzySearch.matches(query, in: FuzzySearch.normalize($0.content)) }
        return codes
    }

    private dynamic var todoList: ViewPart<some View> { ViewPart {
        let items = filteredTodos
        let selected = selectedItemID
        return VStack(spacing: 0) {
            quickTodoInput
            Divider().overlay(PanelDesign.hairline)

            Group {
                if items.isEmpty {
                    emptyState(icon: hasSearch ? "magnifyingglass" : "checklist", text: hasSearch ? L("没有匹配的待办", "No matching todos") : L("暂无待办", "No todos"))
                } else {
                    selectionScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(items) { todo in
                                Button {
                                    appState.toggleTodo(todo)
                                } label: {
                                    todoRow(todo, isSelected: selected == todo.id)
                                }
                                .buttonStyle(.plain)
                                .id(todo.id)
                                .contextMenu {
                                    Button {
                                        appState.toggleTodo(todo)
                                    } label: {
                                        Label(
                                            todo.isCompleted ? L("标记为未完成", "Mark Incomplete") : L("标记为完成", "Mark Complete"),
                                            appSymbol: todo.isCompleted ? "circle" : "checkmark.circle"
                                        )
                                    }
                                    Divider()
                                    Button(role: .destructive) {
                                        appState.deleteTodo(todo)
                                    } label: {
                                        Label(L("删除", "Delete"), appSymbol: "trash")
                                    }
                                }
                                Divider().overlay(PanelDesign.divider)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    } }

    private var quickTodoInput: some View {
        HStack(spacing: 8) {
            Image(appSymbol: "plus.circle.fill", pointSize: 12)
                .foregroundStyle(focusedField == .quickTodo ? PanelDesign.accent : PanelDesign.textMuted)

            TextField(L("新建待办，按回车保存", "New todo, press Return to save"), text: $quickTodoTitle)
                .textFieldStyle(.plain)
                .font(PanelDesign.bodyFont)
                .foregroundStyle(PanelDesign.textPrimary)
                .focused($focusedField, equals: .quickTodo)
                .onSubmit(createQuickTodo)
                .accessibilityLabel(L("快速新建待办", "Quick add todo"))
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .frame(height: 32)
        .background(
            NativeLiquidGlass.recessedWellFill(
                for: PanelDesign.fieldFill,
                reduceTransparency: reduceTransparency
            )
        )
        .clipShape(PanelChromeShape(role: .capsule))
        .overlay(
            PanelChromeBorder(
                role: .capsule,
                color: focusedField == .quickTodo ? PanelDesign.accent.opacity(0.75) : PanelDesign.borderSubtle,
                calibrationColor: PanelDesign.accentSecondary
            )
        )
        .padding(8)
        .animation(reduceMotion ? nil : PanelDesign.quickAnimation, value: focusedField)
    }

    private func createQuickTodo() {
        let title = quickTodoTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        guard appState.createTodo(
            title: title,
            categoryPath: TodoFactory.defaultCategoryPath,
            dueDate: nil,
            priority: .normal
        ) != nil else { return }
        quickTodoTitle = ""
        requestQuickTodoFocus()
    }

    private func requestQuickTodoFocus() {
        Task { @MainActor in
            await Task.yield()
            guard selectedTab == .todos else { return }
            focusedField = .quickTodo
        }
    }

    private dynamic func todoRow(_ todo: TodoItem, isSelected: Bool) -> ViewPart<some View> { ViewPart {
        HStack(spacing: 8) {
            Image(appSymbol: todo.isCompleted ? "checkmark.circle.fill" : "circle", pointSize: 13)
                .foregroundStyle(todo.isCompleted ? PanelDesign.success : PanelDesign.textMuted)
                .frame(width: 16)

            Text(todo.title)
                .font(PanelDesign.labelFont)
                .foregroundStyle(todo.isCompleted ? PanelDesign.textDim : PanelDesign.textPrimary)
                .strikethrough(todo.isCompleted)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            if todo.priority == .high, !todo.isCompleted {
                Circle()
                    .fill(PanelDesign.danger)
                    .frame(width: 6, height: 6)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(isSelected ? PanelDesign.selectedFill : Color.clear)
        .compactHover(cornerRadius: 7)
        .contentShape(Rectangle())
    } }

    // MARK: - QR

    private dynamic var qrGrid: ViewPart<some View> { ViewPart {
        let items = filteredQRCodes
        let selected = selectedItemID
        return Group {
            if items.isEmpty {
                emptyState(icon: hasSearch ? "magnifyingglass" : "qrcode", text: hasSearch ? L("没有匹配的二维码", "No matching QR codes") : L("暂无二维码", "No QR codes"))
            } else {
                selectionScrollView {
                    LazyVGrid(columns: mediaColumns, spacing: mediaSpacing) {
                        ForEach(items) { qr in
                            Button {
                                copyQRImage(qr)
                            } label: {
                                VStack(spacing: 6) {
                                    // Generated QR codes are square; fill the cell cleanly.
                                    mediaTile(
                                        path: qr.imagePath,
                                        missingIcon: "qrcode",
                                        fit: .fill,
                                        background: .white,
                                        isSelected: selected == qr.id
                                    )

                                    Text(compactPreview(qr.content))
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(PanelDesign.textSecondary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.center)
                                        .frame(maxWidth: .infinity)
                                }
                            }
                            .buttonStyle(.plain)
                            .id(qr.id)
                            .contextMenu {
                                Button {
                                    copyQRImage(qr)
                                } label: {
                                    Label(L("复制二维码图片", "Copy QR Image"), appSymbol: "doc.on.doc")
                                }
                                Divider()
                                Button(role: .destructive) {
                                    appState.deleteQRCode(qr)
                                } label: {
                                    Label(L("删除", "Delete"), appSymbol: "trash")
                                }
                            }
                            .accessibilityLabel(L("复制二维码，\(qr.content)", "Copy QR code, \(qr.content)"))
                        }
                    }
                    .padding(mediaPadding)
                }
            }
        }
    } }

    // MARK: - Context menu

    /// 剪贴板记录的右键菜单，与卡片栏、晾衣架保持同一组常用操作。
    @ViewBuilder
    private dynamic func recordMenu(_ record: ClipboardRecord) -> ViewPart<some View> { ViewPart {
        let folders = (appState.groupMembership[record.id] ?? []).compactMap(appState.group(id:))
        let availableTransforms = ClipboardTextTransforms.availableTransforms(for: record)
        Button {
            onPaste(record)
        } label: {
            Label(L("粘贴", "Paste"), appSymbol: "doc.on.clipboard")
        }
        if availableTransforms.contains(.stripFormatting) {
            Button {
                applyTextTransform(.stripFormatting, to: record, pasteAfter: true)
            } label: {
                Label(L("去除格式并粘贴", "Strip Formatting & Paste"), appSymbol: "wand.and.stars")
            }
            .keyboardShortcut(.return, modifiers: .shift)
        }
        Button {
            Task { @MainActor in
                if !(await appState.toggleFavorite(record)) {
                    pages[.favorites]?.errorMessage = appState.persistenceMessage
                }
                folderGrid.reload()
            }
        } label: {
            // 取消收藏会一并移出所有收藏夹，菜单里直接写明。
            Label(
                record.isFavorite
                    ? (folders.isEmpty
                        ? L("取消收藏", "Unfavorite")
                        : L("取消收藏（移出 \(folders.count) 个收藏夹）", "Unfavorite (removes from \(folders.count) collections)"))
                    : L("收藏", "Favorite"),
                appSymbol: record.isFavorite ? "star.slash" : "star"
            )
        }
        Menu {
            HistoryMenuContent(entries: FavoriteFolderMenu.addEntries(
                appState: appState,
                recordIDs: [record.id],
                setMembership: { folderID, isMember in
                    setMembership([record.id], folderID: folderID, isMember: isMember)
                },
                newFolder: { beginNewFolder(recordIDs: [record.id]) }
            ))
        } label: {
            Label(L("收藏到", "Add to Collection"), appSymbol: "folder")
        }
        // 网格从这一项旁边弹出，不用切到「收藏」。
        if folders.count == 1, let folder = folders.first {
            Button {
                folderGrid.open(folder.id, anchor: AnyHashable(record.id))
            } label: {
                Label(L("打开收藏夹「\(folder.name)」", "Open Collection \"\(folder.name)\""), appSymbol: "square.grid.2x2")
            }
        } else if !folders.isEmpty {
            Menu {
                ForEach(folders) { folder in
                    Button(folder.name) {
                        folderGrid.open(folder.id, anchor: AnyHashable(record.id))
                    }
                }
            } label: {
                Label(L("打开收藏夹", "Open Collection"), appSymbol: "square.grid.2x2")
            }
        }
        Button {
            downloadRecord(record)
        } label: {
            Label(L("下载", "Download"), appSymbol: "arrow.down.circle")
        }
        Button {
            saveRecordAs(record)
        } label: {
            Label(L("另存为…", "Save As…"), appSymbol: "square.and.arrow.down")
        }
        Button {
            if HistoryPinSupport.pin(record) { onClose() }
        } label: {
            Label(L("贴图到屏幕", "Pin to Screen"), appSymbol: "pin")
        }
        Button {
            if appState.createTodo(
                from: record,
                categoryPath: TodoFactory.defaultCategoryPath,
                externalLink: record.urlString.flatMap(URL.init(string:)),
                dueDate: nil,
                priority: .normal
            ), visibleTabs.contains(.todos) {
                switchTab(to: .todos)
            }
        } label: {
            Label(L("转为待办", "Convert to Todo"), appSymbol: "checklist")
        }
        if let content = QRCodeFactory.defaultContent(from: record) {
            Button {
                if (try? appState.createQRCode(from: record, content: content)) != nil,
                   visibleTabs.contains(.qrCodes) {
                    switchTab(to: .qrCodes)
                }
            } label: {
                Label(L("生成二维码", "Generate QR Code"), appSymbol: "qrcode")
            }
        }
        if let urlString = record.urlString, let url = URL(string: urlString) {
            Button {
                NSWorkspace.shared.open(url)
            } label: {
                Label(L("打开链接", "Open Link"), appSymbol: "arrow.up.right")
            }
        }
        if !availableTransforms.isEmpty {
            Menu {
                ForEach(availableTransforms) { kind in
                    Menu {
                        Button {
                            applyTextTransform(kind, to: record, pasteAfter: false)
                        } label: {
                            Label(L("复制结果", "Copy Result"), appSymbol: "doc.on.doc")
                        }
                        Button {
                            applyTextTransform(kind, to: record, pasteAfter: true)
                        } label: {
                            Label(L("直接粘贴", "Paste Result"), appSymbol: "doc.on.clipboard")
                        }
                    } label: {
                        Label(kind.title, appSymbol: kind.symbolName)
                    }
                }
            } label: {
                Label(L("文本处理", "Text Actions"), appSymbol: "wand.and.stars")
            }
        }
        HistoryMenu { DeviceMenu.entries(for: [record], from: .dropdown) }
        Divider()
        Button(role: .destructive) {
            appState.deleteRecord(record)
        } label: {
            Label(L("删除", "Delete"), appSymbol: "trash")
        }
    } }

    private func applyTextTransform(
        _ kind: ClipboardTextTransformKind,
        to record: ClipboardRecord,
        pasteAfter: Bool
    ) {
        guard let source = ClipboardTextTransforms.sourceText(for: record),
              let result = ClipboardTextTransforms.apply(kind, to: source) else {
            return
        }
        if pasteAfter {
            let synthetic = ClipboardRecord(
                id: UUID(),
                kind: .text,
                preview: String(result.output.prefix(120)),
                text: result.output,
                contentHash: "transformed-\(UUID().uuidString)",
                createdAt: Date()
            )
            onPaste(synthetic)
        } else if ClipboardCoordinator.shared.writeString(result.output, policy: .share) {
            appState.showClipboardFeedback(result.summary)
        }
    }

    private func downloadRecord(_ record: ClipboardRecord) {
        let configuredPath = appState.settings.exportDirectoryPath
        let imageFormat = appState.settings.imageExportFormat
        Task { @MainActor in
            do {
                let destination = try await Task.detached(priority: .userInitiated) {
                    try ClipboardRecordExport.save(
                        record,
                        configuredPath: configuredPath,
                        imageFormat: imageFormat
                    )
                }.value
                let folderName = destination.deletingLastPathComponent().lastPathComponent
                appState.permissionMessage = L(
                    "已保存到「\(folderName)」：\(destination.lastPathComponent)",
                    "Saved to \(folderName): \(destination.lastPathComponent)"
                )
                SoundFeedbackManager.shared.play(.screenshotComplete)
            } catch {
                appState.permissionMessage = L(
                    "下载失败：\(error.localizedDescription)",
                    "Download failed: \(error.localizedDescription)"
                )
                NSSound.beep()
            }
        }
    }

    private func saveRecordAs(_ record: ClipboardRecord) {
        let isImage = ClipboardRecordExport.isImageExportable(record)
        let imageFormat = appState.settings.imageExportFormat
        let ext = isImage ? imageFormat.pathExtension : "txt"
        let panel = NSSavePanel()
        panel.allowedContentTypes = [isImage ? imageFormat.contentType : .plainText]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = "PastePlus-\(record.id.uuidString.prefix(8)).\(ext)"
        panel.directoryURL = ClipboardRecordExport.resolvedDirectory(
            configuredPath: appState.settings.exportDirectoryPath
        )

        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let destination = panel.url else { return }

        Task { @MainActor in
            do {
                try await Task.detached(priority: .userInitiated) {
                    try ClipboardRecordExport.export(
                        record,
                        to: destination,
                        imageFormat: imageFormat
                    )
                }.value
                let folderName = destination.deletingLastPathComponent().lastPathComponent
                appState.permissionMessage = L(
                    "已保存到「\(folderName)」：\(destination.lastPathComponent)",
                    "Saved to \(folderName): \(destination.lastPathComponent)"
                )
                SoundFeedbackManager.shared.play(.screenshotComplete)
            } catch {
                appState.permissionMessage = L(
                    "下载失败：\(error.localizedDescription)",
                    "Download failed: \(error.localizedDescription)"
                )
                NSSound.beep()
            }
        }
    }

    // MARK: - Delete confirmation

    /// 当前分类对应的删除范围；待办和二维码不提供批量删除。
    private var deleteScope: HistoryDeleteConfirmation.Scope? {
        switch selectedTab {
        case .all: .all
        case .favorites: .favorites
        case .text: .kind(.text)
        case .link: .kind(.link)
        case .image: .kind(.image)
        case .todos, .qrCodes: nil
        }
    }

    private func requestDeleteConfirmation() {
        guard let scope = deleteScope else { return }
        deleteConfirmation = HistoryDeleteConfirmation(scope: scope, scopeTitle: selectedTab.title)
    }

    private func cancelDeleteConfirmation() {
        deleteConfirmation = nil
    }

    private func performDelete(_ deletion: HistoryDeletion) {
        cancelDeleteConfirmation()
        Task { @MainActor in
            _ = await appState.deleteHistory(deletion)
            selectedIndex = 0
        }
    }

    // MARK: - Shared

    private var mediaColumns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(minimum: 64), spacing: mediaSpacing, alignment: .top),
            count: MenuBarDropdownLayout.mediaGridColumns
        )
    }

    private enum MediaTileFit {
        /// Letterbox inside a fixed square — for arbitrary clipboard images.
        case contain
        /// Crop/fill a fixed square — for known-square QR images.
        case fill
    }

    /// Always lays out as a 1:1 cell so mixed image sizes cannot break the grid.
    private dynamic func mediaTile(
        path: String?,
        missingIcon: String,
        fit: MediaTileFit,
        background: Color = PanelDesign.bgHighlight,
        isSelected: Bool = false
    ) -> ViewPart<some View> { ViewPart {
        ZStack {
            background
            AsyncImagePreview(path: path, maxPixelSize: 256) { image, didLoadPreview in
                if let image {
                    Image(nsImage: image)
                        .interpolation(fit == .fill ? .none : .medium)
                        .resizable()
                        .aspectRatio(contentMode: fit == .contain ? .fit : .fill)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(fit == .contain ? 6 : 0)
                } else if didLoadPreview {
                    Image(appSymbol: missingIcon, pointSize: 22)
                        .foregroundStyle(PanelDesign.textDim)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(1, contentMode: .fit)
        .clipped()
        .clipShape(PanelChromeShape(role: .card, corner: 8))
        .overlay(
            PanelChromeBorder(
                role: .card,
                color: isSelected ? PanelDesign.accent : PanelDesign.hairline,
                calibrationColor: PanelDesign.accent,
                corner: 8
            )
        )
        .overlay {
            if isSelected {
                PanelChromeShape(role: .card, corner: 8)
                    .stroke(PanelDesign.accent, lineWidth: 2)
            }
        }
        .compactHover(cornerRadius: 8)
        .contentShape(PanelChromeShape(role: .card, corner: 8))
    } }

    private func emptyState(icon: String, text: String) -> some View {
        VStack(spacing: 8) {
            AppIcon(
                systemName: icon,
                size: .lg,
                style: .subtleContainer,
                foregroundColor: PanelDesign.textDim
            )
            Text(text)
                .font(PanelDesign.captionFont)
                .foregroundStyle(PanelDesign.textMuted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func compactPreview(_ text: String) -> String {
        let collapsed = text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return collapsed.isEmpty ? L("（空）", "(Empty)") : collapsed
    }

    private func copyQRImage(_ qr: QRCodeRecord) {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: qr.imagePath)) else {
            return
        }
        guard ClipboardCoordinator.shared.writePNG(data, policy: .share) else {
            return
        }
        onClose()
    }
}

/// 两列按实际卡片高度填入较短列，布局只使用 SwiftUI 测量结果。
private struct FavoriteMasonryLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? CGFloat(MenuBarDropdownLayout.preferredWidth - 16)
        let frames = frames(for: subviews, width: width)
        return CGSize(width: width, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(for: subviews, width: bounds.width)) {
            view.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: frame.width, height: frame.height)
            )
        }
    }

    /// ponytail: 每次追加40条，超大收藏列表需要时再引入虚拟化。
    private func frames(for subviews: Subviews, width: CGFloat) -> [CGRect] {
        let columnWidth = max(0, (width - spacing) / 2)
        var heights: [CGFloat] = [0, 0]
        return subviews.map { view in
            let column = heights[0] <= heights[1] ? 0 : 1
            let size = view.sizeThatFits(ProposedViewSize(width: columnWidth, height: nil))
            let frame = CGRect(x: CGFloat(column) * (columnWidth + spacing), y: heights[column], width: columnWidth, height: size.height)
            heights[column] = frame.maxY + spacing
            return frame
        }
    }
}

/// 收藏卡片只展示内容及直贴槽位，图片通过共享缓存异步加载。
private struct FavoriteHistoryCard: View {
    var record: ClipboardRecord
    /// 在全部收藏里的序号；收藏夹里的卡片为空。
    var position: Int?
    var isSelected = false
    var hotKey: HotKey
    /// 所在收藏夹的颜色，右上角画成小圆点。
    var folderColors: [Int] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if record.kind == .image {
                AsyncImagePreview(path: record.imagePath, maxPixelSize: 320) { image, didLoadPreview in
                    if let image {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxHeight: 220)
                            .frame(maxWidth: .infinity)
                    } else {
                        VStack(spacing: 6) {
                            Image(appSymbol: "photo")
                            Text(didLoadPreview ? L("图片不可用", "Image unavailable") : L("加载中…", "Loading…"))
                                .font(PanelDesign.captionFont)
                        }
                        .foregroundStyle(PanelDesign.textMuted)
                        .frame(maxWidth: .infinity)
                        .frame(height: 100)
                    }
                }
            } else {
                Text(record.text ?? record.urlString ?? record.preview)
                    .font(PanelDesign.labelFont)
                    .foregroundStyle(PanelDesign.textPrimary)
                    .lineLimit(8)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let position, position < 5 {
                HStack(spacing: 4) {
                    Text("\(position + 1)")
                    Spacer(minLength: 0)
                    if hotKey.isAssigned { Text(hotKey.displayString) }
                }
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(PanelDesign.textMuted)
            }
        }
        .padding(8)
        .background(PanelDesign.bgHighlight)
        .overlay(alignment: .topTrailing) {
            FolderDots(colorIndexes: folderColors)
                .padding(5)
        }
        .clipShape(PanelChromeShape(role: .card, corner: 8))
        .overlay(
            PanelChromeBorder(role: .card, color: isSelected ? PanelDesign.accent : PanelDesign.hairline, calibrationColor: PanelDesign.accent, corner: 8)
        )
        .overlay {
            if isSelected {
                PanelChromeShape(role: .card, corner: 8)
                    .stroke(PanelDesign.accent, lineWidth: 2)
            }
        }
        .compactHover(cornerRadius: 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(position.map { L("收藏第 \($0 + 1) 条，\(record.preview)", "Favorite #\($0 + 1), \(record.preview)") } ?? L("收藏，\(record.preview)", "Favorite, \(record.preview)"))
        .accessibilityHint(
            hotKey.isAssigned
                ? L("点击粘贴，快捷键 \(hotKey.displayString)", "Click to paste, shortcut \(hotKey.displayString)")
                : L("点击粘贴", "Click to paste")
        )
    }
}

/// 记录所在收藏夹的颜色小圆点，最多三个。
private struct FolderDots: View {
    var colorIndexes: [Int]

    var body: some View {
        if !colorIndexes.isEmpty {
            HStack(spacing: 3) {
                ForEach(Array(colorIndexes.prefix(3).enumerated()), id: \.offset) { _, index in
                    Circle()
                        .fill(ClipboardGroupColors.color(index))
                        .frame(width: 6, height: 6)
                        .overlay(Circle().stroke(PanelDesign.bgElevated, lineWidth: 1))
                }
            }
            .help(L("在收藏夹里", "In a collection"))
            .accessibilityHidden(true)
        }
    }
}

/// 小面板里的悬停高亮：立即切换、不做淡入淡出，命中区域铺满整项。
///
/// 列表项之间光标一跨过去，带动画的高亮会在上一项淡出、下一项淡入之间露出空档，看起来一闪一闪。
private struct CompactHover: ViewModifier {
    var cornerRadius: CGFloat
    @ObservedObject private var themeController = PanelThemeController.shared
    @State private var isHovering = false

    func body(content: Content) -> some View {
        let _ = themeController.revision
        return content
            .background(
                PanelChromeShape(role: .control, corner: cornerRadius)
                    .fill(isHovering ? PanelDesign.bgHighlight : Color.clear)
            )
            .overlay(
                PanelChromeShape(role: .control, corner: cornerRadius)
                    .strokeBorder(isHovering ? PanelDesign.accent.opacity(0.28) : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
            .onHover { hovering in
                guard isHovering != hovering else { return }
                isHovering = hovering
            }
    }
}

private extension View {
    func compactHover(cornerRadius: CGFloat) -> some View {
        modifier(CompactHover(cornerRadius: cornerRadius))
    }

    /// 收藏夹网格气泡从这一项的右侧弹出（屏幕右边放不下时系统会换到左侧）。
    func folderFlyout(grid: FolderGridState, appState: AppState, anchor id: UUID, drag: RecordDragHandlers) -> some View {
        background {
            if grid.isAnchor(AnyHashable(id)), let summary = grid.summary {
                Color.clear.popover(
                    isPresented: Binding(
                        get: { grid.isAnchor(AnyHashable(id)) },
                        set: { presented in if !presented { grid.close() } }
                    ),
                    arrowEdge: .trailing
                ) {
                    FolderGridPopover(grid: grid, appState: appState, summary: summary, drag: drag)
                }
            }
        }
    }
}
