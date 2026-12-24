import Darwin
import Foundation
import PastePlusCore

/// 让应用自己记下「上次是怎么没的」，用户只需导出诊断日志，不必去找系统崩溃报告：
/// - 启动时写存活标记并每分钟刷新，正常退出时删除；下次启动还在 → 记一条异常退出及最后存活时间。
/// - 启动时把系统新生成的本应用崩溃报告、内存回收记录摘要写进日志。
@MainActor
final class CrashDiagnosticsMonitor {
    static let shared = CrashDiagnosticsMonitor()

    private static let scanWatermarkKey = "diagnostics.crashReportScanWatermark"
    private var marker: DiagnosticSessionMarker?
    private var heartbeatTimer: Timer?

    private init() {}

    func start(version: String, build: String) {
        guard marker == nil else { return }
        let pid = ProcessInfo.processInfo.processIdentifier
        if let message = DiagnosticSessionMarkerPolicy.uncleanExitMessage(
            previous: DiagnosticLogger.readSessionMarker(),
            currentPID: pid
        ) {
            DiagnosticLogger.warn(.crash, message)
        }

        let now = Date()
        let marker = DiagnosticSessionMarker(
            pid: pid,
            version: version,
            build: build,
            launchedAt: now,
            lastAliveAt: now,
            footprintMB: ProcessMemory.footprintMB()
        )
        self.marker = marker
        DiagnosticLogger.writeSessionMarker(marker)

        let timer = Timer(timeInterval: DiagnosticSessionMarkerPolicy.heartbeatInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.heartbeat() }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        heartbeatTimer = timer

        scanNewReports(now: now)
    }

    /// 正常退出：先记一行，最后删除存活标记；退出流程中途崩溃时标记会保留下来。
    func recordTerminationBegan() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        var message = "applicationWillTerminate"
        if let marker {
            message += " uptime=\(Int(Date().timeIntervalSince(marker.launchedAt)))s"
        }
        if let footprint = ProcessMemory.footprintMB() {
            message += " footprintMB=\(footprint)"
        }
        DiagnosticLogger.logSync(.info, .launch, message)
    }

    func recordCleanExit() {
        DiagnosticLogger.removeSessionMarker()
        marker = nil
    }

    private func heartbeat() {
        guard var marker else { return }
        marker.lastAliveAt = Date()
        marker.footprintMB = ProcessMemory.footprintMB()
        self.marker = marker
        DiagnosticLogger.writeSessionMarker(marker)
    }

    /// 只看上次扫描之后生成的报告；第一次扫描回看 14 天，把升级前已发生的崩溃也带上。
    private func scanNewReports(now: Date) {
        let defaults = UserDefaults.standard
        let since = defaults.object(forKey: Self.scanWatermarkKey) as? Date
            ?? now.addingTimeInterval(-CrashReportScanPolicy.initialLookback)
        defaults.set(now, forKey: Self.scanWatermarkKey)
        let processName = ProcessInfo.processInfo.processName
        DispatchQueue.global(qos: .utility).async {
            let reports = CrashReportFiles.collect(
                processName: processName,
                since: since,
                limit: CrashReportScanPolicy.maxReportsPerScan
            )
            for report in reports {
                for line in report {
                    DiagnosticLogger.warn(.crash, line)
                }
            }
        }
    }
}

/// 读取系统诊断报告目录。应用未启用沙盒，可以直接读当前用户的报告；
/// Jetsam 记录在 /Library 下，仅管理员组可读，读不到就跳过。
enum CrashReportFiles {
    /// Jetsam 文件每个可达数 MB，只读最新的若干个。
    private static let maxJetsamFilesToRead = 20

    private static var userReportDirectories: [URL] {
        let base = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/DiagnosticReports", isDirectory: true)
        return [base, base.appendingPathComponent("Retired", isDirectory: true)]
    }

    private static var systemReportDirectories: [URL] {
        let base = URL(fileURLWithPath: "/Library/Logs/DiagnosticReports", isDirectory: true)
        return [base, base.appendingPathComponent("Retired", isDirectory: true)]
    }

    /// 从旧到新返回摘要，每份报告一组行，行首带报告文件名，方便在日志里成组查看。
    static func collect(processName: String, since: Date, limit: Int) -> [[String]] {
        var results: [(date: Date, file: String, lines: [String])] = []

        let crashFiles = listFiles(in: userReportDirectories) {
            CrashReportScanPolicy.isCrashReportFileName($0, processName: processName)
        }
        for file in select(crashFiles, since: since, limit: limit) {
            guard let text = try? String(contentsOf: file.url, encoding: .utf8),
                  let lines = CrashReportSummarizer.summarize(ips: text) else { continue }
            results.append((file.date, file.url.lastPathComponent, lines))
        }

        let jetsamFiles = listFiles(in: systemReportDirectories, matching: CrashReportScanPolicy.isJetsamFileName)
        let needle = Data("\"\(processName)\"".utf8)
        for file in select(jetsamFiles, since: since, limit: maxJetsamFilesToRead) {
            guard let data = try? Data(contentsOf: file.url),
                  data.range(of: needle) != nil,
                  let text = String(data: data, encoding: .utf8),
                  let line = JetsamReportSummarizer.summarize(ips: text, processName: processName) else { continue }
            results.append((file.date, file.url.lastPathComponent, [line]))
        }

        return results
            .stableSorted { $0.date < $1.date }
            .suffix(max(0, limit))
            .map { report in report.lines.map { "[\(report.file)] \($0)" } }
    }

    private static func listFiles(
        in directories: [URL],
        matching predicate: (String) -> Bool
    ) -> [(url: URL, date: Date)] {
        let fm = FileManager.default
        var files: [(URL, Date)] = []
        for directory in directories {
            guard let urls = try? fm.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for url in urls where predicate(url.lastPathComponent) {
                let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
                files.append((url, date))
            }
        }
        return files
    }

    private static func select(
        _ files: [(url: URL, date: Date)],
        since: Date,
        limit: Int
    ) -> [(url: URL, date: Date)] {
        let names = CrashReportScanPolicy.select(
            files.map { (name: $0.url.path, modifiedAt: $0.date) },
            since: since,
            limit: limit
        )
        return names.compactMap { path in files.first { $0.url.path == path } }
    }
}

enum ProcessMemory {
    /// 与「活动监视器」内存列一致的物理占用（phys_footprint），单位 MB。
    static func footprintMB() -> Int? {
        var usage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { raw in
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, raw)
            }
        }
        guard result == 0 else { return nil }
        return Int(usage.ri_phys_footprint / 1_048_576)
    }

    @MainActor private static var reliefWorkItem: DispatchWorkItem?

    /// 截图会话结束后释放的整屏位图（单张约 20MB）会被分配器暂留，迟迟不还给系统，
    /// 活动监视器里就一直显示偏高。会话结束稍等片刻（等视图和图层真正释放）后主动归还空闲页；
    /// 连续结束多个会话只做一次。
    @MainActor static func scheduleFreedMemoryRelief(after delay: TimeInterval = 1.5) {
        reliefWorkItem?.cancel()
        let item = DispatchWorkItem {
            DispatchQueue.global(qos: .utility).async {
                _ = malloc_zone_pressure_relief(nil, 0)
            }
        }
        reliefWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }
}
