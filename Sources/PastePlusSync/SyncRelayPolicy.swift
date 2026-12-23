import Foundation

/// 决定「这次剪贴板变化要不要发出去」「收到的内容要不要写进剪贴板」，保证任何情况下都不会来回弹。
///
/// 规则（编号与设计文档一致）：
/// 0. 只有最初复制的那台设备发送，收到的内容永不转发。由 `SyncEngine` 保证：它只发送本机的复制。
/// 1. 自己写进剪贴板的内容不当成新复制。由剪贴板监听按变更计数判断，不会走到这里。
/// 2. 和当前共享内容一致就不发。例外：有人正在操作，且共享剪贴板已 10 秒没动，按重新复制处理。
/// 3. 没人操作、而共享剪贴板 10 秒内刚动过，或同样内容 15 秒内出现过，就不发：那是通用剪贴板、
///    远程桌面之类的工具在搬运。
/// 4. 编号去重，先后按混合时钟比较。
/// 5. 一分钟内发送超过 40 次，暂停 60 秒。
///
/// 所有时间参数都用同一个单调时钟的秒数，睡眠期间也要继续走。
package struct SyncRelayPolicy: Sendable {
    package enum LocalDecision: Equatable, Sendable {
        case send(SyncTimestamp)
        case skip(SkipReason)
    }

    package enum SkipReason: Equatable, Sendable {
        case unchanged
        /// 有别的工具也在搬运剪贴板。
        case carriedByAnotherTool
        /// 刚触发了第 5 条。
        case startedPause
        case paused
    }

    package enum RemoteDecision: Equatable, Sendable {
        /// 写入剪贴板。写入方要先看一眼现在的内容：已经是同一份就不要重写，免得被别的工具再搬一圈。
        case write
        /// 比当前内容旧，只记进历史。
        case historyOnly
        case duplicate
    }

    private static let settle: TimeInterval = 10
    private static let echoWindow: TimeInterval = 15
    private static let burstWindow: TimeInterval = 60
    private static let burstLimit = 40
    private static let pauseDuration: TimeInterval = 60
    private static let rememberedEvents = 512

    package let device: String
    /// 见过的最大时刻，存盘后重启仍然有效。
    package private(set) var latest: SyncTimestamp?
    package private(set) var currentID: SyncTimestamp?
    private var currentFingerprint: String?
    private var lastShared: TimeInterval?
    private var lastSeen: [String: TimeInterval] = [:]
    private var recentSends: [TimeInterval] = []
    private var pausedUntil: TimeInterval?
    private var seenEvents: Set<SyncTimestamp> = []
    private var seenOrder: [SyncTimestamp] = []

    package init(device: String, latest: SyncTimestamp? = nil, seen: [SyncTimestamp] = []) {
        self.device = device
        self.latest = latest
        for event in seen { remember(event) }
    }

    /// 需要存盘的去重记录。
    package var remembered: [SyncTimestamp] { seenOrder }

    /// 本机剪贴板出现了不是 PastePlus 写入的新内容。
    /// - Parameter attended: 这台电脑 2 秒内有键盘或鼠标输入，且内容没有「来自其他设备」的标记。
    package mutating func decideLocal(
        fingerprint: String, attended: Bool, now: TimeInterval, wallMillis: Int64
    ) -> LocalDecision {
        let sinceShared = lastShared.map { now - $0 } ?? .infinity
        if fingerprint == currentFingerprint, !(attended && sinceShared >= Self.settle) {
            return .skip(.unchanged)
        }
        if !attended {
            let sinceSeen = lastSeen[fingerprint].map { now - $0 } ?? .infinity
            if sinceShared < Self.settle || sinceSeen < Self.echoWindow { return .skip(.carriedByAnotherTool) }
        }
        if let pausedUntil, now < pausedUntil { return .skip(.paused) }
        recentSends.removeAll { now - $0 > Self.burstWindow }
        recentSends.append(now)
        if recentSends.count > Self.burstLimit {
            recentSends.removeAll()
            pausedUntil = now + Self.pauseDuration
            return .skip(.startedPause)
        }

        let id = SyncTimestamp.next(after: latest, nowMillis: wallMillis, device: device)
        latest = id
        remember(id)
        share(id, fingerprint, now)
        return .send(id)
    }

    package mutating func decideRemote(id: SyncTimestamp, fingerprint: String, now: TimeInterval) -> RemoteDecision {
        guard !seenEvents.contains(id) else { return .duplicate }
        remember(id)
        observe(id)
        note(fingerprint, now)
        if let currentID, id < currentID { return .historyOnly }
        share(id, fingerprint, now)
        return .write
    }

    /// 得知其他设备见过的时刻。即使不接收它的内容也要跟上，否则时钟较慢的一方后复制的会被当成旧的。
    package mutating func observe(_ id: SyncTimestamp) { latest = max(latest ?? id, id) }

    /// 这个事件现在还是最新的吗？取大内容要花时间，取完后可能已经有了新的复制。
    package func isCurrent(_ id: SyncTimestamp) -> Bool { currentID == id }

    /// 连接刚建立时用：对方的内容是否比见过的都新。
    package func isNews(_ id: SyncTimestamp) -> Bool {
        !seenEvents.contains(id) && (currentID.map { id > $0 } ?? true)
    }

    private mutating func share(_ id: SyncTimestamp, _ fingerprint: String, _ now: TimeInterval) {
        currentID = id
        currentFingerprint = fingerprint
        lastShared = now
        note(fingerprint, now)
    }

    private mutating func note(_ fingerprint: String, _ now: TimeInterval) {
        lastSeen = lastSeen.filter { now - $0.value < Self.echoWindow }
        lastSeen[fingerprint] = now
    }

    private mutating func remember(_ id: SyncTimestamp) {
        guard seenEvents.insert(id).inserted else { return }
        seenOrder.append(id)
        if seenOrder.count > Self.rememberedEvents { seenEvents.remove(seenOrder.removeFirst()) }
    }
}
