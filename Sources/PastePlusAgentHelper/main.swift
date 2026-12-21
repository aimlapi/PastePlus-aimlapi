import AppKit
import Darwin
import Foundation
import PastePlusAgentWire

// MARK: - CLI Errors & Output

enum CLIError: Error, LocalizedError {
    case usage(String)
    case runtime(String)
    case remote(AgentWireError)

    var exitCode: Int32 {
        switch self {
        case .usage: return 2
        case .runtime, .remote: return 1
        }
    }

    var errorDescription: String? {
        switch self {
        case .usage(let message): return message
        case .runtime(let message): return message
        case .remote(let error): return error.message
        }
    }
}

struct GlobalOptions: Sendable {
    var jsonOutput = false
    var noLaunch = false
    var token: String?
    var socketPath: String?
    var launchTimeout: TimeInterval = AgentWireConstants.defaultLaunchTimeout
    var requestTimeout: TimeInterval = AgentWireConstants.defaultRequestTimeout
    var showHelp = false
    var showVersion = false
}

// MARK: - Path & App Bundle Resolution

enum AppLauncher {
    static func resolvedExecutablePath() -> String {
        if let arg0 = CommandLine.arguments.first, arg0.contains("/") {
            let expanded = (arg0 as NSString).expandingTildeInPath
            return URL(fileURLWithPath: expanded).resolvingSymlinksInPath().path
        }

        if let bundleExec = Bundle.main.executableURL {
            return bundleExec.resolvingSymlinksInPath().path
        }

        if let arg0 = CommandLine.arguments.first, !arg0.isEmpty,
           let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let candidate = URL(fileURLWithPath: String(dir), isDirectory: true)
                    .appendingPathComponent(arg0)
                if FileManager.default.isExecutableFile(atPath: candidate.path) {
                    return candidate.resolvingSymlinksInPath().path
                }
            }
        }

        return CommandLine.arguments.first ?? "pasteplus"
    }

    static func resolveSiblingAppBundleURL(executablePath: String = resolvedExecutablePath()) -> URL? {
        var current = URL(fileURLWithPath: executablePath).deletingLastPathComponent()
        for _ in 0..<6 {
            if current.pathExtension == "app" {
                let plist = current.appendingPathComponent("Contents/Info.plist")
                if FileManager.default.fileExists(atPath: plist.path) {
                    return current
                }
            }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path {
                break
            }
            current = parent
        }

        let fallbackCandidates: [URL] = [
            URL(fileURLWithPath: "/Applications/PastePlus.app", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Applications/PastePlus.app", isDirectory: true)
        ]

        for candidate in fallbackCandidates {
            let plist = candidate.appendingPathComponent("Contents/Info.plist")
            if FileManager.default.fileExists(atPath: plist.path) {
                return candidate
            }
        }

        return nil
    }

    static func launchAppInBackground(appBundleURL: URL?) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")

        var args = ["-g"]
        if let appBundleURL {
            args.append(contentsOf: ["-a", appBundleURL.path])
        } else {
            args.append(contentsOf: ["-b", AgentWireConstants.appBundleIdentifier])
        }
        args.append(contentsOf: ["--args", AgentWireConstants.launchedByCLIArgument])

        process.arguments = args
        let errorPipe = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errorPipe

        try process.run()
        process.waitUntilExit()

        if process.terminationStatus != 0 {
            let errData = errorPipe.fileHandleForReading.readDataToEndOfFile()
            let errText = String(data: errData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let detail = (errText?.isEmpty == false) ? errText! : "exit code \(process.terminationStatus)"
            throw CLIError.runtime("Failed to launch PastePlus.app: \(detail)")
        }
    }

    static func appVersion(appBundleURL: URL?) -> String {
        if let appBundleURL {
            let plistURL = appBundleURL.appendingPathComponent("Contents/Info.plist")
            if let data = try? Data(contentsOf: plistURL),
               let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
               let version = dict["CFBundleShortVersionString"] as? String,
               !version.isEmpty {
                return version
            }
        }
        return "1.0.0"
    }

    static func bundleIdentifier(appBundleURL: URL?) -> String {
        if let appBundleURL {
            let plistURL = appBundleURL.appendingPathComponent("Contents/Info.plist")
            if let data = try? Data(contentsOf: plistURL),
               let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
               let identifier = dict["CFBundleIdentifier"] as? String,
               !identifier.isEmpty {
                return identifier
            }
        }
        return AgentWireConstants.appBundleIdentifier
    }

    static func isAppAlreadyRunning(appBundleURL: URL?) -> Bool {
        let primaryID = bundleIdentifier(appBundleURL: appBundleURL)
        let candidateIDs = Set([primaryID, AgentWireConstants.appBundleIdentifier])
        return candidateIDs.contains { bundleID in
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .contains { !$0.isTerminated }
        }
    }
}

// MARK: - Wire Transport & MCP Dispatcher

struct SocketMCPToolDispatcher: MCPToolDispatching {
    let client: AgentWireSocketClient
    let token: String?
    let callerExecutable: String
    let options: GlobalOptions

    func listTools() async throws -> [AgentMCPToolDescriptor] {
        let request = AgentWireRequest(
            id: .int(1),
            token: token,
            callerExecutable: callerExecutable,
            callerPID: getpid(),
            method: AgentWireMethod.agentTools,
            params: [:]
        )

        let response: AgentWireResponse
        do {
            response = try client.send(request)
        } catch AgentWireClientError.daemonUnavailable, AgentWireClientError.connectionFailed {
            return Self.fallbackGlobalTools
        }
        if let error = response.error {
            throw error
        }
        guard let result = response.result else {
            return Self.fallbackGlobalTools
        }

        let toolsJSON = result["tools"] ?? result
        let data = try toolsJSON.jsonData()
        return try JSONDecoder().decode([AgentMCPToolDescriptor].self, from: data)
    }

    private static let fallbackGlobalTools: [AgentMCPToolDescriptor] = [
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
                    "redact": .object(["type": .string("boolean")]),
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

    func callTool(name: String, arguments: [String: AgentWireJSON]) async throws -> AgentMCPToolResult {
        let request = AgentWireRequest(
            id: .int(1),
            token: token,
            callerExecutable: callerExecutable,
            callerPID: getpid(),
            method: AgentWireMethod.agentCall,
            params: [
                "name": .string(name),
                "arguments": .object(arguments)
            ]
        )

        let response = try sendWithAutoLaunch(request: request, client: client, options: options)
        if let error = response.error {
            throw error
        }
        guard let result = response.result else {
            return .text("OK")
        }

        if result["content"]?.arrayValue != nil {
            let data = try result.jsonData()
            return try JSONDecoder().decode(AgentMCPToolResult.self, from: data)
        }
        return .json(result)
    }
}

// MARK: - Argument Parsing Helpers

struct ArgStream {
    private let args: [String]
    private(set) var index: Int = 0

    init(_ args: [String]) {
        self.args = args
    }

    var isAtEnd: Bool { index >= args.count }

    mutating func next() -> String? {
        guard index < args.count else { return nil }
        defer { index += 1 }
        return args[index]
    }

    func peek() -> String? {
        guard index < args.count else { return nil }
        return args[index]
    }
}

func resolveFilePath(_ raw: String) -> String {
    let expanded = (raw as NSString).expandingTildeInPath
    if expanded.hasPrefix("/") {
        return URL(fileURLWithPath: expanded).standardizedFileURL.path
    }
    let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    return URL(fileURLWithPath: expanded, relativeTo: cwd).standardizedFileURL.path
}

func splitFlagEquals(_ arg: String) -> (flag: String, inlineValue: String?) {
    guard arg.hasPrefix("--"), let eqIdx = arg.firstIndex(of: "=") else {
        return (arg, nil)
    }
    let flag = String(arg[..<eqIdx])
    let val = String(arg[arg.index(after: eqIdx)...])
    return (flag, val)
}

func takeValue(flag: String, inlineValue: String?, stream: inout ArgStream) throws -> String {
    if let inlineValue {
        return inlineValue
    }
    guard let value = stream.next() else {
        throw CLIError.usage("Missing value for \(flag)")
    }
    return value
}

func extractGlobalOptions(from rawArgs: [String]) throws -> (GlobalOptions, [String]) {
    var options = GlobalOptions()
    options.token = ProcessInfo.processInfo.environment[AgentWireConstants.tokenEnv]
        .flatMap { $0.isEmpty ? nil : $0 }

    let subcommandValueFlags: Set<String> = [
        "--kind", "--limit", "--text", "--file", "--group",
        "--app", "--id", "--title", "-o", "--output",
        "--rect", "--step", "--box", "--redact", "--arrow"
    ]

    var remaining: [String] = []
    var stream = ArgStream(rawArgs)

    while let raw = stream.next() {
        if raw == "--" {
            remaining.append(raw)
            while let rest = stream.next() {
                remaining.append(rest)
            }
            break
        }

        let (flag, inlineValue) = splitFlagEquals(raw)
        if subcommandValueFlags.contains(flag) {
            remaining.append(raw)
            if inlineValue == nil, let value = stream.next() {
                remaining.append(value)
            }
            continue
        }

        switch flag {
        case "--json":
            options.jsonOutput = true
        case "--no-launch":
            options.noLaunch = true
        case "-h", "--help":
            options.showHelp = true
        case "--version" where remaining.isEmpty:
            options.showVersion = true
        case "--token":
            options.token = try takeValue(flag: flag, inlineValue: inlineValue, stream: &stream)
        case "--socket":
            options.socketPath = try takeValue(flag: flag, inlineValue: inlineValue, stream: &stream)
        case "--launch-timeout":
            let rawVal = try takeValue(flag: flag, inlineValue: inlineValue, stream: &stream)
            guard let seconds = Double(rawVal), seconds.isFinite, seconds >= 0 else {
                throw CLIError.usage("Invalid --launch-timeout value: \(rawVal)")
            }
            options.launchTimeout = seconds
        case "--timeout":
            let rawVal = try takeValue(flag: flag, inlineValue: inlineValue, stream: &stream)
            guard let seconds = Double(rawVal), seconds.isFinite, seconds > 0 else {
                throw CLIError.usage("Invalid --timeout value: \(rawVal)")
            }
            options.requestTimeout = seconds
        default:
            remaining.append(raw)
        }
    }

    return (options, remaining)
}

// MARK: - Subcommand Request Builders

enum ParsedCommand {
    case wire(method: String, params: [String: AgentWireJSON], subcommand: String)
    case mcp
}

func parseCommand(_ args: [String]) throws -> ParsedCommand {
    guard let first = args.first else {
        throw CLIError.usage(helpText)
    }

    switch first {
    case "status":
        if args.count > 1 {
            throw CLIError.usage("Unexpected argument for 'status': \(args[1])")
        }
        return .wire(method: AgentWireMethod.status, params: [:], subcommand: "status")

    case "clipboard":
        return try parseClipboardCommand(Array(args.dropFirst()))

    case "groups":
        return try parseGroupsCommand(Array(args.dropFirst()))

    case "windows":
        return try parseWindowsCommand(Array(args.dropFirst()))

    case "capture":
        return try parseCaptureCommand(Array(args.dropFirst()))

    case "annotate":
        return try parseAnnotateCommand(Array(args.dropFirst()))

    case "mcp":
        if args.count > 1 {
            throw CLIError.usage("Unexpected argument for 'mcp': \(args[1])")
        }
        return .mcp

    default:
        throw CLIError.usage("Unknown command '\(first)'. Run 'pasteplus --help' for usage.")
    }
}

func parseClipboardCommand(_ args: [String]) throws -> ParsedCommand {
    guard let action = args.first else {
        throw CLIError.usage("Missing clipboard subcommand (expected: search | get | copy)")
    }
    var stream = ArgStream(Array(args.dropFirst()))

    switch action {
    case "search":
        var query: String?
        var kind: String?
        var favorites = false
        var limit: Int?
        var redact = false

        while let raw = stream.next() {
            let (flag, inlineValue) = splitFlagEquals(raw)
            switch flag {
            case "--kind":
                let val = try takeValue(flag: flag, inlineValue: inlineValue, stream: &stream)
                let allowed = ["all", "text", "link", "image", "file"]
                guard allowed.contains(val) else {
                    throw CLIError.usage("Invalid --kind '\(val)'. Expected one of: \(allowed.joined(separator: ", "))")
                }
                kind = val
            case "--favorites":
                favorites = true
            case "--limit":
                let val = try takeValue(flag: flag, inlineValue: inlineValue, stream: &stream)
                guard let parsed = Int(val), parsed > 0 else {
                    throw CLIError.usage("Invalid --limit '\(val)'. Expected a positive integer.")
                }
                limit = parsed
            case "--redact":
                redact = true
            default:
                if raw.hasPrefix("-") {
                    throw CLIError.usage("Unknown option for 'clipboard search': \(raw)")
                }
                if query == nil {
                    query = raw
                } else {
                    query = "\(query!) \(raw)"
                }
            }
        }

        var params: [String: AgentWireJSON] = [:]
        if let query, !query.isEmpty {
            params["query"] = .string(query)
        }
        if let kind {
            params["kind"] = .string(kind)
        }
        if favorites {
            params["favorites"] = .bool(true)
        }
        if let limit {
            params["limit"] = .int(limit)
        }
        if redact {
            params["redact"] = .bool(true)
        }
        return .wire(method: AgentWireMethod.clipboardSearch, params: params, subcommand: "clipboard search")

    case "get":
        guard let id = stream.next(), !id.hasPrefix("-") else {
            throw CLIError.usage("Usage: pasteplus clipboard get <id>")
        }
        if let extra = stream.next() {
            throw CLIError.usage("Unexpected argument for 'clipboard get': \(extra)")
        }
        return .wire(
            method: AgentWireMethod.clipboardGet,
            params: ["id": .string(id)],
            subcommand: "clipboard get"
        )

    case "copy":
        var text: String?
        var filePath: String?
        var group: String?

        while let raw = stream.next() {
            let (flag, inlineValue) = splitFlagEquals(raw)
            switch flag {
            case "--text":
                text = try takeValue(flag: flag, inlineValue: inlineValue, stream: &stream)
            case "--file":
                let rawPath = try takeValue(flag: flag, inlineValue: inlineValue, stream: &stream)
                filePath = resolveFilePath(rawPath)
            case "--group":
                group = try takeValue(flag: flag, inlineValue: inlineValue, stream: &stream)
            default:
                throw CLIError.usage("Unknown option for 'clipboard copy': \(raw)")
            }
        }

        if (text == nil && filePath == nil) || (text != nil && filePath != nil) {
            throw CLIError.usage("Specify exactly one of --text <value> or --file <path>")
        }

        var params: [String: AgentWireJSON] = [:]
        if let text {
            params["text"] = .string(text)
        }
        if let filePath {
            params["file"] = .string(filePath)
        }
        if let group {
            params["group"] = .string(group)
        }
        return .wire(method: AgentWireMethod.clipboardCopy, params: params, subcommand: "clipboard copy")

    default:
        throw CLIError.usage("Unknown clipboard subcommand '\(action)' (expected: search | get | copy)")
    }
}

func parseGroupsCommand(_ args: [String]) throws -> ParsedCommand {
    guard let action = args.first, action == "list" else {
        throw CLIError.usage("Usage: pasteplus groups list [--json]")
    }
    if args.count > 1 {
        throw CLIError.usage("Unexpected argument for 'groups list': \(args[1])")
    }
    return .wire(method: AgentWireMethod.groupsList, params: [:], subcommand: "groups list")
}

func parseWindowsCommand(_ args: [String]) throws -> ParsedCommand {
    guard let action = args.first, action == "list" else {
        throw CLIError.usage("Usage: pasteplus windows list [--app <name>] [--all] [--json]")
    }
    var stream = ArgStream(Array(args.dropFirst()))
    var app: String?
    var includeAll = false

    while let raw = stream.next() {
        let (flag, inlineValue) = splitFlagEquals(raw)
        switch flag {
        case "--app":
            app = try takeValue(flag: flag, inlineValue: inlineValue, stream: &stream)
        case "--all":
            includeAll = true
        default:
            throw CLIError.usage("Unknown option for 'windows list': \(raw)")
        }
    }

    var params: [String: AgentWireJSON] = [:]
    if let app {
        params["app"] = .string(app)
    }
    if includeAll {
        params["all"] = .bool(true)
    }
    return .wire(method: AgentWireMethod.windowsList, params: params, subcommand: "windows list")
}

func parseCaptureCommand(_ args: [String]) throws -> ParsedCommand {
    guard let action = args.first else {
        throw CLIError.usage("Missing capture subcommand (expected: window | region)")
    }
    var stream = ArgStream(Array(args.dropFirst()))

    switch action {
    case "window":
        var windowID: Int?
        var app: String?
        var title: String?
        var occluded = false
        var styled = false
        var outputPath: String?

        while let raw = stream.next() {
            let (flag, inlineValue) = splitFlagEquals(raw)
            switch flag {
            case "--id":
                let val = try takeValue(flag: flag, inlineValue: inlineValue, stream: &stream)
                guard let parsed = Int(val), parsed > 0, UInt32(exactly: parsed) != nil else {
                    throw CLIError.usage("Invalid window --id '\(val)'. Expected a positive 32-bit integer.")
                }
                windowID = parsed
            case "--app":
                app = try takeValue(flag: flag, inlineValue: inlineValue, stream: &stream)
            case "--title":
                title = try takeValue(flag: flag, inlineValue: inlineValue, stream: &stream)
            case "--occluded":
                occluded = true
            case "--styled":
                styled = true
            case "-o", "--output":
                let val = try takeValue(flag: flag, inlineValue: inlineValue, stream: &stream)
                outputPath = resolveFilePath(val)
            default:
                throw CLIError.usage("Unknown option for 'capture window': \(raw)")
            }
        }

        if (windowID == nil && app == nil) || (windowID != nil && app != nil) {
            throw CLIError.usage("Specify exactly one of --id <windowID> or --app <name>")
        }
        if windowID != nil && title != nil {
            throw CLIError.usage("--title can only be used with --app")
        }

        var params: [String: AgentWireJSON] = [:]
        if let windowID {
            params["windowID"] = .int(windowID)
        }
        if let app {
            params["app"] = .string(app)
        }
        if let title {
            params["title"] = .string(title)
        }
        if occluded {
            params["occluded"] = .bool(true)
        }
        if styled {
            params["styled"] = .bool(true)
        }
        if let outputPath {
            params["outputPath"] = .string(outputPath)
        }
        return .wire(method: AgentWireMethod.captureWindow, params: params, subcommand: "capture window")

    case "region":
        var rect: [String: AgentWireJSON]?
        var styled = false
        var outputPath: String?

        while let raw = stream.next() {
            let (flag, inlineValue) = splitFlagEquals(raw)
            switch flag {
            case "--rect":
                let val = try takeValue(flag: flag, inlineValue: inlineValue, stream: &stream)
                rect = try parseRect(val)
            case "--styled":
                styled = true
            case "-o", "--output":
                let val = try takeValue(flag: flag, inlineValue: inlineValue, stream: &stream)
                outputPath = resolveFilePath(val)
            default:
                throw CLIError.usage("Unknown option for 'capture region': \(raw)")
            }
        }

        guard let rect else {
            throw CLIError.usage("Usage: pasteplus capture region --rect x,y,w,h [--styled] [-o <path>]")
        }

        var params: [String: AgentWireJSON] = ["rect": .object(rect)]
        if styled {
            params["styled"] = .bool(true)
        }
        if let outputPath {
            params["outputPath"] = .string(outputPath)
        }
        return .wire(method: AgentWireMethod.captureRegion, params: params, subcommand: "capture region")

    default:
        throw CLIError.usage("Unknown capture subcommand '\(action)' (expected: window | region)")
    }
}

func parseAnnotateCommand(_ args: [String]) throws -> ParsedCommand {
    var stream = ArgStream(args)
    var inputPath: String?
    var annotations: [AgentWireJSON] = []
    var styled = false
    var outputPath: String?

    while let raw = stream.next() {
        let (flag, inlineValue) = splitFlagEquals(raw)
        switch flag {
        case "--step":
            let val = try takeValue(flag: flag, inlineValue: inlineValue, stream: &stream)
            annotations.append(try parseStepAnnotation(val))
        case "--box":
            let val = try takeValue(flag: flag, inlineValue: inlineValue, stream: &stream)
            let trimmed = val.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw CLIError.usage("--box target text cannot be empty")
            }
            annotations.append(.object([
                "type": .string("box"),
                "targetText": .string(trimmed)
            ]))
        case "--redact":
            let val = try takeValue(flag: flag, inlineValue: inlineValue, stream: &stream)
            let trimmed = val.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw CLIError.usage("--redact target text cannot be empty")
            }
            annotations.append(.object([
                "type": .string("redact"),
                "targetText": .string(trimmed)
            ]))
        case "--arrow":
            let val = try takeValue(flag: flag, inlineValue: inlineValue, stream: &stream)
            annotations.append(try parseArrowAnnotation(val))
        case "--styled":
            styled = true
        case "-o", "--output":
            let val = try takeValue(flag: flag, inlineValue: inlineValue, stream: &stream)
            outputPath = resolveFilePath(val)
        default:
            if raw.hasPrefix("-") {
                throw CLIError.usage("Unknown option for 'annotate': \(raw)")
            }
            if inputPath == nil {
                inputPath = resolveFilePath(raw)
            } else {
                throw CLIError.usage("Unexpected extra positional argument for 'annotate': \(raw)")
            }
        }
    }

    guard let inputPath else {
        throw CLIError.usage("Usage: pasteplus annotate <input.png> [--step \"1@Text\"] [--box \"Text\"] [--redact \"Text\"] [--arrow \"x1,y1,x2,y2\"] [--styled] [-o <output.png>]")
    }

    if annotations.isEmpty && !styled {
        throw CLIError.usage("Specify at least one annotation (--step, --box, --redact, --arrow) or --styled")
    }

    var params: [String: AgentWireJSON] = [
        "inputPath": .string(inputPath),
        "annotations": .array(annotations)
    ]
    if styled {
        params["styled"] = .bool(true)
    }
    if let outputPath {
        params["outputPath"] = .string(outputPath)
    }
    return .wire(method: AgentWireMethod.annotate, params: params, subcommand: "annotate")
}

func parseRect(_ raw: String) throws -> [String: AgentWireJSON] {
    let parts = raw.split(separator: ",", omittingEmptySubsequences: false)
        .map { $0.trimmingCharacters(in: .whitespaces) }
    guard parts.count == 4,
          let x = Double(parts[0]), x.isFinite,
          let y = Double(parts[1]), y.isFinite,
          let w = Double(parts[2]), w.isFinite, w > 0,
          let h = Double(parts[3]), h.isFinite, h > 0 else {
        throw CLIError.usage("Invalid --rect '\(raw)'. Expected x,y,w,h with w > 0 and h > 0.")
    }
    return [
        "x": .double(x),
        "y": .double(y),
        "width": .double(w),
        "height": .double(h)
    ]
}

func parseStepAnnotation(_ raw: String) throws -> AgentWireJSON {
    guard let atIndex = raw.firstIndex(of: "@") else {
        throw CLIError.usage("Invalid --step '\(raw)'. Expected format \"<number>@<targetText>\", e.g. \"1@Save\".")
    }
    let label = String(raw[..<atIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
    let target = String(raw[raw.index(after: atIndex)...]).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !label.isEmpty, !target.isEmpty else {
        throw CLIError.usage("Invalid --step '\(raw)'. Both label and targetText must be non-empty.")
    }

    var obj: [String: AgentWireJSON] = [
        "type": .string("step"),
        "label": .string(label),
        "targetText": .string(target)
    ]
    if let stepNumber = Int(label) {
        obj["number"] = .int(stepNumber)
    }
    return .object(obj)
}

func parseArrowAnnotation(_ raw: String) throws -> AgentWireJSON {
    let parts = raw.split(separator: ",", omittingEmptySubsequences: false)
        .map { $0.trimmingCharacters(in: .whitespaces) }
    guard parts.count == 4,
          let x1 = Double(parts[0]), x1.isFinite,
          let y1 = Double(parts[1]), y1.isFinite,
          let x2 = Double(parts[2]), x2.isFinite,
          let y2 = Double(parts[3]), y2.isFinite else {
        throw CLIError.usage("Invalid --arrow '\(raw)'. Expected x1,y1,x2,y2.")
    }
    return .object([
        "type": .string("arrow"),
        "from": .object(["x": .double(x1), "y": .double(y1)]),
        "to": .object(["x": .double(x2), "y": .double(y2)])
    ])
}

// MARK: - Request Execution & Auto-Launch

func sendWithAutoLaunch(
    request: AgentWireRequest,
    client: AgentWireSocketClient,
    options: GlobalOptions
) throws -> AgentWireResponse {
    do {
        return try client.send(request)
    } catch AgentWireClientError.daemonUnavailable(let path, let err) {
        guard !options.noLaunch else {
            throw CLIError.runtime("PastePlus is not running (\(path), \(String(cString: strerror(err)))) and --no-launch was set.")
        }

        let appBundleURL = AppLauncher.resolveSiblingAppBundleURL()
        if options.socketPath == nil && AppLauncher.isAppAlreadyRunning(appBundleURL: appBundleURL) {
            throw CLIError.runtime(
                "PastePlus is already running, but its local CLI & MCP socket is disabled. Enable it in PastePlus Settings → AI & Agents."
            )
        }
        try AppLauncher.launchAppInBackground(appBundleURL: appBundleURL)

        let deadline = Date().addingTimeInterval(options.launchTimeout)
        var lastError: Error = AgentWireClientError.daemonUnavailable(path: path, errno: err)

        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
            do {
                return try client.send(request)
            } catch let retryError as AgentWireClientError {
                if case .daemonUnavailable = retryError {
                    lastError = retryError
                    continue
                }
                throw retryError
            }
        }

        throw CLIError.runtime(
            "Timed out after \(String(format: "%.1f", options.launchTimeout))s waiting for PastePlus agent socket: \(lastError.localizedDescription)"
        )
    }
}

// MARK: - Output Formatting

func renderOutput(subcommand: String, result: AgentWireJSON, jsonMode: Bool) {
    if jsonMode {
        print(result.jsonString(prettyPrinted: true) ?? "{}")
        return
    }

    switch subcommand {
    case "status":
        if let obj = result.objectValue {
            for key in obj.keys.sorted() {
                if let val = obj[key] {
                    print("\(key): \(formatScalar(val))")
                }
            }
            return
        }

    case "clipboard search":
        let items = result["items"]?.arrayValue
            ?? result["records"]?.arrayValue
            ?? result.arrayValue
        if let items {
            if items.isEmpty {
                print("No matching clipboard records.")
                return
            }
            for item in items {
                let id = item["id"]?.stringValue ?? "-"
                let kind = item["kind"]?.stringValue ?? "unknown"
                let favorite = (item["isFavorite"]?.boolValue == true) ? " [fav]" : ""
                let preview = item["preview"]?.stringValue
                    ?? item["text"]?.stringValue
                    ?? item["ocrText"]?.stringValue
                    ?? item["title"]?.stringValue
                    ?? item["imagePath"]?.stringValue
                    ?? ""
                let singleLine = preview
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let clipped = singleLine.count > 100
                    ? String(singleLine.prefix(97)) + "..."
                    : singleLine
                print("[\(id)] \(kind)\(favorite): \(clipped)")
            }
            return
        }

    case "clipboard get":
        if let obj = result.objectValue {
            let orderedKeys = ["id", "kind", "title", "sourceApp", "createdAt", "isFavorite", "group", "imagePath", "text", "ocrText"]
            var printed = Set<String>()
            for key in orderedKeys {
                if let val = obj[key], !val.isNull {
                    printed.insert(key)
                    if key == "text" || key == "ocrText", let str = val.stringValue, str.contains("\n") {
                        print("\(key):\n\(str)")
                    } else {
                        print("\(key): \(formatScalar(val))")
                    }
                }
            }
            for key in obj.keys.sorted() where !printed.contains(key) {
                if let val = obj[key], !val.isNull {
                    print("\(key): \(formatScalar(val))")
                }
            }
            return
        }

    case "clipboard copy":
        let id = result["id"]?.stringValue
        if let id {
            print("Copied to PastePlus clipboard (id: \(id)).")
        } else {
            print("Copied to PastePlus clipboard.")
        }
        return

    case "groups list":
        let groups = result["groups"]?.arrayValue ?? result.arrayValue
        if let groups {
            if groups.isEmpty {
                print("No clipboard groups.")
                return
            }
            for group in groups {
                let name = group["name"]?.stringValue ?? "-"
                let count = group["count"]?.intValue ?? group["itemCount"]?.intValue
                if let count {
                    print("\(name) (\(count))")
                } else {
                    print(name)
                }
            }
            return
        }

    case "windows list":
        let windows = result["windows"]?.arrayValue ?? result.arrayValue
        if let windows {
            if windows.isEmpty {
                print("No matching windows.")
                return
            }
            for window in windows {
                let wid = window["windowID"]?.intValue ?? window["id"]?.intValue ?? 0
                let app = window["app"]?.stringValue ?? window["ownerName"]?.stringValue ?? "-"
                let title = window["title"]?.stringValue ?? ""
                let occluded = (window["occluded"]?.boolValue == true) ? " [occluded]" : ""
                print("[\(wid)] \(app) — \(title)\(occluded)")
            }
            return
        }

    case "capture window", "capture region", "annotate":
        if let path = result["outputPath"]?.stringValue ?? result["path"]?.stringValue {
            print(path)
            return
        }

    default:
        break
    }

    print(result.jsonString(prettyPrinted: true) ?? "{}")
}

func formatScalar(_ value: AgentWireJSON) -> String {
    switch value {
    case .null: return "null"
    case .bool(let v): return v ? "true" : "false"
    case .int(let v): return String(v)
    case .double(let v): return String(v)
    case .string(let v): return v
    case .array, .object: return value.jsonString() ?? ""
    }
}

func printError(_ error: Error, jsonMode: Bool) {
    let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    if jsonMode {
        let code: Int
        if let cliErr = error as? CLIError, case .remote(let wireErr) = cliErr {
            code = wireErr.code
        } else {
            code = AgentWireError.internalError
        }
        let payload: AgentWireJSON = .object([
            "error": .object([
                "code": .int(code),
                "message": .string(message)
            ])
        ])
        if let json = payload.jsonString(), let data = (json + "\n").data(using: .utf8) {
            FileHandle.standardError.write(data)
            return
        }
    }
    if let data = ("Error: \(message)\n").data(using: .utf8) {
        FileHandle.standardError.write(data)
    }
}

let helpText = """
PastePlus Agent CLI & MCP Server

USAGE:
  pasteplus <command> [options]

COMMANDS:
  status                                  Check PastePlus daemon status
  clipboard search [<query>] [options]    Search clipboard history & OCR text
  clipboard get <id>                      Fetch full clipboard record by ID
  clipboard copy (--text <v> | --file <p>) [--group <name>]
                                          Copy text or file to clipboard
  groups list                             List clipboard favorite groups
  windows list [--app <name>] [--all]     List capturable desktop windows
  capture window (--id <wid> | --app <name> [--title <substr>]) [--occluded] [--styled] [-o <path>]
                                          Capture a window (including occluded lower windows)
  capture region --rect x,y,w,h [--styled] [-o <path>]
                                          Capture a screen coordinate region
  annotate <input.png> [annotations...] [--styled] [-o <output.png>]
                                          Annotate image using OCR text anchors or coordinates
    --step "1@Text"                       Numbered step badge anchored on OCR text (repeatable)
    --box "Text"                          Highlight box anchored on OCR text (repeatable)
    --redact "Text"                       Privacy blur/redact anchored on OCR text (repeatable)
    --arrow "x1,y1,x2,y2"                 Vector arrow in image pixel coordinates (repeatable)
  mcp                                     Run stdio MCP server (JSON-RPC 2.0 NDJSON)

GLOBAL OPTIONS:
  --json                                  Emit structured JSON output
  --token <token>                         Override PASTEPLUS_AGENT_TOKEN
  --socket <path>                         Override PASTEPLUS_AGENT_SOCKET
  --no-launch                             Do not auto-launch PastePlus.app when offline
  --launch-timeout <seconds>              Wait timeout when auto-launching (default: 5.0)
  --timeout <seconds>                     Socket request timeout (default: 30.0)
  --version                               Print CLI version
  -h, --help                              Show this help message
"""

// MARK: - Main Entry Point

func runCLI() async -> Int32 {
    Darwin.signal(SIGPIPE, SIG_IGN)
    let rawArgs = Array(CommandLine.arguments.dropFirst())
    var jsonMode = false

    do {
        let (options, remaining) = try extractGlobalOptions(from: rawArgs)
        jsonMode = options.jsonOutput

        if options.showVersion {
            let version = AppLauncher.appVersion(appBundleURL: AppLauncher.resolveSiblingAppBundleURL())
            if options.jsonOutput {
                let obj: AgentWireJSON = .object(["name": .string("pasteplus"), "version": .string(version)])
                print(obj.jsonString() ?? "{}")
            } else {
                print("pasteplus \(version)")
            }
            return 0
        }

        if options.showHelp || remaining.isEmpty || remaining.first == "help" {
            print(helpText)
            return 0
        }

        let socketURL: URL
        if let explicitSocket = options.socketPath, !explicitSocket.isEmpty {
            socketURL = URL(fileURLWithPath: (explicitSocket as NSString).expandingTildeInPath)
        } else {
            socketURL = AgentWireSocketPath.resolve()
        }

        let client = AgentWireSocketClient(socketURL: socketURL, timeout: options.requestTimeout)
        let callerExecutable = AppLauncher.resolvedExecutablePath()
        let command = try parseCommand(remaining)

        switch command {
        case .mcp:
            let appVersion = AppLauncher.appVersion(appBundleURL: AppLauncher.resolveSiblingAppBundleURL())
            let dispatcher = SocketMCPToolDispatcher(
                client: client,
                token: options.token,
                callerExecutable: callerExecutable,
                options: options
            )
            let server = AgentMCPServer(
                dispatcher: dispatcher,
                serverName: "PastePlus",
                serverVersion: appVersion
            )
            await server.runStdioLoop()
            return 0

        case .wire(let method, let params, let subcommand):
            let request = AgentWireRequest(
                id: .int(1),
                token: options.token,
                callerExecutable: callerExecutable,
                callerPID: getpid(),
                method: method,
                params: params
            )
            let response = try sendWithAutoLaunch(request: request, client: client, options: options)
            if let error = response.error {
                throw CLIError.remote(error)
            }
            renderOutput(subcommand: subcommand, result: response.result ?? .object([:]), jsonMode: options.jsonOutput)
            return 0
        }
    } catch {
        printError(error, jsonMode: jsonMode)
        if let cliError = error as? CLIError {
            return cliError.exitCode
        }
        return 1
    }
}

// 主程序内部使用的逐行 OCR（见 OCRTextBoxRecognizer），不出现在帮助里。
if let ocrExitCode = OCRTextBoxRecognizer.runHelperCommandIfRequested(CommandLine.arguments) {
    Darwin.exit(ocrExitCode)
}

let exitCode = await runCLI()
Darwin.exit(exitCode)
