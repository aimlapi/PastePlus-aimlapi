using System.Globalization;

namespace PastePlus.Core.Services;

/// <summary>
/// Top-left normalized bounding box in 0..1 screenshot coordinates.
/// </summary>
public readonly record struct ScreenshotNormalizedBox(double X, double Y, double Width, double Height)
{
    public double MinX => X;
    public double MinY => Y;
    public double MaxX => X + Width;
    public double MaxY => Y + Height;
    public double MidX => X + Width * 0.5;
    public double MidY => Y + Height * 0.5;

    internal double Area => Math.Max(0, Width) * Math.Max(0, Height);

    public ScreenshotNormalizedBox Clamped()
    {
        double x = double.IsFinite(X) ? X : 0;
        double y = double.IsFinite(Y) ? Y : 0;
        double w = double.IsFinite(Width) ? Math.Max(0, Width) : 0;
        double h = double.IsFinite(Height) ? Math.Max(0, Height) : 0;
        double left = Math.Clamp(x, 0, 1);
        double top = Math.Clamp(y, 0, 1);
        double rightRaw = x + w;
        double bottomRaw = y + h;
        double right = double.IsFinite(rightRaw) ? Math.Clamp(rightRaw, left, 1) : (w > 0 ? 1 : left);
        double bottom = double.IsFinite(bottomRaw) ? Math.Clamp(bottomRaw, top, 1) : (h > 0 ? 1 : top);
        return new ScreenshotNormalizedBox(left, top, right - left, bottom - top);
    }

    internal double IntersectionArea(ScreenshotNormalizedBox other)
    {
        double ix = Math.Max(0, Math.Min(MaxX, other.MaxX) - Math.Max(MinX, other.MinX));
        double iy = Math.Max(0, Math.Min(MaxY, other.MaxY) - Math.Max(MinY, other.MinY));
        return ix * iy;
    }

    internal double IoU(ScreenshotNormalizedBox other)
    {
        double inter = IntersectionArea(other);
        if (inter <= 0) return 0;
        double union = Area + other.Area - inter;
        return union > 0 ? inter / union : 0;
    }

    internal ScreenshotNormalizedBox Union(ScreenshotNormalizedBox other)
    {
        double left = Math.Min(MinX, other.MinX);
        double top = Math.Min(MinY, other.MinY);
        double right = Math.Max(MaxX, other.MaxX);
        double bottom = Math.Max(MaxY, other.MaxY);
        return new ScreenshotNormalizedBox(left, top, right - left, bottom - top);
    }
}

/// <summary>
/// OCR text observation positioned in top-left normalized screenshot coordinates.
/// </summary>
public readonly record struct ChatOcrTextBox(string Text, ScreenshotNormalizedBox Box);

/// <summary>
/// Pure geometry and text heuristics for selecting privacy redaction regions
/// (avatars, sender nicknames, and top conversation headers) in chat screenshots.
/// Aligned with macOS ChatPrivacyRedactionPolicy.
/// </summary>
public static class ChatPrivacyRedactionPolicy
{
    private enum GutterSide
    {
        Left,
        Right,
    }

    private sealed record AvatarRegion(ScreenshotNormalizedBox Box, GutterSide Side);

    private const double SafetyPadding = 0.004;

    private static readonly HashSet<string> RelativeDateTokens = new(StringComparer.OrdinalIgnoreCase)
    {
        "yesterday", "today", "tomorrow", "just", "now", "am", "pm",
        "mon", "tue", "wed", "thu", "fri", "sat", "sun",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "昨天", "今天", "前天", "明天", "刚刚", "刚才",
        "上午", "下午", "凌晨", "中午", "晚上",
        "周一", "周二", "周三", "周四", "周五", "周六", "周日", "周天",
        "星期一", "星期二", "星期三", "星期四", "星期五", "星期六", "星期日", "星期天",
    };

    private static readonly HashSet<string> StatusBarTokens = new(StringComparer.OrdinalIgnoreCase)
    {
        "5g", "4g", "3g", "2g", "lte", "wi-fi", "wifi", "wlan",
        "vpn", "hd", "sos", "no service", "无服务",
        "中国移动", "中国联通", "中国电信",
    };

    private static readonly HashSet<string> GenericNavigationLabels = new(StringComparer.OrdinalIgnoreCase)
    {
        "back", "cancel", "search", "edit", "close", "done", "ok",
        "send", "more", "menu", "info", "details", "reply", "forward",
        "delete", "copy", "select", "settings", "chat", "chats", "messages",
        "返回", "取消", "搜索", "关闭", "编辑", "完成", "发送", "更多",
        "菜单", "详情", "回复", "转发", "删除", "复制", "选择", "设置",
        "聊天", "消息",
    };

    private static readonly char[] DateSeparators = ['-', '/', '.'];

    private static readonly char[] NavTrimChars =
    [
        '<', '>', '‹', '›', '«', '»', '×', '✕', '✓', '⋯', '…', '.', ' ', '\t', '\r', '\n',
        '-', '_', '(', ')', '[', ']', '【', '】', ':',
    ];

    private static readonly char[] TimestampTrimChars = ['[', ']', '(', ')', '（', '）', ' ', '\t', '\r', '\n'];

    private static readonly string[] KnownTimeAffixes =
    [
        "上午", "下午", "凌晨", "中午", "晚上", "昨天", "今天", "前天", "明天", "am", "pm",
    ];

    public static IReadOnlyList<ScreenshotNormalizedBox> PlanRedactions(
        IReadOnlyList<ScreenshotNormalizedBox> faces,
        IReadOnlyList<ScreenshotNormalizedBox> avatarCandidates,
        IReadOnlyList<ChatOcrTextBox> textBoxes)
    {
        var avatars = CollectValidAvatars(faces, avatarCandidates);
        var planned = new List<ScreenshotNormalizedBox>(avatars.Count);
        foreach (var avatar in avatars)
            planned.Add(avatar.Box);

        foreach (var item in textBoxes)
        {
            var trimmed = item.Text.Trim();
            if (trimmed.Length == 0
                || trimmed.Contains('\n')
                || trimmed.Contains('\r')
                || !ContainsLetterOrDigit(trimmed))
            {
                continue;
            }

            var box = item.Box.Clamped();
            if (box.Width <= 0 || box.Height <= 0)
                continue;

            if (IsNonSensitiveLabel(trimmed))
                continue;

            if (IsTopConversationHeader(box))
            {
                planned.Add(box);
                continue;
            }

            if (box.Width > 0.36 || box.Height > 0.07)
                continue;

            if (IsSenderNickname(box, avatars))
                planned.Add(box);
        }

        var padded = new List<ScreenshotNormalizedBox>(planned.Count);
        foreach (var box in planned)
        {
            var expanded = new ScreenshotNormalizedBox(
                box.X - SafetyPadding,
                box.Y - SafetyPadding,
                box.Width + SafetyPadding * 2,
                box.Height + SafetyPadding * 2).Clamped();
            if (expanded.Width > 0 && expanded.Height > 0)
                padded.Add(expanded);
        }

        var merged = MergeStronglyOverlapping(padded, minIoU: 0.30, minContainment: 0.55);
        merged.Sort(static (lhs, rhs) =>
            Math.Abs(lhs.MinY - rhs.MinY) > 0.002
                ? lhs.MinY.CompareTo(rhs.MinY)
                : lhs.MinX.CompareTo(rhs.MinX));
        return merged;
    }

    private static List<AvatarRegion> CollectValidAvatars(
        IReadOnlyList<ScreenshotNormalizedBox> faces,
        IReadOnlyList<ScreenshotNormalizedBox> candidates)
    {
        var raw = new List<AvatarRegion>(faces.Count + candidates.Count);
        foreach (var box in faces)
            TryAddAvatarCandidate(box, raw);
        foreach (var box in candidates)
            TryAddAvatarCandidate(box, raw);

        var merged = new List<AvatarRegion>();
        foreach (var candidate in raw)
        {
            bool didMerge = false;
            for (int i = 0; i < merged.Count; i++)
            {
                if (merged[i].Side != candidate.Side) continue;
                var existing = merged[i].Box;
                double minArea = Math.Min(existing.Area, candidate.Box.Area);
                double inter = existing.IntersectionArea(candidate.Box);
                double containment = minArea > 0 ? inter / minArea : 0;
                double iou = existing.IoU(candidate.Box);
                if (iou >= 0.20 || containment >= 0.40)
                {
                    var combined = existing.Union(candidate.Box).Clamped();
                    merged[i] = merged[i] with
                    {
                        Box = IsValidAvatarSize(combined)
                            ? combined
                            : (existing.Area <= candidate.Box.Area ? existing : candidate.Box),
                    };
                    didMerge = true;
                    break;
                }
            }
            if (!didMerge)
                merged.Add(candidate);
        }
        return merged;
    }

    private static void TryAddAvatarCandidate(ScreenshotNormalizedBox box, List<AvatarRegion> destination)
    {
        var clamped = box.Clamped();
        if (!IsValidAvatarSize(clamped)) return;
        if (TryGetGutterSide(clamped, out var side))
            destination.Add(new AvatarRegion(clamped, side));
    }

    private static bool IsValidAvatarSize(ScreenshotNormalizedBox box) =>
        box.Width >= 0.022 && box.Width <= 0.16 && box.Height >= 0.022 && box.Height <= 0.18;

    private static bool TryGetGutterSide(ScreenshotNormalizedBox box, out GutterSide side)
    {
        if (box.MinX < 0.16 && box.MaxX <= 0.22)
        {
            side = GutterSide.Left;
            return true;
        }
        if (box.MaxX > 0.84 && box.MinX >= 0.78)
        {
            side = GutterSide.Right;
            return true;
        }
        side = default;
        return false;
    }

    private static bool IsTopConversationHeader(ScreenshotNormalizedBox box) =>
        box.MidY < 0.095
        && box.Height < 0.065
        && box.MinX > 0.10
        && box.MaxX < 0.90
        && box.Width <= 0.50;

    private static bool IsSenderNickname(ScreenshotNormalizedBox box, List<AvatarRegion> avatars)
    {
        if (box.Width > 0.35 || box.Height > 0.065)
            return false;

        foreach (var avatar in avatars)
        {
            double verticalTolerance = Math.Max(0.04, avatar.Box.Height * 0.65);
            if (Math.Abs(box.MinY - avatar.Box.MinY) > verticalTolerance)
                continue;

            switch (avatar.Side)
            {
                case GutterSide.Left:
                    if (box.MinX >= avatar.Box.MaxX - 0.02
                        && box.MinX <= avatar.Box.MaxX + 0.12
                        && box.MidX > avatar.Box.MidX)
                        return true;
                    break;
                case GutterSide.Right:
                    if (box.MaxX <= avatar.Box.MinX + 0.02
                        && box.MaxX >= avatar.Box.MinX - 0.12
                        && box.MidX < avatar.Box.MidX)
                        return true;
                    break;
            }
        }
        return false;
    }

    private static bool IsNonSensitiveLabel(string text) =>
        IsTimestampOrStatusOrClock(text) || IsGenericUINavigationLabel(text);

    private static bool IsGenericUINavigationLabel(string text)
    {
        var normalized = text.Trim().Trim(NavTrimChars);
        return normalized.Length == 0 || GenericNavigationLabels.Contains(normalized);
    }

    private static bool IsTimestampOrStatusOrClock(string text)
    {
        var trimmed = text.Trim().Trim(TimestampTrimChars);
        if (trimmed.Length == 0) return true;
        var lowered = trimmed.ToLowerInvariant();
        if (StatusBarTokens.Contains(lowered) || RelativeDateTokens.Contains(lowered) || IsBatteryPercent(lowered))
            return true;

        var tokens = lowered.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        if (tokens.Length == 0) return true;

        bool matchedAny = false;
        foreach (var token in tokens)
        {
            if (IsTimeOrDateOrRelativeToken(token))
                matchedAny = true;
            else
                return false;
        }
        return matchedAny;
    }

    private static bool IsBatteryPercent(string text)
    {
        if (!text.EndsWith('%') || text.Length < 2 || text.Length > 4)
            return false;
        var digits = text.AsSpan(0, text.Length - 1);
        if (!IsAsciiDigits(digits))
            return false;
        return int.TryParse(digits, NumberStyles.None, CultureInfo.InvariantCulture, out int value) && value is >= 0 and <= 100;
    }

    private static bool IsTimeOrDateOrRelativeToken(string token)
    {
        if (RelativeDateTokens.Contains(token) || StatusBarTokens.Contains(token) || IsBatteryPercent(token))
            return true;

        var stripped = StripKnownTimeAffixes(token);
        return stripped.Length == 0 || IsClockPattern(stripped) || IsDatePattern(stripped);
    }

    private static string StripKnownTimeAffixes(string token)
    {
        var value = token;
        bool changed = true;
        while (changed)
        {
            changed = false;
            foreach (var affix in KnownTimeAffixes)
            {
                if (value.StartsWith(affix, StringComparison.Ordinal))
                {
                    value = value[affix.Length..];
                    changed = true;
                }
                if (value.EndsWith(affix, StringComparison.Ordinal))
                {
                    value = value[..^affix.Length];
                    changed = true;
                }
            }
        }
        return value;
    }

    private static bool IsClockPattern(string token)
    {
        var normalized = token.Replace('：', ':');
        var parts = normalized.Split(':');
        if (parts.Length is not (2 or 3)) return false;
        if (parts[0].Length is < 1 or > 2 || parts[1].Length != 2) return false;
        if (!IsAsciiDigits(parts[0]) || !IsAsciiDigits(parts[1])) return false;
        if (!int.TryParse(parts[0], NumberStyles.None, CultureInfo.InvariantCulture, out int hour)
            || !int.TryParse(parts[1], NumberStyles.None, CultureInfo.InvariantCulture, out int minute))
            return false;
        if (hour is < 0 or > 23 || minute is < 0 or > 59) return false;
        if (parts.Length == 3)
        {
            if (parts[2].Length != 2
                || !IsAsciiDigits(parts[2])
                || !int.TryParse(parts[2], NumberStyles.None, CultureInfo.InvariantCulture, out int second)
                || second is < 0 or > 59)
                return false;
        }
        return true;
    }

    private static bool IsDatePattern(string token)
    {
        foreach (var sep in DateSeparators)
        {
            var parts = token.Split(sep);
            if (parts.Length == 3
                && parts[0].Length == 4
                && parts[1].Length is >= 1 and <= 2
                && parts[2].Length is >= 1 and <= 2
                && IsAsciiDigits(parts[0]) && IsAsciiDigits(parts[1]) && IsAsciiDigits(parts[2])
                && int.TryParse(parts[1], NumberStyles.None, CultureInfo.InvariantCulture, out int m3)
                && int.TryParse(parts[2], NumberStyles.None, CultureInfo.InvariantCulture, out int d3)
                && m3 is >= 1 and <= 12 && d3 is >= 1 and <= 31)
                return true;

            if (parts.Length == 2
                && parts[0].Length is >= 1 and <= 2
                && parts[1].Length is >= 1 and <= 2
                && IsAsciiDigits(parts[0]) && IsAsciiDigits(parts[1])
                && int.TryParse(parts[0], NumberStyles.None, CultureInfo.InvariantCulture, out int m2)
                && int.TryParse(parts[1], NumberStyles.None, CultureInfo.InvariantCulture, out int d2)
                && m2 is >= 1 and <= 12 && d2 is >= 1 and <= 31)
                return true;
        }

        if (token.Contains('月') && (token.EndsWith('日') || token.EndsWith('号')))
        {
            int digits = 0;
            foreach (char ch in token)
            {
                if (char.IsAsciiDigit(ch)) digits++;
            }
            if (digits is >= 1 and <= 8)
                return true;
        }
        return false;
    }

    private static bool IsAsciiDigits(ReadOnlySpan<char> text)
    {
        if (text.Length == 0) return false;
        foreach (char ch in text)
        {
            if (!char.IsAsciiDigit(ch)) return false;
        }
        return true;
    }

    private static bool ContainsLetterOrDigit(string text)
    {
        foreach (var rune in text.EnumerateRunes())
        {
            if (System.Text.Rune.IsLetterOrDigit(rune))
                return true;
        }
        return false;
    }

    private static List<ScreenshotNormalizedBox> MergeStronglyOverlapping(
        List<ScreenshotNormalizedBox> boxes,
        double minIoU,
        double minContainment)
    {
        var current = boxes;
        bool mergedAny = true;
        while (mergedAny)
        {
            mergedAny = false;
            var next = new List<ScreenshotNormalizedBox>(current.Count);
            foreach (var box in current)
            {
                bool absorbed = false;
                for (int i = 0; i < next.Count; i++)
                {
                    var existing = next[i];
                    double minArea = Math.Min(existing.Area, box.Area);
                    double inter = existing.IntersectionArea(box);
                    double containment = minArea > 0 ? inter / minArea : 0;
                    double iou = existing.IoU(box);
                    if (iou >= minIoU || containment >= minContainment)
                    {
                        next[i] = existing.Union(box).Clamped();
                        absorbed = true;
                        mergedAny = true;
                        break;
                    }
                }
                if (!absorbed)
                    next.Add(box);
            }
            current = next;
        }
        return current;
    }
}
