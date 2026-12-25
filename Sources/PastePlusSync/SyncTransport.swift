import Foundation
import Network

/// 监听端口、局域网广播与发现、网络变化。只在引擎的队列上使用。
///
/// 广播里只有每小时变化一次的标签，自己的设备才认得出；打开配对窗口时才加上设备名。
/// 发现只用来得到地址，是不是自己的设备由握手决定。
final class SyncTransport: @unchecked Sendable {
    private enum Key {
        static let version = "v", space = "s", device = "d", platform = "o", pairingName = "p"
    }

    /// dns_sd.h 里的 kDNSServiceErr_PolicyDenied：用户拒绝了「本地网络」权限。
    private static let policyDenied: Int32 = -65570

    private unowned let engine: SyncEngine
    private var queue: DispatchQueue { engine.queue }
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var monitor: NWPathMonitor?
    private var hourly: DispatchSourceTimer?
    /// 本机用过的广播名字，都是随机的，不包含设备信息。
    private var ownNames: Set<String> = []
    private var results: [String: (endpoint: NWEndpoint, text: [String: String])] = [:]
    private var lastUnknownDial: [String: TimeInterval] = [:]
    private var nearby: [SyncNearbyDevice] = []
    private var isActive = false
    private var isBrowsingForPairing = false
    private(set) var port: UInt16?

    init(engine: SyncEngine) {
        self.engine = engine
    }

    func start() {
        isActive = true
        listen(on: engine.configuration.port)
        updateBrowser()
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in self?.engine.networkDidChange(isUp: path.status == .satisfied) }
        monitor.start(queue: queue)
        self.monitor = monitor
        let timer = DispatchSource.makeTimerSource(queue: queue)
        let untilNextHour = 3600 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 3600)
        timer.schedule(deadline: .now() + untilNextHour + 1, repeating: 3600, leeway: .seconds(30))
        timer.setEventHandler { [weak self] in self?.refreshAdvertisement() }
        timer.resume()
        hourly = timer
    }

    func stop() {
        isActive = false
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
        monitor?.cancel()
        monitor = nil
        hourly?.cancel()
        hourly = nil
        port = nil
        updateBrowser()
    }

    /// 还没加入同步的设备，也要能找到正在等待配对的设备。
    func browseForPairing(_ enabled: Bool) {
        isBrowsingForPairing = enabled
        updateBrowser()
        publishNearby()
    }

    // MARK: - 监听

    private func listen(on requested: UInt16, attempt: Int = 1) {
        guard isActive else { return }
        let parameters = SyncLink.parameters()
        if engine.configuration.isLoopbackOnly { parameters.requiredInterfaceType = .loopback }
        guard let port = NWEndpoint.Port(rawValue: requested), let listener = try? NWListener(using: parameters, on: port) else {
            return engine.set(.cannotListen, active: true)
        }
        listener.newConnectionHandler = { [weak self] connection in self?.engine.accept(connection) }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            guard let self, let listener, self.listener === listener else { return }
            switch state {
            case .ready:
                self.port = listener.port?.rawValue
                self.engine.set(.cannotListen, active: false)
                self.engine.refreshOwnEndpoints()
                self.engine.emitStatus()
            case .failed:
                listener.cancel()
                self.listener = nil
                self.port = nil
                if requested != 0, attempt < 10 {
                    // 刚关掉同步又打开时，系统还没来得及收回端口，等一会儿再试。
                    self.queue.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                        guard let self, self.listener == nil else { return }
                        self.listen(on: requested, attempt: attempt + 1)
                    }
                } else if requested != 0 {
                    // 端口一直被别的程序占着，让系统分配一个。对方靠自动发现和交换地址得知新端口。
                    self.listen(on: 0)
                } else {
                    self.engine.set(.cannotListen, active: true)
                    self.queue.asyncAfter(deadline: .now() + 5) { [weak self] in
                        guard let self, self.listener == nil else { return }
                        self.listen(on: self.engine.configuration.port)
                    }
                }
            default: break
            }
        }
        self.listener = listener
        refreshAdvertisement()
        listener.start(queue: queue)
    }

    private static var hour: Int { Int(Date().timeIntervalSince1970 / 3600) }

    /// 更新广播。内容一变就换一个新名字：Windows 只通知新出现的名字，不通知内容的变化；别人也更难靠名字长期跟踪。
    func refreshAdvertisement() {
        guard let listener, !engine.configuration.isLoopbackOnly, let space = engine.vault.space else { return }
        let id = engine.vault.identity.id
        var text = [
            Key.version: "\(SyncProtocol.version)",
            Key.space: space.lanTag(hour: Self.hour),
            Key.device: space.lanTag(hour: Self.hour, device: id),
        ]
        if engine.pairing.acceptsConnections {
            // 写成十六进制：各个系统对广播里中文的处理不一样。
            text[Key.pairingName] = Data(Self.fit(engine.vault.state.name, bytes: 120).utf8).syncHex
            text[Key.platform] = SyncPlatform.mac.rawValue
        }
        if listener.service?.txtRecordObject?.dictionary != text {
            let name = "pp-" + Data.syncRandom(4).syncHex
            ownNames.insert(name)
            listener.service = .init(name: name, type: SyncProtocol.serviceType, domain: nil, txtRecord: NWTXTRecord(text))
        }
        evaluateServices()
    }

    private static func fit(_ text: String, bytes: Int) -> String {
        var text = text
        while text.utf8.count > bytes { text.removeLast() }
        return text
    }

    // MARK: - 发现

    private func updateBrowser() {
        let wanted = !engine.configuration.isLoopbackOnly && (isActive || isBrowsingForPairing)
        guard wanted else {
            browser?.stateUpdateHandler = nil
            browser?.browseResultsChangedHandler = nil
            browser?.cancel()
            browser = nil
            results = [:]
            return
        }
        guard browser == nil else { return }
        let parameters = NWParameters()
        parameters.includePeerToPeer = false
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: SyncProtocol.serviceType, domain: nil), using: parameters)
        browser.stateUpdateHandler = { [weak self, weak browser] state in
            guard let self, let browser, self.browser === browser else { return }
            switch state {
            case .ready: self.engine.set(.localNetworkDenied, active: false)
            case let .waiting(error), let .failed(error):
                if case let .dns(code) = error, code == Self.policyDenied { self.engine.set(.localNetworkDenied, active: true) }
                if case .failed = state {
                    browser.cancel()
                    self.browser = nil
                    self.queue.asyncAfter(deadline: .now() + 5) { [weak self] in self?.updateBrowser() }
                }
            default: break
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            var found: [String: (NWEndpoint, [String: String])] = [:]
            for result in results {
                guard case let .service(name, type, domain, _) = result.endpoint, !self.ownNames.contains(name),
                      case let .bonjour(record) = result.metadata
                else { continue }
                found[name] = (.service(name: name, type: type, domain: domain, interface: nil), record.dictionary)
            }
            self.results = found
            self.evaluateServices()
        }
        self.browser = browser
        browser.start(queue: queue)
    }

    /// 从广播里认出自己的设备。前后各留一小时，容忍两台电脑的时钟误差。
    func evaluateServices() {
        publishNearby()
        guard isActive, let space = engine.vault.space else { return }
        let hours = [Self.hour, Self.hour - 1, Self.hour + 1]
        let spaceTags = Set(hours.map { space.lanTag(hour: $0) })
        var tags: [String: String] = [:]
        for device in engine.vault.state.devices {
            for hour in hours { tags[space.lanTag(hour: hour, device: device.id)] = device.id }
        }
        var located: [String: [String: NWEndpoint]] = [:]
        for (name, result) in results {
            if let id = result.text[Key.device].flatMap({ tags[$0] }) {
                located[id, default: [:]][name] = result.endpoint
            } else if let tag = result.text[Key.space], spaceTags.contains(tag) {
                // 用恢复码加入的新设备，名单里还没有它。
                let now = SyncClock.now
                guard now - (lastUnknownDial[name] ?? -.infinity) > 30 else { continue }
                lastUnknownDial[name] = now
                engine.dialUnknown(service: result.endpoint)
            }
        }
        for device in engine.vault.state.devices {
            let peer = engine.peer(device.id)
            let services = located[device.id] ?? [:]
            let isNew = services.keys.contains { peer.services[$0] == nil }
            peer.services = services
            if isNew {
                peer.saidGoodbye = false
                // 正在拨的可能都是换网络之前的地址，不等它们一个个超时。
                peer.attempt?.cancel()
                peer.attempt = nil
                engine.dial(device.id)
            }
        }
    }

    private func publishNearby() {
        let found: [SyncNearbyDevice] = isBrowsingForPairing ? results.compactMap { name, result in
            guard let label = result.text[Key.pairingName].flatMap(Data.init(syncHex:)), !label.isEmpty else { return nil }
            return SyncNearbyDevice(
                id: name, name: SyncEngine.cleanName(String(decoding: label, as: UTF8.self)), platform: result.text[Key.platform].map(SyncPlatform.init(rawValue:)) ?? .mac
            )
        }.sorted { ($0.name, $0.id) < ($1.name, $1.id) } : []
        guard found != nearby else { return }
        nearby = found
        engine.emitter.yield(.nearby(found))
    }

    func endpoint(ofNearby id: String) -> NWEndpoint? { results[id]?.endpoint }
}

extension SyncEngine {
    func networkDidChange(isUp: Bool) {
        guard isRunning else { return }
        if refreshOwnEndpoints(), isUp { reconnect() }
        emitStatus()
    }
}
