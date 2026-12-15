import AppKit
import CoreGraphics
import Foundation
import ImageIO
import PastePlusCore
import Vision

/// Low-priority background worker that indexes clipboard image records with offline Vision OCR.
@MainActor
final class ClipboardImageOCRIndexer {
    private nonisolated static let maximumStoredUTF8Bytes = 16_384
    private nonisolated static let minimumPixelDimension = 24
    private static let backfillBatchSize = 25

    private weak var appState: AppState?
    private let persistence: DatabasePersistenceCoordinator
    private var workerTask: Task<Void, Never>?
    private var pendingRecordIDs: [UUID] = []
    private var queuedIDSet: Set<UUID> = []
    private var didScheduleBackfill = false
    /// 读不到或已不符合条件的记录：本次运行不再取，避免同一批记录被反复取出空转。
    private var skippedRecordIDs: Set<UUID> = []
    /// 写入失败后本次运行停止索引；否则同一张图会一直被重新识别。
    private var isSuspendedAfterWriteFailure = false
    private var indexedThisRun = 0

    init(persistence: DatabasePersistenceCoordinator) {
        self.persistence = persistence
    }

    func configure(appState: AppState) {
        self.appState = appState
    }

    func stop() {
        workerTask?.cancel()
        workerTask = nil
        pendingRecordIDs.removeAll()
        queuedIDSet.removeAll()
        didScheduleBackfill = false
    }

    /// 设置开启、数据库允许写入（迁移校验失败或库损坏时会暂停写入）且本次没有写入失败过，才做索引。
    private var canIndex: Bool {
        guard let appState else { return false }
        return appState.settings.indexClipboardImagesWithOCR
            && appState.persistenceWritesAllowed
            && !isSuspendedAfterWriteFailure
    }

    func scheduleBackfillIfEnabled() {
        guard canIndex else { return }
        guard !didScheduleBackfill else { return }
        didScheduleBackfill = true
        enqueuePendingBatchFromStore()
    }

    func enqueue(record: ClipboardRecord) {
        guard canIndex else { return }
        guard record.kind == .image, record.ocrIndexedAt == nil, record.imagePath != nil else { return }
        guard queuedIDSet.insert(record.id).inserted else { return }
        pendingRecordIDs.append(record.id)
        startWorkerIfNeeded()
    }

    func setEnabled(_ enabled: Bool) {
        if enabled {
            didScheduleBackfill = false
            isSuspendedAfterWriteFailure = false
            skippedRecordIDs.removeAll()
            scheduleBackfillIfEnabled()
        } else {
            workerTask?.cancel()
            workerTask = nil
            pendingRecordIDs.removeAll()
            queuedIDSet.removeAll()
        }
    }

    private func enqueuePendingBatchFromStore() {
        guard canIndex else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let unindexed: [ClipboardRecord]
            do {
                unindexed = try await self.persistence.fetchUnindexedImageRecords(limit: Self.backfillBatchSize)
            } catch {
                DiagnosticLogger.warn(.persist, "image OCR backfill fetch failed: \(error.localizedDescription)")
                return
            }
            DiagnosticLogger.info(.persist, "image OCR backfill start batch=\(unindexed.count)")
            guard !unindexed.isEmpty else { return }
            for record in unindexed
            where !self.skippedRecordIDs.contains(record.id) && self.queuedIDSet.insert(record.id).inserted {
                self.pendingRecordIDs.append(record.id)
            }
            self.startWorkerIfNeeded()
        }
    }

    private func startWorkerIfNeeded() {
        guard workerTask == nil else { return }
        workerTask = Task(priority: .utility) { @MainActor [weak self] in
            guard let self else { return }
            defer { self.workerTask = nil }
            await self.drainQueue()
        }
    }

    private func drainQueue() async {
        let preferredLocales = ScreenshotOCRService.defaultPreferredLocales
        while !Task.isCancelled {
            guard canIndex else {
                pendingRecordIDs.removeAll()
                queuedIDSet.removeAll()
                return
            }
            if pendingRecordIDs.isEmpty {
                let nextBatch: [ClipboardRecord]
                do {
                    nextBatch = try await persistence.fetchUnindexedImageRecords(limit: Self.backfillBatchSize)
                } catch {
                    DiagnosticLogger.warn(.persist, "image OCR backfill fetch failed: \(error.localizedDescription)")
                    return
                }
                if nextBatch.isEmpty {
                    DiagnosticLogger.info(.persist, "image OCR backfill done indexed=\(indexedThisRun) skipped=\(skippedRecordIDs.count)")
                    return
                }
                for record in nextBatch
                where !skippedRecordIDs.contains(record.id) && queuedIDSet.insert(record.id).inserted {
                    pendingRecordIDs.append(record.id)
                }
                if pendingRecordIDs.isEmpty {
                    return
                }
            }

            let recordID = pendingRecordIDs.removeFirst()
            queuedIDSet.remove(recordID)

            guard let record = await persistence.fetchRecordAsync(id: recordID),
                  record.kind == .image,
                  record.ocrIndexedAt == nil,
                  let imagePath = record.imagePath else {
                skippedRecordIDs.insert(recordID)
                DiagnosticLogger.warn(.persist, "image OCR skipped id=\(recordID.uuidString) reason=unreadable")
                continue
            }

            let recognizedText = await Task.detached(priority: .utility) {
                Self.recognizeTextIfWorthwhile(atPath: imagePath, preferredLocales: preferredLocales)
            }.value

            if Task.isCancelled { return }

            let indexedAt = Date()
            do {
                try await persistence.updateImageOCRText(id: recordID, ocrText: recognizedText, indexedAt: indexedAt)
                appState?.applyIndexedImageOCR(id: recordID, ocrText: recognizedText, indexedAt: indexedAt)
                indexedThisRun += 1
                if indexedThisRun % 50 == 0 {
                    DiagnosticLogger.info(.persist, "image OCR backfill progress indexed=\(indexedThisRun)")
                }
            } catch {
                DiagnosticLogger.warn(.persist, "image OCR index failed id=\(recordID.uuidString): \(error.localizedDescription); paused until relaunch")
                isSuspendedAfterWriteFailure = true
                pendingRecordIDs.removeAll()
                queuedIDSet.removeAll()
                return
            }

            // Yield briefly so background indexing never contends with foreground typing or scrolling.
            try? await Task.sleep(for: .milliseconds(45))
        }
    }

    // MARK: - Off-Main Vision Processing

    private nonisolated static func recognizeTextIfWorthwhile(
        atPath path: String,
        preferredLocales: [String]
    ) -> String {
        autoreleasepool {
            let url = URL(fileURLWithPath: path)
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
                  let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
                  width >= minimumPixelDimension,
                  height >= minimumPixelDimension else {
                return ""
            }

            guard hasSufficientVisualContrast(source: source) else {
                return ""
            }

            // Cap recognition input at 2400px long edge so huge screenshots stay fast and memory-bounded.
            let maxDimension = max(width, height)
            let cgImage: CGImage?
            if maxDimension > 2400 {
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 2400,
                    kCGImageSourceCreateThumbnailWithTransform: true
                ]
                cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            } else {
                cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
            }
            guard let cgImage else { return "" }

            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.minimumTextHeight = 0.01
            if !preferredLocales.isEmpty {
                request.recognitionLanguages = preferredLocales
            }
            if #available(macOS 13.0, *) {
                request.automaticallyDetectsLanguage = true
            }

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
            } catch {
                return ""
            }

            let lines = (request.results ?? [])
                .compactMap { $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard !lines.isEmpty else { return "" }
            return clampUTF8(lines.joined(separator: "\n"), maxBytes: maximumStoredUTF8Bytes)
        }
    }

    private nonisolated static func hasSufficientVisualContrast(source: CGImageSource) -> Bool {
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 64,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return true
        }
        let width = thumb.width
        let height = thumb.height
        guard width > 0, height > 0 else { return false }

        var pixels = [UInt8](repeating: 0, count: width * height)
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return true
        }
        context.draw(thumb, in: CGRect(x: 0, y: 0, width: width, height: height))

        var minLum: UInt8 = 255
        var maxLum: UInt8 = 0
        for value in pixels {
            if value < minLum { minLum = value }
            if value > maxLum { maxLum = value }
            if maxLum &- minLum >= 12 {
                return true
            }
        }
        return false
    }

    private nonisolated static func clampUTF8(_ value: String, maxBytes: Int) -> String {
        guard value.utf8.count > maxBytes else { return value }
        var result = String()
        result.reserveCapacity(min(value.count, maxBytes))
        var byteCount = 0
        for character in value {
            let charBytes = String(character).utf8.count
            if byteCount + charBytes > maxBytes {
                break
            }
            result.append(character)
            byteCount += charBytes
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
