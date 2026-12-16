using Microsoft.Data.Sqlite;
using PastePlus.Core.Models;
using PastePlus.Core.Presentation;
using PastePlus.Core.Records;
using PastePlus.Core.Services;
using PastePlus.Core.Settings;
using PastePlus.Core.Storage;

namespace PastePlus.Tests;

public sealed class Wave1OcrAndQueueTests : IDisposable
{
    private readonly TestData.TempDirectory _dir = new();
    private readonly ManualClock _clock = new(new DateTimeOffset(2026, 12, 15, 9, 0, 0, TimeSpan.Zero));

    public void Dispose() => _dir.Dispose();

    [Fact]
    public void Version2DatabaseGainsOcrColumnsAndSearch()
    {
        var dbPath = _dir.File("legacy-v2.sqlite3");
        using (var raw = new SqliteConnection($"Data Source={dbPath};Pooling=False"))
        {
            raw.Open();
            using var cmd = raw.CreateCommand();
            cmd.CommandText = """
                PRAGMA user_version = 2;
                CREATE TABLE metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL);
                CREATE TABLE settings (id INTEGER PRIMARY KEY CHECK(id = 1), payload BLOB NOT NULL, updated_at REAL NOT NULL);
                CREATE TABLE clipboard_records (
                    id TEXT PRIMARY KEY, kind TEXT NOT NULL, preview TEXT NOT NULL, text TEXT, url_string TEXT,
                    image_path TEXT, source_name TEXT, source_bundle TEXT, content_hash TEXT NOT NULL,
                    created_at REAL NOT NULL, last_used_at REAL, text_bytes INTEGER NOT NULL DEFAULT 0,
                    image_bytes INTEGER NOT NULL DEFAULT 0, search_text TEXT NOT NULL DEFAULT '', favorited_at REAL
                );
                CREATE TABLE todos (id TEXT PRIMARY KEY, title TEXT NOT NULL, detail TEXT NOT NULL, is_completed INTEGER NOT NULL, category_path TEXT NOT NULL, external_link TEXT, priority TEXT NOT NULL, due_date REAL, source_record_id TEXT, created_at REAL NOT NULL);
                CREATE TABLE qr_codes (id TEXT PRIMARY KEY, content TEXT NOT NULL, image_path TEXT NOT NULL, source_record_id TEXT, created_at REAL NOT NULL);
                CREATE TABLE clipboard_groups (id TEXT PRIMARY KEY, name TEXT NOT NULL, color_index INTEGER NOT NULL, created_at REAL NOT NULL, updated_at REAL NOT NULL);
                CREATE TABLE clipboard_group_members (group_id TEXT NOT NULL REFERENCES clipboard_groups(id) ON DELETE CASCADE, record_id TEXT NOT NULL REFERENCES clipboard_records(id) ON DELETE CASCADE, added_at REAL NOT NULL, PRIMARY KEY (group_id, record_id));
                """;
            cmd.ExecuteNonQuery();
        }

        var images = new ImageFileStore(_dir.File("Images"));
        using var store = HistoryStore.Open(dbPath, images, _clock);

        var png = TestData.Png(10, 10, 7);
        var record = ClipboardRecordFactory.Create(new ClipboardPayload.Image(png), ClipboardHistoryLimits.Default, _clock.GetUtcNow());
        var persisted = store.Upsert(record, ClipboardHistoryLimits.Default, imageBytes: png);
        Assert.NotNull(persisted);

        Assert.Single(store.FetchUnindexedImages(10));
        store.UpdateImageOcrText(record.Id, "Build Pipeline Timeout 504", _clock.GetUtcNow().AddMinutes(1));
        Assert.Empty(store.FetchUnindexedImages(10));

        var hit = store.Query(new HistoryQuery(Text: "Timeout 504"));
        Assert.Single(hit.Records);
        Assert.Equal("Build Pipeline Timeout 504", hit.Records[0].OcrText);
        Assert.Equal(0, store.Usage().TextBytes);
    }

    [Fact]
    public void OcrColumnsKeepSchemaVersionReadableByOlderBuilds()
    {
        var dbPath = _dir.File("schema.sqlite3");
        var images = new ImageFileStore(_dir.File("Images"));
        long UserVersion()
        {
            using var connection = new SqliteConnection($"Data Source={dbPath};Pooling=False");
            connection.Open();
            using var command = connection.CreateCommand();
            command.CommandText = "PRAGMA user_version";
            return (long)command.ExecuteScalar()!;
        }
        void SetUserVersion(int value)
        {
            using var connection = new SqliteConnection($"Data Source={dbPath};Pooling=False");
            connection.Open();
            using var command = connection.CreateCommand();
            command.CommandText = $"PRAGMA user_version = {value}";
            command.ExecuteNonQuery();
        }

        // 新增的 OCR 列可空、只增不改，不升版本号，0.26.2 及更早的版本仍能打开同一个库。
        using (HistoryStore.Open(dbPath, images, _clock)) { }
        Assert.Equal(2L, UserVersion());

        // 未发布的开发版写过 3：能打开，并写回 2。
        SetUserVersion(3);
        using (HistoryStore.Open(dbPath, images, _clock)) { }
        Assert.Equal(2L, UserVersion());

        // 真正更新的版本仍然拒绝打开。
        SetUserVersion(4);
        Assert.Throws<NotSupportedException>(() => HistoryStore.Open(dbPath, images, _clock).Dispose());
    }

    [Fact]
    public void SettingsCodecRoundTripsWave1FieldsWithDefaults()
    {
        var legacy = SettingsCodec.Decode(SettingsCodec.Parse("""{"schemaVersion":1}"""u8.ToArray()));
        Assert.False(legacy.IndexClipboardImagesWithOcr);
        Assert.Equal(HotKey.Unset, legacy.PasteQueueNextHotKey);

        var customKey = new HotKey(0x51, HotKey.ModControl | HotKey.ModAlt);
        var custom = new AppSettings
        {
            IndexClipboardImagesWithOcr = true,
            PasteQueueNextHotKey = customKey,
        };
        var encoded = SettingsCodec.Parse(SettingsCodec.Encode(custom));
        Assert.Equal(1, encoded["schemaVersion"]!.GetValue<int>());
        Assert.True(encoded["indexClipboardImagesWithOCR"]!.GetValue<bool>());
        var decoded = SettingsCodec.Decode(encoded);
        Assert.True(decoded.IndexClipboardImagesWithOcr);
        Assert.Equal(customKey, decoded.PasteQueueNextHotKey);
    }

    [Fact]
    public void TextTransformsAndPasteQueueMatchMacBehavior()
    {
        var cleaned = ClipboardTextTransforms.Apply(
            ClipboardTextTransformKind.CleanTrackingUrl,
            "https://example.com/p?a=1&utm_medium=social&fbclid=xyz#top");
        Assert.Equal("https://example.com/p?a=1#top", cleaned?.Output);
        // 其余参数保持原始编码：%2B 不能变成 +（服务器会当成空格）。
        var encodedPlus = ClipboardTextTransforms.Apply(
            ClipboardTextTransformKind.CleanTrackingUrl,
            "https://example.com/s?q=c%2B%2B&utm_medium=y");
        Assert.Equal("https://example.com/s?q=c%2B%2B", encodedPlus?.Output);

        var redacted = ClipboardTextTransforms.Apply(
            ClipboardTextTransformKind.RedactSecrets,
            "api_key=sk-proj1234567890abcdef");
        Assert.NotNull(redacted);
        Assert.Contains("<REDACTED>", redacted!.Output);
        Assert.DoesNotContain("sk-proj1234567890abcdef", redacted.Output);

        var ts = ClipboardTextTransforms.Apply(ClipboardTextTransformKind.ConvertTimestamp, "1700000000");
        Assert.Contains("2023-11-14T22:13:20Z", ts?.Output);
        var iso = ClipboardTextTransforms.Apply(ClipboardTextTransformKind.ConvertTimestamp, "2023-11-14T22:13:20Z");
        Assert.Equal("1700000000", iso?.Output);

        var pretty = ClipboardTextTransforms.Apply(ClipboardTextTransformKind.FormatJson, """{"b":1,"a":[2,3]}""");
        var mini = ClipboardTextTransforms.Apply(ClipboardTextTransformKind.MinifyJson, pretty!.Output);
        Assert.Equal("""{"a":[2,3],"b":1}""", mini?.Output);

        var hugeJson = "[" + string.Concat(Enumerable.Repeat("1,", ClipboardTextTransforms.MaximumMenuSourceBytes / 2)) + "1]";
        var hugeRecord = new ClipboardRecord { Id = Guid.NewGuid(), Kind = ClipboardKind.Text, Preview = "[", Text = hugeJson, ContentHash = "huge", CreatedAt = _clock.GetUtcNow() };
        Assert.Empty(ClipboardTextTransforms.AvailableTransforms(hugeRecord));
        var smallRecord = hugeRecord with { Text = "[1, 2]", ContentHash = "small" };
        Assert.Contains(ClipboardTextTransformKind.FormatJson, ClipboardTextTransforms.AvailableTransforms(smallRecord));

        var joined = ClipboardTextTransforms.Apply(ClipboardTextTransformKind.JoinLines, "第一行\n第二行\n\nhello\nworld");
        Assert.Equal("第一行第二行\n\nhello world", joined?.Output);

        var r1 = new ClipboardRecord { Id = Guid.NewGuid(), Kind = ClipboardKind.Text, Preview = "1", ContentHash = "1", CreatedAt = _clock.GetUtcNow() };
        var r2 = new ClipboardRecord { Id = Guid.NewGuid(), Kind = ClipboardKind.Text, Preview = "2", ContentHash = "2", CreatedAt = _clock.GetUtcNow() };
        var r3 = new ClipboardRecord { Id = Guid.NewGuid(), Kind = ClipboardKind.Text, Preview = "3", ContentHash = "3", CreatedAt = _clock.GetUtcNow() };
        var queue = new PasteQueueState();
        queue.Enqueue([r1, r2, r3], PasteQueueOrder.Fifo);
        Assert.Equal(r1.Id, queue.Advance()?.Id);
        queue.ToggleOrder();
        Assert.Equal(PasteQueueOrder.Lifo, queue.Order);
        // 切换顺序不重置进度：仍是「2 / 3」（与 mac 一致）。
        Assert.Equal(1, queue.Cursor);
        Assert.Equal(r3.Id, queue.Advance()?.Id);
        Assert.Equal(r2.Id, queue.Advance()?.Id);
        Assert.False(queue.IsActive);
    }
}
