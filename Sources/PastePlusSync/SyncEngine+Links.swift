import Foundation
import Network

/// 一次拨号：同时试几个地址，先通先用。
final class SyncDialAttempt {
    fileprivate(set) var isOver = false
    fileprivate var pending: [DispatchWorkItem] = []
    fileprivate var links: [SyncLink] = []
    fileprivate var remaining: Int

    fileprivate init(remaining: Int) {
        self.remaining = remaining
    }

    func cancel() { finish(keeping: nil) }

    fileprivate func finish(keeping winner: SyncLink?) {
        guard !isOver else { return }
        isOver = true
        pending.forEach { $0.cancel() }
        for link in links where link !== winner { link.close() }
        (pending, links) = ([], [])
    }
}

extension SyncEngine {
    // MARK: - 拨号

    func dialEveryone() {
        guard isRunning else { return }
        for device in vault.state.devices { dial(device.id) }
        dialManualEndpoints()
    }

    /// 唤醒或网络变化后：检查现有连接，同时立刻拨号，不等检查结果。
    func reconnect() {
        guard isRunning else { return }
        // 睡了几个小时的话，广播里的标签已经过期，别的设备认不出来。
        transport.refreshAdvertisement()
        for device in vault.state.devices {
            let peer = peer(device.id)
            peer.saidGoodbye = false
            peer.lostAt = SyncClock.now
            // 正在拨的还是换网络之前的路，等它失败太慢，重新拨。
            peer.attempt?.cancel()
            peer.attempt = nil
            if let main = peer.main { probe(main, of: peer) }
            dial(device.id, evenIfConnected: true)
        }
        dialManualEndpoints()
        emitStatus()
    }

    func scheduleDial(_ id: String, after delay: TimeInterval) {
        guard isRunning else { return }
        let peer = peer(id)
        peer.retry?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.dial(id) }
        peer.retry = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func retryDelay(for peer: SyncPeer) -> TimeInterval {
        let schedule = configuration.timing.retry
        guard !peer.saidGoodbye else { return schedule.last?.delay ?? 60 }
        let elapsed = SyncClock.now - peer.lostAt
        return schedule.first { elapsed < $0.within }?.delay ?? 60
    }

    func dial(_ id: String, evenIfConnected: Bool = false) {
        guard isRunning, let record = record(id) else { return }
        let peer = peer(id)
        guard peer.attempt == nil, peer.needsDial || evenIfConnected else { return }
        let candidates = candidates(for: record, peer: peer)
        guard !candidates.isEmpty else { return scheduleDial(id, after: retryDelay(for: peer)) }
        peer.attempt = open(candidates, expecting: record.publicKey, purpose: .main) { [weak self] link in
            guard let self else { return }
            self.peers[id]?.attempt = nil
            if let link {
                self.begin(link)
            } else if self.peers[id]?.needsDial != false {
                self.scheduleDial(id, after: self.retryDelay(for: peer))
            }
        }
    }

    /// 顺序：上次连通的地址、自动发现的位置、局域网地址、组网工具地址。
    private func candidates(for record: SyncDeviceRecord, peer: SyncPeer) -> [NWEndpoint] {
        var out: [NWEndpoint] = []
        func add(_ endpoint: SyncEndpoint) {
            // 对方登记过的地址现在可能已经分给了本机。
            guard !ownEndpoints.contains(endpoint), let candidate = endpoint.networkEndpoint, !out.contains(candidate)
            else { return }
            out.append(candidate)
        }
        if let known = vault.state.reachable[record.id] { add(known) }
        for service in peer.services.values where !out.contains(service) { out.append(service) }
        for host in SyncAddress.sorted(record.addresses.map(\.host)) {
            for endpoint in record.addresses where endpoint.host == host { add(endpoint) }
        }
        return Array(out.prefix(12))
    }

    func dialManualEndpoints() {
        guard isRunning, vault.isConfigured else { return }
        for endpoint in manualEndpoints { dialUnknown(endpoint: endpoint) }
    }

    private func dialUnknown(endpoint: SyncEndpoint) {
        guard let target = endpoint.networkEndpoint else { return }
        _ = open([target], expecting: nil, purpose: .main) { [weak self] link in
            guard let self else { return }
            if let link { return self.begin(link) }
            // 对方可能还没开机或没打开同步，过一会儿再试，直到连上或用户改了地址。
            self.queue.asyncAfter(deadline: .now() + 15) { [weak self] in
                guard let self, self.isRunning, self.manualEndpoints.contains(endpoint) else { return }
                self.dialUnknown(endpoint: endpoint)
            }
        }
    }

    /// 自动发现了一台属于本空间、但名单里还没有的设备。
    func dialUnknown(service: NWEndpoint) {
        guard isRunning, vault.isConfigured else { return }
        _ = open([service], expecting: nil, purpose: .main) { [weak self] link in
            if let link { self?.begin(link) }
        }
    }

    /// 依次错开开拨，第一条握手成功、身份也对得上的胜出，其余取消。
    func open(
        _ endpoints: [NWEndpoint], expecting publicKey: Data?, purpose: SyncHello.Purpose,
        settle: @escaping (SyncLink?) -> Void
    ) -> SyncDialAttempt {
        let attempt = SyncDialAttempt(remaining: endpoints.count)
        for (index, endpoint) in endpoints.enumerated() {
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.open(endpoint, with: self.vault.usableKeys[...], publicKey, purpose, attempt, settle)
            }
            attempt.pending.append(work)
            queue.asyncAfter(deadline: .now() + Double(index) * configuration.timing.dialStagger, execute: work)
        }
        return attempt
    }

    private func open(
        _ endpoint: NWEndpoint, with keys: ArraySlice<SyncSpaceKey>, _ publicKey: Data?, _ purpose: SyncHello.Purpose,
        _ attempt: SyncDialAttempt, _ settle: @escaping (SyncLink?) -> Void
    ) {
        guard !attempt.isOver, let key = keys.first else { return }
        let link = SyncLink(number: makeLinkNumber(), dialing: endpoint, mode: .link(key), identity: vault.identity, queue: queue)
        link.purpose = purpose
        attempt.links.append(link)
        func giveUp() {
            attempt.remaining -= 1
            guard attempt.remaining == 0, !attempt.isOver else { return }
            attempt.finish(keeping: nil)
            settle(nil)
        }
        link.onOpen = { [weak self] link in
            guard !attempt.isOver else { return link.close() }
            if publicKey == nil || publicKey == link.remotePublicKey {
                attempt.finish(keeping: link)
                settle(link)
            } else {
                // 这个地址现在属于另一台自己的设备：照样可以用，但不算这次拨号成功。
                attempt.links.removeAll { $0 === link }
                self?.begin(link)
                giveUp()
            }
        }
        link.onClose = { [weak self] link, reason in
            attempt.links.removeAll { $0 === link }
            guard !attempt.isOver else { return }
            // 拨不通很平常（对方关机、地址过期），只记连上了却被拒绝的。
            if link.didConnect { self?.log("dial #\(link.number) refused: \(reason)") }
            // 连上了却马上被断开，多半是对方不认这把钥匙。用旧钥匙再试，好把换钥匙的消息送到。
            if link.didConnect, reason != .timedOut, keys.count > 1 {
                self?.open(endpoint, with: keys.dropFirst(), publicKey, purpose, attempt, settle)
            } else {
                giveUp()
            }
        }
        link.start(timeout: configuration.timing.handshake)
    }

    // MARK: - 接听

    func accept(_ connection: NWConnection) {
        let waiting = links.values.count { !$0.isInitiator && !$0.isRegistered && $0.purpose == .main }
        guard waiting < 16, let host = SyncLink.host(of: connection.endpoint),
              SyncAddress.acceptsInbound(from: host, allowsLoopback: configuration.isLoopbackOnly)
        else { return connection.cancel() }
        let link = SyncLink(number: makeLinkNumber(), accepting: connection, identity: vault.identity, queue: queue) { [weak self] in
            self?.incomingModes() ?? []
        }
        links[link.number] = link
        link.onOpen = { [weak self] link in
            guard let self else { return }
            if case .pairing = link.mode {
                self.links[link.number] = nil
                self.hostPairing(on: link)
            } else {
                self.begin(link)
            }
        }
        link.onClose = { [weak self] link, reason in
            self?.links[link.number] = nil
            self?.log("turned away #\(link.number): \(reason)")
        }
        link.start(timeout: configuration.timing.handshake)
    }

    private func incomingModes() -> [SyncLink.Mode] {
        (isRunning ? vault.usableKeys.map { .link($0) } : []) + (pairing.acceptsConnections ? [.pairing] : [])
    }

    // MARK: - 互相确认

    /// 握手已完成。拨号的一方先打招呼。
    func begin(_ link: SyncLink) {
        links[link.number] = link
        // 握手已经证明了对方手里的长期密钥，认得的设备马上就知道是谁。
        link.peerID = vault.state.devices.first { $0.publicKey == link.remotePublicKey }?.id
        link.onFrame = { [weak self] link, frame in self?.receive(frame, on: link) }
        link.onPartial = { [weak self] link, received, total in self?.receivePartial(received, of: total, on: link) }
        link.onClose = { [weak self] link, reason in self?.didClose(link, reason) }
        if link.isInitiator { sendHello(on: link) }
        queue.asyncAfter(deadline: .now() + configuration.timing.handshake) { [weak link] in
            guard let link, !link.isRegistered else { return }
            link.close(.timedOut)
        }
    }

    private func sendHello(on link: SyncLink) {
        guard let space = vault.space else { return link.close() }
        link.didSendHello = true
        send(.hello(SyncHello(
            device: vault.identity.id, epoch: vault.state.epoch, keyID: space.keyID, purpose: link.purpose, instance: instance
        )), on: link)
    }

    /// 接听方确认传大内容的连接可以用了。
    func acknowledgeBulk(_ link: SyncLink) { sendHello(on: link) }

    private func receive(_ hello: SyncHello, on link: SyncLink) {
        guard let space = vault.space, case let .link(usedKey) = link.mode else { return link.close() }
        if hello.device == vault.identity.id {
            // 拨到了自己。启动编号不同则说明另一台电脑带着同一份身份，换一个新的。
            link.close()
            if hello.instance != instance { renewIdentity() }
            return
        }
        guard Data(syncHex: hello.device)?.count == 8, SyncProtocol.epochs.contains(hello.epoch) else { return link.close(.malformed) }
        let known = record(hello.device)
        guard link.peerID == nil || link.peerID == hello.device, known == nil || known?.publicKey == link.remotePublicKey else {
            return link.close(.authenticationFailed)
        }
        link.peerID = hello.device
        link.remoteHello = hello
        if !link.isInitiator { link.purpose = hello.purpose }

        // 名单里没有的设备，必须用当前的钥匙握手，光会说出钥匙编号不算。
        guard known != nil || usedKey == space else {
            return reject(link, vault.state.removed.contains(hello.device) ? .removed : .outdatedCode)
        }
        guard hello.keyID == space.keyID else {
            // 两台设备在断开期间各自移除过别的设备，代数相同、钥匙不同：编号较小的一方再换一次。
            if vault.state.epoch == hello.epoch, vault.identity.id < hello.device { rotateKey(removing: nil) }
            if vault.state.epoch > hello.epoch {
                sendRekey(on: link)
            } else if !link.didSendHello {
                sendHello(on: link)
            }
            return
        }
        if vault.state.epoch == 0, hello.epoch > 0 {
            vault.state.epoch = hello.epoch
            saveSoon()
        }
        guard link.purpose == .main else { return attachBulk(link, to: hello.device) }
        settleDuplicates(link, with: hello.device)
    }

    /// 两台设备同时拨通了对方，会出现两条连接，只留一条。
    ///
    /// 两边按同样的规则选择，不会各留一条：同一方拨的留新的，因为只有认为旧的断了才会重拨；
    /// 双方各拨一条，留设备编号较小一方拨的。旧连接还在等存活检查结果的，不算数。
    private func settleDuplicates(_ link: SyncLink, with id: String) {
        guard let old = peer(id).main, old !== link, !old.isClosed, old.isInitiator != link.isInitiator, !old.isAwaitingPong else {
            return register(link, for: id)
        }
        let newIsPreferred = link.isInitiator == (vault.identity.id < id)
        if newIsPreferred { return register(link, for: id) }
        if link.isInitiator { return link.close() }
        // 对方愿意重拨，说明旧连接在它那边可能已经断了。问一声再决定。
        let askedAt = SyncClock.now
        let patience = min(1, configuration.timing.probe)
        old.probe(timeout: patience)
        queue.asyncAfter(deadline: .now() + patience + 0.05) { [weak self, weak link] in
            guard let self, let link, !link.isClosed, !link.isRegistered else { return }
            if self.peers[id]?.main === old, !old.isClosed, old.lastReceived > askedAt {
                self.reject(link, .duplicate)
            } else {
                self.register(link, for: id)
            }
        }
    }

    private func register(_ link: SyncLink, for id: String) {
        let peer = peer(id)
        let old = peer.main
        peer.main = link
        link.isRegistered = true
        peer.attempt?.cancel()
        peer.attempt = nil
        peer.retry?.cancel()
        peer.saidGoodbye = false
        if let old, old !== link {
            old.isRegistered = false
            old.close()
        }
        if !link.didSendHello { sendHello(on: link) }
        if link.isInitiator, let remote = link.remoteEndpoint {
            vault.state.reachable[id] = remote
            manualEndpoints.removeAll { $0 == remote || link.endpoint == $0.networkEndpoint }
        }
        log("connected #\(link.number) \(link.isInitiator ? "to" : "from") \(id) via \(SyncAddress.kind(of: link.remoteHost ?? "").rawValue)")
        vault.state.lastSeen[id] = SyncClock.wallMillis
        sendInfo(on: link)
        saveSoon()
        emitStatus()
        resumeTransfers(from: id)
        resumeDeliveries(to: id, on: link)
    }

    private func didClose(_ link: SyncLink, _ reason: SyncError) {
        links[link.number] = nil
        log("closed #\(link.number) \(link.purpose.rawValue) \(link.peerID ?? "?"): \(reason)")
        guard let id = link.peerID, let peer = peers[id] else { return }
        peer.bulk.removeAll { $0 === link }
        let wasMain = peer.main === link
        if wasMain {
            peer.main = nil
            peer.lostAt = SyncClock.now
            vault.state.lastSeen[id] = SyncClock.wallMillis
            saveSoon()
            emitStatus()
            pauseDeliveries(to: id)
            // 编号较小的一方先拨，另一方稍等，减少同时拨通两条的情况。
            scheduleDial(id, after: peer.saidGoodbye ? retryDelay(for: peer) : vault.identity.id < id ? 0.1 : 0.6)
        } else if link.isInitiator, link.purpose == .main, peer.main == nil, peer.attempt == nil, isRunning {
            scheduleDial(id, after: retryDelay(for: peer))
        }
        transferLinkClosed(link, to: id)
    }

    private func renewIdentity() {
        for link in Array(links.values) { link.close() }
        vault.renewIdentity()
        policy = SyncRelayPolicy(device: vault.identity.id, latest: policy.latest, seen: policy.remembered)
        vault.state.joinedAt = SyncClock.wallMillis
        saveNow()
        transport.refreshAdvertisement()
        emitStatus()
        reconnect()
    }

    // MARK: - 收发消息

    func send(_ message: SyncMessage, on link: SyncLink) {
        guard !link.isClosed, case let .link(usedKey) = link.mode else { return }
        // 对方已经报过它手里是哪把钥匙，就用那一把。
        let key = link.remoteHello.flatMap { vault.key(withID: $0.keyID) } ?? usedKey
        do {
            let (meta, body) = try message.encoded()
            let header = SyncEnvelopeHeader(k: key.keyID, from: vault.identity.id, to: link.peerID ?? "*")
            link.send(envelope: try SyncEnvelope.seal(header: header, meta: meta, body: body, key: key.envelopeKey))
        } catch {
            link.close(error as? SyncError ?? .malformed)
        }
    }

    func reject(_ link: SyncLink, _ reason: SyncRejection) {
        log("telling \(reason.rawValue) on #\(link.number) to \(link.peerID ?? "?")")
        send(.bye(reason), on: link)
        link.closeAfterSending()
    }

    private func receive(_ frame: SyncLink.Frame, on link: SyncLink) {
        switch frame {
        case let .envelope(data):
            do {
                try handle(open(data, on: link), on: link)
            } catch let SyncError.unsupportedVersion(version) {
                guard version > SyncProtocol.version, let id = link.peerID else { return link.close(.malformed) }
                emitter.yield(.notice(.peerNeedsUpgrade(name: name(of: id))))
            } catch {
                link.close(error as? SyncError ?? .malformed)
            }
        case let .chunk(blob, index, sealed): receiveChunk(blob: blob, index: index, sealed: sealed, on: link)
        case let .missingChunk(blob, index): receiveChunk(blob: blob, index: index, sealed: nil, on: link)
        case .pairing: link.close(.malformed)
        }
    }

    private func open(_ data: Data, on link: SyncLink) throws -> SyncMessage {
        guard case let .link(usedKey) = link.mode else { throw SyncError.malformed }
        let header = try SyncEnvelope.header(of: data)
        guard let key = [usedKey, vault.space].compactMap(\.self).first(where: { $0.keyID == header.k }),
              link.peerID == nil || header.from == link.peerID
        else { throw SyncError.authenticationFailed }
        let opened = try SyncEnvelope.open(data, key: key.envelopeKey)
        return try SyncMessage(meta: opened.meta, body: opened.body)
    }

    private func handle(_ message: SyncMessage, on link: SyncLink) {
        switch message {
        case let .hello(hello): return receive(hello, on: link)
        case let .rekey(rekey): return receive(rekey, on: link)
        case let .bye(reason): return receive(reason, on: link)
        default: break
        }
        // 其余消息只接受已经确认过身份的设备。
        guard link.isRegistered, let id = link.peerID else { return }
        switch message {
        case let .info(info): receive(info, from: id, on: link)
        case let .clip(event, body): receive(event, body: body, from: id, on: link)
        case .ack: break
        case let .want(event): resend(event, on: link)
        case let .fetch(fetch): serve(fetch, on: link)
        case .dial: openBulk(to: id)
        case let .direct(report): receive(report, from: id)
        case .hello, .rekey, .bye, .unknown: break
        }
    }

    // MARK: - 名单、改名与换钥匙

    func sendInfo(on link: SyncLink) {
        send(.info(SyncInfo(
            devices: [selfRecord] + vault.state.devices, removed: vault.state.removed, clock: policy.latest, latest: outgoing.latestInfo(policy),
            receives: preferences.receives
        )), on: link)
    }

    func broadcastInfo(except id: String? = nil) {
        for peer in peers.values where peer.id != id { if let link = peer.main { sendInfo(on: link) } }
    }

    private func receive(_ info: SyncInfo, from id: String, on link: SyncLink) {
        guard let own = info.devices.first(where: { $0.id == id }), own.isValid, own.publicKey == link.remotePublicKey else {
            return link.close(.authenticationFailed)
        }
        if let clock = info.clock { policy.observe(clock) }
        peer(id).direct = info.receives.map { $0 ? .ready : .off } ?? .outdated
        merge(devices: info.devices, removed: info.removed, from: id)
        if vault.state.reachable[id] == nil, let host = link.lastingHost, let port = own.addresses.first?.port {
            vault.state.reachable[id] = SyncEndpoint(host: host, port: port)
        }
        emitStatus()
        // 断线期间对方有新的复制，而且还不算久，就要过来。本机加入之前复制的不要：只同步新内容，不传以前的。
        if let latest = info.latest, preferences.receives, latest.id.device == id,
           latest.age >= 0, Double(latest.age) <= Self.catchUpWindow * 1000,
           latest.age <= SyncClock.wallMillis - vault.state.joinedAt, policy.isNews(latest.id) {
            send(.want(latest.id), on: link)
        }
    }

    func sendRekey(on link: SyncLink) {
        guard let space = vault.space else { return }
        send(.rekey(SyncRekey(
            epoch: vault.state.epoch, seed: space.seed, devices: [selfRecord] + vault.state.devices, removed: vault.state.removed
        )), on: link)
    }

    private func receive(_ rekey: SyncRekey, on link: SyncLink) {
        // 只听名单里的设备的；它的身份已经由握手证明。
        guard let id = link.peerID, record(id) != nil else { return link.close(.authenticationFailed) }
        guard rekey.epoch > vault.state.epoch else { return }
        guard let key = SyncSpaceKey(seed: rekey.seed), SyncProtocol.epochs.contains(rekey.epoch), !rekey.removed.contains(vault.identity.id) else {
            return link.close(.malformed)
        }
        vault.adopt(key, epoch: rekey.epoch, now: SyncClock.wallMillis)
        // 名单以换钥匙的那台为准。它不认识的设备可能是被移除的设备拿着旧恢复码重新加入的，一律请出去。
        let trusted = Set(rekey.devices.map(\.id))
        for device in vault.state.devices where !trusted.contains(device.id) { drop(device: device.id) }
        let knowsRemovedDevice = !trusted.isDisjoint(with: vault.state.removed)
        merge(devices: rekey.devices, removed: rekey.removed, from: id)
        transport.refreshAdvertisement()
        // 对方还信任着本机已经移除的设备，它也拿到了这把新钥匙，所以要再换一次。
        if knowsRemovedDevice { rotateKey(removing: nil) }
        // 顺手转告还连着的其他设备。它们已经换过的话会直接忽略。
        for peer in peers.values { if let other = peer.main, other !== link { sendRekey(on: other) } }
        if knowsRemovedDevice, !link.isRegistered { sendRekey(on: link) }
        sendHello(on: link)
        if !link.isRegistered, let hello = link.remoteHello { receive(hello, on: link) }
        dialEveryone()
        saveNow()
        emitStatus()
    }

    private func receive(_ reason: SyncRejection, on link: SyncLink) {
        log("told \(reason.rawValue) on #\(link.number) by \(link.peerID ?? "?")")
        let known = link.peerID.flatMap(record)
        switch reason {
        case .outdatedCode where vault.state.epoch == 0:
            issues = [.outdatedCode]
            return forgetSpace(telling: nil)
        case .removed, .outdatedCode:
            // 只有名单里的设备说了才算。它不再认识本机，说明本机已经不在同步里了。
            guard known != nil else { break }
            issues = [.removed]
            return forgetSpace(telling: nil)
        case .stopped:
            if let known { peers[known.id]?.saidGoodbye = true }
        case .left:
            guard let known, link.isRegistered else { break }
            drop(device: known.id)
            emitter.yield(.notice(.deviceLeft(name: known.name)))
            saveSoon()
            emitStatus()
        case .duplicate: break
        }
        link.close()
    }
}
