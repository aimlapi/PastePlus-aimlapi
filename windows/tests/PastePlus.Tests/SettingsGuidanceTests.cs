using System.Text;
using System.Text.Json.Nodes;
using Microsoft.Data.Sqlite;
using PastePlus.Core.Services;
using PastePlus.Core.Settings;
using PastePlus.Core.Storage;

namespace PastePlus.Tests;

public class SettingsGuidanceTests
{
    [Fact]
    public void FreshInstallMarksAllCatalogFeaturesSeenAndSuppressesUpdateBanner()
    {
        var reconciled = new SettingsGuidance().ReconcileOnLaunch("0.15.1", hasExistingSettings: false);

        Assert.False(reconciled.QuickStartDismissed);
        Assert.Equal("0.15.1", reconciled.LastSeenAppVersion);
        Assert.Equal("0.15.1", reconciled.DismissedUpdateBannerVersion);
        Assert.False(reconciled.ShouldShowUpdateBanner("0.15.1"));
        Assert.Equal(FeatureBadgeCatalog.AllIds, reconciled.SeenFeatureIDs);
        Assert.False(reconciled.HasUnseenFeature("general"));
        Assert.False(reconciled.HasUnseenFeature("recording"));
        Assert.False(reconciled.HasUnseenFeature("shortcuts"));
        Assert.False(reconciled.HasUnseenFeature("hotkeys"));
    }

    [Fact]
    public void ExistingUserWithoutGuidanceObjectUpgradesWithQuickStartDismissedAnd0151BadgesActive()
    {
        var legacyJson = SettingsCodec.Parse(Encoding.UTF8.GetBytes("""{"theme": "ink", "isMonitoringPaused": true}"""));
        var decoded = SettingsCodec.Decode(legacyJson);

        var reconciled = decoded.Guidance.ReconcileOnLaunch("0.15.1", hasExistingSettings: true);

        Assert.True(reconciled.QuickStartDismissed);
        Assert.Equal("0.15.1", reconciled.LastSeenAppVersion);
        Assert.Equal("", reconciled.DismissedUpdateBannerVersion);
        Assert.True(reconciled.ShouldShowUpdateBanner("0.15.1"));

        // 0.15.0 history_tabs is pre-marked seen; newer features (0.15.1 / 0.18.1 / 0.19.0) stay unseen.
        Assert.False(reconciled.IsFeatureUnseen(FeatureBadgeCatalog.HistoryTabsId));
        Assert.True(reconciled.IsFeatureUnseen(FeatureBadgeCatalog.SoundFeedbackId));
        Assert.True(reconciled.IsFeatureUnseen(FeatureBadgeCatalog.ImageExportFormatId));
        Assert.True(reconciled.IsFeatureUnseen(FeatureBadgeCatalog.RecordingUnlimitedMp4Id));
        Assert.True(reconciled.IsFeatureUnseen(FeatureBadgeCatalog.ScreenshotPanelShortcutsId));
        Assert.False(reconciled.HasUnseenFeature("general", isAdvanced: true));
        Assert.False(reconciled.HasUnseenFeature("panels"));
        Assert.True(reconciled.HasUnseenFeature("general", isAdvanced: false));
        Assert.True(reconciled.HasUnseenFeature("recording", isAdvanced: false));
        Assert.True(reconciled.HasUnseenFeature("shortcuts", isAdvanced: true));
        Assert.True(reconciled.HasUnseenFeature("hotkeys", isAdvanced: true));
    }

    [Fact]
    public void ExistingUserUpgradingFromEarlierGuidanceVersionPreservesQuickStartAndUnseenNewerBadges()
    {
        var existing = new SettingsGuidance
        {
            QuickStartDismissed = true,
            LastSeenAppVersion = "0.15.0",
            DismissedUpdateBannerVersion = "0.15.0",
            SeenFeatureIDs = [FeatureBadgeCatalog.HistoryTabsId],
        };

        var reconciled = existing.ReconcileOnLaunch("0.15.1", hasExistingSettings: true);

        Assert.True(reconciled.QuickStartDismissed);
        Assert.Equal("0.15.1", reconciled.LastSeenAppVersion);
        Assert.Equal("0.15.0", reconciled.DismissedUpdateBannerVersion);
        Assert.True(reconciled.ShouldShowUpdateBanner("0.15.1"));
        Assert.False(reconciled.IsFeatureUnseen(FeatureBadgeCatalog.HistoryTabsId));
        Assert.True(reconciled.IsFeatureUnseen(FeatureBadgeCatalog.ImageExportFormatId));
        Assert.True(reconciled.IsFeatureUnseen(FeatureBadgeCatalog.RecordingUnlimitedMp4Id));
    }

    [Fact]
    public void AutoDismissMarksBasicAndAdvancedBadgesSeenWithoutDuplicates()
    {
        var guidance = new SettingsGuidance().ReconcileOnLaunch("0.15.1", hasExistingSettings: true);

        // Viewing basic recording dismisses recording_unlimited_mp4 while keeping the general badges.
        var basicIds = guidance.UnseenFeatureIds("recording", isAdvanced: false);
        Assert.Equal([FeatureBadgeCatalog.RecordingUnlimitedMp4Id], basicIds);

        var afterRecording = guidance.MarkFeaturesSeen(basicIds);
        Assert.False(afterRecording.HasUnseenFeature("recording"));
        Assert.True(afterRecording.HasUnseenFeature("general", isAdvanced: false));

        // General has no advanced drawer: viewing the page dismisses sound_feedback and image_export_format together.
        var generalBasicIds = afterRecording.UnseenFeatureIds("general", isAdvanced: false);
        Assert.Equal([FeatureBadgeCatalog.SoundFeedbackId, FeatureBadgeCatalog.ImageExportFormatId], generalBasicIds);
        var afterGeneral = afterRecording.MarkFeaturesSeen(generalBasicIds);
        Assert.False(afterGeneral.HasUnseenFeature("general"));
        Assert.False(afterGeneral.HasUnseenFeature("recording"));

        // Re-marking is a no-op.
        Assert.Same(afterGeneral, afterGeneral.MarkFeaturesSeen([FeatureBadgeCatalog.ImageExportFormatId]));
    }

    [Fact]
    public void QuickStartAndUpdateBannerDismissalsWorkIndependently()
    {
        var fresh = new SettingsGuidance().ReconcileOnLaunch("0.15.1", hasExistingSettings: false);
        Assert.False(fresh.QuickStartDismissed);
        Assert.False(fresh.ShouldShowUpdateBanner("0.15.1"));

        // Dismissing Quick Start on a fresh install must not reveal the update micro-banner for the install version.
        var afterQuickStart = fresh.DismissQuickStart();
        Assert.True(afterQuickStart.QuickStartDismissed);
        Assert.False(afterQuickStart.ShouldShowUpdateBanner("0.15.1"));

        // Upgrading user sees micro-banner until dismissed for current version.
        var upgraded = new SettingsGuidance().ReconcileOnLaunch("0.15.1", hasExistingSettings: true);
        Assert.True(upgraded.ShouldShowUpdateBanner("0.15.1"));
        var afterBannerDismiss = upgraded.DismissUpdateBanner("v0.15.1 (28)");
        Assert.Equal("0.15.1", afterBannerDismiss.DismissedUpdateBannerVersion);
        Assert.False(afterBannerDismiss.ShouldShowUpdateBanner("0.15.1"));
        Assert.True(afterBannerDismiss.ShouldShowUpdateBanner("0.15.2"));
    }

    [Fact]
    public void SettingsCodecRoundTripsSettingsGuidanceAndPreservesUnknownKeys()
    {
        var json = """
        {
          "schemaVersion": 1,
          "settingsGuidance": {
            "quickStartDismissed": true,
            "lastSeenAppVersion": "0.15.1",
            "dismissedUpdateBannerVersion": "0.15.0",
            "seenFeatureIDs": ["history_tabs", "image_export_format", "history_tabs", ""],
            "futureMacGuidanceKey": "keep"
          }
        }
        """;
        var original = SettingsCodec.Parse(Encoding.UTF8.GetBytes(json));
        var decoded = SettingsCodec.Decode(original);

        Assert.True(decoded.Guidance.QuickStartDismissed);
        Assert.Equal("0.15.1", decoded.Guidance.LastSeenAppVersion);
        Assert.Equal("0.15.0", decoded.Guidance.DismissedUpdateBannerVersion);
        Assert.Equal(["history_tabs", "image_export_format"], decoded.Guidance.SeenFeatureIDs);

        var updated = decoded with { Guidance = decoded.Guidance.DismissUpdateBanner("0.15.1") };
        var saved = SettingsCodec.Parse(SettingsCodec.Encode(updated, original));
        var guidanceNode = Assert.IsType<JsonObject>(saved["settingsGuidance"]);
        Assert.True(guidanceNode["quickStartDismissed"]!.GetValue<bool>());
        Assert.Equal("0.15.1", guidanceNode["lastSeenAppVersion"]!.GetValue<string>());
        Assert.Equal("0.15.1", guidanceNode["dismissedUpdateBannerVersion"]!.GetValue<string>());
        Assert.Equal("keep", guidanceNode["futureMacGuidanceKey"]!.GetValue<string>());

        var roundTripped = SettingsCodec.Decode(saved);
        Assert.Equal(updated, roundTripped);
    }

    [Fact]
    public void SettingsCodecHandlesMissingOrMalformedSettingsGuidanceSafely()
    {
        var missing = SettingsCodec.Decode(SettingsCodec.Parse("{}"u8.ToArray()));
        Assert.Equal(new SettingsGuidance(), missing.Guidance);

        var malformed = SettingsCodec.Decode(SettingsCodec.Parse(
            """{"settingsGuidance":{"quickStartDismissed":"yes","lastSeenAppVersion":123,"seenFeatureIDs":[42,null,"recording_unlimited_mp4"]}}"""u8.ToArray()));
        Assert.False(malformed.Guidance.QuickStartDismissed);
        Assert.Equal("", malformed.Guidance.LastSeenAppVersion);
        Assert.Equal("", malformed.Guidance.DismissedUpdateBannerVersion);
        Assert.Equal(["recording_unlimited_mp4"], malformed.Guidance.SeenFeatureIDs);
    }

    [Fact]
    public void SettingsServiceReconcilesFreshAndLegacyDatabasesOnLaunch()
    {
        using var dir = new TestData.TempDirectory();
        var images = new ImageFileStore(dir.File("Images"));

        // 1. Fresh DB -> no saved settings row before reconciliation.
        using (var freshStore = HistoryStore.Open(dir.File("fresh.sqlite3"), images))
        {
            var service = new SettingsService(freshStore);
            Assert.False(freshStore.HasSavedSettings);
            service.ReconcileGuidanceOnLaunch("0.15.1");
            Assert.True(freshStore.HasSavedSettings);
            Assert.False(service.Current.Guidance.QuickStartDismissed);
            Assert.Equal(FeatureBadgeCatalog.AllIds, service.Current.Guidance.SeenFeatureIDs);
            Assert.False(service.Current.Guidance.ShouldShowUpdateBanner("0.15.1"));
        }

        // Reopen fresh DB -> keeps QuickStartDismissed = false and does not overwrite.
        using (var reopenedFresh = HistoryStore.Open(dir.File("fresh.sqlite3"), images))
        {
            var service = new SettingsService(reopenedFresh);
            Assert.True(reopenedFresh.HasSavedSettings);
            service.ReconcileGuidanceOnLaunch("0.15.1");
            Assert.False(service.Current.Guidance.QuickStartDismissed);
            Assert.Equal(FeatureBadgeCatalog.AllIds, service.Current.Guidance.SeenFeatureIDs);
        }

        // 2. Existing pre-guidance DB -> raw JSON without settingsGuidance, then launches 0.15.1.
        using (var legacyStore = HistoryStore.Open(dir.File("legacy.sqlite3"), images))
        {
            legacyStore.SaveSettings(new AppSettings { Theme = AppTheme.Ink });
        }
        using (var conn = new SqliteConnection($"Data Source={dir.File("legacy.sqlite3")};Pooling=False"))
        {
            conn.Open();
            using var cmd = conn.CreateCommand();
            cmd.CommandText = "UPDATE settings SET payload = $payload WHERE id = 1";
            cmd.Parameters.AddWithValue("$payload", Encoding.UTF8.GetBytes("""{"schemaVersion":1,"theme":"ink"}"""));
            cmd.ExecuteNonQuery();
        }

        using (var upgradedStore = HistoryStore.Open(dir.File("legacy.sqlite3"), images))
        {
            var service = new SettingsService(upgradedStore);
            Assert.True(upgradedStore.HasSavedSettings);
            service.ReconcileGuidanceOnLaunch("0.15.1");

            Assert.True(service.Current.Guidance.QuickStartDismissed);
            Assert.False(service.Current.Guidance.IsFeatureUnseen(FeatureBadgeCatalog.HistoryTabsId));
            Assert.True(service.Current.Guidance.IsFeatureUnseen(FeatureBadgeCatalog.ImageExportFormatId));
            Assert.True(service.Current.Guidance.IsFeatureUnseen(FeatureBadgeCatalog.RecordingUnlimitedMp4Id));
            Assert.True(service.Current.Guidance.ShouldShowUpdateBanner("0.15.1"));
        }
    }
}
