import Foundation

enum AppPaths {
    /// Current Application Support folder name (product brand).
    private static let supportFolderName = "PastePlus"
    /// Pre-rebrand folder; migrated when the new path has no database yet.
    private static let legacySupportFolderName = "ClipboardTodoMac"

    static var supportDirectory: URL {
        #if PASTEPLUS_DEBUG_TOOLS
        // 调试版的隔离目录（`--data-dir` 或 PastePlus Debug.app 的默认目录）；正式版没有这个分支。
        if let isolated = DebugDataDirectory.url {
            return isolated
        }
        #endif
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let modern = base.appendingPathComponent(supportFolderName, isDirectory: true)
        let legacy = base.appendingPathComponent(legacySupportFolderName, isDirectory: true)
        migrateLegacySupportDirectoryIfNeeded(from: legacy, to: modern)
        return modern
    }

    static var databaseURL: URL {
        supportDirectory.appendingPathComponent("database.json")
    }

    static var imagesDirectory: URL {
        supportDirectory.appendingPathComponent("Images", isDirectory: true)
    }

    static var qrCodesDirectory: URL {
        supportDirectory.appendingPathComponent("QRCodes", isDirectory: true)
    }

    static var screenshotSnapshotsDirectory: URL {
        supportDirectory.appendingPathComponent("ScreenshotSnapshots", isDirectory: true)
    }

    static var customBackdropDirectory: URL {
        supportDirectory.appendingPathComponent("custom-backdrop", isDirectory: true)
    }

    static var pinsDirectory: URL {
        supportDirectory.appendingPathComponent("Pins", isDirectory: true)
    }

    /// Move `~/Library/Application Support/ClipboardTodoMac` → `PastePlus` when the latter has no data yet.
    /// Idempotent and driven only by filesystem state (no mutable globals).
    private static func migrateLegacySupportDirectoryIfNeeded(from legacy: URL, to modern: URL) {
        let fm = FileManager.default
        let modernDatabase = modern.appendingPathComponent("database.json")
        let modernSQLite = modern.appendingPathComponent("database.sqlite3")
        if fm.fileExists(atPath: modernDatabase.path) || fm.fileExists(atPath: modernSQLite.path) {
            return
        }
        guard fm.fileExists(atPath: legacy.path) else {
            return
        }

        if !fm.fileExists(atPath: modern.path) {
            do {
                try fm.createDirectory(
                    at: modern.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try fm.moveItem(at: legacy, to: modern)
            } catch {
                // Keep using modern path; caller will create empty data if move failed.
            }
            return
        }

        // Modern folder exists but has no database — move missing children from legacy.
        if let items = try? fm.contentsOfDirectory(at: legacy, includingPropertiesForKeys: nil) {
            for item in items {
                let destination = modern.appendingPathComponent(item.lastPathComponent)
                guard !fm.fileExists(atPath: destination.path) else { continue }
                try? fm.moveItem(at: item, to: destination)
            }
        }
        if let remaining = try? fm.contentsOfDirectory(atPath: legacy.path), remaining.isEmpty {
            try? fm.removeItem(at: legacy)
        }
    }
}
