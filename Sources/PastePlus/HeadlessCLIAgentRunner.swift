import Darwin
import Foundation
import PastePlusAgentWire
import PastePlusCore

struct AgentCLILaunchSpec {
    let executableURL: URL
    let arguments: [String]
    let environment: [String: String]
}

protocol AgentCLILaunchAdapter: Sendable {
    var agentID: String { get }

    func buildLaunchSpec(
        executableURL: URL,
        mcpBinaryURL: URL,
        socketPath: String,
        ephemeralToken: String,
        prompt: String,
        workingDirectory: URL
    ) throws -> AgentCLILaunchSpec
}

enum HeadlessCLIAgentError: LocalizedError {
    case helperBinaryMissing
    case cliNotInstalled(String)
    case unsupportedAdapter(String)
    case timedOut(TimeInterval)
    case nonZeroExit(Int32, String)

    var errorDescription: String? {
        switch self {
        case .helperBinaryMissing:
            return L("未找到内置 `pasteplus` MCP 辅助程序。", "Embedded `pasteplus` MCP helper binary was not found.")
        case let .cliNotInstalled(name):
            return L("未检测到命令行 Agent「\(name)」。", "CLI agent \"\(name)\" was not found on PATH.")
        case let .unsupportedAdapter(id):
            return L("暂不支持此无头 CLI Agent：\(id)", "Headless runner does not yet support CLI agent: \(id)")
        case let .timedOut(seconds):
            return L("无头 Agent 执行超过 \(Int(seconds)) 秒后已终止。", "Headless CLI agent timed out after \(Int(seconds))s.")
        case let .nonZeroExit(code, stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty
                ? L("命令行 Agent 执行失败（退出码 \(code)）。", "CLI agent exited with status \(code).")
                : L("命令行 Agent 失败（退出码 \(code)）：\(trimmed)", "CLI agent failed (exit \(code)): \(trimmed)")
        }
    }
}

/// 将已安装的无头 CLI 工具（Claude Code / Codex / Antigravity / Gemini CLI / OpenCode）
/// 与 PastePlus 临时 MCP 令牌桥接，统一驱动任意 `AgentActionSurface`。
enum HeadlessCLIAgentRunner {
    private static let adapters: [any AgentCLILaunchAdapter] = [
        ClaudeCodeLaunchAdapter(),
        CodexCLILaunchAdapter(),
        AntigravityCLILaunchAdapter(),
        GeminiCLILaunchAdapter(),
        OpenCodeLaunchAdapter()
    ]

    static func availableHeadlessAgents(custom: [AgentDescriptor]) -> [(descriptor: AgentDescriptor, executableURL: URL)] {
        let supportedIDs = Set(adapters.map(\.agentID))
        return AgentOutboundService.installedCLIAgents(custom: custom).filter { item in
            supportedIDs.contains(item.descriptor.id)
                && item.descriptor.capabilities.contains(.supportsHeadlessExecution)
        }
    }

    static func resolveMCPHelperURL() -> URL? {
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/pasteplus")
        if FileManager.default.isExecutableFile(atPath: bundled.path) {
            return bundled
        }
        let sibling = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("pasteplus")
        if let sibling, FileManager.default.isExecutableFile(atPath: sibling.path) {
            return sibling
        }
        if let installed = AgentOutboundService.resolveExecutableInStandardPaths("pasteplus") {
            return installed
        }
        return nil
    }

    @MainActor
    static func run(
        agentID: String,
        prompt: String,
        surface: (any AgentActionSurface)?,
        customAgents: [AgentDescriptor],
        timeoutSeconds: TimeInterval = 45
    ) async throws -> String {
        guard let descriptor = AgentRegistry.descriptor(id: agentID, custom: customAgents) else {
            throw HeadlessCLIAgentError.cliNotInstalled(agentID)
        }
        guard let executableURL = AgentOutboundService.executableURL(for: descriptor) else {
            throw HeadlessCLIAgentError.cliNotInstalled(descriptor.displayName)
        }
        guard let adapter = adapters.first(where: { $0.agentID == descriptor.id }) else {
            throw HeadlessCLIAgentError.unsupportedAdapter(descriptor.displayName)
        }
        guard let mcpBinaryURL = resolveMCPHelperURL() else {
            throw HeadlessCLIAgentError.helperBinaryMissing
        }

        var composedPrompt = prompt
        if let surface {
            let sceneJSON = (try? JSONEncoder().encode(surface.currentSceneContext())).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            composedPrompt = """
            \(surface.surfaceInstructions)

            Use the MCP tools provided by the `pasteplus` MCP server to perform any edits.
            Current Scene Context:
            \(sceneJSON)

            User Request:
            \(prompt)
            """
        }

        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pasteplus-headless-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        let token = AgentRuntimeHost.shared.registerEphemeralToken(surface: surface)
        defer {
            AgentRuntimeHost.shared.revokeEphemeralToken(token)
            try? FileManager.default.removeItem(at: workDir)
        }
        AgentRuntimeHost.shared.ensureListeningForSession()
        let socketPath = AgentWireSocketPath.resolve().path

        let spec = try adapter.buildLaunchSpec(
            executableURL: executableURL,
            mcpBinaryURL: mcpBinaryURL,
            socketPath: socketPath,
            ephemeralToken: token,
            prompt: composedPrompt,
            workingDirectory: workDir
        )

        return try await executeSubprocess(spec: spec, workingDirectory: workDir, timeoutSeconds: timeoutSeconds)
    }

    private static let maxSubprocessOutputBytes = 8 * 1024 * 1024

    private final class SubprocessState: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var cancelled = false
        private var terminated = false

        func attachProcess(_ proc: Process) -> Bool {
            lock.withLock {
                guard !cancelled else { return false }
                self.process = proc
                return true
            }
        }

        func markTerminated() {
            lock.withLock {
                terminated = true
            }
        }

        func requestCancel() -> (process: Process?, alreadyTerminated: Bool) {
            lock.withLock {
                cancelled = true
                return (process, terminated)
            }
        }

        var isCancelled: Bool {
            lock.withLock { cancelled }
        }

        var isTerminated: Bool {
            lock.withLock { terminated }
        }
    }

    private final class DataBufferBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value = Data()

        func set(_ data: Data) {
            lock.withLock { value = data }
        }

        func get() -> Data {
            lock.withLock { value }
        }
    }

    private nonisolated static func readPipeCapped(fileHandle: FileHandle, maxBytes: Int) -> Data {
        let fd = fileHandle.fileDescriptor
        var collected = Data()
        var chunk = [UInt8](repeating: 0, count: 16 * 1024)
        while true {
            let count = chunk.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.read(fd, base, raw.count)
            }
            if count > 0 {
                if collected.count < maxBytes {
                    let remaining = maxBytes - collected.count
                    collected.append(contentsOf: chunk[0..<min(count, remaining)])
                }
            } else if count == 0 {
                break
            } else if errno == EINTR {
                continue
            } else {
                break
            }
        }
        return collected
    }

    private nonisolated static func executeSubprocess(
        spec: AgentCLILaunchSpec,
        workingDirectory: URL,
        timeoutSeconds: TimeInterval
    ) async throws -> String {
        try Task.checkCancellation()
        let state = SubprocessState()
        let waitSema = DispatchSemaphore(value: 0)
        let termSema = DispatchSemaphore(value: 0)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let outPipe = Pipe()
                    let errPipe = Pipe()
                    defer {
                        try? outPipe.fileHandleForReading.close()
                        try? errPipe.fileHandleForReading.close()
                    }
                    do {
                        let process = Process()
                        process.executableURL = spec.executableURL
                        process.arguments = spec.arguments
                        process.currentDirectoryURL = workingDirectory

                        var env = ProcessInfo.processInfo.environment
                        for (key, value) in spec.environment {
                            env[key] = value
                        }
                        process.environment = env

                        process.standardInput = FileHandle.nullDevice
                        process.standardOutput = outPipe
                        process.standardError = errPipe

                        process.terminationHandler = { _ in
                            state.markTerminated()
                            termSema.signal()
                            waitSema.signal()
                        }

                        guard state.attachProcess(process) else {
                            continuation.resume(throwing: CancellationError())
                            return
                        }

                        try process.run()
                        let childPID = process.processIdentifier
                        if state.isCancelled {
                            process.terminate()
                            _ = termSema.wait(timeout: .now() + 0.5)
                            if process.isRunning && childPID > 0 {
                                _ = Darwin.kill(childPID, SIGKILL)
                            }
                            continuation.resume(throwing: CancellationError())
                            return
                        }

                        // Drain stdout and stderr concurrently to avoid deadlocking on >64 KB pipe output.
                        let outBox = DataBufferBox()
                        let errBox = DataBufferBox()
                        let pipeGroup = DispatchGroup()
                        pipeGroup.enter()
                        DispatchQueue.global(qos: .utility).async {
                            outBox.set(readPipeCapped(fileHandle: outPipe.fileHandleForReading, maxBytes: maxSubprocessOutputBytes))
                            pipeGroup.leave()
                        }
                        pipeGroup.enter()
                        DispatchQueue.global(qos: .utility).async {
                            errBox.set(readPipeCapped(fileHandle: errPipe.fileHandleForReading, maxBytes: maxSubprocessOutputBytes))
                            pipeGroup.leave()
                        }

                        let waitResult = waitSema.wait(timeout: .now() + timeoutSeconds)
                        if state.isCancelled {
                            if !state.isTerminated {
                                process.terminate()
                                _ = termSema.wait(timeout: .now() + 0.5)
                                if process.isRunning && childPID > 0 {
                                    _ = Darwin.kill(childPID, SIGKILL)
                                }
                            }
                            _ = pipeGroup.wait(timeout: .now() + 0.5)
                            continuation.resume(throwing: CancellationError())
                            return
                        }

                        if waitResult == .timedOut && !state.isTerminated {
                            process.terminate()
                            _ = termSema.wait(timeout: .now() + 1.0)
                            if process.isRunning && childPID > 0 {
                                _ = Darwin.kill(childPID, SIGKILL)
                            }
                            _ = pipeGroup.wait(timeout: .now() + 0.5)
                            continuation.resume(throwing: HeadlessCLIAgentError.timedOut(timeoutSeconds))
                            return
                        }

                        _ = pipeGroup.wait(timeout: .now() + 2.0)
                        let outText = String(data: outBox.get(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        let errText = String(data: errBox.get(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

                        guard process.terminationStatus == 0 else {
                            continuation.resume(throwing: HeadlessCLIAgentError.nonZeroExit(process.terminationStatus, errText.isEmpty ? outText : errText))
                            return
                        }
                        continuation.resume(returning: outText.isEmpty ? L("命令行 Agent 已执行完成。", "Headless CLI agent completed.") : outText)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            let (proc, alreadyTerminated) = state.requestCancel()
            if !alreadyTerminated, let proc, proc.isRunning {
                proc.terminate()
            }
            waitSema.signal()
        }
    }
}

// MARK: - Modular CLI Adapters

private struct ClaudeCodeLaunchAdapter: AgentCLILaunchAdapter {
    let agentID = "claude-code-cli"

    func buildLaunchSpec(
        executableURL: URL,
        mcpBinaryURL: URL,
        socketPath: String,
        ephemeralToken: String,
        prompt: String,
        workingDirectory: URL
    ) throws -> AgentCLILaunchSpec {
        let configObj: [String: Any] = [
            "mcpServers": [
                "pasteplus": [
                    "command": mcpBinaryURL.path,
                    "args": ["mcp"],
                    "env": [
                        AgentWireConstants.tokenEnv: ephemeralToken,
                        AgentWireConstants.socketPathEnv: socketPath
                    ]
                ]
            ]
        ]
        let configURL = workingDirectory.appendingPathComponent("claude-mcp.json")
        let data = try JSONSerialization.data(withJSONObject: configObj, options: [.prettyPrinted])
        try data.write(to: configURL, options: [.atomic])

        return AgentCLILaunchSpec(
            executableURL: executableURL,
            arguments: ["-p", prompt, "--mcp-config", configURL.path, "--strict-mcp-config"],
            environment: [
                AgentWireConstants.tokenEnv: ephemeralToken,
                AgentWireConstants.socketPathEnv: socketPath
            ]
        )
    }
}

private struct CodexCLILaunchAdapter: AgentCLILaunchAdapter {
    let agentID = "codex-cli"

    private static func tomlBasicString(_ value: String) -> String {
        var escaped = "\""
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 0x22: escaped += "\\\""
            case 0x5C: escaped += "\\\\"
            case 0x08: escaped += "\\b"
            case 0x09: escaped += "\\t"
            case 0x0A: escaped += "\\n"
            case 0x0C: escaped += "\\f"
            case 0x0D: escaped += "\\r"
            case 0x00..<0x20, 0x7F:
                escaped += String(format: "\\u%04X", scalar.value)
            default:
                escaped.unicodeScalars.append(scalar)
            }
        }
        escaped += "\""
        return escaped
    }

    func buildLaunchSpec(
        executableURL: URL,
        mcpBinaryURL: URL,
        socketPath: String,
        ephemeralToken: String,
        prompt: String,
        workingDirectory: URL
    ) throws -> AgentCLILaunchSpec {
        let escapedCmd = Self.tomlBasicString(mcpBinaryURL.path)
        let escapedToken = Self.tomlBasicString(ephemeralToken)
        let escapedSocket = Self.tomlBasicString(socketPath)
        return AgentCLILaunchSpec(
            executableURL: executableURL,
            arguments: [
                "exec",
                "-c", "mcp_servers.pasteplus.command=\(escapedCmd)",
                "-c", "mcp_servers.pasteplus.args=[\"mcp\"]",
                "-c", "mcp_servers.pasteplus.env={\(AgentWireConstants.tokenEnv)=\(escapedToken),\(AgentWireConstants.socketPathEnv)=\(escapedSocket)}",
                prompt
            ],
            environment: [
                AgentWireConstants.tokenEnv: ephemeralToken,
                AgentWireConstants.socketPathEnv: socketPath
            ]
        )
    }
}

private struct AntigravityCLILaunchAdapter: AgentCLILaunchAdapter {
    let agentID = "antigravity-cli"

    func buildLaunchSpec(
        executableURL: URL,
        mcpBinaryURL: URL,
        socketPath: String,
        ephemeralToken: String,
        prompt: String,
        workingDirectory: URL
    ) throws -> AgentCLILaunchSpec {
        let envPrompt = """
        MCP Server command: "\(mcpBinaryURL.path)" mcp (token/socket are set in environment).
        \(prompt)
        """
        return AgentCLILaunchSpec(
            executableURL: executableURL,
            arguments: [envPrompt],
            environment: [
                AgentWireConstants.tokenEnv: ephemeralToken,
                AgentWireConstants.socketPathEnv: socketPath
            ]
        )
    }
}

private struct GeminiCLILaunchAdapter: AgentCLILaunchAdapter {
    let agentID = "gemini-cli"

    func buildLaunchSpec(
        executableURL: URL,
        mcpBinaryURL: URL,
        socketPath: String,
        ephemeralToken: String,
        prompt: String,
        workingDirectory: URL
    ) throws -> AgentCLILaunchSpec {
        let geminiDir = workingDirectory.appendingPathComponent(".gemini", isDirectory: true)
        try FileManager.default.createDirectory(at: geminiDir, withIntermediateDirectories: true)
        let settingsObj: [String: Any] = [
            "mcpServers": [
                "pasteplus": [
                    "command": mcpBinaryURL.path,
                    "args": ["mcp"],
                    "env": [
                        AgentWireConstants.tokenEnv: ephemeralToken,
                        AgentWireConstants.socketPathEnv: socketPath
                    ]
                ]
            ]
        ]
        let settingsData = try JSONSerialization.data(withJSONObject: settingsObj, options: [.prettyPrinted])
        try settingsData.write(to: geminiDir.appendingPathComponent("settings.json"), options: [.atomic])

        return AgentCLILaunchSpec(
            executableURL: executableURL,
            arguments: ["-p", prompt],
            environment: [
                AgentWireConstants.tokenEnv: ephemeralToken,
                AgentWireConstants.socketPathEnv: socketPath
            ]
        )
    }
}

private struct OpenCodeLaunchAdapter: AgentCLILaunchAdapter {
    let agentID = "opencode-cli"

    func buildLaunchSpec(
        executableURL: URL,
        mcpBinaryURL: URL,
        socketPath: String,
        ephemeralToken: String,
        prompt: String,
        workingDirectory: URL
    ) throws -> AgentCLILaunchSpec {
        let configObj: [String: Any] = [
            "mcp": [
                "pasteplus": [
                    "type": "local",
                    "command": [mcpBinaryURL.path, "mcp"],
                    "enabled": true,
                    "environment": [
                        AgentWireConstants.tokenEnv: ephemeralToken,
                        AgentWireConstants.socketPathEnv: socketPath
                    ]
                ]
            ]
        ]
        let configData = try JSONSerialization.data(withJSONObject: configObj, options: [.prettyPrinted])
        try configData.write(to: workingDirectory.appendingPathComponent("opencode.json"), options: [.atomic])

        return AgentCLILaunchSpec(
            executableURL: executableURL,
            arguments: ["run", prompt],
            environment: [
                AgentWireConstants.tokenEnv: ephemeralToken,
                AgentWireConstants.socketPathEnv: socketPath
            ]
        )
    }
}
