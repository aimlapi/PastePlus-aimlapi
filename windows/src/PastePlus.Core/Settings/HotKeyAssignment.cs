namespace PastePlus.Core.Settings;

public enum HotKeySlotKind
{
    History,
    Todo,
    Collage,
    Screenshot,
    Ocr,
    Translate,
    Record,
    PinClickThroughToggle,
    PasteQueueNext,
    PastePlainText,
    Pin,
    Copy,
    PreviousRegion,
    NextRegion,
    QuickAction,
    Favorite,
    ScreenshotQuickPreset,
    ScreenshotSave,
    ScreenshotLongCapture,
    ScreenshotOcr,
    ScreenshotTranslate,
    ScreenshotRecord,
    ScreenshotColorPicker,
}

/// <summary>一个快捷键位置（mac HotKeySlot）；快速操作与快速截图预设按规则 ID 区分。</summary>
public readonly record struct HotKeySlot(HotKeySlotKind Kind, Guid QuickAction = default)
{
    public static readonly HotKeySlot History = new(HotKeySlotKind.History);
    public static readonly HotKeySlot Todo = new(HotKeySlotKind.Todo);
    public static readonly HotKeySlot Collage = new(HotKeySlotKind.Collage);
    public static readonly HotKeySlot Screenshot = new(HotKeySlotKind.Screenshot);
    public static readonly HotKeySlot Ocr = new(HotKeySlotKind.Ocr);
    public static readonly HotKeySlot Translate = new(HotKeySlotKind.Translate);
    public static readonly HotKeySlot Record = new(HotKeySlotKind.Record);
    public static readonly HotKeySlot PinClickThroughToggle = new(HotKeySlotKind.PinClickThroughToggle);
    public static readonly HotKeySlot PasteQueueNext = new(HotKeySlotKind.PasteQueueNext);
    public static readonly HotKeySlot PastePlainText = new(HotKeySlotKind.PastePlainText);
    public static readonly HotKeySlot Pin = new(HotKeySlotKind.Pin);
    public static readonly HotKeySlot Copy = new(HotKeySlotKind.Copy);
    public static readonly HotKeySlot PreviousRegion = new(HotKeySlotKind.PreviousRegion);
    public static readonly HotKeySlot NextRegion = new(HotKeySlotKind.NextRegion);
    public static readonly HotKeySlot Favorite = new(HotKeySlotKind.Favorite);
    public static readonly HotKeySlot ScreenshotSave = new(HotKeySlotKind.ScreenshotSave);
    public static readonly HotKeySlot ScreenshotLongCapture = new(HotKeySlotKind.ScreenshotLongCapture);
    public static readonly HotKeySlot ScreenshotOcr = new(HotKeySlotKind.ScreenshotOcr);
    public static readonly HotKeySlot ScreenshotTranslate = new(HotKeySlotKind.ScreenshotTranslate);
    public static readonly HotKeySlot ScreenshotRecord = new(HotKeySlotKind.ScreenshotRecord);
    public static readonly HotKeySlot ScreenshotColorPicker = new(HotKeySlotKind.ScreenshotColorPicker);

    /// <summary>截图快捷键不会被别的位置抢走（mac isProtected）。</summary>
    public bool IsProtected => Kind == HotKeySlotKind.Screenshot;

    /// <summary>是否属于仅在截图面板内生效的 6 个动作槽位（允许单键，且只在截图面板作用域内互检冲突，不与全局热键误报冲突）。</summary>
    public bool IsScreenshotPanelAction => Kind is
        HotKeySlotKind.ScreenshotSave or
        HotKeySlotKind.ScreenshotLongCapture or
        HotKeySlotKind.ScreenshotOcr or
        HotKeySlotKind.ScreenshotTranslate or
        HotKeySlotKind.ScreenshotRecord or
        HotKeySlotKind.ScreenshotColorPicker;

    /// <summary>是否在截图面板内响应（含 5 个动作与 Copy / Pin / 上一区域 / 下一区域）。</summary>
    public bool IsScreenshotPanelSlot => IsScreenshotPanelAction || Kind is
        HotKeySlotKind.Pin or
        HotKeySlotKind.Copy or
        HotKeySlotKind.PreviousRegion or
        HotKeySlotKind.NextRegion;

    /// <summary>是否注册为系统全局热键（其余只在历史面板或截图面板内响应）。</summary>
    public bool IsGlobal => !IsScreenshotPanelSlot && Kind != HotKeySlotKind.Favorite;

    /// <summary>是否允许录制无修饰单键（全局热键始终为 false）。</summary>
    public bool AllowsSingleKey => IsScreenshotPanelAction || Kind is
        HotKeySlotKind.PreviousRegion or
        HotKeySlotKind.NextRegion;

    public string Title => Kind switch
    {
        HotKeySlotKind.History => L("历史", "History"),
        HotKeySlotKind.Todo => L("待办", "Todos"),
        HotKeySlotKind.Collage => L("拼图", "Collage"),
        HotKeySlotKind.Screenshot => L("截图", "Screenshot"),
        HotKeySlotKind.Ocr => L("识别文字", "OCR"),
        HotKeySlotKind.Translate => L("截图翻译（直接翻译）", "Screenshot Translate (Direct)"),
        HotKeySlotKind.Record => L("区域录屏（直接录屏）", "Record Region (Direct)"),
        HotKeySlotKind.PinClickThroughToggle => L("切换贴图穿透", "Toggle Pin Click-Through"),
        HotKeySlotKind.PasteQueueNext => L("顺序粘贴下一项", "Paste Next in Queue"),
        HotKeySlotKind.PastePlainText => L("粘贴为纯文本", "Paste as Plain Text"),
        HotKeySlotKind.Pin => L("钉到屏幕", "Pin"),
        HotKeySlotKind.Copy => L("复制", "Copy"),
        HotKeySlotKind.PreviousRegion => L("上一截图区域", "Prev Region"),
        HotKeySlotKind.NextRegion => L("下一截图区域", "Next Region"),
        HotKeySlotKind.QuickAction => L("快速操作", "Quick Action"),
        HotKeySlotKind.ScreenshotQuickPreset => L("截图预设", "Quick Preset"),
        HotKeySlotKind.ScreenshotSave => L("保存图片", "Save Screenshot"),
        HotKeySlotKind.ScreenshotLongCapture => L("长截图", "Long Screenshot"),
        HotKeySlotKind.ScreenshotOcr => L("文字识别（OCR）", "OCR Text"),
        HotKeySlotKind.ScreenshotTranslate => L("翻译选区文字", "Translate Text"),
        HotKeySlotKind.ScreenshotRecord => L("区域录屏", "Record Region"),
        HotKeySlotKind.ScreenshotColorPicker => L("取色器", "Color Picker"),
        _ => L("收藏／取消收藏", "Star"),
    };
}

/// <summary>设置一个快捷键的结果：新的设置、被清除的其他位置、或者被哪个位置挡住了。</summary>
public sealed record HotKeyAssignResult(AppSettings Settings, IReadOnlyList<HotKeySlot> Cleared, HotKeySlot? BlockedBy);

/// <summary>
/// 快捷键分配规则（mac HotKeyAssignmentPolicy）：后设置的生效，同一作用域内原来所在的位置自动清空；
/// 截图快捷键例外，不能被别的位置占用。5 个截图面板动作仅在截图面板作用域内（彼此及 Copy/Pin/上一区域/下一区域）互检冲突，
/// 不与全局热键或仅历史面板的收藏热键误报冲突。载入设置时也按此顺序清掉重复的。
/// </summary>
public static class HotKeyAssignment
{
    public static IEnumerable<HotKeySlot> Slots(AppSettings settings) =>
        [HotKeySlot.Screenshot, HotKeySlot.Ocr, HotKeySlot.Translate, HotKeySlot.Record, HotKeySlot.History, HotKeySlot.Todo, HotKeySlot.Collage,
         HotKeySlot.Pin, HotKeySlot.Copy, HotKeySlot.PreviousRegion, HotKeySlot.NextRegion,
         .. settings.QuickActions.Select(binding => new HotKeySlot(HotKeySlotKind.QuickAction, binding.Id)),
         .. settings.ScreenshotQuickPresets.Select(preset => new HotKeySlot(HotKeySlotKind.ScreenshotQuickPreset, preset.Id)),
         HotKeySlot.Favorite, HotKeySlot.PinClickThroughToggle, HotKeySlot.PasteQueueNext, HotKeySlot.PastePlainText,
         HotKeySlot.ScreenshotSave, HotKeySlot.ScreenshotLongCapture, HotKeySlot.ScreenshotOcr,
         HotKeySlot.ScreenshotTranslate, HotKeySlot.ScreenshotRecord, HotKeySlot.ScreenshotColorPicker];

    public static bool ConflictsWith(HotKeySlot first, HotKeySlot second)
    {
        if (first == second) return false;
        if (first.IsScreenshotPanelAction || second.IsScreenshotPanelAction)
            return first.IsScreenshotPanelSlot && second.IsScreenshotPanelSlot;
        return true;
    }

    /// <summary>
    /// 如果快捷键是与截图面板内硬编码标注工具单键（L/B/R/O/A/H/M/T/N/E）重合的无修饰单键，
    /// 返回被覆盖的标注工具名称，供设置页提示（运行时面板快捷键优先于标注单键）。
    /// </summary>
    public static string? ConflictingAnnotationToolTitle(HotKey hotKey)
    {
        if (!hotKey.IsAssigned || hotKey.Modifiers != 0) return null;
        return hotKey.KeyCode switch
        {
            0x4C => L("直线", "Line"),
            0x42 => L("画笔", "Pen"),
            0x52 => L("矩形", "Rectangle"),
            0x4F => L("椭圆", "Ellipse"),
            0x41 => L("箭头", "Arrow"),
            0x48 => L("荧光笔", "Highlighter"),
            0x4D => L("马赛克", "Mosaic"),
            0x54 => L("文字", "Text"),
            0x4E => L("步数图章", "Step Stamp"),
            0x45 => L("橡皮擦", "Eraser"),
            _ => null,
        };
    }

    public static HotKey Get(AppSettings settings, HotKeySlot slot) => slot.Kind switch
    {
        HotKeySlotKind.History => settings.HistoryHotKey,
        HotKeySlotKind.Todo => settings.TodoHotKey,
        HotKeySlotKind.Collage => settings.CollageHotKey,
        HotKeySlotKind.Screenshot => settings.ScreenshotHotKey,
        HotKeySlotKind.Ocr => settings.OcrHotKey,
        HotKeySlotKind.Translate => settings.TranslateHotKey,
        HotKeySlotKind.Record => settings.RecordHotKey,
        HotKeySlotKind.PinClickThroughToggle => settings.PinClickThroughToggleHotKey,
        HotKeySlotKind.PasteQueueNext => settings.PasteQueueNextHotKey,
        HotKeySlotKind.PastePlainText => settings.PastePlainTextHotKey,
        HotKeySlotKind.Pin => settings.PinHotKey,
        HotKeySlotKind.Copy => settings.CopyHotKey,
        HotKeySlotKind.PreviousRegion => settings.PreviousRegionHotKey,
        HotKeySlotKind.NextRegion => settings.NextRegionHotKey,
        HotKeySlotKind.ScreenshotSave => settings.ScreenshotSaveHotKey,
        HotKeySlotKind.ScreenshotLongCapture => settings.ScreenshotLongCaptureHotKey,
        HotKeySlotKind.ScreenshotOcr => settings.ScreenshotOcrHotKey,
        HotKeySlotKind.ScreenshotTranslate => settings.ScreenshotTranslateHotKey,
        HotKeySlotKind.ScreenshotRecord => settings.ScreenshotRecordHotKey,
        HotKeySlotKind.ScreenshotColorPicker => settings.ScreenshotColorPickerHotKey,
        HotKeySlotKind.QuickAction => settings.QuickActions.FirstOrDefault(binding => binding.Id == slot.QuickAction)?.HotKey ?? HotKey.Unset,
        HotKeySlotKind.ScreenshotQuickPreset => settings.ScreenshotQuickPresets.FirstOrDefault(preset => preset.Id == slot.QuickAction)?.EffectiveHotKey ?? HotKey.Unset,
        _ => settings.FavoriteHotKey,
    };

    public static AppSettings Set(AppSettings settings, HotKeySlot slot, HotKey hotKey) => slot.Kind switch
    {
        HotKeySlotKind.History => settings with { HistoryHotKey = hotKey },
        HotKeySlotKind.Todo => settings with { TodoHotKey = hotKey },
        HotKeySlotKind.Collage => settings with { CollageHotKey = hotKey },
        HotKeySlotKind.Screenshot => settings with { ScreenshotHotKey = hotKey },
        HotKeySlotKind.Ocr => settings with { OcrHotKey = hotKey },
        HotKeySlotKind.Translate => settings with { TranslateHotKey = hotKey },
        HotKeySlotKind.Record => settings with { RecordHotKey = hotKey },
        HotKeySlotKind.PinClickThroughToggle => settings with { PinClickThroughToggleHotKey = hotKey },
        HotKeySlotKind.PasteQueueNext => settings with { PasteQueueNextHotKey = hotKey },
        HotKeySlotKind.PastePlainText => settings with { PastePlainTextHotKey = hotKey },
        HotKeySlotKind.Pin => settings with { PinHotKey = hotKey },
        HotKeySlotKind.Copy => settings with { CopyHotKey = hotKey },
        HotKeySlotKind.PreviousRegion => settings with { PreviousRegionHotKey = hotKey },
        HotKeySlotKind.NextRegion => settings with { NextRegionHotKey = hotKey },
        HotKeySlotKind.ScreenshotSave => settings with { ScreenshotSaveHotKey = hotKey },
        HotKeySlotKind.ScreenshotLongCapture => settings with { ScreenshotLongCaptureHotKey = hotKey },
        HotKeySlotKind.ScreenshotOcr => settings with { ScreenshotOcrHotKey = hotKey },
        HotKeySlotKind.ScreenshotTranslate => settings with { ScreenshotTranslateHotKey = hotKey },
        HotKeySlotKind.ScreenshotRecord => settings with { ScreenshotRecordHotKey = hotKey },
        HotKeySlotKind.ScreenshotColorPicker => settings with { ScreenshotColorPickerHotKey = hotKey },
        HotKeySlotKind.QuickAction => settings with
        {
            QuickActions = [.. settings.QuickActions.Select(binding => binding.Id == slot.QuickAction ? binding with { HotKey = hotKey } : binding)],
        },
        HotKeySlotKind.ScreenshotQuickPreset => settings with
        {
            ScreenshotQuickPresets = [.. settings.ScreenshotQuickPresets.Select(preset => preset.Id == slot.QuickAction ? preset with { HotKey = hotKey.IsAssigned ? hotKey : null } : preset)],
        },
        _ => settings with { FavoriteHotKey = hotKey },
    };

    /// <summary>位置标题；快速操作与截图预设用规则本身的说明。</summary>
    public static string Title(AppSettings settings, HotKeySlot slot) => slot.Kind switch
    {
        HotKeySlotKind.QuickAction => settings.QuickActions.FirstOrDefault(binding => binding.Id == slot.QuickAction)?.Title ?? slot.Title,
        HotKeySlotKind.ScreenshotQuickPreset => settings.ScreenshotQuickPresets.FirstOrDefault(preset => preset.Id == slot.QuickAction)?.DisplayTitle ?? slot.Title,
        _ => slot.Title,
    };

    public static HotKeyAssignResult Assign(AppSettings settings, HotKeySlot slot, HotKey hotKey)
    {
        if (!hotKey.IsAssigned) return new(Set(settings, slot, HotKey.Unset), [], null);
        var occupants = Slots(settings)
            .Where(other => other != slot && ConflictsWith(slot, other) && Get(settings, other) == hotKey)
            .ToList();
        if (!slot.IsProtected && occupants.FirstOrDefault(other => other.IsProtected) is { Kind: HotKeySlotKind.Screenshot } blocker)
            return new(settings, [], blocker);
        var next = Set(settings, slot, hotKey);
        var cleared = new List<HotKeySlot>();
        foreach (var occupant in occupants.Where(other => !other.IsProtected))
        {
            next = Set(next, occupant, HotKey.Unset);
            cleared.Add(occupant);
        }
        return new(next, cleared, null);
    }

    /// <summary>载入时的保险：按位置顺序，同一冲突作用域内后出现的重复快捷键清空（截图排第一，永远保留）。</summary>
    public static (AppSettings Settings, IReadOnlyList<HotKeySlot> Cleared) Sanitize(AppSettings settings)
    {
        var kept = new List<(HotKeySlot Slot, HotKey Key)>();
        var cleared = new List<HotKeySlot>();
        var next = settings;
        foreach (var slot in Slots(settings))
        {
            var hotKey = Get(next, slot);
            if (!hotKey.IsAssigned) continue;
            if (kept.Any(existing => existing.Key == hotKey && ConflictsWith(existing.Slot, slot)))
            {
                next = Set(next, slot, HotKey.Unset);
                cleared.Add(slot);
                continue;
            }
            kept.Add((slot, hotKey));
        }
        return (next, cleared);
    }
}
