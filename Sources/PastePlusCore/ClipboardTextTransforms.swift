import Foundation

public enum ClipboardTextTransformKind: String, CaseIterable, Identifiable, Sendable {
    case cleanTrackingURL
    case redactSecrets
    case convertTimestamp
    case formatJSON
    case minifyJSON
    case joinLines

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .cleanTrackingURL: L("移除追踪参数", "Strip Tracking Params")
        case .redactSecrets: L("脱敏密钥与令牌", "Redact Secrets")
        case .convertTimestamp: L("转换时间戳 / ISO 时间", "Convert Timestamp / ISO")
        case .formatJSON: L("格式化 JSON", "Format JSON")
        case .minifyJSON: L("压缩 JSON 为单行", "Minify JSON")
        case .joinLines: L("合并多余换行", "Join Wrapped Lines")
        }
    }

    public var symbolName: String {
        switch self {
        case .cleanTrackingURL: "link.badge.plus"
        case .redactSecrets: "eye.slash"
        case .convertTimestamp: "clock"
        case .formatJSON: "curlybraces"
        case .minifyJSON: "arrow.left.and.right"
        case .joinLines: "text.alignleft"
        }
    }
}

public struct ClipboardTextTransformResult: Equatable, Sendable {
    public let kind: ClipboardTextTransformKind
    public let output: String
    public let summary: String

    public init(kind: ClipboardTextTransformKind, output: String, summary: String) {
        self.kind = kind
        self.output = output
        self.summary = summary
    }
}

/// Deterministic, offline text cleanups for developer and productivity clipboard items.
public enum ClipboardTextTransforms {
    private static let trackingExactNames: Set<String> = [
        "fbclid", "gclid", "dclid", "gbraid", "wbraid", "msclkid", "twclid",
        "yclid", "mc_cid", "mc_eid", "igshid", "igsh", "spm", "spm_id_from",
        "vd_source", "from_spmid", "buvid", "is_story_h5", "share_source",
        "share_medium", "share_from", "share_token", "ttclid", "mkt_tok",
        "_hsenc", "_hsmi", "hsctatracking", "vero_id", "oly_anon_id",
        "oly_enc_id", "wickedid", "rb_clickid", "s_cid", "ref_src", "ref_url"
    ]

    /// 右键菜单要在主线程上逐项试跑全部处理（正则、JSON 解析）；超过这个大小就不提供，避免右键时卡顿。
    public static let maximumMenuSourceBytes = 64 * 1024

    public static func availableTransforms(for record: ClipboardRecord) -> [ClipboardTextTransformKind] {
        guard record.kind == .text || record.kind == .link else { return [] }
        guard let source = sourceText(for: record), source.utf8.count <= maximumMenuSourceBytes else { return [] }
        return ClipboardTextTransformKind.allCases.filter { canApply($0, to: source) }
    }

    public static func sourceText(for record: ClipboardRecord) -> String? {
        switch record.kind {
        case .text:
            return record.text ?? (record.preview.isEmpty ? nil : record.preview)
        case .link:
            return record.urlString ?? record.text ?? (record.preview.isEmpty ? nil : record.preview)
        case .image, .file:
            return nil
        }
    }

    public static func canApply(_ kind: ClipboardTextTransformKind, to text: String) -> Bool {
        apply(kind, to: text) != nil
    }

    public static func apply(_ kind: ClipboardTextTransformKind, to text: String) -> ClipboardTextTransformResult? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        switch kind {
        case .cleanTrackingURL:
            return stripTrackingParameters(from: trimmed)
        case .redactSecrets:
            return redactSensitiveTokens(in: text)
        case .convertTimestamp:
            return convertUnixOrISOTimestamp(from: trimmed)
        case .formatJSON:
            return transformJSON(trimmed, pretty: true)
        case .minifyJSON:
            return transformJSON(trimmed, pretty: false)
        case .joinLines:
            return collapseSoftLineWraps(in: text)
        }
    }

    // MARK: - URL Cleaning

    private static func stripTrackingParameters(from text: String) -> ClipboardTextTransformResult? {
        guard var components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let items = components.percentEncodedQueryItems,
              !items.isEmpty else {
            return nil
        }

        // 保留其余参数的原始编码：经 queryItems 解码再写回会把 %2B 变成 +，服务器会当成空格。
        let kept = items.filter { !isTrackingParameter($0.name.removingPercentEncoding ?? $0.name) }
        guard kept.count < items.count else { return nil }

        let removedCount = items.count - kept.count
        components.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        guard let cleaned = components.string, cleaned != text else { return nil }
        return ClipboardTextTransformResult(
            kind: .cleanTrackingURL,
            output: cleaned,
            summary: L("已移除 \(removedCount) 个追踪参数", "Removed \(removedCount) tracking parameter(s)")
        )
    }

    private static func isTrackingParameter(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasPrefix("utm_") || trackingExactNames.contains(lower)
    }

    // MARK: - Secret Redaction

    private static func redactSensitiveTokens(in text: String) -> ClipboardTextTransformResult? {
        var result = text
        var replacements = 0

        let patterns: [(pattern: String, template: String)] = [
            // Bearer / Authorization headers
            (#"(?i)(\bauthorization\s*:\s*bearer\s+)[^\s\"']+"#, "$1<REDACTED>"),
            (#"(?i)(\bbearer\s+)[A-Za-z0-9\-._~+/]+=*"#, "$1<REDACTED>"),
            // JWTs (header.payload.signature)
            (#"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b"#, "<REDACTED>"),
            // Common vendor API tokens
            (#"\b(?:sk-[A-Za-z0-9_-]{16,}|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z\-_]{30,}|xox[baprs]-[A-Za-z0-9-]{10,})\b"#, "<REDACTED>"),
            // Generic key/password assignments
            (#"(?i)(\b(?:api[_-]?key|access[_-]?token|refresh[_-]?token|secret[_-]?key|client[_-]?secret|password|passwd)\b\s*[:=]\s*[\"']?)([^\s\"',;\}]{6,})([\"']?)"#, "$1<REDACTED>$3")
        ]

        for entry in patterns {
            guard let regex = try? NSRegularExpression(pattern: entry.pattern) else { continue }
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            let matches = regex.numberOfMatches(in: result, range: range)
            if matches > 0 {
                result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: entry.template)
                replacements += matches
            }
        }

        guard replacements > 0, result != text else { return nil }
        return ClipboardTextTransformResult(
            kind: .redactSecrets,
            output: result,
            summary: L("已脱敏 \(replacements) 处敏感凭证", "Redacted \(replacements) secret(s)")
        )
    }

    // MARK: - Timestamp Conversion

    private static func convertUnixOrISOTimestamp(from text: String) -> ClipboardTextTransformResult? {
        // 10-digit (seconds) or 13-digit (milliseconds) integer epoch, optionally negative or fractional
        if text.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "-") }),
           let rawInt = Int64(text) {
            let absDigits = text.hasPrefix("-") ? text.count - 1 : text.count
            let seconds: TimeInterval
            if absDigits == 10 {
                seconds = TimeInterval(rawInt)
            } else if absDigits == 13 {
                seconds = TimeInterval(rawInt) / 1000.0
            } else {
                return nil
            }
            let date = Date(timeIntervalSince1970: seconds)
            let isoFormatter = ISO8601DateFormatter()
            isoFormatter.formatOptions = [.withInternetDateTime]
            isoFormatter.timeZone = TimeZone(secondsFromGMT: 0)
            let utc = isoFormatter.string(from: date)

            let localFormatter = DateFormatter()
            localFormatter.locale = Locale(identifier: "en_US_POSIX")
            localFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss zzz"
            let local = localFormatter.string(from: date)

            let output = "\(local)\nUTC: \(utc)"
            return ClipboardTextTransformResult(
                kind: .convertTimestamp,
                output: output,
                summary: L("已转换为可读时间", "Converted epoch to date/time")
            )
        }

        // ISO-8601 -> Unix seconds & milliseconds
        let isoWithFraction = ISO8601DateFormatter()
        isoWithFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoPlain = ISO8601DateFormatter()
        isoPlain.formatOptions = [.withInternetDateTime]

        if let date = isoWithFraction.date(from: text) ?? isoPlain.date(from: text) {
            let seconds = Int64(date.timeIntervalSince1970.rounded())
            return ClipboardTextTransformResult(
                kind: .convertTimestamp,
                output: String(seconds),
                summary: L("已转换为 Unix 时间戳（秒）", "Converted ISO-8601 to Unix seconds")
            )
        }

        return nil
    }

    // MARK: - JSON Formatting

    private static func transformJSON(_ text: String, pretty: Bool) -> ClipboardTextTransformResult? {
        guard text.hasPrefix("{") || text.hasPrefix("[") else { return nil }
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return nil
        }
        guard JSONSerialization.isValidJSONObject(object) else { return nil }
        // JSONSerialization 不保留原键顺序；按键排序至少让输出固定，不改任何值。
        let options: JSONSerialization.WritingOptions = pretty
            ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            : [.sortedKeys, .withoutEscapingSlashes]
        guard let formattedData = try? JSONSerialization.data(withJSONObject: object, options: options),
              let formatted = String(data: formattedData, encoding: .utf8),
              formatted != text else {
            return nil
        }
        return ClipboardTextTransformResult(
            kind: pretty ? .formatJSON : .minifyJSON,
            output: formatted,
            summary: pretty
                ? L("已格式化 JSON", "Formatted JSON")
                : L("已压缩 JSON", "Minified JSON")
        )
    }

    // MARK: - Soft Line Wrap Joining

    private static func collapseSoftLineWraps(in text: String) -> ClipboardTextTransformResult? {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        guard normalized.contains("\n") else { return nil }

        let paragraphs = normalized.components(separatedBy: "\n\n")
        var joinedParagraphs: [String] = []
        joinedParagraphs.reserveCapacity(paragraphs.count)

        for paragraph in paragraphs {
            let lines = paragraph
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard !lines.isEmpty else { continue }
            var combined = ""
            for line in lines {
                if combined.isEmpty {
                    combined = line
                    continue
                }
                if combined.hasSuffix("-"),
                   let prev = combined.dropLast().last, prev.isASCII && prev.isLetter,
                   let next = line.first, next.isASCII && next.isLetter {
                    combined.removeLast()
                    combined += line
                } else if shouldJoinWithoutSpace(previous: combined, next: line) {
                    combined += line
                } else {
                    combined += " " + line
                }
            }
            joinedParagraphs.append(combined)
        }

        let output = joinedParagraphs.joined(separator: "\n\n")
        guard !output.isEmpty, output != normalized else { return nil }
        return ClipboardTextTransformResult(
            kind: .joinLines,
            output: output,
            summary: L("已合并段内换行", "Joined wrapped lines")
        )
    }

    private static func shouldJoinWithoutSpace(previous: String, next: String) -> Bool {
        guard let lastScalar = previous.unicodeScalars.last,
              let firstScalar = next.unicodeScalars.first else {
            return false
        }
        return isCJK(lastScalar) && isCJK(firstScalar)
    }

    private static func isCJK(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x4E00...0x9FFF,
             0x3400...0x4DBF,
             0x3000...0x303F,
             0x3040...0x30FF,
             0xAC00...0xD7AF,
             0xFF00...0xFFEF:
            return true
        default:
            return false
        }
    }
}
