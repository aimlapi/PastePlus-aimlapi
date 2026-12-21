import Foundation

public enum ClipboardTextTransformKind: String, CaseIterable, Identifiable, Sendable {
    case stripFormatting
    case cleanTrackingURL
    case redactSecrets
    case convertTimestamp
    case formatJSON
    case minifyJSON
    case joinLines

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .stripFormatting: L("去除格式标记（转纯文本）", "Strip Formatting (Plain Text)")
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
        case .stripFormatting: "doc.plaintext"
        case .cleanTrackingURL: "link.badge.plus"
        case .redactSecrets: "eye.slash"
        case .convertTimestamp: "clock"
        case .formatJSON: "curlybraces"
        case .minifyJSON: "arrow.left.and.right"
        case .joinLines: "text.alignleft"
        }
    }
}

public enum ClipboardTextFormattingState: Equatable, Sendable {
    case none
    case markup(alsoRichSource: Bool)
    case richSource

    public var badgeTitle: String? {
        switch self {
        case .none: nil
        case .markup: L("含格式", "Markup")
        case .richSource: L("已去样式", "Cleaned")
        }
    }

    public var tooltip: String {
        switch self {
        case .none:
            return ""
        case .markup(let alsoRichSource):
            if alsoRichSource {
                return L(
                    "复制时带有富文本样式，且正文包含 Markdown/HTML/不可见格式标记。按 ⇧↩、Shift+双击或右键「去除格式并粘贴」可转为纯文本。",
                    "Copied with rich styling and contains Markdown/HTML/invisible formatting markers. Press ⇧↩, Shift+double-click, or right-click \"Strip Formatting & Paste\" to paste plain text."
                )
            }
            return L(
                "正文包含 Markdown/HTML/不可见格式标记。按 ⇧↩、Shift+双击或右键「去除格式并粘贴」可转为纯文本。",
                "Contains Markdown/HTML/invisible formatting markers. Press ⇧↩, Shift+double-click, or right-click \"Strip Formatting & Paste\" to paste plain text."
            )
        case .richSource:
            return L(
                "复制时带有富文本样式，已自动存为纯文本，直接粘贴即可。",
                "Copied with rich text styling and automatically saved as plain text. Paste directly."
            )
        }
    }

    public var isMarkup: Bool {
        if case .markup = self { return true }
        return false
    }

    public static func state(for record: ClipboardRecord) -> ClipboardTextFormattingState {
        guard record.kind == .text || record.kind == .link else { return .none }
        if record.kind == .text {
            let candidate = record.text ?? record.preview
            if candidate.utf8.count <= 80, PickedColorParsing.parse(candidate) != nil {
                return .none
            }
        }
        if ClipboardTextTransforms.hasStrippableFormatting(in: record) {
            return .markup(alsoRichSource: record.hasRichText)
        }
        return record.hasRichText ? .richSource : .none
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

    public static func hasStrippableFormatting(in record: ClipboardRecord) -> Bool {
        guard record.kind == .text || record.kind == .link else { return false }
        guard let source = sourceText(for: record), source.utf8.count <= maximumMenuSourceBytes else {
            return false
        }
        guard mightContainFormattingMarkup(source) else { return false }
        return stripFormatting(from: source) != nil
    }

    /// O(n) pre-filter to skip full stripping on ordinary clean text while rendering cards.
    static func mightContainFormattingMarkup(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x200B, 0x200E, 0x200F, 0x2060, 0xFEFF, 0x00AD, 0x00A0, 0x202F:
                return true
            case 0x2A /* * */, 0x5F /* _ */, 0x7E /* ~ */, 0x60 /* ` */,
                 0x3C /* < */, 0x26 /* & */, 0x23 /* # */, 0x5B /* [ */,
                 0x3E /* > */, 0x7C /* | */, 0x2D /* - */, 0x2B /* + */:
                return true
            default:
                continue
            }
        }
        return false
    }

    public static func apply(_ kind: ClipboardTextTransformKind, to text: String) -> ClipboardTextTransformResult? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        switch kind {
        case .stripFormatting:
            return stripFormatting(from: text)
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

    // MARK: - Strip Formatting (Plain Text)

    private static let knownHTMLTags: Set<String> = [
        "a", "abbr", "article", "aside", "b", "blockquote", "body", "br", "caption", "cite",
        "code", "dd", "del", "details", "div", "dl", "dt", "em", "figcaption", "figure",
        "font", "footer", "h1", "h2", "h3", "h4", "h5", "h6", "head", "header", "hr", "html",
        "i", "img", "ins", "kbd", "li", "main", "mark", "nav", "ol", "p", "pre", "q", "s",
        "samp", "section", "small", "span", "strong", "sub", "summary", "sup", "table", "tbody",
        "td", "tfoot", "th", "thead", "tr", "u", "ul", "var"
    ]

    private static let blockBreakHTMLTags: Set<String> = [
        "p", "div", "li", "tr", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote", "br", "hr"
    ]

    private static let commonPythonDunders: Set<String> = [
        "init", "main", "name", "new", "del", "str", "repr", "len", "eq", "ne", "lt", "le",
        "gt", "ge", "hash", "dict", "slots", "all", "file", "doc", "class", "call", "iter",
        "next", "enter", "exit", "getattr", "setattr", "getitem", "setitem", "contains",
        "add", "sub", "mul", "bool", "bytes", "format", "copy", "deepcopy"
    ]

    private static let htmlBlockElementRegex = try? NSRegularExpression(
        pattern: #"(?is)<(?:script|style)\b[^>]*>.*?</(?:script|style)>"#
    )

    private static func stripFormatting(from text: String) -> ClipboardTextTransformResult? {
        let normalizedInput = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        // 1. Strip invisible formatting controls (preserving U+200D ZWJ for compound emoji) and normalize NBSP.
        var working = String()
        working.unicodeScalars.reserveCapacity(normalizedInput.unicodeScalars.count)
        for scalar in normalizedInput.unicodeScalars {
            switch scalar.value {
            case 0x200B, 0x200E, 0x200F, 0x2060, 0xFEFF, 0x00AD:
                continue
            case 0x00A0, 0x202F:
                working.unicodeScalars.append(" ")
            default:
                working.unicodeScalars.append(scalar)
            }
        }

        // 2. Remove <script> / <style> blocks and whitelisted HTML tags + common entities.
        if working.contains("<"), let regex = htmlBlockElementRegex {
            let range = NSRange(working.startIndex..<working.endIndex, in: working)
            working = regex.stringByReplacingMatches(in: working, range: range, withTemplate: "")
        }
        if working.contains("<") {
            working = stripKnownHTMLTags(in: working)
        }
        if working.contains("&") {
            working = decodeCommonHTMLEntities(in: working)
        }

        // 3. Strip Markdown block and inline syntax line-by-line while preserving fenced code blocks verbatim.
        let rawLines = working.components(separatedBy: "\n")
        var outputLines: [String] = []
        outputLines.reserveCapacity(rawLines.count)

        var inFence = false
        var fenceChar: Character = "`"
        var fenceLength = 0

        for line in rawLines {
            if let fence = matchCodeFence(line) {
                if !inFence {
                    inFence = true
                    fenceChar = fence.char
                    fenceLength = fence.length
                    continue
                } else if fence.char == fenceChar && fence.length >= fenceLength && fence.isClosingOnly {
                    inFence = false
                    continue
                }
            }
            if inFence {
                outputLines.append(trimTrailingHorizontalSpaces(line))
                continue
            }

            let trimmed = line.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
            if isHorizontalRule(trimmed) {
                outputLines.append("")
                continue
            }
            if isMarkdownTableSeparator(trimmed) {
                continue
            }
            if let tableCells = parseMarkdownTableRow(trimmed) {
                let cleanedCells = tableCells.map { stripInlineMarkdown(in: $0) }
                outputLines.append(trimTrailingHorizontalSpaces(cleanedCells.joined(separator: "  ")))
                continue
            }

            var processed = stripBlockMarkdownPrefix(from: line)
            processed = stripInlineMarkdown(in: processed)
            outputLines.append(trimTrailingHorizontalSpaces(processed))
        }

        // 4. Collapse 3+ consecutive newlines to \n\n and trim leading/trailing blank lines.
        var collapsed: [String] = []
        var blankRun = 0
        for line in outputLines {
            if line.isEmpty {
                blankRun += 1
                if blankRun <= 1 && !collapsed.isEmpty {
                    collapsed.append("")
                }
            } else {
                blankRun = 0
                collapsed.append(line)
            }
        }
        while collapsed.last == "" {
            collapsed.removeLast()
        }

        let output = collapsed.joined(separator: "\n")
        guard !output.isEmpty, output != normalizedInput else { return nil }
        return ClipboardTextTransformResult(
            kind: .stripFormatting,
            output: output,
            summary: L("已去除格式标记", "Stripped formatting")
        )
    }

    private static func stripKnownHTMLTags(in input: String) -> String {
        let chars = Array(input)
        let count = chars.count
        var result = String()
        result.reserveCapacity(count)
        var i = 0
        while i < count {
            if chars[i] == "<", let tagEnd = findHTMLTagEnd(chars: chars, start: i) {
                let parsed = parseHTMLTag(chars: chars, start: i + 1, end: tagEnd)
                if let parsed, knownHTMLTags.contains(parsed.name) {
                    let wantsNewline: Bool = {
                        if parsed.name == "br" || parsed.name == "hr" {
                            return true
                        }
                        return parsed.isClosing && blockBreakHTMLTags.contains(parsed.name)
                    }()
                    if wantsNewline {
                        result.append("\n")
                    }
                    i = tagEnd + 1
                    continue
                }
            }
            result.append(chars[i])
            i += 1
        }
        return result
    }

    private static func findHTMLTagEnd(chars: [Character], start: Int) -> Int? {
        var i = start + 1
        guard i < chars.count else { return nil }
        var inQuote: Character? = nil
        let limit = min(chars.count, start + 1024)
        while i < limit {
            let ch = chars[i]
            if let q = inQuote {
                if ch == q { inQuote = nil }
            } else if ch == "\"" || ch == "'" {
                inQuote = ch
            } else if ch == ">" {
                return i
            } else if ch == "<" {
                return nil
            }
            i += 1
        }
        return nil
    }

    private static func parseHTMLTag(chars: [Character], start: Int, end: Int) -> (name: String, isClosing: Bool)? {
        var i = start
        guard i < end else { return nil }
        var isClosing = false
        if chars[i] == "/" {
            isClosing = true
            i += 1
        }
        guard i < end, chars[i].isASCII && chars[i].isLetter else { return nil }
        let nameStart = i
        while i < end, chars[i].isASCII && (chars[i].isLetter || chars[i].isNumber) {
            i += 1
        }
        let name = String(chars[nameStart..<i]).lowercased()
        if i < end {
            let next = chars[i]
            if next != " " && next != "\t" && next != "\n" && next != "/" {
                return nil
            }
        }
        return (name, isClosing)
    }

    private static func decodeCommonHTMLEntities(in input: String) -> String {
        input
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&NBSP;", with: " ")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&LT;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&GT;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&QUOT;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&AMP;", with: "&")
    }

    private static func matchCodeFence(_ line: String) -> (char: Character, length: Int, isClosingOnly: Bool)? {
        let chars = Array(line)
        var i = 0
        var leadingSpaces = 0
        while i < chars.count && chars[i] == " " && leadingSpaces < 3 {
            i += 1
            leadingSpaces += 1
        }
        guard i < chars.count, chars[i] == "`" || chars[i] == "~" else { return nil }
        let fenceChar = chars[i]
        var len = 0
        while i < chars.count && chars[i] == fenceChar {
            len += 1
            i += 1
        }
        guard len >= 3 else { return nil }
        let rest = chars[i...]
        if fenceChar == "`" && rest.contains("`") {
            return nil
        }
        let isClosingOnly = rest.allSatisfy { $0 == " " || $0 == "\t" }
        return (fenceChar, len, isClosingOnly)
    }

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        guard trimmed.count >= 3 else { return false }
        var marker: Character? = nil
        var count = 0
        for ch in trimmed {
            if ch == " " || ch == "\t" { continue }
            if ch == "-" || ch == "*" || ch == "_" {
                if let marker, marker != ch { return false }
                marker = ch
                count += 1
            } else {
                return false
            }
        }
        return count >= 3
    }

    private static func isMarkdownTableSeparator(_ trimmed: String) -> Bool {
        guard trimmed.contains("|"), trimmed.contains("-") else { return false }
        var inner = trimmed[...]
        if inner.hasPrefix("|") { inner = inner.dropFirst() }
        if inner.hasSuffix("|") { inner = inner.dropLast() }
        let segments = inner.split(separator: "|", omittingEmptySubsequences: false)
        guard !segments.isEmpty else { return false }
        for seg in segments {
            let s = seg.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
            guard !s.isEmpty else { return false }
            var body = s[...]
            if body.hasPrefix(":") { body = body.dropFirst() }
            if body.hasSuffix(":") { body = body.dropLast() }
            guard body.count >= 2, body.allSatisfy({ $0 == "-" }) else { return false }
        }
        return true
    }

    private static func parseMarkdownTableRow(_ trimmed: String) -> [String]? {
        guard trimmed.hasPrefix("|"), trimmed.hasSuffix("|"), trimmed.count >= 3 else { return nil }
        let inner = trimmed.dropFirst().dropLast()
        let cells = inner.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t")) }
        return cells.isEmpty ? nil : cells
    }

    private static func stripBlockMarkdownPrefix(from line: String) -> String {
        var working = line[...]
        var strippedQuote = false
        while true {
            var idx = working.startIndex
            var spaces = 0
            while idx < working.endIndex && (working[idx] == " " || working[idx] == "\t") && spaces < 3 {
                idx = working.index(after: idx)
                spaces += 1
            }
            if idx < working.endIndex && working[idx] == ">" {
                strippedQuote = true
                idx = working.index(after: idx)
                if idx < working.endIndex && working[idx] == " " {
                    idx = working.index(after: idx)
                }
                working = working[idx...]
            } else {
                break
            }
        }
        let afterQuote = strippedQuote ? String(working) : line

        // ATX heading: ^#{1,6}[ \t]+(.+?)(?:[ \t]+#+[ \t]*)?$
        do {
            let chars = Array(afterQuote)
            var i = 0
            while i < chars.count && chars[i] == " " && i < 3 { i += 1 }
            let hashStart = i
            while i < chars.count && chars[i] == "#" { i += 1 }
            let hashCount = i - hashStart
            if (1...6).contains(hashCount), i < chars.count, chars[i] == " " || chars[i] == "\t" {
                while i < chars.count && (chars[i] == " " || chars[i] == "\t") { i += 1 }
                var end = chars.count
                while end > i && (chars[end - 1] == " " || chars[end - 1] == "\t") { end -= 1 }
                var closingEnd = end
                while closingEnd > i && chars[closingEnd - 1] == "#" { closingEnd -= 1 }
                if closingEnd < end && closingEnd > i && (chars[closingEnd - 1] == " " || chars[closingEnd - 1] == "\t") {
                    end = closingEnd
                    while end > i && (chars[end - 1] == " " || chars[end - 1] == "\t") { end -= 1 }
                }
                if i < end {
                    return String(chars[i..<end])
                }
            }
        }

        // Task list or unordered bullet marker: preserve leading indentation.
        do {
            let chars = Array(afterQuote)
            var i = 0
            while i < chars.count && (chars[i] == " " || chars[i] == "\t") { i += 1 }
            if i + 1 < chars.count,
               (chars[i] == "-" || chars[i] == "*" || chars[i] == "+"),
               (chars[i + 1] == " " || chars[i + 1] == "\t") {
                let indent = String(chars[0..<i])
                var rest = i + 2
                while rest < chars.count && (chars[rest] == " " || chars[rest] == "\t") { rest += 1 }
                // Task list checkbox: [ ], [x], [X] followed by whitespace
                if rest + 3 < chars.count,
                   chars[rest] == "[",
                   (chars[rest + 1] == " " || chars[rest + 1] == "x" || chars[rest + 1] == "X"),
                   chars[rest + 2] == "]",
                   (chars[rest + 3] == " " || chars[rest + 3] == "\t") {
                    rest += 4
                    while rest < chars.count && (chars[rest] == " " || chars[rest] == "\t") { rest += 1 }
                }
                return indent + String(chars[rest...])
            }
        }

        return afterQuote
    }

    private static func stripInlineMarkdown(in line: String) -> String {
        let chars = Array(line)
        let count = chars.count
        var result = String()
        result.reserveCapacity(count)
        var i = 0

        while i < count {
            // Inline code: `code` (keep inner verbatim)
            if chars[i] == "`" {
                var end = i + 1
                while end < count && chars[end] != "`" { end += 1 }
                if end < count && end > i + 1 {
                    result.append(contentsOf: chars[(i + 1)..<end])
                    i = end + 1
                    continue
                }
            }

            // Markdown image: ![alt](url) -> alt
            if chars[i] == "!", i + 1 < count, chars[i + 1] == "[",
               let closeBracket = findChar("]", in: chars, from: i + 2),
               closeBracket + 1 < count, chars[closeBracket + 1] == "(",
               let closeParen = findChar(")", in: chars, from: closeBracket + 2),
               closeParen > closeBracket + 2 {
                result.append(contentsOf: chars[(i + 2)..<closeBracket])
                i = closeParen + 1
                continue
            }

            // Markdown link: [text](url) -> text (only http://, https://, mailto:, /, #)
            if chars[i] == "[",
               let closeBracket = findChar("]", in: chars, from: i + 1),
               closeBracket > i + 1,
               closeBracket + 1 < count, chars[closeBracket + 1] == "(",
               let closeParen = findChar(")", in: chars, from: closeBracket + 2),
               closeParen > closeBracket + 2 {
                let target = String(chars[(closeBracket + 2)..<closeParen])
                if isMarkdownLinkTarget(target) {
                    result.append(contentsOf: chars[(i + 1)..<closeBracket])
                    i = closeParen + 1
                    continue
                }
            }

            // Strikethrough: ~~text~~
            if chars[i] == "~", i + 1 < count, chars[i + 1] == "~",
               let match = findDelimitedSpan(chars: chars, start: i, delimiter: "~", width: 2, requireNonSpaceEdges: true, requireWordBoundary: false) {
                result.append(contentsOf: chars[match.innerStart..<match.innerEnd])
                i = match.endAfterDelimiter
                continue
            }

            // Bold+italic ***text***, bold **text**, italic *text*
            if chars[i] == "*" {
                if i + 2 < count, chars[i + 1] == "*", chars[i + 2] == "*",
                   let match = findDelimitedSpan(chars: chars, start: i, delimiter: "*", width: 3, requireNonSpaceEdges: true, requireWordBoundary: false) {
                    result.append(contentsOf: chars[match.innerStart..<match.innerEnd])
                    i = match.endAfterDelimiter
                    continue
                }
                if i + 1 < count, chars[i + 1] == "*",
                   let match = findDelimitedSpan(chars: chars, start: i, delimiter: "*", width: 2, requireNonSpaceEdges: true, requireWordBoundary: false) {
                    result.append(contentsOf: chars[match.innerStart..<match.innerEnd])
                    i = match.endAfterDelimiter
                    continue
                }
                let prevIsAlnum = i > 0 && isASCIIAlnum(chars[i - 1])
                if !prevIsAlnum,
                   let match = findDelimitedSpan(chars: chars, start: i, delimiter: "*", width: 1, requireNonSpaceEdges: true, requireWordBoundary: false) {
                    result.append(contentsOf: chars[match.innerStart..<match.innerEnd])
                    i = match.endAfterDelimiter
                    continue
                }
            }

            // Bold __text__ and italic _text_ with word-boundary & Python dunder protection
            if chars[i] == "_" {
                if i + 1 < count, chars[i + 1] == "_",
                   let match = findDelimitedSpan(chars: chars, start: i, delimiter: "_", width: 2, requireNonSpaceEdges: true, requireWordBoundary: true) {
                    let inner = String(chars[match.innerStart..<match.innerEnd]).lowercased()
                    let followedByParen = match.endAfterDelimiter < count && chars[match.endAfterDelimiter] == "("
                    let isDunder = (followedByParen || commonPythonDunders.contains(inner))
                        && inner.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") })
                    if !isDunder {
                        result.append(contentsOf: chars[match.innerStart..<match.innerEnd])
                        i = match.endAfterDelimiter
                        continue
                    }
                }
                if let match = findDelimitedSpan(chars: chars, start: i, delimiter: "_", width: 1, requireNonSpaceEdges: true, requireWordBoundary: true) {
                    result.append(contentsOf: chars[match.innerStart..<match.innerEnd])
                    i = match.endAfterDelimiter
                    continue
                }
            }

            result.append(chars[i])
            i += 1
        }
        return result
    }

    private static func findChar(_ target: Character, in chars: [Character], from start: Int) -> Int? {
        var i = start
        while i < chars.count {
            if chars[i] == target { return i }
            i += 1
        }
        return nil
    }

    private static func findDelimitedSpan(
        chars: [Character],
        start: Int,
        delimiter: Character,
        width: Int,
        requireNonSpaceEdges: Bool,
        requireWordBoundary: Bool
    ) -> (innerStart: Int, innerEnd: Int, endAfterDelimiter: Int)? {
        let count = chars.count
        if requireWordBoundary && start > 0 && isIdentifierChar(chars[start - 1]) {
            return nil
        }
        let innerStart = start + width
        guard innerStart < count else { return nil }
        if requireNonSpaceEdges && isHorizontalWhitespace(chars[innerStart]) {
            return nil
        }
        if chars[innerStart] == delimiter {
            return nil
        }
        var j = innerStart
        while j + width <= count {
            var matched = true
            for k in 0..<width where chars[j + k] != delimiter {
                matched = false
                break
            }
            if matched {
                let innerEnd = j
                let endAfter = j + width
                if innerEnd > innerStart {
                    if requireNonSpaceEdges && isHorizontalWhitespace(chars[innerEnd - 1]) {
                        j += 1
                        continue
                    }
                    if requireWordBoundary && endAfter < count && isIdentifierChar(chars[endAfter]) {
                        j += 1
                        continue
                    }
                    if width == 1 && endAfter < count && chars[endAfter] == delimiter {
                        j += width
                        continue
                    }
                    return (innerStart, innerEnd, endAfter)
                }
            }
            j += 1
        }
        return nil
    }

    private static func isMarkdownLinkTarget(_ target: String) -> Bool {
        let lower = target.lowercased()
        return lower.hasPrefix("http://")
            || lower.hasPrefix("https://")
            || lower.hasPrefix("mailto:")
            || lower.hasPrefix("/")
            || lower.hasPrefix("#")
    }

    private static func isASCIIAlnum(_ ch: Character) -> Bool {
        ch.isASCII && (ch.isLetter || ch.isNumber)
    }

    private static func isIdentifierChar(_ ch: Character) -> Bool {
        isASCIIAlnum(ch) || ch == "_"
    }

    private static func isHorizontalWhitespace(_ ch: Character) -> Bool {
        ch == " " || ch == "\t"
    }

    private static func trimTrailingHorizontalSpaces(_ line: String) -> String {
        var end = line.endIndex
        while end > line.startIndex {
            let prev = line.index(before: end)
            if line[prev] == " " || line[prev] == "\t" {
                end = prev
            } else {
                break
            }
        }
        return end == line.endIndex ? line : String(line[..<end])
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
