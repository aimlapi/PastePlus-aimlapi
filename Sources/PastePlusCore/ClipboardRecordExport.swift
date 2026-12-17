import Foundation
import UniformTypeIdentifiers

/// 导出原始历史内容，不覆盖用户已有文件。
public enum ClipboardRecordExport {
    /// 若 `.file` 记录仅包含单个已存在的图片文件，返回其 URL；否则返回 nil。
    public static func singleImageFileURL(
        for record: ClipboardRecord,
        fileManager: FileManager = .default
    ) -> URL? {
        guard record.kind == .file, let text = record.text else { return nil }
        let paths = text
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard paths.count == 1 else { return nil }
        let path = paths[0]
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: path, isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            return nil
        }
        let url = URL(fileURLWithPath: path)
        guard let type = UTType(filenameExtension: url.pathExtension),
              type.conforms(to: .image) else {
            return nil
        }
        return url
    }

    /// 记录是否可按图片导出（图片记录本身，或指向单个已存在图片文件的文件记录）。
    public static func isImageExportable(
        _ record: ClipboardRecord,
        fileManager: FileManager = .default
    ) -> Bool {
        record.kind == .image || singleImageFileURL(for: record, fileManager: fileManager) != nil
    }

    /// 默认导出目录：系统「下载」文件夹。
    public static func defaultDirectory(fileManager: FileManager = .default) -> URL {
        fileManager.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
    }

    /// 仅解析显式配置的保存目录；为空、无效、被文件占用或不可写时返回 nil（不回退到默认目录）。
    public static func resolvedConfiguredDirectory(
        configuredPath: String,
        fileManager: FileManager = .default
    ) -> URL? {
        let trimmed = configuredPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let expanded = (trimmed as NSString).expandingTildeInPath
        let candidate = URL(fileURLWithPath: expanded, isDirectory: true)
        return ensureWritableDirectory(candidate, fileManager: fileManager) ? candidate : nil
    }

    /// 解析直接保存的目标目录：优先使用预设目录，其次使用默认导出目录；均未配置或不可用时返回 nil。
    public static func resolvedDirectSaveDirectory(
        presetSaveDirectoryPath: String? = nil,
        exportDirectoryPath: String,
        fileManager: FileManager = .default
    ) -> URL? {
        if let presetPath = presetSaveDirectoryPath,
           let resolvedPreset = resolvedConfiguredDirectory(configuredPath: presetPath, fileManager: fileManager) {
            return resolvedPreset
        }
        return resolvedConfiguredDirectory(configuredPath: exportDirectoryPath, fileManager: fileManager)
    }

    /// 解析用户配置的导出目录；缺失时自动创建，路径无效、被文件占用或不可写时回退到默认目录。
    public static func resolvedDirectory(
        configuredPath: String,
        fallbackDirectory: URL? = nil,
        fileManager: FileManager = .default
    ) -> URL {
        if let configured = resolvedConfiguredDirectory(configuredPath: configuredPath, fileManager: fileManager) {
            return configured
        }
        let fallback = fallbackDirectory ?? defaultDirectory(fileManager: fileManager)
        _ = ensureWritableDirectory(fallback, fileManager: fileManager)
        return fallback
    }

    /// 先准备临时文件，再以不覆盖方式移动到最终路径。
    public static func save(
        _ record: ClipboardRecord,
        to directory: URL,
        imageFormat: ImageExportFormat = .png,
        fileManager: FileManager = .default
    ) throws -> URL {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporary = directory.appendingPathComponent(".PastePlus-\(UUID().uuidString).tmp")
        defer { try? fileManager.removeItem(at: temporary) }

        let pathExtension = try writePayload(
            of: record,
            to: temporary,
            imageFormat: imageFormat,
            fileManager: fileManager
        )

        return try moveNonOverwriting(
            temporary: temporary,
            directory: directory,
            baseName: "PastePlus-\(record.id.uuidString)",
            pathExtension: pathExtension,
            fileManager: fileManager
        )
    }

    /// 导出到用户指定路径（另存为），允许覆盖用户已在保存面板确认的同名文件。
    public static func export(
        _ record: ClipboardRecord,
        to destination: URL,
        imageFormat: ImageExportFormat = .png,
        fileManager: FileManager = .default
    ) throws {
        let directory = destination.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporary = directory.appendingPathComponent(".PastePlus-\(UUID().uuidString).tmp")
        defer { try? fileManager.removeItem(at: temporary) }

        _ = try writePayload(
            of: record,
            to: temporary,
            imageFormat: imageFormat,
            fileManager: fileManager
        )

        if fileManager.fileExists(atPath: destination.path) {
            _ = try fileManager.replaceItemAt(destination, withItemAt: temporary)
        } else {
            try fileManager.moveItem(at: temporary, to: destination)
        }
    }

    private static func writePayload(
        of record: ClipboardRecord,
        to temporary: URL,
        imageFormat: ImageExportFormat,
        fileManager: FileManager
    ) throws -> String {
        switch record.kind {
        case .image:
            guard let path = record.imagePath else { throw CocoaError(.fileNoSuchFile) }
            return try writeImageFile(at: URL(fileURLWithPath: path), to: temporary, imageFormat: imageFormat, fileManager: fileManager)
        case .file:
            if let imageURL = singleImageFileURL(for: record, fileManager: fileManager) {
                return try writeImageFile(at: imageURL, to: temporary, imageFormat: imageFormat, fileManager: fileManager)
            }
            guard let text = record.text ?? record.urlString else { throw CocoaError(.fileReadCorruptFile) }
            try Data(text.utf8).write(to: temporary, options: .atomic)
            return "txt"
        case .text, .link:
            guard let text = record.text ?? record.urlString else { throw CocoaError(.fileReadCorruptFile) }
            try Data(text.utf8).write(to: temporary, options: .atomic)
            return "txt"
        }
    }

    private static func writeImageFile(
        at source: URL,
        to temporary: URL,
        imageFormat: ImageExportFormat,
        fileManager: FileManager
    ) throws -> String {
        if imageFormat.matches(fileExtension: source.pathExtension) {
            try fileManager.copyItem(at: source, to: temporary)
            return source.pathExtension
        }
        let transcoded = try ImageExportEncoder.transcode(from: source, format: imageFormat)
        try transcoded.write(to: temporary, options: .atomic)
        return imageFormat.pathExtension
    }

    /// 按配置目录导出历史记录；若自定义目录写入失败则回退到系统「下载」目录。
    public static func save(
        _ record: ClipboardRecord,
        configuredPath: String,
        imageFormat: ImageExportFormat = .png,
        fallbackDirectory: URL? = nil,
        fileManager: FileManager = .default
    ) throws -> URL {
        try saveWithFallback(
            configuredPath: configuredPath,
            fallbackDirectory: fallbackDirectory,
            fileManager: fileManager
        ) { target in
            try save(record, to: target, imageFormat: imageFormat, fileManager: fileManager)
        }
    }

    /// 将原始图片字节写入指定目录，不覆盖同名文件（用于未关联历史的钉图直接下载）。
    public static func saveImageData(
        _ data: Data,
        pathExtension: String = "png",
        baseName: String? = nil,
        to directory: URL,
        fileManager: FileManager = .default
    ) throws -> URL {
        guard !data.isEmpty else { throw CocoaError(.fileWriteUnknown) }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporary = directory.appendingPathComponent(".PastePlus-\(UUID().uuidString).tmp")
        defer { try? fileManager.removeItem(at: temporary) }
        try data.write(to: temporary, options: .atomic)

        let trimmedBase = baseName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedBase = (trimmedBase?.isEmpty == false)
            ? trimmedBase!
            : "PastePlus-\(UUID().uuidString)"
        return try moveNonOverwriting(
            temporary: temporary,
            directory: directory,
            baseName: resolvedBase,
            pathExtension: pathExtension,
            fileManager: fileManager
        )
    }

    /// 按配置目录保存图片字节；自定义目录不可用时自动回退到系统「下载」目录。
    public static func saveImageData(
        _ data: Data,
        pathExtension: String = "png",
        baseName: String? = nil,
        configuredPath: String,
        fallbackDirectory: URL? = nil,
        fileManager: FileManager = .default
    ) throws -> URL {
        try saveWithFallback(
            configuredPath: configuredPath,
            fallbackDirectory: fallbackDirectory,
            fileManager: fileManager
        ) { target in
            try saveImageData(
                data,
                pathExtension: pathExtension,
                baseName: baseName,
                to: target,
                fileManager: fileManager
            )
        }
    }

    private static func saveWithFallback(
        configuredPath: String,
        fallbackDirectory: URL?,
        fileManager: FileManager,
        operation: (URL) throws -> URL
    ) throws -> URL {
        let fallback = fallbackDirectory ?? defaultDirectory(fileManager: fileManager)
        let target = resolvedDirectory(
            configuredPath: configuredPath,
            fallbackDirectory: fallback,
            fileManager: fileManager
        )
        do {
            return try operation(target)
        } catch {
            guard target.standardizedFileURL != fallback.standardizedFileURL else {
                throw error
            }
            return try operation(fallback)
        }
    }

    private static func ensureWritableDirectory(_ directory: URL, fileManager: FileManager) -> Bool {
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: directory.path, isDirectory: &isDirectory) {
            guard isDirectory.boolValue else { return false }
        } else {
            do {
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            } catch {
                return false
            }
        }
        return fileManager.isWritableFile(atPath: directory.path)
    }

    private static func moveNonOverwriting(
        temporary: URL,
        directory: URL,
        baseName: String,
        pathExtension: String,
        fileManager: FileManager
    ) throws -> URL {
        var suffix = 0
        while true {
            let name = suffix == 0 ? baseName : "\(baseName)-\(suffix)"
            var destination = directory.appendingPathComponent(name)
            if !pathExtension.isEmpty { destination.appendPathExtension(pathExtension) }
            do {
                try fileManager.moveItem(at: temporary, to: destination)
                return destination
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                suffix += 1
            }
        }
    }
}
