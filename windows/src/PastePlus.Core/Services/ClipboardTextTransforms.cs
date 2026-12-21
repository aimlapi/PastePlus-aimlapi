using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using PastePlus.Core.Models;
using PastePlus.Core.Presentation;

namespace PastePlus.Core.Services;

public enum ClipboardTextTransformKind
{
    StripFormatting,
    CleanTrackingUrl,
    RedactSecrets,
    ConvertTimestamp,
    FormatJson,
    MinifyJson,
    JoinLines,
}

public enum ClipboardTextFormattingKind
{
    None,
    Markup,
    RichSource,
}

public readonly record struct ClipboardTextFormattingInfo(
    ClipboardTextFormattingKind Kind,
    bool AlsoRichSource = false)
{
    public static readonly ClipboardTextFormattingInfo None = new(ClipboardTextFormattingKind.None);

    public string? BadgeTitle => Kind switch
    {
        ClipboardTextFormattingKind.Markup => L("含格式", "Markup"),
        ClipboardTextFormattingKind.RichSource => L("已去样式", "Cleaned"),
        _ => null,
    };

    public string Tooltip => Kind switch
    {
        ClipboardTextFormattingKind.Markup when AlsoRichSource => L(
            "复制时带有富文本样式，且正文包含 Markdown/HTML/不可见格式标记。按 Shift+Enter、Shift+双击或右键「去除格式并粘贴」可转为纯文本。",
            "Copied with rich styling and contains Markdown/HTML/invisible formatting markers. Press Shift+Enter, Shift+double-click, or right-click \"Strip Formatting & Paste\" to paste plain text."),
        ClipboardTextFormattingKind.Markup => L(
            "正文包含 Markdown/HTML/不可见格式标记。按 Shift+Enter、Shift+双击或右键「去除格式并粘贴」可转为纯文本。",
            "Contains Markdown/HTML/invisible formatting markers. Press Shift+Enter, Shift+double-click, or right-click \"Strip Formatting & Paste\" to paste plain text."),
        ClipboardTextFormattingKind.RichSource => L(
            "复制时带有富文本样式，已自动存为纯文本，直接粘贴即可。",
            "Copied with rich text styling and automatically saved as plain text. Paste directly."),
        _ => "",
    };

    public static ClipboardTextFormattingInfo For(ClipboardRecord record)
    {
        if (record.Kind is not (ClipboardKind.Text or ClipboardKind.Link)) return None;
        if (RecordLabels.ColorOf(record) is not null) return None;
        if (ClipboardTextTransforms.HasStrippableFormatting(record))
            return new(ClipboardTextFormattingKind.Markup, record.HasRichText);
        return record.HasRichText ? new(ClipboardTextFormattingKind.RichSource) : None;
    }
}

public sealed record ClipboardTextTransformResult(
    ClipboardTextTransformKind Kind,
    string Output,
    string Summary);

/// <summary>
/// 开发者与效率导向的纯离线文本清洗变换，行为与 macOS 版 ClipboardTextTransforms 对齐。
/// </summary>
public static partial class ClipboardTextTransforms
{
    private static readonly HashSet<string> TrackingExactNames = new(StringComparer.OrdinalIgnoreCase)
    {
        "fbclid", "gclid", "dclid", "gbraid", "wbraid", "msclkid", "twclid",
        "yclid", "mc_cid", "mc_eid", "igshid", "igsh", "spm", "spm_id_from",
        "vd_source", "from_spmid", "buvid", "is_story_h5", "share_source",
        "share_medium", "share_from", "share_token", "ttclid", "mkt_tok",
        "_hsenc", "_hsmi", "hsctatracking", "vero_id", "oly_anon_id",
        "oly_enc_id", "wickedid", "rb_clickid", "s_cid", "ref_src", "ref_url",
    };

    private static readonly JsonWriterOptions PrettyJsonWriterOptions = new() { Indented = true };
    private static readonly JsonWriterOptions MinifyJsonWriterOptions = new() { Indented = false };

    public static string Title(ClipboardTextTransformKind kind) => kind switch
    {
        ClipboardTextTransformKind.StripFormatting => L("去除格式标记（转纯文本）", "Strip Formatting (Plain Text)"),
        ClipboardTextTransformKind.CleanTrackingUrl => L("移除追踪参数", "Strip Tracking Params"),
        ClipboardTextTransformKind.RedactSecrets => L("脱敏密钥与令牌", "Redact Secrets"),
        ClipboardTextTransformKind.ConvertTimestamp => L("转换时间戳 / ISO 时间", "Convert Timestamp / ISO"),
        ClipboardTextTransformKind.FormatJson => L("格式化 JSON", "Format JSON"),
        ClipboardTextTransformKind.MinifyJson => L("压缩 JSON 为单行", "Minify JSON"),
        ClipboardTextTransformKind.JoinLines => L("合并多余换行", "Join Wrapped Lines"),
        _ => kind.ToString(),
    };

    public static string? SourceText(ClipboardRecord record) => record.Kind switch
    {
        ClipboardKind.Text => record.Text ?? (string.IsNullOrEmpty(record.Preview) ? null : record.Preview),
        ClipboardKind.Link => record.UrlString ?? record.Text ?? (string.IsNullOrEmpty(record.Preview) ? null : record.Preview),
        _ => null,
    };

    public const int MaximumMenuSourceBytes = 64 * 1024;

    public static IReadOnlyList<ClipboardTextTransformKind> AvailableTransforms(ClipboardRecord record)
    {
        var source = SourceText(record);
        if (string.IsNullOrWhiteSpace(source)) return [];
        // 菜单要逐项试跑全部处理；超过大小上限就不提供，避免右键时卡顿（与 mac 一致）。
        if (System.Text.Encoding.UTF8.GetByteCount(source) > MaximumMenuSourceBytes) return [];

        var list = new List<ClipboardTextTransformKind>();
        foreach (var kind in Enum.GetValues<ClipboardTextTransformKind>())
        {
            if (CanApply(kind, source))
                list.Add(kind);
        }
        return list;
    }

    public static bool HasStrippableFormatting(ClipboardRecord record)
    {
        if (record.Kind is not (ClipboardKind.Text or ClipboardKind.Link)) return false;
        var source = SourceText(record);
        if (string.IsNullOrWhiteSpace(source)) return false;
        if (Encoding.UTF8.GetByteCount(source) > MaximumMenuSourceBytes) return false;
        if (!MightContainFormattingMarkup(source)) return false;
        return StripFormatting(source) is not null;
    }

    internal static bool MightContainFormattingMarkup(string text)
    {
        foreach (var ch in text)
        {
            if (ch is '\u200B' or '\u200E' or '\u200F' or '\u2060' or '\uFEFF' or '\u00AD' or '\u00A0' or '\u202F'
                or '*' or '_' or '~' or '`' or '<' or '&' or '#' or '[' or '>' or '|' or '-' or '+')
            {
                return true;
            }
        }
        return false;
    }

    public static bool CanApply(ClipboardTextTransformKind kind, string text) => Apply(kind, text) is not null;

    public static ClipboardTextTransformResult? Apply(ClipboardTextTransformKind kind, string text)
    {
        var trimmed = text.Trim();
        if (trimmed.Length == 0) return null;

        return kind switch
        {
            ClipboardTextTransformKind.StripFormatting => StripFormatting(text),
            ClipboardTextTransformKind.CleanTrackingUrl => StripTrackingParameters(trimmed),
            ClipboardTextTransformKind.RedactSecrets => RedactSensitiveTokens(text),
            ClipboardTextTransformKind.ConvertTimestamp => ConvertUnixOrIsoTimestamp(trimmed),
            ClipboardTextTransformKind.FormatJson => TransformJson(trimmed, pretty: true),
            ClipboardTextTransformKind.MinifyJson => TransformJson(trimmed, pretty: false),
            ClipboardTextTransformKind.JoinLines => CollapseSoftLineWraps(text),
            _ => null,
        };
    }

    private static readonly HashSet<string> KnownHtmlTags = new(StringComparer.OrdinalIgnoreCase)
    {
        "a", "abbr", "article", "aside", "b", "blockquote", "body", "br", "caption", "cite",
        "code", "dd", "del", "details", "div", "dl", "dt", "em", "figcaption", "figure",
        "font", "footer", "h1", "h2", "h3", "h4", "h5", "h6", "head", "header", "hr", "html",
        "i", "img", "ins", "kbd", "li", "main", "mark", "nav", "ol", "p", "pre", "q", "s",
        "samp", "section", "small", "span", "strong", "sub", "summary", "sup", "table", "tbody",
        "td", "tfoot", "th", "thead", "tr", "u", "ul", "var",
    };

    private static readonly HashSet<string> BlockBreakHtmlTags = new(StringComparer.OrdinalIgnoreCase)
    {
        "p", "div", "li", "tr", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote", "br", "hr",
    };

    private static readonly HashSet<string> CommonPythonDunders = new(StringComparer.OrdinalIgnoreCase)
    {
        "init", "main", "name", "new", "del", "str", "repr", "len", "eq", "ne", "lt", "le",
        "gt", "ge", "hash", "dict", "slots", "all", "file", "doc", "class", "call", "iter",
        "next", "enter", "exit", "getattr", "setattr", "getitem", "setitem", "contains",
        "add", "sub", "mul", "bool", "bytes", "format", "copy", "deepcopy",
    };

    [GeneratedRegex(@"(?is)<(?:script|style)\b[^>]*>.*?</(?:script|style)>")]
    private static partial Regex HtmlBlockElementRegex();

    private static ClipboardTextTransformResult? StripFormatting(string text)
    {
        var normalizedInput = text.Replace("\r\n", "\n", StringComparison.Ordinal).Replace('\r', '\n');

        // 1. Strip invisible formatting controls (preserving U+200D ZWJ for compound emoji) and normalize NBSP.
        var sb = new StringBuilder(normalizedInput.Length);
        foreach (var ch in normalizedInput)
        {
            switch (ch)
            {
                case '\u200B' or '\u200E' or '\u200F' or '\u2060' or '\uFEFF' or '\u00AD':
                    continue;
                case '\u00A0' or '\u202F':
                    sb.Append(' ');
                    break;
                default:
                    sb.Append(ch);
                    break;
            }
        }
        var working = sb.ToString();

        // 2. Remove <script> / <style> blocks, whitelisted HTML tags, and decode common entities.
        if (working.Contains('<'))
        {
            working = HtmlBlockElementRegex().Replace(working, string.Empty);
            working = StripKnownHtmlTags(working);
        }
        if (working.Contains('&'))
        {
            working = DecodeCommonHtmlEntities(working);
        }

        // 3. Strip Markdown block and inline syntax line-by-line while preserving fenced code blocks verbatim.
        var rawLines = working.Split('\n');
        var outputLines = new List<string>(rawLines.Length);
        var inFence = false;
        var fenceChar = '`';
        var fenceLength = 0;

        foreach (var line in rawLines)
        {
            if (TryMatchCodeFence(line, out var matchedChar, out var matchedLength, out var isClosingOnly))
            {
                if (!inFence)
                {
                    inFence = true;
                    fenceChar = matchedChar;
                    fenceLength = matchedLength;
                    continue;
                }
                if (matchedChar == fenceChar && matchedLength >= fenceLength && isClosingOnly)
                {
                    inFence = false;
                    continue;
                }
            }
            if (inFence)
            {
                outputLines.Add(TrimTrailingHorizontalSpaces(line));
                continue;
            }

            var trimmed = line.Trim(' ', '\t');
            if (IsHorizontalRule(trimmed))
            {
                outputLines.Add("");
                continue;
            }
            if (IsMarkdownTableSeparator(trimmed))
            {
                continue;
            }
            if (TryParseMarkdownTableRow(trimmed, out var cells))
            {
                for (var c = 0; c < cells.Length; c++)
                    cells[c] = StripInlineMarkdown(cells[c]);
                outputLines.Add(TrimTrailingHorizontalSpaces(string.Join("  ", cells)));
                continue;
            }

            var processed = StripBlockMarkdownPrefix(line);
            processed = StripInlineMarkdown(processed);
            outputLines.Add(TrimTrailingHorizontalSpaces(processed));
        }

        // 4. Collapse 3+ consecutive newlines to \n\n and trim leading/trailing blank lines.
        var collapsed = new List<string>(outputLines.Count);
        var blankRun = 0;
        foreach (var line in outputLines)
        {
            if (line.Length == 0)
            {
                blankRun++;
                if (blankRun <= 1 && collapsed.Count > 0)
                    collapsed.Add("");
            }
            else
            {
                blankRun = 0;
                collapsed.Add(line);
            }
        }
        while (collapsed.Count > 0 && collapsed[^1].Length == 0)
            collapsed.RemoveAt(collapsed.Count - 1);

        var output = string.Join("\n", collapsed);
        if (output.Length == 0 || string.Equals(output, normalizedInput, StringComparison.Ordinal))
            return null;

        return new ClipboardTextTransformResult(
            ClipboardTextTransformKind.StripFormatting,
            output,
            L("已去除格式标记", "Stripped formatting"));
    }

    private static string StripKnownHtmlTags(string input)
    {
        var sb = new StringBuilder(input.Length);
        var i = 0;
        while (i < input.Length)
        {
            if (input[i] == '<' && TryFindHtmlTagEnd(input, i, out var tagEnd)
                && TryParseHtmlTag(input, i + 1, tagEnd, out var name, out var isClosing)
                && KnownHtmlTags.Contains(name))
            {
                var wantsNewline = string.Equals(name, "br", StringComparison.OrdinalIgnoreCase)
                    || string.Equals(name, "hr", StringComparison.OrdinalIgnoreCase)
                    || (isClosing && BlockBreakHtmlTags.Contains(name));
                if (wantsNewline)
                    sb.Append('\n');
                i = tagEnd + 1;
                continue;
            }
            sb.Append(input[i]);
            i++;
        }
        return sb.ToString();
    }

    private static bool TryFindHtmlTagEnd(string input, int start, out int tagEnd)
    {
        tagEnd = -1;
        var limit = Math.Min(input.Length, start + 1024);
        var inQuote = '\0';
        for (var i = start + 1; i < limit; i++)
        {
            var ch = input[i];
            if (inQuote != '\0')
            {
                if (ch == inQuote) inQuote = '\0';
            }
            else if (ch is '"' or '\'')
            {
                inQuote = ch;
            }
            else if (ch == '>')
            {
                tagEnd = i;
                return true;
            }
            else if (ch == '<')
            {
                return false;
            }
        }
        return false;
    }

    private static bool TryParseHtmlTag(string input, int start, int end, out string name, out bool isClosing)
    {
        name = "";
        isClosing = false;
        var i = start;
        if (i >= end) return false;
        if (input[i] == '/')
        {
            isClosing = true;
            i++;
        }
        if (i >= end || !char.IsAsciiLetter(input[i])) return false;
        var nameStart = i;
        while (i < end && char.IsAsciiLetterOrDigit(input[i])) i++;
        if (i < end && input[i] is not (' ' or '\t' or '\n' or '/')) return false;
        name = input[nameStart..i];
        return true;
    }

    private static string DecodeCommonHtmlEntities(string input) =>
        input
            .Replace("&nbsp;", " ", StringComparison.OrdinalIgnoreCase)
            .Replace("&lt;", "<", StringComparison.OrdinalIgnoreCase)
            .Replace("&gt;", ">", StringComparison.OrdinalIgnoreCase)
            .Replace("&quot;", "\"", StringComparison.OrdinalIgnoreCase)
            .Replace("&#39;", "'", StringComparison.Ordinal)
            .Replace("&apos;", "'", StringComparison.OrdinalIgnoreCase)
            .Replace("&amp;", "&", StringComparison.OrdinalIgnoreCase);

    private static bool TryMatchCodeFence(string line, out char fenceChar, out int length, out bool isClosingOnly)
    {
        fenceChar = '\0';
        length = 0;
        isClosingOnly = false;
        var i = 0;
        while (i < line.Length && line[i] == ' ' && i < 3) i++;
        if (i >= line.Length || line[i] is not ('`' or '~')) return false;
        var candidate = line[i];
        var len = 0;
        while (i < line.Length && line[i] == candidate)
        {
            len++;
            i++;
        }
        if (len < 3) return false;
        var rest = line.AsSpan(i);
        if (candidate == '`' && rest.Contains('`')) return false;
        var closingOnly = true;
        foreach (var ch in rest)
        {
            if (ch is not (' ' or '\t'))
            {
                closingOnly = false;
                break;
            }
        }
        fenceChar = candidate;
        length = len;
        isClosingOnly = closingOnly;
        return true;
    }

    private static bool IsHorizontalRule(string trimmed)
    {
        if (trimmed.Length < 3) return false;
        var marker = '\0';
        var count = 0;
        foreach (var ch in trimmed)
        {
            if (ch is ' ' or '\t') continue;
            if (ch is '-' or '*' or '_')
            {
                if (marker != '\0' && marker != ch) return false;
                marker = ch;
                count++;
            }
            else
            {
                return false;
            }
        }
        return count >= 3;
    }

    private static bool IsMarkdownTableSeparator(string trimmed)
    {
        if (!trimmed.Contains('|') || !trimmed.Contains('-')) return false;
        var inner = trimmed.AsSpan();
        if (inner.StartsWith("|")) inner = inner[1..];
        if (inner.EndsWith("|")) inner = inner[..^1];
        if (inner.IsEmpty) return false;
        var segments = inner.ToString().Split('|');
        foreach (var seg in segments)
        {
            var s = seg.Trim(' ', '\t');
            if (s.Length == 0) return false;
            var body = s.AsSpan();
            if (body.StartsWith(":")) body = body[1..];
            if (body.EndsWith(":")) body = body[..^1];
            if (body.Length < 2) return false;
            foreach (var ch in body)
            {
                if (ch != '-') return false;
            }
        }
        return true;
    }

    private static bool TryParseMarkdownTableRow(string trimmed, out string[] cells)
    {
        cells = [];
        if (trimmed.Length < 3 || trimmed[0] != '|' || trimmed[^1] != '|') return false;
        var parts = trimmed[1..^1].Split('|');
        if (parts.Length == 0) return false;
        for (var i = 0; i < parts.Length; i++)
            parts[i] = parts[i].Trim(' ', '\t');
        cells = parts;
        return true;
    }

    private static string StripBlockMarkdownPrefix(string line)
    {
        var idx = 0;
        var strippedQuote = false;
        while (true)
        {
            var probe = idx;
            var spaces = 0;
            while (probe < line.Length && line[probe] is ' ' or '\t' && spaces < 3)
            {
                probe++;
                spaces++;
            }
            if (probe < line.Length && line[probe] == '>')
            {
                strippedQuote = true;
                idx = probe + 1;
                if (idx < line.Length && line[idx] == ' ') idx++;
            }
            else
            {
                break;
            }
        }
        var afterQuote = strippedQuote ? line[idx..] : line;

        // ATX heading: ^#{1,6}[ \t]+(.+?)(?:[ \t]+#+[ \t]*)?$
        {
            var i = 0;
            while (i < afterQuote.Length && afterQuote[i] == ' ' && i < 3) i++;
            var hashStart = i;
            while (i < afterQuote.Length && afterQuote[i] == '#') i++;
            var hashCount = i - hashStart;
            if (hashCount is >= 1 and <= 6 && i < afterQuote.Length && afterQuote[i] is ' ' or '\t')
            {
                while (i < afterQuote.Length && afterQuote[i] is ' ' or '\t') i++;
                var end = afterQuote.Length;
                while (end > i && afterQuote[end - 1] is ' ' or '\t') end--;
                var closingEnd = end;
                while (closingEnd > i && afterQuote[closingEnd - 1] == '#') closingEnd--;
                if (closingEnd < end && closingEnd > i && afterQuote[closingEnd - 1] is ' ' or '\t')
                {
                    end = closingEnd;
                    while (end > i && afterQuote[end - 1] is ' ' or '\t') end--;
                }
                if (i < end) return afterQuote[i..end];
            }
        }

        // Task list or unordered bullet marker: preserve leading indentation.
        {
            var i = 0;
            while (i < afterQuote.Length && afterQuote[i] is ' ' or '\t') i++;
            if (i + 1 < afterQuote.Length && afterQuote[i] is '-' or '*' or '+' && afterQuote[i + 1] is ' ' or '\t')
            {
                var indent = afterQuote[..i];
                var rest = i + 2;
                while (rest < afterQuote.Length && afterQuote[rest] is ' ' or '\t') rest++;
                if (rest + 3 < afterQuote.Length
                    && afterQuote[rest] == '['
                    && afterQuote[rest + 1] is ' ' or 'x' or 'X'
                    && afterQuote[rest + 2] == ']'
                    && afterQuote[rest + 3] is ' ' or '\t')
                {
                    rest += 4;
                    while (rest < afterQuote.Length && afterQuote[rest] is ' ' or '\t') rest++;
                }
                return indent + afterQuote[rest..];
            }
        }

        return afterQuote;
    }

    private static string StripInlineMarkdown(string line)
    {
        var sb = new StringBuilder(line.Length);
        var i = 0;
        var length = line.Length;

        while (i < length)
        {
            var ch = line[i];

            // Inline code: `code` (keep inner verbatim)
            if (ch == '`')
            {
                var end = line.IndexOf('`', i + 1);
                if (end > i + 1)
                {
                    sb.Append(line, i + 1, end - i - 1);
                    i = end + 1;
                    continue;
                }
            }

            // Markdown image: ![alt](url) -> alt
            if (ch == '!' && i + 1 < length && line[i + 1] == '[')
            {
                var closeBracket = line.IndexOf(']', i + 2);
                if (closeBracket >= i + 2 && closeBracket + 1 < length && line[closeBracket + 1] == '(')
                {
                    var closeParen = line.IndexOf(')', closeBracket + 2);
                    if (closeParen > closeBracket + 2)
                    {
                        sb.Append(line, i + 2, closeBracket - (i + 2));
                        i = closeParen + 1;
                        continue;
                    }
                }
            }

            // Markdown link: [text](url) -> text (only http://, https://, mailto:, /, #)
            if (ch == '[')
            {
                var closeBracket = line.IndexOf(']', i + 1);
                if (closeBracket > i + 1 && closeBracket + 1 < length && line[closeBracket + 1] == '(')
                {
                    var closeParen = line.IndexOf(')', closeBracket + 2);
                    if (closeParen > closeBracket + 2)
                    {
                        var target = line.AsSpan(closeBracket + 2, closeParen - (closeBracket + 2));
                        if (IsMarkdownLinkTarget(target))
                        {
                            sb.Append(line, i + 1, closeBracket - (i + 1));
                            i = closeParen + 1;
                            continue;
                        }
                    }
                }
            }

            // Strikethrough: ~~text~~
            if (ch == '~' && i + 1 < length && line[i + 1] == '~'
                && TryFindDelimitedSpan(line, i, '~', 2, requireNonSpaceEdges: true, requireWordBoundary: false, out var sStart, out var sEnd, out var sAfter))
            {
                sb.Append(line, sStart, sEnd - sStart);
                i = sAfter;
                continue;
            }

            // Bold+italic ***text***, bold **text**, italic *text*
            if (ch == '*')
            {
                if (i + 2 < length && line[i + 1] == '*' && line[i + 2] == '*'
                    && TryFindDelimitedSpan(line, i, '*', 3, requireNonSpaceEdges: true, requireWordBoundary: false, out var biStart, out var biEnd, out var biAfter))
                {
                    sb.Append(line, biStart, biEnd - biStart);
                    i = biAfter;
                    continue;
                }
                if (i + 1 < length && line[i + 1] == '*'
                    && TryFindDelimitedSpan(line, i, '*', 2, requireNonSpaceEdges: true, requireWordBoundary: false, out var bStart, out var bEnd, out var bAfter))
                {
                    sb.Append(line, bStart, bEnd - bStart);
                    i = bAfter;
                    continue;
                }
                var prevIsAlnum = i > 0 && char.IsAsciiLetterOrDigit(line[i - 1]);
                if (!prevIsAlnum
                    && TryFindDelimitedSpan(line, i, '*', 1, requireNonSpaceEdges: true, requireWordBoundary: false, out var iStart, out var iEnd, out var iAfter))
                {
                    sb.Append(line, iStart, iEnd - iStart);
                    i = iAfter;
                    continue;
                }
            }

            // Bold __text__ and italic _text_ with word-boundary & Python dunder protection
            if (ch == '_')
            {
                if (i + 1 < length && line[i + 1] == '_'
                    && TryFindDelimitedSpan(line, i, '_', 2, requireNonSpaceEdges: true, requireWordBoundary: true, out var ubStart, out var ubEnd, out var ubAfter))
                {
                    var inner = line[ubStart..ubEnd];
                    var followedByParen = ubAfter < length && line[ubAfter] == '(';
                    var isDunder = (followedByParen || CommonPythonDunders.Contains(inner)) && IsAsciiIdentifier(inner);
                    if (!isDunder)
                    {
                        sb.Append(inner);
                        i = ubAfter;
                        continue;
                    }
                }
                if (TryFindDelimitedSpan(line, i, '_', 1, requireNonSpaceEdges: true, requireWordBoundary: true, out var uiStart, out var uiEnd, out var uiAfter))
                {
                    sb.Append(line, uiStart, uiEnd - uiStart);
                    i = uiAfter;
                    continue;
                }
            }

            sb.Append(ch);
            i++;
        }

        return sb.ToString();
    }

    private static bool TryFindDelimitedSpan(
        string line,
        int start,
        char delimiter,
        int width,
        bool requireNonSpaceEdges,
        bool requireWordBoundary,
        out int innerStart,
        out int innerEnd,
        out int endAfterDelimiter)
    {
        innerStart = 0;
        innerEnd = 0;
        endAfterDelimiter = 0;
        var length = line.Length;
        if (requireWordBoundary && start > 0 && IsIdentifierChar(line[start - 1]))
            return false;
        innerStart = start + width;
        if (innerStart >= length) return false;
        if (requireNonSpaceEdges && line[innerStart] is ' ' or '\t') return false;
        if (line[innerStart] == delimiter) return false;

        for (var j = innerStart; j + width <= length; j++)
        {
            var matched = true;
            for (var k = 0; k < width; k++)
            {
                if (line[j + k] != delimiter)
                {
                    matched = false;
                    break;
                }
            }
            if (!matched || j <= innerStart) continue;
            var candidateAfter = j + width;
            if (requireNonSpaceEdges && line[j - 1] is ' ' or '\t') continue;
            if (requireWordBoundary && candidateAfter < length && IsIdentifierChar(line[candidateAfter])) continue;
            if (width == 1 && candidateAfter < length && line[candidateAfter] == delimiter)
            {
                j += width - 1;
                continue;
            }
            innerEnd = j;
            endAfterDelimiter = candidateAfter;
            return true;
        }
        return false;
    }

    private static bool IsMarkdownLinkTarget(ReadOnlySpan<char> target) =>
        target.StartsWith("http://", StringComparison.OrdinalIgnoreCase)
        || target.StartsWith("https://", StringComparison.OrdinalIgnoreCase)
        || target.StartsWith("mailto:", StringComparison.OrdinalIgnoreCase)
        || target.StartsWith("/")
        || target.StartsWith("#");

    private static bool IsIdentifierChar(char ch) => char.IsAsciiLetterOrDigit(ch) || ch == '_';

    private static bool IsAsciiIdentifier(string value)
    {
        foreach (var ch in value)
        {
            if (!IsIdentifierChar(ch)) return false;
        }
        return value.Length > 0;
    }

    private static string TrimTrailingHorizontalSpaces(string line)
    {
        var end = line.Length;
        while (end > 0 && line[end - 1] is ' ' or '\t') end--;
        return end == line.Length ? line : line[..end];
    }

    private static ClipboardTextTransformResult? StripTrackingParameters(string text)
    {
        if (!Uri.TryCreate(text, UriKind.Absolute, out var uri)) return null;
        if (!string.Equals(uri.Scheme, Uri.UriSchemeHttp, StringComparison.OrdinalIgnoreCase) &&
            !string.Equals(uri.Scheme, Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase))
            return null;

        var rawQuery = uri.Query;
        if (string.IsNullOrEmpty(rawQuery) || rawQuery.Length <= 1) return null;

        var segments = rawQuery[1..].Split('&', StringSplitOptions.RemoveEmptyEntries);
        var kept = new List<string>(segments.Length);
        var removedCount = 0;

        foreach (var segment in segments)
        {
            var eq = segment.IndexOf('=');
            var rawName = eq >= 0 ? segment[..eq] : segment;
            var name = Uri.UnescapeDataString(rawName.Replace('+', ' '));
            if (IsTrackingParameter(name))
            {
                removedCount++;
            }
            else
            {
                kept.Add(segment);
            }
        }

        if (removedCount == 0) return null;

        var builder = new UriBuilder(uri)
        {
            Query = kept.Count > 0 ? string.Join("&", kept) : string.Empty,
        };
        var cleaned = builder.Uri.AbsoluteUri;
        if (string.Equals(cleaned, text, StringComparison.Ordinal)) return null;

        return new ClipboardTextTransformResult(
            ClipboardTextTransformKind.CleanTrackingUrl,
            cleaned,
            L($"已移除 {removedCount} 个追踪参数", $"Removed {removedCount} tracking parameter(s)"));
    }

    private static bool IsTrackingParameter(string name) =>
        name.StartsWith("utm_", StringComparison.OrdinalIgnoreCase) || TrackingExactNames.Contains(name);

    [GeneratedRegex(@"(?i)(\bauthorization\s*:\s*bearer\s+)[^\s""']+")]
    private static partial Regex AuthBearerRegex();

    [GeneratedRegex(@"(?i)(\bbearer\s+)[A-Za-z0-9\-._~+/]+=*")]
    private static partial Regex BearerTokenRegex();

    [GeneratedRegex(@"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b")]
    private static partial Regex JwtRegex();

    [GeneratedRegex(@"\b(?:sk-[A-Za-z0-9_-]{16,}|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z\-_]{30,}|xox[baprs]-[A-Za-z0-9-]{10,})\b")]
    private static partial Regex VendorTokenRegex();

    [GeneratedRegex(@"(?i)(\b(?:api[_-]?key|access[_-]?token|refresh[_-]?token|secret[_-]?key|client[_-]?secret|password|passwd)\b\s*[:=]\s*[""']?)([^\s""',;\}]{6,})([""']?)")]
    private static partial Regex KeyAssignmentRegex();

    private static ClipboardTextTransformResult? RedactSensitiveTokens(string text)
    {
        var result = text;
        var replacements = 0;

        (Regex Regex, string Replacement)[] rules =
        [
            (AuthBearerRegex(), "$1<REDACTED>"),
            (BearerTokenRegex(), "$1<REDACTED>"),
            (JwtRegex(), "<REDACTED>"),
            (VendorTokenRegex(), "<REDACTED>"),
            (KeyAssignmentRegex(), "$1<REDACTED>$3"),
        ];

        foreach (var (regex, replacement) in rules)
        {
            var count = regex.Count(result);
            if (count > 0)
            {
                result = regex.Replace(result, replacement);
                replacements += count;
            }
        }

        if (replacements == 0 || string.Equals(result, text, StringComparison.Ordinal)) return null;
        return new ClipboardTextTransformResult(
            ClipboardTextTransformKind.RedactSecrets,
            result,
            L($"已脱敏 {replacements} 处敏感凭证", $"Redacted {replacements} secret(s)"));
    }

    private static ClipboardTextTransformResult? ConvertUnixOrIsoTimestamp(string text)
    {
        if (IsSignedAsciiDigits(text) && long.TryParse(text, NumberStyles.Integer, CultureInfo.InvariantCulture, out var raw))
        {
            var digitCount = text.StartsWith('-') ? text.Length - 1 : text.Length;
            DateTimeOffset dto;
            if (digitCount == 10)
                dto = DateTimeOffset.FromUnixTimeSeconds(raw);
            else if (digitCount == 13)
                dto = DateTimeOffset.FromUnixTimeMilliseconds(raw);
            else
                return null;

            var local = dto.ToLocalTime().ToString("yyyy-MM-dd HH:mm:ss zzz", CultureInfo.InvariantCulture);
            var utc = dto.ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ", CultureInfo.InvariantCulture);
            return new ClipboardTextTransformResult(
                ClipboardTextTransformKind.ConvertTimestamp,
                $"{local}\nUTC: {utc}",
                L("已转换为可读时间", "Converted epoch to date/time"));
        }

        if ((text.Contains('T') || text.Contains('-')) &&
            DateTimeOffset.TryParse(text, CultureInfo.InvariantCulture, DateTimeStyles.RoundtripKind, out var parsed))
        {
            var seconds = parsed.ToUnixTimeSeconds();
            return new ClipboardTextTransformResult(
                ClipboardTextTransformKind.ConvertTimestamp,
                seconds.ToString(CultureInfo.InvariantCulture),
                L("已转换为 Unix 时间戳（秒）", "Converted ISO-8601 to Unix seconds"));
        }

        return null;
    }

    private static bool IsSignedAsciiDigits(string text)
    {
        if (text.Length == 0) return false;
        var start = text[0] == '-' ? 1 : 0;
        if (start >= text.Length) return false;
        for (var i = start; i < text.Length; i++)
        {
            if (text[i] is < '0' or > '9') return false;
        }
        return true;
    }

    private static ClipboardTextTransformResult? TransformJson(string text, bool pretty)
    {
        if (!text.StartsWith('{') && !text.StartsWith('[')) return null;
        try
        {
            var node = JsonNode.Parse(text);
            if (node is null) return null;

            using var stream = new MemoryStream();
            using (var writer = new Utf8JsonWriter(stream, pretty ? PrettyJsonWriterOptions : MinifyJsonWriterOptions))
            {
                WriteSortedNode(writer, node);
            }
            var formatted = Encoding.UTF8.GetString(stream.ToArray());
            if (string.Equals(formatted, text, StringComparison.Ordinal)) return null;

            return new ClipboardTextTransformResult(
                pretty ? ClipboardTextTransformKind.FormatJson : ClipboardTextTransformKind.MinifyJson,
                formatted,
                pretty ? L("已格式化 JSON", "Formatted JSON") : L("已压缩 JSON", "Minified JSON"));
        }
        catch (JsonException)
        {
            return null;
        }
    }

    private static void WriteSortedNode(Utf8JsonWriter writer, JsonNode? node)
    {
        switch (node)
        {
            case null:
                writer.WriteNullValue();
                break;
            case JsonObject obj:
                writer.WriteStartObject();
                foreach (var kv in obj.OrderBy(pair => pair.Key, StringComparer.Ordinal))
                {
                    writer.WritePropertyName(kv.Key);
                    WriteSortedNode(writer, kv.Value);
                }
                writer.WriteEndObject();
                break;
            case JsonArray arr:
                writer.WriteStartArray();
                foreach (var item in arr)
                {
                    WriteSortedNode(writer, item);
                }
                writer.WriteEndArray();
                break;
            default:
                node.WriteTo(writer);
                break;
        }
    }

    private static ClipboardTextTransformResult? CollapseSoftLineWraps(string text)
    {
        var normalized = text.Replace("\r\n", "\n", StringComparison.Ordinal).Replace('\r', '\n');
        if (!normalized.Contains('\n')) return null;

        var paragraphs = normalized.Split("\n\n", StringSplitOptions.None);
        var joined = new List<string>(paragraphs.Length);

        foreach (var paragraph in paragraphs)
        {
            var lines = paragraph
                .Split('\n')
                .Select(l => l.Trim(' ', '\t'))
                .Where(l => l.Length > 0)
                .ToArray();
            if (lines.Length == 0) continue;

            var sb = new StringBuilder();
            foreach (var line in lines)
            {
                if (sb.Length == 0)
                {
                    sb.Append(line);
                    continue;
                }
                var prevChar = sb[^1];
                var nextChar = line[0];
                if (prevChar == '-' && sb.Length >= 2 && char.IsAsciiLetter(sb[^2]) && char.IsAsciiLetter(nextChar))
                {
                    sb.Length -= 1;
                    sb.Append(line);
                }
                else if (IsCjk(prevChar) && IsCjk(nextChar))
                {
                    sb.Append(line);
                }
                else
                {
                    sb.Append(' ').Append(line);
                }
            }
            joined.Add(sb.ToString());
        }

        var output = string.Join("\n\n", joined);
        if (output.Length == 0 || string.Equals(output, normalized, StringComparison.Ordinal)) return null;

        return new ClipboardTextTransformResult(
            ClipboardTextTransformKind.JoinLines,
            output,
            L("已合并段内换行", "Joined wrapped lines"));
    }

    private static bool IsCjk(char ch) =>
        ch is (>= '\u4E00' and <= '\u9FFF')
            or (>= '\u3400' and <= '\u4DBF')
            or (>= '\u3000' and <= '\u30FF')
            or (>= '\uAC00' and <= '\uD7AF')
            or (>= '\uFF00' and <= '\uFFEF');
}
