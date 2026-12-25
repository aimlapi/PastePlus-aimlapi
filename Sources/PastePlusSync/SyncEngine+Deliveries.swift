import Foundation

/// 用户指定发给某一台设备的一份内容。
final class SyncDelivery: @unchecked Sendable {
    let entry: SyncOutgoingStore.Entry
    var status: SyncDeliveryStatus
    /// 对方上一次有消息的时间。
    var touchedAt = SyncClock.now
    var pace = SyncTransferPace()

    init(_ entry: SyncOutgoingStore.Entry, status: SyncDeliveryStatus) {
        (self.entry, self.status) = (entry, status)
    }

    /// 对方断开以后等多久。文件只记了路径，可以等久一点；其他内容占着内存。
    var patience: TimeInterval {
        entry.blobs.isEmpty || entry.bytesInMemory > 0 ? SyncEngine.catchUpWindow : SyncEngine.contentLifetime
    }
}

/// 指定发给一台设备。
///
/// 和平时的同步分开：不算本机的新复制，别的设备收不到，连上以后也不会补给别人。
/// 收到的一方当作最新的内容，不受大小限制，并且一直回报收到了多少、最后有没有收全。
extension SyncEngine {
    // MARK: - 发送

    /// 把一份内容发给一台设备，不管「发送」开关是不是开着。之后的情况都通过 `SyncEvent.delivery` 报告。
    /// - Parameter token: 由调用方决定，用来认出这次发送。
    public func deliver(_ clip: SyncLocalClip, to device: String, as token: UUID) {
        queue.async { [self] in
            var status = SyncDeliveryStatus(id: token, deviceID: device)
            guard isRunning, let peer = peers[device], let link = peer.main else {
                status.phase = .failed(.closed)
                emitter.yield(.delivery(status))
                return
            }
            let now = SyncClock.now
            let id = policy.startDelivery(clip.fingerprint, now: now, wallMillis: SyncClock.wallMillis)
            let entry = entry(for: clip, id: id, isDirect: true)
            status.total = entry.blobs.reduce(0) { $0 + $1.reference.size }
            deliveries[id] = SyncDelivery(entry, status: status)
            log("delivering \(status.total) bytes to \(device)")
            saveSoon()
            emitter.yield(.delivery(status))
            send(.clip(entry.event, body: entry.body), on: link)
            // 对方可能刚睡着，这时看起来还连着。马上问一声，免得用户干等。
            probe(link, of: peer)
        }
    }

    public func cancelDelivery(_ token: UUID) {
        queue.async { if let id = self.deliveries.first(where: { $0.value.status.id == token })?.key { self.cancelDelivery(id) } }
    }

    private func cancelDelivery(_ id: SyncTimestamp) {
        guard let device = deliveries[id]?.status.deviceID else { return }
        finishDelivery(id, .cancelled)
        if let link = peers[device]?.main {
            send(.direct(.init(id: id, state: .cancelled)), on: link)
        } else {
            peers[device]?.cancelled.append(id)
        }
    }

    func cancelDeliveries() {
        for id in Array(deliveries.keys) { cancelDelivery(id) }
    }

    func failDeliveries(to device: String) {
        for (id, delivery) in deliveries where delivery.status.deviceID == device { finishDelivery(id, .failed(.closed)) }
    }

    func expireDeliveries(now: TimeInterval) {
        for (id, delivery) in deliveries where now - delivery.touchedAt > delivery.patience { finishDelivery(id, .failed(.timedOut)) }
    }

    private func finishDelivery(_ id: SyncTimestamp, _ phase: SyncDeliveryStatus.Phase) {
        guard let delivery = deliveries.removeValue(forKey: id) else { return }
        if phase == .delivered { delivery.status.completed = delivery.status.total }
        update(delivery, phase)
        log("delivery to \(delivery.status.deviceID) ended: \(phase)")
    }

    private func update(_ delivery: SyncDelivery, _ phase: SyncDeliveryStatus.Phase) {
        delivery.status.phase = phase
        delivery.status.bytesPerSecond = phase == .running ? delivery.pace.bytesPerSecond(at: SyncClock.now) : nil
        emitter.yield(.delivery(delivery.status))
    }

    func pauseDeliveries(to device: String) {
        for delivery in deliveries.values where delivery.status.deviceID == device && delivery.status.phase == .running { update(delivery, .waiting) }
    }

    /// 重新连上了：没有结果的再说一遍。对方已经在收的话，会接着收，不会从头来。
    func resumeDeliveries(to device: String, on link: SyncLink) {
        for id in peers[device]?.cancelled ?? [] { send(.direct(.init(id: id, state: .cancelled)), on: link) }
        peers[device]?.cancelled = []
        for (_, delivery) in deliveries.sorted(by: { $0.key < $1.key }) where delivery.status.deviceID == device {
            delivery.touchedAt = SyncClock.now
            send(.clip(delivery.entry.event, body: delivery.entry.body), on: link)
            update(delivery, .running)
        }
    }

    func deliveredBlob(_ id: String) -> (reference: SyncBlobReference, source: SyncBlobSource)? {
        deliveries.values.lazy.flatMap(\.entry.blobs).first { $0.reference.id == id }
    }

    // MARK: - 两边互相告诉进展

    func receive(_ report: SyncDirectReport, from device: String) {
        guard let delivery = deliveries[report.id], delivery.status.deviceID == device else {
            if report.id.device == device, report.state == .cancelled { withdrawArrival(report.id) }
            return
        }
        let now = SyncClock.now
        switch report.state {
        case .running:
            delivery.touchedAt = now
            delivery.status.completed = min(max(delivery.status.completed, report.received ?? 0), delivery.status.total)
            delivery.pace.note(delivery.status.completed, at: now)
            update(delivery, .running)
        case .done:
            policy.didDeliver(delivery.entry.event.fingerprint, now: now)
            finishDelivery(report.id, .delivered)
        case .declined: finishDelivery(report.id, .declined)
        case .cancelled: finishDelivery(report.id, .cancelledByPeer)
        case .failed: finishDelivery(report.id, .failed(report.error))
        case nil: break
        }
    }

    // MARK: - 接收

    func receiveDirect(_ event: SyncClipEvent, body: Data, from device: String, on link: SyncLink) {
        // 断开后重新连上，对方会把没有结果的再说一遍。
        if let transfer = transfers.values.first(where: { $0.directs.contains(event.id) }) { return tellSender(of: transfer) }
        if let outcome = directOutcomes.last(where: { $0.id == event.id }) { return send(.direct(outcome), on: link) }
        guard preferences.receives else {
            policy.observe(event.id)
            return conclude([event.id], from: device, .init(id: event.id, state: .declined))
        }
        guard let draft = SyncClipDraft(event, body: body, platform: .mac) else {
            return conclude([event.id], from: device, .init(id: event.id, state: .failed, error: .malformed))
        }
        policy.acceptDelivery(event.id, event.fingerprint, now: SyncClock.now)
        currentArrival = event
        saveSoon()
        // 同一份内容正在自动同步过来：并到一起，不传两遍。
        if let running = transfers.values.first(where: { $0.peerID == device && $0.event.fingerprint == event.fingerprint }) {
            policy.acceptDelivery(running.event.id, event.fingerprint, now: SyncClock.now)
            running.directs.append(event.id)
            running.status.isDirect = true
            return report(running, running.status.phase, isForced: true)
        }
        for (id, offer) in offers where offer.event.fingerprint == event.fingerprint { withdrawOffer(id) }
        let transfer = SyncTransfer(event: event, draft: draft, peerID: device, origin: origin(of: event), isRequested: false)
        transfer.directs = [event.id]
        transfer.status.isDirect = true
        if draft.transferSize > 0, let lastLocal, lastLocal.fingerprint == event.fingerprint, draft.isCovered(by: lastLocal.content) {
            deliver(lastLocal.content, transfer)
        } else {
            begin(transfer)
        }
    }

    /// 发送的一方不发了。
    private func withdrawArrival(_ id: SyncTimestamp) {
        guard let transfer = transfers.values.first(where: { $0.directs.contains(id) }) else { return }
        // 自动同步也在传同一份的话，那边照常传完。
        let isOnlyDirect = transfer.event.id == id
        transfer.directs.removeAll { $0 == id }
        if isOnlyDirect { cancel(transfer) }
    }

    /// 告诉发送的一方收到了多少。
    func tellSender(of transfer: SyncTransfer) {
        guard let link = peers[transfer.peerID]?.main else { return }
        for id in transfer.directs { send(.direct(.init(id: id, state: .running, received: transfer.status.completed)), on: link) }
    }

    /// 告诉发送的一方结果，并且记着：它没听到的话还会再问。
    func conclude(_ transfer: SyncTransfer, _ state: SyncDirectReport.State, error: SyncError? = nil) {
        guard let first = transfer.directs.first else { return }
        conclude(transfer.directs, from: transfer.peerID, .init(id: first, state: state, error: error))
    }

    private func conclude(_ ids: [SyncTimestamp], from device: String, _ report: SyncDirectReport) {
        for id in ids {
            var report = report
            report.id = id
            directOutcomes = directOutcomes.suffix(63) + [report]
            if let link = peers[device]?.main { send(.direct(report), on: link) }
        }
    }
}
