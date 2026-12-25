using Microsoft.Data.Sqlite;
using PastePlus.Core.Models;
using PastePlus.Core.Records;
using PastePlus.Core.Settings;
using PastePlus.Core.Storage;

namespace PastePlus.Tests;

public sealed class HistoryStoreTests : IDisposable
{
    private readonly TestData.TempDirectory _dir = new();
    private readonly ManualClock _clock = new(new DateTimeOffset(2026, 11, 2, 8, 0, 0, TimeSpan.Zero));
    private readonly ImageFileStore _images;
    private readonly HistoryStore _store;

    public HistoryStoreTests()
    {
        _images = new ImageFileStore(_dir.File("Images"));
        _store = HistoryStore.Open(_dir.File("database.sqlite3"), _images, _clock);
    }

    public void Dispose()
    {
        _store.Dispose();
        _dir.Dispose();
    }

    private ClipboardRecord Text(string text) =>
        ClipboardRecordFactory.Create(new ClipboardPayload.Text(text), ClipboardHistoryLimits.Default, _clock.GetUtcNow());

    private ClipboardRecord Image(byte seed)
    {
        var png = TestData.Png(10, 10, seed);
        var record = ClipboardRecordFactory.Create(new ClipboardPayload.Image(png), ClipboardHistoryLimits.Default, _clock.GetUtcNow());
        _images.Write(record.ImagePath!, png);
        return record;
    }

    [Fact]
    public void SchemaMatchesMacVersion2()
    {
        using var connection = new SqliteConnection($"Data Source={_store.DatabasePath};Pooling=False");
        connection.Open();
        using var command = connection.CreateCommand();
        command.CommandText = "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name";
        using var reader = command.ExecuteReader();
        var tables = new List<string>();
        while (reader.Read()) tables.Add(reader.GetString(0));

        Assert.Equal(["clipboard_group_members", "clipboard_groups", "clipboard_records", "metadata", "qr_codes", "settings", "todos"], tables);

        using var version = connection.CreateCommand();
        version.CommandText = "PRAGMA user_version";
        Assert.Equal(2L, version.ExecuteScalar());
    }

    [Fact]
    public void DuplicateContentMovesToTopAndKeepsIdentity()
    {
        var first = Text("hello");
        _store.Upsert(first, ClipboardHistoryLimits.Default);
        _store.SetFavorite(first.Id, _clock.GetUtcNow());
        _clock.Advance(TimeSpan.FromMinutes(1));
        _store.Upsert(Text("other"), ClipboardHistoryLimits.Default);
        _clock.Advance(TimeSpan.FromMinutes(1));

        _store.Upsert(Text("hello"), ClipboardHistoryLimits.Default);

        var page = _store.Query(new HistoryQuery());
        Assert.Equal(2, page.TotalCount);
        Assert.Equal(first.Id, page.Records[0].Id);
        Assert.True(page.Records[0].IsFavorite);
    }

    [Fact]
    public void DuplicateContentKeepsAKnownSourceAndTheLatestTime()
    {
        var received = new SourceApp("微信", "com.tencent.xinWeChat", new SourceDevice("a1b2", "MacBook Air"));
        Assert.Equal(received, Copy(10, received).Source);
        Assert.Equal("MacBook Air · 微信", received.Label);
        // 设备名和应用名都能搜到。
        foreach (var text in new[] { "macbook", "微信" }) Assert.Single(_store.Query(new HistoryQuery(Text: text)).Records);
        Assert.Empty(_store.Query(new HistoryQuery(Text: "别的电脑")).Records);
        // 同一份内容又被别的工具写进剪贴板一次，这时在用的是 PastePlus 自己，看不出来源。
        var unknown = Copy(20, new SourceApp(null, null));
        Assert.Equal((received, Time(20)), (unknown.Source, unknown.CreatedAt));
        // 传完的内容按复制的时间入库。这期间又复制过同一份的话，不能把它往回挪。
        var notepad = new SourceApp("记事本", @"C:\Windows\notepad.exe");
        var late = Copy(5, notepad);
        Assert.Equal((notepad, Time(20)), (late.Source, late.CreatedAt));
        // 知道来源时整个换掉，不能留着上一个应用或上一台设备。
        var unnamed = new SourceApp(null, null, new SourceDevice("c3d4", "书房 PC"));
        Assert.Equal(unnamed, Copy(30, unnamed).Source);

        DateTimeOffset Time(int seconds) => _clock.Now.AddSeconds(seconds);
        ClipboardRecord Copy(int seconds, SourceApp source)
        {
            _store.Upsert(Text("同一份") with { Source = source, CreatedAt = Time(seconds) }, ClipboardHistoryLimits.Default);
            return Assert.Single(_store.Query(new HistoryQuery()).Records);
        }
    }

    [Fact]
    public void UpsertReturnsCanonicalRecordAndFindByIdTracksLifecycle()
    {
        var first = Text("pin-dedup");
        var inserted = _store.Upsert(first, ClipboardHistoryLimits.Default);
        Assert.NotNull(inserted);
        Assert.Equal(first.Id, inserted!.Id);
        Assert.False(inserted.IsFavorite);
        Assert.Equal(inserted, _store.FindById(first.Id));
        Assert.Null(_store.FindById(Guid.NewGuid()));

        var starredAt = _clock.GetUtcNow();
        _store.SetFavorite(first.Id, starredAt);
        var group = new ClipboardGroup { Id = Guid.NewGuid(), Name = "工作", ColorIndex = 0, CreatedAt = starredAt, UpdatedAt = starredAt };
        _store.CreateGroup(group, [first.Id]);

        _clock.Advance(TimeSpan.FromMinutes(2));
        var duplicate = Text("pin-dedup");
        Assert.NotEqual(first.Id, duplicate.Id);

        var canonical = _store.Upsert(duplicate, ClipboardHistoryLimits.Default);
        Assert.NotNull(canonical);
        Assert.Equal(first.Id, canonical!.Id);
        Assert.True(canonical.IsFavorite);
        Assert.Equal(_clock.GetUtcNow(), canonical.CreatedAt);
        Assert.Equal(canonical, _store.FindById(first.Id));
        Assert.Null(_store.FindById(duplicate.Id));

        _store.Delete(first.Id);
        Assert.Null(_store.FindById(first.Id));
    }

    [Fact]
    public void FiltersByKind()
    {
        _store.Upsert(Text("plain"), ClipboardHistoryLimits.Default);
        _store.Upsert(Text("https://example.com"), ClipboardHistoryLimits.Default);
        _store.Upsert(Image(1), ClipboardHistoryLimits.Default);

        Assert.Equal(3, _store.Query(new HistoryQuery()).TotalCount);
        Assert.Equal(2, _store.Query(new HistoryQuery(Filter: HistoryFilter.TextAndLink)).TotalCount);
        Assert.Equal(1, _store.Query(new HistoryQuery(Filter: HistoryFilter.Image)).TotalCount);
    }

    [Fact]
    public void FuzzySearchRanksExactMatchFirst()
    {
        _store.Upsert(Text("a big cat"), ClipboardHistoryLimits.Default);
        _clock.Advance(TimeSpan.FromSeconds(1));
        _store.Upsert(Text("bigcat"), ClipboardHistoryLimits.Default);
        _clock.Advance(TimeSpan.FromSeconds(1));
        _store.Upsert(Text("b-i-g-c-a-t"), ClipboardHistoryLimits.Default);
        _clock.Advance(TimeSpan.FromSeconds(1));
        _store.Upsert(Text("dog"), ClipboardHistoryLimits.Default);

        var page = _store.Query(new HistoryQuery(Text: "Big Cat"));

        // 归一化后 "bigcat"：完整命中 → 连续命中（a big cat 去空格后包含）→ 子序列命中。
        Assert.Equal(["bigcat", "a big cat", "b-i-g-c-a-t"], page.Records.Select(r => r.Text));
    }

    [Fact]
    public void FuzzySearchListsSourceAppMatchesAfterContentMatches()
    {
        _store.Upsert(ClipboardRecordFactory.Create(new ClipboardPayload.Text("xyz"), ClipboardHistoryLimits.Default, _clock.GetUtcNow(),
            new SourceApp("Google Chrome", @"C:\Chrome\chrome.exe")), ClipboardHistoryLimits.Default);
        _clock.Advance(TimeSpan.FromSeconds(1));
        _store.Upsert(Text("unrelated"), ClipboardHistoryLimits.Default);
        _clock.Advance(TimeSpan.FromSeconds(1));
        _store.Upsert(Text("old chrome notes"), ClipboardHistoryLimits.Default);

        var page = _store.Query(new HistoryQuery(Text: "Chrome"));

        // 与 mac 一致：先是正文命中，再是来源应用名包含关键词的记录。
        Assert.Equal(["old chrome notes", "xyz"], page.Records.Select(r => r.Text));
        Assert.Equal(2, page.TotalCount);
    }

    [Fact]
    public void FuzzySearchPagesAcrossRankGroups()
    {
        // 新的在前：子序列命中 3 条、连续命中 2 条、完整命中 1 条，按组排序后分页。
        foreach (var text in new[] { "c-a-t 1", "c-a-t 2", "c-a-t 3", "my cat 1", "my cat 2", "cat" })
        {
            _store.Upsert(Text(text), ClipboardHistoryLimits.Default);
            _clock.Advance(TimeSpan.FromSeconds(1));
        }

        var first = _store.Query(new HistoryQuery(Text: "cat", Limit: 4));
        var second = _store.Query(new HistoryQuery(Text: "cat", Offset: 4, Limit: 4));

        Assert.Equal(["cat", "my cat 2", "my cat 1", "c-a-t 3"], first.Records.Select(r => r.Text));
        Assert.True(first.HasMore);
        Assert.Equal(6, first.TotalCount);
        Assert.Equal(["c-a-t 2", "c-a-t 1"], second.Records.Select(r => r.Text));
        Assert.False(second.HasMore);
    }

    [Fact]
    public void PagingReportsMore()
    {
        for (var i = 0; i < 5; i++)
        {
            _store.Upsert(Text($"item {i}"), ClipboardHistoryLimits.Default);
            _clock.Advance(TimeSpan.FromSeconds(1));
        }

        var first = _store.Query(new HistoryQuery(Limit: 2));
        var last = _store.Query(new HistoryQuery(Offset: 4, Limit: 2));

        Assert.True(first.HasMore);
        Assert.Equal("item 4", first.Records[0].Text);
        Assert.False(last.HasMore);
        Assert.Single(last.Records);
    }

    [Fact]
    public void DeletingLastReferenceRemovesImageFile()
    {
        var image = Image(7);
        _store.Upsert(image, ClipboardHistoryLimits.Default);
        Assert.True(File.Exists(_images.Resolve(image.ImagePath!)));

        _store.Delete(image.Id);

        Assert.False(File.Exists(_images.Resolve(image.ImagePath!)));
        Assert.Equal(0, _store.Usage().RecordCount);
    }

    [Fact]
    public void ExpiredRecordsAreCleanedOnMaintenance()
    {
        _store.Upsert(Text("old"), ClipboardHistoryLimits.Default);
        _clock.Advance(TimeSpan.FromDays(31));
        _store.Upsert(Text("new"), ClipboardHistoryLimits.Default with { RetentionDays = 0 });

        var result = _store.EnforceBudgets(ClipboardHistoryLimits.Default);

        Assert.Equal(1, result.RecordCount);
        Assert.Equal(["new"], _store.Query(new HistoryQuery()).Records.Select(r => r.Text));
    }

    [Fact]
    public void SettingsPersistAndKeepUnknownKeys()
    {
        // 模拟未来版本写入的设置字段
        using (var connection = new SqliteConnection($"Data Source={_store.DatabasePath};Pooling=False"))
        {
            connection.Open();
            using var command = connection.CreateCommand();
            command.CommandText = "INSERT INTO settings(id, payload, updated_at) VALUES(1, $p, 0)";
            command.Parameters.AddWithValue("$p", """{"futureFeature": 42}"""u8.ToArray());
            command.ExecuteNonQuery();
        }

        var settings = _store.LoadSettings();
        _store.SaveSettings(settings with { IsMonitoringPaused = true });
        _store.Dispose();

        using var reopened = HistoryStore.Open(_store.DatabasePath, _images, _clock);
        Assert.True(reopened.LoadSettings().IsMonitoringPaused);
        using var check = new SqliteConnection($"Data Source={_store.DatabasePath};Pooling=False");
        check.Open();
        using var read = check.CreateCommand();
        read.CommandText = "SELECT payload FROM settings WHERE id = 1";
        var json = System.Text.Encoding.UTF8.GetString((byte[])read.ExecuteScalar()!);
        Assert.Contains("\"futureFeature\":42", json);
    }

    [Fact]
    public void CorruptDatabaseIsRestoredFromBackup()
    {
        _store.Upsert(Text("keep me"), ClipboardHistoryLimits.Default);
        _store.Backup();
        _store.Dispose();
        File.WriteAllText(_store.DatabasePath, "this is not a database");
        File.Delete(_store.DatabasePath + "-wal");

        using var restored = HistoryStore.Open(_store.DatabasePath, _images, _clock);

        Assert.NotNull(restored.RestoredFromBackup);
        Assert.Equal(["keep me"], restored.Query(new HistoryQuery()).Records.Select(r => r.Text));
    }

    [Fact]
    public void PreviewCleanupReportsPrunedCountsAndBytesWithoutMutatingStoreOrFiles()
    {
        var oldImage = Image(11);
        var oldImageFullPath = _images.Resolve(oldImage.ImagePath!);
        _store.Upsert(oldImage, ClipboardHistoryLimits.Default);
        _clock.Advance(TimeSpan.FromDays(10));

        var oldText = Text("old-text-item");
        _store.Upsert(oldText, ClipboardHistoryLimits.Default);
        _clock.Advance(TimeSpan.FromDays(10));

        var favorite = Text("keep-favorite");
        _store.Upsert(favorite, ClipboardHistoryLimits.Default);
        _store.SetFavorite(favorite.Id, _clock.GetUtcNow());
        _clock.Advance(TimeSpan.FromDays(10));

        var newest = Text("newest-item");
        _store.Upsert(newest, ClipboardHistoryLimits.Default);

        var usageBefore = _store.Usage();
        var preview = _store.PreviewCleanup(ClipboardHistoryLimits.Default with { MaximumRecordCount = 1 });

        Assert.Equal(2, preview.RecordCount);
        Assert.True(preview.TextBytes > 0);
        Assert.True(preview.ImageBytes > 0);
        Assert.Equal("记录条数", preview.Reason);

        // 只读预览不得修改数据库记录数或删除磁盘图片。
        Assert.True(File.Exists(oldImageFullPath));
        Assert.Equal(usageBefore, _store.Usage());
        Assert.Equal(4, _store.Query(new HistoryQuery()).TotalCount);
    }

    [Fact]
    public void PreviewCleanupThrowsForInvalidLimits()
    {
        Assert.Throws<ArgumentException>(() =>
            _store.PreviewCleanup(ClipboardHistoryLimits.Default with { MaximumRecordCount = 0 }));
    }
}
