import Foundation

/// 收到的事件拆开、检查过之后的样子。
struct SyncClipDraft {
    enum Part {
        case inline(type: String, Data)
        case blob(type: String, SyncBlobReference)
        case files([SyncFileItem], SyncBlobReference?, inline: Data?)
    }

    let parts: [Part]
    let kind: SyncClipContent.Kind
    let summary: SyncClipSummary
    /// 需要另外去取的字节数。
    let transferSize: Int64

    /// 事件来自自己的设备，但仍然逐项检查：长度要对得上，清单不能超限，不认识的类型直接跳过。
    init?(_ event: SyncClipEvent, body: Data, platform: SyncPlatform) {
        var reader = SyncByteReader(body)
        var parts: [Part] = []
        var kind: SyncClipContent.Kind?
        var transferSize: Int64 = 0
        var files: [SyncFileItem] = []
        for item in event.representations.prefix(16) {
            var data: Data?
            if let length = item.length {
                guard let taken = try? reader.take(length) else { return nil }
                data = taken
            }
            if let blob = item.blob, !blob.isValid { return nil }
            if item.type == SyncRepresentation.Format.files {
                guard let list = item.files, !list.isEmpty, list.count <= SyncProtocol.maximumFileItems, files.isEmpty else { return nil }
                var total: Int64 = 0
                for file in list {
                    guard file.size >= 0, file.size < 1 << 50 else { return nil }
                    total += file.streamSize
                }
                guard (item.blob?.size ?? Int64(data?.count ?? 0)) == total else { return nil }
                files = list
                parts.append(.files(list, item.blob, inline: data))
                kind = kind ?? .files
            } else {
                guard Self.isUsable(item.type, on: platform) else { continue }
                if let data {
                    parts.append(.inline(type: item.type, data))
                } else if let blob = item.blob {
                    // 要整份放进内存的内容，不接受离谱的大小。
                    guard blob.size <= 1 << 30 else { return nil }
                    parts.append(.blob(type: item.type, blob))
                } else {
                    return nil
                }
                kind = kind ?? (item.type.hasPrefix("image/") ? .image : .text)
            }
            transferSize += item.blob?.size ?? 0
        }
        guard let kind else { return nil }
        self.parts = parts
        self.kind = kind
        self.transferSize = transferSize
        let tops = files.filter { !$0.path.contains("/") }
        let summaryKind: SyncClipSummary.Kind = switch kind {
        case .text: .text
        case .image: .image
        case .files: .files(names: tops.prefix(3).map(\.path), count: tops.count)
        }
        summary = SyncClipSummary(
            kind: summaryKind,
            size: transferSize > 0 ? transferSize : Int64(body.count)
        )
    }

    /// 需要另外去取的部分，本机手里的这份是不是都有。
    func isCovered(by content: SyncClipContent) -> Bool {
        typealias Format = SyncRepresentation.Format
        return parts.allSatisfy { part in
            guard case let .blob(type, blob) = part else {
                if case .files = part { return false }
                return true
            }
            return switch type {
            // 指纹不计较换行和首尾空白，所以还要看长度。
            case Format.text: content.text.map { Int64($0.utf8.count) == blob.size } ?? false
            case Format.html: content.html != nil
            case Format.rtf: content.rtf != nil
            case _ where type.hasPrefix("image/"): content.image != nil
            default: false
            }
        }
    }

    private static func isUsable(_ type: String, on platform: SyncPlatform) -> Bool {
        typealias Format = SyncRepresentation.Format
        return [Format.text, Format.html, Format.rtf, Format.url, Format.native(platform)].contains(type) || type.hasPrefix("image/")
    }
}

struct SyncPendingOffer {
    let event: SyncClipEvent
    let draft: SyncClipDraft
    let peerID: String
    var offeredAt: TimeInterval
}

/// 一份正在取的内容落在哪里。只在 `files` 队列上使用。
private final class SyncTransferSink: @unchecked Sendable {
    private var data = Data()
    private var receiver: SyncFileReceiver?

    init(receiver: SyncFileReceiver?) {
        self.receiver = receiver
    }

    func write(_ chunk: Data) throws {
        if let receiver { try receiver.write(chunk) } else { data.append(chunk) }
    }

    func finish() throws -> (data: Data, files: [URL]) { (data, try receiver?.finish() ?? []) }

    func discard() {
        receiver?.discard()
        data = Data()
    }
}

/// 正在从另一台设备取的一次复制。
final class SyncTransfer: @unchecked Sendable {
    let event: SyncClipEvent
    let draft: SyncClipDraft
    let peerID: String
    let isRequested: Bool
    var status: SyncTransferStatus
    /// 对方指定发来的编号，每一个都要回报结果。平时的同步是空的。
    var directs: [SyncTimestamp] = []
    /// 开始等待对方上线的时间。
    var waitingSince: TimeInterval?

    fileprivate let startedAt = SyncClock.now
    fileprivate var jobs: [(blob: SyncBlobReference, partIndex: Int, sink: SyncTransferSink)] = []
    fileprivate var current = 0
    fileprivate var nextRequest = 0
    fileprivate var nextArrival = 0
    /// 已经收到、还没写进磁盘的块数。
    fileprivate var unwritten = 0
    /// 收齐了的那些块一共多少字节。
    fileprivate var arrived: Int64 = 0
    fileprivate var pace = SyncTransferPace()
    fileprivate var link: SyncLink?
    fileprivate var fallback: DispatchWorkItem?
    fileprivate var isOver = false
    fileprivate var reportedAt: TimeInterval = 0
    fileprivate var toldAt: TimeInterval = 0

    init(event: SyncClipEvent, draft: SyncClipDraft, peerID: String, origin: SyncClipOrigin, isRequested: Bool) {
        self.event = event
        self.draft = draft
        self.peerID = peerID
        self.isRequested = isRequested
        status = SyncTransferStatus(
            id: event.id, origin: origin, summary: draft.summary,
            completed: 0, phase: .running, isRequested: isRequested
        )
    }

    /// 不大，不值得为它另开一条连接。
    fileprivate var isSmall: Bool { draft.transferSize <= 64 << 10 }
    /// 正在取的那一份。全部取完后是 nil。
    fileprivate var blob: SyncBlobReference? { current < jobs.count ? jobs[current].blob : nil }
}

extension SyncEngine {
    // MARK: - 发送

    /// 本机剪贴板上有了新的内容。是否真的发送由防循环规则决定，返回时已经决定好了。
    @discardableResult
    public func publish(_ clip: SyncLocalClip) async -> SyncPublication {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.send(clip)) }
        }
    }

    /// 写入剪贴板之前问一声：这次复制还是最新的吗？取大内容要花时间，这期间可能又有了新的复制。
    public func isCurrent(_ id: SyncTimestamp) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.policy.isCurrent(id)) }
        }
    }

    private func send(_ clip: SyncLocalClip) -> SyncPublication {
        guard isRunning else { return .init() }
        lastLocal = clip.content.kind == .files ? nil : clip
        let decision = policy.decideLocal(
            fingerprint: clip.fingerprint, presence: clip.presence, now: clip.capturedAt, wallMillis: SyncClock.wallMillis
        )
        let origin = currentArrival.flatMap { $0.fingerprint == clip.fingerprint ? origin(of: $0) : nil }
        finishTransfers(of: clip.fingerprint, with: clip.content)
        guard case let .send(id) = decision else {
            log("kept a local copy: \(decision)")
            guard preferences.sends else { return .init(origin: origin) }
            if decision == .skip(.carriedByAnotherTool) { noticeCarrier() }
            if decision == .skip(.startedPause) { emitter.yield(.notice(.sendingPaused)) }
            return .init(origin: origin)
        }
        if origin == nil { currentArrival = nil }
        // 就算关闭了发送，本机的复制也算最新内容。正在传的旧内容照常传完，只进历史，不会把它盖掉。
        if clip.content.kind == .files { withdrawOffers(before: id) }
        saveSoon()
        guard preferences.sends, !vault.state.devices.isEmpty else { return .init(origin: origin) }
        let entry = entry(for: clip, id: id)
        outgoing.add(entry)
        for peer in peers.values { if let link = peer.main { send(.clip(entry.event, body: entry.body), on: link) } }
        return .init(isSent: true, origin: origin)
    }

    func origin(of event: SyncClipEvent) -> SyncClipOrigin {
        SyncClipOrigin(
            deviceID: event.id.device, deviceName: name(of: event.id.device), application: event.source.app, applicationID: event.source.id
        )
    }

    /// 走组网工具时一秒可能只有几 KB，随事件一起发的话，对方要等全部收完才知道有东西来了，所以只放一个来回就能送到的。
    private var inlineBudget: Int {
        if let budget = configuration.inlineBudget { return budget }
        let isRemote = peers.values.contains { $0.main?.remoteHost.map(SyncAddress.kind(of:)) == .overlay }
        return isRemote ? 12 << 10 : SyncProtocol.inlineBudget
    }

    func entry(for clip: SyncLocalClip, id: SyncTimestamp, isDirect: Bool = false) -> SyncOutgoingStore.Entry {
        let inlineBudget = inlineBudget
        typealias Format = SyncRepresentation.Format
        var representations: [SyncRepresentation] = []
        var body = Data()
        var blobs: [(SyncBlobReference, SyncBlobSource)] = []
        func add(_ type: String, _ data: Data?) {
            guard let data, !data.isEmpty else { return }
            if body.count + data.count <= inlineBudget {
                body.append(data)
                representations.append(.init(type: type, length: data.count))
            } else {
                let blob = SyncBlobReference(size: Int64(data.count))
                blobs.append((blob, .data(data)))
                representations.append(.init(type: type, blob: blob))
            }
        }
        // 主要内容排在最前面，对方据此决定记成哪一类。
        let content = clip.content
        if content.kind == .image { add(content.image?.type ?? "image/png", content.image?.data) }
        if let manifest = clip.files {
            if let small = clip.inlineFiles, small.count <= inlineBudget {
                body.append(small)
                representations.append(.init(type: Format.files, length: small.count, files: manifest.items))
            } else {
                let blob = SyncBlobReference(size: manifest.totalSize)
                blobs.append((blob, .files(manifest)))
                representations.append(.init(type: Format.files, blob: blob, files: manifest.items))
            }
        }
        add(Format.text, content.text.map { Data($0.utf8) })
        add(Format.html, content.html)
        add(Format.rtf, content.rtf)
        add(Format.url, content.url.map { Data($0.utf8) })
        if content.kind != .image { add(content.image?.type ?? "image/png", content.image?.data) }
        add(Format.native(.mac), content.native)
        let event = SyncClipEvent(
            id: id, fingerprint: clip.fingerprint, representations: representations,
            source: .init(app: clip.application, id: clip.applicationID), direct: isDirect ? true : nil
        )
        return .init(
            event: event, body: body, sentAt: SyncClock.now, blobs: blobs.map { ($0.0, $0.1) },
            takers: Set(peers.values.filter { $0.main != nil }.map(\.id))
        )
    }

    /// 刚连上的设备来要最近的一次复制。只有最初复制的那台设备会回应，收到的内容从不转发。
    func resend(_ id: SyncTimestamp, on link: SyncLink) {
        guard preferences.sends, let entry = outgoing.entry(id) else { return }
        if let device = link.peerID { outgoing.resent(id, to: device, now: SyncClock.now) }
        send(.clip(entry.event, body: entry.body), on: link)
    }

    func serve(_ fetch: SyncFetch, on link: SyncLink) {
        guard let blob = outgoing.blob(fetch.blob) ?? deliveredBlob(fetch.blob), fetch.index >= 0, fetch.index < blob.reference.chunkCount else {
            return link.send(chunk: nil, blob: fetch.blob, index: fetch.index)
        }
        let (reference, source) = blob
        let now = SyncClock.now
        if let device = link.peerID, let completed = outgoing.served(reference, fetch.index, to: device, now: now) {
            policy.didArrive(completed, now: now)
        }
        files.async { [queue] in
            let sealed = try? SyncBlobCipher.seal(source.read(reference.chunkRange(fetch.index)), index: fetch.index, of: reference)
            queue.async { link.send(chunk: sealed, blob: fetch.blob, index: fetch.index) }
        }
    }

    func expireOutgoing(now: TimeInterval) {
        outgoing.expire(now: now)
        expireDeliveries(now: now)
        for (id, offer) in offers where now - offer.offeredAt > Self.catchUpWindow { withdrawOffer(id) }
        for transfer in Array(transfers.values) {
            if let since = transfer.waitingSince, now - since > configuration.timing.transferPatience { fail(transfer, SyncError.timedOut) }
        }
    }

    // MARK: - 接收

    func receive(_ event: SyncClipEvent, body: Data, from id: String, on link: SyncLink) {
        // 只接受最初复制的那台设备自己发来的。
        guard event.id.device == id else { return }
        send(.ack(event.id), on: link)
        if event.direct == true { return receiveDirect(event, body: body, from: id, on: link) }
        guard preferences.receives else {
            log("ignored a copy from \(id): receiving is off")
            return policy.observe(event.id)
        }
        let decision = policy.decideRemote(id: event.id, fingerprint: event.fingerprint, now: SyncClock.now)
        guard decision != .duplicate else { return }
        saveSoon()
        guard let draft = SyncClipDraft(event, body: body, platform: .mac) else { return }
        switch decision {
        case .duplicate: return
        case .write:
            currentArrival = event
        case .original:
            // 别的工具抢先把它搬到了本机，刚才被当成了本机的复制。接着往下走，把来源改过来。
            guard lastLocal?.fingerprint == event.fingerprint || draft.kind == .files else { return }
            currentArrival = event
            return accept(event, draft, from: id, isNewest: false)
        case .again:
            if transfers.values.contains(where: { $0.event.fingerprint == event.fingerprint && $0.waitingSince == nil }) { return }
            if let offer = offers.first(where: { $0.value.event.fingerprint == event.fingerprint })?.key {
                offers[offer]?.offeredAt = SyncClock.now
                return
            }
        case .historyOnly:
            // 本机的复制在外面转了一圈又回来，历史里已经有了。
            if outgoing.entries.contains(where: { $0.event.fingerprint == event.fingerprint }) { return }
            return accept(event, draft, from: id, isNewest: false)
        }
        // 剪贴板上可能已经是这份内容：本机的复制被别的工具搬到那台设备，又当成那边的新复制发了回来。不用再收，也不提示。
        let previous = checking
        checking = Task { [self] in
            await previous?.value
            let isHere = await configuration.isOnClipboard(event.fingerprint)
            queue.async { [self] in
                guard isRunning, record(id) != nil else { return }
                isHere ? log("already on the clipboard, copied again on \(id)") : accept(event, draft, from: id, isNewest: true)
            }
        }
    }

    /// - Parameter isNewest: 是不是最近的一次复制。不是的话只进历史。
    private func accept(_ event: SyncClipEvent, _ draft: SyncClipDraft, from id: String, isNewest: Bool) {
        if isNewest, draft.kind == .files { withdrawOffers(before: event.id) }
        let transfer = SyncTransfer(event: event, draft: draft, peerID: id, origin: origin(of: event), isRequested: false)
        if draft.transferSize > 0, let lastLocal, lastLocal.fingerprint == event.fingerprint, draft.isCovered(by: lastLocal.content) {
            deliver(lastLocal.content, transfer)
        } else if draft.transferSize <= preferences.automaticLimit {
            // 已经有更新的复制也照样接收，传完只进历史。
            begin(transfer)
        } else if isNewest {
            offers[event.id] = SyncPendingOffer(event: event, draft: draft, peerID: id, offeredAt: SyncClock.now)
            emitter.yield(.offer(SyncOffer(id: event.id, origin: origin(of: event), summary: draft.summary)))
        }
    }

    /// 又复制了别的文件，之前等用户决定的就不用再问了。
    private func withdrawOffers(before id: SyncTimestamp) {
        for old in Array(offers.keys) where old < id { withdrawOffer(old) }
    }

    func withdrawOffer(_ id: SyncTimestamp) {
        guard offers.removeValue(forKey: id) != nil else { return }
        emitter.yield(.offerWithdrawn(id))
    }

    /// 用户点了「接收」。
    public func acceptOffer(_ id: SyncTimestamp) {
        queue.async {
            guard let offer = self.offers[id] else { return }
            self.withdrawOffer(id)
            self.begin(SyncTransfer(
                event: offer.event, draft: offer.draft, peerID: offer.peerID, origin: self.origin(of: offer.event), isRequested: true
            ))
        }
    }

    public func dismissOffer(_ id: SyncTimestamp) {
        queue.async { self.withdrawOffer(id) }
    }

    public func cancelTransfer(_ id: SyncTimestamp) {
        queue.async { if let transfer = self.transfers[id] { self.cancel(transfer) } }
    }

    // MARK: - 取大内容

    private var incomingDirectory: URL { configuration.directory.appendingPathComponent("Incoming", isDirectory: true) }
    /// 收到的文件放在这里，剪贴板和历史引用的就是它们。
    public var receivedDirectory: URL { configuration.directory.appendingPathComponent("Received", isDirectory: true) }

    func begin(_ transfer: SyncTransfer) {
        transfers[transfer.event.id] = transfer
        if transfer.draft.transferSize > 0 { log("receiving \(transfer.draft.transferSize) bytes from \(transfer.peerID)") }
        let stamp = Self.folderName(for: transfer.event)
        let (workspace, destination) = (incomingDirectory.appendingPathComponent(stamp), receivedDirectory.appendingPathComponent(stamp))
        let parts = transfer.draft.parts
        let needed = transfer.draft.transferSize
        let hasFiles = transfer.draft.kind == .files
        files.async { [self] in
            do {
                if hasFiles { try Self.checkFreeSpace(for: needed, at: configuration.directory) }
                var jobs: [(SyncBlobReference, Int, SyncTransferSink)] = []
                var ready: [Int: SyncTransferSink] = [:]
                for (index, part) in parts.enumerated() {
                    switch part {
                    case .inline: break
                    case let .blob(_, blob): jobs.append((blob, index, SyncTransferSink(receiver: nil)))
                    case let .files(items, blob, inline):
                        let sink = SyncTransferSink(receiver: try SyncFileReceiver(items: items, workspace: workspace, destination: destination))
                        if let blob {
                            jobs.append((blob, index, sink))
                        } else {
                            try sink.write(inline ?? Data())
                            ready[index] = sink
                        }
                    }
                }
                let (prepared, finished) = (jobs, ready)
                queue.async { [self] in
                    guard !transfer.isOver else { return files.async { prepared.forEach { $0.2.discard() } } }
                    transfer.jobs = prepared.map { (blob: $0.0, partIndex: $0.1, sink: $0.2) }
                    prepared.isEmpty ? assemble(transfer, extra: finished) : findLink(for: transfer)
                }
            } catch {
                queue.async { self.fail(transfer, error) }
            }
        }
    }

    private static func folderName(for event: SyncClipEvent) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date()) + "-" + Data.syncRandom(3).syncHex
    }

    private static func checkFreeSpace(for size: Int64, at directory: URL) throws {
        guard size > 0 else { return }
        let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        if let free = values?.volumeAvailableCapacityForImportantUsage, free > 0, free < size + 200 << 20 { throw SyncError.diskFull }
    }

    /// 大内容走单独的连接。实在等不到才用传消息的那条，一次只要一块，免得堵住小消息。
    /// 走组网工具的中转时，开一条连接要两秒左右，不能等得太短。
    private func findLink(for transfer: SyncTransfer) {
        guard !transfer.isOver, transfer.link == nil else { return }
        let peer = peers[transfer.peerID]
        let bulk = peer?.bulk.first { !$0.isClosed }
        guard let main = peer?.main ?? bulk else {
            if transfer.waitingSince == nil { transfer.waitingSince = SyncClock.now }
            return report(transfer, .waiting)
        }
        transfer.waitingSince = nil
        report(transfer, .running)
        // 不大的直接走传消息的连接，不用等另一条连上，也不用排在大文件后面。
        if transfer.isSmall, bulk.map(isBusy) ?? true { return use(main, for: transfer) }
        if let bulk { return use(bulk, for: transfer) }
        if main.isInitiator { openBulk(to: transfer.peerID) } else { send(.dial, on: main) }
        transfer.fallback?.cancel()
        let work = DispatchWorkItem { [weak self, weak transfer] in
            guard let self, let transfer, transfer.link == nil, !transfer.isOver, let main = self.peers[transfer.peerID]?.main else { return }
            self.use(main, for: transfer)
        }
        transfer.fallback = work
        queue.asyncAfter(deadline: .now() + configuration.timing.bulkPatience, execute: work)
    }

    func openBulk(to id: String) {
        guard let peer = peers[id], let main = peer.main, let endpoint = main.endpoint, let record = record(id),
              !peer.bulk.contains(where: { !$0.isClosed })
        else { return }
        _ = open([endpoint], expecting: record.publicKey, purpose: .bulk) { [weak self] link in
            if let link { self?.begin(link) }
        }
    }

    func attachBulk(_ link: SyncLink, to id: String) {
        guard let peer = peers[id], peer.main != nil, peer.bulk.count < 4 else { return link.close() }
        link.isRegistered = true
        peer.bulk.append(link)
        if !link.isInitiator || !link.didSendHello { acknowledgeBulk(link) }
        // 已经退回主连接的也换过来，把主连接让给小消息。还在准备的不能给：准备好以后它看到已经有连接，就不会再去要内容。
        for transfer in transfers.values
        where transfer.peerID == id && !transfer.jobs.isEmpty && !transfer.isSmall && (transfer.link == nil || transfer.link === peer.main) {
            use(link, for: transfer)
        }
    }

    func isBusy(_ link: SyncLink) -> Bool { transfers.values.contains { $0.link === link } }

    func resumeTransfers(from id: String) {
        for transfer in Array(transfers.values) where transfer.peerID == id && transfer.link == nil && !transfer.jobs.isEmpty { findLink(for: transfer) }
    }

    /// 断开的连接上正在传的内容改走别的连接。对方已经离线的话，正等着连接的也一起转为等待，太久就取消。
    func transferLinkClosed(_ link: SyncLink, to id: String) {
        for transfer in transfers.values where transfer.link === link { transfer.link = nil }
        resumeTransfers(from: id)
    }

    private func use(_ link: SyncLink, for transfer: SyncTransfer) {
        guard !transfer.isOver else { return }
        transfer.fallback?.cancel()
        transfer.link = link
        // 从已经收到的地方接着要；还在路上的旧数据按序号丢弃。
        transfer.nextRequest = transfer.nextArrival
        transfer.pace.note(transfer.status.completed, at: SyncClock.now)
        pump(link)
    }

    /// 在一条连接上接着要内容。最近的复制先传，更早的等它要完了再接着。
    private func pump(_ link: SyncLink) {
        guard !link.isClosed else { return }
        let window = link.purpose == .bulk ? link.fetches.window : 1
        for transfer in transfers.values.filter({ $0.link === link }).sorted(by: { $0.event.id > $1.event.id }) {
            guard let blob = transfer.blob else { continue }
            while transfer.nextRequest < blob.chunkCount {
                guard link.fetches.pending.count + transfer.unwritten < window else { return }
                send(.fetch(SyncFetch(blob: blob.id, index: transfer.nextRequest)), on: link)
                link.fetches.ask(blob.id, transfer.nextRequest, at: SyncClock.now)
                transfer.nextRequest += 1
            }
        }
    }

    private func transfer(taking blob: String, on link: SyncLink) -> SyncTransfer? {
        transfers.values.first { $0.link === link && $0.blob?.id == blob }
    }

    func receiveChunk(blob id: String, index: Int, sealed: Data?, on link: SyncLink) {
        link.fetches.arrived(id, index, at: SyncClock.now)
        guard let transfer = transfer(taking: id, on: link), index == transfer.nextArrival else { return pump(link) }
        guard let sealed else { return fail(transfer, SyncError.sourceUnavailable) }
        let job = transfer.jobs[transfer.current]
        transfer.nextArrival += 1
        transfer.unwritten += 1
        transfer.arrived += Int64(job.blob.chunkRange(index).count)
        advance(transfer)
        files.async { [self] in
            do {
                try job.sink.write(SyncBlobCipher.open(sealed, index: index, of: job.blob))
                queue.async { self.didWrite(index, of: job.blob, transfer) }
            } catch {
                queue.async { self.fail(transfer, error) }
            }
        }
    }

    /// 一块内容收到了一部分。慢线路上一块要收很久，等整块到了才动，看起来就像卡住了。
    /// - Parameter frame: 这一帧总共多少字节。传消息的连接上正在收的也可能是别的消息，长度对得上才算。
    func receivePartial(_ received: Int, of frame: Int, on link: SyncLink) {
        guard let next = link.fetches.pending.first, let transfer = transfer(taking: next.blob, on: link),
              let size = transfer.blob?.chunkRange(next.index).count, next.index == transfer.nextArrival, (size...size + 64).contains(frame)
        else { return }
        advance(transfer, partial: min(received, size))
    }

    private func didWrite(_ index: Int, of blob: SyncBlobReference, _ transfer: SyncTransfer) {
        guard !transfer.isOver else { return }
        transfer.unwritten -= 1
        if index + 1 == blob.chunkCount {
            transfer.current += 1
            (transfer.nextRequest, transfer.nextArrival) = (0, 0)
            if transfer.blob == nil { assemble(transfer, extra: [:]) }
        }
        if let link = transfer.link { pump(link) }
    }

    /// 全部到齐，拼成一次复制交给界面层。
    private func assemble(_ transfer: SyncTransfer, extra: [Int: SyncTransferSink]) {
        var sinks = extra
        for job in transfer.jobs { sinks[job.partIndex] = job.sink }
        let (parts, kind, collected) = (transfer.draft.parts, transfer.draft.kind, sinks)
        files.async { [self] in
            do {
                typealias Format = SyncRepresentation.Format
                var content = SyncClipContent(kind: kind)
                for (index, part) in parts.enumerated() {
                    let type: String, data: Data
                    switch part {
                    case let .inline(inlineType, inline): (type, data) = (inlineType, inline)
                    case let .blob(blobType, _): (type, data) = (blobType, try collected[index]?.finish().data ?? Data())
                    case .files:
                        content.files = try collected[index]?.finish().files ?? []
                        continue
                    }
                    switch type {
                    case Format.text: content.text = String(decoding: data, as: UTF8.self)
                    case Format.html: content.html = data
                    case Format.rtf: content.rtf = data
                    case Format.url: content.url = String(decoding: data, as: UTF8.self)
                    case Format.native(.mac): content.native = data
                    default: content.image = .init(type: type, data: data)
                    }
                }
                let assembled = content
                queue.async { self.deliver(assembled, transfer) }
            } catch {
                queue.async { self.fail(transfer, error) }
            }
        }
    }

    /// 同一份内容已经从别的渠道到了本机，正在传的就不用等了。
    private func finishTransfers(of fingerprint: String, with content: SyncClipContent) {
        for transfer in Array(transfers.values) where transfer.event.fingerprint == fingerprint && transfer.draft.isCovered(by: content) {
            deliver(content, transfer)
        }
    }

    func deliver(_ content: SyncClipContent, _ transfer: SyncTransfer) {
        guard !transfer.isOver else { return }
        transfer.isOver = true
        transfer.fallback?.cancel()
        transfers[transfer.event.id] = nil
        policy.didArrive(transfer.event.fingerprint, now: SyncClock.now)
        emitter.yield(.clip(SyncIncomingClip(
            id: transfer.event.id, fingerprint: transfer.event.fingerprint, content: content,
            origin: origin(of: transfer.event), wasRequested: transfer.isRequested, isDirect: !transfer.directs.isEmpty
        )))
        conclude(transfer, .done)
        guard !transfer.jobs.isEmpty else { return }
        let isEarly = transfer.blob != nil
        report(transfer, .finished)
        log("received \(transfer.draft.transferSize) bytes from \(transfer.peerID) in \(Int(SyncClock.now - transfer.startedAt)) s\(isEarly ? ", brought by another tool" : "")")
        if isEarly {
            let sinks = transfer.jobs.map(\.sink)
            files.async { sinks.forEach { $0.discard() } }
            release(transfer.link)
        }
        finishTransfers(of: transfer.event.fingerprint, with: content)
    }

    func cancel(_ transfer: SyncTransfer) { end(transfer, .cancelled) }

    private func fail(_ transfer: SyncTransfer, _ error: Error) {
        let known = error as? SyncError ?? ((error as NSError).code == NSFileWriteOutOfSpaceError ? .diskFull : .sourceUnavailable)
        end(transfer, .failed(known))
    }

    private func end(_ transfer: SyncTransfer, _ phase: SyncTransferStatus.Phase) {
        guard !transfer.isOver else { return }
        transfer.isOver = true
        transfer.fallback?.cancel()
        transfers[transfer.event.id] = nil
        let sinks = transfer.jobs.map(\.sink)
        files.async { sinks.forEach { $0.discard() } }
        report(transfer, phase)
        if case let .failed(error) = phase { conclude(transfer, .failed, error: error) } else { conclude(transfer, .cancelled) }
        if transfer.draft.transferSize > 0 {
            log("stopped receiving from \(transfer.peerID) at \(transfer.status.completed) of \(transfer.draft.transferSize) bytes: \(phase)")
        }
        release(transfer.link)
    }

    /// 没传完就不要了。已经要了的几块还在路上，线路慢时会占很久：没有别人在用就断开，下次再开一条。
    private func release(_ link: SyncLink?) {
        guard let link else { return }
        if link.purpose == .bulk, !link.fetches.pending.isEmpty, !isBusy(link) { link.close() } else { pump(link) }
    }

    /// 又收到了一些。断线后重新收的那一块不让进度往回走。
    private func advance(_ transfer: SyncTransfer, partial: Int = 0) {
        transfer.status.completed = max(transfer.status.completed, transfer.arrived + Int64(partial))
        transfer.pace.note(transfer.status.completed, at: SyncClock.now)
        report(transfer, transfer.status.phase)
    }

    /// 进度每秒最多报 10 次，状态变化立即报。
    func report(_ transfer: SyncTransfer, _ phase: SyncTransferStatus.Phase, isForced: Bool = false) {
        let now = SyncClock.now
        guard isForced || phase != transfer.status.phase || now - transfer.reportedAt >= 0.1 else { return }
        transfer.status.phase = phase
        transfer.status.bytesPerSecond = phase == .running ? transfer.pace.bytesPerSecond(at: now) : nil
        transfer.reportedAt = now
        emitter.yield(.transfer(transfer.status))
        guard phase == .running, isForced || now - transfer.toldAt >= 0.25 else { return }
        transfer.toldAt = now
        tellSender(of: transfer)
    }

    /// 上次没传完就退出时留下的临时文件。
    func discardUnfinishedFiles() {
        let incoming = incomingDirectory
        files.async { try? FileManager.default.removeItem(at: incoming) }
    }

    /// 清掉 7 天前或超出 2 GB 的旧文件。最近一小时收到的一定保留。
    func cleanReceivedFiles() {
        lastCleaning = SyncClock.now
        let (received, configuration) = (receivedDirectory, configuration)
        Task {
            // 说不准哪些还要用的时候，这次先不清理。
            guard let wanted = await configuration.filesToKeep() else { return }
            files.async { Self.clean(received, keeping: wanted, for: configuration.timing.receivedFiles) }
        }
    }

    private static func clean(_ received: URL, keeping wanted: [URL], for lifetime: TimeInterval) {
        let manager = FileManager.default
        let depth = received.standardizedFileURL.pathComponents.count
        // 每次收到的文件各有一个文件夹，要留就整个留下。
        let wantedFolders = Set(wanted.map(\.standardizedFileURL.pathComponents).filter { $0.count > depth }.map { Array($0.prefix(depth + 1)) })
        let folders = (try? manager.contentsOfDirectory(at: received, includingPropertiesForKeys: [.addedToDirectoryDateKey])) ?? []
        var kept: Int64 = 0
        let dated = folders.filter { !wantedFolders.contains($0.standardizedFileURL.pathComponents) }.map { url in
            (url, (try? url.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate ?? .distantPast)
        }.sorted { $0.1 > $1.1 }
        for (url, date) in dated {
            let age = Date().timeIntervalSince(date)
            kept += size(of: url)
            if age > lifetime || (kept > 2 << 30 && age > 3600) { try? manager.removeItem(at: url) }
        }
    }

    private static func size(of folder: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey]
        let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys))
        var total: Int64 = 0
        while let url = walker?.nextObject() as? URL { total += Int64((try? url.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0) }
        return total
    }
}
