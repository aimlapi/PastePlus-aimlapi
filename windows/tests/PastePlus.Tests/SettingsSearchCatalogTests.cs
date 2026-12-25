using PastePlus.Core.Localization;
using PastePlus.Core.Settings;

namespace PastePlus.Tests;

public class SettingsSearchCatalogTests
{
    private static readonly string[] ExpectedSectionIds =
    [
        "general",
        "theme",
        "hotkeys",
        "panels",
        "storage",
        "sync",
        "screenshot",
        "recording",
        "agents",
        "support",
    ];

    [Theory]
    [InlineData(ResolvedAppLanguage.ZhHans)]
    [InlineData(ResolvedAppLanguage.ZhHant)]
    [InlineData(ResolvedAppLanguage.En)]
    public void CatalogCoversAllWindowsSectionsWithValidMetadata(ResolvedAppLanguage language)
    {
        using var _ = AppLocalization.WithResolvedLanguage(language);
        var entries = SettingsSearchCatalog.Entries;

        Assert.NotEmpty(entries);
        var sectionIds = entries.Select(e => e.SectionId).Distinct(StringComparer.Ordinal).ToHashSet(StringComparer.Ordinal);
        foreach (var expected in ExpectedSectionIds)
        {
            Assert.Contains(expected, sectionIds);
        }

        Assert.All(entries, entry =>
        {
            Assert.False(string.IsNullOrWhiteSpace(entry.Id));
            Assert.False(string.IsNullOrWhiteSpace(entry.SectionId));
            Assert.False(string.IsNullOrWhiteSpace(entry.SectionTitle));
            Assert.False(string.IsNullOrWhiteSpace(entry.GroupTitle));
            Assert.False(string.IsNullOrWhiteSpace(entry.Title));
            Assert.False(string.IsNullOrWhiteSpace(entry.Summary));
            Assert.False(string.IsNullOrWhiteSpace(entry.Keywords));
        });
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("   \t  ")]
    public void SearchReturnsEmptyForBlankQueries(string? query)
    {
        Assert.Empty(SettingsSearchCatalog.Search(query));
    }

    [Theory]
    [InlineData("PP-OCRv6", "screenshot")]
    [InlineData("ollama", "agents")]
    [InlineData("claude 引擎", "agents")]
    [InlineData("发送 ai", "agents")]
    [InlineData("OCR translation", "screenshot")]
    [InlineData("翻译 密钥", "screenshot")]
    [InlineData("毛玻璃 透明度", "theme")]
    [InlineData("opacity frosted", "theme")]
    [InlineData("disk budget", "storage")]
    [InlineData("自动运镜", "recording")]
    [InlineData("click through", "hotkeys")]
    [InlineData("翻译 快捷键", "hotkeys")]
    [InlineData("translate shortcut", "hotkeys")]
    [InlineData("录屏 快捷键", "hotkeys")]
    [InlineData("record shortcut", "hotkeys")]
    [InlineData("diagnostics log", "support")]
    [InlineData("beta update", "support")]
    [InlineData("检查 更新", "support")]
    [InlineData("暂停 监听", "storage")]
    [InlineData("图片文字 索引", "storage")]
    [InlineData("录屏 保存位置", "recording")]
    [InlineData("recording fps", "recording")]
    [InlineData("晾衣杆 软硬度", "panels")]
    [InlineData("待办 右侧", "panels")]
    [InlineData("jpeg format", "general")]
    [InlineData("win+v", "hotkeys")]
    [InlineData("历史标签 排序", "panels")]
    [InlineData("歷史標籤 排序", "panels")]
    [InlineData("繁體", "general")]
    [InlineData("自動運鏡", "recording")]
    [InlineData("翻譯 金鑰", "screenshot")]
    [InlineData("markdown export", "general")]
    [InlineData("同步 剪贴板", "sync")]
    [InlineData("tailscale", "sync")]
    [InlineData("局域网", "sync")]
    [InlineData("恢复码", "sync")]
    [InlineData("pair device", "sync")]
    public void SearchMatchesMultiTokenCaseInsensitiveAcrossLanguages(string query, string expectedSectionId)
    {
        using (AppLocalization.WithResolvedLanguage(ResolvedAppLanguage.ZhHans))
        {
            var zhResults = SettingsSearchCatalog.Search(query);
            Assert.Contains(zhResults, entry => entry.SectionId == expectedSectionId);
        }

        using (AppLocalization.WithResolvedLanguage(ResolvedAppLanguage.ZhHant))
        {
            var zhHantResults = SettingsSearchCatalog.Search(query);
            Assert.Contains(zhHantResults, entry => entry.SectionId == expectedSectionId);
        }

        using (AppLocalization.WithResolvedLanguage(ResolvedAppLanguage.En))
        {
            var enResults = SettingsSearchCatalog.Search(query);
            Assert.Contains(enResults, entry => entry.SectionId == expectedSectionId);
        }
    }

    [Fact]
    public void SearchRequiresAllTokensToMatch()
    {
        using var _ = AppLocalization.WithResolvedLanguage(ResolvedAppLanguage.En);
        Assert.NotEmpty(SettingsSearchCatalog.Search("opacity"));
        Assert.Empty(SettingsSearchCatalog.Search("opacity nonexistent_xyz_token"));
    }

    [Fact]
    public void SearchEntriesCarryExpectedExpansionFlagsAndTargetIds()
    {
        using var _ = AppLocalization.WithResolvedLanguage(ResolvedAppLanguage.En);
        var entries = SettingsSearchCatalog.Entries;

        var soundEvents = Assert.Single(entries, e => e.Id == "gen.sound_events");
        Assert.True(soundEvents.ExpandSoundEvents);
        Assert.False(soundEvents.ExpandAdvanced);
        Assert.Equal("sound_events", soundEvents.TargetId);

        var historyTabs = Assert.Single(entries, e => e.Id == "pan.history_tabs");
        Assert.False(historyTabs.ExpandAdvanced);
        Assert.True(historyTabs.ExpandHistoryTabs);
        Assert.Equal("history_tabs", historyTabs.TargetId);

        var diskBudget = Assert.Single(entries, e => e.Id == "his.budgets");
        Assert.True(diskBudget.ExpandAdvanced);
        Assert.Equal("history_disk_budget", diskBudget.TargetId);

        var backdrop = Assert.Single(entries, e => e.Id == "app.backdrop");
        Assert.False(backdrop.ExpandAdvanced);
        Assert.Equal("panel_backdrop", backdrop.TargetId);
    }

    [Fact]
    public void LanguageEntryPreservesEndonymsInTraditionalChinese()
    {
        using var _ = AppLocalization.WithResolvedLanguage(ResolvedAppLanguage.ZhHant);
        var languageEntry = Assert.Single(SettingsSearchCatalog.Entries, e => e.Id == "gen.language");
        Assert.Contains("简体中文", languageEntry.Summary, StringComparison.Ordinal);
        Assert.Contains("繁體中文", languageEntry.Summary, StringComparison.Ordinal);
        Assert.Contains("跟隨系統", languageEntry.Summary, StringComparison.Ordinal);
    }
}
