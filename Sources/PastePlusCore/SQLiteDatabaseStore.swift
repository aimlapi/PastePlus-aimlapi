import CryptoKit
import Foundation
import ImageIO
import SQLite3

public enum SQLiteDatabaseError: Error, LocalizedError, Equatable {
    case openFailed(String)
    case sqlFailed(String)
    case invalidRow(String)
    case recordRejected(String)
    case migrationVerificationFailed(String)
    case unsupportedSchema(Int)
    case transactionFailed(String)

    public var errorDescription: String? {
        switch self {
        case let .openFailed(message): L("无法打开 SQLite 数据库：\(message)", "Failed to open SQLite database: \(message)")
        case let .sqlFailed(message): L("SQLite 操作失败：\(message)", "SQLite operation failed: \(message)")
        case let .invalidRow(message): L("SQLite 数据行无效：\(message)", "Invalid SQLite row: \(message)")
        case let .recordRejected(message): L("记录未写入：\(message)", "Record rejected: \(message)")
        case let .migrationVerificationFailed(message): L("SQLite 迁移校验失败：\(message)", "SQLite migration verification failed: \(message)")
        case let .unsupportedSchema(version): L("SQLite 数据库版本 \(version) 不受支持。", "SQLite schema version \(version) is not supported.")
        case let .transactionFailed(message): L("SQLite 事务失败：\(message)", "SQLite transaction failed: \(message)")
        }
    }
}

public struct SQLiteLoadResult: Sendable {
    public let settings: AppSettings
    public let historyPage: HistoryPage
    public let todos: [TodoItem]
    public let qrCodes: [QRCodeRecord]
    public let usage: HistoryUsage
    public let changeCount: Int
    public let hasExistingSettings: Bool
    public let hasPersistedSettingsGuidance: Bool
}

public struct SQLiteMigrationReport: Equatable, Sendable {
    public let recordCount: Int
    public let todoCount: Int
    public let qrCodeCount: Int
    public let sourceRecordIDs: Set<UUID>
    public let fieldDigest: String

    public init(
        recordCount: Int,
        todoCount: Int,
        qrCodeCount: Int,
        sourceRecordIDs: Set<UUID>,
        fieldDigest: String = ""
    ) {
        self.recordCount = recordCount
        self.todoCount = todoCount
        self.qrCodeCount = qrCodeCount
        self.sourceRecordIDs = sourceRecordIDs
        self.fieldDigest = fieldDigest
    }
}

/// Small SQLite wrapper used by PastePlus.  All calls are serialized by the app-level
/// DatabasePersistenceCoordinator; the wrapper itself remains unchecked-sendable so it can be
/// moved to that serial executor without leaking sqlite3 pointers across actors.
public final class SQLiteDatabaseStore: @unchecked Sendable {
    public static let schemaVersion = 2
    /// 未发布的开发版曾把新增 OCR 列记成版本 3；能读到 3，打开时写回 2，旧版本照样能打开。
    private static let maximumReadableSchemaVersion = 3

    private static let recordColumns =
        "id, kind, preview, text, url_string, image_path, source_name, source_bundle, "
        + "content_hash, created_at, last_used_at, text_bytes, image_bytes, search_text, "
        + "favorited_at, ocr_text, ocr_indexed_at, has_rich_text, source_device_id, source_device_name"

    private static let joinedRecordColumns =
        "r.id, r.kind, r.preview, r.text, r.url_string, r.image_path, r.source_name, r.source_bundle, "
        + "r.content_hash, r.created_at, r.last_used_at, r.text_bytes, r.image_bytes, r.search_text, "
        + "r.favorited_at, r.ocr_text, r.ocr_indexed_at, r.has_rich_text, r.source_device_id, r.source_device_name"

    public let databaseURL: URL
    private let imageDirectory: URL?
    private let qrCodeDirectory: URL?
    public var backupURL: URL {
        databaseURL.appendingPathExtension("bak")
    }

    private var database: OpaquePointer?
    private var changesSinceBackup = 0
    private var lastBackupDate = Date.distantPast
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(databaseURL: URL, imageDirectory: URL? = nil, qrCodeDirectory: URL? = nil) {
        self.databaseURL = databaseURL
        self.imageDirectory = imageDirectory
        self.qrCodeDirectory = qrCodeDirectory
        encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
    }

    deinit {
        close()
    }

    public func open() throws {
        if database != nil { return }
        let folder = databaseURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: folder,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)

        var handle: OpaquePointer?
        let result = sqlite3_open_v2(
            databaseURL.path,
            &handle,
            SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX,
            nil
        )
        guard result == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            if let handle { sqlite3_close(handle) }
            throw SQLiteDatabaseError.openFailed(message)
        }
        database = handle
        do {
            let version = try queryInt("PRAGMA user_version")
            guard version <= Self.maximumReadableSchemaVersion else {
                throw SQLiteDatabaseError.unsupportedSchema(version)
            }
            try execute("PRAGMA busy_timeout = 5000")
            try execute("PRAGMA journal_mode = WAL")
            try execute("PRAGMA synchronous = FULL")
            try execute("PRAGMA secure_delete = FAST")
            try execute("PRAGMA foreign_keys = ON")
            // 新建与旧库升级在同一事务中完成，失败不留下半升级结构。
            try transaction {
                if version == 1 {
                    try execute("ALTER TABLE clipboard_records ADD COLUMN favorited_at REAL")
                }
                try createSchema()
                // 可空列只增不改，不升版本号：旧版本按列名读写，多出的列不影响它们打开同一个库。
                try ensureRecordColumn(named: "ocr_text", definition: "TEXT")
                try ensureRecordColumn(named: "ocr_indexed_at", definition: "REAL")
                try ensureRecordColumn(named: "has_rich_text", definition: "INTEGER")
                try ensureRecordColumn(named: "source_device_id", definition: "TEXT")
                try ensureRecordColumn(named: "source_device_name", definition: "TEXT")
                try execute("PRAGMA user_version = \(Self.schemaVersion)")
            }
            try secureDatabaseArtifacts()
        } catch {
            sqlite3_close(handle)
            database = nil
            throw error
        }
    }

    public func close() {
        if let database {
            sqlite3_close(database)
            self.database = nil
        }
    }

    public func load(page query: HistoryQuery = HistoryQuery()) throws -> SQLiteLoadResult {
        try requireOpen()
        let loadedSettings = try loadPersistentSettings()
        let historyPage = try fetchHistoryPage(query)
        let todos = try fetchTodos()
        let qrCodes = try fetchQRCodes()
        let usage = try fetchUsage()
        let changeCount = try metadataInt(forKey: "change_count") ?? 0
        let hasExisting = loadedSettings != nil || usage.recordCount > 0 || !todos.isEmpty || !qrCodes.isEmpty
        return SQLiteLoadResult(
            settings: loadedSettings?.domainSettings ?? AppSettings(),
            historyPage: historyPage,
            todos: todos,
            qrCodes: qrCodes,
            usage: usage,
            changeCount: changeCount,
            hasExistingSettings: hasExisting,
            hasPersistedSettingsGuidance: loadedSettings?.hasPersistedSettingsGuidance ?? false
        )
    }

    public func loadSettings() throws -> AppSettings {
        try requireOpen()
        return try loadPersistentSettings()?.domainSettings ?? AppSettings()
    }

    private func loadPersistentSettings() throws -> PersistentSettings? {
        guard let data = try querySingleBlob("SELECT payload FROM settings WHERE id = 1") else {
            return nil
        }
        return try decoder.decode(PersistentSettings.self, from: data)
    }

    public func saveSettings(_ settings: AppSettings) throws {
        try requireOpen()
        let data = try encoder.encode(PersistentSettings(settings: settings))
        try transaction {
            try execute(
                "INSERT INTO settings(id, payload, updated_at) VALUES(1, ?, ?) "
                    + "ON CONFLICT(id) DO UPDATE SET payload=excluded.payload, updated_at=excluded.updated_at",
                bindings: [.blob(data), .double(Date().timeIntervalSince1970)]
            )
            try recordChange()
        }
        try maybeBackup()
    }

    public func fetchHistoryPage(
        _ query: HistoryQuery,
        isCancelled: @escaping () -> Bool = { Task.isCancelled }
    ) throws -> HistoryPage {
        try requireOpen()
        if isCancelled() { throw CancellationError() }
        let normalizedQuery = query.query.trimmingCharacters(in: .whitespacesAndNewlines)
        var conditions = ["1 = 1"]
        let sortColumn = query.favoritesOnly ? "favorited_at" : "created_at"
        if query.favoritesOnly { conditions.append("favorited_at IS NOT NULL") }
        if query.excludingFolderMembers { conditions.append(Self.notGroupedCondition) }
        var bindings: [SQLiteBinding] = []
        appendKindCondition(query.kind, to: &conditions, bindings: &bindings)
        let baseWhereClause = conditions.joined(separator: " AND ")
        // SQL can page and count exactly when no fuzzy query is active.  For a search, do not
        // add a LIKE predicate: a substring pre-filter would incorrectly discard valid
        // subsequence matches (for example `abc` in `a…b…c`).  The chunked Swift scan below
        // preserves the existing Chinese/subsequence semantics while keeping memory bounded.
        if !normalizedQuery.isEmpty {
            return try fetchFuzzyHistoryPage(
                query: query,
                whereClause: baseWhereClause,
                bindings: bindings,
                isCancelled: isCancelled
            )
        }
        let count = try queryInt(
            "SELECT COUNT(*) FROM clipboard_records WHERE \(baseWhereClause)",
            bindings: bindings
        )
        var pageConditions = conditions
        var pageBindings = bindings
        if let cursor = query.cursor {
            let date = query.favoritesOnly ? (cursor.favoritedAt ?? cursor.createdAt) : cursor.createdAt
            pageConditions.append("(\(sortColumn) < ? OR (\(sortColumn) = ? AND id < ?))")
            pageBindings.append(.double(date.timeIntervalSince1970))
            pageBindings.append(.double(date.timeIntervalSince1970))
            pageBindings.append(.text(cursor.recordID.uuidString))
        }
        let pageWhereClause = pageConditions.joined(separator: " AND ")
        let offset = query.cursor == nil ? query.offset : 0
        var rows = try fetchRecordRows(
            "SELECT \(Self.recordColumns) "
                + "FROM clipboard_records WHERE \(pageWhereClause) "
                + "ORDER BY \(sortColumn) DESC, id DESC LIMIT ? OFFSET ?",
            bindings: pageBindings + [.int(query.limit + 1), .int(offset)]
        )
        let hasMore = rows.count > query.limit
        if hasMore { rows.removeLast() }
        let records = rows.map(\.record)
        let consumed = (query.cursor?.matchedOffset ?? query.offset) + records.count
        let nextCursor = hasMore ? records.last.map {
            HistoryCursor(createdAt: $0.createdAt, recordID: $0.id, matchedOffset: consumed, favoritedAt: $0.favoritedAt)
        } : nil
        return HistoryPage(
            records: records,
            hasMore: hasMore,
            totalCount: count,
            query: query,
            nextCursor: nextCursor
        )
    }

    private func fetchFuzzyHistoryPage(
        query: HistoryQuery,
        whereClause: String,
        bindings: [SQLiteBinding],
        isCancelled: @escaping () -> Bool
    ) throws -> HistoryPage {
        let needle = normalizeSearch(query.query)
        let sortColumn = query.favoritesOnly ? "favorited_at" : "created_at"
        let requestedOffset = query.cursor?.matchedOffset ?? query.offset
        var candidateCount = 0
        var matchedCount = 0
        var pageIDs: [String] = []
        // 内容没命中、但来源应用名命中的记录，整体排在内容命中之后。
        var sourceMatchIDs: [String] = []
        var sourceNameMatches: [String: Bool] = [:]
        // 分页前优先完整和连续命中，同级沿用历史或收藏时间顺序。
        try forEachRow(
            "SELECT id, search_text, NULLIF(COALESCE(source_device_name || ' · ', '') || COALESCE(source_name, ''), '') FROM clipboard_records WHERE \(whereClause) "
                + "ORDER BY CASE WHEN search_text = ? THEN 0 "
                + "WHEN instr(search_text, ?) > 0 THEN 1 ELSE 2 END, \(sortColumn) DESC, id DESC",
            bindings: bindings + [.text(needle), .text(needle)]
        ) { row in
            candidateCount += 1
            if candidateCount.isMultiple(of: 32), isCancelled() {
                throw CancellationError()
            }
            if FuzzySearch.matches(needle, in: row.text(at: 1)) {
                if matchedCount >= requestedOffset && pageIDs.count < query.limit + 1 {
                    pageIDs.append(row.text(at: 0))
                }
                matchedCount += 1
            } else if let sourceName = row.optionalText(at: 2) {
                let isMatch: Bool
                if let cached = sourceNameMatches[sourceName] {
                    isMatch = cached
                } else {
                    isMatch = FuzzySearch.matchesSourceApplication(needle, name: sourceName)
                    sourceNameMatches[sourceName] = isMatch
                }
                if isMatch { sourceMatchIDs.append(row.text(at: 0)) }
            }
        }
        // 未命中内容的行在 SQL 排序里同属最后一档，彼此已按时间倒序。
        for (index, id) in sourceMatchIDs.enumerated() where pageIDs.count < query.limit + 1 {
            if matchedCount + index >= requestedOffset { pageIDs.append(id) }
        }
        matchedCount += sourceMatchIDs.count
        if isCancelled() { throw CancellationError() }
        let hasMore = pageIDs.count > query.limit
        if hasMore { pageIDs.removeLast() }
        let pageRows: [RecordRow]
        if pageIDs.isEmpty {
            pageRows = []
        } else {
            let placeholders = Array(repeating: "?", count: pageIDs.count).joined(separator: ",")
            let fetched = try fetchRecordRows(
                "SELECT \(Self.recordColumns) "
                    + "FROM clipboard_records WHERE id IN (\(placeholders))",
                bindings: pageIDs.map(SQLiteBinding.text)
            )
            let rowsByID = Dictionary(uniqueKeysWithValues: fetched.map { ($0.record.id.uuidString, $0) })
            pageRows = pageIDs.compactMap { rowsByID[$0] }
        }
        let records = pageRows.map(\.record)
        let consumed = requestedOffset + records.count
        let nextCursor = hasMore ? records.last.map {
            HistoryCursor(createdAt: $0.createdAt, recordID: $0.id, matchedOffset: consumed, favoritedAt: $0.favoritedAt)
        } : nil
        return HistoryPage(
            records: records,
            hasMore: hasMore,
            totalCount: matchedCount,
            query: query,
            nextCursor: nextCursor
        )
    }

    public func fetchUsage() throws -> HistoryUsage {
        let row = try queryRow(
            "SELECT COUNT(*), COALESCE(SUM(text_bytes), 0), "
                + "COALESCE(SUM(CASE WHEN kind = 'image' THEN 1 ELSE 0 END), 0) "
                + "FROM clipboard_records"
        )
        let imageRows = try queryRows(
            "SELECT image_path, image_bytes FROM clipboard_records WHERE image_path IS NOT NULL"
        ) { row in
            (
                normalizeStoredPath(row.text(at: 0), under: imageDirectory),
                max(0, row.int64(at: 1))
            )
        }
        var imageBytesByPath: [String: Int64] = [:]
        for (path, bytes) in imageRows {
            imageBytesByPath[path] = max(imageBytesByPath[path] ?? 0, bytes)
        }
        let imageBytes = imageBytesByPath.values.reduce(0, +)
        return HistoryUsage(
            recordCount: row.int(at: 0),
            textBytes: row.int64(at: 1),
            imageBytes: imageBytes,
            imageRecordCount: row.int(at: 2)
        )
    }

    public struct RecordUpsertResult: Equatable, Sendable {
        /// Canonical record persisted in SQLite (reuses `existing.id` and `favoritedAt` on dedup).
        public var record: ClipboardRecord
        /// Non-nil when the upserted record survived budget enforcement in the same transaction.
        public var persistedRecord: ClipboardRecord?
        public var cleanup: HistoryCleanupPreview

        public init(
            record: ClipboardRecord,
            persistedRecord: ClipboardRecord?,
            cleanup: HistoryCleanupPreview
        ) {
            self.record = record
            self.persistedRecord = persistedRecord
            self.cleanup = cleanup
        }
    }

    @discardableResult
    /// - Parameter groupID: 收集模式下要加入的分组。和入库、预算清理在同一个事务里，
    ///   成员关系先写入，新记录因此受分组保护，不会被同一次清理删掉。
    public func upsertRecord(
        _ record: ClipboardRecord,
        limits: ClipboardHistoryLimits,
        addingToGroup groupID: UUID? = nil
    ) throws -> HistoryCleanupPreview {
        try upsertRecordReturningResult(record, limits: limits, addingToGroup: groupID).cleanup
    }

    @discardableResult
    /// 与 `upsertRecord` 相同，但一并返回去重后的规范记录，便于贴图等调用方绑定真实 `id`。
    public func upsertRecordReturningResult(
        _ record: ClipboardRecord,
        limits: ClipboardHistoryLimits,
        addingToGroup groupID: UUID? = nil
    ) throws -> RecordUpsertResult {
        try requireOpen()
        let limits = try limits.validated()
        let existing = try fetchRecordByHash(record.contentHash)
        let id = existing?.id ?? record.id
        var incoming = record
        incoming.id = id
        if incoming.imagePath == nil { incoming.imagePath = existing?.imagePath }
        if incoming.lastUsedAt == nil { incoming.lastUsedAt = existing?.lastUsedAt }
        if let existing {
            incoming.favoritedAt = existing.favoritedAt
            // 从其他设备收到的内容按复制的时间入库，传完时可能已经有更近的一次复制。
            incoming.createdAt = max(incoming.createdAt, existing.createdAt)
            // 这次看不出来源，就还记着上次的。
            if incoming.source == ClipboardSource() { incoming.source = existing.source }
        }
        if incoming.ocrText == nil { incoming.ocrText = existing?.ocrText }
        if incoming.ocrIndexedAt == nil { incoming.ocrIndexedAt = existing?.ocrIndexedAt }
        try validateIncomingRecord(incoming, limits: limits)
        var cleanupPlan: CleanupPlan?
        try transaction {
            try insertOrReplaceRecord(incoming)
            if let groupID {
                try insertMembership(recordIDs: [id], groupID: groupID, date: incoming.createdAt)
            }
            try recordChange()
            // Keep the new record and any deterministic budget evictions in one commit.  A
            // crash between two separate transactions could otherwise leave a just-written
            // image record without its corresponding cleanup.
            cleanupPlan = try enforceBudgetsInTransaction(limits: limits)
        }
        guard let cleanupPlan else {
            throw SQLiteDatabaseError.transactionFailed(L("预算清理结果缺失", "Budget cleanup result is missing"))
        }
        removeManagedImageFiles(cleanupPlan.imagePaths)
        var removed = cleanupPlan.preview
        removed.revision = try currentChangeCount()
        try maybeBackup()
        let survived = !cleanupPlan.ids.contains(id.uuidString)
        return RecordUpsertResult(
            record: incoming,
            persistedRecord: survived ? incoming : nil,
            cleanup: removed
        )
    }

    /// 按主键读取单条记录（不受历史面板当前分页或筛选窗口限制）。
    public func fetchRecord(id: UUID) throws -> ClipboardRecord? {
        try requireOpen()
        let rows = try fetchRecordRows(
            "SELECT \(Self.recordColumns) FROM clipboard_records WHERE id = ? LIMIT 1",
            bindings: [.text(id.uuidString)]
        )
        return rows.first?.record
    }

    /// 读取尚未进行离线 OCR 索引的图片记录（最新优先）。
    public func fetchUnindexedImageRecords(limit: Int) throws -> [ClipboardRecord] {
        try requireOpen()
        return try fetchRecordRows(
            "SELECT \(Self.recordColumns) FROM clipboard_records "
                + "WHERE kind = 'image' AND ocr_indexed_at IS NULL AND image_path IS NOT NULL "
                + "ORDER BY created_at DESC, id DESC LIMIT ?",
            bindings: [.int(max(1, limit))]
        ).map(\.record)
    }

    /// 写入图片离线 OCR 识别文本并刷新 `search_text`，不改变 `text_bytes` 文本预算统计。
    public func updateImageOCRText(id: UUID, ocrText: String?, indexedAt: Date = Date()) throws {
        try requireOpen()
        let trimmed = ocrText?.trimmingCharacters(in: .whitespacesAndNewlines)
        let storedOCR = (trimmed?.isEmpty == false) ? trimmed : ""
        try transaction {
            guard var record = try fetchRecord(id: id) else { return }
            record.ocrText = storedOCR
            record.ocrIndexedAt = indexedAt
            let searchText = searchText(for: record)
            try execute(
                "UPDATE clipboard_records SET ocr_text = ?, ocr_indexed_at = ?, search_text = ? WHERE id = ?",
                bindings: [
                    .optionalText(storedOCR),
                    .double(indexedAt.timeIntervalSince1970),
                    .text(searchText),
                    .text(id.uuidString)
                ]
            )
            try recordChange()
        }
        try maybeBackup()
    }

    /// 更新最近使用时间。
    /// 默认同时把 `created_at` 改成同一时间，使记录在按创建时间倒序的历史里回到首位；
    /// `preserveOrder` 为真时只更新 `last_used_at`，保留原创建时间与列表位置。
    public func updateLastUsed(id: UUID, date: Date, preserveOrder: Bool = false) throws {
        try requireOpen()
        try transaction {
            if preserveOrder {
                try execute(
                    "UPDATE clipboard_records SET last_used_at = ? WHERE id = ?",
                    bindings: [
                        .double(date.timeIntervalSince1970),
                        .text(id.uuidString)
                    ]
                )
            } else {
                try execute(
                    "UPDATE clipboard_records SET created_at = ?, last_used_at = ? WHERE id = ?",
                    bindings: [
                        .double(date.timeIntervalSince1970),
                        .double(date.timeIntervalSince1970),
                        .text(id.uuidString)
                    ]
                )
            }
            try recordChange()
        }
        try maybeBackup()
    }

    /// 只改收藏时间，保留历史排序和内容；已删除的记录不会被重新插入。
    /// 取消收藏时一并移出所有收藏夹：放在收藏夹里就意味着收藏。
    public func setFavorite(id: UUID, date: Date?) throws {
        try requireOpen()
        try transaction {
            try execute(
                "UPDATE clipboard_records SET favorited_at = ? WHERE id = ?",
                bindings: [.optionalDouble(date?.timeIntervalSince1970), .text(id.uuidString)]
            )
            guard sqlite3_changes(database) > 0 else {
                throw SQLiteDatabaseError.invalidRow(L("记录已被删除", "Record has been deleted"))
            }
            if date == nil {
                try execute("DELETE FROM clipboard_group_members WHERE record_id = ?", bindings: [.text(id.uuidString)])
            }
            try recordChange()
        }
        try maybeBackup()
    }

    public func deleteRecord(id: UUID) throws {
        try requireOpen()
        try transaction {
            try execute("DELETE FROM clipboard_records WHERE id = ?", bindings: [.text(id.uuidString)])
            try recordChange()
        }
        try maybeBackup()
    }

    /// 清空剪贴板历史，可选保留收藏；只删除不再被剩余记录引用的图片文件。返回删除的条数。
    @discardableResult
    public func deleteAllRecords(includingFavorites: Bool) throws -> Int {
        try deleteRecords(.all(includingFavorites: includingFavorites))
    }

    /// 按分类和收藏条件批量删除，只回收不再被任何记录引用的图片。
    public func deleteRecords(_ deletion: HistoryDeletion) throws -> Int {
        try requireOpen()
        let filterSpec = deletionFilter(for: deletion)
        // 连同收藏一起清空全部历史，或清空全部收藏时，收藏夹本身也一起删除。
        let removesGroups = deletion.kind == .all && deletion.includingFavorites
        var removedCount = 0
        var freedImagePaths: [String] = []
        try transaction {
            let candidateSQL = "SELECT DISTINCT image_path FROM clipboard_records WHERE image_path IS NOT NULL"
                + filterSpec.conditions.map { " AND " + $0 }.joined()
            let candidatePaths = try queryRows(candidateSQL, bindings: filterSpec.bindings) { $0.text(at: 0) }
            try execute("DELETE FROM clipboard_records" + filterSpec.whereClause, bindings: filterSpec.bindings)
            removedCount = Int(sqlite3_changes(database))
            if removesGroups {
                try execute("DELETE FROM clipboard_groups")
                if sqlite3_changes(database) > 0 { try recordChange() }
            }
            let remainingPaths = Set(try queryRows(
                "SELECT DISTINCT image_path FROM clipboard_records WHERE image_path IS NOT NULL"
            ) { $0.text(at: 0) })
            freedImagePaths = candidatePaths.filter { !remainingPaths.contains($0) }
            if removedCount > 0 { try recordChange() }
        }
        removeManagedImageFiles(freedImagePaths)
        try maybeBackup()
        return removedCount
    }

    /// 按删除规则统计会被删除的条数，与 `deleteRecords` 使用同一组条件。
    public func deletionCount(_ deletion: HistoryDeletion) throws -> Int {
        try requireOpen()
        let filterSpec = deletionFilter(for: deletion)
        return try queryInt("SELECT COUNT(*) FROM clipboard_records" + filterSpec.whereClause, bindings: filterSpec.bindings)
    }

    private func deletionFilter(for deletion: HistoryDeletion) -> (conditions: [String], whereClause: String, bindings: [SQLiteBinding]) {
        var conditions: [String] = []
        var bindings: [SQLiteBinding] = []
        appendKindCondition(deletion.kind, to: &conditions, bindings: &bindings)
        if deletion.favoritesOnly {
            conditions.append("favorited_at IS NOT NULL")
        } else if !deletion.includingFavorites {
            // 收藏夹里的记录都已收藏；老版本取消收藏时不会移出收藏夹，这里一并保护。
            conditions.append("favorited_at IS NULL")
            conditions.append(Self.notGroupedCondition)
        }
        let whereClause = conditions.isEmpty ? "" : " WHERE " + conditions.joined(separator: " AND ")
        return (conditions, whereClause, bindings)
    }

    private static let notGroupedCondition =
        "NOT EXISTS (SELECT 1 FROM clipboard_group_members m WHERE m.record_id = clipboard_records.id)"

    // MARK: - Groups

    /// 全部分组的摘要，按最近更新倒序。
    public func fetchGroups() throws -> [ClipboardGroupSummary] {
        try requireOpen()
        let groups = try queryRows(
            "SELECT g.id, g.name, g.color_index, g.created_at, g.updated_at, "
                + "(SELECT COUNT(*) FROM clipboard_group_members m WHERE m.group_id = g.id) "
                + "FROM clipboard_groups g ORDER BY g.updated_at DESC, g.id DESC"
        ) { row -> (ClipboardGroup, Int) in
            guard let id = UUID(uuidString: row.text(at: 0)) else { throw SQLiteDatabaseError.invalidRow("group") }
            let group = ClipboardGroup(
                id: id,
                name: row.text(at: 1),
                colorIndex: row.int(at: 2),
                createdAt: row.date(at: 3),
                updatedAt: row.date(at: 4)
            )
            return (group, row.int(at: 5))
        }
        guard !groups.isEmpty else { return [] }
        var previewsByGroupID: [UUID: [ClipboardRecord]] = [:]
        try forEachRow(
            "SELECT m.group_id, r.id, r.kind, r.preview, r.text, r.url_string, r.image_path, r.source_name, r.source_bundle, "
                + "r.content_hash, r.created_at, r.last_used_at, r.favorited_at, r.ocr_text, r.ocr_indexed_at, r.has_rich_text, r.source_device_id, r.source_device_name "
                + "FROM (SELECT group_id, record_id, added_at, "
                + "ROW_NUMBER() OVER (PARTITION BY group_id ORDER BY added_at DESC, record_id DESC) AS rn "
                + "FROM clipboard_group_members) m "
                + "JOIN clipboard_records r ON r.id = m.record_id "
                + "WHERE m.rn <= ? ORDER BY m.group_id, m.rn ASC",
            bindings: [.int(ClipboardGroupSummary.previewLimit)]
        ) { row in
            guard let groupID = UUID(uuidString: row.text(at: 0)),
                  let recordID = UUID(uuidString: row.text(at: 1)),
                  let kind = ClipboardKind(rawValue: row.text(at: 2)) else {
                throw SQLiteDatabaseError.invalidRow("group_member")
            }
            let record = ClipboardRecord(
                id: recordID,
                kind: kind,
                preview: row.text(at: 3),
                text: row.optionalText(at: 4),
                urlString: row.optionalText(at: 5),
                imagePath: row.optionalText(at: 6),
                sourceApplicationName: row.optionalText(at: 7),
                sourceApplicationBundleIdentifier: row.optionalText(at: 8),
                sourceDevice: Self.sourceDevice(row, at: 16),
                contentHash: row.text(at: 9),
                createdAt: row.date(at: 10),
                lastUsedAt: row.optionalDate(at: 11),
                favoritedAt: row.optionalDate(at: 12),
                ocrText: row.optionalText(at: 13),
                ocrIndexedAt: row.optionalDate(at: 14),
                hasRichText: row.int64(at: 15) != 0
            )
            previewsByGroupID[groupID, default: []].append(record)
        }
        return groups.map { group, count in
            ClipboardGroupSummary(
                group: group,
                memberCount: count,
                previewRecords: previewsByGroupID[group.id] ?? []
            )
        }
    }

    /// 分组的成员，按加入时间倒序。
    public func fetchGroupMembers(groupID: UUID, limit: Int) throws -> [ClipboardRecord] {
        try requireOpen()
        return try fetchRecordRows(
            "SELECT \(Self.joinedRecordColumns) "
                + "FROM clipboard_group_members m JOIN clipboard_records r ON r.id = m.record_id "
                + "WHERE m.group_id = ? ORDER BY m.added_at DESC, r.id DESC LIMIT ?",
            bindings: [.text(groupID.uuidString), .int(max(1, limit))]
        ).map(\.record)
    }

    /// 分组的全部成员，按加入时间倒序（与面板一致，不截断，用于导出）。
    public func fetchAllGroupMembers(groupID: UUID) throws -> [ClipboardRecord] {
        try requireOpen()
        return try fetchRecordRows(
            "SELECT \(Self.joinedRecordColumns) "
                + "FROM clipboard_group_members m JOIN clipboard_records r ON r.id = m.record_id "
                + "WHERE m.group_id = ? ORDER BY m.added_at DESC, r.id DESC",
            bindings: [.text(groupID.uuidString)]
        ).map(\.record)
    }

    /// 每条记录属于哪些分组，分组按创建先后排列。成员卡片的色带据此上色。
    public func fetchGroupMembershipIndex() throws -> [UUID: [UUID]] {
        try requireOpen()
        var index: [UUID: [UUID]] = [:]
        let rows = try queryRows(
            "SELECT m.record_id, m.group_id FROM clipboard_group_members m "
                + "JOIN clipboard_groups g ON g.id = m.group_id ORDER BY g.created_at ASC, g.id ASC"
        ) { row in (row.text(at: 0), row.text(at: 1)) }
        for (recordID, groupID) in rows {
            guard let recordID = UUID(uuidString: recordID), let groupID = UUID(uuidString: groupID) else { continue }
            index[recordID, default: []].append(groupID)
        }
        return index
    }

    /// 新建分组并加入第一批成员。已经不存在的记录会被跳过。
    public func createGroup(_ group: ClipboardGroup, recordIDs: [UUID]) throws {
        try requireOpen()
        try transaction {
            try execute(
                "INSERT INTO clipboard_groups(id, name, color_index, created_at, updated_at) VALUES(?,?,?,?,?)",
                bindings: [
                    .text(group.id.uuidString),
                    .text(group.name),
                    .int(ClipboardGroupPalette.normalized(group.colorIndex)),
                    .double(group.createdAt.timeIntervalSince1970),
                    .double(group.updatedAt.timeIntervalSince1970)
                ]
            )
            try insertMembership(recordIDs: recordIDs, groupID: group.id, date: group.createdAt)
            try recordChange()
        }
        try maybeBackup()
    }

    /// 改名、改色。名称为空时保留原名。
    public func updateGroup(id: UUID, name: String?, colorIndex: Int?, date: Date = Date()) throws {
        try requireOpen()
        try transaction {
            if let name {
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    try execute("UPDATE clipboard_groups SET name = ? WHERE id = ?", bindings: [.text(trimmed), .text(id.uuidString)])
                }
            }
            if let colorIndex {
                try execute(
                    "UPDATE clipboard_groups SET color_index = ? WHERE id = ?",
                    bindings: [.int(ClipboardGroupPalette.normalized(colorIndex)), .text(id.uuidString)]
                )
            }
            try touchGroup(id: id, date: date)
            try recordChange()
        }
        try maybeBackup()
    }

    /// 删除分组和成员关系，记录留在历史里。
    public func deleteGroup(id: UUID) throws {
        try requireOpen()
        try transaction {
            try execute("DELETE FROM clipboard_groups WHERE id = ?", bindings: [.text(id.uuidString)])
            try recordChange()
        }
        try maybeBackup()
    }

    /// 把一批记录加入或移出分组。加入时分组移到时间线的最新位置。
    public func setGroupMembership(recordIDs: [UUID], groupID: UUID, isMember: Bool, date: Date = Date()) throws {
        try requireOpen()
        guard !recordIDs.isEmpty else { return }
        try transaction {
            guard try queryInt("SELECT COUNT(*) FROM clipboard_groups WHERE id = ?", bindings: [.text(groupID.uuidString)]) > 0 else {
                throw SQLiteDatabaseError.invalidRow(L("分组已被删除", "Collection has been deleted"))
            }
            if isMember {
                try insertMembership(recordIDs: recordIDs, groupID: groupID, date: date)
            } else {
                let groupIDText = groupID.uuidString
                var start = 0
                while start < recordIDs.count {
                    let end = min(start + 500, recordIDs.count)
                    let slice = recordIDs[start..<end]
                    let placeholders = Array(repeating: "?", count: slice.count).joined(separator: ",")
                    try execute(
                        "DELETE FROM clipboard_group_members WHERE group_id = ? AND record_id IN (\(placeholders))",
                        bindings: [.text(groupIDText)] + slice.map { .text($0.uuidString) }
                    )
                    start = end
                }
            }
            try recordChange()
        }
        try maybeBackup()
    }

    /// 写入成员关系并刷新分组的更新时间。已在分组里的记录保留原来的加入时间。
    /// 放进收藏夹就意味着收藏：还没收藏的记录同时写上收藏时间。
    private func insertMembership(recordIDs: [UUID], groupID: UUID, date: Date) throws {
        guard !recordIDs.isEmpty else { return }
        let timestamp = date.timeIntervalSince1970
        let groupIDText = groupID.uuidString
        try executeBatch(
            "UPDATE clipboard_records SET favorited_at = ? WHERE id = ? AND favorited_at IS NULL",
            bindingsList: recordIDs.map { [.double(timestamp), .text($0.uuidString)] }
        )
        // 同一批加入的成员按传入顺序排列：越靠前加入时间越新。
        try executeBatch(
            "INSERT INTO clipboard_group_members(group_id, record_id, added_at) "
                + "SELECT ?, id, ? FROM clipboard_records WHERE id = ? "
                + "ON CONFLICT(group_id, record_id) DO NOTHING",
            bindingsList: recordIDs.enumerated().map { offset, recordID in
                let addedAt = timestamp - Double(offset) * 0.000_001
                return [.text(groupIDText), .double(addedAt), .text(recordID.uuidString)]
            }
        )
        try touchGroup(id: groupID, date: date)
    }

    private func touchGroup(id: UUID, date: Date) throws {
        try execute(
            "UPDATE clipboard_groups SET updated_at = MAX(updated_at, ?) WHERE id = ?",
            bindings: [.double(date.timeIntervalSince1970), .text(id.uuidString)]
        )
    }

    private func appendKindCondition(
        _ kind: HistoryQuery.Kind,
        to conditions: inout [String],
        bindings: inout [SQLiteBinding]
    ) {
        switch kind {
        case .all: break
        case .text:
            conditions.append("kind = ?")
            bindings.append(.text(ClipboardHistoryLimitsKind.text.rawValue))
        case .link:
            conditions.append("kind = ?")
            bindings.append(.text(ClipboardHistoryLimitsKind.link.rawValue))
        case .image:
            conditions.append(
                "(kind = ? OR (kind = ? AND \(ClipboardImageFileClassifier.sqliteFileTextImageCondition)))"
            )
            bindings.append(.text(ClipboardHistoryLimitsKind.image.rawValue))
            bindings.append(.text(ClipboardHistoryLimitsKind.file.rawValue))
        case .file:
            conditions.append("kind = ?")
            bindings.append(.text(ClipboardHistoryLimitsKind.file.rawValue))
        case .textAndLink:
            conditions.append("kind IN (?, ?)")
            bindings.append(.text(ClipboardHistoryLimitsKind.text.rawValue))
            bindings.append(.text(ClipboardHistoryLimitsKind.link.rawValue))
        }
    }

    public func saveTodo(_ todo: TodoItem) throws {
        try requireOpen()
        try transaction {
            try upsertTodo(todo)
            try recordChange()
        }
        try maybeBackup()
    }

    public func deleteTodo(id: UUID) throws {
        try requireOpen()
        try transaction {
            try execute("DELETE FROM todos WHERE id = ?", bindings: [.text(id.uuidString)])
            try recordChange()
        }
        try maybeBackup()
    }

    public func saveQRCode(_ qrCode: QRCodeRecord) throws {
        try requireOpen()
        try transaction {
            try upsertQRCode(qrCode)
            try recordChange()
        }
        try maybeBackup()
    }

    public func deleteQRCode(id: UUID) throws {
        try requireOpen()
        try transaction {
            try execute("DELETE FROM qr_codes WHERE id = ?", bindings: [.text(id.uuidString)])
            try recordChange()
        }
        try maybeBackup()
    }

    public func isImagePathReferenced(_ path: String, excluding id: UUID? = nil) throws -> Bool {
        try requireOpen()
        let storedPath = (path as NSString).isAbsolutePath ? URL(fileURLWithPath: path).lastPathComponent : path
        var sql = "SELECT COUNT(*) FROM clipboard_records WHERE image_path IN (?, ?)"
        var bindings: [SQLiteBinding] = [.text(path), .text(storedPath)]
        if let id {
            sql += " AND id <> ?"
            bindings.append(.text(id.uuidString))
        }
        return try queryInt(sql, bindings: bindings) > 0
    }

    public func referencedImagePaths() throws -> Set<String> {
        try requireOpen()
        return Set(try queryRows("SELECT DISTINCT image_path FROM clipboard_records WHERE image_path IS NOT NULL") { row in row.text(at: 0) })
    }

    public func referencedQRCodePaths() throws -> Set<String> {
        try requireOpen()
        return Set(try queryRows("SELECT DISTINCT image_path FROM qr_codes") { row in row.text(at: 0) })
    }

    public func previewCleanup(for limits: ClipboardHistoryLimits) throws -> HistoryCleanupPreview {
        try requireOpen()
        let limits = try limits.validated()
        var preview = try cleanupPlan(for: limits).preview
        preview.revision = try currentChangeCount()
        return preview
    }

    @discardableResult
    public func enforceBudgets(limits: ClipboardHistoryLimits) throws -> HistoryCleanupPreview {
        try requireOpen()
        let limits = try limits.validated()
        var cleanupPlan: CleanupPlan?
        try transaction {
            cleanupPlan = try enforceBudgetsInTransaction(limits: limits)
        }
        guard let cleanupPlan else {
            throw SQLiteDatabaseError.transactionFailed(L("预算清理结果缺失", "Budget cleanup result is missing"))
        }
        removeManagedImageFiles(cleanupPlan.imagePaths)
        try maybeBackup()
        return cleanupPlan.preview
    }

    /// Atomically persists the settings payload and applies any resulting cleanup.  The optional
    /// revision is the value returned by `previewCleanup`; if another write happened meanwhile,
    /// the transaction is rolled back and the caller must preview again.
    @discardableResult
    public func applyHistoryLimits(
        _ settings: AppSettings,
        expectedRevision: Int64? = nil
    ) throws -> HistoryCleanupPreview {
        try requireOpen()
        let validatedLimits = try settings.historyLimits.validated()
        let settingsData = try encoder.encode(PersistentSettings(settings: settings))
        var cleanupPlan: CleanupPlan?
        try transaction {
            if let expectedRevision, try currentChangeCount() != expectedRevision {
                throw HistoryCleanupError.stalePreview
            }
            try execute(
                "INSERT INTO settings(id, payload, updated_at) VALUES(1, ?, ?) "
                    + "ON CONFLICT(id) DO UPDATE SET payload=excluded.payload, updated_at=excluded.updated_at",
                bindings: [.blob(settingsData), .double(Date().timeIntervalSince1970)]
            )
            cleanupPlan = try enforceBudgetsInTransaction(limits: validatedLimits)
            try recordChange()
        }
        guard let cleanupPlan else {
            throw SQLiteDatabaseError.transactionFailed(L("预算清理结果缺失", "Budget cleanup result is missing"))
        }
        removeManagedImageFiles(cleanupPlan.imagePaths)
        var removed = cleanupPlan.preview
        removed.revision = try currentChangeCount()
        try maybeBackup()
        return removed
    }

    public func performMigration(from database: PersistentDatabase) throws -> SQLiteMigrationReport {
        try requireOpen()
        // Normalize managed absolute paths at the storage boundary as well as in the app
        // coordinator.  This keeps the core migration API safe for callers that use the store
        // directly and makes the source/destination digest compare the same representation.
        var sourceDatabase = database
        for index in sourceDatabase.records.indices {
            if let path = sourceDatabase.records[index].imagePath {
                sourceDatabase.records[index].imagePath = normalizeStoredPath(path, under: imageDirectory)
            }
        }
        for index in sourceDatabase.qrCodes.indices {
            sourceDatabase.qrCodes[index].imagePath = normalizeStoredPath(
                sourceDatabase.qrCodes[index].imagePath,
                under: qrCodeDirectory
            )
        }
        if let path = sourceDatabase.settings.collageStyle.backgroundImagePath {
            sourceDatabase.settings.collageStyle.backgroundImagePath = normalizeStoredPath(
                path,
                under: imageDirectory
            )
        }
        let settingsData = try encoder.encode(sourceDatabase.settings)
        let sourceDigest = try migrationDigest(
            records: sourceDatabase.records,
            todos: sourceDatabase.todos,
            qrCodes: sourceDatabase.qrCodes,
            settings: sourceDatabase.settings
        )
        try transaction {
            try execute("DELETE FROM clipboard_records")
            try execute("DELETE FROM todos")
            try execute("DELETE FROM qr_codes")
            try execute("DELETE FROM settings")
            for persistent in sourceDatabase.records { try insertPersistentRecord(persistent) }
            for todo in sourceDatabase.todos { try insertPersistentTodo(todo) }
            for qr in sourceDatabase.qrCodes { try insertPersistentQRCode(qr) }
            try execute(
                "INSERT INTO settings(id, payload, updated_at) VALUES(1, ?, ?)",
                bindings: [.blob(settingsData), .double(Date().timeIntervalSince1970)]
            )
            try metadataSet(key: "change_count", value: "0")
            try metadataSet(key: "migration_source", value: "database.json")
            try execute("PRAGMA user_version = \(Self.schemaVersion)")
            let report = SQLiteMigrationReport(
                recordCount: try queryInt("SELECT COUNT(*) FROM clipboard_records"),
                todoCount: try queryInt("SELECT COUNT(*) FROM todos"),
                qrCodeCount: try queryInt("SELECT COUNT(*) FROM qr_codes"),
                sourceRecordIDs: Set(sourceDatabase.records.map(\.id))
            )
            guard report.recordCount == sourceDatabase.records.count,
                  report.todoCount == sourceDatabase.todos.count,
                  report.qrCodeCount == sourceDatabase.qrCodes.count else {
                throw SQLiteDatabaseError.migrationVerificationFailed(L("逐表数量不一致", "Row counts do not match across tables"))
            }
        }
        try integrityCheck()
        let destinationDigest = try migrationDigestFromSQLite()
        guard destinationDigest == sourceDigest else {
            throw SQLiteDatabaseError.migrationVerificationFailed(L("迁移字段摘要不一致 source=\(sourceDigest) destination=\(destinationDigest)", "Migration digest mismatch source=\(sourceDigest) destination=\(destinationDigest)"))
        }
        return try SQLiteMigrationReport(
            recordCount: queryInt("SELECT COUNT(*) FROM clipboard_records"),
            todoCount: queryInt("SELECT COUNT(*) FROM todos"),
            qrCodeCount: queryInt("SELECT COUNT(*) FROM qr_codes"),
            sourceRecordIDs: Set(sourceDatabase.records.map(\.id)),
            fieldDigest: destinationDigest
        )
    }

    public func integrityCheck() throws {
        let result = try queryText("PRAGMA integrity_check")
        guard result == "ok" else {
            throw SQLiteDatabaseError.migrationVerificationFailed(result)
        }
    }

    public func makeBackup() throws {
        try requireOpen()
        try execute("PRAGMA wal_checkpoint(TRUNCATE)")
        let temporary = backupURL.appendingPathExtension("tmp-\(UUID().uuidString)")
        try? FileManager.default.removeItem(at: temporary)
        try FileManager.default.copyItem(at: databaseURL, to: temporary)
        try setOwnerOnlyPermissions(at: temporary)
        let oldBackup = backupURL.appendingPathExtension("old-\(UUID().uuidString)")
        let hasOldBackup = FileManager.default.fileExists(atPath: backupURL.path)
        if hasOldBackup {
            try FileManager.default.moveItem(at: backupURL, to: oldBackup)
        }
        do {
            try FileManager.default.moveItem(at: temporary, to: backupURL)
            try? FileManager.default.removeItem(at: oldBackup)
        } catch {
            try? FileManager.default.removeItem(at: backupURL)
            if hasOldBackup { try? FileManager.default.moveItem(at: oldBackup, to: backupURL) }
            throw error
        }
        lastBackupDate = Date()
        changesSinceBackup = 0
    }

    public func ensureBackupIfNeeded() throws {
        guard !FileManager.default.fileExists(atPath: backupURL.path) else {
            if !isUsableBackup() {
                try makeBackup()
                return
            }
            if let modified = try? FileManager.default.attributesOfItem(atPath: backupURL.path)[.modificationDate] as? Date,
               Date().timeIntervalSince(modified) < 86_400 {
                lastBackupDate = modified
                changesSinceBackup = 0
                return
            }
            try makeBackup()
            return
        }
        try makeBackup()
    }

    private func isUsableBackup() -> Bool {
        let fm = FileManager.default
        let validationURL = databaseURL.appendingPathExtension("backup-check-\(UUID().uuidString)")
        do {
            try fm.copyItem(at: backupURL, to: validationURL)
            let validator = SQLiteDatabaseStore(
                databaseURL: validationURL,
                imageDirectory: imageDirectory,
                qrCodeDirectory: qrCodeDirectory
            )
            try validator.open()
            try validator.integrityCheck()
            validator.close()
            try? fm.removeItem(at: validationURL)
            try? fm.removeItem(at: URL(fileURLWithPath: validationURL.path + "-wal"))
            try? fm.removeItem(at: URL(fileURLWithPath: validationURL.path + "-shm"))
            return true
        } catch {
            try? fm.removeItem(at: validationURL)
            try? fm.removeItem(at: URL(fileURLWithPath: validationURL.path + "-wal"))
            try? fm.removeItem(at: URL(fileURLWithPath: validationURL.path + "-shm"))
            return false
        }
    }

    // MARK: - Schema and row operations

    private func createSchema() throws {
        try execute("CREATE TABLE IF NOT EXISTS metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL)")
        try execute("CREATE TABLE IF NOT EXISTS settings (id INTEGER PRIMARY KEY CHECK(id = 1), payload BLOB NOT NULL, updated_at REAL NOT NULL)")
        try execute("CREATE TABLE IF NOT EXISTS clipboard_records (id TEXT PRIMARY KEY, kind TEXT NOT NULL, preview TEXT NOT NULL, text TEXT, url_string TEXT, image_path TEXT, source_name TEXT, source_bundle TEXT, content_hash TEXT NOT NULL, created_at REAL NOT NULL, last_used_at REAL, text_bytes INTEGER NOT NULL DEFAULT 0, image_bytes INTEGER NOT NULL DEFAULT 0, search_text TEXT NOT NULL DEFAULT '', favorited_at REAL, ocr_text TEXT, ocr_indexed_at REAL, has_rich_text INTEGER, source_device_id TEXT, source_device_name TEXT)")
        try execute("CREATE INDEX IF NOT EXISTS clipboard_favorite_idx ON clipboard_records(favorited_at DESC, id DESC) WHERE favorited_at IS NOT NULL")
        try execute("CREATE INDEX IF NOT EXISTS clipboard_created_idx ON clipboard_records(created_at DESC, id DESC)")
        try execute("CREATE INDEX IF NOT EXISTS clipboard_kind_created_idx ON clipboard_records(kind, created_at DESC, id DESC)")
        try execute("CREATE INDEX IF NOT EXISTS clipboard_hash_idx ON clipboard_records(content_hash)")
        try execute("CREATE TABLE IF NOT EXISTS todos (id TEXT PRIMARY KEY, title TEXT NOT NULL, detail TEXT NOT NULL, is_completed INTEGER NOT NULL, category_path TEXT NOT NULL, external_link TEXT, priority TEXT NOT NULL, due_date REAL, source_record_id TEXT, created_at REAL NOT NULL)")
        try execute("CREATE INDEX IF NOT EXISTS todos_created_idx ON todos(created_at DESC, id DESC)")
        try execute("CREATE TABLE IF NOT EXISTS qr_codes (id TEXT PRIMARY KEY, content TEXT NOT NULL, image_path TEXT NOT NULL, source_record_id TEXT, created_at REAL NOT NULL)")
        try execute("CREATE INDEX IF NOT EXISTS qr_created_idx ON qr_codes(created_at DESC, id DESC)")
        // 收藏夹（代码里叫 group）只新增表、不改 schemaVersion：老版本打开同一个库会忽略这两张表，不会拒绝打开。
        try execute("CREATE TABLE IF NOT EXISTS clipboard_groups (id TEXT PRIMARY KEY, name TEXT NOT NULL, color_index INTEGER NOT NULL, created_at REAL NOT NULL, updated_at REAL NOT NULL)")
        try execute("CREATE TABLE IF NOT EXISTS clipboard_group_members (group_id TEXT NOT NULL REFERENCES clipboard_groups(id) ON DELETE CASCADE, record_id TEXT NOT NULL REFERENCES clipboard_records(id) ON DELETE CASCADE, added_at REAL NOT NULL, PRIMARY KEY (group_id, record_id))")
        try execute("CREATE INDEX IF NOT EXISTS clipboard_group_members_record_idx ON clipboard_group_members(record_id)")
        if try metadataInt(forKey: "change_count") == nil {
            try metadataSet(key: "change_count", value: "0")
        }
    }

    private func ensureRecordColumn(named column: String, definition: String) throws {
        let existing = try queryRows("PRAGMA table_info(clipboard_records)") { $0.text(at: 1) }
        guard !existing.contains(column) else { return }
        try execute("ALTER TABLE clipboard_records ADD COLUMN \(column) \(definition)")
    }

    private func searchText(for record: ClipboardRecord) -> String {
        let base = record.text ?? record.urlString ?? record.preview
        if let ocrText = record.ocrText, !ocrText.isEmpty {
            return normalizeSearch(base + "\n" + ocrText)
        }
        return normalizeSearch(base)
    }

    private func insertOrReplaceRecord(_ record: ClipboardRecord) throws {
        var storedRecord = record
        if let path = record.imagePath {
            storedRecord.imagePath = normalizeStoredPath(path, under: imageDirectory)
        }
        let textBytes = Int64(storedRecord.text?.utf8.count ?? 0)
        let imageBytes = storedRecord.imagePath.flatMap { fileSize(path: $0, under: imageDirectory) } ?? 0
        let computedSearchText = searchText(for: storedRecord)
        try execute(
            "INSERT INTO clipboard_records(\(Self.recordColumns)) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?) "
                + "ON CONFLICT(id) DO UPDATE SET kind=excluded.kind,preview=excluded.preview,text=excluded.text,url_string=excluded.url_string,image_path=excluded.image_path,source_name=excluded.source_name,source_bundle=excluded.source_bundle,content_hash=excluded.content_hash,created_at=excluded.created_at,last_used_at=excluded.last_used_at,text_bytes=excluded.text_bytes,image_bytes=excluded.image_bytes,search_text=excluded.search_text,favorited_at=excluded.favorited_at,ocr_text=excluded.ocr_text,ocr_indexed_at=excluded.ocr_indexed_at,has_rich_text=excluded.has_rich_text,source_device_id=excluded.source_device_id,source_device_name=excluded.source_device_name",
            bindings: recordBindings(storedRecord, textBytes: textBytes, imageBytes: imageBytes, searchText: computedSearchText)
        )
    }

    private func validateIncomingRecord(
        _ record: ClipboardRecord,
        limits: ClipboardHistoryLimits
    ) throws {
        let textBytes = Int64(record.text?.utf8.count ?? 0)
        guard textBytes <= Int64(limits.maximumTextItemBytes) else {
            throw SQLiteDatabaseError.recordRejected(L("文本超过单条预算", "Text exceeds per-item limit"))
        }
        guard let path = record.imagePath else { return }
        let bytes = fileSize(path: path, under: imageDirectory)
        guard bytes <= limits.maximumImageBytes else {
            throw SQLiteDatabaseError.recordRejected(L("图片超过单张文件预算", "Image exceeds per-file size limit"))
        }
        guard bytes > 0 else { return }
        let resolvedPath: String
        if (path as NSString).isAbsolutePath || imageDirectory == nil {
            resolvedPath = path
        } else {
            resolvedPath = imageDirectory!.appendingPathComponent(path).path
        }
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: resolvedPath) as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber else {
            return
        }
        guard width.int64Value > 0,
              height.int64Value > 0,
              width.int64Value <= Int64.max / height.int64Value else {
            throw SQLiteDatabaseError.recordRejected(L("图片像素信息无效", "Invalid image pixel dimensions"))
        }
        guard width.int64Value * height.int64Value <= limits.maximumImagePixels else {
            throw SQLiteDatabaseError.recordRejected(L("图片超过像素预算", "Image exceeds pixel budget"))
        }
    }

    private func insertPersistentRecord(_ record: PersistentClipboardRecord) throws {
        guard ClipboardKind(rawValue: record.kindRawValue) != nil else {
            throw SQLiteDatabaseError.migrationVerificationFailed(L("记录 \(record.id) 的类型无效", "Invalid kind for record \(record.id)"))
        }
        try insertOrReplaceRecord(record.domainRecord)
    }

    private func insertTodo(_ todo: TodoItem) throws {
        try execute(
            "INSERT INTO todos(id,title,detail,is_completed,category_path,external_link,priority,due_date,source_record_id,created_at) VALUES(?,?,?,?,?,?,?,?,?,?)",
            bindings: [
                .text(todo.id.uuidString), .text(todo.title), .text(todo.detail), .int(todo.isCompleted ? 1 : 0),
                .text(todo.categoryPath), .optionalText(todo.externalLinkString), .text(todo.priority.rawValue),
                .optionalDouble(todo.dueDate?.timeIntervalSince1970), .optionalText(todo.sourceRecordID?.uuidString),
                .double(todo.createdAt.timeIntervalSince1970)
            ]
        )
    }

    private func upsertTodo(_ todo: TodoItem) throws {
        try execute(
            "INSERT INTO todos(id,title,detail,is_completed,category_path,external_link,priority,due_date,source_record_id,created_at) VALUES(?,?,?,?,?,?,?,?,?,?) "
                + "ON CONFLICT(id) DO UPDATE SET title=excluded.title,detail=excluded.detail,is_completed=excluded.is_completed,category_path=excluded.category_path,external_link=excluded.external_link,priority=excluded.priority,due_date=excluded.due_date,source_record_id=excluded.source_record_id,created_at=excluded.created_at",
            bindings: [
                .text(todo.id.uuidString), .text(todo.title), .text(todo.detail), .int(todo.isCompleted ? 1 : 0),
                .text(todo.categoryPath), .optionalText(todo.externalLinkString), .text(todo.priority.rawValue),
                .optionalDouble(todo.dueDate?.timeIntervalSince1970), .optionalText(todo.sourceRecordID?.uuidString),
                .double(todo.createdAt.timeIntervalSince1970)
            ]
        )
    }

    private func insertPersistentTodo(_ todo: PersistentTodoItem) throws {
        guard TodoPriority(rawValue: todo.priorityRawValue) != nil else {
            throw SQLiteDatabaseError.migrationVerificationFailed(L("待办 \(todo.id) 的优先级无效", "Invalid priority for todo \(todo.id)"))
        }
        try insertTodo(todo.domainTodo)
    }

    private func insertQRCode(_ qr: QRCodeRecord) throws {
        let storedPath = normalizeStoredPath(qr.imagePath, under: qrCodeDirectory)
        try execute(
            "INSERT INTO qr_codes(id,content,image_path,source_record_id,created_at) VALUES(?,?,?,?,?)",
            bindings: [
                .text(qr.id.uuidString), .text(qr.content), .text(storedPath),
                .optionalText(qr.sourceRecordID?.uuidString), .double(qr.createdAt.timeIntervalSince1970)
            ]
        )
    }

    private func upsertQRCode(_ qr: QRCodeRecord) throws {
        let storedPath = normalizeStoredPath(qr.imagePath, under: qrCodeDirectory)
        try execute(
            "INSERT INTO qr_codes(id,content,image_path,source_record_id,created_at) VALUES(?,?,?,?,?) "
                + "ON CONFLICT(id) DO UPDATE SET content=excluded.content,image_path=excluded.image_path,source_record_id=excluded.source_record_id,created_at=excluded.created_at",
            bindings: [
                .text(qr.id.uuidString), .text(qr.content), .text(storedPath),
                .optionalText(qr.sourceRecordID?.uuidString), .double(qr.createdAt.timeIntervalSince1970)
            ]
        )
    }

    private func insertPersistentQRCode(_ qr: PersistentQRCodeRecord) throws { try insertQRCode(qr.domainRecord) }

    private struct MigrationCanonical: Codable {
        let records: [PersistentClipboardRecord]
        let todos: [PersistentTodoItem]
        let qrCodes: [PersistentQRCodeRecord]
        let settings: PersistentSettings
    }

    private func migrationDigest(
        records: [PersistentClipboardRecord],
        todos: [PersistentTodoItem],
        qrCodes: [PersistentQRCodeRecord],
        settings: PersistentSettings
    ) throws -> String {
        let canonical = MigrationCanonical(
            records: records.stableSorted { $0.id.uuidString < $1.id.uuidString },
            todos: todos.stableSorted { $0.id.uuidString < $1.id.uuidString },
            qrCodes: qrCodes.stableSorted { $0.id.uuidString < $1.id.uuidString },
            // Legacy JSON may carry stale compatibility fields while representing the same
            // domain settings. Canonicalize them before comparing source and SQLite payloads.
            settings: PersistentSettings(settings: settings.domainSettings)
        )
        let data = try encoder.encode(canonical)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func migrationDigestFromSQLite() throws -> String {
        let records = try fetchRecordRows(
            "SELECT \(Self.recordColumns) FROM clipboard_records",
            bindings: []
        ).map { PersistentClipboardRecord(record: $0.record) }
        let todos = try fetchTodos().map(PersistentTodoItem.init(todo:))
        let qrCodes = try fetchQRCodes().map(PersistentQRCodeRecord.init(record:))
        return try migrationDigest(
            records: records,
            todos: todos,
            qrCodes: qrCodes,
            settings: PersistentSettings(settings: try loadSettings())
        )
    }

    private func fetchTodos() throws -> [TodoItem] {
        try queryRows("SELECT id,title,detail,is_completed,category_path,external_link,priority,due_date,source_record_id,created_at FROM todos ORDER BY created_at DESC, id DESC") { row in
            guard let id = UUID(uuidString: row.text(at: 0)), let priority = TodoPriority(rawValue: row.text(at: 6)) else { throw SQLiteDatabaseError.invalidRow("todo") }
            return TodoItem(id: id, title: row.text(at: 1), detail: row.text(at: 2), isCompleted: row.int(at: 3) != 0, categoryPath: row.text(at: 4), externalLinkString: row.optionalText(at: 5), priority: priority, dueDate: row.optionalDate(at: 7), sourceRecordID: row.optionalText(at: 8).flatMap(UUID.init(uuidString:)), createdAt: row.date(at: 9))
        }
    }

    private func fetchQRCodes() throws -> [QRCodeRecord] {
        try queryRows("SELECT id,content,image_path,source_record_id,created_at FROM qr_codes ORDER BY created_at DESC, id DESC") { row in
            guard let id = UUID(uuidString: row.text(at: 0)) else { throw SQLiteDatabaseError.invalidRow("qr") }
            return QRCodeRecord(id: id, content: row.text(at: 1), imagePath: row.text(at: 2), sourceRecordID: row.optionalText(at: 3).flatMap(UUID.init(uuidString:)), createdAt: row.date(at: 4))
        }
    }

    private struct RecordRow {
        let record: ClipboardRecord
        let searchText: String
    }

    private static func sourceDevice(_ row: SQLiteRow, at index: Int32) -> ClipboardSource.Device? {
        guard let id = row.optionalText(at: index), let name = row.optionalText(at: index + 1) else { return nil }
        return ClipboardSource.Device(id: id, name: name)
    }

    private func fetchRecordRows(_ sql: String, bindings: [SQLiteBinding]) throws -> [RecordRow] {
        try queryRows(sql, bindings: bindings) { row in
            guard let id = UUID(uuidString: row.text(at: 0)), let kind = ClipboardKind(rawValue: row.text(at: 1)) else { throw SQLiteDatabaseError.invalidRow("record") }
            let record = ClipboardRecord(id: id, kind: kind, preview: row.text(at: 2), text: row.optionalText(at: 3), urlString: row.optionalText(at: 4), imagePath: row.optionalText(at: 5), sourceApplicationName: row.optionalText(at: 6), sourceApplicationBundleIdentifier: row.optionalText(at: 7), sourceDevice: Self.sourceDevice(row, at: 18), contentHash: row.text(at: 8), createdAt: row.date(at: 9), lastUsedAt: row.optionalDate(at: 10), favoritedAt: row.optionalDate(at: 14), ocrText: row.optionalText(at: 15), ocrIndexedAt: row.optionalDate(at: 16), hasRichText: row.int64(at: 17) != 0)
            return RecordRow(record: record, searchText: row.text(at: 13))
        }
    }

    private func fetchRecordByHash(_ hash: String) throws -> ClipboardRecord? {
        let rows = try fetchRecordRows("SELECT \(Self.recordColumns) FROM clipboard_records WHERE content_hash = ? ORDER BY created_at DESC, id DESC LIMIT 1", bindings: [.text(hash)])
        return rows.first?.record
    }

    private struct CleanupCandidate {
        let id: String
        let textBytes: Int64
        let imageBytes: Int64
        let imagePath: String?
        let createdAt: Double
        let isFavorite: Bool
        let isGrouped: Bool
    }

    private struct CleanupPlan {
        let ids: [String]
        let imagePaths: [String]
        let preview: HistoryCleanupPreview
    }

    /// Calculates the exact deterministic deletion set in the same order used by enforcement:
    /// retention → record count → text bytes → image bytes.  Only scalar accounting data is
    /// retained, so even a 100,000-row history does not materialize full records for a preview.
    private func cleanupPlan(for limits: ClipboardHistoryLimits) throws -> CleanupPlan {
        let summaryRow = try queryRow(
            "SELECT COUNT(*), COALESCE(SUM(text_bytes), 0), COALESCE(SUM(image_bytes), 0), MIN(created_at) "
                + "FROM clipboard_records WHERE favorited_at IS NULL"
        )
        let nonFavCount = summaryRow.int(at: 0)
        let nonFavTextBytes = summaryRow.int64(at: 1)
        let nonFavImageBytes = summaryRow.int64(at: 2)
        let minCreatedAt = summaryRow.optionalDate(at: 3)?.timeIntervalSince1970
        let retentionOK: Bool
        if limits.retentionDays > 0, let minCreatedAt {
            let cutoff = Date().addingTimeInterval(-TimeInterval(limits.retentionDays) * 86_400).timeIntervalSince1970
            retentionOK = minCreatedAt >= cutoff
        } else {
            retentionOK = true
        }
        if retentionOK,
           nonFavCount <= limits.maximumRecordCount,
           nonFavTextBytes <= limits.maximumTotalTextBytes,
           nonFavImageBytes <= limits.maximumImageDiskBytes {
            return CleanupPlan(ids: [], imagePaths: [], preview: HistoryCleanupPreview())
        }
        let allRecords = try queryRows(
            "SELECT id, text_bytes, image_bytes, image_path, created_at, favorited_at, "
                + "EXISTS (SELECT 1 FROM clipboard_group_members m WHERE m.record_id = clipboard_records.id) "
                + "FROM clipboard_records ORDER BY created_at ASC, id ASC"
        ) { row in
            CleanupCandidate(
                id: row.text(at: 0),
                textBytes: max(0, row.int64(at: 1)),
                imageBytes: max(0, row.int64(at: 2)),
                imagePath: row.optionalText(at: 3).map { normalizeStoredPath($0, under: imageDirectory) },
                createdAt: row.date(at: 4).timeIntervalSince1970,
                isFavorite: row.optionalDate(at: 5) != nil,
                isGrouped: row.int(at: 6) != 0
            )
        }
        // 收藏和分组里的记录不占普通历史配额，文件回收仍以全部记录的引用数为准。
        let candidates = allRecords.filter { !$0.isFavorite && !$0.isGrouped }
        var removedIDs = Set<String>()
        var removed: [CleanupCandidate] = []
        var reasonParts: [String] = []

        func remove(_ candidate: CleanupCandidate, reason: String) {
            guard removedIDs.insert(candidate.id).inserted else { return }
            removed.append(candidate)
            if reasonParts.last != reason { reasonParts.append(reason) }
        }

        if limits.retentionDays > 0 {
            let cutoff = Date().addingTimeInterval(-TimeInterval(limits.retentionDays) * 86_400).timeIntervalSince1970
            for candidate in candidates where candidate.createdAt < cutoff {
                remove(candidate, reason: L("保留时间", "Retention"))
            }
        }

        let countAfterRetention = candidates.count - removed.count
        if countAfterRetention > limits.maximumRecordCount {
            var remaining = countAfterRetention - limits.maximumRecordCount
            for candidate in candidates where remaining > 0 {
                guard !removedIDs.contains(candidate.id) else { continue }
                remove(candidate, reason: L("记录条数", "Record count"))
                remaining -= 1
            }
        }

        var remaining = candidates.filter { !removedIDs.contains($0.id) }
        var textUsage = remaining.reduce(Int64(0)) { $0 + $1.textBytes }
        for candidate in remaining where textUsage > limits.maximumTotalTextBytes {
            guard !removedIDs.contains(candidate.id), candidate.textBytes > 0 else { continue }
            remove(candidate, reason: L("文本总量", "Text total"))
            textUsage -= candidate.textBytes
        }

        var imageUsageByPath: [String: Int64] = [:]
        remaining = candidates.filter { !removedIDs.contains($0.id) }
        for candidate in remaining {
            if let path = candidate.imagePath {
                imageUsageByPath[path] = max(imageUsageByPath[path] ?? 0, candidate.imageBytes)
            }
        }
        var imageUsage = imageUsageByPath.values.reduce(0, +)
        let imageGroups = Dictionary(grouping: remaining.compactMap { candidate -> (String, CleanupCandidate)? in
            guard let path = candidate.imagePath else { return nil }
            return (path, candidate)
        }, by: \.0)
            .map { (path: $0.key, candidates: $0.value.map(\.1).stableSorted {
                if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
                return $0.id < $1.id
            }) }
            .stableSorted {
                guard let left = $0.candidates.first, let right = $1.candidates.first else { return false }
                if left.createdAt != right.createdAt { return left.createdAt < right.createdAt }
                return left.id < right.id
            }
        for group in imageGroups where imageUsage > limits.maximumImageDiskBytes {
            guard let bytes = imageUsageByPath[group.path], bytes > 0 else { continue }
            for candidate in group.candidates where !removedIDs.contains(candidate.id) {
                remove(candidate, reason: L("图片磁盘总量", "Image disk total"))
            }
            imageUsage -= bytes
            imageUsageByPath.removeValue(forKey: group.path)
        }

        var imageBytesByPath: [String: Int64] = [:]
        var imageReferenceCount: [String: Int] = [:]
        for candidate in allRecords {
            if let path = candidate.imagePath {
                imageBytesByPath[path] = max(imageBytesByPath[path] ?? 0, candidate.imageBytes)
                imageReferenceCount[path, default: 0] += 1
            }
        }
        var removedImageReferenceCount: [String: Int] = [:]
        for candidate in removed {
            guard let path = candidate.imagePath else { continue }
            removedImageReferenceCount[path, default: 0] += 1
        }
        let freedImagePaths = Set(removedImageReferenceCount.compactMap { path, count in
            count == imageReferenceCount[path] ? path : nil
        })
        let freedImageBytes = freedImagePaths.reduce(Int64(0)) { $0 + (imageBytesByPath[$1] ?? 0) }
        let preview = HistoryCleanupPreview(
            recordCount: removed.count,
            textBytes: removed.reduce(0) { $0 + $1.textBytes },
            imageBytes: freedImageBytes,
            reason: reasonParts.joined(separator: "、")
        )
        return CleanupPlan(
            ids: removed.map(\.id),
            imagePaths: Array(freedImagePaths),
            preview: preview
        )
    }

    private func enforceBudgetsInTransaction(limits: ClipboardHistoryLimits) throws -> CleanupPlan {
        let plan = try cleanupPlan(for: limits)
        var start = 0
        while start < plan.ids.count {
            let end = min(start + 500, plan.ids.count)
            let slice = plan.ids[start..<end]
            let placeholders = Array(repeating: "?", count: slice.count).joined(separator: ",")
            try execute(
                "DELETE FROM clipboard_records WHERE id IN (\(placeholders))",
                bindings: slice.map(SQLiteBinding.text)
            )
            start = end
        }
        if !plan.ids.isEmpty {
            try recordChange()
        }
        return plan
    }

    private func removeManagedImageFiles(_ paths: [String]) {
        guard let imageDirectory else { return }
        let resolvedRoot = imageDirectory.standardizedFileURL.resolvingSymlinksInPath()
        let prefix = resolvedRoot.path.hasSuffix("/") ? resolvedRoot.path : resolvedRoot.path + "/"
        for storedPath in Set(paths) {
            // If another row acquired the same path before cleanup completed, leave the file.
            guard (try? queryInt(
                "SELECT COUNT(*) FROM clipboard_records WHERE image_path = ?",
                bindings: [.text(storedPath)]
            )) == 0 else { continue }
            let candidate = (storedPath as NSString).isAbsolutePath
                ? URL(fileURLWithPath: storedPath)
                : imageDirectory.appendingPathComponent(storedPath)
            let resolved = candidate.standardizedFileURL.resolvingSymlinksInPath()
            guard resolved.path.hasPrefix(prefix) else { continue }
            try? ClipboardImageStorage.remove(at: resolved)
        }
    }

    private func recordBindings(_ record: ClipboardRecord, textBytes: Int64, imageBytes: Int64, searchText: String) -> [SQLiteBinding] {
        [.text(record.id.uuidString), .text(record.kind.rawValue), .text(record.preview), .optionalText(record.text), .optionalText(record.urlString), .optionalText(record.imagePath), .optionalText(record.sourceApplicationName), .optionalText(record.sourceApplicationBundleIdentifier), .text(record.contentHash), .double(record.createdAt.timeIntervalSince1970), .optionalDouble(record.lastUsedAt?.timeIntervalSince1970), .int64(textBytes), .int64(imageBytes), .text(searchText), .optionalDouble(record.favoritedAt?.timeIntervalSince1970), .optionalText(record.ocrText), .optionalDouble(record.ocrIndexedAt?.timeIntervalSince1970), .int(record.hasRichText ? 1 : 0), .optionalText(record.sourceDevice?.id), .optionalText(record.sourceDevice?.name)]
    }

    private func fileSize(path: String, under root: URL? = nil) -> Int64 {
        let resolvedURL: URL
        if let root {
            let resolvedRoot = root.standardizedFileURL.resolvingSymlinksInPath()
            let candidate = (path as NSString).isAbsolutePath
                ? URL(fileURLWithPath: path)
                : root.appendingPathComponent(path)
            resolvedURL = candidate.standardizedFileURL.resolvingSymlinksInPath()
            let prefix = resolvedRoot.path.hasSuffix("/") ? resolvedRoot.path : resolvedRoot.path + "/"
            guard resolvedURL.path.hasPrefix(prefix) else { return 0 }
        } else {
            resolvedURL = URL(fileURLWithPath: path)
        }
        return ClipboardImageStorage.size(at: resolvedURL)
    }

    private func normalizeStoredPath(_ path: String, under root: URL?) -> String {
        guard let root else { return path }
        let resolvedRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        let resolvedPath = (path as NSString).isAbsolutePath
            ? URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
            : root.appendingPathComponent(path).standardizedFileURL.resolvingSymlinksInPath()
        let prefix = resolvedRoot.path.hasSuffix("/") ? resolvedRoot.path : resolvedRoot.path + "/"
        return resolvedPath.path.hasPrefix(prefix) ? resolvedPath.lastPathComponent : path
    }

    private func normalizeSearch(_ value: String) -> String {
        FuzzySearch.normalize(value).lowercased()
    }

    private func requireOpen() throws { guard database != nil else { throw SQLiteDatabaseError.openFailed(L("数据库尚未打开", "Database is not open")) } }

    private func executeBatch(_ sql: String, bindingsList: [[SQLiteBinding]]) throws {
        guard !bindingsList.isEmpty else { return }
        guard let database else { throw SQLiteDatabaseError.openFailed(L("数据库尚未打开", "Database is not open")) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { throw errorFromDatabase() }
        defer { sqlite3_finalize(statement) }
        for bindings in bindingsList {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
            try bind(bindings, to: statement)
            while true {
                let step = sqlite3_step(statement)
                if step == SQLITE_DONE { break }
                if step == SQLITE_ROW { continue }
                throw errorFromDatabase()
            }
        }
    }

    private func execute(_ sql: String, bindings: [SQLiteBinding] = []) throws {
        guard let database else { throw SQLiteDatabaseError.openFailed(L("数据库尚未打开", "Database is not open")) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { throw errorFromDatabase() }
        defer { sqlite3_finalize(statement) }
        try bind(bindings, to: statement)
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { break }
            if step == SQLITE_ROW { continue }
            throw errorFromDatabase()
        }
    }

    private func queryInt(_ sql: String, bindings: [SQLiteBinding] = []) throws -> Int {
        try queryRow(sql, bindings: bindings).int(at: 0)
    }

    private func queryText(_ sql: String, bindings: [SQLiteBinding] = []) throws -> String {
        try queryRow(sql, bindings: bindings).text(at: 0)
    }

    private func querySingleBlob(_ sql: String) throws -> Data? {
        guard let database else { throw SQLiteDatabaseError.openFailed(L("数据库尚未打开", "Database is not open")) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { throw errorFromDatabase() }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        guard let pointer = sqlite3_column_blob(statement, 0) else { return nil }
        return Data(bytes: pointer, count: Int(sqlite3_column_bytes(statement, 0)))
    }

    private func queryRow(_ sql: String, bindings: [SQLiteBinding] = []) throws -> SQLiteRow {
        let rows = try queryRows(sql, bindings: bindings) { $0 }
        guard let row = rows.first else { throw SQLiteDatabaseError.invalidRow("empty result") }
        return row
    }

    private func queryRows<T>(_ sql: String, bindings: [SQLiteBinding] = [], transform: (SQLiteRow) throws -> T) throws -> [T] {
        guard let database else { throw SQLiteDatabaseError.openFailed(L("数据库尚未打开", "Database is not open")) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { throw errorFromDatabase() }
        defer { sqlite3_finalize(statement) }
        try bind(bindings, to: statement)
        var values: [T] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { break }
            guard result == SQLITE_ROW else { throw errorFromDatabase() }
            values.append(try transform(SQLiteRow(statement: statement!)))
        }
        return values
    }

    /// Streams result rows through the callback instead of retaining a full result array.  This
    /// is used by fuzzy history search so one very large clipboard text cannot be multiplied by
    /// an in-memory scan chunk.
    private func forEachRow(
        _ sql: String,
        bindings: [SQLiteBinding] = [],
        body: (SQLiteRow) throws -> Void
    ) throws {
        guard let database else { throw SQLiteDatabaseError.openFailed(L("数据库尚未打开", "Database is not open")) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else {
            throw errorFromDatabase()
        }
        defer { sqlite3_finalize(statement) }
        try bind(bindings, to: statement)
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { break }
            guard result == SQLITE_ROW, let statement else { throw errorFromDatabase() }
            try body(SQLiteRow(statement: statement))
        }
    }

    private func bind(_ bindings: [SQLiteBinding], to statement: OpaquePointer?) throws {
        for (index, binding) in bindings.enumerated() {
            let position = Int32(index + 1)
            let result: Int32
            switch binding {
            case let .text(value): result = value.withCString { sqlite3_bind_text(statement, position, $0, -1, sqliteTransient) }
            case let .optionalText(value):
                if let value { result = value.withCString { sqlite3_bind_text(statement, position, $0, -1, sqliteTransient) } }
                else { result = sqlite3_bind_null(statement, position) }
            case let .int(value): result = sqlite3_bind_int64(statement, position, sqlite3_int64(value))
            case let .int64(value): result = sqlite3_bind_int64(statement, position, sqlite3_int64(value))
            case let .double(value): result = sqlite3_bind_double(statement, position, value)
            case let .optionalDouble(value): result = value.map { sqlite3_bind_double(statement, position, $0) } ?? sqlite3_bind_null(statement, position)
            case let .blob(value): result = value.withUnsafeBytes { sqlite3_bind_blob(statement, position, $0.baseAddress, Int32(value.count), sqliteTransient) }
            }
            guard result == SQLITE_OK else { throw errorFromDatabase() }
        }
    }

    private func errorFromDatabase() -> SQLiteDatabaseError {
        guard let database else { return .sqlFailed("database unavailable") }
        return .sqlFailed(String(cString: sqlite3_errmsg(database)))
    }

    private func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try execute("COMMIT")
            try? secureDatabaseArtifacts()
            return result
        } catch {
            try? execute("ROLLBACK")
            if let cleanupError = error as? HistoryCleanupError {
                throw cleanupError
            }
            if let databaseError = error as? SQLiteDatabaseError {
                throw databaseError
            }
            throw SQLiteDatabaseError.transactionFailed(error.localizedDescription)
        }
    }

    private func recordChange() throws {
        let next = try currentChangeCount() &+ 1
        try metadataSet(key: "change_count", value: String(next))
        changesSinceBackup += 1
    }

    private func maybeBackup() throws {
        if changesSinceBackup >= 500 || Date().timeIntervalSince(lastBackupDate) >= 86_400 {
            try makeBackup()
        }
    }

    private func metadataInt(forKey key: String) throws -> Int? {
        guard let value = try? currentMetadataValue(forKey: key) else { return nil }
        return Int(value)
    }

    private func currentChangeCount() throws -> Int64 {
        guard let value = try? currentMetadataValue(forKey: "change_count"), let count = Int64(value) else {
            return 0
        }
        return max(0, count)
    }

    private func currentMetadataValue(forKey key: String) throws -> String {
        try queryText("SELECT value FROM metadata WHERE key = ?", bindings: [.text(key)])
    }

    private func metadataSet(key: String, value: String) throws {
        try execute("INSERT INTO metadata(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", bindings: [.text(key), .text(value)])
    }

    private func setOwnerOnlyPermissions(at url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func secureDatabaseArtifacts() throws {
        try setOwnerOnlyPermissions(at: databaseURL)
        for suffix in ["-wal", "-shm"] {
            let sidecar = URL(fileURLWithPath: databaseURL.path + suffix)
            if FileManager.default.fileExists(atPath: sidecar.path) {
                try setOwnerOnlyPermissions(at: sidecar)
            }
        }
    }
}

private enum PastePlusCoreSQLiteKind: String { case text, link, image, file }
private typealias ClipboardHistoryLimitsKind = PastePlusCoreSQLiteKind

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private enum SQLiteBinding {
    case text(String)
    case optionalText(String?)
    case int(Int)
    case int64(Int64)
    case double(Double)
    case optionalDouble(Double?)
    case blob(Data)
}

private struct SQLiteRow {
    private enum Cell {
        case null
        case text(String)
        case integer(Int64)
        case real(Double)
        case blob(Data)
    }

    private let cells: [Cell]

    /// Copy the current result row while its statement is alive.  Returning a wrapper around
    /// the raw statement pointer is unsafe because `queryRows` finalizes the statement before
    /// its result is consumed (and can turn a later column read into a use-after-finalize).
    init(statement: OpaquePointer) {
        let count = Int(sqlite3_column_count(statement))
        cells = (0..<count).map { index in
            let column = Int32(index)
            switch sqlite3_column_type(statement, column) {
            case SQLITE_NULL:
                return .null
            case SQLITE_INTEGER:
                return .integer(sqlite3_column_int64(statement, column))
            case SQLITE_FLOAT:
                return .real(sqlite3_column_double(statement, column))
            case SQLITE_BLOB:
                guard let pointer = sqlite3_column_blob(statement, column) else { return .blob(Data()) }
                return .blob(Data(bytes: pointer, count: Int(sqlite3_column_bytes(statement, column))))
            default:
                guard let pointer = sqlite3_column_text(statement, column) else { return .text("") }
                let length = Int(sqlite3_column_bytes(statement, column))
                return .text(String(decoding: UnsafeBufferPointer(
                    start: pointer, count: length
                ), as: UTF8.self))
            }
        }
    }

    func text(at index: Int32) -> String {
        guard cells.indices.contains(Int(index)) else { return "" }
        switch cells[Int(index)] {
        case let .text(value): return value
        case let .integer(value): return String(value)
        case let .real(value): return String(value)
        case .null, .blob: return ""
        }
    }

    func optionalText(at index: Int32) -> String? {
        guard cells.indices.contains(Int(index)) else { return nil }
        if case .null = cells[Int(index)] { return nil }
        return text(at: index)
    }

    func int(at index: Int32) -> Int {
        Int(int64(at: index))
    }

    func int64(at index: Int32) -> Int64 {
        guard cells.indices.contains(Int(index)) else { return 0 }
        switch cells[Int(index)] {
        case let .integer(value): return value
        case let .real(value): return Int64(value)
        case let .text(value): return Int64(value) ?? 0
        case .null, .blob: return 0
        }
    }

    func date(at index: Int32) -> Date {
        guard cells.indices.contains(Int(index)) else { return .distantPast }
        switch cells[Int(index)] {
        case let .real(value): return Date(timeIntervalSince1970: value)
        case let .integer(value): return Date(timeIntervalSince1970: Double(value))
        case let .text(value): return Date(timeIntervalSince1970: Double(value) ?? 0)
        case .null, .blob: return .distantPast
        }
    }

    func optionalDate(at index: Int32) -> Date? {
        guard cells.indices.contains(Int(index)) else { return nil }
        if case .null = cells[Int(index)] { return nil }
        return date(at: index)
    }
}
