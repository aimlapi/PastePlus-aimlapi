using PastePlus.Core.Models;
using PastePlus.Core.Presentation;
using PastePlus.Core.Records;
using PastePlus.Core.Services;
using PastePlus.Sync;

namespace PastePlus.Tests;

public class RecordLabelsTests
{
    [Theory]
    [InlineData("#FF8644", 0xFF, 0x86, 0x44)]
    [InlineData("  #abc ", 0xAA, 0xBB, 0xCC)]
    [InlineData("0x112233", 0x11, 0x22, 0x33)]
    [InlineData("#11223380", 0x11, 0x22, 0x33)]
    [InlineData("rgb(170, 187, 204)", 170, 187, 204)]
    [InlineData("rgba(10,20,30,0.5)", 10, 20, 30)]
    [InlineData("100%, 0%, 50%", 255, 0, 128)]
    [InlineData("300, -5, 12.6", 255, 0, 13)]
    public void ParsesColorValuesLikeMac(string text, int r, int g, int b)
    {
        Assert.Equal(new ColorValue((byte)r, (byte)g, (byte)b), ColorValue.Parse(text));
    }

    [Theory]
    [InlineData("FF8644")]
    [InlineData("#12345")]
    [InlineData("#GGHHII")]
    [InlineData("rgb(1, 2)")]
    [InlineData("1, 2")]
    [InlineData("hello")]
    [InlineData("")]
    public void RejectsNonColors(string text)
    {
        Assert.Null(ColorValue.Parse(text));
    }

    [Fact]
    public void PicksReadableForeground()
    {
        Assert.True(new ColorValue(0xFF, 0xFF, 0xFF).PrefersDarkForeground);
        Assert.False(new ColorValue(0x12, 0x17, 0x22).PrefersDarkForeground);
    }

    [Fact]
    public void LabelsTextLinkImageAndColorCards()
    {
        using var _ = WithResolvedLanguage(PastePlus.Core.Localization.ResolvedAppLanguage.ZhHans);
        var text = Record(ClipboardKind.Text, "你好，世界", text: "你好，世界");
        var color = Record(ClipboardKind.Text, "#FF8644", text: "#FF8644");
        var link = Record(ClipboardKind.Link, "https://akang.store/apps/pasteplus/", url: "https://akang.store/apps/pasteplus/");
        var image = Record(ClipboardKind.Image, "图片 3 KB");

        Assert.Equal(("文本", "5 个字符"), (RecordLabels.KindTitle(text), RecordLabels.Size(text)));
        Assert.Equal("颜色", RecordLabels.KindTitle(color));
        Assert.Equal(("链接", "akang.store"), (RecordLabels.KindTitle(link), RecordLabels.LinkHost(link)));
        Assert.Equal(("图片", "图片"), (RecordLabels.KindTitle(image), RecordLabels.Size(image)));
        Assert.Null(RecordLabels.ColorOf(Record(ClipboardKind.Text, "#FF8644" + new string(' ', 80), text: "#FF8644" + new string(' ', 80))));
    }

    [Fact]
    public void ShowsSourceNameWithoutExeSuffix()
    {
        using var _ = WithResolvedLanguage(PastePlus.Core.Localization.ResolvedAppLanguage.ZhHans);
        Assert.Equal(("Notepad", "Notepad"), Describe(new SourceApp("Notepad.exe", null)));
        Assert.Equal(("Microsoft Edge", "Microsoft Edge"), Describe(new SourceApp("Microsoft Edge", null)));
        Assert.Equal(("未知来源", ""), Describe(new SourceApp(" ", null)));

        static (string, string) Describe(SourceApp source) => (SyncDevices.None.Title(source), SyncDevices.None.Label(source));
    }

    /// <summary>设备改了名字、换了颜色，以前收到的内容也跟着变；已经移除的设备还写着当时的名字，颜色是灰的。</summary>
    [Fact]
    public void SourceFollowsTheDeviceItCameFrom()
    {
        var devices = new SyncDevices(SyncStatus.Empty with
        {
            DeviceId = "pc", DeviceName = "书房 PC",
            Devices = [new SyncDeviceStatus("mac", "新名字", 4, SyncPlatform.Mac, SyncConnection.Lan, null)],
        });
        var (known, removed) = (new SourceDevice("mac", "旧名字"), new SourceDevice("gone", "旧电脑"));
        Assert.Equal(("Notepad", "新名字 · Notepad"), (devices.Title(new("Notepad.exe", null, known)), devices.Label(new("Notepad.exe", null, known))));
        Assert.Equal(("旧电脑", "旧电脑"), (devices.Title(new(null, null, removed)), devices.Label(new(null, null, removed))));
        Assert.Equal((4, 7), (devices.ColorOf(known), devices.ColorOf(removed)));
    }

    private static ClipboardRecord Record(ClipboardKind kind, string preview, string? text = null, string? url = null) => new()
    {
        Kind = kind,
        Preview = preview,
        Text = text,
        UrlString = url,
        ContentHash = preview,
        CreatedAt = DateTimeOffset.UnixEpoch,
    };
}
