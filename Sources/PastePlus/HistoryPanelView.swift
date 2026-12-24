import AppKit
import PastePlusCore
import SwiftUI

struct HistoryPanelView: View {
    @ObservedObject var appState: AppState
    var onPaste: (ClipboardRecord) -> Void
    var onPasteDerived: (ClipboardRecord) -> Void
    var onViewTodos: () -> Void
    var onOpenCollage: () -> Void
    /// 打开设置。没有菜单栏图标的用户只能从这里进入设置。
    var onOpenSettings: () -> Void
    var onClose: () -> Void
    var onAutoHideSuspensionChange: (Bool) -> Void

    @ObservedObject private var theme = PanelThemeController.shared
    @ObservedObject private var backdropDisplay = PanelBackdropImageStore.shared.displayState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.displayScale) private var displayScale
    @Environment(\.isPanelVisible) private var isPanelVisible

    private var usesCustomBackdrop: Bool {
        backdropDisplay.snapshot.isActive && !reduceTransparency
    }

    @StateObject private var model: HistoryPanelViewModel
    @StateObject private var dragState = RecordDragState(host: .cards)
    @State private var isRailSuspended = false
    @State private var idleReclaimTask: Task<Void, Never>?

    init(
        appState: AppState,
        onPaste: @escaping (ClipboardRecord) -> Void,
        onPasteDerived: @escaping (ClipboardRecord) -> Void,
        onViewTodos: @escaping () -> Void,
        onOpenCollage: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void = {},
        onClose: @escaping () -> Void,
        onAutoHideSuspensionChange: @escaping (Bool) -> Void
    ) {
        self.appState = appState
        self.onPaste = onPaste
        self.onPasteDerived = onPasteDerived
        self.onViewTodos = onViewTodos
        self.onOpenCollage = onOpenCollage
        self.onOpenSettings = onOpenSettings
        self.onClose = onClose
        self.onAutoHideSuspensionChange = onAutoHideSuspensionChange
        _model = StateObject(wrappedValue: HistoryPanelViewModel(
            appState: appState,
            onPaste: onPaste,
            onPasteDerived: onPasteDerived,
            onViewTodos: onViewTodos,
            onClose: onClose,
            onAutoHideSuspensionChange: onAutoHideSuspensionChange
        ))
    }

    var body: some View {
        let _ = theme.revision
        panelDisappearance
    }

    // MARK: - body 分段
    //
    // 这个 body 原先是一个表达式里串联的三十多个修饰符。Swift 6.2 的约束求解器在这种
    // 规模下会报 `unable to type-check this expression in reasonable time`，因此按语义
    // 切成若干段（每段不超过十个修饰符）。修饰符的应用顺序与拆分前逐条一致，渲染结果不变。

    /// 收尾：调试注入与视图消失清理。
    private var panelDisappearance: some View {
        panelDataChanges
            #if PASTEPLUS_DEBUG_TOOLS
            .onReceive(appState.debugUIControl.$historyCommand, perform: handleDebugHistoryCommand)
            .debugAutomationIdentifier(AccessibilityIdentifiers.historyPanel)
            #endif
            .onDisappear {
                model.cancelPendingSearch()
                onAutoHideSuspensionChange(false)
            }
    }

    /// 数据变更：删除确认、资料换代与自动收起挂起。
    private var panelDataChanges: some View {
        panelSelectionChanges
            .onChange(of: model.deleteConfirmation != nil) {
                updateAutoHideSuspension()
            }
            .onChange(of: appState.records) { model.historyDataChanged(isPanelVisible: isPanelVisible) }
            .onChange(of: appState.incomingItems) { model.historyDataChanged(isPanelVisible: isPanelVisible) }
            .onChange(of: appState.todos) { model.sourceDataChanged(isPanelVisible: isPanelVisible) }
            .onChange(of: appState.qrCodes) { model.sourceDataChanged(isPanelVisible: isPanelVisible) }
            .onChange(of: appState.historyRevision) {
                if isPanelVisible {
                    model.reloadFolderMembers()
                } else {
                    model.deferFolderReload()
                }
            }
            .onChange(of: model.openFolderID) { updateAutoHideSuspension() }
            .onChange(of: dragState.isDragging) { updateAutoHideSuspension() }
            .onChange(of: isPanelVisible) {
                // 面板收起时网格气泡跟着关掉，不留在屏幕上；打开时立即同步延迟的更新。
                if isPanelVisible {
                    idleReclaimTask?.cancel()
                    idleReclaimTask = nil
                    isRailSuspended = false
                    model.flushDeferredUpdatesIfNeeded()
                } else {
                    dragState.reset()
                    model.closeFolder()
                    scheduleIdleMemoryReclaim()
                }
            }
            .onDisappear {
                idleReclaimTask?.cancel()
                idleReclaimTask = nil
            }
            .onChange(of: appState.groups) { model.historyDataChanged(isPanelVisible: isPanelVisible) }
    }

    /// 查询与选中变化：筛选、搜索、结果换代与检查器。
    private var panelSelectionChanges: some View {
        panelLifecycle
            .onChange(of: model.selectedFilter) {
                appState.rememberHistoryTab(model.selectedFilter)
                model.closeFolder()
                if !model.canMultiSelect { model.exitMultiSelect() }
                model.requestDatabasePage()
            }
            .onChange(of: model.searchText) {
                model.scheduleSearchDebounce()
            }
            .onChange(of: model.debouncedSearchText) {
                model.requestDatabasePage()
            }
            .onChange(of: appState.loadedHistoryQuery) {
                // 结果换代整体放进一个动画事务：留下的卡片滑到新位置，增删的卡片淡入淡出。
                withAnimation(reduceMotion ? nil : PanelDesign.panelAnimation) {
                    model.resetResults()
                }
            }
            .onChange(of: model.selectedItemID) {
                // Only refresh inspector fields when the side panel is open.
                if let mode = model.inspectorMode, !mode.isGroupEditor {
                    model.resetInspectorForms()
                }
            }
            .onChange(of: model.inspectorMode) {
                // Keep the drawer alive while its date picker, menu, or text editor is active.
                updateAutoHideSuspension()
            }
    }

    /// 首屏装载、展示换代与标签页切换。
    private var panelLifecycle: some View {
        panelAnimations
            .onAppear {
                if let pendingTab = appState.consumePendingHistoryTab() {
                    model.resetForPresentation(requestedTab: pendingTab)
                } else {
                    model.rebuildDisplayedRecords()
                    model.requestDatabasePage()
                    if model.selectedItemID == nil {
                        model.selectFirstRecord()
                    }
                }
                appState.rememberHistoryTab(model.selectedFilter)
            }
            .onChange(of: appState.historyPresentationID) {
                idleReclaimTask?.cancel()
                idleReclaimTask = nil
                isRailSuspended = false
                model.resetForPresentation(requestedTab: appState.consumePendingHistoryTab())
            }
            .onChange(of: appState.historyTabRequestID) {
                if let tab = appState.consumeRequestedHistoryTab() {
                    model.applyRequestedTab(tab)
                }
            }
            .onChange(of: appState.settings.historyTabs) {
                model.syncSelectedFilterWithSettings()
            }
    }

    /// 动画事务。
    private var panelAnimations: some View {
        panelChrome
            .animation(reduceMotion ? nil : PanelDesign.quickAnimation, value: model.deleteConfirmation != nil)
            .animation(reduceMotion ? nil : PanelDesign.panelAnimation, value: model.inspectorMode)
            .animation(reduceMotion ? nil : PanelDesign.panelAnimation, value: model.feedback)
            .animation(reduceMotion ? nil : PanelDesign.panelAnimation, value: appState.clipboardFeedback)
    }

    /// 面板底色、配色、键盘事件与两层浮层（横幅、删除确认）。
    private var panelChrome: some View {
        panelLayout
            .premiumPanelBackground()
            .appColorScheme()
            .background(KeyboardHandlingView(onKeyDown: handleKey))
            .overlay(alignment: .bottom) {
                if let clipboardFeedback = appState.clipboardFeedback {
                    clipboardFeedbackBanner(clipboardFeedback)
                        .padding(.bottom, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if let feedback = model.feedback {
                    feedbackBanner(feedback)
                        .padding(.bottom, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .overlay {
                if model.deleteConfirmation != nil {
                    HistoryDeleteConfirmationScrim {
                        HistoryDeleteConfirmationDialog(
                            state: Binding(
                                get: { model.deleteConfirmation ?? HistoryDeleteConfirmation(scope: .all, scopeTitle: "") },
                                set: { model.deleteConfirmation = $0 }
                            ),
                            countMatching: appState.historyDeletionCount,
                            onCancel: model.cancelDeleteConfirmation,
                            onConfirm: model.performDelete
                        )
                    }
                }
            }
    }

    /// 几何布局与背景铺底。
    private dynamic var panelLayout: ViewPart<some View> { ViewPart {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                header
                    .frame(height: HistoryPanelLayout.headerHeight)
                Rectangle().fill(PanelDesign.hairline).frame(height: 1)
                HStack(spacing: 0) {
                    if isPanelVisible || !isRailSuspended {
                        historyRail(height: HistoryPanelLayout.bodyHeight(totalHeight: geometry.size.height))
                    } else {
                        Color.clear
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if model.inspectorMode != nil {
                        Rectangle().fill(PanelDesign.hairline).frame(width: 1)
                        inspector
                            .frame(width: model.inspectorMode?.isGroupEditor == true ? 380 : 480)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .frame(
                    height: HistoryPanelLayout.bodyHeight(totalHeight: geometry.size.height),
                    alignment: .top
                )
                .clipped()
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
            .background {
                if (isPanelVisible || !isRailSuspended), usesCustomBackdrop, let image = backdropDisplay.snapshot.image {
                    let scrimOpacity = PanelBackdropPolicy.cardBarPanelScrimOpacity(
                        intensity: backdropDisplay.snapshot.imageIntensity,
                        isDark: PanelDesign.isDark,
                        reduceTransparency: reduceTransparency
                    )
                    ZStack {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: geometry.size.width, height: geometry.size.height)
                        ViewportBackdropColor.solid(PanelDesign.bgBase)
                            .opacity(scrimOpacity)
                    }
                    .clipShape(PanelChromeShape(role: .panel))
                    .allowsHitTesting(false)
                }
            }
            .preparePanelBackdrop(
                store: PanelBackdropImageStore.shared,
                viewportSize: geometry.size,
                displayScale: displayScale,
                isPanelVisible: isPanelVisible,
                setting: appState.settings.panelBackdrop
            )
        }
    } }

    #if PASTEPLUS_DEBUG_TOOLS
    private func handleDebugHistoryCommand(_ command: DebugUIControl.HistoryCommand?) {
        guard let command else { return }
        appState.debugUIControl.consumeHistoryCommand(command)
        if command.closeFolder {
            model.closeFolder()
        }
        if let filter = command.filter {
            model.selectedFilter = filter
        }
        if let enter = command.enterMultiSelect {
            if enter {
                model.enterMultiSelect()
                if let count = command.multiSelectCount, count > 0 {
                    let records = Array(appState.records.prefix(count))
                    for rec in records {
                        if !model.multiSelection.contains(rec.id) {
                            model.multiSelection.append(rec.id)
                            model.multiSelectedRecords[rec.id] = rec
                        }
                    }
                }
            } else {
                model.exitMultiSelect()
            }
        }
        if let folderName = command.openFolderName {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 150_000_000)
                if let group = appState.groups.first(where: { $0.group.name == folderName })?.group {
                    model.openFolder(group.id, anchor: .group(group.id))
                }
            }
        }
    }
    #endif

    private dynamic var header: ViewPart<some View> { ViewPart {
        HStack(spacing: 12) {
            if model.isMultiSelecting {
                multiSelectBar
            } else {
                standardHeaderContent
            }
        }
        .padding(.horizontal, PanelUI.headerHorizontalPadding)
        // 顶栏高度由外层固定，背景要铺满整条，否则上下会露出面板底色。
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .deviceBarAnchor(.cards)
        .environment(\.panelCompactToolbar, true)
        .background {
            if usesCustomBackdrop {
                ViewportBackdropColor.solid(PanelDesign.bgElevated)
                    .opacity(
                        PanelBackdropPolicy.scrimOpacity(
                            intensity: backdropDisplay.snapshot.imageIntensity,
                            isDark: PanelDesign.isDark,
                            reduceTransparency: reduceTransparency
                        )
                    )
            } else if PanelTheme.usesNativeLiquidGlass && !reduceTransparency {
                let scale = 0.20 + 0.80 * NativeLiquidGlassPolicy.normalizedOpacity(PanelTheme.surfaceOpacity)
                (PanelDesign.isDark
                    ? Color(red: 0.11, green: 0.13, blue: 0.17).opacity(0.42 * scale)
                    : Color.white.opacity(0.42 * scale))
            } else if PanelTheme.isTranslucent && !reduceTransparency {
                PanelDesign.bgElevated.opacity(0.32)
            } else {
                PanelBackdrop(level: .elevated)
            }
        }
    } }

    /// 多选模式的操作条。
    private dynamic var multiSelectBar: ViewPart<some View> { ViewPart {
        HStack(spacing: 12) {
            Label(L("已选 \(model.multiSelection.count) 条", "\(model.multiSelection.count) selected"), appSymbol: "checkmark.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(PanelDesign.textPrimary)
                .lineLimit(1)

            Text(L("单击勾选，⇧ 点击连选", "Click to select, ⇧-click for range"))
                .font(.system(size: 11))
                .foregroundStyle(PanelDesign.textMuted)
                .lineLimit(1)

            Spacer(minLength: 8)

            Button {
                HistoryMenuPopup.show(model.addToGroupEntries(for: model.multiSelection))
            } label: {
                Label(L("收藏到", "Add to…"), appSymbol: "folder")
            }
            .buttonStyle(CapsuleActionButtonStyle())
            .disabled(model.multiSelection.isEmpty)

            Button {
                model.beginNewGroupFromSelection()
            } label: {
                Label(L("新建收藏夹", "New Collection"), appSymbol: "folder.badge.plus")
            }
            .buttonStyle(CapsuleActionButtonStyle())
            .disabled(model.multiSelection.isEmpty)

            Button {
                HistoryMenuPopup.show(model.pasteQueueMenuEntriesFromMultiSelection())
            } label: {
                Label(L("顺序粘贴", "Paste Queue"), appSymbol: "list.number")
            }
            .buttonStyle(CapsuleActionButtonStyle())
            .disabled(model.multiSelection.isEmpty)

            MultiSelectDeviceButton(model: model)

            Button {
                model.favoriteMultiSelection()
            } label: {
                Label(model.multiSelectionFavoritesAll ? L("收藏", "Favorite") : L("取消收藏", "Unfavorite"), appSymbol: model.multiSelectionFavoritesAll ? "star" : "star.slash")
            }
            .buttonStyle(CapsuleActionButtonStyle())
            .disabled(model.multiSelection.isEmpty)

            Button(role: .destructive) {
                model.deleteMultiSelection()
            } label: {
                Label(model.isConfirmingMultiDelete ? L("确认删除 \(model.multiSelection.count) 条", "Delete \(model.multiSelection.count)") : L("删除", "Delete"), appSymbol: "trash")
                    .foregroundStyle(PanelDesign.danger)
            }
            .buttonStyle(CapsuleActionButtonStyle())
            .disabled(model.multiSelection.isEmpty)

            Button(L("完成", "Done")) {
                model.exitMultiSelect()
            }
            .buttonStyle(CapsuleActionButtonStyle(isProminent: true))
            .help(L("退出多选（Esc）", "Exit multi-select (Esc)"))
        }
    } }

    @ViewBuilder
    private dynamic var standardHeaderContent: ViewPart<some View> { ViewPart {
        PanelToolbarIconButton(systemName: "arrow.left.to.line", helpText: L("回到最新记录", "Back to Latest")) {
            model.returnToLatest()
        }

        PanelSearchField(
            placeholder: L("搜索内容或来源应用", "Search content or source app"),
            text: $model.searchText,
            focusRequestID: model.searchFocusRequestID,
            onSubmit: {
                let strip = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.shift)
                model.pasteSelectedRecord(stripFormatting: strip)
            },
            onFocusChange: { model.isSearchFocused = $0 }
        )

        HStack(spacing: PanelDesign.spacingS) {
            ForEach(model.visibleFilters) { filter in
                PanelFilterButton(
                    title: filter.title,
                    tint: filter.tint,
                    isSelected: model.selectedFilter == filter
                ) {
                    model.selectedFilter = filter
                }
            }
        }

        Spacer(minLength: 8)

        if let collecting = appState.collectingGroupID.flatMap(appState.group(id:)) {
            GroupCollectingChip(group: collecting) {
                appState.stopCollecting()
                model.showFeedback(.groupCollectingStopped(collecting.name))
            }
        }

        PanelStatusChip(
            text: model.itemCountText,
            systemImage: "clock.arrow.circlepath"
        )

        if model.selectedFilter == .image {
            Button {
                onOpenCollage()
            } label: {
                Label(L("拼图", "Collage"), appSymbol: "rectangle.grid.2x2")
            }
            .buttonStyle(CapsuleActionButtonStyle(isProminent: true))
            .help(L("打开拼图窗口", "Open Collage Window"))
        }

        // 左组作用于当前卡片，右组作用于整个面板。
        HStack(spacing: 4) {
            PanelToolbarIconButton(systemName: "checklist", helpText: L("将当前记录转为待办", "Convert to Todo")) {
                model.openInspector(.todo)
            }
            .disabled(model.selectedRecord == nil)

            PanelToolbarIconButton(
                systemName: model.selectedRecord?.isFavorite == true ? "star.fill" : "star",
                helpText: model.selectedRecord?.isFavorite == true
                    ? L("取消收藏（\(appState.settings.favoriteHotKey.displayString)）", "Unfavorite (\(appState.settings.favoriteHotKey.displayString))")
                    : L("收藏（\(appState.settings.favoriteHotKey.displayString)）", "Favorite (\(appState.settings.favoriteHotKey.displayString))"),
                foreground: model.selectedRecord?.isFavorite == true ? PanelDesign.warning : nil
            ) {
                if let selectedRecord = model.selectedRecord { model.toggleFavorite(selectedRecord) }
            }
            .disabled(model.selectedRecord == nil)

            PanelToolbarIconButton(
                systemName: "pin.fill",
                helpText: L("贴图到屏幕（\(appState.settings.pinHotKey.displayString)）", "Pin to Screen (\(appState.settings.pinHotKey.displayString))")
            ) {
                model.pinSelectedRecord()
            }
            .disabled(model.selectedRecord == nil)

            PanelToolbarIconButton(systemName: "qrcode", helpText: L("将当前记录转为二维码", "Convert to QR Code")) {
                model.openInspector(.qrCode)
            }
            .disabled(model.selectedQRCodeDefaultContent == nil)

            PanelToolbarIconButton(systemName: "folder", helpText: L("收藏到收藏夹（⌘G 新建收藏夹）", "Add to Collection (⌘G New Collection)")) {
                if let record = model.selectedRecord {
                    HistoryMenuPopup.show(model.addToGroupEntries(for: [record.id]))
                }
            }
            .disabled(model.selectedRecord == nil)

            Menu {
                if let selectedItem = model.selectedItem {
                    HistoryMenuContent(entries: model.menuEntries(for: selectedItem))
                }
            } label: {
                AppIcon(
                    systemName: "ellipsis",
                    size: .custom(pointSize: 13, containerSize: PanelDesign.toolbarIconSize - 4, corner: PanelDesign.radius),
                    style: .plain,
                    foregroundColor: PanelDesign.textMuted
                )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L("更多操作", "More Actions"))
            .accessibilityLabel(L("更多操作", "More Actions"))
        }

        Rectangle()
            .fill(PanelDesign.divider)
            .frame(width: 1, height: 18)
            .accessibilityHidden(true)

        HStack(spacing: 4) {
            PanelToolbarIconButton(systemName: "checkmark.circle", helpText: L("多选（⌘ 或 ⇧ 点击卡片也可以）", "Multi-select (or ⌘/⇧-click cards)")) {
                model.enterMultiSelect()
            }
            .disabled(!model.canMultiSelect || model.displayedItems.allSatisfy { $0.record == nil })

            if model.selectedFilter.showsHistoryRecords {
                PanelToolbarIconButton(systemName: "trash", helpText: L("删除当前分类的记录", "Delete Items in Current Filter"), action: model.requestDeleteConfirmation)
            }

            PanelToolbarIconButton(systemName: "gearshape", helpText: L("打开设置", "Open Settings"), action: onOpenSettings)

            PanelToolbarIconButton(systemName: "xmark", helpText: L("关闭复制面板", "Close History Panel"), action: onClose)
        }
    } }

    private func historyRail(height: CGFloat) -> some View {
        let empty = model.selectedFilter.emptyState(isSearching: !model.searchText.isEmpty)
        return HistoryRailView(
            items: model.displayedItems,
            selectedItemID: model.selectedItemID,
            groupColors: model.displayedGroupColors,
            isMultiSelecting: model.isMultiSelecting,
            multiSelectedRecordIDs: model.isMultiSelecting ? Set(model.multiSelection) : [],
            openFolderID: model.openFolderID,
            folderAnchorID: model.folderAnchorID,
            lifted: dragState.lifted,
            resultsRevision: model.resultsRevision,
            themeRevision: theme.revision,
            backdrop: backdropDisplay.snapshot,
            usesCustomBackdrop: usesCustomBackdrop,
            reduceTransparency: reduceTransparency,
            height: height,
            emptySymbol: empty.symbol,
            emptyTitle: empty.title,
            emptyDetail: empty.detail,
            folderArrowEdge: folderArrowEdge,
            onActivate: { item in
                guard !item.isLocked else { return }
                let strip = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.shift)
                model.selectedItemID = item.id
                model.activate(item, stripFormatting: strip)
            },
            onClick: { item, modifiers in
                model.handleClick(item, modifiers: modifiers)
            },
            // 多选模式下右键只有「发送到设备」，免得和批量操作混在一起。
            menuEntries: { item in
                guard model.isMultiSelecting else { return model.menuEntries(for: item) }
                return model.isChecked(item) ? model.deviceMenuEntriesFromMultiSelection() : []
            },
            folderPopover: {
                if let summary = model.openFolderSummary {
                    AnyView(FolderGridPopover(
                        grid: model.folderGrid, appState: appState, summary: summary, drag: dragHandlers(closesFolder: true)
                    ))
                } else {
                    AnyView(EmptyView())
                }
            },
            onCloseFolder: { model.closeFolder() },
            onLoadMore: { Task { await appState.loadMoreHistoryPage() } },
            dragRecords: { model.dragRecords(for: $0) },
            drag: dragHandlers(closesFolder: false)
        )
        .equatable()
    }

    /// - Parameter closesFolder: 从收藏夹的网格气泡里拖出来的，松手后气泡一起收起。
    private func dragHandlers(closesFolder: Bool) -> RecordDragHandlers {
        RecordDragHandlers(
            began: { item, lift in dragState.begin(item, lift, isFromPopover: closesFolder) },
            ended: { _, sessionID, point, operation, reason in
                guard let landing = dragState.end(sessionID, at: point, operation: operation, reason: reason) else { return }
                if closesFolder { model.closeFolder() }
                model.finishDrag(landing, at: point, source: "cards-drop")
            },
            failed: { model.dragFailed() }
        )
    }

    /// 转换浮层、删除确认、收藏夹网格打开，或者正在拖卡片时不自动收起面板：
    /// 网格气泡是单独的窗口，它拿到焦点时面板会失去焦点。
    private func updateAutoHideSuspension() {
        onAutoHideSuspensionChange(
            model.inspectorMode != nil || model.deleteConfirmation != nil || model.openFolderID != nil || dragState.isDragging
        )
    }

    private func scheduleIdleMemoryReclaim() {
        idleReclaimTask?.cancel()
        idleReclaimTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, !isPanelVisible else { return }
            isRailSuspended = true
            model.releaseMemoryWhileHidden()
            appState.requestIdleMemoryReclaim()
        }
    }

    @ViewBuilder
    private var inspector: some View {
        if model.inspectorMode?.isGroupEditor == true {
            GroupEditorPanel(model: model)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(PanelDesign.inspectorFill)
        } else {
            HistoryInspectorPanel(model: model)
        }
    }

    private func feedbackBanner(_ feedback: HistoryFeedback) -> some View {
        PanelFeedbackBanner(
            message: feedback.message,
            systemImage: feedback.systemImage,
            tint: feedback.tint,
            actionTitle: model.feedbackActionTitle(for: feedback),
            action: model.feedbackAction(for: feedback),
            dismiss: { model.feedback = nil }
        )
    }

    private func clipboardFeedbackBanner(_ feedback: ClipboardIngestionFeedback) -> some View {
        PanelFeedbackBanner(
            message: feedback.message,
            systemImage: "exclamationmark.triangle.fill",
            tint: PanelDesign.warning,
            dismiss: { appState.dismissClipboardFeedback(id: feedback.id) }
        )
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        model.handlePanelKey(event, isEscapeBlocked: dragState.isDragging)
    }

    private var folderArrowEdge: Edge {
        appState.settings.historyPanelPlacement.edge == .top ? .bottom : .top
    }
}

private struct HistoryRailView: View, Equatable {
    let items: [HistoryPanelItem]
    let selectedItemID: HistoryPanelItemID?
    let groupColors: [UUID: [Int]]
    let isMultiSelecting: Bool
    let multiSelectedRecordIDs: Set<UUID>
    let openFolderID: UUID?
    let folderAnchorID: HistoryPanelItemID?
    let lifted: RecordDragState.Lifted?
    let resultsRevision: Int
    let themeRevision: UInt
    let backdrop: PanelBackdropSnapshot
    let usesCustomBackdrop: Bool
    let reduceTransparency: Bool
    let height: CGFloat
    let emptySymbol: String
    let emptyTitle: String
    let emptyDetail: String
    let folderArrowEdge: Edge
    let onActivate: (HistoryPanelItem) -> Void
    let onClick: (HistoryPanelItem, NSEvent.ModifierFlags) -> Void
    let menuEntries: (HistoryPanelItem) -> [HistoryMenuEntry]
    let folderPopover: () -> AnyView
    let onCloseFolder: () -> Void
    let onLoadMore: () -> Void
    let dragRecords: (HistoryPanelItem) -> [ClipboardRecord]
    let drag: RecordDragHandlers

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 鼠标点中的卡片。用引用盒子而不是普通状态，记录它不会触发重绘。
    @State private var pointerSelection = ClotheslinePointerSelection()

    nonisolated static func == (lhs: HistoryRailView, rhs: HistoryRailView) -> Bool {
        lhs.selectedItemID == rhs.selectedItemID
            && lhs.groupColors == rhs.groupColors
            && lhs.isMultiSelecting == rhs.isMultiSelecting
            && lhs.multiSelectedRecordIDs == rhs.multiSelectedRecordIDs
            && lhs.openFolderID == rhs.openFolderID
            && lhs.folderAnchorID == rhs.folderAnchorID
            && lhs.lifted == rhs.lifted
            && lhs.resultsRevision == rhs.resultsRevision
            && lhs.themeRevision == rhs.themeRevision
            && lhs.backdrop == rhs.backdrop
            && lhs.usesCustomBackdrop == rhs.usesCustomBackdrop
            && lhs.reduceTransparency == rhs.reduceTransparency
            && lhs.height == rhs.height
            && lhs.emptySymbol == rhs.emptySymbol
            && lhs.emptyTitle == rhs.emptyTitle
            && lhs.emptyDetail == rhs.emptyDetail
            && lhs.folderArrowEdge == rhs.folderArrowEdge
            && lhs.items == rhs.items
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                if items.isEmpty {
                    PanelEmptyState(
                        systemName: emptySymbol,
                        title: emptyTitle,
                        detail: emptyDetail,
                        minHeight: HistoryPanelLayout.emptyCardHeight(bodyHeight: height)
                    )
                    .frame(width: 360)
                    .padding(.horizontal, 20)
                    .padding(.vertical, HistoryPanelLayout.railVerticalPadding)
                } else {
                    let lastID = items.last?.id
                    LazyHStack(spacing: PanelDesign.spacingM) {
                        ForEach(items) { item in
                            let isAnchor = openFolderID != nil && folderAnchorID == item.id
                            let checkState: Bool? = isMultiSelecting
                                ? item.record.map { multiSelectedRecordIDs.contains($0.id) }
                                : nil
                            HistoryCard(
                                item: item,
                                isSelected: selectedItemID == item.id,
                                groupColors: item.record.flatMap { groupColors[$0.id] } ?? [],
                                checkState: checkState,
                                isFolderOpen: openFolderID != nil && item.groupSummary?.id == openFolderID,
                                themeRevision: themeRevision,
                                backdrop: backdrop,
                                reduceTransparency: reduceTransparency
                            )
                            .equatable()
                            .frame(
                                width: HistoryPanelLayout.cardWidth,
                                height: HistoryPanelLayout.cardHeight
                            )
                            .background {
                                if isAnchor {
                                    Color.clear
                                        .popover(
                                            isPresented: Binding(
                                                get: { isAnchor },
                                                set: { presented in if !presented { onCloseFolder() } }
                                            ),
                                            arrowEdge: folderArrowEdge
                                        ) {
                                            folderPopover()
                                        }
                                }
                            }
                            .contentShape(Rectangle())
                            .recordDragSource(
                                item, corner: PanelTheme.current.recipe.metrics.cardCorner, isLifted: lifted?.contains(item) == true,
                                selectsOnRelease: checkState != nil, records: { dragRecords(item) }, handlers: drag,
                                // ⌘ / ⇧ 点击进入多选。
                                onClick: { modifiers in
                                    pointerSelection.itemID = item.id
                                    onClick(item, modifiers)
                                },
                                onDoubleClick: { _ in onActivate(item) }
                            )
                            .accessibilityAction { onActivate(item) }
                            .id(item.id)
                            .contextMenu {
                                HistoryMenu { menuEntries(item) }
                            }
                            .onAppear {
                                if item.id == lastID {
                                    onLoadMore()
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, HistoryPanelLayout.railVerticalPadding)
                }
            }
            .background(Color.clear)
            .onChange(of: resultsRevision) {
                // 新结果从头开始看；首项没变时选中不会变化，也要回到起点。
                guard let first = items.first?.id else { return }
                withAnimation(reduceMotion ? nil : PanelDesign.panelAnimation) {
                    proxy.scrollTo(first, anchor: .center)
                }
            }
            .onChange(of: selectedItemID) {
                let isPointer = pointerSelection.itemID == selectedItemID
                pointerSelection.itemID = nil
                pointerSelection.reveal?.cancel()
                guard let selectedItemID else { return }
                // 鼠标点中的卡片本来就在眼前，滚走了就没法接着拖，双击的第二下也会落空。
                // 只有露出一半的，等点完了再挪进来。
                guard !isPointer else {
                    pointerSelection.reveal = Task {
                        try? await Task.sleep(for: .seconds(NSEvent.doubleClickInterval))
                        guard !Task.isCancelled, NSEvent.pressedMouseButtons == 0 else { return }
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { proxy.scrollTo(selectedItemID) }
                    }
                    return
                }
                // Keyboard nav fires this often — keep scroll cheap (no spring animation).
                if reduceMotion {
                    proxy.scrollTo(selectedItemID, anchor: .center)
                } else {
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo(selectedItemID, anchor: .center)
                    }
                }
            }
        }
    }
}




/// 应用定位和图标读取可能触发系统服务，统一在后台串行处理。

private struct HistoryCard: View, Equatable {
    var item: HistoryPanelItem
    var isSelected: Bool
    var groupColors: [Int] = []
    /// 多选模式下的勾选状态，不在多选模式时为空。
    var checkState: Bool?
    /// 收藏夹卡片的网格是否打开。
    var isFolderOpen = false
    var themeRevision: UInt
    var backdrop: PanelBackdropSnapshot
    var reduceTransparency: Bool

    @State private var isHovering = false

    nonisolated static func == (lhs: HistoryCard, rhs: HistoryCard) -> Bool {
        lhs.isSelected == rhs.isSelected
            && lhs.groupColors == rhs.groupColors
            && lhs.checkState == rhs.checkState
            && lhs.isFolderOpen == rhs.isFolderOpen
            && lhs.themeRevision == rhs.themeRevision
            && lhs.backdrop == rhs.backdrop
            && lhs.reduceTransparency == rhs.reduceTransparency
            && lhs.item == rhs.item
    }

    /// When the clipboard text is a color value, tint the card with that color.
    private var colorInfo: HistoryRecordColorInfo? {
        item.colorInfo
    }

    private var isColorCard: Bool { colorInfo != nil }
    private var isHighlighted: Bool { isSelected || checkState == true }

    var body: some View {
        let _ = themeRevision
        let resolvedColorInfo = colorInfo
        HStack(spacing: 0) {
            PanelAccentRail(
                tint: resolvedColorInfo != nil
                    ? (resolvedColorInfo?.ink.opacity(0.75) ?? PanelDesign.textPrimary)
                    : item.panelTint.opacity(isHovering ? 1 : 0.64),
                isSelected: isHighlighted
            )

            HistoryItemCardContent(item: item, colorInfo: resolvedColorInfo)
                .environment(\.historyGroupExpanded, isFolderOpen)
        }
        .overlay(alignment: .top) {
            GroupMembershipStripe(colorIndexes: groupColors)
                .padding(.horizontal, 12)
                .padding(.top, 3)
        }
        .overlay(alignment: .topTrailing) {
            if let checkState {
                MultiSelectCheckmark(isChecked: checkState)
                    .padding(8)
            }
        }
        .background(cardBackground(colorInfo: resolvedColorInfo))
        .clipShape(PanelChromeShape(role: .card))
        .overlay(
            PanelChromeBorder(
                role: .card,
                color: borderColor(colorInfo: resolvedColorInfo),
                calibrationColor: isHighlighted ? PanelDesign.accentSecondary : borderColor(colorInfo: resolvedColorInfo),
                lineWidth: isHighlighted ? PanelDesign.selectionBorderWidth : 1
            )
        )
        .shadow(
            color: PanelTheme.usesNativeLiquidGlass && !reduceTransparency
                ? PanelDesign.cardShadow(isSelected: isHighlighted)
                    .opacity(0.20 + 0.80 * NativeLiquidGlassPolicy.normalizedOpacity(PanelTheme.surfaceOpacity))
                : PanelDesign.cardShadow(isSelected: isHighlighted),
            radius: PanelDesign.usesHardShadow ? 0 : (isHighlighted ? 10 : 6),
            x: PanelDesign.usesHardShadow ? 3 : 0,
            y: 3
        )
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(item.accessibilityLabel)
        .accessibilityHint(item.accessibilityHint)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func cardBackground(colorInfo: HistoryRecordColorInfo?) -> some View {
        if let colorInfo {
            colorInfo.fill
        } else if backdrop.isActive && !reduceTransparency {
            ViewportBackdropColor.solid(PanelDesign.cardFill)
                .opacity(
                    PanelBackdropPolicy.cardBarCardScrimOpacity(
                        intensity: backdrop.imageIntensity,
                        isDark: PanelDesign.isDark,
                        reduceTransparency: reduceTransparency
                    )
                )
        } else {
            PanelSurfaceFill(
                role: .card,
                color: PanelDesign.cardFill,
                glassLayer: .content
            )
        }
    }

    private func borderColor(colorInfo: HistoryRecordColorInfo?) -> Color {
        if isHighlighted {
            return PanelDesign.accent
        }
        if let summary = item.groupSummary {
            return ClipboardGroupColors.color(summary.group.colorIndex).opacity(isHovering ? 0.8 : 0.5)
        }
        if let colorInfo {
            return isHovering ? colorInfo.ink.opacity(0.55) : colorInfo.ink.opacity(0.28)
        }
        return isHovering ? PanelDesign.accent.opacity(0.40) : PanelDesign.hairline
    }
}
