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
        }
    }
}

/// 负责向已注册桌面 AI 应用发送内容，或生成 CLI 工具可识别的 `@path` 引用文本。
@MainActor
enum AgentOutboundService {
    private nonisolated static let exportTTL: TimeInterval = 24 * 60 * 60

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
            completion(copyCLIReference(for: record, agentID: agentID, appState: appState))
            return
        }

        let maxEdge = appState.settings.agentImageMaxPixelEdge
        let preparedRecord: ClipboardRecord
        if record.kind == .image,
           let path = record.imagePath,
           let rawData = try? Data(contentsOf: URL(fileURLWithPath: path)) {
            let downscaled = Self.downscalePNGIfNeeded(rawData, maxPixelEdge: maxEdge)
            if downscaled != rawData,
               let tempRecord = try? ClipboardRecordFactory.record(
                   from: .image(data: downscaled, fileExtension: "png", pasteboardData: nil),
                   limits: appState.settings.historyLimits
               ) {
                // Persist temporary PNG file if needed, or copy raw image data via ClipboardCoordinator.
                preparedRecord = recordForTransientImage(downscaled, base: tempRecord) ?? record
            } else {
                preparedRecord = record
            }
        } else {
            preparedRecord = record
        }

        deliverRecordToDesktopApp(preparedRecord, descriptor: descriptor, completion: completion)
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
        let optimizedData = downscalePNGIfNeeded(pngData, maxPixelEdge: maxEdge)
        guard !descriptor.capabilities.contains(.acceptsImagePaste) else {
            guard let baseRecord = try? ClipboardRecordFactory.record(
                from: .image(data: optimizedData, fileExtension: "png", pasteboardData: nil),
                limits: appState.settings.historyLimits
            ),
            let record = recordForTransientImage(optimizedData, base: baseRecord) else {
                completion(.failure(AgentOutboundError.imageExportFailed))
                return
            }
            deliverRecordToDesktopApp(record, descriptor: descriptor, completion: completion)
            return
        }

        completion(copyCLIReference(forImageData: optimizedData, agentID: agentID, appState: appState))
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
                    completion(.failure(AgentOutboundError.emptyPayload))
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
                        completion(.failure(AgentOutboundError.emptyPayload))
                    }
                }
            }
        }
    }

    private static func recordForTransientImage(_ pngData: Data, base: ClipboardRecord) -> ClipboardRecord? {
        guard let fileURL = exportPNGFile(pngData, maxPixelEdge: 4096, prefix: "send") else {
            return nil
        }
        var updated = base
        updated.imagePath = fileURL.path
        return updated
    }

    nonisolated static func exportPNGFile(_ data: Data, maxPixelEdge: Int, prefix: String) -> URL? {
        let dir = exportsDirectoryURL
        pruneExpiredExports(in: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let scaled = downscalePNGIfNeeded(data, maxPixelEdge: maxPixelEdge)
        let stamp = Int(Date().timeIntervalSince1970)
        let shortID = UUID().uuidString.prefix(8).lowercased()
        let fileURL = dir.appendingPathComponent("\(prefix)-\(stamp)-\(shortID).png")
        do {
            try scaled.write(to: fileURL, options: [.atomic])
            return fileURL
        } catch {
            return nil
        }
    }

    nonisolated private static func exportTextFile(_ text: String, prefix: String) -> URL? {
        let dir = exportsDirectoryURL
        pruneExpiredExports(in: dir)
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

    nonisolated static func downscalePNGIfNeeded(_ data: Data, maxPixelEdge: Int) -> Data {
        let limit = min(max(maxPixelEdge, 640), 4096)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return data
        }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let maxDimension = max(width, height)
        let isPNG = UTType.png.identifier == (CGImageSourceGetType(source) as String?)
        if isPNG, maxDimension > 0, maxDimension <= limit {
            return data
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: limit,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        let cgImage: CGImage?
        if maxDimension > limit {
            cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        } else {
            cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        guard let image = cgImage,
              let output = CFDataCreateMutable(nil, 0),
              let dest = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
            return data
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else {
            return data
        }
        return output as Data
    }
}
