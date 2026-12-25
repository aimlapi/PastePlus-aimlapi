import Foundation

public enum FuzzySearch {
    public static func filter(_ records: [ClipboardRecord], query: String) -> [ClipboardRecord] {
        let normalizedQuery = normalize(query)
        guard !normalizedQuery.isEmpty else {
            return records
        }
        var rankedRecords = [[ClipboardRecord]](repeating: [], count: 3)
        var normalizedValues: [UUID: String] = [:]
        normalizedValues.reserveCapacity(records.count)
        let matchedRecords = records.filter { record in
            // Preview first (usually enough); only fall through to heavier fields on miss.
            let normPreview = normalize(record.preview)
            if matches(normalizedQuery, in: normPreview) {
                let primary: String
                if let text = record.text {
                    primary = text == record.preview ? normPreview : normalize(text)
                } else if let url = record.urlString {
                    primary = url == record.preview ? normPreview : normalize(url)
                } else {
                    primary = normPreview
                }
                normalizedValues[record.id] = primary
                return true
            }
            var normText: String?
            if let text = record.text, text != record.preview {
                let normalized = normalize(text)
                normText = normalized
                if matches(normalizedQuery, in: normalized) {
                    normalizedValues[record.id] = normalized
                    return true
                }
            }
            if let url = record.urlString, url != record.preview, url != record.text {
                let normalized = normalize(url)
                if matches(normalizedQuery, in: normalized) {
                    normalizedValues[record.id] = normText ?? normalized
                    return true
                }
            }
            if let ocrText = record.ocrText, !ocrText.isEmpty {
                let normalized = normalize(ocrText)
                if matches(normalizedQuery, in: normalized) {
                    normalizedValues[record.id] = normalized
                    return true
                }
            }
            return false
        }
        // 按完整、连续、模糊命中分组，同组保留传入的时间顺序。
        for record in matchedRecords {
            let value = normalizedValues[record.id] ?? ""
            let rank = value == normalizedQuery ? 0 : (value.contains(normalizedQuery) ? 1 : 2)
            rankedRecords[rank].append(record)
        }
        // 内容没命中、但来源应用名命中的记录排在最后，仍按时间顺序。
        let matchedIDs = Set(matchedRecords.map(\.id))
        let sourceMatches = records.filter { record in
            !matchedIDs.contains(record.id)
                && matchesSourceApplication(normalizedQuery, name: record.source.label)
        }
        return rankedRecords.flatMap { $0 } + sourceMatches
    }

    /// 来源（应用名，或者「设备名 · 应用名」）是否包含关键词；`normalizedQuery` 需先经过 `normalize`。
    /// 应用名用连续包含匹配，避免子序列匹配把无关应用的记录全部带出来。
    public static func matchesSourceApplication(_ normalizedQuery: String, name: String?) -> Bool {
        guard !normalizedQuery.isEmpty, let name, !name.isEmpty else { return false }
        return normalize(name).contains(normalizedQuery)
    }

    public static func matches(_ query: String, in value: String) -> Bool {
        guard !query.isEmpty else {
            return true
        }
        var searchIndex = value.startIndex
        for character in query {
            guard let found = value[searchIndex...].firstIndex(of: character) else {
                return false
            }
            searchIndex = value.index(after: found)
        }
        return true
    }

    public static func normalize(_ value: String) -> String {
        // Fold once, then strip ASCII whitespace in a single pass instead of 4 sequential passes.
        let folded = value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        guard folded.utf8.contains(where: { $0 == 0x20 || $0 == 0x0A || $0 == 0x09 || $0 == 0x0D }) else {
            return folded
        }
        var result = String()
        result.unicodeScalars.reserveCapacity(folded.unicodeScalars.count)
        for scalar in folded.unicodeScalars {
            switch scalar.value {
            case 0x20, 0x0A, 0x09, 0x0D:
                continue
            default:
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }
}
