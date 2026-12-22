using Microsoft.UI.Input;
using Microsoft.UI.Text;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Models;
using PastePlus.Core.Services;
using PastePlus.Core.Storage;
using PastePlus.Native.Capture;
using PastePlus.Native.Windowing;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;
using Windows.System;
using Windows.UI;
using Windows.UI.Core;
using WinRT;
using static PastePlus.App.Views.PanelControls;
using Path = System.IO.Path;

namespace PastePlus.App.Views;

/// <summary>
/// 待办与二维码面板，对应 mac 版 TodoPanelView + QRCodeListContent：
/// 顶栏（重置、条数、待办 / 二维码切换、新建、钉住）；待办页左侧分类栏、右侧状态筛选和待办卡片，
/// 编辑用贴在按钮旁的弹出框；二维码页是卡片网格。删除后底部提示可以撤销。
/// Windows 版二维码页多一行“输入文字生成 / 识别剪贴板图片”，mac 只能从复制历史生成。
/// </summary>
internal sealed class UtilitiesWindow : Window
{
    private const string AllCategories = "";
    private static (string Title, int Filter)[] Filters => [(L("全部", "All"), 0), (L("今天", "Today"), 1), (L("未完成", "Open"), 2), (L("已完成", "Done"), 3)];

    private readonly HistoryStore _store;
    private readonly SettingsService _settings;
    private Palette _palette;
    private readonly Func<byte[], Task> _copy;
    private readonly Grid _root = new();
    private readonly Grid _body = new();
    private readonly string _qrRoot = Path.Combine(AppPaths.Default.Root, "QRCodes");
    private readonly UiTimer _bannerTimer;
    private readonly PastePlus.App.Services.LiveObjects.Token _live = PastePlus.App.Services.LiveObjects.Track("待办");
    private bool _qr;
    private string _category = AllCategories;
    private int _filter;
    private Guid? _selected;
    private bool _pinned;
    private Border? _banner;
    private Action? _bannerExpired;
    private TextBlock _countText = null!;
    private Border _addButton = null!;
    private Border _pinButton = null!;
    private PanelControls.FilterPill _todoTab = null!;
    private PanelControls.FilterPill _qrTab = null!;
    private readonly List<(Guid Id, Border Card, Action<bool> SetSelected)> _rows = [];
    private ScrollViewer? _listScroller;
    private bool _closed;

    public UtilitiesWindow(HistoryStore store, SettingsService settings, Palette palette, Func<byte[], Task> copy, bool qr, bool left = false)
    {
        _store = store; _settings = settings; _palette = palette; _copy = copy; _qr = qr;
        Title = L("PastePlus 待办", "PastePlus Todos");
        _root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(44) });
        _root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1) });
        _root.RowDefinitions.Add(new RowDefinition());
        BuildChrome();
        _root.PreviewKeyDown += OnKeyDown;
        Content = _root;

        _bannerTimer = new UiTimer(DispatcherQueue, TimeSpan.FromSeconds(4), () => HideBanner());
        this.WhenClosed(() => { _closed = true; _bannerTimer.Dispose(); _bannerExpired?.Invoke(); _bannerExpired = null; });

        var cursor = WindowHelper.CursorPosition();
        var area = DisplayArea.GetFromPoint(new Windows.Graphics.PointInt32(cursor.X, cursor.Y), DisplayAreaFallback.Nearest).WorkArea;
        AppWindow.Move(new Windows.Graphics.PointInt32(area.X, area.Y));
        var scale = WindowHelper.ScaleFor(Microsoft.UI.Win32Interop.GetWindowFromWindowId(AppWindow.Id));
        var width = Math.Min(area.Width, (int)(640 * scale));
        var height = Math.Min(area.Height, (int)(620 * scale));
        // 贴在屏幕右侧或左侧（设置 › 面板 › 待办面板，mac todoPanelPlacement）。
        var margin = (int)(12 * scale);
        AppWindow.MoveAndResize(new Windows.Graphics.RectInt32(left ? area.X + margin : area.X + area.Width - width - margin, area.Y + margin, width, height));
        Render();
    }

    /// <summary>窗口骨架（底色、顶栏、分隔线、内容区）；换主题时整个重建，筛选和选中保留。</summary>
    private void BuildChrome()
    {
        _root.Children.Clear();
        _root.RequestedTheme = _palette.ElementTheme;
        ApplyWindowBackdrop(this, _root, _palette);
        WindowHelper.UseDarkTitleBar(Microsoft.UI.Win32Interop.GetWindowFromWindowId(AppWindow.Id), _palette.IsDark);
        ApplySystemControlTheme(_root, _palette);
        _root.Children.Add(BuildHeader());
        var hairline = new Border { Background = Palette.Brush(_palette.Border) };
        Grid.SetRow(hairline, 1);
        _root.Children.Add(hairline);
        Grid.SetRow(_body, 2);
        _root.Children.Add(_body);
    }

    /// <summary>主题切换时跟着换配色（mac 的面板随外观实时变化）。</summary>
    public void ApplyTheme(Palette palette)
    {
        if (palette == _palette) return;
        _palette = palette;
        HideBanner();
        BuildChrome();
        if (_pinned && _pinButton.Child is FontIcon icon) icon.Foreground = Palette.Brush(_palette.Accent);
        Render();
    }

    public void ApplyLanguage()
    {
        HideBanner();
        BuildChrome();
        if (_pinned && _pinButton.Child is FontIcon icon) icon.Foreground = Palette.Brush(_palette.Accent);
        Render();
    }

    // ───────────── 顶栏 ─────────────

    private Grid BuildHeader()
    {
        var header = new Grid { Background = Palette.Brush(_palette.BgElevated), Padding = new Thickness(12, 0, 12, 0), ColumnSpacing = 8 };
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        header.ColumnDefinitions.Add(new ColumnDefinition());
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var left = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        left.Children.Add(IconButton(_palette, Icons.Refresh, L("重置筛选", "Reset Filters"), () => { _category = AllCategories; _filter = 0; Render(); }));
        var (chip, count) = StatusChip(_palette, Icons.Check);
        _countText = count;
        left.Children.Add(chip);
        _todoTab = new PanelControls.FilterPill(_palette, L("待办", "Todos"), _palette.Accent, () => SwitchTab(false));
        _qrTab = new PanelControls.FilterPill(_palette, L("二维码", "QR Codes"), _palette.QrTint, () => SwitchTab(true));
        left.Children.Add(_todoTab.Element);
        left.Children.Add(_qrTab.Element);
        header.Children.Add(left);
        var right = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        _addButton = IconButton(_palette, "", L("新建待办（Ctrl+N）", "New Todo (Ctrl+N)"), () => _ = EditTodoAsync(null));
        _pinButton = IconButton(_palette, Icons.Pin, _pinned ? L("取消钉住待办面板", "Unpin Todos Panel") : L("钉住待办面板（总在最前）", "Pin Todos Panel (Always on Top)"), TogglePinned);
        right.Children.Add(_addButton);
        right.Children.Add(_pinButton);
        Grid.SetColumn(right, 2);
        header.Children.Add(right);
        return header;
    }

    private void SwitchTab(bool qr)
    {
        _qr = qr;
        Render();
    }

    private void TogglePinned()
    {
        _pinned = !_pinned;
        if (AppWindow.Presenter.Kind == AppWindowPresenterKind.Overlapped) AppWindow.Presenter.As<OverlappedPresenter>().IsAlwaysOnTop = _pinned;
        if (_pinButton.Child is FontIcon icon) icon.Foreground = Palette.Brush(_pinned ? _palette.Accent : _palette.TextSecondary);
        ToolTipService.SetToolTip(_pinButton, _pinned ? L("取消钉住待办面板", "Unpin Todos Panel") : L("钉住待办面板（总在最前）", "Pin Todos Panel (Always on Top)"));
    }

    private void Render()
    {
        _todoTab.SetSelected(!_qr);
        _qrTab.SetSelected(_qr);
        _addButton.Visibility = _qr ? Visibility.Collapsed : Visibility.Visible;
        Title = _qr ? L("PastePlus 二维码", "PastePlus QR Codes") : L("PastePlus 待办", "PastePlus Todos");
        _body.Children.Clear();
        _body.ColumnDefinitions.Clear();
        _body.RowDefinitions.Clear();
        _rows.Clear();
        _listScroller = null;
        try
        {
            if (_qr) RenderQr(); else RenderTodos();
        }
        catch (Exception error) { Fail(error); }
        if (_banner is not null) _body.Children.Add(_banner);
    }

    // ───────────── 待办 ─────────────

    private IReadOnlyList<TodoRecord> FilteredTodos(IReadOnlyList<TodoRecord> todos) => todos
        .Where(todo => _category == AllCategories || todo.Category == _category)
        .Where(todo => _filter switch
        {
            1 => todo.IsToday(DateTimeOffset.Now) && !todo.Completed,
            2 => !todo.Completed,
            3 => todo.Completed,
            _ => true,
        })
        .ToList();

    private void RenderTodos()
    {
        var todos = _store.Todos();
        var visible = FilteredTodos(todos);
        if (_selected is { } id && visible.All(todo => todo.Id != id)) _selected = visible.FirstOrDefault()?.Id;
        _countText.Text = L($"{visible.Count} 项", visible.Count == 1 ? "1 item" : $"{visible.Count} items");

        _body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(176) });
        _body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1) });
        _body.ColumnDefinitions.Add(new ColumnDefinition());

        // 分类栏：mac categoryRail，选中项左侧强调色竖条、accent@0.14 底。
        var rail = new StackPanel { Spacing = 8, Padding = new Thickness(12) };
        var categories = todos.Select(todo => todo.Category).Distinct().Order(StringComparer.CurrentCulture).ToList();
        if (_category != AllCategories && !categories.Contains(_category)) _category = AllCategories;
        rail.Children.Add(CategoryButton(AllCategories, todos.Count));
        foreach (var category in categories) rail.Children.Add(CategoryButton(category, todos.Count(todo => todo.Category == category)));
        var railHost = new ScrollViewer { Content = rail, Background = Palette.Brush(_palette.BgSidebar), VerticalScrollBarVisibility = ScrollBarVisibility.Hidden };
        _body.Children.Add(railHost);
        var divider = new Border { Background = Palette.Brush(_palette.Border) };
        Grid.SetColumn(divider, 1);
        _body.Children.Add(divider);

        var content = new Grid();
        content.RowDefinitions.Add(new RowDefinition { Height = new GridLength(42) });
        content.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1) });
        content.RowDefinitions.Add(new RowDefinition());
        var filterBar = new Grid { Background = Palette.Brush(_palette.BgElevated), Padding = new Thickness(10, 0, 10, 0) };
        var filters = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        var tints = new[] { _palette.Accent, _palette.Warning, _palette.AccentSecondary, _palette.Success };
        foreach (var (title, filter) in Filters)
        {
            var pill = new PanelControls.FilterPill(_palette, title, tints[filter], () => { _filter = filter; Render(); }, compact: true);
            pill.SetSelected(_filter == filter);
            filters.Children.Add(pill.Element);
        }
        filterBar.Children.Add(filters);
        var hint = Label(L("Ctrl+N 新建", "Ctrl+N New"), 10, _palette.TextMuted);
        hint.HorizontalAlignment = HorizontalAlignment.Right;
        hint.VerticalAlignment = VerticalAlignment.Center;
        filterBar.Children.Add(hint);
        content.Children.Add(filterBar);
        var line = new Border { Background = Palette.Brush(_palette.Border) };
        Grid.SetRow(line, 1);
        content.Children.Add(line);

        var list = new StackPanel { Spacing = 10, Padding = new Thickness(14) };
        if (visible.Count == 0)
        {
            list.Children.Add(EmptyState(_filter == 3 ? "" : "", _filter == 3 ? L("还没有已完成待办", "No completed todos yet") : L("当前筛选没有待办", "No todos in this filter"), L("点击右上角加号或按 Ctrl+N 新建一条待办。", "Click + in the top right or press Ctrl+N to add a todo.")));
        }
        foreach (var todo in visible)
        {
            var (card, setSelected) = TodoRow(todo);
            _rows.Add((todo.Id, card, setSelected));
            list.Children.Add(card);
        }
        _listScroller = new ScrollViewer { Content = list };
        Grid.SetRow(_listScroller, 2);
        content.Children.Add(_listScroller);
        Grid.SetColumn(content, 2);
        _body.Children.Add(content);
    }

    private Border CategoryButton(string categoryKey, int count)
    {
        var selected = _category == categoryKey;
        var displayTitle = categoryKey == AllCategories ? L("全部", "All") : TodoRecord.DisplayCategory(categoryKey);
        var bar = new Border { Width = _palette.AccentBarWidth, Height = 16, CornerRadius = new CornerRadius(Math.Min(_palette.AccentBarWidth / 2, _palette.ControlCorner)), Background = Palette.Brush(selected ? _palette.Accent : Color.FromArgb(0, 0, 0, 0)) };
        var text = Label(displayTitle, 13, selected ? _palette.TextPrimary : _palette.TextMuted, selected ? FontWeights.SemiBold : FontWeights.Medium);
        text.VerticalAlignment = VerticalAlignment.Center;
        var badge = new Border
        {
            Padding = new Thickness(6, 2, 6, 2), CornerRadius = new CornerRadius(_palette.ControlCorner), Background = Palette.Brush(_palette.BgHighlight),
            Child = Label(count.ToString(System.Globalization.CultureInfo.InvariantCulture), 11, _palette.TextMuted, FontWeights.SemiBold), VerticalAlignment = VerticalAlignment.Center,
        };
        var row = new Grid { ColumnSpacing = 8 };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition());
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.Children.Add(bar);
        Grid.SetColumn(text, 1); row.Children.Add(text);
        Grid.SetColumn(badge, 2); row.Children.Add(badge);
        var button = new Border
        {
            MinHeight = 36, Padding = new Thickness(10, 0, 10, 0), CornerRadius = new CornerRadius(_palette.ControlCorner), Child = row,
            Background = Palette.Brush(selected ? _palette.SelectedFill : Color.FromArgb(0, 0, 0, 0)),
            BorderBrush = Palette.Brush(selected ? Palette.Alpha(_palette.Accent, 0.55) : Color.FromArgb(0, 0, 0, 0)), BorderThickness = new Thickness(selected ? _palette.SelectionBorderWidth : 1),
        };
        if (!selected)
        {
            button.PointerEntered += (_, _) => button.Background = Palette.Brush(_palette.BgHighlight);
            button.PointerExited += (_, _) => button.Background = Palette.Brush(Color.FromArgb(0, 0, 0, 0));
        }
        button.Tapped += (_, args) => { args.Handled = true; _category = categoryKey; Render(); };
        ToolTipService.SetToolTip(button, displayTitle);
        return button;
    }

    /// <summary>mac TodoRow：左侧状态色竖条；上面一行优先级、分类、截止状态；下面完成圈、标题、详情和操作。</summary>
    private (Border Card, Action<bool> SetSelected) TodoRow(TodoRecord todo)
    {
        var selected = _selected == todo.Id;
        var due = DueState(todo);
        var accent = todo.Completed ? _palette.Success : due switch
        {
            Due.Overdue => _palette.Danger,
            Due.Today => _palette.Warning,
            _ => todo.Priority == "high" ? _palette.Danger : _palette.Accent,
        };

        var meta = new Grid { Padding = new Thickness(12, 10, 12, 6), ColumnSpacing = 8 };
        meta.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        meta.ColumnDefinitions.Add(new ColumnDefinition());
        meta.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        // 「普通」是默认值，不给每张卡片都挂一枚标签；此时分类从第一列开始，不留空隙。
        var hasPriority = todo.Priority is "low" or "high";
        if (hasPriority)
        {
            var tint = todo.Priority == "high" && !todo.Completed ? _palette.Danger : _palette.TextMuted;
            meta.Children.Add(new Border
            {
                Padding = new Thickness(7, 2, 7, 2), CornerRadius = new CornerRadius(_palette.ControlCorner), Background = Palette.Brush(tint, 0.14),
                Child = Label(PriorityTitle(todo.Priority), 10, tint, FontWeights.Bold),
            });
        }
        var category = Label(TodoRecord.DisplayCategory(todo.Category), 10, _palette.TextMuted, FontWeights.SemiBold);
        category.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(category, hasPriority ? 1 : 0);
        Grid.SetColumnSpan(category, hasPriority ? 1 : 2);
        meta.Children.Add(category);
        if (DueLabel(todo, due) is { } dueText)
        {
            var status = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4, VerticalAlignment = VerticalAlignment.Center };
            status.Children.Add(Glyph(dueText.Glyph, 10, accent));
            status.Children.Add(Label(dueText.Text, 10, accent, FontWeights.SemiBold));
            Grid.SetColumn(status, 2); meta.Children.Add(status);
        }

        var main = new Grid { Padding = new Thickness(10, 0, 10, 12), ColumnSpacing = 10 };
        main.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        main.ColumnDefinitions.Add(new ColumnDefinition());
        var check = new Border
        {
            Width = 28, Height = 28, Background = Palette.Brush(Color.FromArgb(0, 0, 0, 0)), VerticalAlignment = VerticalAlignment.Top,
            Child = Glyph(todo.Completed ? "" : "", 18, todo.Completed ? _palette.Success : _palette.TextMuted),
        };
        if (todo.Completed && check.Child is FontIcon done)
        {
            // 完成态用实心圆 + 勾，和 mac checkmark.circle.fill 一样醒目。
            check.Child = new Grid { Children = { Glyph("", 18, _palette.Success), Glyph("", 10, _palette.AccentForeground) } };
            _ = done;
        }
        ToolTipService.SetToolTip(check, todo.Completed ? L("标记为未完成", "Mark as Incomplete") : L("标记为完成", "Mark as Completed"));
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(check, todo.Completed ? L("标记为未完成", "Mark as Incomplete") : L("标记为完成", "Mark as Completed"));
        check.Tapped += (_, args) => { args.Handled = true; ToggleTodo(todo); };
        main.Children.Add(check);
        var texts = new StackPanel { Spacing = 6, VerticalAlignment = VerticalAlignment.Center };
        var title = Label(todo.Title, 14, todo.Completed ? _palette.TextMuted : _palette.TextPrimary, FontWeights.SemiBold);
        title.TextWrapping = TextWrapping.Wrap;
        title.MaxLines = 2;
        if (todo.Completed) title.TextDecorations = Windows.UI.Text.TextDecorations.Strikethrough;
        texts.Children.Add(title);
        if (todo.Detail.Length > 0)
        {
            var detail = Label(todo.Detail, 12, _palette.TextMuted);
            detail.TextWrapping = TextWrapping.Wrap;
            detail.MaxLines = 2;
            texts.Children.Add(detail);
        }
        Grid.SetColumn(texts, 1); main.Children.Add(texts);
        var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };
        actions.Children.Add(SmallIcon("", L("编辑待办", "Edit Todo"), _palette.TextSecondary, () => _ = EditTodoAsync(todo)));
        if (Uri.TryCreate(todo.Link, UriKind.Absolute, out var link) && link.Scheme is "http" or "https")
            actions.Children.Add(SmallIcon("", L("打开链接", "Open Link"), _palette.TextSecondary, () => _ = Launcher.LaunchUriAsync(link)));
        actions.Children.Add(SmallIcon(Icons.Delete, L("删除待办", "Delete Todo"), _palette.Danger, () => DeleteTodo(todo)));
        // 悬停或选中时浮在卡片右下角，平时不占标题宽度；底色不透明，半透明主题下不会和文字叠在一起。
        var actionsHost = new Border
        {
            Padding = new Thickness(3), Margin = new Thickness(6), CornerRadius = new CornerRadius(_palette.ControlCorner), Background = Palette.Brush(Palette.OpaqueComposite(_palette.BgElevated, _palette.BgBase)),
            HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom, Child = actions,
        };

        var stack = new StackPanel();
        stack.Children.Add(meta);
        stack.Children.Add(main);
        var bar = new Border();
        var body = new Grid();
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(_palette.AccentBarWidth) });
        body.ColumnDefinitions.Add(new ColumnDefinition());
        body.Children.Add(bar);
        Grid.SetColumn(stack, 1); body.Children.Add(stack);
        Grid.SetColumn(actionsHost, 1); body.Children.Add(actionsHost);
        var overdue = due == Due.Overdue && !todo.Completed;
        var card = new Border
        {
            Child = body, CornerRadius = new CornerRadius(_palette.CardCorner),
        };
        var hovering = false;
        void ShowActions(bool visible)
        {
            actionsHost.Opacity = visible ? 1 : 0;
            actionsHost.IsHitTestVisible = visible;
        }
        void ApplySelection(bool isSelected)
        {
            bar.Background = Palette.Brush(isSelected ? accent : Palette.Alpha(accent, 0.55));
            ShowActions(isSelected || hovering);
            card.BorderThickness = new Thickness(isSelected ? _palette.SelectionBorderWidth : 1);
            card.Background = Palette.Brush(isSelected ? Palette.Alpha(_palette.Accent, 0.08) : _palette.BgElevated);
            card.BorderBrush = Palette.Brush(isSelected ? Palette.Alpha(_palette.Accent, 0.7) : overdue ? Palette.Alpha(_palette.Danger, 0.5) : _palette.Border);
        }
        ApplySelection(selected);
        card.PointerEntered += (_, _) => { hovering = true; ShowActions(true); };
        card.PointerExited += (_, _) => { hovering = false; ShowActions(_selected == todo.Id); };
        card.Tapped += (_, _) => SelectTodo(todo.Id);
        card.DoubleTapped += (_, _) => _ = EditTodoAsync(todo);
        return (card, ApplySelection);
    }

    private void SelectTodo(Guid id)
    {
        if (_selected == id) return;
        var previous = _selected;
        _selected = id;
        foreach (var row in _rows)
        {
            if (row.Id == previous) row.SetSelected(false);
            else if (row.Id == id) row.SetSelected(true);
        }
    }

    private enum Due { None, Overdue, Today, Future }

    private static Due DueState(TodoRecord todo)
    {
        if (todo.Due is not { } due) return Due.None;
        var day = due.LocalDateTime.Date;
        return day < DateTime.Today ? Due.Overdue : day == DateTime.Today ? Due.Today : Due.Future;
    }

    private static (string Glyph, string Text)? DueLabel(TodoRecord todo, Due due)
    {
        if (todo.Completed) return ("", L("已完成", "Done"));
        return due switch
        {
            Due.Overdue => (Icons.Warning, L("已逾期", "Overdue")),
            Due.Today => ("", L("今天", "Today")),
            Due.Future => ("", IsEnglish
                ? todo.Due!.Value.LocalDateTime.ToString("MMM d", System.Globalization.CultureInfo.InvariantCulture)
                : todo.Due!.Value.LocalDateTime.ToString("M月d日", System.Globalization.CultureInfo.CurrentCulture)),
            _ => todo.Priority == "high" ? ("", L("高优先级", "High Priority")) : null,
        };
    }

    private static string PriorityTitle(string priority) => priority switch
    {
        "low" => L("低", "Low"),
        "high" => L("高", "High"),
        _ => L("普通", "Normal"),
    };

    private void ToggleTodo(TodoRecord todo)
    {
        try { _store.SaveTodo(todo with { Completed = !todo.Completed }); _selected = todo.Id; Render(); }
        catch (Exception error) { Fail(error); }
    }

    private void DeleteTodo(TodoRecord todo)
    {
        try
        {
            _store.DeleteUtility(todo.Id, qr: false);
            Render();
            ShowBanner(L("待办已删除", "Todo deleted"), Icons.Delete, _palette.Danger, undo: () => { _store.SaveTodo(todo); _selected = todo.Id; });
        }
        catch (Exception error) { Fail(error); }
    }

    /// <summary>新建（original 为空，或是复制记录转来的、库里还没有的草稿）或编辑待办；mac TodoEditorPopover。</summary>
    public async Task EditTodoAsync(TodoRecord? original)
    {
        for (var attempt = 0; _root.XamlRoot is null && attempt < 20; attempt++) await Task.Delay(50);
        if (_root.XamlRoot is null) throw new InvalidOperationException(L("待办窗口尚未准备好，请稍后重试", "Todos panel is not ready yet. Please try again."));
        if (_qr) { _qr = false; Render(); }
        var existing = original is not null && _store.Todos().Any(todo => todo.Id == original.Id);
        FrameworkElement anchor = _addButton;
        if (existing && _rows.FirstOrDefault(row => row.Id == original!.Id).Card is { } row) anchor = row;

        var flyout = new Flyout { Placement = existing ? FlyoutPlacementMode.Left : FlyoutPlacementMode.BottomEdgeAlignedRight };
        var panel = new StackPanel { Spacing = 10, Width = 340, RequestedTheme = _palette.ElementTheme };
        ApplySystemControlTheme(panel, _palette);
        var heading = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        heading.Children.Add(Glyph(existing ? "" : "", 14, _palette.Accent));
        heading.Children.Add(Label(existing ? L("编辑待办", "Edit Todo") : L("新建待办", "New Todo"), 15, _palette.TextPrimary, FontWeights.SemiBold));
        panel.Children.Add(heading);
        var title = new TextBox { PlaceholderText = L("标题", "Title"), Text = original?.Title ?? "" };
        // AcceptsReturn 要先于 Text：单行模式下赋带换行的文本会把第一个换行之后的内容丢掉。
        var detail = new TextBox { AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, Height = 76, PlaceholderText = L("详情", "Notes"), Text = original?.Detail ?? "" };
        var category = new TextBox { PlaceholderText = L("分类路径", "Category"), Text = TodoRecord.DisplayCategory(original?.Category) };
        var linkBox = new TextBox { PlaceholderText = L("外部链接（可选）", "Link (optional)"), Text = original?.Link ?? "" };
        panel.Children.Add(title);
        panel.Children.Add(Caption(L("详情", "Notes")));
        panel.Children.Add(detail);
        panel.Children.Add(category);
        panel.Children.Add(linkBox);
        var priorityValue = original?.Priority ?? "normal";
        var priorities = new[] { ("low", L("低", "Low")), ("normal", L("普通", "Normal")), ("high", L("高", "High")) };
        var priorityRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        priorityRow.Children.Add(Caption(L("优先级", "Priority")));
        var priorityChips = new List<Border>();
        void PaintPriority()
        {
            for (var index = 0; index < priorityChips.Count; index++)
            {
                var on = priorities[index].Item1 == priorityValue;
                priorityChips[index].Background = Palette.Brush(on ? _palette.Accent : _palette.BgHighlight);
                ((TextBlock)priorityChips[index].Child).Foreground = Palette.Brush(on ? _palette.AccentForeground : _palette.TextSecondary);
            }
        }
        foreach (var (value, label) in priorities)
        {
            var chip = new Border { Padding = new Thickness(12, 4, 12, 4), CornerRadius = new CornerRadius(_palette.ControlCorner), Child = Label(label, 12, _palette.TextSecondary, FontWeights.SemiBold) };
            chip.Tapped += (_, _) => { priorityValue = value; PaintPriority(); };
            priorityChips.Add(chip);
            priorityRow.Children.Add(chip);
        }
        PaintPriority();
        panel.Children.Add(priorityRow);
        var hasDue = new ToggleSwitch { Header = null, OnContent = L("设置截止日期", "Due Date"), OffContent = L("设置截止日期", "Due Date"), IsOn = original?.Due is not null };
        var due = new CalendarDatePicker { Date = original?.Due ?? DateTimeOffset.Now.Date, Visibility = hasDue.IsOn ? Visibility.Visible : Visibility.Collapsed };
        hasDue.Toggled += (_, _) => due.Visibility = hasDue.IsOn ? Visibility.Visible : Visibility.Collapsed;
        panel.Children.Add(hasDue);
        panel.Children.Add(due);
        var error = Label("", 11, _palette.Danger);
        error.TextWrapping = TextWrapping.Wrap;
        panel.Children.Add(error);
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, HorizontalAlignment = HorizontalAlignment.Right };
        var cancel = new Button { Content = SingleLineContent(L("取消", "Cancel")) };
        var save = new Button { Content = SingleLineContent(existing ? L("保存", "Save") : L("创建", "Create")), Style = AccentStyle(), IsEnabled = title.Text.Trim().Length > 0 };
        title.TextChanged += (_, _) => save.IsEnabled = title.Text.Trim().Length > 0;
        cancel.Click += (_, _) => flyout.Hide();
        void Save()
        {
            if (title.Text.Trim().Length == 0) return;
            try
            {
                var record = (original ?? new TodoRecord { Title = title.Text }) with
                {
                    Title = title.Text.Trim(), Detail = detail.Text, Category = TodoRecord.NormalizeCategory(category.Text),
                    Link = linkBox.Text.Trim().Length > 0 ? linkBox.Text.Trim() : null, Priority = priorityValue,
                    Due = hasDue.IsOn ? due.Date?.Date : null,
                };
                _store.SaveTodo(record);
                flyout.Hide();
                if (!existing) { _filter = 0; _category = AllCategories; }
                _selected = record.Id;
                Render();
                ShowBanner(existing ? L("待办已更新", "Todo updated") : L("待办已创建", "Todo created"), "", _palette.Success);
            }
            catch (Exception failure) { error.Text = failure.Message; Log.Error("保存待办失败", failure); }
        }
        save.Click += (_, _) => Save();
        title.KeyDown += (_, args) => { if (args.Key == VirtualKey.Enter) { args.Handled = true; Save(); } };
        buttons.Children.Add(cancel);
        buttons.Children.Add(save);
        panel.Children.Add(buttons);
        flyout.Content = panel;
        flyout.Opened += (_, _) => title.Focus(FocusState.Programmatic);
        Activate();
        flyout.ShowAt(anchor);
    }

    private static Style AccentStyle() => WindowChrome.Style("AccentButtonStyle");

    private TextBlock Caption(string text)
    {
        var caption = Label(text, 11, _palette.TextMuted, FontWeights.SemiBold);
        caption.VerticalAlignment = VerticalAlignment.Center;
        return caption;
    }

    // ───────────── 二维码 ─────────────

    private void RenderQr()
    {
        var codes = _store.QrCodes();
        _countText.Text = L($"{codes.Count} 个", codes.Count == 1 ? "1 item" : $"{codes.Count} items");
        _body.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _body.RowDefinitions.Add(new RowDefinition());

        // Windows 独有：输入文字直接生成，或识别剪贴板图片里的二维码。
        var input = new TextBox { PlaceholderText = L("输入文字或链接，回车生成二维码", "Enter text or link, press Enter to generate QR code"), AcceptsReturn = false };
        var generate = new Button { Content = SingleLineContent(L("生成", "Generate")), Style = AccentStyle() };
        var scan = new Button { Content = SingleLineContent(L("识别剪贴板图片", "Scan Clipboard")) };
        ToolTipService.SetToolTip(scan, L("读取剪贴板里图片上的二维码内容", "Decode QR code from the image in your clipboard"));
        async Task GenerateAsync()
        {
            if (string.IsNullOrWhiteSpace(input.Text)) return;
            var png = await QrImages.GenerateAsync(input.Text);
            var id = Guid.NewGuid();
            Directory.CreateDirectory(_qrRoot);
            var filename = id.ToString("N") + ".png";
            var path = Path.Combine(_qrRoot, filename);
            await File.WriteAllBytesAsync(path, png);
            try { _store.SaveQr(new(id, input.Text, filename, null, DateTimeOffset.UtcNow)); }
            catch { File.Delete(path); throw; }
            Render();
            ShowBanner(L("二维码已生成", "QR code generated"), "", _palette.Success);
        }
        generate.Click += async (_, _) => { try { await GenerateAsync(); } catch (Exception error) { Fail(error); } };
        input.KeyDown += async (_, args) => { if (args.Key == VirtualKey.Enter) { args.Handled = true; try { await GenerateAsync(); } catch (Exception error) { Fail(error); } } };
        scan.Click += async (_, _) =>
        {
            try
            {
                var data = Clipboard.GetContent();
                if (!data.Contains(StandardDataFormats.Bitmap)) { ShowBanner(L("剪贴板里没有图片", "No image in clipboard"), Icons.Warning, _palette.Danger); return; }
                const ulong MaxClipboardBitmapBytes = 64UL * 1024 * 1024;
                var reference = await data.GetBitmapAsync();
                using var stream = await reference.OpenReadAsync();
                if (stream.Size == 0 || stream.Size > MaxClipboardBitmapBytes)
                {
                    ShowBanner(L("剪贴板图片过大或为空", "Clipboard image is empty or too large"), Icons.Warning, _palette.Danger);
                    return;
                }
                using var reader = new Windows.Storage.Streams.DataReader(stream);
                var size = (uint)stream.Size;
                await reader.LoadAsync(size);
                var bytes = new byte[size];
                reader.ReadBytes(bytes);
                input.Text = await QrImages.ReadAsync(bytes);
                ShowBanner(L("已识别，可以编辑后生成", "Decoded — edit and generate if needed"), "", _palette.Success);
            }
            catch (Exception error) { Fail(error); }
        };
        var bar = new Grid { Padding = new Thickness(16, 12, 16, 0), ColumnSpacing = 8 };
        bar.ColumnDefinitions.Add(new ColumnDefinition());
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        bar.Children.Add(input);
        Grid.SetColumn(generate, 1); bar.Children.Add(generate);
        Grid.SetColumn(scan, 2); bar.Children.Add(scan);
        _body.Children.Add(bar);

        var grid = new VariableSizedWrapGrid { Orientation = Orientation.Horizontal, ItemWidth = 200, Margin = new Thickness(10, 6, 10, 10) };
        var scroller = new ScrollViewer { Content = grid, Padding = new Thickness(6, 0, 6, 0) };
        if (codes.Count == 0)
        {
            scroller.Content = new Border { Padding = new Thickness(16), Child = EmptyState("", L("还没有二维码", "No QR codes yet"), L("在上面输入文字生成，或从复制历史右键「生成二维码」。", "Enter text above to generate, or right-click any item in history and choose Generate QR Code.")) };
        }
        foreach (var code in codes.Take(50)) grid.Children.Add(QrCard(code));
        Grid.SetRow(scroller, 1);
        _body.Children.Add(scroller);
    }

    /// <summary>mac QRCodeCard：白底二维码图、内容两行、时间，底部复制 / 另存 / 显示位置 / 删除。</summary>
    private Border QrCard(QrRecord record)
    {
        var path = Path.Combine(_qrRoot, Path.GetFileName(record.ImagePath));
        var stack = new StackPanel { Spacing = 10 };
        var imageFrame = new Border
        {
            Height = 150, CornerRadius = new CornerRadius(Math.Max(0, Math.Min(10, _palette.CardCorner - 2))), BorderBrush = Palette.Brush(_palette.Border), BorderThickness = new Thickness(1),
            Background = Palette.Brush(Color.FromArgb(255, 255, 255, 255)), Padding = new Thickness(12),
        };
        if (File.Exists(path))
        {
            var image = new Image { Stretch = Stretch.Uniform };
            imageFrame.Child = image;
            _ = LoadQrImageAsync(image, path);
        }
        else
        {
            imageFrame.Background = Palette.Brush(_palette.BgHighlight);
            var missing = new StackPanel { Spacing = 6, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
            missing.Children.Add(Glyph(Icons.Warning, 22, _palette.TextMuted));
            missing.Children.Add(Label(L("图片文件不存在", "Image file missing"), 12, _palette.TextMuted, FontWeights.SemiBold));
            imageFrame.Child = missing;
        }
        stack.Children.Add(imageFrame);
        var content = new TextBlock { Text = record.Content, FontSize = 11, FontWeight = FontWeights.Medium, Foreground = Palette.Brush(_palette.TextPrimary), TextWrapping = TextWrapping.Wrap, MaxLines = 2, TextTrimming = TextTrimming.CharacterEllipsis, IsTextSelectionEnabled = true };
        var time = Label(record.Created.ToLocalTime().ToString("yyyy/M/d HH:mm", System.Globalization.CultureInfo.CurrentCulture), 10, _palette.TextMuted, FontWeights.Medium);
        var texts = new StackPanel { Spacing = 3 };
        texts.Children.Add(content);
        texts.Children.Add(time);
        stack.Children.Add(texts);
        var actions = new Grid();
        var left = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };
        left.Children.Add(SmallIcon(Icons.Copy, L("复制二维码图片", "Copy QR Code Image"), _palette.TextSecondary, async () =>
        {
            if (!File.Exists(path)) { ShowBanner(L("二维码图片文件不存在", "QR code image file not found"), Icons.Warning, _palette.Danger); return; }
            await _copy(await File.ReadAllBytesAsync(path));
            ShowBanner(L("二维码图片已复制", "QR code image copied"), "", _palette.Success);
        }));
        left.Children.Add(SmallIcon(Icons.Download, L("另存为 PNG", "Save as PNG"), _palette.TextSecondary, async () =>
        {
            if (!File.Exists(path)) { ShowBanner(L("二维码图片文件不存在", "QR code image file not found"), Icons.Warning, _palette.Danger); return; }
            var initialDirectory = ExportPaths.ResolveExportDirectory(_settings.Current);
            if (await ImageRendering.SaveAsAsync(await File.ReadAllBytesAsync(path), Microsoft.UI.Win32Interop.GetWindowFromWindowId(AppWindow.Id), initialDirectory))
                ShowBanner(L("二维码已导出", "QR code exported"), "", _palette.Success);
        }));
        left.Children.Add(SmallIcon(Icons.Folder, L("在资源管理器中显示", "Show in Explorer"), _palette.TextSecondary, () =>
        {
            if (!File.Exists(path)) { ShowBanner(L("二维码图片文件不存在", "QR code image file not found"), Icons.Warning, _palette.Danger); return; }
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("explorer.exe", $"/select,\"{path}\"") { UseShellExecute = true });
        }));
        actions.Children.Add(left);
        var delete = SmallIcon(Icons.Delete, L("删除二维码", "Delete QR Code"), _palette.Danger, () => DeleteQr(record, path));
        delete.HorizontalAlignment = HorizontalAlignment.Right;
        actions.Children.Add(delete);
        stack.Children.Add(actions);
        return new Border
        {
            Margin = new Thickness(6), Padding = new Thickness(12), CornerRadius = new CornerRadius(_palette.CardCorner), Child = stack,
            Background = Palette.Brush(_palette.BgElevated), BorderBrush = Palette.Brush(_palette.Border), BorderThickness = new Thickness(1),
        };
    }

    private async Task LoadQrImageAsync(Image target, string path)
    {
        try
        {
            var bytes = await File.ReadAllBytesAsync(path);
            if (_closed) return;
            target.Source = await ImageRendering.LoadAsync(bytes);
        }
        catch (Exception error)
        {
            Log.Error("加载二维码图片失败", error);
        }
    }

    private void DeleteQr(QrRecord record, string path)
    {
        try
        {
            _store.DeleteUtility(record.Id, qr: true);
            Render();
            // 图片文件等提示消失、确认不撤销后再删。
            ShowBanner(L("二维码已删除", "QR code deleted"), Icons.Delete, _palette.Danger, undo: () => _store.SaveQr(record),
                expired: () => { try { if (File.Exists(path)) File.Delete(path); } catch (Exception error) when (error is IOException or UnauthorizedAccessException) { Log.Error("删除二维码图片失败", error); } });
        }
        catch (Exception error) { Fail(error); }
    }

    // ───────────── 通用 ─────────────

    private Border SmallIcon(string glyph, string tooltip, Color color, Action action)
    {
        var button = new Border { Width = 26, Height = 26, CornerRadius = new CornerRadius(Math.Min(7, _palette.ControlCorner)), Background = Palette.Brush(Color.FromArgb(0, 0, 0, 0)), Child = Glyph(glyph, 12, color) };
        button.PointerEntered += (_, _) => button.Background = Palette.Brush(_palette.BgHover);
        button.PointerExited += (_, _) => button.Background = Palette.Brush(Color.FromArgb(0, 0, 0, 0));
        button.Tapped += (_, args) => { args.Handled = true; try { action(); } catch (Exception error) { Fail(error); } };
        button.DoubleTapped += (_, args) => args.Handled = true;
        ToolTipService.SetToolTip(button, tooltip);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, tooltip);
        return button;
    }

    private Border SmallIcon(string glyph, string tooltip, Color color, Func<Task> action) =>
        SmallIcon(glyph, tooltip, color, () => { _ = Run(); async Task Run() { try { await action(); } catch (Exception error) { Fail(error); } } });

    /// <summary>mac PanelEmptyState：圆形图标徽章、标题、说明，放在卡片里。</summary>
    private Border EmptyState(string glyph, string title, string detail)
    {
        var stack = new StackPanel { Spacing = 10, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        stack.Children.Add(new Border
        {
            Width = 44, Height = 44, CornerRadius = new CornerRadius(_palette.CardCorner), Background = Palette.Brush(_palette.Accent, 0.14),
            Child = Glyph(glyph, 20, _palette.Accent), HorizontalAlignment = HorizontalAlignment.Center,
        });
        var heading = Label(title, 15, _palette.TextPrimary, FontWeights.SemiBold);
        heading.HorizontalAlignment = HorizontalAlignment.Center;
        stack.Children.Add(heading);
        var caption = Label(detail, 12, _palette.TextMuted);
        caption.TextWrapping = TextWrapping.Wrap;
        caption.TextAlignment = TextAlignment.Center;
        stack.Children.Add(caption);
        return new Border
        {
            MinHeight = 200, Padding = new Thickness(14), CornerRadius = new CornerRadius(_palette.CardCorner), Child = stack,
            Background = Palette.Brush(_palette.BgElevated), BorderBrush = Palette.Brush(_palette.Border), BorderThickness = new Thickness(1),
        };
    }

    /// <summary>底部提示条（mac PanelFeedbackBanner），删除时带“撤销”，5 秒后消失；其他 4 秒。</summary>
    private void ShowBanner(string message, string glyph, Color tint, Action? undo = null, Action? expired = null)
    {
        HideBanner();
        _bannerExpired = expired;
        var content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        content.Children.Add(new Border { Width = 20, Height = 20, CornerRadius = new CornerRadius(Math.Min(6, _palette.ControlCorner)), Background = Palette.Brush(tint, 0.14), Child = Glyph(glyph, 11, tint) });
        var text = Label(message, 12, _palette.TextPrimary, FontWeights.SemiBold);
        text.VerticalAlignment = VerticalAlignment.Center;
        content.Children.Add(text);
        if (undo is not null)
        {
            var action = new Border { Padding = new Thickness(10, 3, 10, 3), CornerRadius = new CornerRadius(_palette.ControlCorner), Background = Palette.Brush(_palette.Accent, 0.14), Child = Label(L("撤销", "Undo"), 12, _palette.Accent, FontWeights.SemiBold) };
            action.Tapped += (_, args) =>
            {
                args.Handled = true;
                _bannerExpired = null;
                try { undo(); HideBanner(); Render(); }
                catch (Exception error) { Fail(error); }
            };
            content.Children.Add(action);
        }
        var close = new Border { Width = 20, Height = 20, Background = Palette.Brush(Color.FromArgb(0, 0, 0, 0)), Child = Glyph(Icons.Close, 9, _palette.TextMuted) };
        close.Tapped += (_, args) => { args.Handled = true; HideBanner(); };
        content.Children.Add(close);
        _banner = new Border
        {
            Height = 34, Padding = new Thickness(8, 0, 8, 0), Margin = new Thickness(0, 0, 0, 14), CornerRadius = new CornerRadius(_palette.CardCorner),
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Bottom, Child = content,
            Background = Palette.Brush(_palette.BgElevated), BorderBrush = Palette.Brush(tint, 0.4), BorderThickness = new Thickness(1),
        };
        Grid.SetRowSpan(_banner, 3);
        Grid.SetColumnSpan(_banner, 3);
        _body.Children.Add(_banner);
        _bannerTimer.Interval = TimeSpan.FromSeconds(undo is null ? 4 : 5);
        _bannerTimer.Start();
    }

    private void HideBanner()
    {
        _bannerTimer.Stop();
        if (_banner is not null) _body.Children.Remove(_banner);
        _banner = null;
        var expired = _bannerExpired;
        _bannerExpired = null;
        expired?.Invoke();
    }

    private void Fail(Exception error)
    {
        Log.Error("待办二维码操作失败", error);
        ShowBanner(error.Message, Icons.Warning, _palette.Danger);
    }

    /// <summary>mac 的键盘操作：Ctrl+N 新建；↑↓ 选择，空格完成，回车编辑，Delete 删除；Esc 关闭。</summary>
    private void OnKeyDown(object sender, KeyRoutedEventArgs args)
    {
        var ctrl = InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Control).HasFlag(CoreVirtualKeyStates.Down);
        if (ctrl && args.Key == VirtualKey.N) { args.Handled = true; _ = EditTodoAsync(null); return; }
        if (args.Key == VirtualKey.Escape) { args.Handled = true; Close(); return; }
        if (_qr || _root.XamlRoot is null || FocusManager.GetFocusedElement(_root.XamlRoot) is TextBox) return;
        var todos = FilteredTodos(_store.Todos());
        if (todos.Count == 0) return;
        var index = Math.Max(0, todos.ToList().FindIndex(todo => todo.Id == _selected));
        var current = todos.FirstOrDefault(todo => todo.Id == _selected);
        switch (args.Key)
        {
            case VirtualKey.Down: SelectTodo(todos[Math.Min(index + 1, todos.Count - 1)].Id); ScrollToSelected(); break;
            case VirtualKey.Up: SelectTodo(todos[Math.Max(index - 1, 0)].Id); ScrollToSelected(); break;
            case VirtualKey.Space when current is not null: ToggleTodo(current); break;
            case VirtualKey.Enter when current is not null: _ = EditTodoAsync(current); break;
            case VirtualKey.Delete when current is not null: DeleteTodo(current); break;
            default: return;
        }
        args.Handled = true;
    }

    private void ScrollToSelected()
    {
        if (_listScroller is null || _rows.FirstOrDefault(row => row.Id == _selected).Card is not { } card) return;
        card.StartBringIntoView(new BringIntoViewOptions { VerticalAlignmentRatio = 0.5, AnimationDesired = false });
    }
}
