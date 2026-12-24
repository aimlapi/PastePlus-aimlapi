using System.Security.Cryptography;
using PastePlus.Native.Capture;
using PastePlus.Native.Clipboard;
using PastePlus.Native.Sync;
using PastePlus.Native.Windowing;
using PastePlus.Sync;

/// <summary>跨设备同步用到的系统接口：加密保存密钥、给图片算指纹、在局域网里广播和寻找。</summary>
internal static class SyncChecks
{
    public static async Task RunAsync(string directory, Action<bool, string> require)
    {
        var file = Path.Combine(directory, "sync", "sync-secrets.bin");
        var store = new ProtectedSecretStore(file);
        require(store.Read() is null, "Sync keys are missing before the first save");
        var keys = RandomNumberGenerator.GetBytes(6000);
        store.Write(keys);
        store.Write(keys); // 第二次是替换已有的文件
        require(store.Read() is { } saved && saved.AsSpan().SequenceEqual(keys), "Sync keys survive a round trip");
        require(File.ReadAllBytes(file).AsSpan().IndexOf(keys.AsSpan(0, 16)) < 0, "Sync keys are encrypted on disk");
        CheckDamagedKeys(file, store, require);

        // 左边不透明，右边半透明。指纹按 RGBA 的顺序算，颜色已经乘过透明度，两端才对得上。
        var png = await PixelImages.EncodeAsync([30, 20, 10, 255, 0, 0, 255, 51], 2, 1);
        using (var foreground = new ForegroundWatcher())
        {
            var fingerprint = new WindowsSyncPlatform(foreground).Fingerprint(new SyncImage("image/png", png));
            require(fingerprint == SyncFingerprint.Pixels(2, 1, [10, 20, 30, 255, 51, 0, 0, 51]), $"Image fingerprint uses premultiplied RGBA ({fingerprint})");
        }

        CheckOwnWrites(require);
        await FindItselfAsync();
    }

    /// <summary>写完剪贴板，系统会补上别的格式，序号又变大。自己写的内容不能因此当成一次新的复制。</summary>
    private static void CheckOwnWrites(Action<bool, string> require)
    {
        using var window = new MessageWindow();
        using var clipboard = new WindowsClipboard(window);
        var before = clipboard.Sequence;
        clipboard.WriteText("PastePlus");
        require(clipboard.Sequence != before && clipboard.Sequence == clipboard.SeenSequence,
            $"Own clipboard writes do not count as new copies ({before}, {clipboard.SeenSequence}, {clipboard.Sequence})");
    }

    /// <summary>再也解不开的钥匙要当作没有保存过，否则每次启动都出错，同步再也打不开。系统返回什么错误取决于坏在哪里，所以每种都试。</summary>
    private static void CheckDamagedKeys(string file, ProtectedSecretStore store, Action<bool, string> require)
    {
        const int MasterKeyId = 24; // DPAPI 数据里主密钥编号的位置；改掉它，等于换了一台电脑或一个用户
        var good = File.ReadAllBytes(file);
        (string What, byte[] Bytes)[] damaged =
        [
            ("a few bytes", [1, 2, 3]), ("all zeros", new byte[good.Length]), ("cut in half", good[..(good.Length / 2)]),
            ("changed in the middle", Changed(good, good.Length / 2)), ("changed at the end", Changed(good, good.Length - 1)),
            ("from another computer", Changed(good, MasterKeyId)),
        ];
        List<string> problems = [];
        foreach (var (what, bytes) in damaged)
        {
            File.WriteAllBytes(file, bytes);
            try
            {
                if (store.Read() is not null) problems.Add($"{what}: still readable");
            }
            catch (IOException error)
            {
                problems.Add($"{what}: {error.Message}");
            }
        }
        require(problems.Count == 0, $"Damaged sync keys count as missing ({damaged.Length} kinds{string.Concat(problems.Select(problem => "; " + problem))})");
    }

    private static byte[] Changed(byte[] good, int position)
    {
        var bytes = (byte[])good.Clone();
        bytes[position] ^= 0x55;
        return bytes;
    }

    /// <summary>自己广播、自己寻找。runner 的网络不一定支持组播，所以找不到只作说明，不算失败；接口用错会直接崩溃。</summary>
    private static async Task FindItselfAsync()
    {
        const string Name = "pp-0c1d2e3f";
        var (speaker, listener) = (new DnsServiceDiscovery(), new DnsServiceDiscovery());
        var heard = new TaskCompletionSource<SyncService>(TaskCreationOptions.RunContinuationsAsynchronously);
        listener.Browse(services =>
        {
            if (services.FirstOrDefault(service => service.Name == Name) is { } found) heard.TrySetResult(found);
        });
        speaker.Advertise(Name, 47823, new Dictionary<string, string> { ["v"] = "1", ["p"] = "e58a9ee585ace5aea4" });
        if (await Task.WhenAny(heard.Task, Task.Delay(8000)) == heard.Task)
        {
            var found = await heard.Task;
            Console.WriteLine($"PASS DNS-SD finds itself: {string.Join(", ", found.Text.Select(item => $"{item.Key}={item.Value}"))}, {found.Endpoints.Count} endpoints");
        }
        else
        {
            Console.WriteLine("NOTE DNS-SD did not find itself on this machine");
        }
        speaker.StopAdvertising();
        listener.StopBrowsing();
        // 等最后几次回调回来。请求的内存要一直有效到那时，回收得太早就会在这里崩溃。
        GC.Collect();
        await Task.Delay(1500);
        GC.Collect();
    }
}
