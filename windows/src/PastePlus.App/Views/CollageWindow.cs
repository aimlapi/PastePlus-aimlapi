using System.Runtime.InteropServices.WindowsRuntime;
using Microsoft.UI.Input;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Models;
using PastePlus.Core.Presentation;
using PastePlus.Core.Services;
using PastePlus.Core.Settings;
using Windows.ApplicationModel.DataTransfer;
using Windows.Foundation;
using Windows.Storage;
using Windows.System;
using Windows.UI;
using Windows.UI.Core;
using static PastePlus.App.Views.PanelControls;
using Path = System.IO.Path;

namespace PastePlus.App.Views;

/// <summary>
/// 拼图，对应 mac 版 CollagePanelView 的三栏布局：
/// 顶栏（标题、画布比例、导出倍率与像素、复制、导出 PNG）；左栏是复制历史里的图片，点击依次填入、可拖到指定格子；
/// 中间画布，选中格子后滚轮缩放、拖动调整位置，格子之间可拖动交换；右栏是版式、风格、颜色和背景图。
/// 风格数值按 1x 导出（高 1080）的像素记，预览按比例缩小。
/// </summary>
internal sealed partial class CollageWindow : Window
{
    private const double PreviewHeight = 600;
    private const long MaxImageFileBytes = 50L * 1024 * 1024;
    private const ulong MaxClipboardBitmapBytes = 64UL * 1024 * 1024;
    private const string RecordDragPrefix = "pastepplus-record:";
    private const string SlotDragPrefix = "pasteplus-slot:";
    private static readonly string[] AspectTitles = ["1:1", "3:4", "4:3", "9:16", "16:9"];
    private static (string Name, uint Argb)[] Swatches =>
        [(L("透明", "Transparent"), 0), (L("白色", "White"), 0xFFFFFFFF), (L("浅灰", "Light Gray"), 0xFFE6E6EB), (L("深灰", "Dark Gray"), 0xFF17171C), (L("黑色", "Black"), 0xFF000000)];
    /// <summary>mac CollageStylePreset：间距、外边距、格子圆角、画布圆角、边框、背景、边框色。</summary>
    private static (string Title, int Gap, int Padding, int Radius, int CanvasRadius, int Border, uint Background, uint BorderColor)[] Presets =>
    [
        (L("无缝", "Seamless"), 0, 0, 0, 0, 0, 0, 0xFFFFFFFF),
        (L("留白", "Gallery"), 16, 16, 0, 0, 0, 0xFFFFFFFF, 0xFFFFFFFF),
        (L("圆角卡片", "Rounded"), 24, 32, 24, 32, 0, 0xFFE6E6EB, 0xFFFFFFFF),
        (L("深色", "Dark"), 12, 24, 12, 0, 0, 0xFF17171C, 0xFFFFFFFF),
        (L("白边相框", "Framed"), 8, 8, 0, 0, 6, 0xFFFFFFFF, 0xFFFFFFFF),
    ];

    private sealed record SlotImage(BitmapImage Image, Guid? Record);

    private readonly HistoryService _history;
    private Palette _palette;
    private CaptureChrome _chrome;
    private readonly Func<byte[], Task> _copy;
    private readonly SettingsService _settings;
    private readonly Debouncer _persist;
    private readonly Grid _root = new();
    private readonly Canvas _canvas = new();
    private readonly Border _surface = new();
    private readonly StackPanel _sources = new() { Spacing = 8 };
    private readonly StackPanel _inspector = new() { Spacing = 20, Padding = new Thickness(14) };
    private ScrollViewer? _sourcesScroller;
    private Viewbox? _canvasViewbox;
    private ScrollViewer? _inspectorScroller;
    private TextBlock _sourceCount = null!;
    private TextBlock _pixels = null!;
    private TextBlock _canvasHint = null!;
    private readonly Border _status;
    private readonly TextBlock _statusText;
    private readonly UiTimer _statusTimer;
    private readonly PastePlus.App.Services.LiveObjects.Token _live = PastePlus.App.Services.LiveObjects.Track("拼图");
    private readonly Dictionary<int, SlotImage> _slots = [];
    private readonly Dictionary<int, (double Zoom, double X, double Y)> _crops = [];
    private readonly List<ClipboardRecord> _records = [];
    private SegmentedControl _aspectChoices = null!;
    private SegmentedControl _scaleChoices = null!;
    private Palette? _pendingPalette;
    private int _layout;
    private int _aspect;
    private int _scale;
    private int _gap, _padding, _radius, _canvasRadius, _border;
    private uint _background, _borderColor;
    private string _backgroundPath;
    private string? _backgroundName;
    private BitmapImage? _backgroundImage;
    private WriteableBitmap? _checkerboardBitmap;
    private (int Width, int Height, bool IsDark) _checkerboardKey;
    private int? _selectedSlot;
    private bool _working;
    private bool _exporting;
    private bool _closed;
    private bool _backgroundModified;
    private (Point Start, double X, double Y)? _pan;

    public CollageWindow(HistoryService history, Palette palette, Func<byte[], Task> copy, SettingsService settings)
    {
        _history = history; _palette = palette; _copy = copy; _settings = settings;
        _chrome = new CaptureChrome(palette);
        Title = L("PastePlus 拼图", "PastePlus Collage");
        var saved = settings.Current;
        _layout = Math.Clamp(saved.CollageLayout, 0, CollageLayout.Titles.Length - 1);
        _aspect = Math.Clamp(saved.CollageAspect, 0, CollageLayout.Aspects.Length - 1);
        _scale = Math.Clamp(saved.CollageScale, 1, 3);
        _gap = saved.CollageGap; _padding = saved.CollagePadding; _radius = saved.CollageRadius; _canvasRadius = saved.CollageCanvasRadius; _border = saved.CollageBorder;
        _background = saved.CollageBackgroundColor != 0 ? saved.CollageBackgroundColor : saved.CollageBackground switch { 1 => 0xFFFFFFFF, 2 => 0xFF17171C, _ => 0u };
        _borderColor = saved.CollageBorderColor;
        _backgroundPath = saved.CollageBackgroundImage;
        _persist = new Debouncer(DispatcherQueue, TimeSpan.FromMilliseconds(400), Persist);

        _root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(52) });
        _root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1) });
        _root.RowDefinitions.Add(new RowDefinition());
        _surface.Child = _canvas;
        _statusText = Label("", 12, palette.TextPrimary, FontWeights.Medium);
        _status = new Border
        {
            Padding = new Thickness(14, 8, 14, 8), CornerRadius = new CornerRadius(palette.CardCorner), Margin = new Thickness(0, 62, 0, 0),
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Top, IsHitTestVisible = false,
            Background = Palette.Brush(palette.BgElevated), BorderBrush = Palette.Brush(palette.Border), BorderThickness = new Thickness(1),
            Child = _statusText, Visibility = Visibility.Collapsed,
        };
        BuildChrome();
        _statusTimer = new UiTimer(DispatcherQueue, TimeSpan.FromSeconds(2.5), () => _status.Visibility = Visibility.Collapsed);
        _root.PreviewKeyDown += OnKeyDown;
        Content = _root;
        this.WhenClosed(() =>
        {
            _closed = true;
            _pendingPalette = null;
            _checkerboardBitmap = null;
            _statusTimer.Dispose();
            Persist();
            _persist.Dispose(); // 退订计时器，关掉的拼图窗口（连同图片）才能被回收（见 UiTimer、WindowEvents）
        });

        // mac 最小 940×600；放在鼠标所在屏幕中间，不超过工作区。
        var cursor = Native.Windowing.WindowHelper.CursorPosition();
        var area = Microsoft.UI.Windowing.DisplayArea.GetFromPoint(new Windows.Graphics.PointInt32(cursor.X, cursor.Y), Microsoft.UI.Windowing.DisplayAreaFallback.Nearest).WorkArea;
        AppWindow.Move(new Windows.Graphics.PointInt32(area.X, area.Y));
        var scale = Native.Windowing.WindowHelper.ScaleFor(Microsoft.UI.Win32Interop.GetWindowFromWindowId(AppWindow.Id));
        var windowWidth = Math.Min(area.Width - (int)(24 * scale), (int)(1120 * scale));
        var windowHeight = Math.Min(area.Height - (int)(24 * scale), (int)(720 * scale));
        AppWindow.MoveAndResize(new Windows.Graphics.RectInt32(area.X + (area.Width - windowWidth) / 2, area.Y + (area.Height - windowHeight) / 2, windowWidth, windowHeight));
        BuildInspector();
        Render();
        _ = LoadSourcesAsync();
        if (_backgroundPath.Length > 0) _ = LoadInitialBackgroundAsync(_backgroundPath);
    }

    /// <summary>窗口骨架（背景材质、标题栏、顶栏、三栏与状态条）；换主题时重建并保留全部编辑状态。</summary>
    private void BuildChrome()
    {
        // 先解除长生命周期内容控件的旧父级绑定，再清空根视觉树，避免 WinUI 重复挂载异常。
        if (_sourcesScroller is not null) _sourcesScroller.Content = null;
        if (_canvasViewbox is not null) _canvasViewbox.Child = null;
        if (_inspectorScroller is not null) _inspectorScroller.Content = null;
        _root.Children.Clear();

        _root.RequestedTheme = _palette.ElementTheme;
        ApplyWindowBackdrop(this, _root, _palette);
        Native.Windowing.WindowHelper.UseDarkTitleBar(Microsoft.UI.Win32Interop.GetWindowFromWindowId(AppWindow.Id), _palette.IsDark);
        ApplySystemControlTheme(_root, _palette);

        _pixels = Label("", 10, _palette.TextDim, FontWeights.Medium);
        _pixels.FontFamily = new FontFamily("Cascadia Mono, Consolas");
        _pixels.MinWidth = 82;
        _pixels.VerticalAlignment = VerticalAlignment.Center;
        _root.Children.Add(BuildHeader());
        AddHairline(_root, row: 1);

        var body = new Grid();
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(212) });
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1) });
        body.ColumnDefinitions.Add(new ColumnDefinition());
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1) });
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(252) });
        Grid.SetRow(body, 2);
        _root.Children.Add(body);

        _sourceCount = Label("", 10, _palette.TextDim, FontWeights.SemiBold);
        body.Children.Add(BuildSourcePanel());
        AddDivider(body, 1);

        _canvasHint = Label("", 11, _palette.TextDim);
        var canvasArea = BuildCanvasArea();
        Grid.SetColumn(canvasArea, 2);
        body.Children.Add(canvasArea);
        AddDivider(body, 3);

        _inspectorScroller = new ScrollViewer { Content = _inspector, Background = Palette.Brush(_palette.BgSidebar) };
        Grid.SetColumn(_inspectorScroller, 4);
        body.Children.Add(_inspectorScroller);

        _statusText.Foreground = Palette.Brush(_palette.TextPrimary);
        _status.CornerRadius = new CornerRadius(_palette.CardCorner);
        _status.Background = Palette.Brush(_palette.BgElevated);
        _status.BorderBrush = Palette.Brush(_palette.Border);
        Grid.SetRowSpan(_status, 3);
        _root.Children.Add(_status);
    }

    /// <summary>主题或半透明表面不透明度切换时实时刷新拼图界面，完整保留当前拼图进度与参数。</summary>
    public void ApplyTheme(Palette palette)
    {
        if (_closed) return;
        if (_exporting)
        {
            _pendingPalette = palette;
            return;
        }
        if (palette == _palette) return;
        _pendingPalette = null;
        _palette = palette;
        _chrome = new CaptureChrome(palette);
        _pan = null;
        BuildChrome();
        Render();
        RenderSources();
    }

    private void FlushPendingTheme()
    {
        if (_closed || _exporting || _pendingPalette is not { } pending) return;
        _pendingPalette = null;
        ApplyTheme(pending);
    }

    // ───────────── 顶栏 ─────────────

    private Grid BuildHeader()
    {
        var header = new Grid { Padding = new Thickness(14, 0, 14, 0), ColumnSpacing = 14, Background = Palette.Brush(_palette.BgElevated) };
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        header.ColumnDefinitions.Add(new ColumnDefinition());
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var title = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        title.Children.Add(Glyph("", 14, _palette.Accent));
        title.Children.Add(Label(L("拼图", "Collage"), 15, _palette.TextPrimary, FontWeights.SemiBold));
        header.Children.Add(title);
        _aspectChoices = CreateSegmented(_palette, AspectTitles, _aspect, index => { _aspect = index; Changed(); }, minItemWidth: 40);
        _aspectChoices.Root.VerticalAlignment = VerticalAlignment.Center;
        ToolTipService.SetToolTip(_aspectChoices.Root, L("画布比例（切换时保留当前版式）", "Canvas aspect ratio (keeps current layout)"));
        Grid.SetColumn(_aspectChoices.Root, 1);
        header.Children.Add(_aspectChoices.Root);
        var right = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        var export = Label(L("导出", "Export"), 11, _palette.TextMuted);
        export.VerticalAlignment = VerticalAlignment.Center;
        right.Children.Add(export);
        _scaleChoices = CreateSegmented(_palette, ["1x", "2x", "3x"], _scale - 1, index => { _scale = index + 1; Changed(); }, minItemWidth: 40);
        _scaleChoices.Root.VerticalAlignment = VerticalAlignment.Center;
        right.Children.Add(_scaleChoices.Root);
        right.Children.Add(_pixels);
        right.Children.Add(CommandButton(L("长图切页…", "Long Pager…"), Icons.Grid, L("将长截图按空白行智能切分为多张图片导出", "Split a long image into multiple pages at whitespace gaps"), prominent: false, OpenLongPagerDialogAsync));
        right.Children.Add(CommandButton(L("复制", "Copy"), Icons.Copy, L("复制拼图到剪贴板（Ctrl+C）", "Copy collage to clipboard (Ctrl+C)"), prominent: false, () => ExportAsync(save: false)));
        right.Children.Add(CommandButton(L("导出图片", "Export Image"), Icons.Download, L("保存拼图图片（Ctrl+S）", "Save collage image (Ctrl+S)"), prominent: true, () => ExportAsync(save: true)));
        Grid.SetColumn(right, 3);
        header.Children.Add(right);
        return header;
    }

    /// <summary>mac CollageCommandButton：图标 + 文字的胶囊，主操作填强调色。</summary>
    private Border CommandButton(string title, string glyph, string tooltip, bool prominent, Func<Task> action, bool compact = false)
    {
        var foreground = prominent ? _palette.AccentForeground : _palette.TextPrimary;
        var content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
        content.Children.Add(Glyph(glyph, compact ? 10 : 12, foreground));
        content.Children.Add(Label(title, compact ? 11 : 12, foreground, FontWeights.SemiBold));
        var fill = prominent ? _palette.Accent : _palette.BgHighlight;
        var button = new Border
        {
            Height = compact ? 24 : 30, Padding = new Thickness(compact ? 8 : 12, 0, compact ? 8 : 12, 0), CornerRadius = new CornerRadius(_palette.ControlCorner),
            Background = Palette.Brush(fill), BorderBrush = Palette.Brush(prominent ? fill : _palette.Border), BorderThickness = new Thickness(1), Child = content,
        };
        button.PointerEntered += (_, _) => button.Background = Palette.Brush(prominent ? Palette.Alpha(fill, 0.9) : _palette.BgHover);
        button.PointerExited += (_, _) => button.Background = Palette.Brush(fill);
        button.Tapped += async (_, args) =>
        {
            args.Handled = true;
            try { await action(); }
            catch (Exception error) { Log.Error("拼图操作失败", error); ShowStatus("操作失败：" + error.Message); }
        };
        ToolTipService.SetToolTip(button, tooltip);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, title);
        return button;
    }

    // ───────────── 左栏：图片 ─────────────

    private Grid BuildSourcePanel()
    {
        var panel = new Grid { Background = Palette.Brush(_palette.BgSidebar) };
        panel.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        panel.RowDefinitions.Add(new RowDefinition());
        panel.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var head = new Grid { Padding = new Thickness(12, 12, 12, 10) };
        var titles = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, VerticalAlignment = VerticalAlignment.Center };
        titles.Children.Add(Label(L("图片", "Images"), 12, _palette.TextPrimary, FontWeights.SemiBold));
        _sourceCount.VerticalAlignment = VerticalAlignment.Center;
        titles.Children.Add(_sourceCount);
        head.Children.Add(titles);
        var fill = CommandButton(L("自动填充", "Auto-Fill"), "", L("用最近的图片按顺序填满空格", "Fill empty slots with recent images"), prominent: false, AutoFillAsync, compact: true);
        fill.HorizontalAlignment = HorizontalAlignment.Right;
        head.Children.Add(fill);
        panel.Children.Add(head);
        _sourcesScroller = new ScrollViewer { Content = _sources, Padding = new Thickness(12, 0, 12, 12) };
        Grid.SetRow(_sourcesScroller, 1);
        panel.Children.Add(_sourcesScroller);
        var hint = Label(L("点击依次填入 · 拖到指定格子", "Click to fill next · Drag to any slot"), 11, _palette.TextDim);
        hint.HorizontalAlignment = HorizontalAlignment.Center;
        var footer = new Border { Padding = new Thickness(0, 8, 0, 8), BorderBrush = Palette.Brush(_palette.Border), BorderThickness = new Thickness(0, 1, 0, 0), Child = hint };
        Grid.SetRow(footer, 2);
        panel.Children.Add(footer);
        return panel;
    }

    private async Task LoadSourcesAsync()
    {
        try
        {
            var records = await Task.Run(() =>
                _history.Query(new(Filter: HistoryFilter.Image, Limit: 100)).Records
                    .Where(record => _history.ImageFilePath(record) is { } path && File.Exists(path))
                    .ToList());
            if (_closed) return;
            _records.Clear();
            _records.AddRange(records);
            RenderSources();
        }
        catch (Exception error) { Log.Error("读取拼图图片失败", error); }
    }

    private async Task LoadInitialBackgroundAsync(string path)
    {
        try
        {
            if (!await Task.Run(() => new FileInfo(path) is { Exists: true, Length: <= MaxImageFileBytes })) return;
            if (_closed || _backgroundModified || _backgroundPath != path || _backgroundImage is not null) return;
            var bitmap = await ImageRendering.LoadAsync(await File.ReadAllBytesAsync(path));
            if (_closed || _backgroundModified || _backgroundPath != path || _backgroundImage is not null) return;
            _backgroundImage = bitmap;
            Render();
        }
        catch (Exception error) { Log.Error("读取拼图背景图失败", error); }
    }

    private void RenderSources()
    {
        _sources.Children.Clear();
        _sourceCount.Text = _records.Count > 0 ? _records.Count.ToString(System.Globalization.CultureInfo.InvariantCulture) : "";
        if (_records.Count == 0)
        {
            var empty = new StackPanel { Spacing = 10, Padding = new Thickness(6, 40, 6, 0) };
            var icon = Glyph(Icons.Image, 22, _palette.TextDim);
            icon.HorizontalAlignment = HorizontalAlignment.Center;
            empty.Children.Add(icon);
            var title = Label(L("还没有图片", "No images yet"), 12, _palette.TextSecondary, FontWeights.SemiBold);
            title.HorizontalAlignment = HorizontalAlignment.Center;
            empty.Children.Add(title);
            var detail = Label(L("复制或截图后，图片会出现在这里；也可以直接从资源管理器拖入格子，或按 Ctrl+V 粘贴。", "Copied or captured images appear here. You can also drag image files from Explorer or press Ctrl+V."), 11, _palette.TextMuted);
            detail.TextWrapping = TextWrapping.Wrap;
            detail.TextAlignment = TextAlignment.Center;
            empty.Children.Add(detail);
            _sources.Children.Add(empty);
            return;
        }
        var used = new Dictionary<Guid, int>();
        foreach (var pair in _slots.OrderBy(pair => pair.Key))
        {
            if (pair.Value.Record is { } recordId) used.TryAdd(recordId, pair.Key + 1);
        }
        Grid? row = null;
        for (var index = 0; index < _records.Count; index++)
        {
            if (index % 2 == 0)
            {
                row = new Grid { ColumnSpacing = 8 };
                row.ColumnDefinitions.Add(new ColumnDefinition());
                row.ColumnDefinitions.Add(new ColumnDefinition());
                _sources.Children.Add(row);
            }
            var thumbnail = Thumbnail(_records[index], used.TryGetValue(_records[index].Id, out var number) ? number : null);
            Grid.SetColumn(thumbnail, index % 2);
            row!.Children.Add(thumbnail);
        }
    }

    private Grid Thumbnail(ClipboardRecord record, int? slotNumber)
    {
        var path = _history.ImageFilePath(record)!;
        var image = new Image { Source = new BitmapImage { DecodePixelWidth = 180, UriSource = FileUri(path) }, Stretch = Stretch.UniformToFill };
        var frame = new Border
        {
            Height = 86, CornerRadius = new CornerRadius(Math.Min(8, _palette.ControlCorner)), Child = image, Background = Palette.Brush(_palette.BgHighlight),
            BorderBrush = Palette.Brush(slotNumber is null ? _palette.BorderSubtle : _palette.Accent), BorderThickness = new Thickness(slotNumber is null ? 1 : 2),
        };
        var host = new Grid { Children = { frame } };
        if (slotNumber is { } number)
        {
            host.Children.Add(new Border
            {
                Width = 20, Height = 20, CornerRadius = new CornerRadius(Math.Min(10, _palette.ControlCorner)), Margin = new Thickness(5), HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top,
                Background = Palette.Brush(_palette.Accent), Child = new TextBlock { Text = number.ToString(System.Globalization.CultureInfo.InvariantCulture), FontSize = 10, FontWeight = FontWeights.Bold, Foreground = Palette.Brush(_palette.AccentForeground), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center },
            });
        }
        host.Tapped += async (_, args) =>
        {
            args.Handled = true;
            try { await FillFromRecordAsync(record); }
            catch (Exception error) { Log.Error("填入拼图图片失败", error); ShowStatus("无法读取这张图片"); }
        };
        host.CanDrag = true;
        host.DragStarting += (_, args) => args.Data.SetText(RecordDragPrefix + record.Id.ToString("D"));
        ToolTipService.SetToolTip(host, L("点击填入，或拖到指定格子", "Click to fill, or drag to a slot"));
        return host;
    }

    private static Uri FileUri(string path)
    {
        var full = Path.GetFullPath(path).Replace('\\', '/');
        if (full.StartsWith("//", StringComparison.Ordinal))
        {
            var parts = full[2..].Split('/');
            var host = parts[0];
            var escaped = string.Join('/', parts.Skip(1).Select(Uri.EscapeDataString));
            return new UriBuilder { Scheme = Uri.UriSchemeFile, Host = host, Path = "/" + escaped }.Uri;
        }
        var segments = full.Split('/');
        for (var index = 0; index < segments.Length; index++)
        {
            if (index == 0 && segments[index].Length == 2 && segments[index][1] == ':') continue;
            if (segments[index].Length > 0) segments[index] = Uri.EscapeDataString(segments[index]);
        }
        return new UriBuilder
        {
            Scheme = Uri.UriSchemeFile,
            Host = string.Empty,
            Path = string.Join('/', segments),
        }.Uri;
    }

    private async Task FillFromRecordAsync(ClipboardRecord record, int? slot = null)
    {
        try
        {
            if (_history.ImageFilePath(record) is not { } path || !File.Exists(path)) { ShowStatus(L("图片文件已不存在", "Image file no longer exists")); return; }
            var target = slot ?? NextSlot();
            if (target is null) { ShowStatus(L("格子都满了，先选中一个格子再点图片替换", "All slots are full. Select a slot first to replace it.")); return; }
            _slots[target.Value] = new SlotImage(await ImageRendering.LoadAsync(await File.ReadAllBytesAsync(path)), record.Id);
            _crops.Remove(target.Value);
            _selectedSlot = NextEmpty() ?? target;
            Render();
            RenderSources();
        }
        catch (Exception error)
        {
            Log.Error("填入拼图图片失败", error);
            ShowStatus(L("无法读取这张图片", "Unable to read this image"));
        }
    }

    /// <summary>mac CollageFillPolicy：选中了格子就替换它，否则填第一个空格。</summary>
    private int? NextSlot() => _selectedSlot is { } selected && selected < SlotCount ? selected : NextEmpty();

    private int? NextEmpty()
    {
        for (var index = 0; index < SlotCount; index++) if (!_slots.ContainsKey(index)) return index;
        return null;
    }

    private async Task AutoFillAsync()
    {
        var added = 0;
        var used = _slots.Values.Select(slot => slot.Record).Where(id => id is not null).ToHashSet();
        foreach (var record in _records)
        {
            if (NextEmpty() is not { } empty) break;
            if (used.Contains(record.Id) || _history.ImageFilePath(record) is not { } path || !File.Exists(path)) continue;
            _slots[empty] = new SlotImage(await ImageRendering.LoadAsync(await File.ReadAllBytesAsync(path)), record.Id);
            added++;
        }
        _selectedSlot = null;
        Render();
        RenderSources();
        ShowStatus(added > 0
            ? L($"已填入 {added} 张图片", added == 1 ? "Added 1 image" : $"Added {added} images")
            : L("没有可以填入的新图片", "No new images to add"));
    }

    /// <summary>复制记录右键「加入拼图」、拖入文件、Ctrl+V：填进选中或第一个空格。</summary>
    public async Task AddAsync(byte[] bytes, Guid? record = null)
    {
        if (NextSlot() is not { } slot) { ShowStatus(L("格子都满了，先选中一个格子再替换", "All slots are full. Select a slot first to replace it.")); return; }
        _slots[slot] = new SlotImage(await ImageRendering.LoadAsync(bytes), record);
        _crops.Remove(slot);
        _selectedSlot = NextEmpty() ?? slot;
        Render();
        RenderSources();
    }

    // ───────────── 画布 ─────────────

    private int SlotCount => CollageLayout.Slots(_layout, Landscape).Length;

    private bool Landscape => CollageLayout.Aspects[_aspect].Width >= CollageLayout.Aspects[_aspect].Height;

    private Grid BuildCanvasArea()
    {
        var area = new Grid { Background = Checkerboard() };
        area.RowDefinitions.Add(new RowDefinition());
        area.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _canvasViewbox = new Viewbox { Child = _surface, Margin = new Thickness(28), Stretch = Stretch.Uniform, StretchDirection = StretchDirection.Both };
        area.Children.Add(_canvasViewbox);
        var bar = new Grid { Padding = new Thickness(14, 8, 14, 8), Background = Palette.Brush(_palette.BgElevated), BorderBrush = Palette.Brush(_palette.Border), BorderThickness = new Thickness(0, 1, 0, 0) };
        _canvasHint.VerticalAlignment = VerticalAlignment.Center;
        _canvasHint.TextTrimming = TextTrimming.CharacterEllipsis;
        bar.Children.Add(_canvasHint);
        var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, HorizontalAlignment = HorizontalAlignment.Right };
        actions.Children.Add(CommandButton(L("粘贴", "Paste"), "", L("把剪贴板里的图片填入格子（Ctrl+V）", "Paste clipboard image into slot (Ctrl+V)"), prominent: false, PasteAsync, compact: true));
        actions.Children.Add(CommandButton(L("清空", "Clear"), Icons.Delete, L("清空所有格子", "Clear all slots"), prominent: false, () => { _slots.Clear(); _crops.Clear(); _selectedSlot = null; Render(); RenderSources(); ShowStatus(L("已清空拼图", "Collage cleared")); return Task.CompletedTask; }, compact: true));
        bar.Children.Add(actions);
        Grid.SetRow(bar, 1);
        area.Children.Add(bar);
        return area;
    }

    /// <summary>画布外的工作区底色；透明画布本身画棋盘格（见 DrawCheckerboard）。</summary>
    private Brush Checkerboard() => Palette.Brush(_palette.IsDark ? Color.FromArgb(255, 22, 26, 34) : Color.FromArgb(255, 236, 239, 244));

    private void Render()
    {
        var aspect = CollageLayout.Aspects[_aspect];
        var scale = PreviewHeight / 1080.0;
        _canvas.Height = PreviewHeight;
        _canvas.Width = PreviewHeight * aspect.Width / aspect.Height;
        _canvas.Children.Clear();
        var exportHeight = 1080 * _scale;
        _pixels.Text = $"{(int)Math.Round(exportHeight * (double)aspect.Width / aspect.Height)} × {exportHeight}";

        if (_backgroundImage is not null) _canvas.Background = new ImageBrush { ImageSource = _backgroundImage, Stretch = Stretch.UniformToFill };
        else if (_background != 0) _canvas.Background = Palette.Brush(Argb(_background));
        else
        {
            _canvas.Background = null;
            if (!_exporting) DrawCheckerboard(_canvas.Width, _canvas.Height);
        }
        _surface.Width = _canvas.Width;
        _surface.Height = _canvas.Height;
        _surface.CornerRadius = new CornerRadius(_canvasRadius * scale);

        var padding = _padding * scale;
        var gap = _gap * scale;
        var radius = _radius * scale;
        var slots = CollageLayout.Slots(_layout, Landscape);
        foreach (var key in _slots.Keys.Where(key => key >= slots.Length).ToList()) { _slots.Remove(key); _crops.Remove(key); }
        if (_selectedSlot >= slots.Length) _selectedSlot = null;
        var innerWidth = _canvas.Width - padding * 2;
        var innerHeight = _canvas.Height - padding * 2;
        for (var index = 0; index < slots.Length; index++)
        {
            var slot = slots[index];
            var width = Math.Max(1, slot.Width * innerWidth - gap);
            var height = Math.Max(1, slot.Height * innerHeight - gap);
            var cell = SlotCell(index, width, height, radius, scale);
            Canvas.SetLeft(cell, padding + slot.X * innerWidth + gap / 2);
            Canvas.SetTop(cell, padding + slot.Y * innerHeight + gap / 2);
            _canvas.Children.Add(cell);
        }
        if (!_exporting && _canvasRadius > 0)
        {
            // 预览里把画布圆角外面盖成底色；导出时由 ScreenshotOutput 抠成透明。
            var full = new Rect(0, 0, _canvas.Width, _canvas.Height);
            var mask = RoundedGeometry.Ring(new Rect(-2, -2, _canvas.Width + 4, _canvas.Height + 4), 0, full, _canvasRadius * scale);
            _canvas.Children.Add(new Microsoft.UI.Xaml.Shapes.Path { Data = mask, Fill = Palette.Brush(_palette.IsDark ? Color.FromArgb(255, 22, 26, 34) : Color.FromArgb(255, 236, 239, 244)), IsHitTestVisible = false });
        }
        var filled = Enumerable.Range(0, slots.Length).Count(_slots.ContainsKey);
        _canvasHint.Text = _selectedSlot is { } selected && _slots.ContainsKey(selected)
            ? L($"第 {selected + 1} 格 · 滚轮缩放，拖动调整位置，右键可与别的格子交换 · Delete 移除", $"Slot {selected + 1} · Scroll to zoom, drag to pan, right-click to swap · Delete to remove")
            : L($"已填 {filled} / {slots.Length} 格 · 点左侧图片填入，或把图片文件拖进格子", $"{filled} / {slots.Length} filled · Click images on the left or drag files into slots");
        if (!_suppressInspector) BuildInspector();
    }

    private void DrawCheckerboard(double width, double height)
    {
        var pixelWidth = Math.Max(1, (int)Math.Ceiling(width));
        var pixelHeight = Math.Max(1, (int)Math.Ceiling(height));
        var key = (pixelWidth, pixelHeight, _palette.IsDark);
        if (_checkerboardBitmap is null || _checkerboardKey != key)
        {
            const int cell = 12;
            var bitmap = new WriteableBitmap(pixelWidth, pixelHeight);
            var pixels = new byte[pixelWidth * pixelHeight * 4];
            for (var y = 0; y < pixelHeight; y++)
            {
                var rowParity = (y / cell) & 1;
                var rowOffset = y * pixelWidth * 4;
                for (var x = 0; x < pixelWidth; x++)
                {
                    var isDark = ((x / cell) & 1) == rowParity;
                    var offset = rowOffset + x * 4;
                    if (isDark)
                    {
                        pixels[offset] = 236;
                        pixels[offset + 1] = 232;
                        pixels[offset + 2] = 232;
                        pixels[offset + 3] = 255;
                    }
                    else
                    {
                        pixels[offset] = 255;
                        pixels[offset + 1] = 255;
                        pixels[offset + 2] = 255;
                        pixels[offset + 3] = 255;
                    }
                }
            }
            using var stream = bitmap.PixelBuffer.AsStream();
            stream.Write(pixels, 0, pixels.Length);
            bitmap.Invalidate();
            _checkerboardBitmap = bitmap;
            _checkerboardKey = key;
        }
        _canvas.Children.Add(new Image { Width = width, Height = height, Source = _checkerboardBitmap, Stretch = Stretch.Fill, IsHitTestVisible = false });
    }

    /// <summary>mac CollageSlotCell：有图时铺满格子并可平移缩放；空格显示序号和提示；选中描强调色。</summary>
    private Grid SlotCell(int index, double width, double height, double radius, double scale)
    {
        var selected = _selectedSlot == index && !_exporting;
        var cell = new Grid { Width = width, Height = height };
        var frame = new Border { CornerRadius = new CornerRadius(radius), BorderThickness = new Thickness(_border * scale), BorderBrush = Palette.Brush(Argb(_borderColor)) };
        if (_slots.TryGetValue(index, out var slot))
        {
            var crop = _crops.GetValueOrDefault(index, (Zoom: 1.0, X: 0.5, Y: 0.5));
            frame.Background = new ImageBrush
            {
                ImageSource = slot.Image, Stretch = Stretch.UniformToFill,
                RelativeTransform = new CompositeTransform { CenterX = crop.X, CenterY = crop.Y, ScaleX = crop.Zoom, ScaleY = crop.Zoom },
            };
        }
        else if (!_exporting)
        {
            frame.Background = Palette.Brush(_palette.BgHighlight, 0.85);
            var placeholder = new StackPanel { Spacing = 4, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
            var number = Label((index + 1).ToString(System.Globalization.CultureInfo.InvariantCulture), 18, _palette.TextMuted, FontWeights.SemiBold);
            number.HorizontalAlignment = HorizontalAlignment.Center;
            placeholder.Children.Add(number);
            if (width > 110 && height > 70)
            {
                var hint = Label(L("点左侧图片或拖入", "Click left or drop image"), 10, _palette.TextDim);
                hint.HorizontalAlignment = HorizontalAlignment.Center;
                placeholder.Children.Add(hint);
            }
            frame.Child = placeholder;
        }
        cell.Children.Add(frame);
        if (!_slots.ContainsKey(index) && !_exporting)
            cell.Children.Add(new Rectangle { Stroke = Palette.Brush(_palette.Accent, 0.45), StrokeThickness = 1.5, StrokeDashArray = new DoubleCollection { 4, 3 }, RadiusX = radius, RadiusY = radius, IsHitTestVisible = false });
        if (selected)
        {
            cell.Children.Add(new Rectangle { Stroke = Palette.Brush(_palette.Accent), StrokeThickness = 2, RadiusX = radius, RadiusY = radius, IsHitTestVisible = false });
            if (_slots.ContainsKey(index))
            {
                var remove = new Border
                {
                    Width = 22, Height = 22, CornerRadius = new CornerRadius(11), Margin = new Thickness(6), HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top,
                    Background = Palette.Brush(Color.FromArgb(200, 0, 0, 0)), Child = Glyph(Icons.Close, 9, Color.FromArgb(255, 255, 255, 255)),
                };
                ToolTipService.SetToolTip(remove, L("移除这张图片（Delete）", "Remove image (Delete)"));
                remove.PointerPressed += (_, args) => args.Handled = true;
                remove.Tapped += (_, args) => { args.Handled = true; RemoveSlot(index); };
                cell.Children.Add(remove);
            }
        }
        if (_exporting) return cell;

        cell.Background = Palette.Brush(Color.FromArgb(0, 0, 0, 0));
        cell.PointerPressed += (_, args) =>
        {
            if (!args.GetCurrentPoint(cell).Properties.IsLeftButtonPressed) return;
            if (_selectedSlot != index) { _selectedSlot = index; Render(); return; }
            if (!_slots.ContainsKey(index)) return;
            var crop = _crops.GetValueOrDefault(index, (Zoom: 1.0, X: 0.5, Y: 0.5));
            _pan = (args.GetCurrentPoint(cell).Position, crop.X, crop.Y);
            cell.CapturePointer(args.Pointer);
        };
        cell.PointerMoved += (_, args) =>
        {
            if (_pan is not { } pan || !_slots.ContainsKey(index)) return;
            var point = args.GetCurrentPoint(cell).Position;
            var crop = _crops.GetValueOrDefault(index, (Zoom: 1.0, X: 0.5, Y: 0.5));
            // 放大后拖动：缩放中心往反方向移，画面跟着手走。
            var factor = crop.Zoom <= 1 ? 0 : 1 / (crop.Zoom - 1);
            _crops[index] = (crop.Zoom, Math.Clamp(pan.X - (point.X - pan.Start.X) / width * factor, 0, 1), Math.Clamp(pan.Y - (point.Y - pan.Start.Y) / height * factor, 0, 1));
            UpdateSlotBrush(frame, index);
        };
        cell.PointerReleased += (_, args) => { _pan = null; cell.ReleasePointerCapture(args.Pointer); };
        cell.PointerCaptureLost += (_, _) => _pan = null;
        cell.PointerWheelChanged += (_, args) =>
        {
            if (!_slots.ContainsKey(index)) return;
            _selectedSlot = index;
            var crop = _crops.GetValueOrDefault(index, (Zoom: 1.0, X: 0.5, Y: 0.5));
            var zoom = Math.Clamp(crop.Zoom * Math.Pow(1.1, args.GetCurrentPoint(cell).Properties.MouseWheelDelta / 120.0), 1, 5);
            _crops[index] = (zoom, crop.X, crop.Y);
            UpdateSlotBrush(frame, index);
            args.Handled = true;
        };
        cell.DoubleTapped += (_, args) => { args.Handled = true; _crops.Remove(index); Render(); };
        ToolTipService.SetToolTip(cell, _slots.ContainsKey(index)
            ? L("滚轮缩放 · 拖动调整位置 · 双击复位", "Scroll to zoom · Drag to pan · Double-click to reset")
            : L("点左侧图片填入，或拖入图片文件", "Click an image on the left or drop an image file"));

        // 拖放：左侧缩略图、别的格子（交换）、资源管理器里的图片文件。
        cell.AllowDrop = true;
        // 选中格子里按住拖动用于平移图片，交换格子放在右键菜单里。
        cell.DragOver += (_, args) =>
        {
            args.AcceptedOperation = args.DataView.Contains(StandardDataFormats.Text) || args.DataView.Contains(StandardDataFormats.StorageItems)
                ? DataPackageOperation.Copy : DataPackageOperation.None;
        };
        cell.Drop += async (_, args) =>
        {
            try
            {
                if (args.DataView.Contains(StandardDataFormats.Text))
                {
                    var text = await args.DataView.GetTextAsync();
                    if (text.StartsWith(RecordDragPrefix, StringComparison.Ordinal) && Guid.TryParse(text[RecordDragPrefix.Length..], out var id)
                        && _records.FirstOrDefault(record => record.Id == id) is { } record)
                    {
                        _selectedSlot = index;
                        await FillFromRecordAsync(record, index);
                        return;
                    }
                }
                if (args.DataView.Contains(StandardDataFormats.StorageItems))
                {
                    var items = await args.DataView.GetStorageItemsAsync();
                    var target = index;
                    var oversized = false;
                    var added = 0;
                    for (var item = 0; item < items.Count; item++)
                    {
                        var entry = items[item];
                        if (!entry.IsOfType(StorageItemTypes.File) || string.IsNullOrEmpty(entry.Path) || !IsImage(entry.Path)) continue;
                        var info = new FileInfo(entry.Path);
                        if (!info.Exists) continue;
                        if (info.Length > MaxImageFileBytes) { oversized = true; continue; }
                        _slots[target] = new SlotImage(await ImageRendering.LoadAsync(await File.ReadAllBytesAsync(entry.Path)), null);
                        _crops.Remove(target);
                        added++;
                        if (NextEmpty() is not { } next) break;
                        target = next;
                    }
                    _selectedSlot = index;
                    Render();
                    RenderSources();
                    if (oversized) ShowStatus(added > 0 ? L("部分图片超过 50 MB 已跳过", "Skipped some images over 50 MB") : L("图片文件不能超过 50 MB", "Image files cannot exceed 50 MB"));
                }
            }
            catch (Exception error) { Log.Error("拖入拼图失败", error); ShowStatus("只能拖入图片文件"); }
        };
        if (_slots.ContainsKey(index))
        {
            var menu = new MenuFlyout();
            var count = SlotCount;
            for (var other = 0; other < count; other++)
            {
                if (other == index) continue;
                var target = other;
                var item = new MenuFlyoutItem { Text = L($"与第 {other + 1} 格交换", $"Swap with Slot {other + 1}") };
                item.Click += (_, _) => SwapSlots(index, target);
                menu.Items.Add(item);
            }
            menu.Items.Add(new MenuFlyoutSeparator());
            var reset = new MenuFlyoutItem { Text = L("复位缩放和位置", "Reset Zoom & Position") };
            reset.Click += (_, _) => { _crops.Remove(index); Render(); };
            menu.Items.Add(reset);
            var delete = new MenuFlyoutItem { Text = L("移除图片", "Remove Image") };
            delete.Click += (_, _) => RemoveSlot(index);
            menu.Items.Add(delete);
            cell.ContextFlyout = menu;
        }
        return cell;
    }

    private void UpdateSlotBrush(Border frame, int index)
    {
        if (frame.Background is ImageBrush { RelativeTransform: CompositeTransform transform })
        {
            var crop = _crops.GetValueOrDefault(index, (Zoom: 1.0, X: 0.5, Y: 0.5));
            transform.CenterX = crop.X; transform.CenterY = crop.Y; transform.ScaleX = crop.Zoom; transform.ScaleY = crop.Zoom;
        }
    }

    private void SwapSlots(int first, int second)
    {
        var a = _slots.GetValueOrDefault(first);
        var b = _slots.GetValueOrDefault(second);
        if (a is null) _slots.Remove(second); else _slots[second] = a;
        if (b is null) _slots.Remove(first); else _slots[first] = b;
        var cropA = _crops.TryGetValue(first, out var ca) ? ca : ((double, double, double)?)null;
        var cropB = _crops.TryGetValue(second, out var cb) ? cb : ((double, double, double)?)null;
        _crops.Remove(first); _crops.Remove(second);
        if (cropA is { } x) _crops[second] = x;
        if (cropB is { } y) _crops[first] = y;
        _selectedSlot = second;
        Render();
        RenderSources();
    }

    private void RemoveSlot(int index)
    {
        _slots.Remove(index);
        _crops.Remove(index);
        Render();
        RenderSources();
    }

    private static bool IsImage(string path) => Path.GetExtension(path).ToLowerInvariant() is ".png" or ".jpg" or ".jpeg" or ".gif" or ".bmp" or ".webp" or ".tif" or ".tiff" or ".heic";

    // ───────────── 右栏：版式、风格、颜色、背景图 ─────────────

    private void BuildInspector()
    {
        _inspector.Children.Clear();
        var slots = CollageLayout.Slots(_layout, Landscape);
        var templates = new Grid { ColumnSpacing = 6, RowSpacing = 6 };
        for (var column = 0; column < 3; column++) templates.ColumnDefinitions.Add(new ColumnDefinition());
        var favorites = _settings.Current.CollageFavorites.Split(',', StringSplitOptions.RemoveEmptyEntries).ToHashSet();
        var order = Enumerable.Range(0, CollageLayout.Titles.Length).OrderByDescending(index => favorites.Contains($"{_aspect}:{index}")).ToList();
        for (var position = 0; position < order.Count; position++)
        {
            if (position % 3 == 0) templates.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var tile = TemplateTile(order[position], favorites.Contains($"{_aspect}:{order[position]}"));
            Grid.SetColumn(tile, position % 3);
            Grid.SetRow(tile, position / 3);
            templates.Children.Add(tile);
        }
        _inspector.Children.Add(Section(L("版式", "Layout"), Label(L($"{slots.Length} 张", $"{slots.Length} slots"), 11, _palette.TextDim), templates));

        var presets = new VariableSizedWrapGrid { Orientation = Orientation.Horizontal, ItemWidth = 72, ItemHeight = 30 };
        foreach (var preset in Presets)
        {
            var on = preset.Gap == _gap && preset.Padding == _padding && preset.Radius == _radius && preset.CanvasRadius == _canvasRadius && preset.Border == _border && preset.Background == _background;
            var chip = new Border
            {
                Margin = new Thickness(0, 0, 6, 6), Padding = new Thickness(4, 0, 4, 0), CornerRadius = new CornerRadius(_palette.ControlCorner), BorderThickness = new Thickness(1),
                Background = Palette.Brush(on ? _palette.SelectedFill : _palette.BgHighlight), BorderBrush = Palette.Brush(on ? Palette.Alpha(_palette.Accent, 0.54) : _palette.BorderSubtle),
                Child = new TextBlock { Text = preset.Title, FontSize = 11, FontWeight = FontWeights.SemiBold, Foreground = Palette.Brush(on ? _palette.TextPrimary : _palette.TextSecondary), TextWrapping = TextWrapping.NoWrap, TextTrimming = TextTrimming.CharacterEllipsis, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center },
            };
            chip.Tapped += (_, args) =>
            {
                args.Handled = true;
                (_gap, _padding, _radius, _canvasRadius, _border, _background, _borderColor) = (preset.Gap, preset.Padding, preset.Radius, preset.CanvasRadius, preset.Border, preset.Background, preset.BorderColor);
                Changed();
            };
            presets.Children.Add(chip);
        }
        var style = new StackPanel { Spacing = 12 };
        style.Children.Add(presets);
        style.Children.Add(SliderRow(L("格子间距", "Spacing"), 0, 80, _gap, value => _gap = value));
        style.Children.Add(SliderRow(L("外边距", "Padding"), 0, 80, _padding, value => _padding = value));
        style.Children.Add(SliderRow(L("格子圆角", "Cell Radius"), 0, 80, _radius, value => _radius = value));
        style.Children.Add(SliderRow(L("画布圆角", "Canvas Radius"), 0, 80, _canvasRadius, value => _canvasRadius = value));
        style.Children.Add(SliderRow(L("边框粗细", "Border Width"), 0, 24, _border, value => _border = value));
        var reset = Label(L("重置", "Reset"), 11, _palette.Accent, FontWeights.SemiBold);
        reset.Tapped += (_, _) => { (_gap, _padding, _radius, _canvasRadius, _border, _background, _borderColor) = (0, 0, 0, 0, 0, 0, 0xFFFFFFFF); Changed(); };
        ToolTipService.SetToolTip(reset, L("恢复无缝样式（保留背景图）", "Reset to Seamless style (keeps background image)"));
        _inspector.Children.Add(Section(L("风格", "Style"), reset, style));

        var colors = new StackPanel { Spacing = 10 };
        colors.Children.Add(ColorRow(L("背景", "Background"), _background, value => _background = value));
        var borderRow = ColorRow(L("边框", "Border"), _borderColor, value => _borderColor = value);
        borderRow.Opacity = _border > 0 ? 1 : 0.5;
        ToolTipService.SetToolTip(borderRow, _border > 0 ? L("边框颜色", "Border color") : L("先调大边框粗细", "Increase border width first"));
        colors.Children.Add(borderRow);
        _inspector.Children.Add(Section(L("颜色", "Colors"), null, colors));

        var background = new StackPanel { Spacing = 8 };
        if (_backgroundImage is not null)
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10 };
            row.Children.Add(new Border { Width = 40, Height = 40, CornerRadius = new CornerRadius(Math.Min(6, _palette.ControlCorner)), BorderBrush = Palette.Brush(_palette.BorderSubtle), BorderThickness = new Thickness(1), Background = new ImageBrush { ImageSource = _backgroundImage, Stretch = Stretch.UniformToFill } });
            var texts = new StackPanel { Spacing = 4, VerticalAlignment = VerticalAlignment.Center };
            texts.Children.Add(Label(_backgroundName ?? L("背景图片", "Background Image"), 11, _palette.TextSecondary));
            var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10 };
            var replace = Label(L("更换", "Replace"), 11, _palette.Accent, FontWeights.SemiBold);
            replace.Tapped += async (_, args) =>
            {
                args.Handled = true;
                try { await ChooseBackgroundAsync(); }
                catch (Exception error) { Log.Error("更换背景图片失败", error); ShowStatus(L("更换背景图片失败", "Failed to replace background image")); }
            };
            var remove = Label(L("移除", "Remove"), 11, _palette.Danger, FontWeights.SemiBold);
            remove.Tapped += (_, args) => { args.Handled = true; _backgroundModified = true; _backgroundImage = null; _backgroundPath = ""; Changed(); };
            actions.Children.Add(replace);
            actions.Children.Add(remove);
            texts.Children.Add(actions);
            row.Children.Add(texts);
            background.Children.Add(row);
        }
        else
        {
            // 与 mac 一样从文件选择；Windows 上另外可以直接用剪贴板里的图片。
            var choose = CommandButton(L("选择图片…", "Choose…"), Icons.Image, L("选一张图片铺在格子后面", "Choose an image behind the collage"), prominent: false, ChooseBackgroundAsync);
            choose.HorizontalAlignment = HorizontalAlignment.Stretch;
            background.Children.Add(choose);
            var paste = Label(L("或使用剪贴板里的图片", "Or use clipboard image"), 11, _palette.Accent, FontWeights.SemiBold);
            paste.HorizontalAlignment = HorizontalAlignment.Center;
            paste.Tapped += async (_, args) =>
            {
                args.Handled = true;
                try { await PasteBackgroundAsync(); }
                catch (Exception error) { Log.Error("粘贴背景图片失败", error); ShowStatus(L("粘贴背景图片失败", "Failed to paste background image")); }
            };
            background.Children.Add(paste);
        }
        _inspector.Children.Add(Section(L("背景图", "Background Image"), null, background));
    }

    private StackPanel Section(string title, FrameworkElement? accessory, UIElement content)
    {
        var section = new StackPanel { Spacing = 10 };
        var head = new Grid();
        head.Children.Add(Label(title, 12, _palette.TextPrimary, FontWeights.SemiBold));
        if (accessory is not null) { accessory.HorizontalAlignment = HorizontalAlignment.Right; accessory.VerticalAlignment = VerticalAlignment.Center; head.Children.Add(accessory); }
        section.Children.Add(head);
        section.Children.Add(content);
        return section;
    }

    /// <summary>mac CollageTemplateTile：版式缩略图 + 名称，右上角星标收藏（收藏的排在前面）。</summary>
    private Border TemplateTile(int layout, bool favorite)
    {
        var selected = layout == _layout;
        var aspect = CollageLayout.Aspects[_aspect];
        var glyphHeight = 34.0;
        var glyphWidth = Math.Min(52, glyphHeight * aspect.Width / aspect.Height);
        if (glyphWidth >= 52) glyphHeight = 52.0 * aspect.Height / aspect.Width;
        var glyph = new Canvas { Width = glyphWidth, Height = glyphHeight, HorizontalAlignment = HorizontalAlignment.Center };
        foreach (var slot in CollageLayout.Slots(layout, Landscape))
        {
            var rect = new Rectangle
            {
                Width = Math.Max(1, slot.Width * glyphWidth - 2), Height = Math.Max(1, slot.Height * glyphHeight - 2), RadiusX = 1.5, RadiusY = 1.5,
                Fill = Palette.Brush(selected ? _palette.Accent : _palette.TextMuted, selected ? 0.85 : 0.45),
            };
            Canvas.SetLeft(rect, slot.X * glyphWidth + 1);
            Canvas.SetTop(rect, slot.Y * glyphHeight + 1);
            glyph.Children.Add(rect);
        }
        var stack = new StackPanel { Spacing = 5, Padding = new Thickness(4, 8, 4, 6) };
        stack.Children.Add(new Border { Height = 36, Child = glyph });
        var title = Label(CollageLayout.Titles[layout], 10, selected ? _palette.TextPrimary : _palette.TextMuted, FontWeights.SemiBold);
        title.HorizontalAlignment = HorizontalAlignment.Center;
        stack.Children.Add(title);
        var star = new Border
        {
            Width = 18, Height = 18, Margin = new Thickness(2), HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top,
            Background = Palette.Brush(Color.FromArgb(0, 0, 0, 0)), Child = Glyph(favorite ? "" : "", 10, favorite ? _palette.Warning : _palette.TextDim),
            Opacity = favorite ? 1 : 0,
        };
        ToolTipService.SetToolTip(star, favorite ? L("取消收藏", "Unstar") : L("收藏这个版式", "Star this layout"));
        star.Tapped += (_, args) => { args.Handled = true; ToggleFavorite(layout); };
        var host = new Grid { Children = { stack, star } };
        var tile = new Border
        {
            CornerRadius = new CornerRadius(_palette.ControlCorner), BorderThickness = new Thickness(1), Child = host,
            Background = Palette.Brush(selected ? _palette.SelectedFill : _palette.BgHighlight),
            BorderBrush = Palette.Brush(selected ? Palette.Alpha(_palette.Accent, 0.54) : _palette.BorderSubtle),
        };
        tile.PointerEntered += (_, _) => star.Opacity = 1;
        tile.PointerExited += (_, _) => star.Opacity = favorite ? 1 : 0;
        tile.Tapped += (_, args) => { args.Handled = true; _layout = layout; Changed(); };
        ToolTipService.SetToolTip(tile, CollageLayout.Titles[layout]);
        return tile;
    }

    private void ToggleFavorite(int layout)
    {
        var id = $"{_aspect}:{layout}";
        var favorites = _settings.Current.CollageFavorites.Split(',', StringSplitOptions.RemoveEmptyEntries).ToList();
        if (!favorites.Remove(id)) favorites.Insert(0, id);
        try { _settings.Update(current => current with { CollageFavorites = string.Join(',', favorites) }); }
        catch (Exception error) { Log.Error("保存拼图收藏失败", error); }
        BuildInspector();
    }

    private Grid SliderRow(string title, int minimum, int maximum, int value, Action<int> changed)
    {
        var row = new Grid { RowSpacing = 4 };
        row.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        row.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        row.Children.Add(Label(title, 11, _palette.TextMuted));
        var number = Label(value.ToString(System.Globalization.CultureInfo.InvariantCulture), 11, _palette.TextSecondary, FontWeights.SemiBold);
        number.FontFamily = new FontFamily("Cascadia Mono, Consolas");
        number.HorizontalAlignment = HorizontalAlignment.Right;
        row.Children.Add(number);
        var slider = new CompactSlider(_chrome, minimum, maximum, value, 222);
        slider.Changed += next =>
        {
            var rounded = (int)Math.Round(next);
            number.Text = rounded.ToString(System.Globalization.CultureInfo.InvariantCulture);
            changed(rounded);
            RenderCanvasOnly();
        };
        Grid.SetRow(slider.Element, 1);
        row.Children.Add(slider.Element);
        return row;
    }

    private StackPanel ColorRow(string title, uint value, Action<uint> changed)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        var label = Label(title, 11, _palette.TextMuted);
        label.Width = 30;
        label.VerticalAlignment = VerticalAlignment.Center;
        row.Children.Add(label);
        foreach (var (name, argb) in Swatches)
        {
            var on = argb == value;
            var dot = new Grid { Width = 16, Height = 16 };
            if (argb == 0)
            {
                dot.Children.Add(new Ellipse { Fill = Palette.Brush(Color.FromArgb(255, 255, 255, 255)) });
                dot.Children.Add(new Line { X1 = 3, Y1 = 13, X2 = 13, Y2 = 3, Stroke = Palette.Brush(_palette.Danger), StrokeThickness = 1.5 });
            }
            else dot.Children.Add(new Ellipse { Fill = Palette.Brush(Argb(argb)) });
            dot.Children.Add(new Ellipse { Stroke = Palette.Brush(_palette.Border), StrokeThickness = 1 });
            var ring = new Border
            {
                Width = 22, Height = 22, CornerRadius = new CornerRadius(11), BorderThickness = new Thickness(1.5), Child = dot,
                BorderBrush = Palette.Brush(on ? _palette.Accent : Color.FromArgb(0, 0, 0, 0)), Background = Palette.Brush(Color.FromArgb(0, 0, 0, 0)),
            };
            ToolTipService.SetToolTip(ring, name);
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(ring, title + name);
            ring.Tapped += (_, args) => { args.Handled = true; changed(argb); Changed(); };
            row.Children.Add(ring);
        }
        return row;
    }

    private async Task PasteBackgroundAsync()
    {
        try
        {
            if (await ClipboardImageAsync() is not { } bytes) { ShowStatus(L("剪贴板里没有图片", "No image in clipboard")); return; }
            var decoded = await Native.Capture.PixelImages.DecodeAsync(bytes);
            await SetBackgroundAsync(await Native.Capture.PixelImages.EncodeAsync(decoded.Pixels, decoded.Width, decoded.Height), L("剪贴板图片", "Clipboard Image"));
        }
        catch (Exception error)
        {
            Log.Error("粘贴背景图片失败", error);
            ShowStatus(error is InvalidDataException or InvalidOperationException ? error.Message : L("无法读取剪贴板中的图片", "Unable to read clipboard image"));
        }
    }

    /// <summary>从文件选择背景图（mac 同样）：按照片方向解码，最长边不超过 4096，导出 3 倍图也不会糊。</summary>
    private async Task ChooseBackgroundAsync()
    {
        string? path;
        try
        {
            path = Native.Windowing.FolderDialog.ChooseFile(Microsoft.UI.Win32Interop.GetWindowFromWindowId(AppWindow.Id), L("选择背景图片", "Choose Background Image"),
                L("图片", "Images"), "*.png;*.jpg;*.jpeg;*.bmp;*.gif;*.webp;*.heic;*.tif;*.tiff", Environment.GetFolderPath(Environment.SpecialFolder.MyPictures));
        }
        catch (Exception error) { Log.Error("打开图片选择框失败", error); ShowStatus(L("无法打开图片选择框", "Unable to open image picker")); return; }
        if (path is null) return;
        try
        {
            if (await Native.Capture.PixelImages.DecodeFileAsync(path, 4096) is not { } png) { ShowStatus(L("无法读取这张图片", "Unable to read this image")); return; }
            await SetBackgroundAsync(png, Path.GetFileName(path));
        }
        catch (Exception error)
        {
            Log.Error("设置背景图片失败", error);
            ShowStatus(L("无法设置背景图片", "Unable to set background image"));
        }
    }

    private async Task SetBackgroundAsync(byte[] png, string name)
    {
        _backgroundModified = true;
        _backgroundPath = Path.Combine(AppPaths.Default.Root, "collage-background.png");
        await File.WriteAllBytesAsync(_backgroundPath, png);
        _backgroundImage = await ImageRendering.LoadAsync(png);
        _backgroundName = name;
        Changed();
    }

    private async Task PasteAsync()
    {
        if (await ClipboardImageAsync() is not { } bytes) { ShowStatus(L("剪贴板里没有图片", "No image in clipboard")); return; }
        await AddAsync(bytes);
    }

    private static async Task<byte[]?> ClipboardImageAsync()
    {
        var data = Clipboard.GetContent();
        if (!data.Contains(StandardDataFormats.Bitmap)) return null;
        using var stream = await (await data.GetBitmapAsync()).OpenReadAsync();
        if (stream.Size == 0) return null;
        if (stream.Size > MaxClipboardBitmapBytes) throw new InvalidDataException(L("剪贴板图片不能超过 64 MB", "Clipboard image cannot exceed 64 MB"));
        using var reader = new Windows.Storage.Streams.DataReader(stream);
        var loaded = await reader.LoadAsync((uint)stream.Size);
        var bytes = new byte[loaded];
        reader.ReadBytes(bytes);
        return bytes;
    }

    // ───────────── 状态、保存、导出 ─────────────

    /// <summary>版式、比例、风格变化：重画画布和右栏，并延迟保存为下次的默认值。</summary>
    private void Changed()
    {
        _aspectChoices.SetSelected(_aspect);
        _scaleChoices.SetSelected(_scale - 1);
        Render();
        _persist.Restart();
    }

    /// <summary>拖滑块时只重画画布，右栏不重建（否则滑块会在拖动中被替换掉）。</summary>
    private void RenderCanvasOnly()
    {
        _suppressInspector = true;
        try { Render(); }
        finally { _suppressInspector = false; }
        _persist.Restart();
    }

    private bool _suppressInspector;

    private void Persist()
    {
        try
        {
            _settings.Update(current => current with
            {
                CollageLayout = _layout, CollageAspect = _aspect, CollageScale = _scale, CollageGap = _gap, CollagePadding = _padding, CollageRadius = _radius,
                CollageCanvasRadius = _canvasRadius, CollageBorder = _border, CollageBackground = 0, CollageBackgroundColor = _background, CollageBorderColor = _borderColor,
                CollageBackgroundImage = _backgroundPath,
            });
        }
        catch (Exception error) { Log.Error("保存拼图设置失败", error); }
    }

    private void ShowStatus(string message)
    {
        _statusText.Text = message;
        _status.Visibility = Visibility.Visible;
        _statusTimer.Stop();
        _statusTimer.Start();
    }

    private async Task ExportAsync(bool save)
    {
        if (_working) return;
        if (_slots.Count == 0) { ShowStatus(L("先放入至少一张图片", "Add at least one image first")); return; }
        _working = true;
        try
        {
            Persist();
            var aspect = CollageLayout.Aspects[_aspect];
            var height = 1080 * _scale;
            var width = (int)Math.Round(height * (double)aspect.Width / aspect.Height);
            var selected = _selectedSlot;
            _selectedSlot = null; _exporting = true; _suppressInspector = true; Render();
            byte[] png;
            if (_canvasRadius <= 0)
            {
                try { png = await ImageRendering.PngAsync(_canvas, width, height); }
                finally { _selectedSlot = selected; _exporting = false; Render(); _suppressInspector = false; FlushPendingTheme(); }
            }
            else
            {
                byte[] pixels;
                try { pixels = await RenderCanvasPixelsAsync(_canvas, width, height); }
                finally { _selectedSlot = selected; _exporting = false; Render(); _suppressInspector = false; FlushPendingTheme(); }
                var output = await Task.Run(() =>
                {
                    Unpremultiply(pixels);
                    return new ScreenshotOutput(_canvasRadius * _scale, 0).Apply(pixels, width, height, 1);
                });
                png = await Native.Capture.PixelImages.EncodeAsync(output.Pixels, output.Width, output.Height);
            }
            if (save)
            {
                var initialDirectory = ExportPaths.ResolveExportDirectory(_settings.Current);
                if (!await ImageRendering.SaveAsAsync(png, Microsoft.UI.Win32Interop.GetWindowFromWindowId(AppWindow.Id), initialDirectory, _settings.Current.ImageExportFormat)) return;
                ShowStatus(L("拼图已保存", "Collage saved"));
            }
            else
            {
                await _copy(png);
                ShowStatus(L("拼图已复制到剪贴板", "Collage copied to clipboard"));
            }
        }
        finally { _working = false; }
    }

    private static async Task<byte[]> RenderCanvasPixelsAsync(FrameworkElement element, int width, int height) =>
        (await ImageRendering.RenderPixelsAsync(element, width, height)).Pixels;

    private static void Unpremultiply(byte[] pixels)
    {
        for (var index = 0; index < pixels.Length; index += 4)
        {
            var alpha = pixels[index + 3];
            if (alpha is 0 or 255) continue;
            pixels[index] = (byte)Math.Min(255, (pixels[index] * 255 + alpha / 2) / alpha);
            pixels[index + 1] = (byte)Math.Min(255, (pixels[index + 1] * 255 + alpha / 2) / alpha);
            pixels[index + 2] = (byte)Math.Min(255, (pixels[index + 2] * 255 + alpha / 2) / alpha);
        }
    }

    private async void OnKeyDown(object sender, KeyRoutedEventArgs args)
    {
        try
        {
            var ctrl = InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Control).HasFlag(CoreVirtualKeyStates.Down);
            switch (args.Key)
            {
                case VirtualKey.C when ctrl: args.Handled = true; await ExportAsync(save: false); break;
                case VirtualKey.S when ctrl: args.Handled = true; await ExportAsync(save: true); break;
                case VirtualKey.V when ctrl: args.Handled = true; await PasteAsync(); break;
                case VirtualKey.Delete or VirtualKey.Back when _selectedSlot is { } slot && _slots.ContainsKey(slot): args.Handled = true; RemoveSlot(slot); break;
                case VirtualKey.Escape: args.Handled = true; Close(); break;
            }
        }
        catch (Exception error) { Log.Error("拼图快捷键失败", error); ShowStatus("操作失败：" + error.Message); }
    }

    private static Color Argb(uint value) => Color.FromArgb((byte)(value >> 24), (byte)(value >> 16), (byte)(value >> 8), (byte)value);

    private void AddHairline(Grid grid, int row)
    {
        var line = new Border { Background = Palette.Brush(_palette.Border) };
        Grid.SetRow(line, row);
        grid.Children.Add(line);
    }

    private void AddDivider(Grid grid, int column)
    {
        var line = new Border { Background = Palette.Brush(_palette.Border) };
        Grid.SetColumn(line, column);
        grid.Children.Add(line);
    }
}
