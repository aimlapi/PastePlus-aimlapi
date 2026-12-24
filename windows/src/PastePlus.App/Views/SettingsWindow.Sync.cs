using System.Diagnostics;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Presentation;
using PastePlus.Core.Services;
using PastePlus.Core.Settings;
using PastePlus.Native.Windowing;
using PastePlus.Sync;
using Windows.System;
using Windows.UI;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

/// <summary>设置 › 同步（mac SettingsPanelView+Sync.swift）：开始或加入同步、核对数字、管理设备和收发偏好。</summary>
public sealed partial class SettingsWindow
{
    private const string HiddenRecoveryCode = "••••-••••-••••-••••-••••-••••-••••-••••";

    private bool _syncIsJoining;
    private bool _syncUsesRecoveryCode;
    private string? _syncRenamedDevice;

    /// <summary>页面里的一块。同步状态随时会变，所以只重建内容有变化的那几块，免得输入框丢掉焦点和还没提交的文字。</summary>
    private sealed class SyncPart(Func<object?> state, Func<FrameworkElement> build)
    {
        private object? _shown;

        public StackPanel Host { get; } = new() { Visibility = Visibility.Collapsed };

        /// <summary><paramref name="state"/> 返回 null 时整块收起。</summary>
        public void Render()
        {
            var next = state();
            if (Equals(next, _shown)) return;
            _shown = next;
            Host.Children.Clear();
            if (next is not null) Host.Children.Add(build());
            Host.Visibility = next is null ? Visibility.Collapsed : Visibility.Visible;
        }
    }

    private void BuildSync(StackPanel page)
    {
        var parts = new List<SyncPart>();
        SyncPart? nearby = null;
        void Render()
        {
            foreach (var part in parts) part.Render();
            nearby?.Render();
        }
        void Add(Func<object?> state, Func<FrameworkElement> build)
        {
            var part = new SyncPart(state, build);
            parts.Add(part);
            page.Children.Add(part.Host);
        }

        Add(() => _sync.Failure is null && _sync.Status.Issues.Count == 0 ? null : (_sync.Failure, string.Join(",", _sync.Status.Issues)), BuildSyncProblems);
        Add(() => _sync.Pairing is SyncPairingState.Idle ? null : (_sync.Pairing, _sync.Status.DeviceName, SyncAddresses()), BuildSyncPairing);
        Add(() => !_sync.Status.IsConfigured && CanStartPairing ? (_syncIsJoining, _syncUsesRecoveryCode) : null, () => _syncIsJoining ? BuildSyncJoin(out nearby, Render) : BuildSyncIntroduction(Render));
        // 开关本身不随状态重建，只更新下面的说明，否则拨动的动画会被打断。
        TextBlock? summary = null;
        Add(() => Configured(true), () => BuildSyncOverview(out summary));
        Add(() => _syncRenamedDevice is { } renamed ? Configured(renamed) : Configured((_sync.Status, IsSyncOn, CanStartPairing)), () => BuildSyncDevices(Render));
        Add(() => IsSyncOn && (_sync.Status.IsLookingForDevices || _sync.Status.Devices.Any(device => device.Connection == SyncConnection.Offline)) ? Configured(true) : null, BuildSyncManualAddress);
        Add(() => Configured(IsSyncOn), BuildSyncClipboardOptions);
        // 移除设备会更换恢复码，所以设备有增减时重建这一块，免得还显示着旧的。
        Add(() => Configured(string.Join(",", _sync.Status.Devices.Select(device => device.Id))), BuildSyncRecovery);

        void Refresh()
        {
            if (_sync.Status.IsConfigured && _syncIsJoining)
            {
                _syncIsJoining = _syncUsesRecoveryCode = false;
                _sync.BrowseForNearbyDevices(false);
            }
            Render();
            if (summary is not null) summary.Text = SyncSummary();
        }
        EventHandler onChanged = (_, _) =>
        {
            try { Refresh(); }
            catch (Exception error) { Log.Error("刷新同步设置失败", error); }
        };
        EventHandler<AppSettings> onSettings = (_, _) => onChanged(null, EventArgs.Empty);
        _sync.Changed += onChanged;
        _settings.Changed += onSettings;
        _detachPage += () =>
        {
            _sync.Changed -= onChanged;
            _settings.Changed -= onSettings;
            // 离开这一页就不再寻找附近的设备。等待配对的窗口留着：用户多半是走到另一台电脑前去了。
            _sync.BrowseForNearbyDevices(false);
            _syncIsJoining = _syncUsesRecoveryCode = false;
            _syncRenamedDevice = null;
            if (_sync.Pairing is SyncPairingState.Finished) _sync.CancelPairing();
        };
        Refresh();
    }

    private bool IsSyncOn => _settings.Current.Sync.IsEnabled;

    private bool CanStartPairing => _sync.Pairing is SyncPairingState.Idle or SyncPairingState.Failed;

    private object? Configured(object state) => _sync.Status.IsConfigured ? state : null;

    // ───────────── 还没有开始同步 ─────────────

    private StackPanel BuildSyncIntroduction(Action render)
    {
        var title = Label(L("在一台电脑上复制，另一台马上就能粘贴", "Copy on one computer, paste on another"), 13.5, _palette.TextPrimary, FontWeights.SemiBold);
        title.TextWrapping = TextWrapping.Wrap;
        var content = new StackPanel
        {
            Spacing = 12, Padding = new Thickness(16),
            Children =
            {
                new StackPanel { Spacing = 4, Children = { title, SyncText(L("支持 Mac 和 Windows，文字、图片和文件都可以。只同步以后新复制的内容，以前的历史不会传过去。",
                    "Works between Mac and Windows, with text, images and files. Only new copies are synced; your existing history isn't.")) } },
                Buttons(
                    ActionButton(L("从这台电脑开始", "Start with This Computer"), accent: true, _sync.CreateSpace),
                    ActionButton(L("加入已有的设备", "Join Existing Devices"), accent: false, () =>
                    {
                        _syncIsJoining = true;
                        _sync.BrowseForNearbyDevices(true);
                        render();
                    })),
            },
        };
        return GroupWithBadge(
            L("跨设备剪贴板", "Clipboard Across Devices"),
            // 首次监听端口时 Windows 会弹出防火墙询问，mac 没有这一步。
            L("内容在你的电脑之间直接传送，全程加密，不经过我们的服务器。电脑要在同一个局域网里，或者都装了 Tailscale 之类的组网工具。Windows 询问是否允许 PastePlus 通过防火墙时，请选择允许。",
              "Content goes directly between your computers, end-to-end encrypted, never through our servers. The computers need to be on the same local network, or on Tailscale or a similar VPN. If Windows asks whether to let PastePlus through the firewall, choose Allow."),
            showNewBadge: IsFeatureUnseen(FeatureBadgeCatalog.DeviceSyncId), help: null, content);
    }

    private StackPanel BuildSyncJoin(out SyncPart nearby, Action render)
    {
        var error = SyncErrorText();
        nearby = new SyncPart(() => _sync.Nearby, BuildSyncNearby);
        var page = new StackPanel { Spacing = 20 };
        page.Children.Add(Group(
            L("加入已有的设备", "Join Existing Devices"),
            L("先在已经开始同步的电脑上打开「设置 › 同步」，点「添加设备」，它就会出现在上面。", "On a computer that already syncs, open Settings › Sync and click Add Device. It will appear above."),
            nearby.Host,
            SyncInputRow(L("找不到？输入它的地址", "Not listed? Enter its address"), L("连接", "Connect"), text =>
            {
                if (ParseSyncAddress(text, error) is not { } endpoint) return false;
                _sync.PairAt(endpoint);
                return true;
            })));
        if (_syncUsesRecoveryCode) page.Children.Add(BuildSyncRecoveryCodeForm(error));
        page.Children.Add(error);

        var back = ActionButton(L("返回", "Back"), accent: false, () =>
        {
            _syncIsJoining = _syncUsesRecoveryCode = false;
            _sync.BrowseForNearbyDevices(false);
            render();
        });
        page.Children.Add(_syncUsesRecoveryCode ? Buttons(back) : Buttons(back, ActionButton(L("改用恢复码", "Use a Recovery Code"), accent: false, () =>
        {
            _syncUsesRecoveryCode = true;
            render();
        })));
        return page;
    }

    private StackPanel BuildSyncNearby()
    {
        var list = new StackPanel();
        if (_sync.Nearby.Count == 0)
        {
            list.Children.Add(new Border { Padding = new Thickness(16, 13, 16, 13), Child = SyncBusy(L("正在寻找附近的电脑…", "Looking for nearby computers…"), _palette.TextMuted) });
        }
        foreach (var device in _sync.Nearby)
        {
            if (list.Children.Count > 0) list.Children.Add(SettingsDivider());
            list.Children.Add(SyncDeviceRow(device.Platform, isOnline: true, SyncDeviceName(device.Name),
                ActionButton(L("连接", "Connect"), accent: true, () => _sync.PairWithNearby(device.Id))));
        }
        return list;
    }

    private StackPanel BuildSyncRecoveryCodeForm(TextBlock error)
    {
        var code = new TextBox { PlaceholderText = "XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX", FontFamily = new FontFamily("Cascadia Mono, Consolas"), FontSize = 12.5 };
        AutomationProperties.SetName(code, L("恢复码", "Recovery Code"));
        var address = new TextBox { PlaceholderText = L("另一台的地址（同一局域网可以不填）", "Address of the other computer (optional on the same network)") };
        AutomationProperties.SetName(address, L("另一台的地址", "Address of the other computer"));
        void Join()
        {
            ShowSyncError(error, null);
            SyncEndpoint? endpoint = null;
            if (address.Text.Trim().Length > 0 && (endpoint = ParseSyncAddress(address.Text, error)) is null) return;
            try
            {
                _sync.JoinSpace(code.Text, endpoint);
            }
            catch (SyncCodeException problem)
            {
                ShowSyncError(error, problem.Error == SyncCodeError.WrongLength
                    ? L("恢复码应该有 32 个字符，请检查有没有漏掉。", "A recovery code has 32 characters. Check if some are missing.")
                    : L("恢复码不对，请逐字核对。", "This recovery code isn't valid. Check it character by character."));
            }
        }
        var join = ActionButton(L("加入", "Join"), accent: true, Join);
        join.IsEnabled = false;
        code.TextChanged += (_, _) => join.IsEnabled = code.Text.Trim().Length > 0;
        foreach (var input in new[] { code, address }) OnEnter(input, () => { if (join.IsEnabled) Join(); });

        var row = new Grid { ColumnSpacing = 8 };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.Children.Add(address);
        Grid.SetColumn(join, 1);
        row.Children.Add(join);
        return Group(
            L("用恢复码加入", "Join with a Recovery Code"),
            L("恢复码在已经同步的电脑上，「设置 › 同步」的最下面。", "Find it at the bottom of Settings › Sync on a computer that already syncs."),
            new StackPanel { Spacing = 10, Padding = new Thickness(16), Children = { code, row } });
    }

    /// <summary>格式不对时在 <paramref name="error"/> 里说明并返回 null。</summary>
    private SyncEndpoint? ParseSyncAddress(string text, TextBlock error)
    {
        var endpoint = SyncEndpoint.Parse(text);
        ShowSyncError(error, endpoint is null
            ? L("地址格式不对。可以填 IP 地址，或 Tailscale 里的设备域名。", "Invalid address. Enter an IP address or a Tailscale device name.")
            : null);
        return endpoint;
    }

    // ───────────── 配对 ─────────────

    private StackPanel BuildSyncPairing()
    {
        Button Cancel() => ActionButton(L("取消", "Cancel"), accent: false, _sync.CancelPairing);
        Button Done() => ActionButton(L("好", "OK"), accent: false, _sync.CancelPairing);
        switch (_sync.Pairing)
        {
            case SyncPairingState.Hosting(var until):
                var waiting = L("正在等待另一台电脑…  ", "Waiting for the other computer…  ");
                var status = Label(waiting + SyncCountdown(until), 13, _palette.TextPrimary, FontWeights.Medium);
                RepeatWhileShown(status, TimeSpan.FromSeconds(1), () => status.Text = waiting + SyncCountdown(until));
                var guide = SyncText(L(
                    $"在另一台电脑的 PastePlus 里打开「设置 › 同步」，点「加入已有的设备」，再选择「{_sync.Status.DeviceName}」。",
                    $"On the other computer, open Settings › Sync in PastePlus, click Join Existing Devices, then choose “{_sync.Status.DeviceName}”."));
                FrameworkElement[] lines = [SyncLine(SyncBusy(status), Cancel()), guide];
                if (SyncAddresses() is { Length: > 0 } addresses)
                {
                    var address = SyncText(L("那边找不到时，输入这台电脑的地址：", "If it isn't listed there, enter this computer's address: ") + addresses);
                    address.IsTextSelectionEnabled = true;
                    lines = [.. lines, address];
                }
                return SyncPairingGroup(L("添加设备", "Add Device"), lines);
            case SyncPairingState.Verifying verifying:
                return BuildSyncVerification(verifying, Cancel);
            case SyncPairingState.Finished(var name):
                return SyncPairingGroup(L("添加设备", "Add Device"), SyncLine(
                    SyncIconText(Icons.Completed, _palette.Success, L($"已经和「{name}」连上，现在复制一次，到那边粘贴试试", $"Connected to “{name}”. Copy something now, then paste it over there.")), Done()));
            case SyncPairingState.Failed(var reason):
                return SyncPairingGroup(L("没有连上", "Couldn't Connect"), SyncLine(SyncIconText(Icons.Warning, _palette.Warning, Explain(reason)), Done()));
            default:
                return SyncPairingGroup(L("加入已有的设备", "Join Existing Devices"), SyncLine(SyncBusy(L("正在连接…", "Connecting…"), _palette.TextPrimary), Cancel()));
        }
    }

    private StackPanel BuildSyncVerification(SyncPairingState.Verifying state, Func<Button> cancel)
    {
        var digits = Label($"{state.Digits[..3]} {state.Digits[3..]}", 34, _palette.TextPrimary, FontWeights.SemiBold);
        digits.FontFamily = new FontFamily("Cascadia Mono, Consolas");
        digits.HorizontalAlignment = HorizontalAlignment.Center;
        AutomationProperties.SetName(digits, string.Join(' ', state.Digits.ToCharArray()));
        var question = Label(state.IsConfirmed
            ? L($"还需要在「{state.DeviceName}」上也点一次「一样」。", $"Now click They Match on “{state.DeviceName}” too.")
            : L($"「{state.DeviceName}」的屏幕上也是这个数字吗？", $"Does “{state.DeviceName}” show the same number?"), 13, _palette.TextSecondary);
        question.TextWrapping = TextWrapping.Wrap;
        question.TextAlignment = TextAlignment.Center;
        question.HorizontalAlignment = HorizontalAlignment.Center;
        var buttons = state.IsConfirmed
            ? Buttons(SyncSpinner(), cancel())
            : Buttons(
                ActionButton(L("不一样", "They Don't Match"), accent: false, () => _sync.ConfirmPairing(false)),
                ActionButton(L("一样", "They Match"), accent: true, () => _sync.ConfirmPairing(true)));
        buttons.HorizontalAlignment = HorizontalAlignment.Center;
        return SyncPairingGroup(L("核对数字", "Compare the Numbers"), digits, question, buttons);
    }

    private StackPanel SyncPairingGroup(string title, params FrameworkElement[] lines)
    {
        var content = new StackPanel { Spacing = 10, Padding = new Thickness(16) };
        foreach (var line in lines) content.Children.Add(line);
        return Group(title, null, content);
    }

    private string SyncAddresses()
    {
        var port = (ushort)(_sync.Status.Port ?? SyncProtocol.DefaultPort);
        return string.Join(L("、", ", "), _sync.Status.Addresses.Take(4).Select(host => port == SyncProtocol.DefaultPort ? host : new SyncEndpoint(host, port).ToString()));
    }

    private static string SyncCountdown(DateTimeOffset until)
    {
        var seconds = Math.Max(0, (int)Math.Ceiling((until - DateTimeOffset.UtcNow).TotalSeconds));
        return $"{seconds / 60}:{seconds % 60:00}";
    }

    private static string Explain(SyncPairingFailure failure) => failure switch
    {
        SyncPairingFailure.CannotConnect => L("连不上那台电脑。请确认它正在等待添加设备，并且两台电脑的网络互通。",
            "Can't reach that computer. Make sure it is waiting to add a device and that both are on a shared network."),
        SyncPairingFailure.CancelledByPeer => L("对方取消了。", "The other computer cancelled."),
        SyncPairingFailure.Expired => L("等待超时，请重新开始。", "Timed out. Please start again."),
        SyncPairingFailure.TooManyAttempts => L("失败次数太多，请过 10 分钟再试。", "Too many failed attempts. Try again in 10 minutes."),
        _ => L("连接中断，请重新开始。", "The connection was lost. Please start again."),
    };

    // ───────────── 已经开始同步 ─────────────

    private StackPanel BuildSyncProblems()
    {
        var list = new StackPanel { Spacing = 8 };
        void Add(string text)
        {
            var banner = BuildInlineHintBanner(text, warning: true);
            banner.Margin = new Thickness(0);
            list.Children.Add(banner);
        }
        if (_sync.Failure is { } failure) Add(L($"同步打不开：{failure}", $"Sync can't start: {failure}"));
        foreach (var issue in _sync.Status.Issues)
        {
            Add(issue switch
            {
                SyncIssue.Removed => L("这台电脑已被其他设备移出同步。需要的话可以重新加入。", "This computer was removed from sync by another device. You can join again."),
                SyncIssue.OutdatedCode => L("这个恢复码已经换过了，请在其他设备上查看新的恢复码。", "This recovery code has been replaced. Get the new one from another device."),
                SyncIssue.CannotSave => L("同步信息没能保存到这台电脑上，正在重试。现在退出 PastePlus 的话，可能要重新加入。",
                    "Sync details couldn't be saved on this computer. Retrying. If you quit PastePlus now, you may have to join again."),
                _ => L("无法接受其他设备的连接，正在重试。", "Can't accept connections from other devices. Retrying."),
            });
        }
        return list;
    }

    private Border BuildSyncOverview(out TextBlock summary)
    {
        summary = SyncDetail(SyncSummary());
        var row = Row(L("同步剪贴板", "Sync Clipboard"), null, Toggle(IsSyncOn, on => UpdateSync(sync => sync with { IsEnabled = on })));
        ((StackPanel)row.Children[0]).Children.Add(summary);
        var card = Card(row);
        RegisterSearchTarget("sync_enabled", card);
        return card;
    }

    private void UpdateSync(Func<SyncSettings, SyncSettings> change) => _settings.Update(settings => settings with { Sync = change(settings.Sync) });

    private string SyncSummary()
    {
        if (!IsSyncOn) return L("已关闭，不会连接任何设备", "Off. No devices are connected.");
        var status = _sync.Status;
        var online = status.Devices.Count(device => device.Connection != SyncConnection.Offline);
        if (online > 0) return L($"已连接 {online} 台设备", online == 1 ? "1 device connected" : $"{online} devices connected");
        if (status.IsLookingForDevices) return L("正在寻找其他设备，请确认它们开着，并且也打开了同步", "Looking for your other devices. Make sure they're on and syncing.");
        return status.Devices.Count == 0 ? L("还没有其他设备", "No other devices yet") : L("其他设备都不在线", "Other devices are offline");
    }

    private StackPanel BuildSyncDevices(Action render)
    {
        var status = _sync.Status;
        var add = ActionButton(L("添加设备", "Add Device"), accent: status.Devices.Count == 0 && !status.IsLookingForDevices, _sync.OpenPairingWindow);
        add.IsEnabled = IsSyncOn && CanStartPairing;
        var title = GroupHeader(L("我的设备", "My Devices"), help: L(
            "另一台连不上这台时，请在 Windows 安全中心的「防火墙和网络保护 › 允许应用通过防火墙」里勾选 PastePlus。",
            "If another computer can't reach this one, allow PastePlus in Windows Security › Firewall & network protection › Allow an app through firewall."));

        var rows = new StackPanel();
        var details = new List<(TextBlock Label, SyncDeviceStatus Device)>();
        rows.Children.Add(SyncDeviceRow(status.DeviceId, status.DeviceName, SyncPlatform.Windows, IsSyncOn, SyncDetail(L("这台电脑", "This computer")), isSelf: true, render));
        foreach (var device in status.Devices)
        {
            var detail = SyncDetail(Describe(device));
            details.Add((detail, device));
            rows.Children.Add(SettingsDivider());
            rows.Children.Add(SyncDeviceRow(device.Id, device.Name, device.Platform, device.Connection != SyncConnection.Offline, detail, isSelf: false, render));
        }
        var group = new StackPanel { Spacing = 8, Children = { SyncLine(title, add), Card(rows) } };
        // 「刚刚还连着」「5 分钟前」会随时间变化。
        RepeatWhileShown(group, TimeSpan.FromSeconds(30), () => details.ForEach(item => item.Label.Text = Describe(item.Device)));
        RegisterSearchTarget("sync_devices", group);
        return group;
    }

    /// <summary>mac 把这一行放在设备列表里。这里单独成块，设备上下线时不会打断正在输入的地址。</summary>
    private StackPanel BuildSyncManualAddress()
    {
        var error = SyncErrorText();
        return new StackPanel
        {
            Spacing = 8,
            Children =
            {
                Card(SyncInputRow(L("连不上？输入另一台的地址", "Can't connect? Enter its address"), L("连接", "Connect"), text =>
                {
                    if (ParseSyncAddress(text, error) is not { } endpoint) return false;
                    _sync.Connect(endpoint);
                    return true;
                })),
                error,
            },
        };
    }

    private static string Describe(SyncDeviceStatus device)
    {
        switch (device.Connection)
        {
            case SyncConnection.Lan: return L("已连接 · 局域网", "Connected · Local network");
            case SyncConnection.Tailscale: return L("已连接 · 通过 Tailscale", "Connected · Through Tailscale");
            case SyncConnection.Other: return L("已连接", "Connected");
            default:
                if (device.LastSeen is not { } lastSeen) return L("还没有连上过", "Not connected yet");
                var now = DateTimeOffset.UtcNow;
                if (now - lastSeen < TimeSpan.FromMinutes(1)) return L("离线 · 刚刚还连着", "Offline · Connected moments ago");
                var ago = TimeLabel.Format(lastSeen, now);
                return L($"离线 · 上次连接：{ago}", $"Offline · Last connected {ago}");
        }
    }

    private Grid SyncDeviceRow(string id, string name, SyncPlatform platform, bool isOnline, TextBlock detail, bool isSelf, Action render)
    {
        void StopRenaming()
        {
            _syncRenamedDevice = null;
            render();
        }
        if (_syncRenamedDevice == id)
        {
            var input = new TextBox { Text = name, VerticalAlignment = VerticalAlignment.Center };
            AutomationProperties.SetName(input, L("设备名称", "Device Name"));
            void Finish()
            {
                _sync.Rename(id, input.Text);
                StopRenaming();
            }
            OnEnter(input, Finish);
            input.KeyDown += (_, args) =>
            {
                if (args.Key != VirtualKey.Escape) return;
                args.Handled = true;
                StopRenaming();
            };
            input.Loaded += (_, _) =>
            {
                input.Focus(FocusState.Programmatic);
                input.SelectAll();
            };
            return SyncDeviceRow(platform, isOnline, input, ActionButton(L("完成", "Done"), accent: false, Finish));
        }

        var rename = ToolButton(_palette, Icons.Edit, L("改名", "Rename"), () =>
        {
            _syncRenamedDevice = id;
            render();
        });
        var texts = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center, Children = { SyncDeviceName(name), detail } };
        if (isSelf) return SyncDeviceRow(platform, isOnline, texts, rename);
        var remove = ToolButton(_palette, Icons.Delete, L("移除", "Remove"), () =>
        {
            if (MessageBoxes.Confirm(Hwnd, L($"移除「{name}」？", $"Remove “{name}”?"), L(
                "它会收不到之后的内容，恢复码也会更换。已经同步到它上面的内容收不回来。",
                "It won't receive anything new, and the recovery code will change. Content already synced to it can't be taken back."))) _sync.Remove(id);
        });
        remove.IsEnabled = IsSyncOn;
        return SyncDeviceRow(platform, isOnline, texts, rename, remove);
    }

    private StackPanel BuildSyncClipboardOptions()
    {
        var current = _settings.Current.Sync;
        FrameworkElement Enabled(FrameworkElement row)
        {
            if (IsSyncOn) return row;
            row.Opacity = 0.56;
            row.IsHitTestVisible = false;
            return row;
        }
        int[] limits = [.. SyncSettings.AutomaticLimitOptions.Append(current.AutomaticLimitMB).Distinct().Order()];
        var limit = Row(
            L("自动接收的大小上限", "Receive Automatically Up To"),
            L("更大的内容会先问你要不要接收", "You'll be asked before receiving anything larger"),
            Choice([.. limits.Select(value => value >= 1000 ? $"{value / 1000} GB" : $"{value} MB")], Array.IndexOf(limits, current.AutomaticLimitMB),
                index => UpdateSync(sync => sync with { AutomaticLimitMB = limits[index] })));
        var group = Group(
            L("实时剪贴板", "Realtime Clipboard"),
            L("密码管理器等标记为机密的内容不会发送。暂停剪贴板监听时，这台电脑的复制也不会发送。",
              "Content marked confidential, such as from password managers, is never sent. Nothing is sent while clipboard monitoring is paused."),
            Enabled(Row(L("把这台电脑的复制发给其他设备", "Send Copies to Other Devices"), null, Toggle(current.SendsClipboard, on => UpdateSync(sync => sync with { SendsClipboard = on })))),
            Enabled(Row(L("接收其他设备的复制", "Receive Copies from Other Devices"), null, Toggle(current.ReceivesClipboard, on => UpdateSync(sync => sync with { ReceivesClipboard = on })))),
            Enabled(limit),
            Row(L("收到的文件", "Received Files"), L("保留 7 天，最多占用 2 GB。收藏了的会一直保留。", "Kept for 7 days, up to 2 GB. Favorites are always kept."),
                ActionButton(L("打开", "Open"), accent: false, ShowReceivedFiles)));
        RegisterSearchTarget("sync_send", group);
        RegisterSearchTarget("sync_limit", limit);
        return group;
    }

    private void ShowReceivedFiles()
    {
        if (_sync.ReceivedDirectory is not { } directory) return;
        try
        {
            Directory.CreateDirectory(directory);
            Process.Start(new ProcessStartInfo("explorer.exe", $"\"{directory}\"") { UseShellExecute = true })?.Dispose();
        }
        catch (Exception error)
        {
            Log.Error("打开收到的文件失败", error);
        }
    }

    private StackPanel BuildSyncRecovery()
    {
        var isShown = false;
        var code = Label(HiddenRecoveryCode, 12.5, _palette.TextDim, FontWeights.Medium);
        code.FontFamily = new FontFamily("Cascadia Mono, Consolas");
        code.TextWrapping = TextWrapping.Wrap;
        code.IsTextSelectionEnabled = true;
        code.VerticalAlignment = VerticalAlignment.Center;
        AutomationProperties.SetName(code, L("恢复码", "Recovery Code"));

        Button show = null!, copy = null!;
        show = ActionButton(L("显示", "Show"), accent: false, async () =>
        {
            try
            {
                var value = isShown ? null : await _sync.RecoveryCodeAsync();
                isShown = value is not null;
                code.Text = value ?? HiddenRecoveryCode;
                code.Foreground = Palette.Brush(isShown ? _palette.TextPrimary : _palette.TextDim);
                SetButtonText(show, isShown ? L("隐藏", "Hide") : L("显示", "Show"));
            }
            catch (Exception error) { Log.Error("显示恢复码失败", error); }
        });
        copy = ActionButton(L("复制", "Copy"), accent: false, async () =>
        {
            try
            {
                if (await _sync.RecoveryCodeAsync() is not { } value || !_sync.CopyRecoveryCode(value)) return;
                SetButtonText(copy, L("已复制", "Copied"));
                await Task.Delay(1500);
                if (!_closed) SetButtonText(copy, L("复制", "Copy"));
            }
            catch (Exception error) { Log.Error("复制恢复码失败", error); }
        });
        var line = SyncLine(code, Buttons(show, copy));
        line.Padding = new Thickness(16, 9, 16, 9);

        var group = Group(
            L("恢复码", "Recovery Code"),
            L("用它可以在新电脑上直接加入。拿到它的人能读到你同步的内容，请像密码一样保管。移除设备后恢复码会更换。",
              "Use it to join from a new computer. Anyone who has it can read what you sync, so keep it like a password. It changes when you remove a device."),
            line,
            Row(L("退出同步", "Leave Sync"), L("只影响这台电脑，历史记录都会保留", "Only affects this computer. Your history is kept."),
                ActionButton(L("退出…", "Leave…"), accent: false, () =>
                {
                    if (MessageBoxes.Confirm(Hwnd, L("退出同步？", "Leave sync?"), _sync.Status.Devices.Count == 0
                        ? L("这是唯一的设备，退出后恢复码作废。", "This is the only device, so the recovery code will stop working.")
                        : L("这台电脑会忘掉同步密钥和设备名单，其他设备之间照常同步。",
                            "This computer will forget the sync key and device list. Other devices keep syncing with each other."))) _sync.LeaveSpace();
                })));
        RegisterSearchTarget("sync_recovery", group);
        return group;
    }

    // ───────────── 小部件 ─────────────

    private TextBlock SyncText(string text)
    {
        var label = Label(text, 12, _palette.TextMuted);
        label.TextWrapping = TextWrapping.Wrap;
        return label;
    }

    private TextBlock SyncDetail(string text)
    {
        var label = Label(text, 11, _palette.TextMuted, FontWeights.Medium);
        label.TextWrapping = TextWrapping.Wrap;
        return label;
    }

    private TextBlock SyncDeviceName(string name)
    {
        var label = Label(name, 13, _palette.TextPrimary, FontWeights.Medium);
        label.VerticalAlignment = VerticalAlignment.Center;
        return label;
    }

    private TextBlock SyncErrorText()
    {
        var label = Label("", 11, _palette.Danger, FontWeights.Medium);
        label.TextWrapping = TextWrapping.Wrap;
        label.Margin = new Thickness(4, 0, 4, 0);
        label.Visibility = Visibility.Collapsed;
        return label;
    }

    private static void ShowSyncError(TextBlock label, string? text)
    {
        label.Text = text ?? "";
        label.Visibility = text is null ? Visibility.Collapsed : Visibility.Visible;
    }

    private ProgressRing SyncSpinner() => new()
    {
        Width = 16, Height = 16, MinWidth = 0, MinHeight = 0, IsActive = true, Foreground = Palette.Brush(_palette.Accent), VerticalAlignment = VerticalAlignment.Center,
    };

    private Grid SyncBusy(string text, Color color) => SyncBusy(Label(text, 13, color, FontWeights.Medium));

    private Grid SyncBusy(TextBlock label) => SyncIconAndText(SyncSpinner(), label);

    private Grid SyncIconText(string glyph, Color color, string text) => SyncIconAndText(Glyph(glyph, 14, color), Label(text, 13, _palette.TextPrimary));

    private static Grid SyncIconAndText(FrameworkElement icon, TextBlock label)
    {
        icon.VerticalAlignment = VerticalAlignment.Center;
        label.VerticalAlignment = VerticalAlignment.Center;
        label.TextWrapping = TextWrapping.Wrap;
        var row = new Grid { ColumnSpacing = 10 };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.Children.Add(icon);
        Grid.SetColumn(label, 1);
        row.Children.Add(label);
        return row;
    }

    /// <summary>左边内容占满，右边放按钮。</summary>
    private static Grid SyncLine(FrameworkElement content, FrameworkElement trailing)
    {
        content.VerticalAlignment = VerticalAlignment.Center;
        trailing.VerticalAlignment = VerticalAlignment.Center;
        var line = new Grid { ColumnSpacing = 12 };
        line.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        line.Children.Add(content);
        Grid.SetColumn(trailing, 1);
        line.Children.Add(trailing);
        return line;
    }

    /// <param name="submit">返回 true 表示已经处理，清空输入框。</param>
    private Grid SyncInputRow(string title, string action, Func<string, bool> submit)
    {
        var input = new TextBox { Width = 160, PlaceholderText = L("例如 100.64.0.3", "e.g. 100.64.0.3") };
        AutomationProperties.SetName(input, title);
        void Submit()
        {
            if (submit(input.Text)) input.Text = "";
        }
        var button = ActionButton(action, accent: false, Submit);
        button.IsEnabled = false;
        input.TextChanged += (_, _) => button.IsEnabled = input.Text.Trim().Length > 0;
        OnEnter(input, () => { if (button.IsEnabled) Submit(); });
        return Row(title, null, Buttons(input, button));
    }

    private static void OnEnter(TextBox input, Action action) => input.KeyDown += (_, args) =>
    {
        if (args.Key != VirtualKey.Enter) return;
        args.Handled = true;
        action();
    };

    /// <summary>元素显示期间定时执行，移出界面后停下。</summary>
    private void RepeatWhileShown(FrameworkElement element, TimeSpan interval, Action tick)
    {
        UiTimer? timer = null;
        element.Loaded += (_, _) =>
        {
            timer?.Dispose();
            timer = new UiTimer(DispatcherQueue, interval, tick, repeating: true);
            timer.Start();
        };
        element.Unloaded += (_, _) => timer?.Dispose();
    }

    private Grid SyncDeviceRow(SyncPlatform platform, bool isOnline, FrameworkElement content, params FrameworkElement[] actions)
    {
        var icon = new Grid
        {
            Width = 30, Height = 30,
            Children =
            {
                new Border
                {
                    CornerRadius = new CornerRadius(Math.Min(8, _palette.ControlCorner)), Background = Palette.Brush(_palette.BgHighlight),
                    Child = Glyph(platform == SyncPlatform.Mac ? Icons.Laptop : Icons.Desktop, 15, _palette.TextSecondary),
                },
                new Ellipse
                {
                    Width = 10, Height = 10, Margin = new Thickness(0, 0, -3, -3), HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom,
                    Fill = Palette.Brush(isOnline ? _palette.Success : _palette.TextDim), Stroke = Palette.Brush(_palette.BgElevated), StrokeThickness = 1.5,
                },
            },
        };
        var line = SyncLine(content, Buttons(actions));
        var row = new Grid { ColumnSpacing = 12, MinHeight = 48, Padding = new Thickness(16, 8, 16, 8) };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        icon.VerticalAlignment = VerticalAlignment.Center;
        row.Children.Add(icon);
        Grid.SetColumn(line, 1);
        row.Children.Add(line);
        return row;
    }
}
