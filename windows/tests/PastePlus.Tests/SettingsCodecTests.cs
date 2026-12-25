using System.Text;
using PastePlus.Core.Settings;

namespace PastePlus.Tests;

public class SettingsCodecTests
{
    [Fact]
    public void EmptyPayloadGivesDefaults()
    {
        var settings = SettingsCodec.Decode(SettingsCodec.Parse(null));
        Assert.Equal(new AppSettings(), settings);
    }

    [Fact]
    public void AnnotationColorsUseMacKeysAndRememberCustomColor()
    {
        // 与 mac 相同：screenshotStyle 里的 annotationColor / customAnnotationColor，预设色写名字，其余写 #RRGGBB。
        var legacy = SettingsCodec.Decode(SettingsCodec.Parse(Encoding.UTF8.GetBytes("""{"screenshotStyle": {"annotationColor": "black"}}""")));
        Assert.Equal(0x14141Au, legacy.ScreenshotAnnotationColor);
        Assert.Null(legacy.ScreenshotCustomColor);
        var settings = new AppSettings { ScreenshotAnnotationColor = 0x339966, ScreenshotCustomColor = 0x339966 };
        var json = SettingsCodec.Parse(SettingsCodec.Encode(settings, new System.Text.Json.Nodes.JsonObject()));
        Assert.Equal("#339966", json["screenshotStyle"]!["annotationColor"]!.GetValue<string>());
        var decoded = SettingsCodec.Decode(json);
        Assert.Equal(0x339966u, decoded.ScreenshotAnnotationColor);
        Assert.Equal(0x339966u, decoded.ScreenshotCustomColor);
        Assert.Equal("blue", PastePlus.Core.Presentation.AnnotationColors.Encode(0x337AFF));
        Assert.Equal(AppSettingsDefaults.Color, SettingsCodec.Decode(SettingsCodec.Parse(Encoding.UTF8.GetBytes("""{"screenshotStyle": {"annotationColor": "teal"}}"""))).ScreenshotAnnotationColor);
        // 色板去掉黑白；色盘颜色只留一个，与预设重复时不再加。
        Assert.Equal(6, PastePlus.Core.Presentation.AnnotationColors.Swatches(null).Count);
        Assert.DoesNotContain(0xFFFFFFu, PastePlus.Core.Presentation.AnnotationColors.Swatches(null));
        Assert.Equal(7, PastePlus.Core.Presentation.AnnotationColors.Swatches(0x339966).Count);
        Assert.Equal(6, PastePlus.Core.Presentation.AnnotationColors.Swatches(0x337AFF).Count);
    }

    private static class AppSettingsDefaults
    {
        public const uint Color = PastePlus.Core.Presentation.AnnotationColors.Default;
    }

    [Fact]
    public void MissingFieldsFallBackToDefaults()
    {
        var json = SettingsCodec.Parse(Encoding.UTF8.GetBytes("""{"isMonitoringPaused": true, "historyLimits": {"retentionDays": 7}}"""));
        var settings = SettingsCodec.Decode(json);

        Assert.True(settings.IsMonitoringPaused);
        Assert.Equal(7, settings.HistoryLimits.RetentionDays);
        Assert.Equal(ClipboardHistoryLimits.Default.MaximumRecordCount, settings.HistoryLimits.MaximumRecordCount);
        Assert.Equal(HotKey.HistoryDefault, settings.HistoryHotKey);
    }

    [Fact]
    public void WrongTypesAndOutOfRangeLimitsFallBackToDefaults()
    {
        var json = SettingsCodec.Parse(Encoding.UTF8.GetBytes("""{"autoHidePanels": "yes", "historyLimits": {"maximumRecordCount": 0}}"""));
        var settings = SettingsCodec.Decode(json);

        Assert.True(settings.AutoHidePanels);
        Assert.Equal(ClipboardHistoryLimits.Default, settings.HistoryLimits);
    }

    [Fact]
    public void UnknownKeysSurviveRoundTrip()
    {
        // 模拟未来版本写入的字段：旧版本保存设置时不能把它们弄丢。
        var original = SettingsCodec.Parse(Encoding.UTF8.GetBytes("""{"futureSetting": [{"id": "x"}], "theme": "ink"}"""));
        var settings = SettingsCodec.Decode(original) with { AutoHidePanels = false };

        var saved = SettingsCodec.Parse(SettingsCodec.Encode(settings, original));

        Assert.Equal("x", saved["futureSetting"]![0]!["id"]!.GetValue<string>());
        Assert.Equal("ink", saved["theme"]!.GetValue<string>());
        Assert.False(saved["autoHidePanels"]!.GetValue<bool>());
        Assert.Equal(1, saved["schemaVersion"]!.GetValue<int>());
    }

    [Fact]
    public void HotKeyRoundTrips()
    {
        var settings = new AppSettings { HistoryHotKey = new HotKey(0x42, HotKey.ModWin | HotKey.ModShift), ScreenshotHotKey = HotKey.Unset, Theme = AppTheme.Paper };
        var decoded = SettingsCodec.Decode(SettingsCodec.Parse(SettingsCodec.Encode(settings)));
        Assert.Equal(settings, decoded);
    }

    [Fact]
    public void NewerSchemaIsRefused()
    {
        var json = SettingsCodec.Parse(Encoding.UTF8.GetBytes("""{"schemaVersion": 2}"""));
        Assert.Throws<NotSupportedException>(() => SettingsCodec.Decode(json));
    }

    [Fact]
    public void HotKeyDisplayName()
    {
        using var _ = WithResolvedLanguage(PastePlus.Core.Localization.ResolvedAppLanguage.ZhHans);
        Assert.Equal("Ctrl+Alt+V", HotKey.HistoryDefault.ToString());
        Assert.Equal("未设置", HotKey.Unset.ToString());
    }

    [Fact]
    public void HistoryPreferencesAndRulesRoundTrip()
    {
        var binding = new QuickActionBinding
        {
            Action = QuickAction.Download, Source = QuickActionSource.Favorites, Position = 5,
            HotKey = new HotKey(0x35, HotKey.ModControl | HotKey.ModAlt),
        };
        var settings = new AppSettings
        {
            HistoryPanelPlacement = HistoryPanelPlacement.Top, QuickActions = [binding],
        };
        var decoded = SettingsCodec.Decode(SettingsCodec.Parse(SettingsCodec.Encode(settings)));
        Assert.Equal(HistoryPanelPlacement.Top, decoded.HistoryPanelPlacement);
        Assert.Equal(binding, Assert.Single(decoded.QuickActions));
        Assert.Empty(SettingsCodec.Decode(SettingsCodec.Parse("""{"quickActions": []}"""u8.ToArray())).QuickActions);
    }

    /// <summary>动作的写法和 mac 相同，两边的设置可以互相读。</summary>
    [Fact]
    public void SendToDeviceRuleRemembersItsDevice()
    {
        var binding = new QuickActionBinding { Action = QuickAction.SendToDevice, DeviceId = "a1b2c3d4e5f60718" };
        var node = SettingsCodec.Parse(SettingsCodec.Encode(new AppSettings { QuickActions = [binding] }));
        Assert.Equal(binding, Assert.Single(SettingsCodec.Decode(node).QuickActions));
        var rule = node["quickActions"]!.AsArray()[0]!.AsObject();
        Assert.Equal(("sendToDevice", "a1b2c3d4e5f60718"), ((string)rule["action"]!, (string)rule["deviceID"]!));
        // 其他动作不留多余的字段。
        var plain = SettingsCodec.Parse(SettingsCodec.Encode(new AppSettings { QuickActions = [new QuickActionBinding()] }));
        Assert.False(plain["quickActions"]!.AsArray()[0]!.AsObject().ContainsKey("deviceID"));
    }

    [Fact]
    public void InvalidRulesAreSkippedWithoutLosingValidRules()
    {
        var id = Guid.NewGuid().ToString();
        var json = $$"""{"historyPanelPlacement":"unknown","quickActions":[null,{"id":"bad"},{"id":"{{id}}","action":"paste","source":"text","position":2},{"id":"{{id}}","action":"download","source":"all","position":3}]}""";
        var decoded = SettingsCodec.Decode(SettingsCodec.Parse(Encoding.UTF8.GetBytes(json)));
        var rule = Assert.Single(decoded.QuickActions);
        Assert.Equal(2, rule.Position);
        Assert.Equal(HotKey.Unset, rule.HotKey);
        Assert.Equal(HistoryPanelPlacement.Bottom, decoded.HistoryPanelPlacement);
    }

    [Fact]
    public void RemovedInspectorSettingDoesNotReturnAfterSaving()
    {
        var original = SettingsCodec.Parse("""{"showHistoryInspector":true,"futureSetting":42}"""u8.ToArray());
        var saved = SettingsCodec.Parse(SettingsCodec.Encode(SettingsCodec.Decode(original), original));
        Assert.False(saved.ContainsKey("showHistoryInspector"));
        Assert.Equal(42, saved["futureSetting"]!.GetValue<int>());
    }

    [Fact]
    public void ScreenshotNumberingAndRadiusRoundTripWithoutRemovingFutureStyles()
    {
        var original = SettingsCodec.Parse("""{"screenshotStyle":{"numberedTextEnabled":true,"rectangleCornerRadius":18.5,"futureStyle":42}}"""u8.ToArray());
        var settings = SettingsCodec.Decode(original);
        Assert.True(settings.ScreenshotNumberedAnnotations);
        Assert.Equal(18.5, settings.ScreenshotRectangleCornerRadius);
        var saved = SettingsCodec.Parse(SettingsCodec.Encode(settings, original));
        Assert.Equal(settings, SettingsCodec.Decode(saved));
        Assert.Equal(42, saved["screenshotStyle"]!["futureStyle"]!.GetValue<int>());
        Assert.Equal(40, SettingsCodec.Decode(SettingsCodec.Parse("""{"screenshotStyle":{"rectangleCornerRadius":100}}"""u8.ToArray())).ScreenshotRectangleCornerRadius);
        Assert.Equal(0, SettingsCodec.Decode(SettingsCodec.Parse("""{"screenshotStyle":{"rectangleCornerRadius":"bad"}}"""u8.ToArray())).ScreenshotRectangleCornerRadius);
    }

    [Fact]
    public void ScreenshotElementSnapDelayRoundTripsClampsAndPreservesSiblings()
    {
        Assert.Equal(0, SettingsCodec.Decode(SettingsCodec.Parse("{}"u8.ToArray())).ScreenshotElementSnapDelayMs);

        var original = SettingsCodec.Parse("""{"screenshotStyle":{"elementSnapDelayMilliseconds":260,"futureSnapKey":"keep"}}"""u8.ToArray());
        var decoded = SettingsCodec.Decode(original);
        Assert.Equal(260, decoded.ScreenshotElementSnapDelayMs);

        var saved = SettingsCodec.Parse(SettingsCodec.Encode(decoded with { ScreenshotElementSnapDelayMs = 320 }, original));
        Assert.Equal(320, saved["screenshotStyle"]!["elementSnapDelayMilliseconds"]!.GetValue<int>());
        Assert.Equal("keep", saved["screenshotStyle"]!["futureSnapKey"]!.GetValue<string>());

        Assert.Equal(5, SettingsCodec.Decode(SettingsCodec.Parse("""{"screenshotStyle":{"elementSnapDelayMilliseconds":5}}"""u8.ToArray())).ScreenshotElementSnapDelayMs);
        Assert.Equal(0, SettingsCodec.Decode(SettingsCodec.Parse("""{"screenshotStyle":{"elementSnapDelayMilliseconds":-30}}"""u8.ToArray())).ScreenshotElementSnapDelayMs);
        // 老用户保存过的 140 原样保留，不擅自改成新默认值。
        Assert.Equal(140, SettingsCodec.Decode(SettingsCodec.Parse("""{"screenshotStyle":{"elementSnapDelayMilliseconds":140}}"""u8.ToArray())).ScreenshotElementSnapDelayMs);
        Assert.Equal(1000, SettingsCodec.Decode(SettingsCodec.Parse("""{"screenshotStyle":{"elementSnapDelayMilliseconds":5000}}"""u8.ToArray())).ScreenshotElementSnapDelayMs);
        Assert.Equal(0, SettingsCodec.Decode(SettingsCodec.Parse("""{"screenshotStyle":{"elementSnapDelayMilliseconds":"bad"}}"""u8.ToArray())).ScreenshotElementSnapDelayMs);
        Assert.Equal(0, SettingsCodec.Decode(SettingsCodec.Parse("""{"screenshotStyle":{"elementSnapDelayMilliseconds":null}}"""u8.ToArray())).ScreenshotElementSnapDelayMs);
    }

    [Fact]
    public void ExportDirectoryPathRoundTripsAndPreservesLegacyRecordingSaveSettings()
    {
        // 旧版 JSON 缺少 exportDirectoryPath 时回落为空字符串，原有录屏保存设置原样保留。
        var legacy = SettingsCodec.Decode(SettingsCodec.Parse(Encoding.UTF8.GetBytes(
            """{"screenRecordSettings":{"outputDirectoryPath":"D:\\Videos\\Clips","askOutputPathEveryTime":false}}""")));
        Assert.Equal("", legacy.ExportDirectoryPath);
        Assert.Equal(@"D:\Videos\Clips", legacy.Recording.Directory);
        Assert.False(legacy.Recording.AskOutputPath);

        // 非法类型 / null / 空白均回落为空字符串。
        Assert.Equal("", SettingsCodec.Decode(SettingsCodec.Parse("""{"exportDirectoryPath":123}"""u8.ToArray())).ExportDirectoryPath);
        Assert.Equal("", SettingsCodec.Decode(SettingsCodec.Parse("""{"exportDirectoryPath":null}"""u8.ToArray())).ExportDirectoryPath);
        Assert.Equal("", SettingsCodec.Decode(SettingsCodec.Parse("""{"exportDirectoryPath":"   "}"""u8.ToArray())).ExportDirectoryPath);

        // 正常往返并去掉首尾空白，同时不破坏相邻字段与录屏设置。
        var updated = legacy with { ExportDirectoryPath = @"  D:\Exports\PastePlus  " };
        var encoded = SettingsCodec.Parse(SettingsCodec.Encode(updated));
        Assert.Equal(@"D:\Exports\PastePlus", encoded["exportDirectoryPath"]!.GetValue<string>());
        Assert.Equal(@"D:\Videos\Clips", encoded["screenRecordSettings"]!["outputDirectoryPath"]!.GetValue<string>());
        Assert.False(encoded["screenRecordSettings"]!["askOutputPathEveryTime"]!.GetValue<bool>());

        var decoded = SettingsCodec.Decode(encoded);
        Assert.Equal(@"D:\Exports\PastePlus", decoded.ExportDirectoryPath);
        Assert.Equal(@"D:\Videos\Clips", decoded.Recording.Directory);
        Assert.False(decoded.Recording.AskOutputPath);
    }

    [Fact]
    public void ImageExportFormatRoundTripsFallsBackAndPreservesUnknownKeys()
    {
        Assert.Equal(ImageExportFormat.Png, new AppSettings().ImageExportFormat);
        Assert.Equal(ImageExportFormat.Png, SettingsCodec.Decode(SettingsCodec.Parse("{}"u8.ToArray())).ImageExportFormat);
        Assert.Equal(ImageExportFormat.Png, SettingsCodec.Decode(SettingsCodec.Parse("""{"imageExportFormat":"png"}"""u8.ToArray())).ImageExportFormat);
        Assert.Equal(ImageExportFormat.Jpeg, SettingsCodec.Decode(SettingsCodec.Parse("""{"imageExportFormat":"jpeg"}"""u8.ToArray())).ImageExportFormat);
        Assert.Equal(ImageExportFormat.Jpeg, SettingsCodec.Decode(SettingsCodec.Parse("""{"imageExportFormat":"jpg"}"""u8.ToArray())).ImageExportFormat);
        Assert.Equal(ImageExportFormat.Jpeg, SettingsCodec.Decode(SettingsCodec.Parse("""{"imageExportFormat":"JPEG"}"""u8.ToArray())).ImageExportFormat);
        Assert.Equal(ImageExportFormat.Png, SettingsCodec.Decode(SettingsCodec.Parse("""{"imageExportFormat":"heic"}"""u8.ToArray())).ImageExportFormat);
        Assert.Equal(ImageExportFormat.Png, SettingsCodec.Decode(SettingsCodec.Parse("""{"imageExportFormat":123}"""u8.ToArray())).ImageExportFormat);

        var original = SettingsCodec.Parse("""{"futureMacKey":"keep","imageExportFormat":"jpg"}"""u8.ToArray());
        var decoded = SettingsCodec.Decode(original);
        Assert.Equal(ImageExportFormat.Jpeg, decoded.ImageExportFormat);

        var saved = SettingsCodec.Parse(SettingsCodec.Encode(decoded, original));
        Assert.Equal("jpeg", saved["imageExportFormat"]!.GetValue<string>());
        Assert.Equal("keep", saved["futureMacKey"]!.GetValue<string>());

        var savedPng = SettingsCodec.Parse(SettingsCodec.Encode(decoded with { ImageExportFormat = ImageExportFormat.Png }, original));
        Assert.Equal("png", savedPng["imageExportFormat"]!.GetValue<string>());
        Assert.Equal("keep", savedPng["futureMacKey"]!.GetValue<string>());
    }

    [Fact]
    public void RecordingDurationDefaultsTo30AllowsUnlimitedMp4AndProtectsGif()
    {
        Assert.Equal(30, new AppSettings().Recording.Duration);
        Assert.Equal(30, SettingsCodec.Decode(SettingsCodec.Parse("{}"u8.ToArray())).Recording.Duration);

        // 0 表示不限时长（仅允许 MP4，含 macOS 写入的浮点 0.0）
        Assert.Equal(0, SettingsCodec.Decode(SettingsCodec.Parse("""{"screenRecordSettings":{"durationSeconds":0,"exportFormat":"mp4"}}"""u8.ToArray())).Recording.Duration);
        Assert.Equal(0, SettingsCodec.Decode(SettingsCodec.Parse("""{"screenRecordSettings":{"durationSeconds":0.0}}"""u8.ToArray())).Recording.Duration);

        // GIF 绝不允许不限时长，0 回落到 30
        var gifZero = SettingsCodec.Decode(SettingsCodec.Parse("""{"screenRecordSettings":{"durationSeconds":0,"exportFormat":"gif"}}"""u8.ToArray()));
        Assert.True(gifZero.Recording.Gif);
        Assert.Equal(30, gifZero.Recording.Duration);

        // 负数回落 30，超过 1800 夹紧到 1800
        Assert.Equal(30, SettingsCodec.Decode(SettingsCodec.Parse("""{"screenRecordSettings":{"durationSeconds":-5}}"""u8.ToArray())).Recording.Duration);
        Assert.Equal(1800, SettingsCodec.Decode(SettingsCodec.Parse("""{"screenRecordSettings":{"durationSeconds":2500}}"""u8.ToArray())).Recording.Duration);
        Assert.Equal(1, SettingsCodec.Decode(SettingsCodec.Parse("""{"screenRecordSettings":{"durationSeconds":1}}"""u8.ToArray())).Recording.Duration);

        // 编码时对 GIF+0 也做保护
        var encodedGif = SettingsCodec.Parse(SettingsCodec.Encode(new AppSettings { Recording = new() { Gif = true, Duration = 0 } }));
        Assert.Equal(30, encodedGif["screenRecordSettings"]!["durationSeconds"]!.GetValue<int>());

        var encodedMp4 = SettingsCodec.Parse(SettingsCodec.Encode(new AppSettings { Recording = new() { Gif = false, Duration = 0 } }));
        Assert.Equal(0, encodedMp4["screenRecordSettings"]!["durationSeconds"]!.GetValue<int>());
    }

    [Fact]
    public void PostSelectionActionQuickPresetsAndM2StyleRoundTripSafely()
    {
        // 旧版配置缺失新字段时保持安全默认值，零破坏升级。
        var legacy = SettingsCodec.Decode(SettingsCodec.Parse("""{"screenshotStyle":{"numberedTextEnabled":true}}"""u8.ToArray()));
        Assert.Equal(ScreenshotPostSelectionAction.Annotate, legacy.ScreenshotPostSelectionAction);
        Assert.Empty(legacy.ScreenshotQuickPresets);
        Assert.Equal(PastePlus.Core.Presentation.CaptureTool.Rectangle, legacy.ScreenshotLastAnnotationTool);
        Assert.True(legacy.ScreenshotRememberLastAnnotationTool);
        Assert.Equal(PastePlus.Core.Presentation.CaptureTool.Rectangle, legacy.ScreenshotDefaultAnnotationTool);
        Assert.Equal(PastePlus.Core.Presentation.HighlighterStyle.Freehand, legacy.ScreenshotHighlighterStyle);
        Assert.Equal(0.38, legacy.ScreenshotHighlighterOpacity, 6);
        Assert.Equal(PastePlus.Core.Presentation.EraserMode.Vector, legacy.ScreenshotEraserMode);

        // 未知工具名、非法动作与越界透明度均安全回落/夹紧。
        var malformed = SettingsCodec.Decode(SettingsCodec.Parse("""
        {
          "screenshotStyle": {
            "postSelectionAction": "unknown",
            "lastAnnotationTool": "laser",
            "defaultAnnotationTool": "select",
            "highlighterStyle": "glow",
            "highlighterOpacity": 0.99,
            "eraserMode": "magic",
            "futureToolPref": "keep"
          },
          "screenshotQuickPresets": [
            null,
            {"id": "not-a-guid", "action": "copy"},
            {"id": "11111111-1111-1111-1111-111111111111", "action": "annotate"},
            {"id": "22222222-2222-2222-2222-222222222222", "name": "Pin Clean", "action": "pin", "applyStyle": false}
          ]
        }
        """u8.ToArray()));
        Assert.Equal(ScreenshotPostSelectionAction.Annotate, malformed.ScreenshotPostSelectionAction);
        Assert.Equal(PastePlus.Core.Presentation.CaptureTool.Rectangle, malformed.ScreenshotLastAnnotationTool);
        Assert.Equal(PastePlus.Core.Presentation.CaptureTool.Rectangle, malformed.ScreenshotDefaultAnnotationTool);
        Assert.Equal(PastePlus.Core.Presentation.HighlighterStyle.Freehand, malformed.ScreenshotHighlighterStyle);
        Assert.Equal(0.7, malformed.ScreenshotHighlighterOpacity, 6);
        Assert.Equal(PastePlus.Core.Presentation.EraserMode.Vector, malformed.ScreenshotEraserMode);
        var validPreset = Assert.Single(malformed.ScreenshotQuickPresets);
        Assert.Equal("Pin Clean", validPreset.Name);
        Assert.Equal(ScreenshotPostSelectionAction.Pin, validPreset.Action);
        Assert.False(validPreset.ApplyStyle);
        Assert.Null(validPreset.HotKey);

        // 完整往返并保留未知键与 schemaVersion = 1。
        var presetId = Guid.NewGuid();
        var original = SettingsCodec.Parse("""{"futureTop":"yes","screenshotStyle":{"futureStyle":"keep"}}"""u8.ToArray());
        var configured = new AppSettings
        {
            ScreenshotPostSelectionAction = ScreenshotPostSelectionAction.Save,
            ScreenshotLastAnnotationTool = PastePlus.Core.Presentation.CaptureTool.StepStamp,
            ScreenshotRememberLastAnnotationTool = false,
            ScreenshotDefaultAnnotationTool = PastePlus.Core.Presentation.CaptureTool.Highlighter,
            ScreenshotHighlighterStyle = PastePlus.Core.Presentation.HighlighterStyle.Rectangle,
            ScreenshotHighlighterOpacity = 0.52,
            ScreenshotEraserMode = PastePlus.Core.Presentation.EraserMode.RestoreMask,
            ScreenshotQuickPresets =
            [
                new ScreenshotQuickPreset
                {
                    Id = presetId,
                    Name = "Save Raw",
                    Action = ScreenshotPostSelectionAction.Save,
                    ApplyStyle = false,
                    SaveDirectoryPath = @"D:\Captures",
                    HotKey = new HotKey(0x31, HotKey.ModControl | HotKey.ModAlt),
                },
            ],
        };
        var encoded = SettingsCodec.Parse(SettingsCodec.Encode(configured, original));
        Assert.Equal(1, encoded["schemaVersion"]!.GetValue<int>());
        Assert.Equal("yes", encoded["futureTop"]!.GetValue<string>());
        Assert.Equal("keep", encoded["screenshotStyle"]!["futureStyle"]!.GetValue<string>());
        Assert.Equal("save", encoded["screenshotStyle"]!["postSelectionAction"]!.GetValue<string>());
        Assert.Equal("stepStamp", encoded["screenshotStyle"]!["lastAnnotationTool"]!.GetValue<string>());
        Assert.Equal("highlighter", encoded["screenshotStyle"]!["defaultAnnotationTool"]!.GetValue<string>());
        Assert.Equal("rectangle", encoded["screenshotStyle"]!["highlighterStyle"]!.GetValue<string>());
        Assert.Equal(0.52, encoded["screenshotStyle"]!["highlighterOpacity"]!.GetValue<double>(), 6);
        Assert.Equal("restoreMask", encoded["screenshotStyle"]!["eraserMode"]!.GetValue<string>());

        var decoded = SettingsCodec.Decode(encoded);
        Assert.Equal(ScreenshotPostSelectionAction.Save, decoded.ScreenshotPostSelectionAction);
        Assert.Equal(PastePlus.Core.Presentation.CaptureTool.StepStamp, decoded.ScreenshotLastAnnotationTool);
        Assert.False(decoded.ScreenshotRememberLastAnnotationTool);
        Assert.Equal(PastePlus.Core.Presentation.CaptureTool.Highlighter, decoded.ScreenshotDefaultAnnotationTool);
        Assert.Equal(PastePlus.Core.Presentation.HighlighterStyle.Rectangle, decoded.ScreenshotHighlighterStyle);
        Assert.Equal(0.52, decoded.ScreenshotHighlighterOpacity, 6);
        Assert.Equal(PastePlus.Core.Presentation.EraserMode.RestoreMask, decoded.ScreenshotEraserMode);
        var decodedPreset = Assert.Single(decoded.ScreenshotQuickPresets);
        Assert.Equal(presetId, decodedPreset.Id);
        Assert.Equal("Save Raw", decodedPreset.Name);
        Assert.Equal(ScreenshotPostSelectionAction.Save, decodedPreset.Action);
        Assert.False(decodedPreset.ApplyStyle);
        Assert.Equal(@"D:\Captures", decodedPreset.SaveDirectoryPath);
        Assert.Equal(new HotKey(0x31, HotKey.ModControl | HotKey.ModAlt), decodedPreset.HotKey);
    }

    [Fact]
    public void M3AndM4SettingsKeysRoundTripWithSafeUpgradeDefaults()
    {
        // 旧版配置缺失 M3/M4 键时安全取默认值，点击穿透快捷键默认绑定为 Ctrl+Alt+Shift+P。
        var legacy = SettingsCodec.Decode(SettingsCodec.Parse("""{"schemaVersion":1,"screenshotStyle":{"numberedTextEnabled":true}}"""u8.ToArray()));
        Assert.True(legacy.ScreenshotHdrToneMapping);
        Assert.True(legacy.RestorePinsOnLaunch);
        Assert.Equal(HotKey.PinClickThroughToggleDefault, legacy.PinClickThroughToggleHotKey);

        // 非法类型回落到默认值，且不破坏已有键。
        var malformed = SettingsCodec.Decode(SettingsCodec.Parse(
            """{"restorePinsOnLaunch":"yes","pinClickThroughToggleHotKey":{"keyCode":-1},"screenshotStyle":{"hdrToneMappingEnabled":123}}"""u8.ToArray()));
        Assert.True(malformed.ScreenshotHdrToneMapping);
        Assert.True(malformed.RestorePinsOnLaunch);
        Assert.Equal(HotKey.PinClickThroughToggleDefault, malformed.PinClickThroughToggleHotKey);

        var original = SettingsCodec.Parse("""{"futureRoot":"keep","screenshotStyle":{"futureStyle":"keep"}}"""u8.ToArray());
        var configured = new AppSettings
        {
            ScreenshotHdrToneMapping = false,
            RestorePinsOnLaunch = false,
            PinClickThroughToggleHotKey = new HotKey(0x50, HotKey.ModControl | HotKey.ModShift),
        };
        var encoded = SettingsCodec.Parse(SettingsCodec.Encode(configured, original));
        Assert.Equal(1, encoded["schemaVersion"]!.GetValue<int>());
        Assert.Equal("keep", encoded["futureRoot"]!.GetValue<string>());
        Assert.Equal("keep", encoded["screenshotStyle"]!["futureStyle"]!.GetValue<string>());
        Assert.False(encoded["screenshotStyle"]!["hdrToneMappingEnabled"]!.GetValue<bool>());
        Assert.False(encoded["restorePinsOnLaunch"]!.GetValue<bool>());
        Assert.NotNull(encoded["pinClickThroughToggleHotKey"]);

        var decoded = SettingsCodec.Decode(encoded);
        Assert.False(decoded.ScreenshotHdrToneMapping);
        Assert.False(decoded.RestorePinsOnLaunch);
        Assert.Equal(new HotKey(0x50, HotKey.ModControl | HotKey.ModShift), decoded.PinClickThroughToggleHotKey);

        // 显式清空快捷键时写回 Unset 并在下次解码时保留 Unset，不退回默认值。
        var cleared = SettingsCodec.Parse(SettingsCodec.Encode(decoded with { PinClickThroughToggleHotKey = HotKey.Unset }, encoded));
        Assert.True(cleared.ContainsKey("pinClickThroughToggleHotKey"));
        var decodedCleared = SettingsCodec.Decode(cleared);
        Assert.False(decodedCleared.PinClickThroughToggleHotKey.IsAssigned);
        Assert.Equal(HotKey.Unset, decodedCleared.PinClickThroughToggleHotKey);
    }

    [Fact]
    public void ReceiveBetaUpdatesDefaultsFalseAndRoundTrips()
    {
        var legacy = SettingsCodec.Decode(SettingsCodec.Parse("""{"schemaVersion":1}"""u8.ToArray()));
        Assert.False(legacy.ReceiveBetaUpdates);

        var enabled = new AppSettings { ReceiveBetaUpdates = true };
        var encoded = SettingsCodec.Parse(SettingsCodec.Encode(enabled));
        Assert.True(encoded["windowsReceiveBetaUpdates"]!.GetValue<bool>());
        Assert.True(SettingsCodec.Decode(encoded).ReceiveBetaUpdates);
    }

    [Fact]
    public void CaptureOccludedWindowsDefaultsFalseAndRoundTripsInScreenshotStyle()
    {
        var legacy = SettingsCodec.Decode(SettingsCodec.Parse("""{"schemaVersion":1,"screenshotStyle":{"cornerRadius":8}}"""u8.ToArray()));
        Assert.False(legacy.ScreenshotCaptureOccludedWindows);

        var malformed = SettingsCodec.Decode(SettingsCodec.Parse("""{"schemaVersion":1,"screenshotStyle":{"captureOccludedWindows":"yes"}}"""u8.ToArray()));
        Assert.False(malformed.ScreenshotCaptureOccludedWindows);

        var enabled = new AppSettings { ScreenshotCaptureOccludedWindows = true };
        var encoded = SettingsCodec.Parse(SettingsCodec.Encode(enabled));
        Assert.True(encoded["screenshotStyle"]!["captureOccludedWindows"]!.GetValue<bool>());
        Assert.True(SettingsCodec.Decode(encoded).ScreenshotCaptureOccludedWindows);
    }
}
