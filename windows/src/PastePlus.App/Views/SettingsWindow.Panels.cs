using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using PastePlus.Core.Settings;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

/// <summary>
/// 设置 › 面板（对齐 macOS <c>SettingsPanelView+Panels.swift</c>）：历史面板、标签栏与待办面板的形态、停靠位置和打开方式。
/// </summary>
public sealed partial class SettingsWindow
{
    private void BuildPanels(StackPanel page)
    {
        var current = _settings.Current;

        var placement = Row(L("停靠位置", "Screen Edge"), null,
            Segmented([L("底部", "Bottom"), L("顶部", "Top")], (int)current.HistoryPanelPlacement,
                index => _settings.Update(s => s with { HistoryPanelPlacement = (HistoryPanelPlacement)index })));
        var softness = BuildClotheslineRailSoftnessRow(
            current.ClotheslineRailSoftness,
            current.ThemeStyle,
            next => _settings.Update(s => s with { ClotheslineRailSoftness = next }));
        StackPanel historyGroup = null!;
        void SyncHistoryRows(HistoryPanelStyle style)
        {
            SetGroupRowVisibility(historyGroup, placement, style != HistoryPanelStyle.Cursor);
            SetGroupRowVisibility(historyGroup, softness, style == HistoryPanelStyle.Clothesline);
        }
        historyGroup = Group(L("历史面板", "History Panel"), null,
            Row(L("面板形态", "Panel Style"), null,
                Segmented([L("卡片栏", "Card Bar"), L("晾衣架", "Clothesline"), L("跟随光标", "At Cursor")], (int)current.HistoryPanelStyle, index =>
                {
                    var nextStyle = (HistoryPanelStyle)index;
                    _settings.Update(s => s with { HistoryPanelStyle = nextStyle });
                    SyncHistoryRows(nextStyle);
                }),
                help: L("晾衣架：透明背景，卡片夹在横杆上，可拖到其他应用粘贴。跟随光标：在鼠标旁弹出紧凑面板，支持搜索、Tab 切换分类与方向键选择。", "Clothesline: transparent bar where cards clip onto a rail and can be dragged into other apps. At Cursor: compact panel near the pointer with search, Tab switching, and arrow navigation.")),
            placement,
            softness);
        SyncHistoryRows(current.HistoryPanelStyle);
        RegisterSearchTarget("history_panel_style", historyGroup);
        page.Children.Add(historyGroup);

        // 「待办」标签的显隐决定待办能否在历史面板里打开，标签栏一变就重建待办这一组。
        var todoHost = new StackPanel();
        void RenderTodoGroup()
        {
            todoHost.Children.Clear();
            todoHost.Children.Add(BuildTodoPanelGroup());
        }
        page.Children.Add(BuildHistoryTabsGroup(RenderTodoGroup));
        RenderTodoGroup();
        page.Children.Add(todoHost);

        var behaviorGroup = Group(L("通用行为", "Behavior"), null,
            Row(L("点击外部自动隐藏", "Auto-Hide on Click Outside"),
                L("对历史面板与待办面板生效，固定后不受影响", "Applies to History and Todos; pinned panels stay open"),
                Toggle(current.AutoHidePanels, on => _settings.Update(s => s with { AutoHidePanels = on }))));
        RegisterSearchTarget("auto_hide_panels", behaviorGroup);
        page.Children.Add(behaviorGroup);
    }

    private StackPanel BuildTodoPanelGroup()
    {
        var current = _settings.Current;
        var canOpenInHistory = current.HistoryTabs.ContainsTodos;
        var opensInHistory = canOpenInHistory && current.OpenTodoInHistoryPanel;

        var placement = Row(L("停靠位置", "Screen Edge"), null,
            Segmented([L("左侧", "Left"), L("右侧", "Right")], current.TodoPanelOnLeft ? 0 : 1,
                index => _settings.Update(s => s with { TodoPanelOnLeft = index == 0 })));
        StackPanel group = null!;
        var mode = Segmented([L("独立窗口", "Window"), L("历史标签", "History Tab")], opensInHistory ? 1 : 0, index =>
        {
            _settings.Update(s => s with { OpenTodoInHistoryPanel = index == 1 });
            SetGroupRowVisibility(group, placement, index == 0);
        });
        mode.IsHitTestVisible = canOpenInHistory;
        mode.Opacity = canOpenInHistory ? 1 : 0.56;
        AutomationProperties.SetName(mode, L("待办打开方式", "Open Todos In"));

        group = Group(L("待办面板", "Todo Panel"), null,
            Row(L("待办打开方式", "Open Todos In"),
                canOpenInHistory ? null : L("「待办」标签已隐藏，固定打开独立窗口", "Todos tab is hidden; opens the standalone window"),
                mode),
            placement);
        SetGroupRowVisibility(group, placement, !opensInHistory);
        RegisterSearchTarget("open_todo_in_history", group);
        return group;
    }
}
