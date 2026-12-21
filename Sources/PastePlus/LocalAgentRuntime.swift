import Darwin
import Foundation
import PastePlusCore

// MARK: - Login Shell Environment Loader

/// 解决 macOS GUI App 默认仅获得极简 `PATH`（`/usr/bin:/bin:/usr/sbin:/sbin`），
/// 导致 `claude` / `codex` / `agy`（尤其是 `#!/usr/bin/env node` 脚本）无法启动的问题。
/// 进程生命周期内仅在后台执行一次登录 Shell 环境探测并缓存。
final class LoginShellEnvironment: @unchecked Sendable {
    static let shared = LoginShellEnvironment()

    private let lock = NSLock()
    private var cachedEnvironment: [String: String]?

    private static let standardFallbackBins: [String] = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            "\(home)/.local/bin",
            "/opt/homebrew/bin",
            "/opt/homebrew/sbin",
            "/usr/local/bin",
            "\(home)/.bun/bin",
            "\(home)/.npm-global/bin",
            "\(home)/.volta/bin",
            "\(home)/.opencode/bin",
            "\(home)/.cargo/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ]
    }()

    private static let environmentMarker = "__PASTEPLUS_LOGIN_ENV__"

    /// 启动子进程前清理可能误触“嵌套会话拒绝”的环境变量。
    private static let strippedNestedSessionKeys: Set<String> = [
        "CLAUDECODE",
        "CLAUDE_CODE_ENTRYPOINT",
        "CLAUDE_CODE_SSE_PORT"
    ]

    /// 获取合并后的环境变量：
    /// - 已缓存或后台线程调用时直接返回完整 Login Shell 环境；
    /// - 主线程且尚未缓存时立即触发后台预热并返回标准路径兜底环境，避免阻塞 UI。
    func environment() -> [String: String] {
        if let existing = lock.withLock({ cachedEnvironment }) {
            return existing
        }
        if Thread.isMainThread {
            warmUpInBackground()
            return mergeEnvironment(base: ProcessInfo.processInfo.environment, probed: nil)
        }
        return loadAndCache()
    }

    /// 异步确保已加载完整的用户 Login Shell 环境（供子进程启动前调用）。
    func loadEnvironmentAsync() async -> [String: String] {
        if let existing = lock.withLock({ cachedEnvironment }) {
            return existing
        }
        return await Task.detached(priority: .userInitiated) {
            self.loadAndCache()
        }.value
    }

    /// 预热登录 Shell 环境，建议在设置页打开或后台初始化时调用，不阻塞主线程。
    func warmUpInBackground() {
        if lock.withLock({ cachedEnvironment != nil }) { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            _ = self?.loadAndCache()
        }
    }

    private func loadAndCache() -> [String: String] {
        if let existing = lock.withLock({ cachedEnvironment }) {
            return existing
        }
        let loaded = loadFromLoginShell()
        lock.withLock {
            if cachedEnvironment == nil {
                cachedEnvironment = loaded
            }
        }
        return lock.withLock { cachedEnvironment ?? loaded }
    }

    /// 获取去重后的完整 PATH 目录列表（优先用户登录 Shell PATH，附带常见工具目录兜底）。
    var pathDirectories: [String] {
        let env = environment()
        var dirs: [String] = []
        if let path = env["PATH"] {
            dirs.append(contentsOf: path.split(separator: ":").map(String.init))
        }
        dirs.append(contentsOf: Self.standardFallbackBins)
        var seen = Set<String>()
        return dirs.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private func loadFromLoginShell() -> [String: String] {
        let probed = probeLoginShellEnv(timeoutSeconds: 2.5)
        return mergeEnvironment(base: ProcessInfo.processInfo.environment, probed: probed)
    }

    private func mergeEnvironment(base: [String: String], probed: [String: String]?) -> [String: String] {
        var merged = base
        if let probed {
            for (key, value) in probed {
                merged[key] = value
            }
        }
        for key in Self.strippedNestedSessionKeys {
            merged.removeValue(forKey: key)
        }

        // 确保常见工具目录始终存在于 PATH 中。
        var pathParts: [String] = []
        if let current = merged["PATH"] {
            pathParts.append(contentsOf: current.split(separator: ":").map(String.init))
        }
        pathParts.append(contentsOf: Self.standardFallbackBins)
        var seen = Set<String>()
        let uniquePath = pathParts.filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: ":")
        merged["PATH"] = uniquePath
        if merged["HOME"]?.isEmpty != false {
            merged["HOME"] = FileManager.default.homeDirectoryForCurrentUser.path
        }
        return merged
    }

    private func probeLoginShellEnv(timeoutSeconds: TimeInterval) -> [String: String]? {
        let fm = FileManager.default
        let userShell = ProcessInfo.processInfo.environment["SHELL"]
            .flatMap { fm.isExecutableFile(atPath: $0) ? $0 : nil }
            ?? (fm.isExecutableFile(atPath: "/bin/zsh") ? "/bin/zsh" : "/bin/bash")
        guard fm.isExecutableFile(atPath: userShell) else { return nil }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: userShell)
        // 交互式登录 Shell（-il）才会加载 ~/.zshrc 中由 fnm / nvm / opencode 等写入的 PATH；
        // 用分隔标记跳过 rc 文件可能打印的欢迎语等噪声。
        process.arguments = ["-ilc", "printf '%s\\0' \(Self.environmentMarker); env -0"]
        process.standardInput = FileHandle.nullDevice
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let doneSema = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            doneSema.signal()
        }

        do {
            try process.run()
        } catch {
            return nil
        }

        let collectedBox = LocalAgentSubprocess.DataBox()
        let readGroup = DispatchGroup()
        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            collectedBox.set(
                LocalAgentSubprocess.readPipeCapped(
                    fileHandle: outPipe.fileHandleForReading,
                    maxBytes: 512 * 1024,
                    onLine: nil
                )
            )
            readGroup.leave()
        }
        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            _ = LocalAgentSubprocess.readPipeCapped(
                fileHandle: errPipe.fileHandleForReading,
                maxBytes: 64 * 1024,
                onLine: nil
            )
            readGroup.leave()
        }

        let waitResult = doneSema.wait(timeout: .now() + timeoutSeconds)
        if waitResult == .timedOut && process.isRunning {
            process.terminate()
            _ = doneSema.wait(timeout: .now() + 0.3)
            if process.isRunning {
                _ = Darwin.kill(process.processIdentifier, SIGKILL)
            }
            try? outPipe.fileHandleForReading.close()
            try? errPipe.fileHandleForReading.close()
            return nil
        }

        _ = readGroup.wait(timeout: .now() + 0.5)
        try? outPipe.fileHandleForReading.close()
        try? errPipe.fileHandleForReading.close()
        let collected = collectedBox.get()
        guard process.terminationStatus == 0, !collected.isEmpty else { return nil }

        var entries = collected.split(separator: 0, omittingEmptySubsequences: false)
        guard let markerIndex = entries.firstIndex(where: {
            String(decoding: $0, as: UTF8.self).hasSuffix(Self.environmentMarker)
        }) else {
            return nil
        }
        entries.removeSubrange(...markerIndex)
        var result: [String: String] = [:]
        for entry in entries where !entry.isEmpty {
            guard let line = String(data: Data(entry), encoding: .utf8),
                  let eq = line.firstIndex(of: "=") else {
                continue
            }
            let key = String(line[..<eq])
            let value = String(line[line.index(after: eq)...])
            if !key.isEmpty {
                result[key] = value
            }
        }
        return result.isEmpty ? nil : result
    }
}

// MARK: - Unified Local Agent Target & Request

enum LocalAgentTarget: Identifiable, Equatable, Sendable {
    case cli(AgentDescriptor)
    case endpoint(ModelEndpointConfiguration)

    var id: String {
        switch self {
        case let .cli(descriptor):
            return LocalAgentProviderID.cliID(for: descriptor.id)
        case let .endpoint(endpoint):
            return endpoint.id
        }
    }

    var displayName: String {
        switch self {
        case let .cli(descriptor):
            return descriptor.displayName
        case let .endpoint(endpoint):
            return endpoint.name
        }
    }

    var subtitle: String {
        switch self {
        case let .cli(descriptor):
            let cmd = descriptor.cliCommandNames.first ?? descriptor.id
            return L("本机 CLI · \(cmd)", "Local CLI · \(cmd)")
        case let .endpoint(endpoint):
            let model = endpoint.modelIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            if !model.isEmpty { return model }
            return endpoint.protocolKind == .anthropicMessages ? "Anthropic" : "OpenAI"
        }
    }

    var isCLI: Bool {
        if case .cli = self { return true }
        return false
    }

    var cliAgentID: String? {
        if case let .cli(descriptor) = self { return descriptor.id }
        return nil
    }

    /// 读取设置中该引擎的默认模型/思考强度；直连端点返回 nil（模型由端点配置决定）。
    func defaultPreference(in settings: AppSettings) -> LocalAgentCLIPreference? {
        guard let agentID = cliAgentID else { return nil }
        var preference = LocalAgentCLIPreference.preference(for: agentID, in: settings.localAgentCLIPreferences)
        if !supportsEffort {
            preference.effort = ""
        }
        return preference
    }

    var supportsEffort: Bool {
        guard let agentID = cliAgentID else { return false }
        return LocalAgentRuntime.shared.cliSupportsEffort(agentID: agentID)
    }

    var supportsVision: Bool {
        switch self {
        case let .cli(descriptor):
            return LocalAgentRuntime.shared.cliSupportsVision(agentID: descriptor.id)
        case let .endpoint(endpoint):
            return endpoint.supportsVision != false
        }
    }
}

struct LocalAgentTurnRequest: Sendable {
    var systemPrompt: String
    var userPrompt: String
    var imagePNGData: Data?
    var timeoutSeconds: TimeInterval
    /// 本机 CLI 使用的模型（空字符串表示跟随 CLI 默认）；直连端点使用端点自身配置的模型。
    var model: String
    /// 本机 CLI 思考强度（空字符串表示跟随 CLI 默认）。
    var effort: String

    init(
        systemPrompt: String,
        userPrompt: String,
        imagePNGData: Data? = nil,
        timeoutSeconds: TimeInterval = 75,
        model: String = "",
        effort: String = ""
    ) {
        self.systemPrompt = systemPrompt
        self.userPrompt = userPrompt
        self.imagePNGData = imagePNGData
        self.timeoutSeconds = timeoutSeconds
        self.model = LocalAgentCLIPreference.sanitizedModel(model)
        self.effort = LocalAgentCLIPreference.normalizedEffort(effort)
    }

    /// 按设置中该 CLI 的默认模型与思考强度填充请求。
    func applying(_ preference: LocalAgentCLIPreference?) -> LocalAgentTurnRequest {
        guard let preference else { return self }
        var copy = self
        copy.model = LocalAgentCLIPreference.sanitizedModel(preference.model)
        copy.effort = LocalAgentCLIPreference.normalizedEffort(preference.effort)
        return copy
    }
}

struct LocalAgentTurnResult: Equatable, Sendable {
    let text: String
    let targetID: String
    let targetDisplayName: String
    let timing: LocalAgentTiming
}

enum LocalAgentRuntimeError: LocalizedError {
    case noAvailableTarget
    case cliNotInstalled(String)
    case unsupportedCLI(String)
    case timedOut(TimeInterval, String)
    case nonZeroExit(Int32, String)
    case agentReportedError(String)
    case emptyResponse

    var errorDescription: String? {
        switch self {
        case .noAvailableTarget:
            return L(
                "未检测到可用的本机 CLI（Claude / Codex / Antigravity）或已配置模型服务。请在「设置 → AI 与 Agent」查看。",
                "No local CLI (Claude / Codex / Antigravity) or model endpoint is configured. Check Settings → AI & Agents."
            )
        case let .cliNotInstalled(name):
            return L("未在本机 PATH 中找到命令行 Agent「\(name)」。", "CLI agent \"\(name)\" was not found on PATH.")
        case let .unsupportedCLI(id):
            return L("暂不支持直接调用此命令行 Agent：\(id)", "Direct invocation is not yet supported for CLI agent: \(id)")
        case let .timedOut(seconds, detail):
            let base = L("本机 Agent 在 \(Int(seconds)) 秒内没有返回结果，已终止。", "Local agent returned nothing within \(Int(seconds))s and was stopped.")
            return detail.isEmpty ? base : base + L("最后输出：", " Last output: ") + detail
        case let .agentReportedError(detail):
            return L("本机 Agent 返回错误：\(detail)", "Local agent reported an error: \(detail)")
        case let .nonZeroExit(code, detail):
            let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty
                ? L("本机 Agent 执行失败（退出码 \(code)）。", "Local agent failed (exit \(code)).")
                : L("本机 Agent 执行失败（退出码 \(code)）：\(trimmed)", "Local agent failed (exit \(code)): \(trimmed)")
        case .emptyResponse:
            return L("本机 Agent 未返回有效内容。", "Local agent returned an empty response.")
        }
    }
}

// MARK: - CLI Adapter Protocol

struct LocalAgentCLILaunchPlan: Sendable {
    let executableURL: URL
    let arguments: [String]
    let stdinData: Data?
    let streamFormat: LocalAgentStreamFormat
    /// 部分 CLI（例如 Codex `-o`）会把最终干净回复直接写入该文件，优先读取以避免日志干扰。
    let lastMessageFileURL: URL?
}

protocol LocalAgentCLIAdapter: Sendable {
    var agentID: String { get }
    var supportsVision: Bool { get }
    /// 是否支持独立的思考强度参数（Antigravity 把强度编码在模型名里，不支持单独传入）。
    var supportsEffort: Bool { get }

    func buildLaunchPlan(
        executableURL: URL,
        request: LocalAgentTurnRequest,
        workingDirectory: URL,
        imageFileURL: URL?
    ) throws -> LocalAgentCLILaunchPlan
}

// MARK: - Unified Local Agent Runtime

final class LocalAgentRuntime: Sendable {
    static let shared = LocalAgentRuntime()

    private let adapters: [any LocalAgentCLIAdapter] = [
        ClaudeCodeDirectAdapter(),
        CodexDirectAdapter(),
        AntigravityDirectAdapter(),
        GeminiDirectAdapter(),
        OpenCodeDirectAdapter()
    ]

    var supportedCLIIDs: Set<String> {
        Set(adapters.map(\.agentID))
    }

    func cliSupportsVision(agentID: String) -> Bool {
        adapters.first(where: { $0.agentID == agentID })?.supportsVision ?? false
    }

    func cliSupportsEffort(agentID: String) -> Bool {
        adapters.first(where: { $0.agentID == agentID })?.supportsEffort ?? false
    }

    /// Claude Code 模型别名始终指向各档最新模型，无需调用命令查询。
    private static let claudeModelAliases: [LocalAgentModelOption] = [
        LocalAgentModelOption(id: "haiku", displayName: "Haiku"),
        LocalAgentModelOption(id: "sonnet", displayName: "Sonnet"),
        LocalAgentModelOption(id: "opus", displayName: "Opus"),
        LocalAgentModelOption(id: "fable", displayName: "Fable")
    ]

    private let modelCatalogCache = LocalAgentModelCatalogCache()

    /// 列出某个 CLI 可选的模型（Codex / Antigravity 通过各自命令查询，结果在进程内缓存）。
    func modelOptions(for descriptor: AgentDescriptor) async -> [LocalAgentModelOption] {
        switch descriptor.id {
        case "claude-code-cli":
            return Self.claudeModelAliases
        case "codex-cli", "antigravity-cli":
            break
        default:
            return []
        }
        if let cached = modelCatalogCache.get(descriptor.id) {
            return cached
        }
        guard let executableURL = AgentOutboundService.executableURL(for: descriptor) else { return [] }
        let isCodex = descriptor.id == "codex-cli"
        let plan = LocalAgentCLILaunchPlan(
            executableURL: executableURL,
            arguments: isCodex ? ["debug", "models"] : ["models"],
            stdinData: nil,
            streamFormat: .plainText,
            lastMessageFileURL: nil
        )
        let environment = await LoginShellEnvironment.shared.loadEnvironmentAsync()
        let output = (try? await LocalAgentSubprocess.execute(
            plan: plan,
            workingDirectory: FileManager.default.temporaryDirectory,
            environment: environment,
            timeoutSeconds: 15,
            runStartedAt: CFAbsoluteTimeGetCurrent(),
            onEvent: nil
        ).text) ?? ""
        let options = isCodex
            ? LocalAgentModelCatalogParser.parseCodexModels(output)
            : LocalAgentModelCatalogParser.parseAgyModels(output)
        if !options.isEmpty {
            modelCatalogCache.set(descriptor.id, options)
        }
        return options
    }

    /// 扫描当前本机已安装且受统一运行时支持的 CLI Agent（优先按 Claude / Codex / Antigravity 顺序排列）。
    func installedSupportedCLIs(custom: [AgentDescriptor]) -> [AgentDescriptor] {
        let supported = supportedCLIIDs
        return AgentOutboundService.installedCLIAgents(custom: custom)
            .map(\.descriptor)
            .filter { supported.contains($0.id) }
    }

    /// 返回用户可选择的全部统一引擎列表（先本机 CLI，后已配置的直连模型端点）。
    func availableTargets(
        settings: AppSettings,
        installedCLIs: [AgentDescriptor]
    ) -> [LocalAgentTarget] {
        let cliTargets = installedCLIs.map { LocalAgentTarget.cli($0) }
        let endpointTargets = settings.agentEndpoints.map { LocalAgentTarget.endpoint($0) }
        return cliTargets + endpointTargets
    }

    /// 根据用户偏好解析当前默认引擎（优先匹配 `activeAgentProviderID`，否则回退到第一个可用 CLI 或模型端点）。
    func resolveDefaultTarget(
        settings: AppSettings,
        installedCLIs: [AgentDescriptor]
    ) -> LocalAgentTarget? {
        let targets = availableTargets(settings: settings, installedCLIs: installedCLIs)
        let preferred = settings.activeAgentProviderID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !preferred.isEmpty, let exact = targets.first(where: { $0.id == preferred }) {
            return exact
        }
        return targets.first
    }

    /// 统一执行一次对话/视觉/翻译/标注规划请求，屏蔽底层 CLI 差异与 HTTP 协议差异。
    func run(
        target: LocalAgentTarget,
        request: LocalAgentTurnRequest,
        onEvent: (@Sendable (LocalAgentStreamEvent) -> Void)? = nil
    ) async throws -> LocalAgentTurnResult {
        switch target {
        case let .cli(descriptor):
            return try await runCLI(descriptor: descriptor, request: request, onEvent: onEvent)
        case let .endpoint(endpoint):
            let runStartedAt = CFAbsoluteTimeGetCurrent()
            onEvent?(.status("thinking"))
            let text = try await ModelChatClient.shared.completeText(
                systemPrompt: request.systemPrompt,
                userPrompt: request.userPrompt,
                endpoint: endpoint,
                imageData: (endpoint.supportsVision != false) ? request.imagePNGData : nil
            )
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw LocalAgentRuntimeError.emptyResponse
            }
            onEvent?(.finalText(trimmed))
            let timing = LocalAgentTiming(totalSeconds: max(0, CFAbsoluteTimeGetCurrent() - runStartedAt))
            return LocalAgentTurnResult(
                text: trimmed,
                targetID: target.id,
                targetDisplayName: target.displayName,
                timing: timing
            )
        }
    }

    private func runCLI(
        descriptor: AgentDescriptor,
        request: LocalAgentTurnRequest,
        onEvent: (@Sendable (LocalAgentStreamEvent) -> Void)?
    ) async throws -> LocalAgentTurnResult {
        guard let adapter = adapters.first(where: { $0.agentID == descriptor.id }) else {
            throw LocalAgentRuntimeError.unsupportedCLI(descriptor.id)
        }
        guard let executableURL = AgentOutboundService.executableURL(for: descriptor) else {
            throw LocalAgentRuntimeError.cliNotInstalled(descriptor.displayName)
        }

        let runStartedAt = CFAbsoluteTimeGetCurrent()

        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pasteplus-agent-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: workDir)
        }

        var imageFileURL: URL?
        if adapter.supportsVision, let imageData = request.imagePNGData, !imageData.isEmpty {
            let fileURL = workDir.appendingPathComponent("capture.png")
            try imageData.write(to: fileURL, options: [.atomic])
            imageFileURL = fileURL
        }

        let plan = try adapter.buildLaunchPlan(
            executableURL: executableURL,
            request: request,
            workingDirectory: workDir,
            imageFileURL: imageFileURL
        )
        let environment = await LoginShellEnvironment.shared.loadEnvironmentAsync()

        let output = try await LocalAgentSubprocess.execute(
            plan: plan,
            workingDirectory: workDir,
            environment: environment,
            timeoutSeconds: request.timeoutSeconds,
            runStartedAt: runStartedAt,
            onEvent: onEvent
        )

        let endedAt = CFAbsoluteTimeGetCurrent()
        let totalSeconds = max(0, endedAt - runStartedAt)
        let timing: LocalAgentTiming
        if let firstModelPhaseAt = output.firstModelPhaseAt {
            timing = LocalAgentTiming(
                totalSeconds: totalSeconds,
                invocationSeconds: max(0, firstModelPhaseAt - runStartedAt),
                thinkingSeconds: max(0, endedAt - firstModelPhaseAt)
            )
        } else {
            timing = LocalAgentTiming(totalSeconds: totalSeconds)
        }

        let trimmed = output.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw LocalAgentRuntimeError.emptyResponse
        }
        return LocalAgentTurnResult(
            text: trimmed,
            targetID: LocalAgentProviderID.cliID(for: descriptor.id),
            targetDisplayName: descriptor.displayName,
            timing: timing
        )
    }
}

private final class LocalAgentModelCatalogCache: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: [LocalAgentModelOption]] = [:]

    func get(_ key: String) -> [LocalAgentModelOption]? { lock.withLock { storage[key] } }
    func set(_ key: String, _ value: [LocalAgentModelOption]) { lock.withLock { storage[key] = value } }
}

/// 本机 Agent 调用的精简诊断日志（~/Library/Logs/PastePlus/local-agent.log）：
/// 只记录命令名、非提示词参数、耗时、结果与错误输出末尾，不记录提示词与截图内容。
enum LocalAgentRunLog {
    private static let queue = DispatchQueue(label: "pasteplus.local-agent-log")
    private static let maxBytes = 512 * 1024

    static func record(
        plan: LocalAgentCLILaunchPlan,
        duration: TimeInterval,
        invocationDuration: TimeInterval?,
        outcome: Result<String, Error>,
        stderrTail: String
    ) {
        let args = plan.arguments.map { arg -> String in
            if arg.count > 120 || arg.contains("\n") { return "<prompt>" }
            if arg.hasPrefix("--print=") { return "--print=<prompt>" }
            return arg
        }
        let result: String
        switch outcome {
        case let .success(text): result = "ok chars=\(text.count)"
        case let .failure(error): result = "error \(error.localizedDescription)"
        }
        let timingText: String
        if let inv = invocationDuration, inv >= 0, duration - inv >= 0.05 {
            timingText = String(format: "%.1fs (cli %.1fs / model %.1fs)", duration, inv, max(0, duration - inv))
        } else {
            timingText = String(format: "%.1fs", duration)
        }
        let stamp = ISO8601DateFormatter().string(from: Date())
        let line = "\(stamp) \(plan.executableURL.lastPathComponent) \(args.joined(separator: " ")) | \(timingText) | \(result)"
            + (stderrTail.isEmpty ? "" : " | stderr: \(stderrTail)") + "\n"
        queue.async {
            let fm = FileManager.default
            guard let logsDir = fm.urls(for: .libraryDirectory, in: .userDomainMask).first?
                .appendingPathComponent("Logs/PastePlus", isDirectory: true) else { return }
            try? fm.createDirectory(at: logsDir, withIntermediateDirectories: true)
            let url = logsDir.appendingPathComponent("local-agent.log")
            if let size = (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int), size > maxBytes {
                try? fm.removeItem(at: url)
            }
            if !fm.fileExists(atPath: url.path) {
                fm.createFile(atPath: url.path, contents: nil)
            }
            guard let handle = try? FileHandle(forWritingTo: url) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        }
    }
}

// MARK: - Subprocess Streaming Executor

private enum LocalAgentSubprocess {
    private static let maxOutputBytes = 8 * 1024 * 1024

    struct Output: Sendable {
        let text: String
        let firstModelPhaseAt: CFAbsoluteTime?
    }

    private final class ExecutionState: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var cancelled = false
        private var terminated = false
        private var streamedText = ""
        private var finalText: String?
        private var streamError: String?
        private var completed = false
        private var firstModelPhaseAt: CFAbsoluteTime?

        func attachProcess(_ proc: Process) -> Bool {
            lock.withLock {
                guard !cancelled else { return false }
                self.process = proc
                return true
            }
        }

        func markTerminated() {
            lock.withLock { terminated = true }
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

        func apply(event: LocalAgentStreamEvent) {
            let now = CFAbsoluteTimeGetCurrent()
            lock.withLock {
                if firstModelPhaseAt == nil, event.marksModelPhaseStart {
                    firstModelPhaseAt = now
                }
                switch event {
                case let .textDelta(delta):
                    streamedText += delta
                case let .textSnapshot(snapshot):
                    streamedText = snapshot
                case let .finalText(text):
                    finalText = text
                    streamedText = text
                case let .error(message):
                    streamError = message
                case .completed:
                    completed = true
                case .status:
                    break
                }
            }
        }

        var isCompleted: Bool {
            lock.withLock { completed }
        }

        var recordedFirstModelPhaseAt: CFAbsoluteTime? {
            lock.withLock { firstModelPhaseAt }
        }

        func summary() -> (finalText: String?, streamedText: String, streamError: String?) {
            lock.withLock { (finalText, streamedText, streamError) }
        }
    }

    final class DataBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value = Data()

        func set(_ data: Data) { lock.withLock { value = data } }
        func get() -> Data { lock.withLock { value } }
    }

    nonisolated static func readPipeCapped(
        fileHandle: FileHandle,
        maxBytes: Int,
        onLine: (@Sendable (String) -> Void)?
    ) -> Data {
        let fd = fileHandle.fileDescriptor
        var collected = Data()
        var lineBuffer = Data()
        var chunk = [UInt8](repeating: 0, count: 16 * 1024)

        while true {
            let count = chunk.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.read(fd, base, raw.count)
            }
            if count > 0 {
                let slice = chunk[0..<count]
                if collected.count < maxBytes {
                    let remaining = maxBytes - collected.count
                    collected.append(contentsOf: slice.prefix(remaining))
                }
                if let onLine {
                    for byte in slice {
                        if byte == 0x0A { // '\n'
                            if let line = String(data: lineBuffer, encoding: .utf8) {
                                onLine(line)
                            }
                            lineBuffer.removeAll(keepingCapacity: true)
                        } else if lineBuffer.count < 2 * 1024 * 1024 {
                            lineBuffer.append(byte)
                        }
                    }
                }
            } else if count == 0 {
                break
            } else if errno == EINTR {
                continue
            } else {
                break
            }
        }
        if let onLine, !lineBuffer.isEmpty, let tail = String(data: lineBuffer, encoding: .utf8) {
            onLine(tail)
        }
        return collected
    }

    nonisolated static func execute(
        plan: LocalAgentCLILaunchPlan,
        workingDirectory: URL,
        environment: [String: String],
        timeoutSeconds: TimeInterval,
        runStartedAt: CFAbsoluteTime,
        onEvent: (@Sendable (LocalAgentStreamEvent) -> Void)?
    ) async throws -> Output {
        try Task.checkCancellation()
        let state = ExecutionState()
        let waitSema = DispatchSemaphore(value: 0)
        let termSema = DispatchSemaphore(value: 0)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    var stderrTail = ""
                    let outcome: Result<String, Error> = runBlocking(
                        plan: plan,
                        workingDirectory: workingDirectory,
                        environment: environment,
                        timeoutSeconds: timeoutSeconds,
                        state: state,
                        waitSema: waitSema,
                        termSema: termSema,
                        onEvent: onEvent,
                        stderrTail: &stderrTail
                    )
                    let endedAt = CFAbsoluteTimeGetCurrent()
                    let firstModelPhaseAt = state.recordedFirstModelPhaseAt
                    LocalAgentRunLog.record(
                        plan: plan,
                        duration: max(0, endedAt - runStartedAt),
                        invocationDuration: firstModelPhaseAt.map { max(0, $0 - runStartedAt) },
                        outcome: outcome,
                        stderrTail: stderrTail
                    )
                    switch outcome {
                    case let .success(text):
                        continuation.resume(returning: Output(text: text, firstModelPhaseAt: firstModelPhaseAt))
                    case let .failure(error):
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

    private nonisolated static func runBlocking(
        plan: LocalAgentCLILaunchPlan,
        workingDirectory: URL,
        environment: [String: String],
        timeoutSeconds: TimeInterval,
        state: ExecutionState,
        waitSema: DispatchSemaphore,
        termSema: DispatchSemaphore,
        onEvent: (@Sendable (LocalAgentStreamEvent) -> Void)?,
        stderrTail: inout String
    ) -> Result<String, Error> {
        // 子进程提前退出时写 stdin 会触发 SIGPIPE，忽略它以免整个 App 被终止。
        Darwin.signal(SIGPIPE, SIG_IGN)
        let outPipe = Pipe()
        let errPipe = Pipe()
        let inPipe = plan.stdinData != nil ? Pipe() : nil

        defer {
            try? outPipe.fileHandleForReading.close()
            try? errPipe.fileHandleForReading.close()
            try? inPipe?.fileHandleForWriting.close()
            try? inPipe?.fileHandleForReading.close()
        }

        let process = Process()
        process.executableURL = plan.executableURL
        process.arguments = plan.arguments
        process.currentDirectoryURL = workingDirectory
        process.environment = environment
        process.standardInput = inPipe ?? FileHandle.nullDevice
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.terminationHandler = { _ in
            state.markTerminated()
            termSema.signal()
            waitSema.signal()
        }

        guard state.attachProcess(process) else {
            return .failure(CancellationError())
        }
        do {
            try process.run()
        } catch {
            return .failure(error)
        }
        // Close child-side pipe ends in parent immediately so EOF propagates cleanly.
        try? outPipe.fileHandleForWriting.close()
        try? errPipe.fileHandleForWriting.close()
        try? inPipe?.fileHandleForReading.close()

        if let stdinData = plan.stdinData, let writer = inPipe?.fileHandleForWriting {
            DispatchQueue.global(qos: .userInitiated).async {
                try? writer.write(contentsOf: stdinData)
                try? writer.close()
            }
        }

        let childPID = process.processIdentifier
        if state.isCancelled {
            terminateProcess(process, pid: childPID, termSema: termSema)
            return .failure(CancellationError())
        }

        let outBox = DataBox()
        let errBox = DataBox()
        let pipeGroup = DispatchGroup()

        pipeGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            let data = readPipeCapped(
                fileHandle: outPipe.fileHandleForReading,
                maxBytes: maxOutputBytes
            ) { line in
                let events = LocalAgentStreamParser.parseLine(line, format: plan.streamFormat)
                for event in events {
                    state.apply(event: event)
                    onEvent?(event)
                    if event == .completed {
                        // 本轮已结束：立即唤醒等待方，不再依赖进程自行退出。
                        waitSema.signal()
                    }
                }
            }
            outBox.set(data)
            pipeGroup.leave()
        }

        pipeGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            let data = readPipeCapped(
                fileHandle: errPipe.fileHandleForReading,
                maxBytes: maxOutputBytes,
                onLine: nil
            )
            errBox.set(data)
            pipeGroup.leave()
        }

        func tail(_ data: Data) -> String {
            let text = String(decoding: data.suffix(4096), as: UTF8.self)
            let lines = text.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            return String(lines.suffix(2).joined(separator: " ").suffix(240))
        }

        let waitResult = waitSema.wait(timeout: .now() + timeoutSeconds)
        if state.isCancelled {
            if !state.isTerminated {
                terminateProcess(process, pid: childPID, termSema: termSema)
            }
            _ = pipeGroup.wait(timeout: .now() + 0.5)
            return .failure(CancellationError())
        }

        let completed = state.isCompleted
        if completed && !state.isTerminated {
            // 给 CLI 一点时间自行退出（写出 `-o` 文件等），之后强制结束滞留进程。
            if termSema.wait(timeout: .now() + 1.5) == .timedOut, process.isRunning {
                terminateProcess(process, pid: childPID, termSema: termSema)
            }
        } else if waitResult == .timedOut && !state.isTerminated {
            terminateProcess(process, pid: childPID, termSema: termSema)
            _ = pipeGroup.wait(timeout: .now() + 0.5)
            stderrTail = tail(errBox.get())
            if let final = state.summary().finalText, !final.isEmpty {
                return .success(final)
            }
            let detail = stderrTail.isEmpty ? tail(outBox.get()) : stderrTail
            return .failure(LocalAgentRuntimeError.timedOut(timeoutSeconds, detail))
        }

        _ = pipeGroup.wait(timeout: .now() + 2.0)

        let summary = state.summary()
        let rawStdout = String(data: outBox.get(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawStderr = String(data: errBox.get(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        stderrTail = tail(errBox.get())
        let exitStatus: Int32 = process.isRunning ? -1 : process.terminationStatus

        if !completed && exitStatus != 0 {
            let detail = summary.streamError ?? (rawStderr.isEmpty ? rawStdout : rawStderr)
            return .failure(LocalAgentRuntimeError.nonZeroExit(exitStatus, String(detail.suffix(600))))
        }

        if let fileURL = plan.lastMessageFileURL,
           let fileText = try? String(contentsOf: fileURL, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !fileText.isEmpty {
            return .success(fileText)
        }
        if plan.streamFormat == .plainText, !rawStdout.isEmpty {
            return .success(rawStdout)
        }
        if let final = summary.finalText, !final.isEmpty {
            return .success(final)
        }
        if let streamErr = summary.streamError, !streamErr.isEmpty {
            return .failure(LocalAgentRuntimeError.agentReportedError(streamErr))
        }
        if !summary.streamedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .success(summary.streamedText)
        }
        return .failure(LocalAgentRuntimeError.emptyResponse)
    }

    private nonisolated static func terminateProcess(
        _ process: Process,
        pid: pid_t,
        termSema: DispatchSemaphore
    ) {
        process.terminate()
        _ = termSema.wait(timeout: .now() + 0.8)
        if process.isRunning && pid > 0 {
            _ = Darwin.kill(pid, SIGKILL)
        }
    }
}

// MARK: - Modular Direct CLI Adapters

private func composeDirectPrompt(
    systemPrompt: String,
    userPrompt: String,
    imageFileURL: URL?,
    requireReadInstruction: Bool
) -> String {
    var parts: [String] = []
    let trimmedSystem = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmedSystem.isEmpty {
        parts.append(trimmedSystem)
    }
    if let imageFileURL, requireReadInstruction {
        parts.append("""
        [Attached Screenshot Image]
        Path: \(imageFileURL.path)
        Please look at this image file first (using your Read or view_file tool) before answering or generating annotations. Only read it; never modify it.
        """)
    }
    parts.append(userPrompt)
    return parts.joined(separator: "\n\n")
}

/// Claude Code (`claude -p --output-format stream-json --verbose`)
private struct ClaudeCodeDirectAdapter: LocalAgentCLIAdapter {
    let agentID = "claude-code-cli"
    let supportsVision = true
    let supportsEffort = true

    func buildLaunchPlan(
        executableURL: URL,
        request: LocalAgentTurnRequest,
        workingDirectory: URL,
        imageFileURL: URL?
    ) throws -> LocalAgentCLILaunchPlan {
        let prompt = composeDirectPrompt(
            systemPrompt: request.systemPrompt,
            userPrompt: request.userPrompt,
            imageFileURL: imageFileURL,
            requireReadInstruction: true
        )
        var args: [String] = [
            "--print",
            "--output-format", "stream-json",
            "--verbose",
            "--no-session-persistence",
            "--disable-slash-commands"
        ]
        if !request.model.isEmpty {
            args.append(contentsOf: ["--model", request.model])
        }
        if !request.effort.isEmpty {
            args.append(contentsOf: ["--effort", request.effort])
        }
        if imageFileURL != nil {
            args.append(contentsOf: [
                "--add-dir", workingDirectory.path,
                "--tools", "Read",
                "--allowedTools", "Read"
            ])
        } else {
            args.append(contentsOf: ["--tools", ""])
        }
        args.append(contentsOf: ["--", prompt])
        return LocalAgentCLILaunchPlan(
            executableURL: executableURL,
            arguments: args,
            stdinData: nil,
            streamFormat: .claudeStreamJSON,
            lastMessageFileURL: nil
        )
    }
}

/// OpenAI Codex CLI (`codex exec --skip-git-repo-check --ephemeral --sandbox read-only --json -o <file> [-i <img>] -`)
private struct CodexDirectAdapter: LocalAgentCLIAdapter {
    let agentID = "codex-cli"
    let supportsVision = true
    let supportsEffort = true

    func buildLaunchPlan(
        executableURL: URL,
        request: LocalAgentTurnRequest,
        workingDirectory: URL,
        imageFileURL: URL?
    ) throws -> LocalAgentCLILaunchPlan {
        let prompt = composeDirectPrompt(
            systemPrompt: request.systemPrompt,
            userPrompt: request.userPrompt,
            imageFileURL: imageFileURL,
            requireReadInstruction: false
        )
        let lastMessageURL = workingDirectory.appendingPathComponent("codex-last-message.txt")
        var args: [String] = [
            "exec",
            "--skip-git-repo-check",
            "--ephemeral",
            "--sandbox", "read-only",
            "--json",
            "--color", "never",
            "-o", lastMessageURL.path
        ]
        if !request.model.isEmpty {
            args.append(contentsOf: ["-m", request.model])
        }
        if !request.effort.isEmpty {
            args.append(contentsOf: ["-c", "model_reasoning_effort=\"\(request.effort)\""])
        }
        if let imageFileURL {
            args.append(contentsOf: ["-i", imageFileURL.path])
        }
        args.append("-")
        return LocalAgentCLILaunchPlan(
            executableURL: executableURL,
            arguments: args,
            stdinData: Data(prompt.utf8),
            streamFormat: .codexJSONL,
            lastMessageFileURL: lastMessageURL
        )
    }
}

/// Antigravity CLI (`agy --print --output-format stream-json --disable-slash-commands`)
private struct AntigravityDirectAdapter: LocalAgentCLIAdapter {
    let agentID = "antigravity-cli"
    let supportsVision = true
    let supportsEffort = false

    func buildLaunchPlan(
        executableURL: URL,
        request: LocalAgentTurnRequest,
        workingDirectory: URL,
        imageFileURL: URL?
    ) throws -> LocalAgentCLILaunchPlan {
        let prompt = composeDirectPrompt(
            systemPrompt: request.systemPrompt,
            userPrompt: request.userPrompt,
            imageFileURL: imageFileURL,
            requireReadInstruction: true
        )
        var args: [String] = [
            "--output-format", "stream-json",
            "--disable-slash-commands"
        ]
        // 思考强度已包含在 Antigravity 模型名中（如 claude-sonnet-5-5-low），单独传 --effort 会被部分模型拒绝。
        if !request.model.isEmpty {
            args.append("--model=\(request.model)")
        }
        if imageFileURL != nil {
            args.append(contentsOf: ["--add-dir", workingDirectory.path])
        }
        args.append("--print=\(prompt)")
        return LocalAgentCLILaunchPlan(
            executableURL: executableURL,
            arguments: args,
            stdinData: nil,
            streamFormat: .agyStreamJSON,
            lastMessageFileURL: nil
        )
    }
}

/// Gemini CLI (`gemini -p <prompt>`)
private struct GeminiDirectAdapter: LocalAgentCLIAdapter {
    let agentID = "gemini-cli"
    let supportsVision = false
    let supportsEffort = false

    func buildLaunchPlan(
        executableURL: URL,
        request: LocalAgentTurnRequest,
        workingDirectory: URL,
        imageFileURL: URL?
    ) throws -> LocalAgentCLILaunchPlan {
        let prompt = composeDirectPrompt(
            systemPrompt: request.systemPrompt,
            userPrompt: request.userPrompt,
            imageFileURL: nil,
            requireReadInstruction: false
        )
        return LocalAgentCLILaunchPlan(
            executableURL: executableURL,
            arguments: (request.model.isEmpty ? [] : ["-m", request.model]) + ["-p", prompt],
            stdinData: nil,
            streamFormat: .plainText,
            lastMessageFileURL: nil
        )
    }
}

/// OpenCode CLI (`opencode run <prompt>`)
private struct OpenCodeDirectAdapter: LocalAgentCLIAdapter {
    let agentID = "opencode-cli"
    let supportsVision = false
    let supportsEffort = false

    func buildLaunchPlan(
        executableURL: URL,
        request: LocalAgentTurnRequest,
        workingDirectory: URL,
        imageFileURL: URL?
    ) throws -> LocalAgentCLILaunchPlan {
        let prompt = composeDirectPrompt(
            systemPrompt: request.systemPrompt,
            userPrompt: request.userPrompt,
            imageFileURL: nil,
            requireReadInstruction: false
        )
        return LocalAgentCLILaunchPlan(
            executableURL: executableURL,
            arguments: ["run", "--format", "json"]
                + (request.model.isEmpty ? [] : ["-m", request.model])
                + [prompt],
            stdinData: nil,
            streamFormat: .opencodeJSON,
            lastMessageFileURL: nil
        )
    }
}
