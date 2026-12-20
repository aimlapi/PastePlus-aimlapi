import Foundation

/// 剪贴板图片文件识别与采集分流策略（纯核心逻辑，便于单元测试与跨层共用）。
public enum ClipboardImageFileClassifier {
    /// 支持归类到「图片」与拼图源的常见位图/现代图片扩展名（小写，不含点号）。
    public static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp", "tif", "tiff"
    ]

    /// 确定性排序的扩展名列表，用于生成稳定 SQL 条件。
    public static let imageExtensionsSorted: [String] = [
        "bmp", "gif", "heic", "heif", "jpeg", "jpg", "png", "tif", "tiff", "webp"
    ]

    /// 判断路径扩展名是否属于图片文件。
    public static func isImageFilePath(_ path: String) -> Bool {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let ext = (trimmed as NSString).pathExtension.lowercased()
        return !ext.isEmpty && imageExtensions.contains(ext)
    }

    /// 从换行分隔的文件路径文本中提取全部图片文件路径。
    public static func imageFilePaths(inFileRecordText text: String?) -> [String] {
        guard let text, !text.isEmpty else { return [] }
        return text
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.hasPrefix("/") && isImageFilePath($0) }
    }

    /// 判断一条剪贴板记录是否应归类到「图片」（含真实 `.image` 记录，以及包含图片文件的 `.file` 记录）。
    public static func matchesImageCategory(kind: ClipboardKind, text: String?) -> Bool {
        switch kind {
        case .image:
            return true
        case .file:
            return !imageFilePaths(inFileRecordText: text).isEmpty
        case .text, .link:
            return false
        }
    }

    public static func matchesImageCategory(_ record: ClipboardRecord) -> Bool {
        matchesImageCategory(kind: record.kind, text: record.text)
    }

    /// 供 SQLite 查询 `HistoryQuery.Kind.image` 使用的纯标准 SQL 条件（匹配 `text` 中任意一行以常见图片扩展名结尾）。
    public static let sqliteFileTextImageCondition: String = {
        let clauses = imageExtensionsSorted.map { ext in
            "(lower(coalesce(text, '')) || char(10)) LIKE '%.\(ext)' || char(10) || '%'"
        }
        return "(" + clauses.joined(separator: " OR ") + ")"
    }()
}

/// 剪贴板包含 `file-url` 时的采集决策。
public enum ClipboardFileCaptureDecision: Equatable, Sendable {
    /// 按普通文件记录仅保存路径（例如访达复制文件，或任意应用复制的非图片文件/多文件）。
    case files
    /// 按真实图片入库：优先读取该路径的原始图片字节，读不到或超限时视 `fallbackToPasteboardBitmap` 决定是否回退到剪贴板位图，仍失败则回退 `.files`。
    case imageFile(path: String, fallbackToPasteboardBitmap: Bool)
}

public enum ClipboardContentPolicy {
    private static let finderBundleIdentifier = "com.apple.finder"

    public static func isFinderBundleIdentifier(_ bundleIdentifier: String?) -> Bool {
        bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == finderBundleIdentifier
    }

    /// 判断路径是否位于常见应用缓存、沙盒容器或系统临时目录（微信/QQ/飞书/钉钉等聊天软件复制图片常落在此类路径）。
    public static func isAppCacheOrContainerPath(
        _ path: String,
        homeDirectory: String = NSHomeDirectory(),
        temporaryDirectory: String = NSTemporaryDirectory()
    ) -> Bool {
        let normalized = (path as NSString).standardizingPath
        guard normalized.hasPrefix("/") else { return false }

        let tempPrefixes = [
            (temporaryDirectory as NSString).standardizingPath,
            "/tmp",
            "/private/tmp",
            "/var/folders",
            "/private/var/folders"
        ]
        for prefix in tempPrefixes where !prefix.isEmpty {
            let root = prefix.hasSuffix("/") ? prefix : prefix + "/"
            if normalized.hasPrefix(root) {
                return true
            }
        }

        let cleanHome = (homeDirectory as NSString).standardizingPath
        if !cleanHome.isEmpty {
            let libraryRoots = [
                cleanHome + "/Library/Containers/",
                cleanHome + "/Library/Group Containers/",
                cleanHome + "/Library/Caches/",
                cleanHome + "/Library/Application Support/"
            ]
            for root in libraryRoots where normalized.hasPrefix(root) {
                return true
            }
        }
        return false
    }

    /// 当剪贴板包含本地文件 URL 时，决定按 `.file` 记录还是按 `.image` 采集。
    ///
    /// 规则（方案 A）：
    /// - 访达（Finder）复制的图片文件保持 `.file`（保留原文件粘贴能力与原文件名，历史「图片」分类和拼图面板会直接识别并展开）；
    /// - 微信/QQ/飞书/钉钉等非访达应用复制的单张图片（图片扩展名，或位于应用缓存/容器目录且剪贴板附带位图）直接按 `.image` 采集落盘，避免依赖易失效的缓存路径。
    public static func decideForFileURLs(
        _ paths: [String],
        hasImageBitmap: Bool,
        sourceBundleIdentifier: String?,
        homeDirectory: String = NSHomeDirectory(),
        temporaryDirectory: String = NSTemporaryDirectory()
    ) -> ClipboardFileCaptureDecision {
        guard !paths.isEmpty else { return .files }

        // 访达始终按文件记录，绝不把访达附带的文件图标 TIFF 当作图片像素。
        if isFinderBundleIdentifier(sourceBundleIdentifier) {
            return .files
        }

        // 单张图片来自非访达应用（如微信、QQ、钉钉、飞书、浏览器、预览等）：按真实图片采集。
        if paths.count == 1 {
            let singlePath = paths[0]
            if ClipboardImageFileClassifier.isImageFilePath(singlePath) {
                return .imageFile(path: singlePath, fallbackToPasteboardBitmap: hasImageBitmap)
            }
            // 部分聊天软件缓存图不带常见扩展名（例如无后缀或 .pic），但路径在容器/缓存目录且剪贴板带位图。
            if hasImageBitmap && isAppCacheOrContainerPath(
                singlePath,
                homeDirectory: homeDirectory,
                temporaryDirectory: temporaryDirectory
            ) {
                return .imageFile(path: singlePath, fallbackToPasteboardBitmap: true)
            }
        }

        return .files
    }
}
