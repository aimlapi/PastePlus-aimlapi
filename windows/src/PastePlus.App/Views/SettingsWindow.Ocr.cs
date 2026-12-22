using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using PastePlus.App.Services;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Settings;
using PastePlus.Core.Storage;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

public sealed partial class SettingsWindow
{
    private readonly record struct OcrPackStatus(
        OcrModelVariant Variant,
        bool RuntimeInstalled,
        bool ModelsInstalled,
        long DirectoryBytes,
        OcrEngineKind EffectiveEngine);

    /// <summary>当前这一分区；换引擎/档位或装完模型后就地替换它，不必整页重建。</summary>
    private StackPanel? _ocrGroup;
    private OcrPackStatus? _ocrStatus;
    private int _ocrStatusGeneration;
    private CancellationTokenSource? _ocrDownloadCts;
    private CancellationTokenSource? _translationCts;
    private bool _ocrBusy;
    private string? _ocrProgressText;
    private string? _ocrErrorText;
    private TextBlock? _ocrProgressLabel;

    /// <summary>
    /// 「文字识别」分区：默认仍是 Windows 自带 OCR，离线 PP-OCRv6 属于可选下载（仅 Windows x64）。
    /// </summary>
    /// <remarks>
    /// 磁盘状态（是否安装、占用空间）一律在后台线程计算，不在 UI 线程同步扫盘；
    /// 选中「Windows 自带」时收敛离线选项，避免截图页平铺冗余控件。
    /// </remarks>
    private FrameworkElement BuildOcrGroup()
    {
        _detachPage += DetachOcrSection;
        var group = RenderOcrGroup();
        ScheduleOcrStatusRefresh();
        return group;
    }

    private void DetachOcrSection()
    {
        _ocrStatusGeneration++;
        CancelOcrDownload();
        _ocrGroup = null;
        _ocrProgressLabel = null;
    }

    private StackPanel RenderOcrGroup()
    {
        var current = _settings.Current;
        var supported = OcrService.IsSupportedArchitecture;
        var engineOffline = supported && current.OcrEnginePreference == OcrEngineKind.PpOcrV6;
        var status = _ocrStatus is { } cached && cached.Variant == current.OcrModelVariant ? cached : (OcrPackStatus?)null;
        var rows = new List<FrameworkElement>();

        if (!supported)
        {
            rows.Add(Row(
                L("识别引擎", "Engine"),
                L("当前设备使用 Windows 自带识别。离线 PP-OCRv6 模型目前仅支持 Windows x64 设备。",
                  "This device uses built-in Windows OCR. Offline PP-OCRv6 models currently require Windows x64."),
                Label(L("Windows 自带", "Windows OCR"), 12, _palette.TextSecondary)));
        }
        else
        {
            var engineSwitch = Segmented([L("Windows 自带", "Windows"), L("PP-OCRv6", "PP-OCRv6")],
                engineOffline ? 1 : 0,
                index =>
                {
                    if (_ocrBusy) return;
                    _ocrErrorText = null;
                    _settings.Update(settings => settings with
                    {
                        OcrEnginePreference = index == 1 ? OcrEngineKind.PpOcrV6 : OcrEngineKind.System,
                    });
                    ReplaceOcrGroupAndRefresh();
                },
                commitAfterSlide: true);
            engineSwitch.IsHitTestVisible = !_ocrBusy;
            engineSwitch.Opacity = _ocrBusy ? 0.55 : 1;

            rows.Add(Row(L("识别引擎", "Engine"),
                null,
                engineSwitch,
                help: L("截图与贴图里的「识别文字」使用该引擎。离线 PP-OCRv6 在中英混排与小字场景更准；未下载时自动使用 Windows 自带识别。",
                  "Used by Recognize Text in screenshots and pins. Offline PP-OCRv6 is more accurate on mixed CJK and small text; built-in Windows OCR is used until downloaded.")));

            if (engineOffline)
            {
                var tierSwitch = Segmented([L("轻量", "Tiny"), L("标准", "Small"), L("高精度", "Medium")],
                    (int)current.OcrModelVariant,
                    index =>
                    {
                        if (_ocrBusy) return;
                        _ocrErrorText = null;
                        _settings.Update(settings => settings with
                        {
                            OcrModelVariant = (OcrModelVariant)index,
                        });
                        ReplaceOcrGroupAndRefresh();
                    },
                    commitAfterSlide: true);
                tierSwitch.IsHitTestVisible = !_ocrBusy;
                tierSwitch.Opacity = _ocrBusy ? 0.55 : 1;

                rows.Add(Row(L("离线档位", "Offline Tier"),
                    null,
                    tierSwitch,
                    help: L("轻量约 7 MB 最快；标准约 31 MB 均衡（推荐）；高精度约 133 MB 更准也更慢。三档各自独立下载。",
                      "Tiny (~7 MB) is fastest; Small (~31 MB, recommended) balances accuracy and speed; Medium (~133 MB) is most accurate and slower. Each tier downloads independently.")));

                rows.Add(BuildOcrPackRow(current.OcrModelVariant, status));

                var releaseChoice = OcrReleaseChoice(current.OcrIdleReleaseSeconds);
                releaseChoice.IsEnabled = !_ocrBusy;
                rows.Add(Row(L("引擎释放", "Engine Release"),
                    null,
                    releaseChoice,
                    help: L("离线识别引擎用完后在内存里保留多久；到时自动释放（标准档约 300–500 MB），下次识别重新加载。选「不释放」连续识别最快。",
                      "How long the offline engine stays in memory after recognition before releasing (~300–500 MB for Small). Choosing Never keeps it resident for fastest repeat recognition.")));

                if (!string.IsNullOrWhiteSpace(_ocrErrorText))
                {
                    rows.Add(Footnote(_ocrErrorText));
                }
                else if (status is null)
                {
                    rows.Add(Footnote(L("正在检查本地离线识别组件状态…", "Checking local offline OCR component status...")));
                }
                else
                {
                    rows.Add(Footnote(status.Value.EffectiveEngine == OcrEngineKind.System
                        ? L("离线组件尚未安装，当前仍使用 Windows 自带识别。下载完成后会自动切换。",
                            "Offline components are not installed yet, so built-in Windows OCR is currently in use. It switches over automatically once downloaded.")
                        : L($"当前实际使用：{OcrPackLayout.Label(current.OcrModelVariant)}。",
                            $"Currently in use: {OcrPackLayout.Label(current.OcrModelVariant)}.")));
                }
            }
        }

        var group = Group(L("文字识别", "Text Recognition"), null, rows.ToArray());
        _ocrGroup = group;
        RegisterSearchTarget("screenshot_ocr", group);
        return group;
    }

    private void ReplaceOcrGroup()
    {
        if (_closed || _ocrGroup?.Parent is not StackPanel host) return;
        var index = host.Children.IndexOf(_ocrGroup);
        if (index < 0) return;
        host.Children.RemoveAt(index);
        host.Children.Insert(index, RenderOcrGroup());
    }

    private void ReplaceOcrGroupAndRefresh()
    {
        ReplaceOcrGroup();
        ScheduleOcrStatusRefresh();
    }

    private void ScheduleOcrStatusRefresh()
    {
        if (_closed || !OcrService.IsSupportedArchitecture) return;
        var generation = ++_ocrStatusGeneration;
        var variant = _settings.Current.OcrModelVariant;
        var paths = _paths;
        _ = Task.Run(() =>
        {
            var installer = new OcrPackInstaller(paths);
            var runtimeInstalled = installer.RuntimeInstalled;
            var modelsInstalled = installer.ModelsInstalled(variant);
            var bytes = modelsInstalled ? DirectorySize(OcrPackLayout.ModelDirectory(paths.Root, variant)) : 0;
            var effective = OcrService.ResolveEffectiveEngine();
            return new OcrPackStatus(variant, runtimeInstalled, modelsInstalled, bytes, effective);
        }).ContinueWith(task =>
        {
            if (task.IsFaulted || task.IsCanceled) return;
            var status = task.Result;
            DispatcherQueue.TryEnqueue(() =>
            {
                if (_closed || generation != _ocrStatusGeneration || _ocrGroup is null) return;
                _ocrStatus = status;
                ReplaceOcrGroup();
            });
        }, TaskScheduler.Default);
    }

    /// <summary>引擎空闲释放时间；不在预设里的旧值按默认档显示。</summary>
    private Button OcrReleaseChoice(int seconds)
    {
        var options = OcrEngineRelease.Presets;
        var index = Array.IndexOf(options, OcrEngineRelease.Normalize(seconds));
        if (index < 0) index = Array.IndexOf(options, OcrEngineRelease.DefaultSeconds);
        return Choice(
            [L("10 秒", "10 s"), L("30 秒", "30 s"), L("1 分钟", "1 min"), L("5 分钟", "5 min"), L("不释放", "Never")],
            index,
            selected => _settings.Update(settings => settings with { OcrIdleReleaseSeconds = options[selected] }));
    }

    private FrameworkElement BuildOcrPackRow(OcrModelVariant variant, OcrPackStatus? status)
    {
        _ocrProgressLabel = null;
        if (_ocrBusy)
        {
            var controls = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
            _ocrProgressLabel = Label(_ocrProgressText ?? L("准备中…", "Preparing..."), 12, _palette.TextSecondary);
            _ocrProgressLabel.VerticalAlignment = VerticalAlignment.Center;
            var cancelButton = new Button { VerticalAlignment = VerticalAlignment.Center };
            PanelControls.SetButtonText(cancelButton, L("取消", "Cancel"));
            cancelButton.Click += (_, _) => CancelOcrDownload();
            controls.Children.Add(_ocrProgressLabel);
            controls.Children.Add(cancelButton);
            return Row(
                OcrPackLayout.Label(variant),
                L("正在下载并校验完整性（SHA-256），完成后自动启用。", "Downloading and verifying integrity (SHA-256). It activates automatically when done."),
                controls);
        }

        var installed = status?.ModelsInstalled == true;
        var button = new Button { VerticalAlignment = VerticalAlignment.Center, IsEnabled = status is not null };
        PanelControls.SetButtonText(button, installed
            ? L("删除", "Remove")
            : (!string.IsNullOrWhiteSpace(_ocrErrorText) ? L("重试", "Retry") : L("下载", "Download")));
        button.Click += (_, _) => _ = HandleOcrPackActionAsync(variant, installed);

        var description = status is null
            ? L("正在检查本地安装状态…", "Checking local installation...")
            : installed
                ? L($"已安装，占用 {FormatMegabytes(status.Value.DirectoryBytes)}。",
                    $"Installed, using {FormatMegabytes(status.Value.DirectoryBytes)}.")
                : status.Value.RuntimeInstalled
                    ? L($"{ApproximateSize(variant)}，尚未下载。", $"{ApproximateSize(variant)}, not downloaded yet.")
                    : L($"{ApproximateSize(variant)}，尚未下载。首次下载会先安装识别运行时（约 16 MB），再装这一档模型。",
                        $"{ApproximateSize(variant)}, not downloaded yet. The first download installs the OCR runtime (~16 MB) and then this tier's models.");

        return Row(OcrPackLayout.Label(variant), description, button);
    }

    private void CancelOcrDownload()
    {
        var cts = _ocrDownloadCts;
        if (cts is null) return;
        try { cts.Cancel(); }
        catch (ObjectDisposedException) { }
    }

    private async Task HandleOcrPackActionAsync(OcrModelVariant variant, bool installed)
    {
        if (_ocrBusy || _closed) return;
        _ocrErrorText = null;

        if (installed)
        {
            _ocrBusy = true;
            _ocrProgressText = L("删除中…", "Removing...");
            ReplaceOcrGroup();
            try
            {
                // 先释放引擎和 DLL 句柄再删目录，避免文件被占用删不干净。
                OcrService.Reset();
                var paths = _paths;
                await Task.Run(() => new OcrPackInstaller(paths).RemoveModels(variant));
            }
            catch (Exception error)
            {
                Log.Error("删除离线识别模型失败", error);
                _ocrErrorText = L($"删除失败：{error.Message}", $"Removal failed: {error.Message}");
            }
            finally
            {
                _ocrBusy = false;
                _ocrProgressText = null;
                _ocrStatus = null;
                if (!_closed) ReplaceOcrGroupAndRefresh();
            }
            return;
        }

        using var cts = new CancellationTokenSource();
        _ocrDownloadCts = cts;
        _ocrBusy = true;
        _ocrProgressText = L("测速中…", "Probing...");
        ReplaceOcrGroup();

        try
        {
            var installer = new OcrPackInstaller(_paths);
            var progress = new Progress<OcrPackInstaller.OcrDownloadProgress>(value =>
            {
                if (_closed) return;
                _ocrProgressText = value.Probing
                    ? L("测速中…", "Probing...")
                    : $"{value.Fraction * 100:0}% · {value.BytesPerSecond / 1024d / 1024d:0.0} MB/s";
                if (_ocrProgressLabel is not null) _ocrProgressLabel.Text = _ocrProgressText;
            });

            var needRuntime = await Task.Run(() => !installer.RuntimeInstalled, cts.Token);
            if (needRuntime) await installer.InstallRuntimeAsync(progress, cts.Token);
            await installer.InstallModelsAsync(variant, progress, cts.Token);
            OcrService.Reset();
        }
        catch (OperationCanceledException)
        {
            Log.Info("用户取消了离线识别组件下载");
        }
        catch (Exception error)
        {
            Log.Error("下载离线识别组件失败", error);
            _ocrErrorText = error.Message;
        }
        finally
        {
            if (ReferenceEquals(_ocrDownloadCts, cts)) _ocrDownloadCts = null;
            _ocrBusy = false;
            _ocrProgressText = null;
            _ocrStatus = null;
            if (!_closed) ReplaceOcrGroupAndRefresh();
        }
    }

    private static long DirectorySize(string directory)
    {
        try
        {
            if (!Directory.Exists(directory)) return 0;
            return Directory.EnumerateFiles(directory, "*", SearchOption.AllDirectories).Sum(file => new FileInfo(file).Length);
        }
        catch (IOException)
        {
            return 0;
        }
        catch (UnauthorizedAccessException)
        {
            return 0;
        }
    }

    private static string ApproximateSize(OcrModelVariant variant) => variant switch
    {
        OcrModelVariant.Medium => L("约 133 MB", "about 133 MB"),
        OcrModelVariant.Tiny => L("约 7 MB", "about 7 MB"),
        _ => L("约 31 MB", "about 31 MB"),
    };

    private static string FormatMegabytes(long bytes) => bytes >= 1024 * 1024
        ? $"{bytes / 1024d / 1024d:0.#} MB"
        : $"{Math.Max(bytes / 1024d, 0):0} KB";

    private void DetachTranslationSection()
    {
        var cts = _translationCts;
        _translationCts = null;
        if (cts is null) return;
        try { cts.Cancel(); }
        catch (ObjectDisposedException) { }
        try { cts.Dispose(); }
        catch (ObjectDisposedException) { }
    }

    /// <summary>「OCR 翻译服务」分区：为截图识别文字结果提供可选 OpenAI 兼容翻译接口配置，与识别结果弹窗共用同一套存取逻辑。</summary>
    private StackPanel BuildTranslationGroup()
    {
        _detachPage += DetachTranslationSection;
        var current = _settings.Current;
        var endpoint = new TextBox
        {
            Width = 260,
            PlaceholderText = "https://api.openai.com/v1/chat/completions",
            Text = current.TranslationEndpoint,
        };
        var model = new TextBox
        {
            Width = 176,
            PlaceholderText = "gpt-6-luna",
            Text = current.TranslationModel,
        };
        var key = new PasswordBox { Width = 260 };

        var statusLabel = Label("", 11, _palette.TextMuted);
        statusLabel.TextWrapping = TextWrapping.Wrap;

        void RefreshKeyState(string? overrideMessage = null, Windows.UI.Color? overrideColor = null)
        {
            var hasSaved = TranslationService.HasSavedKey(endpoint.Text);
            key.PlaceholderText = hasSaved
                ? L("已保存密钥（留空沿用）", "Saved (leave blank to keep)")
                : L("仅保存在 Windows 凭据库", "Stored in Windows Credential Manager");
            if (overrideMessage is not null)
            {
                statusLabel.Text = overrideMessage;
                statusLabel.Foreground = Palette.Brush(overrideColor ?? _palette.TextSecondary);
            }
            else
            {
                statusLabel.Text = hasSaved
                    ? L("当前服务已保存密钥，截图识别后可直接点「翻译」。", "API key saved for this endpoint. Click Translate after OCR.")
                    : L("尚未保存密钥；配置后可在截图识别结果中一键翻译。", "No API key saved yet; configure to enable one-click translation after OCR.");
                statusLabel.Foreground = Palette.Brush(hasSaved ? _palette.Success : _palette.TextMuted);
            }
        }
        RefreshKeyState();
        endpoint.LostFocus += (_, _) => RefreshKeyState();

        CancellationTokenSource BeginTranslationRequest()
        {
            DetachTranslationSection();
            var cts = new CancellationTokenSource();
            _translationCts = cts;
            return cts;
        }

        Button fetchModelsButton = null!;
        Button testButton = null!;

        void SetBusy(bool busy, string? busyLabel = null)
        {
            fetchModelsButton.IsEnabled = !busy;
            testButton.IsEnabled = !busy;
            if (busy && busyLabel is not null)
            {
                RefreshKeyState(busyLabel, _palette.TextSecondary);
            }
        }

        void ShowModelPicker(IReadOnlyList<string> models)
        {
            var flyout = new Flyout();
            var container = new StackPanel { Spacing = 8, Width = 260 };
            var filter = new TextBox { PlaceholderText = L("筛选模型…", "Filter models...") };
            var list = new StackPanel { Spacing = 2 };
            var empty = Label(L("没有匹配的模型", "No matching models"), 11, _palette.TextMuted);
            empty.Padding = new Thickness(6, 8, 6, 8);

            void Populate(string query)
            {
                list.Children.Clear();
                var q = query.Trim();
                var shown = 0;
                foreach (var id in models)
                {
                    if (q.Length > 0 && !id.Contains(q, StringComparison.OrdinalIgnoreCase)) continue;
                    var itemLabel = Label(id, 12, string.Equals(id, model.Text.Trim(), StringComparison.OrdinalIgnoreCase) ? _palette.Accent : _palette.TextPrimary);
                    itemLabel.TextTrimming = TextTrimming.CharacterEllipsis;
                    var itemButton = new Button
                    {
                        HorizontalAlignment = HorizontalAlignment.Stretch,
                        HorizontalContentAlignment = HorizontalAlignment.Left,
                        Padding = new Thickness(8, 5, 8, 5),
                        Background = Palette.Brush(Windows.UI.Color.FromArgb(0, 0, 0, 0)),
                        BorderThickness = new Thickness(0),
                        Content = itemLabel,
                    };
                    var chosen = id;
                    ToolTipService.SetToolTip(itemButton, chosen);
                    itemButton.Click += (_, _) =>
                    {
                        model.Text = chosen;
                        flyout.Hide();
                        RefreshKeyState(
                            L($"已选择模型：{chosen}，点击「保存配置」生效。", $"Selected model: {chosen}. Click Save to persist."),
                            _palette.TextSecondary);
                    };
                    list.Children.Add(itemButton);
                    if (++shown >= 120) break;
                }
                if (shown == 0) list.Children.Add(empty);
            }

            Populate("");
            filter.TextChanged += (_, _) => Populate(filter.Text);

            var scroll = new ScrollViewer
            {
                MaxHeight = 260,
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                Content = list,
            };
            container.Children.Add(filter);
            container.Children.Add(scroll);
            flyout.Content = container;
            flyout.ShowAt(fetchModelsButton);
        }

        fetchModelsButton = ActionButton(L("获取模型", "Models"), accent: false, () => _ = FetchModelsAsync());
        ToolTipService.SetToolTip(fetchModelsButton, L("从当前服务的 /models 接口获取可用模型列表", "Fetch available models from this endpoint's /models API"));

        async Task FetchModelsAsync()
        {
            var cts = BeginTranslationRequest();
            SetBusy(true, L("正在获取可用模型列表…", "Fetching available models..."));
            try
            {
                var (ok, normalizedUri, models, message) = await TranslationService.FetchModelsAsync(endpoint.Text, key.Password, cts.Token);
                if (_closed || cts.IsCancellationRequested) return;
                if (normalizedUri is not null) endpoint.Text = normalizedUri.AbsoluteUri;
                RefreshKeyState(message, ok ? _palette.Success : _palette.Danger);
                if (ok && models.Count > 0) ShowModelPicker(models);
            }
            catch (OperationCanceledException) { }
            finally
            {
                if (!_closed && ReferenceEquals(_translationCts, cts))
                {
                    SetBusy(false);
                }
            }
        }

        var modelControls = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, VerticalAlignment = VerticalAlignment.Center };
        modelControls.Children.Add(model);
        modelControls.Children.Add(fetchModelsButton);

        testButton = ActionButton(L("测试连接", "Test"), accent: false, () => _ = TestConnectionAsync());
        ToolTipService.SetToolTip(testButton, L("向当前填写的接口和模型发送一次极简请求验证连通性", "Send a minimal probe request to verify endpoint, model, and API key"));

        async Task TestConnectionAsync()
        {
            var cts = BeginTranslationRequest();
            SetBusy(true, L("正在测试连接…", "Testing connection..."));
            try
            {
                var (ok, normalizedUri, message) = await TranslationService.TestConnectionAsync(endpoint.Text, model.Text, key.Password, cts.Token);
                if (_closed || cts.IsCancellationRequested) return;
                if (normalizedUri is not null) endpoint.Text = normalizedUri.AbsoluteUri;
                RefreshKeyState(message, ok ? _palette.Success : _palette.Danger);
            }
            catch (OperationCanceledException) { }
            finally
            {
                if (!_closed && ReferenceEquals(_translationCts, cts))
                {
                    SetBusy(false);
                }
            }
        }

        var removeButton = ActionButton(L("删除密钥", "Remove Key"), accent: false, () =>
        {
            var (ok, message) = TranslationService.RemoveKey(endpoint.Text);
            if (ok) key.Password = "";
            RefreshKeyState(message, ok ? _palette.Success : _palette.Warning);
        });
        var saveButton = ActionButton(L("保存配置", "Save"), accent: true, () =>
        {
            var saved = TranslationService.SaveConfig(_settings, endpoint.Text, model.Text, key.Password);
            if (saved.Endpoint is not null) endpoint.Text = saved.Endpoint.AbsoluteUri;
            if (saved.Success) key.Password = "";
            RefreshKeyState(saved.Message, saved.Success ? _palette.Success : _palette.Danger);
        });

        var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, VerticalAlignment = VerticalAlignment.Center };
        actions.Children.Add(testButton);
        actions.Children.Add(removeButton);
        actions.Children.Add(saveButton);

        var statusRow = new Grid { ColumnSpacing = 12, MinHeight = 42, Padding = new Thickness(16, 9, 16, 9) };
        statusRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        statusRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        statusLabel.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(actions, 1);
        statusRow.Children.Add(statusLabel);
        statusRow.Children.Add(actions);

        var endpointRow = Row(L("API 地址", "Endpoint"), null, endpoint,
            help: L("支持完整地址或 /v1 Base URL。", "Full endpoint or /v1 base URL."));
        var modelRow = Row(L("模型", "Model"), null, modelControls,
            help: L("支持手动输入或点击「获取模型」选择。", "Enter manually or click Models to pick."));
        var keyRow = Row(L("API Key", "API Key"), null, key,
            help: L("仅存本机 Windows 凭据库，不写入配置文件。", "Stored only in Windows Credential Manager."));

        // 翻译引擎：默认是下面的自定义接口；选了 AI 引擎就用不到接口配置，把那几行收起来。
        var engineHost = new Border();
        StackPanel translationGroup = null!;
        void SyncTranslationRows()
        {
            var custom = AgentTranslationService.Target(_settings.Current) is null;
            foreach (var row in new FrameworkElement[] { endpointRow, modelRow, keyRow, statusRow }) SetGroupRowVisibility(translationGroup, row, custom);
        }
        void BuildEnginePicker(IReadOnlyList<PastePlus.Core.Services.AgentDescriptor> installed)
        {
            var settings = _settings.Current;
            var targets = LocalAgentRuntime.Targets(settings, installed).ToList();
            var chosen = AgentTranslationService.Target(settings);
            if (chosen is not null && targets.All(item => item.Id != chosen.Id)) targets.Insert(0, chosen);
            var picker = WideChoice([L("自定义接口", "Custom API"), .. targets.Select(item => $"{item.DisplayName} · {item.Subtitle}")], chosen is null ? 0 : targets.FindIndex(item => item.Id == chosen.Id) + 1, index =>
            {
                _settings.Update(state => state with { ScreenshotTranslationProviderID = index == 0 ? "" : targets[index - 1].Id });
                SyncTranslationRows();
            });
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(picker, L("翻译引擎", "Translation Engine"));
            engineHost.Child = picker;
        }
        BuildEnginePicker([]);
        var engineRow = Row(L("翻译引擎", "Translation Engine"), null, engineHost,
            help: L("可以改用「AI 与 Agent」里的本机命令行工具或模型服务（Beta）。", "Can use a local CLI or model service from AI & Agents instead (Beta)."));

        translationGroup = GroupWithHelp(
            L("OCR 翻译服务", "OCR Translation Service"),
            L("可选：配置 OpenAI 兼容的 HTTPS 接口（支持直接填写 Base URL 自动补全 /chat/completions，本机 localhost 允许 HTTP），仅在点击翻译时发送文字，支持跟随系统代理。",
                "Optional: configure an OpenAI-compatible HTTPS API (base URLs auto-complete to /chat/completions; HTTP is allowed for localhost). Text is only sent when you click Translate, following system proxy settings."),
            null,
            engineRow, endpointRow, modelRow, keyRow, statusRow);
        SyncTranslationRows();
        var detached = false;
        _detachPage += () => detached = true;
        async Task LoadEnginesAsync()
        {
            try
            {
                var installed = await LocalAgentRuntime.InstalledAsync(_settings.Current);
                if (!_closed && !detached) BuildEnginePicker(installed);
            }
            catch (Exception error) { Log.Error("查找翻译引擎失败", error); }
        }
        _ = LoadEnginesAsync();
        RegisterSearchTarget("screenshot_translation", translationGroup);
        return translationGroup;
    }
}
