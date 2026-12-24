import Foundation

/// 等着其他设备来取的内容。
enum SyncBlobSource: Sendable {
    case data(Data)
    case files(SyncFileManifest)

    func read(_ range: Range<Int64>) throws -> Data {
        switch self {
        case let .data(data): Data(data[Int(range.lowerBound)..<Int(range.upperBound)])
        case let .files(manifest): try manifest.read(range)
        }
    }

    var staysInMemory: Bool { if case .data = self { true } else { false } }
}

/// 本机最近发出的几次复制。
struct SyncOutgoingStore {
    struct Entry {
        let event: SyncClipEvent
        let body: Data
        let sentAt: TimeInterval
        let blobs: [(reference: SyncBlobReference, source: SyncBlobSource)]
    }

    private(set) var entries: [Entry] = []

    mutating func add(_ entry: Entry) {
        // 内存里的大图只留最近两份；文件只记了路径，多留几份给还在慢慢传的设备。
        entries.append(entry)
        let inMemory = entries.indices.filter { index in entries[index].blobs.contains { $0.source.staysInMemory } }
        for index in inMemory.dropLast(2).reversed() { entries.remove(at: index) }
        if entries.count > 8 { entries.removeFirst(entries.count - 8) }
    }

    mutating func expire(now: TimeInterval) {
        let latest = entries.last?.event.id
        entries.removeAll { entry in
            let isInMemory = entry.blobs.contains { $0.source.staysInMemory }
            let lifetime = !isInMemory ? 24 * 3600 : entry.event.id == latest ? SyncEngine.catchUpWindow : 60
            return now - entry.sentAt > lifetime
        }
    }

    func entry(_ id: SyncTimestamp) -> Entry? { entries.last { $0.event.id == id } }

    func blob(_ id: String) -> (reference: SyncBlobReference, source: SyncBlobSource)? {
        entries.lazy.flatMap(\.blobs).first { $0.reference.id == id }
    }

    /// 只有仍是当前共享内容时，才告诉刚连上的设备。
    func latestInfo(_ policy: SyncRelayPolicy) -> SyncInfo.Latest? {
        guard let last = entries.last, policy.isCurrent(last.event.id) else { return nil }
        let age = SyncClock.now - last.sentAt
        return age <= SyncEngine.catchUpWindow ? .init(id: last.event.id, age: Int64(age * 1000)) : nil
    }
}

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

    private static func isUsable(_ type: String, on platform: SyncPlatform) -> Bool {
        typealias Format = SyncRepresentation.Format
        return [Format.text, Format.html, Format.rtf, Format.url, Format.native(platform)].contains(type) || type.hasPrefix("image/")
    }
}

struct SyncPendingOffer {
    let event: SyncClipEvent
    let draft: SyncClipDraft
    let peerID: String
    let offeredAt: TimeInterval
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
    /// 开始等待对方上线的时间。
    var waitingSince: TimeInterval?

    fileprivate var jobs: [(blob: SyncBlobReference, partIndex: Int, sink: SyncTransferSink)] = []
    fileprivate var current = 0
    fileprivate var nextRequest = 0
    fileprivate var nextArrival = 0
    fileprivate var inFlight = 0
    fileprivate var link: SyncLink?
    fileprivate var fallback: DispatchWorkItem?
    fileprivate var isOver = false
    fileprivate var reportedAt: TimeInterval = 0

    init(event: SyncClipEvent, draft: SyncClipDraft, peerID: String, deviceName: String, isRequested: Bool) {
        self.event = event
        self.draft = draft
        self.peerID = peerID
        self.isRequested = isRequested
        status = SyncTransferStatus(
            id: event.id, deviceName: deviceName, summary: draft.summary, completed: 0, phase: .running, isRequested: isRequested
        )
    }
}

extension SyncEngine {
    // MARK: - 发送

    /// 本机有了新的复制。是否真的发送由防循环规则决定，返回时已经决定好了。
    /// - Returns: 是否作为新的复制发给了其他设备。
    @discardableResult
    public func publish(_ clip: SyncLocalClip) async -> Bool {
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

    private func send(_ clip: SyncLocalClip) -> Bool {
        guard isRunning else { return false }
        let decision = policy.decideLocal(
            fingerprint: clip.fingerprint, presence: clip.presence, now: clip.capturedAt, wallMillis: SyncClock.wallMillis
        )
        guard case let .send(id) = decision else {
            guard preferences.sends else { return false }
            if decision == .skip(.carriedByAnotherTool) { noticeCarrier() }
            if decision == .skip(.startedPause) { emitter.yield(.notice(.sendingPaused)) }
            return false
        }
        // 就算关闭了发送，本机的复制也算最新内容，正在传的旧内容不能把它盖掉。
        supersede(before: id, byFiles: clip.content.kind == .files)
        saveSoon()
        guard preferences.sends, !vault.state.devices.isEmpty else { return false }
        let entry = Self.entry(for: clip, id: id)
        outgoing.add(entry)
        for peer in peers.values { if let link = peer.main { send(.clip(entry.event, body: entry.body), on: link) } }
        return true
    }

    private static func entry(for clip: SyncLocalClip, id: SyncTimestamp) -> SyncOutgoingStore.Entry {
        typealias Format = SyncRepresentation.Format
        var representations: [SyncRepresentation] = []
        var body = Data()
        var blobs: [(SyncBlobReference, SyncBlobSource)] = []
        func add(_ type: String, _ data: Data?) {
            guard let data, !data.isEmpty else { return }
            if body.count + data.count <= SyncProtocol.inlineBudget {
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
            if let small = clip.inlineFiles {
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
        let event = SyncClipEvent(id: id, fingerprint: clip.fingerprint, representations: representations, source: .init(app: clip.application))
        return .init(event: event, body: body, sentAt: SyncClock.now, blobs: blobs.map { ($0.0, $0.1) })
    }

    /// 刚连上的设备来要最近的一次复制。只有最初复制的那台设备会回应，收到的内容从不转发。
    func resend(_ id: SyncTimestamp, on link: SyncLink) {
        guard preferences.sends, let entry = outgoing.entry(id) else { return }
        send(.clip(entry.event, body: entry.body), on: link)
    }

    func serve(_ fetch: SyncFetch, on link: SyncLink) {
        guard let blob = outgoing.blob(fetch.blob), fetch.index >= 0, fetch.index < blob.reference.chunkCount else {
            return link.send(chunk: nil, blob: fetch.blob, index: fetch.index)
        }
        let (reference, source) = blob
        files.async { [queue] in
            let sealed = try? SyncBlobCipher.seal(source.read(reference.chunkRange(fetch.index)), index: fetch.index, of: reference)
            queue.async { link.send(chunk: sealed, blob: fetch.blob, index: fetch.index) }
        }
    }

    func expireOutgoing(now: TimeInterval) {
        outgoing.expire(now: now)
        for (id, offer) in offers where now - offer.offeredAt > Self.catchUpWindow { withdrawOffer(id) }
        for transfer in Array(transfers.values) {
            guard let since = transfer.waitingSince else { continue }
            if now - since > (transfer.isRequested ? 24 * 3600 : 60) { cancel(transfer) }
        }
    }

    // MARK: - 接收

    func receive(_ event: SyncClipEvent, body: Data, from id: String, on link: SyncLink) {
        // 只接受最初复制的那台设备自己发来的。
        guard event.id.device == id else { return }
        send(.ack(event.id), on: link)
        guard preferences.receives else { return policy.observe(event.id) }
        let decision = policy.decideRemote(id: event.id, fingerprint: event.fingerprint, now: SyncClock.now)
        guard decision != .duplicate else { return }
        saveSoon()
        guard let draft = SyncClipDraft(event, body: body, platform: .mac) else { return }
        if decision == .write { supersede(before: event.id, byFiles: draft.kind == .files) }
        if draft.transferSize == 0 {
            begin(SyncTransfer(event: event, draft: draft, peerID: id, deviceName: name(of: id), isRequested: false))
        } else if decision == .write {
            // 已经过时的大内容不值得专门去取。
            if draft.transferSize <= preferences.automaticLimit {
                begin(SyncTransfer(event: event, draft: draft, peerID: id, deviceName: name(of: id), isRequested: false))
            } else {
                offers[event.id] = SyncPendingOffer(event: event, draft: draft, peerID: id, offeredAt: SyncClock.now)
                emitter.yield(.offer(SyncOffer(
                    id: event.id, deviceName: name(of: id), application: event.source.app, summary: draft.summary
                )))
            }
        }
    }

    /// 有了更新的复制：没传完的自动传输取消，用户点过的继续传。已经随事件收到的小内容仍然要记进历史。
    private func supersede(before id: SyncTimestamp, byFiles: Bool) {
        for transfer in Array(transfers.values) where !transfer.isRequested && transfer.draft.transferSize > 0 && transfer.event.id < id {
            cancel(transfer)
        }
        if byFiles { for old in Array(offers.keys) where old < id { withdrawOffer(old) } }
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
                event: offer.event, draft: offer.draft, peerID: offer.peerID, deviceName: self.name(of: offer.peerID), isRequested: true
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

    private func begin(_ transfer: SyncTransfer) {
        transfers[transfer.event.id] = transfer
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
        guard let peer = peers[transfer.peerID], let main = peer.main else {
            if transfer.waitingSince == nil { transfer.waitingSince = SyncClock.now }
            return report(transfer, .waiting)
        }
        transfer.waitingSince = nil
        report(transfer, .running)
        if let bulk = peer.bulk.first(where: { !$0.isClosed }) { return use(bulk, for: transfer) }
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
        where transfer.peerID == id && !transfer.jobs.isEmpty && (transfer.link == nil || transfer.link === peer.main) {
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
        transfer.inFlight = 0
        pump(transfer)
    }

    private func pump(_ transfer: SyncTransfer) {
        guard !transfer.isOver, let link = transfer.link, transfer.current < transfer.jobs.count else { return }
        let blob = transfer.jobs[transfer.current].blob
        let window = link.purpose == .bulk ? 16 : 1
        while transfer.inFlight < window, transfer.nextRequest < blob.chunkCount {
            send(.fetch(SyncFetch(blob: blob.id, index: transfer.nextRequest)), on: link)
            transfer.nextRequest += 1
            transfer.inFlight += 1
        }
    }

    func receiveChunk(blob id: String, index: Int, sealed: Data?, on link: SyncLink) {
        guard let transfer = transfers.values.first(where: { transfer in
            transfer.link === link && transfer.current < transfer.jobs.count && transfer.jobs[transfer.current].blob.id == id
        }), index == transfer.nextArrival else { return }
        guard let sealed else { return fail(transfer, SyncError.sourceUnavailable) }
        transfer.nextArrival += 1
        let job = transfer.jobs[transfer.current]
        files.async { [self] in
            do {
                try job.sink.write(SyncBlobCipher.open(sealed, index: index, of: job.blob))
                queue.async { self.didWrite(index, of: job.blob, transfer, on: link) }
            } catch {
                queue.async { self.fail(transfer, error) }
            }
        }
    }

    private func didWrite(_ index: Int, of blob: SyncBlobReference, _ transfer: SyncTransfer, on link: SyncLink) {
        guard !transfer.isOver else { return }
        transfer.status.completed += Int64(blob.chunkRange(index).count)
        if transfer.link === link { transfer.inFlight = max(0, transfer.inFlight - 1) }
        guard index + 1 == blob.chunkCount else {
            report(transfer, transfer.status.phase)
            return pump(transfer)
        }
        transfer.current += 1
        (transfer.nextRequest, transfer.nextArrival, transfer.inFlight) = (0, 0, 0)
        transfer.current < transfer.jobs.count ? pump(transfer) : assemble(transfer, extra: [:])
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

    private func deliver(_ content: SyncClipContent, _ transfer: SyncTransfer) {
        guard !transfer.isOver else { return }
        transfer.isOver = true
        transfers[transfer.event.id] = nil
        emitter.yield(.clip(SyncIncomingClip(
            id: transfer.event.id, fingerprint: transfer.event.fingerprint, content: content,
            deviceID: transfer.peerID, deviceName: name(of: transfer.peerID), application: transfer.event.source.app,
            wasRequested: transfer.isRequested
        )))
        if !transfer.jobs.isEmpty { report(transfer, .finished) }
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
        // 已经要了的几块还在路上，线路慢时会占很久。没有别人在用就断开，下次再开一条。
        if let link = transfer.link, link.purpose == .bulk, transfer.inFlight > 0, !isBusy(link) { link.close() }
    }

    /// 进度每秒最多报 10 次，状态变化立即报。
    private func report(_ transfer: SyncTransfer, _ phase: SyncTransferStatus.Phase) {
        let now = SyncClock.now
        guard phase != transfer.status.phase || now - transfer.reportedAt >= 0.1 else { return }
        transfer.status.phase = phase
        transfer.reportedAt = now
        emitter.yield(.transfer(transfer.status))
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
