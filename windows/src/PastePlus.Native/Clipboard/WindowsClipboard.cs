using System.Runtime.InteropServices;
using System.Text;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Platform;
using PastePlus.Core.Records;
using PastePlus.Core.Services;
using PastePlus.Core.Settings;
using PastePlus.Native.Windowing;
using PastePlus.Sync;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.Graphics.Gdi;
using Windows.Win32.System.Memory;
using Windows.Win32.System.Ole;

namespace PastePlus.Native.Clipboard;

/// <summary>
/// 基于 Win32 剪贴板 API 的 <see cref="IClipboard"/> 实现。
/// 监听用 AddClipboardFormatListener（事件驱动，不轮询）。
/// </summary>
/// <remarks>写入方法必须在 UI 线程调用：剪贴板所有者是 UI 线程上的隐藏窗口。</remarks>
public sealed class WindowsClipboard : IClipboard, ISyncClipboard, IDisposable
{
    private const long MaximumDropBytes = 16 << 20;
    private readonly MessageWindow _window;
    private readonly uint _png = PInvoke.RegisterClipboardFormat("PNG");
    private readonly uint _richText = PInvoke.RegisterClipboardFormat("Rich Text Format");
    private readonly uint _html = PInvoke.RegisterClipboardFormat("HTML Format");
    private readonly uint _url = PInvoke.RegisterClipboardFormat("UniformResourceLocatorW");
    private readonly uint _csv = PInvoke.RegisterClipboardFormat("Csv");
    // 以下三种格式是密码管理器等应用用来声明“不要记录这次复制”的标记。
    private readonly uint _excludeFromMonitor = PInvoke.RegisterClipboardFormat("ExcludeClipboardContentFromMonitorProcessing");
    private readonly uint _canIncludeInHistory = PInvoke.RegisterClipboardFormat("CanIncludeInClipboardHistory");
    private readonly uint _viewerIgnore = PInvoke.RegisterClipboardFormat("Clipboard Viewer Ignore");
    // 应用声明“不要送到其他设备”。
    private readonly uint _canUpload = PInvoke.RegisterClipboardFormat("CanUploadToCloudClipboard");
    private static readonly HashSet<string> RichTextFormatNames = new(StringComparer.OrdinalIgnoreCase)
    {
        "Rich Text Format",
        "Rich Text Format Without Objects",
        "HTML Format",
        "text/html",
    };
    // 处理到哪个剪贴板序号了：读过的、自己写的都算。序号没变，说明没有新的复制。
    // 只在剪贴板打开着的时候更新，同一时间只有一个线程能打开它，所以读取和写入不会互相覆盖。
    private uint _seenSequence = PInvoke.GetClipboardSequenceNumber();
    private long _ownWriteAt = long.MinValue / 2;

    public WindowsClipboard(MessageWindow window)
    {
        _window = window;
        _window.Message += OnMessage;
        if (!PInvoke.AddClipboardFormatListener(_window.Hwnd))
        {
            throw new InvalidOperationException($"注册剪贴板监听失败：{Marshal.GetLastPInvokeError()}");
        }
    }

    public event EventHandler? Changed;

    public event EventHandler<ClipboardPayload>? Written;

    public uint Sequence => PInvoke.GetClipboardSequenceNumber();

    public uint SeenSequence => Volatile.Read(ref _seenSequence);

    public bool ReadsFormats { get; set; }

    /// <summary>写进剪贴板到目标程序读走，通常几十到几百毫秒。</summary>
    public bool IsAboutToPaste => Environment.TickCount64 - _ownWriteAt < 1000;

    public void SkipUnseen() => MarkSeen();

    private uint MarkSeen()
    {
        var sequence = Sequence;
        Volatile.Write(ref _seenSequence, sequence);
        return sequence;
    }

    /// <summary>写完后关闭剪贴板，并记成处理过的，不会当成新的复制再读一遍。</summary>
    private void CloseWritten()
    {
        var written = MarkSeen();
        PInvoke.CloseClipboard();
        // 关闭时系统会补上别的格式（ANSI 文字、其他位图），序号又变大。剪贴板还归我们，就没有别的程序写过。
        var closed = Sequence;
        if (IsOwn) Interlocked.CompareExchange(ref _seenSequence, closed, written);
    }

    /// <summary>剪贴板里是 PastePlus 写的内容。</summary>
    private bool IsOwn => PInvoke.GetClipboardOwner() == _window.Hwnd;

    private bool OnMessage(uint message, nuint wParam, nint lParam)
    {
        if (message != PInvoke.WM_CLIPBOARDUPDATE) return false;
        Changed?.Invoke(this, EventArgs.Empty);
        return true;
    }

    public async Task<ClipboardPayload?> ReadAsync(ClipboardHistoryLimits limits)
    {
        var (snapshot, sequence) = await ReadSnapshotAsync(limits);
        return await ToPayloadAsync(snapshot, limits) is { } payload
            ? payload with { Sequence = sequence, IsLocalOnly = snapshot!.IsLocalOnly }
            : null;
    }

    private static async Task<ClipboardPayload?> ToPayloadAsync(Snapshot? snapshot, ClipboardHistoryLimits limits)
    {
        switch (snapshot)
        {
            case { Text: { } text }:
                return new ClipboardPayload.Text(text, snapshot.HasRichText) { Formats = snapshot.Formats };
            case { Png: { } png }:
                return new ClipboardPayload.Image(png, TryEncodeRawSnapshot(snapshot.RawEntries, limits.MaximumImageBytes - png.Length));
            case { Dib: { } dib }:
            {
                var converted = await ImageCodec.DibToPngAsync(dib, limits.MaximumImagePixels);
                if (converted is null) return null;
                var raw = converted.Length <= limits.MaximumImageBytes
                    ? TryEncodeRawSnapshot(snapshot.RawEntries, limits.MaximumImageBytes - converted.Length)
                    : null;
                return new ClipboardPayload.Image(converted, raw);
            }
            case { EmfPreview: { } emf }:
            {
                var converted = await ImageCodec.EncodePixelsAsync(emf.BgraPixels, emf.Width, emf.Height, premultipliedAlpha: false, ImageExportFormat.Png);
                if (converted.Length == 0 || converted.Length > limits.MaximumImageBytes) return null;
                var raw = TryEncodeRawSnapshot(snapshot.RawEntries, limits.MaximumImageBytes - converted.Length);
                return new ClipboardPayload.Image(converted, raw);
            }
            case { Files: { } paths }:
                return new ClipboardPayload.Files(paths);
            case { ImageFile: { } file }:
                return await ImageCodec.FileToPngAsync(file, limits.MaximumImageBytes, limits.MaximumImagePixels) is { } filePng
                    ? new ClipboardPayload.Image(filePng) { SourceFile = file }
                    : null;
            default:
                return null;
        }
    }

    public async Task<PlainTextClipboardSnapshot?> ReadCurrentPlainTextAsync()
    {
        if (!await TryOpenAsync(HWND.Null)) return null;
        try
        {
            if (IsSensitive()) return null;
            if (ReadBytes(15, 1024 * 1024) is { Length: >= 20 } drop && ParseDropFiles(drop) is { Length: > 0 })
                return null;
            if (!PInvoke.IsClipboardFormatAvailable((uint)CLIPBOARD_FORMAT.CF_UNICODETEXT))
                return null;
            if (ReadBytes((uint)CLIPBOARD_FORMAT.CF_UNICODETEXT, 16 * 1024 * 1024) is not { } textBytes)
                return null;
            var plainText = DecodeUnicode(textBytes);
            if (string.IsNullOrWhiteSpace(plainText)) return null;

            var formats = EnumerateFormats();
            var hasRichText = HasRichTextFormat(formats);
            var hasBitmapImage = PInvoke.IsClipboardFormatAvailable(_png)
                || PInvoke.IsClipboardFormatAvailable((uint)CLIPBOARD_FORMAT.CF_DIBV5)
                || PInvoke.IsClipboardFormatAvailable((uint)CLIPBOARD_FORMAT.CF_DIB);
            var isRichText = PInvoke.IsClipboardFormatAvailable(_richText) || PInvoke.IsClipboardFormatAvailable(_csv);
            var needsRawSnapshot = ClipboardRawFormatPolicy.NeedsRawSnapshot(formats, hasNonEmptyPlainText: true);
            if (hasBitmapImage && !(isRichText && !needsRawSnapshot))
                return null;

            return new PlainTextClipboardSnapshot(plainText, hasRichText);
        }
        finally
        {
            PInvoke.CloseClipboard();
        }
    }

    private static bool HasRichTextFormat(IReadOnlyList<ClipboardFormatDescriptor> formats)
    {
        foreach (var format in formats)
        {
            if (!string.IsNullOrEmpty(format.Name) && RichTextFormatNames.Contains(format.Name))
                return true;
        }
        return false;
    }

    private sealed record EmfPreviewPixels(byte[] BgraPixels, int Width, int Height);

    private sealed record Snapshot(
        string? Text = null,
        bool HasRichText = false,
        ClipboardTextFormats? Formats = null,
        byte[]? Png = null,
        byte[]? Dib = null,
        EmfPreviewPixels? EmfPreview = null,
        string[]? Files = null,
        string? ImageFile = null,
        IReadOnlyList<ClipboardRawFormatEntry>? RawEntries = null)
    {
        public bool IsLocalOnly { get; init; }
    }

    private static readonly string[] CacheFolders =
    [
        Path.GetTempPath(),
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
    ];

    private async Task<(Snapshot? Snapshot, uint Sequence)> ReadSnapshotAsync(ClipboardHistoryLimits limits)
    {
        if (Sequence == SeenSequence || !await TryOpenAsync(HWND.Null)) return default;
        Snapshot? snapshot = null;
        uint sequence;
        try
        {
            if (Sequence != SeenSequence && !IsOwn && ReadOpenClipboard(limits) is { } read) snapshot = read with { IsLocalOnly = IsTurnedOff(_canUpload) };
        }
        finally
        {
            // 有的应用等别人来读时才生成内容，序号会因此变大，所以读完、关闭之前再记。
            sequence = MarkSeen();
            PInvoke.CloseClipboard();
        }
        return (snapshot, sequence);
    }

    private Snapshot? ReadOpenClipboard(ClipboardHistoryLimits limits)
    {
        var maximumImageBytes = limits.MaximumImageBytes;
        var captureSeq = PInvoke.GetClipboardSequenceNumber();
        if (IsSensitive()) return null;

        string[]? files = null;
        if (ReadBytes(15, MaximumDropBytes) is { Length: >= 20 } drop)
        {
            files = ParseDropFiles(drop);
        }

        var hasText = PInvoke.IsClipboardFormatAvailable((uint)CLIPBOARD_FORMAT.CF_UNICODETEXT);
        string? plainText = null;
        var textTooLarge = false;
        var hasNonEmptyPlainText = false;
        if (hasText)
        {
            // UTF-16 每个码元至少对应 1 个 UTF-8 字节，超过单条上限两倍的文本入库时必然被拒绝；
            // 先看内存块大小再拷贝，避免复制超大文本时整块读进内存。留一点余量给首尾空白和结尾的 \0。
            var textLimit = (long)limits.MaximumTextItemBytes * 2 + 64 * 1024;
            if (DataSize((uint)CLIPBOARD_FORMAT.CF_UNICODETEXT) > textLimit)
            {
                textTooLarge = true;
                hasNonEmptyPlainText = true;
            }
            else if (ReadBytes((uint)CLIPBOARD_FORMAT.CF_UNICODETEXT, textLimit) is { } textBytes)
            {
                plainText = DecodeUnicode(textBytes);
                hasNonEmptyPlainText = !string.IsNullOrWhiteSpace(plainText);
            }
        }

        var formats = EnumerateFormats();
        var hasBitmapImage = PInvoke.IsClipboardFormatAvailable(_png)
            || PInvoke.IsClipboardFormatAvailable((uint)CLIPBOARD_FORMAT.CF_DIBV5)
            || PInvoke.IsClipboardFormatAvailable((uint)CLIPBOARD_FORMAT.CF_DIB);
        var hasEnhMetaFile = PInvoke.IsClipboardFormatAvailable((uint)CLIPBOARD_FORMAT.CF_ENHMETAFILE);
        var isRichText = PInvoke.IsClipboardFormatAvailable(_richText) || PInvoke.IsClipboardFormatAvailable(_csv);
        var needsRawSnapshot = ClipboardRawFormatPolicy.NeedsRawSnapshot(formats, hasNonEmptyPlainText);
        var hasArtworkPreview = hasBitmapImage || (hasEnhMetaFile && needsRawSnapshot);
        var effectiveIsRichText = isRichText && !needsRawSnapshot;

        var hasRichText = HasRichTextFormat(formats);
        var choice = ClipboardContentPolicy.Choose(files, hasText, hasArtworkPreview, effectiveIsRichText, CacheFolders);
        if (choice == ClipboardContentChoice.Files) return new Snapshot(Files: files);
        if (choice == ClipboardContentChoice.ImageFile) return new Snapshot(ImageFile: files![0]);
        if (choice == ClipboardContentChoice.Text)
        {
            if (textTooLarge) throw new ClipboardRejectedException("文本超过单条上限");
            return plainText is null ? null : new Snapshot(Text: plainText, HasRichText: hasRichText, Formats: ReadFormats(plainText));
        }
        if (choice != ClipboardContentChoice.Image) return null;

        if (PInvoke.IsClipboardFormatAvailable(_png))
        {
            if (DataSize(_png) > maximumImageBytes) throw new ClipboardRejectedException("图片超过大小上限");
            if (ReadBytes(_png, maximumImageBytes) is { } png)
            {
                var rawEntries = needsRawSnapshot
                    ? TryCaptureRawEntries(formats, previewPng: png, previewFormatId: _png, captureSeq, maximumImageBytes, maximumImageBytes - png.Length)
                    : null;
                return new Snapshot(Png: png, RawEntries: rawEntries);
            }
        }

        // DIB 没有压缩，转成 PNG 后通常会小很多，所以允许原始数据比图片上限大一些。
        var dibLimit = maximumImageBytes * 8;
        var dib = ReadBytes((uint)CLIPBOARD_FORMAT.CF_DIBV5, dibLimit) ?? ReadBytes((uint)CLIPBOARD_FORMAT.CF_DIB, dibLimit);
        if (dib is not null)
        {
            var rawEntries = needsRawSnapshot
                ? TryCaptureRawEntries(formats, previewPng: null, previewFormatId: 0, captureSeq, maximumImageBytes, maximumImageBytes)
                : null;
            return new Snapshot(Dib: dib, RawEntries: rawEntries);
        }

        if (hasEnhMetaFile && needsRawSnapshot)
        {
            var emfPreview = TryRenderEnhMetaFile(limits.MaximumImagePixels);
            if (emfPreview is null) return null;
            var rawEntries = TryCaptureRawEntries(formats, previewPng: null, previewFormatId: 0, captureSeq, maximumImageBytes, maximumImageBytes);
            return new Snapshot(EmfPreview: emfPreview, RawEntries: rawEntries);
        }

        return null;
    }

    /// <summary>文字附带的网页格式、RTF 和链接，只有跨设备同步要用。</summary>
    private ClipboardTextFormats? ReadFormats(string plainText)
    {
        if (!ReadsFormats || plainText.Length > ClipboardSyncContent.MaximumFormattedTextLength) return null;
        var html = ReadBytes(_html, ClipboardSyncContent.MaximumFormatBytes) is { } page ? ClipboardHtml.Extract(page) : null;
        var rtf = ReadBytes(_richText, ClipboardSyncContent.MaximumFormatBytes)?.AsSpan().TrimEnd((byte)0).ToArray();
        var url = ReadBytes(_url, 64 << 10) is { } link ? DecodeUnicode(link) : null;
        return new ClipboardTextFormats(html, rtf is { Length: > 0 } ? rtf : null, string.IsNullOrEmpty(url) ? null : url);
    }

    // 多读一个，跨设备同步才知道超出了上限。历史最多记 200 个，由 ClipboardRecordFactory 截取。
    private const int MaximumDropPaths = SyncProtocol.MaximumFileItems + 1;

    private static unsafe string[]? ParseDropFiles(byte[] drop)
    {
        var offset = BitConverter.ToInt32(drop, 0);
        if (offset < 20 || offset >= drop.Length) return null;
        var wide = BitConverter.ToInt32(drop, 16) != 0;
        var list = new List<string>();
        if (wide)
        {
            var span = MemoryMarshal.Cast<byte, char>(drop.AsSpan(offset, (drop.Length - offset) & ~1));
            var pos = 0;
            while (pos < span.Length && list.Count < MaximumDropPaths)
            {
                var nul = span[pos..].IndexOf('\0');
                if (nul == 0) break;
                var segment = nul < 0 ? span[pos..] : span.Slice(pos, nul);
                if (segment.Length > 0) list.Add(new string(segment));
                if (nul < 0) break;
                pos += nul + 1;
            }
        }
        else
        {
            var bytes = drop.AsSpan(offset);
            var pos = 0;
            fixed (byte* basePtr = bytes)
            {
                while (pos < bytes.Length && list.Count < MaximumDropPaths)
                {
                    var nul = bytes[pos..].IndexOf((byte)0);
                    if (nul == 0) break;
                    var len = nul < 0 ? bytes.Length - pos : nul;
                    if (len > 0)
                    {
                        var path = Marshal.PtrToStringAnsi((nint)(basePtr + pos), len);
                        if (!string.IsNullOrEmpty(path)) list.Add(path);
                    }
                    if (nul < 0) break;
                    pos += nul + 1;
                }
            }
        }
        return list.Count > 0 ? list.ToArray() : null;
    }

    private bool IsSensitive()
    {
        if (PInvoke.IsClipboardFormatAvailable(_excludeFromMonitor) || PInvoke.IsClipboardFormatAvailable(_viewerIgnore)) return true;
        return IsTurnedOff(_canIncludeInHistory);
    }

    /// <summary>这两个标记的值为 DWORD 0 时表示不允许，没有标记就是允许。</summary>
    private static bool IsTurnedOff(uint flag) => ReadBytes(flag, limit: 64) is { Length: >= 4 } value && BitConverter.ToUInt32(value) == 0;

    public void WriteText(string text)
    {
        var bytes = Encoding.Unicode.GetBytes(text + '\0');
        Write([((uint)CLIPBOARD_FORMAT.CF_UNICODETEXT, bytes)]);
        Written?.Invoke(this, new ClipboardPayload.Text(text));
    }

    public async Task WriteImageAsync(byte[] png)
    {
        var dib = await ImageCodec.PngToDibAsync(png);
        Write([(_png, png), ((uint)CLIPBOARD_FORMAT.CF_DIB, dib)]);
        Written?.Invoke(this, new ClipboardPayload.Image(png));
    }

    public Task WriteImageSnapshotAsync(byte[] snapshot, byte[] previewPng)
    {
        try
        {
            ArgumentNullException.ThrowIfNull(snapshot);
            ArgumentNullException.ThrowIfNull(previewPng);
            if (!WriteEntries(SnapshotEntries(snapshot, previewPng), () => TryOpen(_window.Hwnd)))
                throw new IOException(L("剪贴板被其他程序占用，请稍后重试。", "Clipboard is in use by another app. Please try again."));
            _ownWriteAt = Environment.TickCount64;
            Written?.Invoke(this, new ClipboardPayload.Image(previewPng, snapshot));
            return Task.CompletedTask;
        }
        catch (Exception ex)
        {
            return Task.FromException(ex);
        }
    }

    /// <summary>快照里能恢复的格式。和预览图相同的部分没有重复存，这里换回真正的数据。</summary>
    private static List<ClipboardRawFormatEntry> SnapshotEntries(byte[] snapshot, byte[] previewPng)
    {
        var entries = new List<ClipboardRawFormatEntry>();
        foreach (var entry in ClipboardRawSnapshot.Decode(snapshot).Entries)
        {
            if (ClipboardRawFormatPolicy.IsEphemeral(entry.StandardFormatId, entry.CustomFormatName)) continue;
            if ((entry.Flags & ClipboardRawFormatFlags.UsesPreviewPng) == 0)
            {
                entries.Add(entry);
                continue;
            }
            if (previewPng.Length == 0) throw new InvalidDataException("Preview PNG is required to restore snapshot.");
            entries.Add(entry with { Flags = entry.Flags & ~ClipboardRawFormatFlags.UsesPreviewPng, Data = previewPng });
        }
        return entries.Count > 0 ? entries : throw new InvalidDataException("Snapshot contains no persistent formats.");
    }

    /// <summary>写入一组格式。先注册格式、分配全部内存，都成功后才清空剪贴板，避免损坏的数据清掉现有内容。</summary>
    /// <param name="open">打开剪贴板；返回 false 时什么也不写。</param>
    private unsafe bool WriteEntries(IReadOnlyList<ClipboardRawFormatEntry> entries, Func<bool> open)
    {
        var prepared = new List<(uint Format, HANDLE Handle, bool IsEmf)>(entries.Count);
        var transferredCount = 0;
        try
        {
            foreach (var entry in entries)
            {
                uint formatId;
                if (!string.IsNullOrEmpty(entry.CustomFormatName))
                {
                    formatId = PInvoke.RegisterClipboardFormat(entry.CustomFormatName);
                    if (formatId == 0)
                        throw new IOException($"无法注册剪贴板格式 {entry.CustomFormatName}：{Marshal.GetLastPInvokeError()}");
                }
                else
                {
                    formatId = entry.StandardFormatId;
                    if (formatId == 0)
                        throw new InvalidDataException("Invalid standard clipboard format ID.");
                }

                var data = entry.Data;
                var isEmf = (entry.Flags & ClipboardRawFormatFlags.IsEnhMetaFile) != 0
                    || (string.IsNullOrEmpty(entry.CustomFormatName) && formatId == (uint)CLIPBOARD_FORMAT.CF_ENHMETAFILE);

                if (isEmf)
                {
                    if (data.Length == 0)
                        throw new InvalidDataException("Empty EMF data in snapshot.");
                    HENHMETAFILE hemf;
                    fixed (byte* ptr = data)
                    {
                        hemf = PInvoke.SetEnhMetaFileBits((uint)data.Length, ptr);
                    }
                    if (hemf.IsNull)
                        throw new InvalidDataException("Invalid EMF data in clipboard snapshot.");
                    prepared.Add((formatId, (HANDLE)hemf.Value, true));
                }
                else
                {
                    var memory = PInvoke.GlobalAlloc(GLOBAL_ALLOC_FLAGS.GMEM_MOVEABLE, (nuint)data.Length);
                    if (memory.IsNull) throw new OutOfMemoryException();
                    if (data.Length > 0)
                    {
                        var target = PInvoke.GlobalLock(memory);
                        if (target is null)
                        {
                            PInvoke.GlobalFree(memory);
                            throw new OutOfMemoryException();
                        }
                        Marshal.Copy(data, 0, (nint)target, data.Length);
                        PInvoke.GlobalUnlock(memory);
                    }
                    prepared.Add((formatId, (HANDLE)memory.Value, false));
                }
            }

            if (!open()) return false;
            try
            {
                PInvoke.EmptyClipboard();
                for (var i = 0; i < prepared.Count; i++)
                {
                    var (format, handle, _) = prepared[i];
                    if (PInvoke.SetClipboardData(format, handle).IsNull)
                        throw new IOException(L("无法写入剪贴板，请稍后重试。", "Unable to write to the clipboard. Please try again."));
                    transferredCount = i + 1;
                }
            }
            finally
            {
                CloseWritten();
            }
            return true;
        }
        finally
        {
            // 写入成功的句柄归系统所有；尚未交接的句柄（包括异常路径）必须自己释放。
            for (var i = transferredCount; i < prepared.Count; i++)
            {
                var (_, handle, isEmf) = prepared[i];
                if (isEmf)
                {
                    PInvoke.DeleteEnhMetaFile(new HENHMETAFILE(handle.Value));
                }
                else
                {
                    PInvoke.GlobalFree((HGLOBAL)handle.Value);
                }
            }
        }
    }

    // ───────────── 跨设备同步 ─────────────

    public async Task<IReadOnlyList<ClipboardRawFormatEntry>> PrepareAsync(ClipboardPayload payload) =>
    [
        .. ClipboardSyncContent.Entries(payload) ?? await Task.Run(() => ImageEntriesAsync((ClipboardPayload.Image)payload)),
        // 已经由 PastePlus 送到每台设备，不用系统的云剪贴板再送一遍。
        Flag("CanUploadToCloudClipboard"),
    ];

    private static async Task<IReadOnlyList<ClipboardRawFormatEntry>> ImageEntriesAsync(ClipboardPayload.Image image)
    {
        if (image.RawSnapshot is { Length: > 0 } snapshot)
        {
            try { return SnapshotEntries(snapshot, image.Png); }
            catch (Exception error) when (error is InvalidDataException or ClipboardRejectedException)
            {
                Log.Warn($"收到的剪贴板原始快照无法恢复，已回退为普通图片：{error.Message}");
            }
        }
        List<ClipboardRawFormatEntry> entries = [new(0, "PNG", ClipboardRawFormatFlags.None, image.Png)];
        try
        {
            entries.Add(new((uint)CLIPBOARD_FORMAT.CF_DIB, null, ClipboardRawFormatFlags.None, await ImageCodec.PngToDibAsync(image.Png)));
        }
        catch (Exception error) // 系统解码器对无法识别的内容抛出普通 Exception
        {
            Log.Warn($"收到的图片无法转成位图，只写入 PNG：{error.Message}");
        }
        return entries;
    }

    public bool TryWrite(IReadOnlyList<ClipboardRawFormatEntry> entries) => WriteEntries(entries, OpenUnchanged);

    /// <summary>打开之后没有别的程序能再改剪贴板，这时再看一眼：有没处理过的复制就不写。</summary>
    private bool OpenUnchanged()
    {
        if (!PInvoke.OpenClipboard(_window.Hwnd)) return false;
        if (Sequence == SeenSequence) return true;
        PInvoke.CloseClipboard();
        return false;
    }

    public bool TryWriteSecret(string text) => WriteEntries(
        [
            new((uint)CLIPBOARD_FORMAT.CF_UNICODETEXT, null, ClipboardRawFormatFlags.None, Encoding.Unicode.GetBytes(text + '\0')),
            Flag("ExcludeClipboardContentFromMonitorProcessing"), Flag("CanIncludeInClipboardHistory"), Flag("CanUploadToCloudClipboard"),
        ],
        () => TryOpen(_window.Hwnd));

    private static ClipboardRawFormatEntry Flag(string name) => new(0, name, ClipboardRawFormatFlags.None, BitConverter.GetBytes(0));

    public void WriteFiles(string[] paths)
    {
        if (paths.Length == 0 || paths.Any(path => !Path.IsPathFullyQualified(path) || path.Contains('\0'))) throw new ArgumentException("文件路径无效");
        var names = Encoding.Unicode.GetBytes(string.Join('\0', paths) + "\0\0");
        var drop = new byte[20 + names.Length]; BitConverter.GetBytes(20).CopyTo(drop, 0); BitConverter.GetBytes(1).CopyTo(drop, 16); names.CopyTo(drop, 20);
        Write([(15, drop)]);
        Written?.Invoke(this, new ClipboardPayload.Files(paths));
    }

    private unsafe void Write(IReadOnlyList<(uint Format, byte[] Data)> items)
    {
        if (!TryOpen(_window.Hwnd)) throw new IOException(L("剪贴板被其他程序占用，请稍后重试。", "Clipboard is in use by another app. Please try again."));
        try
        {
            PInvoke.EmptyClipboard();
            foreach (var (format, data) in items)
            {
                var memory = PInvoke.GlobalAlloc(GLOBAL_ALLOC_FLAGS.GMEM_MOVEABLE, (nuint)data.Length);
                if (memory.IsNull) throw new OutOfMemoryException();
                var target = PInvoke.GlobalLock(memory);
                if (target is null)
                {
                    PInvoke.GlobalFree(memory);
                    throw new OutOfMemoryException();
                }
                Marshal.Copy(data, 0, (nint)target, data.Length);
                PInvoke.GlobalUnlock(memory);
                // 写入成功后内存归系统所有；失败时要自己释放。
                if (PInvoke.SetClipboardData(format, (HANDLE)memory.Value).IsNull)
                {
                    PInvoke.GlobalFree(memory);
                    throw new IOException(L("无法写入剪贴板，请稍后重试。", "Unable to write to the clipboard. Please try again."));
                }
            }
        }
        finally
        {
            CloseWritten();
            _ownWriteAt = Environment.TickCount64;
        }
    }

    /// <summary>剪贴板同一时间只能被一个程序打开，读取时异步等待重试，避免阻塞界面线程。</summary>
    private static async Task<bool> TryOpenAsync(HWND owner)
    {
        for (var attempt = 0; attempt < 10; attempt++)
        {
            if (PInvoke.OpenClipboard(owner)) return true;
            if (attempt < 9) await Task.Delay(20);
        }
        return false;
    }

    /// <summary>剪贴板同一时间只能被一个程序打开，被占用时短暂重试。</summary>
    private static bool TryOpen(HWND owner)
    {
        for (var attempt = 0; attempt < 10; attempt++)
        {
            if (PInvoke.OpenClipboard(owner)) return true;
            Thread.Sleep(20);
        }
        return false;
    }

    /// <summary>某种格式的内存块大小；不存在时返回 0。</summary>
    private static unsafe long DataSize(uint format)
    {
        var handle = PInvoke.GetClipboardData(format);
        return handle.IsNull ? 0 : (long)PInvoke.GlobalSize((HGLOBAL)handle.Value);
    }

    /// <summary>读取某种格式的原始字节；不存在或超过 <paramref name="limit"/> 时返回 null。</summary>
    private static unsafe byte[]? ReadBytes(uint format, long limit = long.MaxValue)
    {
        var handle = PInvoke.GetClipboardData(format);
        if (handle.IsNull) return null;
        var memory = (HGLOBAL)handle.Value;
        var size = (long)PInvoke.GlobalSize(memory);
        if (size <= 0 || size > limit || size > int.MaxValue) return null;

        var source = PInvoke.GlobalLock(memory);
        if (source is null) return null;
        try
        {
            var bytes = new byte[size];
            Marshal.Copy((nint)source, bytes, 0, bytes.Length);
            return bytes;
        }
        finally
        {
            PInvoke.GlobalUnlock(memory);
        }
    }

    /// <summary>枚举当前剪贴板格式（最多 64 个）。</summary>
    private static List<ClipboardFormatDescriptor> EnumerateFormats()
    {
        var formats = new List<ClipboardFormatDescriptor>();
        uint format = 0;
        while (formats.Count < ClipboardRawSnapshot.MaxFormatCount)
        {
            format = PInvoke.EnumClipboardFormats(format);
            if (format == 0) break;
            var name = format >= 0xC000 ? GetFormatName(format) : null;
            formats.Add(new ClipboardFormatDescriptor(format, name));
        }
        return formats;
    }

    private static unsafe string? GetFormatName(uint format)
    {
        Span<char> buffer = stackalloc char[256];
        fixed (char* ptr = buffer)
        {
            var len = PInvoke.GetClipboardFormatName(format, ptr, buffer.Length);
            return len > 0 ? new string(buffer[..len]) : null;
        }
    }

    private static IReadOnlyList<ClipboardRawFormatEntry>? TryCaptureRawEntries(
        IReadOnlyList<ClipboardFormatDescriptor> formats,
        byte[]? previewPng,
        uint previewFormatId,
        uint expectedSequence,
        long maximumImageBytes,
        long remainingBudget)
    {
        if (remainingBudget < 0) return null;

        var entries = new List<ClipboardRawFormatEntry>(formats.Count);
        long runningBytes = 0;
        var hasNativeEditable = false;

        foreach (var desc in formats)
        {
            if (ClipboardRawFormatPolicy.IsEphemeral(desc.FormatId, desc.Name))
                continue;

            var isRegistered = desc.FormatId >= 0xC000;
            var standardId = isRegistered ? 0u : desc.FormatId;
            var customName = isRegistered ? desc.Name : null;

            if (desc.FormatId == (uint)CLIPBOARD_FORMAT.CF_ENHMETAFILE)
            {
                var emfBytes = ReadEnhMetaFileBytes(remainingBudget - runningBytes);
                if (emfBytes is null)
                {
                    Log.Warn("无法读取剪贴板 EMF 矢量数据或超出预算，已回退为普通图片。");
                    return null;
                }
                runningBytes += emfBytes.Length;
                entries.Add(new ClipboardRawFormatEntry(
                    ClipboardRawFormatPolicy.CfEnhMetaFile,
                    null,
                    ClipboardRawFormatFlags.IsEnhMetaFile,
                    emfBytes));
                hasNativeEditable = true;
                continue;
            }

            if (previewPng is not null && desc.FormatId == previewFormatId)
            {
                var limit = Math.Max(remainingBudget - runningBytes, previewPng.Length);
                var bytes = ReadBytes(desc.FormatId, Math.Min(limit, maximumImageBytes));
                if (bytes is not null && bytes.AsSpan().SequenceEqual(previewPng))
                {
                    entries.Add(new ClipboardRawFormatEntry(standardId, customName, ClipboardRawFormatFlags.UsesPreviewPng, []));
                    continue;
                }
                if (bytes is null)
                {
                    continue;
                }
                if (runningBytes + bytes.Length > remainingBudget)
                {
                    return null;
                }
                runningBytes += bytes.Length;
                entries.Add(new ClipboardRawFormatEntry(standardId, customName, ClipboardRawFormatFlags.None, bytes));
                continue;
            }

            var available = remainingBudget - runningBytes;
            var formatBytes = available > 0 ? ReadBytes(desc.FormatId, available) : null;
            if (formatBytes is null)
            {
                if (ClipboardRawFormatPolicy.IsCommodity(desc.FormatId, desc.Name) && DataSize(desc.FormatId) <= 0)
                {
                    continue;
                }
                Log.Warn($"剪贴板格式 {desc.Name ?? desc.FormatId.ToString()} 不可读或超出预算，已回退为普通图片。");
                return null;
            }

            runningBytes += formatBytes.Length;
            entries.Add(new ClipboardRawFormatEntry(standardId, customName, ClipboardRawFormatFlags.None, formatBytes));
            if (ClipboardRawFormatPolicy.IsNativeEditable(desc.FormatId, desc.Name))
            {
                hasNativeEditable = true;
            }
        }

        if (PInvoke.GetClipboardSequenceNumber() != expectedSequence)
        {
            Log.Warn("读取剪贴板原始格式期间剪贴板序号发生变化，已回退。");
            return null;
        }

        return entries.Count > 0 && hasNativeEditable ? entries : null;
    }

    private static byte[]? TryEncodeRawSnapshot(IReadOnlyList<ClipboardRawFormatEntry>? entries, long remainingBytes)
    {
        if (entries is not { Count: > 0 } || remainingBytes <= 0) return null;
        try
        {
            return ClipboardRawSnapshot.Encode(entries, remainingBytes);
        }
        catch (ClipboardRejectedException ex)
        {
            Log.Warn($"剪贴板原始格式快照超过单张图片上限，已回退为普通图片：{ex.Message}");
            return null;
        }
        catch (Exception ex) when (ex is ArgumentException or InvalidDataException)
        {
            Log.Warn($"剪贴板原始格式快照编码失败，已回退为普通图片：{ex.Message}");
            return null;
        }
    }

    private static unsafe byte[]? ReadEnhMetaFileBytes(long limit)
    {
        if (limit <= 0) return null;
        var handle = PInvoke.GetClipboardData((uint)CLIPBOARD_FORMAT.CF_ENHMETAFILE);
        if (handle.IsNull) return null;
        var hemf = new HENHMETAFILE(handle.Value);
        var size = PInvoke.GetEnhMetaFileBits(hemf, 0, null);
        if (size == 0 || size > limit || size > int.MaxValue) return null;
        var bytes = new byte[size];
        fixed (byte* ptr = bytes)
        {
            var copied = PInvoke.GetEnhMetaFileBits(hemf, size, ptr);
            if (copied != size) return null;
        }
        return bytes;
    }

    private static unsafe EmfPreviewPixels? TryRenderEnhMetaFile(long maximumPixels)
    {
        var handle = PInvoke.GetClipboardData((uint)CLIPBOARD_FORMAT.CF_ENHMETAFILE);
        if (handle.IsNull) return null;
        var hemf = new HENHMETAFILE(handle.Value);

        ENHMETAHEADER header = default;
        if (PInvoke.GetEnhMetaFileHeader(hemf, (uint)sizeof(ENHMETAHEADER), &header) == 0)
            return null;

        double widthDip;
        double heightDip;
        if (header.rclFrame.right > header.rclFrame.left && header.rclFrame.bottom > header.rclFrame.top)
        {
            widthDip = (header.rclFrame.right - header.rclFrame.left) * 96.0 / 2540.0;
            heightDip = (header.rclFrame.bottom - header.rclFrame.top) * 96.0 / 2540.0;
        }
        else if (header.rclBounds.right > header.rclBounds.left && header.rclBounds.bottom > header.rclBounds.top)
        {
            widthDip = header.rclBounds.right - header.rclBounds.left;
            heightDip = header.rclBounds.bottom - header.rclBounds.top;
        }
        else
        {
            return null;
        }

        if (widthDip <= 0 || heightDip <= 0 || !double.IsFinite(widthDip) || !double.IsFinite(heightDip))
            return null;

        var scale = Math.Min(2.0, 1600.0 / Math.Max(widthDip, heightDip));
        var pixelWidth = Math.Max(1, (int)Math.Round(widthDip * scale));
        var pixelHeight = Math.Max(1, (int)Math.Round(heightDip * scale));
        if ((long)pixelWidth * pixelHeight > maximumPixels)
            throw new ClipboardRejectedException("图片超过像素上限");

        var dc = PInvoke.CreateCompatibleDC(HDC.Null);
        if (dc.IsNull) return null;

        HBITMAP hbmp = default;
        HGDIOBJ previous = default;
        try
        {
            var info = new BITMAPINFO();
            info.bmiHeader.biSize = (uint)sizeof(BITMAPINFOHEADER);
            info.bmiHeader.biWidth = pixelWidth;
            info.bmiHeader.biHeight = -pixelHeight;
            info.bmiHeader.biPlanes = 1;
            info.bmiHeader.biBitCount = 32;
            info.bmiHeader.biCompression = 0;

            void* bits;
            hbmp = PInvoke.CreateDIBSection(dc, &info, DIB_USAGE.DIB_RGB_COLORS, &bits, HANDLE.Null, 0);
            if (hbmp.IsNull || bits is null) return null;

            previous = PInvoke.SelectObject(dc, (HGDIOBJ)hbmp.Value);
            var byteCount = checked(pixelWidth * pixelHeight * 4);
            new Span<byte>(bits, byteCount).Fill(0xFF);

            var rect = new RECT { left = 0, top = 0, right = pixelWidth, bottom = pixelHeight };
            if (!PInvoke.PlayEnhMetaFile(dc, hemf, &rect)) return null;
            PInvoke.GdiFlush();

            var pixels = new byte[byteCount];
            Marshal.Copy((nint)bits, pixels, 0, byteCount);
            for (var i = 3; i < pixels.Length; i += 4)
            {
                pixels[i] = 0xFF;
            }
            return new EmfPreviewPixels(pixels, pixelWidth, pixelHeight);
        }
        finally
        {
            if (!previous.IsNull) PInvoke.SelectObject(dc, previous);
            if (!hbmp.IsNull) PInvoke.DeleteObject(hbmp);
            PInvoke.DeleteDC(dc);
        }
    }

    /// <summary>CF_UNICODETEXT 是以 \0 结尾的 UTF-16 文本，内存块末尾可能还有多余字节。</summary>
    private static string DecodeUnicode(byte[] bytes)
    {
        var text = MemoryMarshal.Cast<byte, char>(bytes.AsSpan(0, bytes.Length & ~1));
        var end = text.IndexOf('\0');
        return new string(end < 0 ? text : text[..end]);
    }

    public void Dispose()
    {
        PInvoke.RemoveClipboardFormatListener(_window.Hwnd);
        _window.Message -= OnMessage;
    }
}
