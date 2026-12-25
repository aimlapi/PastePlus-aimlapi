using PastePlus.Core.Agents;
using PastePlus.Core.Services;

namespace PastePlus.Core.Settings;

public sealed record RecordingPreferences
{
    public int Duration { get; init; } = Recording.RecordingQuality.DefaultDurationSeconds;
    public int Fps { get; init; } = 15;
    public bool Gif { get; init; }
    public bool Cursor { get; init; } = true;
    public bool Clicks { get; init; } = true;
    public bool Keys { get; init; } = true;
    public bool Countdown { get; init; } = true;
    public bool AutoZoom { get; init; }
    public int Intensity { get; init; } = 1;
    public int Sensitivity { get; init; } = 1;
    public bool HighQuality { get; init; } = true;
    public bool Microphone { get; init; }
    /// <summary>录制系统声音（电脑正在播放的声音），只录进 MP4（mac recordSystemAudio）。</summary>
    public bool SystemAudio { get; init; }
    public bool AskOutputPath { get; init; } = true;
    public string Directory { get; init; } = "";
}

/// <summary>第一层：主题形态（几何、边框、质感、字体与动效），与 macOS ThemeStyle 严格对齐。</summary>
public enum ThemeStyle
{
    Standard,
    Glass,
    Cyberpunk,
    Pixel,
    Brutalism,
}

/// <summary>第二层：归属于某个主题形态的配色方案标识，与 macOS ThemePaletteID 严格对齐。</summary>
public enum ThemePaletteId
{
    Ink,
    Paper,
    Sakura,
    GlassLight,
    GlassDark,
    CyberNight,
    PixelNight,
    BrutalDark,
    BrutalLight,
}

/// <summary>单个主题形态下的配色选择：跟随系统明暗（system）或指定配色方案。</summary>
public readonly record struct ThemeColorSelection
{
    private ThemeColorSelection(bool isSystem, ThemePaletteId? palette)
    {
        IsSystem = isSystem;
        Palette = palette;
    }

    public bool IsSystem { get; }
    public ThemePaletteId? Palette { get; }

    public static ThemeColorSelection System { get; } = new(true, null);

    public static ThemeColorSelection Of(ThemePaletteId palette) => new(false, palette);

    public string RawValue => IsSystem
        ? "system"
        : (Palette ?? ThemePaletteId.Ink).RawValue();

    public static bool TryParse(string? raw, out ThemeColorSelection selection)
    {
        if (string.IsNullOrWhiteSpace(raw))
        {
            selection = default;
            return false;
        }
        var trimmed = raw.Trim();
        if (trimmed.Equals("system", StringComparison.OrdinalIgnoreCase))
        {
            selection = System;
            return true;
        }
        if (ThemeStyles.TryParsePalette(trimmed, out var palette))
        {
            selection = Of(palette);
            return true;
        }
        selection = default;
        return false;
    }
}

/// <summary>两层主题形态与配色方案的元信息、解析与旧版一维 AppTheme 双向映射（对齐 macOS DomainModels.swift）。</summary>
public static class ThemeStyles
{
    public static readonly ThemeStyle[] All =
    [
        ThemeStyle.Standard,
        ThemeStyle.Glass,
        ThemeStyle.Cyberpunk,
        ThemeStyle.Pixel,
        ThemeStyle.Brutalism,
    ];

    private static readonly ThemePaletteId[] StandardPalettes = [ThemePaletteId.Ink, ThemePaletteId.Paper, ThemePaletteId.Sakura];
    private static readonly ThemePaletteId[] GlassPalettes = [ThemePaletteId.GlassLight, ThemePaletteId.GlassDark];
    private static readonly ThemePaletteId[] CyberpunkPalettes = [ThemePaletteId.CyberNight];
    private static readonly ThemePaletteId[] PixelPalettes = [ThemePaletteId.PixelNight];
    private static readonly ThemePaletteId[] BrutalismPalettes = [ThemePaletteId.BrutalDark, ThemePaletteId.BrutalLight];

    public static string RawValue(this ThemeStyle style) => style switch
    {
        ThemeStyle.Standard => "standard",
        ThemeStyle.Glass => "glass",
        ThemeStyle.Cyberpunk => "cyberpunk",
        ThemeStyle.Pixel => "pixel",
        ThemeStyle.Brutalism => "brutalism",
        _ => "standard",
    };

    public static bool TryParseStyle(string? raw, out ThemeStyle style)
    {
        if (string.IsNullOrWhiteSpace(raw))
        {
            style = ThemeStyle.Standard;
            return false;
        }
        switch (raw.Trim().ToLowerInvariant())
        {
            case "standard":
                style = ThemeStyle.Standard;
                return true;
            case "glass":
                style = ThemeStyle.Glass;
                return true;
            case "cyberpunk":
            case "blueprint":
                style = ThemeStyle.Cyberpunk;
                return true;
            case "pixel":
                style = ThemeStyle.Pixel;
                return true;
            case "brutalism":
                style = ThemeStyle.Brutalism;
                return true;
            default:
                style = ThemeStyle.Standard;
                return false;
        }
    }

    public static string RawValue(this ThemePaletteId palette) => palette switch
    {
        ThemePaletteId.Ink => "ink",
        ThemePaletteId.Paper => "paper",
        ThemePaletteId.Sakura => "sakura",
        ThemePaletteId.GlassLight => "glassLight",
        ThemePaletteId.GlassDark => "glassDark",
        ThemePaletteId.CyberNight => "cyberNight",
        ThemePaletteId.PixelNight => "pixelNight",
        ThemePaletteId.BrutalDark => "brutalDark",
        ThemePaletteId.BrutalLight => "brutalLight",
        _ => "ink",
    };

    public static bool TryParsePalette(string? raw, out ThemePaletteId palette)
    {
        if (string.IsNullOrWhiteSpace(raw))
        {
            palette = ThemePaletteId.Ink;
            return false;
        }
        switch (raw.Trim().ToLowerInvariant())
        {
            case "ink":
                palette = ThemePaletteId.Ink;
                return true;
            case "paper":
                palette = ThemePaletteId.Paper;
                return true;
            case "sakura":
                palette = ThemePaletteId.Sakura;
                return true;
            case "glasslight":
            case "glass":
                palette = ThemePaletteId.GlassLight;
                return true;
            case "glassdark":
                palette = ThemePaletteId.GlassDark;
                return true;
            case "cybernight":
            case "blueprint":
                palette = ThemePaletteId.CyberNight;
                return true;
            case "pixelnight":
            case "pixel":
                palette = ThemePaletteId.PixelNight;
                return true;
            case "brutaldark":
            case "brutalism":
                palette = ThemePaletteId.BrutalDark;
                return true;
            case "brutallight":
                palette = ThemePaletteId.BrutalLight;
                return true;
            default:
                palette = ThemePaletteId.Ink;
                return false;
        }
    }

    public static IReadOnlyList<ThemePaletteId> AvailablePalettes(this ThemeStyle style) => style switch
    {
        ThemeStyle.Standard => StandardPalettes,
        ThemeStyle.Glass => GlassPalettes,
        ThemeStyle.Cyberpunk => CyberpunkPalettes,
        ThemeStyle.Pixel => PixelPalettes,
        ThemeStyle.Brutalism => BrutalismPalettes,
        _ => StandardPalettes,
    };

    public static ThemePaletteId DefaultPalette(this ThemeStyle style) => style switch
    {
        ThemeStyle.Standard => ThemePaletteId.Ink,
        ThemeStyle.Glass => ThemePaletteId.GlassLight,
        ThemeStyle.Cyberpunk => ThemePaletteId.CyberNight,
        ThemeStyle.Pixel => ThemePaletteId.PixelNight,
        ThemeStyle.Brutalism => ThemePaletteId.BrutalDark,
        _ => ThemePaletteId.Ink,
    };

    public static ThemeColorSelection DefaultSelection(this ThemeStyle style) =>
        ThemeColorSelection.Of(style.DefaultPalette());

    public static bool TryGetSystemPalettes(this ThemeStyle style, out ThemePaletteId light, out ThemePaletteId dark)
    {
        switch (style)
        {
            case ThemeStyle.Standard:
                light = ThemePaletteId.Paper;
                dark = ThemePaletteId.Ink;
                return true;
            case ThemeStyle.Glass:
                light = ThemePaletteId.GlassLight;
                dark = ThemePaletteId.GlassDark;
                return true;
            case ThemeStyle.Brutalism:
                light = ThemePaletteId.BrutalLight;
                dark = ThemePaletteId.BrutalDark;
                return true;
            default:
                light = default;
                dark = default;
                return false;
        }
    }

    public static bool SupportsSystemAppearance(this ThemeStyle style) =>
        TryGetSystemPalettes(style, out _, out _);

    public static bool SupportsTranslucency(this ThemeStyle _) => true;

    public static ThemeStyle StyleOf(this ThemePaletteId palette) => palette switch
    {
        ThemePaletteId.Ink or ThemePaletteId.Paper or ThemePaletteId.Sakura => ThemeStyle.Standard,
        ThemePaletteId.GlassLight or ThemePaletteId.GlassDark => ThemeStyle.Glass,
        ThemePaletteId.CyberNight => ThemeStyle.Cyberpunk,
        ThemePaletteId.PixelNight => ThemeStyle.Pixel,
        ThemePaletteId.BrutalDark or ThemePaletteId.BrutalLight => ThemeStyle.Brutalism,
        _ => ThemeStyle.Standard,
    };

    public static bool IsDark(this ThemePaletteId palette) => palette switch
    {
        ThemePaletteId.Ink or ThemePaletteId.GlassDark or ThemePaletteId.CyberNight
            or ThemePaletteId.PixelNight or ThemePaletteId.BrutalDark => true,
        _ => false,
    };

    public static ThemeColorSelection NormalizeSelection(this ThemeStyle style, ThemeColorSelection? selection)
    {
        if (selection is not { } value) return style.DefaultSelection();
        if (value.IsSystem) return style.SupportsSystemAppearance() ? ThemeColorSelection.System : style.DefaultSelection();
        if (value.Palette is { } id && style.AvailablePalettes().Contains(id)) return ThemeColorSelection.Of(id);
        return style.DefaultSelection();
    }

    public static ThemePaletteId ResolvePalette(this ThemeStyle style, ThemeColorSelection? selection, bool systemPrefersDark)
    {
        var normalized = style.NormalizeSelection(selection);
        if (normalized.IsSystem && style.TryGetSystemPalettes(out var light, out var dark))
        {
            return systemPrefersDark ? dark : light;
        }
        return normalized.Palette ?? style.DefaultPalette();
    }

    public static (ThemeStyle Style, ThemeColorSelection Selection) ToThemeComponents(this AppTheme theme) => theme switch
    {
        AppTheme.System => (ThemeStyle.Standard, ThemeColorSelection.System),
        AppTheme.Ink => (ThemeStyle.Standard, ThemeColorSelection.Of(ThemePaletteId.Ink)),
        AppTheme.Paper => (ThemeStyle.Standard, ThemeColorSelection.Of(ThemePaletteId.Paper)),
        AppTheme.Sakura => (ThemeStyle.Standard, ThemeColorSelection.Of(ThemePaletteId.Sakura)),
        AppTheme.Blueprint => (ThemeStyle.Cyberpunk, ThemeColorSelection.Of(ThemePaletteId.CyberNight)),
        AppTheme.Glass => (ThemeStyle.Glass, ThemeColorSelection.Of(ThemePaletteId.GlassLight)),
        AppTheme.Pixel => (ThemeStyle.Pixel, ThemeColorSelection.Of(ThemePaletteId.PixelNight)),
        AppTheme.Brutalism => (ThemeStyle.Brutalism, ThemeColorSelection.Of(ThemePaletteId.BrutalDark)),
        _ => (ThemeStyle.Standard, ThemeColorSelection.System),
    };

    public static AppTheme LegacyApproximation(ThemeStyle style, ThemeColorSelection selection)
    {
        var normalized = style.NormalizeSelection(selection);
        return style switch
        {
            ThemeStyle.Standard => normalized.IsSystem
                ? AppTheme.System
                : normalized.Palette switch
                {
                    ThemePaletteId.Paper => AppTheme.Paper,
                    ThemePaletteId.Sakura => AppTheme.Sakura,
                    _ => AppTheme.Ink,
                },
            ThemeStyle.Glass => AppTheme.Glass,
            ThemeStyle.Cyberpunk => AppTheme.Blueprint,
            ThemeStyle.Pixel => AppTheme.Pixel,
            ThemeStyle.Brutalism => AppTheme.Brutalism,
            _ => AppTheme.Ink,
        };
    }

    public static AppTheme LegacyApproximation(ThemeStyle style, ThemePaletteId palette) => style switch
    {
        ThemeStyle.Standard => palette switch
        {
            ThemePaletteId.Paper => AppTheme.Paper,
            ThemePaletteId.Sakura => AppTheme.Sakura,
            _ => AppTheme.Ink,
        },
        ThemeStyle.Glass => AppTheme.Glass,
        ThemeStyle.Cyberpunk => AppTheme.Blueprint,
        ThemeStyle.Pixel => AppTheme.Pixel,
        ThemeStyle.Brutalism => AppTheme.Brutalism,
        _ => AppTheme.Ink,
    };
}

/// <summary>兼容旧版一维主题标识；新代码优先使用 <see cref="ThemeStyle"/> + <see cref="ThemeColorSelection"/>。</summary>
public enum AppTheme
{
    System,
    Ink,
    Paper,
    Sakura,
    Blueprint,
    Glass,
    Pixel,
    Brutalism,
}

/// <summary>历史面板的呈现形态，取值与 mac 版 HistoryPanelStyle 一致。</summary>
public enum HistoryPanelStyle
{
    /// <summary>标准卡片栏：底部抽屉 + 横向滚动卡片。</summary>
    Cards,
    /// <summary>晾衣架：透明背景，卡片夹在横杆上，可以拖到其他应用里粘贴。</summary>
    Clothesline,
    /// <summary>跟随光标：在鼠标指针旁弹出托盘同款的紧凑面板（mac 0.18.11）。</summary>
    Cursor,
}

/// <summary>历史面板贴靠位置，横向面板支持顶部和底部。</summary>
public enum HistoryPanelPlacement { Bottom, Top }

/// <summary>图片导出/保存的默认文件格式（仅用于保存与下载，不影响剪贴板复制）。</summary>
public enum ImageExportFormat
{
    Png,
    Jpeg,
}

/// <summary>截图选区完成后的默认动作（按住 Alt 松开鼠标可临时进入完整标注）。</summary>
public enum ScreenshotPostSelectionAction
{
    Annotate,
    Copy,
    Pin,
    Save,
    Ocr,
}

/// <summary>带有独立全局快捷键与输出偏好的快速截图预设。</summary>
public sealed record ScreenshotQuickPreset
{
    public Guid Id { get; init; } = Guid.NewGuid();
    public string Name { get; init; } = "";
    public ScreenshotPostSelectionAction Action { get; init; } = ScreenshotPostSelectionAction.Copy;
    public bool ApplyStyle { get; init; } = true;
    public string? SaveDirectoryPath { get; init; }
    public HotKey? HotKey { get; init; }

    public HotKey EffectiveHotKey => HotKey is { IsAssigned: true } key ? key : Settings.HotKey.Unset;

    public string DisplayTitle => string.IsNullOrWhiteSpace(Name)
        ? Action switch
        {
            ScreenshotPostSelectionAction.Pin => L("快速钉图", "Quick Pin"),
            ScreenshotPostSelectionAction.Save => L("快速保存", "Quick Save"),
            ScreenshotPostSelectionAction.Ocr => L("快速识字", "Quick OCR"),
            _ => L("快速复制", "Quick Copy"),
        }
        : Name.Trim();
}

/// <summary>
/// 0.1.0 用到的设置。后续版本新增功能时只往这里加属性，并在 <see cref="SettingsCodec"/> 里读写，
/// 旧数据缺字段就取默认值，不需要数据迁移。
/// </summary>
public sealed record AppSettings
{
    public RecordingPreferences Recording { get; init; } = new();
    /// <summary>图片与下载的自定义保存位置（空字符串表示系统「下载」文件夹；与 mac exportDirectoryPath 键一致）。</summary>
    public string ExportDirectoryPath { get; init; } = "";
    /// <summary>收藏夹导出为 Markdown 的默认保存位置（空字符串表示系统「下载」文件夹；与 mac markdownExportDirectoryPath 键一致）。</summary>
    public string MarkdownExportDirectoryPath { get; init; } = "";
    /// <summary>图片导出/保存的默认文件格式（顶层 JSON 键 imageExportFormat）。</summary>
    public ImageExportFormat ImageExportFormat { get; init; } = ImageExportFormat.Png;
    /// <summary>每小时自动检查更新（mac 自动检查更新，默认开）。</summary>
    public bool AutoCheckUpdates { get; init; } = true;
    /// <summary>
    /// 后台下载、空闲时自动安装并重新打开（mac 自动下载并安装）。mac 默认关；Windows 之前一直是后台下载、退出时安装，
    /// 默认开着最接近原来的行为，也最省心。
    /// </summary>
    public bool AutoInstallUpdates { get; init; } = true;
    /// <summary>是否接收测试版更新（win-beta 通道），默认关闭。</summary>
    public bool ReceiveBetaUpdates { get; init; }
    public int CollageLayout { get; init; } = 7;
    public int CollageAspect { get; init; }
    public int CollageScale { get; init; } = 1;
    public int CollageGap { get; init; }
    public int CollageRadius { get; init; }
    public int CollagePadding { get; init; }
    public int CollageBackground { get; init; }
    public int CollageBorder { get; init; }
    public int CollageCanvasRadius { get; init; }
    public uint CollageBackgroundColor { get; init; }
    public uint CollageBorderColor { get; init; } = 0xFFFFFFFF;
    public string CollageBackgroundImage { get; init; } = "";
    public string CollageFavorites { get; init; } = "";
    public string ScreenshotSizesByDisplay { get; init; } = "{}";
    public ClipboardHistoryLimits HistoryLimits { get; init; } = ClipboardHistoryLimits.Default;
    public bool IsMonitoringPaused { get; init; }
    public bool AutoHidePanels { get; init; } = true;

    /// <summary>用 Win+V 打开历史面板，代替系统剪贴板历史。默认关闭，由用户自行打开。</summary>
    public bool TakeOverWinV { get; init; }
    public bool RestorePinsOnLaunch { get; init; } = true;
    public HotKey PinClickThroughToggleHotKey { get; init; } = HotKey.PinClickThroughToggleDefault;
    public HotKey HistoryHotKey { get; init; } = HotKey.HistoryDefault;
    public HotKey ScreenshotHotKey { get; init; } = HotKey.ScreenshotDefault;
    public bool ScreenshotNumberedAnnotations { get; init; }
    /// <summary>上次使用的标注颜色（0xRRGGBB），下次截图沿用。</summary>
    public uint ScreenshotAnnotationColor { get; init; } = Presentation.AnnotationColors.Default;
    /// <summary>最近一次在色盘里选的颜色，作为色板最后一格保留。</summary>
    public uint? ScreenshotCustomColor { get; init; }
    public double ScreenshotRectangleCornerRadius { get; init; }
    public double ScreenshotOutputRadius { get; init; }
    public int ScreenshotPadding { get; init; } = 24;
    public bool ScreenshotShadow { get; init; }
    public bool ScreenshotMemory { get; init; } = true;
    public bool ScreenshotRenumber { get; init; } = true;
    public bool ScreenshotHdrToneMapping { get; init; } = true;
    public bool ScreenshotCaptureOccludedWindows { get; init; }
    public int ScreenshotElementSnapDelayMs { get; init; } = Presentation.CaptureElementPolicy.DefaultSnapDelayMs;
    public ScreenshotPostSelectionAction ScreenshotPostSelectionAction { get; init; } = ScreenshotPostSelectionAction.Annotate;
    public IReadOnlyList<ScreenshotQuickPreset> ScreenshotQuickPresets { get; init; } = Array.Empty<ScreenshotQuickPreset>();
    public Presentation.CaptureTool ScreenshotLastAnnotationTool { get; init; } = Presentation.CaptureTool.Rectangle;
    public bool ScreenshotRememberLastAnnotationTool { get; init; } = true;
    public Presentation.CaptureTool ScreenshotDefaultAnnotationTool { get; init; } = Presentation.CaptureTool.Rectangle;
    public Presentation.HighlighterStyle ScreenshotHighlighterStyle { get; init; } = Presentation.HighlighterStyle.Freehand;
    public double ScreenshotHighlighterOpacity { get; init; } = Presentation.CaptureAnnotation.DefaultHighlighterOpacity;
    public Presentation.EraserMode ScreenshotEraserMode { get; init; } = Presentation.EraserMode.Vector;
    public uint ScreenshotBackground { get; init; }
    public double ScreenshotStrokeSize { get; init; } = 4.8;
    public double ScreenshotTextSize { get; init; } = 18;
    /// 截图外框背景预设（与 mac screenshotStyle.backdropPreset 对齐，默认 none）。
    public string ScreenshotBackdropPreset { get; init; } = "none";
    /// 截图窗口装饰顶栏样式（与 mac screenshotStyle.windowChrome 对齐，默认 none）。
    public string ScreenshotWindowChrome { get; init; } = "none";
    public string TranslationEndpoint { get; init; } = "https://api.openai.com/v1/chat/completions";
    public string TranslationModel { get; init; } = "gpt-6-luna";
    /// 截图翻译使用的端点 ID（与 mac screenshotTranslationProviderID 对齐）。
    public string ScreenshotTranslationProviderID { get; init; } = "";
    public HotKey OcrHotKey { get; init; } = new(0x4F, HotKey.ModControl | HotKey.ModAlt);
    /// <summary>全局直接翻译截图（选区后自动识别并翻译），默认未分配。</summary>
    public HotKey TranslateHotKey { get; init; } = HotKey.Unset;
    /// <summary>全局直接区域录屏（选区后直接弹出录屏设置），默认未分配。</summary>
    public HotKey RecordHotKey { get; init; } = HotKey.Unset;
    /// <summary>
    /// 文字识别用哪个引擎。默认系统自带；选离线 PP-OCRv6 但运行时/模型没下载时，
    /// 识别会静默落回系统 OCR，而不是把「未安装」当成识别结果抛出来。
    /// </summary>
    public OcrEngineKind OcrEnginePreference { get; init; } = OcrEngineKind.System;
    /// <summary>离线模型档位（轻量 / 标准 / 高精度）。各档独立下载，切换不会自动下载。</summary>
    public OcrModelVariant OcrModelVariant { get; init; } = OcrModelVariant.Small;
    /// <summary>
    /// 离线识别引擎的空闲释放窗口（秒）：最后一次识别后保留这么久，然后释放引擎内存。
    /// 0 表示一直保留（识别最跟手，但标准档要常驻 300 MB 以上）。
    /// </summary>
    public int OcrIdleReleaseSeconds { get; init; } = OcrEngineRelease.DefaultSeconds;
    public HotKey CollageHotKey { get; init; } = new(0x50, HotKey.ModControl | HotKey.ModAlt);
    public HotKey TodoHotKey { get; init; } = new(0x54, HotKey.ModControl | HotKey.ModAlt);
    /// <summary>待办面板贴在屏幕右侧（默认）还是左侧（mac todoPanelPlacement）。</summary>
    public bool TodoPanelOnLeft { get; init; }
    /// <summary>面板内：钉到屏幕（历史面板与截图标注）。</summary>
    public HotKey PinHotKey { get; init; } = HotKey.PinDefault;
    /// <summary>面板内：复制（历史面板与截图标注）。</summary>
    public HotKey CopyHotKey { get; init; } = HotKey.CopyDefault;
    /// <summary>面板内：收藏 / 取消收藏。</summary>
    public HotKey FavoriteHotKey { get; init; } = HotKey.FavoriteDefault;
    /// <summary>截图面板内：保存截图（默认 Ctrl+S）。</summary>
    public HotKey ScreenshotSaveHotKey { get; init; } = HotKey.ScreenshotSaveDefault;
    /// <summary>截图面板内：启动滚动长截图（默认 S）。</summary>
    public HotKey ScreenshotLongCaptureHotKey { get; init; } = HotKey.ScreenshotLongCaptureDefault;
    /// <summary>截图面板内：识别文字 OCR（默认 Ctrl+O，避开椭圆标注单键 O）。</summary>
    public HotKey ScreenshotOcrHotKey { get; init; } = HotKey.ScreenshotOcrDefault;
    /// <summary>截图面板内：识别并翻译选区文字（默认 Ctrl+T，避开文字标注单键 T）。</summary>
    public HotKey ScreenshotTranslateHotKey { get; init; } = HotKey.ScreenshotTranslateDefault;
    /// <summary>截图面板内：区域录屏（默认 Ctrl+R，避开矩形标注单键 R）。</summary>
    public HotKey ScreenshotRecordHotKey { get; init; } = HotKey.ScreenshotRecordDefault;
    /// <summary>截图面板内：像素取色器（默认 C）。</summary>
    public HotKey ScreenshotColorPickerHotKey { get; init; } = HotKey.ScreenshotColorPickerDefault;
    /// <summary>截图标注：上一个 / 下一个记住的截图区域。</summary>
    public HotKey PreviousRegionHotKey { get; init; } = HotKey.PreviousRegionDefault;
    public HotKey NextRegionHotKey { get; init; } = HotKey.NextRegionDefault;
    /// <summary>第一层：当前主题形态（默认现代 / 流光玻璃 / 赛博朋克 / 像素背包 / 粗野主义）。</summary>
    public ThemeStyle ThemeStyle { get; init; } = ThemeStyle.Standard;
    /// <summary>第二层：各主题形态独立记住的配色方案选择（Windows 默认在 Standard 下跟随系统）。</summary>
    public ThemePaletteMap ThemePalettes { get; init; } = ThemePaletteMap.WindowsDefault;
    /// <summary>全主题形态通用的表面不透明度映射（0.50–1.00；未设置时流光玻璃默认 0.78，其余默认 1.00）。</summary>
    public ThemeStyleOpacityMap ThemeStyleSurfaceOpacity { get; init; } = ThemeStyleOpacityMap.Empty;
    /// <summary>兼容旧配置：按形态保存的表面实度增量（0 = 主题原样，1 = 完全实色）。</summary>
    public ThemeStyleSolidityMap ThemeStyleSurfaceSolidity { get; init; } = ThemeStyleSolidityMap.Empty;
    /// <summary>自定义面板背景图配置（与 macOS panelBackdrop JSON 对齐）。</summary>
    public Presentation.PanelBackdropSettings PanelBackdrop { get; init; } = Presentation.PanelBackdropSettings.Default;
    /// <summary>晾衣杆软硬度配置（0..1 按形态存储，与 macOS clotheslineRailSoftness JSON 对齐）。</summary>
    public Presentation.ClotheslineRailSoftnessMap ClotheslineRailSoftness { get; init; } = Presentation.ClotheslineRailSoftnessMap.Empty;
    /// <summary>操作音效反馈配置（默认关闭，与 macOS soundFeedback JSON 对齐）。</summary>
    public SoundFeedbackSettings SoundFeedback { get; init; } = SoundFeedbackSettings.Default;
    /// <summary>跨设备同步的开关（与 macOS sync JSON 对齐）；没有加入同步空间时不起作用。</summary>
    public SyncSettings Sync { get; init; } = SyncSettings.Default;

    /// <summary>当前主题形态下的配色选择。</summary>
    public ThemeColorSelection ThemeColorSelection => (ThemePalettes ?? ThemePaletteMap.Empty).Get(ThemeStyle);

    /// <summary>指定主题形态下记住的配色选择。</summary>
    public ThemeColorSelection ColorSelectionFor(ThemeStyle style) => (ThemePalettes ?? ThemePaletteMap.Empty).Get(style);

    /// <summary>解析当前生效的配色方案 ID。</summary>
    public ThemePaletteId ResolveThemePalette(bool systemPrefersDark) =>
        ThemeStyle.ResolvePalette(ThemeColorSelection, systemPrefersDark);

    /// <summary>指定主题形态的生效表面不透明度（0.50–1.00）。</summary>
    public double SurfaceOpacityFor(ThemeStyle style) =>
        (ThemeStyleSurfaceOpacity ?? ThemeStyleOpacityMap.Empty).Get(style);

    /// <summary>当前主题形态的生效表面不透明度（0.50–1.00）。</summary>
    public double CurrentSurfaceOpacity => SurfaceOpacityFor(ThemeStyle);

    /// <summary>当前主题形态是否自定义了非默认的表面不透明度。</summary>
    public bool IsCustomSurfaceOpacity => (ThemeStyleSurfaceOpacity ?? ThemeStyleOpacityMap.Empty).HasCustom(ThemeStyle);

    /// <summary>兼容旧版一维主题读写：读取返回最接近的一维主题，写入同步更新两层主题字段。</summary>
    public AppTheme Theme
    {
        get => ThemeStyles.LegacyApproximation(ThemeStyle, ThemeColorSelection);
        init
        {
            var (style, selection) = value.ToThemeComponents();
            ThemeStyle = style;
            ThemePalettes = (ThemePalettes ?? ThemePaletteMap.Empty).With(style, selection);
        }
    }

    /// <summary>兼容旧版按 <see cref="AppTheme"/> 读写表面实度；同步维护两层不透明度与实度映射。</summary>
    public ThemeSurfaceSolidityMap ThemeSurfaceSolidity
    {
        get
        {
            var map = ThemeSurfaceSolidityMap.Empty;
            var solidityMap = ThemeStyleSurfaceSolidity ?? ThemeStyleSolidityMap.Empty;
            foreach (var (style, solidity) in solidityMap.Entries)
            {
                var palette = style.ResolvePalette(ColorSelectionFor(style), systemPrefersDark: true);
                map = map.With(ThemeStyles.LegacyApproximation(style, palette), solidity);
            }
            return map;
        }
        init
        {
            var styleSolidity = ThemeStyleSolidityMap.Empty;
            if (value is not null)
            {
                foreach (var (legacyTheme, solidity) in value.Entries)
                {
                    if (legacyTheme == AppTheme.System) continue;
                    styleSolidity = styleSolidity.With(legacyTheme.ToThemeComponents().Style, solidity);
                }
            }
            ThemeStyleSurfaceSolidity = styleSolidity;
            var opacityMap = ThemeStyleSurfaceOpacity ?? ThemeStyleOpacityMap.Empty;
            var glassSolidity = styleSolidity.Get(ThemeStyle.Glass);
            ThemeStyleSurfaceOpacity = glassSolidity > 0.001
                ? opacityMap.With(ThemeStyle.Glass, ThemeSurfaceOpacity.OpacityFromLegacySolidity(glassSolidity, ThemeStyle.Glass))
                : opacityMap.Without(ThemeStyle.Glass);
        }
    }

    public double SurfaceSolidityFor(AppTheme theme)
    {
        if (theme == AppTheme.System) return 0;
        return (ThemeStyleSurfaceSolidity ?? ThemeStyleSolidityMap.Empty).Get(theme.ToThemeComponents().Style);
    }

    public double CurrentSurfaceSolidity => (ThemeStyleSurfaceSolidity ?? ThemeStyleSolidityMap.Empty).Get(ThemeStyle);

    public AppSettings WithThemeColorSelection(ThemeColorSelection selection) =>
        this with { ThemePalettes = (ThemePalettes ?? ThemePaletteMap.Empty).With(ThemeStyle, selection) };

    public AppSettings WithSurfaceOpacity(ThemeStyle style, double opacity)
    {
        var clamped = ThemeSurfaceOpacity.ClampedOpacity(opacity);
        var nextOpacity = (ThemeStyleSurfaceOpacity ?? ThemeStyleOpacityMap.Empty).With(style, clamped);
        var nextSolidity = ThemeStyleSurfaceSolidity ?? ThemeStyleSolidityMap.Empty;
        if (style == ThemeStyle.Glass)
        {
            var legacy = ThemeSurfaceOpacity.LegacySolidityFromOpacity(clamped, ThemeStyle.Glass);
            nextSolidity = legacy > 0.001
                ? nextSolidity.With(ThemeStyle.Glass, legacy)
                : nextSolidity.Without(ThemeStyle.Glass);
        }
        return this with
        {
            ThemeStyleSurfaceOpacity = nextOpacity,
            ThemeStyleSurfaceSolidity = nextSolidity,
        };
    }

    public AppSettings ResetSurfaceOpacity(ThemeStyle style)
    {
        var nextOpacity = (ThemeStyleSurfaceOpacity ?? ThemeStyleOpacityMap.Empty).Without(style);
        var nextSolidity = ThemeStyleSurfaceSolidity ?? ThemeStyleSolidityMap.Empty;
        if (style == ThemeStyle.Glass)
        {
            nextSolidity = nextSolidity.Without(ThemeStyle.Glass);
        }
        return this with
        {
            ThemeStyleSurfaceOpacity = nextOpacity,
            ThemeStyleSurfaceSolidity = nextSolidity,
        };
    }
    public Localization.AppLanguage Language { get; init; } = Localization.AppLanguage.System;
    public HistoryPanelStyle HistoryPanelStyle { get; init; } = HistoryPanelStyle.Cards;
    public HistoryPanelPlacement HistoryPanelPlacement { get; init; } = HistoryPanelPlacement.Bottom;
    public HistoryTabSettings HistoryTabs { get; init; } = HistoryTabSettings.Default;
    public bool OpenTodoInHistoryPanel { get; init; }
    public HistoryTab? LastHistoryTab { get; init; }
    /// <summary>剪贴板图片后台离线 OCR 索引开关（与 mac indexClipboardImagesWithOCR 键对齐）。</summary>
    public bool IndexClipboardImagesWithOcr { get; init; } = false;
    /// <summary>顺序粘贴队列粘贴下一条的全局快捷键（与 mac pasteQueueNextHotKey 键对齐）。</summary>
    public HotKey PasteQueueNextHotKey { get; init; } = HotKey.Unset;
    /// <summary>将当前系统剪贴板去除格式后直接粘贴为纯文本的全局快捷键（与 mac pastePlainTextHotKey 键对齐）。</summary>
    public HotKey PastePlainTextHotKey { get; init; } = HotKey.Unset;
    /// <summary>自定义 AI Agent 描述列表（与 mac customAgentDescriptors 键对齐）。</summary>
    public IReadOnlyList<AgentDescriptor> CustomAgentDescriptors { get; init; } = Array.Empty<AgentDescriptor>();
    /// <summary>默认外发目标 AI Agent ID（与 mac preferredOutboundAgentID 键对齐）。</summary>
    public string PreferredOutboundAgentID { get; init; } = "claude-desktop";
    /// <summary>外发图片给 AI 的最大长边像素上限（640..4096，与 mac agentImageMaxPixelEdge 键对齐）。</summary>
    public int AgentImageMaxPixelEdge { get; init; } = 1600;
    /// <summary>是否启用生产级 CLI / MCP 入站服务（与 mac enableAgentCLI 键对齐）。</summary>
    public bool EnableAgentCli { get; init; }
    /// <summary>AI 模型端点配置列表（与 mac agentEndpoints 键对齐）。</summary>
    public IReadOnlyList<ModelEndpointConfiguration> AgentEndpoints { get; init; } = Array.Empty<ModelEndpointConfiguration>();
    /// <summary>当前激活的模型端点 ID（与 mac activeAgentProviderID 键对齐）。</summary>
    public string ActiveAgentProviderID { get; init; } = "";
    /// <summary>各本机 CLI 的默认模型与思考强度（与 mac localAgentCLIPreferences 键对齐）。</summary>
    public IReadOnlyList<LocalAgentCliPreference> LocalAgentCliPreferences { get; init; } = Array.Empty<LocalAgentCliPreference>();
    /// <summary>向 AI 发送截图辅助任务时是否附带图像（与 mac sendImageToAgent 键对齐）。</summary>
    public bool SendImageToAgent { get; init; } = true;
    /// <summary>是否已确认首次使用远程模型端点时的隐私提示（与 mac hasAcceptedRemoteAgentPrivacyNotice 键对齐）。</summary>
    public bool HasAcceptedRemoteAgentPrivacyNotice { get; init; }
    public IReadOnlyList<QuickActionBinding> QuickActions { get; init; } = Array.Empty<QuickActionBinding>();
    public SettingsGuidance Guidance { get; init; } = new();

    public AppSettings NormalizeHistoryTabs()
    {
        var normalized = (HistoryTabs ?? HistoryTabSettings.Default).Normalize();
        var openTodo = normalized.ContainsTodos && OpenTodoInHistoryPanel;
        if (ReferenceEquals(normalized, HistoryTabs) && openTodo == OpenTodoInHistoryPanel)
            return this;
        return this with
        {
            HistoryTabs = normalized,
            OpenTodoInHistoryPanel = openTodo,
        };
    }
}
