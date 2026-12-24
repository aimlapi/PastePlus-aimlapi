import PastePlusCore
import SwiftUI

/// 「面板」页：历史面板、标签栏与待办面板的形态、停靠位置和打开方式。
extension SettingsPanelView {
    dynamic var panelsSettings: ViewPart<some View> { ViewPart {
        VStack(alignment: .leading, spacing: 20) {
            SettingsGroup(title: L("历史面板", "History Panel")) {
                SettingsRow(
                    title: L("面板形态", "Panel Style"),
                    help: historyPanelStyleHelp,
                    isHighlighted: highlightedTargetID == "history_panel_style"
                ) {
                    SettingsSegmentedPicker(
                        selection: historyPanelStyleBinding,
                        options: HistoryPanelStyle.allCases.map {
                            .init(value: $0, title: historyPanelStyleTitle($0))
                        }
                    )
                }
                .id("history_panel_style")

                if appState.settings.historyPanelStyle != .cursor {
                    SettingsDivider()

                    SettingsRow(title: L("停靠位置", "Screen Edge")) {
                        SettingsSegmentedPicker(
                            selection: historyPanelPlacementBinding,
                            options: [
                                .init(value: .bottom, title: L("底部", "Bottom"), systemImage: "rectangle.bottomthird.inset.filled"),
                                .init(value: .top, title: L("顶部", "Top"), systemImage: "rectangle.topthird.inset.filled")
                            ]
                        )
                    }
                }

                if appState.settings.historyPanelStyle == .clothesline {
                    SettingsDivider()

                    SettingsRow(
                        title: L("晾衣杆软硬度", "Rail Softness"),
                        help: L(
                            "数值越高横杆越自然垂弯、卡片顺弧微倾，不改变横杆原有材质。",
                            "Adds natural catenary sag and card tilt without changing the rail material."
                        )
                    ) {
                        SettingsSliderControl(
                            value: clotheslineSoftnessBinding,
                            range: 0...1,
                            valueText: "\(Int((appState.settings.effectiveClotheslineRailSoftness * 100).rounded()))%",
                            accessibilityLabel: L("晾衣杆软硬度", "Rail Softness"),
                            accessibilityValue: clotheslineSoftnessDetail,
                            canReset: appState.settings.clotheslineRailSoftness != nil,
                            resetHelp: L("恢复形态默认", "Reset to style default")
                        ) {
                            appState.updateSettings { $0.clotheslineRailSoftness = nil }
                        }
                    }
                }
            }

            HistoryTabsSettingsView(
                appState: appState,
                isExpanded: $isHistoryTabsExpanded,
                hasNewBadge: isFeatureNew(FeatureBadgeCatalog.historyTabs)
            )
            .id("history_tabs")

            todoPanelGroup

            SettingsGroup(title: L("通用行为", "Behavior")) {
                SettingsRow(
                    title: L("点击外部自动隐藏", "Auto-Hide on Click Outside"),
                    detail: L("对历史面板与待办面板生效，固定后不受影响", "Applies to History and Todos; pinned panels stay open"),
                    isHighlighted: highlightedTargetID == "auto_hide_panels"
                ) {
                    SettingsToggle(isOn: autoHideBinding)
                }
                .id("auto_hide_panels")
            }
        }
    } }

    private var todoPanelGroup: some View {
        let settings = appState.settings
        let canOpenInHistory = settings.historyTabs.containsTodos
        let opensInHistory = settings.openTodoInHistoryPanel && canOpenInHistory

        return SettingsGroup(title: L("待办面板", "Todo Panel")) {
            SettingsRow(
                title: L("待办打开方式", "Open Todos In"),
                detail: canOpenInHistory
                    ? nil
                    : L("「待办」标签已隐藏，固定打开独立窗口", "Todos tab is hidden; opens the standalone window"),
                isHighlighted: highlightedTargetID == "open_todo_in_history"
            ) {
                SettingsSegmentedPicker(
                    selection: Binding(
                        get: { opensInHistory },
                        set: { openInHistory in
                            appState.updateSettings { $0.openTodoInHistoryPanel = openInHistory }
                        }
                    ),
                    options: [
                        .init(value: false, title: L("独立窗口", "Window")),
                        .init(value: true, title: L("历史标签", "History Tab"))
                    ]
                )
                .disabled(!canOpenInHistory)
                .opacity(canOpenInHistory ? 1 : 0.56)
            }
            .id("open_todo_in_history")

            if !opensInHistory {
                SettingsDivider()

                SettingsRow(title: L("停靠位置", "Screen Edge")) {
                    SettingsSegmentedPicker(
                        selection: todoPanelPlacementBinding,
                        options: [
                            .init(value: .left, title: L("左侧", "Left"), systemImage: "rectangle.leftthird.inset.filled"),
                            .init(value: .right, title: L("右侧", "Right"), systemImage: "rectangle.rightthird.inset.filled")
                        ]
                    )
                }
            }
        }
    }

    // MARK: - Bindings

    private var historyPanelStyleBinding: Binding<HistoryPanelStyle> {
        Binding {
            appState.settings.historyPanelStyle
        } set: { value in
            appState.updateSettings { $0.historyPanelStyle = value }
        }
    }

    private var historyPanelPlacementBinding: Binding<HistoryPanelPlacement> {
        Binding {
            appState.settings.historyPanelPlacement
        } set: { value in
            appState.updateSettings { $0.historyPanelPlacement = value }
        }
    }

    private var todoPanelPlacementBinding: Binding<TodoPanelPlacement> {
        Binding {
            appState.settings.todoPanelPlacement
        } set: { value in
            appState.updateSettings { $0.todoPanelPlacement = value }
        }
    }

    private func historyPanelStyleTitle(_ style: HistoryPanelStyle) -> String {
        switch style {
        case .cards: L("标准卡片栏", "Cards")
        case .clothesline: L("晾衣架", "Clothesline")
        case .cursor: L("跟随光标", "Cursor")
        }
    }

    private var historyPanelStyleHelp: String {
        L(
            "标准卡片栏：贴边横向卡片列表。\n晾衣架：透明底，卡片挂在横杆上，支持拖拽粘贴。\n跟随光标：指针旁弹出，输入搜索，Tab 切分类，回车粘贴。",
            "Cards: Edge-docked horizontal card strip.\nClothesline: Transparent bar with hanging draggable cards.\nCursor: Compact menu by pointer; type to search, Tab for tabs, Return to paste."
        )
    }

    private var autoHideBinding: Binding<Bool> {
        Binding {
            appState.settings.autoHidePanels
        } set: { value in
            appState.updateSettings { $0.autoHidePanels = value }
        }
    }

    private var clotheslineSoftnessBinding: Binding<Double> {
        Binding(
            get: { appState.settings.effectiveClotheslineRailSoftness },
            set: { value in
                let stepped = (ClotheslineRailSoftness.clamped(value) * 20).rounded() / 20
                guard abs(stepped - appState.settings.effectiveClotheslineRailSoftness) >= 0.001 else { return }
                appState.updateSettings { $0.clotheslineRailSoftness = stepped }
            }
        )
    }

    private var clotheslineSoftnessDetail: String {
        let value = appState.settings.effectiveClotheslineRailSoftness
        let pct = "\(Int((value * 100).rounded()))%"
        return appState.settings.clotheslineRailSoftness == nil
            ? L("形态默认（\(pct)）", "Style Default (\(pct))")
            : pct
    }
}
