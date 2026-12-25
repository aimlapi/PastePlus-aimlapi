using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.XamlTypeInfo;
using Microsoft.UI.Windowing;
using PastePlus.App.Services;
using PastePlus.App.Views;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Models;
using PastePlus.Core.Presentation;
using PastePlus.Core.Services;
using PastePlus.Core.Settings;
using PastePlus.Core.Records;
using PastePlus.Core.Storage;
using PastePlus.Native.Clipboard;
using PastePlus.Native.Capture;
using PastePlus.Native.Input;
using PastePlus.Native.Lifecycle;
using PastePlus.Native.Processes;
using PastePlus.Native.Shell;
using PastePlus.Native.Sync;
using PastePlus.Native.Windowing;
using PastePlus.Updates;
using Velopack;

namespace PastePlus.App;

/// <summary>
/// 应用入口与“组装根”：在这里创建所有服务并把它们连起来，其他类只通过构造函数拿到依赖。
/// 没有 App.xaml，XAML 编译器不会生成类型元数据，所以由 App 自己把 WinUI 控件的元数据提供给框架，
/// 否则加载 XamlControlsResources 时 Microsoft.UI.Xaml.dll 会直接崩溃。
/// </summary>
public sealed partial class App : Application, IXamlMetadataProvider
{
    private const int HistoryHotKeyId = 1;
    private const int ScreenshotHotKeyId = 2;
    private const int OcrHotKeyId = 3;
    private const int CollageHotKeyId = 4;
    private const int TodoHotKeyId = 5;
    private const int PinClickThroughHotKeyId = 6;
    private const int RecordHotKeyId = 7;
    private const int TranslateHotKeyId = 8;
    private const int PasteQueueNextHotKeyId = 9;
    private const int PastePlainTextHotKeyId = 10;
    private const int WinVHotKeyId = 11;
    private const int QuickActionHotKeyBaseId = 100;
    private const int QuickPresetHotKeyBaseId = 10000;
    private static readonly TimeSpan LastHistoryTabSaveDelay = TimeSpan.FromMilliseconds(750);
    private readonly List<int> _quickActionIds = [];
    private readonly List<int> _quickPresetIds = [];

    private static class TrayCommand
    {
        public const int OpenHistory = 1;
        public const int TogglePause = 2;
        public const int Settings = 3;
        public const int Update = 4;
        public const int Quit = 5;
        public const int Screenshot = 6;
        public const int Collage = 7;
        public const int Todos = 8;
        public const int Qr = 9;
        public const int Changelog = 10;
        public const int DisablePinClickThrough = 11;
        public const int ReopenClosedPin = 12;
        public const int ClearClipboardFormatting = 13;
    }

    private readonly SingleInstance _instance;
    private readonly bool _launchedAtLogin;
    private readonly bool _updated;
    private DispatcherQueueTimer? _installTimer;
    private string? _announcedVersion;
    private readonly List<IDisposable> _disposables = [];
    private DispatcherQueue _dispatcher = null!;
    private HistoryStore _store = null!;
    private SettingsService _settings = null!;
    private HistoryService _history = null!;
    private HotKeyManager _hotKeys = null!;
    private MessageWindow _messageWindow = null!;
    private WinVTakeover? _winV;
    private SessionResumeMonitor? _winVResume;
    private TrayIcon _tray = null!;
    private Notifier _notifier = null!;
    private CollectionExportService _collectionExport = null!;
    private HistoryWindow _historyWindow = null!;
    private TrayWindow _trayWindow = null!;
    private PasteTarget _pasteTarget = null!;
    private SettingsWindow? _settingsWindow;
    private UpdateService? _updates;
    private DispatcherQueueTimer? _maintenanceTimer;
    private ForegroundWatcher _foreground = null!;
    private DispatcherQueueTimer? _foregroundPoll;
    private PastePlus.Core.Platform.WindowHandle _lastExternalTarget;
    private readonly Windows.UI.ViewManagement.UISettings _systemColors = new();
    private WindowsClipboard _clipboard = null!;
    private readonly List<ScreenshotWindow> _captureWindows = [];
    /// <summary>当前截图会话的界面元素空间缓存；会话结束清空。</summary>
    private CaptureSpatialIndex? _captureIndex;
    /// <summary>截完隐藏起来复用的遮罩宿主（每块屏幕一个）。</summary>
    private readonly List<CaptureHost> _captureHosts = [];
    private PinBoardManager _pinBoard = null!;
    private PanelBackdropImageStore _backdropStore = null!;
    private SoundFeedbackService _soundFeedback = null!;
    private BackgroundImageOcrIndexer _ocrIndexer = null!;
    private AgentInboundHost _agentHost = null!;
    private SyncController _sync = null!;
    private SyncHudWindow? _syncHud;
    private DeviceBar _deviceBar = null!;
    private readonly PasteQueueState _pasteQueue = new();
    private int _activeRecordingCount;
    private MultiMonitorCaptureSession? _captureSession;
    private readonly ScreenshotCaptureFlightState _captureFlight = new();
    private bool _shuttingDown;
    private AppSettings? _appliedSettings;
    private HistoryTab? _lastHistoryTab;
    private Debouncer? _lastHistoryTabSave;
    private CollageWindow? _collageWindow;
    private readonly List<UtilitiesWindow> _utilities = [];
    private readonly List<Window> _mediaWindows = [];

    private readonly string? _launchCommand;
    private UiWatchdog? _watchdog;

    public App(SingleInstance instance, bool launchedAtLogin, bool updated = false, string? launchCommand = null)
    {
        _instance = instance;
        _launchedAtLogin = launchedAtLogin;
        _updated = updated;
        _launchCommand = launchCommand;
        UnhandledException += (_, args) => Log.Error($"未处理的界面异常：{args.Message}", args.Exception);
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        // 托盘程序：所有窗口都关闭或隐藏时也继续运行，直到用户点“退出”。
        DispatcherShutdownMode = DispatcherShutdownMode.OnExplicitShutdown;
        Resources.MergedDictionaries.Add(new XamlControlsResources());
        try
        {
            Start();
        }
        catch (Exception error)
        {
            Log.Error("启动失败", error);
            Dialogs.ShowError(L($"PastePlus 启动失败：{error.Message}\n\n日志目录：{Log.Directory}", $"PastePlus failed to start: {error.Message}\n\nLogs folder: {Log.Directory}"));
            Exit();
        }
    }

    private void Start()
    {
        var (paths, dataNotice, moveError, movedFrom) = AppPaths.Load();
        Log.Initialize(paths.Logs);
        Log.Info($"PastePlus {AppInfo.VersionLabel} 启动，数据位置 {paths.Root}");
        if (moveError is not null) Log.Error("移动数据位置失败", moveError);
        _dispatcher = DispatcherQueue.GetForCurrentThread();

        var images = new ImageFileStore(paths.Images);
        _store = HistoryStore.Open(paths.Database, images);
        try { if (movedFrom is not null) _store.RelocateFiles(movedFrom, paths.Root); }
        catch (Exception error) { Log.Error("更新收到的文件的位置失败", error); }
        _settings = new SettingsService(_store);
        _settings.ReconcileGuidanceOnLaunch(AppInfo.Version);
        _backdropStore = Track(new PanelBackdropImageStore(paths));
        _backdropStore.UpdateSettings(_settings.Current.PanelBackdrop);
        _soundFeedback = Track(new SoundFeedbackService(
            _settings,
            () => Volatile.Read(ref _activeRecordingCount) > 0));
        _soundFeedback.UpdateSettings(_settings.Current.SoundFeedback);
        OcrService.Initialize(_settings, paths);
        _lastHistoryTab = _settings.Current.LastHistoryTab;
        _lastHistoryTabSave = new Debouncer(_dispatcher, LastHistoryTabSaveDelay, () =>
        {
            if (!_shuttingDown) PersistLastHistoryTab();
        });
        PastePlus.Core.Localization.AppLocalization.SetPreference(_settings.Current.Language);
        // 与 mac 相同：载入时清掉重复的快捷键（截图优先保留），避免两个功能抢同一组合键。
        var (sanitized, clearedSlots) = HotKeyAssignment.Sanitize(_settings.Current);
        if (clearedSlots.Count > 0)
        {
            Log.Info($"清除重复的快捷键：{string.Join("、", clearedSlots.Select(slot => HotKeyAssignment.Title(_settings.Current, slot)))}");
            _settings.Update(_ => sanitized);
        }

        var messageWindow = _messageWindow = Track(new MessageWindow());
        var clipboard = Track(new WindowsClipboard(messageWindow));
        _clipboard = clipboard;
        _pasteTarget = new PasteTarget();
        _history = new HistoryService(_store, images, _settings, clipboard, new ProcessInfo(), _pasteTarget);
        _history.RecordCaptured += (_, record) =>
        {
            _soundFeedback.Play(SoundFeedbackEvent.CopyCaptured);
            if (record.Kind == ClipboardKind.Image)
                _ocrIndexer?.Trigger(TimeSpan.FromMilliseconds(350));
        };
        _history.PasteCompleted += (_, _) => _soundFeedback.Play(SoundFeedbackEvent.PasteCompleted);
        _history.Start();
        _ocrIndexer = Track(new BackgroundImageOcrIndexer(_store, _history, _settings));
        _ocrIndexer.Trigger(TimeSpan.FromSeconds(1.5));
        StartMaintenance();

        // 前台窗口切换由系统通知，不再定时轮询：托盘面板、晾衣架要知道“最近一个外部应用”是谁。
        _foreground = Track(new ForegroundWatcher());
        _foreground.Changed += (_, _) => RememberForeground();
        RememberForeground();
        if (!_foreground.IsActive)
        {
            // 系统通知注册失败时退回轮询（极少见），保证托盘面板仍能粘贴回原来的应用。
            _foregroundPoll = _dispatcher.CreateTimer();
            _foregroundPoll.Interval = TimeSpan.FromMilliseconds(250);
            _foregroundPoll.Tick += (_, _) => RememberForeground();
            _foregroundPoll.Start();
        }

        CreateSync(paths);

        _tray = Track(new TrayIcon(messageWindow, AppInfo.IconPath, "PastePlus"));
        _notifier = Track(new Notifier(_tray.ShowNotification, ExternalLinks.Open, path => FileExplorer.Reveal(path)));
        _collectionExport = new CollectionExportService(_history, _settings, _notifier, _dispatcher);

        CreateHistoryWindow();

        _hotKeys = Track(new HotKeyManager(messageWindow));
        _hotKeys.Pressed += async (_, id) =>
        {
            try
            {
                if (id is HistoryHotKeyId or WinVHotKeyId) ToggleHistory();
                else if (id == ScreenshotHotKeyId) await BeginScreenshotAsync();
                else if (id == OcrHotKeyId) await BeginScreenshotAsync(ScreenshotCapturePostSelectionAction.Ocr);
                else if (id == TranslateHotKeyId) await BeginScreenshotAsync(ScreenshotCapturePostSelectionAction.Translate);
                else if (id == RecordHotKeyId) await BeginScreenshotAsync(ScreenshotCapturePostSelectionAction.Record);
                else if (id == CollageHotKeyId) OpenCollage();
                else if (id == TodoHotKeyId) HandleTodoHotKey();
                else if (id == PinClickThroughHotKeyId) TogglePinClickThroughFromHotKey();
                else if (id == PasteQueueNextHotKeyId) await PasteNextFromQueueAsync();
                else if (id == PastePlainTextHotKeyId) await PastePlainTextAsync();
                else if (id is >= QuickActionHotKeyBaseId and < QuickPresetHotKeyBaseId && id - QuickActionHotKeyBaseId < _settings.Current.QuickActions.Count)
                    await RunQuickActionAsync(_settings.Current.QuickActions[id - QuickActionHotKeyBaseId]);
                else if (id >= QuickPresetHotKeyBaseId && id - QuickPresetHotKeyBaseId < _settings.Current.ScreenshotQuickPresets.Count)
                    await BeginScreenshotAsync(preset: _settings.Current.ScreenshotQuickPresets[id - QuickPresetHotKeyBaseId]);
            }
            catch (Exception error)
            {
                Log.Error("快捷键处理失败", error);
            }
        };

        _pinBoard = Track(new PinBoardManager(paths.Pins, _dispatcher));
        _trayWindow = new TrayWindow(
            _history,
            _settings,
            _pasteTarget,
            _store,
            _history.CopyUnrecordedImageAsync,
            () => _lastHistoryTab,
            () => _pinBoard.HasAnyClickThrough,
            () => _pinBoard.DisableAllClickThrough(),
            () => _pinBoard.HasRecentlyClosedPin,
            ReopenClosedPinAsync,
            _collectionExport,
            _clipboard,
            _sync,
            _deviceBar);
        _pinBoard.StateChanged += (_, _) => _trayWindow.RefreshPinControls();
        _trayWindow.TabChanged += (_, tab) => OnHistoryTabChanged(tab);
        _trayWindow.SettingsRequested += (_, _) => OpenSettings();
        _trayWindow.HistoryRequested += (_, _) => _historyWindow.Show();
        _trayWindow.Notice += (_, message) => _notifier.Show("PastePlus", message);
        _trayWindow.UtilitiesRequested += (_, qr) => OpenUtilities(qr);
        _trayWindow.PinRequested += async (_, record) => await PinRecordAsync(record);
        _trayWindow.CollageRequested += async (_, record) => await AddToCollageAsync(record);
        _trayWindow.TodoRequested += async (_, record) => await CreateTodoFromRecordAsync(record);
        _trayWindow.QrRequested += async (_, record) => await CreateQrFromRecordAsync(record);
        _tray.Clicked += (_, _) => { _historyWindow.HideForQuickAction(); _trayWindow.Toggle(_lastExternalTarget); };
        _tray.MenuRequested += (_, _) => ShowTrayMenu();

        _agentHost = Track(new AgentInboundHost(_history, _settings, _dispatcher));
        _updates = CreateUpdateService();
        _settings.Changed += (_, settings) => ApplySettings(settings);
        // 主题跟随系统时，系统切换深浅色要同步。事件在后台线程触发。
        _systemColors.ColorValuesChanged += (_, _) => _dispatcher.TryEnqueue(() =>
        {
            try { ApplyTheme(); }
            catch (Exception error) { Log.Error("同步系统深浅色失败", error); }
        });
        _instance.Activated += (_, command) => _dispatcher.TryEnqueue(() =>
        {
            try { RunCommand(command); }
            catch (Exception error) { Log.Error($"执行激活命令失败（{command ?? "show-history"}）", error); }
        });
        if (Environment.GetEnvironmentVariable("PASTEPLUS_WATCHDOG") == "1") _watchdog = new UiWatchdog(_dispatcher);
        ApplySettings(_settings.Current);
        _sync.Start();

        if (dataNotice is not null) _notifier.Show("PastePlus", dataNotice);
        AnnounceUpdateIfNeeded();
        if (_store.RestoredFromBackup is not null)
        {
            _notifier.Show("PastePlus", L("数据库文件损坏，已从最近一次备份恢复。", "Database was corrupted and has been restored from the latest backup."));
        }
        // 开机自启时安静地待在托盘里；用户手动打开时直接弹出面板，让人知道程序已经在运行。
        if (!_launchedAtLogin) ShowHistory();
        if (_launchCommand is not null) RunCommand(_launchCommand);
        _ = _pinBoard.RestoreOnLaunchAsync(_settings.Current.RestorePinsOnLaunch, CreateRestoredPinAsync);
    }

    /// <summary>跨设备同步。没有加入过同步的用户只多一个空的控制器，不读密钥，也不联网。</summary>
    private void CreateSync(AppPaths paths)
    {
        _sync = new SyncController(_settings, _history, _clipboard, new WindowsSyncPlatform(_foreground), paths.Sync, WindowsSyncPlatform.Configure);
        _sync.Hud.Changed += (_, _) =>
        {
            if (_syncHud is null && _sync.Hud.IsEmpty) return;
            _syncHud ??= new SyncHudWindow(_sync.Hud, Palette.For(_settings.Current), device => Palette.GroupColor(_sync.Devices.ColorOf(device)));
            _syncHud.Refresh();
        };
        _sync.Hud.ActionRequested += action =>
        {
            if (action is SyncHudAction.Reveal { Path: var path }) FileExplorer.Reveal(path);
            else RunCommand("settings:sync");
        };
        _deviceBar = new DeviceBar(_sync) { IsAnyPanelShown = () => VisiblePanel is not null };
        Track(new SessionResumeMonitor(_messageWindow)).Resumed += (_, _) => _sync.RefreshConnections();
    }

    /// <summary>正开着的历史面板。</summary>
    private IDeviceBarHost? VisiblePanel => _trayWindow?.IsPanelVisible == true ? _trayWindow : _historyWindow?.IsPanelVisible == true ? _historyWindow : null;

    /// <summary>历史面板的窗口配置（边框、透明背景）随形态不同，切换形态时重新创建窗口。</summary>
    private void CreateHistoryWindow()
    {
        _historyWindow = new HistoryWindow(
            _history,
            _settings,
            _pasteTarget,
            _foreground,
            _store,
            _history.CopyUnrecordedImageAsync,
            text => { _clipboard.WriteText(text); return Task.CompletedTask; },
            _settings.Current.HistoryPanelStyle,
            () => _lastHistoryTab,
            _collectionExport,
            _clipboard,
            EnqueuePasteQueue,
            PasteNextFromQueueAsync,
            () => _pasteQueue.IsActive,
            _sync,
            _deviceBar);
        _historyWindow.TabChanged += (_, tab) => OnHistoryTabChanged(tab);
        _historyWindow.UtilitiesRequested += (_, qr) => OpenUtilities(qr);
        _historyWindow.Notice += (_, message) => _notifier.Show("PastePlus", message);
        _historyWindow.SettingsRequested += (_, _) => OpenSettings();
        _historyWindow.PinRequested += async (_, record) => await PinRecordAsync(record);
        _historyWindow.CollageRequested += async (_, record) => await AddToCollageAsync(record);
        _historyWindow.TodoRequested += async (_, record) => await CreateTodoFromRecordAsync(record);
        _historyWindow.QrRequested += async (_, record) => await CreateQrFromRecordAsync(record);
        _historyWindow.ApplyClotheslineRailSoftness(_settings.Current.ClotheslineRailSoftness);
    }

    /// <summary>另一个实例转来的命令：null 打开历史面板；<c>settings:分区</c> 打开设置的那一页。</summary>
    private void RunCommand(string? command)
    {
        if (command is null) { ShowHistory(); return; }
        if (command.StartsWith("settings:", StringComparison.Ordinal))
        {
            OpenSettings();
            _settingsWindow?.ShowSection(command["settings:".Length..]);
        }
    }

    /// <summary>记下最近一个外部应用的窗口（托盘、任务栏和本程序自己的窗口不算）。</summary>
    private void RememberForeground()
    {
        var target = _pasteTarget.CaptureForeground();
        if (!target.IsEmpty) _lastExternalTarget = target;
    }

    /// <summary>
    /// 历史快捷键：「跟随光标」形态在鼠标旁弹出托盘同款紧凑面板（mac 0.18.11），
    /// 其他形态切换卡片栏 / 晾衣架面板。
    /// </summary>
    private void ToggleHistory()
    {
        Log.Info($"历史快捷键：{_settings.Current.HistoryPanelStyle}");
        if (_settings.Current.HistoryPanelStyle == HistoryPanelStyle.Cursor)
        {
            _historyWindow.HideForQuickAction();
            _trayWindow.ToggleAtCursor(_lastExternalTarget);
        }
        else
        {
            _trayWindow.Hide();
            _historyWindow.Toggle();
        }
    }

    /// <summary>启动、重复启动和托盘菜单“打开历史”：按当前形态打开历史面板。</summary>
    private void ShowHistory()
    {
        if (_settings.Current.HistoryPanelStyle == HistoryPanelStyle.Cursor) _trayWindow.ShowAtCursor(_lastExternalTarget);
        else _historyWindow.Show();
    }

    private void HandleTodoHotKey()
    {
        var settings = _settings.Current;
        var isCursor = settings.HistoryPanelStyle == HistoryPanelStyle.Cursor;
        var isVisible = isCursor ? _trayWindow.IsPanelVisible : _historyWindow.IsPanelVisible;
        var currentTab = isCursor ? _trayWindow.CurrentTab : _historyWindow.CurrentTab;
        switch (TodoShortcutRoutingPolicy.Resolve(settings.OpenTodoInHistoryPanel, settings.HistoryTabs, isVisible, currentTab))
        {
            case TodoShortcutAction.ToggleStandaloneTodoPanel:
                OpenUtilities(qr: false);
                break;
            case TodoShortcutAction.ShowHistoryOnTodos:
                if (isCursor)
                {
                    _historyWindow.HideForQuickAction();
                    _trayWindow.ShowAtCursor(_lastExternalTarget, HistoryTab.Todos);
                }
                else
                {
                    _trayWindow.Hide();
                    _historyWindow.Show(HistoryTab.Todos);
                }
                break;
            case TodoShortcutAction.SwitchVisibleHistoryToTodos:
                if (isCursor) _trayWindow.SelectTab(HistoryTab.Todos);
                else _historyWindow.SelectTab(HistoryTab.Todos, reload: true, clearSearch: true);
                break;
            case TodoShortcutAction.HideHistoryPanel:
                if (isCursor) _trayWindow.Hide();
                else _historyWindow.Hide();
                break;
        }
    }

    private async Task AddToCollageAsync(ClipboardRecord record)
    {
        try
        {
            if (_history.ImageFilePath(record) is { } path)
            {
                var bytes = await File.ReadAllBytesAsync(path);
                if (_shuttingDown) return;
                OpenCollage();
                if (_collageWindow is { } collage) await collage.AddAsync(bytes);
            }
            else
            {
                if (_shuttingDown) return;
                OpenCollage();
            }
            _historyWindow.HideForQuickAction();
        }
        catch (Exception error) { Log.Error("历史加入拼图失败", error); _notifier.Show("PastePlus", L("无法读取这张图片", "Unable to read this image")); }
    }

    private async Task CreateTodoFromRecordAsync(ClipboardRecord record)
    {
        try
        {
            var window = OpenUtilities(qr: false);
            _historyWindow.HideForQuickAction();
            await window.EditTodoAsync(new() { Title = record.Preview, Detail = record.Text ?? "", SourceId = record.Id });
        }
        catch (Exception error) { Log.Error("历史转待办失败", error); _notifier.Show("PastePlus", L("无法创建待办，请重试", "Unable to create todo. Please try again.")); }
    }

    private async Task CreateQrFromRecordAsync(ClipboardRecord record)
    {
        try
        {
            var text = record.Text ?? record.Preview; var png = await QrImages.GenerateAsync(text); var id = Guid.NewGuid();
            var root = Path.Combine(AppPaths.Default.Root, "QRCodes"); Directory.CreateDirectory(root);
            var name = id.ToString("N") + ".png"; await File.WriteAllBytesAsync(Path.Combine(root, name), png);
            try { _store.SaveQr(new(id, text, name, record.Id, DateTimeOffset.UtcNow)); } catch { File.Delete(Path.Combine(root, name)); throw; }
            _historyWindow.HideForQuickAction(); OpenUtilities(qr: true);
        }
        catch (Exception error) { Log.Error("历史生成二维码失败", error); _notifier.Show("PastePlus", error.Message); }
    }

    /// <summary>快捷键注册失败时提醒；单独的 Print Screen 多半是被 Windows 截图工具占用，直接告诉用户去哪里关。</summary>
    private void NotifyHotKeyConflict(HotKey hotKey, string detail) =>
        _notifier.Show(L("快捷键冲突", "Shortcut Conflict"), hotKey.IsBarePrintScreen
            ? L("Print Screen 已被占用。请在 Windows 键盘设置里关闭「使用 Print Screen 键打开屏幕捕获」，再重启 PastePlus。", "Print Screen is already in use. Turn off \"Use the Print screen key to open screen capture\" in Windows keyboard settings, then restart PastePlus.")
            : detail);

    private void ApplyWinVTakeover(bool enabled)
    {
        _winVResume?.Dispose();
        _winVResume = null;
        _winV?.Dispose();
        _winV = null;
        _hotKeys.Unregister(WinVHotKeyId);
        if (!enabled) return;

        InstallWinVTakeover(notifyFailure: true);
        // 系统极度卡顿时 Windows 会悄悄摘掉键盘钩子且不通知程序，唤醒和解锁后重新安装一次。
        _winVResume = new SessionResumeMonitor(_messageWindow);
        _winVResume.Resumed += (_, _) => _dispatcher.TryEnqueue(() =>
        {
            try
            {
                if (_shuttingDown || _winVResume is null) return;
                // 之前就没装上时已经提醒过，不在每次解锁时重复打扰。
                InstallWinVTakeover(notifyFailure: _winV is not null);
            }
            catch (Exception error) { Log.Error("重新接管 Win+V 失败", error); }
        });
    }

    private void InstallWinVTakeover(bool notifyFailure)
    {
        _winV?.Dispose();
        _winV = null;
        var markerRegistered = _hotKeys.Register(WinVHotKeyId, WinVTakeover.MarkerHotKey);
        var takeover = new WinVTakeover(markerRegistered, () => _dispatcher.TryEnqueue(() =>
        {
            try { if (!_shuttingDown) ToggleHistory(); }
            catch (Exception error) { Log.Error("Win+V 打开历史面板失败", error); }
        }));
        if (takeover.IsInstalled)
        {
            _winV = takeover;
            return;
        }
        takeover.Dispose();
        _hotKeys.Unregister(WinVHotKeyId);
        if (notifyFailure) _notifier.Show("PastePlus", L("无法接管 Win+V，可能被安全软件阻止。历史面板的其他快捷键不受影响。", "Couldn't take over Win+V; security software may be blocking it. Your other history shortcut still works."));
    }

    private void ApplySettings(AppSettings settings)
    {
        if (_shuttingDown) return;
        var previous = _appliedSettings;
        _agentHost.Apply(settings.EnableAgentCli);
        if (settings.Sync != previous?.Sync) _sync.SettingsDidChange();
        // 换了引擎或档位就丢掉已建的离线识别引擎；只改空闲时间则刷新计时器。
        if (previous is null || settings.OcrEnginePreference != previous.OcrEnginePreference || settings.OcrModelVariant != previous.OcrModelVariant)
        {
            OcrService.Reset();
        }
        else if (settings.OcrIdleReleaseSeconds != previous.OcrIdleReleaseSeconds)
        {
            OcrService.UpdateIdlePolicy();
        }
        var languageChanged = previous is null || settings.Language != previous.Language;
        if (languageChanged)
        {
            PastePlus.Core.Localization.AppLocalization.SetPreference(settings.Language);
        }
        var styleChanged = settings.HistoryPanelStyle != _historyWindow.Style;
        if (styleChanged)
        {
            _historyWindow.Destroy();
            CreateHistoryWindow();
        }

        if (previous is null || settings.HistoryHotKey != previous.HistoryHotKey)
        {
            if (!_hotKeys.Register(HistoryHotKeyId, settings.HistoryHotKey))
            {
                Log.Info($"历史快捷键 {settings.HistoryHotKey} 注册失败（被其他程序占用）");
                NotifyHotKeyConflict(settings.HistoryHotKey, L($"{settings.HistoryHotKey} 已被其他程序占用，请在设置中更换。", $"{settings.HistoryHotKey} is already in use by another app. Change it in Settings."));
            }
        }
        if (settings.TakeOverWinV != (previous?.TakeOverWinV ?? false)) ApplyWinVTakeover(settings.TakeOverWinV);
        if (previous is null || settings.ScreenshotHotKey != previous.ScreenshotHotKey)
        {
            if (!_hotKeys.Register(ScreenshotHotKeyId, settings.ScreenshotHotKey))
                NotifyHotKeyConflict(settings.ScreenshotHotKey, L($"{settings.ScreenshotHotKey} 已被占用，请在设置中更换截图快捷键。", $"{settings.ScreenshotHotKey} is already in use. Change the screenshot shortcut in Settings."));
        }
        if (previous is null || settings.OcrHotKey != previous.OcrHotKey)
        {
            if (!_hotKeys.Register(OcrHotKeyId, settings.OcrHotKey))
                NotifyHotKeyConflict(settings.OcrHotKey, L($"{settings.OcrHotKey} 已被占用，请在设置中更换 OCR 快捷键。", $"{settings.OcrHotKey} is already in use. Change the OCR shortcut in Settings."));
        }
        if (previous is null || settings.TranslateHotKey != previous.TranslateHotKey)
        {
            if (!_hotKeys.Register(TranslateHotKeyId, settings.TranslateHotKey))
                NotifyHotKeyConflict(settings.TranslateHotKey, L($"{settings.TranslateHotKey} 已被占用，请在设置中更换截图翻译快捷键。", $"{settings.TranslateHotKey} is already in use. Change the screenshot translate shortcut in Settings."));
        }
        if (previous is null || settings.RecordHotKey != previous.RecordHotKey)
        {
            if (!_hotKeys.Register(RecordHotKeyId, settings.RecordHotKey))
                NotifyHotKeyConflict(settings.RecordHotKey, L($"{settings.RecordHotKey} 已被占用，请在设置中更换区域录屏快捷键。", $"{settings.RecordHotKey} is already in use. Change the direct record shortcut in Settings."));
        }
        if (previous is null || settings.CollageHotKey != previous.CollageHotKey)
        {
            if (!_hotKeys.Register(CollageHotKeyId, settings.CollageHotKey))
                NotifyHotKeyConflict(settings.CollageHotKey, L("拼图快捷键已被占用", "Collage shortcut is already in use."));
        }
        if (previous is null || settings.TodoHotKey != previous.TodoHotKey)
        {
            if (!_hotKeys.Register(TodoHotKeyId, settings.TodoHotKey))
                NotifyHotKeyConflict(settings.TodoHotKey, L("待办快捷键已被占用", "Todos shortcut is already in use."));
        }
        var currentPinCt = settings.PinClickThroughToggleHotKey;
        var previousPinCt = previous?.PinClickThroughToggleHotKey ?? HotKey.Unset;
        if (previous is null || currentPinCt != previousPinCt)
        {
            if (!_hotKeys.Register(PinClickThroughHotKeyId, currentPinCt))
                NotifyHotKeyConflict(currentPinCt, L($"{currentPinCt} 已被占用，请在设置中更换贴图穿透快捷键。", $"{currentPinCt} is already in use. Change the pin click-through shortcut in Settings."));
        }
        var currentQueueNext = settings.PasteQueueNextHotKey;
        var previousQueueNext = previous?.PasteQueueNextHotKey ?? HotKey.Unset;
        if (previous is null || currentQueueNext != previousQueueNext)
        {
            if (!_hotKeys.Register(PasteQueueNextHotKeyId, currentQueueNext))
                NotifyHotKeyConflict(currentQueueNext, L($"{currentQueueNext} 已被占用，请在设置中更换顺序粘贴快捷键。", $"{currentQueueNext} is already in use. Change the paste queue shortcut in Settings."));
        }
        var currentPlainPaste = settings.PastePlainTextHotKey;
        var previousPlainPaste = previous?.PastePlainTextHotKey ?? HotKey.Unset;
        if (previous is null || currentPlainPaste != previousPlainPaste)
        {
            if (!_hotKeys.Register(PastePlainTextHotKeyId, currentPlainPaste))
                NotifyHotKeyConflict(currentPlainPaste, L($"{currentPlainPaste} 已被占用，请在设置中更换纯文本粘贴快捷键。", $"{currentPlainPaste} is already in use. Change the paste-as-plain-text shortcut in Settings."));
        }
        if (previous is not null && !previous.IndexClipboardImagesWithOcr && settings.IndexClipboardImagesWithOcr)
        {
            _ocrIndexer?.Trigger(TimeSpan.FromMilliseconds(200));
        }
        if (previous is null || !QuickActionsHotKeysEqual(previous.QuickActions, settings.QuickActions))
        {
            foreach (var id in _quickActionIds) _hotKeys.Unregister(id);
            _quickActionIds.Clear();
            for (var index = 0; index < settings.QuickActions.Count; index++)
            {
                var binding = settings.QuickActions[index];
                var id = QuickActionHotKeyBaseId + index;
                if (!_hotKeys.Register(id, binding.HotKey))
                    NotifyHotKeyConflict(binding.HotKey, L($"{binding.Title} 的 {binding.HotKey} 已被占用，请在设置中更换。", $"{binding.HotKey} for {binding.Title} is already in use. Change it in Settings."));
                else _quickActionIds.Add(id);
            }
        }
        if (previous is null || !QuickPresetsHotKeysEqual(previous.ScreenshotQuickPresets, settings.ScreenshotQuickPresets))
        {
            foreach (var id in _quickPresetIds) _hotKeys.Unregister(id);
            _quickPresetIds.Clear();
            for (var index = 0; index < settings.ScreenshotQuickPresets.Count; index++)
            {
                var preset = settings.ScreenshotQuickPresets[index];
                var hotKey = preset.EffectiveHotKey;
                var id = QuickPresetHotKeyBaseId + index;
                if (!_hotKeys.Register(id, hotKey))
                    NotifyHotKeyConflict(hotKey, L($"截图预设「{preset.DisplayTitle}」的 {hotKey} 已被占用，请在设置中更换。", $"{hotKey} for preset \"{preset.DisplayTitle}\" is already in use. Change it in Settings."));
                else if (hotKey.IsAssigned) _quickPresetIds.Add(id);
            }
        }

        if (previous is null || styleChanged || settings.HistoryPanelPlacement != previous.HistoryPanelPlacement)
            _historyWindow.ApplyPreferences();
        if (previous is null || !Equals(settings.HistoryTabs, previous.HistoryTabs))
        {
            if (_lastHistoryTab is { } last && !settings.HistoryTabs.IsVisible(last))
            {
                OnHistoryTabChanged(settings.HistoryTabs.ResolveTab(last));
            }
            _historyWindow.ApplyTabSettings();
            _trayWindow.ApplyTabSettings();
        }
        if (previous is null
            || styleChanged
            || settings.Theme != previous.Theme
            || settings.ThemeStyle != previous.ThemeStyle
            || !Equals(settings.ThemePalettes, previous.ThemePalettes)
            || !Equals(settings.ThemeStyleSurfaceOpacity, previous.ThemeStyleSurfaceOpacity)
            || !Equals(settings.ThemeStyleSurfaceSolidity, previous.ThemeStyleSurfaceSolidity))
            ApplyTheme();
        else if (!Equals(settings.PanelBackdrop, previous.PanelBackdrop))
        {
            _backdropStore.UpdateSettings(settings.PanelBackdrop);
            _historyWindow.ApplyPanelBackdrop(settings.PanelBackdrop, _backdropStore, Palette.For(settings));
        }
        if (previous is null || styleChanged || !Equals(settings.ClotheslineRailSoftness, previous.ClotheslineRailSoftness))
        {
            _historyWindow.ApplyClotheslineRailSoftness(settings.ClotheslineRailSoftness);
        }
        if (previous is null || !Equals(settings.SoundFeedback, previous.SoundFeedback))
        {
            _soundFeedback.UpdateSettings(settings.SoundFeedback);
        }
        if (previous is not null && languageChanged)
            ApplyLanguage();
        if (_updates is { } updates && (previous is null
            || settings.AutoCheckUpdates != previous.AutoCheckUpdates
            || settings.AutoInstallUpdates != previous.AutoInstallUpdates
            || settings.ReceiveBetaUpdates != previous.ReceiveBetaUpdates))
        {
            var turnedOn = settings.AutoInstallUpdates && !updates.AutomaticInstall;
            var betaTurnedOn = settings.ReceiveBetaUpdates && !updates.IncludeBeta;
            updates.AutomaticChecks = settings.AutoCheckUpdates;
            updates.AutomaticInstall = settings.AutoInstallUpdates;
            updates.IncludeBeta = settings.ReceiveBetaUpdates;
            if (!settings.AutoInstallUpdates) { _installTimer?.Stop(); _installTimer = null; }
            // 刚打开“自动下载并安装”：已经下载好的马上进入空闲安装，没下载的马上查一次（mac 同样）。
            if (turnedOn && updates.State.Status == UpdateStatus.ReadyToRestart) InstallWhenIdle();
            else if ((turnedOn && settings.AutoCheckUpdates || betaTurnedOn) && !UpdateConfig.IsBackgroundCheckDisabled)
                _ = updates.CheckAndDownloadAsync(download: settings.AutoInstallUpdates);
        }
        _appliedSettings = settings;
    }

    private static bool QuickActionsHotKeysEqual(IReadOnlyList<QuickActionBinding> left, IReadOnlyList<QuickActionBinding> right)
    {
        if (ReferenceEquals(left, right)) return true;
        if (left.Count != right.Count) return false;
        for (var index = 0; index < left.Count; index++)
        {
            if (left[index].HotKey != right[index].HotKey) return false;
        }
        return true;
    }

    private static bool QuickPresetsHotKeysEqual(IReadOnlyList<ScreenshotQuickPreset> left, IReadOnlyList<ScreenshotQuickPreset> right)
    {
        if (ReferenceEquals(left, right)) return true;
        if (left.Count != right.Count) return false;
        for (var index = 0; index < left.Count; index++)
        {
            if (left[index].EffectiveHotKey != right[index].EffectiveHotKey) return false;
        }
        return true;
    }

    /// <summary>先捕获外部目标，再后台查询完整历史，避免面板焦点覆盖粘贴目标。</summary>
    private async Task RunQuickActionAsync(QuickActionBinding binding)
    {
        var target = _historyWindow.QuickActionTarget;
        try
        {
            var record = await Task.Run(() => _history.Query(binding.HistoryQuery).Records.FirstOrDefault());
            if (record is null) { _notifier.Show("PastePlus", L("这个位置还没有记录。", "No item at this position yet.")); return; }
            if (binding.Action == QuickAction.Download)
            {
                var directory = ExportPaths.ResolveExportDirectory(_settings.Current);
                var format = _settings.Current.ImageExportFormat;
                await ClipboardRecordExport.SaveAsync(
                    record,
                    _history.ImageFilePath(record),
                    directory,
                    format,
                    path => PastePlus.Native.Clipboard.ImageCodec.TranscodeFileAsync(path, format));
                _notifier.Show("PastePlus", ExportPaths.SavedNotice(directory) + L("。", "."));
            }
            else if (binding.Action == QuickAction.Pin) await PinRecordAsync(record);
            // 面板开着就让卡片自己飞进设备，不收起面板。
            else if (binding.Action == QuickAction.SendToDevice) _deviceBar.SendFromShortcut(record, binding.DeviceId, VisiblePanel);
            else if (binding.Action == QuickAction.SendToPreferredAgent)
            {
                _historyWindow.HideForQuickAction();
                var agent = AgentOutboundService.ResolvePreferredAgent(_settings.Current);
                var notice = await AgentOutboundService.SendToAgentAsync(record, agent, _history, _clipboard, _pasteTarget, _settings.Current.AgentImageMaxPixelEdge);
                _notifier.Show("PastePlus", notice);
            }
            else
            {
                _historyWindow.HideForQuickAction();
                if (await _history.PasteAsync(record, target) == PastePlus.Core.Platform.PasteOutcome.CopiedOnly)
                    _notifier.Show("PastePlus", L("已复制到剪贴板，请在目标窗口手动粘贴。", "Copied to clipboard. Paste manually in the target window."));
            }
        }
        catch (Exception error)
        {
            Log.Error("快速操作失败", error);
            _notifier.Show("PastePlus", L("无法完成快速操作，请检查记录文件和目标应用。", "Quick action failed. Check the item file and target app."));
        }
    }

    private void ApplyTheme()
    {
        var settings = _settings.Current;
        var palette = Palette.For(settings);
        _backdropStore.UpdateSettings(settings.PanelBackdrop);
        _historyWindow.ApplyTheme(palette);
        _historyWindow.ApplyPanelBackdrop(settings.PanelBackdrop, _backdropStore, palette);
        _historyWindow.ApplyClotheslineRailSoftness(settings.ClotheslineRailSoftness);
        _settingsWindow?.ApplyTheme(settings);
        _trayWindow.ApplyTheme(palette);
        _syncHud?.ApplyTheme(palette);
        _collageWindow?.ApplyTheme(palette);
        _pinBoard.ApplyTheme(palette);
        foreach (var window in _utilities) window.ApplyTheme(palette);
    }

    private void ApplyLanguage()
    {
        _historyWindow.ApplyLanguage();
        _settingsWindow?.ApplyLanguage();
        _trayWindow.ApplyLanguage();
        _syncHud?.ApplyLanguage();
        foreach (var window in _utilities) window.ApplyLanguage();
    }

    /// <summary>启动时清理一次过期记录，之后每天一次。</summary>
    private void StartMaintenance()
    {
        _ = Task.Run(_history.RunMaintenance);
        _maintenanceTimer = _dispatcher.CreateTimer();
        _maintenanceTimer.Interval = TimeSpan.FromDays(1);
        _maintenanceTimer.Tick += (_, _) => Task.Run(_history.RunMaintenance);
        _maintenanceTimer.Start();
    }

    private UpdateService? CreateUpdateService()
    {
        if (!UpdateConfig.IsConfigured)
        {
            Log.Warn("未配置更新公钥，不检查更新");
            return null;
        }
        var source = new SignedFeedSource(UpdateConfig.FeedUrl, UpdateConfig.PublicKey)
        {
            IncludeBeta = _settings.Current.ReceiveBetaUpdates,
        };
        var manager = new UpdateManager(source, null, null);
        var updates = new UpdateService(manager, source)
        {
            AutomaticChecks = _settings.Current.AutoCheckUpdates,
            AutomaticInstall = _settings.Current.AutoInstallUpdates,
            IncludeBeta = _settings.Current.ReceiveBetaUpdates,
        };
        updates.StateChanged += (_, state) => _dispatcher.TryEnqueue(() => OnUpdateState(state));
        if (UpdateConfig.IsBackgroundCheckDisabled)
            Log.Info("已通过 PASTEPLUS_DISABLE_UPDATES 跳过后台更新检查");
        else
            updates.StartBackgroundChecks();
        return updates;
    }

    private void AnnounceUpdateIfNeeded()
    {
        var versionFile = AppPaths.Default.LastVersionFile;
        string? previous = null;
        try
        {
            if (File.Exists(versionFile))
            {
                previous = File.ReadAllText(versionFile).Trim();
            }
        }
        catch (Exception error)
        {
            Log.Warn($"读取上次运行版本号失败：{error.Message}");
        }

        var current = AppInfo.Version;
        if (!string.Equals(previous, current, StringComparison.Ordinal))
        {
            try
            {
                File.WriteAllText(versionFile, current);
            }
            catch (Exception error)
            {
                Log.Warn($"写入当前版本号失败：{error.Message}");
            }
        }

        if (!UpdateAnnouncementPolicy.ShouldAnnounceUpdate(previous, current, _updated)) return;

        Log.Info($"版本更新完成：{previous ?? "-"} -> {AppInfo.VersionLabel}（auto={_updated}）");
        _notifier.ShowWithLink(
            L($"PastePlus 已更新到 v{current}", $"PastePlus updated to v{current}"),
            _updated
                ? L("新版本已自动安装并重新打开，点击查看本次更新内容。", "The new version was installed automatically. Click to see what's new.")
                : L("新版本已安装完成，点击查看本次更新内容。", "The update is installed. Click to see what's new."),
            L("查看更新内容", "View Release Notes"),
            UpdateConfig.ChangelogUri(current));
    }

    /// <summary>
    /// 与 mac 相同：开了自动安装就在空闲时安装并重新打开；没开时用系统通知告诉用户有新版本（每个版本只提醒一次）。
    /// </summary>
    private void OnUpdateState(UpdateState state)
    {
        if (_shuttingDown) return;
        if (state.Status == UpdateStatus.Available && state.Version != _announcedVersion)
        {
            _announcedVersion = state.Version;
            _notifier.ShowWithLink(
                L($"PastePlus v{state.Version} 可以更新了", $"PastePlus v{state.Version} is available"),
                L("打开设置 › 关于与支持，或右键托盘图标选择“下载并安装”。", "Open Settings › About & Support, or right-click the tray icon and choose Download & Install."),
                L("查看更新内容", "View Release Notes"),
                UpdateConfig.ChangelogUri(state.Version));
        }
        else if (state.Status == UpdateStatus.ReadyToRestart)
        {
            if (_settings.Current.AutoInstallUpdates) InstallWhenIdle();
            else
            {
                _notifier.ShowWithLink(
                    L("PastePlus 有新版本", "PastePlus Update Ready"),
                    L($"v{state.Version} 已下载，右键托盘图标选择“重启更新”。", $"v{state.Version} is downloaded. Right-click the tray icon and choose Restart to Update."),
                    L("查看更新内容", "View Release Notes"),
                    UpdateConfig.ChangelogUri(state.Version));
            }
        }
    }

    /// <summary>
    /// 空闲时安装：面板、设置、钉图、截图、拼图、待办、录屏都关着才重启，否则 30 秒后再看（mac installPendingUpdateWhenIdle）。
    /// 用户一直在用也没关系，退出程序时同样会安装。
    /// </summary>
    private void InstallWhenIdle()
    {
        if (_shuttingDown || _updates?.State.Status != UpdateStatus.ReadyToRestart || !_settings.Current.AutoInstallUpdates) return;
        if (!IsBusyForUpdate())
        {
            _installTimer?.Stop();
            RestartForUpdate(automatic: true);
            return;
        }
        if (_installTimer is not null) return;
        _installTimer = _dispatcher.CreateTimer();
        _installTimer.Interval = TimeSpan.FromSeconds(30);
        _installTimer.Tick += (_, _) => InstallWhenIdle();
        _installTimer.Start();
    }

    private bool IsBusyForUpdate() =>
        _historyWindow.AppWindow.IsVisible || _trayWindow.AppWindow.IsVisible || _settingsWindow is not null
        || _captureFlight.IsInFlight || _captureWindows.Count > 0 || _pinBoard.OpenPinCount > 0 || _collageWindow is not null
        || _utilities.Count > 0 || _mediaWindows.Count > 0;

    private void ShowTrayMenu()
    {
        var paused = _settings.Current.IsMonitoringPaused;
        var updateItem = _updates?.State.Status switch
        {
            UpdateStatus.ReadyToRestart => new TrayMenuItem(TrayCommand.Update, L($"重启更新到 v{_updates.State.Version}", $"Restart to Update to v{_updates.State.Version}")),
            UpdateStatus.Available => new TrayMenuItem(TrayCommand.Update, L($"下载并安装 v{_updates.State.Version}", $"Download & Install v{_updates.State.Version}")),
            _ => new TrayMenuItem(TrayCommand.Update, L("检查更新", "Check for Updates")),
        };

        var items = new List<TrayMenuItem>
        {
            new(TrayCommand.OpenHistory, $"{L("打开历史", "Open History")}\t{_settings.Current.HistoryHotKey}"),
            new(TrayCommand.Screenshot, $"{L("区域截图", "Capture Region")}\t{_settings.Current.ScreenshotHotKey}"),
            new(TrayCommand.Collage, L("拼图", "Collage")),
            new(TrayCommand.Todos, L("待办", "Todos")),
            new(TrayCommand.Qr, L("二维码", "QR Codes")),
        };
        if (_pinBoard.HasAnyClickThrough)
        {
            var ctHotKey = _settings.Current.PinClickThroughToggleHotKey;
            var ctLabel = ctHotKey.IsAssigned
                ? $"{L("取消全部贴图穿透", "Disable All Pin Click-Through")}\t{ctHotKey}"
                : L("取消全部贴图穿透", "Disable All Pin Click-Through");
            items.Add(new TrayMenuItem(TrayCommand.DisablePinClickThrough, ctLabel));
        }
        if (_pinBoard.HasRecentlyClosedPin)
            items.Add(new TrayMenuItem(TrayCommand.ReopenClosedPin, L("恢复最近关闭的贴图", "Reopen Closed Pin")));
        items.AddRange(
        [
            new TrayMenuItem(TrayCommand.ClearClipboardFormatting, L("清除当前剪贴板格式", "Clear Clipboard Formatting")),
            new TrayMenuItem(TrayCommand.TogglePause, L("暂停记录剪贴板", "Pause Clipboard Monitoring"), paused),
            TrayMenuItem.Separator,
            new TrayMenuItem(TrayCommand.Settings, L("设置…", "Settings…")),
            updateItem,
            new TrayMenuItem(TrayCommand.Changelog, L("更新日志", "Release Notes")),
            TrayMenuItem.Separator,
            new TrayMenuItem(TrayCommand.Quit, L("退出 PastePlus", "Quit PastePlus")),
        ]);

        var selected = _tray.ShowMenu(items);

        switch (selected)
        {
            case TrayCommand.OpenHistory:
                ShowHistory();
                break;
            case TrayCommand.Screenshot:
                _ = BeginScreenshotAsync();
                break;
            case TrayCommand.Collage: OpenCollage(); break;
            case TrayCommand.Todos: OpenUtilities(qr: false); break;
            case TrayCommand.Qr: OpenUtilities(qr: true); break;
            case TrayCommand.DisablePinClickThrough:
                _pinBoard.DisableAllClickThrough();
                _notifier.Show("PastePlus", L("已取消全部贴图点击穿透。", "Disabled click-through on all pins."));
                break;
            case TrayCommand.ReopenClosedPin:
                _ = ReopenClosedPinAsync();
                break;
            case TrayCommand.ClearClipboardFormatting:
                _ = ClearCurrentClipboardFormattingAsync();
                break;
            case TrayCommand.TogglePause:
                _settings.Update(s => s with { IsMonitoringPaused = !paused });
                break;
            case TrayCommand.Settings:
                OpenSettings();
                break;
            case TrayCommand.Update:
                OnUpdateCommand();
                break;
            case TrayCommand.Changelog:
                ExternalLinks.Open(UpdateConfig.ChangelogUri(AppInfo.Version));
                break;
            case TrayCommand.Quit:
                Quit();
                break;
        }
    }

    private void OnUpdateCommand()
    {
        if (_updates is null)
        {
            _notifier.Show("PastePlus", L("当前版本没有配置自动更新。", "Automatic updates are not configured in this build."));
            return;
        }
        if (_updates.State.Status == UpdateStatus.ReadyToRestart)
        {
            RestartForUpdate();
            return;
        }
        if (_updates.State.Status == UpdateStatus.Available)
        {
            _ = _updates.CheckAndDownloadAsync();
            return;
        }
        OpenSettings();
        _settingsWindow?.ShowUpdates();
    }

    /// <summary>先冻结所有屏幕，再显示遮罩，避免截到截图窗口自身。</summary>
    private async Task BeginScreenshotAsync(ScreenshotCapturePostSelectionAction postSelectionAction = ScreenshotCapturePostSelectionAction.None, ScreenshotQuickPreset? preset = null)
    {
        if (_shuttingDown || _captureWindows.Count > 0) return;
        var decision = _captureFlight.RequestStart(new ScreenshotCaptureIntent(postSelectionAction, preset));
        if (decision.IsCoalesced)
        {
            Log.Info($"截图触发已合并到在途抓屏（action={postSelectionAction}，preset={preset?.DisplayTitle ?? "-"}）");
            return;
        }

        var startToken = decision.Token;
        _trayWindow.Hide();
        try
        {
            var displays = DisplayArea.FindAll();
            var areas = new Windows.Graphics.RectInt32[displays.Count];
            for (var index = 0; index < areas.Length; index++) areas[index] = displays[index].OuterBounds;
            // 窗口快照（只用不发消息的 user32 调用）和冻结画面并行做；快照一出来就在后台预热指针所在窗口的元素缓存，
            // 与冻结、解码、露出遮罩这段时间重叠，第一次悬停直接命中缓存。
            var hdrEnabled = _settings.Current.ScreenshotHdrToneMapping;
            var windowsTask = Task.Run(CaptureWindows.Snapshot);
            var framesTask = Task.Run(() => areas.Select(area => ScreenCapture.Freeze(area.X, area.Y, area.Width, area.Height, enableHdrToneMapping: hdrEnabled)).ToArray());
            var windows = await windowsTask;
            var spatialIndex = _captureIndex = new CaptureSpatialIndex();
            PrewarmCaptureElements(windows, spatialIndex);
            var frames = await framesTask;
            if (_shuttingDown) return;
            if (_captureFlight.Complete(startToken) is not { } intent) return;
            var monitors = new MonitorSurface[frames.Length];
            for (var index = 0; index < frames.Length; index++)
            {
                var f = frames[index];
                var dpi = WindowHelper.DpiForRect(f.X, f.Y, f.Width, f.Height);
                monitors[index] = new MonitorSurface(index, f.X, f.Y, f.Width, f.Height, dpi / 96.0, f.Width, f.Height);
            }
            var session = _captureSession = new MultiMonitorCaptureSession(
                _dispatcher,
                monitors,
                frames,
                Palette.For(_settings.Current),
                _settings,
                CopyScreenshotImageAsync,
                _history.CopyTextAsync,
                PinScreenshotAsync,
                EndScreenshot,
                message => _notifier.Show("PastePlus", message),
                TrackMediaWindow,
                onScreenshotSaved: () => _soundFeedback.Play(SoundFeedbackEvent.ScreenshotCaptured));
            for (var index = 0; index < frames.Length; index++)
            {
                var frame = frames[index];
                var placement = (frame.X, frame.Y, frame.Width, frame.Height, WindowHelper.DpiForRect(frame.X, frame.Y, frame.Width, frame.Height));
                var reused = _captureHosts.FindIndex(candidate => candidate.Placement == placement);
                CaptureHost host;
                if (reused >= 0) { host = _captureHosts[reused]; _captureHosts.RemoveAt(reused); }
                else host = new CaptureHost();
                host.Placement = placement;
                try
                {
                    var window = new ScreenshotWindow(host, frame, Palette.For(_settings.Current), windows, _settings, CopyScreenshotImageAsync, _history.CopyTextAsync, PinScreenshotAsync, EndScreenshot,
                        message => _notifier.Show("PastePlus", message), spatialIndex: spatialIndex, session: session, monitorIndex: index,
                        openAgentSettings: () => { OpenSettings(); _settingsWindow?.ShowSection("agents"); },
                        onScreenshotSaved: () => _soundFeedback.Play(SoundFeedbackEvent.ScreenshotCaptured)) { PostSelectionIntent = intent.PostSelectionAction, ActivePreset = intent.Preset };
                    window.MediaWindowOpened += (_, media) => TrackMediaWindow(media);
                    session.RegisterWindow(window);
                    _captureWindows.Add(window);
                    await window.PrepareAsync();
                    if (_shuttingDown) { EndScreenshot(); return; }
                }
                catch
                {
                    if (!_captureWindows.Any(existing => ReferenceEquals(existing.Host, host))) host.Destroy();
                    throw;
                }
            }
            if (_shuttingDown) { EndScreenshot(); return; }
            var (cursorX, cursorY) = WindowHelper.CursorPosition();
            for (var index = 0; index < frames.Length; index++)
            {
                var frame = frames[index];
                _captureWindows[index].Present(cursorX >= frame.X && cursorX < frame.X + frame.Width && cursorY >= frame.Y && cursorY < frame.Y + frame.Height);
            }
            // 屏幕布局或缩放变了：没对上任何一块屏幕的旧宿主不会再用到，关掉。
            foreach (var stale in _captureHosts) stale.Destroy();
            _captureHosts.Clear();
        }
        catch (Exception error)
        {
            EndScreenshot();
            if (!_shuttingDown)
            {
                Log.Error("开始截图失败", error);
                _notifier.Show("PastePlus", L("无法开始截图，请检查屏幕状态后重试。", "Unable to start screenshot. Check display state and try again."));
            }
        }
        finally { _captureFlight.FinishIfMatching(startToken); }
    }

    private void TrackMediaWindow(Window media)
    {
        _mediaWindows.Add(media);
        if (media is RecordingWindow recording)
        {
            recording.RecordingStarting += () => _soundFeedback.Play(SoundFeedbackEvent.RecordingStarted);
            recording.RecordingStopped += () => _soundFeedback.Play(SoundFeedbackEvent.RecordingStopped);
            recording.RecordingActiveChanged += active =>
            {
                if (active) Interlocked.Increment(ref _activeRecordingCount);
                else Interlocked.Decrement(ref _activeRecordingCount);
            };
        }
        media.WhenClosed(() => { _mediaWindows.Remove(media); MemoryTrim.Schedule(); });
    }

    private async Task CopyScreenshotImageAsync(byte[] png)
    {
        await _history.CopyImageAsync(png);
        _soundFeedback.Play(SoundFeedbackEvent.ScreenshotCaptured);
    }

    private void EndScreenshot()
    {
        _captureFlight.Cancel();
        _captureSession = null;
        foreach (var window in _captureWindows)
        {
            window.Dismiss();
            // 最多留 4 个（四块屏）；宿主隐藏着等下次截图。
            if (!_shuttingDown && _captureHosts.Count < 4) _captureHosts.Add(window.Host);
            else window.Host.Destroy();
        }
        _captureWindows.Clear();
        // 会话结束：停掉后台识别、清空元素缓存（只存几何，不持有任何 COM 对象）。
        CaptureElementDetector.Shared.CancelAll();
        CaptureElementDetector.Shared.ResetSession();
        _captureIndex?.Clear();
        _captureIndex = null;
        if (!_shuttingDown) MemoryTrim.Schedule();
    }

    /// <summary>指针所在顶层窗口：普通窗口在后台做有上限的整树快照，Chromium / Electron 在指针处做一次点导向下降。</summary>
    private static void PrewarmCaptureElements(IReadOnlyList<CaptureWindowInfo> windows, CaptureSpatialIndex index)
    {
        try
        {
            var (cursorX, cursorY) = WindowHelper.CursorPosition();
            if (CaptureElementPolicy.WindowAt(windows, cursorX, cursorY) is not { } window) return;
            var scale = WindowHelper.DpiForRect(cursorX, cursorY, 1, 1) / 96.0;
            var child = CaptureElementPolicy.HitChildren(window, cursorX, cursorY, scale).DeepestHandle;
            CaptureElementDetector.Shared.Prewarm(new CaptureElementRequest(window.Handle, child != 0 ? child : window.Handle, window.ProcessId, window.Bounds, cursorX, cursorY)
            {
                TopWindowClass = window.ClassName,
                Index = index,
                Scale = scale,
            });
        }
        catch (Exception error) { Log.Error("截图元素预热失败", error); }
    }

    private PinWindowServices CreatePinServices() =>
        new(_history, _settings, _history.CopyUnrecordedImageAsync, AddPngToCollageAsync, message => _notifier.Show("PastePlus", message),
            EditPinAnnotationsAsync, () => _pinBoard.HasRecentlyClosedPin, ReopenClosedPinAsync, _clipboard, _pasteTarget);

    private void EnqueuePasteQueue(IReadOnlyList<ClipboardRecord> records, PasteQueueOrder order)
    {
        if (records.Count == 0) return;
        _pasteQueue.Enqueue(records, order);
        string modeLabel = order == PasteQueueOrder.Fifo ? L("正序", "FIFO") : L("倒序", "LIFO");
        var key = _settings.Current.PasteQueueNextHotKey;
        string hint = key.IsAssigned
            ? L($"按 {key} 依次粘贴", $"Press {key} to paste next")
            : L("可在「设置 › 快捷键」绑定“顺序粘贴下一项”", "Assign \"Paste Next in Queue\" in Settings › Shortcuts");
        int queuedCount = _pasteQueue.RemainingCount;
        _notifier.Show("PastePlus", L($"已创建 {modeLabel} 粘贴队列（共 {queuedCount} 项）。{hint}。", $"Queued {queuedCount} items ({modeLabel}). {hint}."));
    }

    private async Task PasteNextFromQueueAsync()
    {
        var next = _pasteQueue.Advance();
        if (next is null)
        {
            _notifier.Show("PastePlus", L("顺序粘贴队列已为空。", "The paste queue is empty."));
            return;
        }
        var target = _pasteTarget.CaptureForeground();
        if (target.IsEmpty) target = _lastExternalTarget;
        try
        {
            var outcome = await _history.PasteAsync(next, target);
            int remaining = _pasteQueue.RemainingCount;
            if (outcome == PastePlus.Core.Platform.PasteOutcome.CopiedOnly)
            {
                _notifier.Show("PastePlus", remaining > 0
                    ? L($"已复制排队项（剩余 {remaining} 项），请手动粘贴。", $"Copied queued item ({remaining} remaining). Paste manually.")
                    : L("已复制最后一项排队内容，请手动粘贴。", "Copied the final queued item. Paste manually."));
            }
            else if (remaining == 0)
            {
                _notifier.Show("PastePlus", L("队列中的全部内容已粘贴完成。", "Finished pasting all items in the queue."));
            }
        }
        catch (Exception error)
        {
            Log.Error("顺序粘贴失败", error);
            _notifier.Show("PastePlus", L("无法粘贴队列内容，请检查记录文件和目标应用。", "Unable to paste queued item. Check the item file and target app."));
        }
    }

    private async Task PastePlainTextAsync()
    {
        try
        {
            var snapshot = await _clipboard.ReadCurrentPlainTextAsync();
            if (snapshot is null)
            {
                _notifier.Show("PastePlus", L("当前剪贴板没有可转为纯文本的文字。", "No text in clipboard to paste as plain text."));
                return;
            }
            _clipboard.WriteText(snapshot.Text);
            var target = _pasteTarget.CaptureForeground();
            if (target.IsEmpty) target = _lastExternalTarget;
            var outcome = target.IsEmpty
                ? PastePlus.Core.Platform.PasteOutcome.CopiedOnly
                : await _pasteTarget.PasteIntoAsync(target);
            if (outcome == PastePlus.Core.Platform.PasteOutcome.Pasted)
            {
                _soundFeedback.Play(SoundFeedbackEvent.PasteCompleted);
            }
            else
            {
                _notifier.Show("PastePlus", L("已转为纯文本，请按 Ctrl+V 粘贴。", "Converted clipboard to plain text. Press Ctrl+V to paste."));
            }
        }
        catch (Exception error)
        {
            Log.Error("纯文本粘贴失败", error);
            _notifier.Show("PastePlus", L("无法以纯文本粘贴，请稍后重试。", "Unable to paste as plain text. Please try again."));
        }
    }

    private async Task ClearCurrentClipboardFormattingAsync()
    {
        try
        {
            var snapshot = await _clipboard.ReadCurrentPlainTextAsync();
            if (snapshot is null)
            {
                _notifier.Show("PastePlus", L("当前剪贴板没有可转为纯文本的文字。", "No text in clipboard to convert to plain text."));
                return;
            }
            if (!snapshot.HadRichFormatting)
            {
                _notifier.Show("PastePlus", L("当前剪贴板已经是纯文本。", "Clipboard is already plain text."));
                return;
            }
            _clipboard.WriteText(snapshot.Text);
            _notifier.Show("PastePlus", L("已清除当前剪贴板格式，可直接粘贴纯文本。", "Cleared clipboard formatting. Ready to paste plain text."));
        }
        catch (Exception error)
        {
            Log.Error("清除剪贴板格式失败", error);
            _notifier.Show("PastePlus", L("清除剪贴板格式失败，请稍后重试。", "Failed to clear clipboard formatting. Please try again."));
        }
    }

    private void TogglePinClickThroughFromHotKey()
    {
        var toggled = _pinBoard.ToggleAllClickThrough();
        if (toggled is null)
        {
            _notifier.Show("PastePlus", L("当前没有打开的贴图。", "No open pins."));
            return;
        }
        _notifier.Show("PastePlus", toggled.Value
            ? L("已开启全部贴图穿透。", "Enabled click-through on all pins.")
            : L("已取消全部贴图穿透。", "Disabled click-through on all pins."));
    }

    private async Task ReopenClosedPinAsync()
    {
        try
        {
            if (!await _pinBoard.ReopenLastClosedPinAsync(CreateRestoredPinAsync))
                _notifier.Show("PastePlus", L("没有可恢复的最近关闭贴图。", "No recently closed pin available to reopen."));
        }
        catch (Exception error)
        {
            Log.Error("恢复最近关闭贴图失败", error);
            _notifier.Show("PastePlus", L("无法恢复最近关闭的贴图。", "Unable to reopen the recently closed pin."));
        }
    }

    private async Task<PinWindow?> CreateRestoredPinAsync(PersistedPinEntry entry, byte[]? basePng, byte[]? renderedPng)
    {
        if (entry.Kind == PinContentKind.Text)
        {
            if (string.IsNullOrWhiteSpace(entry.Text)) return null;
            return PinWindow.FromText(entry.Text, Palette.For(_settings.Current), CreatePinServices(), entry.RecordId, entry.Id, entry.CreatedAtUtc);
        }
        if (basePng is null || basePng.Length == 0) return null;

        var displayPng = renderedPng is { Length: > 0 } ? renderedPng : basePng;
        if (renderedPng is null && entry.Style.CornerRadius > 0)
        {
            var scale = entry.Style.Scale > 0 && double.IsFinite(entry.Style.Scale) ? entry.Style.Scale : 1.0;
            displayPng = await Task.Run(async () =>
            {
                var decoded = await PixelImages.DecodeAsync(basePng).ConfigureAwait(false);
                var styled = new ScreenshotOutput(entry.Style.CornerRadius, 0, false, 0).Apply(decoded.Pixels, decoded.Width, decoded.Height, scale);
                return await PixelImages.EncodeAsync(styled.Pixels, styled.Width, styled.Height).ConfigureAwait(false);
            });
        }
        return await PinWindow.FromImageAsync(
            displayPng,
            Palette.For(_settings.Current),
            CreatePinServices(),
            entry.Style.CornerRadius,
            entry.RecordId,
            basePng: basePng,
            annotations: entry.Annotations,
            style: entry.Style,
            pinId: entry.Id,
            createdAtUtc: entry.CreatedAtUtc,
            usesRenderedPngForExport: entry.Annotations.Count > 0);
    }

    private async Task EditPinAnnotationsAsync(PinWindow pin)
    {
        if (_shuttingDown || !pin.IsEditableImage || pin.BasePng is not { Length: > 0 } basePng) return;
        ScreenshotWindow? editor = null;
        try
        {
            var decoded = await Task.Run(() => PixelImages.DecodeAsync(basePng));
            if (_shuttingDown) return;
            var frame = new ScreenFrame(0, 0, decoded.Width, decoded.Height, decoded.Pixels);
            var host = new CaptureHost(reusable: false);
            var pinEdit = new PinEditOptions(
                pin.Annotations,
                pin.Style,
                async updated =>
                {
                    await pin.UpdateEditableImageAsync(updated);
                    _pinBoard.NotifyPinEdited(pin, updated.DisplayPng);
                    _soundFeedback.Play(SoundFeedbackEvent.ScreenshotCaptured);
                });
            editor = new ScreenshotWindow(
                host,
                frame,
                Palette.For(_settings.Current),
                [],
                _settings,
                CopyScreenshotImageAsync,
                _history.CopyTextAsync,
                PinScreenshotAsync,
                () => editor?.Dismiss(),
                message => _notifier.Show("PastePlus", message),
                imageMode: true,
                pinEdit: pinEdit,
                onScreenshotSaved: () => _soundFeedback.Play(SoundFeedbackEvent.ScreenshotCaptured));
            TrackMediaWindow(editor.Host);
            await editor.PrepareAsync();
            if (_shuttingDown) { editor.Dismiss(); return; }
            editor.Present(focus: true);
        }
        catch (Exception error)
        {
            editor?.Dismiss();
            Log.Error("打开钉图标注编辑失败", error);
            _notifier.Show("PastePlus", L("无法打开钉图标注编辑，请重试。", "Unable to open pin annotation editor. Please try again."));
        }
    }

    private async Task AddPngToCollageAsync(byte[] png)
    {
        try
        {
            if (_shuttingDown) return;
            OpenCollage();
            if (_collageWindow is { } collage) await collage.AddAsync(png);
        }
        catch (Exception error)
        {
            Log.Error("钉图加入拼图失败", error);
            _notifier.Show("PastePlus", L("无法把图片加入拼图。", "Unable to add image to collage."));
        }
    }

    /// <summary>截图（含长截图）钉图时主动入历史（不覆盖系统剪贴板），再把规范记录 ID 与可编辑矢量标注关联到钉图窗口。</summary>
    private async Task PinScreenshotAsync(PinCreationData data)
    {
        var record = await _history.IngestImageAsync(data.DisplayPng);
        if (_shuttingDown) return;
        var pin = await PinWindow.FromImageAsync(
            data.DisplayPng,
            Palette.For(_settings.Current),
            CreatePinServices(),
            data.Style.CornerRadius,
            record?.Id,
            basePng: data.BasePng,
            annotations: data.Annotations,
            style: data.Style,
            usesRenderedPngForExport: data.Annotations.Count > 0);
        _pinBoard.RegisterNewPin(pin, originalSize: true, basePng: data.BasePng, renderedPng: data.DisplayPng);
        _soundFeedback.Play(SoundFeedbackEvent.ScreenshotCaptured);
    }

    private async Task PinImageAsync(byte[] png, bool originalSize = false, double cornerRadius = 0, Guid? linkedRecordId = null)
    {
        var pin = await PinWindow.FromImageAsync(png, Palette.For(_settings.Current), CreatePinServices(), cornerRadius, linkedRecordId, basePng: png);
        _pinBoard.RegisterNewPin(pin, originalSize, basePng: png);
    }

    /// <summary>
    /// 图片按原始像素（100%）钉图，与截图钉图一致，超出屏幕可拖动或滚轮缩放（mac 历史钉图限制在 520×720 内，Windows 按用户要求不限制）；
    /// 文本与链接按当前主题渲染为卡片；成功后再收起历史。所有入口均关联原记录 ID，右键可直接管理历史。
    /// </summary>
    private async Task PinRecordAsync(PastePlus.Core.Models.ClipboardRecord record)
    {
        try
        {
            if (record.Kind == PastePlus.Core.Models.ClipboardKind.Image)
            {
                var path = _history.ImageFilePath(record) ?? throw new FileNotFoundException(L("图片已不存在", "Image file no longer exists"));
                await PinImageAsync(await File.ReadAllBytesAsync(path), originalSize: true, linkedRecordId: record.Id);
            }
            else if (record.Kind == PastePlus.Core.Models.ClipboardKind.File && record.FilePaths is [var filePath] && await PixelImages.FilePinPreviewAsync(filePath) is { } preview)
            {
                await PinImageAsync(preview, originalSize: true, linkedRecordId: record.Id);
            }
            else
            {
                var text = record.Kind == PastePlus.Core.Models.ClipboardKind.File ? string.Join("\n", record.FilePaths.Select(Path.GetFileName)) : record.Text ?? record.UrlString ?? record.Preview;
                if (string.IsNullOrWhiteSpace(text)) return;
                _pinBoard.RegisterNewPin(PinWindow.FromText(text, Palette.For(_settings.Current), CreatePinServices(), record.Id), originalSize: false);
            }
            _historyWindow.HideForQuickAction();
        }
        catch (Exception error) { Log.Error("钉住历史记录失败", error); _notifier.Show("PastePlus", L("无法钉住记录，请检查图片文件后重试。", "Unable to pin item. Check the image file and try again.")); }
    }

    private void OpenSettings()
    {
        if (_settingsWindow is null)
        {
            _settingsWindow = new SettingsWindow(_settings, _history, _updates, _sync, AppPaths.Default, RestartForUpdate, RestartToMoveData);
            _settingsWindow.SetPanelBackdropStore(_backdropStore);
            _settingsWindow.SetSoundFeedbackService(_soundFeedback);
            _settingsWindow.WhenClosed(() => _settingsWindow = null);
            _settingsWindow.ApplyTheme(_settings.Current);
        }
        _settingsWindow.Activate();
    }

    private void OpenCollage()
    {
        _trayWindow.Hide();
        if (_collageWindow is null)
        {
            var started = System.Diagnostics.Stopwatch.StartNew();
            // 与 mac 一样，复制的拼图记入历史。
            _collageWindow = new CollageWindow(_history, Palette.For(_settings.Current), _history.CopyImageAsync, _settings);
            if (started.ElapsedMilliseconds > 150) Log.Info($"拼图窗口创建耗时 {started.ElapsedMilliseconds} ms");
            _collageWindow.WhenClosed(() => { _collageWindow = null; MemoryTrim.Schedule(); });
        }
        _collageWindow.Activate();
    }

    private UtilitiesWindow OpenUtilities(bool qr)
    {
        _trayWindow.Hide();
        var started = System.Diagnostics.Stopwatch.StartNew();
        var window = new UtilitiesWindow(_store, _settings, Palette.For(_settings.Current), _history.CopyUnrecordedImageAsync, qr, _settings.Current.TodoPanelOnLeft);
        if (started.ElapsedMilliseconds > 150) Log.Info($"待办窗口创建耗时 {started.ElapsedMilliseconds} ms");
        _utilities.Add(window); window.WhenClosed(() => { _utilities.Remove(window); MemoryTrim.Schedule(); }); window.Activate();
        return window;
    }

    private void RestartForUpdate() => RestartForUpdate(automatic: false);

    private void RestartForUpdate(bool automatic)
    {
        if (_updates is null) return;
        if (!CanEndMediaSession()) return;
        if (!_updates.RestartToApply(automatic)) return;
        Shutdown();
        Exit();
    }

    /// <summary>
    /// 换数据位置：记下新位置后重启，新进程在打开数据库之前移动数据。
    /// 新进程带 --wait-for 当前进程号，等这里完全退出（释放单实例锁和数据库）再继续。
    /// </summary>
    private void RestartToMoveData(string target)
    {
        if (!CanEndMediaSession()) return;
        AppPaths.RequestMove(target);
        Shutdown();
        _instance.Dispose();
        System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(Environment.ProcessPath!)
        {
            ArgumentList = { "--wait-for", Environment.ProcessId.ToString(System.Globalization.CultureInfo.InvariantCulture) },
            UseShellExecute = false,
        });
        Exit();
    }

    private void Quit()
    {
        if (!CanEndMediaSession()) return;
        _updates?.ApplyOnExitIfReady();
        Shutdown();
        Exit();
    }

    /// <summary>未保存录屏先回到控制窗口处理，退出与更新不能绕过保留临时帧的确认。</summary>
    private bool CanEndMediaSession()
    {
        var recording = _mediaWindows.OfType<RecordingWindow>().FirstOrDefault(window => window.HasUnsavedWork);
        if (recording is null) return true;
        recording.Activate();
        _notifier.Show("PastePlus", L("请先导出录屏，或关闭录屏窗口并确认保留临时帧，再退出或重启更新。", "Export the recording or close the recording window first before quitting or restarting for an update."));
        return false;
    }

    private void OnHistoryTabChanged(HistoryTab tab)
    {
        if (_lastHistoryTab == tab) return;
        _lastHistoryTab = tab;
        if (!_shuttingDown) _lastHistoryTabSave?.Restart();
    }

    private void PersistLastHistoryTab()
    {
        try
        {
            if (_settings is not null && _lastHistoryTab != _settings.Current.LastHistoryTab)
            {
                _settings.Update(s => s with { LastHistoryTab = _lastHistoryTab });
            }
        }
        catch (Exception error)
        {
            Log.Error("保存上次历史标签失败", error);
        }
    }

    private void Shutdown()
    {
        if (_shuttingDown) return;
        _shuttingDown = true;
        Log.Info("PastePlus 退出");
        _winVResume?.Dispose();
        _winVResume = null;
        _winV?.Dispose();
        _winV = null;
        _collectionExport?.CancelAll();
        _lastHistoryTabSave?.Dispose();
        _lastHistoryTabSave = null;
        PersistLastHistoryTab();
        EndScreenshot();
        foreach (var host in _captureHosts) host.Destroy();
        _captureHosts.Clear();
        _pinBoard?.FlushOnShutdown();
        foreach (var pin in (_pinBoard?.OpenPins.ToArray() ?? [])) pin.Close();
        foreach (var window in _utilities.ToArray()) window.Close();
        foreach (var window in _mediaWindows.ToArray()) window.Close();
        _collageWindow?.Close();
        _historyWindow.Destroy();
        _trayWindow.Destroy();
        _deviceBar.Dispose();
        _syncHud?.Close();
        _installTimer?.Stop();
        _installTimer = null;
        _maintenanceTimer?.Stop();
        _foregroundPoll?.Stop();
        try { _watchdog?.Dispose(); }
        catch (Exception error) { Log.Error("停止卡顿检测失败", error); }
        try { _updates?.Dispose(); }
        catch (Exception error) { Log.Error("关闭更新服务失败", error); }
        try { _ocrIndexer?.Dispose(); }
        catch (Exception error) { Log.Error("停止后台图片 OCR 索引失败", error); }
        try { OcrService.Shutdown(); }
        catch (Exception error) { Log.Error("关闭离线识别服务失败", error); }
        try { _sync.ShutDown(); }
        catch (Exception error) { Log.Error("停止同步失败", error); }
        try { _history.DisposeAsync().AsTask().Wait(TimeSpan.FromSeconds(2)); }
        catch (Exception error) { Log.Error("关闭历史服务失败", error); }
        foreach (var disposable in Enumerable.Reverse(_disposables))
        {
            try { disposable.Dispose(); }
            catch (Exception error) { Log.Error("退出清理资源失败", error); }
        }
        try { _store.Dispose(); }
        catch (Exception error) { Log.Error("关闭数据库失败", error); }
    }

    private T Track<T>(T disposable) where T : IDisposable
    {
        _disposables.Add(disposable);
        return disposable;
    }

    private readonly XamlControlsXamlMetaDataProvider _xamlMetadata = new();

    public IXamlType GetXamlType(Type type) => _xamlMetadata.GetXamlType(type);

    public IXamlType GetXamlType(string fullName) => _xamlMetadata.GetXamlType(fullName);

    public XmlnsDefinition[] GetXmlnsDefinitions() => _xamlMetadata.GetXmlnsDefinitions();
}
