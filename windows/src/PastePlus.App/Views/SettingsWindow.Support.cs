using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using PastePlus.App.Services;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Services;
using PastePlus.Core.Settings;
using PastePlus.Updates;
using Windows.ApplicationModel.DataTransfer;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

/// <summary>
/// 设置 › 关于与支持（对齐 macOS <c>SettingsPanelView+System.swift</c> 的 supportSettings）：
/// 版本与更新、帮助与反馈、诊断日志。
/// </summary>
public sealed partial class SettingsWindow
{
    private void BuildSupport(StackPanel page)
    {
        BuildUpdatesGroup(page);

        var copyEmail = ActionButton(L("复制邮箱", "Copy Email"), accent: false, () =>
        {
            try
            {
                var data = new DataPackage();
                data.SetText(FeedbackMail.Recipient);
                Clipboard.SetContent(data);
            }
            catch (Exception error) { Log.Error("复制反馈邮箱失败", error); }
        });
        ToolTipService.SetToolTip(copyEmail, FeedbackMail.Recipient);
        var feedbackButtons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        feedbackButtons.Children.Add(copyEmail);
        feedbackButtons.Children.Add(ActionButton(L("发送反馈", "Send Feedback"), accent: false, SendFeedback));

        var helpGroup = Group(L("帮助与反馈", "Help & Feedback"), null,
            Row(L("使用指南", "User Guide"), null,
                ActionButton(L("打开", "Open"), accent: false, () => ExternalLinks.Open(UpdateConfig.UserGuideUri()))),
            Row(L("更新日志", "Changelog"), null,
                ActionButton(L("打开", "Open"), accent: false, () => ExternalLinks.Open(UpdateConfig.ChangelogUri(AppInfo.Version)))),
            Row(L("反馈问题或建议", "Send Feedback"), L("打开邮件草稿与日志文件夹", "Opens email draft and logs folder"), feedbackButtons));
        RegisterSearchTarget("support_feedback", helpGroup);
        page.Children.Add(helpGroup);

        var logsGroup = Group(L("诊断日志", "Diagnostic Logs"), null,
            Row(L("日志文件夹", "Logs Folder"), L("仅含运行与状态，不含剪贴板或截图内容", "Runtime status only — never clipboard or screenshots"), OpenFolderButton(_paths.Logs)));
        RegisterSearchTarget("diagnostics_logs", logsGroup);
        page.Children.Add(logsGroup);
    }

    private void BuildUpdatesGroup(StackPanel page)
    {
        var current = _settings.Current;
        Grid? installRow = null;
        if (_updates is null)
        {
            var updatesGroup = Group(L("版本与更新", "Version & Updates"), null,
                Row(L("软件更新", "Software Updates"), L("这个版本没有配置自动更新。", "Automatic updates are not configured in this build."), new TextBlock()));
            RegisterSearchTarget("software_update", updatesGroup);
            page.Children.Add(updatesGroup);
        }
        else
        {
            var status = Label("", 11, _palette.TextMuted, FontWeights.Medium);
            status.TextWrapping = TextWrapping.Wrap;
            status.Margin = new Thickness(16, 0, 16, 9);
            var button = ActionButton(L("检查更新", "Check Now"), accent: false, () => { });

            var notesHeading = Label("", 12, _palette.TextPrimary, FontWeights.SemiBold);
            var notesOpenWeb = LinkActionButton(L("在网页查看 ↗", "View on Web ↗"), _palette.Accent, () => { });
            string? notesVersion = null;
            notesOpenWeb.Click += (_, _) => ExternalLinks.Open(UpdateConfig.ChangelogUri(notesVersion ?? AppInfo.Version));
            var notesHeader = new Grid();
            notesHeader.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            notesHeader.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            Grid.SetColumn(notesOpenWeb, 1);
            notesHeader.Children.Add(notesHeading);
            notesHeader.Children.Add(notesOpenWeb);

            var notesContent = new StackPanel { Spacing = 8 };
            var notesScroller = new ScrollViewer
            {
                MaxHeight = 180,
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
                Content = notesContent,
            };
            var notesInner = new StackPanel { Spacing = 8 };
            notesInner.Children.Add(notesHeader);
            notesInner.Children.Add(notesScroller);
            var notesBox = new Border
            {
                Margin = new Thickness(16, 0, 16, 12),
                Padding = new Thickness(12, 10, 12, 10),
                CornerRadius = new CornerRadius(_palette.ControlCorner),
                Background = Palette.Brush(_palette.BgHighlight),
                BorderBrush = Palette.Brush(_palette.Border),
                BorderThickness = new Thickness(1),
                Visibility = Visibility.Collapsed,
                Child = notesInner,
            };

            void Refresh(UpdateState state)
            {
                status.Text = state.Status switch
                {
                    UpdateStatus.Unavailable => state.Message ?? L("不可用", "Unavailable"),
                    UpdateStatus.Checking => L("正在检查…", "Checking…"),
                    UpdateStatus.Downloading => state.Download is { } download
                        ? L($"正在下载 v{state.Version}：{download.Describe()}", $"Downloading v{state.Version}: {download.Describe()}")
                        : L($"正在下载 v{state.Version}（{state.Progress}%）", $"Downloading v{state.Version} ({state.Progress}%)"),
                    UpdateStatus.UpToDate => L("已是最新版本", "You're up to date"),
                    UpdateStatus.Available => L($"v{state.Version} 可以更新了", $"v{state.Version} is available"),
                    UpdateStatus.ReadyToRestart => _settings.Current.AutoInstallUpdates
                        ? L($"v{state.Version} 已下载。点「立即安装」马上更新，或在面板、钉图都关闭后自动安装。", $"v{state.Version} downloaded. Click Install Now or it will install automatically when PastePlus is idle.")
                        : L($"v{state.Version} 已下载，重启后完成更新", $"v{state.Version} downloaded. Restart to finish updating."),
                    UpdateStatus.Failed => L($"更新失败：{state.Message}", $"Update failed: {state.Message}"),
                    _ => "",
                };
                status.Visibility = status.Text.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
                SetButtonText(button, state.Status switch
                {
                    UpdateStatus.ReadyToRestart => L("立即安装", "Install Now"),
                    UpdateStatus.Available => L("下载并安装", "Download"),
                    _ => L("检查更新", "Check Now"),
                });
                button.IsEnabled = state.Status is not (UpdateStatus.Checking or UpdateStatus.Downloading or UpdateStatus.Unavailable);

                var sections = state.Status is UpdateStatus.Available or UpdateStatus.ReadyToRestart
                    ? ReleaseNotesParser.ParseMarkdown(state.Message)
                    : [];
                notesContent.Children.Clear();
                if (sections.Count > 0)
                {
                    notesVersion = state.Version;
                    notesHeading.Text = string.IsNullOrWhiteSpace(state.Version)
                        ? L("新版本更新内容", "What's New")
                        : L($"v{state.Version} 更新内容", $"What's New in v{state.Version}");
                    foreach (var section in sections)
                    {
                        var block = new StackPanel { Spacing = 3 };
                        block.Children.Add(Label(section.Title, 11, _palette.Accent, FontWeights.SemiBold));
                        foreach (var item in section.Items)
                        {
                            var line = Label($"• {item}", 11, _palette.TextSecondary);
                            line.TextWrapping = TextWrapping.Wrap;
                            block.Children.Add(line);
                        }
                        notesContent.Children.Add(block);
                    }
                    notesBox.Visibility = Visibility.Visible;
                }
                else
                {
                    notesVersion = null;
                    notesBox.Visibility = Visibility.Collapsed;
                }
            }
            Refresh(_updates.State);
            EventHandler<UpdateState> onChanged = (_, state) => DispatcherQueue.TryEnqueue(() => Refresh(state));
            _updates.StateChanged += onChanged;
            var previousDetach = _detachPage;
            _detachPage = () =>
            {
                previousDetach?.Invoke();
                _updates.StateChanged -= onChanged;
            };
            button.Click += async (_, _) =>
            {
                try
                {
                    if (_updates.State.Status == UpdateStatus.ReadyToRestart) _restartForUpdate();
                    else await _updates.CheckAndDownloadAsync();
                }
                catch (Exception error) { Log.Error("检查更新失败", error); }
            };
            var autoCheck = Toggle(current.AutoCheckUpdates, on =>
            {
                _settings.Update(s => s with { AutoCheckUpdates = on });
                if (installRow is not null) { installRow.Opacity = on ? 1 : 0.56; installRow.IsHitTestVisible = on; }
            });
            installRow = Row(
                L("自动下载并安装", "Auto-Install Updates"),
                null,
                Toggle(current.AutoInstallUpdates, on => _settings.Update(s => s with { AutoInstallUpdates = on })),
                help: L("在后台下载新版本，空闲时自动安装并重新打开 PastePlus，完成后发送系统通知。", "Downloads updates in the background and installs when PastePlus is idle, then notifies you after relaunch."));
            installRow.Opacity = current.AutoCheckUpdates ? 1 : 0.56;
            installRow.IsHitTestVisible = current.AutoCheckUpdates;
            // 状态文字和更新说明属于「软件更新」这一行，中间不加分隔线；没有内容时整块收起。
            var updateRow = new StackPanel();
            updateRow.Children.Add(Row(L("软件更新", "Software Updates"), null, button));
            updateRow.Children.Add(status);
            updateRow.Children.Add(notesBox);
            var updatesGroup = Group(L("版本与更新", "Version & Updates"), null,
                updateRow,
                Row(L("自动检查更新", "Auto-Check Updates"), null, autoCheck,
                    help: L("每小时检查一次，发现新版本时发送系统通知。", "Checks hourly and sends a notification when a new version is available.")),
                installRow,
                Row(
                    L("接收测试版更新", "Receive Beta Updates"),
                    L("提前体验新功能，关闭后下个正式版切回稳定版", "Early access; returns to stable on next release"),
                    Toggle(current.ReceiveBetaUpdates, on => _settings.Update(s => s with { ReceiveBetaUpdates = on }))));
            RegisterSearchTarget("software_update", updatesGroup);
            page.Children.Add(updatesGroup);
        }
    }
}
