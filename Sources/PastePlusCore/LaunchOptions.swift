#if PASTEPLUS_DEBUG_TOOLS
import Foundation

/// 调试版的启动参数，来自命令行和 `PASTEPLUS_*` 环境变量，命令行优先。
/// 正式版不编译这个类型：发行包不接受任何调试参数。
public struct LaunchOptions: Equatable, Sendable {
    public var dataDirectoryOverride: String?
    public var instanceID: String
    public var disableHotKeys: Bool
    public var disableClipboardMonitor: Bool
    public var disableUpdates: Bool
    public var disableStatusItem: Bool
    /// 已去掉首尾空白；是否真正写入演示数据由调用方按数据目录是否隔离决定。
    public var demoSeedProfile: String?
    public var resetSeed: Bool
    public var enableControlPlane: Bool
    public var allowSelfSnap: Bool
    /// 用这个名字的独立剪贴板代替系统剪贴板：可以在一台电脑上开几个实例互相同步，也不会动到用户正在用的剪贴板。
    public var pasteboardName: String?
    /// 同步只走本机回环，不监听真实网卡，也不广播。
    public var syncLoopbackOnly: Bool

    public init(
        dataDirectoryOverride: String? = nil,
        instanceID: String = "default",
        disableHotKeys: Bool = false,
        disableClipboardMonitor: Bool = false,
        disableUpdates: Bool = false,
        disableStatusItem: Bool = false,
        demoSeedProfile: String? = nil,
        resetSeed: Bool = false,
        enableControlPlane: Bool = false,
        allowSelfSnap: Bool = false,
        pasteboardName: String? = nil,
        syncLoopbackOnly: Bool = false
    ) {
        self.dataDirectoryOverride = dataDirectoryOverride
        self.instanceID = instanceID
        self.disableHotKeys = disableHotKeys
        self.disableClipboardMonitor = disableClipboardMonitor
        self.disableUpdates = disableUpdates
        self.disableStatusItem = disableStatusItem
        self.demoSeedProfile = demoSeedProfile
        self.resetSeed = resetSeed
        self.enableControlPlane = enableControlPlane
        self.allowSelfSnap = allowSelfSnap
        self.pasteboardName = pasteboardName
        self.syncLoopbackOnly = syncLoopbackOnly
    }

    /// 是否请求了只能在隔离数据目录里执行的能力。
    public var requiresIsolatedDataDirectory: Bool {
        enableControlPlane || demoSeedProfile != nil || resetSeed
    }

    public static func parse(
        arguments: [String] = CommandLine.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> LaunchOptions {
        var dataDir = nonEmpty(environment["PASTEPLUS_DATA_DIR"])
        var explicitInstanceID = nonEmpty(environment["PASTEPLUS_INSTANCE_ID"])
        var disableHotKeys = isTruthy(environment["PASTEPLUS_NO_HOTKEYS"])
        var disableClipboardMonitor = isTruthy(environment["PASTEPLUS_NO_CLIPBOARD_MONITOR"])
        var disableUpdates = isTruthy(environment["PASTEPLUS_NO_UPDATES"])
        var disableStatusItem = isTruthy(environment["PASTEPLUS_NO_STATUS_ITEM"])
        var demoSeedProfile = nonEmpty(environment["PASTEPLUS_DEMO_SEED"])
        var resetSeed = isTruthy(environment["PASTEPLUS_RESET_SEED"])
        var enableControlPlane = isTruthy(environment["PASTEPLUS_CONTROL_PLANE"])
        var allowSelfSnap = isTruthy(environment["PASTEPLUS_ALLOW_SELF_SNAP"])
        var pasteboardName = nonEmpty(environment["PASTEPLUS_PASTEBOARD"])
        var syncLoopbackOnly = isTruthy(environment["PASTEPLUS_SYNC_LOOPBACK"])

        let args = Array(arguments.dropFirst())
        var index = 0
        while index < args.count {
            let arg = args[index]
            switch arg {
            case "--data-dir":
                if index + 1 < args.count {
                    dataDir = nonEmpty(args[index + 1])
                    index += 1
                }
            case "--instance-id":
                if index + 1 < args.count {
                    explicitInstanceID = nonEmpty(args[index + 1])
                    index += 1
                }
            case "--demo-seed":
                if index + 1 < args.count {
                    demoSeedProfile = nonEmpty(args[index + 1])
                    index += 1
                }
            case "--pasteboard":
                if index + 1 < args.count {
                    pasteboardName = nonEmpty(args[index + 1])
                    index += 1
                }
            case "--sync-loopback":
                syncLoopbackOnly = true
            case "--no-hotkeys":
                disableHotKeys = true
            case "--no-clipboard-monitor":
                disableClipboardMonitor = true
            case "--no-updates":
                disableUpdates = true
            case "--no-status-item":
                disableStatusItem = true
            case "--reset-seed":
                resetSeed = true
            case "--control-plane":
                enableControlPlane = true
            case "--allow-self-snap":
                allowSelfSnap = true
            default:
                if let value = splitOption(arg, prefix: "--data-dir=") {
                    dataDir = nonEmpty(value)
                } else if let value = splitOption(arg, prefix: "--instance-id=") {
                    explicitInstanceID = nonEmpty(value)
                } else if let value = splitOption(arg, prefix: "--demo-seed=") {
                    demoSeedProfile = nonEmpty(value)
                } else if let value = splitOption(arg, prefix: "--pasteboard=") {
                    pasteboardName = nonEmpty(value)
                }
            }
            index += 1
        }

        let resolvedInstanceID: String
        if let explicitInstanceID {
            resolvedInstanceID = explicitInstanceID
        } else if let dataDir {
            resolvedInstanceID = "dir-\(stableHashHex(dataDir))"
        } else {
            resolvedInstanceID = "default"
        }

        return LaunchOptions(
            dataDirectoryOverride: dataDir,
            instanceID: resolvedInstanceID,
            disableHotKeys: disableHotKeys,
            disableClipboardMonitor: disableClipboardMonitor,
            disableUpdates: disableUpdates,
            disableStatusItem: disableStatusItem,
            demoSeedProfile: demoSeedProfile,
            resetSeed: resetSeed,
            enableControlPlane: enableControlPlane,
            allowSelfSnap: allowSelfSnap,
            pasteboardName: pasteboardName,
            syncLoopbackOnly: syncLoopbackOnly
        )
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func isTruthy(_ value: String?) -> Bool {
        guard let normalized = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return false
        }
        return normalized == "1" || normalized == "true" || normalized == "yes" || normalized == "on"
    }

    private static func splitOption(_ arg: String, prefix: String) -> String? {
        guard arg.hasPrefix(prefix) else { return nil }
        return String(arg.dropFirst(prefix.count))
    }

    /// Deterministic FNV-1a 32-bit hex digest for deriving an isolated instance ID from a path.
    private static func stableHashHex(_ input: String) -> String {
        var hash: UInt32 = 2166136261
        for byte in input.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 16777619
        }
        return String(format: "%08x", hash)
    }
}

/// 演示数据 profile 解析：决定 `DemoSeedBuilder` 生成中文或英文内容。
public enum DemoSeedProfile {
    public static func resolvedLanguage(for profile: String) -> ResolvedAppLanguage {
        let normalized = profile
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch normalized {
        case "en", "english", "en-us", "en_us", "showcase-en", "showcase_en":
            return .en
        case "zh-hant", "zh_hant", "zh-tw", "zh_tw", "zh-hk", "zh_hk", "zh-mo", "zh_mo", "traditional", "showcase-zh-hant", "showcase_zh_hant", "showcase-tw", "showcase_tw":
            return .zhHant
        default:
            return .zhHans
        }
    }
}

/// 调试数据目录的安全规则（纯逻辑，便于在行为测试里覆盖）。
///
/// 调试版只在隔离目录里写数据、重置和开放控制通道：目录不能与正式数据目录重叠，
/// 必须属于当前用户，并且要么是新建/空目录，要么带有调试版自己写下的标记文件。
public enum DebugDataDirectoryPolicy {
    public static let markerFileName = ".pasteplus-debug-data"
    /// 重置时保留的条目：运行期文件（锁、socket、令牌）和日志。
    public static let preservedEntryNames: Set<String> = ["run", "Logs", markerFileName]
    /// 判断目录是否为空时忽略的系统文件。
    private static let ignorableEntryNames: Set<String> = [".DS_Store"]

    public enum Verdict: Equatable, Sendable {
        /// 带标记的调试目录，直接使用。
        case use
        /// 新建或空目录：写入标记后使用。
        case claim
        case refuseOverlapsProduction
        case refuseNotDirectory
        case refuseNotOwned
        case refuseForeignContents
    }

    /// `candidatePath` 与 `productionPaths` 都应是已解析符号链接的绝对路径。
    public static func verdict(
        candidatePath: String,
        productionPaths: [String],
        exists: Bool,
        isDirectory: Bool,
        ownedByCurrentUser: Bool,
        entryNames: [String]
    ) -> Verdict {
        if productionPaths.contains(where: { overlaps(candidatePath, $0) }) {
            return .refuseOverlapsProduction
        }
        guard exists else { return .claim }
        guard isDirectory else { return .refuseNotDirectory }
        guard ownedByCurrentUser else { return .refuseNotOwned }
        if entryNames.contains(markerFileName) {
            return .use
        }
        let meaningful = entryNames.filter { !ignorableEntryNames.contains($0) }
        return meaningful.isEmpty ? .claim : .refuseForeignContents
    }

    /// 两个路径相同或一方是另一方的上级目录（按路径分段比较，`/a/bc` 与 `/a/b` 不算重叠）。
    /// macOS 默认 APFS 大小写不敏感，默认按大小写折叠比较，避免用不同大小写绕过正式目录保护。
    public static func overlaps(_ lhs: String, _ rhs: String, caseInsensitive: Bool = true) -> Bool {
        let left = components(lhs, caseInsensitive: caseInsensitive)
        let right = components(rhs, caseInsensitive: caseInsensitive)
        let shorter = min(left.count, right.count)
        return Array(left.prefix(shorter)) == Array(right.prefix(shorter))
    }

    /// `path` 是否严格位于 `rootPath` 内部（不允许等于 `rootPath` 本身，按路径分段比较）。
    public static func contains(_ path: String, inside rootPath: String, caseInsensitive: Bool = true) -> Bool {
        guard path.hasPrefix("/"), rootPath.hasPrefix("/") else { return false }
        let candidate = components(path, caseInsensitive: caseInsensitive)
        let root = components(rootPath, caseInsensitive: caseInsensitive)
        guard candidate.count > root.count else { return false }
        return Array(candidate.prefix(root.count)) == root
    }

    /// 重置调试数据时要删除的条目。
    public static func removableEntryNames(_ entryNames: [String]) -> [String] {
        entryNames.filter { !preservedEntryNames.contains($0) }
    }

    private static func components(_ path: String, caseInsensitive: Bool) -> [String] {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard caseInsensitive else { return parts }
        return parts.map { $0.folding(options: .caseInsensitive, locale: nil) }
    }
}
#endif
