import AppKit
import PastePlusCore
import SwiftUI
import UniformTypeIdentifiers

struct HistoryTabsSettingsView: View {
    @ObservedObject var appState: AppState
    @Binding var isExpanded: Bool
    var hasNewBadge: Bool = false
    var isOpenTodoHighlighted: Bool = false
    var openTodoRowID: String = "open_todo_in_history"
    @ObservedObject private var theme = PanelThemeController.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var draggedTab: HistoryFilter?
    @State private var showTodosAutoDisabledNotice = false
    @State private var autoDisabledNoticeTask: Task<Void, Never>?

    var body: some View {
        let _ = theme.revision
        let tabs = historyTabs
        let visible = tabs.visibleTabs

        SettingsGroup(
            title: L("历史面板标签栏", "History Panel Tabs"),
            help: L(
                "自定义标准卡片栏、晾衣架和跟随光标面板的标签显示与顺序。",
                "Customize tab visibility and order for Card Bar, Clothesline, and Cursor panels."
            )
        ) {
            SettingsRow(
                title: L("自定义标签显示与顺序", "Customize Tabs & Order"),
                detail: L(
                    "已显示 \(visible.count)/\(HistoryFilter.allCases.count) 项",
                    "\(visible.count)/\(HistoryFilter.allCases.count) shown"
                ),
                isNew: hasNewBadge
            ) {
                Button {
                    withAnimation(reduceMotion ? nil : PanelDesign.quickAnimation) {
                        isExpanded.toggle()
                    }
                } label: {
                    Text(isExpanded ? L("收起", "Collapse") : L("展开自定义", "Customize"))
                }
                .buttonStyle(CapsuleActionButtonStyle())
            }

            if isExpanded {
                SettingsDivider()

                livePreviewBar(visible: visible)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)

                SettingsDivider()

                VStack(spacing: 0) {
                    ForEach(Array(tabs.order.enumerated()), id: \.element) { index, tab in
                        if index > 0 {
                            SettingsDivider()
                        }
                        tabRow(tab, orderIndex: index, totalCount: tabs.order.count, tabs: tabs, visible: visible)
                    }
                }

                if showTodosAutoDisabledNotice {
                    SettingsDivider()
                    HStack(alignment: .center, spacing: 6) {
                        Image(appSymbol: "info.circle.fill", pointSize: 11)
                            .foregroundStyle(PanelDesign.warning)
                        Text(
                            L(
                                "已因隐藏「待办」标签自动关闭「在历史面板中打开待办」",
                                "Automatically turned off \"Open Todos in History Panel\" because Todos was hidden."
                            )
                        )
                        .font(PanelDesign.captionFont)
                        .foregroundStyle(PanelDesign.warning)
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(PanelDesign.warning.opacity(0.10))
                    .clipShape(PanelChromeShape(role: .control, corner: 8))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .transition(.opacity)
                }

                SettingsDivider()

                HStack {
                    Spacer(minLength: 8)

                    Button(L("恢复默认", "Reset")) {
                        resetTabs()
                    }
                    .buttonStyle(CapsuleActionButtonStyle())
                    .disabled(tabs == .default)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
            }

            SettingsDivider()

            SettingsRow(
                title: L("在历史面板中打开待办", "Open Todos in History Panel"),
                detail: openTodoInHistoryDetail(containsTodos: tabs.containsTodos),
                isEnabled: tabs.containsTodos,
                isHighlighted: isOpenTodoHighlighted
            ) {
                SettingsToggle(isOn: openTodoInHistoryBinding)
                    .disabled(!tabs.containsTodos)
            }
            .id(openTodoRowID)
        }
        .task(id: draggedTab) {
            guard draggedTab != nil else { return }
            // Wait until the drag tracking loop finishes, then clear if no drop occurred.
            while !Task.isCancelled, draggedTab != nil {
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled, draggedTab != nil else { return }
                if NSEvent.pressedMouseButtons == 0 {
                    draggedTab = nil
                    return
                }
            }
        }
        .onDisappear {
            autoDisabledNoticeTask?.cancel()
            autoDisabledNoticeTask = nil
            draggedTab = nil
        }
    }

    private var historyTabs: HistoryTabSettings {
        appState.settings.historyTabs.normalized()
    }

    private func livePreviewBar(visible: [HistoryFilter]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(
                L(
                    "实时预览 · 共 \(visible.count)/\(HistoryFilter.allCases.count) 项",
                    "Live preview · \(visible.count)/\(HistoryFilter.allCases.count) shown"
                )
            )
            .font(PanelDesign.utilityFont)
            .foregroundStyle(PanelDesign.textMuted)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(visible.enumerated()), id: \.element) { index, tab in
                        let isDefault = index == 0
                        HStack(spacing: 5) {
                            Circle()
                                .fill(tab.tint.opacity(isDefault ? 1 : 0.72))
                                .frame(width: 6, height: 6)
                            Text(tab.title)
                                .font(PanelDesign.captionFont.weight(isDefault ? .semibold : .medium))
                                .foregroundStyle(isDefault ? PanelDesign.textPrimary : PanelDesign.textSecondary)
                                .lineLimit(1)
                            Text("⌘\(index + 1)")
                                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                .foregroundStyle(isDefault ? PanelDesign.accent : PanelDesign.textMuted)
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 25)
                        .background(isDefault ? PanelDesign.selectedFill : PanelDesign.segmentedThumbFill)
                        .clipShape(PanelChromeShape(role: .capsule))
                        .overlay(
                            PanelChromeBorder(
                                role: .capsule,
                                color: isDefault ? PanelDesign.accent.opacity(0.54) : PanelDesign.borderSubtle,
                                calibrationColor: PanelDesign.accentSecondary
                            )
                        )
                    }
                }
                .animation(reduceMotion ? nil : PanelDesign.quickAnimation, value: visible)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            NativeLiquidGlass.recessedWellFill(
                for: PanelDesign.fieldFill,
                reduceTransparency: reduceTransparency
            )
        )
        .clipShape(PanelChromeShape(role: .card, corner: 10))
        .overlay(
            PanelChromeBorder(
                role: .card,
                color: PanelDesign.borderSubtle,
                calibrationColor: PanelDesign.accent,
                corner: 10
            )
        )
    }

    private func tabRow(
        _ tab: HistoryFilter,
        orderIndex: Int,
        totalCount: Int,
        tabs: HistoryTabSettings,
        visible: [HistoryFilter]
    ) -> some View {
        let isVisible = tabs.isVisible(tab)
        let visibleIndex = visible.firstIndex(of: tab)
        let isDragging = draggedTab == tab
        let isLastVisible = isVisible && !tabs.canHide(tab)

        return HStack(alignment: .center, spacing: 10) {
            Image(appSymbol: "line.3.horizontal", pointSize: 11)
                .foregroundStyle(PanelDesign.textMuted)
                .frame(width: 16, height: 24)
                .help(L("拖动调整顺序", "Drag to reorder"))
                .accessibilityHidden(true)

            AppIcon(systemName: tab.systemImage, size: .sm, style: .badge(tab.tint))

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .center, spacing: 6) {
                    Text(tab.title)
                        .font(PanelDesign.bodyFont.weight(.medium))
                        .foregroundStyle(PanelDesign.textPrimary)
                        .lineLimit(1)
                    statusTag(visibleIndex: visibleIndex)
                }
                Text(tab.subtitle)
                    .font(PanelDesign.captionFont)
                    .foregroundStyle(PanelDesign.textMuted)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            HStack(spacing: 2) {
                Button {
                    moveTab(tab, by: -1)
                } label: {
                    Image(appSymbol: "chevron.up", pointSize: 10)
                        .foregroundStyle(orderIndex > 0 ? PanelDesign.textSecondary : PanelDesign.textDim)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(orderIndex == 0)
                .help(L("上移", "Move Up"))
                .accessibilityLabel(L("上移「\(tab.title)」", "Move \(tab.title) up"))

                Button {
                    moveTab(tab, by: 1)
                } label: {
                    Image(appSymbol: "chevron.down", pointSize: 10)
                        .foregroundStyle(orderIndex < totalCount - 1 ? PanelDesign.textSecondary : PanelDesign.textDim)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(orderIndex >= totalCount - 1)
                .help(L("下移", "Move Down"))
                .accessibilityLabel(L("下移「\(tab.title)」", "Move \(tab.title) down"))
            }

            SettingsToggle(isOn: visibilityBinding(for: tab))
                .disabled(isLastVisible)
                .help(
                    isLastVisible
                        ? L("至少保留一个标签", "Keep at least one tab visible")
                        : (isVisible ? L("隐藏「\(tab.title)」标签", "Hide \(tab.title) tab") : L("显示「\(tab.title)」标签", "Show \(tab.title) tab"))
                )
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 46)
        .opacity(isVisible ? 1 : 0.56)
        .background {
            if isDragging {
                PanelDesign.selectedFill
            }
        }
        .overlay {
            if isDragging {
                PanelChromeBorder(
                    role: .control,
                    color: PanelDesign.accent.opacity(0.65),
                    calibrationColor: PanelDesign.accentSecondary,
                    corner: 6
                )
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
            }
        }
        .contentShape(Rectangle())
        .onDrag {
            draggedTab = tab
            return NSItemProvider(object: tab.rawValue as NSString)
        }
        .onDrop(
            of: [.plainText],
            delegate: HistoryTabDropDelegate(
                targetTab: tab,
                draggedTab: $draggedTab,
                reduceMotion: reduceMotion,
                onMove: { source, destination in
                    moveTab(source, toMatch: destination)
                }
            )
        )
    }

    private func statusTag(visibleIndex: Int?) -> some View {
        let isDefault = visibleIndex == 0
        let text: String
        if isDefault {
            text = L("⌘1 · 默认", "⌘1 · Default")
        } else if let visibleIndex {
            text = "⌘\(visibleIndex + 1)"
        } else {
            text = L("已隐藏", "Hidden")
        }
        return Text(text)
            .font(.system(size: 10, weight: .semibold, design: visibleIndex == nil ? .default : .monospaced))
            .foregroundStyle(
                isDefault
                    ? PanelDesign.accent
                    : (visibleIndex == nil ? PanelDesign.textMuted : PanelDesign.textSecondary)
            )
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(isDefault ? PanelDesign.selectedFill : PanelDesign.bgHighlight)
            .clipShape(PanelChromeShape(role: .capsule))
    }

    private func openTodoInHistoryDetail(containsTodos: Bool) -> String {
        guard containsTodos else {
            return L(
                "需先在上方开启「待办」标签；隐藏「待办」时此开关会自动关闭。",
                "Enable the Todos tab above first. Turning off Todos automatically disables this option."
            )
        }
        if appState.settings.todoHotKey.isAssigned {
            let key = appState.settings.todoHotKey.displayString
            return L(
                "使用待办全局快捷键（\(key)）时，改为打开历史面板并自动选中「待办」标签。",
                "Pressing the Todos global shortcut (\(key)) opens the History panel and selects the Todos tab."
            )
        }
        return L(
            "使用待办全局快捷键时，改为打开历史面板并自动选中「待办」标签。",
            "Pressing the Todos global shortcut opens the History panel and selects the Todos tab."
        )
    }

    private var openTodoInHistoryBinding: Binding<Bool> {
        Binding(
            get: { appState.settings.openTodoInHistoryPanel && historyTabs.containsTodos },
            set: { next in
                appState.updateSettings { settings in
                    settings.openTodoInHistoryPanel = next
                    settings.normalizeHistoryTabs()
                }
            }
        )
    }

    private func visibilityBinding(for tab: HistoryFilter) -> Binding<Bool> {
        Binding(
            get: { historyTabs.isVisible(tab) },
            set: { nextVisible in
                let wasOpenTodoInHistory = appState.settings.openTodoInHistoryPanel
                withAnimation(reduceMotion ? nil : PanelDesign.quickAnimation) {
                    appState.updateSettings { settings in
                        settings.historyTabs = settings.historyTabs.settingVisible(tab, nextVisible)
                        settings.normalizeHistoryTabs()
                    }
                    if tab == .todos {
                        if !nextVisible && wasOpenTodoInHistory {
                            triggerTodosAutoDisabledNotice()
                        } else if nextVisible {
                            clearTodosAutoDisabledNotice()
                        }
                    }
                }
            }
        )
    }

    private func moveTab(_ tab: HistoryFilter, by offset: Int) {
        withAnimation(reduceMotion ? nil : PanelDesign.quickAnimation) {
            appState.updateSettings { settings in
                settings.historyTabs = settings.historyTabs.moving(tab, by: offset)
                settings.normalizeHistoryTabs()
            }
        }
    }

    private func moveTab(_ source: HistoryFilter, toMatch destination: HistoryFilter) {
        guard let targetIndex = historyTabs.order.firstIndex(of: destination) else { return }
        appState.updateSettings { settings in
            settings.historyTabs = settings.historyTabs.moving(source, toOrderIndex: targetIndex)
            settings.normalizeHistoryTabs()
        }
    }

    private func resetTabs() {
        withAnimation(reduceMotion ? nil : PanelDesign.quickAnimation) {
            appState.updateSettings { settings in
                settings.historyTabs = .default
                settings.normalizeHistoryTabs()
            }
            clearTodosAutoDisabledNotice()
        }
    }

    private func triggerTodosAutoDisabledNotice() {
        showTodosAutoDisabledNotice = true
        autoDisabledNoticeTask?.cancel()
        autoDisabledNoticeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : PanelDesign.quickAnimation) {
                showTodosAutoDisabledNotice = false
            }
        }
    }

    private func clearTodosAutoDisabledNotice() {
        autoDisabledNoticeTask?.cancel()
        autoDisabledNoticeTask = nil
        showTodosAutoDisabledNotice = false
    }
}

@MainActor
private struct HistoryTabDropDelegate: DropDelegate {
    let targetTab: HistoryFilter
    @Binding var draggedTab: HistoryFilter?
    let reduceMotion: Bool
    let onMove: @MainActor (HistoryFilter, HistoryFilter) -> Void

    func dropEntered(info: DropInfo) {
        guard let dragged = draggedTab, dragged != targetTab else { return }
        withAnimation(reduceMotion ? nil : PanelDesign.quickAnimation) {
            onMove(dragged, targetTab)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggedTab = nil
        return true
    }
}
