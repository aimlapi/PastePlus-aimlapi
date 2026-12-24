using System.Text;
using PastePlus.Core.Models;
using PastePlus.Core.Records;
using PastePlus.Core.Services;
using PastePlus.Core.Settings;
using PastePlus.Core.Storage;
using PastePlus.Sync;

namespace PastePlus.Tests;

/// <summary>剪贴板格式的转换、是谁在复制的判断，以及同步的设置项。</summary>
public sealed class SyncClipboardFormatTests
{
    private static byte[] Html(string page, int start, int end, int fragmentStart, int fragmentEnd) => Encoding.UTF8.GetBytes(
        $"Version:0.9\r\nStartHTML:{start:D10}\r\nEndHTML:{end:D10}\r\nStartFragment:{fragmentStart:D10}\r\nEndFragment:{fragmentEnd:D10}\r\n{page}");

    [Fact]
    public void WholePageIsTakenWithoutTheHeader()
    {
        const string page = "<html><style>p{color:red}</style><body><!--StartFragment--><p>你好</p><!--EndFragment--></body></html>";
        var bytes = Html(page, 105, 105 + Encoding.UTF8.GetByteCount(page), 170, 180);
        Assert.Equal(page, Encoding.UTF8.GetString(ClipboardHtml.Extract([.. bytes, 0, 0])!));
    }

    [Theory]
    [InlineData(-1, -1)]
    [InlineData(5000, 9000)]
    public void SelectionIsUsedWhenThePageRangeIsMissing(int start, int end)
    {
        // 浏览器扩展等常常只写对选中部分的位置。
        var header = $"Version:0.9\r\nStartHTML:{start}\r\nEndHTML:{end}\r\nStartFragment:000120\r\nEndFragment:000128\r\n";
        var bytes = Encoding.UTF8.GetBytes(header.PadRight(120) + "<b>x</b>rest");
        Assert.Equal("<b>x</b>", Encoding.UTF8.GetString(ClipboardHtml.Extract(bytes)!));
    }

    [Fact]
    public void BrokenHtmlIsIgnored()
    {
        Assert.Null(ClipboardHtml.Extract([]));
        Assert.Null(ClipboardHtml.Extract("<b>没有文件头</b>"u8));
        Assert.Null(ClipboardHtml.Extract([.. Html("", 105, 109, 105, 109), 0xFF, 0xFE, 0x41, 0x00]));
        Assert.Null(ClipboardHtml.Extract("StartHTML:99999999999999999999\r\nEndHTML:5\r\n"u8));
    }

    [Theory]
    [InlineData("<b>加粗</b>", "<b>加粗</b>")]
    [InlineData("<html><body class=\"a\"><p>段落 🎉</p></body></html>", "<p>段落 🎉</p>")]
    [InlineData("<html><BODY>没有结尾", "没有结尾")]
    [InlineData("<html><body>外<!--StartFragment-->里<!--EndFragment-->外</body></html>", "里")]
    [InlineData("只有一半<!--StartFragment-->的标记", "只有一半的标记")]
    public void WrappedHtmlPointsAtTheSelection(string html, string selection)
    {
        var wrapped = ClipboardHtml.Wrap(Encoding.UTF8.GetBytes(html));
        var header = Encoding.UTF8.GetString(wrapped, 0, 105).Split("\r\n");
        int Offset(string key) => int.Parse(header.Single(line => line.StartsWith(key + ":", StringComparison.Ordinal))[(key.Length + 1)..]);
        Assert.Equal(selection, Encoding.UTF8.GetString(wrapped[Offset("StartFragment")..Offset("EndFragment")]));
        Assert.Equal(105, Offset("StartHTML"));
        Assert.Equal(wrapped.Length - 1, Offset("EndHTML"));
        Assert.Equal(0, wrapped[^1]);
        // 再取出来，内容还在。
        Assert.Contains(selection, Encoding.UTF8.GetString(ClipboardHtml.Extract(wrapped)!), StringComparison.Ordinal);
    }

    [Fact]
    public async Task LineEndingsFollowEachSystem()
    {
        var outgoing = ClipboardSyncContent.Outgoing(new ClipboardPayload.Text("a\r\nb\nc"));
        Assert.Equal("a\nb\nc", outgoing.Text);
        var incoming = await ClipboardSyncContent.IncomingAsync(new SyncClipContent { Kind = SyncClipKind.Text, Text = "a\nb\r\nc" }, _ => throw new InvalidOperationException());
        Assert.Equal("a\r\nb\r\nc", Assert.IsType<ClipboardPayload.Text>(incoming).Value);
    }

    [Fact]
    public void HugeNativeDataIsNotSent()
    {
        Assert.NotNull(ClipboardSyncContent.Outgoing(new ClipboardPayload.Image([1], new byte[20 << 20])).Native);
        Assert.Null(ClipboardSyncContent.Outgoing(new ClipboardPayload.Image([1], new byte[(20 << 20) + 1])).Native);
    }

    [Fact]
    public void DropFileListMatchesTheSystemLayout()
    {
        var data = ClipboardSyncContent.DropFileList([@"C:\甲.txt", @"D:\b"]);
        Assert.Equal((20, 1), (BitConverter.ToInt32(data, 0), BitConverter.ToInt32(data, 16)));
        Assert.Equal("C:\\甲.txt\0D:\\b\0\0", Encoding.Unicode.GetString(data, 20, data.Length - 20));
    }

    [Theory]
    [InlineData(5, "notepad.exe", true, true, SyncPresence.Away)]
    [InlineData(1, "notepad.exe", true, false, SyncPresence.Acting)]
    [InlineData(1, "helper.exe", false, true, SyncPresence.Acting)]
    [InlineData(1, "helper.exe", false, false, SyncPresence.Present)]
    [InlineData(1, null, false, false, SyncPresence.Present)]
    // 远程桌面在后台搬来的，哪怕正按着 Ctrl 也不算在这里复制。
    [InlineData(0, "RdpClip.exe", false, true, SyncPresence.Away)]
    [InlineData(0, "GameViewerServer.exe", false, true, SyncPresence.Away)]
    // 正在远程桌面的窗口里复制。
    [InlineData(0, "mstsc.exe", true, true, SyncPresence.Acting)]
    public void PresenceFollowsWhoWroteTheClipboard(double idle, string? writer, bool inUse, bool pressing, SyncPresence expected) =>
        Assert.Equal(expected, new ClipboardActivity(idle, writer, inUse, pressing).Presence());

    [Fact]
    public void SettingsSurviveARoundTripAndBadValues()
    {
        var root = SettingsCodec.Parse("""{"sync":{"isEnabled":false,"sendsClipboard":false,"receivesClipboard":false,"automaticLimitMB":200,"future":1}}"""u8.ToArray());
        var settings = SettingsCodec.Decode(root);
        Assert.Equal(new SyncSettings { IsEnabled = false, SendsClipboard = false, ReceivesClipboard = false, AutomaticLimitMB = 200 }, settings.Sync);
        var encoded = SettingsCodec.Parse(SettingsCodec.Encode(settings with { Sync = settings.Sync with { IsEnabled = true } }, root));
        Assert.Equal(1, (int)encoded["sync"]!["future"]!);
        Assert.True((bool)encoded["sync"]!["isEnabled"]!);

        Assert.Equal(SyncSettings.Default, SettingsCodec.Decode(SettingsCodec.Parse("{}"u8.ToArray())).Sync);
        Assert.Equal(1, SettingsCodec.Decode(SettingsCodec.Parse("""{"sync":{"automaticLimitMB":-5}}"""u8.ToArray())).Sync.AutomaticLimitMB);
        Assert.Equal(50, SettingsCodec.Decode(SettingsCodec.Parse("""{"sync":{"automaticLimitMB":"x"}}"""u8.ToArray())).Sync.AutomaticLimitMB);
    }

    [Fact]
    public void FavoriteFilesAreListedForCleanup()
    {
        using var directory = new TestData.TempDirectory();
        using var store = HistoryStore.Open(directory.File("database.sqlite3"), new ImageFileStore(directory.File("Images")), TimeProvider.System);
        ClipboardRecord Add(params string[] paths) =>
            store.Upsert(ClipboardRecordFactory.Create(new ClipboardPayload.Files(paths), ClipboardHistoryLimits.Default, DateTimeOffset.UtcNow), ClipboardHistoryLimits.Default)!;
        var root = OperatingSystem.IsWindows() ? @"C:\" : "/";
        Add(root + "普通");
        store.SetFavorite(Add(root + "甲", root + "乙").Id, DateTimeOffset.UtcNow);
        store.SetFavorite(Add(root + "丙").Id, DateTimeOffset.UtcNow);
        Assert.Equal([root + "丙", root + "乙", root + "甲"], store.FetchFavoriteFiles().Order(StringComparer.Ordinal));
    }

    [Fact]
    public void ReceivedFilesFollowTheDataFolder()
    {
        using var directory = new TestData.TempDirectory();
        using var store = HistoryStore.Open(directory.File("database.sqlite3"), new ImageFileStore(directory.File("Images")), TimeProvider.System);
        ClipboardRecord Add(params string[] paths) =>
            store.Upsert(ClipboardRecordFactory.Create(new ClipboardPayload.Files(paths), ClipboardHistoryLimits.Default, DateTimeOffset.UtcNow), ClipboardHistoryLimits.Default)!;
        var (old, next, outside) = (directory.File("旧"), directory.File("新"), directory.File("旧的.txt"));
        var mixed = Add(Path.Combine(old, "Sync", "Received", "a", "甲.txt"), outside);
        store.SetFavorite(mixed.Id, DateTimeOffset.UtcNow);
        var untouched = Add(outside);

        store.RelocateFiles(old, next);

        string[] moved = [Path.Combine(next, "Sync", "Received", "a", "甲.txt"), outside];
        var record = store.FindById(mixed.Id)!;
        Assert.Equal(moved, record.FilePaths);
        Assert.Equal((mixed.Preview, mixed.CreatedAt), (record.Preview, record.CreatedAt));
        Assert.Equal(moved, store.FetchFavoriteFiles());
        Assert.Equal(untouched, store.FindById(untouched.Id));
        // 再次复制搬走之后的文件，仍然认得出是同一条。
        Assert.Equal(mixed.Id, Add(moved).Id);
    }
}
