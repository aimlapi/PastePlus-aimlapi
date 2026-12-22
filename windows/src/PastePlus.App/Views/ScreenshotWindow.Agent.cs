using System.Diagnostics;
using System.Numerics;
using System.Text;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.UI.Xaml.Shapes;
using PastePlus.App.Services;
using PastePlus.Core.Agents;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Presentation;
using PastePlus.Core.Services;
using PastePlus.Core.Settings;
using PastePlus.Native.Capture;
using Windows.Foundation;
using Windows.System;
using Windows.UI;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

/// <summary>
/// 截图 AI 助手（Beta，对应 mac ScreenshotCanvasAgentSurface + ScreenshotAgentEffects）：
/// Ctrl+K 打开对话面板，悬停工具栏图标出现快捷操作；处理时选区边缘发光、左上角显示进度，结果作为一个撤销节点画到标注里。
/// </summary>
internal sealed partial class ScreenshotWindow
{
    /// <summary>四角星在 Segoe UI Symbol 里，Windows 10 / 11 都有；Fluent 图标里的同类字形只有 Windows 11 才有。</summary>
    internal const string SparkleGlyph = "✦";
    private const double AgentDockReferenceHeight = 380;
    private static readonly TimeSpan AgentTimeout = TimeSpan.FromSeconds(90);
    private static readonly TimeSpan BubbleLeaveIconDelay = TimeSpan.FromMilliseconds(190);
    private static readonly TimeSpan BubbleLeaveDelay = TimeSpan.FromMilliseconds(130);
    private static readonly TimeSpan BubbleFade = TimeSpan.FromMilliseconds(150);

    private sealed record AgentMessage(bool FromUser, string Text, int Applied = 0, bool IsError = false, string? Engine = null, LocalAgentTiming? Timing = null);

    private sealed record AgentPending(string Text, CanvasAgentQuickAction? Action);

    /// <summary>一次正在进行的请求。流事件来自后台线程，状态在锁内更新，界面合并到下一次派发再刷新。</summary>
    private sealed class AgentRun(CanvasAgentQuickAction? action)
    {
        private readonly Lock _gate = new();
        private readonly StringBuilder _preview = new();
        private string _status = "";

        public CancellationTokenSource Cancel { get; } = new();
        public CanvasAgentQuickAction? Action { get; } = action;
        public string Engine = "";
        public bool IsCli;
        public long StartedAt { get; } = Stopwatch.GetTimestamp();
        public long CallAt;
        public long ModelAt;
        public double RecognitionSeconds;
        public int RefreshPending;

        public (string Status, string Preview) Snapshot() { lock (_gate) return (_status, _preview.ToString().Trim()); }

        public void SetStatus(string text) { lock (_gate) _status = text; }

        public void Accept(LocalAgentStreamEvent item)
        {
            if (item.MarksModelPhaseStart) Interlocked.CompareExchange(ref ModelAt, Stopwatch.GetTimestamp(), 0);
            lock (_gate)
            {
                switch (item.Kind)
                {
                    case LocalAgentEventKind.Status:
                        _status = item.Text switch
                        {
                            "reading_image" => L($"{Engine} 正在查看截图…", $"{Engine} is inspecting the screenshot…"),
                            "running_tool" => L($"{Engine} 正在调用工具…", $"{Engine} is running a tool…"),
                            _ => L($"{Engine} 正在思考…", $"{Engine} is thinking…"),
                        };
                        return;
                    case LocalAgentEventKind.TextDelta: _preview.Append(item.Text); break;
                    case LocalAgentEventKind.TextSnapshot: _preview.Clear().Append(item.Text); break;
                    default: return;
                }
                // 约定的回复是 JSON，流到一半给用户看没有意义；只有自然语言才实时显示。
                var start = 0;
                while (start < _preview.Length && char.IsWhiteSpace(_preview[start])) start++;
                if (start < _preview.Length && _preview[start] is '{' or '`')
                {
                    _status = L($"{Engine} 正在生成结果…", $"{Engine} is composing the response…");
                    _isStructured = true;
                }
            }
        }

        private bool _isStructured;
        public bool IsStructured { get { lock (_gate) return _isStructured; } }
    }

    private CaptureButton _agentButton = null!;
    private Grid? _agentDock;
    private StackPanel _agentConversation = null!;
    private ScrollViewer _agentScroller = null!;
    private StackPanel _agentNotice = null!;
    private StackPanel _agentControls = null!;
    private StackPanel _agentQuickRow = null!;
    private Grid _agentOptions = null!;
    private Grid _agentInputRow = null!;
    private TextBox? _agentInput;
    private FrameworkElement? _agentLiveRow;
    private TextBlock? _agentLiveStatus;
    private TextBlock? _agentLiveTime;
    private TextBlock? _agentLivePreview;
    private bool _agentComposing;
    private bool _agentFocusPending;
    private Point? _agentDockManual;
    private Grid? _agentBubble;
    private bool _agentBubbleHovered;
    private bool _agentIconHovered;
    private UiTimer? _agentBubbleTimer;
    private UiTimer? _agentBubbleRemoval;
    private Grid? _agentBadge;
    private TextBlock _agentBadgeText = null!;
    private TextBlock _agentBadgeTime = null!;
    private Grid? _agentGlow;
    private Storyboard? _agentGlowStory;
    private (CaptureToolbarRect Selection, double Radius) _agentGlowPlacement;
    private UiTimer? _agentTicker;

    private AgentRun? _agentRun;
    private AgentPending? _agentPrivacy;
    private readonly List<AgentMessage> _agentMessages = [];
    private readonly HashSet<Guid> _agentCreated = [];
    private IReadOnlyList<AgentDescriptor> _agentInstalled = [];
    private bool _agentProbed;
    private IReadOnlyList<LocalAgentModelOption> _agentModels = [];
    private string? _agentModelsFor;
    /// <summary>只在本次截图里生效的模型与强度；「设为默认」才写回设置。</summary>
    private readonly Dictionary<string, LocalAgentCliPreference> _agentOverrides = [];
    /// <summary>上次识别的画面：同一选区、同样的马赛克不重复识别。</summary>
    private (CaptureRegion Region, string Masks, byte[] Png, IReadOnlyList<StructuredOcrBlock> Blocks)? _agentScene;

    private LocalAgentTarget? AgentTarget => LocalAgentRuntime.DefaultTarget(_settings.Current, LocalAgentRuntime.Targets(_settings.Current, _agentInstalled));

    private LocalAgentCliPreference? AgentPreference(LocalAgentTarget target) =>
        target.DefaultPreference(_settings.Current) is { } saved ? _agentOverrides.GetValueOrDefault(target.Id, saved) : null;

    private CaptureToolbarRect AgentSelectionRect => new(
        _region.X / Scale - PreviewPadding, _region.Y / Scale - PreviewPadding,
        _region.Width / Scale + PreviewPadding * 2, _region.Height / Scale + PreviewPadding * 2);

    // ───────────── 工具栏按钮与快捷气泡 ─────────────

    private Border BuildAgentButton()
    {
        _agentButton = _chrome.TextToolButton(SparkleGlyph, L("AI 助手（Beta）：提问，或让 AI 打码、圈重点（Ctrl+K）", "AI Assistant (Beta): ask, redact or highlight with AI (Ctrl+K)"), ToggleAgentDock);
        _agentButton.Enabled = !_imageMode;
        if (_imageMode) return _agentButton.Element;
        // 悬停直接给出快捷气泡，再叠一个系统提示会互相遮挡；名称仍保留给屏幕阅读器。
        ToolTipService.SetToolTip(_agentButton.Element, null);
        _agentButton.Element.PointerEntered += (_, args) =>
        {
            _agentIconHovered = true;
            if (args.Pointer.PointerDeviceType != PointerDeviceType.Touch) ShowAgentBubble();
        };
        _agentButton.Element.PointerExited += (_, _) => { _agentIconHovered = false; ScheduleAgentBubbleHide(BubbleLeaveIconDelay); };
        return _agentButton.Element;
    }

    private void ShowAgentBubble()
    {
        if (_closing || _saving || !_locked || _picking || _toolbarDragging || _agentDock is not null) return;
        // 提前查找引擎，用户点下去时不用再等。
        _ = ProbeAgentTargetsAsync();
        _agentBubbleTimer?.Stop();
        _agentBubbleRemoval?.Stop();
        if (_agentBubble is { } existing) { existing.Opacity = 1; existing.IsHitTestVisible = true; return; }

        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };
        var chat = _chrome.TextButton(L("对话", "Chat"), L("打开 AI 助手（Ctrl+K）", "Open AI Assistant (Ctrl+K)"), () => { HideAgentBubble(); OpenAgentDock(); });
        chat.Selected = true;
        row.Children.Add(chat.Element);
        row.Children.Add(_chrome.Divider());
        foreach (var action in CanvasAgentQuickAction.All)
        {
            var button = _chrome.TextButton(action.Title, action.Prompt, () => { HideAgentBubble(); SubmitAgent("", action, fromBubble: true); });
            button.Enabled = _agentRun is null;
            row.Children.Add(button.Element);
        }
        var bubble = _chrome.Panel(row, new Thickness(7, 5, 7, 5), radius: 10, fill: _chrome.SettingsFill);
        AutomationProperties.SetName(bubble, L("AI 快捷操作", "AI Quick Actions"));
        BlockCanvasInput(bubble);
        bubble.PointerEntered += (_, _) => { _agentBubbleHovered = true; _agentBubbleTimer?.Stop(); _agentBubbleRemoval?.Stop(); bubble.Opacity = 1; };
        bubble.PointerExited += (_, _) => { _agentBubbleHovered = false; ScheduleAgentBubbleHide(BubbleLeaveDelay); };
        bubble.SizeChanged += (_, _) => PlaceAgentBubble();
        if (_animationsEnabled)
        {
            bubble.Opacity = 0;
            bubble.OpacityTransition = new ScalarTransition { Duration = BubbleFade };
            DispatcherQueue.TryEnqueue(() => { if (ReferenceEquals(_agentBubble, bubble)) bubble.Opacity = 1; });
        }
        _agentBubble = bubble;
        _overlay.Children.Add(bubble);
    }

    private void ScheduleAgentBubbleHide(TimeSpan delay)
    {
        if (_agentBubble is null || _closing) return;
        _agentBubbleTimer ??= Timer(delay, () =>
        {
            if (_agentBubble is not { } bubble || _agentBubbleHovered || _agentIconHovered) return;
            bubble.Opacity = 0;
            bubble.IsHitTestVisible = false;
            _agentBubbleRemoval ??= Timer(BubbleFade, () => { if (_agentBubble?.IsHitTestVisible == false) HideAgentBubble(); });
            _agentBubbleRemoval.Restart();
        });
        _agentBubbleTimer.Interval = delay;
        _agentBubbleTimer.Restart();
    }

    private void HideAgentBubble()
    {
        _agentBubbleTimer?.Stop();
        _agentBubbleRemoval?.Stop();
        _agentBubbleHovered = false;
        if (_agentBubble is null) return;
        _overlay.Children.Remove(_agentBubble);
        _agentBubble = null;
    }

    private void PlaceAgentBubble()
    {
        if (_agentBubble is not { ActualWidth: > 0 } bubble || _toolbarBounds is not { } toolbar) return;
        var button = _agentButton.Element;
        var origin = button.TransformToVisual(_overlay).TransformPoint(new Point(0, 0));
        var (frame, _) = CaptureAgentPlacement.Bubble(new(origin.X, origin.Y, button.ActualWidth, button.ActualHeight), toolbar, AgentSelectionRect,
            bubble.ActualWidth, bubble.ActualHeight, _overlay.ActualWidth, _overlay.ActualHeight);
        Canvas.SetLeft(bubble, frame.Left);
        Canvas.SetTop(bubble, frame.Top);
    }

    /// <summary>浮层上的点按、滚轮不能落到画布，否则会重新框选或改变吸附层级。</summary>
    private static void BlockCanvasInput(UIElement element)
    {
        element.PointerPressed += (_, args) => args.Handled = true;
        element.PointerMoved += (_, args) => args.Handled = true;
        element.PointerReleased += (_, args) => args.Handled = true;
        element.PointerWheelChanged += (_, args) => args.Handled = true;
        element.DoubleTapped += (_, args) => args.Handled = true;
    }

    // ───────────── 对话面板 ─────────────

    private void ToggleAgentDock()
    {
        if (_agentDock is null) OpenAgentDock();
        else CloseAgentDock();
    }

    private void OpenAgentDock()
    {
        if (_imageMode || _closing || _saving || !_locked || !CommitText()) return;
        HideAgentBubble();
        CloseRecordSettings();
        if (_agentDock is null)
        {
            _agentDock = _chrome.Panel(BuildAgentDock(), new Thickness(12), fill: _chrome.SettingsFill);
            AutomationProperties.SetName(_agentDock, L("AI 助手", "AI Assistant"));
            BlockCanvasInput(_agentDock);
            _agentDock.SizeChanged += (_, _) => PlaceAgentDock();
            _overlay.Children.Add(_agentDock);
            RefreshAgentDock();
            PlaceAgentDock();
        }
        UpdateAgentWorkingChrome();
        RefreshToolButtons();
        FocusAgentInput();
        _ = ProbeAgentTargetsAsync();
    }

    private void CloseAgentDock()
    {
        if (_agentDock is null) return;
        _overlay.Children.Remove(_agentDock);
        _agentDock = null;
        _agentLiveRow = null;
        _agentComposing = false;
        _agentFocusPending = false;
        UpdateAgentWorkingChrome();
        RefreshToolButtons();
        _overlay.Focus(FocusState.Programmatic);
    }

    private void FocusAgentInput()
    {
        _agentFocusPending = true;
        DispatcherQueue.TryEnqueue(TryFocusAgentInput);
    }

    /// <summary>
    /// 输入框还没加载，或查找引擎期间整块收起时取焦点会失败；保持待聚焦，等它出现后再试（见 <see cref="RefreshAgentDock"/>）。
    /// </summary>
    private void TryFocusAgentInput()
    {
        if (!_agentFocusPending || _closing || _agentDock is not { } dock || _agentInput is not { IsLoaded: true } input || _agentControls.Visibility != Visibility.Visible) return;
        dock.UpdateLayout();
        if (input.Focus(FocusState.Programmatic)) _agentFocusPending = false;
    }

    private void PlaceAgentDock()
    {
        if (_agentDock is not { } dock || _overlay.ActualWidth == 0) return;
        var result = CaptureAgentPlacement.Dock(AgentSelectionRect, _toolbarBounds, dock.ActualHeight > 0 ? dock.ActualHeight : CaptureAgentPlacement.MinimumDockHeight, AgentDockReferenceHeight,
            _overlay.ActualWidth, _overlay.ActualHeight, _agentDockManual is { } manual ? (manual.X, manual.Y) : null);
        dock.Width = result.Frame.Width;
        dock.MaxHeight = result.MaxHeight;
        var (conversationHeight, hideQuickActions) = CaptureAgentPlacement.DockContent(result.MaxHeight, _agentConversation.Children.Count > 0);
        _agentScroller.MaxHeight = conversationHeight;
        _agentQuickRow.Visibility = hideQuickActions ? Visibility.Collapsed : Visibility.Visible;
        Canvas.SetLeft(dock, result.Frame.Left);
        Canvas.SetTop(dock, result.Frame.Top);
    }

    private StackPanel BuildAgentDock()
    {
        _agentNotice = new StackPanel { Spacing = 8 };
        _agentConversation = new StackPanel { Spacing = 6 };
        _agentScroller = new ScrollViewer { Content = _agentConversation, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollMode = ScrollMode.Disabled };
        _agentQuickRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        _agentOptions = new Grid { ColumnSpacing = 6 };
        _agentOptions.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        _agentOptions.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        // 关掉面板再打开时保留没发出去的文字。
        var draft = _agentInput?.Text ?? "";
        _agentInput = new TextBox
        {
            Text = draft, AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MaxHeight = 96, MinHeight = 32, FontSize = 12.5,
            PlaceholderText = L("提问或下达指令，例如：解释这个报错 / 给敏感信息打码", "Ask or give an instruction, e.g. explain this error / redact emails"),
            CornerRadius = new CornerRadius(_palette.ControlCorner),
        };
        AutomationProperties.SetName(_agentInput, L("给 AI 助手的消息", "Message to AI Assistant"));
        _agentInput.Loaded += (_, _) => TryFocusAgentInput();
        _agentInput.TextCompositionStarted += (_, _) => _agentComposing = true;
        _agentInput.TextCompositionEnded += (_, _) => _agentComposing = false;
        // AcceptsReturn 会先吃掉回车，要在预览阶段拦截；组词时的回车留给输入法。
        _agentInput.PreviewKeyDown += (_, args) =>
        {
            if (args.Key != VirtualKey.Enter || _agentComposing || InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Shift).HasFlag(Windows.UI.Core.CoreVirtualKeyStates.Down)) return;
            args.Handled = true;
            if (!args.KeyStatus.WasKeyDown) SubmitTypedAgentPrompt();
        };
        _agentInputRow = new Grid { ColumnSpacing = 8 };
        _agentInputRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        _agentInputRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        _agentInputRow.Children.Add(_agentInput);

        _agentControls = new StackPanel { Spacing = 8, Children = { _agentScroller, _agentQuickRow, _agentInputRow, _agentOptions } };
        return new StackPanel { Spacing = 8, Children = { BuildAgentHeader(), _agentNotice, _agentControls } };
    }

    private CursorGrid BuildAgentHeader()
    {
        var title = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 7, VerticalAlignment = VerticalAlignment.Center };
        title.Children.Add(_chrome.Text(SparkleGlyph, 13, _palette.Accent));
        title.Children.Add(_chrome.Text(L("AI 助手", "AI Assistant"), 12.5, _palette.TextPrimary));
        title.Children.Add(AgentTag("BETA", _palette.Accent));
        title.Children.Add(AgentTag("Ctrl+K", _palette.TextMuted));
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5 };
        buttons.Children.Add(_chrome.ToolButton(Icons.Delete, L("清空对话", "Clear Conversation"), () =>
        {
            if (_agentRun is not null) return;
            _agentMessages.Clear();
            RefreshAgentDock();
        }).Element);
        buttons.Children.Add(_chrome.ToolButton(Icons.Close, L("收起（Esc）", "Close (Esc)"), CloseAgentDock).Element);
        var header = new CursorGrid { Background = Palette.Brush(Color.FromArgb(0, 0, 0, 0)) };
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Grid.SetColumn(buttons, 1);
        header.Children.Add(title);
        header.Children.Add(buttons);
        header.SetCursor(InputSystemCursorShape.SizeAll);
        ToolTipService.SetToolTip(title, L("拖动标题栏移动 · 双击复位", "Drag to move · Double-click to reset"));

        Point? grab = null;
        header.PointerPressed += (_, args) =>
        {
            if (_agentDock is not { } dock || !args.GetCurrentPoint(header).Properties.IsLeftButtonPressed) return;
            var point = args.GetCurrentPoint(_overlay).Position;
            grab = new Point(point.X - Canvas.GetLeft(dock), point.Y - Canvas.GetTop(dock));
            header.CapturePointer(args.Pointer);
            args.Handled = true;
        };
        header.PointerMoved += (_, args) =>
        {
            if (grab is not { } offset) return;
            var point = args.GetCurrentPoint(_overlay).Position;
            _agentDockManual = new Point(point.X - offset.X, point.Y - offset.Y);
            PlaceAgentDock();
            args.Handled = true;
        };
        header.PointerReleased += (_, args) => { grab = null; header.ReleasePointerCapture(args.Pointer); args.Handled = true; };
        header.PointerCaptureLost += (_, _) => grab = null;
        header.DoubleTapped += (_, args) => { _agentDockManual = null; PlaceAgentDock(); args.Handled = true; };
        return header;
    }

    private Border AgentTag(string text, Color color) => new()
    {
        Padding = new Thickness(5, 1, 5, 1),
        CornerRadius = new CornerRadius(_palette.CardCorner == 0 ? 0 : 4),
        Background = Palette.Brush(color, 0.14),
        VerticalAlignment = VerticalAlignment.Center,
        Child = Label(text, 10, color, Microsoft.UI.Text.FontWeights.SemiBold),
    };

    /// <summary>按当前状态重建面板内容；输入框保留原实例，不丢文字、焦点和输入法状态。</summary>
    private void RefreshAgentDock()
    {
        if (_agentDock is null) return;
        var target = AgentTarget;
        _agentNotice.Children.Clear();
        if (_agentPrivacy is not null && target is not null) _agentNotice.Children.Add(AgentPrivacyNotice(target));
        if (target is null)
        {
            _agentControls.Visibility = Visibility.Collapsed;
            _agentNotice.Children.Add(_agentProbed
                ? AgentNotice(L("没有找到可用的 AI 引擎。安装 Claude Code、Codex 或 Antigravity CLI，或在设置里添加一个模型服务（支持本机 Ollama / LM Studio）。",
                        "No AI engine found. Install the Claude Code, Codex or Antigravity CLI, or add a model service in Settings (local Ollama / LM Studio supported)."), _palette.TextSecondary,
                    _chrome.TextButton(L("重新检测", "Rescan"), L("安装后重新检测", "Scan again after installing"), () => { _agentProbed = false; RefreshAgentDock(); _ = ProbeAgentTargetsAsync(refresh: true); }),
                    PrimaryAgentButton(L("打开 AI 设置", "Open AI Settings"), OpenAgentSettings))
                : AgentNotice(L("正在查找本机的 AI 引擎…", "Looking for local AI engines…"), _palette.TextMuted));
            return;
        }
        _agentControls.Visibility = Visibility.Visible;

        _agentConversation.Children.Clear();
        _agentLiveRow = null;
        foreach (var message in _agentMessages) _agentConversation.Children.Add(AgentMessageRow(message));
        if (_agentRun is not null) _agentConversation.Children.Add(_agentLiveRow = AgentLiveRow());
        _agentScroller.Visibility = _agentConversation.Children.Count > 0 ? Visibility.Visible : Visibility.Collapsed;

        _agentQuickRow.Children.Clear();
        foreach (var action in CanvasAgentQuickAction.All)
        {
            var button = _chrome.TextButton(action.Title, action.Prompt, () => SubmitAgent("", action));
            button.Enabled = _agentRun is null;
            _agentQuickRow.Children.Add(button.Element);
        }

        while (_agentInputRow.Children.Count > 1) _agentInputRow.Children.RemoveAt(1);
        var send = _agentRun is null
            ? PrimaryAgentButton(L("发送", "Send"), SubmitTypedAgentPrompt)
            : _chrome.TextButton(L("停止", "Stop"), L("停止这次处理", "Stop this request"), () => CancelAgentRun(announce: true));
        send.Element.Height = 32;
        send.Element.VerticalAlignment = VerticalAlignment.Bottom;
        Grid.SetColumn(send.Element, 1);
        _agentInputRow.Children.Add(send.Element);

        BuildAgentOptions(target);
        UpdateAgentLiveRow();
        PlaceAgentDock();
        ScrollAgentToEnd();
        if (_agentFocusPending) DispatcherQueue.TryEnqueue(TryFocusAgentInput);
    }

    private CaptureButton PrimaryAgentButton(string text, Action action)
    {
        var button = _chrome.TextButton(text, text, action);
        button.Selected = true;
        return button;
    }

    private void ScrollAgentToEnd() => DispatcherQueue.TryEnqueue(() =>
    {
        if (_closing || _agentDock is null) return;
        _agentScroller.UpdateLayout();
        _agentScroller.ChangeView(null, _agentScroller.ScrollableHeight, null, disableAnimation: true);
    });

    private Border AgentNotice(string text, Color color, params CaptureButton[] buttons)
    {
        var body = new Grid { ColumnSpacing = 8 };
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var label = Label(text, 11.5, color);
        label.TextWrapping = TextWrapping.Wrap;
        label.VerticalAlignment = VerticalAlignment.Center;
        body.Children.Add(label);
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, VerticalAlignment = VerticalAlignment.Center };
        foreach (var button in buttons) row.Children.Add(button.Element);
        Grid.SetColumn(row, 1);
        body.Children.Add(row);
        return new Border { Child = body };
    }

    private Border AgentPrivacyNotice(LocalAgentTarget target)
    {
        var notice = AgentNotice(
            L($"「{target.DisplayName}」是远程服务：继续后会把识别出的文字发送过去，打开「附带画面」时还包括这张截图。",
                $"\"{target.DisplayName}\" is a remote service: recognized text will be sent to it, plus this capture when Include Image is on."),
            _palette.TextPrimary,
            _chrome.TextButton(L("取消", "Cancel"), L("取消", "Cancel"), () => { _agentPrivacy = null; RefreshAgentDock(); FocusAgentInput(); }),
            PrimaryAgentButton(L("了解并继续", "Continue"), () =>
            {
                if (_agentPrivacy is not { } pending) return;
                _agentPrivacy = null;
                _settings.Update(settings => settings with { HasAcceptedRemoteAgentPrivacyNotice = true });
                SubmitAgent(pending.Text, pending.Action);
            }));
        notice.Padding = new Thickness(9, 7, 9, 7);
        notice.CornerRadius = new CornerRadius(_palette.ControlCorner);
        notice.Background = Palette.Brush(_palette.Warning, 0.14);
        return notice;
    }

    private Border AgentMessageRow(AgentMessage message)
    {
        var text = Label(message.Text, 12, message.IsError ? _palette.Warning : _palette.TextPrimary);
        text.TextWrapping = TextWrapping.Wrap;
        text.TextTrimming = TextTrimming.None;
        text.LineHeight = 18;
        text.IsTextSelectionEnabled = true;
        var corner = new CornerRadius(_palette.ControlCorner);
        if (message.FromUser)
            return new Border { Child = text, Padding = new Thickness(10, 5, 10, 5), Margin = new Thickness(48, 0, 0, 0), CornerRadius = corner, Background = Palette.Brush(_palette.Accent, 0.16), HorizontalAlignment = HorizontalAlignment.Right };

        var body = new StackPanel { Spacing = 5, Children = { text } };
        if (message.Applied > 0)
            body.Children.Add(Label(L($"已应用 {message.Applied} 项标注（Ctrl+Z 撤销）", $"Applied {message.Applied} annotation action(s) (Ctrl+Z to undo)"), 11, _palette.Accent, Microsoft.UI.Text.FontWeights.Medium));
        var footer = new Grid { ColumnSpacing = 8 };
        footer.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        footer.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        if (message.Timing is { } timing)
        {
            var summary = Label($"{message.Engine} · {timing.DetailedSummary}", 10.5, _palette.TextMuted);
            summary.VerticalAlignment = VerticalAlignment.Center;
            footer.Children.Add(summary);
        }
        if (!message.IsError && message.Text.Length > 0)
        {
            CaptureButton copy = null!;
            copy = _chrome.TextButton(L("复制回复", "Copy"), L("复制这条回复", "Copy this reply"), async () =>
            {
                try
                {
                    await _copyText(message.Text);
                    if (copy.Element.Child is StackPanel { Children: [.., TextBlock label] }) label.Text = L("已复制", "Copied");
                }
                catch (Exception error)
                {
                    Log.Error("复制 AI 回复失败", error);
                    if (!_closing) _hint.Text = L("复制失败，请重试", "Copy failed. Please try again.");
                }
            });
            copy.Element.Height = 24;
            Grid.SetColumn(copy.Element, 1);
            footer.Children.Add(copy.Element);
        }
        if (footer.Children.Count > 0) body.Children.Add(footer);
        return new Border { Child = body, Padding = new Thickness(10, 8, 10, 8), CornerRadius = corner, Background = message.IsError ? Palette.Brush(_palette.Warning, 0.10) : Palette.Brush(_chrome.ChipFill) };
    }

    private Border AgentLiveRow()
    {
        _agentLiveStatus = Label("", 11.5, _palette.TextSecondary, Microsoft.UI.Text.FontWeights.Medium);
        _agentLiveTime = Label("", 11, _palette.TextMuted);
        _agentLivePreview = Label("", 12, _palette.TextPrimary);
        _agentLivePreview.TextWrapping = TextWrapping.Wrap;
        _agentLivePreview.Visibility = Visibility.Collapsed; // 有实时文字时才占位
        _agentLivePreview.TextTrimming = TextTrimming.None;
        _agentLivePreview.LineHeight = 18;
        var line = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 7 };
        line.Children.Add(AgentSpinner(14));
        line.Children.Add(_agentLiveStatus);
        line.Children.Add(_agentLiveTime);
        return new Border
        {
            Padding = new Thickness(10, 8, 10, 8), CornerRadius = new CornerRadius(_palette.ControlCorner), Background = Palette.Brush(_chrome.ChipFill),
            Child = new StackPanel { Spacing = 5, Children = { line, _agentLivePreview } },
        };
    }

    private ProgressRing AgentSpinner(double size) => new() { Width = size, Height = size, MinWidth = 0, MinHeight = 0, IsActive = true, Foreground = Palette.Brush(_palette.Accent), VerticalAlignment = VerticalAlignment.Center };

    // ───────────── 引擎、模型与强度 ─────────────

    private void BuildAgentOptions(LocalAgentTarget target)
    {
        _agentOptions.Children.Clear();
        var left = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        var running = _agentRun is not null;
        left.Children.Add(AgentMenu(target.DisplayName, L("切换 AI 引擎（会记为默认）", "Switch AI engine (saved as default)"), running, menu =>
        {
            foreach (var item in LocalAgentRuntime.Targets(_settings.Current, _agentInstalled))
                AddAgentChoice(menu, $"{item.DisplayName} · {item.Subtitle}", item.Id == target.Id, () =>
                {
                    _settings.Update(settings => settings with { ActiveAgentProviderID = item.Id });
                    _agentPrivacy = null;
                    RefreshAgentDock();
                    _ = LoadAgentModelsAsync();
                });
            menu.Items.Add(new MenuFlyoutSeparator());
            AddAgentCommand(menu, L("AI 设置…", "AI Settings…"), OpenAgentSettings);
        }));
        if (AgentPreference(target) is { } preference)
        {
            void Override(string model, string effort)
            {
                _agentOverrides[target.Id] = new(preference.AgentId, model, effort);
                RefreshAgentDock();
            }
            void AddSaveDefault(MenuFlyout menu)
            {
                if (target.DefaultPreference(_settings.Current) == preference) return;
                menu.Items.Add(new MenuFlyoutSeparator());
                AddAgentCommand(menu, L("设为默认", "Save as Default"), () =>
                {
                    LocalAgentRuntime.SavePreference(_settings, preference);
                    _agentOverrides.Remove(target.Id);
                    RefreshAgentDock();
                });
            }
            left.Children.Add(AgentMenu(LocalAgentCliPreference.ModelTitle(preference.Model, _agentModels), L("本次截图使用的模型", "Model for this capture"), running, menu =>
            {
                AddAgentChoice(menu, LocalAgentCliPreference.FollowCliTitle, preference.Model.Length == 0, () => Override("", preference.Effort));
                foreach (var option in LocalAgentCliPreference.ModelChoices(preference.Model, _agentModels))
                    AddAgentChoice(menu, option.DisplayName, option.Id == preference.Model, () => Override(option.Id, preference.Effort));
                AddSaveDefault(menu);
            }));
            if (target.SupportsEffort)
            {
                left.Children.Add(AgentMenu(L("思考 ", "Effort ") + LocalAgentCliPreference.EffortTitle(preference.Effort), L("本次截图使用的思考强度", "Reasoning effort for this capture"), running, menu =>
                {
                    AddAgentChoice(menu, LocalAgentCliPreference.FollowCliTitle, preference.Effort.Length == 0, () => Override(preference.Model, ""));
                    foreach (var effort in LocalAgentCliPreference.Efforts)
                        AddAgentChoice(menu, LocalAgentCliPreference.EffortTitle(effort), effort == preference.Effort, () => Override(preference.Model, effort));
                    AddSaveDefault(menu);
                }));
            }
        }
        _agentOptions.Children.Add(left);
        if (!target.SupportsVision) return;
        var toggle = new CompactToggle(_chrome, _settings.Current.SendImageToAgent, L("附带画面", "Include Image"));
        toggle.Changed += value => _settings.Update(settings => settings with { SendImageToAgent = value });
        var include = _chrome.Chip(_chrome.Text(L("附带画面", "Include Image"), 11, _chrome.LabelColor), toggle.Element);
        ToolTipService.SetToolTip(include, L("把当前选区的截图一起发给 AI；关闭后只发送识别出的文字", "Send the selected capture to the AI; when off, only recognized text is sent"));
        Grid.SetColumn(include, 1);
        _agentOptions.Children.Add(include);
    }

    private Border AgentMenu(string title, string tooltip, bool disabled, Action<MenuFlyout> fill)
    {
        var label = _chrome.Text(title, 11, _chrome.LabelColor, semibold: false);
        label.MaxWidth = 150;
        var chip = _chrome.Chip(label, Glyph(Icons.ChevronDown, 8, _chrome.LabelMuted));
        ToolTipService.SetToolTip(chip, tooltip);
        AutomationProperties.SetName(chip, $"{tooltip}：{title}");
        if (disabled) { chip.Opacity = 0.5; return chip; }
        chip.Tapped += (_, args) =>
        {
            args.Handled = true;
            var menu = new MenuFlyout { Placement = Microsoft.UI.Xaml.Controls.Primitives.FlyoutPlacementMode.BottomEdgeAlignedLeft };
            fill(menu);
            menu.Closed += (_, _) => FocusAgentInput();
            menu.ShowAt(chip);
        };
        return chip;
    }

    private static void AddAgentChoice(MenuFlyout menu, string title, bool selected, Action action)
    {
        var item = new ToggleMenuFlyoutItem { Text = title, IsChecked = selected };
        item.Click += (_, _) => action();
        menu.Items.Add(item);
    }

    private static void AddAgentCommand(MenuFlyout menu, string title, Action action)
    {
        var item = new MenuFlyoutItem { Text = title };
        item.Click += (_, _) => action();
        menu.Items.Add(item);
    }

    private void OpenAgentSettings()
    {
        var open = _openAgentSettings;
        _finish();
        open?.Invoke();
    }

    private async Task ProbeAgentTargetsAsync(bool refresh = false)
    {
        if (_agentProbed && !refresh) return;
        try { _agentInstalled = await LocalAgentRuntime.InstalledAsync(_settings.Current, refresh); }
        catch (Exception error) { Log.Error("查找本机 AI 引擎失败", error); }
        if (_closing) return;
        _agentProbed = true;
        RefreshAgentDock();
        await LoadAgentModelsAsync();
    }

    private async Task LoadAgentModelsAsync()
    {
        var target = AgentTarget;
        if (target?.Id == _agentModelsFor) return;
        _agentModelsFor = target?.Id;
        _agentModels = [];
        if (target?.Cli is not { } agent) return;
        var options = await LocalAgentRuntime.ModelsAsync(agent);
        if (_closing || _agentModelsFor != target.Id) return;
        _agentModels = options;
        LocalAgentRuntime.ApplySuggestedModel(_settings, agent.Id, options);
        RefreshAgentDock();
    }

    // ───────────── 发送与应用 ─────────────

    private void SubmitTypedAgentPrompt()
    {
        if (_agentRun is not null || _agentInput?.Text.Trim() is not { Length: > 0 } text) return;
        _agentInput.Text = "";
        SubmitAgent(text, null);
    }

    private async void SubmitAgent(string text, CanvasAgentQuickAction? action, bool fromBubble = false)
    {
        if (_agentRun is not null || _closing || _saving || _awaitingWindowCapture || !_locked || !_region.IsValid || _frame.Pixels.Length == 0 || !CommitText()) return;
        var run = new AgentRun(action) { Engine = AgentTarget?.DisplayName ?? "AI" };
        run.SetStatus(L("正在识别文字…", "Recognizing text…"));
        _agentRun = run;
        if (fromBubble && action?.ShowsReply == true) OpenAgentDock();
        StartAgentTicker();
        RefreshAgentDock();
        UpdateAgentWorkingChrome();
        var recorded = false;
        LocalAgentTarget? target = null;
        try
        {
            await ProbeAgentTargetsAsync();
            run.Cancel.Token.ThrowIfCancellationRequested();
            target = AgentTarget;
            if (target is null || target.IsRemoteEndpoint && !_settings.Current.HasAcceptedRemoteAgentPrivacyNotice)
            {
                // 需要用户先处理：没有引擎，或首次发往远程服务。输入的文字放回去，不让用户重打。
                if (target is not null) _agentPrivacy = new(text, action);
                else if (action is null && _agentInput is { Text.Length: 0 } input) input.Text = text;
                EndAgentRun(run);
                OpenAgentDock();
                return;
            }
            run.Engine = target.DisplayName;
            run.IsCli = target.IsCli;
            var history = _agentMessages.Select(message => (message.FromUser, message.Text)).ToArray();
            _agentMessages.Add(new(true, action?.Title ?? text));
            recorded = true;
            RefreshAgentDock();

            var settings = _settings.Current;
            var region = _region;
            var annotations = _document.Annotations.ToArray();
            var includeImage = settings.SendImageToAgent && target.SupportsVision;
            var recognition = Stopwatch.GetTimestamp();
            var (png, blocks, cached) = await AgentSceneAsync(region, annotations, includeImage, run.Cancel.Token);
            if (!cached) run.RecognitionSeconds = Stopwatch.GetElapsedTime(recognition).TotalSeconds;
            var image = includeImage ? await AgentOutboundService.DownscalePngAsync(png, settings.AgentImageMaxPixelEdge) : null;
            run.Cancel.Token.ThrowIfCancellationRequested();

            var request = new LocalAgentTurnRequest(CanvasAgentTools.SystemPrompt,
                CanvasAgentTools.BuildUserPrompt(action?.Prompt ?? text, region.Width / Scale, region.Height / Scale, blocks, annotations, history), image, AgentTimeout)
                .With(AgentPreference(target));
            run.SetStatus(L($"正在调用 {target.DisplayName}…", $"Calling {target.DisplayName}…"));
            run.CallAt = Stopwatch.GetTimestamp();
            UpdateAgentProgress();
            var result = await LocalAgentRuntime.RunAsync(target, request, item => OnAgentEvent(run, item), run.Cancel.Token);
            run.Cancel.Token.ThrowIfCancellationRequested();
            FinishAgentRun(run, target, result, region, blocks);
        }
        catch (OperationCanceledException) when (run.Cancel.IsCancellationRequested) { }
        catch (Exception error)
        {
            if (error is LocalAgentException) Log.Warn($"AI 助手：{target?.Id} 调用失败");
            else Log.Error("AI 助手处理失败", error);
            if (_closing || !ReferenceEquals(_agentRun, run)) return;
            if (!recorded) _agentMessages.Add(new(true, action?.Title ?? text));
            var timing = new LocalAgentTiming(Stopwatch.GetElapsedTime(run.StartedAt).TotalSeconds, recognitionSeconds: run.RecognitionSeconds);
            _agentMessages.Add(new(false, error is LocalAgentException ? error.Message : L($"处理失败：{error.Message}", $"Request failed: {error.Message}"), 0, true, run.Engine, timing));
            EndAgentRun(run);
            OpenAgentDock();
        }
        finally
        {
            if (!_closing) EndAgentRun(run);
            run.Cancel.Dispose();
        }
    }

    private void FinishAgentRun(AgentRun run, LocalAgentTarget target, LocalAgentTurnResult result, CaptureRegion region, IReadOnlyList<StructuredOcrBlock> blocks)
    {
        if (_closing || !ReferenceEquals(_agentRun, run)) return;
        var plan = CanvasAgentPlan.Parse(result.Text);
        var scale = Scale;
        var edits = CanvasAgentTools.Apply(plan.Actions, new(region.Width, region.Height, scale, _size * scale, _textSize * scale, blocks, (text, fontSize, anchor) =>
        {
            var bounds = CaptureTextLayout.Bounds(text, null, fontSize / scale, new CapturePoint(anchor.X / scale, anchor.Y / scale), region.Width / scale, region.Height / scale, editing: false);
            return new CaptureTextBounds(bounds.X * scale, bounds.Y * scale, bounds.Width * scale, bounds.Height * scale);
        }));
        // 处理期间用户可能调整过选区：结果按识别时的画面定位，再换算到现在的选区。
        var added = edits.Added.Select(annotation => region == _region ? annotation : CaptureDocument.Rebased(annotation, region, _region)).ToArray();
        _document.ApplyBatch(edits.ClearsPrevious ? _agentCreated : [], added);
        if (edits.ClearsPrevious) _agentCreated.Clear();
        foreach (var annotation in added) _agentCreated.Add(annotation.Id);
        Redraw();

        var applied = edits.AppliedCount;
        var timing = result.Timing.AddingRecognition(run.RecognitionSeconds);
        var reply = plan.Message.Length > 0 ? plan.Message
            : applied > 0 ? L($"已在画面上添加 {applied} 项标注。", $"Added {applied} annotation action(s) to the capture.")
            : edits.ClearsPrevious ? L("已清除之前由 AI 添加的标注。", "Cleared annotations previously added by AI.")
            : plan.Structured ? L("AI 没有给出可用的结果，请换个说法再试。", "The AI returned nothing usable. Try rephrasing.") : result.Text;
        // 模型声称打了码、实际一处都没画上时必须讲清楚，否则用户会以为敏感信息已经遮住。
        if (plan.Actions.Count > 0 && applied == 0 && !edits.ClearsPrevious)
            reply += "\n\n" + L("注意：画面上没有找到对应位置，没有添加任何标注，请手动处理。", "Note: no matching position was found on the capture, so nothing was added. Please annotate manually.");
        else if (applied < plan.Actions.Count(item => item.Tool != "clear_ai_annotations"))
            reply += "\n\n" + L("注意：有部分标注没有找到对应位置，请检查画面。", "Note: some annotations could not be placed. Please check the capture.");
        _agentMessages.Add(new(false, reply, applied, false, target.DisplayName, timing));
        var silent = _agentDock is null;
        var complete = applied > 0 && applied == plan.Actions.Count;
        EndAgentRun(run);
        if (!silent) return;
        if (complete) _hint.Text = L($"{target.DisplayName} 已完成 {applied} 项标注 · {timing.DetailedSummary}（Ctrl+Z 撤销）", $"{target.DisplayName} applied {applied} annotation action(s) · {timing.DetailedSummary} (Ctrl+Z to undo)");
        else OpenAgentDock();
    }

    /// <summary>
    /// 发给 AI 的画面与文字。用户已经打的马赛克会先画上去再识别和发送（mac 发送的是原图），
    /// 遮住的内容不会离开本机。
    /// </summary>
    private async Task<(byte[] Png, IReadOnlyList<StructuredOcrBlock> Blocks, bool Cached)> AgentSceneAsync(CaptureRegion region, CaptureAnnotation[] annotations, bool includeImage, CancellationToken cancel)
    {
        var masks = annotations.Where(annotation => annotation.Tool is CaptureTool.Mosaic or CaptureTool.Eraser).ToArray();
        var key = string.Join('|', masks.Select(mask => $"{mask.Id:N}{mask.Start}{mask.End}"));
        if (_agentScene is { } scene && scene.Region == region && scene.Masks == key) return (scene.Png, scene.Blocks, true);
        var frame = _frame;
        var png = await Task.Run(async () =>
        {
            var pixels = frame.CropPixels(region);
            if (masks.Length > 0) pixels = CaptureAnnotationRenderer.Render(pixels, region.Width, region.Height, masks);
            return await ScreenFrame.EncodeOpaquePngAsync(pixels, region.Width, region.Height);
        }, cancel);
        cancel.ThrowIfCancellationRequested();
        IReadOnlyList<StructuredOcrBlock> blocks = [];
        try { blocks = (await OcrService.RecognizeDetailedAsync(png)).Blocks; }
        // 没装识别语言包时仍可以只靠画面回答；两样都没有才算失败。
        catch (Exception error) when (includeImage) { Log.Warn($"AI 助手：文字识别失败，仅发送画面：{error.Message}"); }
        cancel.ThrowIfCancellationRequested();
        if (!_closing) _agentScene = (region, key, png, blocks);
        return (png, blocks, false);
    }

    private void OnAgentEvent(AgentRun run, LocalAgentStreamEvent item)
    {
        run.Accept(item);
        if (Interlocked.Exchange(ref run.RefreshPending, 1) != 0) return;
        DispatcherQueue.TryEnqueue(() =>
        {
            Interlocked.Exchange(ref run.RefreshPending, 0);
            if (!_closing && ReferenceEquals(_agentRun, run)) UpdateAgentProgress();
        });
    }

    private void CancelAgentRun(bool announce)
    {
        if (_agentRun is not { } run) return;
        run.Cancel.Cancel();
        if (announce) _agentMessages.Add(new(false, L("已停止这次处理。", "Stopped.")));
        EndAgentRun(run);
    }

    private void EndAgentRun(AgentRun run)
    {
        if (!ReferenceEquals(_agentRun, run)) return;
        _agentRun = null;
        _agentTicker?.Stop();
        UpdateAgentWorkingChrome();
        RefreshAgentDock();
    }

    /// <summary>重新框选或恢复历史选区时，上一张画面的对话和处理都作废。</summary>
    private void ResetAgent()
    {
        if (_agentRun is { } run) { run.Cancel.Cancel(); EndAgentRun(run); }
        HideAgentBubble();
        CloseAgentDock();
        _agentMessages.Clear();
        _agentCreated.Clear();
        _agentPrivacy = null;
        _agentScene = null;
        _agentDockManual = null;
    }

    /// <summary>关窗时调用：停掉进程、放掉截图数据和动画。</summary>
    private void DisposeAgent()
    {
        _agentRun?.Cancel.Cancel();
        _agentRun = null;
        _agentScene = null;
        _agentGlowStory?.Stop();
        _agentGlowStory = null;
        if (_agentGlow is { } glow) ElementCompositionPreview.SetElementChildVisual(glow, null);
        _agentDock = _agentBubble = _agentBadge = _agentGlow = null;
        _agentInput = null;
        _agentMessages.Clear();
    }

    /// <summary>AI 正在打码时先别导出，免得用户以为已经遮好。</summary>
    private bool AgentBlocksExport()
    {
        if (_agentRun?.Action?.Id != "redact") return false;
        _hint.Text = L("AI 正在打码，完成后再导出；按 Esc 可停止。", "AI is still redacting. Export when it finishes, or press Esc to stop.");
        return true;
    }

    // ───────────── 键盘 ─────────────

    /// <summary>返回 true 表示这次按键归助手（不一定已处理，例如留给输入框），截图快捷键不再响应。</summary>
    private bool HandleAgentKey(KeyRoutedEventArgs args, bool ctrl, bool alt, bool shift, bool windows)
    {
        if (_imageMode || !_locked) return false;
        if (args.Key == VirtualKey.K && ctrl && !alt && !shift && !windows)
        {
            args.Handled = true;
            if (!args.KeyStatus.WasKeyDown) ToggleAgentDock();
            return true;
        }
        if (_text.Visibility == Visibility.Visible) return false;
        if (args.Key == VirtualKey.Escape && (_agentDock is not null || _agentRun is not null))
        {
            if (_agentDock is not null && _agentComposing) return true; // 留给输入法取消组词
            args.Handled = true;
            if (args.KeyStatus.WasKeyDown) return true;
            // 先收起面板（处理继续），再按一次停止处理，最后才退出截图。
            if (_agentDock is not null) CloseAgentDock();
            else CancelAgentRun(announce: true);
            return true;
        }
        if (_agentDock is not { } dock || _root.XamlRoot is not { } root) return false;
        for (var element = FocusManager.GetFocusedElement(root) as DependencyObject; element is not null; element = VisualTreeHelper.GetParent(element))
        {
            if (!ReferenceEquals(element, dock)) continue;
            // 输入框空着时，Ctrl+Z / Ctrl+Y 直接撤销、重做画面上的标注。
            if (ctrl && !alt && args.Key is VirtualKey.Z or VirtualKey.Y && _agentInput is { Text.Length: 0, CanUndo: false })
            {
                args.Handled = true;
                if (args.Key == VirtualKey.Y || shift) _document.Redo(); else _document.Undo();
                Redraw();
            }
            return true;
        }
        // 面板已经打开、输入框还没拿到焦点：用户这时打的字不能落到截图快捷键上（例如 S 会切换成长截图）。
        if (_agentFocusPending && !ctrl && !alt && !windows)
        {
            args.Handled = true;
            TryFocusAgentInput();
            return true;
        }
        return false;
    }

    // ───────────── 处理中的光晕与徽章 ─────────────

    private void StartAgentTicker()
    {
        if (_agentTicker is null)
        {
            _agentTicker = new UiTimer(DispatcherQueue, TimeSpan.FromSeconds(1), () => { if (!_closing) UpdateAgentProgress(); }, repeating: true);
            _timers.Add(_agentTicker);
        }
        _agentTicker.Restart();
    }

    private void UpdateAgentProgress()
    {
        UpdateAgentLiveRow();
        UpdateAgentBadgeText();
    }

    private void UpdateAgentLiveRow()
    {
        if (_agentRun is not { } run || _agentLiveRow is null || _agentLiveStatus is null || _agentLiveTime is null || _agentLivePreview is null) return;
        var (status, preview) = run.Snapshot();
        _agentLiveStatus.Text = status;
        _agentLiveTime.Text = AgentElapsed(run);
        var shown = run.IsStructured ? "" : preview;
        if (_agentLivePreview.Text == shown) return;
        _agentLivePreview.Text = shown;
        _agentLivePreview.Visibility = shown.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        ScrollAgentToEnd();
    }

    private static string AgentElapsed(AgentRun run)
    {
        if (run.CallAt == 0) return $"{(int)Stopwatch.GetElapsedTime(run.StartedAt).TotalSeconds}s";
        var modelAt = Interlocked.Read(ref run.ModelAt);
        return LocalAgentTiming.Live(run.RecognitionSeconds + Stopwatch.GetElapsedTime(run.CallAt).TotalSeconds,
            modelAt == 0 ? null : Stopwatch.GetElapsedTime(run.CallAt, modelAt).TotalSeconds, run.IsCli, run.RecognitionSeconds);
    }

    private void UpdateAgentWorkingChrome()
    {
        if (_agentRun is null || !_locked)
        {
            _agentGlowStory?.Stop();
            _agentGlowStory = null;
            if (_agentGlow is { } glow)
            {
                ElementCompositionPreview.SetElementChildVisual(glow, null);
                _overlay.Children.Remove(glow);
                _agentGlow = null;
            }
        }
        else if (_agentGlow is null)
        {
            _agentGlow = new Grid { IsHitTestVisible = false };
            // 盖在选区边框之上、工具条和浮层之下。
            _overlay.Children.Insert(Math.Max(0, _overlay.Children.IndexOf(_toolbar)), _agentGlow);
            PlaceAgentGlow();
        }

        var showBadge = _agentRun is not null && _locked && _agentDock is null;
        if (!showBadge && _agentBadge is not null)
        {
            _overlay.Children.Remove(_agentBadge);
            _agentBadge = null;
        }
        else if (showBadge && _agentBadge is null)
        {
            _agentBadge = BuildAgentBadge();
            _overlay.Children.Add(_agentBadge);
            UpdateAgentBadgeText();
            PlaceAgentBadge();
        }
    }

    /// <summary>
    /// 三圈由内到外渐淡的描边代替模糊，再加一段沿边框流动的高光；都在合成线程上动，不占用界面线程。
    /// 系统关闭动画时只留静态描边。
    /// </summary>
    private void PlaceAgentGlow()
    {
        if (_agentGlow is not { } glow) return;
        var selection = AgentSelectionRect;
        var radius = _selection.RadiusX;
        if (glow.Children.Count > 0 && _agentGlowPlacement == (selection, radius)) return;
        _agentGlowPlacement = (selection, radius);
        glow.Width = selection.Width;
        glow.Height = selection.Height;
        Canvas.SetLeft(glow, selection.Left);
        Canvas.SetTop(glow, selection.Top);
        glow.Children.Clear();
        _agentGlowStory?.Stop();
        ElementCompositionPreview.SetElementChildVisual(glow, null);
        foreach (var (spread, opacity) in new[] { (6d, 0.10), (3.5, 0.20), (1, 0.55) })
        {
            glow.Children.Add(new Rectangle
            {
                Margin = new Thickness(-spread), RadiusX = radius + spread, RadiusY = radius + spread,
                Stroke = Palette.Brush(_palette.Accent, opacity), StrokeThickness = spread > 1 ? 3 : 2,
            });
        }
        if (!_animationsEnabled) return;

        var breathing = new DoubleAnimation { From = 0.55, To = 1, Duration = new Duration(TimeSpan.FromSeconds(1.2)), AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever, EasingFunction = new SineEase { EasingMode = EasingMode.EaseInOut } };
        Storyboard.SetTarget(breathing, glow);
        Storyboard.SetTargetProperty(breathing, "Opacity");
        _agentGlowStory = new Storyboard { Children = { breathing } };
        _agentGlowStory.Begin();

        const float thickness = 2.5f;
        var size = new Vector2((float)selection.Width, (float)selection.Height);
        var perimeter = 2 * (size.X + size.Y) / thickness; // 虚线长度以线宽为单位
        if (perimeter < 8) return;
        var compositor = ElementCompositionPreview.GetElementVisual(glow).Compositor;
        var geometry = compositor.CreateRoundedRectangleGeometry();
        geometry.Size = size;
        geometry.CornerRadius = new Vector2((float)radius);
        var shape = compositor.CreateSpriteShape(geometry);
        shape.StrokeBrush = compositor.CreateColorBrush(Palette.Alpha(Color.FromArgb(255, 255, 255, 255), _palette.IsDark ? 0.62 : 0.80));
        shape.StrokeThickness = thickness;
        shape.StrokeDashArray.Add(perimeter * 0.14f);
        shape.StrokeDashArray.Add(perimeter * 0.86f);
        var travel = compositor.CreateScalarKeyFrameAnimation();
        travel.InsertKeyFrame(0, perimeter);
        travel.InsertKeyFrame(1, 0, compositor.CreateLinearEasingFunction());
        travel.Duration = TimeSpan.FromSeconds(3.2);
        travel.IterationBehavior = Microsoft.UI.Composition.AnimationIterationBehavior.Forever;
        shape.StartAnimation("StrokeDashOffset", travel);
        var visual = compositor.CreateShapeVisual();
        visual.Size = size;
        visual.Shapes.Add(shape);
        ElementCompositionPreview.SetElementChildVisual(glow, visual);
    }

    private Grid BuildAgentBadge()
    {
        _agentBadgeText = _chrome.Text("", 11, _chrome.LabelColor);
        _agentBadgeTime = _chrome.Text("", 10.5, _chrome.LabelMuted, semibold: false);
        var body = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, Background = Palette.Brush(Color.FromArgb(0, 0, 0, 0)), Children = { AgentSpinner(12), _chrome.Text(SparkleGlyph, 11, _palette.Accent), _agentBadgeText, _agentBadgeTime } };
        body.Tapped += (_, args) => { args.Handled = true; OpenAgentDock(); };
        ToolTipService.SetToolTip(body, L("点击查看 AI 助手详情", "Click to open AI Assistant"));
        var stop = new Border { Width = 18, Height = 18, CornerRadius = new CornerRadius(_palette.CardCorner == 0 ? 0 : 9), Background = Palette.Brush(_chrome.ButtonFill), Child = Glyph(Icons.Close, 8, _chrome.LabelMuted) };
        stop.Tapped += (_, args) => { args.Handled = true; CancelAgentRun(announce: true); };
        var title = L("停止 AI 处理（Esc）", "Stop AI processing (Esc)");
        ToolTipService.SetToolTip(stop, title);
        AutomationProperties.SetName(stop, title);
        var badge = _chrome.Panel(new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Children = { body, stop } }, new Thickness(10, 3, 5, 3), radius: 12, fill: _chrome.SettingsFill);
        BlockCanvasInput(badge);
        badge.SizeChanged += (_, _) => PlaceAgentBadge();
        return badge;
    }

    private void UpdateAgentBadgeText()
    {
        if (_agentBadge is null || _agentRun is not { } run) return;
        _agentBadgeText.Text = run.CallAt == 0 ? L("正在识别文字", "Reading text")
            : !run.IsCli ? L($"{run.Engine} 处理中", $"{run.Engine} working")
            : Interlocked.Read(ref run.ModelAt) != 0 ? L($"{run.Engine} 思考中", $"{run.Engine} thinking")
            : L($"{run.Engine} 启动中", $"{run.Engine} launching");
        _agentBadgeTime.Text = $"{(int)Stopwatch.GetElapsedTime(run.StartedAt).TotalSeconds}s";
    }

    private void PlaceAgentBadge()
    {
        if (_agentBadge is not { ActualWidth: > 0 } badge) return;
        var obstacles = new List<CaptureToolbarRect>(2);
        if (_toolbarBounds is { } toolbar) obstacles.Add(toolbar);
        if (_sizeLabel is { Visibility: Visibility.Visible, ActualWidth: > 0 }) obstacles.Add(new(Canvas.GetLeft(_sizeLabel), Canvas.GetTop(_sizeLabel), _sizeLabel.ActualWidth, _sizeLabel.ActualHeight));
        var frame = CaptureAgentPlacement.WorkingBadge(AgentSelectionRect, 0, badge.ActualWidth, badge.ActualHeight, obstacles, _overlay.ActualWidth, _overlay.ActualHeight);
        Canvas.SetLeft(badge, frame.Left);
        Canvas.SetTop(badge, frame.Top);
    }

    /// <summary>选区、工具条移动后，助手的浮层一起跟上。</summary>
    private void PlaceAgentChrome()
    {
        PlaceAgentGlow();
        PlaceAgentBadge();
        PlaceAgentDock();
        PlaceAgentBubble();
    }
}
