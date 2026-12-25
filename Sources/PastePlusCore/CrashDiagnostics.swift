import Foundation

/// 当次运行的存活标记：启动时写入、定时刷新、正常退出时删除。
/// 下次启动还能读到它，说明上次运行没有走正常退出（崩溃、被强制结束或被系统杀掉）。
public struct DiagnosticSessionMarker: Codable, Equatable, Sendable {
    public var pid: Int32
    public var version: String
    public var build: String
    public var launchedAt: Date
    public var lastAliveAt: Date
    public var footprintMB: Int?

    public init(
        pid: Int32,
        version: String,
        build: String,
        launchedAt: Date,
        lastAliveAt: Date,
        footprintMB: Int? = nil
    ) {
        self.pid = pid
        self.version = version
        self.build = build
        self.launchedAt = launchedAt
        self.lastAliveAt = lastAliveAt
        self.footprintMB = footprintMB
    }
}

public enum DiagnosticSessionMarkerPolicy {
    public static let fileName = "session.json"
    /// 心跳间隔：决定「上次最后存活时间」的精度。
    public static let heartbeatInterval: TimeInterval = 60

    public static func encode(_ marker: DiagnosticSessionMarker) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(marker)
    }

    public static func decode(_ data: Data) -> DiagnosticSessionMarker? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(DiagnosticSessionMarker.self, from: data)
    }

    /// 上次运行留下的标记 → 一行说明它没有正常退出；没有标记或是当前进程自己的标记时返回 nil。
    public static func uncleanExitMessage(previous: DiagnosticSessionMarker?, currentPID: Int32) -> String? {
        guard let previous, previous.pid != currentPID else { return nil }
        var message = "previous session did not quit normally pid=\(previous.pid) version=\(previous.version) build=\(previous.build)"
            + " launchedAt=\(DiagnosticLogPolicy.iso8601String(from: previous.launchedAt))"
            + " lastAlive=\(DiagnosticLogPolicy.iso8601String(from: previous.lastAliveAt))"
        if let footprint = previous.footprintMB {
            message += " footprintMB=\(footprint)"
        }
        return message
    }
}

/// 在系统诊断报告目录里挑出属于本应用的崩溃报告与内存回收（Jetsam）记录。
public enum CrashReportScanPolicy {
    /// 第一次扫描（或水位丢失）时回看多久，覆盖升级前已经发生的崩溃。
    public static let initialLookback: TimeInterval = 14 * 24 * 60 * 60
    public static let maxReportsPerScan = 5
    public static let maxReportsInExport = 3

    /// `PastePlus-2026-12-17-091922.ips` 或 `PastePlus-2026-12-17-091922.000.ips`；
    /// 要求进程名后紧跟日期，排除 `PastePlusCoreBehaviorTests-…` 这类同前缀进程。
    public static func isCrashReportFileName(_ name: String, processName: String) -> Bool {
        let prefix = processName + "-"
        guard name.hasPrefix(prefix), name.hasSuffix(".ips") else { return false }
        return name.dropFirst(prefix.count).first?.isNumber == true
    }

    public static func isJetsamFileName(_ name: String) -> Bool {
        name.hasPrefix("JetsamEvent-") && name.hasSuffix(".ips")
    }

    /// 修改时间晚于 `since` 的文件，按时间从旧到新，最多保留最新的 `limit` 个。
    public static func select(
        _ candidates: [(name: String, modifiedAt: Date)],
        since: Date,
        limit: Int
    ) -> [String] {
        let recent = candidates
            .filter { $0.modifiedAt > since }
            .stableSorted { $0.modifiedAt < $1.modifiedAt }
        return recent.suffix(max(0, limit)).map(\.name)
    }
}

/// 把 `.ips` 崩溃报告（bug_type 309）压缩成几十行可读摘要：异常、终止原因、
/// 应用附带信息、崩溃线程调用栈（带镜像 UUID 与偏移，配合发版归档的 dSYM 用 atos 符号化）。
public enum CrashReportSummarizer {
    public static let defaultMaxFrames = 30
    private static let mainThreadFrameLimit = 15
    private static let asiCharacterLimit = 400

    public static func summarize(ips: String, maxFrames: Int = defaultMaxFrames) -> [String]? {
        guard let (header, body) = splitIPS(ips),
              stringValue(header["bug_type"]) == "309" else { return nil }

        var lines: [String] = []
        var head = "crash report"
        head += " captured=\(stringValue(body["captureTime"]) ?? stringValue(header["timestamp"]) ?? "?")"
        head += " app=\(stringValue(header["app_name"]) ?? stringValue(body["procName"]) ?? "?")"
        head += " version=\(nonEmpty(stringValue(header["app_version"])) ?? "?")"
        head += " build=\(nonEmpty(stringValue(header["build_version"])) ?? "?")"
        head += " os=\(stringValue(header["os_version"]) ?? "?")"
        if let pid = intValue(body["pid"]) { head += " pid=\(pid)" }
        if let incident = stringValue(header["incident_id"]) { head += " incident=\(incident)" }
        lines.append(head)

        if let exception = body["exception"] as? [String: Any] {
            var line = "crash exception"
            for key in ["type", "signal", "subtype", "codes"] {
                if let value = stringValue(exception[key]) { line += " \(key)=\(value)" }
            }
            lines.append(line)
        }
        if let termination = body["termination"] as? [String: Any] {
            var line = "crash termination"
            for key in ["namespace", "code", "indicator", "byProc"] {
                if let value = stringValue(termination[key]) { line += " \(key)=\(value)" }
            }
            if let reasons = termination["reasons"] as? [Any] {
                line += " reasons=" + reasons.compactMap(stringValue).joined(separator: " / ")
            }
            lines.append(line)
        }
        if let asi = body["asi"] as? [String: Any] {
            for owner in asi.keys.sorted() {
                let messages = (asi[owner] as? [Any])?.compactMap(stringValue) ?? []
                for message in messages {
                    lines.append("crash asi \(owner): \(String(message.prefix(asiCharacterLimit)))")
                }
            }
        }

        let images = body["usedImages"] as? [[String: Any]] ?? []
        var referencedImages: [Int] = []

        func appendFrames(_ frames: [[String: Any]], label: String, limit: Int) {
            for (index, frame) in frames.prefix(limit).enumerated() {
                lines.append("crash \(label) #\(index) " + describe(frame, images: images, referenced: &referencedImages))
            }
            if frames.count > limit {
                lines.append("crash \(label) … \(frames.count - limit) more frames")
            }
        }

        if let backtrace = body["lastExceptionBacktrace"] as? [[String: Any]], !backtrace.isEmpty {
            appendFrames(backtrace, label: "lastException", limit: maxFrames)
        }

        let threads = body["threads"] as? [[String: Any]] ?? []
        let faultingIndex = intValue(body["faultingThread"])
            ?? threads.firstIndex { ($0["triggered"] as? Bool) == true }
        if let faultingIndex, threads.indices.contains(faultingIndex) {
            let thread = threads[faultingIndex]
            var line = "crash thread=\(faultingIndex)"
            if let name = stringValue(thread["name"]) { line += " name=\(name)" }
            if let queue = stringValue(thread["queue"]) { line += " queue=\(queue)" }
            lines.append(line)
            appendFrames(thread["frames"] as? [[String: Any]] ?? [], label: "frame", limit: maxFrames)
        }
        if faultingIndex != 0, let main = threads.first {
            appendFrames(main["frames"] as? [[String: Any]] ?? [], label: "main", limit: mainThreadFrameLimit)
        }

        for index in referencedImages where images.indices.contains(index) {
            let image = images[index]
            var line = "crash image \(stringValue(image["name"]) ?? "?")"
            if let uuid = stringValue(image["uuid"]) { line += " uuid=\(uuid)" }
            if let base = uint64Value(image["base"]) { line += " base=0x\(String(base, radix: 16))" }
            if let arch = stringValue(image["arch"]) { line += " arch=\(arch)" }
            lines.append(line)
        }
        return lines
    }

    private static func describe(
        _ frame: [String: Any],
        images: [[String: Any]],
        referenced: inout [Int]
    ) -> String {
        var imageName = "?"
        if let imageIndex = intValue(frame["imageIndex"]) {
            if images.indices.contains(imageIndex) {
                imageName = stringValue(images[imageIndex]["name"]) ?? "image\(imageIndex)"
            }
            if !referenced.contains(imageIndex) { referenced.append(imageIndex) }
        }
        var text = imageName
        if let offset = uint64Value(frame["imageOffset"]) {
            text += " +0x\(String(offset, radix: 16))"
        }
        if let symbol = stringValue(frame["symbol"]) {
            text += " \(symbol)"
            if let location = intValue(frame["symbolLocation"]) { text += " + \(location)" }
        }
        if let file = stringValue(frame["sourceFile"]) {
            text += " (\(file)"
            if let line = intValue(frame["sourceLine"]) { text += ":\(line)" }
            text += ")"
        }
        return text
    }
}

/// 从 Jetsam 记录（bug_type 298）里找出本应用被系统因内存回收杀掉的那一条。
public enum JetsamReportSummarizer {
    public static func summarize(ips: String, processName: String) -> String? {
        guard let (header, body) = splitIPS(ips),
              stringValue(header["bug_type"]) == "298",
              let processes = body["processes"] as? [[String: Any]] else { return nil }
        guard let entry = processes.first(where: {
            stringValue($0["name"]) == processName && stringValue($0["reason"]) != nil
        }) else { return nil }
        var line = "jetsam killed process=\(processName)"
        line += " reason=\(stringValue(entry["reason"]) ?? "?")"
        if let pid = intValue(entry["pid"]) { line += " pid=\(pid)" }
        if let pages = intValue(entry["rpages"]) { line += " rpages=\(pages)" }
        if let lifetimeMax = intValue(entry["lifetimeMax"]) { line += " lifetimeMaxPages=\(lifetimeMax)" }
        line += " date=\(stringValue(body["date"]) ?? stringValue(header["timestamp"]) ?? "?")"
        if let largest = stringValue(body["largestProcess"]) { line += " largestProcess=\(largest)" }
        return line
    }
}

// MARK: - .ips 解析

/// `.ips` = 第一行 JSON 头 + 其余部分 JSON 正文。
private func splitIPS(_ text: String) -> ([String: Any], [String: Any])? {
    guard let newline = text.firstIndex(of: "\n") else { return nil }
    let headerText = text[..<newline]
    let bodyText = text[text.index(after: newline)...]
    guard let header = jsonObject(Substring(headerText)),
          let body = jsonObject(Substring(bodyText)) else { return nil }
    return (header, body)
}

private func jsonObject(_ text: Substring) -> [String: Any]? {
    guard let data = String(text).data(using: .utf8),
          let object = try? JSONSerialization.jsonObject(with: data) else { return nil }
    return object as? [String: Any]
}

private func stringValue(_ value: Any?) -> String? {
    switch value {
    case let string as String:
        return DiagnosticLogPolicy.sanitizeMessage(string)
    case let number as NSNumber:
        return number.stringValue
    default:
        return nil
    }
}

private func nonEmpty(_ value: String?) -> String? {
    guard let value, !value.isEmpty else { return nil }
    return value
}

private func intValue(_ value: Any?) -> Int? {
    (value as? NSNumber)?.intValue
}

private func uint64Value(_ value: Any?) -> UInt64? {
    (value as? NSNumber)?.uint64Value
}
