using Microsoft.UI.Xaml.Controls;
using PastePlus.Core.Settings;

namespace PastePlus.App.Views;

public sealed partial class SettingsWindow
{
    /// <summary>沿用 mac 的规则编辑方式：动作、来源、序号和快捷键独立配置（合并到快捷键 › 高级设置）。</summary>
    private void BuildQuickActions(StackPanel page)
    {
        var footnote = L(
            "从完整历史按序号取记录，不受面板筛选影响。快捷键默认未设置；可使用 Ctrl+Alt+1–5。下载保存原始内容，重名时自动避让。",
            "Picks items by position from full history, independent of panel filters. Shortcuts are unset by default; Ctrl+Alt+1–5 is recommended. Download saves the original content without overwriting existing files.");

        if (_settings.Current.QuickActions.Count == 0)
        {
            var emptyQuickGroup = GroupWithHelp(
                L("快速操作", "Quick Actions"),
                footnote,
                null,
                Row(
                    L("快速操作规则", "Quick Action Rules"),
                    null,
                    ActionButton(L("添加规则", "Add Rule"), false, () =>
                    {
                        _expandedAdvancedSections.Add("hotkeys");
                        _settings.Update(settings => settings with { QuickActions = [.. settings.QuickActions, new QuickActionBinding()] });
                        ShowSection(_section);
                    })));
            RegisterSearchTarget("quick_actions", emptyQuickGroup);
            page.Children.Add(emptyQuickGroup);
            return;
        }

        var firstQuickGroup = true;
        foreach (var binding in _settings.Current.QuickActions)
        {
            var title = GroupTitle(binding.Title);
            void Change(Func<QuickActionBinding, QuickActionBinding> change)
            {
                _settings.Update(settings => settings with
                {
                    QuickActions = settings.QuickActions.Select(item => item.Id == binding.Id ? change(item) : item).ToArray(),
                });
                if (_settings.Current.QuickActions.FirstOrDefault(item => item.Id == binding.Id) is { } updated) title.Text = updated.Title;
            }
            var hotKey = new HotKeyBox(binding.HotKey);
            hotKey.Changed += (_, key) => Change(item => item with { HotKey = key });
            var remove = ActionButton(L("删除规则", "Remove"), false, () =>
            {
                _expandedAdvancedSections.Add("hotkeys");
                _settings.Update(settings => settings with { QuickActions = settings.QuickActions.Where(item => item.Id != binding.Id).ToArray() });
                ShowSection(_section, focusAdvanced: true);
            });
            var group = Group(binding.Title, null,
                Row(L("动作", "Action"), null, Segmented([L("粘贴", "Paste"), L("下载", "Download"), L("钉图", "Pin"), L("发送到 AI", "Send to AI")], (int)binding.Action,
                    index => Change(item => item with { Action = (QuickAction)index }))),
                Row(L("来源", "Source"), null, Segmented([L("全部", "All"), L("文本", "Text"), L("图片", "Images"), L("收藏", "Starred")], (int)binding.Source,
                    index => Change(item => item with { Source = (QuickActionSource)index }))),
                Row(L("序号", "Position"), null, Choice([L("第 1 项", "#1"), L("第 2 项", "#2"), L("第 3 项", "#3"), L("第 4 项", "#4"), L("第 5 项", "#5")], binding.Position - 1,
                    index => Change(item => item with { Position = index + 1 }))),
                Row(L("快捷键", "Shortcut"), null, hotKey.Element),
                Row(L("移除此规则", "Remove Rule"), null, remove));
            group.Children[0] = title;
            if (firstQuickGroup)
            {
                RegisterSearchTarget("quick_actions", group);
                firstQuickGroup = false;
            }
            page.Children.Add(group);
        }
        page.Children.Add(ActionButton(L("添加规则", "Add Rule"), false, () =>
        {
            _expandedAdvancedSections.Add("hotkeys");
            _settings.Update(settings => settings with { QuickActions = [.. settings.QuickActions, new QuickActionBinding()] });
            ShowSection(_section, focusAdvanced: true);
        }));
        page.Children.Add(Footnote(footnote));
    }

    /// <summary>复用操作按钮和系统菜单选择较多的互斥选项。</summary>
    private Button Choice(string[] titles, int selected, Action<int> changed)
    {
        selected = Math.Clamp(selected, 0, titles.Length - 1);
        var button = ActionButton(titles[selected], false, () => { });
        var menu = new MenuFlyout();
        for (var index = 0; index < titles.Length; index++)
        {
            var choice = index;
            var item = new MenuFlyoutItem { Text = titles[index] };
            item.Click += (_, _) => { PanelControls.SetButtonText(button, titles[choice]); changed(choice); };
            menu.Items.Add(item);
        }
        button.Flyout = menu;
        return button;
    }
}
