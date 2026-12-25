using PastePlus.Core.Services;

namespace PastePlus.Core.Settings;

public sealed record FeatureBadgeInfo(
    string Id,
    string SectionKey,
    bool IsAdvanced,
    string IntroducedVersion);

/// <summary>
/// 跨平台新功能红点目录，与 macOS 版 FeatureBadgeCatalog 保持同一批 ID 与引入版本。
/// </summary>
public static class FeatureBadgeCatalog
{
    public const string HistoryTabsId = "history_tabs";
    public const string SoundFeedbackId = "sound_feedback";
    public const string ImageExportFormatId = "image_export_format";
    public const string RecordingUnlimitedMp4Id = "recording_unlimited_mp4";
    public const string ScreenshotPanelShortcutsId = "screenshot_panel_shortcuts";

    public const string AiAssistantId = "ai_assistant";
    public const string DeviceSyncId = "device_sync";

    public static readonly IReadOnlyList<FeatureBadgeInfo> All =
    [
        new(HistoryTabsId, "panels", IsAdvanced: false, "0.15.0"),
        new(SoundFeedbackId, "general", IsAdvanced: false, "0.19.0"),
        new(ImageExportFormatId, "general", IsAdvanced: false, "0.15.1"),
        new(RecordingUnlimitedMp4Id, "recording", IsAdvanced: false, "0.15.1"),
        new(ScreenshotPanelShortcutsId, "shortcuts", IsAdvanced: true, "0.18.1"),
        new(AiAssistantId, "agents", IsAdvanced: false, "0.22.0"),
        new(DeviceSyncId, "sync", IsAdvanced: false, "0.23.0"),
    ];

    public static readonly IReadOnlyList<string> AllIds =
        All.Select(static item => item.Id).ToArray();
}

/// <summary>
/// 设置引导、更新微横幅与“看过即消”新功能提示状态（JSON 键 settingsGuidance）。
/// </summary>
public sealed record SettingsGuidance : IEquatable<SettingsGuidance>
{
    public bool QuickStartDismissed { get; init; }
    public string LastSeenAppVersion { get; init; } = "";
    public string DismissedUpdateBannerVersion { get; init; } = "";
    public IReadOnlyList<string> SeenFeatureIDs { get; init; } = Array.Empty<string>();

    public SettingsGuidance Normalize()
    {
        var normalizedLastSeen = NormalizeVersion(LastSeenAppVersion);
        var normalizedBanner = NormalizeVersion(DismissedUpdateBannerVersion);
        var normalizedIds = NormalizeIds(SeenFeatureIDs);
        if (normalizedLastSeen == LastSeenAppVersion
            && normalizedBanner == DismissedUpdateBannerVersion
            && ReferenceEquals(normalizedIds, SeenFeatureIDs))
        {
            return this;
        }
        return this with
        {
            LastSeenAppVersion = normalizedLastSeen,
            DismissedUpdateBannerVersion = normalizedBanner,
            SeenFeatureIDs = normalizedIds,
        };
    }

    public SettingsGuidance ReconcileOnLaunch(string currentVersion, bool hasExistingSettings)
    {
        var normalizedCurrent = NormalizeVersion(currentVersion);
        var currentNormalized = Normalize();

        if (!hasExistingSettings)
        {
            return new SettingsGuidance
            {
                QuickStartDismissed = false,
                LastSeenAppVersion = normalizedCurrent,
                DismissedUpdateBannerVersion = normalizedCurrent,
                SeenFeatureIDs = FeatureBadgeCatalog.AllIds,
            };
        }

        // 老用户从无 settingsGuidance 字段的旧版本升级：不打扰新手引导，预标记 0.15.0 已看过，保留 0.15.1 新功能提示。
        if (string.IsNullOrWhiteSpace(currentNormalized.LastSeenAppVersion))
        {
            var preMarked = currentNormalized.SeenFeatureIDs.ToList();
            foreach (var feature in FeatureBadgeCatalog.All)
            {
                if (UpdateAnnouncementPolicy.CompareVersions(feature.IntroducedVersion, "0.15.0") <= 0
                    && !preMarked.Contains(feature.Id, StringComparer.Ordinal))
                {
                    preMarked.Add(feature.Id);
                }
            }

            return new SettingsGuidance
            {
                QuickStartDismissed = true,
                LastSeenAppVersion = normalizedCurrent,
                DismissedUpdateBannerVersion = "",
                SeenFeatureIDs = preMarked.Count == 0 ? Array.Empty<string>() : preMarked.ToArray(),
            };
        }

        if (string.Equals(currentNormalized.LastSeenAppVersion, normalizedCurrent, StringComparison.Ordinal))
        {
            return currentNormalized;
        }

        return currentNormalized with
        {
            LastSeenAppVersion = normalizedCurrent,
        };
    }

    public bool IsFeatureUnseen(string featureId) =>
        !SeenFeatureIDs.Contains(featureId, StringComparer.Ordinal);

    public IReadOnlyList<string> UnseenFeatureIds(string sectionKey, bool? isAdvanced = null)
    {
        var canonical = CanonicalSectionKey(sectionKey);
        var unseen = new List<string>();
        foreach (var feature in FeatureBadgeCatalog.All)
        {
            if (!string.Equals(feature.SectionKey, canonical, StringComparison.Ordinal)) continue;
            if (isAdvanced is { } advancedFilter && feature.IsAdvanced != advancedFilter) continue;
            if (IsFeatureUnseen(feature.Id)) unseen.Add(feature.Id);
        }
        return unseen;
    }

    public bool HasUnseenFeature(string sectionKey, bool? isAdvanced = null)
    {
        var canonical = CanonicalSectionKey(sectionKey);
        foreach (var feature in FeatureBadgeCatalog.All)
        {
            if (!string.Equals(feature.SectionKey, canonical, StringComparison.Ordinal)) continue;
            if (isAdvanced is { } advancedFilter && feature.IsAdvanced != advancedFilter) continue;
            if (IsFeatureUnseen(feature.Id)) return true;
        }
        return false;
    }

    /// <summary>Windows 设置侧栏使用 "hotkeys" 分区键，跨端目录与 macOS 统一使用 "shortcuts"。</summary>
    private static string CanonicalSectionKey(string? sectionKey) =>
        string.Equals(sectionKey, "hotkeys", StringComparison.OrdinalIgnoreCase)
            ? "shortcuts"
            : sectionKey ?? "";

    public SettingsGuidance MarkFeaturesSeen(IEnumerable<string> featureIds)
    {
        var next = SeenFeatureIDs.ToList();
        var added = false;
        foreach (var rawId in featureIds)
        {
            var id = rawId?.Trim();
            if (string.IsNullOrEmpty(id)) continue;
            if (next.Contains(id, StringComparer.Ordinal)) continue;
            next.Add(id);
            added = true;
        }
        return added ? this with { SeenFeatureIDs = next.ToArray() } : this;
    }

    public SettingsGuidance DismissQuickStart() =>
        QuickStartDismissed ? this : this with { QuickStartDismissed = true };

    public SettingsGuidance DismissUpdateBanner(string version)
    {
        var normalized = NormalizeVersion(version);
        return string.Equals(DismissedUpdateBannerVersion, normalized, StringComparison.Ordinal)
            ? this
            : this with { DismissedUpdateBannerVersion = normalized };
    }

    public bool ShouldShowUpdateBanner(string currentVersion)
    {
        if (!QuickStartDismissed) return false;
        var normalizedCurrent = NormalizeVersion(currentVersion);
        if (string.IsNullOrWhiteSpace(normalizedCurrent)) return false;
        return !string.Equals(NormalizeVersion(DismissedUpdateBannerVersion), normalizedCurrent, StringComparison.Ordinal);
    }

    public bool Equals(SettingsGuidance? other)
    {
        if (ReferenceEquals(this, other)) return true;
        if (other is null) return false;
        if (QuickStartDismissed != other.QuickStartDismissed
            || !string.Equals(LastSeenAppVersion, other.LastSeenAppVersion, StringComparison.Ordinal)
            || !string.Equals(DismissedUpdateBannerVersion, other.DismissedUpdateBannerVersion, StringComparison.Ordinal))
        {
            return false;
        }
        var left = NormalizeIds(SeenFeatureIDs);
        var right = NormalizeIds(other.SeenFeatureIDs);
        if (left.Count != right.Count) return false;
        return new HashSet<string>(left, StringComparer.Ordinal).SetEquals(right);
    }

    public override int GetHashCode()
    {
        var hash = new HashCode();
        hash.Add(QuickStartDismissed);
        hash.Add(LastSeenAppVersion, StringComparer.Ordinal);
        hash.Add(DismissedUpdateBannerVersion, StringComparer.Ordinal);
        var ids = NormalizeIds(SeenFeatureIDs).OrderBy(static id => id, StringComparer.Ordinal);
        foreach (var id in ids) hash.Add(id, StringComparer.Ordinal);
        return hash.ToHashCode();
    }

    public static string NormalizeVersion(string? version)
    {
        if (string.IsNullOrWhiteSpace(version)) return "";
        var trimmed = version.Trim().TrimStart('v', 'V');
        var space = trimmed.IndexOf(' ');
        if (space >= 0) trimmed = trimmed[..space];
        return trimmed.Trim();
    }

    private static IReadOnlyList<string> NormalizeIds(IReadOnlyList<string>? ids)
    {
        if (ids is null || ids.Count == 0) return Array.Empty<string>();
        var list = new List<string>(ids.Count);
        var seen = new HashSet<string>(StringComparer.Ordinal);
        var changed = false;
        foreach (var raw in ids)
        {
            var id = raw?.Trim();
            if (string.IsNullOrEmpty(id))
            {
                changed = true;
                continue;
            }
            if (!string.Equals(id, raw, StringComparison.Ordinal)) changed = true;
            if (!seen.Add(id))
            {
                changed = true;
                continue;
            }
            list.Add(id);
        }
        if (!changed && list.Count == ids.Count) return ids;
        return list.Count == 0 ? Array.Empty<string>() : list.ToArray();
    }
}
