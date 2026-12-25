import Foundation
import Network

/// 实时剪贴板的引擎：管理名单、连接、配对和传输。界面层只调用这里的公开方法，并读取 `events`。
///
/// 全部状态都只在 `queue` 上读写，网络回调也投递到这条队列，所以不需要锁，也没有先后不定的问题。
/// 读写文件和大块加解密放在 `files` 队列，不会堵住小消息。
public final class SyncEngine: @unchecked Sendable {
    public struct Configuration: Sendable {
        /// 状态文件和收到的文件放在这里。
        public var directory: URL
        public var secrets: SyncSecretStore
        public var deviceName: String
        /// 用来识别「数据是从另一台电脑迁移过来的」，例如主板编号的哈希。
        public var host: String
        public var preferences: SyncPreferences
        /// 诊断日志。只写发生了什么和设备编号，不写内容、名字和密钥。
        public var log: @Sendable (String) -> Void = { _ in }
        /// 清理收到的文件之前问一声：哪些还要留着，例如收藏了的。暂时说不准就返回 nil。
        public var filesToKeep: @Sendable () async -> [URL]? = { [] }
        /// 接收之前问一声：剪贴板上是不是已经有这份内容了。参数是内容指纹。
        public var isOnClipboard: @Sendable (String) async -> Bool = { _ in false }

        package var port: UInt16 = SyncProtocol.defaultPort
        package var timing = Timing()
        /// 只在测试里打开：全部走本机回环，不监听真实网卡，也不广播。
        package var isLoopbackOnly = false
        /// 只在测试里关闭：不告诉其他设备自己的地址，让它们只能走指定的线路。
        package var sharesAddresses = true
        /// 只在测试里指定：多大以内的内容随事件一起发。平时看线路决定。
        package var inlineBudget: Int?

        public init(directory: URL, secrets: SyncSecretStore, deviceName: String, host: String, preferences: SyncPreferences = .init()) {
            self.directory = directory
            self.secrets = secrets
            self.deviceName = deviceName
            self.host = host
            self.preferences = preferences
        }
    }

    package struct Timing: Sendable {
        package var heartbeat: TimeInterval = 20
        /// 问过对方以后，最多等多久。走组网工具的中转时，丢几个包就会晚好几秒。
        package var probe: TimeInterval = 15
        /// 等了这么久还没有回音，就先另拨一条备用，旧的继续等。
        package var doubt: TimeInterval = 3
        package var handshake: TimeInterval = 15
        package var dialStagger: TimeInterval = 0.15
        package var housekeeping: TimeInterval = 5
        /// 断开不久的设备重试得勤一些，之后逐步放慢。
        package var retry: [(within: TimeInterval, delay: TimeInterval)] = [(20, 1.5), (120, 5), (600, 15), (.infinity, 60)]
        /// 断开以后这么久还没连回来，就不再说「正在连接」，改说「离线」。
        package var reconnecting: TimeInterval = 20
        /// 用户正看着设备列表时，隔多久问一次对方还在不在。
        package var watchedHeartbeat: TimeInterval = 5
        package var bulkIdle: TimeInterval = 60
        /// 等专门传大内容的连接，最多等多久。
        package var bulkPatience: TimeInterval = 5
        /// 传到一半对方离线了，最多等它多久。
        package var transferPatience: TimeInterval = SyncEngine.contentLifetime
        package var pairingWindow: TimeInterval = 300
        package var receivedFiles: TimeInterval = 7 * 24 * 3600
    }

    /// 断线期间的复制，超过这个时间就不再补写。
    static let catchUpWindow: TimeInterval = 600
    /// 复制过的文件，其他设备在这段时间里随时可以来取。
    package static let contentLifetime: TimeInterval = 24 * 3600

    public let events: AsyncStream<SyncEvent>
    let emitter: AsyncStream<SyncEvent>.Continuation
    let queue = DispatchQueue(label: "local.pasteplus.sync", qos: .userInitiated)
    let files = DispatchQueue(label: "local.pasteplus.sync.files", qos: .userInitiated)
    let configuration: Configuration
    let instance = Data.syncRandom(8).syncHex

    var vault: SyncVault
    var policy: SyncRelayPolicy
    var preferences: SyncPreferences
    var isRunning = false
    /// 用户正看着设备列表，状态要更及时。
    private var isWatched = false
    var peers: [String: SyncPeer] = [:]
    var links: [Int: SyncLink] = [:]
    /// 用户手动输入、还不知道对应哪台设备的地址。
    var manualEndpoints: [SyncEndpoint] = []
    var issues: [SyncIssue] = []
    /// 其他设备可以用来连接本机的地址，以及它们最近一次变化的时间。
    var ownEndpoints: [SyncEndpoint] = []
    private var ownEndpointsAt: Int64 = 0
    var pairing = SyncPairingContext()
    var outgoing = SyncOutgoingStore()
    var transfers: [SyncTimestamp: SyncTransfer] = [:]
    var offers: [SyncTimestamp: SyncPendingOffer] = [:]
    /// 指定发给某一台设备、还没有结果的内容。
    var deliveries: [SyncTimestamp: SyncDelivery] = [:]
    /// 别的设备指定发来的内容最后怎么样了。对方没听到时会再问。
    var directOutcomes: [SyncDirectReport] = []
    /// 当前内容如果是其他设备复制的，这里记着是哪一次。
    var currentArrival: SyncClipEvent?
    /// 本机剪贴板上最近一次出现的内容。文件不记：别的工具搬来的可能只是个空壳。
    var lastLocal: SyncLocalClip?
    /// 收到的复制一份一份来，不打乱先后。
    var checking: Task<Void, Never>?
    lazy var transport = SyncTransport(engine: self)

    private var nextLinkNumber = 0
    private var housekeeping: DispatchSourceTimer?
    private var pendingSave: DispatchWorkItem?
    private var hasFailedToSave = false
    private var lastStatus: SyncStatus?
    private var lastCarrierNotice: TimeInterval?
    private var lastCarrierSighting: TimeInterval?
    var lastCleaning = SyncClock.now

    public init(configuration: Configuration) throws {
        self.configuration = configuration
        preferences = configuration.preferences
        vault = try SyncVault(
            directory: configuration.directory, secrets: configuration.secrets,
            name: configuration.deviceName, host: configuration.host, now: SyncClock.wallMillis
        )
        policy = SyncRelayPolicy(device: vault.identity.id, latest: vault.state.latest, seen: vault.state.seen)
        (events, emitter) = AsyncStream.makeStream(of: SyncEvent.self, bufferingPolicy: .unbounded)
        // 还没有启动（用户关着同步）时，设置页也要能看到名单。
        queue.async { self.emitStatus() }
    }

    // MARK: - 公开方法

    /// 开始监听和拨号。没有加入同步空间时什么也不做。
    public func start() {
        queue.async { self.startNetwork() }
    }

    /// 停止全部网络活动，保留名单和钥匙。等状态写完才返回，可以在退出应用时调用。
    public func stop() {
        queue.sync {
            stopNetwork(telling: .stopped)
            saveNow()
        }
    }

    public func update(preferences: SyncPreferences) {
        queue.async {
            let isNews = self.preferences.receives != preferences.receives
            self.preferences = preferences
            if isNews { self.broadcastInfo() }
        }
    }

    /// 在这台设备上新建同步空间。
    public func createSpace() {
        queue.async {
            guard !self.vault.isConfigured else { return }
            self.join(SyncSpaceKey(), epoch: 1)
        }
    }

    /// 用恢复码加入。不在同一局域网时，还要用 `connect(to:)` 给出另一台设备的地址。
    public func joinSpace(recoveryCode: String) throws {
        let key = try SyncSpaceKey(recoveryCode: recoveryCode)
        queue.async {
            guard !self.vault.isConfigured else { return }
            self.join(key, epoch: 0)
        }
    }

    public var recoveryCode: String? {
        queue.sync { vault.space?.recoveryCode }
    }

    /// 退出同步空间，忘掉名单和钥匙。其他设备之间的同步不受影响。
    public func leaveSpace() {
        queue.async { self.forgetSpace(telling: .left) }
    }

    /// 手动添加地址，例如 Tailscale 地址。已知设备会连得更快，未知设备要已经在同一个空间里。
    public func connect(to endpoint: SyncEndpoint) {
        queue.async {
            self.manualEndpoints.removeAll { $0 == endpoint }
            self.manualEndpoints.append(endpoint)
            self.dialManualEndpoints()
        }
    }

    public func rename(device id: String, to name: String) {
        let name = Self.cleanName(name)
        guard !name.isEmpty else { return }
        edit(id) { ($0.name, $0.renamedAt) = (name, SyncClock.wallMillis) }
    }

    /// 给设备换一种颜色，所有设备上都跟着变。
    public func setColor(_ color: Int, of id: String) {
        edit(id) { ($0.color, $0.coloredAt) = (color, SyncClock.wallMillis) }
    }

    private func edit(_ id: String, _ change: @escaping @Sendable (inout SyncDeviceRecord) -> Void) {
        queue.async {
            if id == self.vault.identity.id {
                var own = self.selfRecord
                change(&own)
                self.vault.state.describeItself(as: own)
            } else if let index = self.vault.state.devices.firstIndex(where: { $0.id == id }) {
                change(&self.vault.state.devices[index])
            }
            self.saveSoon()
            self.broadcastInfo()
            self.transport.refreshAdvertisement()
            self.emitStatus()
        }
    }

    /// 设备列表正显示在屏幕上：马上问一遍各台设备还在不在，不在的试着连一次，之后也问得更勤。
    public func watchConnections(_ isWatched: Bool) {
        queue.async {
            guard self.isWatched != isWatched else { return }
            self.isWatched = isWatched
            guard isWatched, self.isRunning else { return }
            for device in self.vault.state.devices {
                let peer = self.peer(device.id)
                if let main = peer.main { self.probe(main, of: peer) } else { self.dial(device.id) }
            }
            self.dialManualEndpoints()
        }
    }

    /// 移除设备并更换空间密钥。恢复码会随之改变。
    public func remove(device id: String) {
        queue.async { self.rotateKey(removing: id) }
    }

    /// 系统刚唤醒，或者用户想立即重连。
    public func refreshConnections() {
        queue.async { self.reconnect() }
    }

    // MARK: - 空间

    func join(_ key: SyncSpaceKey, epoch: Int, devices: [SyncDeviceRecord] = [], removed: [String] = []) {
        let now = SyncClock.wallMillis
        vault.state.joinedAt = now
        vault.state.devices = devices.filter { $0.id != vault.identity.id }
        vault.state.removed = removed
        issues.removeAll { $0 == .removed || $0 == .outdatedCode }
        vault.adopt(key, epoch: epoch, now: now)
        saveNow()
        isRunning ? transport.refreshAdvertisement() : startNetwork()
        dialEveryone()
        emitStatus()
    }

    func forgetSpace(telling reason: SyncRejection?) {
        stopNetwork(telling: reason)
        vault.forget()
        policy = SyncRelayPolicy(device: vault.identity.id, latest: vault.state.latest)
        manualEndpoints = []
        outgoing = SyncOutgoingStore()
        (currentArrival, lastLocal) = (nil, nil)
        issues.removeAll { $0 != .removed && $0 != .outdatedCode }
        saveNow()
        emitStatus()
    }

    func rotateKey(removing removedID: String?) {
        guard vault.isConfigured else { return }
        log("changing key after epoch \(vault.state.epoch), removing \(removedID ?? "nobody")")
        if let removedID { drop(device: removedID) }
        vault.adopt(SyncSpaceKey(), epoch: vault.state.epoch + 1, now: SyncClock.wallMillis)
        saveNow()
        for peer in peers.values { if let link = peer.main { sendRekey(on: link) } }
        transport.refreshAdvertisement()
        dialEveryone()
        emitStatus()
    }

    // MARK: - 名单

    var selfRecord: SyncDeviceRecord {
        SyncDeviceRecord(
            id: vault.identity.id, name: vault.state.name, renamedAt: vault.state.renamedAt, platform: .mac,
            publicKey: vault.identity.publicKey, addedAt: vault.state.joinedAt, addresses: ownEndpoints, addressesAt: ownEndpointsAt,
            color: vault.state.color, coloredAt: vault.state.coloredAt
        )
    }

    /// 端口就绪或网络变化后调用。返回地址有没有变。
    @discardableResult
    func refreshOwnEndpoints() -> Bool {
        let hosts = !configuration.sharesAddresses ? [] : configuration.isLoopbackOnly ? ["127.0.0.1"] : SyncAddress.localAddresses()
        let endpoints = transport.port.map { port in hosts.map { SyncEndpoint(host: $0, port: port) } } ?? []
        guard endpoints != ownEndpoints else { return false }
        (ownEndpoints, ownEndpointsAt) = (endpoints, SyncClock.wallMillis)
        broadcastInfo()
        return true
    }

    func record(_ id: String) -> SyncDeviceRecord? { vault.state.devices.first { $0.id == id } }

    func name(of id: String) -> String { record(id)?.name ?? L10n.unknownDevice }

    private var colors: [String: Int] { SyncDeviceColor.assign(to: [selfRecord] + vault.state.devices) }

    private func connection(to id: String) -> SyncDeviceStatus.Connection {
        guard isRunning, let peer = peers[id] else { return .offline }
        let timing = configuration.timing
        if let main = peer.main {
            // 问它没有回音，还不能算断线，但也别说还连着。线路慢时晚几秒很正常，所以多等一会儿再改口。
            let isInDoubt = main.hasBeenSilent(for: timing.doubt * 2) && !peer.isTransferring(within: timing.probe)
            return isInDoubt ? .connecting : SyncAddress.route(to: main.remoteHost ?? "")
        }
        if peer.saidGoodbye { return .stopped }
        return SyncClock.now - peer.lostAt < timing.reconnecting ? .connecting : .offline
    }

    func peer(_ id: String) -> SyncPeer {
        if let peer = peers[id] { return peer }
        let peer = SyncPeer(id: id)
        peers[id] = peer
        return peer
    }

    /// 合并对方手里的名单。有变化就转告其他设备，没有变化就到此为止，所以不会来回传。
    func merge(devices: [SyncDeviceRecord], removed: [String], from peerID: String) {
        var joined: [String] = []
        var hasChanged = false
        for record in devices.prefix(64) where record.isValid {
            if record.id == vault.identity.id {
                // 在另一台设备上给本机改了名、换了颜色。
                let before = selfRecord
                var own = before
                _ = own.merge(record)
                vault.state.describeItself(as: own)
                if (own.name, own.color) != (before.name, before.color) { hasChanged = true }
            } else if let index = vault.state.devices.firstIndex(where: { $0.id == record.id }) {
                if vault.state.devices[index].merge(record) { hasChanged = true }
            } else if !vault.state.removed.contains(record.id) {
                vault.state.devices.append(record)
                hasChanged = true
                if record.addedAt > vault.state.joinedAt { joined.append(record.name) }
                scheduleDial(record.id, after: 0)
            }
        }
        for id in removed.prefix(256) where id != peerID && id != vault.identity.id && !vault.state.removed.contains(id) {
            drop(device: id)
            hasChanged = true
        }
        if let settled = SyncDeviceColor.settle(selfRecord, among: vault.state.devices) {
            vault.state.describeItself(as: settled)
            hasChanged = true
        }
        for name in joined { emitter.yield(.notice(.deviceJoined(name: name))) }
        guard hasChanged else { return }
        broadcastInfo(except: peerID)
        saveSoon()
        emitStatus()
    }

    /// 从名单里去掉一台设备。它还连着的话，告诉它一声。
    func drop(device id: String) {
        if !vault.state.removed.contains(id) { vault.state.removed.append(id) }
        vault.state.devices.removeAll { $0.id == id }
        vault.state.reachable[id] = nil
        vault.state.lastSeen[id] = nil
        if let link = peers[id]?.main { reject(link, .removed) }
        peers[id]?.close()
        peers[id] = nil
        for transfer in Array(transfers.values) where transfer.peerID == id { cancel(transfer) }
        failDeliveries(to: id)
        for (offer, pending) in offers where pending.peerID == id { withdrawOffer(offer) }
    }

    // MARK: - 存盘与状态

    func saveSoon(after delay: TimeInterval = 1) {
        guard pendingSave == nil else { return }
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        pendingSave = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        vault.state.latest = policy.latest
        vault.state.seen = policy.remembered
        do {
            try vault.save()
            hasFailedToSave = false
            set(.cannotSave, active: false)
        } catch {
            // 内存里的仍然有效，这次运行期间照常同步。隔一会儿再试，直到存进去为止。
            // 第一次不行多半只是文件一时被占用，第二次还不行才告诉用户。
            if !hasFailedToSave { log("cannot save: \(error.localizedDescription)") }
            set(.cannotSave, active: hasFailedToSave)
            hasFailedToSave = true
            saveSoon(after: configuration.timing.housekeeping)
        }
    }

    func emitStatus() {
        var status = SyncStatus()
        status.isConfigured = vault.isConfigured
        status.isRunning = isRunning
        status.isLookingForDevices = vault.isConfigured && vault.state.epoch == 0
        status.deviceID = vault.identity.id
        status.deviceName = vault.state.name
        let colors = colors
        status.deviceColor = colors[vault.identity.id] ?? 0
        status.issues = issues
        status.port = transport.port
        status.addresses = ownEndpoints.map(\.host)
        status.devices = vault.state.devices.map { record in
            SyncDeviceStatus(
                id: record.id, name: record.name, color: colors[record.id] ?? 0, platform: record.platform,
                connection: connection(to: record.id),
                lastSeen: vault.state.lastSeen[record.id].map { Date(timeIntervalSince1970: Double($0) / 1000) },
                direct: peers[record.id]?.direct ?? .unknown
            )
        }
        guard status != lastStatus else { return }
        lastStatus = status
        emitter.yield(.status(status))
    }

    func set(_ issue: SyncIssue, active: Bool) {
        let wasActive = issues.contains(issue)
        guard wasActive != active else { return }
        if active { issues.append(issue) } else { issues.removeAll { $0 == issue } }
        emitStatus()
    }

    /// 同一个提示一小时最多出现一次。
    func noticeCarrier() {
        let now = SyncClock.now
        defer { lastCarrierSighting = now }
        // 只见到一次多半是误会：用户也可能把刚才的内容又复制了一遍。
        guard let lastCarrierSighting, now - lastCarrierSighting < 600 else { return }
        if let lastCarrierNotice, now - lastCarrierNotice < 3600 { return }
        lastCarrierNotice = now
        emitter.yield(.notice(.anotherToolIsCarrying))
    }

    // MARK: - 启停

    private func startNetwork() {
        guard vault.isConfigured, !isRunning else { return emitStatus() }
        isRunning = true
        transport.start()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + configuration.timing.housekeeping, repeating: configuration.timing.housekeeping, leeway: .seconds(1))
        timer.setEventHandler { [weak self] in self?.keepHouse() }
        timer.resume()
        housekeeping = timer
        discardUnfinishedFiles()
        cleanReceivedFiles()
        dialEveryone()
        emitStatus()
    }

    private func stopNetwork(telling reason: SyncRejection?) {
        closePairing()
        guard isRunning else { return }
        isRunning = false
        housekeeping?.cancel()
        housekeeping = nil
        for transfer in Array(transfers.values) { cancel(transfer) }
        cancelDeliveries()
        for id in Array(offers.keys) { withdrawOffer(id) }
        for peer in peers.values {
            if let reason, let link = peer.main { reject(link, reason) }
            peer.close()
        }
        peers = [:]
        for link in Array(links.values) where !link.isClosed { link.closeAfterSending() }
        transport.stop()
        emitStatus()
    }

    /// 测试用：现在还开着的连接数。
    package var openLinkCount: Int { queue.sync { links.values.count { !$0.isClosed } } }

    func makeLinkNumber() -> Int {
        nextLinkNumber += 1
        return nextLinkNumber
    }

    private func keepHouse() {
        let now = SyncClock.now
        let heartbeat = isWatched ? min(configuration.timing.watchedHeartbeat, configuration.timing.heartbeat) : configuration.timing.heartbeat
        for peer in peers.values {
            for link in peer.bulk + [peer.main].compactMap(\.self) {
                let idle = now - link.lastReceived
                if link.purpose == .bulk, link.isInitiator, !isBusy(link), idle > configuration.timing.bulkIdle {
                    link.close()
                } else if idle >= heartbeat, link.purpose == .main || isBusy(link) {
                    probe(link, of: peer)
                }
            }
            let timing = configuration.timing
            if peer.main?.hasBeenSilent(for: timing.doubt) == true, !peer.isTransferring(within: timing.probe) { dial(peer.id) }
        }
        // 一直没有数据进来时，也要让界面上的速度跟着降下来。
        for transfer in transfers.values where transfer.status.phase == .running && transfer.draft.transferSize > 0 { report(transfer, .running) }
        // 用恢复码加入后还没找到任何设备：附近有的话隔一会儿再试一次。
        if vault.state.devices.isEmpty { transport.evaluateServices() }
        expireOutgoing(now: now)
        if now - lastCleaning > 3600 { cleanReceivedFiles() }
        // 「正在连接」和「离线」的分界只看过了多久，没有别的事情会来提醒。
        emitStatus()
    }

    /// 传大内容的连接上一直有数据时，不因为传消息的连接安静就当成离线。反过来不行：内容卡住了要换一条接着传。
    /// 中转线路挤满时，两次收到数据可能隔十几秒，所以多看一段时间。
    func probe(_ link: SyncLink, of peer: SyncPeer) {
        let patience = configuration.timing.probe
        link.probe(timeout: patience) { [weak peer, weak link] in
            peer?.main === link && peer?.isTransferring(within: patience * 2) == true
        }
    }

    func log(_ text: String) { configuration.log(text) }

    static func cleanName(_ name: String) -> String {
        let cleaned = name.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        return String(String(String.UnicodeScalarView(cleaned)).trimmingCharacters(in: .whitespaces).prefix(40))
    }
}

enum L10n {
    /// 名单里一定有名字，这里只是兜底。
    static let unknownDevice = "PastePlus"
}

/// 一台其他设备的连接状况。
/// 和 `SyncLink` 一样，只在引擎的串行队列上使用。
final class SyncPeer: @unchecked Sendable {
    let id: String
    /// 传消息的连接，最多一条。
    var main: SyncLink?
    /// 专门传大内容的连接。
    var bulk: [SyncLink] = []
    var attempt: SyncDialAttempt?
    var retry: DispatchWorkItem?
    var lostAt = SyncClock.now
    /// 对方主动说了要停止同步，不用急着重连。
    var saidGoodbye = false
    /// 没有连接，或者现有的连接问了还没有回音。
    var needsDial: Bool { main?.isAwaitingPong ?? true }
    var direct = SyncDeviceStatus.Direct.unknown
    /// 它断开的时候取消的，等连上再告诉它。
    var cancelled: [SyncTimestamp] = []
    /// 自动发现得到的位置，按服务名区分。
    var services: [String: NWEndpoint] = [:]

    init(id: String) {
        self.id = id
    }

    /// 传大内容的连接最近收到过数据：对方还在，传消息的连接没有回音只是因为线路太挤。
    func isTransferring(within seconds: TimeInterval) -> Bool { bulk.contains { SyncClock.now - $0.lastReceived < seconds } }

    func close() {
        attempt?.cancel()
        attempt = nil
        retry?.cancel()
        retry = nil
        let open = bulk + [main].compactMap(\.self)
        (main, bulk) = (nil, [])
        for link in open {
            link.isRegistered = false
            link.closeAfterSending()
        }
    }
}
