import Foundation

public enum ClipboardHistoryBudget {
    // Compatibility aliases for callers compiled against the original fixed-budget API.
    // New code should pass ClipboardHistoryLimits explicitly.
    public static let maximumRecordCount = ClipboardHistoryLimits.defaultRecordCount
    public static let maximumTextItemBytes = ClipboardHistoryLimits.defaultTextItemBytes
    public static let maximumTotalTextBytes = Int(ClipboardHistoryLimits.defaultTotalTextBytes)
    public static let maximumImagePixels = Int(ClipboardHistoryLimits.defaultImagePixels)

    public struct UpsertResult: Sendable {
        public let committedRecord: ClipboardRecord
        public let replacedRecord: ClipboardRecord?
        public let evictedRecords: [ClipboardRecord]

        public var isDuplicate: Bool { replacedRecord != nil }
    }

    /// Moves repeated content to the front and enforces count and aggregate text budgets.
    @discardableResult
    public static func upsert(
        _ record: ClipboardRecord,
        in records: inout [ClipboardRecord],
        maximumRecordCount: Int = maximumRecordCount,
        maximumTotalTextBytes: Int = maximumTotalTextBytes
    ) -> UpsertResult {
        var incoming = record
        let existingIndex = records.firstIndex { $0.contentHash == record.contentHash }
        let replaced = existingIndex.map { records.remove(at: $0) }
        if let replaced {
            incoming.id = replaced.id
            incoming.favoritedAt = replaced.favoritedAt
            if incoming.imagePath == nil {
                incoming.imagePath = replaced.imagePath
            }
            if incoming.lastUsedAt == nil {
                incoming.lastUsedAt = replaced.lastUsedAt
            }
        }
        records.insert(incoming, at: 0)

        let evicted = trim(
            &records,
            maximumRecordCount: maximumRecordCount,
            maximumTotalTextBytes: maximumTotalTextBytes
        )
        return UpsertResult(committedRecord: incoming, replacedRecord: replaced, evictedRecords: evicted)
    }

    @discardableResult
    public static func upsert(
        _ record: ClipboardRecord,
        in records: inout [ClipboardRecord],
        limits: ClipboardHistoryLimits
    ) -> UpsertResult {
        upsert(
            record,
            in: &records,
            maximumRecordCount: limits.maximumRecordCount,
            maximumTotalTextBytes: Int(min(limits.maximumTotalTextBytes, Int64(Int.max)))
        )
    }

    @discardableResult
    public static func trim(
        _ records: inout [ClipboardRecord],
        maximumRecordCount: Int = ClipboardHistoryBudget.maximumRecordCount,
        maximumTotalTextBytes: Int = ClipboardHistoryBudget.maximumTotalTextBytes
    ) -> [ClipboardRecord] {
        var evicted: [ClipboardRecord] = []
        let countLimit = max(1, maximumRecordCount)
        // 收藏独立保存，仅淘汰超出配额的普通历史。
        var extra = records.filter { !$0.isFavorite }.count - countLimit
        for index in records.indices.reversed() where extra > 0 {
            guard !records[index].isFavorite else { continue }
            evicted.append(records.remove(at: index))
            extra -= 1
        }

        var textBytes = records.reduce(into: 0) { total, item in
            if !item.isFavorite { total += item.text?.utf8.count ?? 0 }
        }
        let textLimit = max(0, maximumTotalTextBytes)
        while textBytes > textLimit,
              let index = records.lastIndex(where: { !$0.isFavorite && $0.text != nil }) {
            let removed = records.remove(at: index)
            textBytes -= removed.text?.utf8.count ?? 0
            evicted.append(removed)
        }

        return evicted
    }

    @discardableResult
    public static func trim(
        _ records: inout [ClipboardRecord],
        limits: ClipboardHistoryLimits
    ) -> [ClipboardRecord] {
        let plan = computeCleanupPlan(records: records, limits: limits, computeSummary: false)
        let removedSet = plan.removedIDs
        records.removeAll { removedSet.contains($0.id) }
        return plan.removed
    }

    public static func cleanupPreview(
        records: [ClipboardRecord],
        limits: ClipboardHistoryLimits
    ) -> HistoryCleanupPreview {
        computeCleanupPlan(records: records, limits: limits, computeSummary: true).preview
    }

    private static func computeCleanupPlan(
        records: [ClipboardRecord],
        limits: ClipboardHistoryLimits,
        computeSummary: Bool
    ) -> (removedIDs: Set<UUID>, removed: [ClipboardRecord], preview: HistoryCleanupPreview) {
        let ordered = records.filter { !$0.isFavorite }.stableSorted {
            if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }
        var removedIDs = Set<UUID>()
        var removed: [ClipboardRecord] = []
        var reasons: [String] = []
        func remove(_ record: ClipboardRecord, reason: String) {
            guard removedIDs.insert(record.id).inserted else { return }
            removed.append(record)
            if computeSummary, reasons.last != reason { reasons.append(reason) }
        }

        if limits.retentionDays > 0 {
            let cutoff = Date().addingTimeInterval(-TimeInterval(limits.retentionDays) * 86_400)
            for record in ordered where record.createdAt < cutoff {
                remove(record, reason: L("保留时间", "Retention"))
            }
        }
        var extra = max(0, ordered.count - removed.count - limits.maximumRecordCount)
        for record in ordered where extra > 0 {
            guard !removedIDs.contains(record.id) else { continue }
            remove(record, reason: L("记录条数", "Record count"))
            extra -= 1
        }

        // Recalculate from the records that survived retention/count cleanup.  Starting with
        // the original total would count bytes from records already removed and could evict
        // newer text unnecessarily.
        var remaining = ordered.filter { !removedIDs.contains($0.id) }
        var textBytes = remaining.reduce(Int64(0)) { $0 + Int64($1.text?.utf8.count ?? 0) }
        for record in remaining where textBytes > limits.maximumTotalTextBytes {
            guard !removedIDs.contains(record.id), let text = record.text else { continue }
            remove(record, reason: L("文本总量", "Text total"))
            textBytes -= Int64(text.utf8.count)
        }

        var imageBytesByPath: [String: Int64] = [:]
        remaining = ordered.filter { !removedIDs.contains($0.id) }
        for record in remaining {
            guard let path = record.imagePath else { continue }
            let key = normalizedPath(path)
            imageBytesByPath[key] = max(imageBytesByPath[key] ?? 0, fileSize(path: path) ?? 0)
        }
        let initialImageSizes = computeSummary ? imageBytesByPath : [:]
        var imageBytes = imageBytesByPath.values.reduce(0, +)
        // A path can be referenced by multiple records.  Remove the whole oldest path group
        // when it is selected; deleting only one reference cannot free any disk space and would
        // otherwise leave an over-budget database with no progress possible.
        let imageGroups = Dictionary(grouping: remaining.compactMap { record -> (String, ClipboardRecord)? in
            guard let path = record.imagePath else { return nil }
            return (normalizedPath(path), record)
        }, by: \.0)
            .map { (path: $0.key, records: $0.value.map(\.1).stableSorted {
                if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
                return $0.id.uuidString < $1.id.uuidString
            }) }
            .stableSorted {
                guard let left = $0.records.first, let right = $1.records.first else { return false }
                if left.createdAt != right.createdAt { return left.createdAt < right.createdAt }
                return left.id.uuidString < right.id.uuidString
            }
        for group in imageGroups where imageBytes > limits.maximumImageDiskBytes {
            guard let bytes = imageBytesByPath[group.path], bytes > 0 else { continue }
            for record in group.records where !removedIDs.contains(record.id) {
                remove(record, reason: L("图片磁盘总量", "Image disk total"))
            }
            imageBytes -= bytes
            imageBytesByPath.removeValue(forKey: group.path)
        }

        guard computeSummary else {
            return (removedIDs, removed, HistoryCleanupPreview())
        }

        var imageReferenceCount: [String: Int] = [:]
        for record in records {
            guard let path = record.imagePath else { continue }
            imageReferenceCount[normalizedPath(path), default: 0] += 1
        }
        var removedImageReferenceCount: [String: Int] = [:]
        for record in removed {
            guard let path = record.imagePath else { continue }
            removedImageReferenceCount[normalizedPath(path), default: 0] += 1
        }
        let freedImagePaths = Set(removedImageReferenceCount.compactMap { path, count in
            count == imageReferenceCount[path] ? path : nil
        })
        let preview = HistoryCleanupPreview(
            recordCount: removed.count,
            textBytes: removed.reduce(0) { $0 + Int64($1.text?.utf8.count ?? 0) },
            imageBytes: freedImagePaths.reduce(0) { total, path in total + (initialImageSizes[path] ?? 0) },
            reason: reasons.joined(separator: "、")
        )
        return (removedIDs, removed, preview)
    }

    private static func fileSize(path: String) -> Int64? {
        ClipboardImageStorage.size(at: URL(fileURLWithPath: path))
    }

    private static func normalizedPath(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.path
    }
}
