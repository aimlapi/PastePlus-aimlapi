using System.Security.Cryptography;
using System.Text;
using PastePlus.Sync;

namespace PastePlus.Tests;

/// <summary>几台「设备」真实对连：各种内容完整到达，大内容可以续传、取消、被更新的复制替换。</summary>
public class SyncTransferTests
{
    private const long Megabyte = 1 << 20;

    private static byte[] WriteRandom(string path, long size)
    {
        var data = RandomNumberGenerator.GetBytes((int)size);
        File.WriteAllBytes(path, data);
        return data;
    }

    [Fact]
    public async Task EveryKindOfContentArrivesIntact()
    {
        using var bench = new SyncTestBench();
        var devices = await bench.SpaceAsync(["甲", "乙"]);
        var (a, b) = (devices[0], devices[1]);

        List<double> delays = [];
        for (var index = 0; index < 30; index++)
        {
            var (from, to) = index % 2 == 0 ? (a, b) : (b, a);
            var start = SyncClock.Now;
            await to.ReceivedAsync(await from.CopyAsync($"第 {index} 次复制"));
            delays.Add(SyncClock.Now - start);
        }
        // 本机回环上应当是几毫秒，留足余量给繁忙的构建机器。
        Assert.InRange(delays.Order().ElementAt(15), 0, 0.25);
        Assert.Equal((15, 15), (a.Now.Received.Count, b.Now.Received.Count));
        Assert.Equal(("甲", "测试应用"), (b.Now.Received[0].DeviceName, b.Now.Received[0].Application));

        var (html, rtf) = ("<b>加粗</b> 和链接"u8.ToArray(), @"{\rtf1 hello}"u8.ToArray());
        await a.CopyAsync(new SyncClipContent
        {
            Kind = SyncClipKind.Text, Text = "加粗 和链接", Html = html, Rtf = rtf, Url = "https://example.com/?q=1", Native = [1, 2, 3],
        });
        await b.Until("收到富文本", now => now.Received.Count == 16);
        var rich = b.Now.Received[^1].Content;
        Assert.Equal(("加粗 和链接", "https://example.com/?q=1"), (rich.Text, rich.Url));
        Assert.Equal(html, rich.Html);
        Assert.Equal(rtf, rich.Rtf);
        Assert.Equal([1, 2, 3], rich.Native!);

        // 超出随事件发送的预算，走分块传输：正好一块、多一个字节、几块。
        foreach (var size in new[] { SyncProtocol.InlineBudget + 1, SyncProtocol.ChunkSize, SyncProtocol.ChunkSize + 1, 3 * SyncProtocol.ChunkSize + 77 })
        {
            var big = new string('长', size / 3) + new string('x', size % 3);
            await b.ReceivedAsync(await a.CopyAsync(new SyncClipContent { Kind = SyncClipKind.Text, Text = big, Html = Encoding.UTF8.GetBytes(big) }));
            Assert.Equal(big, b.Now.Received[^1].Content.Text);
            Assert.Equal(Encoding.UTF8.GetBytes(big), b.Now.Received[^1].Content.Html);
        }

        var picture = RandomNumberGenerator.GetBytes(700_000);
        await b.ReceivedAsync(await a.CopyAsync(new SyncClipContent { Kind = SyncClipKind.Image, Text = "图片说明", Image = new SyncImage("image/png", picture) }));
        var image = b.Now.Received[^1].Content;
        Assert.Equal((SyncClipKind.Image, "image/png", "图片说明"), (image.Kind, image.Image!.Type, image.Text));
        Assert.Equal(picture, image.Image.Data);
        // 收到的内容从不转发。
        Assert.Equal(15, a.Now.Received.Count);
    }

    [Fact]
    public async Task FoldersArriveIntact()
    {
        using var bench = new SyncTestBench();
        var devices = await bench.SpaceAsync(["甲", "乙"]);
        var (a, b) = (devices[0], devices[1]);
        var source = bench.NewFolder();
        var project = Path.Combine(source, "项目 é");
        Directory.CreateDirectory(Path.Combine(project, "里面", "更里面"));
        Directory.CreateDirectory(Path.Combine(project, "空文件夹"));
        var big = WriteRandom(Path.Combine(project, "里面", "更里面", "数据.bin"), 2 * SyncProtocol.ChunkSize + 123);
        File.WriteAllBytes(Path.Combine(project, "空文件.txt"), []);
        File.WriteAllText(Path.Combine(project, "desktop.ini"), "系统自动生成的");
        var old = new DateTime(2020, 9, 13, 12, 26, 40, 500, DateTimeKind.Utc);
        File.SetLastWriteTimeUtc(Path.Combine(project, "空文件.txt"), old);
        Directory.SetLastWriteTimeUtc(Path.Combine(project, "里面"), old);
        // 从不同文件夹里选中的同名文件。
        var other = Path.Combine(source, "另一处");
        Directory.CreateDirectory(other);
        var (first, second) = (Path.Combine(source, "报告.txt"), Path.Combine(other, "报告.txt"));
        File.WriteAllText(first, "第一份");
        File.WriteAllText(second, "第二份");
        if (OperatingSystem.IsWindows()) File.WriteAllText(first + ":Zone.Identifier", "[ZoneTransfer]\r\nZoneId=3\r\n");

        var fingerprint = await a.CopyFilesAsync(project, first, second);
        await b.ReceivedAsync(fingerprint);
        var received = b.Now.Received[^1].Content.Files;
        Assert.Equal(["项目 é", "报告.txt", "报告 (2).txt"], received.Select(file => Path.GetFileName(file).Normalize()));
        var copy = received[0];
        Assert.Equal(big, File.ReadAllBytes(Path.Combine(copy, "里面", "更里面", "数据.bin")));
        Assert.Empty(File.ReadAllBytes(Path.Combine(copy, "空文件.txt")));
        Assert.Empty(Directory.EnumerateFileSystemEntries(Path.Combine(copy, "空文件夹")));
        Assert.False(File.Exists(Path.Combine(copy, "desktop.ini")));
        Assert.Equal(old, File.GetLastWriteTimeUtc(Path.Combine(copy, "空文件.txt")));
        Assert.Equal(old, Directory.GetLastWriteTimeUtc(Path.Combine(copy, "里面")));
        Assert.Equal(("第一份", "第二份"), (File.ReadAllText(received[1]), File.ReadAllText(received[2])));
        if (OperatingSystem.IsWindows())
        {
            Assert.Contains("ZoneId=3", File.ReadAllText(received[1] + ":Zone.Identifier"));
            Assert.False(File.Exists(received[2] + ":Zone.Identifier"));
        }
        Assert.Empty(Directory.EnumerateFileSystemEntries(Path.Combine(b.Configuration.Directory, "Incoming")));

        // 对收到的副本再算一次指纹，要和原来的一致：别的工具搬运它时才认得出来。
        var again = SyncLocalClip.Prepare(new SyncClipContent { Kind = SyncClipKind.Files, Files = received }, SyncPresence.Away, 0, null, _ => null);
        Assert.Equal(fingerprint, again?.Fingerprint);
    }

    [Fact]
    public async Task LargeContentWaitsForTheUser()
    {
        using var bench = new SyncTestBench();
        var devices = await bench.SpaceAsync(["甲", "乙"], configuration => configuration with { Preferences = new SyncPreferences(AutomaticLimit: Megabyte) });
        var (a, b) = (devices[0], devices[1]);
        var source = bench.NewFolder();
        var movie = Path.Combine(source, "影片.mov");
        var content = WriteRandom(movie, 6 * Megabyte);
        await a.CopyFilesAsync(movie);
        await b.Until("出现卡片", now => now.Offers.Count == 1);
        var offer = b.Now.Offers[0];
        Assert.Equal((SyncClipKind.Files, 6 * Megabyte, 1, "甲"), (offer.Summary.Kind, offer.Summary.Size, offer.Summary.Count, offer.DeviceName));
        Assert.Equal(["影片.mov"], offer.Summary.Names);
        await Task.Delay(100);
        Assert.Empty(b.Now.Transfers);

        b.Engine.AcceptOffer(offer.Id);
        await b.Until("传完", now => now.Received.Count == 1);
        Assert.Equal(content, File.ReadAllBytes(b.Now.Received[0].Content.Files[0]));
        Assert.True(b.Now.Received[0].WasRequested);
        await b.Until("进度走到头", now => now.Transfers[^1] is { Phase: SyncTransferPhase.Finished, Completed: 6 * Megabyte });
        Assert.Equal(b.Now.Transfers.Select(item => item.Completed).Order(), b.Now.Transfers.Select(item => item.Completed));

        // 忽略卡片，以及复制了别的文件后旧卡片自动收起。
        var next = Path.Combine(source, "第二部.mov");
        WriteRandom(next, 2 * Megabyte);
        await a.CopyFilesAsync(next);
        await b.Until("第二张卡片", now => now.Offers.Count == 2);
        b.Engine.DismissOffer(b.Now.Offers[1].Id);
        await b.Until("第二张卡片收起", now => now.Withdrawn.Count == 2);
        await a.CopyFilesAsync(movie);
        await b.Until("第三张卡片", now => now.Offers.Count == 3);
        await b.ReceivedAsync(await a.CopyAsync("一段文字"));
        Assert.Equal(2, b.Now.Withdrawn.Count);
        await a.CopyFilesAsync(next);
        await b.Until("新文件替换旧卡片", now => now.Offers.Count == 4 && now.Withdrawn.Count == 3);
        Assert.Equal(2, b.Now.Received.Count);
    }

    [Fact]
    public async Task InterruptedTransferContinues()
    {
        using var bench = new SyncTestBench();
        var (a, b, cable) = await bench.CabledPairAsync();
        const long Size = 48 * Megabyte;
        // 两个方向都要能续传：乙拨的号，甲、乙都试一次作为接收方。
        foreach (var (from, to) in new[] { (a, b), (b, a) })
        {
            var file = Path.Combine(bench.NewFolder(), $"{from.Name}的镜像.iso");
            var content = WriteRandom(file, Size);
            var before = cable.Carried;
            cable.SnapAfter(Size / 5, Size / 5 * 2, Size / 5 * 3);
            // 断了三次仍然传完。
            await to.ReceivedAsync(await from.CopyFilesAsync(file), within: 30);
            Assert.Single(to.Now.Received);
            Assert.Equal(0, cable.SnapsLeft);
            Assert.Equal(content, File.ReadAllBytes(to.Now.Received[^1].Content.Files[0]));
            // 每次断开最多浪费还在路上的几块，不会从头再来。
            Assert.InRange(cable.Carried - before, Size, Size + 32 * Megabyte);
            await bench.ConnectedAsync(a, b);
        }
    }

    /// <summary>传到一半，专门传大内容的那条连接断了就再拨一条；对方整个离线就等它回来接着传。</summary>
    [Fact]
    public async Task TransferSurvivesLosingItsConnection()
    {
        using var bench = new SyncTestBench();
        var (a, b, cable) = await bench.CabledPairAsync(new SyncPreferences(AutomaticLimit: 1L << 30));
        await bench.SettledAsync(a, b);
        var connections = bench.Count("乙  connected #");

        await StartAsync("只断传输.bin");
        cable.SnapNewest();
        await b.Until("接着传完", now => now.Received.Count == 1, within: 30);
        Assert.Equal(connections, bench.Count("乙  connected #"));

        await StartAsync("整个离线.bin");
        // 对方断网时几条连接不会同时断开。先断传输的这一条，这时还以为对方在线。
        cable.SnapNewest(redials: false);
        await Task.Delay(50);
        cable.Cut();
        await b.Until("显示正在等待", now => now.Transfers[^1].Phase == SyncTransferPhase.Waiting);
        cable.Restore();
        await b.Until("回来后传完", now => now.Received.Count == 2, within: 30);

        async Task StartAsync(string name)
        {
            await a.CopyFilesAsync(Sparse(bench, name, 200 * Megabyte));
            await b.Until($"开始传{name}", now => now.Transfers.LastOrDefault() is { Phase: SyncTransferPhase.Running, Completed: > 0 });
        }
    }

    /// <summary>稀疏文件：不占磁盘，也不会在动手之前就传完。</summary>
    private static string Sparse(SyncTestBench bench, string name, long size)
    {
        var path = Path.Combine(bench.NewFolder(), name);
        using var file = File.Create(path);
        file.SetLength(size);
        return path;
    }

    [Fact]
    public async Task OldReceivedFilesAreCleaned()
    {
        using var bench = new SyncTestBench();
        IReadOnlyList<string>? wanted = [];
        var devices = await bench.SpaceAsync(["甲", "乙"], configuration => configuration with
        {
            Timing = configuration.Timing with { ReceivedFiles = 0 },
            FilesToKeep = () => Task.FromResult<IReadOnlyList<string>?>(Volatile.Read(ref wanted)),
        });
        var (a, b) = (devices[0], devices[1]);
        List<string> received = [];
        foreach (var name in new[] { "收藏了.txt", "没人要.txt" })
        {
            var file = Path.Combine(bench.NewFolder(), name);
            File.WriteAllText(file, name);
            await b.ReceivedAsync(await a.CopyFilesAsync(file));
            received.Add(b.Now.Received[^1].Content.Files[0]);
        }

        // 说不准哪些要留时一个也不删；之后只留收藏了的。
        Volatile.Write(ref wanted, null);
        await b.RestartAsync();
        await Task.Delay(200);
        Assert.All(received, file => Assert.True(File.Exists(file)));
        Volatile.Write(ref wanted, [received[0]]);
        await b.RestartAsync();
        await bench.UntilAsync("没人要的被清掉", () => !File.Exists(received[1]));
        Assert.True(File.Exists(received[0]));
    }

    [Fact]
    public async Task ChangedSourceIsReported()
    {
        using var bench = new SyncTestBench();
        var devices = await bench.SpaceAsync(["甲", "乙"], configuration => configuration with { Preferences = new SyncPreferences(AutomaticLimit: 0) });
        var (a, b) = (devices[0], devices[1]);
        var file = Path.Combine(bench.NewFolder(), "草稿.bin");
        WriteRandom(file, 2 * Megabyte);
        await a.CopyFilesAsync(file);
        await b.Until("出现卡片", now => now.Offers.Count == 1);
        WriteRandom(file, 2 * Megabyte);
        b.Engine.AcceptOffer(b.Now.Offers[0].Id);
        await b.Until("提示来源已变化", now => now.Transfers.LastOrDefault() is { Phase: SyncTransferPhase.Failed, Failure: SyncError.SourceUnavailable });
        Assert.Empty(b.Now.Received);
        await bench.UntilAsync("清掉临时文件", () => !Directory.EnumerateFileSystemEntries(Path.Combine(b.Configuration.Directory, "Incoming")).Any());
    }

    [Fact]
    public async Task NewerCopyWinsOverRunningTransfer()
    {
        using var bench = new SyncTestBench();
        var devices = await bench.SpaceAsync(["甲", "乙"], configuration => configuration with { Preferences = new SyncPreferences(AutomaticLimit: 8L << 30) });
        var (a, b) = (devices[0], devices[1]);
        // 自动接收的内容传到一半，乙自己又复制了别的：停止传输，剪贴板保持乙的内容。
        await a.CopyFilesAsync(Sparse(bench, "大文件.bin", 3L << 30));
        await b.Until("开始传", now => now.Transfers.LastOrDefault()?.Completed > 0);
        // 传大文件的同时，小内容照样马上能到。
        var start = SyncClock.Now;
        var mine = await b.CopyAsync("乙自己复制的");
        await a.ReceivedAsync(mine);
        Assert.InRange(SyncClock.Now - start, 0, 1);
        await b.Until("自动传输取消", now => now.Transfers[^1].Phase == SyncTransferPhase.Cancelled);
        Assert.Equal(mine, b.Now.Clipboard);
        Assert.Empty(b.Now.Received);

        // 用户点了「接收」的，有了新的复制也继续传，传完只进历史，不覆盖剪贴板。
        b.Engine.Update(new SyncPreferences(AutomaticLimit: 0));
        await a.CopyFilesAsync(Sparse(bench, "用户要的.bin", 300 * Megabyte));
        await b.Until("出现卡片", now => now.Offers.Count == 1);
        b.Engine.AcceptOffer(b.Now.Offers[0].Id);
        await b.Until("开始传", now => now.Transfers[^1] is { IsRequested: true, Completed: > 0 });
        var newest = await a.CopyAsync("传输途中的新复制");
        await b.ReceivedAsync(newest);
        await b.Until("文件传完", now => now.Received.Any(clip => clip.WasRequested), within: 30);
        Assert.Equal(newest, b.Now.Clipboard);
    }
}
