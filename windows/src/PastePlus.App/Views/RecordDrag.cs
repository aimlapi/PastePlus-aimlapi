using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media.Imaging;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Models;
using PastePlus.Core.Platform;
using PastePlus.Core.Presentation;
using PastePlus.Core.Services;
using PastePlus.Native.Input;
using PastePlus.Native.Windowing;
using Windows.ApplicationModel.DataTransfer;
using Windows.Foundation;
using Windows.Graphics.Imaging;
using Windows.Storage;
using Windows.Storage.Streams;
using Windows.UI;
using static PastePlus.App.Views.PanelControls;

namespace PastePlus.App.Views;

/// <summary>松手以后怎么收尾。</summary>
internal enum RecordLanding
{
    /// <summary>发给了一台设备，进度由设备栏显示。</summary>
    Sent,
    /// <summary>停在收不到的设备上，原因已经写在上面了。</summary>
    Refused,
    /// <summary>目标应用自己收下了。</summary>
    Accepted,
    Cancelled,
    /// <summary>目标应用不接收拖放，改成粘贴过去。</summary>
    Paste,
}

/// <summary>
/// 一个历史面板里的拖拽，从拎起到落地。晾衣架、卡片栏和托盘列表共用。
/// 结束回调不一定送达（面板被隐藏、形态被切换），所以能从外面随时复位，迟到的回调靠会话编号识别。
/// </summary>
internal sealed class RecordDrag(HistoryService history, DeviceBar? bar, IDeviceBarHost host)
{
    private ClotheslineDropPolicy.SessionTracker _session;
    /// <summary>落点与起点很近时是原地松手，算取消。</summary>
    private (int X, int Y) _origin;
    private DragCancellationMonitor? _cancellation;
    private RecordLift? _lift;
    private bool _isLifted;

    public bool IsActive => _session.IsActive;

    public bool Matches(Guid session) => _session.Matches(session);

    /// <summary>已经按过 Esc。</summary>
    public bool IsCancelled => _cancellation?.Cancelled == true;

    public IReadOnlyList<ClipboardRecord> Records => _lift?.Records ?? [];

    /// <summary>备好要拖走的内容和拎起来的样子。原始数据已经不在时抛出异常。</summary>
    public async Task PrepareAsync(Guid session, IReadOnlyList<ClipboardRecord> records, FrameworkElement card, DragStartingEventArgs args)
    {
        _session.Begin(session);
        _origin = WindowHelper.CursorPosition();
        _cancellation?.Dispose();
        _cancellation = null;
        var ui = Microsoft.UI.Dispatching.DispatcherQueue.GetForCurrentThread();
        _cancellation = new DragCancellationMonitor(() => ui.TryEnqueue(() =>
        {
            if (_isLifted && Matches(session)) DragStarter.Cancel();
        }));
        _lift = new RecordLift(records);
        args.AllowedOperations = DataPackageOperation.Copy;
        var position = args.GetPosition(card);
        await FillAsync(args.Data, records, history);
        try
        {
            if (await LiftAsync(card, records.Count, host.Palette) is not { } lifted) return;
            var (scale, held) = (ScaleOf(card), lifted.Held);
            var (x, y) = lifted.Anchor(position.X * scale, position.Y * scale, card.ActualWidth * scale, card.ActualHeight * scale);
            args.DragUI.SetContentFromSoftwareBitmap(ToBitmap(lifted.Picture), new Point(x, y));
            var source = bar?.IsAvailable == true ? await ImageRendering.FromPixelsAsync(held.Pixels, held.Width, held.Height, premultipliedAlpha: true) : null;
            if (Matches(session)) _lift = new RecordLift(records, lifted, ToBitmap(held), source);
        }
        catch (Exception error)
        {
            // 画不出来就用系统默认的样子，照样能拖。
            Log.Warn($"画不出拎起来的卡片：{error.GetType().Name}");
        }
    }

    /// <summary>真的拎起来了，设备出现。</summary>
    public void Activate(bool isFromPopup)
    {
        _isLifted = true;
        if (_lift is { } lift) bar?.BeginDrag(lift, host, isFromPopup);
    }

    /// <summary>面板隐藏、形态切换，或者没能拖起来。</summary>
    public void Reset()
    {
        _session.Reset();
        _cancellation?.Dispose();
        (_cancellation, _lift, _isLifted) = (null, null, false);
    }

    /// <summary>松手了，复原全部状态。Target 是落点所在的应用窗口。</summary>
    public (RecordLanding Landing, IReadOnlyList<ClipboardRecord> Records, WindowHandle Target) End(DataPackageOperation result, double scale)
    {
        var (x, y) = WindowHelper.CursorPosition();
        var (records, isCancelled) = (Records, IsCancelled);
        // 要在面板恢复接收鼠标之前取，否则拿到的会是面板自己。
        var target = PasteTarget.DropTargetAt(x, y);
        // 下面的应用没收下，又落在面板范围内、桌面或任务栏上，等于放回去。
        var isTakenBack = bar?.Contains(x, y) == true || target.IsEmpty || Contains(host.PanelFrame, x, y);
        var drop = bar?.EndDrag(x, y, isCancelled) ?? DeviceBarDrop.Elsewhere;
        var distance = Math.Sqrt(Math.Pow(x - _origin.X, 2) + Math.Pow(y - _origin.Y, 2)) / Math.Max(0.5, scale);
        Reset();
        return (drop switch
        {
            DeviceBarDrop.Sent => RecordLanding.Sent,
            DeviceBarDrop.Refused => RecordLanding.Refused,
            _ => ClotheslineDropPolicy.Outcome(result != DataPackageOperation.None, distance, isCancelled || isTakenBack) switch
            {
                ClotheslineDropOutcome.AcceptedNatively => RecordLanding.Accepted,
                ClotheslineDropOutcome.Cancelled => RecordLanding.Cancelled,
                _ => RecordLanding.Paste,
            },
        }, records, target);
    }

    private static bool Contains(Windows.Graphics.RectInt32 frame, int x, int y) => x >= frame.X && x < frame.X + frame.Width && y >= frame.Y && y < frame.Y + frame.Height;

    // ───────────── 带走的内容 ─────────────

    private static async Task FillAsync(DataPackage data, IReadOnlyList<ClipboardRecord> records, HistoryService history)
    {
        data.RequestedOperation = DataPackageOperation.Copy;
        var files = new List<IStorageItem>();
        var texts = new List<string>();
        foreach (var record in records)
        {
            switch (record.Kind)
            {
                case ClipboardKind.Image:
                    var path = history.ImageFilePath(record);
                    if (path is null || !File.Exists(path)) throw new FileNotFoundException(L("图片文件已不存在", "Image file no longer exists"), record.ImagePath);
                    var image = await StorageFile.GetFileFromPathAsync(path);
                    if (records.Count == 1) data.SetBitmap(RandomAccessStreamReference.CreateFromFile(image)); else files.Add(image);
                    break;
                case ClipboardKind.File:
                    foreach (var file in record.FilePaths)
                    {
                        if (File.Exists(file)) files.Add(await StorageFile.GetFileFromPathAsync(file));
                        else if (Directory.Exists(file)) files.Add(await StorageFolder.GetFolderFromPathAsync(file));
                        else throw new FileNotFoundException(L("文件已不存在", "File no longer exists"), file);
                    }
                    break;
                default:
                    var text = record.Text ?? record.UrlString ?? record.Preview;
                    texts.Add(text);
                    if (records.Count == 1 && record.Kind == ClipboardKind.Link && Uri.TryCreate(text, UriKind.Absolute, out var uri)) data.SetWebLink(uri);
                    break;
            }
        }
        if (files.Count > 0) data.SetStorageItems(files);
        if (texts.Count > 0) data.SetText(string.Join(Environment.NewLine, texts));
    }

    // ───────────── 拎起来的样子 ─────────────

    private static double ScaleOf(FrameworkElement element) => Math.Max(0.5, element.XamlRoot?.RasterizationScale ?? 1);

    /// <summary>把卡片现在的样子画下来，合成拎起来的图。</summary>
    public static async Task<LiftedCard?> LiftAsync(FrameworkElement card, int count, Palette palette)
    {
        if (card.ActualWidth < 1 || card.ActualHeight < 1) return null;
        var picture = await RenderAsync(card);
        var badge = count > 1 ? await RenderBadgeAsync(card, count, palette) : null;
        var (scale, isStill) = (ScaleOf(card), !Motion.IsEnabled);
        var (surface, line) = (Argb(Palette.OpaqueComposite(palette.BgElevated, palette.BgBase)), Argb(Palette.OpaqueComposite(palette.Border, palette.BgBase)));
        return await Task.Run(() => LiftedCard.Compose(picture, count, badge, scale, isStill, surface, line));
    }

    private static uint Argb(Color color) => (uint)(color.A << 24 | color.R << 16 | color.G << 8 | color.B);

    private static async Task<CardPicture> RenderAsync(FrameworkElement element)
    {
        var bitmap = new RenderTargetBitmap();
        await bitmap.RenderAsync(element);
        var buffer = await bitmap.GetPixelsAsync();
        using var reader = DataReader.FromBuffer(buffer);
        var pixels = new byte[buffer.Length];
        reader.ReadBytes(pixels);
        return new CardPicture(pixels, bitmap.PixelWidth, bitmap.PixelHeight);
    }

    /// <summary>写着条数的小圆牌。要先放进界面里才画得出来，放在看不见的地方。</summary>
    private static async Task<CardPicture?> RenderBadgeAsync(FrameworkElement near, int count, Palette palette)
    {
        if (near.XamlRoot?.Content is not Panel root) return null;
        var text = Label($"{count}", 13, palette.AccentForeground, FontWeights.Bold);
        (text.HorizontalAlignment, text.VerticalAlignment) = (HorizontalAlignment.Center, VerticalAlignment.Center);
        var badge = new Border
        {
            MinWidth = 24, Height = 24, Padding = new Thickness(7, 0, 7, 1), CornerRadius = new CornerRadius(palette.ControlCorner > 0 ? 12 : 0),
            Background = Palette.Brush(palette.Accent), BorderBrush = Palette.Brush(palette.BgElevated), BorderThickness = new Thickness(1.5), Child = text,
        };
        var stage = new Canvas { IsHitTestVisible = false, Children = { badge } };
        Canvas.SetLeft(badge, -2000);
        root.Children.Add(stage);
        try
        {
            root.UpdateLayout();
            return await RenderAsync(badge);
        }
        finally
        {
            root.Children.Remove(stage);
        }
    }

    private static SoftwareBitmap ToBitmap(CardPicture picture)
    {
        using var writer = new DataWriter();
        writer.WriteBytes(picture.Pixels);
        return SoftwareBitmap.CreateCopyFromBuffer(writer.DetachBuffer(), BitmapPixelFormat.Bgra8, picture.Width, picture.Height, BitmapAlphaMode.Premultiplied);
    }
}

/// <summary>把一张卡片或一行接成可以拖出去的样子。内容要异步准备，迟到的回调靠会话编号识别。</summary>
internal static class RecordDragSource
{
    /// <summary>在自己的面板上松手只是放弃。系统会在卡片上盖一个「禁止」标志，看起来像出了错，去掉它。</summary>
    public static void Calm(UIElement panel, Func<bool> isDragging)
    {
        panel.AllowDrop = true;
        panel.DragEnter += Settle;
        panel.DragOver += Settle;

        void Settle(object sender, DragEventArgs args)
        {
            if (!isDragging()) return;
            args.AcceptedOperation = DataPackageOperation.None;
            args.Handled = true;
            if (args.DragUIOverride is { } ui) (ui.IsCaptionVisible, ui.IsGlyphVisible) = (false, false);
        }
    }

    /// <param name="allowsTouch">手指长按后也能拖。</param>
    /// <param name="prepare">备好内容，不能拖时返回 false。</param>
    /// <param name="activate">已经拎起来了，面板已经不在时返回 false。</param>
    public static void Attach(FrameworkElement element, Func<Guid, DragStartingEventArgs, Task<bool>> prepare, Func<Guid, bool> activate, Func<Guid, DataPackageOperation, Task> end, bool allowsTouch = true)
    {
        Guid? session = null;
        element.DragStarting += async (_, args) =>
        {
            var id = Guid.NewGuid();
            var isPrepared = false;
            var deferral = args.GetDeferral();
            try
            {
                isPrepared = await prepare(id, args);
                if (isPrepared) session = id; else args.Cancel = true;
            }
            catch (Exception error)
            {
                Log.Error("没能开始拖动", error);
                args.Cancel = true;
            }
            finally
            {
                deferral.Complete();
            }
            if (!isPrepared) return;
            try
            {
                if (!activate(id) && session == id) session = null;
            }
            catch (Exception error)
            {
                // 这里已经不在界面框架的事件里，漏出去的异常会让整个应用退出。设备栏出不来时，仍然可以拖到别的应用里。
                Log.Error("拎起卡片后没能显示设备", error);
            }
        };
        element.DropCompleted += (_, args) => Finish(args.DropResult);
        DragStarter.Attach(element, allowsTouch, cancelled: () => Finish(DataPackageOperation.None));

        async void Finish(DataPackageOperation result)
        {
            var id = session;
            session = null;
            try
            {
                if (id is { } ended) await end(ended, result);
            }
            catch (Exception error)
            {
                Log.Error("结束拖动失败", error);
            }
        }
    }
}

/// <summary>
/// 按住鼠标或笔移开一小段就开始拖。不用系统的 CanDrag，有两个原因：
/// 系统开始的拖动没有办法取消，按 Esc 时如果鼠标没动，拖动还在继续，松手照样会放下去；
/// 托盘列表里的一行是按钮，按下就被它收走，CanDrag 不起作用。
/// 手指仍然交给系统，长按后才拖，不影响滚动。
/// </summary>
internal static class DragStarter
{
    private const double Threshold = 5;
    /// <summary>按 Esc 取消后的这段时间里，同一次按键才送到面板，不能再当成关闭。</summary>
    private const long EscapeGrace = 600;

    private static IAsyncOperation<DataPackageOperation>? _running;
    private static long _cancelledAt = -EscapeGrace;

    /// <summary>这一下 Esc 刚刚取消了拖动，面板和弹窗不要理会。</summary>
    public static bool TakesEscape => Environment.TickCount64 - _cancelledAt < EscapeGrace;

    public static void Cancel()
    {
        if (_running is not { } running) return;
        _cancelledAt = Environment.TickCount64;
        try
        {
            running.Cancel();
        }
        catch (Exception error)
        {
            Log.Error("没能取消拖动", error);
        }
    }

    /// <param name="cancelled">被 <see cref="Cancel"/> 取消，或者没有拖起来。这时不会有 DropCompleted。</param>
    public static void Attach(FrameworkElement element, bool allowsTouch, Action cancelled)
    {
        // 按钮会把按下和移动标成已处理。卡片里的小按钮处理过的，就不该再当成拖卡片。
        var includesHandled = element is Button;
        Point? pressed = null;
        if (allowsTouch)
        {
            // 手指碰到时先收到 PointerEntered，再按下，来得及打开。
            element.PointerEntered += (_, args) => element.CanDrag = args.Pointer.PointerDeviceType == Microsoft.UI.Input.PointerDeviceType.Touch;
        }
        element.AddHandler(UIElement.PointerPressedEvent, new Microsoft.UI.Xaml.Input.PointerEventHandler((_, args) =>
        {
            var point = args.GetCurrentPoint(element);
            pressed = args.Pointer.PointerDeviceType != Microsoft.UI.Input.PointerDeviceType.Touch && point.Properties.IsLeftButtonPressed ? point.Position : null;
        }), includesHandled);
        element.AddHandler(UIElement.PointerReleasedEvent, new Microsoft.UI.Xaml.Input.PointerEventHandler((_, _) => pressed = null), handledEventsToo: true);
        element.AddHandler(UIElement.PointerMovedEvent, new Microsoft.UI.Xaml.Input.PointerEventHandler(async (_, args) =>
        {
            if (pressed is not { } start) return;
            var point = args.GetCurrentPoint(element);
            if (!point.Properties.IsLeftButtonPressed)
            {
                pressed = null;
                return;
            }
            if (Math.Abs(point.Position.X - start.X) < Threshold && Math.Abs(point.Position.Y - start.Y) < Threshold) return;
            pressed = null;
            IAsyncOperation<DataPackageOperation>? operation = null;
            try
            {
                // 按钮不再等着松开，这次就不会又当成点击。
                element.ReleasePointerCaptures();
                operation = element.StartDragAsync(point);
                _running = operation;
                await operation;
            }
            catch (OperationCanceledException)
            {
                cancelled();
            }
            catch (Exception error)
            {
                Log.Error("没能开始拖动", error);
                cancelled();
            }
            finally
            {
                if (ReferenceEquals(_running, operation)) _running = null;
            }
        }), includesHandled);
    }
}
