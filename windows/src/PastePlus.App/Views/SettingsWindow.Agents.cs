using System.Diagnostics;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using PastePlus.App.Services;
using PastePlus.Core.Agents;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Services;
using PastePlus.Core.Settings;
using PastePlus.Native.Windowing;
using Windows.UI;
using static PastePlus.App.Views.PanelControls;
using Path = System.IO.Path;

namespace PastePlus.App.Views;

/// <summary>
/// 设置 › AI 与 Agent（Beta，对应 mac SettingsPanelView+Agents.swift）：默认引擎、外发目标、模型服务和自定义目标。
/// </summary>
public sealed partial class SettingsWindow
{
    private const string DefaultOutboundAgentId = "claude-desktop";

    private CancellationTokenSource? _agentsCts;
    private IReadOnlyList<AgentDescriptor> _agentsCli = [];
    private IReadOnlySet<string> _agentsInstalledIds = new HashSet<string>();
    private bool _agentsDetected;
    private string? _agentsModelsFor;
    private IReadOnlyList<LocalAgentModelOption> _agentsModels = [];
    private (string Text, Color Color)? _agentsTestStatus;
    private bool _agentsTesting;
    private IReadOnlyList<DiscoveredModelService> _agentsFoundServices = [];
    private string? _agentsScanStatus;
    private bool _agentsScanning;
    private ModelEndpointConfiguration? _agentsEditing;
    private bool _agentsAddingCustom;

    private void BuildAgents(StackPanel page)
    {
        var cts = _agentsCts = new CancellationTokenSource();
        _detachPage += () =>
        {
            _agentsCts = null;
            _agentsTesting = _agentsScanning = false;
            _agentsTestStatus = null;
            _agentsScanStatus = null;
            _agentsFoundServices = [];
            _agentsEditing = null;
            _agentsAddingCustom = false;
            cts.Cancel();
            cts.Dispose();
        };

        page.Children.Add(BuildAgentsBanner());

        var engineHost = new StackPanel();
        var outboundHost = new StackPanel();
        var servicesHost = new StackPanel();
        void RenderEngine() => Replace(engineHost, BuildEngineGroup(RenderEngine, cts.Token));
        void RenderOutbound() => Replace(outboundHost, BuildOutboundGroup());
        void RenderServices() => Replace(servicesHost, BuildModelServicesGroup(RenderServices, RenderEngine, cts.Token));
        RenderEngine();
        RenderOutbound();
        RenderServices();
        RegisterSearchTarget("agents_engine", engineHost);
        RegisterSearchTarget("agents_outbound", outboundHost);
        RegisterSearchTarget("agents_services", servicesHost);
        page.Children.Add(engineHost);
        page.Children.Add(outboundHost);
        page.Children.Add(servicesHost);

        page.Children.Add(BuildAdvancedDrawer(
            "agents",
            L("自定义目标、命令行与 MCP", "Custom targets, CLI & MCP"),
            _settings.Current.CustomAgentDescriptors.Count + (_settings.Current.EnableAgentCli ? 1 : 0),
            () =>
            {
                var advanced = new StackPanel { Spacing = 20 };
                var customHost = new StackPanel();
                void RenderCustom() => Replace(customHost, BuildCustomTargetsGroup(() => { RenderCustom(); RenderOutbound(); RenderEngine(); }));
                RenderCustom();
                RegisterSearchTarget("agents_custom", customHost);
                advanced.Children.Add(customHost);

                var inboundHost = new StackPanel();
                void RenderInbound((string Text, Color Color)? note) => Replace(inboundHost, BuildInboundGroup(RenderInbound, note));
                RenderInbound(null);
                RegisterSearchTarget("agents_inbound", inboundHost);
                advanced.Children.Add(inboundHost);
                return advanced;
            },
            out var expandAdvanced));
        _pendingFocusAdvanced = expandAdvanced;

        _ = DetectAgentsAsync(refresh: false, () => { RenderEngine(); RenderOutbound(); }, cts.Token);
    }

    private static void Replace(StackPanel host, UIElement content)
    {
        host.Children.Clear();
        host.Children.Add(content);
    }

    private Border BuildAgentsBanner()
    {
        var text = Label(L("Beta 功能，未主动调用时不会在后台运行。截图后按 Ctrl+K 打开 AI 助手。", "Beta feature. Nothing runs in the background until invoked. Press Ctrl+K while capturing to open the AI Assistant."), 11.5, _palette.TextSecondary);
        text.TextWrapping = TextWrapping.Wrap;
        var row = new Grid { ColumnSpacing = 10 };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.Children.Add(Label(ScreenshotWindow.SparkleGlyph, 13, _palette.Accent));
        Grid.SetColumn(text, 1);
        row.Children.Add(text);
        return new Border
        {
            Padding = new Thickness(14, 10, 14, 10),
            CornerRadius = new CornerRadius(_palette.CardCorner),
            Background = Palette.Brush(_palette.Accent, _palette.IsDark ? 0.12 : 0.08),
            BorderBrush = Palette.Brush(_palette.Accent, 0.28),
            BorderThickness = new Thickness(1),
            Child = row,
        };
    }

    /// <summary>一整行的说明文字，可带颜色（测试结果、扫描结果）。</summary>
    private Border NoteRow(string text, Color? color = null)
    {
        var label = Label(text, 11.5, color ?? _palette.TextMuted);
        label.TextWrapping = TextWrapping.Wrap;
        label.IsTextSelectionEnabled = true;
        return new Border { Padding = new Thickness(16, 9, 16, 9), Child = label };
    }

    private static StackPanel Buttons(params FrameworkElement[] items)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        foreach (var item in items) row.Children.Add(item);
        return row;
    }

    private Button WideChoice(string[] titles, int selected, Action<int> changed)
    {
        var button = Choice(titles, selected, changed);
        button.MaxWidth = 260;
        return button;
    }

    private async Task DetectAgentsAsync(bool refresh, Action rendered, CancellationToken cancel)
    {
        try
        {
            var settings = _settings.Current;
            _agentsCli = await LocalAgentRuntime.InstalledAsync(settings, refresh);
            if (_closed || cancel.IsCancellationRequested) return;
            _agentsDetected = true;
            rendered();
            _agentsInstalledIds = await DesktopAgentLocator.InstalledIdsAsync(AgentRegistry.MergedDescriptors(settings.CustomAgentDescriptors));
            if (_closed || cancel.IsCancellationRequested) return;
            rendered();
        }
        catch (Exception error) { Log.Error("检测 AI 应用失败", error); }
    }

    // ───────────── 默认引擎 ─────────────

    private StackPanel BuildEngineGroup(Action render, CancellationToken cancel)
    {
        var settings = _settings.Current;
        var targets = LocalAgentRuntime.Targets(settings, _agentsCli);
        var active = LocalAgentRuntime.DefaultTarget(settings, targets);
        var rows = new List<FrameworkElement>();
        if (active is null)
        {
            rows.Add(Row(L("默认引擎", "Default Engine"),
                _agentsDetected
                    ? L("没有找到 Claude Code、Codex、Antigravity 等命令行工具，可安装后重新检测，或在下方添加模型服务。", "No Claude Code, Codex or Antigravity CLI found. Install one and rescan, or add a model service below.")
                    : L("正在检测本机的命令行工具…", "Looking for local CLIs…"),
                ActionButton(L("重新检测", "Rescan"), accent: false, () => { _agentsDetected = false; render(); _ = DetectAgentsAsync(refresh: true, render, cancel); })));
        }
        else
        {
            var picker = WideChoice([.. targets.Select(target => $"{target.DisplayName} · {target.Subtitle}")], Math.Max(0, targets.ToList().FindIndex(target => target.Id == active.Id)), index =>
            {
                _agentsTestStatus = null;
                _settings.Update(current => current with { ActiveAgentProviderID = targets[index].Id });
                render();
            });
            AutomationProperties.SetName(picker, L("默认引擎", "Default Engine"));
            var test = ActionButton(_agentsTesting ? L("测试中…", "Testing…") : L("测试", "Test"), accent: false, () => _ = TestEngineAsync(active, render, cancel));
            test.IsEnabled = !_agentsTesting;
            rows.Add(Row(L("默认引擎", "Default Engine"), L("用于截图 AI 助手", "Used by the screenshot AI Assistant"), Buttons(picker, test)));

            if (active.Cli is { } agent && active.DefaultPreference(settings) is { } preference)
            {
                rows.Add(Row(L("默认模型", "Default Model"), L("可在 AI 助手中临时切换", "Can be switched per capture in the AI Assistant"), BuildModelPicker(agent, preference, render)));
                if (active.SupportsEffort)
                {
                    string[] efforts = ["", .. LocalAgentCliPreference.Efforts];
                    rows.Add(Row(L("思考强度", "Reasoning Effort"), L("默认「低」，复杂问题可在助手中临时调高", "Defaults to Low; raise it in the assistant for harder questions"),
                        WideChoice([.. efforts.Select(LocalAgentCliPreference.EffortTitle)], Array.IndexOf(efforts, preference.Effort),
                            index => LocalAgentRuntime.SavePreference(_settings, new(agent.Id, LocalAgentCliPreference.For(agent.Id, _settings.Current.LocalAgentCliPreferences).Model, efforts[index])))));
                }
                _ = LoadEngineModelsAsync(agent, render, cancel);
            }
            if (_agentsTestStatus is { } status) rows.Add(NoteRow(status.Text, status.Color));
        }
        rows.Add(Row(L("默认附带截图画面", "Include Screenshot Image"), L("关闭后只发送识别出的文字和位置", "When off, only recognized text and positions are sent"),
            Toggle(settings.SendImageToAgent, on => _settings.Update(current => current with { SendImageToAgent = on }))));
        return GroupWithHelp(L("AI 引擎", "AI Engine"),
            L("直接调用本机已登录的命令行工具，或使用下方添加的模型服务。截图翻译也可以改用这些引擎，在「截图 › OCR 翻译服务」中选择。", "Uses signed-in local CLIs directly, or the model services below. OCR translation can use the same engines; choose one in Screenshot › OCR Translation Service."),
            null, [.. rows]);
    }

    private FrameworkElement BuildModelPicker(AgentDescriptor agent, LocalAgentCliPreference preference, Action render)
    {
        void Save(string model) => LocalAgentRuntime.SavePreference(_settings, new(agent.Id, model, LocalAgentCliPreference.For(agent.Id, _settings.Current.LocalAgentCliPreferences).Effort));
        var options = _agentsModelsFor == agent.Id ? _agentsModels : [];
        if (options.Count == 0 && LocalAgentCli.ModelListArguments(agent.Id) is null && agent.Id != "claude-code-cli")
        {
            // Gemini / OpenCode 没有可用的查询命令，手动填写。
            var input = new TextBox { Width = 220, Text = preference.Model, PlaceholderText = LocalAgentCliPreference.FollowCliTitle };
            input.LostFocus += (_, _) =>
            {
                if (input.Text.Trim() == preference.Model) return;
                Save(input.Text);
                render();
            };
            return input;
        }
        var choices = LocalAgentCliPreference.ModelChoices(preference.Model, options);
        return WideChoice([LocalAgentCliPreference.FollowCliTitle, .. choices.Select(option => option.DisplayName)],
            preference.Model.Length == 0 ? 0 : choices.ToList().FindIndex(option => option.Id == preference.Model) + 1,
            index => Save(index == 0 ? "" : choices[index - 1].Id));
    }

    private async Task LoadEngineModelsAsync(AgentDescriptor agent, Action render, CancellationToken cancel)
    {
        if (_agentsModelsFor == agent.Id) return;
        _agentsModelsFor = agent.Id;
        _agentsModels = [];
        var options = await LocalAgentRuntime.ModelsAsync(agent);
        if (_closed || cancel.IsCancellationRequested || _agentsModelsFor != agent.Id)
        {
            if (_agentsModelsFor == agent.Id) _agentsModelsFor = null;
            return;
        }
        _agentsModels = options;
        LocalAgentRuntime.ApplySuggestedModel(_settings, agent.Id, options);
        if (options.Count > 0) render();
    }

    private async Task TestEngineAsync(LocalAgentTarget target, Action render, CancellationToken cancel)
    {
        if (_agentsTesting) return;
        _agentsTesting = true;
        _agentsTestStatus = (L($"正在测试 {target.DisplayName}，首次启动可能需要十几秒…", $"Testing {target.DisplayName}. The first launch may take a while…"), _palette.TextSecondary);
        render();
        try
        {
            var request = new LocalAgentTurnRequest("You are a connectivity check. Do not use any tools.", "Reply with exactly: OK", null, TimeSpan.FromSeconds(60)).With(target.DefaultPreference(_settings.Current));
            var result = await LocalAgentRuntime.RunAsync(target, request, null, cancel);
            _agentsTestStatus = (L($"{target.DisplayName} 可用 · {result.Timing.DetailedSummary}", $"{target.DisplayName} is ready · {result.Timing.DetailedSummary}"), _palette.Success);
        }
        catch (OperationCanceledException) when (cancel.IsCancellationRequested) { return; }
        catch (Exception error)
        {
            if (error is not LocalAgentException) Log.Error("测试 AI 引擎失败", error);
            _agentsTestStatus = (error.Message, _palette.Warning);
        }
        if (_closed || cancel.IsCancellationRequested) return;
        _agentsTesting = false;
        render();
    }

    // ───────────── 外发目标 ─────────────

    private StackPanel BuildOutboundGroup()
    {
        var settings = _settings.Current;
        var agents = AgentRegistry.MergedDescriptors(settings.CustomAgentDescriptors).OrderByDescending(agent => _agentsInstalledIds.Contains(agent.Id)).ToArray();
        int[] edges = [1200, 1600, 2400, 4096];
        return GroupWithHelp(L("外发到 AI 应用", "Send to AI Apps"),
            L("从历史卡片、钉图或快速操作把内容发到桌面 AI 应用；命令行工具则复制文件引用路径。", "Send items from history, pins or quick actions to desktop AI apps; for CLIs, a file reference is copied."),
            null,
            Row(L("默认目标", "Default Target"), L("「发送到 AI」的首选项，已安装的排在前面", "First choice for Send to AI; installed apps are listed first"),
                WideChoice([.. agents.Select(agent => _agentsInstalledIds.Contains(agent.Id) ? $"{agent.DisplayName} · {L("已安装", "Installed")}" : agent.DisplayName)],
                    Math.Max(0, Array.FindIndex(agents, agent => agent.Id == settings.PreferredOutboundAgentID)),
                    index => _settings.Update(current => current with { PreferredOutboundAgentID = agents[index].Id }))),
            Row(L("图片长边上限", "Max Image Edge"), L("发送前等比缩小，节省 Token；AI 助手同样适用", "Downscales images before sending to save tokens; also applies to the AI Assistant"),
                Choice([.. edges.Select(edge => $"{edge} px")], Array.IndexOf(edges, edges.MinBy(edge => Math.Abs(edge - settings.AgentImageMaxPixelEdge))),
                    index => _settings.Update(current => current with { AgentImageMaxPixelEdge = edges[index] }))));
    }

    // ───────────── 模型服务 ─────────────

    private StackPanel BuildModelServicesGroup(Action render, Action renderEngine, CancellationToken cancel)
    {
        var settings = _settings.Current;
        var add = ActionButton(L("添加服务", "Add Service"), accent: false, () => { });
        var menu = new MenuFlyout();
        void AddPreset(string title, Func<ModelEndpointConfiguration> create)
        {
            var item = new MenuFlyoutItem { Text = title };
            item.Click += (_, _) => { _agentsEditing = create(); render(); };
            menu.Items.Add(item);
        }
        static string NewId(string prefix) => $"{prefix}-{Guid.NewGuid().ToString("N")[..6]}";
        foreach (var preset in ModelEndpointPolicy.BuiltInPresets)
            AddPreset(preset.Name, () => new(NewId(preset.Id), preset.Name, preset.BaseUrl, preset.DefaultModel, preset.ProtocolKind));
        menu.Items.Add(new MenuFlyoutSeparator());
        AddPreset(L("自定义服务…", "Custom Service…"), () => new(NewId("custom"), "", "https://", ""));
        add.Flyout = menu;
        var scan = ActionButton(_agentsScanning ? L("扫描中…", "Scanning…") : L("扫描本机", "Scan Local"), accent: false, () => _ = ScanServicesAsync(render, cancel));
        scan.IsEnabled = !_agentsScanning && _agentsEditing is null;

        var rows = new List<FrameworkElement>
        {
            Row(L("模型服务", "Model Services"), L("扫描本机的 Ollama / LM Studio，或添加兼容接口", "Scan local Ollama / LM Studio, or add a compatible API"), Buttons(add, scan)),
        };
        if (_agentsScanStatus is { } scanned) rows.Add(NoteRow(scanned));
        foreach (var service in _agentsFoundServices)
        {
            rows.Add(Row(service.Preset.Name,
                service.Models.Count == 0 ? L("服务正在运行，但没有列出模型", "Service is running but lists no models") : L($"发现 {service.Models.Count} 个模型（{service.Models[0]}）", $"Found {service.Models.Count} model(s) ({service.Models[0]})"),
                ActionButton(L("接入并使用", "Use"), accent: true, () =>
                {
                    SaveService(new($"local-{service.Preset.Id}", service.Preset.Name, service.Preset.BaseUrl, service.Models.FirstOrDefault() ?? ""), "", activate: true);
                    _agentsFoundServices = [.. _agentsFoundServices.Where(item => item != service)];
                    render();
                    renderEngine();
                })));
        }
        foreach (var endpoint in settings.AgentEndpoints)
        {
            var isActive = settings.ActiveAgentProviderID == endpoint.Id;
            var remove = IconButton(_palette, Icons.Delete, L($"删除模型服务：{endpoint.Name}", $"Delete service: {endpoint.Name}"), () =>
            {
                if (!MessageBoxes.Confirm(Hwnd, L("删除模型服务", "Delete Model Service"), L($"删除「{endpoint.Name}」和保存在本机的 API Key？", $"Delete \"{endpoint.Name}\" and its stored API key?"))) return;
                AgentCredentialStore.Remove(endpoint);
                _settings.Update(current => current with
                {
                    AgentEndpoints = [.. current.AgentEndpoints.Where(item => item.Id != endpoint.Id)],
                    ActiveAgentProviderID = current.ActiveAgentProviderID == endpoint.Id ? "" : current.ActiveAgentProviderID,
                    ScreenshotTranslationProviderID = current.ScreenshotTranslationProviderID == endpoint.Id ? "" : current.ScreenshotTranslationProviderID,
                });
                render();
                renderEngine();
            });
            AutomationProperties.SetName(remove, L($"删除模型服务：{endpoint.Name}", $"Delete service: {endpoint.Name}"));
            var use = ActionButton(isActive ? L("默认", "Default") : L("设为默认", "Use"), accent: false, () =>
            {
                _settings.Update(current => current with { ActiveAgentProviderID = endpoint.Id });
                render();
                renderEngine();
            });
            use.IsEnabled = !isActive;
            rows.Add(Row(endpoint.Name, $"{(endpoint.ModelIdentifier.Length == 0 ? L("还没有填写模型名称", "Missing model name") : endpoint.ModelIdentifier)} · {endpoint.BaseUrl}",
                Buttons(use, ActionButton(L("编辑", "Edit"), accent: false, () => { _agentsEditing = endpoint; render(); }), remove)));
        }
        if (_agentsEditing is { } editing) rows.Add(BuildServiceEditor(editing, render, renderEngine, cancel));
        else if (settings.AgentEndpoints.Count == 0 && _agentsFoundServices.Count == 0 && _agentsScanStatus is null)
            rows.Add(NoteRow(L("还没有添加模型服务；有已登录的命令行工具时可以不加。", "No model service yet. Not needed if you already use a signed-in CLI.")));
        return GroupWithHelp(L("模型服务", "Model Services"),
            L("连接本机 Ollama / LM Studio，或 OpenAI 兼容、Anthropic 接口。API Key 保存在 Windows 凭据库，不写入设置文件。", "Connect local Ollama / LM Studio, or OpenAI-compatible and Anthropic APIs. API keys are stored in Windows Credential Manager, not in the settings file."),
            null, [.. rows]);
    }

    private void SaveService(ModelEndpointConfiguration service, string secret, bool activate)
    {
        if (secret.Length > 0) AgentCredentialStore.Save(service, secret);
        _settings.Update(current =>
        {
            var list = current.AgentEndpoints.ToList();
            var index = list.FindIndex(item => item.Id == service.Id);
            if (index >= 0) list[index] = service; else list.Add(service);
            return current with { AgentEndpoints = list, ActiveAgentProviderID = activate ? service.Id : current.ActiveAgentProviderID };
        });
    }

    private async Task ScanServicesAsync(Action render, CancellationToken cancel)
    {
        if (_agentsScanning) return;
        _agentsScanning = true;
        _agentsScanStatus = null;
        render();
        IReadOnlyList<DiscoveredModelService> found = [];
        try { found = await ModelChatClient.ScanLocalAsync(cancel); }
        catch (OperationCanceledException) { return; }
        catch (Exception error) { Log.Error("扫描本机模型服务失败", error); }
        if (_closed || cancel.IsCancellationRequested) return;
        _agentsScanning = false;
        var known = _settings.Current.AgentEndpoints.Select(item => item.Id).ToHashSet(StringComparer.Ordinal);
        _agentsFoundServices = [.. found.Where(item => !known.Contains($"local-{item.Preset.Id}"))];
        if (found.Count == 0) _agentsScanStatus = L("没有找到正在运行的 Ollama 或 LM Studio。请先启动它，并在 LM Studio 中打开本地服务器。", "No running Ollama or LM Studio found. Start it first, and enable the local server in LM Studio.");
        else if (_agentsFoundServices.Count == 0) _agentsScanStatus = L("找到的本机服务都已添加。", "All detected local services are already added.");
        // 正在填写表单时不重建这一组，否则会丢掉没保存的内容；表单关闭时自然会刷新。
        if (_agentsEditing is null) render();
    }

    private StackPanel BuildServiceEditor(ModelEndpointConfiguration editing, Action render, Action renderEngine, CancellationToken cancel)
    {
        var name = new TextBox { Header = L("名称", "Name"), Text = editing.Name, PlaceholderText = "OpenAI" };
        var protocol = editing.ProtocolKind == ModelProtocolKind.AnthropicMessages ? 1 : 0;
        var protocolRow = Segmented([L("OpenAI 兼容", "OpenAI-Compatible"), "Anthropic"], protocol, index => protocol = index);
        var url = new TextBox { Header = L("接口地址", "API Base URL"), Text = editing.BaseUrl, PlaceholderText = "https://api.openai.com/v1" };
        var model = new TextBox { Header = L("模型名称（必填）", "Model Name (required)"), Text = editing.ModelIdentifier, PlaceholderText = "gpt-6-luna" };
        var key = new PasswordBox { Header = "API Key", PlaceholderText = AgentCredentialStore.Load(editing) is null ? L("本机服务可以留空", "Optional for local services") : L("已保存（留空沿用）", "Saved (leave blank to keep)") };
        // null 表示没试过，助手会先带图、被拒后改发文字。
        var vision = editing.SupportsVision != false;
        var visionRow = new Grid();
        visionRow.Children.Add(Row(L("模型支持图片", "Model Accepts Images"), null, Toggle(vision, on => vision = on), help: L("纯文本模型请关闭，只发送识别出的文字。", "Turn off for text-only models; only recognized text is sent.")));
        ((Grid)visionRow.Children[0]).Padding = new Thickness(0, 4, 0, 4);
        var status = Label("", 11.5, _palette.TextMuted);
        status.TextWrapping = TextWrapping.Wrap;
        status.Visibility = Visibility.Collapsed;
        void Show(string text, Color color)
        {
            status.Text = text;
            status.Foreground = Palette.Brush(color);
            status.Visibility = Visibility.Visible;
        }
        ModelEndpointConfiguration? Draft()
        {
            var kind = protocol == 1 ? ModelProtocolKind.AnthropicMessages : ModelProtocolKind.OpenAICompatible;
            if (!ModelEndpointPolicy.TryNormalize(url.Text, kind, out var uri, out var problem) || uri is null)
            {
                Show(problem ?? L("请输入有效的服务地址。", "Enter a valid service URL."), _palette.Warning);
                return null;
            }
            return editing with { Name = name.Text.Trim() is { Length: > 0 } title ? title : uri.Host, BaseUrl = url.Text.Trim(), ModelIdentifier = model.Text.Trim(), ProtocolKind = kind, SupportsVision = vision ? editing.SupportsVision == true ? true : null : false };
        }

        Button fetch = null!;
        fetch = ActionButton(L("获取模型并测试", "Fetch Models & Test"), accent: false, async () =>
        {
            if (Draft() is not { } draft) return;
            fetch.IsEnabled = false;
            Show(L("正在连接…", "Connecting…"), _palette.TextSecondary);
            var secret = key.Password.Trim() is { Length: > 0 } typed ? typed : null;
            try
            {
                var models = await ModelChatClient.ModelsAsync(draft, cancel, secret);
                if (_closed || cancel.IsCancellationRequested) return;
                if (models.Count > 0 && draft.ModelIdentifier.Length == 0) draft = draft with { ModelIdentifier = model.Text = models[0] };
                if (models.Count > 0) AttachModelMenu(model, models);
                if (draft.ModelIdentifier.Length == 0) { Show(L("连接成功，但没有返回模型列表，请手动填写模型名称。", "Connected, but no models were listed. Enter a model name."), _palette.Warning); return; }
                var started = Stopwatch.GetTimestamp();
                await ModelChatClient.CompleteAsync(draft, "", "Reply with exactly: OK", null, TimeSpan.FromSeconds(45), cancel, secret);
                if (_closed || cancel.IsCancellationRequested) return;
                Show(L($"连接成功，{draft.ModelIdentifier} 可用（{Stopwatch.GetElapsedTime(started).TotalSeconds:0.0}s），共 {models.Count} 个模型。", $"Connected. {draft.ModelIdentifier} is ready ({Stopwatch.GetElapsedTime(started).TotalSeconds:0.0}s), {models.Count} model(s) available."), _palette.Success);
            }
            catch (OperationCanceledException) { }
            catch (Exception error)
            {
                if (_closed || cancel.IsCancellationRequested) return;
                if (error is not LocalAgentException) Log.Error("测试模型服务失败", error);
                Show(error.Message, _palette.Warning);
            }
            finally { if (!_closed) fetch.IsEnabled = true; }
        });
        var save = ActionButton(L("保存", "Save"), accent: true, () =>
        {
            if (Draft() is not { } draft) return;
            if (draft.ModelIdentifier.Length == 0) { Show(L("请填写模型名称，或点「获取模型并测试」。", "Enter a model name, or click Fetch Models & Test."), _palette.Warning); return; }
            try { SaveService(draft, key.Password.Trim(), activate: _settings.Current.ActiveAgentProviderID.Length == 0 && _agentsCli.Count == 0); }
            catch (Exception error)
            {
                Log.Error("保存模型服务失败", error);
                Show(L($"保存密钥失败：{error.Message}", $"Failed to save the API key: {error.Message}"), _palette.Danger);
                return;
            }
            _agentsEditing = null;
            render();
            renderEngine();
        });
        var cancelButton = ActionButton(L("取消", "Cancel"), accent: false, () => { _agentsEditing = null; render(); });
        var actions = new Grid();
        actions.Children.Add(fetch);
        fetch.HorizontalAlignment = HorizontalAlignment.Left;
        var right = Buttons(cancelButton, save);
        right.HorizontalAlignment = HorizontalAlignment.Right;
        actions.Children.Add(right);
        return new StackPanel
        {
            Padding = new Thickness(16, 12, 16, 12), Spacing = 10,
            Children = { Label(L("配置模型服务", "Configure Model Service"), 12.5, _palette.TextPrimary, FontWeights.SemiBold), name, protocolRow, url, model, key, visionRow, status, actions },
        };
    }

    /// <summary>取到模型列表后，输入框旁不再加按钮，点击输入框直接弹出可选项；仍可手动输入。</summary>
    private static void AttachModelMenu(TextBox model, IReadOnlyList<string> models)
    {
        var menu = new MenuFlyout { Placement = Microsoft.UI.Xaml.Controls.Primitives.FlyoutPlacementMode.BottomEdgeAlignedLeft };
        foreach (var id in models.Take(80))
        {
            var item = new MenuFlyoutItem { Text = id };
            item.Click += (_, _) => model.Text = id;
            menu.Items.Add(item);
        }
        menu.ShowAt(model);
    }

    // ───────────── 命令行与 MCP ─────────────

    private StackPanel BuildInboundGroup(Action<(string Text, Color Color)?> render, (string Text, Color Color)? note)
    {
        var enabled = _settings.Current.EnableAgentCli;
        var executable = Environment.ProcessPath!;
        void Try(Action action, string success)
        {
            try
            {
                action();
                render((success, _palette.Success));
            }
            catch (Exception error)
            {
                Log.Error("设置命令行工具失败", error);
                render((error.Message, _palette.Warning));
            }
        }
        var state = AgentShimInstaller.Current();
        var install = ActionButton(state switch
        {
            AgentShimInstaller.State.Installed => L("移除", "Remove"),
            AgentShimInstaller.State.Outdated => L("更新", "Update"),
            _ => L("安装", "Install"),
        }, accent: state == AgentShimInstaller.State.Outdated, () =>
        {
            if (state == AgentShimInstaller.State.Installed) Try(AgentShimInstaller.Remove, L("已移除 pasteplus 命令。", "Removed the pasteplus command."));
            else Try(AgentShimInstaller.Install, L("已安装。重新打开终端后即可使用 pasteplus 命令。", "Installed. Reopen your terminal to use the pasteplus command."));
        });
        void Copy(string text, string message) => Try(() =>
        {
            var package = new Windows.ApplicationModel.DataTransfer.DataPackage();
            package.SetText(text);
            Windows.ApplicationModel.DataTransfer.Clipboard.SetContent(package);
        }, message);

        var rows = new List<FrameworkElement>
        {
            Row(L("允许外部 Agent 调用", "Allow External Agents"),
                enabled ? L("已开启，仅限当前 Windows 用户", "On, current Windows user only") : L("已关闭", "Off"),
                Toggle(enabled, on =>
                {
                    _settings.Update(current => current with { EnableAgentCli = on });
                    render(null);
                }),
                help: L("开启后，Claude Code、Codex、Cursor 等可以搜索和读取剪贴板历史、写入剪贴板、截取窗口和标注图片。只给你信任的 Agent 配置。", "Lets Claude Code, Codex, Cursor and others search and read clipboard history, write the clipboard, capture windows and annotate images. Only configure agents you trust.")),
            Row(L("MCP 配置", "MCP Configuration"), L("复制后粘贴到 Claude、Cursor 等客户端的 MCP 设置", "Copy into the MCP settings of Claude, Cursor and others"),
                ActionButton(L("复制", "Copy"), accent: false, () => Copy(AgentShim.McpConfiguration(executable), L("已复制 MCP 配置。", "MCP configuration copied.")))),
            Row(L("pasteplus 命令", "pasteplus Command"), state switch
            {
                AgentShimInstaller.State.Installed => L("已安装，可在终端运行 pasteplus --help", "Installed. Run pasteplus --help in a terminal"),
                AgentShimInstaller.State.Outdated => L("PastePlus 的位置变了，需要更新", "PastePlus has moved; an update is needed"),
                _ => L("在终端里使用 PastePlus，安装时会加入当前用户的 PATH", "Use PastePlus in a terminal; installing adds it to your user PATH"),
            }, install),
            Row(L("Agent 使用说明", "Agent Skill Guide"), L("复制一段说明给 Agent，让它知道有哪些命令", "Copy a guide that tells an agent which commands exist"),
                ActionButton(L("复制", "Copy"), accent: false, () => Copy(AgentShim.SkillGuide(executable), L("已复制使用说明。", "Skill guide copied.")))),
        };
        if (note is { } message) rows.Add(NoteRow(message.Text, message.Color));
        return GroupWithHelp(L("命令行与 MCP", "CLI & MCP"), L("默认关闭。通过仅限当前用户的本机管道通信，不开放网络端口。", "Off by default. Uses a local pipe restricted to the current user; no network port is opened."), null, [.. rows]);
    }

    // ───────────── 自定义目标 ─────────────

    private StackPanel BuildCustomTargetsGroup(Action render)
    {
        var custom = _settings.Current.CustomAgentDescriptors;
        var rows = new List<FrameworkElement>
        {
            Row(L("自定义目标", "Custom Targets"),
                custom.Count == 0 ? L("选择一个程序，或填写命令行工具的命令名", "Pick a program, or enter a CLI command name") : L($"已添加 {custom.Count} 项", $"{custom.Count} added"),
                ActionButton(_agentsAddingCustom ? L("收起", "Hide") : L("添加…", "Add…"), accent: false, () => { _agentsAddingCustom = !_agentsAddingCustom; render(); })),
        };
        if (_agentsAddingCustom) rows.Add(BuildCustomTargetEditor(render));
        foreach (var agent in custom)
        {
            var remove = IconButton(_palette, Icons.Delete, L($"移除：{agent.DisplayName}", $"Remove: {agent.DisplayName}"), () =>
            {
                _settings.Update(current => current with
                {
                    CustomAgentDescriptors = [.. current.CustomAgentDescriptors.Where(item => item.Id != agent.Id)],
                    PreferredOutboundAgentID = current.PreferredOutboundAgentID == agent.Id ? DefaultOutboundAgentId : current.PreferredOutboundAgentID,
                });
                render();
            });
            AutomationProperties.SetName(remove, L($"移除：{agent.DisplayName}", $"Remove: {agent.DisplayName}"));
            var summary = string.Join(" · ", new[] { agent.WindowsExecutableHints.FirstOrDefault(), agent.CliCommandNames.FirstOrDefault() is { } command ? $"CLI: {command}" : null }.OfType<string>());
            rows.Add(Row(agent.DisplayName, summary.Length == 0 ? null : summary, remove));
        }
        return GroupWithHelp(L("自定义目标", "Custom Targets"), L("添加内置列表以外的桌面 AI 应用或命令行工具，用于「发送到 AI」。", "Add desktop AI apps or CLIs not in the built-in list, for Send to AI."), null, [.. rows]);
    }

    private StackPanel BuildCustomTargetEditor(Action render)
    {
        var name = new TextBox { Header = L("显示名称", "Display Name"), PlaceholderText = "Perplexity" };
        var program = new TextBox { Header = L("程序（.exe）", "Program (.exe)"), PlaceholderText = @"C:\…\Perplexity.exe" };
        var command = new TextBox { Header = L("命令行命令名（可选）", "CLI Command (optional)"), PlaceholderText = "mycli" };
        var status = Label("", 11.5, _palette.Warning);
        status.TextWrapping = TextWrapping.Wrap;
        status.Visibility = Visibility.Collapsed;
        var choose = ActionButton(L("选择程序…", "Choose…"), accent: false, () =>
        {
            try
            {
                var path = OpenFileDialog.Choose(Hwnd, L("选择 AI 应用", "Choose AI Application"), [(L("程序", "Programs"), "*.exe")], Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles));
                if (path is null) return;
                program.Text = path;
                if (name.Text.Trim().Length > 0) return;
                var title = FileVersionInfo.GetVersionInfo(path).ProductName?.Trim();
                name.Text = string.IsNullOrEmpty(title) ? Path.GetFileNameWithoutExtension(path) : title;
            }
            catch (Exception error) { Log.Error("选择 AI 应用失败", error); }
        });
        choose.VerticalAlignment = VerticalAlignment.Bottom;
        var programRow = new Grid { ColumnSpacing = 8 };
        programRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        programRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        programRow.Children.Add(program);
        Grid.SetColumn(choose, 1);
        programRow.Children.Add(choose);
        AgentPathReferenceStyle[] styles = [AgentPathReferenceStyle.AtPrefix, AgentPathReferenceStyle.PlainQuotedPath, AgentPathReferenceStyle.MarkdownImage];
        var style = 0;
        var save = ActionButton(L("保存", "Save"), accent: true, () =>
        {
            var title = name.Text.Trim();
            var executable = program.Text.Trim().Trim('"');
            var cli = command.Text.Trim();
            string? problem = title.Length == 0 ? L("请填写显示名称。", "Enter a display name.")
                : executable.Length == 0 && cli.Length == 0 ? L("请选择程序，或填写命令名。", "Choose a program or enter a command name.")
                : executable.Length > 0 && !executable.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) ? L("程序需要是 .exe 文件。", "The program must be an .exe file.")
                : null;
            if (problem is not null)
            {
                status.Text = problem;
                status.Visibility = Visibility.Visible;
                return;
            }
            var capabilities = (executable.Length > 0 ? AgentCapabilities.AcceptsImagePaste | AgentCapabilities.AcceptsTextPaste : 0) | (cli.Length > 0 ? AgentCapabilities.AcceptsCliPathReference : 0);
            var agent = new AgentDescriptor($"custom-{Guid.NewGuid().ToString("N")[..8]}", title, [], [], executable.Length > 0 ? [executable] : [], cli.Length > 0 ? [cli] : [], capabilities, styles[style]);
            _settings.Update(current => current with { CustomAgentDescriptors = [.. current.CustomAgentDescriptors, agent], PreferredOutboundAgentID = agent.Id });
            _agentsAddingCustom = false;
            render();
        });
        save.HorizontalAlignment = HorizontalAlignment.Right;
        var format = Row(L("命令行引用格式", "CLI Path Format"), null, Choice(["@path", L("带引号路径", "Quoted path"), "Markdown ![](path)"], 0, index => style = index));
        format.Padding = new Thickness(0, 2, 0, 2);
        return new StackPanel { Padding = new Thickness(16, 12, 16, 12), Spacing = 10, Children = { name, programRow, command, format, status, save } };
    }
}
