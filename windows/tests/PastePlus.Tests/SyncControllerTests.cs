using System.Text;
using PastePlus.Core.Models;
using PastePlus.Core.Platform;
using PastePlus.Core.Records;
using PastePlus.Core.Services;
using PastePlus.Core.Storage;
using PastePlus.Sync;

namespace PastePlus.Tests;

/// <summary>两台“装着 PastePlus 的电脑”用真实的引擎对连，从某个应用里复制开始，到另一台的剪贴板和历史为止。</summary>
public sealed class SyncControllerTests : IDisposable
{
    private readonly SyncTestBench _bench = new();

    public void Dispose() => _bench.Dispose();

    [Fact]
    public async Task CopiedTextIsReadyToPasteOnTheOtherComputer()
    {
        var (a, b) = await SyncDesktop.PairAsync(_bench);
        a.Copy(new ClipboardPayload.Text("第一行\r\n第二行", HasRichText: true)
        {
            Formats = new ClipboardTextFormats("<b>第一行</b><br>第二行"u8.ToArray(), @"{\rtf1 hi}"u8.ToArray(), "https://example.com/"),
        });

        await b.ReceivedTextAsync("第一行\r\n第二行");
        Assert.Contains("<!--StartFragment--><b>第一行</b><br>第二行<!--EndFragment-->", Encoding.UTF8.GetString(b.Read(me => me.Clipboard.Data("HTML Format"))!));
        Assert.Equal(@"{\rtf1 hi}" + "\0", Encoding.UTF8.GetString(b.Read(me => me.Clipboard.Data("Rich Text Format"))!));
        Assert.Equal("https://example.com/\0", Encoding.Unicode.GetString(b.Read(me => me.Clipboard.Data("UniformResourceLocatorW"))!));
        await b.Until("记进历史", me => me.Records.Count == 1);
        var record = b.Records[0];
        Assert.Equal(("甲 · 记事本", true), (record.SourceName, record.HasRichText));
    }

    [Fact]
    public async Task ReceivedContentIsNotSentBack()
    {
        var (a, b) = await SyncDesktop.PairAsync(_bench);
        for (var index = 0; index < 5; index++)
        {
            a.Copy($"来自甲 {index}");
            await b.ReceivedTextAsync($"来自甲 {index}");
            b.Copy($"来自乙 {index}");
            await a.ReceivedTextAsync($"来自乙 {index}");
        }
        var before = (a.Read(me => me.Clipboard.Sequence), b.Read(me => me.Clipboard.Sequence));
        await Task.Delay(400);
        Assert.Equal(before, (a.Read(me => me.Clipboard.Sequence), b.Read(me => me.Clipboard.Sequence)));
        Assert.Equal((5, 5), (a.Read(me => me.Clipboard.ReceivedCount), b.Read(me => me.Clipboard.ReceivedCount)));
    }

    [Fact]
    public async Task ImagesAndFilesArrive()
    {
        var (a, b) = await SyncDesktop.PairAsync(_bench);
        var png = TestData.Png(30, 20, 7);
        a.Copy(new ClipboardPayload.Image(png));
        await b.Until("收到图片", me => me.Clipboard.Data("PNG") is not null);
        Assert.Equal(png, b.Read(me => me.Clipboard.Data("PNG")));

        var file = Path.Combine(_bench.NewFolder(), "报告.txt");
        await File.WriteAllTextAsync(file, "内容");
        a.Copy(new ClipboardPayload.Files([file]));
        await b.Until("收到文件", me => me.Clipboard.ReceivedFiles is not null);
        var received = Assert.Single(b.Read(me => me.Clipboard.ReceivedFiles)!);
        Assert.Equal(("报告.txt", "内容"), (Path.GetFileName(received), await File.ReadAllTextAsync(received)));
        Assert.StartsWith(b.Controller.ReceivedDirectory!, received, StringComparison.Ordinal);
        Assert.Equal([1, 0, 0, 0], b.Read(me => me.Clipboard.Data("Preferred DropEffect")));

        // 聊天软件复制图片时只给一个缓存文件：历史里是图片，在另一台上则应该能粘贴出文件。
        var cached = Path.Combine(_bench.NewFolder(), "照片.png");
        await File.WriteAllBytesAsync(cached, png);
        a.Copy(new ClipboardPayload.Image(png) { SourceFile = cached });
        await b.Until("收到缓存里的图片文件", me => me.Clipboard.ReceivedFiles is [var path] && Path.GetFileName(path) == "照片.png");
        await a.Until("本机历史记成图片", me => me.Records[0].Kind == ClipboardKind.Image);
    }

    [Fact]
    public async Task OnlyDeliberateCopiesInsidePastePlusAreShared()
    {
        var (a, b) = await SyncDesktop.PairAsync(_bench);
        await a.DoAsync(me => me.History.CopyTextAsync("识别出的文字"));
        await b.ReceivedTextAsync("识别出的文字");
        await a.DoAsync(me => me.History.CopyImageAsync(TestData.Png(30, 20, 1)));
        await b.Until("收到截图", me => me.Clipboard.Data("PNG") is not null);
        await a.DoAsync(me => me.History.CopyUnrecordedImageAsync(TestData.Png(30, 20, 2)));
        await b.Until("收到二维码", me => me.Clipboard.Data("PNG") is [.., 2]);
        await a.DoAsync(me => me.History.CopyPayloadAsync(new ClipboardPayload.Text("Agent 写入的")));
        await b.ReceivedTextAsync("Agent 写入的");

        var record = a.Records.Single(item => item.Text == "识别出的文字");
        await a.DoAsync(me => me.History.CopyAsync(record));
        await b.ReceivedTextAsync("识别出的文字");
        // 从历史粘贴、发给本机的 Agent 只写本机剪贴板。
        var count = b.Read(me => me.Clipboard.ReceivedCount);
        var pasted = a.Records.Single(item => item.Text == "Agent 写入的");
        await a.DoAsync(me => me.History.PasteAsync(pasted, new WindowHandle(1)));
        a.Copy("后面复制的");
        await b.ReceivedTextAsync("后面复制的");
        Assert.Equal(count + 1, b.Read(me => me.Clipboard.ReceivedCount));
    }

    [Fact]
    public async Task UnseenLocalCopyIsNotOverwritten()
    {
        var (a, b) = await SyncDesktop.PairAsync(_bench);
        // 乙刚复制，通知还没送到；这时甲稍早的复制先到了。
        b.Do(me =>
        {
            me.Clipboard.HoldsNotifications = true;
            me.Clipboard.ReadDelay = TimeSpan.FromMilliseconds(100);
        });
        a.Copy("甲先复制的");
        b.Copy("乙后复制的");
        await a.ReceivedTextAsync("乙后复制的");
        await Task.Delay(200);
        Assert.Equal(0, b.Read(me => me.Clipboard.ReceivedCount));
        await b.Until("没用上的也记进历史", me => me.Records.Count == 2);
    }

    [Fact]
    public async Task ArrivalWaitsForPasteAndBusyClipboard()
    {
        var (a, b) = await SyncDesktop.PairAsync(_bench);
        b.Do(me => me.Clipboard.IsAboutToPaste = true);
        a.Copy("别打断粘贴");
        await Task.Delay(300);
        Assert.Equal(0, b.Read(me => me.Clipboard.ReceivedCount));
        b.Do(me => (me.Clipboard.IsAboutToPaste, me.Clipboard.BusyAttempts) = (false, 4));
        await b.ReceivedTextAsync("别打断粘贴");
        Assert.Equal(0, b.Read(me => me.Clipboard.BusyAttempts));
    }

    /// <summary>收到内容后先读一遍本机刚复制的，读的这段时间里用户又从历史粘贴了一条。</summary>
    [Fact]
    public async Task PasteStartedMeanwhileIsNotInterrupted()
    {
        var (a, b) = await SyncDesktop.PairAsync(_bench);
        b.Do(me =>
        {
            me.Clipboard.ReadDelay = TimeSpan.FromMilliseconds(300);
            me.Clipboard.CopyElsewhere(null);
        });
        a.Copy("来自甲");
        await Task.Delay(100);
        b.Do(me => me.Clipboard.IsAboutToPaste = true);
        await b.Until("读完", me => me.Clipboard.SeenSequence == me.Clipboard.Sequence);
        await Task.Delay(200);
        Assert.Equal(0, b.Read(me => me.Clipboard.ReceivedCount));
        b.Do(me => me.Clipboard.IsAboutToPaste = false);
        await b.ReceivedTextAsync("来自甲");
    }

    [Fact]
    public async Task SameContentIsNotWrittenAgain()
    {
        var (a, b) = await SyncDesktop.PairAsync(_bench);
        // 乙不发送，自己也复制了同样的内容。
        b.Settings.Update(settings => settings with { Sync = settings.Sync with { SendsClipboard = false } });
        b.Copy("一样的");
        await b.Until("处理完自己的复制", me => me.Records.Count == 1);
        a.Copy("一样的");
        await b.Until("收到后记进历史", me => me.Records[0].SourceName == "甲 · 记事本");
        Assert.Equal(0, b.Read(me => me.Clipboard.ReceivedCount));
        Assert.Equal(0, a.Read(me => me.Clipboard.ReceivedCount));

        a.Copy("不一样的");
        await b.ReceivedTextAsync("不一样的");
    }

    [Fact]
    public async Task PausedMonitoringNeitherSendsNorRecords()
    {
        var (a, b) = await SyncDesktop.PairAsync(_bench);
        b.Settings.Update(settings => settings with { IsMonitoringPaused = true });
        b.Copy("暂停时复制的");
        a.Copy("来自甲");
        await b.ReceivedTextAsync("来自甲");
        await Task.Delay(200);
        Assert.Empty(b.Records);
        Assert.Equal(0, a.Read(me => me.Clipboard.ReceivedCount));
    }

    [Fact]
    public async Task TurningSyncOffDisconnects()
    {
        var (a, b) = await SyncDesktop.PairAsync(_bench);
        a.Settings.Update(settings => settings with { Sync = settings.Sync with { IsEnabled = false } });
        await a.Until("停止", me => !me.Controller.Status.IsRunning);
        await b.Until("对方离线", me => me.Controller.Status.Devices.All(device => device.Connection == SyncConnection.Offline));
        Assert.False(a.Read(me => me.Clipboard.ReadsFormats));
        a.Settings.Update(settings => settings with { Sync = settings.Sync with { IsEnabled = true } });
        await a.Until("重新连上", me => me.Controller.Status.Devices.Any(device => device.Connection != SyncConnection.Offline));
        a.Copy("又能用了");
        await b.ReceivedTextAsync("又能用了");
    }

    [Fact]
    public async Task NothingHappensUntilSyncIsUsed()
    {
        var desktop = _bench.Desktop("没用过同步");
        desktop.Do(me => me.Controller.Start());
        desktop.Copy("只在本机");
        await desktop.Until("记进历史", me => me.Records.Count == 1);
        Assert.Equal(0, desktop.OpenCount);
        Assert.False(Directory.Exists(desktop.Directory));
        Assert.False(desktop.Read(me => me.Clipboard.ReadsFormats));
    }

    [Fact]
    public async Task UnreadableSecretsAreReportedAndRetried()
    {
        var secrets = new FailingSecrets();
        var desktop = _bench.Desktop("密钥读不出来", secrets);
        desktop.Do(me => me.Controller.CreateSpace());
        await desktop.Until("说明原因", me => me.Controller.Failure == "读不出来");
        secrets.IsBroken = false;
        desktop.Do(me => me.Controller.CreateSpace());
        await desktop.Until("再试一次就好了", me => me.Controller is { Failure: null, Status.IsConfigured: true });
    }

    [Fact]
    public async Task UnsendableCopiesAreExplained()
    {
        var (a, b) = await SyncDesktop.PairAsync(_bench);
        var folder = _bench.NewFolder();
        for (var index = 0; index <= SyncProtocol.MaximumFileItems; index++) await File.WriteAllTextAsync(Path.Combine(folder, $"{index}"), "");
        a.Copy(new ClipboardPayload.Files([folder]));
        // 英文界面写成 2,000，只比数字。
        await a.Until("说明太多", me => me.Controller.Hud.Messages.Any(message =>
            string.Concat((message.Detail ?? "").Where(char.IsDigit)) == $"{SyncProtocol.MaximumFileItems}"));
        a.Copy("之后的照常");
        await b.ReceivedTextAsync("之后的照常");
    }

    [Fact]
    public async Task JpegBecomesPng()
    {
        var content = new SyncClipContent { Kind = SyncClipKind.Image, Image = new SyncImage("image/jpeg", [0xFF, 0xD8, 1]) };
        ISyncPlatform platform = _bench.Desktop("甲");
        var payload = await ClipboardSyncContent.IncomingAsync(content, platform.ToPngAsync);
        Assert.Equal(TestData.Png(30, 20, 0xD8), Assert.IsType<ClipboardPayload.Image>(payload).Png);
        Assert.Null(await ClipboardSyncContent.IncomingAsync(content with { Image = new SyncImage("image/webp", [1]) }, platform.ToPngAsync));
    }

    private sealed class FailingSecrets : ISyncSecretStore
    {
        private readonly SyncMemorySecrets _memory = new();

        public bool IsBroken { get; set; } = true;

        public byte[]? Read() => IsBroken ? throw new IOException("读不出来") : _memory.Read();
        public void Write(byte[] data) => _memory.Write(data);
    }
}
