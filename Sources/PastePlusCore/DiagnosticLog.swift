import Foundation

public enum DiagnosticLogLevel: String, Sendable {
    case info = "INFO"
    case warn = "WARN"
    case error = "ERROR"
}

public enum DiagnosticLogCategory: String, Sendable {
    case launch
    case hotkey
    case screenshot
    case permission
    case persist
    case settings
    /// 自动粘贴各阶段耗时，用于定位「粘贴慢」。
    case paste
    /// 面板显示与收起。
    case panel
    /// 更新检查、后台下载与自动安装。
    case update
    /// 上次异常退出、系统崩溃报告与内存回收记录。
    case crash
    /// 跨设备同步的连接与收发。不写内容、设备名和密钥。
    case sync
}

public enum DiagnosticLogPolicy {
    public static let directoryName = "Logs"
    public static let currentFileName = "app.log"
    public static let rotatedFileName = "app.log.1"
    public static let legacyLaunchFileName = "launch.log"
    public static let currentFileByteLimit = 512 * 1024

    public static func shouldRotate(currentFileByteCount: Int, incomingByteCount: Int) -> Bool {
        currentFileByteCount > 0
            && incomingByteCount > 0
            && currentFileByteCount + incomingByteCount > currentFileByteLimit
    }

    public static func formatLine(
        date: Date,
        level: DiagnosticLogLevel,
        category: DiagnosticLogCategory,
        message: String
    ) -> String {
        let stamp = iso8601String(from: date)
        let sanitized = sanitizeMessage(message)
        return "\(stamp) \(level.rawValue)  \(category.rawValue) \(sanitized)"
    }

    public static func exportFileName(date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "PastePlus-diagnostics-\(formatter.string(from: date)).txt"
    }

    public static func iso8601String(from date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    public static func sanitizeMessage(_ message: String) -> String {
        message
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }
}

public struct DiagnosticExportSnapshot: Equatable, Sendable {
    public var version: String
    public var build: String
    public var bundlePath: String
    public var macOSVersion: String
    public var pid: Int32
    public var launchedAt: Date
    public var instanceCount: Int
    public var accessibilityTrusted: Bool
    public var screenCaptureGranted: Bool
    public var persistenceState: String
    /// Preformatted `name=combo key=N mods=0x…` tokens. No clipboard or document text.
    public var hotKeyFields: [String]
    public var lastHotKeyMessage: String?

    public init(
        version: String,
        build: String,
        bundlePath: String,
        macOSVersion: String,
        pid: Int32,
        launchedAt: Date,
        instanceCount: Int,
        accessibilityTrusted: Bool,
        screenCaptureGranted: Bool,
        persistenceState: String,
        hotKeyFields: [String],
        lastHotKeyMessage: String? = nil
    ) {
        self.version = version
        self.build = build
        self.bundlePath = bundlePath
        self.macOSVersion = macOSVersion
        self.pid = pid
        self.launchedAt = launchedAt
        self.instanceCount = instanceCount
        self.accessibilityTrusted = accessibilityTrusted
        self.screenCaptureGranted = screenCaptureGranted
        self.persistenceState = persistenceState
        self.hotKeyFields = hotKeyFields
        self.lastHotKeyMessage = lastHotKeyMessage
    }

    public var sessionLogMessage: String {
        "session version=\(version) build=\(build) macos=\(DiagnosticLogPolicy.sanitizeMessage(macOSVersion)) pid=\(pid) instances=\(instanceCount) ax=\(accessibilityTrusted) screen=\(screenCaptureGranted) persist=\(persistenceState) bundle=\(bundlePath)"
    }

    public var hotKeysLogMessage: String {
        if hotKeyFields.isEmpty {
            return "hotkeys (none)"
        }
        return "hotkeys \(hotKeyFields.joined(separator: " "))"
    }

    public var headerLines: [String] {
        var lines = [
            "=== PastePlus diagnostics ===",
            "version=\(version)",
            "build=\(build)",
            "bundle=\(bundlePath)",
            "macos=\(DiagnosticLogPolicy.sanitizeMessage(macOSVersion))",
            "pid=\(pid)",
            "launchedAt=\(DiagnosticLogPolicy.iso8601String(from: launchedAt))",
            "instances=\(instanceCount)",
            "accessibility=\(accessibilityTrusted)",
            "screenCapture=\(screenCaptureGranted)",
            "persistence=\(persistenceState)"
        ]
        if hotKeyFields.isEmpty {
            lines.append("hotkeys=(none)")
        } else {
            for field in hotKeyFields {
                lines.append("hotkey.\(field)")
            }
        }
        if let lastHotKeyMessage, !lastHotKeyMessage.isEmpty {
            lines.append("hotKeyMessage=\(DiagnosticLogPolicy.sanitizeMessage(lastHotKeyMessage))")
        }
        return lines
    }

    public var headerText: String {
        headerLines.joined(separator: "\n")
    }
}

public enum DiagnosticExportDocument {
    public static func assemble(
        snapshot: DiagnosticExportSnapshot,
        rotatedLog: String?,
        currentLog: String?,
        legacyLaunchLog: String?,
        crashReports: [[String]] = []
    ) -> String {
        var parts: [String] = [snapshot.headerText, ""]

        if let rotatedLog, !rotatedLog.isEmpty {
            parts.append("=== log: \(DiagnosticLogPolicy.rotatedFileName) ===")
            parts.append(normalizedBody(rotatedLog))
            parts.append("")
        }

        parts.append("=== log: \(DiagnosticLogPolicy.currentFileName) ===")
        parts.append(normalizedBody(currentLog ?? ""))

        if let legacyLaunchLog, !legacyLaunchLog.isEmpty {
            parts.append("")
            parts.append("=== log: \(DiagnosticLogPolicy.legacyLaunchFileName) (legacy) ===")
            parts.append(normalizedBody(legacyLaunchLog))
        }

        if !crashReports.isEmpty {
            parts.append("")
            parts.append("=== crash reports ===")
            parts.append(crashReports.map { $0.joined(separator: "\n") }.joined(separator: "\n\n"))
        }

        return parts.joined(separator: "\n")
    }

    private static func normalizedBody(_ text: String) -> String {
        guard !text.isEmpty else { return "(empty)" }
        if text.hasSuffix("\n") {
            return String(text.dropLast())
        }
        return text
    }
}

public enum PersistenceLoadStateDiagnostic {
    public static func label(for state: PersistenceLoadState) -> String {
        switch state {
        case .missing:
            return "missing"
        case .loaded:
            return "loaded"
        case .recoveredFromBackup:
            return "recoveredFromBackup"
        case .corrupt:
            return "corrupt"
        }
    }
}
