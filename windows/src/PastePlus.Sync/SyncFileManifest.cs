using System.Text;

namespace PastePlus.Sync;

/// <summary>要发送的文件：清单，以及按清单顺序首尾相接的内容流。</summary>
internal sealed class SyncFileManifest
{
    /// <summary>系统自动生成的文件，带过去没有意义。</summary>
    private static readonly HashSet<string> Ignored = new(StringComparer.OrdinalIgnoreCase) { ".DS_Store", "desktop.ini", "Thumbs.db" };

    /// <summary>与 <see cref="Items"/> 一一对应的本机位置。</summary>
    private readonly List<string> _locations = [];
    private readonly int _limit;

    /// <summary>列出文件和文件夹里的全部内容。读不到的单个文件直接报错：宁可不同步，也不能悄悄少一个文件。</summary>
    public SyncFileManifest(IReadOnlyList<string> paths, int limit = SyncProtocol.MaximumFileItems)
    {
        _limit = limit;
        List<SyncFileItem> items = [];
        var names = new HashSet<string>(StringComparer.Ordinal);
        foreach (var raw in paths)
        {
            var path = Path.TrimEndingDirectorySeparator(raw);
            var original = SyncBytes.Nfc(Path.GetFileName(path));
            if (original.Length == 0) throw new SyncException(SyncError.SourceUnavailable);
            // 从不同文件夹里选中的同名文件，放到一起时要改名。
            var name = original;
            for (var number = 2; !names.Add(name.ToLowerInvariant()); number++)
            {
                var (stem, suffix) = SyncFileNameResolver.SplitExtension(original);
                name = $"{stem} ({number}){suffix}";
            }
            Collect(path, name, items);
        }
        Items = items;
        if (!SyncFileNameResolver.LinksStayInside(Links(items))) RemoveOutsideLinks();
        TotalSize = Items.Sum(item => item.StreamSize);
    }

    public IReadOnlyList<SyncFileItem> Items { get; private set; }
    public long TotalSize { get; }

    private static Dictionary<string, string> Links(IEnumerable<SyncFileItem> items) =>
        items.Where(item => item.Link is not null).ToDictionary(item => item.Path, item => item.Link!, StringComparer.Ordinal);

    /// <summary>指向文件夹外面的链接，在另一台电脑上没有意义，去掉它们。</summary>
    private void RemoveOutsideLinks()
    {
        var kept = Enumerable.Range(0, Items.Count)
            .Where(index => Items[index].Link is null || SyncFileNameResolver.LinksStayInside(Links([Items[index]]))).ToList();
        if (!SyncFileNameResolver.LinksStayInside(Links(kept.Select(index => Items[index])))) kept.RemoveAll(index => Items[index].Link is not null);
        var locations = kept.Select(index => _locations[index]).ToList();
        Items = [.. kept.Select(index => Items[index])];
        _locations.Clear();
        _locations.AddRange(locations);
    }

    private void Collect(string location, string path, List<SyncFileItem> items)
    {
        if (items.Count >= _limit) throw new SyncException(SyncError.TooLarge);
        try
        {
            var attributes = File.GetAttributes(location);
            var isDirectory = attributes.HasFlag(FileAttributes.Directory);
            FileSystemInfo info = isDirectory ? new DirectoryInfo(location) : new FileInfo(location);
            // 只看真正的链接。OneDrive 里还没下载的文件也是重解析点，但它有内容，照常发送。
            if (attributes.HasFlag(FileAttributes.ReparsePoint) && info.LinkTarget is { } target)
            {
                // 直接选中的链接按它指向的内容发送；文件夹里面的保留为链接。
                if (path.Contains('/')) Add(location, new SyncFileItem(path, Link: SyncBytes.Nfc(target.Replace('\\', '/'))), items);
                else if (info.ResolveLinkTarget(returnFinalTarget: true) is { Exists: true } final) Collect(final.FullName, path, items);
                else throw new SyncException(SyncError.SourceUnavailable);
                return;
            }
            var modified = Millis(info.LastWriteTimeUtc);
            if (!isDirectory)
            {
                using (File.OpenHandle(location, share: FileShare.ReadWrite | FileShare.Delete)) { }
                Add(location, new SyncFileItem(path, ((FileInfo)info).Length, modified, IsQuarantined: SyncZone.IsFromInternet(location)), items);
                return;
            }
            Add(location, new SyncFileItem(path, ModifiedMillis: modified, IsDirectory: true), items);
            foreach (var child in Directory.EnumerateFileSystemEntries(location).Order(StringComparer.Ordinal))
            {
                var name = Path.GetFileName(child);
                if (!Ignored.Contains(name)) Collect(child, $"{path}/{SyncBytes.Nfc(name)}", items);
            }
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            throw new SyncException(SyncError.SourceUnavailable);
        }
    }

    private void Add(string location, SyncFileItem item, List<SyncFileItem> items)
    {
        items.Add(item);
        _locations.Add(location);
    }

    private static long Millis(DateTime utc) => new DateTimeOffset(utc).ToUnixTimeMilliseconds();

    /// <summary>读取内容流里的一段。文件在发送途中被改动或删除时报错，不发送新旧混杂的内容。</summary>
    public byte[] Read(long start, int length)
    {
        var output = new byte[length];
        var (position, filled) = (0L, 0);
        for (var index = 0; index < Items.Count && filled < length; index++)
        {
            var size = Items[index].StreamSize;
            var lower = Math.Max(start, position);
            var upper = Math.Min(start + length, position + size);
            if (lower < upper)
            {
                ReadFile(_locations[index], Items[index], lower - position, output.AsSpan((int)(lower - start), (int)(upper - lower)));
                filled += (int)(upper - lower);
            }
            position += size;
        }
        return filled == length ? output : throw new SyncException(SyncError.SourceUnavailable);
    }

    private static void ReadFile(string location, SyncFileItem item, long offset, Span<byte> output)
    {
        try
        {
            using var handle = File.OpenHandle(location, share: FileShare.ReadWrite | FileShare.Delete);
            var isUnchanged = () => RandomAccess.GetLength(handle) == item.Size && Millis(File.GetLastWriteTimeUtc(handle)) == item.ModifiedMillis;
            if (!isUnchanged()) throw new SyncException(SyncError.SourceUnavailable);
            while (output.Length > 0)
            {
                var got = RandomAccess.Read(handle, output, offset);
                if (got == 0) throw new SyncException(SyncError.SourceUnavailable);
                output = output[got..];
                offset += got;
            }
            if (!isUnchanged()) throw new SyncException(SyncError.SourceUnavailable);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            throw new SyncException(SyncError.SourceUnavailable);
        }
    }
}

/// <summary>
/// 把收到的内容流还原成文件。先写进临时文件夹，全部完成后才移动到最终位置，不会留下残缺的文件。
/// 只在引擎的文件队列上使用。
/// </summary>
internal sealed class SyncFileReceiver
{
    private readonly string _workspace;
    private readonly string _destination;
    private readonly List<(SyncFileItem Item, string Location)> _targets = [];
    private readonly List<string> _topLevel = [];
    private FileStream? _open;
    private int _current;
    private long _written;

    /// <param name="workspace">临时文件夹，与 <paramref name="destination"/> 在同一个磁盘上。</param>
    /// <param name="destination">完成后的文件夹，此时还不存在。</param>
    public SyncFileReceiver(IReadOnlyList<SyncFileItem> items, string workspace, string destination)
    {
        _workspace = workspace;
        _destination = destination;
        if (items.Count is 0 or > SyncProtocol.MaximumFileItems || items.Any(item => item.Size < 0)
            || items.Select(item => item.Path).Distinct(StringComparer.Ordinal).Count() != items.Count)
        {
            throw new SyncException(SyncError.Malformed);
        }
        var resolver = new SyncFileNameResolver(SyncPlatform.Windows);
        foreach (var item in items)
        {
            // 在 Windows 上创建符号链接需要管理员权限或开发者模式，所以不还原它们；内容本来就在同一个文件夹里。
            if (item.Link is not null) continue;
            var path = resolver.Resolve(item.Path) ?? throw new SyncException(SyncError.Malformed);
            var local = path.Replace('/', Path.DirectorySeparatorChar);
            if (!path.Contains('/')) _topLevel.Add(Path.Combine(destination, local));
            _targets.Add((item, Path.Combine(workspace, local)));
        }
        if (_topLevel.Count == 0) throw new SyncException(SyncError.Malformed);
        if (Directory.Exists(workspace)) Directory.Delete(workspace, recursive: true);
        Directory.CreateDirectory(workspace);
    }

    /// <summary>按顺序写入下一段。</summary>
    public void Write(ReadOnlySpan<byte> data)
    {
        while (true)
        {
            OpenNextIfNeeded();
            if (_open is null)
            {
                if (data.Length > 0) throw new SyncException(SyncError.Malformed);
                return;
            }
            if (data.Length == 0) return;
            var part = data[..(int)Math.Min(data.Length, _targets[_current].Item.StreamSize - _written)];
            _open.Write(part);
            _written += part.Length;
            data = data[part.Length..];
        }
    }

    /// <summary>关闭写完的文件，创建文件夹和空文件，停在下一个需要内容的文件上。</summary>
    private void OpenNextIfNeeded()
    {
        while (_current < _targets.Count)
        {
            var (item, location) = _targets[_current];
            if (_open is not null)
            {
                if (_written < item.StreamSize) return;
                _open.Dispose();
                _open = null;
                // 先写标记再设时间：写标记也会改动文件的修改时间。
                if (item.IsQuarantined) SyncZone.MarkFromInternet(location);
                if (Modified(item) is { } time) File.SetLastWriteTimeUtc(location, time);
                _current++;
                continue;
            }
            if (item.IsDirectory)
            {
                Directory.CreateDirectory(location);
                _current++;
                continue;
            }
            Directory.CreateDirectory(Path.GetDirectoryName(location)!);
            // CreateNew：绝不覆盖已有文件。
            _open = new FileStream(location, FileMode.CreateNew, FileAccess.Write, FileShare.None, bufferSize: 0);
            _written = 0;
        }
    }

    private static DateTime? Modified(SyncFileItem item) =>
        item.ModifiedMillis is > 0 and < 253_402_300_800_000 ? DateTimeOffset.FromUnixTimeMilliseconds(item.ModifiedMillis).UtcDateTime : null;

    /// <summary>全部内容写完后调用，返回最外层的文件和文件夹。</summary>
    public IReadOnlyList<string> Finish()
    {
        Write([]);
        if (_open is not null) throw new SyncException(SyncError.Malformed);
        // 往文件夹里写东西会改变它的修改时间，所以从里到外最后再设。
        foreach (var (item, location) in Enumerable.Reverse(_targets))
        {
            if (item.IsDirectory && Modified(item) is { } time) Directory.SetLastWriteTimeUtc(location, time);
        }
        Directory.CreateDirectory(Path.GetDirectoryName(_destination)!);
        Move(_workspace, _destination);
        return _topLevel;
    }

    /// <summary>杀毒软件可能正在扫描刚写好的文件，这时移动会被拒绝，等一会儿再试。</summary>
    private static void Move(string source, string destination)
    {
        for (var attempt = 1; ; attempt++)
        {
            try
            {
                Directory.Move(source, destination);
                return;
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException && attempt < 10)
            {
                Thread.Sleep(50 * attempt);
            }
        }
    }

    public void Discard()
    {
        _open?.Dispose();
        _open = null;
        SyncFolders.TryDelete(_workspace);
    }
}

/// <summary>「来自互联网」的标记。Windows 把它写在文件的附加数据流里，打开时系统会照常询问。</summary>
internal static class SyncZone
{
    private const string Stream = ":Zone.Identifier";

    public static bool IsFromInternet(string location)
    {
        if (!OperatingSystem.IsWindows() || !File.Exists(location + Stream)) return false;
        try
        {
            return File.ReadLines(location + Stream).Any(line => line.Trim() is "ZoneId=3" or "ZoneId=4");
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            // 读不出来就当作有：多问一次，好过少问一次。
            return true;
        }
    }

    public static void MarkFromInternet(string location)
    {
        if (!OperatingSystem.IsWindows()) return;
        try
        {
            File.WriteAllText(location + Stream, "[ZoneTransfer]\r\nZoneId=3\r\n", Encoding.ASCII);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            // exFAT 等磁盘格式没有附加数据流。
        }
    }
}

internal static class SyncFolders
{
    public static void TryDelete(string folder)
    {
        try
        {
            if (Directory.Exists(folder)) Directory.Delete(folder, recursive: true);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            // 文件正被别的程序打开，下次清理时再删。
        }
    }

    public static long Size(string folder)
    {
        try
        {
            return new DirectoryInfo(folder).EnumerateFiles("*", SearchOption.AllDirectories).Sum(file => file.Length);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            return 0;
        }
    }

    /// <summary>把系统的错误归成界面能说明白的几种。</summary>
    public static SyncError Classify(Exception error) => error switch
    {
        SyncException known => known.Error,
        // ERROR_DISK_FULL、ERROR_HANDLE_DISK_FULL；最后一个是 macOS / Linux 的 ENOSPC，只在测试里会遇到。
        IOException { HResult: unchecked((int)0x80070070) or unchecked((int)0x80070027) or 28 } => SyncError.DiskFull,
        _ => SyncError.SourceUnavailable,
    };
}
