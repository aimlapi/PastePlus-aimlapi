import AppKit
import Combine
import CryptoKit
import IOKit
import PastePlusCore
import PastePlusSync
import SystemConfiguration

/// 把同步引擎接到应用上：剪贴板、历史、设置页和屏幕角落的提示都通过它。
///
/// 没有开始同步的用户不会创建引擎：不读钥匙串、不监听端口，也不弹任何权限框。
@MainActor
final class SyncController: ObservableObject {
    static let shared = SyncController()

    @Published private(set) var status = SyncStatus()
    @Published private(set) var pairing = SyncPairingState.idle
    @Published private(set) var nearby: [SyncNearbyDevice] = []
    /// 同步打不开的原因，多半是钥匙串拒绝了访问。
    @Published private(set) var failure: String?

    let hud = SyncHUDController()

    /// 有内容正在设备之间走，设置页里的连线据此画出来。
    let pulses = PassthroughSubject<SyncPulse, Never>()
    private var lastPulses: [String: TimeInterval] = [:]

    /// 剪贴板上现在这份内容的指纹。
    private struct Current {
        let fingerprint: String
        let changeCount: Int
        let isFormatted: Bool
    }

    private weak var appState: AppState?
    private var engine: SyncEngine?
    private var opening: Task<SyncEngine, Error>?
    private var current: Current?
    private var sharing: Task<ClipboardSource?, Never>?
    private var shareNumber = 0
    private var publishedNumber = 0
    private var recording: Task<Void, Never>?
    /// 正在接收的内容，包括刚开始、还没在历史里占位的。
    private var incoming: [SyncTimestamp: IncomingTransfer] = [:]
    private var activity: NSObjectProtocol?

    private init() {
        hud.onAccept = { [weak self] in self?.engine?.acceptOffer($0) }
        hud.onDismiss = { [weak self] in self?.engine?.dismissOffer($0) }
        hud.onCancel = { [weak self] in self?.engine?.cancelTransfer($0) }
        hud.onCancelDelivery = { [weak self] in self?.cancel($0) }
        OutgoingDeliveries.shared.onFinish = { DeviceBar.shared.didFinish($0) }
    }

    private static var directory: URL { AppPaths.supportDirectory.appendingPathComponent("Sync", isDirectory: true) }

    private var settings: SyncSettings { appState?.settings.sync ?? .default }

    // MARK: - 启停

    func configure(appState: AppState) {
        self.appState = appState
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in SyncController.shared.engine?.refreshConnections() }
        }
        guard FileManager.default.fileExists(atPath: Self.directory.appendingPathComponent("sync-state.json").path) else { return }
        withEngine { [weak self] engine in
            if self?.settings.isEnabled == true { engine.start() }
        }
    }

    func settingsDidChange() {
        guard let engine else { return }
        engine.update(preferences: preferences)
        settings.isEnabled ? engine.start() : engine.stop()
    }

    /// 退出应用前调用。
    func shutDown() {
        engine?.stop()
    }

    private var preferences: SyncPreferences {
        SyncPreferences(
            sends: settings.sendsClipboard, receives: settings.receivesClipboard,
            automaticLimit: Int64(settings.automaticLimitMB) << 20
        )
    }

    /// 引擎要读钥匙串，可能弹出授权框，所以放在后台打开。
    private func withEngine(_ action: @escaping @MainActor (SyncEngine) -> Void) {
        if let engine { return action(engine) }
        Task {
            do {
                let opening = opening ?? Self.open(preferences)
                self.opening = opening
                let engine = try await opening.value
                if self.engine == nil {
                    self.engine = engine
                    failure = nil
                    listen(to: engine)
                }
                action(engine)
            } catch {
                opening = nil
                failure = error.localizedDescription
                DiagnosticLogger.error(.sync, "engine unavailable: \(error.localizedDescription)")
            }
        }
    }

    private static func open(_ preferences: SyncPreferences) -> Task<SyncEngine, Error> {
        var secrets: SyncSecretStore = SyncKeychainStore()
        #if PASTEPLUS_DEBUG_TOOLS
        if DebugDataDirectory.isIsolated {
            secrets = SyncDebugSecretStore(file: directory.appendingPathComponent("debug-secrets.json"))
        }
        #endif
        var configuration = SyncEngine.Configuration(
            directory: directory, secrets: secrets, deviceName: computerName, host: hostID, preferences: preferences
        )
        configuration.log = { DiagnosticLogger.info(.sync, $0) }
        configuration.filesToKeep = { await shared.appState?.favoriteFiles() }
        configuration.isOnClipboard = { await shared.holds($0) }
        #if PASTEPLUS_DEBUG_TOOLS
        if DebugToolsSession.syncLoopbackOnly {
            configuration.isLoopbackOnly = true
            configuration.port = 0
        }
        #endif
        let ready = configuration
        return Task.detached(priority: .userInitiated) { try SyncEngine(configuration: ready) }
    }

    /// 「系统设置 → 通用 → 关于」里的电脑名称。
    private static var computerName: String {
        SCDynamicStoreCopyComputerName(nil, nil) as String? ?? Host.current().localizedName ?? "Mac"
    }

    /// 主板编号的哈希，用来发现这份数据是迁移助理从另一台电脑搬过来的。
    private static var hostID: String {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        defer { IOObjectRelease(service) }
        let uuid = IORegistryEntryCreateCFProperty(service, kIOPlatformUUIDKey as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String ?? "unknown"
        return SHA256.hash(data: Data("pasteplus-host|\(uuid)".utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    private func listen(to engine: SyncEngine) {
        Task { [weak self] in
            for await event in engine.events { await self?.handle(event) }
        }
    }

    // MARK: - 引擎的消息

    private func handle(_ event: SyncEvent) async {
        switch event {
        case let .status(status):
            self.status = status
            SyncDeviceDirectory.shared.update(status)
            updateActivity()
        case let .pairing(state): pairing = state
        case let .nearby(devices): nearby = devices
        case let .clip(clip): await receive(clip)
        case let .offer(offer): hud.add(offer)
        case let .offerWithdrawn(id): hud.removeOffer(id)
        case let .transfer(status):
            hud.update(status)
            follow(status)
        case let .notice(notice): show(notice)
        case let .delivery(status): OutgoingDeliveries.shared.handle(status)
        }
    }

    /// 有设备连着时不让系统把后台应用的计时器和网络放慢（App Nap），但不妨碍电脑睡眠。
    private func updateActivity() {
        let isConnected = status.devices.contains { $0.connection.isConnected || $0.connection == .connecting }
        if isConnected, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep, reason: "Realtime clipboard sync"
            )
        } else if !isConnected, let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }

    private func show(_ notice: SyncNotice) {
        switch notice {
        case let .deviceJoined(name):
            hud.show(
                L("“\(name)”加入了同步", "“\(name)” joined sync"),
                detail: L("如果不是你添加的，请在设置里移除它。", "If this wasn't you, remove it in Settings."),
                symbol: "laptopcomputer", action: .openSettings
            )
        case let .deviceLeft(name):
            hud.show(L("“\(name)”退出了同步", "“\(name)” left sync"), symbol: "laptopcomputer")
        case .anotherToolIsCarrying:
            hud.show(
                L("还有别的工具在同步剪贴板", "Another tool is also syncing the clipboard"),
                detail: L(
                    "通用剪贴板、远程桌面等和 PastePlus 同时开着时，可能用旧内容盖掉新内容，建议只留一个。",
                    "Universal Clipboard, remote desktop and similar tools can overwrite newer content. Keep only one."
                ),
                symbol: "exclamationmark.triangle"
            )
        case .sendingPaused:
            hud.show(
                L("剪贴板变化太频繁，暂停发送 1 分钟", "Too many clipboard changes; sending is paused for 1 minute"),
                symbol: "stop.circle"
            )
        case let .peerNeedsUpgrade(name):
            hud.show(
                L("“\(name)”的 PastePlus 版本不同，请更新到最新版", "“\(name)” runs a different PastePlus version. Please update."),
                symbol: "square.and.arrow.down"
            )
        }
    }

    // MARK: - 发出本机的复制

    /// 是否要把本机的复制告诉引擎。关闭了「发送」时也要告诉，引擎靠它判断先后。
    var tracksClipboard: Bool { status.isRunning && !status.devices.isEmpty }

    /// 有设备正等着接收。
    var isLive: Bool {
        status.isRunning && settings.sendsClipboard && status.devices.contains { $0.connection.isConnected }
    }

    #if PASTEPLUS_DEBUG_TOOLS
    /// 自动测试时没有人动键盘鼠标，由测试脚本说明人在做什么。
    var debugPresence: SyncPresence?
    #endif

    /// - Returns: 内容其实是别的设备复制、被其他工具搬到这里来的话，是在那台设备上的来源。
    func share(
        _ content: SyncClipContent, changeCount: Int, presence: SyncPresence, source: ClipboardSource
    ) -> Task<ClipboardSource?, Never>? {
        guard let engine else { return nil }
        let capturedAt = SyncClock.now
        shareNumber += 1
        let (number, previous) = (shareNumber, sharing)
        let preparing = Task.detached(priority: .userInitiated) {
            try SyncLocalClip.prepare(
                ClipboardSyncContent.prepared(content), presence: presence, capturedAt: capturedAt,
                application: source.applicationName, applicationID: source.applicationBundleIdentifier
            )
        }
        let task = Task<ClipboardSource?, Never> {
            let clip: SyncLocalClip?
            do {
                clip = try await preparing.value
            } catch {
                explain(error)
                return nil
            }
            _ = await Self.settle(previous)
            // 前面的等不及了先走：等它终于准备好，已经不是最新的，不再发。
            guard let clip, number > publishedNumber else { return nil }
            publishedNumber = number
            current = Current(
                fingerprint: clip.fingerprint, changeCount: changeCount, isFormatted: content.html != nil || content.rtf != nil
            )
            let publication = await engine.publish(clip)
            if publication.isSent {
                for device in status.devices where device.connection.isConnected { pulses.send(SyncPulse(deviceID: device.id, isOutgoing: true)) }
            }
            return publication.origin?.source
        }
        sharing = task
        return task
    }

    /// 剪贴板上现在是不是这份内容。
    private func holds(_ fingerprint: String) async -> Bool {
        let clipboard = ClipboardCoordinator.shared
        clipboard.checkNow()
        _ = await Self.settle(sharing)
        if let current, current.changeCount == clipboard.pasteboard.changeCount { return current.fingerprint == fingerprint }
        guard let content = clipboard.unsharedContent else { return false }
        return await Task.detached(priority: .userInitiated) {
            let clip = try? SyncLocalClip.prepare(
                ClipboardSyncContent.prepared(content), presence: .away, capturedAt: SyncClock.now, application: nil
            )
            return clip?.fingerprint == fingerprint
        }.value
    }

    private func explain(_ error: Error) {
        guard isLive else { return }
        let detail = switch error as? SyncError {
        case .tooLarge: L("一次最多同步 2000 个文件和文件夹。", "Up to 2,000 files and folders can be synced at once.")
        default: L("文件读不出来，可能没有访问权限。", "The files can't be read. Check access permissions.")
        }
        hud.show(L("这次复制没有发给其他设备", "This copy wasn't sent to your other devices"), detail: detail, symbol: "exclamationmark.triangle")
    }

    /// 等前面的处理完，但最多等一秒：读文件时系统可能弹出授权框，没人理会时不能让后面的一直卡着。
    static func settle(_ task: Task<ClipboardSource?, Never>?) async -> ClipboardSource? {
        guard let task else { return nil }
        let waiter = Waiter()
        return await withCheckedContinuation { continuation in
            waiter.continuation = continuation
            Task { waiter.finish(await task.value) }
            Task {
                try? await Task.sleep(for: .seconds(1))
                waiter.finish(nil)
            }
        }
    }

    @MainActor
    private final class Waiter {
        var continuation: CheckedContinuation<ClipboardSource?, Never>?

        func finish(_ value: ClipboardSource?) {
            continuation?.resume(returning: value)
            continuation = nil
        }
    }

    // MARK: - 发给指定的设备

    /// 可以指定发送的设备，能收到的排在前面。没有加入同步，或者关掉了同步时是空的，界面上也就没有任何入口。
    var deliveryTargets: [SyncDeviceStatus] {
        guard status.isRunning else { return [] }
        return status.devices.filter(\.takesDeliveries) + status.devices.filter { !$0.takesDeliveries }
    }

    /// 把历史里的内容发给一台设备。先发旧的，最后到的、能直接粘贴的就是最新的一条。
    @discardableResult
    func send(_ records: [ClipboardRecord], to device: String) -> OutgoingDelivery {
        let records = records.stableSorted { $0.createdAt < $1.createdAt }
        let delivery = OutgoingDelivery(records, to: device)
        OutgoingDeliveries.shared.add(delivery)
        Task {
            for record in records {
                // 图片要先读进内存，一次只准备几份。
                while delivery.isBusy { try? await Task.sleep(for: .milliseconds(60)) }
                guard let token = delivery.token(for: record.id), delivery.unfinishedTokens.contains(token) else { continue }
                do {
                    guard let engine else { throw SyncError.closed }
                    let clip = try await Task.detached(priority: .userInitiated) {
                        try SyncLocalClip.prepare(
                            ClipboardSyncContent.prepared(ClipboardSyncContent.outgoing(record)), presence: .acting, capturedAt: SyncClock.now,
                            application: record.sourceApplicationName, applicationID: record.sourceApplicationBundleIdentifier
                        )
                    }.value
                    guard delivery.unfinishedTokens.contains(token) else { continue }
                    guard let clip else { throw SyncError.sourceUnavailable }
                    delivery.markStarted(token)
                    engine.deliver(clip, to: device, as: token)
                    pulses.send(SyncPulse(deviceID: device, isOutgoing: true))
                } catch {
                    OutgoingDeliveries.shared.fail(token, error)
                }
            }
        }
        return delivery
    }

    func cancel(_ delivery: OutgoingDelivery) {
        for token in delivery.unfinishedTokens {
            engine?.cancelDelivery(token)
            // 还没交给引擎的，由这里收尾。
            OutgoingDeliveries.shared.cancel(token)
        }
    }

    // MARK: - 收到其他设备的复制

    private func receive(_ clip: SyncIncomingClip) async {
        guard let engine else { return }
        pulse(from: clip.origin.deviceID)
        let isReady = await write(clip, from: engine)
        hud.didReceive(clip, isOnClipboard: isReady)
        if clip.isDirect { hud.announce(clip, isOnClipboard: isReady) }
        record(clip)
    }

    /// - Returns: 现在能不能直接粘贴。已经有更新的复制时不写。
    private func write(_ clip: SyncIncomingClip, from engine: SyncEngine) async -> Bool {
        let clipboard = ClipboardCoordinator.shared
        var deadline = SyncClock.now + 3
        while SyncClock.now < deadline {
            // 本机刚刚也有复制、还没轮到处理的，先处理完，再比较哪一份更新。
            clipboard.checkNow()
            _ = await Self.settle(sharing)
            let number = shareNumber
            guard await engine.isCurrent(clip.id) else { return false }
            if clipboard.isAboutToPaste {
                // 正从历史粘贴：这时换掉内容，粘贴出去的就不是用户选的那条。
                deadline = SyncClock.now + 3
            } else if shareNumber == number, !clipboard.hasUnseenChange, write(clip) {
                return true
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        DiagnosticLogger.warn(.sync, "clipboard write failed")
        return false
    }

    private func write(_ clip: SyncIncomingClip) -> Bool {
        let clipboard = ClipboardCoordinator.shared
        let isFormatted = clip.content.html != nil || clip.content.rtf != nil
        // 已经是同一份内容就不动它，免得惊动其他盯着剪贴板的工具。
        if let current, current.fingerprint == clip.fingerprint, current.changeCount == clipboard.pasteboard.changeCount,
           current.isFormatted || !isFormatted {
            return true
        }
        guard let changeCount = clipboard.writeFromOtherDevice(ClipboardSyncContent.pasteboardItems(for: clip.content)) else { return false }
        current = Current(fingerprint: clip.fingerprint, changeCount: changeCount, isFormatted: isFormatted)
        return true
    }

    /// 记进本机历史，来源是那台设备和当时在用的应用。一条一条来，不和本机的复制抢位置。
    private func record(_ clip: SyncIncomingClip) {
        // 有人指定发到这里来的，暂停记录时也要记下，不然找不到。
        guard let appState, clip.isDirect || !appState.settings.isMonitoringPaused,
              let payload = ClipboardSyncContent.payload(for: clip.content) else {
            return forget(clip.id)
        }
        let transfer = incoming[clip.id]
        transfer?.hasArrived = true
        let previous = recording
        recording = Task {
            await previous?.value
            let saved = await appState.insertClipboardPayload(payload, source: clip.origin.source, replacing: transfer?.item)
            guard transfer != nil else { return }
            Task {
                // 下拉面板稍后才读到这条记录，占位的卡片多留一会儿，中间不出现空档。
                if saved != nil { try? await Task.sleep(for: .seconds(1)) }
                forget(clip.id)
            }
        }
    }

    // MARK: - 还没传完的内容

    /// 一开始传就在历史里放一张锁着的卡片，传完后原地换成真正的记录。
    private func follow(_ status: SyncTransferStatus) {
        switch status.phase {
        case .running, .waiting:
            if status.phase == .running { pulse(from: status.origin.deviceID) }
            if let transfer = incoming[status.id] {
                transfer.status = status
                return
            }
            guard let appState, status.isDirect || !appState.settings.isMonitoringPaused else { return }
            let transfer = IncomingTransfer(status)
            incoming[status.id] = transfer
            Task {
                // 一眨眼就传完的不占位，免得闪一下。
                try? await Task.sleep(for: .milliseconds(300))
                if incoming[status.id] === transfer, !transfer.hasArrived { appState.incomingItems.append(transfer.item) }
            }
        case .finished: break
        case .cancelled, .failed: forget(status.id)
        }
    }

    /// 大内容传着的时候进度一秒报告好几次，点隔一会儿走一趟就够了。
    private func pulse(from device: String) {
        let now = SyncClock.now
        guard now - (lastPulses[device] ?? 0) > 0.9 else { return }
        lastPulses[device] = now
        pulses.send(SyncPulse(deviceID: device, isOutgoing: false))
    }

    private func forget(_ id: SyncTimestamp) {
        guard let transfer = incoming.removeValue(forKey: id) else { return }
        appState?.incomingItems.removeAll { $0.id == transfer.item.id }
    }

    func transfer(of item: IncomingHistoryItem) -> IncomingTransfer? { incoming.values.first { $0.item.id == item.id } }

    func cancelTransfer(of item: IncomingHistoryItem) {
        if let id = transfer(of: item)?.status.id { engine?.cancelTransfer(id) }
    }

    // MARK: - 设置页

    var recoveryCode: String? { engine?.recoveryCode }

    var receivedDirectory: URL? { engine?.receivedDirectory }

    func createSpace() {
        turnOn()
        withEngine { $0.createSpace() }
    }

    /// - Parameter address: 不在同一局域网时，另一台设备的地址。
    func joinSpace(recoveryCode: String, address: SyncEndpoint?) throws {
        _ = try SyncSpaceKey(recoveryCode: recoveryCode)
        turnOn()
        withEngine { engine in
            try? engine.joinSpace(recoveryCode: recoveryCode)
            if let address { engine.connect(to: address) }
        }
    }

    private func turnOn() {
        if !settings.isEnabled { appState?.updateSettings { $0.sync.isEnabled = true } }
    }

    func leaveSpace() { engine?.leaveSpace() }

    func connect(to endpoint: SyncEndpoint) { engine?.connect(to: endpoint) }

    func rename(device id: String, to name: String) { engine?.rename(device: id, to: name) }

    func setColor(_ color: Int, of id: String) { engine?.setColor(color, of: id) }

    func watchConnections(_ isWatched: Bool) { engine?.watchConnections(isWatched) }

    func remove(device id: String) { engine?.remove(device: id) }

    func openPairingWindow() { engine?.openPairingWindow() }

    func cancelPairing() { engine?.cancelPairing() }

    func confirmPairing(matches: Bool) { engine?.confirmPairing(matches: matches) }

    func browseForNearbyDevices(_ enabled: Bool) {
        if !enabled, engine == nil { return }
        withEngine { $0.browseForNearbyDevices(enabled) }
    }

    func pair(withNearby id: String) {
        turnOn()
        withEngine { $0.pair(withNearby: id) }
    }

    func pair(at endpoint: SyncEndpoint) {
        turnOn()
        withEngine { $0.pair(at: endpoint) }
    }
}
