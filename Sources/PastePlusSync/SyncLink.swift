import CryptoKit
import Foundation
import Network

extension SyncEndpoint {
    var networkEndpoint: NWEndpoint? {
        NWEndpoint.Port(rawValue: port).map { .hostPort(host: NWEndpoint.Host(host), port: $0) }
    }
}

/// 两台设备之间的一条直连：分帧、握手、加解密。消息的含义由 `SyncEngine` 处理。
///
/// 只在引擎的串行队列上使用；标成 Sendable 是因为系统的网络回调要求闭包可以跨线程传递，
/// 而这些回调都投递到同一条队列。
///
///     帧：长度 u32 | 内容
///     握手第一帧的内容前面带 4 个字符，说明是平时连接（PPL1）还是配对（PPP1）
///     握手之后每一帧都加密，解开后：类型 u8 | 数据
final class SyncLink: @unchecked Sendable {
    enum Mode {
        case link(SyncSpaceKey)
        case pairing
    }

    enum Frame {
        case envelope(Data)
        case chunk(blob: String, index: Int, sealed: Data)
        case missingChunk(blob: String, index: Int)
        case pairing(Data)
    }

    private enum FrameType: UInt8 {
        case envelope = 1, chunk, missingChunk, ping, pong, pairing
    }

    /// 走组网工具的中转、线路又差时，光是连上就要六七秒。
    private static let connectTimeout: TimeInterval = 10
    private static let linkTag = Data("PPL1".utf8)
    private static let pairingTag = Data("PPP1".utf8)

    let number: Int
    let isInitiator: Bool
    /// 主动拨号时用的地址。
    let endpoint: NWEndpoint?
    private(set) var mode: Mode?
    private(set) var remotePublicKey: Data?
    private(set) var transcript: Data?
    private(set) var isClosed = false
    /// 已经连上对方的端口。连上之后才被断开，多半是对方不认这把钥匙。
    private(set) var didConnect = false
    /// 最近一次收到数据的时间。一帧还没收完也算：线路慢的时候，一块内容要传好几秒。
    private(set) var lastReceived = SyncClock.now
    private var lastSent: TimeInterval = 0
    private var pingSentAt: TimeInterval?

    // 由引擎维护的会话信息。
    var purpose = SyncHello.Purpose.main
    var peerID: String?
    var remoteHello: SyncHello?
    var didSendHello = false
    var isRegistered = false
    /// 在这条连接上要过的内容。
    var fetches = SyncFetchQueue()

    var onOpen: ((SyncLink) -> Void)?
    var onFrame: ((SyncLink, Frame) -> Void)?
    /// 一帧大数据收到了一部分：已经到的字节数、整帧的字节数。
    var onPartial: ((SyncLink, Int, Int) -> Void)?
    var onClose: ((SyncLink, SyncError) -> Void)?

    private let connection: NWConnection
    private let queue: DispatchQueue
    private let identity: SyncDeviceIdentity
    /// 作为接听方时，用哪些钥匙去试对方的第一条消息。
    private let incomingModes: (() -> [Mode])?
    private var handshake: SyncHandshake?
    private var session: SyncHandshake.Session?
    /// 正在收的一帧里已经到的部分。
    private var partial = Data()
    /// 上一段等了好一会儿才到。
    private var isSlow = false

    init(number: Int, dialing endpoint: NWEndpoint, mode: Mode, identity: SyncDeviceIdentity, queue: DispatchQueue) {
        self.number = number
        self.endpoint = endpoint
        self.identity = identity
        self.queue = queue
        self.mode = mode
        isInitiator = true
        incomingModes = nil
        connection = NWConnection(to: endpoint, using: Self.parameters())
    }

    init(number: Int, accepting connection: NWConnection, identity: SyncDeviceIdentity, queue: DispatchQueue, modes: @escaping () -> [Mode]) {
        self.number = number
        self.connection = connection
        self.identity = identity
        self.queue = queue
        endpoint = nil
        isInitiator = false
        incomingModes = modes
    }

    static func parameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = Int(connectTimeout)
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 30
        tcp.keepaliveInterval = 10
        tcp.keepaliveCount = 3
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.preferNoProxies = true
        parameters.includePeerToPeer = false
        return parameters
    }

    private var remote: NWEndpoint { connection.currentPath?.remoteEndpoint ?? connection.endpoint }

    /// 对方的 IP，不带网卡后缀。
    var remoteHost: String? { Self.host(of: remote) }

    /// 下次还能直接用的 IP。IPv6 的链路本地地址离开网卡名就没有意义，不记。
    var lastingHost: String? { remoteHost.flatMap { $0.lowercased().hasPrefix("fe80") ? nil : $0 } }

    /// 拨通的地址，下次可以直接用。
    var remoteEndpoint: SyncEndpoint? {
        guard isInitiator, let host = lastingHost, case let .hostPort(_, port) = remote else { return nil }
        return SyncEndpoint(host: host, port: port.rawValue)
    }

    static func host(of endpoint: NWEndpoint?) -> String? {
        guard case let .hostPort(host, _) = endpoint else { return nil }
        let text = switch host {
        case let .ipv4(address): "\(address)"
        case let .ipv6(address): "\(address)"
        case let .name(name, _): name
        @unknown default: "\(host)"
        }
        return text.split(separator: "%", maxSplits: 1).first.map(String.init)
    }

    // MARK: - 生命周期

    /// - Parameter timeout: 连上之后，最多等多久完成握手。能不能连上由系统另外计时。
    func start(timeout: TimeInterval) {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self, !self.isClosed else { return }
            switch state {
            case .ready:
                self.didConnect = true
                // 从连上开始计时。网络刚恢复或者线路很差时，光是连上就要好几秒，不能刚连上就放弃。
                self.queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                    guard let self, self.session == nil else { return }
                    self.close(.timedOut)
                }
                if self.isInitiator { self.beginHandshake() }
                self.receiveFrame()
            case .failed, .cancelled: self.close(.closed)
            // 地址不通时系统会一直等待网络变化。我们有自己的重试节奏，直接算失败。
            case .waiting: self.close(.closed)
            default: break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + Self.connectTimeout + 1) { [weak self] in
            guard let self, !self.didConnect else { return }
            self.close(.timedOut)
        }
    }

    func close(_ reason: SyncError = .closed) {
        guard !isClosed else { return }
        isClosed = true
        connection.stateUpdateHandler = nil
        connection.cancel()
        let handler = onClose
        (onOpen, onFrame, onPartial, onClose) = (nil, nil, nil, nil)
        handler?(self, reason)
    }

    // MARK: - 握手

    private func beginHandshake() {
        guard let mode else { return close(.malformed) }
        var handshake = Self.handshake(initiator: true, mode: mode, identity: identity)
        do {
            let first = try handshake.write()
            self.handshake = handshake
            transmit((isPairing ? Self.pairingTag : Self.linkTag) + first)
        } catch {
            close(.malformed)
        }
    }

    private var isPairing: Bool { if case .pairing = mode { true } else { false } }

    private static func handshake(initiator: Bool, mode: Mode, identity: SyncDeviceIdentity) -> SyncHandshake {
        let handshakeMode: SyncHandshake.Mode = switch mode {
        case let .link(key): .link(key.linkKeys)
        case .pairing: .pairing
        }
        return SyncHandshake(initiator: initiator, mode: handshakeMode, staticKey: identity.privateKey)
    }

    private func receiveHandshake(_ frame: Data) throws {
        if !isInitiator, handshake == nil {
            // 陌生设备的第一条消息解不开，直接断开，不回复任何东西。
            guard let accepted = accept(first: frame) else { throw SyncError.authenticationFailed }
            handshake = accepted
        } else {
            try handshake?.read(frame)
        }
        guard var current = handshake else { throw SyncError.malformed }
        if current.isMyTurn { transmit(try current.write()) }
        handshake = current
        if current.isFinished {
            let session = try current.finish()
            self.session = session
            handshake = nil
            remotePublicKey = session.remotePublicKey
            transcript = session.transcript
            onOpen?(self)
        }
    }

    private func accept(first frame: Data) -> SyncHandshake? {
        let tag = Data(frame.prefix(4))
        let message = Data(frame.dropFirst(4))
        for candidate in incomingModes?() ?? [] {
            let expected = if case .pairing = candidate { Self.pairingTag } else { Self.linkTag }
            guard tag == expected else { continue }
            var handshake = Self.handshake(initiator: false, mode: candidate, identity: identity)
            if (try? handshake.read(message)) != nil {
                mode = candidate
                return handshake
            }
        }
        return nil
    }

    // MARK: - 收发

    private func receiveFrame() {
        receive(exactly: 4) { [weak self] header in
            guard let self else { return }
            let count = header.reduce(0) { $0 << 8 | Int($1) }
            let limit = self.session == nil ? SyncProtocol.maximumHandshakeFrame : SyncProtocol.maximumFrame
            guard count > 0, count <= limit else { return self.close(.malformed) }
            self.receive(exactly: count) { [weak self] body in
                guard let self else { return }
                do {
                    if self.session == nil { try self.receiveHandshake(body) } else { try self.receiveSealed(body) }
                } catch {
                    return self.close(error as? SyncError ?? .malformed)
                }
                if !self.isClosed { self.receiveFrame() }
            }
        }
    }

    /// 分段收，每收到一段都说明连接还活着。线路快时一次就能收齐，不用拼接；慢的时候来多少收多少。
    private func receive(exactly count: Int, then: @escaping @Sendable (Data) -> Void) {
        let missing = count - partial.count
        let askedAt = SyncClock.now
        connection.receive(minimumIncompleteLength: isSlow ? 1 : min(missing, 16 << 10), maximumLength: missing) { [weak self] data, _, _, _ in
            guard let self, !self.isClosed else { return }
            guard let data, !data.isEmpty else { return self.close(.closed) }
            self.lastReceived = SyncClock.now
            self.isSlow = self.lastReceived - askedAt > 0.2
            self.pingSentAt = nil
            // 大块内容收得慢时，隔一秒回一声。对方只管发，一直听不到动静会以为断线了。
            if count > 16 << 10, self.session != nil, SyncClock.now - self.lastSent >= 1 { self.send(.pong, Data()) }
            if data.count == missing, self.partial.isEmpty { return then(data) }
            if self.partial.isEmpty { self.partial.reserveCapacity(count) }
            self.partial.append(data)
            guard self.partial.count == count else {
                if count > 16 << 10 { self.onPartial?(self, self.partial.count, count) }
                return self.receive(exactly: count, then: then)
            }
            let whole = self.partial
            self.partial = Data()
            then(whole)
        }
    }

    private func receiveSealed(_ frame: Data) throws {
        guard let plain = try session?.receiving.open(frame), let type = plain.first else { throw SyncError.malformed }
        var reader = SyncByteReader(plain.dropFirst())
        switch FrameType(rawValue: type) {
        case .envelope: onFrame?(self, .envelope(reader.rest()))
        case .chunk:
            let blob = try reader.take(8).syncHex
            onFrame?(self, .chunk(blob: blob, index: try reader.u32(), sealed: reader.rest()))
        case .missingChunk:
            let blob = try reader.take(8).syncHex
            onFrame?(self, .missingChunk(blob: blob, index: try reader.u32()))
        case .ping: send(.pong, Data())
        case .pong: break
        case .pairing: onFrame?(self, .pairing(reader.rest()))
        // 以后新增的帧类型，忽略即可。
        case nil: break
        }
    }

    func send(envelope: Data) { send(.envelope, envelope) }
    func send(pairing message: Data) { send(.pairing, message) }

    func send(chunk sealed: Data?, blob: String, index: Int) {
        // 编号和序号是对方给的，可能不像话。
        guard var head = Data(syncHex: blob), head.count == 8, let index = UInt32(exactly: index) else { return }
        head.appendBigEndian(index)
        if let sealed { send(.chunk, head + sealed) } else { send(.missingChunk, head) }
    }

    private func send(_ type: FrameType, _ data: Data) {
        guard !isClosed, session != nil else { return }
        do {
            guard let sealed = try session?.sending.seal(Data([type.rawValue]) + data) else { return }
            transmit(sealed)
        } catch {
            close(.malformed)
        }
    }

    private func transmit(_ data: Data) {
        lastSent = SyncClock.now
        connection.send(content: Data.bigEndian(UInt32(data.count)) + data, completion: .contentProcessed { [weak self] error in
            guard error != nil else { return }
            self?.close(.closed)
        })
    }

    /// 等前面的数据都交给系统之后再断开，用于告别消息。
    func closeAfterSending() {
        connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in
            self?.close(.closed)
        })
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in self?.close(.closed) }
    }

    // MARK: - 存活检查

    var isAwaitingPong: Bool { pingSentAt != nil }

    /// 问过对方以后，已经这么久没有任何回音。
    func hasBeenSilent(for seconds: TimeInterval) -> Bool { pingSentAt.map { SyncClock.now - $0 >= seconds } ?? false }

    /// 问对方一声。`timeout` 秒内没有收到任何数据，就认为连接已经断了。
    /// - Parameter isHeardElsewhere: 对方是不是还在别的连接上说话。是的话只是线路太挤，再等一轮，断开重来只会更慢。
    func probe(timeout: TimeInterval, unless isHeardElsewhere: @escaping @Sendable () -> Bool = { false }) {
        guard !isClosed, session != nil, pingSentAt == nil else { return }
        let sentAt = SyncClock.now
        pingSentAt = sentAt
        send(.ping, Data())
        @Sendable func wait() {
            queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self, self.pingSentAt == sentAt else { return }
                if isHeardElsewhere() { wait() } else { self.close(.timedOut) }
            }
        }
        wait()
    }
}
