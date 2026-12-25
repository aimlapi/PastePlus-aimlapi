using System.Text.Json;
using System.Text.Json.Nodes;
using PastePlus.Core.Agents;
using PastePlus.Core.Services;

namespace PastePlus.Core.Settings;

/// <summary>
/// 设置的 JSON 编解码。键名与 mac 版 PersistentSettings 一致。
/// </summary>
/// <remarks>
/// 两条规则保证以后加功能不用做数据迁移：
/// 1. 读取时每个字段缺失或类型不对都回落到默认值；
/// 2. 写回时保留原 JSON 里不认识的键（例如更新版本写入的字段），只覆盖本版本管理的键。
/// 这里手写读写而不用反射序列化，是为了兼容 Native AOT，也让每个字段的默认值一目了然。
/// </remarks>
public static class SettingsCodec
{
    public const int SchemaVersion = 1;
    private static readonly JsonObject EmptyJsonObject = new();

    public static JsonObject Parse(byte[]? payload)
    {
        if (payload is null || payload.Length == 0) return new JsonObject();
        try
        {
            return JsonNode.Parse(payload) as JsonObject ?? new JsonObject();
        }
        catch (JsonException error)
        {
            Diagnostics.Log.Warn($"设置 JSON 解析失败，回落到默认值：{error.Message}");
            return new JsonObject();
        }
    }

    public static AppSettings Decode(JsonObject root)
    {
        var version = ReadInt(root, "schemaVersion") ?? 1;
        if (version > SchemaVersion)
        {
            throw new NotSupportedException(L(
                $"设置版本 {version} 比当前程序支持的版本更新，请升级 PastePlus。",
                $"Settings version {version} is newer than this version of PastePlus supports. Please update PastePlus."));
        }

        var defaults = new AppSettings();
        var limits = DecodeLimits(root["historyLimits"] as JsonObject);
        var screenshot = root["screenshotStyle"] as JsonObject;
        var screenshotNode = screenshot ?? EmptyJsonObject;
        var recording = root["screenRecordSettings"] as JsonObject ?? new JsonObject();
        var recordGif = ReadString(recording, "exportFormat") == "gif";
        var (themeStyle, themePalettes, themeStyleOpacity, themeStyleSolidity) = DecodeTwoLayerTheme(root);
        return new AppSettings
        {
            Recording = new RecordingPreferences
            {
                Duration = DecodeRecordingDuration(recording, recordGif),
                Fps = ReadInt(recording, "framesPerSecond") is 10 or 15 or 24 or 30 or 60 ? ReadInt(recording, "framesPerSecond")!.Value : 15,
                Gif = recordGif, Cursor = ReadBool(recording, "showsCursor") ?? true,
                Clicks = ReadBool(recording, "showClickEffects") ?? true, Keys = ReadBool(recording, "showKeyHUD") ?? true,
                Countdown = ReadBool(recording, "countdownEnabled") ?? true, AutoZoom = ReadBool(recording, "autoZoomEnabled") ?? false,
                Intensity = Math.Clamp(ReadInt(recording, "windowsZoomIntensity") ?? 1, 0, 2), Sensitivity = Math.Clamp(ReadInt(recording, "windowsZoomSensitivity") ?? 1, 0, 2),
                HighQuality = ReadString(recording, "quality") != "low", Directory = ReadString(recording, "outputDirectoryPath") ?? "",
                Microphone = ReadBool(recording, "microphoneEnabled") ?? false,
                SystemAudio = ReadBool(recording, "recordSystemAudio") ?? false,
                AskOutputPath = ReadBool(recording, "askOutputPathEveryTime") ?? true,
            },
            ExportDirectoryPath = ReadString(root, "exportDirectoryPath")?.Trim() ?? "",
            MarkdownExportDirectoryPath = ReadString(root, "markdownExportDirectoryPath")?.Trim() ?? "",
            ImageExportFormat = DecodeImageExportFormat(ReadString(root, "imageExportFormat")),
            OcrEnginePreference = DecodeOcrEngine(ReadString(root, "ocrEngine")),
            OcrModelVariant = DecodeOcrModelVariant(ReadString(root, "ocrModelVariant")),
            OcrIdleReleaseSeconds = OcrEngineRelease.Normalize(ReadInt(root, "ocrIdleReleaseSeconds") ?? defaults.OcrIdleReleaseSeconds),
            CollageLayout = Math.Clamp(ReadInt(root, "windowsCollageLayout") ?? 7, 0, 9), CollageAspect = Math.Clamp(ReadInt(root, "windowsCollageAspect") ?? 0, 0, 4),
            CollageScale = Math.Clamp(ReadInt(root, "windowsCollageScale") ?? 1, 1, 3), CollageGap = Math.Clamp(ReadInt(root, "windowsCollageGap") ?? 0, 0, 120),
            CollageRadius = Math.Clamp(ReadInt(root, "windowsCollageRadius") ?? 0, 0, 200), CollagePadding = Math.Clamp(ReadInt(root, "windowsCollagePadding") ?? 0, 0, 120), CollageBackground = Math.Clamp(ReadInt(root, "windowsCollageBackground") ?? 0, 0, 2),
            CollageBorder = Math.Clamp(ReadInt(root, "windowsCollageBorder") ?? 0, 0, 40), CollageCanvasRadius = Math.Clamp(ReadInt(root, "windowsCollageCanvasRadius") ?? 0, 0, 200),
            CollageBackgroundColor = (uint)Math.Clamp(ReadLong(root, "windowsCollageBackgroundColor") ?? 0, 0, uint.MaxValue),
            CollageBorderColor = (uint)Math.Clamp(ReadLong(root, "windowsCollageBorderColor") ?? uint.MaxValue, 0, uint.MaxValue),
            CollageBackgroundImage = ReadString(root, "windowsCollageBackgroundImage") ?? "", CollageFavorites = ReadString(root, "windowsCollageFavorites") ?? "",
            ScreenshotSizesByDisplay = ReadString(root, "windowsScreenshotSizesByDisplay") ?? "{}",
            HistoryLimits = limits.IsValid ? limits : ClipboardHistoryLimits.Default,
            AutoCheckUpdates = ReadBool(root, "windowsAutoCheckUpdates") ?? defaults.AutoCheckUpdates,
            AutoInstallUpdates = ReadBool(root, "windowsAutoInstallUpdates") ?? defaults.AutoInstallUpdates,
            ReceiveBetaUpdates = ReadBool(root, "windowsReceiveBetaUpdates") ?? defaults.ReceiveBetaUpdates,
            IsMonitoringPaused = ReadBool(root, "isMonitoringPaused") ?? defaults.IsMonitoringPaused,
            AutoHidePanels = ReadBool(root, "autoHidePanels") ?? defaults.AutoHidePanels,
            TakeOverWinV = ReadBool(root, "windowsTakeOverWinV") ?? defaults.TakeOverWinV,
            RestorePinsOnLaunch = ReadBool(root, "restorePinsOnLaunch") ?? defaults.RestorePinsOnLaunch,
            PinClickThroughToggleHotKey = DecodeHotKey(root["pinClickThroughToggleHotKey"] as JsonObject) ?? defaults.PinClickThroughToggleHotKey,
            HistoryHotKey = DecodeHotKey(root["historyHotKey"] as JsonObject) ?? defaults.HistoryHotKey,
            ScreenshotHotKey = DecodeHotKey(root["screenshotHotKey"] as JsonObject) ?? defaults.ScreenshotHotKey,
            ScreenshotNumberedAnnotations = screenshot is not null && ReadBool(screenshot, "numberedTextEnabled") == true,
            ScreenshotAnnotationColor = Presentation.AnnotationColors.Decode(screenshot is null ? null : ReadString(screenshot, "annotationColor")) ?? Presentation.AnnotationColors.Default,
            ScreenshotCustomColor = Presentation.AnnotationColors.Decode(screenshot is null ? null : ReadString(screenshot, "customAnnotationColor")),
            ScreenshotRectangleCornerRadius = ReadDoubleFlexible(screenshotNode, "rectangleCornerRadius", 0, 0, 40),
            ScreenshotOutputRadius = ReadDouble(screenshotNode, "cornerRadius", 0, 0, 200),
            ScreenshotPadding = (int)ReadDouble(screenshotNode, "contentPadding", 24, 0, 120),
            ScreenshotShadow = screenshot is not null && ReadBool(screenshot, "shadowEnabled") == true,
            ScreenshotMemory = ReadBool(root, "screenshotMemoryEnabled") ?? true,
            ScreenshotRenumber = ReadBool(screenshotNode, "renumberNumberedTextOnDelete") ?? true,
            ScreenshotHdrToneMapping = screenshot is null ? defaults.ScreenshotHdrToneMapping : ReadBool(screenshot, "hdrToneMappingEnabled") ?? defaults.ScreenshotHdrToneMapping,
            ScreenshotCaptureOccludedWindows = screenshot is not null && ReadBool(screenshot, "captureOccludedWindows") == true,
            ScreenshotElementSnapDelayMs = DecodeElementSnapDelayMs(screenshot),
            ScreenshotPostSelectionAction = DecodePostSelectionAction(screenshot is null ? null : ReadString(screenshot, "postSelectionAction")),
            ScreenshotQuickPresets = DecodeQuickPresets(root["screenshotQuickPresets"] as JsonArray),
            ScreenshotLastAnnotationTool = DecodeAnnotationTool(screenshot is null ? null : ReadString(screenshot, "lastAnnotationTool")),
            ScreenshotRememberLastAnnotationTool = screenshot is null ? true : ReadBool(screenshot, "rememberLastAnnotationTool") ?? true,
            ScreenshotDefaultAnnotationTool = DecodeAnnotationTool(screenshot is null ? null : ReadString(screenshot, "defaultAnnotationTool")),
            ScreenshotHighlighterStyle = DecodeHighlighterStyle(screenshot is null ? null : ReadString(screenshot, "highlighterStyle")),
            ScreenshotHighlighterOpacity = screenshot is null
                ? Presentation.CaptureAnnotation.DefaultHighlighterOpacity
                : ReadDoubleFlexible(screenshot, "highlighterOpacity", Presentation.CaptureAnnotation.DefaultHighlighterOpacity,
                    Presentation.CaptureAnnotation.MinHighlighterOpacity, Presentation.CaptureAnnotation.MaxHighlighterOpacity),
            ScreenshotEraserMode = DecodeEraserMode(screenshot is null ? null : ReadString(screenshot, "eraserMode")),
            ScreenshotBackground = (uint)Math.Clamp(ReadLong(root, "windowsScreenshotBackground") ?? 0, 0, uint.MaxValue),
            ScreenshotStrokeSize = ReadDouble(root, "windowsScreenshotStrokeSize", 4.8, 1, 20),
            ScreenshotTextSize = ReadDouble(root, "windowsScreenshotTextSize", 18, 10, 72),
            ScreenshotBackdropPreset = DecodeBackdropPreset(ReadString(screenshotNode, "backdropPreset")),
            ScreenshotWindowChrome = DecodeWindowChrome(ReadString(screenshotNode, "windowChrome")),
            TranslationEndpoint = ReadString(root, "translationEndpoint") ?? defaults.TranslationEndpoint,
            TranslationModel = ReadString(root, "translationModel") ?? defaults.TranslationModel,
            ScreenshotTranslationProviderID = ReadString(root, "screenshotTranslationProviderID")?.Trim() ?? defaults.ScreenshotTranslationProviderID,
            OcrHotKey = DecodeHotKey(root["ocrHotKey"] as JsonObject) ?? defaults.OcrHotKey,
            TranslateHotKey = DecodeHotKey(root["translateScreenshotHotKey"] as JsonObject ?? root["translateHotKey"] as JsonObject) ?? defaults.TranslateHotKey,
            RecordHotKey = DecodeHotKey(root["recordScreenshotHotKey"] as JsonObject ?? root["recordHotKey"] as JsonObject) ?? defaults.RecordHotKey,
            CollageHotKey = DecodeHotKey(root["collageHotKey"] as JsonObject) ?? defaults.CollageHotKey,
            TodoHotKey = DecodeHotKey(root["todoHotKey"] as JsonObject) ?? defaults.TodoHotKey,
            PinHotKey = DecodeHotKey(root["pinHotKey"] as JsonObject) ?? defaults.PinHotKey,
            CopyHotKey = DecodeHotKey(root["copyHotKey"] as JsonObject) ?? defaults.CopyHotKey,
            FavoriteHotKey = DecodeHotKey(root["favoriteHotKey"] as JsonObject) ?? defaults.FavoriteHotKey,
            ScreenshotSaveHotKey = DecodeHotKey(root["screenshotSaveHotKey"] as JsonObject) ?? defaults.ScreenshotSaveHotKey,
            ScreenshotLongCaptureHotKey = DecodeHotKey(root["screenshotLongCaptureHotKey"] as JsonObject) ?? defaults.ScreenshotLongCaptureHotKey,
            // 与 macOS PersistentModels.swift 键名 screenshotOCRHotKey 严格对齐；同时兼容小写 screenshotOcrHotKey 读取。
            ScreenshotOcrHotKey = DecodeHotKey(root["screenshotOCRHotKey"] as JsonObject ?? root["screenshotOcrHotKey"] as JsonObject) ?? defaults.ScreenshotOcrHotKey,
            ScreenshotTranslateHotKey = DecodeHotKey(root["screenshotTranslateHotKey"] as JsonObject) ?? defaults.ScreenshotTranslateHotKey,
            ScreenshotRecordHotKey = DecodeHotKey(root["screenshotRecordHotKey"] as JsonObject) ?? defaults.ScreenshotRecordHotKey,
            ScreenshotColorPickerHotKey = DecodeHotKey(root["screenshotColorPickerHotKey"] as JsonObject) ?? defaults.ScreenshotColorPickerHotKey,
            PreviousRegionHotKey = DecodeHotKey(root["previousScreenshotRegionHotKey"] as JsonObject) ?? defaults.PreviousRegionHotKey,
            NextRegionHotKey = DecodeHotKey(root["nextScreenshotRegionHotKey"] as JsonObject) ?? defaults.NextRegionHotKey,
            ThemeStyle = themeStyle,
            ThemePalettes = themePalettes,
            ThemeStyleSurfaceOpacity = themeStyleOpacity,
            ThemeStyleSurfaceSolidity = themeStyleSolidity,
            PanelBackdrop = Presentation.PanelBackdropCodec.Decode(root[Presentation.PanelBackdropCodec.JsonKey]),
            ClotheslineRailSoftness = Presentation.ClotheslineRailSoftnessCodec.DecodeFrom(root),
            SoundFeedback = SoundFeedbackCodec.Decode(root[SoundFeedbackCodec.JsonKey]),
            Sync = DecodeSync(root["sync"] as JsonObject),
            Language = Localization.AppLocalization.Decode(ReadString(root, "language")),
            HistoryPanelStyle = DecodePanelStyle(ReadString(root, "historyPanelStyle")) ?? defaults.HistoryPanelStyle,
            HistoryPanelPlacement = ReadString(root, "historyPanelPlacement") == "top" ? HistoryPanelPlacement.Top : HistoryPanelPlacement.Bottom,
            HistoryTabs = DecodeHistoryTabs(root["historyTabs"] as JsonObject),
            OpenTodoInHistoryPanel = ReadBool(root, "openTodoInHistoryPanel") ?? defaults.OpenTodoInHistoryPanel,
            LastHistoryTab = DecodeHistoryTab(ReadString(root, "lastHistoryTab")),
            IndexClipboardImagesWithOcr = ReadBool(root, "indexClipboardImagesWithOCR") ?? defaults.IndexClipboardImagesWithOcr,
            PasteQueueNextHotKey = DecodeHotKey(root["pasteQueueNextHotKey"] as JsonObject) ?? defaults.PasteQueueNextHotKey,
            PastePlainTextHotKey = DecodeHotKey(root["pastePlainTextHotKey"] as JsonObject) ?? defaults.PastePlainTextHotKey,
            CustomAgentDescriptors = DecodeCustomAgentDescriptors(root["customAgentDescriptors"] as JsonArray),
            PreferredOutboundAgentID = ReadNonEmptyString(root, "preferredOutboundAgentID") ?? defaults.PreferredOutboundAgentID,
            AgentImageMaxPixelEdge = Math.Clamp(ReadInt(root, "agentImageMaxPixelEdge") ?? defaults.AgentImageMaxPixelEdge, 640, 4096),
            EnableAgentCli = ReadBool(root, "enableAgentCLI") ?? defaults.EnableAgentCli,
            AgentEndpoints = DecodeAgentEndpoints(root["agentEndpoints"] as JsonArray),
            ActiveAgentProviderID = ReadString(root, "activeAgentProviderID")?.Trim() ?? defaults.ActiveAgentProviderID,
            LocalAgentCliPreferences = DecodeCliPreferences(root["localAgentCLIPreferences"] as JsonArray),
            SendImageToAgent = ReadBool(root, "sendImageToAgent") ?? defaults.SendImageToAgent,
            HasAcceptedRemoteAgentPrivacyNotice = ReadBool(root, "hasAcceptedRemoteAgentPrivacyNotice") ?? defaults.HasAcceptedRemoteAgentPrivacyNotice,
            TodoPanelOnLeft = ReadString(root, "todoPanelPlacement") == "left",
            QuickActions = DecodeQuickActions(root["quickActions"] as JsonArray),
            Guidance = DecodeGuidance(root["settingsGuidance"] as JsonObject),
        }.NormalizeHistoryTabs();
    }

    /// <summary>把设置写回 <paramref name="original"/> 的副本，未知键原样保留。</summary>
    public static byte[] Encode(AppSettings settings, JsonObject? original = null)
    {
        var root = original?.DeepClone() as JsonObject ?? new JsonObject();
        root["schemaVersion"] = SchemaVersion;
        var recording = root["screenRecordSettings"] as JsonObject ?? new JsonObject();
        var preferences = settings.Recording;
        recording["durationSeconds"] = Recording.RecordingQuality.NormalizeDuration(preferences.Duration, preferences.Gif);
        recording["framesPerSecond"] = preferences.Fps;
        recording["exportFormat"] = preferences.Gif ? "gif" : "mp4";
        recording["showsCursor"] = preferences.Cursor; recording["showClickEffects"] = preferences.Clicks; recording["showKeyHUD"] = preferences.Keys;
        recording["countdownEnabled"] = preferences.Countdown; recording["autoZoomEnabled"] = preferences.AutoZoom;
        recording["windowsZoomIntensity"] = preferences.Intensity; recording["windowsZoomSensitivity"] = preferences.Sensitivity;
        recording["quality"] = preferences.HighQuality ? "high" : "low"; recording["outputDirectoryPath"] = preferences.Directory;
        recording["microphoneEnabled"] = preferences.Microphone;
        recording["recordSystemAudio"] = preferences.SystemAudio;
        recording["askOutputPathEveryTime"] = preferences.AskOutputPath;
        if (root["screenRecordSettings"] is not JsonObject) root["screenRecordSettings"] = recording;
        root["exportDirectoryPath"] = settings.ExportDirectoryPath.Trim();
        root["markdownExportDirectoryPath"] = settings.MarkdownExportDirectoryPath.Trim();
        root["imageExportFormat"] = EncodeImageExportFormat(settings.ImageExportFormat);
        root["ocrEngine"] = EncodeOcrEngine(settings.OcrEnginePreference);
        root["ocrModelVariant"] = EncodeOcrModelVariant(settings.OcrModelVariant);
        root["ocrIdleReleaseSeconds"] = settings.OcrIdleReleaseSeconds;
        root["windowsCollageLayout"] = settings.CollageLayout; root["windowsCollageAspect"] = settings.CollageAspect; root["windowsCollageScale"] = settings.CollageScale;
        root["windowsCollageGap"] = settings.CollageGap; root["windowsCollageRadius"] = settings.CollageRadius; root["windowsCollagePadding"] = settings.CollagePadding; root["windowsCollageBackground"] = settings.CollageBackground;
        root["windowsCollageBorder"] = settings.CollageBorder; root["windowsCollageCanvasRadius"] = settings.CollageCanvasRadius;
        root["windowsCollageBackgroundColor"] = settings.CollageBackgroundColor; root["windowsCollageBorderColor"] = settings.CollageBorderColor;
        root["windowsCollageBackgroundImage"] = settings.CollageBackgroundImage; root["windowsCollageFavorites"] = settings.CollageFavorites;
        root["windowsScreenshotSizesByDisplay"] = settings.ScreenshotSizesByDisplay;
        root["historyLimits"] = EncodeLimits(settings.HistoryLimits);
        root["windowsAutoCheckUpdates"] = settings.AutoCheckUpdates;
        root["windowsAutoInstallUpdates"] = settings.AutoInstallUpdates;
        root["windowsReceiveBetaUpdates"] = settings.ReceiveBetaUpdates;
        root["isMonitoringPaused"] = settings.IsMonitoringPaused;
        root["autoHidePanels"] = settings.AutoHidePanels;
        root["windowsTakeOverWinV"] = settings.TakeOverWinV;
        root["restorePinsOnLaunch"] = settings.RestorePinsOnLaunch;
        root["pinClickThroughToggleHotKey"] = EncodeHotKey(settings.PinClickThroughToggleHotKey);
        root["historyHotKey"] = EncodeHotKey(settings.HistoryHotKey);
        root["screenshotHotKey"] = EncodeHotKey(settings.ScreenshotHotKey);
        var screenshot = root["screenshotStyle"] as JsonObject ?? new JsonObject();
        screenshot["numberedTextEnabled"] = settings.ScreenshotNumberedAnnotations;
        screenshot["annotationColor"] = Presentation.AnnotationColors.Encode(settings.ScreenshotAnnotationColor);
        if (settings.ScreenshotCustomColor is { } custom) screenshot["customAnnotationColor"] = Presentation.AnnotationColors.Encode(custom);
        else screenshot.Remove("customAnnotationColor");
        screenshot["rectangleCornerRadius"] = Math.Clamp(FiniteOr(settings.ScreenshotRectangleCornerRadius, 0), 0, 40);
        screenshot["cornerRadius"] = Math.Clamp(FiniteOr(settings.ScreenshotOutputRadius, 0), 0, 200);
        screenshot["contentPadding"] = settings.ScreenshotPadding;
        screenshot["shadowEnabled"] = settings.ScreenshotShadow;
        root["screenshotMemoryEnabled"] = settings.ScreenshotMemory;
        screenshot["renumberNumberedTextOnDelete"] = settings.ScreenshotRenumber;
        screenshot["hdrToneMappingEnabled"] = settings.ScreenshotHdrToneMapping;
        screenshot["captureOccludedWindows"] = settings.ScreenshotCaptureOccludedWindows;
        screenshot["elementSnapDelayMilliseconds"] = Presentation.CaptureElementPolicy.ClampSnapDelayMs(settings.ScreenshotElementSnapDelayMs);
        screenshot["postSelectionAction"] = EncodePostSelectionAction(settings.ScreenshotPostSelectionAction);
        screenshot["lastAnnotationTool"] = EncodeAnnotationTool(settings.ScreenshotLastAnnotationTool);
        screenshot["rememberLastAnnotationTool"] = settings.ScreenshotRememberLastAnnotationTool;
        screenshot["defaultAnnotationTool"] = EncodeAnnotationTool(settings.ScreenshotDefaultAnnotationTool);
        screenshot["highlighterStyle"] = EncodeHighlighterStyle(settings.ScreenshotHighlighterStyle);
        screenshot["highlighterOpacity"] = Presentation.CaptureAnnotation.ClampHighlighterOpacity(settings.ScreenshotHighlighterOpacity);
        screenshot["eraserMode"] = EncodeEraserMode(settings.ScreenshotEraserMode);
        screenshot["backdropPreset"] = DecodeBackdropPreset(settings.ScreenshotBackdropPreset);
        screenshot["windowChrome"] = DecodeWindowChrome(settings.ScreenshotWindowChrome);
        root["screenshotQuickPresets"] = EncodeQuickPresets(settings.ScreenshotQuickPresets);
        root["windowsScreenshotBackground"] = settings.ScreenshotBackground;
        root["windowsScreenshotStrokeSize"] = Math.Clamp(FiniteOr(settings.ScreenshotStrokeSize, 4.8), 1, 20);
        root["windowsScreenshotTextSize"] = Math.Clamp(FiniteOr(settings.ScreenshotTextSize, 18), 10, 72);
        root["translationEndpoint"] = settings.TranslationEndpoint;
        root["translationModel"] = settings.TranslationModel;
        root["screenshotTranslationProviderID"] = settings.ScreenshotTranslationProviderID ?? "";
        root["ocrHotKey"] = EncodeHotKey(settings.OcrHotKey);
        root["translateScreenshotHotKey"] = EncodeHotKey(settings.TranslateHotKey);
        root["recordScreenshotHotKey"] = EncodeHotKey(settings.RecordHotKey);
        root["collageHotKey"] = EncodeHotKey(settings.CollageHotKey);
        root["todoHotKey"] = EncodeHotKey(settings.TodoHotKey);
        root["pinHotKey"] = EncodeHotKey(settings.PinHotKey);
        root["copyHotKey"] = EncodeHotKey(settings.CopyHotKey);
        root["favoriteHotKey"] = EncodeHotKey(settings.FavoriteHotKey);
        root["screenshotSaveHotKey"] = EncodeHotKey(settings.ScreenshotSaveHotKey);
        root["screenshotLongCaptureHotKey"] = EncodeHotKey(settings.ScreenshotLongCaptureHotKey);
        root["screenshotOCRHotKey"] = EncodeHotKey(settings.ScreenshotOcrHotKey);
        root["screenshotTranslateHotKey"] = EncodeHotKey(settings.ScreenshotTranslateHotKey);
        root["screenshotRecordHotKey"] = EncodeHotKey(settings.ScreenshotRecordHotKey);
        root["screenshotColorPickerHotKey"] = EncodeHotKey(settings.ScreenshotColorPickerHotKey);
        root["previousScreenshotRegionHotKey"] = EncodeHotKey(settings.PreviousRegionHotKey);
        root["nextScreenshotRegionHotKey"] = EncodeHotKey(settings.NextRegionHotKey);
        if (root["screenshotStyle"] is not JsonObject) root["screenshotStyle"] = screenshot;
        EncodeTwoLayerTheme(root, settings);
        root[Presentation.PanelBackdropCodec.JsonKey] = Presentation.PanelBackdropCodec.Encode(settings.PanelBackdrop);
        Presentation.ClotheslineRailSoftnessCodec.WriteTo(root, settings.ClotheslineRailSoftness);
        root[SoundFeedbackCodec.JsonKey] = SoundFeedbackCodec.Encode(settings.SoundFeedback, root[SoundFeedbackCodec.JsonKey] as JsonObject);
        EncodeSync(root, settings.Sync);
        root["language"] = Localization.AppLocalization.Encode(settings.Language);
        root["historyPanelStyle"] = settings.HistoryPanelStyle switch
        {
            HistoryPanelStyle.Clothesline => "clothesline",
            HistoryPanelStyle.Cursor => "cursor",
            _ => "cards",
        };
        root["historyPanelPlacement"] = settings.HistoryPanelPlacement == HistoryPanelPlacement.Top ? "top" : "bottom";
        var normalizedSettings = settings.NormalizeHistoryTabs();
        EncodeHistoryTabs(root, normalizedSettings.HistoryTabs);
        root["openTodoInHistoryPanel"] = normalizedSettings.OpenTodoInHistoryPanel;
        if (normalizedSettings.LastHistoryTab is { } lastHistoryTab)
            root["lastHistoryTab"] = lastHistoryTab.RawValue();
        else
            root.Remove("lastHistoryTab");
        root["indexClipboardImagesWithOCR"] = settings.IndexClipboardImagesWithOcr;
        root["pasteQueueNextHotKey"] = EncodeHotKey(settings.PasteQueueNextHotKey);
        root["pastePlainTextHotKey"] = EncodeHotKey(settings.PastePlainTextHotKey);
        root["customAgentDescriptors"] = EncodeCustomAgentDescriptors(settings.CustomAgentDescriptors);
        root["preferredOutboundAgentID"] = string.IsNullOrWhiteSpace(settings.PreferredOutboundAgentID) ? "claude-desktop" : settings.PreferredOutboundAgentID.Trim();
        root["agentImageMaxPixelEdge"] = Math.Clamp(settings.AgentImageMaxPixelEdge, 640, 4096);
        root["enableAgentCLI"] = settings.EnableAgentCli;
        root["agentEndpoints"] = EncodeAgentEndpoints(settings.AgentEndpoints);
        root["activeAgentProviderID"] = settings.ActiveAgentProviderID ?? "";
        root["localAgentCLIPreferences"] = EncodeCliPreferences(settings.LocalAgentCliPreferences);
        root["sendImageToAgent"] = settings.SendImageToAgent;
        root["hasAcceptedRemoteAgentPrivacyNotice"] = settings.HasAcceptedRemoteAgentPrivacyNotice;
        root["todoPanelPlacement"] = settings.TodoPanelOnLeft ? "left" : "right";
        root.Remove("showHistoryInspector");
        root["quickActions"] = new JsonArray(settings.QuickActions.Select(binding => (JsonNode)EncodeQuickAction(binding)).ToArray());
        EncodeGuidance(root, settings.Guidance);
        return JsonSerializer.SerializeToUtf8Bytes(root, SettingsJsonContext.Default.JsonObject);
    }

    private static JsonObject EncodeQuickAction(QuickActionBinding binding)
    {
        var node = new JsonObject
        {
            ["id"] = binding.Id.ToString("D").ToUpperInvariant(),
            ["action"] = binding.Action switch
            {
                QuickAction.SendToPreferredAgent => "sendToPreferredAgent",
                QuickAction.SendToDevice => "sendToDevice",
                _ => binding.Action.ToString().ToLowerInvariant(),
            },
            ["source"] = binding.Source.ToString().ToLowerInvariant(),
            ["position"] = Math.Clamp(binding.Position, 1, 5),
            ["hotKey"] = EncodeHotKey(binding.HotKey),
        };
        if (binding.DeviceId is { } device) node["deviceID"] = device;
        return node;
    }

    private static SettingsGuidance DecodeGuidance(JsonObject? node)
    {
        if (node is null) return new SettingsGuidance();
        var seen = new List<string>();
        if (node["seenFeatureIDs"] is JsonArray array)
        {
            foreach (var item in array)
            {
                if (item is JsonValue value && value.TryGetValue(out string? id) && !string.IsNullOrWhiteSpace(id))
                    seen.Add(id);
            }
        }
        return new SettingsGuidance
        {
            QuickStartDismissed = ReadBool(node, "quickStartDismissed") ?? false,
            LastSeenAppVersion = ReadString(node, "lastSeenAppVersion")?.Trim() ?? "",
            DismissedUpdateBannerVersion = ReadString(node, "dismissedUpdateBannerVersion")?.Trim() ?? "",
            SeenFeatureIDs = seen,
        }.Normalize();
    }

    private static void EncodeGuidance(JsonObject root, SettingsGuidance? guidance)
    {
        var normalized = (guidance ?? new SettingsGuidance()).Normalize();
        var node = root["settingsGuidance"] as JsonObject ?? new JsonObject();
        node["quickStartDismissed"] = normalized.QuickStartDismissed;
        node["lastSeenAppVersion"] = normalized.LastSeenAppVersion;
        node["dismissedUpdateBannerVersion"] = normalized.DismissedUpdateBannerVersion;
        node["seenFeatureIDs"] = new JsonArray(normalized.SeenFeatureIDs.Select(id => (JsonNode)JsonValue.Create(id)!).ToArray());
        if (root["settingsGuidance"] is not JsonObject) root["settingsGuidance"] = node;
    }

    /// <summary>忽略不完整的规则，保留有效规则及其固定 ID。</summary>
    private static IReadOnlyList<QuickActionBinding> DecodeQuickActions(JsonArray? nodes)
    {
        if (nodes is null || nodes.Count == 0) return Array.Empty<QuickActionBinding>();
        var bindings = new List<QuickActionBinding>();
        foreach (var node in nodes.OfType<JsonObject>())
        {
            if (!Guid.TryParse(ReadString(node, "id"), out var id) || bindings.Any(binding => binding.Id == id)) continue;
            var position = ReadInt(node, "position");
            var action = ReadString(node, "action");
            var source = ReadString(node, "source");
            if (position is not (>= 1 and <= 5) || action is not ("paste" or "download" or "pin" or "sendToPreferredAgent" or "sendtopreferredagent" or "sendToDevice") ||
                source is not ("all" or "text" or "image" or "favorites")) continue;
            bindings.Add(new QuickActionBinding
            {
                Id = id,
                Position = position.Value,
                Action = action switch
                {
                    "download" => QuickAction.Download,
                    "pin" => QuickAction.Pin,
                    "sendToPreferredAgent" or "sendtopreferredagent" => QuickAction.SendToPreferredAgent,
                    "sendToDevice" => QuickAction.SendToDevice,
                    _ => QuickAction.Paste,
                },
                Source = source switch
                {
                    "text" => QuickActionSource.Text,
                    "image" => QuickActionSource.Image,
                    "favorites" => QuickActionSource.Favorites,
                    _ => QuickActionSource.All,
                },
                HotKey = DecodeHotKey(node["hotKey"] as JsonObject) ?? HotKey.Unset,
                DeviceId = ReadString(node, "deviceID"),
            });
        }
        return bindings.Count == 0 ? Array.Empty<QuickActionBinding>() : bindings;
    }

    private static IReadOnlyList<ScreenshotQuickPreset> DecodeQuickPresets(JsonArray? nodes)
    {
        if (nodes is null || nodes.Count == 0) return Array.Empty<ScreenshotQuickPreset>();
        var presets = new List<ScreenshotQuickPreset>();
        foreach (var node in nodes.OfType<JsonObject>())
        {
            if (!Guid.TryParse(ReadString(node, "id"), out var id) || presets.Any(preset => preset.Id == id)) continue;
            if (TryDecodePresetAction(ReadString(node, "action")) is not { } action) continue;
            var name = ReadString(node, "name")?.Trim() ?? "";
            var applyStyle = ReadBool(node, "applyStyle") ?? true;
            var rawDir = ReadString(node, "saveDirectoryPath")?.Trim();
            var saveDir = string.IsNullOrEmpty(rawDir) ? null : rawDir;
            var hotKey = DecodeHotKey(node["hotKey"] as JsonObject);
            presets.Add(new ScreenshotQuickPreset
            {
                Id = id,
                Name = name,
                Action = action,
                ApplyStyle = applyStyle,
                SaveDirectoryPath = saveDir,
                HotKey = hotKey is { IsAssigned: true } assigned ? assigned : null,
            });
        }
        return presets.Count == 0 ? Array.Empty<ScreenshotQuickPreset>() : presets;
    }

    private static JsonArray EncodeQuickPresets(IReadOnlyList<ScreenshotQuickPreset> presets) =>
        new(presets.Select(preset =>
        {
            var item = new JsonObject
            {
                ["id"] = preset.Id.ToString("D").ToUpperInvariant(),
                ["name"] = preset.Name.Trim(),
                ["action"] = EncodePostSelectionAction(preset.Action == ScreenshotPostSelectionAction.Annotate ? ScreenshotPostSelectionAction.Copy : preset.Action),
                ["applyStyle"] = preset.ApplyStyle,
            };
            var dir = preset.SaveDirectoryPath?.Trim();
            if (!string.IsNullOrEmpty(dir)) item["saveDirectoryPath"] = dir;
            if (preset.HotKey is { IsAssigned: true } hotKey) item["hotKey"] = EncodeHotKey(hotKey);
            return (JsonNode)item;
        }).ToArray());

    private static ScreenshotPostSelectionAction DecodePostSelectionAction(string? value) => value switch
    {
        "copy" => ScreenshotPostSelectionAction.Copy,
        "pin" => ScreenshotPostSelectionAction.Pin,
        "save" => ScreenshotPostSelectionAction.Save,
        "ocr" => ScreenshotPostSelectionAction.Ocr,
        _ => ScreenshotPostSelectionAction.Annotate,
    };

    private static ScreenshotPostSelectionAction? TryDecodePresetAction(string? value) => value switch
    {
        "copy" => ScreenshotPostSelectionAction.Copy,
        "pin" => ScreenshotPostSelectionAction.Pin,
        "save" => ScreenshotPostSelectionAction.Save,
        "ocr" => ScreenshotPostSelectionAction.Ocr,
        _ => null,
    };

    private static string EncodePostSelectionAction(ScreenshotPostSelectionAction action) => action switch
    {
        ScreenshotPostSelectionAction.Copy => "copy",
        ScreenshotPostSelectionAction.Pin => "pin",
        ScreenshotPostSelectionAction.Save => "save",
        ScreenshotPostSelectionAction.Ocr => "ocr",
        _ => "annotate",
    };

    private static Presentation.CaptureTool DecodeAnnotationTool(string? value) => value switch
    {
        "line" => Presentation.CaptureTool.Line,
        "pen" => Presentation.CaptureTool.Pen,
        "rectangle" => Presentation.CaptureTool.Rectangle,
        "ellipse" => Presentation.CaptureTool.Ellipse,
        "arrow" => Presentation.CaptureTool.Arrow,
        "mosaic" => Presentation.CaptureTool.Mosaic,
        "text" => Presentation.CaptureTool.Text,
        "stepStamp" => Presentation.CaptureTool.StepStamp,
        "highlighter" => Presentation.CaptureTool.Highlighter,
        "eraser" => Presentation.CaptureTool.Eraser,
        _ => Presentation.CaptureTool.Rectangle,
    };

    private static string EncodeAnnotationTool(Presentation.CaptureTool tool) => tool switch
    {
        Presentation.CaptureTool.Line => "line",
        Presentation.CaptureTool.Pen => "pen",
        Presentation.CaptureTool.Ellipse => "ellipse",
        Presentation.CaptureTool.Arrow => "arrow",
        Presentation.CaptureTool.Mosaic => "mosaic",
        Presentation.CaptureTool.Text => "text",
        Presentation.CaptureTool.StepStamp => "stepStamp",
        Presentation.CaptureTool.Highlighter => "highlighter",
        Presentation.CaptureTool.Eraser => "eraser",
        _ => "rectangle",
    };

    private static Presentation.HighlighterStyle DecodeHighlighterStyle(string? value) =>
        value == "rectangle" ? Presentation.HighlighterStyle.Rectangle : Presentation.HighlighterStyle.Freehand;

    private static string EncodeHighlighterStyle(Presentation.HighlighterStyle style) =>
        style == Presentation.HighlighterStyle.Rectangle ? "rectangle" : "freehand";

    private static Presentation.EraserMode DecodeEraserMode(string? value) =>
        value == "restoreMask" ? Presentation.EraserMode.RestoreMask : Presentation.EraserMode.Vector;

    private static string EncodeEraserMode(Presentation.EraserMode mode) =>
        mode == Presentation.EraserMode.RestoreMask ? "restoreMask" : "vector";

    private static string DecodeBackdropPreset(string? value) => value?.Trim() switch
    {
        "none" => "none",
        "autoDominant" => "autoDominant",
        "arcticAurora" => "arcticAurora",
        "midnightSlate" => "midnightSlate",
        "warmSunset" => "warmSunset",
        "mintBreeze" => "mintBreeze",
        "graphiteStudio" => "graphiteStudio",
        "paperCream" => "paperCream",
        _ => "none",
    };

    private static string DecodeWindowChrome(string? value) => value?.Trim() switch
    {
        "none" => "none",
        "macosLight" => "macosLight",
        "macosDark" => "macosDark",
        "minimalBar" => "minimalBar",
        _ => "none",
    };

    private static double ReadDoubleFlexible(JsonObject node, string key, double fallback, double minimum, double maximum)
    {
        if (node[key] is not JsonValue value) return fallback;
        double numeric;
        if (value.TryGetValue(out double d)) numeric = d;
        else if (value.TryGetValue(out long l)) numeric = l;
        else return fallback;
        return double.IsFinite(numeric) ? Math.Clamp(numeric, minimum, maximum) : fallback;
    }

    private static ClipboardHistoryLimits DecodeLimits(JsonObject? node)
    {
        var d = ClipboardHistoryLimits.Default;
        if (node is null) return d;
        return new ClipboardHistoryLimits
        {
            RetentionDays = ReadInt(node, "retentionDays") ?? d.RetentionDays,
            MaximumRecordCount = ReadInt(node, "maximumRecordCount") ?? d.MaximumRecordCount,
            MaximumTextItemBytes = ReadInt(node, "maximumTextItemBytes") ?? d.MaximumTextItemBytes,
            MaximumTotalTextBytes = ReadLong(node, "maximumTotalTextBytes") ?? d.MaximumTotalTextBytes,
            MaximumImageBytes = ReadLong(node, "maximumImageBytes") ?? d.MaximumImageBytes,
            MaximumImagePixels = ReadLong(node, "maximumImagePixels") ?? d.MaximumImagePixels,
            MaximumImageDiskBytes = ReadLong(node, "maximumImageDiskBytes") ?? d.MaximumImageDiskBytes,
        };
    }

    private static JsonObject EncodeLimits(ClipboardHistoryLimits limits) => new()
    {
        ["retentionDays"] = limits.RetentionDays,
        ["maximumRecordCount"] = limits.MaximumRecordCount,
        ["maximumTextItemBytes"] = limits.MaximumTextItemBytes,
        ["maximumTotalTextBytes"] = limits.MaximumTotalTextBytes,
        ["maximumImageBytes"] = limits.MaximumImageBytes,
        ["maximumImagePixels"] = limits.MaximumImagePixels,
        ["maximumImageDiskBytes"] = limits.MaximumImageDiskBytes,
    };

    private static HotKey? DecodeHotKey(JsonObject? node)
    {
        if (node is null) return null;
        var keyCode = ReadLong(node, "keyCode");
        var modifiers = ReadLong(node, "modifierFlags");
        if (keyCode is null || modifiers is null) return null;
        if (keyCode is < 0 or > uint.MaxValue || modifiers is < 0 or > uint.MaxValue) return null;
        return new HotKey((uint)keyCode, (uint)modifiers);
    }

    private static JsonObject EncodeHotKey(HotKey hotKey) => new()
    {
        ["keyCode"] = hotKey.KeyCode,
        ["modifierFlags"] = hotKey.Modifiers,
    };

    private static (ThemeStyle Style, ThemePaletteMap Palettes, ThemeStyleOpacityMap Opacity, ThemeStyleSolidityMap Solidity) DecodeTwoLayerTheme(JsonObject root)
    {
        ThemeStyle style;
        ThemePaletteMap palettes;
        var rawStyle = ReadString(root, "themeStyle");
        if (ThemeStyles.TryParseStyle(rawStyle, out var decodedStyle))
        {
            style = decodedStyle;
            palettes = DecodeThemePalettes(root["themePalettes"] as JsonObject);
        }
        else
        {
            var legacyTheme = DecodeTheme(ReadString(root, "theme")) ?? AppTheme.System;
            var components = legacyTheme.ToThemeComponents();
            style = components.Style;
            palettes = ThemePaletteMap.Empty.With(components.Style, components.Selection);
        }

        ThemeStyleSolidityMap styleSolidity;
        if (root["themeStyleSurfaceSolidity"] is JsonObject styleSolidityNode)
        {
            styleSolidity = DecodeThemeStyleSurfaceSolidity(styleSolidityNode);
        }
        else
        {
            var legacySolidity = DecodeThemeSurfaceSolidity(root["themeSurfaceSolidity"] as JsonObject);
            styleSolidity = ThemeStyleSolidityMap.Empty;
            foreach (var (legacyTheme, value) in legacySolidity.Entries)
            {
                if (legacyTheme == AppTheme.System) continue;
                styleSolidity = styleSolidity.With(legacyTheme.ToThemeComponents().Style, value);
            }
        }

        ThemeStyleOpacityMap styleOpacity;
        if (root["themeStyleSurfaceOpacity"] is JsonObject styleOpacityNode)
        {
            styleOpacity = DecodeThemeStyleSurfaceOpacity(styleOpacityNode);
        }
        else
        {
            styleOpacity = ThemeStyleOpacityMap.Empty;
            var legacyGlassSolidity = styleSolidity.Get(ThemeStyle.Glass);
            if (legacyGlassSolidity > 0.001)
            {
                styleOpacity = styleOpacity.With(
                    ThemeStyle.Glass,
                    ThemeSurfaceOpacity.OpacityFromLegacySolidity(legacyGlassSolidity, ThemeStyle.Glass));
            }
        }

        return (style, palettes, styleOpacity, styleSolidity);
    }

    private static void EncodeTwoLayerTheme(JsonObject root, AppSettings settings)
    {
        root["theme"] = EncodeTheme(settings.Theme);
        root["themeStyle"] = settings.ThemeStyle.RawValue();
        EncodeThemePalettes(root, settings);
        EncodeThemeStyleSurfaceOpacity(root, settings.ThemeStyleSurfaceOpacity ?? ThemeStyleOpacityMap.Empty);
        EncodeThemeStyleSurfaceSolidity(root, settings.ThemeStyleSurfaceSolidity ?? ThemeStyleSolidityMap.Empty);
        EncodeThemeSurfaceSolidity(root, settings.ThemeSurfaceSolidity);
    }

    private static ThemePaletteMap DecodeThemePalettes(JsonObject? node)
    {
        if (node is null || node.Count == 0) return ThemePaletteMap.Empty;
        var map = ThemePaletteMap.Empty;
        foreach (var (rawKey, rawNode) in node)
        {
            if (!ThemeStyles.TryParseStyle(rawKey, out var style)) continue;
            if (rawNode is not JsonValue value || !value.TryGetValue(out string? rawSelection)) continue;
            if (!ThemeColorSelection.TryParse(rawSelection, out var selection)) continue;
            map = map.With(style, selection);
        }
        return map;
    }

    private static void EncodeThemePalettes(JsonObject root, AppSettings settings)
    {
        var node = root["themePalettes"] as JsonObject ?? new JsonObject();
        var knownKeys = new List<string>();
        foreach (var (key, _) in node)
        {
            if (ThemeStyles.TryParseStyle(key, out _)) knownKeys.Add(key);
        }
        foreach (var key in knownKeys) node.Remove(key);

        var palettes = settings.ThemePalettes ?? ThemePaletteMap.Empty;
        foreach (var (style, selection) in palettes.Entries)
        {
            node[style.RawValue()] = style.NormalizeSelection(selection).RawValue;
        }
        node[settings.ThemeStyle.RawValue()] = settings.ThemeColorSelection.RawValue;
        root["themePalettes"] = node;
    }

    private static ThemeStyleOpacityMap DecodeThemeStyleSurfaceOpacity(JsonObject? node)
    {
        if (node is null || node.Count == 0) return ThemeStyleOpacityMap.Empty;
        var map = ThemeStyleOpacityMap.Empty;
        foreach (var (key, raw) in node)
        {
            if (!ThemeStyles.TryParseStyle(key, out var style) || !TryReadFiniteDouble(raw, out var numeric)) continue;
            map = map.With(style, numeric);
        }
        return map;
    }

    private static void EncodeThemeStyleSurfaceOpacity(JsonObject root, ThemeStyleOpacityMap map)
    {
        var node = root["themeStyleSurfaceOpacity"] as JsonObject ?? new JsonObject();
        var knownKeys = new List<string>();
        foreach (var (key, _) in node)
        {
            if (ThemeStyles.TryParseStyle(key, out _)) knownKeys.Add(key);
        }
        foreach (var key in knownKeys) node.Remove(key);

        foreach (var (style, value) in map.Entries)
        {
            var clamped = ThemeSurfaceOpacity.ClampedOpacity(value);
            if (Math.Abs(clamped - ThemeSurfaceOpacity.DefaultOpacity(style)) >= 0.001)
            {
                node[style.RawValue()] = clamped;
            }
        }
        if (node.Count > 0) root["themeStyleSurfaceOpacity"] = node;
        else root.Remove("themeStyleSurfaceOpacity");
    }

    private static ThemeStyleSolidityMap DecodeThemeStyleSurfaceSolidity(JsonObject? node)
    {
        if (node is null || node.Count == 0) return ThemeStyleSolidityMap.Empty;
        var map = ThemeStyleSolidityMap.Empty;
        foreach (var (key, raw) in node)
        {
            if (!ThemeStyles.TryParseStyle(key, out var style) || !TryReadFiniteDouble(raw, out var numeric)) continue;
            map = map.With(style, numeric);
        }
        return map;
    }

    private static void EncodeThemeStyleSurfaceSolidity(JsonObject root, ThemeStyleSolidityMap map)
    {
        var node = root["themeStyleSurfaceSolidity"] as JsonObject ?? new JsonObject();
        var knownKeys = new List<string>();
        foreach (var (key, _) in node)
        {
            if (ThemeStyles.TryParseStyle(key, out _)) knownKeys.Add(key);
        }
        foreach (var key in knownKeys) node.Remove(key);

        foreach (var (style, value) in map.Entries)
        {
            var clamped = ThemeSurfaceOpacity.Clamped(value);
            if (clamped > 0) node[style.RawValue()] = clamped;
        }
        if (node.Count > 0) root["themeStyleSurfaceSolidity"] = node;
        else root.Remove("themeStyleSurfaceSolidity");
    }

    private static bool TryReadFiniteDouble(JsonNode? raw, out double numeric)
    {
        numeric = 0;
        if (raw is not JsonValue value) return false;
        if (value.TryGetValue(out double d)) numeric = d;
        else if (value.TryGetValue(out long l)) numeric = l;
        else return false;
        return double.IsFinite(numeric);
    }

    private static AppTheme? DecodeTheme(string? value)
    {
        if (string.IsNullOrEmpty(value)) return null;
        if (value.Equals("system", StringComparison.OrdinalIgnoreCase)) return AppTheme.System;
        if (value.Equals("ink", StringComparison.OrdinalIgnoreCase)) return AppTheme.Ink;
        if (value.Equals("paper", StringComparison.OrdinalIgnoreCase)) return AppTheme.Paper;
        if (value.Equals("sakura", StringComparison.OrdinalIgnoreCase)) return AppTheme.Sakura;
        if (value.Equals("blueprint", StringComparison.OrdinalIgnoreCase)) return AppTheme.Blueprint;
        if (value.Equals("glass", StringComparison.OrdinalIgnoreCase)) return AppTheme.Glass;
        if (value.Equals("pixel", StringComparison.OrdinalIgnoreCase)) return AppTheme.Pixel;
        if (value.Equals("brutalism", StringComparison.OrdinalIgnoreCase)) return AppTheme.Brutalism;
        return null;
    }

    private static string EncodeTheme(AppTheme theme) => theme switch
    {
        AppTheme.Ink => "ink",
        AppTheme.Paper => "paper",
        AppTheme.Sakura => "sakura",
        AppTheme.Blueprint => "blueprint",
        AppTheme.Glass => "glass",
        AppTheme.Pixel => "pixel",
        AppTheme.Brutalism => "brutalism",
        _ => "system",
    };

    private static ThemeSurfaceSolidityMap DecodeThemeSurfaceSolidity(JsonObject? node)
    {
        if (node is null || node.Count == 0) return ThemeSurfaceSolidityMap.Empty;
        var map = ThemeSurfaceSolidityMap.Empty;
        foreach (var (key, raw) in node)
        {
            var theme = DecodeTheme(key);
            if (theme is null || theme == AppTheme.System || !TryReadFiniteDouble(raw, out var numeric)) continue;
            map = map.With(theme.Value, numeric);
        }
        return map;
    }

    private static void EncodeThemeSurfaceSolidity(JsonObject root, ThemeSurfaceSolidityMap map)
    {
        var node = root["themeSurfaceSolidity"] as JsonObject ?? new JsonObject();
        var knownKeys = new List<string>();
        foreach (var (key, _) in node)
        {
            if (DecodeTheme(key) is not null) knownKeys.Add(key);
        }
        foreach (var key in knownKeys) node.Remove(key);
        foreach (var (theme, value) in map.Entries)
        {
            var clamped = ThemeSurfaceOpacity.Clamped(value);
            if (theme != AppTheme.System && clamped > 0) node[EncodeTheme(theme)] = clamped;
        }
        if (node.Count > 0) root["themeSurfaceSolidity"] = node;
        else root.Remove("themeSurfaceSolidity");
    }

    private static HistoryPanelStyle? DecodePanelStyle(string? value) => value switch
    {
        "cards" => HistoryPanelStyle.Cards,
        "clothesline" => HistoryPanelStyle.Clothesline,
        "cursor" => HistoryPanelStyle.Cursor,
        _ => null,
    };

    private static HistoryTab? DecodeHistoryTab(string? value) =>
        HistoryTabs.TryParse(value, out var tab) ? tab : null;

    private static HistoryTabSettings DecodeHistoryTabs(JsonObject? node)
    {
        if (node is null) return HistoryTabSettings.Default;
        var order = DecodeHistoryTabList(node["order"] as JsonArray);
        var hidden = DecodeHistoryTabList(node["hidden"] as JsonArray);
        return HistoryTabSettings.Create(order, hidden);
    }

    private static List<HistoryTab> DecodeHistoryTabList(JsonArray? array)
    {
        var result = new List<HistoryTab>();
        if (array is null) return result;
        foreach (var item in array)
        {
            if (item is JsonValue value && value.TryGetValue(out string? raw) && HistoryTabs.TryParse(raw, out var tab))
                result.Add(tab);
        }
        return result;
    }

    private static void EncodeHistoryTabs(JsonObject root, HistoryTabSettings tabs)
    {
        var node = root["historyTabs"] as JsonObject ?? new JsonObject();
        node["order"] = new JsonArray(tabs.Order.Select(tab => (JsonNode)JsonValue.Create(tab.RawValue())!).ToArray());
        node["hidden"] = new JsonArray(tabs.Hidden.Select(tab => (JsonNode)JsonValue.Create(tab.RawValue())!).ToArray());
        if (root["historyTabs"] is not JsonObject) root["historyTabs"] = node;
    }

    private static SyncSettings DecodeSync(JsonObject? node)
    {
        var defaults = SyncSettings.Default;
        return node is null ? defaults : new SyncSettings
        {
            IsEnabled = ReadBool(node, "isEnabled") ?? defaults.IsEnabled,
            SendsClipboard = ReadBool(node, "sendsClipboard") ?? defaults.SendsClipboard,
            ReceivesClipboard = ReadBool(node, "receivesClipboard") ?? defaults.ReceivesClipboard,
            AutomaticLimitMB = SyncSettings.ClampLimit(ReadInt(node, "automaticLimitMB") ?? defaults.AutomaticLimitMB),
        };
    }

    private static void EncodeSync(JsonObject root, SyncSettings sync)
    {
        var node = root["sync"] as JsonObject ?? new JsonObject();
        node["isEnabled"] = sync.IsEnabled;
        node["sendsClipboard"] = sync.SendsClipboard;
        node["receivesClipboard"] = sync.ReceivesClipboard;
        node["automaticLimitMB"] = SyncSettings.ClampLimit(sync.AutomaticLimitMB);
        if (root["sync"] is not JsonObject) root["sync"] = node;
    }

    private static bool? ReadBool(JsonObject node, string key) =>
        node[key] is JsonValue value && value.TryGetValue(out bool result) ? result : null;

    private static double ReadDouble(JsonObject node, string key, double fallback, double minimum, double maximum) =>
        node[key] is JsonValue value && value.TryGetValue(out double result) && double.IsFinite(result) ? Math.Clamp(result, minimum, maximum) : fallback;

    private static string? ReadString(JsonObject node, string key) =>
        node[key] is JsonValue value && value.TryGetValue(out string? result) ? result : null;

    private static long? ReadLong(JsonObject node, string key) =>
        node[key] is JsonValue value && value.TryGetValue(out long result) ? result : null;

    private static double FiniteOr(double value, double fallback) => double.IsFinite(value) ? value : fallback;

    private static int? ReadInt(JsonObject node, string key) =>
        ReadLong(node, key) is long value && value is >= int.MinValue and <= int.MaxValue ? (int)value : null;

    private static ImageExportFormat DecodeImageExportFormat(string? value) =>
        value?.Trim().ToLowerInvariant() switch
        {
            "jpeg" or "jpg" => ImageExportFormat.Jpeg,
            "png" => ImageExportFormat.Png,
            _ => ImageExportFormat.Png,
        };

    /// <summary>离线 OCR 引擎：认 "ppocrv6"（含 "pp-ocrv6" / "ppocr6" 写法），其余一律回系统 OCR。</summary>
    private static OcrEngineKind DecodeOcrEngine(string? value) =>
        value?.Trim().ToLowerInvariant().Replace("-", "") switch
        {
            "ppocrv6" or "ppocr6" or "ppocr" => OcrEngineKind.PpOcrV6,
            _ => OcrEngineKind.System,
        };

    private static string EncodeOcrEngine(OcrEngineKind kind) =>
        kind == OcrEngineKind.PpOcrV6 ? "ppocrv6" : "system";

    /// <summary>档位认「轻量 / 标准 / 高精度」，未知取值回落标准档（默认档，体积与精度折中）。</summary>
    private static OcrModelVariant DecodeOcrModelVariant(string? value) =>
        value?.Trim().ToLowerInvariant() switch
        {
            "tiny" => OcrModelVariant.Tiny,
            "medium" => OcrModelVariant.Medium,
            _ => OcrModelVariant.Small,
        };

    private static string EncodeOcrModelVariant(OcrModelVariant variant) => variant switch
    {
        OcrModelVariant.Medium => "medium",
        OcrModelVariant.Tiny => "tiny",
        _ => "small",
    };

    private static string EncodeImageExportFormat(ImageExportFormat format) => format switch
    {
        ImageExportFormat.Jpeg => "jpeg",
        _ => "png",
    };

    private static int DecodeRecordingDuration(JsonObject recording, bool gif)
    {
        var raw = ReadInt(recording, "durationSeconds");
        if (raw is null && recording["durationSeconds"] is JsonValue value && value.TryGetValue(out double numeric) && double.IsFinite(numeric))
        {
            raw = (int)Math.Clamp(Math.Round(numeric), int.MinValue, int.MaxValue);
        }
        return Recording.RecordingQuality.NormalizeDuration(raw, gif);
    }

    private static int DecodeElementSnapDelayMs(JsonObject? screenshot)
    {
        if (screenshot?["elementSnapDelayMilliseconds"] is not JsonValue value)
            return Presentation.CaptureElementPolicy.DefaultSnapDelayMs;
        if (value.TryGetValue(out long integer))
            return Presentation.CaptureElementPolicy.ClampSnapDelayMs((int)Math.Clamp(integer, int.MinValue, int.MaxValue));
        if (value.TryGetValue(out double numeric) && double.IsFinite(numeric))
            return Presentation.CaptureElementPolicy.ClampSnapDelayMs((int)Math.Round(numeric));
        return Presentation.CaptureElementPolicy.DefaultSnapDelayMs;
    }

    private static string? ReadNonEmptyString(JsonObject node, string key)
    {
        var value = ReadString(node, key)?.Trim();
        return string.IsNullOrEmpty(value) ? null : value;
    }

    private static IReadOnlyList<string> ReadStringList(JsonObject node, string key)
    {
        if (node[key] is not JsonArray array || array.Count == 0)
            return Array.Empty<string>();
        var list = new List<string>(array.Count);
        foreach (var entry in array)
        {
            if (entry is JsonValue value && value.TryGetValue(out string? text) && !string.IsNullOrEmpty(text))
                list.Add(text);
        }
        return list.Count == 0 ? Array.Empty<string>() : list;
    }

    private static JsonArray EncodeStringList(IReadOnlyList<string>? values)
    {
        if (values is null || values.Count == 0)
            return new JsonArray();
        var array = new JsonArray();
        foreach (var item in values)
        {
            if (item is not null)
                array.Add((JsonNode)JsonValue.Create(item)!);
        }
        return array;
    }

    private static AgentPathReferenceStyle DecodePathReferenceStyle(string? raw) => raw switch
    {
        "atPrefix" => AgentPathReferenceStyle.AtPrefix,
        "markdownImage" => AgentPathReferenceStyle.MarkdownImage,
        _ => AgentPathReferenceStyle.PlainQuotedPath,
    };

    private static string EncodePathReferenceStyle(AgentPathReferenceStyle style) => style switch
    {
        AgentPathReferenceStyle.AtPrefix => "atPrefix",
        AgentPathReferenceStyle.MarkdownImage => "markdownImage",
        _ => "plainQuotedPath",
    };

    private static ModelProtocolKind DecodeModelProtocolKind(string? raw) => raw switch
    {
        "anthropicMessages" => ModelProtocolKind.AnthropicMessages,
        _ => ModelProtocolKind.OpenAICompatible,
    };

    private static string EncodeModelProtocolKind(ModelProtocolKind kind) => kind switch
    {
        ModelProtocolKind.AnthropicMessages => "anthropicMessages",
        _ => "openAICompatible",
    };

    private static IReadOnlyList<AgentDescriptor> DecodeCustomAgentDescriptors(JsonArray? array)
    {
        if (array is null || array.Count == 0)
            return Array.Empty<AgentDescriptor>();
        var items = new List<AgentDescriptor>();
        foreach (var node in array.OfType<JsonObject>())
        {
            var id = ReadNonEmptyString(node, "id");
            var displayName = ReadNonEmptyString(node, "displayName");
            if (id is null || displayName is null)
                continue;
            var capsRaw = ReadInt(node, "capabilities") ?? 0;
            items.Add(new AgentDescriptor(
                Id: id,
                DisplayName: displayName,
                MacosBundleIdentifiers: ReadStringList(node, "macosBundleIdentifiers"),
                MacosAppNames: ReadStringList(node, "macosAppNames"),
                WindowsExecutableHints: ReadStringList(node, "windowsExecutableHints"),
                CliCommandNames: ReadStringList(node, "cliCommandNames"),
                Capabilities: (AgentCapabilities)capsRaw,
                PathReferenceStyle: DecodePathReferenceStyle(ReadString(node, "pathReferenceStyle")),
                IsBuiltIn: ReadBool(node, "isBuiltIn") ?? false,
                IsEnabled: ReadBool(node, "isEnabled") ?? true));
        }
        return items.Count == 0 ? Array.Empty<AgentDescriptor>() : items;
    }

    private static JsonArray EncodeCustomAgentDescriptors(IReadOnlyList<AgentDescriptor>? items)
    {
        if (items is null || items.Count == 0)
            return new JsonArray();
        return new JsonArray(items.Select(item => (JsonNode)new JsonObject
        {
            ["id"] = item.Id,
            ["displayName"] = item.DisplayName,
            ["macosBundleIdentifiers"] = EncodeStringList(item.MacosBundleIdentifiers),
            ["macosAppNames"] = EncodeStringList(item.MacosAppNames),
            ["windowsExecutableHints"] = EncodeStringList(item.WindowsExecutableHints),
            ["cliCommandNames"] = EncodeStringList(item.CliCommandNames),
            ["capabilities"] = (int)item.Capabilities,
            ["pathReferenceStyle"] = EncodePathReferenceStyle(item.PathReferenceStyle),
            ["isBuiltIn"] = item.IsBuiltIn,
            ["isEnabled"] = item.IsEnabled,
        }).ToArray());
    }

    private static IReadOnlyList<LocalAgentCliPreference> DecodeCliPreferences(JsonArray? array)
    {
        if (array is null || array.Count == 0) return Array.Empty<LocalAgentCliPreference>();
        IReadOnlyList<LocalAgentCliPreference> items = Array.Empty<LocalAgentCliPreference>();
        foreach (var node in array.OfType<JsonObject>())
        {
            if (ReadNonEmptyString(node, "agentID") is { } id)
                items = LocalAgentCliPreference.Upsert(new(id, ReadString(node, "model"), ReadString(node, "effort")), items);
        }
        return items;
    }

    private static JsonArray EncodeCliPreferences(IReadOnlyList<LocalAgentCliPreference>? items) =>
        new((items ?? []).Select(item => (JsonNode)new JsonObject
        {
            ["agentID"] = item.AgentId,
            ["model"] = item.Model,
            ["effort"] = item.Effort,
        }).ToArray());

    private static IReadOnlyList<ModelEndpointConfiguration> DecodeAgentEndpoints(JsonArray? array)
    {
        if (array is null || array.Count == 0)
            return Array.Empty<ModelEndpointConfiguration>();
        var items = new List<ModelEndpointConfiguration>();
        foreach (var node in array.OfType<JsonObject>())
        {
            var id = ReadNonEmptyString(node, "id");
            var name = ReadNonEmptyString(node, "name");
            var baseUrl = ReadNonEmptyString(node, "baseURL");
            if (id is null || name is null || baseUrl is null)
                continue;
            items.Add(new ModelEndpointConfiguration(
                Id: id,
                Name: name,
                BaseUrl: baseUrl,
                ModelIdentifier: ReadString(node, "modelIdentifier")?.Trim() ?? "",
                ProtocolKind: DecodeModelProtocolKind(ReadString(node, "protocolKind")),
                SupportsTools: ReadBool(node, "supportsTools"),
                SupportsVision: ReadBool(node, "supportsVision")));
        }
        return items.Count == 0 ? Array.Empty<ModelEndpointConfiguration>() : items;
    }

    private static JsonArray EncodeAgentEndpoints(IReadOnlyList<ModelEndpointConfiguration>? items)
    {
        if (items is null || items.Count == 0)
            return new JsonArray();
        return new JsonArray(items.Select(item =>
        {
            var obj = new JsonObject
            {
                ["id"] = item.Id,
                ["name"] = item.Name,
                ["baseURL"] = item.BaseUrl,
                ["modelIdentifier"] = item.ModelIdentifier,
                ["protocolKind"] = EncodeModelProtocolKind(item.ProtocolKind),
            };
            if (item.SupportsTools is bool supportsTools)
                obj["supportsTools"] = supportsTools;
            if (item.SupportsVision is bool supportsVision)
                obj["supportsVision"] = supportsVision;
            return (JsonNode)obj;
        }).ToArray());
    }
}
