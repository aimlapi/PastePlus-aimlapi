import AppKit
import Foundation
import ImageIO
import PastePlusCore
import UniformTypeIdentifiers

enum AgentOutboundError: LocalizedError {
    case emptyPayload
    case agentNotFound(String)
    case applicationNotInstalled(String)
    case imageExportFailed
    case pasteDeliveryFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptyPayload:
            return L("没有可发送的文本、图片或文件路径。", "No text, image, or file path to send.")
        case let .agentNotFound(id):
            return L("未找到目标 Agent：\(id)", "Target agent not found: \(id)")
        case let .applicationNotInstalled(name):
            return L("未在本机找到桌面应用「\(name)」。", "Desktop app \"\(name)\" was not found on this Mac.")
        case .imageExportFailed:
            return L("无法导出用于 AI 的图片。", "Unable to export the image for AI.")
        case let .pasteDeliveryFailed(name):
            return L("无法将内容粘贴到「\(name)」。", "Failed to paste content into \"\(name)\".")
        }
    }
}

/// 负责向已注册桌面 AI 应用发送内容，或生成 CLI 工具可识别的 `@path` 引用文本。
@MainActor
enum AgentOutboundService {
    private nonisolated static let exportTTL: TimeInterval = 24 * 60 * 60
    private nonisolated static let pruneMinInterval: TimeInterval = 10 * 60
    private nonisolated static let pruneLock = NSLock()
    private nonisolated(unsafe) static var lastPruneDate: Date?
    private nonisolated(unsafe) static var isPruningExports = false

    nonisolated static var exportsDirectoryURL: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches", isDirectory: true)
        return caches
            .appendingPathComponent("PastePlus", isDirectory: true)
            .appendingPathComponent("AgentExports", isDirectory: true)
    }

    // MARK: - Discovery

    static func installedDesktopAgents(custom: [AgentDescriptor]) -> [AgentDescriptor] {
        AgentRegistry.mergedDescriptors(custom: custom).filter { descriptor in
            let supportsPaste = descriptor.capabilities.contains(.acceptsImagePaste)
                || descriptor.capabilities.contains(.acceptsTextPaste)
            guard supportsPaste else { return false }
            return applicationURL(for: descriptor) != nil
        }
    }

    nonisolated static func installedCLIAgents(custom: [AgentDescriptor]) -> [(descriptor: AgentDescriptor, executableURL: URL)] {
        AgentRegistry.mergedDescriptors(custom: custom).compactMap { descriptor in
            guard descriptor.capabilities.contains(.acceptsCLIPathReference) else { return nil }
            guard let url = executableURL(for: descriptor) else { return nil }
            return (descriptor, url)
        }
    }

    static func applicationURL(for descriptor: AgentDescriptor) -> URL? {
        for bundleID in descriptor.macosBundleIdentifiers where !bundleID.isEmpty {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                return url
            }
        }
        let appDirs = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        ]
        for appName in descriptor.macosAppNames where !appName.isEmpty {
            let normalized = appName.hasSuffix(".app") ? appName : "\(appName).app"
            for dir in appDirs {
                let candidate = dir.appendingPathComponent(normalized, isDirectory: true)
                if FileManager.default.fileExists(atPath: candidate.path) {
                    return candidate
                }
            }
        }
        return nil
    }

    nonisolated static func executableURL(for descriptor: AgentDescriptor) -> URL? {
        for command in descriptor.cliCommandNames where !command.isEmpty {
            if let found = resolveExecutableInStandardPaths(command) {
                return found
            }
        }
        return nil
    }

    nonisolated static func resolveExecutableInStandardPaths(_ command: String) -> URL? {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let fm = FileManager.default
        if trimmed.contains("/") {
            let expanded = (trimmed as NSString).expandingTildeInPath
            return fm.isExecutableFile(atPath: expanded) ? URL(fileURLWithPath: expanded) : nil
        }

        var searchDirs: [String] = []
        if let envPath = ProcessInfo.processInfo.environment["PATH"] {
            searchDirs.append(contentsOf: envPath.split(separator: ":").map(String.init))
        }
        let home = fm.homeDirectoryForCurrentUser.path
        searchDirs.append(contentsOf: [
            "\(home)/.local/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.npm-global/bin",
            "\(home)/.opencode/bin",
            "\(home)/.bun/bin"
        ])

        var seen = Set<String>()
        for dir in searchDirs where !dir.isEmpty && seen.insert(dir).inserted {
            let candidate = URL(fileURLWithPath: dir, isDirectory: true).appendingPathComponent(trimmed).path
            if fm.isExecutableFile(atPath: candidate) {
                return URL(fileURLWithPath: candidate)
            }
        }
        return nil
    }

    static func runningApplication(for descriptor: AgentDescriptor) -> NSRunningApplication? {
        let apps = NSWorkspace.shared.runningApplications
        for bundleID in descriptor.macosBundleIdentifiers where !bundleID.isEmpty {
            if let match = apps.first(where: { $0.bundleIdentifier == bundleID }) {
                return match
            }
        }
        return nil
    }

    // MARK: - Outbound Delivery

    static func sendRecord(
        _ record: ClipboardRecord,
        to agentID: String,
        appState: AppState,
        completion: @escaping @MainActor (Result<String, Error>) -> Void
    ) {
        let custom = appState.settings.customAgentDescriptors
        guard let descriptor = AgentRegistry.descriptor(id: agentID, custom: custom) else {
            completion(.failure(AgentOutboundError.agentNotFound(agentID)))
            return
        }

        // CLI-only agent: copy formatted @path reference directly to pasteboard.
        if !descriptor.capabilities.contains(.acceptsImagePaste),
           !descriptor.capabilities.contains(.acceptsTextPaste),
           descriptor.capabilities.contains(.acceptsCLIPathReference) {
            copyCLIReferenceAsync(for: record, agentID: agentID, appState: appState, completion: completion)
            return
        }

        guard record.kind == .image, let imagePath = record.imagePath else {
            deliverRecordToDesktopApp(record, descriptor: descriptor, completion: completion)
            return
        }

        let maxEdge = appState.settings.agentImageMaxPixelEdge
        let limits = appState.settings.historyLimits
        Task.detached(priority: .userInitiated) {
            let preparedRecord: ClipboardRecord
            if let rawData = try? Data(contentsOf: URL(fileURLWithPath: imagePath)) {
                let downscaled = Self.downscalePNGIfNeeded(rawData, maxPixelEdge: maxEdge)
                if downscaled != rawData {
                    let ext = Self.inferredImageExtension(for: downscaled)
                    if let tempRecord = try? ClipboardRecordFactory.record(
                        from: .image(data: downscaled, fileExtension: ext, pasteboardData: nil),
                        limits: limits
                    ) {
                        preparedRecord = Self.recordForTransientImage(downscaled, base: tempRecord, fileExtension: ext) ?? record
                    } else {
                        preparedRecord = record
                    }
                } else {
                    preparedRecord = record
                }
            } else {
                preparedRecord = record
            }

            await MainActor.run {
                deliverRecordToDesktopApp(preparedRecord, descriptor: descriptor, completion: completion)
            }
        }
    }

    static func sendImageData(
        _ pngData: Data,
        to agentID: String,
        appState: AppState,
        completion: @escaping @MainActor (Result<String, Error>) -> Void
    ) {
        let custom = appState.settings.customAgentDescriptors
        guard let descriptor = AgentRegistry.descriptor(id: agentID, custom: custom) else {
            completion(.failure(AgentOutboundError.agentNotFound(agentID)))
            return
        }

        let maxEdge = appState.settings.agentImageMaxPixelEdge
        let limits = appState.settings.historyLimits
        let acceptsImagePaste = descriptor.capabilities.contains(.acceptsImagePaste)

        Task.detached(priority: .userInitiated) {
            let optimizedData = Self.downscalePNGIfNeeded(pngData, maxPixelEdge: maxEdge)
            let ext = Self.inferredImageExtension(for: optimizedData)

            if acceptsImagePaste {
                let prepared: ClipboardRecord?
                if let baseRecord = try? ClipboardRecordFactory.record(
                    from: .image(data: optimizedData, fileExtension: ext, pasteboardData: nil),
                    limits: limits
                ) {
                    prepared = Self.recordForTransientImage(optimizedData, base: baseRecord, fileExtension: ext)
                } else {
                    prepared = nil
                }

                await MainActor.run {
                    guard let record = prepared else {
                        completion(.failure(AgentOutboundError.imageExportFailed))
                        return
                    }
                    deliverRecordToDesktopApp(record, descriptor: descriptor, completion: completion)
                }
                return
            }

            guard let exportedURL = Self.writeExportImageFile(optimizedData, prefix: "capture", fileExtension: ext) else {
                await MainActor.run {
                    completion(.failure(AgentOutboundError.imageExportFailed))
                }
                return
            }

            let formatted = descriptor.pathReferenceStyle.format(path: exportedURL.path)
            let displayName = descriptor.displayName
            let fileName = exportedURL.lastPathComponent
            await MainActor.run {
                _ = ClipboardCoordinator.shared.writeString(formatted, policy: .ignore)
                completion(.success(L(
                    "已复制 \(displayName) 路径引用：\(fileName)",
                    "Copied \(displayName) path reference: \(fileName)"
                )))
            }
        }
    }

    static func copyCLIReferenceAsync(
        for record: ClipboardRecord,
        agentID: String,
        appState: AppState,
        completion: @escaping @MainActor (Result<String, Error>) -> Void
    ) {
        let custom = appState.settings.customAgentDescriptors
        guard let descriptor = AgentRegistry.descriptor(id: agentID, custom: custom) else {
            completion(.failure(AgentOutboundError.agentNotFound(agentID)))
            return
        }
        let maxEdge = appState.settings.agentImageMaxPixelEdge
        let displayName = descriptor.displayName
        let style = descriptor.pathReferenceStyle

        Task.detached(priority: .userInitiated) {
            let result: Result<String, Error> = {
                let pathToReference: String?
                switch record.kind {
                case .image:
                    guard let imagePath = record.imagePath,
                          let data = try? Data(contentsOf: URL(fileURLWithPath: imagePath)),
                          let exported = exportPNGFile(data, maxPixelEdge: maxEdge, prefix: "clip") else {
                        return .failure(AgentOutboundError.imageExportFailed)
                    }
                    pathToReference = exported.path
                case .file:
                    pathToReference = record.text?
                        .components(separatedBy: .newlines)
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .first { !$0.isEmpty }
                case .text, .link:
                    guard let text = record.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        return .failure(AgentOutboundError.emptyPayload)
                    }
                    guard let exported = exportTextFile(text, prefix: "snippet") else {
                        return .failure(AgentOutboundError.emptyPayload)
                    }
                    pathToReference = exported.path
                }
                guard let resolvedPath = pathToReference else {
                    return .failure(AgentOutboundError.emptyPayload)
                }
                return .success(style.format(path: resolvedPath))
            }()

            await MainActor.run {
                switch result {
                case let .success(formatted):
                    _ = ClipboardCoordinator.shared.writeString(formatted, policy: .ignore)
                    completion(.success(L(
                        "已复制 \(displayName) 引用，可直接粘贴到终端。",
                        "Copied \(displayName) reference to paste into terminal."
                    )))
                case let .failure(error):
                    completion(.failure(error))
                }
            }
        }
    }

    static func copyCLIReferenceAsync(
        forImageData pngData: Data,
        agentID: String,
        appState: AppState,
        completion: @escaping @MainActor (Result<String, Error>) -> Void
    ) {
        let custom = appState.settings.customAgentDescriptors
        guard let descriptor = AgentRegistry.descriptor(id: agentID, custom: custom) else {
            completion(.failure(AgentOutboundError.agentNotFound(agentID)))
            return
        }
        let maxEdge = appState.settings.agentImageMaxPixelEdge
        let displayName = descriptor.displayName
        let style = descriptor.pathReferenceStyle

        Task.detached(priority: .userInitiated) {
            guard let url = exportPNGFile(pngData, maxPixelEdge: maxEdge, prefix: "capture") else {
                await MainActor.run { completion(.failure(AgentOutboundError.imageExportFailed)) }
                return
            }
            let formatted = style.format(path: url.path)
            let fileName = url.lastPathComponent
            await MainActor.run {
                _ = ClipboardCoordinator.shared.writeString(formatted, policy: .ignore)
                completion(.success(L(
                    "已复制 \(displayName) 路径引用：\(fileName)",
                    "Copied \(displayName) path reference: \(fileName)"
                )))
            }
        }
    }

    static func copyCLIReference(
        for record: ClipboardRecord,
        agentID: String,
        appState: AppState
    ) -> Result<String, Error> {
        let custom = appState.settings.customAgentDescriptors
        guard let descriptor = AgentRegistry.descriptor(id: agentID, custom: custom) else {
            return .failure(AgentOutboundError.agentNotFound(agentID))
        }

        let pathToReference: String?
        switch record.kind {
        case .image:
            guard let imagePath = record.imagePath,
                  let data = try? Data(contentsOf: URL(fileURLWithPath: imagePath)),
                  let exported = exportPNGFile(data, maxPixelEdge: appState.settings.agentImageMaxPixelEdge, prefix: "clip") else {
                return .failure(AgentOutboundError.imageExportFailed)
            }
            pathToReference = exported.path
        case .file:
            pathToReference = record.text?
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
        case .text, .link:
            guard let text = record.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return .failure(AgentOutboundError.emptyPayload)
            }
            guard let exported = exportTextFile(text, prefix: "snippet") else {
                return .failure(AgentOutboundError.emptyPayload)
            }
            pathToReference = exported.path
        }

        guard let resolvedPath = pathToReference else {
            return .failure(AgentOutboundError.emptyPayload)
        }
        let formatted = descriptor.pathReferenceStyle.format(path: resolvedPath)
        _ = ClipboardCoordinator.shared.writeString(formatted, policy: .ignore)
        return .success(L(
            "已复制 \(descriptor.displayName) 引用，可直接粘贴到终端。",
            "Copied \(descriptor.displayName) reference to paste into terminal."
        ))
    }

    static func copyCLIReference(
        forImageData pngData: Data,
        agentID: String,
        appState: AppState
    ) -> Result<String, Error> {
        let custom = appState.settings.customAgentDescriptors
        guard let descriptor = AgentRegistry.descriptor(id: agentID, custom: custom) else {
            return .failure(AgentOutboundError.agentNotFound(agentID))
        }
        guard let url = exportPNGFile(pngData, maxPixelEdge: appState.settings.agentImageMaxPixelEdge, prefix: "capture") else {
            return .failure(AgentOutboundError.imageExportFailed)
        }
        let formatted = descriptor.pathReferenceStyle.format(path: url.path)
        _ = ClipboardCoordinator.shared.writeString(formatted, policy: .ignore)
        return .success(L(
            "已复制 \(descriptor.displayName) 路径引用：\(url.lastPathComponent)",
            "Copied \(descriptor.displayName) path reference: \(url.lastPathComponent)"
        ))
    }

    // MARK: - Helpers

    private static func deliverRecordToDesktopApp(
        _ record: ClipboardRecord,
        descriptor: AgentDescriptor,
        completion: @escaping @MainActor (Result<String, Error>) -> Void
    ) {
        if let running = runningApplication(for: descriptor) {
            PasteController.paste(record: record, targetApplication: running, source: "agentOutbound") { outcome in
                switch outcome {
                case .pasted:
                    completion(.success(L("已发送到 \(descriptor.displayName)。", "Sent to \(descriptor.displayName).")))
                case .copiedNoTarget, .copiedNeedsPermission:
                    completion(.success(L(
                        "已复制内容并切至 \(descriptor.displayName)，请按 ⌘V 粘贴。",
                        "Copied and focused \(descriptor.displayName). Press ⌘V to paste."
                    )))
                case .writeFailed, .activationFailed:
                    completion(.failure(AgentOutboundError.pasteDeliveryFailed(descriptor.displayName)))
                }
            }
            return
        }

        guard let appURL = applicationURL(for: descriptor) else {
            completion(.failure(AgentOutboundError.applicationNotInstalled(descriptor.displayName)))
            return
        }

        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: appURL, configuration: config) { runningApp, error in
            Task { @MainActor in
                if let error {
                    completion(.failure(error))
                    return
                }
                guard let runningApp else {
                    completion(.failure(AgentOutboundError.applicationNotInstalled(descriptor.displayName)))
                    return
                }
                // Give freshly cold-launched Electron/Swift apps a brief beat to mount their composer before pasting.
                try? await Task.sleep(for: .milliseconds(320))
                PasteController.paste(record: record, targetApplication: runningApp, source: "agentOutboundLaunch") { outcome in
                    switch outcome {
                    case .pasted:
                        completion(.success(L("已启动并发送到 \(descriptor.displayName)。", "Launched and sent to \(descriptor.displayName).")))
                    case .copiedNoTarget, .copiedNeedsPermission:
                        completion(.success(L(
                            "已打开 \(descriptor.displayName) 并复制内容，请按 ⌘V 粘贴。",
                            "Opened \(descriptor.displayName) and copied content. Press ⌘V to paste."
                        )))
                    case .writeFailed, .activationFailed:
                        completion(.failure(AgentOutboundError.pasteDeliveryFailed(descriptor.displayName)))
                    }
                }
            }
        }
    }

    nonisolated private static func inferredImageExtension(for data: Data) -> String {
        if data.count >= 3 {
            let bytes = [UInt8](data.prefix(3))
            if bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF {
                return "jpg"
            }
        }
        return "png"
    }

    nonisolated private static func recordForTransientImage(
        _ imageData: Data,
        base: ClipboardRecord,
        fileExtension: String
    ) -> ClipboardRecord? {
        guard let fileURL = writeExportImageFile(imageData, prefix: "send", fileExtension: fileExtension) else {
            return nil
        }
        var updated = base
        updated.imagePath = fileURL.path
        return updated
    }

    nonisolated private static func writeExportImageFile(
        _ data: Data,
        prefix: String,
        fileExtension: String
    ) -> URL? {
        let dir = exportsDirectoryURL
        scheduleExportPruning(in: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = Int(Date().timeIntervalSince1970)
        let shortID = UUID().uuidString.prefix(8).lowercased()
        let fileURL = dir.appendingPathComponent("\(prefix)-\(stamp)-\(shortID).\(fileExtension)")
        do {
            try data.write(to: fileURL, options: [.atomic])
            return fileURL
        } catch {
            return nil
        }
    }

    nonisolated static func exportPNGFile(_ data: Data, maxPixelEdge: Int, prefix: String) -> URL? {
        let scaled = downscalePNGIfNeeded(data, maxPixelEdge: maxPixelEdge)
        let ext = inferredImageExtension(for: scaled)
        return writeExportImageFile(scaled, prefix: prefix, fileExtension: ext)
    }

    nonisolated private static func exportTextFile(_ text: String, prefix: String) -> URL? {
        let dir = exportsDirectoryURL
        scheduleExportPruning(in: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = Int(Date().timeIntervalSince1970)
        let shortID = UUID().uuidString.prefix(8).lowercased()
        let fileURL = dir.appendingPathComponent("\(prefix)-\(stamp)-\(shortID).txt")
        do {
            try Data(text.utf8).write(to: fileURL, options: [.atomic])
            return fileURL
        } catch {
            return nil
        }
    }

    nonisolated private static func scheduleExportPruning(in directory: URL) {
        let now = Date()
        let shouldRun: Bool = pruneLock.withLock {
            if isPruningExports {
                return false
            }
            if let last = lastPruneDate, now.timeIntervalSince(last) < pruneMinInterval {
                return false
            }
            isPruningExports = true
            lastPruneDate = now
            return true
        }
        guard shouldRun else { return }
        DispatchQueue.global(qos: .utility).async {
            defer {
                pruneLock.withLock { isPruningExports = false }
            }
            pruneExpiredExports(in: directory)
        }
    }

    nonisolated static func pruneExpiredExports(in directory: URL) {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let cutoff = Date().addingTimeInterval(-exportTTL)
        for url in urls {
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            if let modifiedAt = values?.contentModificationDate, modifiedAt < cutoff {
                try? fm.removeItem(at: url)
            }
        }
    }

    /// 直接从 CGImage 按长边上限一次性缩放并编码为 PNG，避免「全尺寸编码 → 再解码缩图 → 再编码」双重峰值开销。
    nonisolated static func downscaleCGImageToPNG(_ image: CGImage, maxPixelEdge: Int) -> Data? {
        let limit = min(max(maxPixelEdge, 640), 4096)
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }
        let maxDim = max(width, height)
        let targetImage: CGImage
        if maxDim > limit {
            let scale = Double(limit) / Double(maxDim)
            let targetW = max(1, Int((Double(width) * scale).rounded()))
            let targetH = max(1, Int((Double(height) * scale).rounded()))
            let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            if let ctx = CGContext(
                data: nil,
                width: targetW,
                height: targetH,
                bitsPerComponent: 8,
                bytesPerRow: targetW * 4,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            ) {
                ctx.interpolationQuality = .high
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
                targetImage = ctx.makeImage() ?? image
            } else {
                targetImage = image
            }
        } else {
            targetImage = image
        }
        guard let output = CFDataCreateMutable(nil, 0),
              let dest = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, targetImage, nil)
        guard CGImageDestinationFinalize(dest) else {
            return nil
        }
        return output as Data
    }

    nonisolated static func downscalePNGIfNeeded(_ data: Data, maxPixelEdge: Int) -> Data {
        let limit = min(max(maxPixelEdge, 640), 4096)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return data
        }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let orientation = (props?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let maxDimension = max(width, height)
        let sourceType = CGImageSourceGetType(source) as String?
        let isPNGOrJPEG = sourceType == UTType.png.identifier || sourceType == UTType.jpeg.identifier

        if isPNGOrJPEG, orientation == 1, maxDimension > 0, maxDimension <= limit {
            return data
        }

        let effectiveMax = maxDimension > 0 ? min(maxDimension, limit) : limit
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: effectiveMax,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return data
        }

        let targetUTI: CFString = (sourceType == UTType.jpeg.identifier)
            ? (UTType.jpeg.identifier as CFString)
            : (UTType.png.identifier as CFString)
        guard let output = CFDataCreateMutable(nil, 0),
              let dest = CGImageDestinationCreateWithData(output, targetUTI, 1, nil) else {
            return data
        }
        if targetUTI == (UTType.jpeg.identifier as CFString) {
            let destProps: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.9]
            CGImageDestinationAddImage(dest, image, destProps as CFDictionary)
        } else {
            CGImageDestinationAddImage(dest, image, nil)
        }
        guard CGImageDestinationFinalize(dest) else {
            return data
        }
        return output as Data
    }
}
