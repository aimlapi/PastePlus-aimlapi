using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using PastePlus.Core.Models;

namespace PastePlus.Core.Services;

public enum ClipboardTextTransformKind
{
    CleanTrackingUrl,
    RedactSecrets,
    ConvertTimestamp,
    FormatJson,
    MinifyJson,
    JoinLines,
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

    public static bool CanApply(ClipboardTextTransformKind kind, string text) => Apply(kind, text) is not null;

    public static ClipboardTextTransformResult? Apply(ClipboardTextTransformKind kind, string text)
    {
        var trimmed = text.Trim();
        if (trimmed.Length == 0) return null;

        return kind switch
        {
            ClipboardTextTransformKind.CleanTrackingUrl => StripTrackingParameters(trimmed),
            ClipboardTextTransformKind.RedactSecrets => RedactSensitiveTokens(text),
            ClipboardTextTransformKind.ConvertTimestamp => ConvertUnixOrIsoTimestamp(trimmed),
            ClipboardTextTransformKind.FormatJson => TransformJson(trimmed, pretty: true),
            ClipboardTextTransformKind.MinifyJson => TransformJson(trimmed, pretty: false),
            ClipboardTextTransformKind.JoinLines => CollapseSoftLineWraps(text),
            _ => null,
        };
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
