import AppKit
import CoreGraphics
import CryptoKit
import Darwin
import Foundation
import ImageIO
import PastePlusAgentWire
import PastePlusCore
import ScreenCaptureKit
import UniformTypeIdentifiers
import Vision

/// 生产级 Agent 运行时宿主：监听 `0600` 权限本机 Unix Socket，
/// 通过同 UID 校验证书与单次令牌或用户授权清单提供 CLI / MCP 能力。
/// 与 `PASTEPLUS_DEBUG_TOOLS` 完全物理隔离，不引用任何自调试标识。
final class AgentRuntimeHost: @unchecked Sendable {
    static let shared = AgentRuntimeHost()

    private static let authorizedCallersDefaultsKey = "local.pasteplus.authorizedAgentCallers"
    private static let maxRequestBytes = 8 * 1024 * 1024

    private struct EphemeralSession {
        weak var surface: (any AgentActionSurface)?
        let createdAt: Date
    }

    private enum CallerDecision {
        case allowAlways
        case allowOnce
        case deny
    }

    private let stateLock = NSLock()
    private let serverQueue = DispatchQueue(label: "local.pasteplus.agent-runtime-host", qos: .userInitiated)
    private var acceptSource: DispatchSourceRead?
    private var listenFD: Int32 = -1
    private var activeSocketURL: URL?
    private var startedByCLI = false

    private weak var appState: AppState?
    private var ephemeralSessions: [String: EphemeralSession] = [:]
    private var allowOnceCallers: Set<String> = []
    private var pendingPromptWaiters: [String: [CheckedContinuation<Bool, Never>]] = [:]

    private init() {}

    var isListening: Bool {
        stateLock.withLock { listenFD >= 0 }
    }

    var authorizedCallerPaths: [String] {
        let map = UserDefaults.standard.dictionary(forKey: Self.authorizedCallersDefaultsKey) as? [String: String] ?? [:]
        return map.keys.sorted()
    }

    func resetAuthorizedCallers() {
        stateLock.withLock {
            allowOnceCallers.removeAll()
        }
        UserDefaults.standard.removeObject(forKey: Self.authorizedCallersDefaultsKey)
    }

    // MARK: - Ephemeral Token Registry (Headless CLI Subprocesses)

    @discardableResult
    func registerEphemeralToken(surface: (any AgentActionSurface)? = nil) -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let token: String
        if status == errSecSuccess {
            token = Data(bytes).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        } else {
            token = UUID().uuidString.replacingOccurrences(of: "-", with: "")
                + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        }
        stateLock.withLock {
            ephemeralSessions[token] = EphemeralSession(surface: surface, createdAt: Date())
        }
        return token
    }

    func revokeEphemeralToken(_ token: String) {
        stateLock.withLock {
            _ = ephemeralSessions.removeValue(forKey: token)
        }
    }

    // MARK: - Lifecycle

    @MainActor
    func configure(appState: AppState, launchedByCLI: Bool) {
        stateLock.withLock {
            self.appState = appState
            if launchedByCLI {
                self.startedByCLI = true
            }
        }
        refreshSocketState(enableCLI: appState.settings.enableAgentCLI)
    }

    func refreshSocketState(enableCLI: Bool) {
        let hasEphemeral = stateLock.withLock { !ephemeralSessions.isEmpty }
        let shouldListen = enableCLI || startedByCLI || hasEphemeral
        if shouldListen {
            startListeningIfNeeded()
        } else {
            stopListening()
        }
    }

    func ensureListeningForSession() {
        startListeningIfNeeded()
    }

    func stopListening() {
        let oldSource: DispatchSourceRead?
        let oldFD: Int32
        let oldURL: URL?
        stateLock.lock()
        oldSource = acceptSource
        oldFD = listenFD
        oldURL = activeSocketURL
        acceptSource = nil
        listenFD = -1
        activeSocketURL = nil
        stateLock.unlock()

        oldSource?.cancel()
        if oldFD >= 0 {
            Darwin.close(oldFD)
        }
        if let oldURL {
            try? FileManager.default.removeItem(at: oldURL)
        }
    }

    private func startListeningIfNeeded() {
        let alreadyListening = stateLock.withLock { listenFD >= 0 }
        if alreadyListening { return }

        let socketURL = AgentWireSocketPath.resolve()
        let dirURL = socketURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(
                at: dirURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            Darwin.chmod(dirURL.path, 0o700)
        } catch {
            DiagnosticLogger.warn(.launch, "AgentRuntimeHost failed to create socket directory: \(error.localizedDescription)")
            return
        }

        if FileManager.default.fileExists(atPath: socketURL.path) {
            try? FileManager.default.removeItem(at: socketURL)
        }

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            DiagnosticLogger.warn(.launch, "AgentRuntimeHost failed to create socket errno=\(errno)")
            return
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let utf8 = Array(socketURL.path.utf8CString)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard utf8.count <= maxLen else {
            Darwin.close(fd)
            DiagnosticLogger.warn(.launch, "AgentRuntimeHost socket path exceeds sun_path limit: \(socketURL.path)")
            return
        }

        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { dest in
                for idx in 0..<utf8.count {
                    dest[idx] = utf8[idx]
                }
            }
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.offset(of: \sockaddr_un.sun_path)! + utf8.count)
        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, addrLen)
            }
        }
        guard bindResult == 0 else {
            Darwin.close(fd)
            DiagnosticLogger.warn(.launch, "AgentRuntimeHost bind failed errno=\(errno)")
            return
        }

        Darwin.chmod(socketURL.path, 0o600)
        guard Darwin.listen(fd, 32) == 0 else {
            Darwin.close(fd)
            try? FileManager.default.removeItem(at: socketURL)
            DiagnosticLogger.warn(.launch, "AgentRuntimeHost listen failed errno=\(errno)")
            return
        }

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: serverQueue)
        source.setEventHandler { [weak self] in
            self?.acceptPendingConnections(listenFD: fd)
        }
        stateLock.withLock {
            self.listenFD = fd
            self.activeSocketURL = socketURL
            self.acceptSource = source
        }
        source.resume()
    }

    private func acceptPendingConnections(listenFD: Int32) {
        while true {
            var clientAddr = sockaddr_un()
            var addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.accept(listenFD, sockPtr, &addrLen)
                }
            }
            if clientFD < 0 {
                break
            }
            var one: Int32 = 1
            Darwin.setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self else {
                    Darwin.close(clientFD)
                    return
                }
                self.handleConnection(clientFD: clientFD)
            }
        }
    }

    // MARK: - Connection & Authorization

    private func handleConnection(clientFD: Int32) {
        defer { Darwin.close(clientFD) }

        var peerUID: uid_t = 0
        var peerGID: gid_t = 0
        guard getpeereid(clientFD, &peerUID, &peerGID) == 0, peerUID == getuid() else {
            writeResponse(
                .failure(code: AgentWireError.forbidden, message: "Peer UID mismatch."),
                to: clientFD
            )
            return
        }

        guard let lineData = readLine(from: clientFD), !lineData.isEmpty else {
            writeResponse(
                .failure(code: AgentWireError.parseError, message: "Empty request payload."),
                to: clientFD
            )
            return
        }

        let request: AgentWireRequest
        do {
            request = try JSONDecoder().decode(AgentWireRequest.self, from: lineData)
        } catch {
            writeResponse(
                .failure(code: AgentWireError.parseError, message: "Malformed JSON-RPC request: \(error.localizedDescription)"),
                to: clientFD
            )
            return
        }

        let sema = DispatchSemaphore(value: 0)
        final class ResponseBox: @unchecked Sendable {
            var value: AgentWireResponse = .failure(code: AgentWireError.internalError, message: "No response")
        }
        let box = ResponseBox()
        Task {
            box.value = await self.processRequest(request)
            sema.signal()
        }
        sema.wait()
        writeResponse(box.value, to: clientFD)
    }

    private func readLine(from fd: Int32) -> Data? {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 16 * 1024)
        while true {
            let count = chunk.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.read(fd, base, raw.count)
            }
            if count > 0 {
                if let newlineIdx = chunk[0..<count].firstIndex(of: 0x0A) {
                    buffer.append(contentsOf: chunk[0..<newlineIdx])
                    return buffer
                }
                buffer.append(contentsOf: chunk[0..<count])
                if buffer.count > Self.maxRequestBytes {
                    return nil
                }
            } else if count == 0 {
                return buffer
            } else if errno == EINTR {
                continue
            } else {
                return nil
            }
        }
    }

    private func writeResponse(_ response: AgentWireResponse, to fd: Int32) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard var data = try? encoder.encode(response) else { return }
        data.append(0x0A)
        var offset = 0
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            while offset < data.count {
                let written = Darwin.write(fd, base.advanced(by: offset), data.count - offset)
                if written > 0 {
                    offset += written
                } else if written < 0 && errno == EINTR {
                    continue
                } else {
                    break
                }
            }
        }
    }

    private func processRequest(_ request: AgentWireRequest) async -> AgentWireResponse {
        guard let appState = stateLock.withLock({ self.appState }) else {
            return .failure(id: request.id, code: AgentWireError.internalError, message: "PastePlus runtime is still initializing.")
        }

        let authResult = await authorize(request: request, appState: appState)
        guard authResult.allowed else {
            return .failure(
                id: request.id,
                code: AgentWireError.unauthorized,
                message: authResult.reason ?? "Caller is not authorized. Enable CLI & MCP access in PastePlus Settings → AI & Agents."
            )
        }

        let activeSurface = authResult.ephemeralSurface
        let params = request.params ?? [:]

        do {
            let result = try await dispatchMethod(
                request.method,
                params: params,
                appState: appState,
                activeSurface: activeSurface
            )
            return .success(id: request.id, result: result)
        } catch let wireErr as AgentWireError {
            return .failure(id: request.id, error: wireErr)
        } catch {
            return .failure(id: request.id, code: AgentWireError.internalError, message: error.localizedDescription)
        }
    }

    private func authorize(
        request: AgentWireRequest,
        appState: AppState
    ) async -> (allowed: Bool, ephemeralSurface: (any AgentActionSurface)?, reason: String?) {
        if let token = request.token?.trimmingCharacters(in: .whitespacesAndNewlines),
           !token.isEmpty {
            let session = stateLock.withLock { ephemeralSessions[token] }
            if let session {
                return (true, session.surface, nil)
            }
            return (false, nil, "Invalid or expired ephemeral token.")
        }

        let cliEnabled = await MainActor.run { appState.settings.enableAgentCLI }
        guard cliEnabled else {
            return (false, nil, "CLI & MCP integration is disabled in PastePlus Settings → AI & Agents.")
        }

        guard let resolvedPath = resolveCallerExecutable(request),
              let sha256 = executableSHA256Hex(atPath: resolvedPath) else {
            return (false, nil, "Could not verify calling executable identity.")
        }

        // First-party sibling helper bundled inside this .app is implicitly trusted when enableAgentCLI is enabled.
        if let bundledHelper = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers/pasteplus")
            .resolvingSymlinksInPath().path as String?,
           resolvedPath == bundledHelper {
            return (true, nil, nil)
        }

        let key = "\(resolvedPath)#\(sha256)"
        let alreadyTrusted = stateLock.withLock { allowOnceCallers.contains(key) }
        if alreadyTrusted {
            return (true, nil, nil)
        }

        let savedMap = UserDefaults.standard.dictionary(forKey: Self.authorizedCallersDefaultsKey) as? [String: String] ?? [:]
        if savedMap[resolvedPath] == sha256 {
            return (true, nil, nil)
        }

        let approved = await promptCallerApproval(callerPath: resolvedPath, sha256: sha256)
        return (approved, nil, approved ? nil : "Caller denied by user.")
    }

    private func resolveCallerExecutable(_ request: AgentWireRequest) -> String? {
        if let pid = request.callerPID, pid > 0 {
            var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            let len = Darwin.proc_pidpath(pid, &buffer, UInt32(buffer.count))
            if len > 0 {
                let raw = String(decoding: Data(bytes: buffer, count: Int(len)), as: UTF8.self)
                return URL(fileURLWithPath: raw).resolvingSymlinksInPath().path
            }
        }
        if let raw = request.callerExecutable?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            let expanded = (raw as NSString).expandingTildeInPath
            return URL(fileURLWithPath: expanded).resolvingSymlinksInPath().path
        }
        return nil
    }

    private func executableSHA256Hex(atPath path: String) -> String? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: [.mappedIfSafe]) else {
            return nil
        }
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func promptCallerApproval(callerPath: String, sha256: String) async -> Bool {
        let key = "\(callerPath)#\(sha256)"
        return await withCheckedContinuation { continuation in
            let shouldPresentPrompt: Bool = stateLock.withLock {
                var waiters = pendingPromptWaiters[key] ?? []
                waiters.append(continuation)
                pendingPromptWaiters[key] = waiters
                return waiters.count == 1
            }
            guard shouldPresentPrompt else { return }

            Task { @MainActor in
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.alertStyle = .informational
                alert.messageText = L(
                    "允许外部 CLI / Agent 访问 PastePlus？",
                    "Allow External CLI / Agent to Access PastePlus?"
                )
                alert.informativeText = L(
                    "请求方：\(callerPath)\nSHA-256：\(sha256.prefix(16))…\n授权后可读取剪贴板历史、截图窗口或执行标注工具。",
                    "Caller: \(callerPath)\nSHA-256: \(sha256.prefix(16))…\nThis permits reading clipboard history, capturing windows, and running annotation tools."
                )
                alert.addButton(withTitle: L("始终允许", "Always Allow"))
                alert.addButton(withTitle: L("允许一次", "Allow Once"))
                alert.addButton(withTitle: L("拒绝", "Deny"))

                let response = alert.runModal()
                let allowed: Bool
                switch response {
                case .alertFirstButtonReturn:
                    var map = UserDefaults.standard.dictionary(forKey: Self.authorizedCallersDefaultsKey) as? [String: String] ?? [:]
                    map[callerPath] = sha256
                    UserDefaults.standard.set(map, forKey: Self.authorizedCallersDefaultsKey)
                    allowed = true
                case .alertSecondButtonReturn:
                    self.stateLock.withLock {
                        _ = self.allowOnceCallers.insert(key)
                    }
                    allowed = true
                default:
                    allowed = false
                }

                let waiters = self.stateLock.withLock {
                    self.pendingPromptWaiters.removeValue(forKey: key) ?? []
                }
                for waiter in waiters {
                    waiter.resume(returning: allowed)
                }
            }
        }
    }

    // MARK: - Method Dispatch

    private func dispatchMethod(
        _ method: String,
        params: [String: AgentWireJSON],
        appState: AppState,
        activeSurface: (any AgentActionSurface)?
    ) async throws -> AgentWireJSON {
        switch method {
        case AgentWireMethod.status:
            return await handleStatus(appState: appState)

        case AgentWireMethod.clipboardSearch:
            return try await handleClipboardSearch(params: params, appState: appState)

        case AgentWireMethod.clipboardGet:
            return try await handleClipboardGet(params: params, appState: appState)

        case AgentWireMethod.clipboardCopy:
            return try await handleClipboardCopy(params: params, appState: appState)

        case AgentWireMethod.groupsList:
            return await handleGroupsList(appState: appState)

        case AgentWireMethod.windowsList:
            return handleWindowsList(params: params)

        case AgentWireMethod.captureWindow:
            return try await handleCaptureWindow(params: params, appState: appState)

        case AgentWireMethod.captureRegion:
            return try await handleCaptureRegion(params: params, appState: appState)

        case AgentWireMethod.annotate:
            return try await handleAnnotate(params: params, appState: appState)

        case AgentWireMethod.agentTools:
            let tools = await collectMCPTools(activeSurface: activeSurface)
            let data = try JSONEncoder().encode(tools)
            let decoded = try AgentWireJSON.decode(from: data)
            return .object(["tools": decoded])

        case AgentWireMethod.agentCall:
            guard let name = params["name"]?.stringValue, !name.isEmpty else {
                throw AgentWireError(code: AgentWireError.invalidParams, message: "agent.call requires tool 'name'.")
            }
            let args = params["arguments"]?.objectValue ?? [:]
            let toolResult = try await invokeMCPTool(
                name: name,
                arguments: args,
                appState: appState,
                activeSurface: activeSurface
            )
            let data = try JSONEncoder().encode(toolResult)
            return try AgentWireJSON.decode(from: data)

        default:
            throw AgentWireError(code: AgentWireError.methodNotFound, message: "Unknown method '\(method)'.")
        }
    }

    // MARK: - Global Methods Implementation

    private func handleStatus(appState: AppState) async -> AgentWireJSON {
        await MainActor.run {
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
            return .object([
                "running": .bool(true),
                "version": .string(version),
                "enableAgentCLI": .bool(appState.settings.enableAgentCLI),
                "recordCount": .int(appState.historyTotalCount),
                "groupCount": .int(appState.groups.count),
                "screenRecordingGranted": .bool(CGPreflightScreenCaptureAccess()),
                "socketPath": .string(activeSocketURL?.path ?? AgentWireSocketPath.resolve().path)
            ])
        }
    }

    private func handleClipboardSearch(
        params: [String: AgentWireJSON],
        appState: AppState
    ) async throws -> AgentWireJSON {
        let queryText = params["query"]?.stringValue ?? ""
        let kindString = (params["kind"]?.stringValue ?? "all").lowercased()
        let favoritesOnly = params["favorites"]?.boolValue ?? false
        let redact = params["redact"]?.boolValue ?? false
        let limit = min(max(params["limit"]?.intValue ?? 20, 1), 100)

        let queryKind: HistoryQuery.Kind = switch kindString {
        case "text": .text
        case "link": .link
        case "image": .image
        case "file": .file
        default: .all
        }

        let query = HistoryQuery(
            query: queryText,
            kind: queryKind,
            favoritesOnly: favoritesOnly,
            offset: 0,
            limit: limit
        )
        let page = try await appState.queryHistoryRecords(query)
        let items: [AgentWireJSON] = page.records.map { record in
            encodeRecordSummary(record, redact: redact)
        }
        return .object([
            "count": .int(items.count),
            "hasMore": .bool(page.hasMore),
            "items": .array(items)
        ])
    }

    private func handleClipboardGet(
        params: [String: AgentWireJSON],
        appState: AppState
    ) async throws -> AgentWireJSON {
        guard let rawID = params["id"]?.stringValue,
              let uuid = UUID(uuidString: rawID) else {
            throw AgentWireError(code: AgentWireError.invalidParams, message: "Valid UUID 'id' is required.")
        }
        let record = await MainActor.run { appState.fetchRecord(id: uuid) }
        guard let record else {
            throw AgentWireError(code: AgentWireError.invalidParams, message: "Clipboard record not found: \(rawID)")
        }
        return encodeRecordFull(record)
    }

    private func handleClipboardCopy(
        params: [String: AgentWireJSON],
        appState: AppState
    ) async throws -> AgentWireJSON {
        let text = params["text"]?.stringValue
        let file = params["file"]?.stringValue
        let groupName = params["group"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)

        let inserted: ClipboardRecord? = try await MainActor.run {
            let limits = appState.settings.historyLimits
            if let text {
                let record = try ClipboardRecordFactory.record(from: .text(text), limits: limits)
                _ = ClipboardCoordinator.shared.writeRecord(record, policy: .ingestOnce(.text(text)))
                return record
            } else if let file {
                let expanded = (file as NSString).expandingTildeInPath
                guard FileManager.default.fileExists(atPath: expanded) else {
                    throw AgentWireError(code: AgentWireError.invalidParams, message: "File does not exist: \(expanded)")
                }
                let record = try ClipboardRecordFactory.record(from: .files([expanded]), limits: limits)
                _ = ClipboardCoordinator.shared.writeRecord(record, policy: .ingestOnce(.files([expanded])))
                return record
            } else {
                throw AgentWireError(code: AgentWireError.invalidParams, message: "Provide either 'text' or 'file'.")
            }
        }

        guard let inserted else {
            throw AgentWireError(code: AgentWireError.internalError, message: "Failed to write clipboard item.")
        }

        if let groupName, !groupName.isEmpty {
            let matchingGroup = await MainActor.run {
                appState.groups.first { $0.group.name.caseInsensitiveCompare(groupName) == .orderedSame }?.group
            }
            if let matchingGroup {
                _ = await appState.setGroupMembership([inserted.id], groupID: matchingGroup.id, isMember: true)
            }
        }

        return .object([
            "id": .string(inserted.id.uuidString),
            "kind": .string(inserted.kind.rawValue)
        ])
    }

    private func handleGroupsList(appState: AppState) async -> AgentWireJSON {
        await MainActor.run {
            let items: [AgentWireJSON] = appState.groups.map { summary in
                .object([
                    "id": .string(summary.group.id.uuidString),
                    "name": .string(summary.group.name),
                    "count": .int(summary.memberCount)
                ])
            }
            return .object(["groups": .array(items)])
        }
    }

    private func handleWindowsList(params: [String: AgentWireJSON]) -> AgentWireJSON {
        let appFilter = params["app"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let includeAll = params["all"]?.boolValue ?? false

        let options: CGWindowListOption = includeAll
            ? [.optionAll, .excludeDesktopElements]
            : [.optionOnScreenOnly, .excludeDesktopElements]
        let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        let myPID = ProcessInfo.processInfo.processIdentifier

        var results: [AgentWireJSON] = []
        for entry in list {
            let layer = (entry[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            if !includeAll && layer != 0 { continue }
            let pid = (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
            if pid == myPID { continue }
            guard let wid = (entry[kCGWindowNumber as String] as? NSNumber)?.intValue, wid > 0 else { continue }
            let owner = (entry[kCGWindowOwnerName as String] as? String) ?? ""
            let title = (entry[kCGWindowName as String] as? String) ?? ""
            guard let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }
            if !includeAll && (bounds.width < 80 || bounds.height < 60) { continue }
            if !appFilter.isEmpty && !owner.lowercased().contains(appFilter) { continue }

            let isOnScreen = (entry[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? false
            results.append(.object([
                "windowID": .int(wid),
                "app": .string(owner),
                "ownerPID": .int(Int(pid)),
                "title": .string(title),
                "occluded": .bool(!isOnScreen),
                "bounds": .object([
                    "x": .double(Double(bounds.origin.x)),
                    "y": .double(Double(bounds.origin.y)),
                    "width": .double(Double(bounds.width)),
                    "height": .double(Double(bounds.height))
                ])
            ]))
        }
        return .object(["windows": .array(results)])
    }

    private func handleCaptureWindow(
        params: [String: AgentWireJSON],
        appState: AppState
    ) async throws -> AgentWireJSON {
        let targetWID = params["windowID"]?.intValue.map { CGWindowID($0) }
        let appQuery = params["app"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let titleQuery = params["title"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let captureOccluded = params["occluded"]?.boolValue ?? false
        let styled = params["styled"]?.boolValue ?? false
        let requestedOutputPath = params["outputPath"]?.stringValue

        let content = try await SCShareableContent.excludingDesktopWindows(
            false,
            onScreenWindowsOnly: !captureOccluded
        )
        let myPID = ProcessInfo.processInfo.processIdentifier
        let match: SCWindow? = content.windows.first { win in
            guard win.owningApplication?.processID != myPID else { return false }
            if let targetWID {
                return win.windowID == targetWID
            }
            if let appQuery, !appQuery.isEmpty {
                let ownerName = win.owningApplication?.applicationName.lowercased() ?? ""
                guard ownerName.contains(appQuery) else { return false }
                if let titleQuery, !titleQuery.isEmpty {
                    let winTitle = win.title?.lowercased() ?? ""
                    return winTitle.contains(titleQuery)
                }
                return win.frame.width >= 80 && win.frame.height >= 60
            }
            return false
        }

        guard let scWindow = match else {
            throw AgentWireError(code: AgentWireError.invalidParams, message: "No matching window found for capture.")
        }

        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        let config = SCStreamConfiguration()
        config.capturesAudio = false
        config.showsCursor = false
        let scale = await MainActor.run { NSScreen.main?.backingScaleFactor ?? 2.0 }
        config.width = max(1, Int((scWindow.frame.width * scale).rounded()))
        config.height = max(1, Int((scWindow.frame.height * scale).rounded()))
        config.scalesToFit = false

        let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        let pngData = try await renderCapturedPNG(
            cgImage: cgImage,
            logicalWidth: Double(scWindow.frame.width),
            logicalHeight: Double(scWindow.frame.height),
            styled: styled,
            appState: appState
        )
        let outURL = try writePNGOutput(pngData, requestedPath: requestedOutputPath, prefix: "window")
        return .object([
            "outputPath": .string(outURL.path),
            "windowID": .int(Int(scWindow.windowID)),
            "app": .string(scWindow.owningApplication?.applicationName ?? ""),
            "width": .int(cgImage.width),
            "height": .int(cgImage.height)
        ])
    }

    private func handleCaptureRegion(
        params: [String: AgentWireJSON],
        appState: AppState
    ) async throws -> AgentWireJSON {
        guard let rectObj = params["rect"]?.objectValue,
              let x = rectObj["x"]?.doubleValue,
              let y = rectObj["y"]?.doubleValue,
              let width = rectObj["width"]?.doubleValue, width > 0,
              let height = rectObj["height"]?.doubleValue, height > 0 else {
            throw AgentWireError(code: AgentWireError.invalidParams, message: "Invalid 'rect' parameter.")
        }

        let styled = params["styled"]?.boolValue ?? false
        let requestedOutputPath = params["outputPath"]?.stringValue
        let targetRect = CGRect(x: x, y: y, width: width, height: height)

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first(where: { $0.frame.intersects(targetRect) }) ?? content.displays.first else {
            throw AgentWireError(code: AgentWireError.internalError, message: "No display available for region capture.")
        }

        let intersection = targetRect.intersection(display.frame)
        guard !intersection.isEmpty else {
            throw AgentWireError(code: AgentWireError.invalidParams, message: "Requested rect does not intersect any display.")
        }

        let localSourceRect = CGRect(
            x: intersection.origin.x - display.frame.origin.x,
            y: intersection.origin.y - display.frame.origin.y,
            width: intersection.width,
            height: intersection.height
        )
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = false
        config.showsCursor = false
        config.sourceRect = localSourceRect
        let scale = await MainActor.run { NSScreen.main?.backingScaleFactor ?? 2.0 }
        config.width = max(1, Int((intersection.width * scale).rounded()))
        config.height = max(1, Int((intersection.height * scale).rounded()))

        let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        let pngData = try await renderCapturedPNG(
            cgImage: cgImage,
            logicalWidth: Double(intersection.width),
            logicalHeight: Double(intersection.height),
            styled: styled,
            appState: appState
        )
        let outURL = try writePNGOutput(pngData, requestedPath: requestedOutputPath, prefix: "region")
        return .object([
            "outputPath": .string(outURL.path),
            "width": .int(cgImage.width),
            "height": .int(cgImage.height)
        ])
    }

    private func handleAnnotate(
        params: [String: AgentWireJSON],
        appState: AppState
    ) async throws -> AgentWireJSON {
        guard let inputPath = params["inputPath"]?.stringValue, !inputPath.isEmpty else {
            throw AgentWireError(code: AgentWireError.invalidParams, message: "'inputPath' is required.")
        }
        let expandedInput = (inputPath as NSString).expandingTildeInPath
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: expandedInput) as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw AgentWireError(code: AgentWireError.invalidParams, message: "Unable to load image at \(expandedInput).")
        }

        let rawItems = params["annotations"]?.arrayValue ?? []
        let styled = params["styled"]?.boolValue ?? false
        let requestedOutputPath = params["outputPath"]?.stringValue

        let ocrBoxes = Self.recognizeTextBoxes(in: cgImage)
        let widthDouble = Double(cgImage.width)
        let heightDouble = Double(cgImage.height)

        var builtAnnotations: [ScreenshotAnnotation] = []
        for item in rawItems {
            guard let kind = item["type"]?.stringValue?.lowercased() else { continue }
            switch kind {
            case "step", "box", "redact":
                guard let target = item["targetText"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !target.isEmpty else {
                    continue
                }
                guard let match = ocrBoxes.first(where: { $0.text.localizedCaseInsensitiveContains(target) }) else {
                    throw AgentWireError(
                        code: AgentWireError.invalidParams,
                        message: "Target text '\(target)' was not found in image OCR text."
                    )
                }
                if kind == "step" {
                    let stepNum = item["number"]?.intValue ?? 1
                    let cx = max(0.02, min(0.98, Double(match.box.minX) - 0.02))
                    let cy = Double(match.box.midY)
                    builtAnnotations.append(
                        ScreenshotAnnotation(
                            kind: .stepStamp,
                            startX: cx,
                            startY: cy,
                            endX: cx,
                            endY: cy,
                            lineWidthNormalized: 0.018,
                            color: .red,
                            sequenceNumber: stepNum
                        )
                    )
                } else {
                    let padX = min(0.015, Double(match.box.width) * 0.12)
                    let padY = min(0.015, Double(match.box.height) * 0.25)
                    let minX = max(0.0, Double(match.box.minX) - padX)
                    let minY = max(0.0, Double(match.box.minY) - padY)
                    let maxX = min(1.0, Double(match.box.maxX) + padX)
                    let maxY = min(1.0, Double(match.box.maxY) + padY)
                    builtAnnotations.append(
                        ScreenshotAnnotation(
                            kind: kind == "redact" ? .mosaic : .rectangle,
                            startX: minX,
                            startY: minY,
                            endX: maxX,
                            endY: maxY,
                            lineWidthNormalized: kind == "redact" ? 0.02 : 0.008,
                            color: .red
                        )
                    )
                }

            case "arrow":
                guard let fromObj = item["from"]?.objectValue,
                      let toObj = item["to"]?.objectValue,
                      let x1 = fromObj["x"]?.doubleValue,
                      let y1 = fromObj["y"]?.doubleValue,
                      let x2 = toObj["x"]?.doubleValue,
                      let y2 = toObj["y"]?.doubleValue else {
                    continue
                }
                let isNormalized = (0.0...1.0).contains(x1) && (0.0...1.0).contains(y1)
                    && (0.0...1.0).contains(x2) && (0.0...1.0).contains(y2)
                let nx1 = isNormalized ? x1 : x1 / max(1.0, widthDouble)
                let ny1 = isNormalized ? y1 : y1 / max(1.0, heightDouble)
                let nx2 = isNormalized ? x2 : x2 / max(1.0, widthDouble)
                let ny2 = isNormalized ? y2 : y2 / max(1.0, heightDouble)
                builtAnnotations.append(
                    ScreenshotAnnotation(
                        kind: .arrow,
                        startX: nx1,
                        startY: ny1,
                        endX: nx2,
                        endY: ny2,
                        lineWidthNormalized: 0.008,
                        color: .red
                    )
                )

            default:
                continue
            }
        }

        let style: ScreenshotStyle = await MainActor.run {
            if styled {
                return appState.settings.screenshotStyle
            }
            var plain = ScreenshotStyle.default
            plain.cornerRadius = 0
            plain.shadowEnabled = false
            plain.shadowBlur = 0
            plain.contentPadding = 0
            return plain
        }
        let pngData: Data? = await MainActor.run {
            ScreenshotRenderer.renderCropped(
                cropped: cgImage,
                selection: ScreenshotRect(x: 0, y: 0, width: widthDouble, height: heightDouble),
                annotations: builtAnnotations,
                style: style,
                format: .png
            )
        }
        guard let pngData else {
            throw AgentWireError(code: AgentWireError.internalError, message: "Failed to render annotated image.")
        }
        let outURL = try writePNGOutput(pngData, requestedPath: requestedOutputPath, prefix: "annotated")
        return .object([
            "outputPath": .string(outURL.path),
            "annotationCount": .int(builtAnnotations.count)
        ])
    }

    // MARK: - MCP Tools Bridge

    private func collectMCPTools(activeSurface: (any AgentActionSurface)?) async -> [AgentMCPToolDescriptor] {
        var tools = Self.globalMCPTools
        if let activeSurface {
            let surfaceTools: [AgentMCPToolDescriptor] = await MainActor.run {
                activeSurface.toolDefinitions.map { def in
                    let schemaData = def.inputJSONSchema.data(using: .utf8) ?? Data("{}".utf8)
                    let schemaJSON = (try? AgentWireJSON.decode(from: schemaData)) ?? .object([:])
                    return AgentMCPToolDescriptor(
                        name: def.name,
                        title: def.name,
                        description: def.summary,
                        inputSchema: schemaJSON
                    )
                }
            }
            tools.append(contentsOf: surfaceTools)
        }
        return tools
    }

    private func invokeMCPTool(
        name: String,
        arguments: [String: AgentWireJSON],
        appState: AppState,
        activeSurface: (any AgentActionSurface)?
    ) async throws -> AgentMCPToolResult {
        switch name {
        case "pasteplus_status":
            let json = await handleStatus(appState: appState)
            return .json(json)
        case "clipboard_search":
            let json = try await handleClipboardSearch(params: arguments, appState: appState)
            return .json(json)
        case "clipboard_get":
            let json = try await handleClipboardGet(params: arguments, appState: appState)
            return .json(json)
        case "clipboard_write":
            let json = try await handleClipboardCopy(params: arguments, appState: appState)
            return .json(json)
        case "groups_list":
            let json = await handleGroupsList(appState: appState)
            return .json(json)
        case "windows_list":
            return .json(handleWindowsList(params: arguments))
        case "capture_window":
            let json = try await handleCaptureWindow(params: arguments, appState: appState)
            return .json(json)
        case "capture_region":
            let json = try await handleCaptureRegion(params: arguments, appState: appState)
            return .json(json)
        case "image_annotate":
            let json = try await handleAnnotate(params: arguments, appState: appState)
            return .json(json)
        default:
            if let activeSurface {
                let argsJSON = AgentWireJSON.object(arguments).jsonString() ?? "{}"
                let output = try await activeSurface.invoke(tool: name, argumentsJSON: argsJSON)
                var items: [AgentMCPContentItem] = [.text(output.text)]
                if let img = output.image {
                    items.append(.image(data: img.base64Data, mimeType: img.mimeType))
                }
                return AgentMCPToolResult(content: items, isError: output.isError)
            }
            throw AgentWireError(code: AgentWireError.methodNotFound, message: "Unknown MCP tool '\(name)'.")
        }
    }

    // MARK: - Internal Helpers

    private func renderCapturedPNG(
        cgImage: CGImage,
        logicalWidth: Double,
        logicalHeight: Double,
        styled: Bool,
        appState: AppState
    ) async throws -> Data {
        if !styled {
            guard let data = ImageExportEncoder.encode(cgImage, format: .png) else {
                throw AgentWireError(code: AgentWireError.internalError, message: "PNG encoding failed.")
            }
            return data
        }
        let style = await MainActor.run { appState.settings.screenshotStyle }
        let rendered = await MainActor.run {
            ScreenshotRenderer.renderCropped(
                cropped: cgImage,
                selection: ScreenshotRect(x: 0, y: 0, width: logicalWidth, height: logicalHeight),
                annotations: [],
                style: style,
                format: .png
            )
        }
        guard let rendered else {
            throw AgentWireError(code: AgentWireError.internalError, message: "Styled capture rendering failed.")
        }
        return rendered
    }

    private func writePNGOutput(_ data: Data, requestedPath: String?, prefix: String) throws -> URL {
        if let requestedPath, !requestedPath.isEmpty {
            let expanded = (requestedPath as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic])
            return url
        }
        guard let url = AgentOutboundService.exportPNGFile(data, maxPixelEdge: 4096, prefix: prefix) else {
            throw AgentWireError(code: AgentWireError.internalError, message: "Unable to write capture output PNG.")
        }
        return url
    }

    private func encodeRecordSummary(_ record: ClipboardRecord, redact: Bool) -> AgentWireJSON {
        var previewText = record.preview
        if redact {
            previewText = ClipboardTextTransforms.apply(.redactSecrets, to: previewText)?.output ?? previewText
        }
        var dict: [String: AgentWireJSON] = [
            "id": .string(record.id.uuidString),
            "kind": .string(record.kind.rawValue),
            "preview": .string(previewText),
            "isFavorite": .bool(record.isFavorite),
            "createdAt": .double(record.createdAt.timeIntervalSince1970)
        ]
        if let ocr = record.ocrText, !ocr.isEmpty {
            let redactedOCR = redact ? (ClipboardTextTransforms.apply(.redactSecrets, to: ocr)?.output ?? ocr) : ocr
            dict["ocrText"] = .string(redactedOCR)
        }
        if let app = record.sourceApplicationName {
            dict["sourceApp"] = .string(app)
        }
        return .object(dict)
    }

    private func encodeRecordFull(_ record: ClipboardRecord) -> AgentWireJSON {
        var dict: [String: AgentWireJSON] = [
            "id": .string(record.id.uuidString),
            "kind": .string(record.kind.rawValue),
            "preview": .string(record.preview),
            "isFavorite": .bool(record.isFavorite),
            "createdAt": .double(record.createdAt.timeIntervalSince1970)
        ]
        if let text = record.text { dict["text"] = .string(text) }
        if let ocr = record.ocrText { dict["ocrText"] = .string(ocr) }
        if let url = record.urlString { dict["urlString"] = .string(url) }
        if let path = record.imagePath { dict["imagePath"] = .string(path) }
        if let app = record.sourceApplicationName { dict["sourceApp"] = .string(app) }
        return .object(dict)
    }

    nonisolated static func recognizeTextBoxes(in image: CGImage) -> [(text: String, box: CGRect)] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try? handler.perform([request])
        let observations = request.results ?? []
        return observations.compactMap { obs in
            guard let text = obs.topCandidates(1).first?.string, !text.isEmpty else { return nil }
            let vb = obs.boundingBox
            // Convert Vision normalized bottom-left origin to top-left origin [0...1].
            let topLeftBox = CGRect(x: vb.minX, y: 1.0 - vb.maxY, width: vb.width, height: vb.height)
            return (text, topLeftBox)
        }
    }

    private static let globalMCPTools: [AgentMCPToolDescriptor] = [
        AgentMCPToolDescriptor(
            name: "pasteplus_status",
            title: "PastePlus Status",
            description: "Check PastePlus daemon status, clipboard counts, and permission readiness.",
            inputSchema: .object(["type": .string("object"), "properties": .object([:])])
        ),
        AgentMCPToolDescriptor(
            name: "clipboard_search",
            title: "Search Clipboard",
            description: "Search clipboard text, URLs, files, and offline image OCR text.",
            inputSchema: .object([
                "type": .string("object"),
                "properties": .object([
                    "query": .object(["type": .string("string")]),
                    "kind": .object(["type": .string("string")]),
                    "favorites": .object(["type": .string("boolean")]),
                    "limit": .object(["type": .string("integer")])
                ])
            ])
        ),
        AgentMCPToolDescriptor(
            name: "clipboard_get",
            title: "Get Clipboard Record",
            description: "Fetch full metadata and text/OCR content for a clipboard record by UUID.",
            inputSchema: .object([
                "type": .string("object"),
                "properties": .object(["id": .object(["type": .string("string")])]),
                "required": .array([.string("id")])
            ])
        ),
        AgentMCPToolDescriptor(
            name: "clipboard_write",
            title: "Write Clipboard",
            description: "Write text or a local file path to the macOS pasteboard (optionally tagging a collection).",
            inputSchema: .object([
                "type": .string("object"),
                "properties": .object([
                    "text": .object(["type": .string("string")]),
                    "file": .object(["type": .string("string")]),
                    "group": .object(["type": .string("string")])
                ])
            ])
        ),
        AgentMCPToolDescriptor(
            name: "groups_list",
            title: "List Favorite Groups",
            description: "List PastePlus favorite collections and item counts.",
            inputSchema: .object(["type": .string("object"), "properties": .object([:])])
        ),
        AgentMCPToolDescriptor(
            name: "windows_list",
            title: "List Windows",
            description: "List capturable desktop windows with window IDs, app owners, titles, and bounds.",
            inputSchema: .object([
                "type": .string("object"),
                "properties": .object([
                    "app": .object(["type": .string("string")]),
                    "all": .object(["type": .string("boolean")])
                ])
            ])
        ),
        AgentMCPToolDescriptor(
            name: "capture_window",
            title: "Capture Window",
            description: "Capture a specific window by windowID or app name, optionally capturing occluded windows cleanly.",
            inputSchema: .object([
                "type": .string("object"),
                "properties": .object([
                    "windowID": .object(["type": .string("integer")]),
                    "app": .object(["type": .string("string")]),
                    "title": .object(["type": .string("string")]),
                    "occluded": .object(["type": .string("boolean")]),
                    "styled": .object(["type": .string("boolean")]),
                    "outputPath": .object(["type": .string("string")])
                ])
            ])
        ),
        AgentMCPToolDescriptor(
            name: "capture_region",
            title: "Capture Screen Region",
            description: "Capture a screen coordinate rectangle into a PNG file.",
            inputSchema: .object([
                "type": .string("object"),
                "properties": .object([
                    "rect": .object(["type": .string("object")]),
                    "styled": .object(["type": .string("boolean")]),
                    "outputPath": .object(["type": .string("string")])
                ]),
                "required": .array([.string("rect")])
            ])
        ),
        AgentMCPToolDescriptor(
            name: "image_annotate",
            title: "Annotate Image",
            description: "Add step badges, highlight boxes, privacy redactions, or arrows using OCR text anchors or pixel coordinates.",
            inputSchema: .object([
                "type": .string("object"),
                "properties": .object([
                    "inputPath": .object(["type": .string("string")]),
                    "annotations": .object(["type": .string("array")]),
                    "styled": .object(["type": .string("boolean")]),
                    "outputPath": .object(["type": .string("string")])
                ]),
                "required": .array([.string("inputPath"), .string("annotations")])
            ])
        )
    ]
}
