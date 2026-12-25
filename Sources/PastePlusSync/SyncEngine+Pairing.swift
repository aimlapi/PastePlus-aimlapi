import Foundation
import Network

/// 配对时的消息，走不带空间密钥的加密连接。
package struct SyncPairingMessage: Codable, Equatable, Sendable {
    package enum Step: String, Codable, Sendable {
        /// 加入方 → 主人：随机数的承诺值。
        case offer
        /// 主人 → 加入方：随机数。
        case nonce
        /// 加入方 → 主人：公开随机数，此后两边各自算出 6 位数字。
        case reveal
        /// 加入方的用户确认数字一致，附上自己的名片。
        case confirm
        /// 两边都确认后，主人交出空间密钥。
        case welcome
        case done
        case cancel
    }

    package var step: Step
    package var name: String?
    package var platform: SyncPlatform?
    package var value: Data?
    package var device: SyncDeviceRecord?
    package var space: SyncRekey?

    package init(
        step: Step, name: String? = nil, platform: SyncPlatform? = nil, value: Data? = nil, device: SyncDeviceRecord? = nil, space: SyncRekey? = nil
    ) {
        self.step = step
        self.name = name
        self.platform = platform
        self.value = value
        self.device = device
        self.space = space
    }

    enum CodingKeys: String, CodingKey {
        case step, name, platform = "os", value, device, space
    }
}

/// 只在引擎的队列上使用。
final class SyncPairingSession: @unchecked Sendable {
    let link: SyncLink
    let isHost: Bool
    let nonce = Data.syncRandom(32)
    fileprivate var commitment: Data?
    fileprivate var peerName = ""
    fileprivate var peerPlatform = SyncPlatform.mac
    fileprivate var digits: String?
    fileprivate var isConfirmed = false
    fileprivate var peerRecord: SyncDeviceRecord?
    fileprivate var sentWelcome = false

    init(link: SyncLink, isHost: Bool) {
        self.link = link
        self.isHost = isHost
    }
}

struct SyncPairingContext {
    fileprivate(set) var windowUntil: Date?
    fileprivate(set) var session: SyncPairingSession?
    fileprivate var attempt: SyncLink?
    fileprivate var failures: [TimeInterval] = []

    /// 只在窗口打开、且没有别的设备正在配对时才接受。
    var acceptsConnections: Bool { session == nil && (windowUntil.map { $0 > Date() } ?? false) }
}

extension SyncEngine {
    private static let maximumFailures = 5
    private static let failureWindow: TimeInterval = 600
    private static let verificationTimeout: TimeInterval = 120

    // MARK: - 公开方法

    /// 打开「添加设备」窗口，等另一台设备来连。
    public func openPairingWindow() {
        queue.async { [self] in
            guard isRunning, vault.isConfigured, pairing.session == nil else { return }
            let now = SyncClock.now
            pairing.failures.removeAll { now - $0 > Self.failureWindow }
            guard pairing.failures.count < Self.maximumFailures else { return emit(.failed(.tooManyAttempts)) }
            let until = Date().addingTimeInterval(configuration.timing.pairingWindow)
            pairing.windowUntil = until
            transport.refreshAdvertisement()
            emit(.hosting(until: until))
            queue.asyncAfter(deadline: .now() + configuration.timing.pairingWindow) { [weak self] in
                guard let self, self.pairing.windowUntil == until, self.pairing.session == nil else { return }
                self.closePairing()
                self.emit(.failed(.expired))
            }
        }
    }

    /// 关闭配对窗口，或取消正在进行的配对。
    public func cancelPairing() {
        queue.async {
            self.closePairing()
            self.emit(.idle)
        }
    }

    /// 在局域网里寻找正在等待配对的设备，结果通过 `.nearby` 给出。
    public func browseForNearbyDevices(_ enabled: Bool) {
        queue.async { self.transport.browseForPairing(enabled) }
    }

    /// 加入附近那台设备所在的同步空间。
    public func pair(withNearby id: String) {
        queue.async {
            guard let endpoint = self.transport.endpoint(ofNearby: id) else { return self.emit(.failed(.cannotConnect)) }
            self.beginJoining(endpoint)
        }
    }

    /// 按地址加入，用于 Tailscale 等发现不了对方的网络。
    public func pair(at endpoint: SyncEndpoint) {
        queue.async {
            if let target = endpoint.networkEndpoint { self.beginJoining(target) }
        }
    }

    /// 用户核对 6 位数字的结果。
    public func confirmPairing(matches: Bool) {
        queue.async {
            guard let session = self.pairing.session, let digits = session.digits, !session.isConfirmed else { return }
            guard matches else {
                self.send(.init(step: .cancel), session)
                session.link.closeAfterSending()
                self.endPairing(countsAsFailure: true)
                return self.emit(.idle)
            }
            session.isConfirmed = true
            self.emit(.verifying(digits: digits, deviceName: session.peerName, platform: session.peerPlatform, confirmed: true))
            if session.isHost {
                self.welcomeIfReady(session)
            } else {
                var record = self.selfRecord
                record.addedAt = SyncClock.wallMillis
                self.send(.init(step: .confirm, device: record), session)
            }
        }
    }

    // MARK: - 流程

    func closePairing() {
        guard pairing.windowUntil != nil || pairing.session != nil || pairing.attempt != nil else { return }
        if let session = pairing.session {
            send(.init(step: .cancel), session)
            session.link.closeAfterSending()
        }
        pairing.attempt?.close()
        endPairing(countsAsFailure: false)
    }

    private func endPairing(countsAsFailure: Bool) {
        if countsAsFailure { pairing.failures.append(SyncClock.now) }
        (pairing.session, pairing.windowUntil, pairing.attempt) = (nil, nil, nil)
        transport.refreshAdvertisement()
    }

    private func emit(_ state: SyncPairingState) { emitter.yield(.pairing(state)) }

    private func beginJoining(_ endpoint: NWEndpoint) {
        guard !vault.isConfigured, pairing.session == nil, pairing.attempt == nil else { return }
        emit(.connecting)
        let link = SyncLink(number: makeLinkNumber(), dialing: endpoint, mode: .pairing, identity: vault.identity, queue: queue)
        pairing.attempt = link
        link.onOpen = { [weak self] link in
            guard let self else { return }
            self.pairing.attempt = nil
            let session = self.beginSession(link, isHost: false)
            self.send(.init(
                step: .offer, name: self.vault.state.name, platform: .mac, value: SyncPairingCode.commitment(for: session.nonce)
            ), session)
        }
        link.onClose = { [weak self] _, _ in
            guard let self, self.pairing.attempt != nil else { return }
            self.pairing.attempt = nil
            self.emit(.failed(.cannotConnect))
        }
        link.start(timeout: configuration.timing.handshake)
    }

    func hostPairing(on link: SyncLink) {
        guard pairing.acceptsConnections else { return link.close() }
        _ = beginSession(link, isHost: true)
        transport.refreshAdvertisement()
    }

    private func beginSession(_ link: SyncLink, isHost: Bool) -> SyncPairingSession {
        let session = SyncPairingSession(link: link, isHost: isHost)
        pairing.session = session
        link.onFrame = { [weak self] link, frame in
            guard let self, let session = self.pairing.session, session.link === link else { return }
            guard case let .pairing(data) = frame, let message = try? SyncJSON.decode(SyncPairingMessage.self, from: data) else {
                return link.close(.malformed)
            }
            self.receive(message, session)
        }
        link.onClose = { [weak self] link, _ in
            guard let self, let session = self.pairing.session, session.link === link else { return }
            // 对方加入成功后会先断开；主人已经交出钥匙，就按成功处理。
            if session.isHost, session.sentWelcome { return self.finishHosting(session) }
            self.endPairing(countsAsFailure: session.digits != nil)
            self.emit(.failed(.connectionLost))
        }
        queue.asyncAfter(deadline: .now() + Self.verificationTimeout) { [weak self, weak session] in
            guard let self, let session, self.pairing.session === session else { return }
            session.link.onClose = nil
            session.link.close(.timedOut)
            self.endPairing(countsAsFailure: true)
            self.emit(.failed(.expired))
        }
        return session
    }

    private func send(_ message: SyncPairingMessage, _ session: SyncPairingSession) {
        guard let data = try? SyncJSON.encode(message) else { return }
        session.link.send(pairing: data)
    }

    private func receive(_ message: SyncPairingMessage, _ session: SyncPairingSession) {
        switch (message.step, session.isHost) {
        case (.offer, true) where session.commitment == nil:
            guard message.value?.count == 32 else { return session.link.close(.malformed) }
            session.commitment = message.value
            introduce(message, session)
            send(.init(step: .nonce, name: vault.state.name, platform: .mac, value: session.nonce), session)
        case (.nonce, false) where session.digits == nil:
            guard let theirs = message.value, theirs.count == 32 else { return session.link.close(.malformed) }
            introduce(message, session)
            send(.init(step: .reveal, value: session.nonce), session)
            verify(session, joiner: session.nonce, host: theirs)
        case (.reveal, true) where session.digits == nil:
            // 公开的随机数必须和一开始承诺的一致，否则就是中间人在试探。
            guard let theirs = message.value, let commitment = session.commitment, SyncPairingCode.commitment(for: theirs) == commitment else {
                return session.link.close(.authenticationFailed)
            }
            verify(session, joiner: theirs, host: session.nonce)
        case (.confirm, true) where session.digits != nil:
            guard let record = message.device, record.isValid, record.publicKey == session.link.remotePublicKey else {
                return session.link.close(.authenticationFailed)
            }
            session.peerRecord = record
            welcomeIfReady(session)
        case (.welcome, false) where session.isConfirmed:
            join(session, message.space)
        case (.done, true) where session.sentWelcome:
            session.link.close()
        case (.cancel, _):
            session.link.onClose = nil
            session.link.close()
            endPairing(countsAsFailure: session.digits != nil)
            emit(.failed(.cancelledByPeer))
        default:
            session.link.close(.malformed)
        }
    }

    private func introduce(_ message: SyncPairingMessage, _ session: SyncPairingSession) {
        let name = Self.cleanName(message.name ?? "")
        session.peerName = name.isEmpty ? L10n.unknownDevice : name
        session.peerPlatform = message.platform ?? .mac
    }

    private func verify(_ session: SyncPairingSession, joiner: Data, host: Data) {
        guard let transcript = session.link.transcript else { return session.link.close(.malformed) }
        let digits = SyncPairingCode.digits(transcript: transcript, joinerNonce: joiner, hostNonce: host)
        session.digits = digits
        emit(.verifying(digits: digits, deviceName: session.peerName, platform: session.peerPlatform, confirmed: false))
    }

    /// 两边的用户都确认了，才交出空间密钥。
    private func welcomeIfReady(_ session: SyncPairingSession) {
        guard session.isConfirmed, session.peerRecord != nil, !session.sentWelcome, let space = vault.space else { return }
        session.sentWelcome = true
        send(.init(step: .welcome, space: SyncRekey(
            epoch: vault.state.epoch, seed: space.seed, devices: [selfRecord] + vault.state.devices, removed: vault.state.removed
        )), session)
    }

    private func finishHosting(_ session: SyncPairingSession) {
        if let record = session.peerRecord, record.id != vault.identity.id, !vault.state.devices.contains(where: { $0.id == record.id }) {
            vault.state.devices.append(record)
            saveSoon()
            broadcastInfo()
        }
        endPairing(countsAsFailure: false)
        emitStatus()
        emit(.finished(deviceName: session.peerName))
    }

    private func join(_ session: SyncPairingSession, _ space: SyncRekey?) {
        guard let space, let key = SyncSpaceKey(seed: space.seed), SyncProtocol.epochs.contains(space.epoch),
              let host = space.devices.first(where: { $0.publicKey == session.link.remotePublicKey }), space.devices.allSatisfy(\.isValid)
        else { return session.link.close(.malformed) }
        send(.init(step: .done), session)
        vault.state.reachable[host.id] = session.link.remoteEndpoint
        session.link.onClose = nil
        session.link.closeAfterSending()
        endPairing(countsAsFailure: false)
        join(key, epoch: space.epoch, devices: space.devices, removed: space.removed)
        emit(.finished(deviceName: session.peerName))
    }
}
