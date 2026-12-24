using PastePlus.Sync;

namespace PastePlus.Tests;

/// <summary>取大内容的快慢，以及来源那边把内容留多久。两端规则一致，数字对照 mac 的 SyncBehaviorTests。</summary>
public class SyncPacingTests
{
    [Fact]
    public void FetchingAdaptsToTheLine()
    {
        var queue = new SyncFetchQueue();
        Assert.Equal(1, queue.Window);
        Fetch(20, taking: 0.1);
        Assert.Equal(16, queue.Window);
        // 不快不慢，保持原样。
        Fetch(5, taking: 3);
        Assert.Equal(16, queue.Window);
        Fetch(20, taking: 100);
        Assert.Equal((1, 0), (queue.Window, queue.Count));

        void Fetch(int count, double taking)
        {
            for (var index = 0; index < count; index++)
            {
                queue.Ask("a", index, now: 0);
                Assert.Equal(("a", index), queue.Next);
                queue.Arrived("a", index, now: taking);
            }
        }
    }

    [Fact]
    public void SpeedFollowsTheLine()
    {
        // 一秒 10 KB。
        var pace = new SyncTransferPace();
        Note(0, 3);
        Assert.Null(pace.BytesPerSecond(2));
        Note(3, 51, bytes: 30_000);
        Assert.Equal(10_000, pace.BytesPerSecond(50));
        // 一直没有数据进来，速度要跟着降。
        Assert.Equal(5_000, pace.BytesPerSecond(100));
        // 断开很久以后接着传，不能把中间等的时间也算进去。
        Note(3000, 3011, bytes: 500_000);
        Assert.Equal(10_000, pace.BytesPerSecond(3010));

        void Note(int from, int to, long bytes = 0)
        {
            for (var second = from; second < to; second++) pace.Note(bytes + (second - from) * 10_000, second);
        }
    }

    /// <summary>来源那边要留着还没被取走的内容，又不能一直占着内存。</summary>
    [Fact]
    public void UnfinishedContentIsKept()
    {
        var store = new SyncOutgoingStore();
        var number = 0;
        // 视频还没传完，用户又复制了很多小内容和几张截图。
        var movie = Add("视频", 900, isFile: true)!;
        var picture = Add("截图", 30)!;
        for (var index = 0; index < 20; index++) Add($"文字 {index}");
        Assert.Equal([.. new[] { "视频", "截图" }, .. Enumerable.Range(12, 8).Select(index => $"文字 {index}")], Names());
        // 大图占内存，一共只留 64 MB，但最后一份总是留着。
        Add("第二张", 30);
        Add("第三张", 30);
        Assert.Equal(["视频", "第二张", "第三张"], Names().Where(name => !name.StartsWith("文字")));
        Add("很大的图", 70);
        Assert.Equal(["视频", "很大的图"], Names().Where(name => !name.StartsWith("文字")));
        Assert.Null(store.Blob(picture.Id));
        Assert.NotNull(store.Blob(movie.Id));
        for (var index = 0; index < 40; index++) Add($"文件 {index}", 1, isFile: true);
        Assert.Equal(32, Names().Count(name => name.StartsWith("文件")));
        Assert.Null(store.Blob(movie.Id));

        // 都取完的一分钟后放掉，还有设备没取完的继续留着。
        store = new SyncOutgoingStore();
        var (first, second) = (Add("取完了", 1)!, Add("还在取", 1)!);
        Add("最后一份");
        foreach (var device in new[] { "bb", "cc" })
        {
            for (var index = 0; index < first.ChunkCount; index++)
            {
                Assert.Equal(index + 1 == first.ChunkCount ? "取完了" : null, store.Served(first, index, device, now: 100));
            }
        }
        store.Expire(now: 159);
        Assert.Equal(["取完了", "还在取", "最后一份"], Names());
        store.Expire(now: 161);
        Assert.Equal(["还在取", "最后一份"], Names());
        // 慢慢地取，每一块都隔了很久，也不能中途放掉。
        for (var index = 0; index < second.ChunkCount; index++)
        {
            Assert.Equal("还在取", Names().First());
            store.Served(second, index, "bb", now: 500 * (index + 1));
            store.Expire(now: 500 * (index + 1) + 499);
        }
        store.Expire(now: 5000);
        Assert.Equal(["最后一份"], Names());

        IEnumerable<string> Names() => store.Entries.Select(entry => entry.Event.Fingerprint);

        // 不给大小时，是一段随消息发出去的文字；文件只记路径，不占内存。
        SyncBlobReference? Add(string name, int? megabytes = null, bool isFile = false)
        {
            var blob = megabytes is { } size ? SyncBlobReference.Create((long)size << 20) : null;
            store.Add(new SyncOutgoingStore.Entry(
                new SyncClipEvent(new SyncTimestamp(++number, 0, "aa"), name, [], new SyncClipSource()), [], sentAt: 0,
                blob is null ? [] : [isFile ? new SyncOutgoingBlob(blob, null, new SyncFileManifest([])) : new SyncOutgoingBlob(blob, new byte[blob.Size], null)],
                ["bb", "cc"]));
            return blob;
        }
    }
}
