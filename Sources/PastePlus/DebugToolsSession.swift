#if PASTEPLUS_DEBUG_TOOLS
import AppKit
import Darwin
import Foundation
import os
import PastePlusCore

/// 调试版的隔离数据目录。设置后 `AppPaths.supportDirectory` 指向这里，调试能力只在这里生效。
enum DebugDataDirectory {
    static let debugBundleIdentifier = "local.pasteplus.debug"
    static let defaultFolderName = "PastePlus Debug"
    /// 与 `AppPaths` 的正式目录名一致（含改名前的旧目录），用来拒绝与正式数据重叠的路径。
    private static let productionFolderNames = ["PastePlus", "ClipboardTodoMac"]

    enum ConfigurationError: LocalizedError {
        case overlapsProduction(String)
        case notDirectory(String)
        case notOwned(String)
        case foreignContents(String)
        case unusable(String, String)
        case notIsolated

        var errorDescription: String? {
            switch self {
            case .overlapsProduction(let path):
                return "Refusing data directory \(path): it overlaps the production PastePlus data directory."
            case .notDirectory(let path):
                return "Refusing data directory \(path): it is not a directory."
            case .notOwned(let path):
                return "Refusing data directory \(path): it is not owned by the current user."
            case .foreignContents(let path):
                return "Refusing data directory \(path): it is not empty and was not created by PastePlus Debug. Use a new or empty directory."
            case .unusable(let path, let reason):
                return "Unable to prepare data directory \(path): \(reason)"
            case .notIsolated:
                return "No isolated debug data directory is configured."
            }
        }
    }

    private static let state = OSAllocatedUnfairLock<URL?>(initialState: nil)

    static var url: URL? { state.withLock { $0 } }
    static var isIsolated: Bool { url != nil }

    /// 选定并校验数据目录。
    /// - Returns: 隔离目录；`nil` 表示未打包的开发构建没有传 `--data-dir`，沿用正式目录且调试能力保持关闭。
    @discardableResult
    static func configure(requestedPath: String?, bundleIdentifier: String?) throws -> URL? {
        let candidate: URL
        if let requestedPath {
            let expanded = (requestedPath as NSString).expandingTildeInPath
            candidate = URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL
        } else if bundleIdentifier == debugBundleIdentifier {
            candidate = applicationSupportBase.appendingPathComponent(defaultFolderName, isDirectory: true)
        } else {
            return nil
        }

        let fm = FileManager.default
        let path = canonicalPath(candidate.path)
        let resolved = URL(fileURLWithPath: path, isDirectory: true)
        var isDirectory: ObjCBool = false
        let exists = fm.fileExists(atPath: path, isDirectory: &isDirectory)
        let productionPaths = productionFolderNames.map {
            canonicalPath(applicationSupportBase.appendingPathComponent($0, isDirectory: true).path)
        }
        let owned = exists ? isOwnedByCurrentUser(path) : true
        let overlapsProduction = productionPaths.contains(where: { DebugDataDirectoryPolicy.overlaps(path, $0) })
        let entries: [String]
        if exists && isDirectory.boolValue && owned && !overlapsProduction {
            do {
                entries = try fm.contentsOfDirectory(atPath: path)
            } catch {
                throw ConfigurationError.unusable(path, error.localizedDescription)
            }
        } else {
            entries = []
        }
        let verdict = DebugDataDirectoryPolicy.verdict(
            candidatePath: path,
            productionPaths: productionPaths,
            exists: exists,
            isDirectory: isDirectory.boolValue,
            ownedByCurrentUser: owned,
            entryNames: entries
        )
        switch verdict {
        case .use:
            break
        case .claim:
            do {
                try fm.createDirectory(
                    at: resolved,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
                // 共享目录（如 /tmp）可能在检查与创建之间被别的账户抢先建好，创建后再确认一次归属。
                guard isOwnedByCurrentUser(path) else {
                    throw ConfigurationError.notOwned(path)
                }
                try Data("PastePlus Debug data directory\n".utf8).write(
                    to: resolved.appendingPathComponent(DebugDataDirectoryPolicy.markerFileName),
                    options: .withoutOverwriting
                )
            } catch let error as ConfigurationError {
                throw error
            } catch {
                throw ConfigurationError.unusable(path, error.localizedDescription)
            }
        case .refuseOverlapsProduction:
            throw ConfigurationError.overlapsProduction(path)
        case .refuseNotDirectory:
            throw ConfigurationError.notDirectory(path)
        case .refuseNotOwned:
            throw ConfigurationError.notOwned(path)
        case .refuseForeignContents:
            throw ConfigurationError.foreignContents(path)
        }
        _ = chmod(path, 0o700)
        state.withLock { $0 = resolved }
        return resolved
    }

    /// 清空隔离目录里的数据，保留运行期文件、日志和标记。调用前必须先关闭数据库连接。
    static func resetContents() throws {
        guard let url else { throw ConfigurationError.notIsolated }
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.appendingPathComponent(DebugDataDirectoryPolicy.markerFileName).path) else {
            throw ConfigurationError.foreignContents(url.path)
        }
        let entries = try fm.contentsOfDirectory(atPath: url.path)
        for name in DebugDataDirectoryPolicy.removableEntryNames(entries) {
            try fm.removeItem(at: url.appendingPathComponent(name))
        }
    }

    /// `path` 是否位于隔离目录内（按解析符号链接后的真实路径判断；大小写不敏感由 `DebugDataDirectoryPolicy` 处理）。
    static func contains(_ path: String) -> Bool {
        guard let url else { return false }
        return DebugDataDirectoryPolicy.contains(canonicalPath(path), inside: url.path)
    }

    /// 用 `realpath` 解析符号链接（含 /tmp → /private/tmp）；路径还不存在时解析最近的已存在上级目录再拼回剩余部分。
    /// 不用 `resolvingSymlinksInPath`：它对已存在的路径会去掉 /private 前缀，前后比较会对不上。
    /// 注意：macOS APFS 上 `realpath` 不会归一化大小写，大小写无关比较由 `DebugDataDirectoryPolicy` 负责。
    static func canonicalPath(_ path: String) -> String {
        var current = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
        var remaining: [String] = []
        while true {
            if let real = realpath(current.path, nil) {
                defer { free(real) }
                var result = URL(fileURLWithPath: String(cString: real))
                for component in remaining.reversed() {
                    result.appendPathComponent(component)
                }
                return result.path
            }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path {
                return current.path
            }
            remaining.append(current.lastPathComponent)
            current = parent
        }
    }

    private static var applicationSupportBase: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
    }

    private static func isOwnedByCurrentUser(_ path: String) -> Bool {
        var info = stat()
        guard stat(path, &info) == 0 else { return false }
        return info.st_uid == geteuid()
    }
}

extension AppPaths {
    static var demoFilesDirectory: URL {
        supportDirectory.appendingPathComponent("DemoFiles", isDirectory: true)
    }

    static var runDirectory: URL {
        let dir = supportDirectory.appendingPathComponent("run", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        return dir
    }

    static var instanceLockURL: URL {
        runDirectory.appendingPathComponent("instance.lock")
    }

    static var controlSocketURL: URL {
        runDirectory.appendingPathComponent("control.sock")
    }

    static var controlTokenURL: URL {
        runDirectory.appendingPathComponent("control.token")
    }
}

/// 调试版一次运行的状态：启动参数、实例锁、演示数据和本地控制通道。
@MainActor
final class DebugToolsSession {
    let options: LaunchOptions
    private let instanceLock: SingleInstanceLock?
    private var controlServer: LocalControlServer?
    private var controlRouter: ControlPlaneRouter?

    private init(options: LaunchOptions, instanceLock: SingleInstanceLock?) {
        self.options = options
        self.instanceLock = instanceLock
    }

    var isIsolated: Bool { DebugDataDirectory.isIsolated }

    /// 代替系统剪贴板的独立剪贴板，见 `LaunchOptions.pasteboardName`。
    static var pasteboardName: String? { DebugDataDirectory.isIsolated ? LaunchOptions.parse().pasteboardName : nil }
    static var syncLoopbackOnly: Bool { LaunchOptions.parse().syncLoopbackOnly }

    var systemIntegrations: SystemIntegrations {
        SystemIntegrations(
            updates: !options.disableUpdates,
            statusItem: !options.disableStatusItem,
            clipboardMonitor: !options.disableClipboardMonitor,
            hotKeys: !options.disableHotKeys
        )
    }

    /// 在创建 `AppDelegate` 之前调用。返回 nil 时调用方应退出进程。
    static func bootstrap(options: LaunchOptions = .parse()) -> DebugToolsSession? {
        do {
            try DebugDataDirectory.configure(
                requestedPath: options.dataDirectoryOverride,
                bundleIdentifier: Bundle.main.bundleIdentifier
            )
        } catch {
            report(error.localizedDescription)
            return nil
        }
        guard DebugDataDirectory.isIsolated else {
            if options.requiresIsolatedDataDirectory {
                report("--control-plane, --demo-seed and --reset-seed need an isolated data directory. Pass --data-dir or launch PastePlus Debug.app.")
                return nil
            }
            return DebugToolsSession(options: options, instanceLock: nil)
        }
        let lock = SingleInstanceLock()
        guard lock.acquire(at: AppPaths.instanceLockURL) else {
            report("Another PastePlus instance is already using \(AppPaths.supportDirectory.path).")
            return nil
        }
        if options.resetSeed {
            do {
                try DebugDataDirectory.resetContents()
            } catch {
                lock.release()
                report("Reset failed: \(error.localizedDescription)")
                return nil
            }
        }
        return DebugToolsSession(options: options, instanceLock: lock)
    }

    func didFinishLaunching(appDelegate: AppDelegate, appState: AppState) {
        DiagnosticLogger.info(
            .launch,
            "debug tools instance=\(options.instanceID) isolated=\(isIsolated)"
        )
        guard isIsolated else { return }
        guard let profile = options.demoSeedProfile else {
            startControlPlaneIfEnabled(appDelegate: appDelegate, appState: appState)
            return
        }
        Task { @MainActor [weak self, weak appDelegate] in
            guard let self, let appDelegate else { return }
            if appState.records.isEmpty || self.options.resetSeed {
                do {
                    try await DemoSeedBuilder.seed(profile: profile, into: appState)
                } catch {
                    Self.report("Demo seed failed: \(error.localizedDescription)")
                    if self.options.enableControlPlane {
                        NSApp.terminate(nil)
                    }
                    return
                }
            }
            self.startControlPlaneIfEnabled(appDelegate: appDelegate, appState: appState)
        }
    }

    /// 退出时先停控制通道，不再接新请求。
    func stopControlPlane() {
        controlServer?.stop()
        controlServer = nil
        controlRouter = nil
    }

    /// 数据库关闭之后再释放锁，避免新实例在旧实例仍在写库时拿到锁。
    func releaseInstanceLock() {
        instanceLock?.release()
    }

    private func startControlPlaneIfEnabled(appDelegate: AppDelegate, appState: AppState) {
        guard options.enableControlPlane, controlServer == nil else { return }
        let router = ControlPlaneRouter(appDelegate: appDelegate, appState: appState, launchOptions: options)
        let server = LocalControlServer(
            socketURL: AppPaths.controlSocketURL,
            tokenURL: AppPaths.controlTokenURL,
            handler: { request in
                await router.handle(request)
            }
        )
        do {
            try server.start()
            controlRouter = router
            controlServer = server
        } catch {
            Self.report("Control plane failed to start: \(error.localizedDescription)")
        }
    }

    /// 同时写 stderr、系统日志和诊断日志：经 `open` 启动时 stderr 看不到。
    nonisolated static func report(_ message: String) {
        fputs("PastePlus debug: \(message)\n", stderr)
        NSLog("PastePlus debug: %@", message)
        if DebugDataDirectory.isIsolated {
            DiagnosticLogger.error(.launch, "debug: \(message)")
        }
    }
}
#endif
