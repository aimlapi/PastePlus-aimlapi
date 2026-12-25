
enum AppPaths {
    static let supportDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("PastePlus-clipboard-pipeline-\(UUID().uuidString)", isDirectory: true)
    static var databaseURL: URL { supportDirectory.appendingPathComponent("database.json") }
    static var databaseSQLiteURL: URL { supportDirectory.appendingPathComponent("database.sqlite3") }
    static var imagesDirectory: URL { supportDirectory.appendingPathComponent("Images", isDirectory: true) }
    static var qrCodesDirectory: URL { supportDirectory.appendingPathComponent("QRCodes", isDirectory: true) }
    static var screenshotSnapshotsDirectory: URL { supportDirectory.appendingPathComponent("ScreenshotSnapshots", isDirectory: true) }
    static var customBackdropDirectory: URL { supportDirectory.appendingPathComponent("custom-backdrop", isDirectory: true) }
    static var pinsDirectory: URL { supportDirectory.appendingPathComponent("Pins", isDirectory: true) }
}

@main
struct ClipboardPipelineCheck {
    @MainActor static let pasteboard = NSPasteboard.withUniqueName()

    @MainActor
    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                try await ClipboardCoordinator.checkClipboardPipeline()
                print("ClipboardPipelineCheck passed")
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("ClipboardPipelineCheck failed: \(error)\n".utf8))
                exit(1)
            }
        }
        NSApp.run()
    }
}

private final class UnreadableArtworkProvider: NSObject, NSPasteboardItemDataProvider {
    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {}
}

extension ClipboardCoordinator {
    @MainActor
    static func checkClipboardPipeline() async throws {
        let pasteboard = ClipboardPipelineCheck.pasteboard
        let coordinator = ClipboardCoordinator.shared
        let appState = AppState()
        appState.load()
        coordinator.configure(appState: appState)
        defer {
            coordinator.stop()
            appState.closePersistence()
            pasteboard.releaseGlobally()
            try? FileManager.default.removeItem(at: AppPaths.supportDirectory)
        }
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 331, pixelsHigh: 99,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        let preview = bitmap.tiffRepresentation!
        let nativeType = NSPasteboard.PasteboardType("com.adobe.illustrator.aicb")
        let nativeData = Data("grouped editable paths".utf8)
        let unreadable = NSPasteboardItem()
        unreadable.setData(preview, forType: .tiff)
        let provider = UnreadableArtworkProvider()
        unreadable.setDataProvider(provider, forTypes: [nativeType])
        pasteboard.clearContents()
        precondition(pasteboard.writeObjects([unreadable]))
        let unreadableChangeCount = pasteboard.changeCount
        coordinator.poll()
        precondition(coordinator.ingestionTask == nil && coordinator.pendingIngestion == nil)
        precondition(appState.historyTotalCount == 0)
        precondition(appState.clipboardFeedback?.message.contains("未加入历史") == true,
                     "feedback=\(String(describing: appState.clipboardFeedback)) change=\(unreadableChangeCount)->\(pasteboard.changeCount) types=\(String(describing: pasteboard.types)) paused=\(appState.settings.isMonitoringPaused)")
        precondition(pasteboard.changeCount == unreadableChangeCount)
        precondition(pasteboard.data(forType: .tiff) == preview)
        precondition(pasteboard.types?.contains(nativeType) == true)

        pasteboard.clearContents()
        let first = NSPasteboardItem()
        first.setData(nativeData, forType: nativeType)
        first.setData(preview, forType: .tiff)
        let second = NSPasteboardItem()
        second.setData(Data("second grouped object".utf8), forType: nativeType)
        precondition(pasteboard.writeObjects([first, second]))
        appState.settings.historyLimits.maximumImageBytes = Int64(preview.count) + 1
        let budgetChangeCount = pasteboard.changeCount
        coordinator.poll()
        precondition(coordinator.ingestionTask == nil && coordinator.pendingIngestion == nil)
        precondition(appState.historyTotalCount == 0)
        precondition(appState.clipboardFeedback?.message.contains("超过单张图片上限") == true)
        precondition(pasteboard.changeCount == budgetChangeCount)
        precondition(pasteboard.data(forType: nativeType) == nativeData)

        appState.settings.historyLimits = .default
        let expectedTypes = pasteboard.pasteboardItems!.map(\.types)
        let expectedData = pasteboard.pasteboardItems!.map { item in item.types.map { item.data(forType: $0) } }
        coordinator.configure(appState: appState)
        coordinator.lastChangeCount -= 1
        coordinator.poll()
        await coordinator.ingestionTask?.value
        precondition(appState.historyTotalCount == 1)
        let record = appState.records.first!
        precondition(record.contentHash.hasSuffix(".source.tiff"))
        let changeCount = pasteboard.changeCount
        let items = ClotheslineDragPayload.draggingItems(for: record)!
        precondition(pasteboard.changeCount == changeCount)
        precondition(items.map(\.types) == expectedTypes)
        precondition(items.map { item in item.types.map { item.data(forType: $0) } } == expectedData)
        pasteboard.clearContents()
        precondition(pasteboard.setString("intervening copy", forType: .string))
        precondition(coordinator.writeRecord(record))
        precondition(pasteboard.pasteboardItems!.map(\.types) == expectedTypes)
        precondition(pasteboard.pasteboardItems!.map { item in item.types.map { item.data(forType: $0) } } == expectedData)

        let imageURL = URL(fileURLWithPath: record.imagePath!)
        let snapshotURL = ClipboardImageStorage.pasteboardURL(for: imageURL)
        let snapshot = try Data(contentsOf: snapshotURL)
        for brokenSnapshot in [Data("invalid snapshot".utf8), nil] as [Data?] {
            if let brokenSnapshot {
                try brokenSnapshot.write(to: snapshotURL)
            } else {
                try FileManager.default.removeItem(at: snapshotURL)
            }
            precondition(ClotheslineDragPayload.draggingItems(for: record) == nil)
            let beforeWrite = pasteboard.changeCount
            precondition(!coordinator.writeRecord(record))
            precondition(pasteboard.changeCount == beforeWrite)
        }
        try snapshot.write(to: snapshotURL)

        pasteboard.clearContents()
        precondition(pasteboard.setData(preview, forType: .tiff))
        coordinator.poll()
        await coordinator.ingestionTask?.value
        precondition(appState.historyTotalCount == 2)
        let imageRecord = appState.records.first { !$0.contentHash.contains(".source.") }!
        let imageItems = ClotheslineDragPayload.draggingItems(for: imageRecord)!
        precondition(imageItems.count == 1)
        pasteboard.clearContents()
        precondition(pasteboard.writeObjects(imageItems))
        precondition(pasteboard.data(forType: .tiff) == preview)

        // PDF + AICB + SVG text without TIFF/PNG should be captured with PNG preview and restored verbatim.
        let pdfView = NSView(frame: NSRect(x: 0, y: 0, width: 331, height: 99))
        let pdfData = pdfView.dataWithPDF(inside: pdfView.bounds)
        let pdfItem = NSPasteboardItem()
        pdfItem.setData(nativeData, forType: nativeType)
        pdfItem.setData(pdfData, forType: .pdf)
        pdfItem.setString("<svg width=\"331\" height=\"99\"></svg>", forType: .string)
        pasteboard.clearContents()
        precondition(pasteboard.writeObjects([pdfItem]))
        coordinator.poll()
        await coordinator.ingestionTask?.value
        precondition(appState.historyTotalCount == 3)
        let pdfRecord = appState.records.first!
        precondition(pdfRecord.contentHash.hasSuffix(".source.png"))
        let pdfDragItems = ClotheslineDragPayload.draggingItems(for: pdfRecord)!
        precondition(pdfDragItems.count == 1)
        precondition(pdfDragItems[0].data(forType: nativeType) == nativeData)
        precondition(pdfDragItems[0].data(forType: .pdf) == pdfData)
        precondition(!pdfDragItems[0].types.contains(.png))
        pasteboard.clearContents()
        precondition(coordinator.writeRecord(pdfRecord))
        precondition(pasteboard.data(forType: nativeType) == nativeData)
        precondition(pasteboard.data(forType: .pdf) == pdfData)
        precondition(!(pasteboard.pasteboardItems?.first?.types.contains(.png) ?? true))

        // PNG + NSFilePromiseProvider should be stored as normal PNG (not .source) and not replay promises.
        final class PipelinePromiseDelegate: NSObject, NSFilePromiseProviderDelegate {
            func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String { "pic.png" }
            func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void) { completionHandler(nil) }
        }
        let pngData = bitmap.representation(using: .png, properties: [:])!
        let promiseDelegate = PipelinePromiseDelegate()
        let promise = NSFilePromiseProvider(fileType: "public.png", delegate: promiseDelegate)
        let promisedImageItem = NSPasteboardItem()
        promisedImageItem.setData(pngData, forType: .png)
        pasteboard.clearContents()
        precondition(pasteboard.writeObjects([promise, promisedImageItem]))
        coordinator.poll()
        await coordinator.ingestionTask?.value
        precondition(appState.historyTotalCount == 4)
        let normalPNG = appState.records.first!
        precondition(!normalPNG.contentHash.contains(".source."))
        pasteboard.clearContents()
        precondition(coordinator.writeRecord(normalPNG))
        precondition(pasteboard.data(forType: .png) == pngData)
        let restoredReceivers = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver]
        precondition((restoredReceivers ?? []).isEmpty)

        // Unreadable .png + valid .tiff should fall through to .tiff instead of aborting poll().
        let fallbackItem = NSPasteboardItem()
        fallbackItem.setDataProvider(provider, forTypes: [.png])
        fallbackItem.setData(preview, forType: .tiff)
        pasteboard.clearContents()
        precondition(pasteboard.writeObjects([fallbackItem]))
        coordinator.poll()
        await coordinator.ingestionTask?.value
        precondition(appState.historyTotalCount == 4) // same TIFF preview hash as existing normal TIFF

        // Multi-file drag produces one NSPasteboardItem per existing file.
        let fileA = AppPaths.supportDirectory.appendingPathComponent("a.txt")
        let fileB = AppPaths.supportDirectory.appendingPathComponent("b.txt")
        try Data("a".utf8).write(to: fileA)
        try Data("b".utf8).write(to: fileB)
        let multiFileRecord = try ClipboardRecordFactory.record(from: .files([fileA.path, fileB.path]))
        let fileDragItems = ClotheslineDragPayload.draggingItems(for: multiFileRecord)!
        precondition(fileDragItems.count == 2)
        precondition(fileDragItems[0].string(forType: .fileURL) == fileA.absoluteString)
        precondition(fileDragItems[1].string(forType: .fileURL) == fileB.absoluteString)
    }
}
