import PastePlusCore
import Foundation

struct PersistenceSnapshot {
    let settings: AppSettings
    let records: [ClipboardRecord]
    let todos: [TodoItem]
    let qrCodes: [QRCodeRecord]
    let usage: HistoryUsage
    let loadState: PersistenceLoadState
    let backendMessage: String?
    let didMigrateFromJSON: Bool
    let hasExistingSettings: Bool
    let hasPersistedSettingsGuidance: Bool

    init(
        settings: AppSettings,
        records: [ClipboardRecord],
        todos: [TodoItem],
        qrCodes: [QRCodeRecord],
        usage: HistoryUsage,
        loadState: PersistenceLoadState,
        backendMessage: String?,
        didMigrateFromJSON: Bool = false,
        hasExistingSettings: Bool = false,
        hasPersistedSettingsGuidance: Bool = false
    ) {
        self.settings = settings
        self.records = records
        self.todos = todos
        self.qrCodes = qrCodes
        self.usage = usage
        self.loadState = loadState
        self.backendMessage = backendMessage
        self.didMigrateFromJSON = didMigrateFromJSON
        self.hasExistingSettings = hasExistingSettings
        self.hasPersistedSettingsGuidance = hasPersistedSettingsGuidance
    }
}

/// Serializes all persistence work and owns the JSON → SQLite cut-over.  JSON remains a fully
/// usable fallback if a migration cannot be completed, so an interrupted first launch never
/// turns a recoverable history into an empty database.
final class DatabasePersistenceCoordinator: @unchecked Sendable {
    private enum Backend {
        case sqlite(SQLiteDatabaseStore)
        case json(JSONDatabaseStore)
    }

    private let queue = DispatchQueue(label: "local.pasteplus.persistence")
    private let databaseURL: URL
    private let sqliteURL: URL
    private let jsonStore: JSONDatabaseStore
    private var backend: Backend?
    private var jsonDatabaseCache: PersistentDatabase?
    /// JSON has no metadata table, so keep a process-local revision for stale-preview checks
    /// while it remains the fallback backend. SQLite uses its durable change_count instead.
    private var jsonRevision: Int64 = 0
    private var lastSavedSettingsGeneration: UInt64 = 0

    init(databaseURL: URL, sqliteURL: URL? = nil) {
        self.databaseURL = databaseURL
        self.sqliteURL = sqliteURL ?? databaseURL.deletingPathExtension().appendingPathExtension("sqlite3")
        jsonStore = JSONDatabaseStore(databaseURL: databaseURL)
    }

    var isUsingSQLite: Bool {
        queue.sync {
            if case .sqlite = backend { return true }
            return false
        }
    }

    func load() -> PersistenceSnapshot {
        queue.sync {
            let hadSQLiteBeforeLoad = FileManager.default.fileExists(atPath: sqliteURL.path)
                || FileManager.default.fileExists(
                    atPath: sqliteURL.deletingPathExtension().appendingPathExtension("sqlite3.bak").path
                )
            do {
                let snapshot = try openBackendAndLoad()
                return snapshot
            } catch {
                // Last-resort JSON read.  Do not manufacture an empty database when both JSON
                // files are unavailable or corrupt.
                let result = jsonStore.loadRecoveringFromBackup()
                if let database = result.database {
                    let jsonIsArchive = hadSQLiteBeforeLoad || jsonMigrationArchiveExists()
                    backend = .json(jsonStore)
                    jsonDatabaseCache = database
                    jsonRevision = 0
                    if jsonIsArchive {
                        // JSON files are migration archives once SQLite has existed.  They remain
                        // readable for recovery, but must not become a writable fallback that
                        // could silently diverge from or overwrite the archive.
                        return snapshot(
                            from: database,
                            state: .corrupt(L("SQLite 数据库不可恢复，已只读加载 JSON 迁移档案。", "SQLite database could not be recovered. Loaded the JSON migration archive in read-only mode.")),
                            message: error.localizedDescription
                        )
                    }
                    return snapshot(from: database, state: result.state, message: error.localizedDescription)
                }
                backend = nil
                return PersistenceSnapshot(
                    settings: AppSettings(),
                    records: [],
                    todos: [],
                    qrCodes: [],
                    usage: HistoryUsage(),
                    loadState: .corrupt(error.localizedDescription),
                    backendMessage: error.localizedDescription
                )
            }
        }
    }

    func fetchHistoryPage(_ query: HistoryQuery) async throws -> HistoryPage {
        let cancellation = PersistenceCancellationToken()
        return try await withTaskCancellationHandler {
            try await onQueue { [self, cancellation] in
                guard !cancellation.isCancelled else { throw CancellationError() }
                guard let backend else { throw SQLiteDatabaseError.openFailed(L("持久化尚未初始化", "Persistence is not initialized")) }
                switch backend {
                case let .sqlite(store):
                    var page = try store.fetchHistoryPage(
                        query,
                        isCancelled: { cancellation.isCancelled }
                    )
                    page.records = page.records.map(resolveSQLiteRecordPaths)
                    return page
                case let .json(store):
                    let database = try currentJSON(store)
                    let filtered = database.records.lazy.filter { persistent in
                        let kind = ClipboardKind(rawValue: persistent.kindRawValue) ?? .text
                        guard !query.favoritesOnly || persistent.favoritedAt != nil else { return false }
                        return switch query.kind {
                        case .all: true
                        case .text: kind == .text
                        case .link: kind == .link
                        case .image: ClipboardImageFileClassifier.matchesImageCategory(kind: kind, text: persistent.text)
                        case .file: kind == .file
                        case .textAndLink: kind == .text || kind == .link
                        }
                    }.stableSorted {
                        let left = query.favoritesOnly ? ($0.favoritedAt ?? .distantPast) : $0.createdAt
                        let right = query.favoritesOnly ? ($1.favoritedAt ?? .distantPast) : $1.createdAt
                        if left != right { return left > right }
                        return $0.id.uuidString > $1.id.uuidString
                    }
                    var records: [ClipboardRecord] = []
                    records.reserveCapacity(filtered.count)
                    for persistent in filtered {
                        if cancellation.isCancelled { throw CancellationError() }
                        records.append(persistent.domainRecord)
                    }
                    let searched = FuzzySearch.filter(records, query: query.query)
                    let requestedOffset = query.cursor?.matchedOffset ?? query.offset
                    let start = min(requestedOffset, searched.count)
                    let end = min(start + query.limit, searched.count)
                    let pageRecords = searched[start..<end].map { record in
                        var resolved = record
                        if let path = record.imagePath {
                            resolved.imagePath = resolveStoredPath(path, under: AppPaths.imagesDirectory)
                        }
                        return resolved
                    }
                    let hasMore = end < searched.count
                    let nextCursor = hasMore ? pageRecords.last.map {
                        HistoryCursor(createdAt: $0.createdAt, recordID: $0.id, matchedOffset: end, favoritedAt: $0.favoritedAt)
                    } : nil
                    return HistoryPage(
                        records: pageRecords,
                        hasMore: hasMore,
                        totalCount: searched.count,
                        query: query,
                        nextCursor: nextCursor
                    )
                }
            }
        } onCancel: {
            cancellation.cancel()
        }
    }

    func ensureBackupIfNeededAsync() async {
        try? await onQueue { [self] in
            if case let .sqlite(store) = backend {
                try store.ensureBackupIfNeeded()
            }
        }
    }

    func fetchUsage() async throws -> HistoryUsage {
        try await onQueue { [self] in
            guard let backend else { throw SQLiteDatabaseError.openFailed(L("持久化尚未初始化", "Persistence is not initialized")) }
            switch backend {
            case let .sqlite(store): return try store.fetchUsage()
            case let .json(store):
                let database = try currentJSON(store)
                let records = database.records.map { persistent in
                    var record = persistent.domainRecord
                    if let path = persistent.imagePath {
                        record.imagePath = resolveStoredPath(path, under: AppPaths.imagesDirectory)
                    }
                    return record
                }
                return HistoryUsage(
                    recordCount: records.count,
                    textBytes: records.reduce(0) { $0 + Int64($1.text?.utf8.count ?? 0) },
                    imageBytes: imageDiskUsage(records),
                    imageRecordCount: records.filter { $0.kind == .image }.count
                )
            }
        }
    }

    func saveSettings(_ settings: AppSettings, generation: UInt64 = 0) throws {
        try queue.sync {
            try saveSettingsOnQueue(settings, generation: generation)
        }
    }

    func saveSettingsAsync(_ settings: AppSettings, generation: UInt64 = 0) async throws {
        try await onQueue { [self] in
            try saveSettingsOnQueue(settings, generation: generation)
        }
    }

    private func saveSettingsOnQueue(_ settings: AppSettings, generation: UInt64) throws {
        if generation > 0 {
            guard generation >= lastSavedSettingsGeneration else { return }
            lastSavedSettingsGeneration = generation
        }
        guard let backend else { throw SQLiteDatabaseError.openFailed(L("持久化尚未初始化", "Persistence is not initialized")) }
        switch backend {
        case let .sqlite(store): try store.saveSettings(normalizedSettingsForSQLite(settings))
        case let .json(store):
            var database = try currentJSON(store)
            database.settings = PersistentSettings(settings: normalizedSettingsForSQLite(settings))
            try store.save(database)
            jsonDatabaseCache = database
            jsonRevision &+= 1
        }
    }

    func upsertRecord(
        _ record: ClipboardRecord,
        limits: ClipboardHistoryLimits,
        addingToGroup groupID: UUID? = nil
    ) async throws -> SQLiteDatabaseStore.RecordUpsertResult {
        try await onQueue { [self] in
            guard let backend else { throw SQLiteDatabaseError.openFailed(L("持久化尚未初始化", "Persistence is not initialized")) }
            switch backend {
            case let .sqlite(store):
                var stored = record
                if let path = record.imagePath {
                    stored.imagePath = normalizeManagedPath(path, under: AppPaths.imagesDirectory)
                }
                var result = try store.upsertRecordReturningResult(stored, limits: limits, addingToGroup: groupID)
                result.record = resolveSQLiteRecordPaths(result.record)
                result.persistedRecord = result.persistedRecord.map(resolveSQLiteRecordPaths)
                return result
            case let .json(store):
                var database = try currentJSON(store)
                var records = database.records.map { persistent in
                    var record = persistent.domainRecord
                    if let path = persistent.imagePath {
                        record.imagePath = resolveStoredPath(path, under: AppPaths.imagesDirectory)
                    }
                    return record
                }
                let result = ClipboardHistoryBudget.upsert(record, in: &records, limits: limits)
                database.records = records.map(normalizedPersistentRecord)
                try store.save(database)
                jsonDatabaseCache = database
                jsonRevision &+= 1
                removeEvictedManagedImages(result.evictedRecords, remaining: records)
                let preview = HistoryCleanupPreview(recordCount: result.evictedRecords.count, reason: result.evictedRecords.isEmpty ? "" : L("记录预算", "Record budget"))
                let survived = !result.evictedRecords.contains(where: { $0.id == result.committedRecord.id })
                return SQLiteDatabaseStore.RecordUpsertResult(
                    record: result.committedRecord,
                    persistedRecord: survived ? result.committedRecord : nil,
                    cleanup: preview
                )
            }
        }
    }

    /// 按主键同步读取单条记录，供贴图右键菜单即时读取最新收藏状态与路径。
    func fetchRecord(id: UUID) -> ClipboardRecord? {
        queue.sync { fetchRecordOnQueue(id: id) }
    }

    /// 后台任务用：在持久化队列上读取，不阻塞主线程等队列。
    func fetchRecordAsync(id: UUID) async -> ClipboardRecord? {
        (try? await onQueue { [self] in fetchRecordOnQueue(id: id) }) ?? nil
    }

    private func fetchRecordOnQueue(id: UUID) -> ClipboardRecord? {
        guard let backend else { return nil }
        switch backend {
        case let .sqlite(store):
            return (try? store.fetchRecord(id: id)).map(resolveSQLiteRecordPaths)
        case let .json(store):
            guard let database = try? currentJSON(store),
                  let persistent = database.records.first(where: { $0.id == id }) else {
                return nil
            }
            var record = persistent.domainRecord
            if let path = persistent.imagePath {
                record.imagePath = resolveStoredPath(path, under: AppPaths.imagesDirectory)
            }
            return record
        }
    }

    func updateLastUsedAsync(id: UUID, date: Date, preserveOrder: Bool = false) async throws {
        try await onQueue { [self] in
            guard let backend else { throw SQLiteDatabaseError.openFailed(L("持久化尚未初始化", "Persistence is not initialized")) }
            switch backend {
            case let .sqlite(store): try store.updateLastUsed(id: id, date: date, preserveOrder: preserveOrder)
            case let .json(store):
                var database = try currentJSON(store)
                if let index = database.records.firstIndex(where: { $0.id == id }) {
                    if preserveOrder {
                        // 保持列表位置与原始创建时间，只记下最近使用时间。
                        database.records[index].lastUsedAt = date
                    } else {
                        var record = database.records.remove(at: index)
                        record.createdAt = date
                        record.lastUsedAt = date
                        database.records.insert(record, at: 0)
                    }
                    try store.save(database)
                    jsonDatabaseCache = database
                    jsonRevision &+= 1
                }
            }
        }
    }

    func fetchUnindexedImageRecords(limit: Int) async throws -> [ClipboardRecord] {
        try await onQueue { [self] in
            guard let backend else { return [] }
            switch backend {
            case let .sqlite(store):
                return try store.fetchUnindexedImageRecords(limit: limit).map(resolveSQLiteRecordPaths)
            case let .json(store):
                let database = try currentJSON(store)
                let candidates: [ClipboardRecord] = database.records.compactMap { persistent in
                    let domain = persistent.domainRecord
                    guard domain.kind == .image, domain.ocrIndexedAt == nil, domain.imagePath != nil else {
                        return nil
                    }
                    return domain
                }
                let sorted = candidates.stableSorted { $0.createdAt > $1.createdAt }
                return sorted.prefix(max(1, limit)).map { record in
                    var resolved = record
                    if let path = record.imagePath {
                        resolved.imagePath = resolveStoredPath(path, under: AppPaths.imagesDirectory)
                    }
                    return resolved
                }
            }
        }
    }

    func updateImageOCRText(id: UUID, ocrText: String?, indexedAt: Date) async throws {
        try await onQueue { [self] in
            guard let backend else { throw SQLiteDatabaseError.openFailed(L("持久化尚未初始化", "Persistence is not initialized")) }
            switch backend {
            case let .sqlite(store):
                try store.updateImageOCRText(id: id, ocrText: ocrText, indexedAt: indexedAt)
            case let .json(store):
                var database = try currentJSON(store)
                guard let index = database.records.firstIndex(where: { $0.id == id }) else { return }
                let trimmed = ocrText?.trimmingCharacters(in: .whitespacesAndNewlines)
                database.records[index].ocrText = (trimmed?.isEmpty == false) ? trimmed : ""
                database.records[index].ocrIndexedAt = indexedAt
                try store.save(database)
                jsonDatabaseCache = database
                jsonRevision &+= 1
            }
        }
    }

    /// 在串行持久化队列中更新收藏，不读取面板的局部记录集。
    func setFavorite(id: UUID, date: Date?) async throws {
        try await onQueue { [self] in
            guard let backend else { throw SQLiteDatabaseError.openFailed(L("持久化尚未初始化", "Persistence is not initialized")) }
            switch backend {
            case let .sqlite(store):
                try store.setFavorite(id: id, date: date)
            case let .json(store):
                var database = try currentJSON(store)
                guard let index = database.records.firstIndex(where: { $0.id == id }) else {
                    throw SQLiteDatabaseError.invalidRow(L("记录已被删除", "Record has been deleted"))
                }
                database.records[index].favoritedAt = date
                try store.save(database)
                jsonDatabaseCache = database
                jsonRevision &+= 1
            }
        }
    }

    func deleteRecord(id: UUID) throws {
        try queue.sync {
            guard let backend else { throw SQLiteDatabaseError.openFailed(L("持久化尚未初始化", "Persistence is not initialized")) }
            switch backend {
            case let .sqlite(store): try store.deleteRecord(id: id)
            case let .json(store):
                var database = try currentJSON(store)
                database.records.removeAll { $0.id == id }
                try store.save(database)
                jsonDatabaseCache = database
                jsonRevision &+= 1
            }
        }
    }

    /// 按分类批量删除历史（可选保留收藏），两种后端都只回收不再被引用的图片。
    func deleteRecords(_ deletion: HistoryDeletion) async throws -> Int {
        try await onQueue { [self] in
            guard let backend else { throw SQLiteDatabaseError.openFailed(L("持久化尚未初始化", "Persistence is not initialized")) }
            switch backend {
            case let .sqlite(store):
                return try store.deleteRecords(deletion)
            case let .json(store):
                var database = try currentJSON(store)
                let records = database.records.map { persistent in
                    var record = persistent.domainRecord
                    if let path = persistent.imagePath {
                        record.imagePath = resolveStoredPath(path, under: AppPaths.imagesDirectory)
                    }
                    return record
                }
                let removed = records.filter { deletion.matches($0) }
                let remaining = records.filter { !deletion.matches($0) }
                guard !removed.isEmpty else { return 0 }
                database.records = remaining.map(normalizedPersistentRecord)
                try store.save(database)
                jsonDatabaseCache = database
                jsonRevision &+= 1
                removeEvictedManagedImages(removed, remaining: remaining)
                return removed.count
            }
        }
    }

    func deletionCount(_ deletion: HistoryDeletion) async throws -> Int {
        try await onQueue { [self] in
            guard let backend else { throw SQLiteDatabaseError.openFailed(L("持久化尚未初始化", "Persistence is not initialized")) }
            switch backend {
            case let .sqlite(store):
                return try store.deletionCount(deletion)
            case let .json(store):
                return try currentJSON(store).records.map(\.domainRecord).filter { deletion.matches($0) }.count
            }
        }
    }

    // MARK: - Groups

    /// 收藏夹只在 SQLite 后端可用；JSON 只读兜底时读取为空，写入直接报错。
    private func groupStore() throws -> SQLiteDatabaseStore? {
        guard let backend else { throw SQLiteDatabaseError.openFailed(L("持久化尚未初始化", "Persistence is not initialized")) }
        if case let .sqlite(store) = backend { return store }
        return nil
    }

    private func requireGroupStore() throws -> SQLiteDatabaseStore {
        guard let store = try groupStore() else {
            throw SQLiteDatabaseError.transactionFailed(L("数据库处于兜底模式，暂时不能使用收藏夹", "Collections are unavailable in fallback database mode"))
        }
        return store
    }

    func fetchGroups() async throws -> (groups: [ClipboardGroupSummary], membership: [UUID: [UUID]]) {
        try await onQueue { [self] in
            guard let store = try groupStore() else { return ([], [:]) }
            let groups = try store.fetchGroups().map { summary in
                var summary = summary
                summary.previewRecords = summary.previewRecords.map(resolveSQLiteRecordPaths)
                return summary
            }
            return (groups, try store.fetchGroupMembershipIndex())
        }
    }

    func fetchGroupMembers(groupID: UUID, limit: Int) async throws -> [ClipboardRecord] {
        try await onQueue { [self] in
            guard let store = try groupStore() else { return [] }
            return try store.fetchGroupMembers(groupID: groupID, limit: limit).map(resolveSQLiteRecordPaths)
        }
    }

    func fetchAllGroupMembers(groupID: UUID) async throws -> [ClipboardRecord] {
        try await onQueue { [self] in
            try requireGroupStore().fetchAllGroupMembers(groupID: groupID).map(resolveSQLiteRecordPaths)
        }
    }

    func createGroup(_ group: ClipboardGroup, recordIDs: [UUID]) async throws {
        try await onQueue { [self] in try requireGroupStore().createGroup(group, recordIDs: recordIDs) }
    }

    func updateGroup(id: UUID, name: String?, colorIndex: Int?) async throws {
        try await onQueue { [self] in try requireGroupStore().updateGroup(id: id, name: name, colorIndex: colorIndex) }
    }

    func deleteGroup(id: UUID) async throws {
        try await onQueue { [self] in try requireGroupStore().deleteGroup(id: id) }
    }

    func setGroupMembership(recordIDs: [UUID], groupID: UUID, isMember: Bool) async throws {
        try await onQueue { [self] in
            try requireGroupStore().setGroupMembership(recordIDs: recordIDs, groupID: groupID, isMember: isMember)
        }
    }

    func saveTodo(_ todo: TodoItem) throws {
        try queue.sync {
            guard let backend else { throw SQLiteDatabaseError.openFailed(L("持久化尚未初始化", "Persistence is not initialized")) }
            switch backend {
            case let .sqlite(store):
                try store.saveTodo(todo)
            case let .json(store):
                var database = try currentJSON(store)
                let persistent = PersistentTodoItem(todo: todo)
                if let index = database.todos.firstIndex(where: { $0.id == todo.id }) {
                    database.todos[index] = persistent
                } else {
                    database.todos.append(persistent)
                }
                try store.save(database)
                jsonDatabaseCache = database
                jsonRevision &+= 1
            }
        }
    }

    func deleteTodo(id: UUID) throws {
        try queue.sync {
            guard let backend else { throw SQLiteDatabaseError.openFailed(L("持久化尚未初始化", "Persistence is not initialized")) }
            switch backend {
            case let .sqlite(store):
                try store.deleteTodo(id: id)
            case let .json(store):
                var database = try currentJSON(store)
                database.todos.removeAll { $0.id == id }
                try store.save(database)
                jsonDatabaseCache = database
                jsonRevision &+= 1
            }
        }
    }

    func saveQRCode(_ qrCode: QRCodeRecord) throws {
        try queue.sync {
            guard let backend else { throw SQLiteDatabaseError.openFailed(L("持久化尚未初始化", "Persistence is not initialized")) }
            switch backend {
            case let .sqlite(store):
                try store.saveQRCode(normalizedQRCodeForSQLite(qrCode))
            case let .json(store):
                var database = try currentJSON(store)
                let persistent = PersistentQRCodeRecord(record: normalizedQRCodeForSQLite(qrCode))
                if let index = database.qrCodes.firstIndex(where: { $0.id == qrCode.id }) {
                    database.qrCodes[index] = persistent
                } else {
                    database.qrCodes.append(persistent)
                }
                try store.save(database)
                jsonDatabaseCache = database
                jsonRevision &+= 1
            }
        }
    }

    func deleteQRCode(id: UUID) throws {
        try queue.sync {
            guard let backend else { throw SQLiteDatabaseError.openFailed(L("持久化尚未初始化", "Persistence is not initialized")) }
            switch backend {
            case let .sqlite(store):
                try store.deleteQRCode(id: id)
            case let .json(store):
                var database = try currentJSON(store)
                database.qrCodes.removeAll { $0.id == id }
                try store.save(database)
                jsonDatabaseCache = database
                jsonRevision &+= 1
            }
        }
    }

    func isImagePathReferenced(_ path: String, excluding id: UUID? = nil) throws -> Bool {
        try queue.sync {
            guard let backend else { throw SQLiteDatabaseError.openFailed(L("持久化尚未初始化", "Persistence is not initialized")) }
            switch backend {
            case let .sqlite(store):
                return try store.isImagePathReferenced(path, excluding: id)
            case let .json(store):
                let database = try currentJSON(store)
                let normalized = URL(fileURLWithPath: resolveStoredPath(path, under: AppPaths.imagesDirectory)).standardizedFileURL.path
                return database.records.contains { persistent in
                    guard persistent.id != id, let stored = persistent.imagePath else { return false }
                    return URL(fileURLWithPath: resolveStoredPath(stored, under: AppPaths.imagesDirectory)).standardizedFileURL.path == normalized
                }
            }
        }
    }

    func referencedManagedResourcePaths() throws -> (images: Set<String>, qrCodes: Set<String>) {
        try queue.sync {
            guard let backend else { throw SQLiteDatabaseError.openFailed(L("持久化尚未初始化", "Persistence is not initialized")) }
            switch backend {
            case let .sqlite(store):
                let imagePaths = try store.referencedImagePaths().map {
                    resolveStoredPath($0, under: AppPaths.imagesDirectory)
                }
                let qrPaths = try store.referencedQRCodePaths().map {
                    resolveStoredPath($0, under: AppPaths.qrCodesDirectory)
                }
                return (Set(imagePaths), Set(qrPaths))
            case let .json(store):
                let database = try currentJSON(store)
                let images = database.records.compactMap { $0.imagePath }.map {
                    resolveStoredPath($0, under: AppPaths.imagesDirectory)
                }
                let qrCodes = database.qrCodes.map(\.imagePath).map {
                    resolveStoredPath($0, under: AppPaths.qrCodesDirectory)
                }
                return (Set(images), Set(qrCodes))
            }
        }
    }

    func previewCleanup(limits: ClipboardHistoryLimits) async throws -> HistoryCleanupPreview {
        try await onQueue { [self] in
            guard let backend else { throw SQLiteDatabaseError.openFailed(L("持久化尚未初始化", "Persistence is not initialized")) }
            switch backend {
            case let .sqlite(store): return try store.previewCleanup(for: limits)
            case let .json(store):
                let database = try currentJSON(store)
                let records = database.records.map { persistent in
                    var record = persistent.domainRecord
                    if let path = persistent.imagePath {
                        record.imagePath = resolveStoredPath(path, under: AppPaths.imagesDirectory)
                    }
                    return record
                }.stableSorted {
                    if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
                    return $0.id.uuidString < $1.id.uuidString
                }
                var result = ClipboardHistoryBudget.cleanupPreview(records: records, limits: limits)
                result.revision = jsonRevision
                return result
            }
        }
    }

    func applyHistoryLimits(
        _ settings: AppSettings,
        expectedRevision: Int64?
    ) async throws -> HistoryCleanupPreview {
        try await onQueue { [self] in
            guard let backend else { throw SQLiteDatabaseError.openFailed(L("持久化尚未初始化", "Persistence is not initialized")) }
            switch backend {
            case let .sqlite(store):
                return try store.applyHistoryLimits(
                    normalizedSettingsForSQLite(settings),
                    expectedRevision: expectedRevision
                )
            case let .json(store):
                if let expectedRevision, expectedRevision != jsonRevision {
                    throw HistoryCleanupError.stalePreview
                }
                var database = try currentJSON(store)
                var records = database.records.map { persistent in
                    var record = persistent.domainRecord
                    if let path = persistent.imagePath {
                        record.imagePath = resolveStoredPath(path, under: AppPaths.imagesDirectory)
                    }
                    return record
                }
                let removed = ClipboardHistoryBudget.trim(&records, limits: settings.historyLimits)
                database.records = records.map(normalizedPersistentRecord)
                database.settings = PersistentSettings(settings: normalizedSettingsForSQLite(settings))
                try store.save(database)
                jsonDatabaseCache = database
                jsonRevision &+= 1
                removeEvictedManagedImages(removed, remaining: records)
                return HistoryCleanupPreview(recordCount: removed.count, reason: removed.isEmpty ? "" : L("记录预算", "Record budget"), revision: jsonRevision)
            }
        }
    }

    func verifyCounts(records: Int, todos: Int, qrCodes: Int) throws -> Bool {
        try queue.sync {
            guard let backend else { throw SQLiteDatabaseError.openFailed(L("持久化尚未初始化", "Persistence is not initialized")) }
            switch backend {
            case let .sqlite(store):
                let loaded = try store.load(page: HistoryQuery(limit: 1))
                return loaded.usage.recordCount == records
                    && loaded.todos.count == todos
                    && loaded.qrCodes.count == qrCodes
            case let .json(store):
                let database = try currentJSON(store)
                return database.records.count == records
                    && database.todos.count == todos
                    && database.qrCodes.count == qrCodes
            }
        }
    }

    func forceClose() {
        queue.sync {
            if case let .sqlite(store) = backend { store.close() }
            backend = nil
        }
    }

    func enforceBudgets(limits: ClipboardHistoryLimits) async throws -> HistoryCleanupPreview {
        try await onQueue { [self] in
            guard let backend else { throw SQLiteDatabaseError.openFailed(L("持久化尚未初始化", "Persistence is not initialized")) }
            switch backend {
            case let .sqlite(store): return try store.enforceBudgets(limits: limits)
            case let .json(store):
                var database = try currentJSON(store)
                var records = database.records.map { persistent in
                    var record = persistent.domainRecord
                    if let path = persistent.imagePath {
                        record.imagePath = resolveStoredPath(path, under: AppPaths.imagesDirectory)
                    }
                    return record
                }
                let removed = ClipboardHistoryBudget.trim(&records, limits: limits)
                database.records = records.map(normalizedPersistentRecord)
                try store.save(database)
                jsonDatabaseCache = database
                jsonRevision &+= 1
                removeEvictedManagedImages(removed, remaining: records)
                return HistoryCleanupPreview(recordCount: removed.count, reason: removed.isEmpty ? "" : L("记录预算", "Record budget"))
            }
        }
    }

    func makeBackup() throws {
        try queue.sync {
            if case let .sqlite(store) = backend { try store.makeBackup() }
        }
    }

    // MARK: - Backend setup

    private func openBackendAndLoad() throws -> PersistenceSnapshot {
        if FileManager.default.fileExists(atPath: sqliteURL.path) {
            let store = SQLiteDatabaseStore(
                databaseURL: sqliteURL,
                imageDirectory: AppPaths.imagesDirectory,
                qrCodeDirectory: AppPaths.qrCodesDirectory
            )
            do {
                try store.open()
                try store.integrityCheck()
                backend = .sqlite(store)
                let loaded = try store.load(page: HistoryQuery(limit: AppState.historyPageSize))
                return PersistenceSnapshot(
                    settings: resolveSQLiteSettings(loaded.settings),
                    records: loaded.historyPage.records.map(resolveSQLiteRecordPaths),
                    todos: loaded.todos,
                    qrCodes: loaded.qrCodes.map(resolveSQLiteQRCodePaths),
                    usage: loaded.usage,
                    loadState: .loaded,
                    backendMessage: nil,
                    hasExistingSettings: loaded.hasExistingSettings,
                    hasPersistedSettingsGuidance: loaded.hasPersistedSettingsGuidance
                )
            } catch {
                store.close()
                if (try? recoverSQLiteFromBackup()) == true {
                    let recovered = SQLiteDatabaseStore(
                        databaseURL: sqliteURL,
                        imageDirectory: AppPaths.imagesDirectory,
                        qrCodeDirectory: AppPaths.qrCodesDirectory
                    )
                    try recovered.open()
                    try recovered.integrityCheck()
                    backend = .sqlite(recovered)
                    let loaded = try recovered.load()
                    return PersistenceSnapshot(
                        settings: resolveSQLiteSettings(loaded.settings),
                        records: loaded.historyPage.records.map(resolveSQLiteRecordPaths),
                        todos: loaded.todos,
                        qrCodes: loaded.qrCodes.map(resolveSQLiteQRCodePaths),
                        usage: loaded.usage,
                        loadState: .recoveredFromBackup,
                        backendMessage: L("SQLite 主库异常，已从备份恢复。", "Primary SQLite database was corrupted and restored from backup."),
                        hasExistingSettings: loaded.hasExistingSettings,
                        hasPersistedSettingsGuidance: loaded.hasPersistedSettingsGuidance
                    )
                }
                quarantineSQLiteArtifacts()
                throw error
            }
        }

        let jsonResult = jsonStore.loadRecoveringFromBackup()
        guard let database = jsonResult.database else {
            backend = nil
            jsonDatabaseCache = nil
            return PersistenceSnapshot(settings: AppSettings(), records: [], todos: [], qrCodes: [], usage: HistoryUsage(), loadState: jsonResult.state, backendMessage: L("JSON 数据库不可恢复，已禁止自动写入。", "JSON database could not be recovered. Automatic writes have been disabled."))
        }
        if jsonMigrationArchiveExists() {
            // SQLite existed after this archive was created.  Re-importing it after an
            // unrecoverable SQLite failure could silently discard every later change, so expose
            // the archive read-only and require explicit recovery instead.
            backend = .json(jsonStore)
            jsonDatabaseCache = database
            jsonRevision = 0
            return snapshot(
                from: database,
                state: .corrupt(L("SQLite 数据库不可恢复，JSON 迁移档案已只读加载。", "SQLite database could not be recovered. Loaded the JSON migration archive in read-only mode.")),
                message: L("SQLite 数据库及备份不可恢复；为避免回退到过期 JSON 导致数据丢失，当前已进入写入保护。", "SQLite database and backup could not be recovered. Write protection is enabled to avoid overwriting newer data with stale JSON.")
            )
        }
        if case .corrupt = jsonResult.state {
            // A recoverable backup that could not be quarantined is still protected.  Never
            // create a new writable SQLite copy while the original source is ambiguous.
            backend = nil
            jsonDatabaseCache = database
            jsonRevision = 0
            return snapshot(from: database, state: jsonResult.state, message: L("JSON 数据库损坏且无法安全隔离，已禁止迁移和写入。", "JSON database is corrupted and could not be quarantined. Migration and writes are disabled."))
        }

        // No SQLite yet: import into a sibling temporary file, verify it, then atomically install.
        var databaseForMigration = database
        if SupportPathMigration.migrateStoredPaths(in: &databaseForMigration) {
            // The JSON source stays untouched; migrated paths are written only to SQLite.
        }
        normalizeManagedPathsForSQLite(in: &databaseForMigration)
        let temporaryURL = sqliteURL.appendingPathExtension("migrating-\(UUID().uuidString)")
        let temporaryStore = SQLiteDatabaseStore(
            databaseURL: temporaryURL,
            imageDirectory: AppPaths.imagesDirectory,
            qrCodeDirectory: AppPaths.qrCodesDirectory
        )
        let temporaryBackupURL = temporaryStore.backupURL
        var installedSQLite = false
        do {
            try validateMigrationResources(in: databaseForMigration)
            try temporaryStore.open()
            let report = try temporaryStore.performMigration(from: databaseForMigration)
            guard report.recordCount == databaseForMigration.records.count,
                  report.todoCount == databaseForMigration.todos.count,
                  report.qrCodeCount == databaseForMigration.qrCodes.count,
                  report.sourceRecordIDs == Set(databaseForMigration.records.map(\.id)) else {
                throw SQLiteDatabaseError.migrationVerificationFailed(L("源记录 ID 校验不一致", "Source record IDs do not match"))
            }
            try temporaryStore.makeBackup()
            temporaryStore.close()
            try archiveJSONAfterMigration()
            try installMigratedSQLite(from: temporaryURL)
            installedSQLite = true
            // Keep the verified backup next to the final database as the first recoverable
            // SQLite snapshot.  It is moved only after the main file has been installed.
            let finalBackupURL = sqliteURL.deletingPathExtension().appendingPathExtension("sqlite3.bak")
            if FileManager.default.fileExists(atPath: finalBackupURL.path) {
                try FileManager.default.removeItem(at: finalBackupURL)
            }
            if FileManager.default.fileExists(atPath: temporaryBackupURL.path) {
                try FileManager.default.moveItem(at: temporaryBackupURL, to: finalBackupURL)
                try setOwnerOnlyPermissions(at: finalBackupURL)
            }
        } catch {
            temporaryStore.close()
            removeSQLiteArtifacts(at: temporaryURL)
            if installedSQLite {
                removeSQLiteArtifacts(at: sqliteURL)
            }
            try? restoreJSONWritePermissions()
            backend = .json(jsonStore)
            jsonDatabaseCache = database
            jsonRevision = 0
            return snapshot(from: database, state: jsonResult.state, message: L("SQLite 迁移失败，暂继续使用 JSON：\(error.localizedDescription)", "SQLite migration failed; continuing with JSON: \(error.localizedDescription)"))
        }

        let store = SQLiteDatabaseStore(
            databaseURL: sqliteURL,
            imageDirectory: AppPaths.imagesDirectory,
            qrCodeDirectory: AppPaths.qrCodesDirectory
        )
        try store.open()
        backend = .sqlite(store)
        jsonDatabaseCache = nil
        let loaded = try store.load(page: HistoryQuery(limit: AppState.historyPageSize))
        return PersistenceSnapshot(
            settings: resolveSQLiteSettings(loaded.settings),
            records: loaded.historyPage.records.map(resolveSQLiteRecordPaths),
            todos: loaded.todos,
            qrCodes: loaded.qrCodes.map(resolveSQLiteQRCodePaths),
            usage: loaded.usage,
            loadState: .loaded,
            backendMessage: L("历史数据已安全迁移到 SQLite，原 JSON 已保留为只读备份。", "History safely migrated to SQLite. The original JSON was kept as a read-only backup."),
            didMigrateFromJSON: true,
            hasExistingSettings: jsonResult.state != .missing,
            hasPersistedSettingsGuidance: database.settings.hasPersistedSettingsGuidance
        )
    }

    private func snapshot(from database: PersistentDatabase, state: PersistenceLoadState, message: String?) -> PersistenceSnapshot {
        let records = database.records.compactMap { persistent in
            var record = persistent.domainRecord
            if let path = persistent.imagePath {
                record.imagePath = resolveStoredPath(path, under: AppPaths.imagesDirectory)
            }
            return record
        }.stableSorted { $0.createdAt > $1.createdAt }
        let qrCodes = database.qrCodes.map { persistent in
            var qr = persistent.domainRecord
            qr.imagePath = resolveStoredPath(persistent.imagePath, under: AppPaths.qrCodesDirectory)
            return qr
        }
        let usage = HistoryUsage(recordCount: records.count, textBytes: records.reduce(0) { $0 + Int64($1.text?.utf8.count ?? 0) }, imageBytes: imageDiskUsage(records), imageRecordCount: records.filter { $0.kind == .image }.count)
        return PersistenceSnapshot(
            settings: resolveJSONSettings(database.settings.domainSettings),
            records: records,
            todos: database.todos.map(\.domainTodo),
            qrCodes: qrCodes,
            usage: usage,
            loadState: state,
            backendMessage: message,
            hasExistingSettings: state != .missing,
            hasPersistedSettingsGuidance: database.settings.hasPersistedSettingsGuidance
        )
    }

    private func installMigratedSQLite(from temporaryURL: URL) throws {
        if FileManager.default.fileExists(atPath: sqliteURL.path) { try FileManager.default.removeItem(at: sqliteURL) }
        try FileManager.default.moveItem(at: temporaryURL, to: sqliteURL)
        try setOwnerOnlyPermissions(at: sqliteURL)
    }

    private func archiveJSONAfterMigration() throws {
        let fm = FileManager.default
        for url in [databaseURL, jsonStore.backupURL] where fm.fileExists(atPath: url.path) {
            try fm.setAttributes([.posixPermissions: 0o400], ofItemAtPath: url.path)
        }
    }

    private func jsonMigrationArchiveExists() -> Bool {
        let fm = FileManager.default
        for url in [databaseURL, jsonStore.backupURL] where fm.fileExists(atPath: url.path) {
            if let permissions = try? fm.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber,
               permissions.intValue & 0o222 == 0 {
                return true
            }
        }
        return false
    }

    private func recoverSQLiteFromBackup() throws -> Bool {
        let fm = FileManager.default
        let backup = sqliteURL.deletingPathExtension().appendingPathExtension("sqlite3.bak")
        guard fm.fileExists(atPath: backup.path) else { return false }
        let validationURL = sqliteURL.appendingPathExtension("backup-check-\(UUID().uuidString)")
        do {
            try fm.copyItem(at: backup, to: validationURL)
            let validator = SQLiteDatabaseStore(
                databaseURL: validationURL,
                imageDirectory: AppPaths.imagesDirectory,
                qrCodeDirectory: AppPaths.qrCodesDirectory
            )
            try validator.open()
            try validator.integrityCheck()
            validator.close()
            try? fm.removeItem(at: validationURL)
            try? fm.removeItem(at: URL(fileURLWithPath: validationURL.path + "-wal"))
            try? fm.removeItem(at: URL(fileURLWithPath: validationURL.path + "-shm"))
        } catch {
            try? fm.removeItem(at: validationURL)
            try? fm.removeItem(at: URL(fileURLWithPath: validationURL.path + "-wal"))
            try? fm.removeItem(at: URL(fileURLWithPath: validationURL.path + "-shm"))
            return false
        }
        let stamp = Int(Date().timeIntervalSince1970 * 1_000)
        let corrupt = sqliteURL.deletingPathExtension().appendingPathExtension("\(stamp).corrupt.sqlite3")
        if fm.fileExists(atPath: sqliteURL.path) { try? fm.moveItem(at: sqliteURL, to: corrupt) }
        for suffix in ["-wal", "-shm"] {
            let sidecar = URL(fileURLWithPath: sqliteURL.path + suffix)
            if fm.fileExists(atPath: sidecar.path) { try? fm.moveItem(at: sidecar, to: URL(fileURLWithPath: corrupt.path + suffix)) }
        }
        try fm.copyItem(at: backup, to: sqliteURL)
        return true
    }

    /// Preserve a damaged/unsupported SQLite file before falling back to JSON.  Leaving the
    /// same path in place would make every subsequent launch reopen the broken file and could
    /// allow SQLite's schema-creation pragmas to mutate it before recovery is attempted.
    private func quarantineSQLiteArtifacts() {
        let fm = FileManager.default
        let stamp = Int(Date().timeIntervalSince1970 * 1_000)
        let quarantined = sqliteURL.deletingPathExtension()
            .appendingPathExtension("\(stamp)-\(UUID().uuidString).corrupt.sqlite3")
        for suffix in ["", "-wal", "-shm"] {
            let source = suffix.isEmpty
                ? sqliteURL
                : URL(fileURLWithPath: sqliteURL.path + suffix)
            guard fm.fileExists(atPath: source.path) else { continue }
            let destination = suffix.isEmpty
                ? quarantined
                : URL(fileURLWithPath: quarantined.path + suffix)
            try? fm.moveItem(at: source, to: destination)
        }
    }

    private func removeSQLiteArtifacts(at url: URL) {
        let fm = FileManager.default
        let backup = url.appendingPathExtension("bak")
        for candidate in [
            url,
            URL(fileURLWithPath: url.path + "-wal"),
            URL(fileURLWithPath: url.path + "-shm"),
            backup
        ] { try? fm.removeItem(at: candidate) }
    }

    private func normalizeManagedPathsForSQLite(in database: inout PersistentDatabase) {
        for index in database.records.indices {
            if let path = database.records[index].imagePath {
                database.records[index].imagePath = normalizeManagedPath(path, under: AppPaths.imagesDirectory)
            }
        }
        for index in database.qrCodes.indices {
            database.qrCodes[index].imagePath = normalizeManagedPath(
                database.qrCodes[index].imagePath,
                under: AppPaths.qrCodesDirectory
            )
        }
        if let path = database.settings.collageStyle.backgroundImagePath {
            database.settings.collageStyle.backgroundImagePath = normalizeManagedPath(
                path,
                under: AppPaths.imagesDirectory
            )
        }
    }

    private func validateMigrationResources(in database: PersistentDatabase) throws {
        var missing: [String] = []
        for record in database.records where record.kindRawValue == ClipboardKind.image.rawValue {
            guard let path = record.imagePath else {
                missing.append(L("历史图片 \(record.id.uuidString)", "History image \(record.id.uuidString)"))
                continue
            }
            let resolved = resolveStoredPath(path, under: AppPaths.imagesDirectory)
            if !FileManager.default.fileExists(atPath: resolved) {
                missing.append(L("历史图片 \(record.id.uuidString)", "History image \(record.id.uuidString)"))
            }
        }
        for qrCode in database.qrCodes {
            let resolved = resolveStoredPath(qrCode.imagePath, under: AppPaths.qrCodesDirectory)
            if !FileManager.default.fileExists(atPath: resolved) {
                missing.append(L("二维码 \(qrCode.id.uuidString)", "QR code \(qrCode.id.uuidString)"))
            }
        }
        guard missing.isEmpty else {
            throw SQLiteDatabaseError.migrationVerificationFailed(
                L("存在 \(missing.count) 个缺失资源，源 JSON 已保留且未启用 SQLite", "\(missing.count) missing assets found; kept source JSON and did not enable SQLite")
            )
        }
    }

    private func normalizeManagedPath(_ path: String, under root: URL) -> String {
        guard let managed = managedURL(for: resolveStoredPath(path, under: root), under: root) else {
            // External paths are retained for migration compatibility and are never eligible for
            // automatic deletion. Managed resources are represented by a relative filename.
            return path
        }
        return managed.lastPathComponent
    }

    private func managedURL(for path: String, under root: URL) -> URL? {
        let resolvedRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        let resolvedFile = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        let prefix = resolvedRoot.path.hasSuffix("/") ? resolvedRoot.path : resolvedRoot.path + "/"
        guard resolvedFile.path.hasPrefix(prefix) else { return nil }
        return resolvedFile
    }

    private func restoreJSONWritePermissions() throws {
        let fm = FileManager.default
        for url in [databaseURL, jsonStore.backupURL] where fm.fileExists(atPath: url.path) {
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }

    private func setOwnerOnlyPermissions(at url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func resolveStoredPath(_ path: String, under root: URL) -> String {
        if (path as NSString).isAbsolutePath { return path }
        return root.appendingPathComponent(path).path
    }

    private func resolveSQLiteRecordPaths(_ record: ClipboardRecord) -> ClipboardRecord {
        var resolved = record
        if let path = record.imagePath {
            resolved.imagePath = resolveStoredPath(path, under: AppPaths.imagesDirectory)
        }
        return resolved
    }

    private func resolveSQLiteQRCodePaths(_ record: QRCodeRecord) -> QRCodeRecord {
        var resolved = record
        resolved.imagePath = resolveStoredPath(record.imagePath, under: AppPaths.qrCodesDirectory)
        return resolved
    }

    private func normalizedSettingsForSQLite(_ settings: AppSettings) -> AppSettings {
        var normalized = settings
        if let path = settings.collageStyle.backgroundImagePath {
            normalized.collageStyle.backgroundImagePath = normalizeManagedPath(
                path,
                under: AppPaths.imagesDirectory
            )
        }
        return normalized
    }

    private func resolveSQLiteSettings(_ settings: AppSettings) -> AppSettings {
        var resolved = settings
        if let path = settings.collageStyle.backgroundImagePath {
            resolved.collageStyle.backgroundImagePath = resolveStoredPath(
                path,
                under: AppPaths.imagesDirectory
            )
        }
        return resolved
    }

    private func resolveJSONSettings(_ settings: AppSettings) -> AppSettings {
        resolveSQLiteSettings(settings)
    }

    private func normalizedQRCodeForSQLite(_ record: QRCodeRecord) -> QRCodeRecord {
        var normalized = record
        normalized.imagePath = normalizeManagedPath(record.imagePath, under: AppPaths.qrCodesDirectory)
        return normalized
    }

    private func normalizedPersistentRecord(_ record: ClipboardRecord) -> PersistentClipboardRecord {
        var normalized = record
        if let path = record.imagePath {
            normalized.imagePath = normalizeManagedPath(path, under: AppPaths.imagesDirectory)
        }
        return PersistentClipboardRecord(record: normalized)
    }

    private func currentJSON(_ store: JSONDatabaseStore) throws -> PersistentDatabase {
        if let jsonDatabaseCache { return jsonDatabaseCache }
        return try store.load()
    }

    private func fileSize(path: String) -> Int64 {
        ClipboardImageStorage.size(at: URL(fileURLWithPath: path))
    }

    private func imageDiskUsage(_ records: [ClipboardRecord]) -> Int64 {
        var sizes: [String: Int64] = [:]
        for record in records {
            guard let path = record.imagePath else { continue }
            let normalized = URL(fileURLWithPath: path).standardizedFileURL.path
            sizes[normalized] = max(sizes[normalized] ?? 0, fileSize(path: path))
        }
        return sizes.values.reduce(0, +)
    }

    private func removeEvictedManagedImages(
        _ removed: [ClipboardRecord],
        remaining: [ClipboardRecord]
    ) {
        let remainingPaths = Set(remaining.compactMap(\.imagePath).map {
            URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath().path
        })
        let root = AppPaths.imagesDirectory.standardizedFileURL.resolvingSymlinksInPath()
        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        for path in Set(removed.compactMap(\.imagePath)) {
            let resolved = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
            guard resolved.path.hasPrefix(prefix), !remainingPaths.contains(resolved.path) else { continue }
            try? ClipboardImageStorage.remove(at: resolved)
        }
    }

    private func onQueue<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do { continuation.resume(returning: try work()) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }
}

private final class PersistenceCancellationToken: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func cancel() {
        lock.lock()
        value = true
        lock.unlock()
    }
}
