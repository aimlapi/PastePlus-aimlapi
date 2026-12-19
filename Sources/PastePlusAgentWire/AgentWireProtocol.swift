import Darwin
import Foundation

// MARK: - Constants & Method Names

public enum AgentWireConstants {
    public static let socketDirectoryName = "agent"
    public static let socketFileName = "agent.sock"
    public static let socketPathEnv = "PASTEPLUS_AGENT_SOCKET"
    public static let tokenEnv = "PASTEPLUS_AGENT_TOKEN"
    public static let fallbackDirectoryPrefix = "pasteplus-agent"
    public static let appBundleIdentifier = "local.pasteplus"
    public static let launchedByCLIArgument = "--launched-by-cli"
    public static let defaultRequestTimeout: TimeInterval = 30.0
    public static let defaultLaunchTimeout: TimeInterval = 5.0
    public static let maxUnixSocketPathBytes = 100
}

public enum AgentWireMethod {
    public static let status = "status"
    public static let clipboardSearch = "clipboard.search"
    public static let clipboardGet = "clipboard.get"
    public static let clipboardCopy = "clipboard.copy"
    public static let groupsList = "groups.list"
    public static let windowsList = "windows.list"
    public static let captureWindow = "capture.window"
    public static let captureRegion = "capture.region"
    public static let annotate = "annotate"
    public static let agentTools = "agent.tools"
    public static let agentCall = "agent.call"
}

// MARK: - Dynamic JSON

public enum AgentWireJSON: Codable, Equatable, Hashable, Sendable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([AgentWireJSON])
    case object([String: AgentWireJSON])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([AgentWireJSON].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: AgentWireJSON].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported JSON value"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:
            try container.encodeNil()
        case .bool(let value):
            try container.encode(value)
        case .int(let value):
            try container.encode(value)
        case .double(let value):
            try container.encode(value)
        case .string(let value):
            try container.encode(value)
        case .array(let value):
            try container.encode(value)
        case .object(let value):
            try container.encode(value)
        }
    }

    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    public var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    public var intValue: Int? {
        switch self {
        case .int(let value):
            return value
        case .double(let value):
            return Int(exactly: value)
        default:
            return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .double(let value):
            return value
        case .int(let value):
            return Double(value)
        default:
            return nil
        }
    }

    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    public var arrayValue: [AgentWireJSON]? {
        if case .array(let value) = self { return value }
        return nil
    }

    public var objectValue: [String: AgentWireJSON]? {
        if case .object(let value) = self { return value }
        return nil
    }

    public subscript(key: String) -> AgentWireJSON? {
        guard case .object(let dict) = self else { return nil }
        return dict[key]
    }

    public subscript(index: Int) -> AgentWireJSON? {
        guard case .array(let items) = self, items.indices.contains(index) else { return nil }
        return items[index]
    }

    public func jsonData(prettyPrinted: Bool = false) throws -> Data {
        let encoder = JSONEncoder()
        var formatting: JSONEncoder.OutputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        if prettyPrinted {
            formatting.insert(.prettyPrinted)
        }
        encoder.outputFormatting = formatting
        return try encoder.encode(self)
    }

    public func jsonString(prettyPrinted: Bool = false) -> String? {
        guard let data = try? jsonData(prettyPrinted: prettyPrinted) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    public static func decode(from data: Data) throws -> AgentWireJSON {
        try JSONDecoder().decode(AgentWireJSON.self, from: data)
    }
}

extension AgentWireJSON: ExpressibleByNilLiteral {
    public init(nilLiteral: ()) { self = .null }
}

extension AgentWireJSON: ExpressibleByBooleanLiteral {
    public init(booleanLiteral value: Bool) { self = .bool(value) }
}

extension AgentWireJSON: ExpressibleByIntegerLiteral {
    public init(integerLiteral value: Int) { self = .int(value) }
}

extension AgentWireJSON: ExpressibleByFloatLiteral {
    public init(floatLiteral value: Double) { self = .double(value) }
}

extension AgentWireJSON: ExpressibleByStringLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
}

extension AgentWireJSON: ExpressibleByArrayLiteral {
    public init(arrayLiteral elements: AgentWireJSON...) { self = .array(elements) }
}

extension AgentWireJSON: ExpressibleByDictionaryLiteral {
    public init(dictionaryLiteral elements: (String, AgentWireJSON)...) {
        self = .object(Dictionary(elements, uniquingKeysWith: { _, latest in latest }))
    }
}

// MARK: - Wire Envelope

public struct AgentWireError: Codable, Equatable, Sendable, Error, LocalizedError {
    public static let parseError = -32700
    public static let invalidRequest = -32600
    public static let methodNotFound = -32601
    public static let invalidParams = -32602
    public static let internalError = -32603
    public static let unauthorized = -32001
    public static let forbidden = -32003

    public var code: Int
    public var message: String
    public var data: AgentWireJSON?

    public init(code: Int, message: String, data: AgentWireJSON? = nil) {
        self.code = code
        self.message = message
        self.data = data
    }

    public var errorDescription: String? {
        message
    }
}

public struct AgentWireRequest: Codable, Equatable, Sendable {
    public var jsonrpc: String
    public var id: AgentWireJSON?
    public var token: String?
    public var callerExecutable: String?
    public var callerPID: Int32?
    public var method: String
    public var params: [String: AgentWireJSON]?

    public init(
        jsonrpc: String = "2.0",
        id: AgentWireJSON? = .int(1),
        token: String? = nil,
        callerExecutable: String? = ProcessInfo.processInfo.arguments.first,
        callerPID: Int32? = getpid(),
        method: String,
        params: [String: AgentWireJSON]? = nil
    ) {
        self.jsonrpc = jsonrpc
        self.id = id
        self.token = token
        self.callerExecutable = callerExecutable
        self.callerPID = callerPID
        self.method = method
        self.params = params
    }

    private enum CodingKeys: String, CodingKey {
        case jsonrpc
        case id
        case token
        case callerExecutable
        case callerPID
        case method
        case params
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.jsonrpc = try container.decodeIfPresent(String.self, forKey: .jsonrpc) ?? "2.0"
        self.id = try container.decodeIfPresent(AgentWireJSON.self, forKey: .id)
        self.token = try container.decodeIfPresent(String.self, forKey: .token)
        self.callerExecutable = try container.decodeIfPresent(String.self, forKey: .callerExecutable)
        self.callerPID = try container.decodeIfPresent(Int32.self, forKey: .callerPID)
        self.method = try container.decode(String.self, forKey: .method)
        self.params = try container.decodeIfPresent([String: AgentWireJSON].self, forKey: .params)
    }
}

public struct AgentWireResponse: Codable, Equatable, Sendable {
    public var jsonrpc: String
    public var id: AgentWireJSON?
    public var result: AgentWireJSON?
    public var error: AgentWireError?

    public init(
        jsonrpc: String = "2.0",
        id: AgentWireJSON? = nil,
        result: AgentWireJSON? = nil,
        error: AgentWireError? = nil
    ) {
        self.jsonrpc = jsonrpc
        self.id = id
        self.result = result
        self.error = error
    }

    private enum CodingKeys: String, CodingKey {
        case jsonrpc
        case id
        case result
        case error
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.jsonrpc = try container.decodeIfPresent(String.self, forKey: .jsonrpc) ?? "2.0"
        self.id = try container.decodeIfPresent(AgentWireJSON.self, forKey: .id)
        self.result = try container.decodeIfPresent(AgentWireJSON.self, forKey: .result)
        self.error = try container.decodeIfPresent(AgentWireError.self, forKey: .error)
    }

    public static func success(id: AgentWireJSON? = nil, result: AgentWireJSON) -> AgentWireResponse {
        AgentWireResponse(jsonrpc: "2.0", id: id, result: result, error: nil)
    }

    public static func failure(id: AgentWireJSON? = nil, error: AgentWireError) -> AgentWireResponse {
        AgentWireResponse(jsonrpc: "2.0", id: id, result: nil, error: error)
    }

    public static func failure(
        id: AgentWireJSON? = nil,
        code: Int,
        message: String,
        data: AgentWireJSON? = nil
    ) -> AgentWireResponse {
        failure(id: id, error: AgentWireError(code: code, message: message, data: data))
    }
}

// MARK: - Socket Path Resolution

public enum AgentWireSocketPath {
    public static var defaultSocketURL: URL {
        resolve()
    }

    public static func resolve(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let rawOverride = environment[AgentWireConstants.socketPathEnv]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !rawOverride.isEmpty {
            let expanded = (rawOverride as NSString).expandingTildeInPath
            return URL(fileURLWithPath: expanded)
        }

        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
                "Library/Application Support",
                isDirectory: true
            )

        let preferred = appSupport
            .appendingPathComponent("PastePlus", isDirectory: true)
            .appendingPathComponent(AgentWireConstants.socketDirectoryName, isDirectory: true)
            .appendingPathComponent(AgentWireConstants.socketFileName)

        if preferred.path.utf8.count < AgentWireConstants.maxUnixSocketPathBytes {
            return preferred
        }

        return fallbackSocketURL()
    }

    public static func fallbackSocketURL(uid: uid_t = getuid()) -> URL {
        let dirName = "\(AgentWireConstants.fallbackDirectoryPrefix)-\(uid)"
        let tempCandidate = FileManager.default.temporaryDirectory
            .appendingPathComponent(dirName, isDirectory: true)
            .appendingPathComponent(AgentWireConstants.socketFileName)

        if tempCandidate.path.utf8.count < AgentWireConstants.maxUnixSocketPathBytes {
            return tempCandidate
        }

        return URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent(dirName, isDirectory: true)
            .appendingPathComponent(AgentWireConstants.socketFileName)
    }

    /// Creates or validates the socket parent directory, verifying via `lstat` that it is a real
    /// directory (not a symlink) owned by the current UID with `0700` permissions.
    public static func ensureSecureSocketDirectory(at dirURL: URL, uid: uid_t = getuid()) -> Bool {
        let dirPath = dirURL.path
        var st = stat()
        if Darwin.lstat(dirPath, &st) != 0 {
            guard errno == ENOENT else {
                return false
            }
            let parentURL = dirURL.deletingLastPathComponent()
            do {
                try FileManager.default.createDirectory(
                    at: parentURL,
                    withIntermediateDirectories: true
                )
            } catch {
                return false
            }
            if Darwin.mkdir(dirPath, 0o700) != 0 && errno != EEXIST {
                return false
            }
            guard Darwin.lstat(dirPath, &st) == 0 else {
                return false
            }
        }

        guard (st.st_mode & S_IFMT) == S_IFDIR, st.st_uid == uid else {
            return false
        }

        if (st.st_mode & 0o777) != 0o700 {
            guard Darwin.chmod(dirPath, 0o700) == 0 else {
                return false
            }
            var verified = stat()
            guard Darwin.lstat(dirPath, &verified) == 0,
                  (verified.st_mode & S_IFMT) == S_IFDIR,
                  verified.st_uid == uid,
                  (verified.st_mode & 0o777) == 0o700 else {
                return false
            }
        }

        return true
    }
}

// MARK: - Unix Domain Socket Client

public enum AgentWireClientError: Error, LocalizedError, Sendable, Equatable {
    case socketPathTooLong(String)
    case daemonUnavailable(path: String, errno: Int32)
    case socketCreationFailed(errno: Int32)
    case connectionFailed(path: String, errno: Int32)
    case timedOut(seconds: TimeInterval)
    case ioFailed(operation: String, errno: Int32)
    case emptyResponse
    case invalidResponse(String)

    public var errorDescription: String? {
        switch self {
        case .socketPathTooLong(let path):
            return "Unix socket path exceeds sun_path limit: \(path)"
        case .daemonUnavailable(let path, let err):
            return "PastePlus agent socket unavailable at \(path) (\(String(cString: strerror(err))))"
        case .socketCreationFailed(let err):
            return "Failed to create Unix socket (\(String(cString: strerror(err))))"
        case .connectionFailed(let path, let err):
            return "Failed to connect to \(path) (\(String(cString: strerror(err))))"
        case .timedOut(let seconds):
            return "Timed out waiting for PastePlus response after \(String(format: "%.1f", seconds))s"
        case .ioFailed(let operation, let err):
            return "Socket \(operation) failed (\(String(cString: strerror(err))))"
        case .emptyResponse:
            return "Received empty response from PastePlus agent socket"
        case .invalidResponse(let detail):
            return "Invalid response from PastePlus agent socket: \(detail)"
        }
    }
}

public struct AgentWireSocketClient: Sendable {
    public let socketURL: URL
    public let timeout: TimeInterval

    private static let maxResponseBytes = 64 * 1024 * 1024

    public init(
        socketURL: URL = AgentWireSocketPath.resolve(),
        timeout: TimeInterval = AgentWireConstants.defaultRequestTimeout
    ) {
        self.socketURL = socketURL
        self.timeout = max(0.1, timeout)
    }

    public func isReachable(timeout: TimeInterval = 0.25) -> Bool {
        do {
            let fd = try connectSocket(deadline: Date().addingTimeInterval(max(0.05, timeout)))
            Darwin.close(fd)
            return true
        } catch {
            return false
        }
    }

    public func send(_ request: AgentWireRequest) throws -> AgentWireResponse {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        var payload = try encoder.encode(request)
        payload.append(0x0A)

        let deadline = Date().addingTimeInterval(timeout)
        let fd = try connectSocket(deadline: deadline)
        defer { Darwin.close(fd) }

        try writeAll(fd: fd, data: payload, deadline: deadline)
        let lineData = try readLine(fd: fd, deadline: deadline)

        guard !lineData.isEmpty else {
            throw AgentWireClientError.emptyResponse
        }

        do {
            return try JSONDecoder().decode(AgentWireResponse.self, from: lineData)
        } catch {
            throw AgentWireClientError.invalidResponse(error.localizedDescription)
        }
    }

    private func connectSocket(deadline: Date) throws -> Int32 {
        let pathBytes = Array(socketURL.path.utf8CString)
        var addr = sockaddr_un()
        let sunPathCapacity = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= sunPathCapacity else {
            throw AgentWireClientError.socketPathTooLong(socketURL.path)
        }

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw AgentWireClientError.socketCreationFailed(errno: errno)
        }

        var closedOnError = true
        defer {
            if closedOnError {
                Darwin.close(fd)
            }
        }

        var noSigPipe: Int32 = 1
        _ = Darwin.setsockopt(
            fd,
            SOL_SOCKET,
            SO_NOSIGPIPE,
            &noSigPipe,
            socklen_t(MemoryLayout<Int32>.size)
        )

        let currentFlags = Darwin.fcntl(fd, F_GETFL, 0)
        if currentFlags >= 0 {
            _ = Darwin.fcntl(fd, F_SETFL, currentFlags | O_NONBLOCK)
        }

        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { rawBuffer in
            pathBytes.withUnsafeBytes { srcBuffer in
                if let dst = rawBuffer.baseAddress, let src = srcBuffer.baseAddress {
                    memcpy(dst, src, pathBytes.count)
                }
            }
        }

        let effectiveAddrLen = socklen_t(MemoryLayout<sockaddr_un>.size)

        while true {
            let result = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                    Darwin.connect(fd, saPtr, effectiveAddrLen)
                }
            }

            if result == 0 {
                closedOnError = false
                return fd
            }

            let err = errno
            if err == EINTR {
                if Date() >= deadline {
                    throw AgentWireClientError.timedOut(seconds: timeout)
                }
                continue
            }

            if err == EINPROGRESS || err == EAGAIN {
                try waitSocket(fd: fd, events: Int16(POLLOUT), deadline: deadline, operation: "connect")
                var socketError: Int32 = 0
                var len = socklen_t(MemoryLayout<Int32>.size)
                if Darwin.getsockopt(fd, SOL_SOCKET, SO_ERROR, &socketError, &len) != 0 {
                    throw AgentWireClientError.connectionFailed(path: socketURL.path, errno: errno)
                }
                if socketError == 0 {
                    closedOnError = false
                    return fd
                }
                throw mapConnectError(path: socketURL.path, err: socketError)
            }

            throw mapConnectError(path: socketURL.path, err: err)
        }
    }

    private func mapConnectError(path: String, err: Int32) -> AgentWireClientError {
        if err == ENOENT || err == ECONNREFUSED || err == ENOTSOCK {
            return .daemonUnavailable(path: path, errno: err)
        }
        return .connectionFailed(path: path, errno: err)
    }

    private func writeAll(fd: Int32, data: Data, deadline: Date) throws {
        var offset = 0
        let total = data.count

        try data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            while offset < total {
                let remaining = total - offset
                let written = Darwin.write(fd, base.advanced(by: offset), remaining)
                if written > 0 {
                    offset += written
                    continue
                }
                if written == 0 {
                    throw AgentWireClientError.ioFailed(operation: "write", errno: EPIPE)
                }

                let err = errno
                if err == EINTR {
                    if Date() >= deadline {
                        throw AgentWireClientError.timedOut(seconds: timeout)
                    }
                    continue
                }
                if err == EAGAIN || err == EWOULDBLOCK {
                    try waitSocket(fd: fd, events: Int16(POLLOUT), deadline: deadline, operation: "write")
                    continue
                }
                throw AgentWireClientError.ioFailed(operation: "write", errno: err)
            }
        }
    }

    private func readLine(fd: Int32, deadline: Date) throws -> Data {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 16 * 1024)

        while true {
            let count = chunk.withUnsafeMutableBytes { rawBuffer -> Int in
                guard let base = rawBuffer.baseAddress else { return -1 }
                return Darwin.read(fd, base, rawBuffer.count)
            }

            if count > 0 {
                if let newlineIdx = chunk[0..<count].firstIndex(of: 0x0A) {
                    buffer.append(contentsOf: chunk[0..<newlineIdx])
                    return trimTrailingCR(buffer)
                }
                buffer.append(contentsOf: chunk[0..<count])
                if buffer.count > Self.maxResponseBytes {
                    throw AgentWireClientError.invalidResponse("Response exceeded \(Self.maxResponseBytes) bytes")
                }
                continue
            }

            if count == 0 {
                return trimTrailingCR(buffer)
            }

            let err = errno
            if err == EINTR {
                if Date() >= deadline {
                    throw AgentWireClientError.timedOut(seconds: timeout)
                }
                continue
            }
            if err == EAGAIN || err == EWOULDBLOCK {
                try waitSocket(fd: fd, events: Int16(POLLIN), deadline: deadline, operation: "read")
                continue
            }
            throw AgentWireClientError.ioFailed(operation: "read", errno: err)
        }
    }

    private func trimTrailingCR(_ data: Data) -> Data {
        if data.last == 0x0D {
            return data.dropLast()
        }
        return data
    }

    private func waitSocket(fd: Int32, events: Int16, deadline: Date, operation: String) throws {
        while true {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 {
                throw AgentWireClientError.timedOut(seconds: timeout)
            }
            let timeoutMs = Int32(min(Double(Int32.max), max(1.0, (remaining * 1000.0).rounded(.up))))
            var pfd = pollfd(fd: fd, events: events, revents: 0)
            let ready = Darwin.poll(&pfd, 1, timeoutMs)
            if ready > 0 {
                return
            }
            if ready == 0 {
                throw AgentWireClientError.timedOut(seconds: timeout)
            }
            let err = errno
            if err == EINTR {
                continue
            }
            throw AgentWireClientError.ioFailed(operation: operation, errno: err)
        }
    }
}

// MARK: - MCP Protocol Types & Stdio Server

public struct AgentMCPToolDescriptor: Codable, Equatable, Sendable {
    public var name: String
    public var title: String?
    public var description: String
    public var inputSchema: AgentWireJSON
    public var annotations: AgentWireJSON?

    public init(
        name: String,
        title: String? = nil,
        description: String,
        inputSchema: AgentWireJSON,
        annotations: AgentWireJSON? = nil
    ) {
        self.name = name
        self.title = title
        self.description = description
        self.inputSchema = inputSchema
        self.annotations = annotations
    }
}

public struct AgentMCPContentItem: Codable, Equatable, Sendable {
    public var type: String
    public var text: String?
    public var data: String?
    public var mimeType: String?

    public init(
        type: String,
        text: String? = nil,
        data: String? = nil,
        mimeType: String? = nil
    ) {
        self.type = type
        self.text = text
        self.data = data
        self.mimeType = mimeType
    }

    public static func text(_ value: String) -> AgentMCPContentItem {
        AgentMCPContentItem(type: "text", text: value)
    }

    public static func image(data: String, mimeType: String) -> AgentMCPContentItem {
        AgentMCPContentItem(type: "image", data: data, mimeType: mimeType)
    }
}

public struct AgentMCPToolResult: Codable, Equatable, Sendable {
    public var content: [AgentMCPContentItem]
    public var isError: Bool
    public var structuredContent: AgentWireJSON?

    public init(
        content: [AgentMCPContentItem],
        isError: Bool = false,
        structuredContent: AgentWireJSON? = nil
    ) {
        self.content = content
        self.isError = isError
        self.structuredContent = structuredContent
    }

    private enum CodingKeys: String, CodingKey {
        case content
        case isError
        case structuredContent
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.content = try container.decodeIfPresent([AgentMCPContentItem].self, forKey: .content) ?? []
        self.isError = try container.decodeIfPresent(Bool.self, forKey: .isError) ?? false
        self.structuredContent = try container.decodeIfPresent(AgentWireJSON.self, forKey: .structuredContent)
    }

    public static func text(_ value: String, isError: Bool = false) -> AgentMCPToolResult {
        AgentMCPToolResult(content: [.text(value)], isError: isError)
    }

    public static func json(_ value: AgentWireJSON, isError: Bool = false) -> AgentMCPToolResult {
        let rendered = value.jsonString(prettyPrinted: true) ?? "{}"
        return AgentMCPToolResult(
            content: [.text(rendered)],
            isError: isError,
            structuredContent: value
        )
    }
}

public protocol MCPToolDispatching: Sendable {
    func listTools() async throws -> [AgentMCPToolDescriptor]
    func callTool(name: String, arguments: [String: AgentWireJSON]) async throws -> AgentMCPToolResult
}

public struct AgentMCPServer: Sendable {
    public static let supportedProtocolVersions: [String] = [
        "2025-11-25",
        "2025-06-18",
        "2025-03-26",
        "2024-11-05"
    ]

    public let dispatcher: any MCPToolDispatching
    public let serverName: String
    public let serverVersion: String

    public init(
        dispatcher: any MCPToolDispatching,
        serverName: String = "PastePlus",
        serverVersion: String = "1.0.0"
    ) {
        self.dispatcher = dispatcher
        self.serverName = serverName
        self.serverVersion = serverVersion
    }

    public func runStdioLoop() async {
        let maxInputLineBytes = 8 * 1024 * 1024
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 16 * 1024)
        var discardingOversizedLine = false

        while true {
            let count = chunk.withUnsafeMutableBytes { rawBuffer -> Int in
                guard let base = rawBuffer.baseAddress else { return -1 }
                return Darwin.read(STDIN_FILENO, base, rawBuffer.count)
            }

            if count > 0 {
                let slice = chunk[0..<count]
                if discardingOversizedLine {
                    if let newlineIdx = slice.firstIndex(of: 0x0A) {
                        discardingOversizedLine = false
                        let nextStart = slice.index(after: newlineIdx)
                        if nextStart < slice.endIndex {
                            buffer.append(contentsOf: slice[nextStart...])
                        }
                    }
                    continue
                }

                buffer.append(contentsOf: slice)
                while let newlineIdx = buffer.firstIndex(of: 0x0A) {
                    var lineData = buffer[..<newlineIdx]
                    if lineData.last == 0x0D {
                        lineData = lineData.dropLast()
                    }
                    buffer.removeSubrange(...newlineIdx)

                    if lineData.count > maxInputLineBytes {
                        if let errorLine = encodeResponse(
                            .failure(id: nil, code: AgentWireError.invalidRequest, message: "Request exceeded maximum size.")
                        ) {
                            writeLineToStdout(errorLine)
                        }
                        continue
                    }

                    guard let line = String(data: lineData, encoding: .utf8) else {
                        if let errorLine = encodeResponse(
                            .failure(id: nil, code: AgentWireError.parseError, message: "Invalid UTF-8 input")
                        ) {
                            writeLineToStdout(errorLine)
                        }
                        continue
                    }

                    if let reply = await handleLine(line) {
                        writeLineToStdout(reply)
                    }
                }

                if buffer.count > maxInputLineBytes {
                    buffer.removeAll(keepingCapacity: false)
                    discardingOversizedLine = true
                    if let errorLine = encodeResponse(
                        .failure(id: nil, code: AgentWireError.invalidRequest, message: "Request exceeded maximum size.")
                    ) {
                        writeLineToStdout(errorLine)
                    }
                }
                continue
            }

            if count == 0 {
                break
            }

            let err = errno
            if err == EINTR {
                continue
            }
            if err == EAGAIN || err == EWOULDBLOCK {
                var pfd = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
                _ = Darwin.poll(&pfd, 1, 100)
                continue
            }
            break
        }

        if !discardingOversizedLine && !buffer.isEmpty {
            let trailing = buffer.last == 0x0D ? buffer.dropLast() : buffer[...]
            if trailing.count <= maxInputLineBytes,
               let line = String(data: trailing, encoding: .utf8),
               let reply = await handleLine(line) {
                writeLineToStdout(reply)
            }
        }
    }

    public func handleLine(_ line: String) async -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }

        guard let data = trimmed.data(using: .utf8) else {
            return encodeResponse(
                .failure(id: nil, code: AgentWireError.parseError, message: "Invalid UTF-8 input")
            )
        }

        let envelope: AgentWireJSON
        do {
            envelope = try AgentWireJSON.decode(from: data)
        } catch {
            return encodeResponse(
                .failure(id: nil, code: AgentWireError.parseError, message: "Parse error: \(error.localizedDescription)")
            )
        }

        guard case .object(let root) = envelope else {
            return encodeResponse(
                .failure(id: nil, code: AgentWireError.invalidRequest, message: "JSON-RPC message must be an object")
            )
        }

        let id = root["id"]
        guard let method = root["method"]?.stringValue, !method.isEmpty else {
            if id == nil {
                return nil
            }
            return encodeResponse(
                .failure(id: id, code: AgentWireError.invalidRequest, message: "Missing or invalid method")
            )
        }

        // Notifications do not have an `id` and must not receive a JSON-RPC reply.
        if method == "notifications/initialized" || id == nil || method.hasPrefix("notifications/") {
            return nil
        }

        let params: [String: AgentWireJSON]
        if let rawParams = root["params"], !rawParams.isNull {
            guard let dict = rawParams.objectValue else {
                return encodeResponse(
                    .failure(id: id, code: AgentWireError.invalidParams, message: "'params' must be a JSON object")
                )
            }
            params = dict
        } else {
            params = [:]
        }

        switch method {
        case "initialize":
            let requestedVersion = params["protocolVersion"]?.stringValue
            let negotiatedVersion = requestedVersion.flatMap { version in
                Self.supportedProtocolVersions.contains(version) ? version : nil
            } ?? Self.supportedProtocolVersions[0]

            let result: AgentWireJSON = .object([
                "protocolVersion": .string(negotiatedVersion),
                "capabilities": .object([
                    "tools": .object([
                        "listChanged": .bool(false)
                    ])
                ]),
                "serverInfo": .object([
                    "name": .string(serverName),
                    "version": .string(serverVersion)
                ])
            ])
            return encodeResponse(.success(id: id, result: result))

        case "ping":
            return encodeResponse(.success(id: id, result: .object([:])))

        case "tools/list":
            do {
                let tools = try await dispatcher.listTools()
                let encodedTools = try encodeToWireJSON(tools)
                return encodeResponse(.success(id: id, result: .object(["tools": encodedTools])))
            } catch {
                return encodeResponse(
                    .failure(id: id, code: AgentWireError.internalError, message: error.localizedDescription)
                )
            }

        case "tools/call":
            guard let name = params["name"]?.stringValue, !name.isEmpty else {
                return encodeResponse(
                    .failure(id: id, code: AgentWireError.invalidParams, message: "tools/call requires non-empty 'name'")
                )
            }

            let arguments: [String: AgentWireJSON]
            if let rawArgs = params["arguments"] {
                guard let dict = rawArgs.objectValue else {
                    return encodeResponse(
                        .failure(id: id, code: AgentWireError.invalidParams, message: "'arguments' must be a JSON object")
                    )
                }
                arguments = dict
            } else {
                arguments = [:]
            }

            let toolResult: AgentMCPToolResult
            do {
                toolResult = try await dispatcher.callTool(name: name, arguments: arguments)
            } catch {
                toolResult = .text(error.localizedDescription, isError: true)
            }

            do {
                let encodedResult = try encodeToWireJSON(toolResult)
                return encodeResponse(.success(id: id, result: encodedResult))
            } catch {
                return encodeResponse(
                    .failure(id: id, code: AgentWireError.internalError, message: error.localizedDescription)
                )
            }

        default:
            return encodeResponse(
                .failure(id: id, code: AgentWireError.methodNotFound, message: "Method not found: \(method)")
            )
        }
    }

    private func encodeToWireJSON<T: Encodable>(_ value: T) throws -> AgentWireJSON {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let data = try encoder.encode(value)
        return try AgentWireJSON.decode(from: data)
    }

    private func encodeResponse(_ response: AgentWireResponse) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(response) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private func writeLineToStdout(_ line: String) {
        guard var data = line.data(using: .utf8) else { return }
        data.append(0x0A)
        var offset = 0
        data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            while offset < data.count {
                let written = Darwin.write(STDOUT_FILENO, base.advanced(by: offset), data.count - offset)
                if written > 0 {
                    offset += written
                } else if written < 0 && errno == EINTR {
                    continue
                } else if written < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) {
                    var pfd = pollfd(fd: STDOUT_FILENO, events: Int16(POLLOUT), revents: 0)
                    if Darwin.poll(&pfd, 1, 1000) <= 0 {
                        break
                    }
                } else {
                    break
                }
            }
        }
    }
}
