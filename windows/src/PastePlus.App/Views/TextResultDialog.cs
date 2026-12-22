using System.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using PastePlus.App.Services;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Services;
using PastePlus.Native.Windowing;

namespace PastePlus.App.Views;

/// <summary>识别结果可选择复制与保存 TXT；翻译仅在用户配置并主动点击时发送，密钥存系统凭据库。</summary>
internal static class TextResultDialog
{
    private static readonly HashSet<XamlRoot> OpenDialogs = [];

    /// <param name="recognizeAsync">异步执行文字识别；弹窗先立即显示加载态，识别完成后自动填入结果。</param>
    /// <param name="copyText">复制并记入历史（HistoryService.CopyTextAsync），与 mac 复制识别文字一致。</param>
    public static Task ShowAsync(
        XamlRoot root,
        nint ownerHwnd,
        Action activateOwner,
        Func<CancellationToken, Task<string>> recognizeAsync,
        SettingsService settings,
        Func<string, Task> copyText,
        bool autoTranslate = false) =>
        ShowAsync(
            root,
            ownerHwnd,
            activateOwner,
            async cancel =>
            {
                var text = await recognizeAsync(cancel);
                IReadOnlyList<StructuredOcrBlock> blocks = string.IsNullOrWhiteSpace(text)
                    ? []
                    : [new StructuredOcrBlock(text, 0, 0, 1, 1)];
                return (text, blocks);
            },
            settings,
            copyText,
            autoTranslate);

    /// <summary>支持带空间坐标的结构化文字识别结果（Markdown 表格 / TSV / 去行号代码）。</summary>
    public static async Task ShowAsync(
        XamlRoot root,
        nint ownerHwnd,
        Action activateOwner,
        Func<CancellationToken, Task<(string Text, IReadOnlyList<StructuredOcrBlock> Blocks)>> recognizeAsync,
        SettingsService settings,
        Func<string, Task> copyText,
        bool autoTranslate = false)
    {
        if (!OpenDialogs.Add(root)) return;
        try
        {
            var palette = Palette.For(settings.Current);
            var originalText = "";
            IReadOnlyList<StructuredOcrBlock> recognizedBlocks = [];
            var recognizing = true;
            var statusOverridden = false;
            var panel = new StackPanel { Spacing = 10, MinWidth = 420 };

            void EnsureForeground()
            {
                activateOwner();
                if (ownerHwnd != 0) WindowHelper.BringToForeground(ownerHwnd);
            }

            // 截图遮罩是无边框置顶浮窗，用户切到其他窗口复制 API Key 后点回弹窗输入框时，
            // PopupRoot 上的点击不会触发 _overlay.PointerPressed；这里用 handledEventsToo 强制把宿主切回前台，确保键盘输入可靠落入输入框。
            panel.AddHandler(UIElement.PointerPressedEvent, new PointerEventHandler((_, _) => EnsureForeground()), handledEventsToo: true);

            // AcceptsReturn 必须比 Text 先设：单行模式下给 Text 赋带换行的文本，第一个换行之后的内容会丢，
            // 之后再把 AcceptsReturn 打开也补不回来（表现就是「识别出 9 行，对话框只有第一行」）。
            var editor = new TextBox
            {
                AcceptsReturn = true,
                TextWrapping = TextWrapping.Wrap,
                Height = 200,
                MinWidth = 420,
                IsReadOnly = true,
                PlaceholderText = L("正在识别文字…", "Recognizing text..."),
                Text = "",
            };

            var target = new TextBox
            {
                Width = 108,
                VerticalAlignment = VerticalAlignment.Center,
                PlaceholderText = L("目标语言", "Target"),
                Text = L("简体中文", "繁體中文", "English"),
            };
            ToolTipService.SetToolTip(target, L("翻译目标语言（例如 简体中文 / 繁體中文 / English / 日本語）", "翻譯目標語言（例如 简体中文 / 繁體中文 / English / 日本語）", "Target language for translation"));

            var translate = new Button { Content = PanelControls.SingleLineContent(L("翻译", "Translate")), VerticalAlignment = VerticalAlignment.Center, IsEnabled = false };
            ToolTipService.SetToolTip(translate, L("发送文字到配置的 OpenAI 兼容翻译服务", "Send text to the configured OpenAI-compatible translation API"));

            var restoreOriginal = new Button
            {
                Content = PanelControls.SingleLineContent(L("恢复原文", "Original")),
                VerticalAlignment = VerticalAlignment.Center,
                Visibility = Visibility.Collapsed,
            };
            ToolTipService.SetToolTip(restoreOriginal, L("恢复翻译前的识别原文", "Restore the original recognized text"));

            var saveText = new Button { Content = PanelControls.SingleLineContent(L("保存 TXT", "Save TXT")), VerticalAlignment = VerticalAlignment.Center, IsEnabled = false };
            ToolTipService.SetToolTip(saveText, L("保存识别文字为 TXT", "Save recognized text as TXT"));

            var configExpanded = false;
            var toggleConfig = new Button { VerticalAlignment = VerticalAlignment.Center };

            var actionBar = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
            actionBar.Children.Add(target);
            actionBar.Children.Add(translate);
            actionBar.Children.Add(restoreOriginal);
            actionBar.Children.Add(saveText);
            actionBar.Children.Add(toggleConfig);

            var copyMarkdownTable = new Button
            {
                Content = PanelControls.SingleLineContent(L("复制 Markdown 表格", "Markdown Table")),
                VerticalAlignment = VerticalAlignment.Center,
                IsEnabled = false,
            };
            ToolTipService.SetToolTip(copyMarkdownTable, L("按列聚簇并复制为 Markdown 表格", "Format recognized blocks as a Markdown table and copy"));

            var copyTsvTable = new Button
            {
                Content = PanelControls.SingleLineContent(L("复制 TSV", "TSV")),
                VerticalAlignment = VerticalAlignment.Center,
                IsEnabled = false,
            };
            ToolTipService.SetToolTip(copyTsvTable, L("按列聚簇并复制为制表符分隔文本（可直接粘贴到 Excel）", "Format recognized blocks as TSV for Excel/Sheets"));

            var copyCleanCode = new Button
            {
                Content = PanelControls.SingleLineContent(L("去行号代码", "Clean Code")),
                VerticalAlignment = VerticalAlignment.Center,
                IsEnabled = false,
            };
            ToolTipService.SetToolTip(copyCleanCode, L("自动剥离代码左侧行号并保留缩进后复制", "Strip line numbers while preserving indentation and copy"));

            var structuredBar = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
            structuredBar.Children.Add(copyMarkdownTable);
            structuredBar.Children.Add(copyTsvTable);
            structuredBar.Children.Add(copyCleanCode);

            var endpoint = new TextBox
            {
                Header = L("翻译 API 地址（OpenAI 兼容，支持填写 Base URL）", "Translation API Endpoint (OpenAI-compatible, base URL supported)"),
                PlaceholderText = "https://api.openai.com/v1/chat/completions",
                Text = settings.Current.TranslationEndpoint,
            };
            var model = new TextBox
            {
                Header = L("模型", "Model"),
                PlaceholderText = "gpt-6-luna",
                Text = settings.Current.TranslationModel,
            };
            var key = new PasswordBox
            {
                Header = L("API Key（仅保存在 Windows 凭据库）", "API Key (stored only in Windows Credential Manager)"),
            };

            void RefreshKeyPlaceholder()
            {
                var hasSaved = TranslationService.HasSavedKey(endpoint.Text);
                key.PlaceholderText = hasSaved
                    ? L("已保存密钥（留空沿用，输入新值可更新）", "API key saved (leave blank to keep, or enter a new key)")
                    : L("请输入 API Key（本机地址可留空）", "Enter API key (optional for local endpoints)");
            }
            RefreshKeyPlaceholder();
            endpoint.LostFocus += (_, _) => RefreshKeyPlaceholder();

            var saveConfig = new Button { Content = PanelControls.SingleLineContent(L("保存配置", "Save Settings")) };
            ToolTipService.SetToolTip(saveConfig, L("保存 API 地址、模型与密钥（也可在「设置 › 截图」中管理）", "Save endpoint, model, and API key (also configurable in Settings › Screenshot)"));

            var removeKey = new Button { Content = PanelControls.SingleLineContent(L("删除密钥", "Remove Key")) };
            ToolTipService.SetToolTip(removeKey, L("删除当前服务保存的密钥", "Remove saved API key for this endpoint"));

            var configButtons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
            configButtons.Children.Add(saveConfig);
            configButtons.Children.Add(removeKey);

            var configHint = new TextBlock
            {
                Text = L("提示：也可在「设置 › 截图 › OCR 翻译服务」提前配置，支持跟随 Windows 系统代理。",
                    "Tip: You can also configure this in Settings › Screenshot › OCR Translation Service. Follows Windows system proxy."),
                TextWrapping = TextWrapping.Wrap,
                FontSize = 11,
                Foreground = Palette.Brush(palette.TextSecondary),
            };

            var configStack = new StackPanel { Spacing = 8 };
            configStack.Children.Add(endpoint);
            configStack.Children.Add(model);
            configStack.Children.Add(key);
            configStack.Children.Add(configButtons);
            configStack.Children.Add(configHint);

            var configPanel = new Border
            {
                Padding = new Thickness(12),
                CornerRadius = new CornerRadius(palette.ControlCorner),
                BorderThickness = new Thickness(1),
                BorderBrush = Palette.Brush(palette.BorderSubtle),
                Background = Palette.Brush(palette.BgElevated),
                Child = configStack,
                Visibility = Visibility.Collapsed,
            };

            void SetConfigExpanded(bool expanded)
            {
                configExpanded = expanded;
                configPanel.Visibility = expanded ? Visibility.Visible : Visibility.Collapsed;
                toggleConfig.Content = PanelControls.SingleLineContent(expanded
                    ? L("收起配置 ▴", "Hide API ▴")
                    : L("翻译配置 ▾", "API ▾"));
            }
            SetConfigExpanded(false);
            toggleConfig.Click += (_, _) => SetConfigExpanded(!configExpanded);

            var progressRing = new ProgressRing
            {
                IsActive = true,
                Width = 16,
                Height = 16,
                VerticalAlignment = VerticalAlignment.Center,
            };
            var status = new TextBlock
            {
                Text = L("正在识别文字…", "Recognizing text..."),
                TextWrapping = TextWrapping.Wrap,
                FontSize = 12,
                VerticalAlignment = VerticalAlignment.Center,
            };
            var statusRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
            statusRow.Children.Add(progressRing);
            statusRow.Children.Add(status);

            var dialogCts = new CancellationTokenSource();
            var cancelToken = dialogCts.Token;
            var closed = false;
            Task? recognitionTask = null;
            Task? translationTask = null;

            restoreOriginal.Click += (_, _) =>
            {
                editor.Text = originalText;
                restoreOriginal.Visibility = Visibility.Collapsed;
                status.Text = L("已恢复识别原文", "Original text restored");
            };

            saveText.Click += async (_, _) =>
            {
                try
                {
                    var initialDirectory = ExportPaths.ResolveExportDirectory(settings.Current);
                    var path = SaveFileDialog.Choose(ownerHwnd, "txt", L("保存识别文字", "Save Recognized Text"), initialDirectory);
                    if (path is not null)
                    {
                        await File.WriteAllTextAsync(path, editor.Text, new UTF8Encoding(false));
                        if (!closed) status.Text = L("文字已保存", "Text saved");
                    }
                }
                catch (Exception error)
                {
                    if (!closed) status.Text = L("保存失败：", "Save failed: ") + error.Message;
                }
            };

            saveConfig.Click += (_, _) =>
            {
                var saved = TranslationService.SaveConfig(settings, endpoint.Text, model.Text, key.Password);
                if (saved.Endpoint is not null) endpoint.Text = saved.Endpoint.AbsoluteUri;
                if (saved.Success) key.Password = "";
                RefreshKeyPlaceholder();
                statusOverridden = true;
                status.Text = saved.Message;
            };

            removeKey.Click += (_, _) =>
            {
                var (ok, message) = TranslationService.RemoveKey(endpoint.Text);
                if (ok) key.Password = "";
                RefreshKeyPlaceholder();
                statusOverridden = true;
                status.Text = message;
            };

            // 设置里选了 AI 引擎时用不到接口配置；点开对话框后不会再变，不必每次重新判断。
            var engine = AgentTranslationService.Target(settings.Current);
            if (engine is not null)
            {
                toggleConfig.Visibility = Visibility.Collapsed;
                ToolTipService.SetToolTip(translate, L($"用 {engine.DisplayName} 翻译（可在「设置 › 截图」中更换）", $"Translate with {engine.DisplayName} (change in Settings › Screenshot)"));
            }

            async Task RunEngineTranslationAsync(LocalAgentTarget selected)
            {
                editor.IsReadOnly = true;
                translate.IsEnabled = false;
                progressRing.IsActive = true;
                progressRing.Visibility = Visibility.Visible;
                status.Text = L($"{selected.DisplayName} 正在翻译…", $"{selected.DisplayName} is translating…");
                try
                {
                    var (translated, timing) = await AgentTranslationService.TranslateAsync(selected, editor.Text, target.Text, settings.Current, cancelToken);
                    if (closed) return;
                    editor.Text = translated;
                    restoreOriginal.Visibility = Visibility.Visible;
                    status.Text = L($"翻译完成 · {selected.DisplayName} · {timing.DetailedSummary}", $"Translated · {selected.DisplayName} · {timing.DetailedSummary}");
                }
                catch (OperationCanceledException) when (closed || cancelToken.IsCancellationRequested) { }
                catch (Exception error)
                {
                    if (error is not LocalAgentException) Log.Error("AI 翻译失败", error);
                    if (!closed) status.Text = L("无法翻译：", "Translation failed: ") + error.Message;
                }
                finally
                {
                    if (!closed)
                    {
                        progressRing.IsActive = false;
                        progressRing.Visibility = Visibility.Collapsed;
                        editor.IsReadOnly = false;
                        translate.IsEnabled = true;
                    }
                }
            }

            async Task RunTranslationAsync()
            {
                if (engine is not null)
                {
                    await RunEngineTranslationAsync(engine);
                    return;
                }
                if (!TranslationService.HasSavedKey(endpoint.Text)
                    && string.IsNullOrWhiteSpace(key.Password)
                    && !(TranslationEndpointPolicy.TryNormalize(endpoint.Text, out var probe, out _) && probe is { IsLoopback: true }))
                {
                    if (!closed)
                    {
                        editor.IsReadOnly = false;
                        translate.IsEnabled = true;
                        SetConfigExpanded(true);
                        status.Text = L("请先填写 API Key（填写后点「保存配置」或直接点「翻译」）。", "Enter an API key first (then click Save Settings or Translate).");
                        EnsureForeground();
                        key.Focus(FocusState.Programmatic);
                    }
                    return;
                }

                editor.IsReadOnly = true;
                translate.IsEnabled = false;
                status.Text = L("正在翻译…", "Translating...");
                try
                {
                    var translated = await TranslationService.TranslateAsync(
                        editor.Text,
                        target.Text,
                        settings,
                        endpoint.Text,
                        model.Text,
                        key.Password,
                        cancelToken);
                    if (closed) return;
                    if (TranslationEndpointPolicy.TryNormalize(endpoint.Text, out var normalizedUri, out _) && normalizedUri is not null)
                        endpoint.Text = normalizedUri.AbsoluteUri;
                    key.Password = "";
                    RefreshKeyPlaceholder();
                    editor.Text = translated;
                    restoreOriginal.Visibility = Visibility.Visible;
                    status.Text = L("翻译完成", "Translation complete");
                }
                catch (OperationCanceledException) when (closed || cancelToken.IsCancellationRequested) { }
                catch (Exception error)
                {
                    if (!closed)
                    {
                        status.Text = L("无法翻译：", "Translation failed: ") + error.Message;
                        if (!configExpanded) SetConfigExpanded(true);
                    }
                }
                finally
                {
                    if (!closed)
                    {
                        editor.IsReadOnly = false;
                        translate.IsEnabled = true;
                    }
                }
            }

            translate.Click += async (_, _) =>
            {
                var task = RunTranslationAsync();
                translationTask = task;
                await task;
            };

            IReadOnlyList<StructuredOcrBlock> EffectiveBlocks()
            {
                if (recognizedBlocks.Count > 0 && string.Equals(editor.Text, originalText, StringComparison.Ordinal))
                    return recognizedBlocks;
                var lines = editor.Text.Replace("\r\n", "\n", StringComparison.Ordinal).Split('\n');
                var result = new List<StructuredOcrBlock>(lines.Length);
                double step = 1.0 / Math.Max(1, lines.Length);
                for (int i = 0; i < lines.Length; i++)
                {
                    if (!string.IsNullOrWhiteSpace(lines[i]))
                        result.Add(new StructuredOcrBlock(lines[i], 0, i * step, 1, step));
                }
                return result;
            }

            copyMarkdownTable.Click += async (_, _) =>
            {
                try
                {
                    var formatted = StructuredOcrFormatter.FormatTable(EffectiveBlocks(), StructuredTableFormat.Markdown);
                    if (string.IsNullOrWhiteSpace(formatted)) return;
                    await copyText(formatted);
                    if (!closed) { statusOverridden = true; status.Text = L("已复制 Markdown 表格", "Copied Markdown table"); }
                }
                catch (Exception error)
                {
                    if (!closed) status.Text = L("复制失败：", "Copy failed: ") + error.Message;
                }
            };

            copyTsvTable.Click += async (_, _) =>
            {
                try
                {
                    var formatted = StructuredOcrFormatter.FormatTable(EffectiveBlocks(), StructuredTableFormat.Tsv);
                    if (string.IsNullOrWhiteSpace(formatted)) return;
                    await copyText(formatted);
                    if (!closed) { statusOverridden = true; status.Text = L("已复制 TSV 表格", "Copied TSV"); }
                }
                catch (Exception error)
                {
                    if (!closed) status.Text = L("复制失败：", "Copy failed: ") + error.Message;
                }
            };

            copyCleanCode.Click += async (_, _) =>
            {
                try
                {
                    var formatted = StructuredOcrFormatter.FormatCode(EffectiveBlocks());
                    if (string.IsNullOrWhiteSpace(formatted)) return;
                    await copyText(formatted);
                    if (!closed) { statusOverridden = true; status.Text = L("已复制去行号代码", "Copied clean code"); }
                }
                catch (Exception error)
                {
                    if (!closed) status.Text = L("复制失败：", "Copy failed: ") + error.Message;
                }
            };

            panel.Children.Add(editor);
            panel.Children.Add(actionBar);
            panel.Children.Add(structuredBar);
            panel.Children.Add(configPanel);
            panel.Children.Add(statusRow);

            var dialog = new ContentDialog
            {
                XamlRoot = root,
                Title = autoTranslate ? L("识别并翻译", "OCR & Translate") : L("识别文字", "Recognized Text"),
                Content = new ScrollViewer { Content = panel, MaxHeight = 560 },
                PrimaryButtonText = L("复制文字", "Copy"),
                CloseButtonText = L("关闭", "Close"),
                IsPrimaryButtonEnabled = false,
            };
            dialog.Opened += (_, _) =>
            {
                EnsureForeground();
                editor.Focus(FocusState.Programmatic);
            };
            dialog.Closed += (_, _) =>
            {
                closed = true;
                try { dialogCts.Cancel(); }
                catch (ObjectDisposedException) { }
            };

            async Task RunRecognitionAsync()
            {
                var recognitionSucceeded = false;
                try
                {
                    var detailed = await recognizeAsync(cancelToken);
                    var recognized = detailed.Text;
                    if (closed) return;
                    recognitionSucceeded = true;
                    originalText = recognized;
                    recognizedBlocks = detailed.Blocks;
                    editor.Text = recognized;
                    if (!statusOverridden)
                    {
                        if (string.IsNullOrWhiteSpace(recognized))
                        {
                            status.Text = L("未识别到文字，可手动输入或关闭后重新框选。", "No text recognized. You can type manually or close and select again.");
                        }
                        else if (StructuredOcrFormatter.LooksLikeTable(recognizedBlocks))
                        {
                            status.Text = L("检测到表格结构，可直接复制为 Markdown 表格或 TSV。", "Table layout detected — copy directly as Markdown table or TSV.");
                        }
                        else
                        {
                            status.Text = "";
                        }
                    }
                }
                catch (OperationCanceledException) when (closed || cancelToken.IsCancellationRequested)
                {
                    return;
                }
                catch (Exception error)
                {
                    Log.Error("识别文字失败", error);
                    if (closed) return;
                    status.Text = L("识别失败：", "Recognition failed: ") + error.Message;
                }
                finally
                {
                    recognizing = false;
                    if (!closed)
                    {
                        bool willAutoTranslate = autoTranslate && recognitionSucceeded && !string.IsNullOrWhiteSpace(originalText);
                        progressRing.IsActive = false;
                        progressRing.Visibility = Visibility.Collapsed;
                        editor.IsReadOnly = willAutoTranslate;
                        editor.PlaceholderText = "";
                        dialog.IsPrimaryButtonEnabled = true;
                        translate.IsEnabled = !willAutoTranslate;
                        saveText.IsEnabled = true;
                        copyMarkdownTable.IsEnabled = true;
                        copyTsvTable.IsEnabled = true;
                        copyCleanCode.IsEnabled = true;
                    }
                }

                if (autoTranslate && recognitionSucceeded && !closed && !string.IsNullOrWhiteSpace(editor.Text))
                {
                    var task = RunTranslationAsync();
                    translationTask = task;
                    await task;
                }
            }

            try
            {
                recognitionTask = RunRecognitionAsync();
                EnsureForeground();
                if (await dialog.ShowAsync() == ContentDialogResult.Primary && !recognizing)
                {
                    try { await copyText(editor.Text); }
                    catch (Exception error) { Log.Error("复制识别文字失败", error); }
                }
            }
            finally
            {
                closed = true;
                try { dialogCts.Cancel(); }
                catch (ObjectDisposedException) { }

                var pending = new List<Task>(2);
                if (recognitionTask is not null && !recognitionTask.IsCompleted) pending.Add(recognitionTask);
                if (translationTask is not null && !translationTask.IsCompleted) pending.Add(translationTask);
                if (pending.Count == 0)
                {
                    dialogCts.Dispose();
                }
                else
                {
                    _ = Task.WhenAll(pending).ContinueWith(
                        _ => dialogCts.Dispose(),
                        CancellationToken.None,
                        TaskContinuationOptions.ExecuteSynchronously,
                        TaskScheduler.Default);
                }
            }
        }
        finally
        {
            OpenDialogs.Remove(root);
        }
    }
}
