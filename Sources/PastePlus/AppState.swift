import AppKit
import PastePlusCore
import Foundation

private enum AppStatePersistenceError: LocalizedError {
    case saveFailed

    var errorDescription: String? { L("数据库保存失败。", "Failed to save database.") }
}

private enum ClipboardIngestError: Error {
    case imageBudgetExceeded
}

struct ClipboardIngestionFeedback: Equatable, Identifiable {
    let id = UUID()
    let message: String
}

private struct PreparedClipboardIngestion: Sendable {
    let record: ClipboardRecord
    /// Set only when this operation created a new managed file.  It is safe to remove on a
    /// failed database commit; an existing content-addressed file must be retained.
    let newlyWrittenImagePath: String?
}

@MainActor
final class AppState: ObservableObject {
    @Published var records: [ClipboardRecord] = []
    /// 正在从其他设备接收、还没传完的内容，在历史里先占着位置。
    @Published var incomingItems: [IncomingHistoryItem] = []
    @Published var todos: [TodoItem] = []
    @Published var qrCodes: [QRCodeRecord] = []
    /// 全部收藏夹的摘要，按最近更新倒序。数量不大，常驻内存。
    @Published private(set) var groups: [ClipboardGroupSummary] = []
    /// 每条记录在哪些收藏夹里（按收藏夹创建先后），成员卡片的色带据此上色。
    @Published private(set) var groupMembership: [UUID: [UUID]] = [:]
    /// 正在收集的收藏夹：之后复制的内容自动加入。只在本次运行内有效。
    @Published private(set) var collectingGroupID: UUID?
    /// 正在后台导出为 Markdown 的收藏夹 ID。
    @Published var exportingGroupIDs: Set<UUID> = []
    var isExportingCollection: Bool { !exportingGroupIDs.isEmpty }
    @Published var settings = AppSettings()
    @Published var permissionMessage: String?
    @Published var launchAtLoginStatus: LaunchAtLoginStatus = .notFound
    @Published var launchAtLoginMessage: String?
    @Published var hotKeyMessage: String?
    @Published private(set) var persistenceLoadState: PersistenceLoadState = .missing
    @Published var persistenceMessage: String?
    /// Short-lived clipboard ingestion feedback; persistence health stays in `persistenceMessage`.
    @Published private(set) var clipboardFeedback: ClipboardIngestionFeedback?
    @Published private(set) var historyPresentationID = 0
    private(set) var lastHistoryTab: HistoryFilter?
    private(set) var pendingHistoryTab: HistoryFilter?
    @Published private(set) var historyTabRequestID = 0
    private(set) var requestedHistoryTab: HistoryFilter?
    @Published private(set) var historyUsage = HistoryUsage()
    @Published private(set) var historyTotalCount = 0
    @Published private(set) var historyHasMore = false
    @Published private(set) var historyRevision: UInt64 = 0
    /// 历史面板单页条数：一屏晾衣架约 8–9 张卡片，每页 60 条兼顾首屏轻量化与顺滑翻页。
    nonisolated static let historyPageSize = 60
    /// 已返回的查询条件，供面板在新结果到达后重置选择。
    @Published private(set) var loadedHistoryQuery = HistoryQuery(limit: AppState.historyPageSize)
    #if PASTEPLUS_DEBUG_TOOLS
    let debugUIControl = DebugUIControl()
    #endif

    var onSettingsChanged: ((AppSettingsChange, AppSettings) -> Void)?
    var onHotKeysRequested: ((HotKeyAssignmentSet) -> Bool)?
    /// 当所有预览型浮窗面板均处于隐藏状态时，通知宿主清理已解码的缩略图缓存。
    var onReclaimIdleMemory: (() -> Void)?

    private let databasePersistence = DatabasePersistenceCoordinator(
        databaseURL: AppPaths.databaseURL
    )
    private lazy var imageOCRIndexer = ClipboardImageOCRIndexer(persistence: databasePersistence)
    let screenshotSnapshotStore = ScreenshotSnapshotStore(
        directory: AppPaths.screenshotSnapshotsDirectory
    )
    private let launchAtLoginManager: LaunchAtLoginManaging
    private(set) var persistenceWritesAllowed = true
    private struct IndexedImageOCR {
        let text: String
        let indexedAt: Date
    }
    private var pendingIndexedImageOCR: [UUID: IndexedImageOCR] = [:]
    private var indexedImageOCRFlushTask: Task<Void, Never>?
    private var settingsSaveTask: Task<Void, Never>?
    private var settingsSaveID = UUID()
    private var settingsSaveGeneration: UInt64 = 0
    var collectionExportTasks: [UUID: Task<Void, Never>] = [:]
    private var recordInsertDepth = 0
    private var needsSettingsSaveAfterRecordInsert = false
    private struct PendingTodoDeletion {
        let item: TodoItem
        let index: Int
        let token: UUID
    }
    private struct PendingQRCodeDeletion {
        let item: QRCodeRecord
        let index: Int
        let token: UUID
    }
    private var pendingTodoDeletion: PendingTodoDeletion?
    private var pendingQRCodeDeletion: PendingQRCodeDeletion?
    private var activeHistoryQuery = HistoryQuery(limit: AppState.historyPageSize)
    private var historyNextCursor: HistoryCursor?
    private var historyQueryGeneration: UInt64 = 0
    private var historyQueryTask: Task<Void, Never>?
    private var pendingHistoryQuery: HistoryQuery?
    private var historyMaintenanceTask: Task<Void, Never>?
    private var suppressNextBudgetCleanup = false
    /// 防止同一条记录在保存期间被重复切换。
    private var pendingFavoriteIDs = Set<UUID>()
    private var groupByID: [UUID: ClipboardGroup] = [:]

    init(launchAtLoginManager: LaunchAtLoginManaging = ServiceManagementLaunchAtLoginManager()) {
        self.launchAtLoginManager = launchAtLoginManager
        self.lastHistoryTab = settings.lastHistoryTab
    }

    func load() {
        let snapshot = databasePersistence.load()
        persistenceLoadState = snapshot.loadState
        let isCorruptState: Bool = {
            if case .corrupt = snapshot.loadState { return true }
            return false
        }()
        persistenceWritesAllowed = !isCorruptState
        records = Array(snapshot.records.prefix(600))
        historyUsage = snapshot.usage
        historyTotalCount = snapshot.usage.recordCount
        historyHasMore = snapshot.records.count < snapshot.usage.recordCount
        historyNextCursor = historyHasMore ? snapshot.records.last.map {
            HistoryCursor(createdAt: $0.createdAt, recordID: $0.id, matchedOffset: snapshot.records.count)
        } : nil
        todos = snapshot.todos.sorted { $0.createdAt > $1.createdAt }
        qrCodes = snapshot.qrCodes.sorted { $0.createdAt > $1.createdAt }
        settings = snapshot.settings
        let previousGuidance = settings.settingsGuidance
        settings.settingsGuidance.reconcileOnLaunch(
            currentVersion: SettingsGuidance.currentAppVersion(),
            hasExistingSettings: snapshot.hasExistingSettings,
            guidanceWasPresent: snapshot.hasPersistedSettingsGuidance
        )
        let didReconcileGuidance = settings.settingsGuidance != previousGuidance
        lastHistoryTab = settings.lastHistoryTab
        AppLocalization.setPreference(settings.language)
        PanelThemeController.shared.notifyLanguageChanged()
        let didSaveHotKeyConflict = persistResolvedHotKeyConflictsIfNeeded()
        if didReconcileGuidance && !didSaveHotKeyConflict && persistenceWritesAllowed {
            _ = save()
        }
        persistenceMessage = snapshot.backendMessage
        suppressNextBudgetCleanup = snapshot.didMigrateFromJSON
        if snapshot.didMigrateFromJSON,
           let sourceCounts = migrationArchiveCounts(),
           (try? databasePersistence.verifyCounts(
               records: sourceCounts.records,
               todos: sourceCounts.todos,
               qrCodes: sourceCounts.qrCodes
           )) != true {
            persistenceWritesAllowed = false
            persistenceLoadState = .corrupt(L("SQLite 与 JSON 迁移档案数量不一致。", "SQLite and JSON migration archive counts do not match."))
            persistenceMessage = L("迁移校验失败：SQLite 与原 JSON 数量不一致，已停止写入。", "Migration verification failed: SQLite counts do not match the original JSON archive. Writes have been paused.")
        }
        DiagnosticLogger.info(
            .persist,
            "load state=\(PersistenceLoadStateDiagnostic.label(for: persistenceLoadState)) writesAllowed=\(persistenceWritesAllowed)"
        )
        PanelThemeController.shared.apply(settings: settings)
        PanelBackdropImageStore.shared.updateSettings(settings.panelBackdrop)
        SoundFeedbackManager.shared.updateSettings(settings.soundFeedback)
        reconcileScreenshotSnapshots()
        // SQLite pages do not contain every referenced image; orphan cleanup is therefore only
        // safe for the JSON fallback, where the complete record set is loaded.
        scheduleManagedStorageMaintenance(removeOrphans: !databasePersistence.isUsingSQLite)
        scheduleHistoryMaintenance()
        imageOCRIndexer.configure(appState: self)
        imageOCRIndexer.scheduleBackfillIfEnabled()
        Task {
            await refreshGroups()
        }
        Task {
            try? await Task.sleep(for: .seconds(5))
            await databasePersistence.ensureBackupIfNeededAsync()
        }
    }

    private var settingsForPersistence: AppSettings {
        var snapshot = settings
        snapshot.lastHistoryTab = lastHistoryTab
        return snapshot
    }

    @discardableResult
    func save() -> Bool {
        settingsSaveTask?.cancel()
        settingsSaveTask = nil
        settingsSaveID = UUID()
        guard persistenceWritesAllowed else {
            persistenceMessage = L("数据库处于损坏保护状态，本次修改未写入磁盘。", "Database is in corruption protection mode; this change was not written to disk.")
            DiagnosticLogger.error(.persist, "settings save blocked=corrupt")
            return false
        }
        settingsSaveGeneration &+= 1
        let generation = settingsSaveGeneration
        do {
            try databasePersistence.saveSettings(settingsForPersistence, generation: generation)
            return true
        } catch {
            persistenceMessage = L("保存失败：\(error.localizedDescription)", "Save failed: \(error.localizedDescription)")
            DiagnosticLogger.error(.persist, "settings save failed")
            return false
        }
    }

    func flushPendingSave() {
        if settingsSaveTask != nil {
            _ = save()
        }
    }

    func closePersistence() {
        imageOCRIndexer.stop()
        historyMaintenanceTask?.cancel()
        historyMaintenanceTask = nil
        databasePersistence.forceClose()
    }

    @discardableResult
    func insertRecord(_ record: ClipboardRecord) async -> Bool {
        await upsertRecordReturningPersisted(record) != nil
    }

    /// 写入记录并返回去重后实际落库的规范记录（失败或同事务被预算淘汰时返回 nil）。
    /// - Parameter item: 这条记录在历史里占着位置的卡片，列表刷新时换成它。
    @discardableResult
    func upsertRecordReturningPersisted(_ record: ClipboardRecord, replacing item: IncomingHistoryItem? = nil) async -> ClipboardRecord? {
        guard persistenceWritesAllowed else { return nil }
        if settingsSaveTask != nil {
            needsSettingsSaveAfterRecordInsert = true
        }
        settingsSaveTask?.cancel()
        settingsSaveTask = nil
        settingsSaveID = UUID()
        recordInsertDepth += 1
        let upsertResult: SQLiteDatabaseStore.RecordUpsertResult
        do {
            upsertResult = try await databasePersistence.upsertRecord(
                record,
                limits: settings.historyLimits,
                addingToGroup: collectingGroupID
            )
        } catch {
            persistenceMessage = L("保存失败：\(error.localizedDescription)", "Save failed: \(error.localizedDescription)")
            finishRecordInsert()
            return nil
        }
        if let index = incomingItems.firstIndex(where: { $0.id == item?.id }) { incomingItems[index].recordID = upsertResult.persistedRecord?.id }
        await refreshHistoryPage()
        historyRevision &+= 1
        if record.imagePath != nil || upsertResult.cleanup.recordCount > 0 {
            // An upsert can replace a duplicate's image or evict old records.  Remove only
            // files no longer referenced by the committed database.
            scheduleManagedStorageOrphanCleanup()
        }
        if let persisted = upsertResult.persistedRecord, persisted.kind == .image, persisted.ocrIndexedAt == nil {
            imageOCRIndexer.enqueue(record: persisted)
        }
        finishRecordInsert()
        return upsertResult.persistedRecord
    }

    /// 后台识别结果先攒起来，最多每秒应用一次：回填几百张图时，面板和搜索不会逐张刷新。
    func applyIndexedImageOCR(id: UUID, ocrText: String, indexedAt: Date) {
        pendingIndexedImageOCR[id] = IndexedImageOCR(
            text: ocrText.trimmingCharacters(in: .whitespacesAndNewlines),
            indexedAt: indexedAt
        )
        guard indexedImageOCRFlushTask == nil else { return }
        indexedImageOCRFlushTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.flushIndexedImageOCR()
        }
    }

    private func flushIndexedImageOCR() {
        indexedImageOCRFlushTask = nil
        let updates = pendingIndexedImageOCR
        pendingIndexedImageOCR.removeAll()
        guard !updates.isEmpty else { return }
        var updatedRecords = records
        var changedVisibleRecords = false
        for index in updatedRecords.indices {
            guard let update = updates[updatedRecords[index].id] else { continue }
            updatedRecords[index].ocrText = update.text
            updatedRecords[index].ocrIndexedAt = update.indexedAt
            changedVisibleRecords = true
        }
        if changedVisibleRecords {
            records = updatedRecords
        }
        historyRevision &+= 1
        if !activeHistoryQuery.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Task { @MainActor [weak self] in
                await self?.refreshHistoryPage()
            }
        }
    }

    /// 按主键读取完整数据库中的单条记录（不受历史面板分页或筛选影响）。
    func fetchRecord(id: UUID) -> ClipboardRecord? {
        databasePersistence.fetchRecord(id: id)
    }

    /// 收藏的记录引用的全部文件。读不出来时返回 nil。
    func favoriteFiles() async -> [URL]? {
        var files: [URL] = []
        var query = HistoryQuery(kind: .file, favoritesOnly: true, limit: 600)
        while true {
            guard let page = try? await databasePersistence.fetchHistoryPage(query) else { return nil }
            files += page.records.flatMap(\.filePaths).map { URL(fileURLWithPath: $0) }
            guard page.hasMore, let next = page.nextCursor else { return files }
            query.cursor = next
        }
    }

    /// 供生产级 Agent CLI / MCP 检索完整 SQLite 历史（含图片 OCR 文本）。
    func queryHistoryRecords(_ query: HistoryQuery) async throws -> HistoryPage {
        try await databasePersistence.fetchHistoryPage(query)
    }

    @discardableResult
    func insertClipboardPayload(
        _ payload: ClipboardPayload,
        sourceApplicationName: String? = nil,
        sourceApplicationBundleIdentifier: String? = nil,
        replacing item: IncomingHistoryItem? = nil
    ) async -> ClipboardRecord? {
        guard persistenceWritesAllowed else { return nil }
        let limits = settings.historyLimits
        do {
            let work = Task.detached(priority: .utility) {
                var writtenPath: String?
                do {
                    try Task.checkCancellation()
                    if case let .image(data, _, _) = payload {
                        guard Int64(data.count) <= limits.maximumImageBytes else {
                            throw ClipboardIngestError.imageBudgetExceeded
                        }
                    }
                    var record = try ClipboardRecordFactory.record(from: payload, limits: limits)
                    record.sourceApplicationName = sourceApplicationName
                    record.sourceApplicationBundleIdentifier = sourceApplicationBundleIdentifier
                    // 留在原来的位置上，不因为传得久就跑到后来的复制前面。
                    if let item { (record.id, record.createdAt) = (item.id, item.startedAt) }
                    if case let .image(data, _, pasteboardData) = payload {
                        let candidateURL = AppPaths.imagesDirectory.appendingPathComponent(
                            URL(fileURLWithPath: record.contentHash).lastPathComponent
                        )
                        if !FileManager.default.fileExists(atPath: candidateURL.path) {
                            writtenPath = candidateURL.path
                        }
                        let path = try ManagedStorageMaintenance.writeImageData(
                            data,
                            fileName: record.contentHash,
                            directory: AppPaths.imagesDirectory
                        )
                        record.imagePath = path
                        if let pasteboardData {
                            _ = try ManagedStorageMaintenance.writeImageData(
                                pasteboardData,
                                fileName: ClipboardImageStorage.pasteboardURL(for: candidateURL).lastPathComponent,
                                directory: AppPaths.imagesDirectory
                            )
                        }
                    }
                    try Task.checkCancellation()
                    return PreparedClipboardIngestion(
                        record: record,
                        newlyWrittenImagePath: writtenPath
                    )
                } catch {
                    if let writtenPath {
                        try? ClipboardImageStorage.remove(at: URL(fileURLWithPath: writtenPath))
                    }
                    throw error
                }
            }
            let prepared = try await withTaskCancellationHandler {
                try await work.value
            } onCancel: {
                work.cancel()
            }
            let record = prepared.record
            let persisted = await upsertRecordReturningPersisted(record, replacing: item)
            if persisted == nil, let path = prepared.newlyWrittenImagePath {
                // The SQLite/JSON transaction rolled back.  Check once more before deleting in
                // case a concurrent duplicate upsert committed the same content meanwhile.
                let referenced = (try? databasePersistence.isImagePathReferenced(path)) ?? true
                if !referenced { removeManagedFile(path: path, under: AppPaths.imagesDirectory) }
            }
            return persisted
        } catch is CancellationError {
            return nil
        } catch ClipboardRecordFactoryError.emptyText {
            return nil
        } catch ClipboardRecordFactoryError.emptyImage {
            return nil
        } catch ClipboardRecordFactoryError.textTooLarge {
            showClipboardFeedback(L("文本超过当前单条文本预算，已跳过。", "Text exceeded the per-item text limit and was skipped."))
            return nil
        } catch ClipboardRecordFactoryError.imageTooManyPixels(_) {
            showClipboardFeedback(L("图片超过剪贴板历史的大小或像素预算，已跳过。", "Image exceeded the clipboard history size or pixel limit and was skipped."))
            return nil
        } catch ClipboardRecordFactoryError.imageTooLarge {
            showClipboardFeedback(L("图片超过当前单张图片预算，已跳过。", "Image exceeded the per-image size limit and was skipped."))
            return nil
        } catch ClipboardRecordFactoryError.invalidImage {
            showClipboardFeedback(L("无法识别剪贴板图片，已跳过。", "Could not recognize the clipboard image and skipped it."))
            return nil
        } catch ClipboardIngestError.imageBudgetExceeded {
            showClipboardFeedback(L("图片超过剪贴板历史的大小或像素预算，已跳过。", "Image exceeded the clipboard history size or pixel limit and was skipped."))
            return nil
        } catch {
            showClipboardFeedback(L("无法保存剪贴板内容，请检查磁盘空间和文件权限。", "Could not save clipboard content. Check disk space and file permissions."))
            return nil
        }
    }

    func dismissClipboardFeedback(id: UUID) {
        guard clipboardFeedback?.id == id else { return }
        clipboardFeedback = nil
    }

    func markRecordUsed(_ record: ClipboardRecord) {
        guard persistenceWritesAllowed else { return }
        let date = Date()
        let recordID = record.id
        let preserveOrder = settings.keepHistoryOrderAfterPaste
        if let index = records.firstIndex(where: { $0.id == recordID }) {
            if preserveOrder {
                // 保持列表原位：只记下最近使用时间，不动创建时间和顺序。
                records[index].lastUsedAt = date
            } else {
                var updated = records.remove(at: index)
                updated.createdAt = date
                updated.lastUsedAt = date
                records.insert(updated, at: activeHistoryQuery.favoritesOnly ? index : 0)
            }
        }
        historyRevision &+= 1
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.databasePersistence.updateLastUsedAsync(
                    id: recordID,
                    date: date,
                    preserveOrder: preserveOrder
                )
            } catch {
                self.persistenceMessage = L("使用记录更新时间保存失败：\(error.localizedDescription)", "Failed to update last-used time: \(error.localizedDescription)")
            }
        }
    }

    var currentResolvedHistoryTab: HistoryFilter {
        settings.historyTabs.resolvedTab(for: lastHistoryTab)
    }

    func prepareHistoryPresentation(selecting tab: HistoryFilter? = nil) {
        pendingHistoryTab = tab
        historyPresentationID &+= 1
    }

    func consumePendingHistoryTab() -> HistoryFilter? {
        defer { pendingHistoryTab = nil }
        return pendingHistoryTab
    }

    func requestHistoryTab(_ tab: HistoryFilter) {
        requestedHistoryTab = tab
        historyTabRequestID &+= 1
    }

    func consumeRequestedHistoryTab() -> HistoryFilter? {
        defer { requestedHistoryTab = nil }
        return requestedHistoryTab
    }

    func rememberHistoryTab(_ tab: HistoryFilter) {
        guard lastHistoryTab != tab else { return }
        lastHistoryTab = tab
        if persistenceWritesAllowed {
            scheduleSettingsSave()
        }
    }

    /// 保存成功后同步历史查询和菜单栏收藏，失败不改变界面状态。
    @discardableResult
    func toggleFavorite(_ record: ClipboardRecord) async -> Bool {
        guard persistenceWritesAllowed else {
            persistenceMessage = L("数据库处于损坏保护状态，本次收藏未写入磁盘。", "Database is in corruption protection mode; this favorite change was not written to disk.")
            return false
        }
        guard pendingFavoriteIDs.insert(record.id).inserted else { return true }
        defer { pendingFavoriteIDs.remove(record.id) }
        do {
            try await databasePersistence.setFavorite(id: record.id, date: record.isFavorite ? nil : Date())
            historyRevision &+= 1
            await refreshHistoryPage()
            return true
        } catch {
            persistenceMessage = L("收藏保存失败：\(error.localizedDescription)", "Failed to save favorite: \(error.localizedDescription)")
            return false
        }
    }

    /// 批量收藏或取消收藏，最后统一刷新一次。
    @discardableResult
    func setFavorite(_ records: [ClipboardRecord], isFavorite: Bool) async -> Bool {
        guard persistenceWritesAllowed else {
            persistenceMessage = L("数据库处于损坏保护状态，本次收藏未写入磁盘。", "Database is in corruption protection mode; this favorite change was not written to disk.")
            return false
        }
        let date = Date()
        var succeeded = true
        for record in records where record.isFavorite != isFavorite {
            do {
                try await databasePersistence.setFavorite(id: record.id, date: isFavorite ? date : nil)
            } catch {
                persistenceMessage = L("收藏保存失败：\(error.localizedDescription)", "Failed to save favorite: \(error.localizedDescription)")
                succeeded = false
            }
        }
        historyRevision &+= 1
        await refreshHistoryPage()
        return succeeded
    }

    /// 批量删除记录，只回收不再被引用的图片。返回删除条数，失败返回 nil。
    func deleteRecords(_ targets: [ClipboardRecord]) async -> Int? {
        guard persistenceWritesAllowed else {
            persistenceMessage = L("数据库处于损坏保护状态，本次删除未写入磁盘。", "Database is in corruption protection mode; this deletion was not written to disk.")
            return nil
        }
        var removed = 0
        for record in targets {
            do {
                try databasePersistence.deleteRecord(id: record.id)
                removed += 1
            } catch {
                persistenceMessage = L("删除失败：\(error.localizedDescription)", "Delete failed: \(error.localizedDescription)")
                break
            }
        }
        historyRevision &+= 1
        await refreshHistoryPage()
        scheduleManagedStorageOrphanCleanup()
        return removed == 0 && !targets.isEmpty ? nil : removed
    }

    @discardableResult
    func deleteRecord(_ record: ClipboardRecord) -> Bool {
        guard persistenceWritesAllowed else {
            persistenceMessage = L("数据库处于损坏保护状态，本次删除未写入磁盘。", "Database is in corruption protection mode; this deletion was not written to disk.")
            return false
        }
        let shouldRemoveImage = record.imagePath.flatMap { path in
            (try? databasePersistence.isImagePathReferenced(path, excluding: record.id)).map { !$0 }
        } ?? false
        do {
            try databasePersistence.deleteRecord(id: record.id)
            records.removeAll { $0.id == record.id }
            historyTotalCount = max(0, historyTotalCount - 1)
            historyUsage.recordCount = max(0, historyUsage.recordCount - 1)
            historyRevision &+= 1
            if shouldRemoveImage, let imagePath = record.imagePath {
                removeManagedFile(path: imagePath, under: AppPaths.imagesDirectory)
            }
            Task { await refreshHistoryPage() }
        } catch {
            persistenceMessage = L("删除失败：\(error.localizedDescription)", "Delete failed: \(error.localizedDescription)")
            return false
        }
        return true
    }

    @discardableResult
    func createTodo(
        from record: ClipboardRecord,
        title: String? = nil,
        categoryPath: String,
        externalLink: URL?,
        dueDate: Date?,
        priority: TodoPriority
    ) -> Bool {
        let todo = TodoFactory.todo(
            from: record,
            title: title,
            categoryPath: categoryPath,
            externalLink: externalLink,
            dueDate: dueDate,
            priority: priority
        )
        let previous = todos
        todos.insert(todo, at: 0)
        if !persistTodo(todo) {
            todos = previous
            return false
        }
        return true
    }

    @discardableResult
    func createTodo(
        title: String,
        detail: String = "",
        categoryPath: String,
        externalLinkString: String? = nil,
        dueDate: Date?,
        priority: TodoPriority
    ) -> TodoItem? {
        guard let todo = TodoFactory.standaloneTodo(
            title: title,
            detail: detail,
            categoryPath: categoryPath,
            externalLinkString: externalLinkString,
            dueDate: dueDate,
            priority: priority
        ) else {
            return nil
        }
        let previous = todos
        todos.insert(todo, at: 0)
        guard persistTodo(todo) else {
            todos = previous
            return nil
        }
        return todo
    }

    @discardableResult
    func updateTodo(
        _ todo: TodoItem,
        title: String,
        detail: String,
        categoryPath: String,
        externalLinkString: String?,
        dueDate: Date?,
        priority: TodoPriority
    ) -> Bool {
        guard let index = todos.firstIndex(where: { $0.id == todo.id }) else {
            return false
        }
        let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedTitle.isEmpty else {
            return false
        }
        let normalizedLink = externalLinkString?.trimmingCharacters(in: .whitespacesAndNewlines)
        let previous = todos
        todos[index].title = normalizedTitle
        todos[index].detail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        todos[index].categoryPath = TodoFactory.normalizedCategoryPath(categoryPath)
        todos[index].externalLinkString = normalizedLink?.isEmpty == false ? normalizedLink : nil
        todos[index].dueDate = dueDate
        todos[index].priority = priority
        guard persistTodo(todos[index]) else {
            todos = previous
            return false
        }
        return true
    }

    func updateTodoTitle(_ todo: TodoItem, title: String) {
        guard let index = todos.firstIndex(where: { $0.id == todo.id }) else {
            return
        }
        let previous = todos
        guard todos[index].rename(to: title) else {
            return
        }
        if !persistTodo(todos[index]) {
            todos = previous
        }
    }

    func toggleTodo(_ todo: TodoItem) {
        guard let index = todos.firstIndex(where: { $0.id == todo.id }) else {
            return
        }
        let previous = todos
        todos[index].isCompleted.toggle()
        if !persistTodo(todos[index]) {
            todos = previous
        }
    }

    @discardableResult
    func deleteTodo(_ todo: TodoItem) -> Bool {
        finalizePendingTodoDeletion()
        guard let index = todos.firstIndex(where: { $0.id == todo.id }) else { return false }
        let previous = todos
        let removedTodo = todos.remove(at: index)
        if !persistTodoDeletion(id: removedTodo.id) {
            todos = previous
            return false
        }
        let token = UUID()
        pendingTodoDeletion = PendingTodoDeletion(item: removedTodo, index: index, token: token)
        expireTodoDeletion(token: token)
        return true
    }

    @discardableResult
    func undoLastTodoDeletion() -> Bool {
        guard let pending = pendingTodoDeletion else { return false }
        pendingTodoDeletion = nil
        let index = min(max(0, pending.index), todos.count)
        todos.insert(pending.item, at: index)
        guard persistTodo(pending.item) else {
            todos.removeAll { $0.id == pending.item.id }
            pendingTodoDeletion = pending
            return false
        }
        return true
    }

    @discardableResult
    func createQRCode(from record: ClipboardRecord, content: String) throws -> QRCodeRecord {
        guard QRCodeFactory.defaultContent(from: record) != nil else {
            throw QRCodeError.emptyContent
        }
        let qrCode = try QRCodeFileStore.create(
            content: content,
            sourceRecordID: record.id,
            directory: AppPaths.qrCodesDirectory
        )
        let previous = qrCodes
        qrCodes.insert(qrCode, at: 0)
        guard persistQRCode(qrCode) else {
            qrCodes = previous
            removeManagedFile(path: qrCode.imagePath, under: AppPaths.qrCodesDirectory)
            throw AppStatePersistenceError.saveFailed
        }
        return qrCode
    }

    @discardableResult
    func deleteQRCode(_ qrCode: QRCodeRecord) -> Bool {
        guard let index = qrCodes.firstIndex(where: { $0.id == qrCode.id }) else { return false }
        let previousPending = pendingQRCodeDeletion
        let previous = qrCodes
        qrCodes.remove(at: index)
        guard persistQRCodeDeletion(id: qrCode.id) else {
            qrCodes = previous
            return false
        }
        if let previousPending {
            removeManagedFile(path: previousPending.item.imagePath, under: AppPaths.qrCodesDirectory)
        }
        let token = UUID()
        pendingQRCodeDeletion = PendingQRCodeDeletion(item: qrCode, index: index, token: token)
        expireQRCodeDeletion(token: token)
        return true
    }

    @discardableResult
    func undoLastQRCodeDeletion() -> Bool {
        guard let pending = pendingQRCodeDeletion else { return false }
        pendingQRCodeDeletion = nil
        let index = min(max(0, pending.index), qrCodes.count)
        qrCodes.insert(pending.item, at: index)
        guard persistQRCode(pending.item) else {
            qrCodes.removeAll { $0.id == pending.item.id }
            pendingQRCodeDeletion = pending
            return false
        }
        return true
    }

    func updateSettings(_ update: (inout AppSettings) -> Void) {
        guard persistenceWritesAllowed else {
            persistenceMessage = L("数据库处于损坏保护状态，本次设置未写入磁盘。", "Database is in corruption protection mode; this setting was not written to disk.")
            return
        }
        let previous = settings
        var next = settings
        next.lastHistoryTab = lastHistoryTab
        update(&next)
        guard let validatedLimits = try? next.historyLimits.validated() else {
            persistenceMessage = L("历史预算参数无效，未应用本次修改。", "Invalid history budget parameters; changes were not applied.")
            return
        }
        next.historyLimits = validatedLimits
        next.soundFeedback = next.soundFeedback.clamped()
        next.normalizeHistoryTabs()
        if let currentLastTab = lastHistoryTab, !next.historyTabs.isVisible(currentLastTab) {
            let clamped = next.historyTabs.resolvedTab(for: currentLastTab)
            lastHistoryTab = clamped
            next.lastHistoryTab = clamped
        } else {
            next.lastHistoryTab = lastHistoryTab
        }
        // Apply theme and language before publishing so SwiftUI bodies read the new state.
        if previous.themeStyle != next.themeStyle
            || previous.themeColorSelection != next.themeColorSelection
            || previous.themeStyleSurfaceSolidity != next.themeStyleSurfaceSolidity
            || previous.themeStyleSurfaceOpacity != next.themeStyleSurfaceOpacity
            || previous.prefersNativeLiquidGlass != next.prefersNativeLiquidGlass
            || previous.effectiveClotheslineRailSoftness != next.effectiveClotheslineRailSoftness
        {
            PanelThemeController.shared.apply(settings: next)
        }
        if previous.language != next.language {
            AppLocalization.setPreference(next.language)
            PanelThemeController.shared.notifyLanguageChanged()
        }
        if previous.panelBackdrop != next.panelBackdrop {
            PanelBackdropImageStore.shared.updateSettings(next.panelBackdrop)
        }
        if previous.soundFeedback != next.soundFeedback {
            SoundFeedbackManager.shared.updateSettings(next.soundFeedback)
        }
        settings = next
        // 索引器按当前设置判断能否开工，必须在新设置生效之后再通知，否则打开开关也不会开始识别。
        if previous.indexClipboardImagesWithOCR != next.indexClipboardImagesWithOCR {
            imageOCRIndexer.setEnabled(next.indexClipboardImagesWithOCR)
        }
        scheduleSettingsSave()
        onSettingsChanged?(AppSettingsChange(previous: previous, next: settings), settings)
    }

    func setRememberScreenshotScreen(_ enabled: Bool) {
        guard persistenceWritesAllowed else {
            persistenceMessage = L("数据库处于损坏保护状态，本次设置未写入磁盘。", "Database is in corruption protection mode; this setting was not written to disk.")
            return
        }
        guard settings.rememberScreenshotScreen != enabled else { return }
        if enabled {
            updateSettings { $0.rememberScreenshotScreen = true }
            screenshotSnapshotStore.setWritesEnabled(true)
            return
        }

        let previous = settings
        updateSettings { settings in
            settings.rememberScreenshotScreen = false
            settings.recentScreenshotRegions.clearSnapshots()
        }
        guard save() else {
            settings = previous
            return
        }
        screenshotSnapshotStore.disableAndRemoveAll()
    }

    func previewHistoryLimits(_ limits: ClipboardHistoryLimits) async -> Result<HistoryCleanupPreview, Error> {
        do {
            let validated = try limits.validated()
            return .success(try await databasePersistence.previewCleanup(limits: validated))
        } catch {
            return .failure(error)
        }
    }

    @discardableResult
    func applyHistoryLimits(_ limits: ClipboardHistoryLimits, expectedRevision: Int64? = nil) async -> Bool {
        guard persistenceWritesAllowed else {
            persistenceMessage = L("数据库处于损坏保护状态，本次预算未应用。", "Database is in corruption protection mode; history limits were not applied.")
            return false
        }
        do {
            let validated = try limits.validated()
            let previous = settings
            var next = settings
            next.historyLimits = validated
            next.lastHistoryTab = lastHistoryTab
            let cleanup = try await databasePersistence.applyHistoryLimits(next, expectedRevision: expectedRevision)
            settings = next
            if cleanup.recordCount > 0 { historyRevision &+= 1 }
            onSettingsChanged?(AppSettingsChange(previous: previous, next: settings), settings)
            scheduleManagedStorageOrphanCleanup()
            Task { await refreshHistoryPage() }
            return true
        } catch {
            persistenceMessage = L("历史预算保存失败：\(error.localizedDescription)", "Failed to save history limits: \(error.localizedDescription)")
            return false
        }
    }

    @discardableResult
    private func persistResolvedHotKeyConflictsIfNeeded() -> Bool {
        let loaded = HotKeyAssignmentSet.from(settings: settings)
        let sanitized = HotKeyAssignmentPolicy.sanitizeLoaded(loaded)
        guard sanitized.set != loaded else { return false }
        Self.applyAssignmentSet(sanitized.set, to: &settings)
        let names = sanitized.cleared.map { loaded.settingsTitle(for: $0) }.joined(separator: L("、", ", "))
        hotKeyMessage = names.isEmpty
            ? L("部分快捷键冲突，已清空重复项。", "Some shortcuts conflicted; duplicates were cleared.")
            : L("「\(names)」与截图等快捷键冲突，已清空该项。", "\"\(names)\" conflicted with another shortcut and was cleared.")
        DiagnosticLogger.warn(
            .hotkey,
            "cleared conflicting slots=\(sanitized.cleared.map { loaded.settingsTitle(for: $0) }.joined(separator: ","))"
        )
        if persistenceWritesAllowed {
            return save()
        }
        return false
    }

    private static func applyAssignmentSet(_ set: HotKeyAssignmentSet, to settings: inout AppSettings) {
        settings.historyHotKey = set.history
        settings.todoHotKey = set.todo
        settings.collageHotKey = set.collage
        settings.screenshotHotKey = set.screenshot
        settings.ocrScreenshotHotKey = set.ocrScreenshot
        settings.translateScreenshotHotKey = set.translateScreenshot
        settings.recordScreenshotHotKey = set.recordScreenshot
        settings.pinHotKey = set.pin
        settings.copyHotKey = set.copy
        settings.screenshotSaveHotKey = set.screenshotSave
        settings.screenshotLongCaptureHotKey = set.screenshotLongCapture
        settings.screenshotOCRHotKey = set.screenshotOCR
        settings.screenshotTranslateHotKey = set.screenshotTranslate
        settings.screenshotRecordHotKey = set.screenshotRecord
        settings.screenshotColorPickerHotKey = set.screenshotColorPicker
        settings.previousScreenshotRegionHotKey = set.previousScreenshotRegion
        settings.nextScreenshotRegionHotKey = set.nextScreenshotRegion
        settings.quickActions = set.quickActions
        settings.screenshotQuickPresets = set.screenshotQuickPresets
        settings.favoriteHotKey = set.favorite
        settings.pinClickThroughToggleHotKey = set.pinClickThroughToggle
        settings.pasteQueueNextHotKey = set.pasteQueueNext
        settings.pastePlainTextHotKey = set.pastePlainText
    }

    /// 快捷键及规则整体应用，注册或保存失败都恢复原配置。
    @discardableResult
    func applyHotKeys(_ incoming: HotKeyAssignmentSet) -> Bool {
        let sanitized = HotKeyAssignmentPolicy.sanitizeLoaded(incoming)
        guard onHotKeysRequested?(sanitized.set) ?? true else {
            hotKeyMessage = L("快捷键注册失败，可能被其他应用占用，请换一个组合。", "Failed to register shortcut; it may be in use by another app. Try another combination.")
            return false
        }
        let previousSettings = settings
        updateSettings { settings in
            Self.applyAssignmentSet(sanitized.set, to: &settings)
        }
        guard save() else {
            settings = previousSettings
            _ = onHotKeysRequested?(HotKeyAssignmentSet.from(settings: previousSettings))
            hotKeyMessage = L("快捷键保存失败，已回滚本次修改。", "Failed to save shortcuts; changes were reverted.")
            DiagnosticLogger.error(.settings, "applyHotKeys rejected=save")
            return false
        }
        if sanitized.cleared.isEmpty {
            hotKeyMessage = L("快捷键已应用。", "Shortcuts applied.")
        } else {
            let names = sanitized.cleared.map { incoming.settingsTitle(for: $0) }.joined(separator: L("、", ", "))
            hotKeyMessage = L("快捷键已应用。已清空冲突的「\(names)」。", "Shortcuts applied. Cleared conflicting \"\(names)\".")
        }
        DiagnosticLogger.info(.settings, "applyHotKeys ok quickActions=\(settings.quickActions.count)")
        return true
    }

    func refreshLaunchAtLoginStatus() {
        launchAtLoginStatus = launchAtLoginManager.status
        launchAtLoginMessage = nil
    }

    func setLaunchAtLoginEnabled(_ enabled: Bool) {
        do {
            try launchAtLoginManager.setEnabled(enabled)
            launchAtLoginStatus = launchAtLoginManager.status
            launchAtLoginMessage = nil
        } catch {
            launchAtLoginStatus = launchAtLoginManager.status
            launchAtLoginMessage = L("开机自启动更新失败：\(error.localizedDescription)", "Failed to update launch at login: \(error.localizedDescription)")
        }
    }

    func cleanupExpiredRecords() {
        guard persistenceWritesAllowed else { return }
        if suppressNextBudgetCleanup {
            suppressNextBudgetCleanup = false
            return
        }
        let limits = settings.historyLimits
        Task { @MainActor [weak self] in
            guard let self, self.persistenceWritesAllowed else { return }
            do {
                let cleanup = try await self.databasePersistence.enforceBudgets(limits: limits)
                if cleanup.recordCount > 0 { self.historyRevision &+= 1 }
                self.scheduleManagedStorageOrphanCleanup()
                await self.refreshHistoryPage()
            } catch {
                self.persistenceMessage = L("历史预算清理失败：\(error.localizedDescription)", "Failed to clean up history budget: \(error.localizedDescription)")
            }
        }
    }

    private func scheduleHistoryMaintenance() {
        historyMaintenanceTask?.cancel()
        historyMaintenanceTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: 86_400_000_000_000)
                } catch {
                    return
                }
                guard let self else { return }
                self.cleanupExpiredRecords()
            }
        }
    }

    private func scheduleSettingsSave() {
        if recordInsertDepth > 0 {
            needsSettingsSaveAfterRecordInsert = true
            return
        }
        settingsSaveTask?.cancel()
        let saveID = UUID()
        settingsSaveID = saveID
        settingsSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard let self,
                  !Task.isCancelled,
                  self.settingsSaveID == saveID,
                  self.persistenceWritesAllowed else { return }
            let snapshot = self.settingsForPersistence
            self.settingsSaveGeneration &+= 1
            let generation = self.settingsSaveGeneration
            do {
                try await self.databasePersistence.saveSettingsAsync(snapshot, generation: generation)
            } catch {
                guard self.settingsSaveID == saveID else { return }
                self.persistenceMessage = L("保存失败：\(error.localizedDescription)", "Save failed: \(error.localizedDescription)")
            }
            if self.settingsSaveID == saveID {
                self.settingsSaveTask = nil
            }
        }
    }

    private func finishRecordInsert() {
        recordInsertDepth = max(0, recordInsertDepth - 1)
        if recordInsertDepth == 0, needsSettingsSaveAfterRecordInsert {
            needsSettingsSaveAfterRecordInsert = false
            scheduleSettingsSave()
        }
    }

    /// 显示采集失败原因，避免源数据保存失败时静默丢失。
    func showClipboardFeedback(_ message: String) {
        let feedback = ClipboardIngestionFeedback(message: message)
        clipboardFeedback = feedback
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard self?.clipboardFeedback?.id == feedback.id else { return }
            self?.clipboardFeedback = nil
        }
    }

    /// Refreshes the bounded history window.  The database performs the filtering and pagination;
    /// only the visible window is published to SwiftUI.
    func requestHistoryPage(query: HistoryQuery? = nil) {
        var requested = query ?? activeHistoryQuery
        requested.cursor = nil
        requested.offset = 0
        guard pendingHistoryQuery != requested else { return }

        historyQueryTask?.cancel()
        if requested == loadedHistoryQuery {
            activeHistoryQuery = loadedHistoryQuery
            pendingHistoryQuery = nil
            historyQueryTask = nil
            return
        }
        let requestedQuery = requested
        pendingHistoryQuery = requestedQuery
        historyQueryTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.refreshHistoryPage(query: requestedQuery)
            guard !Task.isCancelled, self.pendingHistoryQuery == requestedQuery else { return }
            self.pendingHistoryQuery = nil
            self.historyQueryTask = nil
        }
    }

    func refreshHistoryPage(query: HistoryQuery? = nil) async {
        var requested = query ?? activeHistoryQuery
        if query != nil {
            requested.cursor = nil
        }
        var baseQuery = requested
        baseQuery.cursor = nil
        baseQuery.offset = 0
        activeHistoryQuery = baseQuery
        historyQueryGeneration &+= 1
        let generation = historyQueryGeneration
        do {
            let page = try await databasePersistence.fetchHistoryPage(requested)
            guard generation == historyQueryGeneration else { return }
            if records != page.records { records = page.records }
            if historyTotalCount != page.totalCount { historyTotalCount = page.totalCount }
            if historyHasMore != page.hasMore { historyHasMore = page.hasMore }
            historyNextCursor = page.nextCursor
            if loadedHistoryQuery != baseQuery { loadedHistoryQuery = baseQuery }
            if query == nil {
                if let usage = try? await loadHistoryUsage(), historyUsage != usage {
                    historyUsage = usage
                }
                // 记录的增删会改变收藏夹的条数和预览，跟着历史一起刷新。
                await refreshGroups()
            }
        } catch is CancellationError {
            return
        } catch {
            persistenceMessage = L("读取历史失败：\(error.localizedDescription)", "Failed to load history: \(error.localizedDescription)")
        }
    }

    func loadMoreHistoryPage() async {
        guard historyHasMore, records.count < 600, let historyNextCursor else { return }
        let generation = historyQueryGeneration
        var next = activeHistoryQuery
        next.offset = 0
        next.cursor = historyNextCursor
        do {
            let page = try await databasePersistence.fetchHistoryPage(next)
            guard generation == historyQueryGeneration else { return }
            let existingIDs = Set(records.map(\.id))
            let additions = page.records.filter { !existingIDs.contains($0.id) }
            records.append(contentsOf: additions.prefix(max(0, 600 - records.count)))
            let nextHasMore = page.hasMore && records.count < 600
            if historyHasMore != nextHasMore { historyHasMore = nextHasMore }
            self.historyNextCursor = page.nextCursor
            if historyTotalCount != page.totalCount { historyTotalCount = page.totalCount }
        } catch is CancellationError {
            return
        } catch {
            persistenceMessage = L("读取更多历史失败：\(error.localizedDescription)", "Failed to load more history: \(error.localizedDescription)")
        }
    }

    /// 面板长时间隐藏后，将内存中已滚出多页的记录裁回首页窗口，同时保持下一页游标精确衔接。
    func trimHistoryWindow(maxCount: Int = AppState.historyPageSize) {
        let limit = max(1, maxCount)
        guard records.count > limit else { return }
        let kept = Array(records.prefix(limit))
        records = kept
        historyHasMore = true
        if let last = kept.last {
            historyNextCursor = HistoryCursor(
                createdAt: last.createdAt,
                recordID: last.id,
                matchedOffset: kept.count,
                favoritedAt: activeHistoryQuery.favoritesOnly ? last.favoritedAt : nil
            )
        } else {
            historyNextCursor = nil
        }
    }

    func requestIdleMemoryReclaim() {
        onReclaimIdleMemory?()
    }

    func loadHistoryUsage() async throws -> HistoryUsage {
        try await databasePersistence.fetchUsage()
    }

    /// 快速操作直接查询完整数据库中的指定位置。
    func quickActionRecord(_ binding: QuickActionBinding) async throws -> ClipboardRecord? {
        try await databasePersistence.fetchHistoryPage(binding.historyQuery).records.first
    }

    /// 紧凑面板按分类、关键词和游标分页读取完整数据库，不影响历史面板当前的结果窗口。
    func historyPage(_ query: HistoryQuery) async throws -> HistoryPage {
        try await databasePersistence.fetchHistoryPage(query)
    }

    /// 清空剪贴板历史；待办和二维码不受影响。返回删除条数，失败时返回 nil。
    func clearHistory(includingFavorites: Bool) async -> Int? {
        await deleteHistory(.all(includingFavorites: includingFavorites))
    }

    /// 按分类批量删除历史；待办和二维码不受影响。返回删除条数，失败时返回 nil。
    func deleteHistory(_ deletion: HistoryDeletion) async -> Int? {
        guard persistenceWritesAllowed else {
            persistenceMessage = L("数据库处于损坏保护状态，本次删除未写入磁盘。", "Database is in corruption protection mode; this deletion was not written to disk.")
            return nil
        }
        do {
            let removed = try await databasePersistence.deleteRecords(deletion)
            historyRevision &+= 1
            await refreshHistoryPage()
            scheduleManagedStorageOrphanCleanup()
            DiagnosticLogger.info(
                .persist,
                "history deleted count=\(removed) kind=\(deletion.kind.rawValue) favoritesOnly=\(deletion.favoritesOnly) favorites=\(deletion.includingFavorites)"
            )
            return removed
        } catch {
            persistenceMessage = L("删除历史失败：\(error.localizedDescription)", "Failed to delete history: \(error.localizedDescription)")
            return nil
        }
    }

    /// 批量删除前统计将删除的条数；读取失败时返回 nil。
    func historyDeletionCount(_ deletion: HistoryDeletion) async -> Int? {
        try? await databasePersistence.deletionCount(deletion)
    }

    // MARK: - Groups

    func refreshGroups() async {
        do {
            let snapshot = try await databasePersistence.fetchGroups()
            if groups != snapshot.groups {
                groups = snapshot.groups
                groupByID = Dictionary(uniqueKeysWithValues: snapshot.groups.map { ($0.id, $0.group) })
            }
            if groupMembership != snapshot.membership { groupMembership = snapshot.membership }
            if let collectingGroupID, groupByID[collectingGroupID] == nil {
                self.collectingGroupID = nil
            }
        } catch {
            persistenceMessage = L("读取收藏夹失败：\(error.localizedDescription)", "Failed to load collections: \(error.localizedDescription)")
        }
    }

    func group(id: UUID) -> ClipboardGroup? {
        groupByID[id]
    }

    /// 记录所在收藏夹的颜色序号，按收藏夹创建先后排列。
    func groupColorIndexes(for recordID: UUID) -> [Int] {
        guard let groupIDs = groupMembership[recordID] else { return [] }
        return groupIDs.compactMap { id in group(id: id)?.colorIndex }
    }

    /// 最近更新的几个收藏夹，「收藏到」菜单列出它们。
    func recentGroups(limit: Int = 5) -> [ClipboardGroup] {
        groups.prefix(limit).map(\.group)
    }

    var nextGroupColorIndex: Int {
        ClipboardGroupPalette.nextColorIndex(after: groups.map(\.group))
    }

    func groupMembers(groupID: UUID, limit: Int = 200) async -> [ClipboardRecord] {
        (try? await databasePersistence.fetchGroupMembers(groupID: groupID, limit: limit)) ?? []
    }

    func fetchAllGroupMembersForExport(groupID: UUID) async throws -> [ClipboardRecord] {
        try await databasePersistence.fetchAllGroupMembers(groupID: groupID)
    }

    /// 新建收藏夹并放入第一批记录（同时收藏它们），失败返回 nil。
    @discardableResult
    func createGroup(name: String, colorIndex: Int, recordIDs: [UUID], startCollecting: Bool) async -> ClipboardGroup? {
        guard ensureGroupWritesAllowed() else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let group = ClipboardGroup(name: trimmed.isEmpty ? L("新收藏夹", "New Collection") : trimmed, colorIndex: colorIndex)
        do {
            try await databasePersistence.createGroup(group, recordIDs: recordIDs)
            if startCollecting { collectingGroupID = group.id }
            await groupsDidChange()
            return group
        } catch {
            persistenceMessage = L("收藏夹保存失败：\(error.localizedDescription)", "Failed to save collection: \(error.localizedDescription)")
            return nil
        }
    }

    @discardableResult
    func updateGroup(_ id: UUID, name: String? = nil, colorIndex: Int? = nil) async -> Bool {
        await performGroupWrite { try await $0.updateGroup(id: id, name: name, colorIndex: colorIndex) }
    }

    @discardableResult
    func deleteGroup(_ id: UUID) async -> Bool {
        if collectingGroupID == id { collectingGroupID = nil }
        return await performGroupWrite { try await $0.deleteGroup(id: id) }
    }

    @discardableResult
    func setGroupMembership(_ recordIDs: [UUID], groupID: UUID, isMember: Bool) async -> Bool {
        await performGroupWrite {
            try await $0.setGroupMembership(recordIDs: recordIDs, groupID: groupID, isMember: isMember)
        }
    }

    func startCollecting(into groupID: UUID) {
        collectingGroupID = groupID
    }

    func stopCollecting() {
        collectingGroupID = nil
    }

    private func performGroupWrite(_ write: (DatabasePersistenceCoordinator) async throws -> Void) async -> Bool {
        guard ensureGroupWritesAllowed() else { return false }
        do {
            try await write(databasePersistence)
            await groupsDidChange()
            return true
        } catch {
            persistenceMessage = L("收藏夹保存失败：\(error.localizedDescription)", "Failed to save collection: \(error.localizedDescription)")
            await refreshGroups()
            return false
        }
    }

    private func ensureGroupWritesAllowed() -> Bool {
        guard persistenceWritesAllowed else {
            persistenceMessage = L("数据库处于损坏保护状态，本次收藏夹修改未写入磁盘。", "Database is in corruption protection mode; collection changes were not written to disk.")
            return false
        }
        return true
    }

    /// 收藏夹变化会改变记录的收藏状态、收藏列表和成员色带，历史和收藏夹一起刷新。
    private func groupsDidChange() async {
        historyRevision &+= 1
        // 刷新历史时会顺带刷新收藏夹；展开的收藏夹据 historyRevision 重新读取成员。
        await refreshHistoryPage()
    }

    func historyRecordWindow(
        kind: HistoryQuery.Kind,
        pageSize: Int,
        maximumCount: Int
    ) async -> [ClipboardRecord] {
        let boundedPageSize = min(max(1, pageSize), 200)
        let boundedMaximum = min(max(1, maximumCount), 600)
        var query = HistoryQuery(kind: kind, limit: boundedPageSize)
        var result: [ClipboardRecord] = []
        while result.count < boundedMaximum, !Task.isCancelled {
            guard let page = try? await databasePersistence.fetchHistoryPage(query) else { break }
            result.append(contentsOf: page.records.prefix(boundedMaximum - result.count))
            guard page.hasMore, let cursor = page.nextCursor else { break }
            query.cursor = cursor
        }
        return result
    }

    private func expireTodoDeletion(token: UUID) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard let self, self.pendingTodoDeletion?.token == token else { return }
            self.pendingTodoDeletion = nil
        }
    }

    private func expireQRCodeDeletion(token: UUID) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard let self, let pending = self.pendingQRCodeDeletion,
                  pending.token == token else { return }
            self.pendingQRCodeDeletion = nil
            self.removeManagedFile(path: pending.item.imagePath, under: AppPaths.qrCodesDirectory)
        }
    }

    private func finalizePendingTodoDeletion() {
        pendingTodoDeletion = nil
    }

    private func finalizePendingQRCodeDeletion() {
        guard let pending = pendingQRCodeDeletion else { return }
        pendingQRCodeDeletion = nil
        removeManagedFile(path: pending.item.imagePath, under: AppPaths.qrCodesDirectory)
    }

    private func persistTodo(_ todo: TodoItem) -> Bool {
        guard persistenceWritesAllowed else {
            persistenceMessage = L("数据库处于损坏保护状态，本次待办修改未写入磁盘。", "Database is in corruption protection mode; todo changes were not written to disk.")
            return false
        }
        do {
            try databasePersistence.saveTodo(todo)
            return true
        } catch {
            persistenceMessage = L("待办保存失败：\(error.localizedDescription)", "Failed to save todo: \(error.localizedDescription)")
            return false
        }
    }

    private func persistTodoDeletion(id: UUID) -> Bool {
        guard persistenceWritesAllowed else {
            persistenceMessage = L("数据库处于损坏保护状态，本次待办删除未写入磁盘。", "Database is in corruption protection mode; todo deletion was not written to disk.")
            return false
        }
        do {
            try databasePersistence.deleteTodo(id: id)
            return true
        } catch {
            persistenceMessage = L("待办删除失败：\(error.localizedDescription)", "Failed to delete todo: \(error.localizedDescription)")
            return false
        }
    }

    private func persistQRCode(_ qrCode: QRCodeRecord) -> Bool {
        guard persistenceWritesAllowed else {
            persistenceMessage = L("数据库处于损坏保护状态，本次二维码修改未写入磁盘。", "Database is in corruption protection mode; QR code changes were not written to disk.")
            return false
        }
        do {
            try databasePersistence.saveQRCode(qrCode)
            return true
        } catch {
            persistenceMessage = L("二维码保存失败：\(error.localizedDescription)", "Failed to save QR code: \(error.localizedDescription)")
            return false
        }
    }

    private func persistQRCodeDeletion(id: UUID) -> Bool {
        guard persistenceWritesAllowed else {
            persistenceMessage = L("数据库处于损坏保护状态，本次二维码删除未写入磁盘。", "Database is in corruption protection mode; QR code deletion was not written to disk.")
            return false
        }
        do {
            try databasePersistence.deleteQRCode(id: id)
            return true
        } catch {
            persistenceMessage = L("二维码删除失败：\(error.localizedDescription)", "Failed to delete QR code: \(error.localizedDescription)")
            return false
        }
    }

    private func managedURL(for path: String, under root: URL) -> URL? {
        let resolvedRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        let resolvedFile = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        let prefix = resolvedRoot.path.hasSuffix("/") ? resolvedRoot.path : resolvedRoot.path + "/"
        guard resolvedFile.path.hasPrefix(prefix) else { return nil }
        return resolvedFile
    }

    private func removeManagedFile(path: String, under root: URL) {
        guard let url = managedURL(for: path, under: root) else {
            persistenceMessage = L("已阻止删除受管目录之外的文件。", "Blocked deletion of a file outside the managed directory.")
            return
        }
        do {
            if root.standardizedFileURL == AppPaths.imagesDirectory.standardizedFileURL {
                try ClipboardImageStorage.remove(at: url)
            } else {
                try FileManager.default.removeItem(at: url)
            }
        } catch CocoaError.fileNoSuchFile {
            // The database commit already succeeded; a missing resource is harmless and will
            // simply render as unavailable in the corresponding card.
        } catch {
            persistenceMessage = L("资源文件清理失败：\(error.localizedDescription)", "Failed to clean up resource file: \(error.localizedDescription)")
        }
    }

    private func reconcileScreenshotSnapshots() {
        guard settings.rememberScreenshotScreen else {
            let hadSnapshots = !settings.recentScreenshotRegions.snapshotFileNames.isEmpty
            screenshotSnapshotStore.disableAndRemoveAll()
            if hadSnapshots {
                updateSettings { $0.recentScreenshotRegions.clearSnapshots() }
            }
            return
        }

        screenshotSnapshotStore.setWritesEnabled(true)
        let referenced = Set(settings.recentScreenshotRegions.snapshotFileNames)
        let invalid = screenshotSnapshotStore.reconcile(referencedFileNames: referenced)
        guard !invalid.isEmpty else { return }
        updateSettings { $0.recentScreenshotRegions.removeSnapshots(fileNames: invalid) }
    }

    private func scheduleManagedStorageMaintenance(removeOrphans: Bool) {
        let imagePaths = Set(records.compactMap(\.imagePath).map {
            URL(fileURLWithPath: $0).standardizedFileURL.path
        })
        let qrCodePaths = Set(qrCodes.map {
            URL(fileURLWithPath: $0.imagePath).standardizedFileURL.path
        })
        Task.detached(priority: .utility) {
            ManagedStorageMaintenance.run(
                imagesDirectory: AppPaths.imagesDirectory,
                qrCodesDirectory: AppPaths.qrCodesDirectory,
                referencedImagePaths: imagePaths,
                referencedQRCodePaths: qrCodePaths,
                removeOrphans: removeOrphans
            )
        }
    }

    private func scheduleManagedStorageOrphanCleanup() {
        Task.detached(priority: .utility) { [databasePersistence] in
            guard let references = try? databasePersistence.referencedManagedResourcePaths() else { return }
            ManagedStorageMaintenance.run(
                imagesDirectory: AppPaths.imagesDirectory,
                qrCodesDirectory: AppPaths.qrCodesDirectory,
                referencedImagePaths: references.images,
                referencedQRCodePaths: references.qrCodes,
                removeOrphans: true
            )
        }
    }

    private func migrationArchiveCounts() -> (records: Int, todos: Int, qrCodes: Int)? {
        let urls = [AppPaths.databaseURL, AppPaths.databaseURL.appendingPathExtension("bak")]
        let archiveURL = urls.first { url in
            guard FileManager.default.fileExists(atPath: url.path),
                  let mode = try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber else {
                return false
            }
            return mode.intValue & 0o222 == 0
        }
        guard let archiveURL,
              let data = try? Data(contentsOf: archiveURL, options: [.mappedIfSafe]) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let database = try? decoder.decode(PersistentDatabase.self, from: data) else { return nil }
        return (database.records.count, database.todos.count, database.qrCodes.count)
    }

    var categoryPaths: [String] {
        Array(Set(todos.map(\.categoryPath))).sorted()
    }
}
