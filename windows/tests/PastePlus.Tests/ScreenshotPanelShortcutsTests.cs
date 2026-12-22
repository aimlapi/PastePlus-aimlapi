using System.Text;
using System.Text.Json.Nodes;
using PastePlus.Core.Localization;
using PastePlus.Core.Settings;

namespace PastePlus.Tests;

public sealed class ScreenshotPanelShortcutsTests
{
    [Fact]
    public void WindowsDefaultsAvoidAnnotationSingleKeysAndArePairwiseDistinct()
    {
        var defaults = new AppSettings();

        Assert.Equal(new HotKey(0x53, HotKey.ModControl), defaults.ScreenshotSaveHotKey);
        Assert.Equal(new HotKey(0x53, 0), defaults.ScreenshotLongCaptureHotKey);
        Assert.Equal(new HotKey(0x4F, HotKey.ModControl), defaults.ScreenshotOcrHotKey);
        Assert.Equal(new HotKey(0x54, HotKey.ModControl), defaults.ScreenshotTranslateHotKey);
        Assert.Equal(new HotKey(0x52, HotKey.ModControl), defaults.ScreenshotRecordHotKey);
        Assert.Equal(new HotKey(0x43, 0), defaults.ScreenshotColorPickerHotKey);
        Assert.Equal(HotKey.Unset, defaults.TranslateHotKey);
        Assert.Equal(HotKey.Unset, defaults.RecordHotKey);

        Assert.Equal("Ctrl+S", defaults.ScreenshotSaveHotKey.ToString());
        Assert.Equal("S", defaults.ScreenshotLongCaptureHotKey.ToString());
        Assert.Equal("Ctrl+O", defaults.ScreenshotOcrHotKey.ToString());
        Assert.Equal("Ctrl+T", defaults.ScreenshotTranslateHotKey.ToString());
        Assert.Equal("Ctrl+R", defaults.ScreenshotRecordHotKey.ToString());
        Assert.Equal("C", defaults.ScreenshotColorPickerHotKey.ToString());

        // 默认键位不与硬编码标注工具单键（L/B/R/O/A/H/M/T/N/E）冲突。
        Assert.Null(HotKeyAssignment.ConflictingAnnotationToolTitle(defaults.ScreenshotSaveHotKey));
        Assert.Null(HotKeyAssignment.ConflictingAnnotationToolTitle(defaults.ScreenshotLongCaptureHotKey));
        Assert.Null(HotKeyAssignment.ConflictingAnnotationToolTitle(defaults.ScreenshotOcrHotKey));
        Assert.Null(HotKeyAssignment.ConflictingAnnotationToolTitle(defaults.ScreenshotTranslateHotKey));
        Assert.Null(HotKeyAssignment.ConflictingAnnotationToolTitle(defaults.ScreenshotRecordHotKey));
        Assert.Null(HotKeyAssignment.ConflictingAnnotationToolTitle(defaults.ScreenshotColorPickerHotKey));

        var allDefaultKeys = HotKeyAssignment.Slots(defaults)
            .Select(slot => HotKeyAssignment.Get(defaults, slot))
            .Where(key => key.IsAssigned)
            .ToArray();
        Assert.Equal(allDefaultKeys.Length, allDefaultKeys.Distinct().Count());
        Assert.Empty(HotKeyAssignment.Sanitize(defaults).Cleared);
    }

    [Fact]
    public void LegacySettingsWithoutNewKeysFallBackToWindowsDefaults()
    {
        var legacyJson = SettingsCodec.Parse("""{"schemaVersion":1,"theme":"ink"}"""u8.ToArray());
        var decoded = SettingsCodec.Decode(legacyJson);

        Assert.Equal(HotKey.ScreenshotSaveDefault, decoded.ScreenshotSaveHotKey);
        Assert.Equal(HotKey.ScreenshotLongCaptureDefault, decoded.ScreenshotLongCaptureHotKey);
        Assert.Equal(HotKey.ScreenshotOcrDefault, decoded.ScreenshotOcrHotKey);
        Assert.Equal(HotKey.ScreenshotTranslateDefault, decoded.ScreenshotTranslateHotKey);
        Assert.Equal(HotKey.ScreenshotRecordDefault, decoded.ScreenshotRecordHotKey);
        Assert.Equal(HotKey.ScreenshotColorPickerDefault, decoded.ScreenshotColorPickerHotKey);
        Assert.Equal(HotKey.Unset, decoded.TranslateHotKey);
        Assert.Equal(HotKey.Unset, decoded.RecordHotKey);
    }

    [Fact]
    public void SettingsCodecRoundTripsCustomAndUnsetWithExactMacJsonKeys()
    {
        var custom = new AppSettings
        {
            ScreenshotSaveHotKey = new HotKey(0x53, HotKey.ModControl | HotKey.ModShift), // Ctrl+Shift+S
            ScreenshotLongCaptureHotKey = HotKey.Unset,
            ScreenshotOcrHotKey = new HotKey(0x4F, 0), // O
            ScreenshotRecordHotKey = HotKey.Unset,
            ScreenshotColorPickerHotKey = new HotKey(0x46, 0), // F
        };

        var encoded = SettingsCodec.Encode(custom, new JsonObject());
        var root = SettingsCodec.Parse(encoded);

        Assert.IsType<JsonObject>(root["screenshotSaveHotKey"]);
        Assert.IsType<JsonObject>(root["screenshotLongCaptureHotKey"]);
        Assert.IsType<JsonObject>(root["screenshotOCRHotKey"]);
        Assert.IsType<JsonObject>(root["screenshotRecordHotKey"]);
        Assert.IsType<JsonObject>(root["screenshotColorPickerHotKey"]);
        Assert.False(root.ContainsKey("screenshotOcrHotKey"));

        Assert.Equal(0x4Fu, root["screenshotOCRHotKey"]!["keyCode"]!.GetValue<uint>());
        Assert.Equal(0u, root["screenshotOCRHotKey"]!["modifierFlags"]!.GetValue<uint>());

        var restored = SettingsCodec.Decode(root);
        Assert.Equal(custom.ScreenshotSaveHotKey, restored.ScreenshotSaveHotKey);
        Assert.Equal(HotKey.Unset, restored.ScreenshotLongCaptureHotKey);
        Assert.Equal(custom.ScreenshotOcrHotKey, restored.ScreenshotOcrHotKey);
        Assert.Equal(HotKey.Unset, restored.ScreenshotRecordHotKey);
        Assert.Equal(custom.ScreenshotColorPickerHotKey, restored.ScreenshotColorPickerHotKey);

        // 也兼容读取外部可能写入的小写 screenshotOcrHotKey 别名。
        var lowercaseAlias = SettingsCodec.Parse(
            Encoding.UTF8.GetBytes("""{"screenshotOcrHotKey":{"keyCode":75,"modifierFlags":0}}"""));
        Assert.Equal(new HotKey(75, 0), SettingsCodec.Decode(lowercaseAlias).ScreenshotOcrHotKey);
    }

    [Fact]
    public void SingleKeyValidationAllowsScreenshotPanelSingleKeysButBlocksGlobalSingleKeys()
    {
        // 全局热键禁止单键字母/数字/标点，但允许带修饰键与 F1–F24。
        Assert.False(HotKey.IsValidForRecording(0x53, 0, allowsSingleKey: false)); // S
        Assert.False(HotKey.IsValidForRecording(0x31, 0, allowsSingleKey: false)); // 1
        Assert.False(HotKey.IsValidForRecording(0xBC, 0, allowsSingleKey: false)); // ,
        Assert.False(HotKey.IsValidForRecording(0x20, 0, allowsSingleKey: false)); // Space
        Assert.True(HotKey.IsValidForRecording(0x53, HotKey.ModControl, allowsSingleKey: false));
        Assert.True(HotKey.IsValidForRecording(0x70, 0, allowsSingleKey: false)); // F1
        Assert.True(HotKey.IsValidForRecording(0x87, 0, allowsSingleKey: false)); // F24
        Assert.True(HotKey.IsValidForRecording(HotKey.PrintScreenKey, 0, allowsSingleKey: false));
        Assert.False(HotKey.IsValidForRecording(HotKey.PrintScreenKey, 0, allowsSingleKey: true));

        // 截图面板槽位允许单键字母、数字、常用标点与 F1–F24，但拒绝无修饰回车/空格/Tab/方向键/Esc。
        Assert.True(HotKey.IsValidForRecording(0x53, 0, allowsSingleKey: true)); // S
        Assert.True(HotKey.IsValidForRecording(0x43, 0, allowsSingleKey: true)); // C
        Assert.True(HotKey.IsValidForRecording(0x39, 0, allowsSingleKey: true)); // 9
        Assert.True(HotKey.IsValidForRecording(0xBC, 0, allowsSingleKey: true)); // ,
        Assert.True(HotKey.IsValidForRecording(0xBE, 0, allowsSingleKey: true)); // .
        Assert.True(HotKey.IsValidForRecording(0x77, 0, allowsSingleKey: true)); // F8
        Assert.True(HotKey.IsValidForRecording(0x52, HotKey.ModControl, allowsSingleKey: true));
        Assert.False(HotKey.IsValidForRecording(0x20, 0, allowsSingleKey: true)); // Space
        Assert.False(HotKey.IsValidForRecording(0x0D, 0, allowsSingleKey: true)); // Enter
        Assert.False(HotKey.IsValidForRecording(0x09, 0, allowsSingleKey: true)); // Tab
        Assert.False(HotKey.IsValidForRecording(0x1B, 0, allowsSingleKey: true)); // Esc
        Assert.False(HotKey.IsValidForRecording(0x25, 0, allowsSingleKey: true)); // Left
        Assert.False(HotKey.IsValidForRecording(uint.MaxValue, 0, allowsSingleKey: true));

        // 槽位权限校验：全局槽位一律不允许单键，截图面板 5 键与选区切换允许单键。
        Assert.False(HotKeySlot.History.AllowsSingleKey);
        Assert.False(HotKeySlot.Screenshot.AllowsSingleKey);
        Assert.False(HotKeySlot.Ocr.AllowsSingleKey);
        Assert.False(HotKeySlot.Translate.AllowsSingleKey);
        Assert.False(HotKeySlot.Record.AllowsSingleKey);
        Assert.False(HotKeySlot.Todo.AllowsSingleKey);
        Assert.False(HotKeySlot.Collage.AllowsSingleKey);
        Assert.False(HotKeySlot.PinClickThroughToggle.AllowsSingleKey);
        Assert.False(new HotKeySlot(HotKeySlotKind.QuickAction, Guid.NewGuid()).AllowsSingleKey);
        Assert.False(new HotKeySlot(HotKeySlotKind.ScreenshotQuickPreset, Guid.NewGuid()).AllowsSingleKey);

        Assert.True(HotKeySlot.ScreenshotSave.AllowsSingleKey);
        Assert.True(HotKeySlot.ScreenshotLongCapture.AllowsSingleKey);
        Assert.True(HotKeySlot.ScreenshotOcr.AllowsSingleKey);
        Assert.True(HotKeySlot.ScreenshotTranslate.AllowsSingleKey);
        Assert.True(HotKeySlot.ScreenshotRecord.AllowsSingleKey);
        Assert.True(HotKeySlot.ScreenshotColorPicker.AllowsSingleKey);
        Assert.True(HotKeySlot.PreviousRegion.AllowsSingleKey);
        Assert.True(HotKeySlot.NextRegion.AllowsSingleKey);
    }

    [Fact]
    public void ScreenshotPanelSlotsConflictWithinPanelScopeAndIsolateFromGlobalHotKeys()
    {
        var defaults = new AppSettings();

        // 1. 截图面板内彼此互检冲突：把 OCR 设为录屏默认键 Ctrl+R，会清空录屏。
        var ocrTakesRecord = HotKeyAssignment.Assign(defaults, HotKeySlot.ScreenshotOcr, defaults.ScreenshotRecordHotKey);
        Assert.Null(ocrTakesRecord.BlockedBy);
        Assert.Equal(defaults.ScreenshotRecordHotKey, ocrTakesRecord.Settings.ScreenshotOcrHotKey);
        Assert.Equal(HotKey.Unset, ocrTakesRecord.Settings.ScreenshotRecordHotKey);
        Assert.Equal([HotKeySlot.ScreenshotRecord], ocrTakesRecord.Cleared);

        // 2. 与同面板内的 Copy / Pin / PreviousRegion / NextRegion 互检冲突（且对称）。
        var saveTakesCopy = HotKeyAssignment.Assign(defaults, HotKeySlot.ScreenshotSave, defaults.CopyHotKey);
        Assert.Equal(defaults.CopyHotKey, saveTakesCopy.Settings.ScreenshotSaveHotKey);
        Assert.Equal(HotKey.Unset, saveTakesCopy.Settings.CopyHotKey);
        Assert.Equal([HotKeySlot.Copy], saveTakesCopy.Cleared);

        var copyTakesSave = HotKeyAssignment.Assign(defaults, HotKeySlot.Copy, defaults.ScreenshotSaveHotKey);
        Assert.Equal(defaults.ScreenshotSaveHotKey, copyTakesSave.Settings.CopyHotKey);
        Assert.Equal(HotKey.Unset, copyTakesSave.Settings.ScreenshotSaveHotKey);
        Assert.Equal([HotKeySlot.ScreenshotSave], copyTakesSave.Cleared);

        var recordTakesPin = HotKeyAssignment.Assign(defaults, HotKeySlot.ScreenshotRecord, defaults.PinHotKey);
        Assert.Equal(HotKey.Unset, recordTakesPin.Settings.PinHotKey);
        Assert.Equal([HotKeySlot.Pin], recordTakesPin.Cleared);

        var pickerTakesPrev = HotKeyAssignment.Assign(defaults, HotKeySlot.ScreenshotColorPicker, defaults.PreviousRegionHotKey);
        Assert.Equal(HotKey.Unset, pickerTakesPrev.Settings.PreviousRegionHotKey);
        Assert.Equal([HotKeySlot.PreviousRegion], pickerTakesPrev.Cleared);

        // 3. 与全局热键及历史专属收藏热键隔离，不误报冲突、不互相清空。
        var saveMatchesHistory = HotKeyAssignment.Assign(defaults, HotKeySlot.ScreenshotSave, defaults.HistoryHotKey);
        Assert.Null(saveMatchesHistory.BlockedBy);
        Assert.Empty(saveMatchesHistory.Cleared);
        Assert.Equal(defaults.HistoryHotKey, saveMatchesHistory.Settings.HistoryHotKey);
        Assert.Equal(defaults.HistoryHotKey, saveMatchesHistory.Settings.ScreenshotSaveHotKey);

        var historyMatchesSave = HotKeyAssignment.Assign(defaults, HotKeySlot.History, defaults.ScreenshotSaveHotKey);
        Assert.Null(historyMatchesSave.BlockedBy);
        Assert.Empty(historyMatchesSave.Cleared);
        Assert.Equal(defaults.ScreenshotSaveHotKey, historyMatchesSave.Settings.HistoryHotKey);
        Assert.Equal(defaults.ScreenshotSaveHotKey, historyMatchesSave.Settings.ScreenshotSaveHotKey);

        var favoriteMatchesSave = HotKeyAssignment.Assign(defaults, HotKeySlot.Favorite, defaults.ScreenshotSaveHotKey);
        Assert.Null(favoriteMatchesSave.BlockedBy);
        Assert.Empty(favoriteMatchesSave.Cleared);
        Assert.Equal(defaults.ScreenshotSaveHotKey, favoriteMatchesSave.Settings.ScreenshotSaveHotKey);
    }

    [Fact]
    public void SanitizeRespectsScreenshotPanelScopeAndUpgradeSafety()
    {
        var defaults = new AppSettings();

        // 升级安全：若老用户已把 Copy 绑定为 Ctrl+S，载入清洗保留既有 Copy，仅清空新增的 ScreenshotSave。
        var upgradingCopyConflict = defaults with { CopyHotKey = HotKey.ScreenshotSaveDefault };
        var (sanitizedCopy, clearedCopy) = HotKeyAssignment.Sanitize(upgradingCopyConflict);
        Assert.Equal(HotKey.ScreenshotSaveDefault, sanitizedCopy.CopyHotKey);
        Assert.Equal(HotKey.Unset, sanitizedCopy.ScreenshotSaveHotKey);
        Assert.Equal([HotKeySlot.ScreenshotSave], clearedCopy);

        // 全局热键与截图面板 5 键作用域隔离：全局 History 用 Ctrl+S 时不误清 ScreenshotSave。
        var globalSameKey = defaults with { HistoryHotKey = HotKey.ScreenshotSaveDefault };
        var (sanitizedGlobal, clearedGlobal) = HotKeyAssignment.Sanitize(globalSameKey);
        Assert.Empty(clearedGlobal);
        Assert.Equal(HotKey.ScreenshotSaveDefault, sanitizedGlobal.HistoryHotKey);
        Assert.Equal(HotKey.ScreenshotSaveDefault, sanitizedGlobal.ScreenshotSaveHotKey);

        // 面板内 5 键重复时保留先出现者、清空后出现者。
        var panelDuplicate = defaults with
        {
            ScreenshotSaveHotKey = HotKey.ScreenshotColorPickerDefault, // C
        };
        var (sanitizedPanel, clearedPanel) = HotKeyAssignment.Sanitize(panelDuplicate);
        Assert.Equal(HotKey.ScreenshotColorPickerDefault, sanitizedPanel.ScreenshotSaveHotKey);
        Assert.Equal(HotKey.Unset, sanitizedPanel.ScreenshotColorPickerHotKey);
        Assert.Equal([HotKeySlot.ScreenshotColorPicker], clearedPanel);
    }

    [Fact]
    public void MatchesDistinguishesSingleKeysAndModifierCombosExactly()
    {
        Assert.True(HotKey.ScreenshotLongCaptureDefault.Matches(0x53, 0));
        Assert.False(HotKey.ScreenshotLongCaptureDefault.Matches(0x53, HotKey.ModControl));
        Assert.False(HotKey.ScreenshotLongCaptureDefault.Matches(0x53, HotKey.ModControl | HotKey.ModAlt));

        Assert.True(HotKey.ScreenshotSaveDefault.Matches(0x53, HotKey.ModControl));
        Assert.False(HotKey.ScreenshotSaveDefault.Matches(0x53, 0));
        Assert.False(HotKey.ScreenshotSaveDefault.Matches(0x53, HotKey.ModControl | HotKey.ModAlt));

        Assert.True(HotKey.ScreenshotOcrDefault.Matches(0x4F, HotKey.ModControl));
        Assert.False(HotKey.ScreenshotOcrDefault.Matches(0x4F, 0));
        Assert.False(HotKey.ScreenshotOcrDefault.Matches(0x4F, HotKey.ModControl | HotKey.ModAlt));

        Assert.True(HotKey.ScreenshotRecordDefault.Matches(0x52, HotKey.ModControl));
        Assert.False(HotKey.ScreenshotRecordDefault.Matches(0x52, 0));

        Assert.True(HotKey.ScreenshotColorPickerDefault.Matches(0x43, 0));
        Assert.False(HotKey.ScreenshotColorPickerDefault.Matches(0x43, HotKey.ModControl));
        Assert.True(HotKey.CopyDefault.Matches(0x43, HotKey.ModControl));
        Assert.False(HotKey.CopyDefault.Matches(0x43, 0));

        Assert.False(HotKey.Unset.Matches(0x53, 0));
    }

    [Fact]
    public void AnnotationToolSingleKeyConflictDetectionReportsLocalizedToolNames()
    {
        using (WithResolvedLanguage(ResolvedAppLanguage.ZhHans))
        {
            Assert.Equal("矩形", HotKeyAssignment.ConflictingAnnotationToolTitle(new HotKey(0x52, 0)));
            Assert.Equal("椭圆", HotKeyAssignment.ConflictingAnnotationToolTitle(new HotKey(0x4F, 0)));
            Assert.Equal("直线", HotKeyAssignment.ConflictingAnnotationToolTitle(new HotKey(0x4C, 0)));
            Assert.Equal("橡皮擦", HotKeyAssignment.ConflictingAnnotationToolTitle(new HotKey(0x45, 0)));
            Assert.Null(HotKeyAssignment.ConflictingAnnotationToolTitle(new HotKey(0x52, HotKey.ModControl)));
            Assert.Null(HotKeyAssignment.ConflictingAnnotationToolTitle(new HotKey(0x4F, HotKey.ModControl)));
            Assert.Null(HotKeyAssignment.ConflictingAnnotationToolTitle(new HotKey(0x53, 0)));
            Assert.Null(HotKeyAssignment.ConflictingAnnotationToolTitle(new HotKey(0x43, 0)));
            Assert.Null(HotKeyAssignment.ConflictingAnnotationToolTitle(HotKey.Unset));
        }

        using (WithResolvedLanguage(ResolvedAppLanguage.En))
        {
            Assert.Equal("Rectangle", HotKeyAssignment.ConflictingAnnotationToolTitle(new HotKey(0x52, 0)));
            Assert.Equal("Ellipse", HotKeyAssignment.ConflictingAnnotationToolTitle(new HotKey(0x4F, 0)));
            Assert.Equal("Save Screenshot", HotKeySlot.ScreenshotSave.Title);
            Assert.Equal("Long Screenshot", HotKeySlot.ScreenshotLongCapture.Title);
            Assert.Equal("OCR Text", HotKeySlot.ScreenshotOcr.Title);
            Assert.Equal("Record Region", HotKeySlot.ScreenshotRecord.Title);
            Assert.Equal("Color Picker", HotKeySlot.ScreenshotColorPicker.Title);
        }
    }

    [Fact]
    public void FeatureBadgeCatalogRegistersScreenshotPanelShortcutsInShortcutsSection()
    {
        var badge = Assert.Single(FeatureBadgeCatalog.All, item => item.Id == FeatureBadgeCatalog.ScreenshotPanelShortcutsId);
        Assert.Equal("screenshot_panel_shortcuts", badge.Id);
        Assert.Equal("shortcuts", badge.SectionKey);
        Assert.True(badge.IsAdvanced);
        Assert.Equal("0.18.1", badge.IntroducedVersion);

        // 从 0.18.0 升级到 0.18.1 或 0.19.0 时，screenshot_panel_shortcuts 在 shortcuts 与 Windows hotkeys 分区键下均可见并可看过即消。
        var existing = new SettingsGuidance
        {
            QuickStartDismissed = true,
            LastSeenAppVersion = "0.18.0",
            DismissedUpdateBannerVersion = "0.18.0",
            SeenFeatureIDs =
            [
                FeatureBadgeCatalog.HistoryTabsId,
                FeatureBadgeCatalog.ImageExportFormatId,
                FeatureBadgeCatalog.RecordingUnlimitedMp4Id,
            ],
        };

        var upgraded = existing.ReconcileOnLaunch("0.18.1", hasExistingSettings: true);
        Assert.True(upgraded.IsFeatureUnseen(FeatureBadgeCatalog.ScreenshotPanelShortcutsId));
        Assert.True(upgraded.HasUnseenFeature("shortcuts", isAdvanced: true));
        Assert.False(upgraded.HasUnseenFeature("shortcuts", isAdvanced: false));
        Assert.True(upgraded.HasUnseenFeature("hotkeys", isAdvanced: true));
        Assert.Equal([FeatureBadgeCatalog.ScreenshotPanelShortcutsId], upgraded.UnseenFeatureIds("hotkeys", isAdvanced: true));

        var dismissed = upgraded.MarkFeaturesSeen(upgraded.UnseenFeatureIds("hotkeys", isAdvanced: true));
        Assert.False(dismissed.HasUnseenFeature("shortcuts"));
        Assert.False(dismissed.HasUnseenFeature("hotkeys"));
    }

    [Fact]
    public void DirectCaptureAndScreenshotTranslateHotKeysRoundTripAndSupportLegacyAliases()
    {
        var customTranslate = new HotKey(0x54, HotKey.ModControl | HotKey.ModShift);
        var customRecord = new HotKey(0x52, HotKey.ModControl | HotKey.ModAlt);
        var customPanelTranslate = new HotKey(0x54, 0); // T

        var settings = new AppSettings
        {
            TranslateHotKey = customTranslate,
            RecordHotKey = customRecord,
            ScreenshotTranslateHotKey = customPanelTranslate,
        };

        var root = SettingsCodec.Parse(SettingsCodec.Encode(settings, new JsonObject()));
        Assert.IsType<JsonObject>(root["translateScreenshotHotKey"]);
        Assert.IsType<JsonObject>(root["recordScreenshotHotKey"]);
        Assert.IsType<JsonObject>(root["screenshotTranslateHotKey"]);
        Assert.False(root.ContainsKey("translateHotKey"));
        Assert.False(root.ContainsKey("recordHotKey"));

        var restored = SettingsCodec.Decode(root);
        Assert.Equal(customTranslate, restored.TranslateHotKey);
        Assert.Equal(customRecord, restored.RecordHotKey);
        Assert.Equal(customPanelTranslate, restored.ScreenshotTranslateHotKey);

        // 兼容读取旧键名 translateHotKey / recordHotKey，且新键名优先。
        var legacyOnly = SettingsCodec.Decode(SettingsCodec.Parse(
            """
            {
              "translateHotKey": { "keyCode": 89, "modifierFlags": 3 },
              "recordHotKey": { "keyCode": 90, "modifierFlags": 3 }
            }
            """u8.ToArray()));
        Assert.Equal(new HotKey(89, HotKey.ModControl | HotKey.ModAlt), legacyOnly.TranslateHotKey);
        Assert.Equal(new HotKey(90, HotKey.ModControl | HotKey.ModAlt), legacyOnly.RecordHotKey);

        var primaryWins = SettingsCodec.Decode(SettingsCodec.Parse(
            """
            {
              "translateScreenshotHotKey": { "keyCode": 84, "modifierFlags": 6 },
              "translateHotKey": { "keyCode": 89, "modifierFlags": 3 },
              "recordScreenshotHotKey": { "keyCode": 82, "modifierFlags": 3 },
              "recordHotKey": { "keyCode": 90, "modifierFlags": 3 }
            }
            """u8.ToArray()));
        Assert.Equal(new HotKey(84, HotKey.ModControl | HotKey.ModShift), primaryWins.TranslateHotKey);
        Assert.Equal(new HotKey(82, HotKey.ModControl | HotKey.ModAlt), primaryWins.RecordHotKey);
    }

    [Fact]
    public void DirectCaptureAndScreenshotTranslateFollowConflictAndSanitizeRules()
    {
        var defaults = new AppSettings();

        // 1. 面板内 Translate 与其他面板快捷键互检冲突，并与全局快捷键隔离。
        var translateTakesOcr = HotKeyAssignment.Assign(defaults, HotKeySlot.ScreenshotTranslate, defaults.ScreenshotOcrHotKey);
        Assert.Null(translateTakesOcr.BlockedBy);
        Assert.Equal(defaults.ScreenshotOcrHotKey, translateTakesOcr.Settings.ScreenshotTranslateHotKey);
        Assert.Equal(HotKey.Unset, translateTakesOcr.Settings.ScreenshotOcrHotKey);
        Assert.Equal([HotKeySlot.ScreenshotOcr], translateTakesOcr.Cleared);

        var panelTranslateSameAsGlobal = HotKeyAssignment.Assign(defaults, HotKeySlot.ScreenshotTranslate, defaults.HistoryHotKey);
        Assert.Null(panelTranslateSameAsGlobal.BlockedBy);
        Assert.Empty(panelTranslateSameAsGlobal.Cleared);
        Assert.Equal(defaults.HistoryHotKey, panelTranslateSameAsGlobal.Settings.HistoryHotKey);
        Assert.Equal(defaults.HistoryHotKey, panelTranslateSameAsGlobal.Settings.ScreenshotTranslateHotKey);

        // 2. 全局 Translate / Record 不能抢占受保护的 ScreenshotHotKey，但可以取代其他非受保护全局快捷键。
        Assert.Equal(HotKeySlot.Screenshot, HotKeyAssignment.Assign(defaults, HotKeySlot.Translate, defaults.ScreenshotHotKey).BlockedBy);
        Assert.Equal(HotKeySlot.Screenshot, HotKeyAssignment.Assign(defaults, HotKeySlot.Record, defaults.ScreenshotHotKey).BlockedBy);

        var globalTranslateTakesOcr = HotKeyAssignment.Assign(defaults, HotKeySlot.Translate, defaults.OcrHotKey);
        Assert.Null(globalTranslateTakesOcr.BlockedBy);
        Assert.Equal(defaults.OcrHotKey, globalTranslateTakesOcr.Settings.TranslateHotKey);
        Assert.Equal(HotKey.Unset, globalTranslateTakesOcr.Settings.OcrHotKey);
        Assert.Equal([HotKeySlot.Ocr], globalTranslateTakesOcr.Cleared);

        var globalRecordTakesTranslate = HotKeyAssignment.Assign(globalTranslateTakesOcr.Settings, HotKeySlot.Record, defaults.OcrHotKey);
        Assert.Null(globalRecordTakesTranslate.BlockedBy);
        Assert.Equal(defaults.OcrHotKey, globalRecordTakesTranslate.Settings.RecordHotKey);
        Assert.Equal(HotKey.Unset, globalRecordTakesTranslate.Settings.TranslateHotKey);
        Assert.Equal([HotKeySlot.Translate], globalRecordTakesTranslate.Cleared);

        // 3. Sanitize 保留既有 OcrHotKey，清空重复的全局 Translate / Record；面板内保留先出现的 Copy，清空后出现的 ScreenshotTranslate。
        var duplicated = defaults with
        {
            TranslateHotKey = defaults.OcrHotKey,
            RecordHotKey = defaults.OcrHotKey,
            ScreenshotTranslateHotKey = defaults.CopyHotKey,
        };
        var (sanitized, cleared) = HotKeyAssignment.Sanitize(duplicated);
        Assert.Equal(defaults.OcrHotKey, sanitized.OcrHotKey);
        Assert.Equal(HotKey.Unset, sanitized.TranslateHotKey);
        Assert.Equal(HotKey.Unset, sanitized.RecordHotKey);
        Assert.Equal(defaults.CopyHotKey, sanitized.CopyHotKey);
        Assert.Equal(HotKey.Unset, sanitized.ScreenshotTranslateHotKey);
        Assert.Equal([HotKeySlot.Translate, HotKeySlot.Record, HotKeySlot.ScreenshotTranslate], cleared);
    }
}
