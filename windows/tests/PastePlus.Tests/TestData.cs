using System.Buffers.Binary;

namespace PastePlus.Tests;

internal static class TestData
{
    /// <summary>只有文件头的“PNG”：足够让 PngInfo 读出宽高，测试里不需要真实像素。</summary>
    public static byte[] Png(int width, int height, byte seed = 0)
    {
        var bytes = new byte[33];
        new byte[] { 0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A }.CopyTo(bytes, 0);
        BinaryPrimitives.WriteInt32BigEndian(bytes.AsSpan(8), 13);
        "IHDR"u8.CopyTo(bytes.AsSpan(12));
        BinaryPrimitives.WriteInt32BigEndian(bytes.AsSpan(16), width);
        BinaryPrimitives.WriteInt32BigEndian(bytes.AsSpan(20), height);
        bytes[^1] = seed; // 让不同测试图片的哈希不同
        return bytes;
    }

    /// <summary>每个测试一个临时目录，测试结束自动删除。</summary>
    public sealed class TempDirectory : IDisposable
    {
        public string Path { get; } = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "pasteplus-tests-" + Guid.NewGuid().ToString("N"));

        public TempDirectory() => Directory.CreateDirectory(Path);

        public string File(string name) => System.IO.Path.Combine(Path, name);

        public void Dispose()
        {
            for (var attempt = 0; ; attempt++)
            {
                try { Directory.Delete(Path, recursive: true); return; }
                catch (Exception error) when (error is IOException or UnauthorizedAccessException)
                {
                    if (attempt >= 3) return;
                    Thread.Sleep(25);
                }
            }
        }
    }
}

/// <summary>可以手动拨动的时钟，用来测试按天数清理和定时备份。</summary>
internal sealed class ManualClock(DateTimeOffset start) : TimeProvider
{
    public DateTimeOffset Now { get; set; } = start;

    public override DateTimeOffset GetUtcNow() => Now;

    public void Advance(TimeSpan by) => Now += by;
}
