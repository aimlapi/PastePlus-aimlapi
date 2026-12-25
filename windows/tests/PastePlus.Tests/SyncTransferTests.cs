using System.Security.Cryptography;
using System.Text;
using PastePlus.Sync;

namespace PastePlus.Tests;

/// <summary>几台「设备」真实对连：各种内容完整到达，大内容可以续传、取消，不会被后来的复制打断，也不会绕一圈又传回来。</summary>
public class SyncTransferTests
{
    private const long Megabyte = 1 << 20;

    private static byte[] WriteRandom(string path, long size)
    {
        var data = RandomNumberGenerator.GetBytes((int)size);
        File.WriteAllBytes(path, data);
        return data;
    }

    private static SyncClipContent Noise(int size) =>
        new() { Kind = SyncClipKind.Image, Image = new SyncImage("image/png", RandomNumberGenerator.GetBytes(size)) };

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
        Assert.Equal(("甲", "测试应用"), (b.Now.Received[0].Origin.DeviceName, b.Now.Received[0].Origin.Application));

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
        Assert.Equal((SyncClipKind.Files, 6 * Megabyte, 1, "甲"), (offer.Summary.Kind, offer.Summary.Size, offer.Summary.Count, offer.Origin.DeviceName));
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
        // 乙的剪贴板上还是刚才收到的影片，甲又复制了一遍：不用再问，也不用再传。
        await a.CopyFilesAsync(movie);
        await b.ReceivedAsync(await a.CopyAsync("一段文字"));
        Assert.Equal(2, b.Now.Offers.Count);
        // 剪贴板已经换成了文字，再复制影片就要问了。
        await a.CopyFilesAsync(movie);
        await b.Until("第三张卡片", now => now.Offers.Count == 3);
        await b.ReceivedAsync(await a.CopyAsync("又一段文字"));
        Assert.Equal(2, b.Now.Withdrawn.Count);
        await a.CopyFilesAsync(next);
        await b.Until("新文件替换旧卡片", now => now.Offers.Count == 4 && now.Withdrawn.Count == 3);
        Assert.Equal(3, b.Now.Received.Count);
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
        var (a, b, cable) = await bench.CabledPairAsync(configuration => configuration with { Preferences = new SyncPreferences(AutomaticLimit: 1L << 30) });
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

    /// <summary>传到一半又有了新的复制：新的马上生效，旧的接着传完，只进历史。</summary>
    [Fact]
    public async Task NewerCopyDoesNotStopTheTransfer()
    {
        using var bench = new SyncTestBench();
        var devices = await bench.SpaceAsync(["甲", "乙"], configuration => configuration with { Preferences = new SyncPreferences(AutomaticLimit: 8L << 30) });
        var (a, b) = (devices[0], devices[1]);
        // 甲复制了视频，还没传完就截了一张图；或者乙自己又复制了别的。
        foreach (var other in devices)
        {
            var movie = await a.CopyFilesAsync(Sparse(bench, $"视频 {other.Name}.mp4", 300 * Megabyte));
            await b.Until("开始传", now => now.Transfers.LastOrDefault() is { Phase: SyncTransferPhase.Running, Completed: > 0 });
            // 传大文件的同时，小内容照样马上能到。
            var start = SyncClock.Now;
            var newest = await other.CopyAsync($"{other.Name}在传输途中的新复制");
            await (other == a ? b : a).ReceivedAsync(newest);
            Assert.InRange(SyncClock.Now - start, 0, 1);
            await b.Until("视频照样传完", now => now.Received.Any(clip => clip.Fingerprint == movie), within: 30);
            Assert.Equal(newest, b.Now.Clipboard);
        }

        // 用户点了「接收」的也一样。
        b.Engine.Update(new SyncPreferences(AutomaticLimit: 0));
        await a.CopyFilesAsync(Sparse(bench, "用户要的.bin", 300 * Megabyte));
        await b.Until("出现卡片", now => now.Offers.Count == 1);
        b.Engine.AcceptOffer(b.Now.Offers[0].Id);
        await b.Until("开始传", now => now.Transfers[^1] is { IsRequested: true, Completed: > 0 });
        var last = await a.CopyAsync("最后的新复制");
        await b.ReceivedAsync(last);
        await b.Until("文件传完", now => now.Received.Any(clip => clip.WasRequested), within: 30);
        Assert.Equal(last, b.Now.Clipboard);
        Assert.DoesNotContain(b.Now.Transfers, item => item.Phase == SyncTransferPhase.Cancelled);
    }

    /// <summary>慢线路上连着复制好几份大内容：后复制的先传，先复制的随后传完，一份也不少。</summary>
    [Fact]
    public async Task NewestContentIsFetchedFirst()
    {
        using var bench = new SyncTestBench();
        var (a, b, cable) = await bench.CabledPairAsync(configuration => configuration with { InlineBudget = 1 << 10 });
        await bench.SettledAsync(a, b);
        // 传一块要一秒多，下面几次复制都赶在第一块传完之前。
        cable.SlowDown(200 << 10);
        var movie = Path.Combine(bench.NewFolder(), "视频.mp4");
        var content = WriteRandom(movie, 2 * SyncProtocol.ChunkSize);
        List<string> expected = [await a.CopyFilesAsync(movie)];
        await b.Until("开始传", now => now.Transfers.LastOrDefault()?.Completed > 0);
        for (var index = 0; index < 3; index++) expected.Insert(0, await a.CopyAsync(Noise(90_000)));
        // 之后又复制了很多小内容，来源那边也不能把没传完的忘了。
        for (var index = 0; index < 10; index++) await a.CopyAsync($"第 {index} 段文字");
        await b.Until("全部传完", now => Large(now).Count == 4, within: 30);
        var received = Large(b.Now);
        Assert.Equal(expected, received.Select(clip => clip.Fingerprint));
        Assert.Equal(content, File.ReadAllBytes(received[^1].Content.Files[0]));
        Assert.DoesNotContain(b.Now.Transfers, item => item.Phase is not (SyncTransferPhase.Running or SyncTransferPhase.Finished));

        static List<SyncIncomingClip> Large(SyncTestDevice.Snapshot now) => [.. now.Received.Where(clip => clip.Content.Kind != SyncClipKind.Text)];
    }

    /// <summary>走中转线路时一块要传几十秒，整块到了才动的话，看起来就像卡住了。</summary>
    [Fact]
    public async Task ProgressMovesWithinOneBlock()
    {
        using var bench = new SyncTestBench();
        var (a, b, cable) = await bench.CabledPairAsync(configuration => configuration with { InlineBudget = 1 << 10 });
        await bench.SettledAsync(a, b);
        cable.SlowDown(60 << 10);
        foreach (var size in new[] { 200 << 10, 40 << 10 })
        {
            var file = Path.Combine(bench.NewFolder(), $"{size}.bin");
            WriteRandom(file, size);
            var before = b.Now.Transfers.Count;
            await b.ReceivedAsync(await a.CopyFilesAsync(file));
            await b.Until("进度走到头", now => now.Transfers.Count > before && now.Transfers[^1].Phase == SyncTransferPhase.Finished);
            var steps = b.Now.Transfers.Skip(before).Select(item => item.Completed).ToList();
            Assert.Equal(steps.Order(), steps);
            Assert.Equal(size, steps[^1]);
            // 机器忙的时候会少报几次，但不能只有开头和结尾。
            Assert.True(steps.Distinct().Count() > (size > 100_000 ? 5 : 2), $"进度要一直在动：{string.Join(' ', steps)}");
        }
    }

    /// <summary>传不完的要有个说法：对方一直不回来就报告没有收完，对方被移除就不再等。</summary>
    [Theory, InlineData(false), InlineData(true)]
    public async Task AbandonedTransferIsReported(bool removesPeer)
    {
        using var bench = new SyncTestBench();
        var (a, b, cable) = await bench.CabledPairAsync(configuration => configuration with
        {
            Preferences = new SyncPreferences(AutomaticLimit: 1L << 30),
            Timing = configuration.Timing with { TransferPatience = removesPeer ? 60 : 0.5 },
        });
        await bench.SettledAsync(a, b);
        await a.CopyFilesAsync(Sparse(bench, "半途而废.bin", 300 * Megabyte));
        await b.Until("开始传", now => now.Transfers.LastOrDefault() is { Phase: SyncTransferPhase.Running, Completed: > 0 });
        cable.Cut();
        await b.Until("等对方回来", now => now.Transfers.Any(item => item.Phase == SyncTransferPhase.Waiting));
        if (removesPeer) b.Engine.Remove(a.Id);
        await b.Until("给出结果", now => now.Transfers[^1].Phase == (removesPeer ? SyncTransferPhase.Cancelled : SyncTransferPhase.Failed));
        Assert.Equal(removesPeer ? null : SyncError.TimedOut, b.Now.Transfers[^1].Failure);
        Assert.Empty(b.Now.Received);
    }

    // ───────────── 别的工具也在搬运剪贴板 ─────────────

    /// <summary>
    /// 远程桌面之类的工具把甲复制的内容搬到了乙，过了很久才搬到，用户又正好在点鼠标：看起来就像在乙上又复制了一次。
    /// 甲的剪贴板上本来就是这份内容，不能提示「收到了」，也不能把它重新传一遍。
    /// </summary>
    [Fact]
    public async Task CopiesDoNotComeBack()
    {
        using var bench = new SyncTestBench();
        var devices = await bench.SpaceAsync(["甲", "乙"], configuration => configuration with
        {
            InlineBudget = 1 << 10, Preferences = new SyncPreferences(AutomaticLimit: Megabyte),
        });
        var (a, b) = (devices[0], devices[1]);
        SyncClipContent[] contents =
        [
            new() { Kind = SyncClipKind.Text, Text = "一小段文字" }, Noise(50_000),
            new() { Kind = SyncClipKind.Files, Files = [Sparse(bench, "大文件.bin", 2 * Megabyte)] },
        ];
        for (var index = 0; index < contents.Length; index++)
        {
            var fingerprint = await a.CopyAsync(contents[index]);
            if (contents[index].Kind == SyncClipKind.Files) await b.Until("出现卡片", now => now.Offers.Count == 1);
            else await b.ReceivedAsync(fingerprint);
            var (_, carried) = await b.CaptureAsync(contents[index], after: 3600);
            Assert.True(carried.IsSent);
            await IgnoredAsync(index * 2 + 1);
            // 历史里仍然写最初复制的那台设备。
            Assert.Equal(new SyncClipOrigin(a.Id, "甲", "测试应用"), carried.Origin);
            // 甲自己又从历史里粘贴了一条，没有发给别人，也被搬到了乙。
            var pasted = new SyncClipContent { Kind = SyncClipKind.Text, Text = $"从历史粘贴 {index}" };
            a.Put(SyncFingerprint.Text(pasted.Text));
            Assert.Null((await b.CaptureAsync(pasted)).Publication.Origin);
            await IgnoredAsync(index * 2 + 2);
            // 真正的新复制照常能到，并且排在前面那几份后面。
            await a.ReceivedAsync(await b.CopyAsync($"乙的新复制 {index}"));
            Assert.Equal(Enumerable.Range(0, index + 1).Select(number => $"乙的新复制 {number}"), a.Now.Received.Select(clip => clip.Content.Text));
            Assert.Empty(a.Now.Offers);
            Assert.Empty(a.Now.Transfers);
            await b.ReceivedAsync(await a.CopyAsync($"甲的新复制 {index}"));
        }

        Task IgnoredAsync(int count) => bench.UntilAsync($"甲认出剪贴板上已经有了 {count}", () => bench.Count("already on the clipboard") == count);
    }

    /// <summary>别的工具比我们快：内容已经到了乙，来源仍然要写甲，也不用再传一遍。</summary>
    [Fact]
    public async Task OtherToolsDoNotChangeTheOrigin()
    {
        using var bench = new SyncTestBench();
        // 下面的「丙」不会应答，不能因此把它当成断线。
        var (a, b, cable) = await bench.CabledPairAsync(configuration => configuration with { Timing = configuration.Timing with { Probe = 60 } });
        await bench.SettledAsync(a, b);
        cable.SlowDown(200 << 10);

        // 正在传的时候就搬到了：马上算收完，剩下的不用再传。
        var picture = Noise(1_900_000);
        var fingerprint = await a.CopyAsync(picture);
        await b.Until("传到一半", now => now.Transfers.LastOrDefault()?.Completed > 0);
        var (start, before) = (SyncClock.Now, cable.Carried);
        Assert.Equal(new SyncClipOrigin(a.Id, "甲", "测试应用"), (await b.CaptureAsync(picture, after: 60)).Publication.Origin);
        await b.Until("算作收完", now => now.Received.Count == 1 && now.Transfers[^1].Phase == SyncTransferPhase.Finished);
        Assert.Equal(("甲", fingerprint), (b.Now.Received[0].Origin.DeviceName, b.Now.Received[0].Fingerprint));
        Assert.InRange(SyncClock.Now - start, 0, 1);
        await Task.Delay(300);
        Assert.InRange(cable.Carried - before, 0, picture.Image!.Data.Length / 2);
        await a.ReceivedAsync(await b.CopyAsync("乙的新复制"));
        Assert.Single(a.Now.Received);

        // 连消息都还没到，内容就先搬到了，被当成了乙自己的复制。
        var key = SyncSpaceKey.FromRecoveryCode(a.RecoveryCode!);
        using var c = await SyncRawPeer.ConnectAsync(b.Endpoint, key);
        await c.SendAsync(new SyncHello(c.Identity.Id, 1, key.KeyId, SyncLinkPurpose.Main, "raw"), key);
        await c.SendAsync(new SyncInfo([new SyncDeviceRecord(c.Identity.Id, "丙", 1, SyncPlatform.Mac, c.Identity.PublicKey, 1, [], 1)], []), key);
        await b.Until("丙连上了", now => now.Device("丙")?.IsConnected == true);
        var copiedAt = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() - 500;
        var early = Noise(700_000);
        var (print, first) = await b.CaptureAsync(early);
        Assert.Equal(new SyncPublication(IsSent: true), first);
        await c.SendAsync(new SyncClipMessage(new SyncClipEvent(
            new SyncTimestamp(copiedAt, 0, c.Identity.Id), print,
            [new SyncRepresentation("image/png", Blob: SyncBlobReference.Create(early.Image!.Data.Length))], new SyncClipSource("截图", "com.apple.screencaptureui")), []), key);
        await b.Until("来源改成丙", now => now.Received[^1].Origin.DeviceName == "丙");
        Assert.Equal((early.Image.Data, print), (b.Now.Received[^1].Content.Image!.Data, b.Now.Clipboard));
        // 之后再搬来一次，也知道是丙的。
        Assert.Equal(new SyncClipOrigin(c.Identity.Id, "丙", "截图", "com.apple.screencaptureui"), (await b.CaptureAsync(early, after: 60)).Publication.Origin);
    }
}
